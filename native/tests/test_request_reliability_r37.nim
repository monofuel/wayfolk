## R37: accepted requests stay truthful when their executor fails, a different
## request is never run under another request's checkpoint, and a queued craft
## pauses a wood request only at a safe checkpoint. Normal heard chat, scripted
## interpretation, real dispatcher; no model calls.
import std/strutils, bridge, policy, fixture_action
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
const
  Actor="11111111-1111-1111-1111-111111111111"
  Stubs="""
decide=function() return true end
say=function(s) local t=memory.get('test_speech') or {}; t[#t+1]=s; memory.set('test_speech',t) end
notifyRequester=function(id,s) local t=memory.get('test_notes') or {}; t[#t+1]=id..':'..s; memory.set('test_notes',t) end
reply=function() error('no model reply permitted') end
findBlocks=function() return {} end
regionBlocks=function() return {} end
chooseOwnName=function(n) return {name=n} end
dispatched={}
local resume=jobs.resumers.request
jobs.resumers.request=function(p) dispatched[#dispatched+1]=p.id; return resume(p) end
woodRuns=0
storage.discoverFarms=function()
  woodRuns=woodRuns+1
  if memory.get('fixture_temporary') then jobs.confirmTemporary(3,72,3,'dirt') end
  waitTicks(5)
  error('fixture world read failed')
end
jobs.register('homestead',function()
  while memory.get('job')=='homestead' do jobs.checkpoint({phase='resting'}); coroutine.yield() end
  return true
end)
"""
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc hear(text:string):string =
  ## Deliver an addressed player message and return the resulting pending conversation key.
  heard(42,"Alice",text,Actor)
  step()
  result=lua("local c=memory.get('pending_chats');return c[#c].key")
proc ask(text,choice,details:string) =
  ## Submit the fixture chat and inject its tool choice and arguments.
  let key=hear(text)
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:choice,payload:fixtureArguments(details)));step()
proc fresh() =
  ## Start a fresh policy with the item registry used by these request cases.
  setNames(1,"minecraft:air\nminecraft:oak_log\nminecraft:oak_sapling\nminecraft:iron_axe\nminecraft:stick\nminecraft:oak_planks")
  policy.start("");addFolk("Probe",7);step()
  discard lua(Stubs)
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,14.5)
w.write(playerSlot(0)+PlayerPosY,71.0)
w.write(playerSlot(0)+PlayerPosZ,14.5)

# 1. An executor failure becomes one retained blocked request with a cooldown,
# one plain update on its route and truthful activity, across a restore.
fresh()
ask("Please gather some trees.","gather_wood","{\"items\":[],\"name\":\"\"}")
for _ in 0..<60: step()
doAssert lua("woodRuns")=="1",lua("woodRuns")
doAssert lua("""local r=memory.get('requests');return #r==1 and r[1].status=='blocked' and r[1].failures==1 and
 r[1].error=='the work stopped unexpectedly' and r[1].retryAt-r[1].blockedAt==1200 and r[1].actor=='"""&Actor&"""' and
 r[1].source~=nil and r[1].wood~=nil and memory.get('__job')==nil and tasks.current()==nil""")=="true",lua("return memory.get('requests')[1].status")
doAssert lua("local n=memory.get('test_notes');return #n==1 and n[1]:find('paused it with its progress kept',1,true)~=nil and not n[1]:find('fixture',1,true)")=="true"
var status=hear("What are you doing right now?")
deliverFixtureAction(FixtureAction(folk:"Probe",key:status.replace("intent:","chat_route:"),choice:"activity"));step()
doAssert lua("local t=memory.get('test_speech');local s=t[#t];return s:find('not working on anything',1,true)~=nil and s:find('paused it',1,true)~=nil and not s:find('checking an axe',1,true)")=="true",lua("local t=memory.get('test_speech');return t[#t]")
let snapshot=policy.exportState();policy.shutdown();policy.start("");policy.importState(snapshot)
while not restoreStep(): discard
discard lua(Stubs)
for _ in 0..<20: step()
doAssert lua("woodRuns==0 and memory.get('requests')[1].status=='blocked'")=="true","restore restarted the cooling-down request"
ticks+=1200
for _ in 0..<20: step()
doAssert lua("local r=memory.get('requests')[1];return woodRuns==1 and r.failures==2 and r.retryAt-r.blockedAt==2400 and #memory.get('test_notes')==1")=="true",
  lua("local r=memory.get('requests')[1];return woodRuns..' '..tostring(r.failures)..' '..tostring(r.retryAt)")
policy.shutdown()

# 2. A failed request that owns a block keeps its checkpoint; the next ready
# request runs as itself after settling that block, and the original
# background homestead checkpoint resumes.
fresh()
discard lua("memory.set('job','homestead')")
for _ in 0..<3: step()
let homestead=lua("local j=memory.get('__job');assert(j.kind=='homestead' and tasks.current()=='homestead');return j.id")
discard lua("memory.set('fixture_temporary',true)")
ask("Please gather some trees.","gather_wood","{\"items\":[],\"name\":\"\"}")
for _ in 0..<2: step()
doAssert lua("tasks.current()=='request' and memory.get('background_job').id=='"&homestead&"'")=="true",
  lua("local b=memory.get('background_job');return tostring(tasks.current())..' '..tostring(b and b.id)..' '..tostring(memory.get('mode'))..' '..tostring(#(memory.get('requests') or {}))..' '..tostring((memory.get('__job') or {}).kind)")
