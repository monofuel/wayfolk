## Same ordinary private dispatcher as R95; controlled paths/observations.
## Counts repeated finite searches, not physical acquisition or natural absence.
import std/[os,strutils],bridge,policy,fixture_action
let scenario=if paramCount()>0:paramStr(1) else:"empty"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc setup() =
  ## Install the chosen search observations so the request can be resumed.
  discard lua("scenario='" & scenario & "'")
  discard lua("""
decide=function() return true end;say=function(s) memory.set('test_speech',s) end;survival.poll=function() end
local production=update
local at={x=0,y=64,z=0}
update=function() me.x=at.x;me.y=at.y;me.z=at.z;me.onGround=true;inventory={{slot=0,item='wheat',count=2},{slot=1,item='wheat_seeds',count=2}};production() end
pasture.plan=function(r)
 if not r.pasture then
  r.pasture={x=0,y=64,z=0,cells={},enclosed=true,animals={},feed={wheat=8,wheat_seeds=8}}
  r.buildingId='pasture_'..r.id;pasture.save(r)
 end
 return true
end
pasture.prepare=function() return true end;pasture.exit=function() return true end
pasture.verify=function() return true end;pasture.storeFeed=function() return true end
local checkpoint=jobs.checkpoint
jobs.checkpoint=function(progress)
 checkpoint(progress)
 if scenario=='mid_reload' and progress and progress.phase and progress.phase:find('looking for a free',1,true) then coroutine.yield() end
end
observations=0;walks=0;paths=0;approaches=0;baits=0
pasture.observe=function()
 observations=observations+1
 if scenario=='unavailable' and walks>0 then return nil,'fixture livestock observation unavailable' end
 local animals={}
 if scenario=='later' and me.x==-7.5 and me.z==.5 then
  animals[1]={uuid='ordinary-sheep',type='sheep',x=-8,y=64,z=0,distance=1,visible=true}
 end
 if scenario=='displaced' and walks>0 then at.x=80;me.x=80 end
 return {animals=animals}
end
minecraftPath=function() paths=paths+1;if scenario=='failed' then return nil,'controlled unreachable waypoint' end;return {reached=true,nodes={}} end
goTo=function(x,z,dist,allowance,exclude,y)
 if dist==3 then approaches=approaches+1;return false end
 walks=walks+1;at={x=x,y=y,z=z};me.x=x;me.y=y;me.z=z;me.onGround=true;return true
end
selectSlot=function() baits=baits+1 end
function receipt() for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='pasture' then return r end end end
""")
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step();setup()
discard lua("""
memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,
 actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
 source={key='intent:other'},outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=8}}}}})
otherClock=memory.get('requests')[1].retryClock
""")
let expectedOtherClock=lua("otherClock")
heardPrivate("Probe",42,"Alice","Please build a pasture at 0, 64, 0.","11111111-1111-1111-1111-111111111111");step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_pasture",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
if scenario=="mid_reload":
  for _ in 0..<100:
    if lua("walks>=4")=="true":break
    step()
  discard lua("assert(receipt().status=='working' and receipt().pasture.search.cow.next==5 and #receipt().pasture.search.cow.observed==4)")
  policy.requestCheckpoint();step()
  discard lua("assert(jobs.paused and receipt().status=='working','actual coordinator checkpoint did not park the owned job')")
  let working=policy.exportState();policy.shutdown();policy.start("");policy.importState(working)
  while not restoreStep():discard
  setup()
  discard lua("otherClock=" & expectedOtherClock)
for _ in 0..<150:step()
echo "actual dispatcher ",scenario,": ",lua("return receipt().status..'; '..tostring(receipt().error)..'; walks='..walks..'; paths='..paths..'; approaches='..approaches")
discard lua("""
local r=receipt();assert(r and r.status=='blocked' and not r.pasture.complete)
assert(r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor)
assert(r.target.x==0 and r.target.y==64 and r.target.z==0 and r.pasture.feed.wheat==8 and r.pasture.feed.wheat_seeds==8)
assert(memory.get('__transfer')==nil and memory.get('pasture_luring')==nil and baits==0)
local other=memory.get('requests')[1]
assert(other.id==34 and other.actor=='22222222-2222-2222-2222-222222222222' and other.recipient==other.actor and other.source.key=='intent:other' and other.retryClock==otherClock and other.outputs[1].ingredientReserve.oak_planks==8 and other.outputs[1].delivered==0,'other owner/clock/custody changed: actualClock='..tostring(other.retryClock)..' expectedClock='..tostring(otherClock))
if scenario=='empty' or scenario=='mid_reload' then
 assert(walks==8 and paths==8,'same successful empty search was walked again for later species')
 for _,kind in ipairs({'cow','sheep','chicken'}) do assert(r.pasture.search[kind].next==9 and #r.pasture.search[kind].observed==8,'actual observations were lost or search budget changed') end
elseif scenario=='later' then
 assert(approaches==1 and r.error:find('observed sheep',1,true),'earlier visible later species was incorrectly cached as absent')
 assert(paths==9 and walks==9,'already observed empty waypoints were needlessly repeated before the real sheep')
elseif scenario=='failed' then
 assert(paths==24 and walks==0,'unreached waypoint was reused as an animal observation')
elseif scenario=='displaced' then
 assert(paths==24 and walks==24,'displaced observation was reused at the old arrival')
elseif scenario=='unavailable' then
 assert(paths==1 and walks==1 and r.error:find('unavailable',1,true),'unknown observation was cached as absence')
 assert(not r.pasture.search.sheep and not r.pasture.search.chicken)
end
""")
let clock=lua("receipt().retryClock")
let state=policy.exportState();policy.shutdown();policy.start("");policy.importState(state)
while not restoreStep():discard
setup()
for _ in 0..<3:step()
doAssert lua("receipt().retryClock")==clock,"cold restore changed canonical retry deadline"
doAssert lua("walks==0 and paths==0 and approaches==0")=="true","cold restore replayed the finite search"
heardPrivate("Probe",42,"Alice","Stay here.","11111111-1111-1111-1111-111111111111");step()
let stopKey=lua("local c=memory.get('pending_chats');return c[#c].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey,choice:"stay"));step()
for _ in 0..<5:step()
doAssert lua("memory.get('mode')=='stay' and walks==0 and baits==0 and memory.get('pasture_luring')==nil")=="true"
policy.shutdown()
echo "PASS shared actual absence/search/private/custody/cold-backoff/Stay: ",scenario
