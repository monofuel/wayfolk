import
  std/[os, strutils, tempfiles],
  bridge, policy, fixture_action

const Alice="11111111-1111-1111-1111-111111111111"

doAssert paramCount()==1,"provide the frozen four-file Lua candidate"
let runtime=createTempDir("wayfolk-activity-restart-","")
for name in ["lib.lua","skills.lua","build.lua","policy.lua"]:
  copyFile(paramStr(1)/name,runtime/name)

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the real policy dispatcher against an isolated snapshot.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)

proc lua(code:string):string =
  ## Inspect the production policy without bypassing its request handler.
  result=policy.evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result

proc ask(privateReply=false):string =
  ## Route an activity question through the normal queued decision callback.
  if privateReply: policy.heardPrivate("Probe",42,"Alice","What are you working on?",Alice)
  else: policy.heard(42,"Bob","What are you working on?","bob")
  step()
  let key=lua("captured")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"activity"))
  step()
  result=lua("said")

world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(runtime)
policy.addFolk("Probe",7)
step()
discard lua("update=function() end; decide=function(key) captured=key; return true end; say=function(message,key) said=message; saidKey=key end; reply=function() error('activity must not ask a model to invent work') end")
discard lua("memory.set('__job',{kind='request',payload={id=17},phase='moving'}); memory.set('requests',{{id=17,kind='craft',status='working',outputs={{item='chest',count=2,delivered=0}}},{id=18,kind='craft',status='queued',outputs={{item='furnace',count=1,delivered=0}}}})")
let busy=ask()
doAssert "working on 2 chests" in busy and "1 request queued" in busy,busy
doAssert "idle" notin busy and "not working" notin busy,busy
discard lua("memory.set('__job',nil); local r=memory.get('requests'); r[1].status='done'; r[1].outputs[1].delivered=2; r[2].status='done'; r[2].outputs[1].delivered=1; memory.set('requests',r)")
let done=ask()
doAssert "not working on anything" in done and "delivered" notin done,done
doAssert "queued" notin done and "haven't finished" notin done,done
discard lua("memory.set('__job',{kind='homestead',phase='moving'}); memory.set('active_chore','harvest_cane')")
let cane=ask()
doAssert "harvesting and storing mature sugar cane" in cane,cane
discard lua("memory.set('active_chore',nil); memory.set('requests',nil); memory.set('pending_chats',{{key='intent:kit',sender='Alice',text='craft a kit',stage='action',receivedAt=tick}})")
let interpreting=ask()
doAssert "checking our base supplies" in interpreting and "still interpreting 1 message" in interpreting,interpreting
doAssert "isn't accepted yet" in interpreting,interpreting
discard lua("memory.set('pending_chats',nil); memory.set('__job',{kind='request',payload={id=20}}); memory.set('requests',{{id=20,kind='craft',status='working',recipient='"&Alice&"',outputs={{item='diamond',count=3,delivered=0}}}})")
let public=ask()
doAssert "private request" in public and "diamond" notin public,public
let private=ask(true)
doAssert "3 diamonds" in private,private
doAssert lua("saidKey").startsWith("intent:"),"reply lost its originating request context"
discard lua("memory.set('__job',nil); memory.set('requests',{{id=24,kind='craft',status='done',completionOrder=2,finishedAt=300,outputs={{item='chest',count=1,delivered=1},{item='diamond',count=2,delivered=0,unsupported='no fixed recipe'}}},{id=25,kind='craft',status='done',completionOrder=1,finishedAt=200,outputs={{item='furnace',count=1,delivered=1}}}})")
let partial=ask()
doAssert "not working on anything" in partial and "delivered" notin partial,partial
doAssert "chest" notin partial and "diamond" notin partial and "furnace" notin partial,partial

# Real retained uptime values span different server lifetimes. Legacy IDs
# establish acceptance order. Routine current-work answers must not repeat either.
discard lua("memory.set('requests',{{id=23,kind='craft',status='done',finishedAt=548026,outputs={{item='iron_sword',count=1,delivered=1}}},{id=24,kind='craft',status='done',finishedAt=331196,outputs={{item='paper',count=30,delivered=30}}}})")
let legacy=ask()
doAssert "delivered" notin legacy and "paper" notin legacy and "sword" notin legacy,legacy
doAssert lua("memory.get('requests')[1].finishedAt")=="548026"
doAssert lua("memory.get('requests')[2].completionOrder")=="nil","legacy receipts were assigned invented completion times"

