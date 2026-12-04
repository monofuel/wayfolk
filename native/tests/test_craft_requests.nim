import
  std/[json, os, strutils],
  bridge, policy, decide

const
  Items = "minecraft:air\nminecraft:compass\nminecraft:clock\nminecraft:iron_ingot\nminecraft:gold_ingot\n" &
    "minecraft:redstone\nminecraft:torch\nminecraft:chest\nminecraft:spruce_planks\nminecraft:glass\n" &
    "minecraft:cake\nminecraft:milk_bucket\nminecraft:bucket\nminecraft:raw_gold\nminecraft:iron_hoe\nminecraft:furnace\n" &
    "minecraft:golden_carrot\nminecraft:bookshelf\nminecraft:oak_leaves\nminecraft:shears"
  Recipes = staticRead("craft_recipes.lua")
  Fixture = staticRead("craft_fixture.lua")
  CapacityFixture = staticRead("craft_capacity_fixture.lua")

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
  ticks: int64

let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)

proc step() =
  ## Advance the fake snapshot without a Minecraft process.
  inc ticks
  world.write(HeaderTick, ticks)
  policy.tick(world, actions)

proc check(code, expected: string) =
  ## Inspect observable state through the protected Lua interface.
  let actual = evalLua("Probe", code)
  if actual != expected:
    while policy.pendingLogs() > 0:
      echo policy.takeLog()
  doAssert actual == expected, code & " => " & actual

proc lua(code: string) =
  ## Run fixture Lua and fail on errors.
  let result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc intentKey(text: string): string =
  ## Route a human message to the action stage and return its decision key.
  heard(42, "monofuel", text)
  step()
  let key = evalLua("Probe", "memory.get('pending_chats')[#memory.get('pending_chats')].key")
  deliverDecision(Decision(folk: "Probe", key: key.replace("intent:", "chat_route:"), choice: "task"))
  step()
  key

proc runUntil(code: string, limit = 4000) =
  ## Step the production update until a Lua condition holds.
  for _ in 0 ..< limit:
    if evalLua("Probe", code) == "true": return
    step()
  doAssert false, "condition not reached: " & code & " / " &
    evalLua("Probe", "local r=memory.get('requests')[1]; return tostring(r and r.status)..' '..tostring(r and r.error)")

# Typed decision payloads are validated without trusting the model.
let job = DecisionJob(folk: "Probe", key: "intent:1", instructions: "fixture", state: "fixture",
  options: @[("craft_items", "craft"), ("idle", "chat")], itemSlots: 4)
let body = parseJson(requestBody("local", "low", job))
doAssert body["reasoning_effort"].getStr == "low"
doAssert body["max_tokens"].getInt >= 32768
doAssert body["response_format"]["json_schema"]["schema"]["required"] == %*["choice", "items", "reference_query"]
doAssert body["response_format"]["json_schema"]["schema"]["properties"]["items"]["maxItems"].getInt == 4
doAssert not body["response_format"]["json_schema"]["schema"]["properties"]["choice"].hasKey("enum")
doAssert body["response_format"]["json_schema"]["schema"]["properties"]["choice"]["maxLength"].getInt == 64
doAssert not parseJson(requestBody("local", "none", DecisionJob(options: @[("a", "b")])))["response_format"]["json_schema"]["schema"]["properties"].hasKey("items")
let parsed = job.parseDecision("""{"choice":"craft_items","items":[{"item":"minecraft:compass","count":1},{"item":"Clock!","count":1},{"item":"clock","count":99}]}""")
doAssert parsed.choice == "craft_items"
doAssert parseJson(parsed.details) == %*{"items": [{"item": "compass", "count": 1}], "malformed": 2}
try:
  discard job.parseDecision("""{"choice":"craft_items","items":[{"item":"compass","count":1}],"reference_query":"crafting"}""")
  doAssert false, "a provisional reference request was accepted as an action"
