import
  std/[strutils],
  bridge, policy, decide

const Alice="11111111-1111-1111-1111-111111111111"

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
  deliverDecision(Decision(folk:"Probe",key:key,choice:"activity"))
  step()
  result=lua("said")

world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,71.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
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
discard lua("memory.set('__job',nil); memory.set('pending_chats',{{key='intent:failed',sender='Alice',text='craft a private kit',recipient='"&Alice&"',suspended=true,stage='action',invalidAnswers=3}})")
let privateFailed=ask(true)
doAssert "couldn't finish interpreting 1 earlier message" in privateFailed and "hasn't started" in privateFailed,privateFailed
let publicFailed=ask()
doAssert "earlier message" notin publicFailed and "private kit" notin publicFailed,publicFailed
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
doAssert ask()==partial,"repeated activity questions changed or replayed historical delivery"
policy.shutdown()
