## Actual checkpoint/task ownership with a synthetic emergency interval.
## The separate original physical failure retains actual creeper/reload death.
import std/[os,osproc,strutils], bridge, policy
if paramCount()==0:
  for name in ["emergency","ordinary","pending","no-reload","owner-stop","travel-poll","idle-poll","survival-poll","queue-backoff","parked-poll","staying-poll","paused-poll","stationary-poll","retreat-deadline","retreat-remaining","retreat-ordinary"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    doAssert code==0,"checkpoint contract: " & name
  quit(0)
let scenario=paramStr(1)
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
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(if paramCount()>1:paramStr(2) else:getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
if scenario.startsWith("retreat-"):
  discard lua("scenario='"&scenario&"'")
  discard lua("""
  tasks.cancel();memory.set('__job',nil);survival.active=false
  memory.set('requests',{{id=41,kind='craft',status='working',recipient='owner',outputs={{item='chest',count=1,delivered=0}}},
    {id=34,kind='mine_ore',status='blocked',recipient='other-owner',count=4,retryClock=999999,yield={raw_iron=2}}})
  queries,delays=0,0
  survival.poll=function() end
  survival.refresh=function()
    local view={at=tick,health=20,maxHealth=20,food=20,attackCharge=1,equipment={},hostiles={
      {id=99,type='skeleton',target=me.id,visible=true,distance=3,x=me.x+3,y=me.y,z=me.z}}}
    survival.view=view;return view
  end
  survival.refresh()
  blocks.name=function(_,dy) return dy<0 and 'stone' or 'air' end
  minecraftPath=function() queries=queries+1;lastQuery=tick;return nil,'controlled unreachable path' end
  local checkpoint=jobs.checkpoint
  jobs.checkpoint=function(p)
    checkpoint(p)
    if p and p.phase=='Minecraft pathfinding' then
      local delay=scenario=='retreat-deadline' and delays==0 and 610 or
        scenario=='retreat-remaining' and delays<2 and (delays==0 and 550 or 60)
      if delay then
        delays=delays+1
        for _=1,delay do coroutine.yield() end
      end
    end
  end
  jobs.register('retreat_fixture',function(payload)
    assert(payload.id==41);started=tick
    survival.guard()
    finishedAt=tick;memory.set('owner_work_resumed',true);return true
  end)
  local started=false
  update=function()
    if not started then started=true;jobs.start('retreat_fixture',{id=41,recipient='owner'}) end
    tasks.step()
  end
  """)
  for _ in 0..<660:
    step()
    if lua("memory.get('owner_work_resumed')==true")=="true":break
  echo scenario,": ",lua("'queries='..queries..';last='..tostring(lastQuery)..';start='..tostring(started)..';end='..tostring(finishedAt)")
  doAssert lua("memory.get('owner_work_resumed')==true and not survival.active and tasks.current()==nil")=="true","retreat failed to return control"
  if scenario!="retreat-ordinary":
    let expected=if scenario=="retreat-deadline":1 else:2
    doAssert lua("delays==" & $expected & " and queries==0 and finishedAt>=started+600")=="true","expired retreat started another path query"
  else:doAssert lua("queries==3 and finishedAt<started+600")=="true","ordinary three-leg retreat changed"
  doAssert lua("local r=memory.get('requests');return #r==2 and r[1].id==41 and r[1].recipient=='owner' and r[1].outputs[1].count==1 and r[1].outputs[1].delivered==0 and r[2].retryClock==999999 and r[2].yield.raw_iron==2 and r[2].recipient=='other-owner'")=="true","retreat changed accepted work or other custody"
  policy.shutdown();quit(0)
if scenario.endsWith("-poll") or scenario=="queue-backoff":
  while pendingQueries()>0:
    let q=takeQuery()
    queryResult(q.id,q.folk,"""{"ok":true,"equipment":{},"hostiles":[],"items":[]}""")
  discard lua("tasks.cancel();survival.pending=nil;survival.pendingAt=tick;survival.nextPoll=tick+20;memory.set('__job',nil);survival.active=false;survival.guard=function() end;update=function() tasks.step();survival.poll() end")
  if scenario in ["travel-poll","queue-backoff","paused-poll","stationary-poll"]:
    let phase=if scenario=="stationary-poll":"checking shared supplies" else:"moving"
    discard lua("jobs.register('poll_fixture',function() for i=1,40 do jobs.checkpoint({phase='"&phase&"'});coroutine.yield() end;return true end);jobs.start('poll_fixture',{id=41})")
  if scenario in ["parked-poll","staying-poll"]:
    discard lua("memory.set('__job',{schema=1,kind='request',phase='moving',payload={id=41}})")
  if scenario=="staying-poll":discard lua("memory.set('mode','stay')")
  if scenario=="paused-poll":
    discard lua("local r=memory.get('__job');r.phase='moving';memory.set('__job',r);jobs.paused=true")
  if scenario=="survival-poll":discard lua("survival.active=true")
  if scenario=="queue-backoff":discard lua("for i=1,64 do query.inventory() end")
  for _ in 1..5:step()
  if scenario in ["idle-poll","parked-poll","staying-poll","paused-poll","stationary-poll"]:
    doAssert pendingQueries()==0,"idle polling cadence increased"
    for _ in 1..14:step()
    doAssert pendingQueries()==0,"idle view polled before its original interval"
    step();doAssert pendingQueries()==1,"ordinary idle poll disappeared"
  elif scenario=="queue-backoff":
    doAssert pendingQueries()==64
    doAssert lua("survival.nextPoll==tick+100")=="true","full queue did not retain original backoff"
    for _ in 1..5:step()
    doAssert lua("survival.nextPoll==tick+95")=="true","travel shortened a failed queue backoff"
  else:
    doAssert pendingQueries()==1,"travel/emergency first observation waited past five ticks"
    for _ in 1..5:step()
    doAssert pendingQueries()==1,"pending survival observation duplicated"
  echo "Bounded actual survival query cadence passed: ",scenario
  policy.shutdown();quit(0)
discard lua("tasks.cancel();survival.poll=function() end;survival.guard=function() end;scenario='"&scenario&"'")
discard lua("""
memory.set('__job',nil)
memory.set('other_receipt',{id=34,status='blocked',recipient='other-owner',count=4,retryClock=999999,original={raw_iron=2}})
memory.set('retreat_ticks',0)
jobs.shouldInterrupt=function() return scenario=='owner-stop' end
jobs.register('emergency_fixture',function(payload)
 assert(payload.id==41 and payload.recipient=='owner')
 survival.active=scenario~='ordinary'
 reloadRequested=scenario~='no-reload'
 if scenario=='pending' then jobs.intent({kind='retained transfer intent'}) end
 for i=1,8 do
  jobs.checkpoint({phase='synthetic emergency interval'})
  memory.set('retreat_ticks',i)
  coroutine.yield()
 end
 survival.active=false
 if scenario=='pending' then jobs.intent(nil) end
 memory.set('emergency_finished',true)
 jobs.checkpoint({phase='ordinary request resumes'})
 memory.set('domain_finished',true)
 return true
end)
update=function()
 if not memory.get('started') then memory.set('started',true);jobs.start('emergency_fixture',{id=41,recipient='owner'}) end
 tasks.step()
end
on_task_done=function(_,ok) memory.set('finished',ok) end
""")
for _ in 0..<20:
  step()
  if lua("jobs.paused")=="true" or lua("memory.get('finished') or false")=="true":break
let state=lua("'progress='..memory.get('retreat_ticks')..';paused='..tostring(jobs.paused)..';active='..tostring(survival.active)..';finished='..tostring(memory.get('finished'))")
echo scenario,": ",state
case scenario
of "ordinary","owner-stop":
  doAssert lua("jobs.paused and memory.get('retreat_ticks')==0")=="true","ordinary reload/owner interruption no longer parks promptly"
  if scenario=="owner-stop":
    discard lua("tasks.cancel()")
    doAssert lua("not survival.active and not jobs.paused and tasks.current()==nil")=="true","owner cancellation left emergency active"
of "emergency","pending":
  doAssert lua("jobs.paused and memory.get('retreat_ticks')==8 and memory.get('emergency_finished') and not survival.active")=="true",
    "reload parked the urgent interval before recovery finished: "&state
  doAssert lua("local j=memory.get('__job');return j.payload.id==41 and j.payload.recipient=='owner' and j.pending==nil and next(j.temporary)==nil and next(j.excavations)==nil")=="true","owned checkpoint/payload/custody changed"
of "no-reload":
  doAssert lua("memory.get('finished')==true and memory.get('retreat_ticks')==8 and not jobs.paused and not survival.active")=="true"
else:doAssert false
doAssert lua("local r=memory.get('other_receipt');return r.id==34 and r.status=='blocked' and r.count==4 and r.retryClock==999999 and r.original.raw_iron==2 and r.recipient=='other-owner'")=="true","other private request mutated"
policy.shutdown()