except ValueError: discard
var rejected = false
try: discard job.parseDecision("""{"choice":"craft_items"}""")
except ValueError: rejected = true
doAssert rejected, "missing items were accepted"
rejected=false
try: discard job.parseDecision("""{"choice":"list_craft_skills","items":[]}""")
except ValueError: rejected=true
doAssert rejected,"an action outside the offered menu was accepted"
delEnv("WAYFOLK_INTENT_REASONING")
delEnv("WAYFOLK_DECIDE_REASONING")
doAssert intentReasoning() == "none"
putEnv("WAYFOLK_INTENT_REASONING", "low")
doAssert intentReasoning() == "low"
delEnv("WAYFOLK_INTENT_REASONING")
putEnv("WAYFOLK_DECIDE_REASONING", "low")
doAssert intentReasoning() == "low"
putEnv("WAYFOLK_INTENT_REASONING", "medium")
doAssert intentReasoning() == "medium"
delEnv("WAYFOLK_INTENT_REASONING")
delEnv("WAYFOLK_DECIDE_REASONING")

putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:9/v1")
decide.start()
requestQuiescence()
while not decide.quiescent(): sleep(1)
decide.importState(%*{"jobs": [{"stop": false, "folk": "Probe", "key": "intent:old", "instructions": "",
  "state": "", "options": [], "generation": 1}], "results": [{"folk": "Probe", "key": "intent:old",
  "choice": "idle", "error": "", "generation": 1}]})
let restored = decide.exportState()
doAssert restored["jobs"][0]["itemSlots"].getInt == 0
doAssert not restored["jobs"][0]["structureField"].getBool
doAssert restored["results"][0]["details"].getStr == ""
decide.requestStop()
while not decide.stopped(): sleep(1)
decide.shutdown()

world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 64.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
setNames(1, Items)
policy.start("")
addFolk("Probe", 7)
step()
lua("productionUpdate=update; update=function() end; said={}; say=function(m) said[#said+1]=m end; decide=function() return true end")

# Quantity-bearing ordinary crafts never require a learned routine. A
# contradictory routine decision retains the message rather than answering it.
heard(42,"monofuel","Can you meet me here?")
step()
let meet=evalLua("Probe","memory.get('pending_chats')[1].key")
deliverDecision(Decision(folk:"Probe",key:meet.replace("intent:","chat_route:"),choice:"task"))
step()
check("memory.get('pending_chats')[1].stage","action")
check("memory.get('pending_chats')[1].text","Can you meet me here?")
lua("memory.set('pending_chats',nil); memory.set('mode','idle'); said={}")
lua("decide=function(key,instructions,options) offered=options; return true end")
let hoes=intentKey("can you please craft 2 iron hoes?")
check("offered.craft_items~=nil and offered.list_craft_skills==nil and offered.run_craft_skill==nil and offered.learn_craft_skill==nil","true")
deliverDecision(Decision(folk:"Probe",key:hoes,choice:"list_craft_skills",payload:payloadFromJson("""{"items":[],"name":""}""")))
step()
check("#memory.get('pending_chats')","1")
check("(not memory.get('requests') or #memory.get('requests')==0) and (not said[#said] or not said[#said]:find('named crafting routine',1,true))","true")
check("memory.get('pending_chats')[1].invalidAnswers","1")
check("memory.get('pending_chats')[1].validationError:find('ordinary item production',1,true)~=nil","true")
deliverDecision(Decision(folk:"Probe",key:hoes,choice:"craft_items",payload:payloadFromJson("""{"items":[{"item":"iron_hoe","count":2}],"name":""}""")))
step()
check("local r=memory.get('requests')[1]; return r.kind..':'..r.outputs[1].item..':'..r.outputs[1].count","craft:iron_hoe:2")
check("memory.get('craft_skills')==nil","true")
lua("memory.set('requests',nil); memory.set('pending_chats',nil); said={}; decide=function() return true end")
lua("decide=function(key,instructions,options,state) retryInstructions=instructions; retryState=state; return true end")
let malformedKit=intentKey("Please make a kit with two chests and a furnace.")
check("retryInstructions:find('learn_craft_skill',1,true)==nil","true")
deliverDecision(Decision(folk:"Probe",key:malformedKit,choice:"craft_items",payload:payloadFromJson("""{"items":[],"name":"two chests and a furnace"}""")))
step()
check("memory.get('pending_chats')[1].text","Please make a kit with two chests and a furnace.")
check("memory.get('requests')==nil","true")
for _ in 0..<25: step()
lua("productionUpdate()")
check("retryState:find('Previous answer rejected',1,true)~=nil and retryState:find('two chests and a furnace',1,true)~=nil","true")
deliverDecision(Decision(folk:"Probe",key:malformedKit,choice:"craft_items",payload:payloadFromJson("""{"items":[{"item":"chest","count":2},{"item":"furnace","count":1}],"name":""}""")))
step()
check("local r=memory.get('requests'); return #r==1 and r[1].outputs[1].count==2 and r[1].outputs[2].count==1 and r[1].source.key=='"&malformedKit&"'","true")
lua("tasks.cancel(); memory.set('__job',nil); memory.set('requests',nil); memory.set('pending_chats',nil); said={}")
let invalidKit=intentKey("craft two chests")
for _ in 0..<3:
  deliverDecision(Decision(folk:"Probe",key:invalidKit,error:"unoffered action",payload:payloadFromJson("""{"validation_error":"decision model selected an action that was not offered: learn_craft_skill"}""")))
  step()
