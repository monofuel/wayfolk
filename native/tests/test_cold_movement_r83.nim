## Normal heard/decision dispatcher, then actual native export/import/firstUpdate.
## No physical movement or real-human acceptance is claimed by this fixture.
import std/[os, osproc, strutils], bridge, policy, fixture_action
if paramCount()==0:
  for name in ["stay","come","follow","idle","legacy"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    if code!=0:quit(code)
  quit(0)
const Actor="11111111-1111-1111-1111-111111111111"
const Stubs="""
decide=function() return true end
say=function() end
notifyRequester=function() end
reply=function() error('no model reply permitted') end
survival.poll=function() end
survival.guard=function() end
survival.needsCare=function() return false end
survival.threat=function() return nil end
homeStarts=0;movementStarts=0
jobs.register('homestead',function()
 homeStarts=homeStarts+1
 while true do jobs.checkpoint({phase='resting'});coroutine.yield() end
end)
jobs.register('approach_player',function()
 movementStarts=movementStarts+1
 while true do jobs.checkpoint({phase='approaching the requested player'});coroutine.yield() end
end)
"""
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc ask(text,choice:string) =
  ## Deliver the movement request and inject its chosen action for the recovery case.
  heard(42,"Alice",text,Actor);step()
  let key=lua("local c=memory.get('pending_chats');return c[#c].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:choice,payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,71.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosX,14.5)
w.write(playerSlot(0)+PlayerPosY,71.0)
w.write(playerSlot(0)+PlayerPosZ,14.5)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
discard lua(Stubs)
ask("Please maintain the shared base.","maintain_base")
doAssert lua("memory.get('job')=='homestead' and homeStarts==1 and tasks.current()=='homestead'")=="true","ordinary upkeep did not start"
discard lua("memory.set('requests',{{id=77,kind='craft',status='parked',actor='other-owner',recipient='other-owner',count=2,outputs={{item='stick',count=2,delivered=0}}}})")
let scenario=paramStr(1)
if scenario in ["stay","come","follow"]:
  let utterance=if scenario=="stay":"Stop and wait here." elif scenario=="come":"Come to me." else:"Follow me."
  ask(utterance,scenario)
  doAssert lua("memory.get('mode')")==scenario,"ordinary movement instruction was not applied"
elif scenario=="legacy":
  discard lua("tasks.cancel();memory.set('mode','working')")
let route=lua("local r=memory.get('movement_request') or {};return tostring(r.actor)..'|'..tostring(r.recipient)..'|'..tostring(r.stopSequence)")
requestCheckpoint()
for unused in 0..<20:
  if checkpointsReady():break
  step()
doAssert checkpointsReady(),"movement job did not reach its supported checkpoint"
let state=policy.exportState()
policy.shutdown();policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));policy.importState(state)
while not restoreStep():discard
discard lua(Stubs)
for unused in 0..<5:step()
echo scenario,": ",lua("return 'mode='..tostring(memory.get('mode'))..';homeStarts='..homeStarts..';movementStarts='..movementStarts..';task='..tostring(tasks.current())..';job='..tostring(memory.get('job'))")
if scenario in ["stay","come","follow"]:
  doAssert lua("memory.get('mode')")==scenario,"cold firstUpdate replaced the human's movement instruction"
  doAssert lua("homeStarts")=="0","cold restore restarted upkeep behind a human movement instruction"
  if scenario=="stay":doAssert lua("tasks.current()==nil")=="true","stop left a physical task running"
  else:doAssert lua("tasks.current()=='approach_player' and movementStarts==1")=="true","movement did not resume as its own work"
else:
  doAssert lua("memory.get('mode')=='idle' and homeStarts==1 and tasks.current()=='homestead'")=="true","ordinary or legacy upkeep no longer resumes"
doAssert lua("local r=memory.get('movement_request') or {};return tostring(r.actor)..'|'..tostring(r.recipient)..'|'..tostring(r.stopSequence)")==route,"movement actor/private route/stop sequence changed"
doAssert lua("local r=memory.get('requests')[1];return r.actor=='other-owner' and r.status=='parked' and r.outputs[1].count==2 and r.outputs[1].delivered==0 and memory.get('__transfer')==nil")=="true","other request or transfer custody changed"
echo "PASS ",scenario
policy.shutdown()
