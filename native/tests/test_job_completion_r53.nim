## Real task/checkpoint/export/import plumbing, synthetic domain work and owned
## cleanup. Completion must survive reload without repeating the domain work;
## a genuinely NEW invocation of the same autonomous job must still run.
import std/[os, osproc, strutils], bridge, policy
if paramCount()==0:
  for name in ["true","nil"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit()
    child.close()
    doAssert code==0,"completion checkpoint failed: " & name
  quit(0)
let resultKind=paramStr(1)
doAssert resultKind in ["true","nil"]
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,65.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"))
addFolk("Probe",7)
step()
const GamePolicy = staticRead("../lua/policy.lua")
const Fixture="""
fixtureGameTaskDone=on_task_done
say=function() end
survival.poll=function() end
survival.guard=function() end
regionBlocks=function(x,y,z)
 if memory.get('temporary_exists') and not memory.get('released') then
  memory.set('held_cleanup',true)
  jobs.checkpoint({phase='owned cleanup after completed domain'})
 end
 return memory.get('temporary_exists') and {{x=x,y=y,z=z,block='dirt'}} or {}
end
pillarDown=function()
 memory.set('temporary_exists',false)
 me.y=64
 return true
end
goTo=function() return true end
refillPits=function(pits) assert(#pits==0);return true end
jobs.register('late_farm_fixture',function()
 local d=memory.get('domain_ledger')
 d.calls=d.calls+1;d.crops=d.crops+6;d.seeds=d.seeds-6
 memory.set('domain_ledger',d)
 memory.set('domain_complete',true)
 memory.set('temporary_exists',true)
 jobs.confirmTemporary(0,64,0,'dirt')
 if not memory.get('released') then reloadRequested=true end
 return RESULT_VALUE
end)
function update()
 me.onGround=true
 if not memory.get('domain_ledger') then
  memory.set('__job',nil)
  memory.set('domain_ledger',{calls=0,crops=0,seeds=20})
  memory.set('other_receipt',{id=99,count=5,status='queued',recipient='other-owner'})
 end
 if not memory.get('done') and not tasks.current() then jobs.start('late_farm_fixture') end
 tasks.step()
end
function on_task_done(name,ok,result,payload)
 memory.set('done',ok)
 memory.set('callback_count',(memory.get('callback_count') or 0)+1)
 memory.set('callback_result',tostring(result))
end
"""
doAssert setPolicy("Probe",GamePolicy & "\nRESULT_VALUE=" & resultKind & "\n" & Fixture)==""
for _ in 0..<30:
  step()
  if lua("memory.get('held_cleanup') or false")=="true":break
doAssert lua("local d=memory.get('domain_ledger');local j=memory.get('__job');return d.calls==1 and d.crops==6 and d.seeds==14 and memory.get('domain_complete') and not memory.get('done') and j.kind=='late_farm_fixture' and j.phase=='owned cleanup after completed domain' and j.temporary['0,64,0'].block=='dirt' and next(j.excavations)==nil and memory.get('__transfer')==nil")=="true",
  "fixture did not reach actual post-work owned-cleanup checkpoint"
let snapshot=policy.exportState()
echo "Forced late cleanup ",resultKind,": domain complete; task unfinished; owned temporary1/excavations0/transfernone"
policy.shutdown()
policy.importState(snapshot)
while not policy.restoreStep():discard
discard lua("memory.set('released',true);reloadRequested=false")
for _ in 0..<40:
  step()
  if lua("memory.get('done') or false")=="true":break
echo "After reload ",resultKind,": ",lua("local d=memory.get('domain_ledger');return 'calls='..d.calls..',crops='..d.crops..',seeds='..d.seeds..',callbacks='..tostring(memory.get('callback_count'))")
doAssert lua("local d=memory.get('domain_ledger');return d.calls==1 and d.crops==6 and d.seeds==14 and memory.get('done') and memory.get('__job')==nil and not memory.get('temporary_exists') and memory.get('callback_count')==1")=="true",
  "completed domain work repeated after its unfinished cleanup was restored"
doAssert lua("memory.get('callback_result')")==resultKind,"restoration changed the original completion result"
# The previous completed job has really retired. A new invocation of the same
# kind with the same empty payload legitimately performs the next increment.
discard lua("memory.set('done',false);jobs.start('late_farm_fixture')")
for _ in 0..<40:
  step()
  if lua("memory.get('done') or false")=="true":break
doAssert lua("local d=memory.get('domain_ledger');local other=memory.get('other_receipt');return d.calls==2 and d.crops==12 and d.seeds==8 and memory.get('done') and memory.get('callback_count')==2 and memory.get('__job')==nil and other.id==99 and other.count==5 and other.status=='queued' and other.recipient=='other-owner'")=="true",
  "new autonomous invocation or unrelated receipt was suppressed/changed"
# A failed domain callback is not a completed job; its ordinary explicit retry
# still invokes the work and retains its original request payload.
discard lua("update=function() tasks.step() end; jobs.register('failed_domain',function(payload) assert(payload.id==41);memory.set('failed_calls',(memory.get('failed_calls') or 0)+1);return false end);jobs.start('failed_domain',{id=41,recipient='owner'})")
step()
doAssert lua("local j=memory.get('__job');return memory.get('failed_calls')==1 and j.kind=='failed_domain' and j.payload.id==41 and j.payload.recipient=='owner' and j.completion==nil and memory.get('callback_result')=='false'")=="true"
discard lua("jobs.start('failed_domain',{id=41,recipient='owner'})")
step()
doAssert lua("memory.get('failed_calls')==2 and memory.get('__job').completion==nil")=="true","failed work was incorrectly marked complete"

# Exercise the real task callback after a failed coroutine, without relying on
# the retired chat-classifier fixture or asking a model to simulate a failure.
discard lua("""
tasks.cancel()
memory.set('__job',nil)
memory.set('requests',{{id=43,kind='craft',status='queued',actor='owner',recipient='owner',
  sender='Alex',outputs={{item='chest',count=2,delivered=1,destination={x=9,y=65,z=7}}}}})
on_task_done=fixtureGameTaskDone
notifyRequester=function(id,message)
  memory.set('fixture_notice',{id=id,message=message})
  memory.set('fixture_notice_count',(memory.get('fixture_notice_count') or 0)+1)
end
jobs.register('request',function()
  local r=memory.get('requests')
  r[1].status='working'
  memory.set('requests',r)
  jobs.confirmTemporary(0,64,0,'dirt')
  error('controlled tool failure')
end)
jobs.start('request',{id=43})
""")
for _ in 0..<4: step()
doAssert lua("""
local r=memory.get('requests')[1]
local n=memory.get('fixture_notice')
local j=memory.get('__job')
return r.status=='blocked' and r.failures==1 and r.retryAt-r.blockedAt==1200
  and r.actor=='owner' and r.recipient=='owner' and r.outputs[1].count==2
  and r.outputs[1].delivered==1 and r.outputs[1].destination.x==9
  and j.payload.id==43 and j.temporary['0,64,0'].block=='dirt'
  and n.id==43 and n.message:find('2 chests',1,true)~=nil
  and memory.get('fixture_notice_count')==1
""")=="true", "unexpected failure lost its output, cleanup, owner notice or retry"
discard lua("""
tasks.cancel()
memory.set('__job',nil)
jobs.register('outgoing_fixture',function()
  local replacement=nativeStartJob(nil,'replacement_fixture',{id=44,recipient='other-owner'},me.name,tick+1)
  replacement.progress={retained=3}
  memory.set('__job',replacement)
  return true
end)
jobs.start('outgoing_fixture',{id=43})
""")
step()
doAssert lua("""
local retained=memory.get('__job')
return retained and retained.kind=='replacement_fixture' and retained.payload.id==44
  and retained.payload.recipient=='other-owner' and retained.progress.retained==3
""")=="true", "finishing the old task erased the separately retained checkpoint"
discard lua("""
local task={job=true,name='trade',jobId='Probe:9'}
local record={id='Probe:9',kind='trade',plan={trade={cancelled=true,complete=true,acquired=3,stored=3}}}
local result=nativeJobConclusion(true,false,task,record,nil)
assert(not result.success and result.clearJob)
assert(not nativeJobConclusion(true,false,task,record,{count=1}).clearJob)
record.plan.trade.holding={count=1}
assert(not nativeJobConclusion(true,false,task,record,nil).clearJob)
record.plan.trade.holding=nil
record.plan.trade.acquired,record.plan.trade.stored=nil,nil
assert(not nativeJobConclusion(true,false,task,record,nil).clearJob)
""")
policy.shutdown()
echo "Completed-domain checkpoint ",resultKind," passed; no physical/world completion claim."