check("memory.get('pending_chats')[1].suspended and memory.get('pending_chats')[1].text=='craft two chests'","true")
check("memory.get('requests')==nil and #said==1 and not said[1]:find('learn_craft_skill',1,true)","true")
lua("memory.set('pending_chats',nil); said={}; decide=function() return true end")
lua("decide=function(key,instructions,options) offered=options; return true end")
let kit=intentKey("please craft a kit with 3 chests")
check("offered.craft_items~=nil and offered.list_craft_skills==nil and offered.learn_craft_skill==nil","true")
deliverDecision(Decision(folk:"Probe",key:kit,choice:"craft_items",payload:payloadFromJson("""{"items":[{"item":"chest","count":3}],"name":""}""")))
step()
check("memory.get('requests')[1].outputs[1].count","3")
lua("memory.set('requests',nil); memory.set('pending_chats',nil); said={}; decide=function() return true end")

# Several requested outputs become one request tied to the original message.
check("local d={items={{item='chest',count=1},{item='furnace',count=1}}}; crafting.correctQuantities(d,'Learn a routine named Shed Kit: two chests and one furnace.'); return d.items[1].count..':'..d.items[2].count","2:1")
check("local d={items={{item='iron_hoe',count=1},{item='stone_shovel',count=1}}}; crafting.correctQuantities(d,'please craft twenty-two iron hoes and 3 stone shovels'); return d.items[1].count..':'..d.items[2].count","22:3")
check("local d={items={{item='chest',count=2}}}; crafting.correctQuantities(d,'one chest and another chest'); return d.items[1].count","2")
check("local d={items={{item='bookshelf',count=1}}}; crafting.correctQuantities(d,'please craft two bookshelves'); return d.items[1].count..':'..crafting.quantity('bookshelf',2)","2:2 bookshelves")
check("local d={items={{item='chest',count=1},{item='chest',count=1}}}; crafting.correctQuantities(d,'two chests'); return #d.items..':'..d.items[1].count","1:2")
check("local d={items={{item='chest',count=64}}}; crafting.correctQuantities(d,'100 chests'); return d.quantityRefusals[1]","chest")
check("local d={items={{item='chest',count=1}}}; crafting.correctQuantities(d,'zero chests'); return d.quantityRefusals[1]","chest")
check("local d={items={{item='golden_carrots',count=8},{item='iron_hoes',count=1},{item='torches',count=1}}}; crafting.correctQuantities(d,'one golden carrot, two iron hoes and four torches'); local out,unknown=crafting.requested(d); return #unknown..':'..out[1].item..':'..out[1].count..':'..out[2].count..':'..out[3].count","0:golden_carrot:1:2:4")
check("local out,unknown=crafting.requested({items={{item='bookshelves',count=2},{item='double_chests',count=1}}}); return #unknown..':'..out[1].item..':'..out[1].count..':'..out[2].item..':'..out[2].count","0:bookshelf:2:chest:2")
check("return crafting.canonical('minecraft:glass')..':'..crafting.canonical('oak_leaves')..':'..crafting.canonical('shears')","glass:oak_leaves:shears")
check("local d={items={{item='chests',count=1},{item='chest',count=1}}}; crafting.correctQuantities(d,'two chests'); return #d.items..':'..d.items[1].item..':'..d.items[1].count","1:chest:2")
check("local out,unknown=crafting.requested({items={{item='invented_gearboxes',count=2},{item='axes',count=1}}}); return #out..':'..#unknown","0:2")
lua("decide=function(key,instructions,options) offered=options; return true end")
let tend=intentKey("can you please tend the farm?")
check("offered.maintain_base~=nil and offered.remember_fact==nil and offered.come==nil","true")
deliverDecision(Decision(folk:"Probe",key:tend,choice:"remember_fact"))
step()
check("#memory.get('pending_chats')","1")
deliverDecision(Decision(folk:"Probe",key:tend,choice:"come"))
step()
check("#memory.get('pending_chats')","1")
deliverDecision(Decision(folk:"Probe",key:tend,choice:"maintain_base"))
step()
check("memory.get('job')","homestead")
check("said[#said]","I'll tend the existing farms and keep our shared base supplied.")
lua("tasks.cancel(); memory.set('__job',nil); memory.set('job',nil); memory.set('pending_chats',nil); said={}; decide=function() return true end")

