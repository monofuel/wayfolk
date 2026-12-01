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
  ## Test retained human wording and held-out placement/crafting on the real clients.
  doAssert paramCount()==1
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  world.write(folkSlot(0)+FolkPosY,69.0)
  world.write(HeaderPlayerCount,1'i32)
  world.write(playerSlot(0)+PlayerEntityId,42'i32)
  world.write(playerSlot(0)+PlayerPosX,11.5)
  world.write(playerSlot(0)+PlayerPosY,69.0)
  world.write(playerSlot(0)+PlayerPosZ,13.5)
  policy.start(paramStr(1))
  defer: policy.shutdown()
  decide.start()
  defer:
    decide.requestStop()
    while not decide.stopped(): sleep(10)
    decide.shutdown()
  setNames(1,"minecraft:air\nminecraft:chest\nminecraft:oak_planks")
  addFolk(Probe,7)
  step()
  discard lua("memory.set('display_name','Wayfarer'); update=function() end; decide=function(key,instructions,options,state,settings) memory.set('captured_decision',{key=key,instructions=instructions,options=options,state=state,settings=settings or {}}); return true end; say=function(message) memory.set('probe_said',message) end; reply=function(instructions,message) memory.set('probe_reply',message) end")
  var failures:seq[string]
  for (message,expected) in [
      ("Please make 2 regular chests side by side here in the room by the cave entrance for a double chest. thank you wayfarer","place_chests"),
      ("Could you put a double chest beside the crafting table here, using the chests we already have?","place_chests"),
      ("Please craft two chests and put the finished items in shared storage.","craft")]:
    discard lua("memory.set('requests',nil);memory.set('pending_chats',nil);memory.set('probe_said',nil)")
    heard(42,"monofuel",message,"42608fe9-04b1-4a05-a918-dcf0f792ae1a")
    step()
    let route=captured().answer()
    deliverDecision(route)
    step()
    if route.choice!="task":
      failures.add message & ": route=" & route.choice
      continue
    let action=captured().answer()
    deliverDecision(action)
    step()
    let result=lua("local r=(memory.get('requests') or {})[1];return r and (r.kind..':'..tostring(r.count or (r.outputs and r.outputs[1].count))) or 'none'")
    echo $(%*{"provenance":"isolated normal-client language check; no main-world request",
      "input":message,"action":action.choice,"details":action.details,"actual_request":result,"expected":expected & ":2"})
    if result!=expected & ":2": failures.add message & ": " & result
  doAssert failures.len==0,failures.join("\n")
main()