ask("Please call yourself Pine.","set_name","{\"items\":[],\"name\":\"Pine\"}")
for _ in 0..<30: step()
doAssert lua("woodRuns")=="1","the blocked wood request ran again under the next request: "&lua("woodRuns")
doAssert lua("""local r=memory.get('requests');return r[1].status=='blocked' and r[1].failures==1 and r[2].kind=='name' and
 r[2].status=='done' and memory.get('display_name')=='Pine' and dispatched[#dispatched]==r[2].id""")=="true",lua("return table.concat(dispatched,',')")
doAssert lua("local j=memory.get('__job');return j.kind=='homestead' and j.id=='"&homestead&"' and memory.get('background_job')==nil and tasks.current()=='homestead'")=="true",
  lua("local j=memory.get('__job');return tostring(j and j.kind)..' '..tostring(j and j.id)..' '..tostring(tasks.current())")
policy.shutdown()

# 3. A queued ordinary craft pauses a running wood request at a safe preparing
# checkpoint: the craft is dispatched exactly once as itself, then the same
# wood request resumes, with the homestead background kept throughout.
fresh()
discard lua("memory.set('job','homestead')")
for _ in 0..<3: step()
let base=lua("return memory.get('__job').id")
discard lua("""
findBlocks=function(name) if name=='*_wall_sign' then local s={} for i=1,12 do s[i]={x=i,y=71,z=30} end return s end return {} end
inspectBlock=function() waitTicks(2); return {block='air'} end
""")
ask("Please gather some trees.","gather_wood","{\"items\":[],\"name\":\"\"}")
for _ in 0..<4: step()
doAssert lua("tasks.current()=='request' and memory.get('requests')[1].wood.phase=='preparing'")=="true"
ask("Please craft eight sticks.","craft_items","{\"items\":[{\"item\":\"stick\",\"count\":8}],\"name\":\"\"}")
for _ in 0..<200: step()
doAssert lua("""local r=memory.get('requests');return r[2].kind=='craft' and #dispatched==3 and dispatched[1]==r[1].id and
 dispatched[2]==r[2].id and dispatched[3]==r[1].id and r[2].status~='working' and r[1].wood~=nil""")=="true",lua("return table.concat(dispatched,',')")
doAssert lua("local j=memory.get('__job');return (j.kind=='homestead' and j.id=='"&base&"' and memory.get('background_job')==nil) or (j.kind=='request' and memory.get('background_job').id=='"&base&"')")=="true",
  "the homestead background was replaced"
policy.shutdown()
# 4. Preparing with original carried logs cannot yield before those logs have
# a reservation. Unlike case3's empty carry, the queued craft must wait for
# preparation's actual outcome instead of receiving unreserved working logs.
w.write(folkSlot(0)+FolkInventory,1'i32)
w.write(folkSlot(0)+FolkInventory+4,3'i32)
fresh()
discard lua("""
findBlocks=function(name) if name=='*_wall_sign' then local s={} for i=1,12 do s[i]={x=i,y=71,z=30} end return s end return {} end
inspectBlock=function() waitTicks(2); return {block='air'} end
""")
ask("Please gather some trees.","gather_wood","{\"items\":[],\"name\":\"\"}")
for _ in 0..<4: step()
ask("Please craft eight sticks.","craft_items","{\"items\":[{\"item\":\"stick\",\"count\":8}],\"name\":\"\"}")
for _ in 0..<200: step()
doAssert lua("local r=memory.get('requests');return #dispatched==2 and dispatched[1]==r[1].id and dispatched[2]==r[2].id and r[1].status=='blocked'")=="true",lua("return table.concat(dispatched,',')")
policy.shutdown()
# 5. Reload with a higher-priority request queued must resume the unsafe
# existing wood checkpoint first, rather than bypassing its preemption gate.
fresh()
discard lua("""
findBlocks=function(name) if name=='*_wall_sign' then local s={} for i=1,12 do s[i]={x=i,y=71,z=30} end return s end return {} end
inspectBlock=function() waitTicks(2); return {block='air'} end
""")
ask("Please gather some trees.","gather_wood","{\"items\":[],\"name\":\"\"}")
for _ in 0..<4: step()
ask("Please craft eight sticks.","craft_items","{\"items\":[{\"item\":\"stick\",\"count\":8}],\"name\":\"\"}")
doAssert lua("local r=memory.get('requests');return r[1].wood.phase=='preparing' and r[2].status=='queued' and memory.get('__job').payload.id==r[1].id")=="true"
policy.requestCheckpoint()
for _ in 0..<100:
  step()
  if policy.checkpointsReady(): break
doAssert policy.checkpointsReady(),"fixture failed to reach a real reload checkpoint"
let unsafeSnapshot=policy.exportState();policy.shutdown();policy.start("");policy.importState(unsafeSnapshot)
while not restoreStep(): discard
discard lua(Stubs)
step()
doAssert lua("return #dispatched>0 and dispatched[1]==memory.get('requests')[1].id")=="true", "reload bypassed the safe phase gate: "&lua("return table.concat(dispatched,',')")
policy.shutdown()
echo "PASS r37: executor failure is retained/blocked with bounded cooldown and truthful activity across restore; requests never run under another request's checkpoint; craft pauses wood at a safe checkpoint exactly once and wood resumes with the homestead background preserved."