let both = intentKey("could you make me a compass and a clock?")
deliverDecision(Decision(folk: "Probe", key: both, choice: "craft_items",
  payload: payloadFromJson("""{"items":[{"item":"compass","count":1},{"item":"clock","count":1}],"malformed":0}""")))
step()
check("#memory.get('requests')", "1")
check("local r=memory.get('requests')[1]; return r.kind..':'..r.outputs[1].item..r.outputs[1].count..':'..r.outputs[2].item..r.outputs[2].count", "craft:compass1:clock1")
check("memory.get('requests')[1].source.text", "could you make me a compass and a clock?")
check("memory.get('requests')[1].source.key", both)
check("said[#said]", "I'll craft a compass and a clock from our shared supplies and put them in the Tools chest.")

# Unregistered names, missing payloads, oversized merges and retired actions never queue work.
let watch = intentKey("make me a watch")
deliverDecision(Decision(folk: "Probe", key: watch, choice: "craft_items",
  payload: payloadFromJson("""{"items":[{"item":"watch","count":1}],"malformed":0}""")))
step()
check("said[#said]:find('watch',1,true)~=nil and said[#said]:find('Which item',1,true)~=nil", "true")
let empty = intentKey("craft something")
for _ in 0..<3:
  deliverDecision(Decision(folk:"Probe",key:empty,choice:"craft_items",payload:payloadFromJson("""{"items":[]}""")))
  step()
check("said[#said]", "monofuel, I couldn't reliably plan that task. I haven't started it; please rephrase it.")
check("memory.get('pending_chats')[1].suspended", "true")
lua("memory.set('pending_chats',nil)")
let many = intentKey("make 40 compasses and 40 more compasses")
deliverDecision(Decision(folk: "Probe", key: many, choice: "craft_items",
  payload: payloadFromJson("""{"items":[{"item":"compass","count":40},{"item":"compass","count":40}],"malformed":0}""")))
step()
check("said[#said]:find('at most 64',1,true)~=nil", "true")
let retired = intentKey("make me a clock")
deliverDecision(Decision(folk: "Probe", key: retired, choice: "craft_compass_and_clock"))
step()
check("#memory.get('requests')", "1")
check("#memory.get('pending_chats')", "1")

# Recipe planning uses server-confirmed candidates, tags, output counts and remainders.
lua(Recipes)
check("local p=crafting.choose(compass,1,{iron_ingot=3,redstone=1},'compass',true); return p.missing[1].label..p.missing[1].count", "iron ingot1")
check("local p=crafting.choose(compass,1,{iron_ingot=9,redstone=2},'compass',true); return p.recipe..p.use.iron_ingot..p.use.redstone..tostring(p.table)", "minecraft:compass41true")
check("local p=crafting.choose(chest,2,{spruce_planks=20},'chest',true); return p.use.spruce_planks..':'..p.batches", "16:2")
check("local p=crafting.choose(torch,6,{coal=1,charcoal=5,stick=4},'torch',true); return p.batches..':'..p.use.charcoal..':'..tostring(p.use.coal)", "2:2:nil")
check("local p=crafting.choose(cake,1,{milk_bucket=3,sugar=2,egg=1,wheat=3},'cake',true); return tostring(p.remainders.bucket)..#p.missing", "true0")
check("local p,why,permanent=crafting.choose(glass,1,{sand=4},'glass',true); return tostring(p)..why..tostring(permanent)", "nilis made by smelting, not at a crafting table" & "true")
check("local p=crafting.choose(legacyCompass,1,{iron_ingot=9,redstone=2},'compass',true); return tostring(p.incomplete)", "true")
check("return crafting.choose(twoRecipes,1,{iron_ingot=9,gold_ingot=9},'clock',true,'minecraft:clock_b').recipe", "minecraft:clock_b")

