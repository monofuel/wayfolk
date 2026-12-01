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

proc interpret(initial:DecisionJob):Decision =
  ## Deliver real answers and exercise the production retry with its retained message.
  var job=initial
  for attempt in 0..<4:
    result=job.answer()
    deliverDecision(result)
    step()
    let key=job.key.replace("chat_route:","intent:")
    let retry=lua("for _,c in ipairs(memory.get('pending_chats') or {}) do if c.key=='"&key&"' then return c.validationError~=nil and not c.suspended end end; return false")=="true"
    if not retry:
      doAssert result.error=="",result.error
      return
    echo $(%*{"event":"interpretation_retry","key":key,"attempt":attempt+1,"reason":lua("return memory.get('pending_chats')[1].validationError")})
    for _ in 0..<25: step()
    discard lua("productionUpdate()")
    job=captured()
    doAssert job.key==initial.key,"retry changed the original interpretation key"
  raise newException(ValueError,"interpretation did not recover within the production retry bound")

proc main() =
  ## Check ordinary quantities and explicit named-routine intents independently.
  doAssert paramCount()==1,"Usage: test_ordinary_intents_live INSTALLED_LUA_DIRECTORY"
  let scratch=getTempDir()/"wayfolk-ordinary-intents"/"lua"
  createDir(scratch)
  for name in ["lib.lua","skills.lua","build.lua","policy.lua"]: copyFile(paramStr(1)/name,scratch/name)
  world.write(HeaderFolkCount,1'i32)
  world.write(folkSlot(0)+FolkEntityId,7'i32)
  world.write(folkSlot(0)+FolkOnGround,1'u8)
  world.write(folkSlot(0)+FolkPosY,71.0)
  world.write(HeaderPlayerCount,1'i32)
  world.write(playerSlot(0)+PlayerEntityId,42'i32)
  world.write(playerSlot(0)+PlayerPosX,-8.5)
  world.write(playerSlot(0)+PlayerPosY,71.0)
  world.write(playerSlot(0)+PlayerPosZ,19.5)
  setNames(1,"minecraft:air\nminecraft:iron_hoe\nminecraft:stone_shovel\nminecraft:chest\nminecraft:furnace\nminecraft:torch\nminecraft:iron_pickaxe\nminecraft:oak_sign\nminecraft:clock\nminecraft:stone_axe\nminecraft:ladder")
  policy.start(scratch)
  defer: policy.shutdown()
  decide.start()
  defer:
    decide.requestStop()
    while not decide.stopped(): sleep(10)
    decide.shutdown()
  addFolk(Probe,7)
  step()
  discard lua("memory.set('farm',{x0=12,x1=14,z0=12,z1=14,floorY=70}); memory.set('sugar_cane_patch',{cells={{x=16,y=71,z=0},{x=17,y=71,z=0},{x=18,y=71,z=0}}})")
  discard lua("nativeDecide=decide; productionUpdate=update; say=function(message) memory.set('probe_said',message) end; update=function() end; decide=function(key,instructions,options,state,settings) memory.set('captured_decision',{key=key,instructions=instructions,options=options,state=state,settings=settings or {}}); return true end")
  let filter=getEnv("WAYFOLK_INTENT_FILTER")
  for (text,expected,item,count) in [
      ("can you build a road to the new building you made?","build_road","",0),
      ("Please make a road connecting the base to the original materials store","build_road","",0),
      ("would you kindly make a new storage building here?","build_storage","",0),
      ("can you please craft 2 iron hoes?","craft_items","iron_hoe",2),
      ("make me three stone shovels","craft_items","stone_shovel",3),
      ("Please craft eight torches","craft_items","torch",8),
      ("Please craft two iron pickaxes","craft_items","iron_pickaxe",2),
      ("Please make a kit with two chests and a furnace.","craft_items","chest",2),
      ("Please craft a supply kit: two chests, four oak signs and two stone shovels.","craft_items","oak_sign",4),
      ("We need a chest and three stone axes for the workshop, please make those.","craft_items","stone_axe",3),
      ("can you come here please?","come","",0),
      ("can you please tend the farm?","maintain_base","",0),
      ("please tend to the farm","maintain_base","",0),
      ("Would you come over to me?","come","",0),
      ("Can you meet me here?","come","",0),
      ("Please walk to my location","come","",0),
      ("Head this way please","come","",0),
      ("Please follow me around the base","follow","",0),
      ("Stay right here while I get supplies","stay","",0),
      ("[Isolated doorway rehearsal] Stop and wait here, please.","stay","",0),
      ("Could you stop and wait here for a moment?","stay","",0),
      ("Please pause over here while I get supplies.","stay","",0),
      ("Please follow me over here.","follow","",0),
      ("Stop working for a moment","stay","",0),
      ("Take a break","stay","",0),
      ("Would you make three stone shovels for us?","craft_items","stone_shovel",3),
      ("Could we have two chests and a furnace?","craft_items","chest",2),
      ("Harvest the mature wheat and replant it","maintain_base","",0),
      ("Please harvest the sugar cane without cutting the roots","maintain_base","",0),
      ("Please plant supplied sugar cane beside the water","plant_sugar_cane","",0),
      ("Organize the chests and keep the base supplied","maintain_base","",0),
      ("Please gather some wood from trees and bring it home","gather_wood","",0),
      ("Please build a flying redstone machine","unsupported_request","",0),
      ("Please find wild sugar cane","unsupported_request","",0),
      ("Can you craft something for me?","craft_items","",0),
      ("List your learned crafting routines.","list_craft_skills","",0),
      ("Learn a routine named Shed Kit: two chests and one furnace.","learn_craft_skill","chest",2),
      ("Repeat Shed Kit","run_craft_skill","",0)]:
    if filter!="" and not text.toLowerAscii.contains(filter.toLowerAscii): continue
    discard lua("tasks.cancel(); memory.set('__job',nil); memory.set('job',nil); memory.set('pending_chats',nil); memory.set('captured_decision',nil); memory.set('requests',nil)")
    if expected=="build_road":
      discard lua("memory.set('settlement',{schema=1,buildings={home={purpose='original home',state='existing',entrance={x=4,y=71,z=0}},storage_shed={purpose='original materials store',state='complete',entrance={x=19,y=71,z=0}},requested_store_12={state='complete',purpose='new storage shed',entrance={x=-1,y=70,z=24}}},roads={}}); memory.set('last_public_construction','requested_store_12')")
    if expected=="run_craft_skill":
      discard lua("memory.set('craft_skills',{{name='Shed Kit',scope='shared',owner='42608fe9-04b1-4a05-a918-dcf0f792ae1a',version=1,successes=1,outputs={{item='chest',count=2},{item='furnace',count=1}}}})")
    heard(42,"monofuel",text,"42608fe9-04b1-4a05-a918-dcf0f792ae1a")
    step()
    let route=captured().interpret()
    let verified=route.choice
    doAssert verified=="task",text & ": verified route=" & verified
    let job=captured()
    doAssert parseJson(requestBody("local","none",job))["max_tokens"].getInt>=32768
    let response=job.interpret()
    doAssert response.choice==expected,text & ": " & response.choice
    let rawDetails=if response.details=="":newJObject() else:parseJson(response.details)
    if expected=="build_road":
      let destination=if "original materials store" in text: "storage_shed" else: "requested_store_12"
      doAssert lua("local r=memory.get('requests'); return r and #r==1 and r[1].kind=='road' and r[1].destination=='"&destination&"'")=="true","road request was not accepted for the requested building"
    if expected=="plant_sugar_cane":
      doAssert lua("local r=memory.get('requests'); return r and #r==1 and r[1].kind=='sugar_cane'")=="true","planting did not queue its actual supported task"
    var details=rawDetails.copy()
    if item!="":
      let requests=policy.exportState()["folks"][0]["memory"]{"requests"}
      doAssert not requests.isNil and requests.kind==JArray and requests.len==1,
        text & ": request was not accepted; reply=" & lua("memory.get('probe_said') or ''") & "; raw=" & $rawDetails
      details["items"]=requests[0]["outputs"]
    if text=="Can you craft something for me?":
      doAssert "which item" in lua("memory.get('probe_said') or ''").toLowerAscii,"ambiguous craft did not ask which item"
    if item!="":
      var found=false
      for entry in details["items"]:
        if entry["item"].getStr==item and entry["count"].getInt==count: found=true
      doAssert found,text & ": " & $details
    if "furnace" in text:
      var furnace=false
      for entry in details["items"]:
        if entry["item"].getStr=="furnace" and entry["count"].getInt==1: furnace=true
      doAssert furnace,text & ": missing second requested output"
    echo $(%*{"text":text,"route":route.choice,"verified_route":verified,"choice":response.choice,"rawDetails":rawDetails,"acceptedDetails":details})

  if filter!="": return

  for (text,expected) in [
      ("What are you doing?","activity"),
      ("Are you busy, or is anything queued?","activity"),
      ("How is the job going?","activity"),
      ("Have you finished my request?","status"),
      ("How would I craft a clock? Only tell me the recipe.","status"),
      ("How much sugarcane do we have in chests?","status"),
      ("Do we have fourteen sugar cane stored?","status"),
      ("Is any sugar cane ready to harvest?","status"),
      ("Where did you put the iron hoes?","status"),
      ("Thanks, that helped!","chat"),
      ("I'm going to farm for a bit","chat")]:
    discard lua("tasks.cancel(); memory.set('__job',nil); memory.set('job',nil); memory.set('pending_chats',nil)")
    heard(42,"monofuel",text,"42608fe9-04b1-4a05-a918-dcf0f792ae1a")
    step()
    let route=captured().answer()
    deliverDecision(route)
    step()
    let chosen=if route.choice=="idle":"chat" else:route.choice
    doAssert chosen==expected,text & ": verified route=" & chosen
    echo $(%*{"text":text,"route":route.choice,"verified_route":chosen})

  # Exercise the actual Lua-to-Nim decision binding and native result delivery,
  # rather than only submitting a captured prompt to the model worker.
  discard lua("decide=nativeDecide; memory.set('pending_chats',nil); local original=on_decision; on_decision=function(key,choice,details) if key:match('^intent:') then memory.set('bound_choice',choice) end return original(key,choice,details) end")
  for text in ["can you please tend the farm?","please tend to the farm"]:
    discard lua("memory.set('bound_choice',nil)")
    heard(42,"monofuel",text,"42608fe9-04b1-4a05-a918-dcf0f792ae1a")
    let deadline=getMonoTime()+initDuration(seconds=150)
    while getMonoTime()<deadline and lua("memory.get('bound_choice') or ''")=="":
      step()
      sleep(10)
    let choice=lua("memory.get('bound_choice') or ''")
    doAssert choice=="maintain_base",text & ": bound choice=" & choice
    echo $(%*{"text":text,"native_binding_choice":choice})

when isMainModule: main()
