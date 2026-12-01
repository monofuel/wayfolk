## Manual integration check: production installed prompts, router and model,
## with isolated native memory and no live Minecraft mutations.
import
  std/[json, monotimes, os, strutils, times],
  bridge, policy, decide, modelconfig

const Probe="IntentProbe"

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance only the isolated native snapshot.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)

proc lua(code:string):string =
  ## Configure isolated memory and fail on a protected Lua error.
  result=evalLua(Probe,code)
  doAssert not result.startsWith("error:"),result

proc captured():DecisionJob =
  ## Reconstruct the exact production decision captured before model submission.
  let value=policy.exportState()["folks"][0]["memory"]["captured_decision"]
  result=DecisionJob(folk:Probe,key:value["key"].getStr,instructions:value["instructions"].getStr,state:value["state"].getStr)
  for key,description in value["options"]: result.options.add (key,description.getStr)
  if value["settings"].kind==JObject:
    result.itemSlots=value["settings"]{"items"}.getInt
    result.nameField=value["settings"]{"name"}.getBool

proc answer(capturedJob:DecisionJob):Decision =
  ## Use the unchanged production model clients and budgets, without executing a job.
  var job=capturedJob
  let first=getEnv("WAYFOLK_INTENT_FIRST")
  if first!="":
    for i in 0..<job.options.len:
      if job.options[i].key==first:
        let option=job.options[i]
        job.options.delete(i)
        job.options.insert(option,0)
        break
  let started=getMonoTime()
  let route=job.key.startsWith("chat_route:")
  let endpoint=if route:getEnv("WAYFOLK_SYSTEMONE_BASE_URL",AzemBaseUrl) else:llmBaseUrl()
  let model=if route:getEnv("WAYFOLK_CHAT_ROUTE_MODEL","kev-4b") else:getEnv("WAYFOLK_DECIDE_MODEL",defaultLlmModel(endpoint))
  echo $(%*{"event":"model_start","at_utc":getTime().utc.format("yyyy-MM-dd HH:mm:ss"),"key":job.key,
    "configured_endpoint":endpoint,"configured_model":model,"intent_reasoning":intentReasoning(),
    "input":{"instructions":job.instructions,"state":job.state,"options":job.options,"itemSlots":job.itemSlots,"nameField":job.nameField}})
  decide.ask(job)
  let until=getMonoTime()+initDuration(seconds=150)
  while getMonoTime()<until:
    for response in decide.poll():
      if response.key==job.key:
        echo $(%*{"event":"model_finish","at_utc":getTime().utc.format("yyyy-MM-dd HH:mm:ss"),"key":job.key,
          "elapsed_ms":(getMonoTime()-started).inMilliseconds,"choice":response.choice,"details":response.details,"error":response.error})
        return response
    sleep(10)
  raise newException(IOError,"production intent request timed out")


proc main() =
  ## Exercise the production routing prompt/client and normal decision callback.
  doAssert paramCount()==1
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  world.write(folkSlot(0)+FolkPosY,71.0)
  policy.start(paramStr(1))
  defer: policy.shutdown()
  decide.start()
  defer:
    decide.requestStop()
    while not decide.stopped(): sleep(10)
    decide.shutdown()
  addFolk(Probe,7)
  step()
  discard lua("update=function() end; decide=function(key,instructions,options,state,settings) memory.set('captured_decision',{key=key,instructions=instructions,options=options,state=state,settings=settings or {}}); return true end; say=function(message) memory.set('probe_said',message) end; reply=function(instructions,message,_,observed) memory.set('probe_reply',{message=message,observed=observed or false}) end")
  discard lua("memory.set('__job',{kind='homestead',phase='moving'}); memory.set('active_chore','tools'); memory.set('requests',{{id=25,kind='craft',status='done',completionOrder=1,outputs={{item='iron_pickaxe',count=2,delivered=2}}}})")
  var failures:seq[string]
  for (message,expected) in [
      ("What are you doing right now?","activity"),
      ("Are you busy or is anything queued?","activity"),
      ("What did you finish most recently?","status"),
      ("Where did you put the two iron pickaxes?","status"),
      ("Does the bot do voice duplex?","chat"),
      ("Can you talk and listen at the same time?","chat"),
      ("Where is the mine? I want to mine.","status"),
      ("Where can I dig for iron? I'm planning to go mining.","status"),
      ("Please craft two iron pickaxes for me.","task"),
      ("Good bot!","chat")]:
    discard lua("memory.set('probe_said',nil); memory.set('probe_reply',nil)")
    heard(42,"monofuel",message,"42608fe9-04b1-4a05-a918-dcf0f792ae1a")
    step()
    let job=captured()
    doAssert job.key.startsWith("chat_route:")
    let response=job.answer()
    deliverDecision(response)
    step()
    let said=lua("memory.get('probe_said') or ''")
    echo $(%*{"input":message,"route":response.choice,"expected":expected,"said":said,
      "requests":lua("#memory.get('requests')"),"pending":lua("#(memory.get('pending_chats') or {})")})
    if response.error!="" or response.choice!=expected: failures.add message & ": " & response.choice & " " & response.error
    doAssert "delivered" notin said and "pickaxe" notin said,said
    doAssert lua("#memory.get('requests')")=="1"
    doAssert lua("#(memory.get('pending_chats') or {})")==(if response.choice=="task":"1" else:"0")
    if response.choice=="status": doAssert lua("memory.get('probe_reply').observed")=="true"
    # Task routing retains the original for its next action stage; this fixture
    # stops at routing and never accepts/executes a synthetic physical order.
    discard lua("memory.set('pending_chats',nil)")
  doAssert failures.len==0,failures.join("\n")

when isMainModule: main()