# The production job crafts exact recipes, preserves reservations and recovers delivery.
lua("""
local o=memory.get('requests')
memory.set('requests',{o[1]})
inventory={{slot=0,item='torch',count=4},{slot=1,item='redstone',count=1}}
chests={metals={x=1,y=64,z=1,items={iron_ingot=3,gold_ingot=4}},tools={x=3,y=64,z=1,items={},full=true}}
""")
lua(Fixture)
lua("update=productionUpdate")
runUntil("memory.get('requests')[1].status=='blocked'")
check("table.concat(crafts,',')", "minecraft:clock")
check("countItem('^torch$')..countItem('^clock$')..countItem('^compass$')", "410")
check("chests.metals.items.iron_ingot..chests.metals.items.gold_ingot", "30")
check("local m=memory.get('requests')[1].outputs[1].missing[1]; return m.label..m.count", "iron ingot1")
check("said[#said]:find('for a compass I still need iron ingot ×1',1,true)~=nil and said[#said]:find('torch',1,true)==nil", "true")
check("storage.reserved('clock')", "1")

lua("chests.metals.items.iron_ingot=4; chests.metals.items.redstone=1; local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r)")
runUntil("#crafts==2 and memory.get('requests')[1].status=='blocked'")
check("countItem('^compass$')..countItem('^clock$')..countItem('^torch$')..countItem('^iron_ingot$')..countItem('^redstone$')", "11400")
check("chests.metals.items.iron_ingot..chests.metals.items.redstone", "00")
check("memory.get('requests')[1].outputs[1].notice", "the Tools chest is missing, full or out of reach")
check("memory.get('requests')[1].outputs[1].recipe", "minecraft:compass")
let blockedNotice = evalLua("Probe", "said[#said]")
doAssert "compass" in blockedNotice and "clock" in blockedNotice and "torch" notin blockedNotice, blockedNotice

# Older saved orders retained only the total starting stock.
lua("local rows=memory.get('requests'); for _,o in ipairs(rows[1].outputs) do o.plainBaseline=nil end; memory.set('requests',rows)")
requestCheckpoint()
step()
let snapshot = policy.exportState()
policy.shutdown()
policy.importState(snapshot)
while not restoreStep(): discard
lua(Recipes)
lua("""
productionUpdate=update; update=function() end
inventory={{slot=0,item='torch',count=4},{slot=1,item='compass',count=1},{slot=2,item='clock',count=1}}
chests={metals={x=1,y=64,z=1,items={}},tools={x=3,y=64,z=1,items={}}}
""")
lua(Fixture)
check("memory.get('requests')[1].outputs[1].craftTarget..memory.get('requests')[1].outputs[2].craftTarget", "11")
lua("local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r); update=productionUpdate")
runUntil("memory.get('requests')[1].status=='done'")
check("#crafts", "0")
check("chests.tools.items.compass..chests.tools.items.clock", "11")
check("countItem('^compass$')..countItem('^clock$')..countItem('^torch$')", "004")
check("memory.get('requests')[1].outputs[1].delivered..memory.get('requests')[1].outputs[2].delivered", "11")
check("memory.get('__transfer')==nil", "true")
check("said[#said]", "monofuel, your compass and clock are in the Tools chest at 3, 64, 1.")
check("storage.reserved('compass')", "0")

# Tag labels keep their material family.
check("crafting.tagLabel('forge:ingots/iron')..'|'..crafting.tagLabel('forge:raw_materials/gold')..'|'..crafting.tagLabel('forge:dusts/redstone')..'|'..crafting.tagLabel('minecraft:planks')",
  "iron ingot|gold raw material|redstone dust|planks")
check("local p=crafting.plan({id='x',type='minecraft:crafting',output_count=1,ingredients_complete=true,slots={{constraint={tag='forge:ingots/iron'},candidates={},remainders={}}}},1,{},true,'compass'); return p.missing[1].label", "any iron ingot")

# Truncated recipe data is never reported as missing ingredients.
check("local p,why,permanent=crafting.choose({ok=true,complete=false,registered_item=true,recipes=compass.recipes},1,{},'compass',true); return tostring(p)..tostring(permanent)", "nilfalse")

# Unknown request kinds never fall back to torches.
lua("makeTorches=function() madeTorches=true; return true end; memory.set('requests',{{id=99,kind='mystery',status='queued',sender='monofuel',delivered=0}})")
runUntil("memory.get('requests')[1].status=='unsupported'")
check("tostring(madeTorches)", "nil")

