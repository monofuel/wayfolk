import
  std/[json, os, strutils],
  bridge, policy, decide, observations, chattools

const
  Alice="11111111-1111-1111-1111-111111111111"
  Bob="22222222-2222-2222-2222-222222222222"
  Recipes=staticRead("craft_recipes.lua")
  Fixture=staticRead("craft_fixture.lua")

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
  ticks:int64

let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the production policy with a deterministic game snapshot.
  inc ticks
  world.write(HeaderTick,ticks)
  policy.tick(world,actions)

proc lua(code:string):string =
  ## Evaluate fixture setup and fail on a protected Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result

proc check(code,expected:string) =
  ## Check observable outputs and persistent procedure state.
  let actual=lua(code)
  doAssert actual==expected,code & " => " & actual

proc intent(choice,details:string) =
  ## Deliver a classified owned request through the actual event callbacks.
  let text=if choice=="learn_craft_skill":"learn a named routine" elif choice=="run_craft_skill":"repeat a routine" else:"list your learned routines"
  heard(42,"Alice",text,Alice)
  step()
  let key=lua("memory.get('pending_chats')[1].key")
  deliverDecision(Decision(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
  step()
  deliverDecision(Decision(folk:"Probe",key:key,choice:choice,payload:payloadFromJson(details)))
  step()

proc until(code:string) =
  ## Run a real resumable request until its observable condition is reached.
  for _ in 0..<4000:
    if lua(code)=="true": return
    step()
  doAssert false,code & ": " & lua("local r=memory.get('requests')[1]; return tostring(r.status)..':'..tostring(r.error)")

let schemaJob=DecisionJob(folk:"Probe",itemSlots:4,nameField:true,options: @[("learn_craft_skill","learn")])
let schema=parseJson(requestBody("local","none",schemaJob))["response_format"]["json_schema"]["schema"]
doAssert schema["required"]== %*["choice","items","name"]
doAssert parseJson(schemaJob.parseDecision("""{"choice":"learn_craft_skill","items":[],"name":"Travel Kit"}""").details)["name"].getStr=="Travel Kit"
try:
  discard schemaJob.parseDecision("""{"choice":"learn_craft_skill","items":[]}""")
  doAssert false,"missing routine name was accepted"
except ValueError: discard
putEnv("WAYFOLK_LLM_BASE_URL","http://127.0.0.1:9/v1")
decide.start()
decide.requestQuiescence()
while not decide.quiescent(): sleep(1)
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosY,64.0)
world.write(folkSlot(0)+FolkOnGround,1'u8)
setNames(1,"minecraft:air\nminecraft:compass\nminecraft:clock\nminecraft:iron_ingot\nminecraft:gold_ingot\nminecraft:redstone\nminecraft:torch")
policy.start("")
addFolk("Probe",7)
step()
discard lua("productionUpdate=update; update=function() end; decide=function() return true end")
discard lua(Recipes)
discard lua("inventory={{slot=0,item='torch',count=4}}; chests={metals={x=1,y=64,z=1,items={iron_ingot=3,gold_ingot=4,redstone=2}},tools={x=3,y=64,z=1,items={}}}")
discard lua(Fixture)
intent("learn_craft_skill","""{"name":"Travel Kit","items":[{"item":"compass","count":1},{"item":"clock","count":1}]}""")
check("memory.get('craft_skills')==nil","true")
discard lua("update=productionUpdate")
until("memory.get('requests')[1].status=='blocked'")
check("memory.get('craft_skills')==nil","true")
check("chests.tools.items.clock","1")
discard lua("chests.metals.items.iron_ingot=4; local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r)")
until("memory.get('requests')[1].status=='done'")
check("local s=memory.get('craft_skills')[1]; return s.name..':'..s.version..':'..s.successes","Travel Kit:1:1")
check("chests.tools.items.compass..chests.tools.items.clock..':'..countItem('^torch$')","11:4")
check("memory.get('craft_skills')[1].outputs[1].delivered==nil","true")

requestCheckpoint()
step()
let snapshot=policy.exportState()
policy.shutdown()
policy.importState(snapshot)
while not restoreStep(): discard
check("memory.get('craft_skills')[1].name","Travel Kit")
discard lua("productionUpdate=update; update=function() end; decide=function() return true end")
discard lua(Recipes)
discard lua("inventory={{slot=0,item='torch',count=4}}; chests={metals={x=1,y=64,z=1,items={iron_ingot=4,gold_ingot=4,redstone=2}},tools={x=3,y=64,z=1,items={compass=1,clock=1}}}")
discard lua(Fixture)
intent("run_craft_skill","""{"name":"travel_kit","items":[]}""")
check("memory.get('requests')[1].status..':'..memory.get('requests')[2].outputs[1].delivered","done:0")
discard lua("update=productionUpdate")
until("memory.get('requests')[2].status=='done'")
check("memory.get('craft_skills')[1].successes","2")
check("chests.tools.items.compass..chests.tools.items.clock..':'..#crafts..':'..countItem('^torch$')","22:2:4")
discard lua("update=function() end; crafts={}")
intent("run_craft_skill","""{"name":"travel kit","items":[]}""")
discard lua("update=productionUpdate")
until("memory.get('requests')[3].status=='blocked'")
check("memory.get('craft_skills')[1].successes..':'..#crafts","2:0")
check("memory.get('requests')[3].outputs[1].delivered..memory.get('requests')[3].outputs[2].delivered","00")
discard lua("chests.metals.items={iron_ingot=4,gold_ingot=4,redstone=2}; local r=memory.get('requests'); r[3].retryAt=0; memory.set('requests',r)")
until("memory.get('requests')[3].status=='done'")
check("memory.get('craft_skills')[1].successes..':'..#crafts","3:2")
check("chests.tools.items.compass..chests.tools.items.clock","33")

discard lua("update=function() end")
check("local s,e=crafting.newSkill('Travel Kit',{},'" & Bob & "','Bob',false); return tostring(s)..':'..e",
  "nil:only the player who taught that routine can replace it")
discard lua("local s=assert(crafting.newSkill('Hidden Kit',{{item='compass',count=1}},'" & Alice & "','Alice',true)); assert(crafting.completeSkill({id=99,skill=s,learnSkill=true,outputs={{item='compass',count=1,delivered=1}}}))")
check("#crafting.visibleSkills('" & Alice & "',true)..':'..#crafting.visibleSkills('" & Alice & "',false)..':'..#crafting.visibleSkills('" & Bob & "',true)","2:1:1")
let memory= %*{"craft_skills":[{"name":"shared","scope":"shared"},{"name":"ALICE_PRIVATE","scope":"private","owner":Alice},{"name":"BOB_PRIVATE","scope":"private","owner":Bob}]}
let publicRead=beginObservation(ToolRequest(name:"inspect_self",arguments:"{}"),memory,%*[],%*{},0)
doAssert "PRIVATE" notin $publicRead.context
let privateRead=beginObservation(ToolRequest(name:"inspect_self",arguments:"{}",recipient:Alice),memory,%*[],%*{},0)
doAssert "ALICE_PRIVATE" in $privateRead.context and "BOB_PRIVATE" notin $privateRead.context
policy.shutdown()
decide.requestStop()
while not decide.stopped(): sleep(1)
decide.shutdown()