proc finishReceipt(id:int, item:string,missingDestination=false) =
  ## Resume a saved fully delivered fixture through the production request job.
  let destination=if missingDestination:"" else:",destination={x=0,y=71,z=0}"
  discard lua("tasks.cancel(); memory.set('__job',nil); local r=memory.get('requests') or {}; r[#r+1]={id=" & $id & ",kind='craft',sender='Alice',status='queued',outputs={{item='" & item & "',count=1,delivered=1" & destination & "}}}; memory.set('requests',r); jobs.start('request',{id=" & $id & "}); update=function() tasks.step() end")
  for _ in 0..<30:
    step()
    if lua("local r=memory.get('requests'); return r[#r].status")=="done": return
    while policy.pendingLogs()>0:
      let line=policy.takeLog()
      if "task failed: request" in line:
        doAssert missingDestination and "nil value" in line,line
        stderr.writeLine("retained missing-destination fixture diagnosis: " & line)
        return
  doAssert false,"production request did not commit its completion receipt"

ticks=600_000
discard lua("memory.set('requests',nil); memory.set('request_completion_sequence',nil)")
finishReceipt(30,"chest",true)
doAssert lua("memory.get('requests')[1].status")=="blocked","failed receipt must remain recoverable, not falsely working or done"
doAssert lua("memory.get('requests')[1].id")=="30"
doAssert lua("memory.get('requests')[1].failures")=="1","failed receipt was counted more than once"
doAssert lua("memory.get('requests')[1].retryAt>tick")=="true","failed receipt lost its retry cooldown"
doAssert lua("memory.get('requests')[1].outputs[1].delivered")=="1","failure discarded the existing delivered receipt"
doAssert lua("local r=memory.get('requests')[1]; return r.status=='blocked' and r.failures==1 and r.retryAt-r.blockedAt==1200 and r.outputs[1].delivered==1 and r.outputs[1].destination==nil")=="true", "failed fixture lost its retained output, blocker or bounded retry"
doAssert lua("local r=memory.get('requests')[1]; return r.finishedAt==nil and r.completionOrder==nil and r.notice:find('paused it with its progress kept',1,true)~=nil")=="true", "failed fixture claimed completion instead of a truthful paused notice"
doAssert lua("memory.get('request_completion_sequence')")=="nil","failed fixture recorded a completion"
discard lua("memory.set('requests',nil)")
finishReceipt(32,"chest")
doAssert lua("memory.get('requests')[1].completionOrder")=="1"
let oldFinished=lua("memory.get('requests')[1].finishedAt")
policy.requestCheckpoint()
step()
let snapshot=policy.exportState()
policy.shutdown()
policy.importState(snapshot)
while not policy.restoreStep(): discard
ticks=100
step()
discard lua("tasks.cancel(); memory.set('__job',nil); update=function() end; decide=function(key) captured=key; return true end; say=function(message,key) said=message; saidKey=key end; reply=function() error('activity must remain local') end")
doAssert lua("memory.get('request_completion_sequence')")=="1"
doAssert lua("memory.get('requests')[1].finishedAt")==oldFinished
finishReceipt(31,"furnace")
doAssert lua("memory.get('requests')[2].completionOrder")=="2","completion used acceptance ID or reset uptime"
let afterRestart=ask()
doAssert "delivered" notin afterRestart and "furnace" notin afterRestart and "chest" notin afterRestart,afterRestart

# Re-running an already terminal request must not create another completion.
discard lua("jobs.start('request',{id=31})")
for _ in 0..<4: step()
doAssert lua("memory.get('request_completion_sequence')")=="2"
discard lua("memory.set('requests',nil)")
finishReceipt(33,"book")
doAssert lua("memory.get('requests')[1].completionOrder")=="3","evicting terminal requests reset the durable sequence"

# A paused background checkpoint remains resumable, but must not be described
# as current physical work after the ordinary stop decision.
discard lua("update=function() end; memory.set('__job',{kind='homestead',phase='moving'}); memory.set('active_chore','farm')")
policy.heard(42,"Bob","Stop and wait here, please.","bob")
step()
let stopKey=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey,choice:"stay"))
step()
let stopped=ask()
doAssert "I'm waiting here." in stopped and "tending" notin stopped,stopped
doAssert lua("memory.get('__job').kind")=="homestead","stop status destroyed the resumable background checkpoint"
policy.shutdown()
removeDir(runtime)