# Typed items take precedence over a mismatched specialized action.
lua("update=function() end; memory.set('requests',{})")
let mismatched = intentKey("make me a compass")
deliverDecision(Decision(folk: "Probe", key: mismatched, choice: "craft_torches",
  payload: payloadFromJson("""{"items":[{"item":"compass","count":1}],"malformed":0}""")))
step()
check("local r=memory.get('requests')[1]; return r.kind..':'..r.outputs[1].item", "craft:compass")
let eight = intentKey("make me eight torches")
deliverDecision(Decision(folk: "Probe", key: eight, choice: "craft_torches",
  payload: payloadFromJson("""{"items":[{"item":"torch","count":8}],"malformed":0}""")))
step()
check("local r=memory.get('requests')[2]; return r.kind..':'..r.count", "torches:8")
policy.shutdown()

# Orders larger than one inventory load are crafted and delivered in bounded
# rounds, keeping the bot's own copy and exact receipts across restart.
for capacityRun in 0 ..< 8:
  policy.start("")
  addFolk("Probe", 7)
  step()
  lua(Recipes)
  lua("""
  productionUpdate=update; update=function() end
  unstackable={compass=true}
  inventory={{slot=0,item='compass',count=1,own=true},{slot=1,item='torch',count=4}}
  for slot=2,21 do inventory[#inventory+1]={slot=slot,item='dirt',count=64} end
  chests={metals={x=1,y=64,z=1,items={iron_ingot=256,redstone=64}},tools={x=3,y=64,z=1,items={},capacity=20}}
  memory.set('requests',{{id=1,kind='craft',status='queued',sender='monofuel',delivered=0,
    outputs={{item='compass',count=64,delivered=0}},source={text='make me 64 compasses'}}})
  """)
  lua(CapacityFixture)
  lua("update=productionUpdate")
  runUntil("(chests.tools.items.compass or 0)>=20 and memory.get('requests')[1].status=='blocked'", 20000)
  check("memory.get('requests')[1].outputs[1].delivered", "20")
  check("tostring(ownDelivered)", "nil")
  lua("memory.set('fixtureState',{inventory=inventory,chests=chests,crafts=crafts})")
  requestCheckpoint()
  step()
  let large = policy.exportState()
  policy.shutdown()
  policy.importState(large)
  while not restoreStep(): discard
  lua(Recipes)
  lua("""
  productionUpdate=update; update=function() end
  unstackable={compass=true}
  local state=memory.get('fixtureState')
  inventory,chests=state.inventory,state.chests
  memory.set('fixtureState',nil)
  """)
  lua(CapacityFixture)
  lua("""
  chests.tools.capacity=nil; dropReply=true
  local r=memory.get('requests'); r[1].retryAt=0; memory.set('requests',r)
  update=productionUpdate
  """)
  runUntil("memory.get('requests')[1].status=='done'", 40000)
  if evalLua("Probe", "chests.tools.items.compass..':'..memory.get('requests')[1].outputs[1].delivered") != "64:64":
    echo "capacity reload ledger: ", evalLua("Probe", "local r=memory.get('requests')[1]; return tostring(crafts)..' crafts / '..tostring(countItem('^compass$'))..' carried / '..tostring(r.outputs[1].craftTarget)..' target / '..tostring(r.outputs[1].planDelivered)..' planDelivered / '..tostring(memory.get('__transfer'))..' transfer / '..tostring(ownDelivered)..' ownDelivered'")
    echo evalLua("Probe", "table.concat(memory.get('fixtureTransferLedger') or {},' | ')")
  check("chests.tools.items.compass..':'..memory.get('requests')[1].outputs[1].delivered", "64:64")
  check("tostring(ownDelivered)", "nil")
  check("local own; for _,s in ipairs(inventory) do if s.item=='compass' then own=s end end; return countItem('^compass$')..':'..tostring(own.own)..':'..own.slot", "1:true:35")
  check("chests.metals.items.iron_ingot+countItem('^iron_ingot$')..':'..chests.metals.items.redstone+countItem('^redstone$')", "0:0")
  check("countItem('^torch$')..':'..countItem('^dirt$')", "4:1280")
  check("memory.get('__transfer')==nil", "true")
  policy.shutdown()
