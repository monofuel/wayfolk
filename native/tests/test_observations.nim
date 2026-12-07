import
  std/[json, strutils],
  jsony,
  chattools, minecraftfacts, observations, observations/developer_signals, fixture_observation

let
  memory= %*{"job":"homestead","__job":{"phase":"working"},
    "storage":{"food":[{"x":7,"y":71,"z": -2}],"wood":[{"x":7,"y":71,"z": -2,"label":"same anchor"}]},
    "shared_storage":[{"x":7,"y":71,"z": -2},{"x":13,"y":71,"z":16,"label":"monofuel's stuff"}],
    "farm":{"x0":13,"x1":15,"z0": -1,"z1":1,"floorY":70}}
  original= $memory
  inventory= %*[{"item":"torch","count":4}]
  position= %*{"x":4.5,"y":71,"z":0.5}

proc observation(name, arguments: string): Observation =
  ## Build one read-only observation against remembered test anchors.
  beginFixtureObservation(ToolRequest(read: readCall(name, arguments)),memory,inventory,position,100)

proc finishObservation(observation: Observation, tick: int64): JsonNode =
  ## Assert the returned wire contract without adapting the production result.
  parseJson(observations.finishObservation(observation, tick))

block workRefresh:
  let saved = %*{"mode":"stay","requests":[{"id":4,"kind":"wood","status":"working"}],
    "pending_chats":[{"key":"turn","at":90,"stage":"action"}]}
  let older = actorStatus(saved, ActorSnapshot(), "Wayfarer", "", 100)
  let moved = fromJson("""{"position":{"x":18,"y":64,"z":-7}}""", ActorSnapshot)
  doAssert sameWork(older, actorStatus(saved, moved, "Wayfarer", "", 110))
  saved["requests"][0]["status"] = %"done"
  doAssert not sameWork(older, actorStatus(saved, moved, "Wayfarer", "", 110))

block referenceResponseWire:
  let found = parseJson(toJson(lookupArguments("""{"query":"How do I make a Nether portal?"}""")))
  doAssert found["known"].getBool and found["minecraft_version"].getStr == "1.20.1"
  let portal = found["facts"][0]
  doAssert portal["topic"].getStr == "Nether portal construction" and portal.hasKey("ignition_source")
  doAssert not found.hasKey("sourced_note") and not found.hasKey("error")
  let absent = parseJson(toJson(lookupArguments("""{"query":"zzzzzzzzzz"}""")))
  doAssert not absent["known"].getBool and absent["facts"].len == 0 and absent["general_knowledge_allowed"].getBool
  doAssert parseJson(toJson(lookupMinecraftFact(repeat('z', 257)))) ==
    %*{"ok":false,"error":"reference query exceeds 256 bytes"}
  for invalid in ["{}", """{"query":null}""", """{"query":"ore","path":"a"}"""]:
    try:
      discard lookupArguments(invalid)
      doAssert false, invalid
    except ValueError:
      discard

block ordinaryChestStock:
  let read=observation("inspect_chests", "{\"item\":\"pickaxes\"}")
  doAssert read.queryKind=="inspectLoadedChests" and read.queries.len==1
  read.recordAnswer(0, """{"ok":true,"observed_containers":2,"complete":true,
    "items":{"stone_pickaxe":2,"iron_pickaxe":1}}""")
  let stock=finishObservation(read,105)
  doAssert stock["known_counts"] == %*{"pickaxes":3}
  doAssert not stock.hasKey("unobserved_containers")
  doAssert stock["item_breakdown"] == %*{"stone_pickaxe":2,"iron_pickaxe":1}
  for malformed in [
    %*{"ok":true,"complete":true,"items":{}},
    %*{"ok":true,"observed_containers":2,"complete":"true","items":{}},
    %*{"ok":true,"observed_containers":2,"complete":true,"items":{"wooden_pickaxe":1,"iron_pickaxe":"5"}},
    %*{"ok":true,"observed_containers":2,"complete":true,"items":{"wooden_pickaxe":1,"iron_pickaxe": -1}}]:
    try: read.recordAnswer(0, $malformed)
    except CatchableError: read.recordAnswer(0, """{"ok":false}""")
    doAssert not finishObservation(read,106)["ok"].getBool, $malformed

  read.recordAnswer(0, """{"ok":true,"observed_containers":1,"complete":false,"items":{"stone_pickaxe":2}}""")
  let partial = finishObservation(read, 107)
  doAssert partial["counts"].kind == JNull
  doAssert partial["known_counts"] == %*{"pickaxes": 2}
  doAssert partial["item_breakdown"] == %*{"stone_pickaxe": 2}

  let wheat = observation("inspect_chests", """{"item":"wheat"}""")
  doAssert wheat.itemValidation and wheat.queries.len == 2
  doAssert toJson(wheat.queries[1]) == """{"item":"wheat"}"""
  wheat.recordAnswer(0, """{"ok":true,"observed_containers":2,"complete":true,"items":{}}""")
  doAssert finishObservation(wheat, 108)["counts"].kind == JNull
  wheat.recordAnswer(1, """{"ok":true,"registered_item":true}""")
  doAssert finishObservation(wheat, 109)["counts"] == %*{"wheat": 0}

block legacyAliases:
  for tool in ["inspect_chests", "inspect_storage", "inspect_shared_storage"]:
    let read = observation(tool, """{"category":"food","item":" Sugar Cane "}""")
    doAssert read.queryKind == "inspectLoadedChests" and read.queries.len == 2
    doAssert toJson(read.queries[0]) == """{"item":"sugar_cane"}"""
    read.recordAnswer(0, """{"ok":true,"complete":true,"observed_containers":2,
      "items":{"sugar_cane":14}}""")
    read.recordAnswer(1, """{"ok":true,"registered_item":true}""")
    let stocked = finishObservation(read, 200)
    doAssert stocked["counts"] == %*{"sugar_cane":14} and stocked["complete"].getBool
    doAssert not stocked.hasKey("unobserved_containers")

  let unknown = observation("inspect_storage", """{"item":"not_a_real_item"}""")
  unknown.recordAnswer(0, """{"ok":true,"complete":true,"observed_containers":1,"items":{}}""")
  unknown.recordAnswer(1, """{"ok":true,"registered_item":false}""")
  let refused = finishObservation(unknown, 201)
  doAssert not refused["ok"].getBool and refused["invalid_query"].getBool

let farm=observation("inspect_farm","{}")
for i in 0..<farm.queries.len:
  farm.recordAnswer(i, if i == 4: """{"ok":true,"block":"water"}"""
    else: """{"ok":true,"block":"wheat","age":3,"maxAge":7}""")
let growing=finishObservation(farm,105)
doAssert growing["planted_wheat"].getInt==8
doAssert growing["mature_wheat"].getInt==0
farm.recordAnswer(0, """{"ok":false}""")
doAssert finishObservation(farm,106)["mature_wheat"].kind==JNull
doAssert finishObservation(farm,106)["known_mature_wheat"].getInt==0
doAssert finishObservation(observation("inspect_self","{}"),107)["inventory"]==inventory
doAssert $memory==original
let pendingMemory= %*{"mode":"idle","pending_chats":[
  {"key":"intent:1","sender":"Alice","recipient":"alice","receivedAt":10,"stage":"action"},
  {"key":"intent:2","sender":"Bob","recipient":"","receivedAt":20}]}
let publicPending=finishObservation(beginFixtureObservation(ToolRequest(read: readCall("inspect_self", "{}")),pendingMemory,inventory,position,100),100)
doAssert publicPending["mode"].getStr=="thinking"
doAssert publicPending["pending_interpretations"].len==1 and publicPending["pending_interpretations"][0]["sender"].getStr=="Bob"
let privatePending=finishObservation(beginFixtureObservation(ToolRequest(read: readCall("inspect_self", "{}"),recipient:"alice"),pendingMemory,inventory,position,100),100)
doAssert privatePending["pending_interpretations"].len==2 and privatePending["pending_interpretations"][0]["waiting_ticks"].getInt==90
doAssert not privatePending["pending_interpretations"][0]["accepted"].getBool
pendingMemory["pending_chats"][1]["suspended"]= %true
pendingMemory["pending_chats"][1]["providerFailures"]= %3
let failedProvider=finishObservation(beginFixtureObservation(ToolRequest(read: readCall("inspect_self", "{}")),pendingMemory,inventory,position,100),100)
doAssert failedProvider["pending_interpretations"][0]["phase"].getStr=="model request failed; retained without starting work"
doAssert not failedProvider["pending_interpretations"][0]["automatic_retry"].getBool

let foodRequest = parseJson("""{
  "id":7,"kind":"consolidate_food","status":"parked","recipient":"alice","retryAt":900,
  "retryClock":1234.25,"locations":[{"x":3,"y":64,"z":7,"storageId":"saved-chest"}],
  "source":{"text":"Combine the bread","continues":{"text":"Which bread?","messageKeys":["4","5"]}},
  "consolidation":{"schema":1,"sequence":3,"moved":12,"freedSlots":1,"phase":"returning food",
    "batch":{"source":{"x":3,"y":64,"z":7,"storageId":"saved-chest"},"target":{"x":4,"y":64,"z":7},
      "item":"bread","sourceBlock":"chest","targetBlock":"chest","stage":"carried","count":2,
      "sourceSlot":1,"sourceCount":2,"targetSlot":5,"targetCount":12,"maxCount":64,"sequence":3},
    "last":{"source":{"x":3,"y":64,"z":7},"target":{"x":4,"y":64,"z":7},"leg":"merge",
      "item":"bread","count":12,"sourceSlot":0,"targetSlot":4,"sequence":2}}}
""")
let another = %*{"id": 8, "kind": "craft", "recipient": "", "outputs": [{"item": "stick", "count": 4}]}
let malformedOwner = %*{"id": 9, "kind": "consolidate_food", "recipient": 71, "notice": "private"}
let road = %*{"id": 10, "kind": "road", "status": "working", "destination": "mill", "repairNetwork": true,
  "recipient": nil, "source": {"key": "intent:10", "text": "Repair the mill road", "at": 140}}
let house = %*{"id": 11, "kind": "house_building", "status": "queued", "recipient": "alice",
  "source": {"text": "Make me a house here"}, "siteStrict": true, "buildingId": "requested_house_11",
  "locationSource": "captured speaker position", "target": {"x": -12.5, "y": 71, "z": 8.25}}
let placement = %*{"id": 12, "kind": "place_chests", "status": "working", "recipient": "alice",
  "count": 2, "chestBaseline": 1, "chestPlainBaseline": 0, "chestFetched": 2, "chestConsumed": 1,
  "target": {"x": 4.5, "y": 64, "z": -3.5}, "nearTable": true,
  "source": {"text": "Place a double chest here", "observed": {"x": 4.5, "y": 64, "z": -3.5, "at": 95,
    "look": {"x": 5, "y": 64, "z": -3, "block": "crafting_table"}}},
  "chestPlan": {"cells": [{"x": 5, "y": 64, "z": -2, "placed": true, "stand": {"x": 5.5, "y": 64, "z": -4}},
    {"x": 6, "y": 64, "z": -2, "beforeHave": 2, "stand": {"x": 5.5, "y": 64, "z": -4}}]}}
let caneOrder = %*{"id": 13, "kind": "sugar_cane", "status": "done", "recipient": "alice",
  "count": 2, "planted": 2, "canePlan": {"water": {"x": 5, "y": 63, "z": 0},
  "cells": [{"x": 4, "y": 64, "z": 0}, {"x": 5, "y": 64, "z": 1}], "state": "planted", "observed": true}}
let torches = %*{"id": 14, "kind": "torches", "status": "blocked", "recipient": nil,
  "count": 5, "delivered": 2, "retryAt": 900, "destination": {"x": 9, "y": 64, "z": 0, "storageId": "saved-chest"}}
let pendingWood = %*{"id": 15, "kind": "wood", "status": "queued", "recipient": "alice",
  "destination": "Wood", "exactWood": {"skill": "gather_wood", "item": "oak_log", "count": 4, "destination": "Wood"},
  "target": {"x": -9.5, "y": 64, "z": 3.5, "at": 140, "look": {"x": -10, "y": 64, "z": 4, "block": "oak_log"}}}
let deliveredWood = %*{"id": 16, "kind": "wood", "status": "done", "recipient": "alice", "delivered": 4,
  "destination": {"x": 22, "y": -59, "z": 9},
  "wood": {"phase": "complete", "goal": 32, "pass": "probe:1", "felledBefore": 0,
    "anchor": {"x": 22, "y": -59, "z": 9}, "original": {}, "yield": {"oak_log": 4}, "stored": {"oak_log": 4}}}
let foodMemory = %*{"requests": [foodRequest, another, malformedOwner, road, house, placement, caneOrder, torches,
  pendingWood, deliveredWood]}
let privateStatus = finishObservation(beginFixtureObservation(
  ToolRequest(read: readCall("inspect_self", "{}"), recipient: "alice"), foodMemory, inventory, position, 100), 100)
let publicStatus = finishObservation(beginFixtureObservation(
  ToolRequest(read: readCall("inspect_self", "{}")), foodMemory, inventory, position, 100), 100)
doAssert privateStatus["requests"] == %*[foodRequest, another, road, house, placement, caneOrder, torches,
  pendingWood, deliveredWood], $privateStatus["requests"]
doAssert publicStatus["requests"] == %*[another, road, torches], $publicStatus["requests"]

block retainedCraftPrerequisites:
  let craft = parseJson("""{"id":20,"kind":"craft","recipient":"alice","status":"blocked","retryClock":1796373323,
    "destination":"Tool Order","materialOrigin":{"x":4.5,"y":64,"z":-2.25},
    "outputs":[{"item":"iron_pickaxe","count":1,"delivered":0,"ingredientReserve":{"raw_iron":3},
      "fieldStation":{"cell":{"x":6,"y":64,"z":-3},"floor":"dirt",
        "stand":{"x":4.5,"y":64,"z":-2.25,"grounded":true},"pending":{"before":1},"prior":{}},
      "metalAcquisition":{"origin":{"x":4.5,"y":64,"z":-2.25},"returnTo":{"x":4.5,"y":64,"z":-2.25},
        "trip":{"job":"Wayfarer:87","point":{"x":26.5,"y":60,"z":-3.5},"returned":false},
        "search":{"visited":{},"blocked":[],"followLevel":true},
        "travel":{"nodes":{"4,64,-3":{"x":4.5,"y":64,"z":-2.25,"grounded":true}},"edges":{"4,64,-3":{}}},
        "step":{"item":"raw_iron","count":3,"patterns":["*iron_ore"],"harvested":1,"breaks":1}}}]}""")
  let saved = %*{"requests": [craft]}
  let owner = finishObservation(beginFixtureObservation(
    ToolRequest(read: readCall("inspect_self", "{}"), recipient: "alice"), saved, inventory, position, 100), 100)
  let visitor = finishObservation(beginFixtureObservation(
    ToolRequest(read: readCall("inspect_self", "{}"), recipient: "bob"), saved, inventory, position, 100), 100)
  doAssert owner["requests"] == %*[craft], $owner["requests"]
  doAssert visitor["requests"].len == 0

block retainedStructureAndMining:
  let rows = parseJson("""[
    {"id":21,"kind":"structure","status":"working","recipient":"alice","material":"cobblestone",
      "structure":{"shape":"pyramid","width":3,"height":2,"depth":3},"target":{"x":3.5,"y":64,"z":8.5,"at":70},
      "materials":{"cobblestone":{"baseline":2,"fetched":3,"mined":7,"used":1,"needed":10}},
      "structurePlan":{"placed":1,"bounds":[7,63,8,11,67,12],"spots":[{"x":7.5,"y":64,"z":8.5}],
        "cells":[{"x":8,"y":64,"z":9,"placed":true},{"x":9,"y":64,"z":9,"before":9}]}},
    {"id":22,"kind":"mine_ore","status":"blocked","recipient":null,"item":"diamond","count":1,"failures":2,
      "retryClock":1796373323,"unit":"items","target":{"x":4,"y":62,"z":7},
      "original":{"diamond":7},"stored":{},"yield":{},"lastOreObservation":{"at":79,"clock":1796373300,"candidates":2},
      "explore":{"visited":[{"x":4,"y":62,"z":7},{"x":4,"y":59,"z":8}],"route":[1,2],"pathSchema":1,
        "workHops":1,"backtrack":{"from":2,"parent":1,"countWork":true},"blocked":{}},
      "active":{"x":5,"y":59,"z":8,"block":"diamond_ore","broken":true,"tool":"iron_pickaxe",
        "items":["diamond"],"baseline":{"diamond":7}}}]""")
  let saved = %*{"requests": rows}
  let owner = finishObservation(beginFixtureObservation(
    ToolRequest(read: readCall("inspect_self", "{}"), recipient: "alice"), saved, inventory, position, 100), 100)
  let visitor = finishObservation(beginFixtureObservation(
    ToolRequest(read: readCall("inspect_self", "{}"), recipient: "bob"), saved, inventory, position, 100), 100)
  doAssert owner["requests"] == rows, $owner["requests"]
  doAssert visitor["requests"] == %*[rows[1]], $visitor["requests"]

block retainedPastureAndPortal:
  let rows = parseJson("""[
    {"id":23,"kind":"pasture","status":"blocked","recipient":"alice","exact":true,
      "siteSurvey":[{"x":5,"y":63,"z":8,"candidateWindows":1}],
      "pasture":{"x":5,"y":64,"z":8,"wood":"oak","enclosed":true,
        "footprint":{"x0":1,"x1":11,"y0":63,"y1":66,"z0":0,"z1":12},
        "cells":[{"x":5,"y":64,"z":5,"item":"oak_fence_gate","barrier":"inner","placed":true}],
        "innerGroup":[1],"search":{"cow":{"next":3,"observed":{}}},"feed":{"wheat":10},
        "animals":{"00000000-0000-0000-0000-000000000012":{"type":"sheep"}}}},
    {"id":24,"kind":"portal","status":"working","tripRequested":true,
      "materials":{"obsidian":{"baseline":2,"fetched":4,"mined":10,"needed":14,"used":14}},
      "trip":{"stage":"cooldown","home":{"x":7.5,"y":64,"z":-3.25,"grounded":true},
        "entry":{"axis":"x","x":8,"y":65,"z":-4},"arrival":{"axis":"z","x":1,"y":70,"z":0},
        "entered":true,"remaining":110}}]""")
  let saved = %*{"requests": rows}
  let owner = finishObservation(beginFixtureObservation(
    ToolRequest(read: readCall("inspect_self", "{}"), recipient: "alice"), saved, inventory, position, 100), 100)
  let visitor = finishObservation(beginFixtureObservation(
    ToolRequest(read: readCall("inspect_self", "{}"), recipient: "bob"), saved, inventory, position, 100), 100)
  doAssert owner["requests"] == rows, $owner["requests"]
  doAssert visitor["requests"] == %*[rows[1]], $visitor["requests"]

let capability = %*{"id": "intent:19", "sender": "Alice", "text": "Please store the boards",
  "status": "queued", "tick": 140, "requestId": 15, "recipient": "alice",
  "continues": {"text": "Which chest?", "messageKeys": ["18", "19"]}}
let localSignals = %*{"requests": [pendingWood, deliveredWood, malformedOwner],
  "capability_requests": [capability], "cleanup_blocked": true,
  "homestead_blocked": {"wood": {"reason": "the route changed", "tick": 150},
    "farm": {"tick": 150}, "legacy": "blocked", "empty": {"reason": nil}}}
let signalWire = parseJson(toJson(snapshotSignals(localSignals, "last failure")))
doAssert signalWire == %*{"requests": [pendingWood, deliveredWood, malformedOwner],
  "capability_requests": [capability], "cleanup_blocked": true,
  "homestead_blocked": {"wood": {"reason": "the route changed"}, "farm": {}, "empty": {"reason": nil}},
  "runtime_failure": "last failure"}, $signalWire
let emptySignals = %*{"requests": {}, "capability_requests": []}
doAssert parseJson(toJson(snapshotSignals(emptySignals, ""))) == emptySignals

let caneMemory=memory.copy()
caneMemory["sugar_cane_patch"]= %*{"cells":[{"x":16,"y":71,"z":0},{"x":17,"y":71,"z":0},{"x":18,"y":71,"z":0}]}
let mixed=beginFixtureObservation(ToolRequest(read: readCall("inspect_farm", "{}")),caneMemory,inventory,position,200)
for i in 0..<9: mixed.recordAnswer(i, """{"ok":true,"block":"wheat","age":2,"maxAge":7}""")
for stalk in 0..2:
  for height in 0..2:
    mixed.recordAnswer(9 + stalk * 3 + height, $(%*{"ok":true,"block":(if height<=stalk:"sugar_cane" else:"air")}))
let patch=finishObservation(mixed,201)
doAssert patch["planted_wheat"].getInt==9
doAssert patch["sugar_cane"]["planted_roots"].getInt==3
doAssert patch["sugar_cane"]["upper_blocks"].getInt==3
doAssert patch["sugar_cane"]["harvestable_stalks"].getInt==2
mixed.recordAnswer(10, """{"ok":false}""")
doAssert finishObservation(mixed,202)["sugar_cane"]["upper_blocks"].kind==JNull
doAssert not growing["sugar_cane"]["complete"].getBool
let active=finishObservation(observation("inspect_self","{}"),203)
doAssert active["mode"].getStr=="working"
doAssert active["phase"].getStr=="working"
let waitingMemory=memory.copy()
waitingMemory["__job"]["phase"]= %"resting"
let resting=beginFixtureObservation(ToolRequest(read: readCall("inspect_self", "{}")),waitingMemory,inventory,position,204)
doAssert finishObservation(resting,204)["mode"].getStr=="waiting"

# Retained checkpoints are not evidence that a stopped chore is still running.
for mode in ["stay","come","follow"]:
  let pausedMemory=memory.copy()
  pausedMemory["mode"]= %mode
  pausedMemory["__job"]= %*{"kind":"homestead","phase":"moving"}
  pausedMemory["active_chore"]= %"farm"
  let before= $pausedMemory
  let paused=finishObservation(beginFixtureObservation(ToolRequest(read: readCall("inspect_self", "{}")),pausedMemory,inventory,position,205),205)
  doAssert paused["mode"].getStr==mode
  doAssert paused["work_paused"].getBool
  doAssert "running farm" notin paused["upkeep_status"].getStr
  doAssert $pausedMemory==before,"status inspection changed the resumable checkpoint"
  pausedMemory["__job"]= %*{"kind":"approach_player","phase":"moving"}
  let approaching=finishObservation(beginFixtureObservation(ToolRequest(read: readCall("inspect_self", "{}")),pausedMemory,inventory,position,205),205)
  doAssert approaching["work_paused"].getBool==(mode=="stay")

for (name,args) in [("inspect_farm","{\"clear\":true}"),("inspect_storage","{\"category\":\"food\",\"item\":\"wheat.*\"}"),
    ("inspect_storage","{\"category\":3,\"item\":\"wheat\"}"),("give","{}")]:
  var rejected=false
  try: discard observation(name,args)
  except ValueError: rejected=true
  doAssert rejected

let recipe=observation("lookup_recipe","{\"item\":\"minecraft:iron_pickaxe\"}")
doAssert recipe.queryKind=="recipe" and parseJson(toJson(recipe.queries[0]))["item"].getStr=="iron_pickaxe"
let iron= %*{"constraint":{"item":"minecraft:iron_ingot"},"example_items":["minecraft:iron_ingot"],"examples_only":true}
let stick= %*{"constraint":{"item":"minecraft:stick"},"example_items":["minecraft:stick"],"examples_only":true}
let ironRecipe = %*{"ok":true,"complete":true,"source":"Minecraft RecipeManager","recipes":[{
  "id":"minecraft:iron_pickaxe","width":3,"height":3,"output_count":1,"ingredients_complete":true,"slots":[iron,iron,iron,nil,stick,nil,nil,stick,nil]}]}
recipe.recordAnswer(0, $ironRecipe)
let pickaxe=finishObservation(recipe,109)["recipes"][0]
doAssert pickaxe["ingredients"].len==2
doAssert pickaxe["ingredients"][0]["count"].getInt==3
doAssert pickaxe["ingredients"][1]["count"].getInt==2
doAssert pickaxe["pattern"] == %*[0,0,0,nil,1,nil,nil,1,nil]
doAssert pickaxe["layout_rows"] == %*[
  [{"item":"minecraft:iron_ingot"},{"item":"minecraft:iron_ingot"},{"item":"minecraft:iron_ingot"}],
  [nil,{"item":"minecraft:stick"},nil],[nil,{"item":"minecraft:stick"},nil]], $pickaxe
doAssert pickaxe["layout_symbols"]== %*["III",".S.",".S."]
ironRecipe["recipes"][0]["ingredients_complete"]= %false
recipe.recordAnswer(0, $ironRecipe)
doAssert not finishObservation(recipe,109)["recipes"][0].hasKey("layout_rows"),"unknown ingredients became confirmed occupied/empty cells"
doAssert not pickaxe.hasKey("slots")
doAssert ironRecipe["recipes"][0].hasKey("slots")
let planks= %*{"constraint":{"tag":"minecraft:planks"},"example_items":["minecraft:oak_planks"],"examples_only":true,"examples_truncated":true}
recipe.recordAnswer(0, $(%*{"ok":true,"complete":false,"recipes":[{"ingredients_complete":true,"slots":[planks,planks]}]}))
let tagged=finishObservation(recipe,110)
doAssert not tagged["complete"].getBool
doAssert tagged["recipes"][0]["ingredients"][0]["constraint"]["tag"].getStr=="minecraft:planks"
doAssert tagged["recipes"][0]["ingredients"][0]["count"].getInt==2
let plankRecipe = %*{"ok":true,"complete":true,"recipes":[{"width":2,"height":1,"ingredients_complete":true,"slots":[planks,nil]}]}
recipe.recordAnswer(0, $plankRecipe)
let taggedRows=finishObservation(recipe,110)["recipes"][0]["layout_rows"]
doAssert taggedRows== %*[[{"tag":"minecraft:planks"},nil]],"layout collapsed a tag to its example or changed an empty cell"
doAssert finishObservation(recipe,110)["recipes"][0]["layout_symbols"]== %*["P."]
let countsOnly=observation("lookup_recipe","{\"item\":\"iron_pickaxe\",\"include_layout\":false}")
countsOnly.recordAnswer(0, $plankRecipe)
let countsResult=finishObservation(countsOnly,110)
doAssert not countsResult["layout_requested"].getBool
doAssert countsResult["ingredient_counts_per_operation"].getBool
let projected=countsResult["recipes"][0]
doAssert projected["ingredients"][0]["count"].getInt==1
for key in ["slots","width","height","pattern","layout_rows","layout_symbols"]:
  doAssert not projected.hasKey(key),key
doAssert not projected["ingredients"][0].hasKey("symbol")
doAssert finishObservation(recipe,110)["layout_requested"].getBool,"legacy callers lost shape data"

let custom = %*{"type":"forge:nbt","item":"minecraft:stick","nbt":{"label":"example"}}
let alternatives = %*[{"item":"minecraft:stick"}, {"tag":"minecraft:planks"}, custom]
let slot = %*{"constraint":alternatives,"example_items":["minecraft:stick"]}
recipe.recordAnswer(0, $(%*{"ok":true,"complete":true,"recipes":[
  {"width":1,"height":1,"ingredients_complete":true,"slots":[slot]}]}))
let composed = finishObservation(recipe, 111)["recipes"][0]
doAssert composed["ingredients"][0]["constraint"] == alternatives
doAssert composed["layout_rows"] == %*[[alternatives]]

let dropMemory= %*{"storage":{"inbox":[{"x":22,"y":71,"z":1}]},
  "drop_off":{"state":"complete","x":22,"y":71,"z":1},
  "shared_storage":[{"x":13,"y":71,"z":16,"label":"monofuel's stuff"}]}
let places=finishObservation(beginFixtureObservation(ToolRequest(read: readCall("inspect_settlement", "{}")),dropMemory,inventory,position,110),110)
doAssert places["drop_off"]==dropMemory["drop_off"]
recipe.recordAnswer(0, """{"ok":true,"complete":true,"recipes":[],"scope":"fixed recipes only"}""")
doAssert finishObservation(recipe,111)["recipes"].len==0
recipe.recordAnswer(0, """{"ok":false,"error":"unavailable"}""")
doAssert not finishObservation(recipe,112)["ok"].getBool
recipe.recordInvalidAnswer(0)
doAssert finishObservation(recipe, 113)["error"].getStr == "recipe data is unavailable"
doAssert fromJson(observationFailureWire("expired"), JsonNode) ==
  %*{"ok":false,"complete":false,"error":"expired"}
for args in ["{}","{\"item\":\"\"}","{\"item\":\"iron*\"}","{\"item\":\"other:iron\"}","{\"item\":\"minecraft:minecraft:iron\"}","{\"item\":\"torch\",\"craft\":true}","{\"item\":\"torch\",\"include_layout\":\"false\"}"]:
  var rejected=false
  try: discard observation("lookup_recipe",args)
  except ValueError: rejected=true
  doAssert rejected,args
doAssert $memory==original

let traders=observation("inspect_villagers","{}")
doAssert traders.queryKind=="villagers" and traders.queries.len==1
let traderView = %*{"ok":true,"radius":24,"villagers":[],"truncated":false,"offers_known":false,"offers":nil}
traders.recordAnswer(0, $traderView)
let emptyTraders=finishObservation(traders,300)
doAssert emptyTraders["complete"].getBool and emptyTraders["villagers"].len==0
traderView["complete"] = %false
traders.recordAnswer(0, $traderView)
doAssert not finishObservation(traders, 300)["complete"].getBool
doAssert not emptyTraders["offers_known"].getBool and emptyTraders["offers"].kind==JNull
traderView["truncated"]= %true
traders.recordAnswer(0, $traderView)
doAssert not finishObservation(traders,301)["complete"].getBool
traders.recordInvalidAnswer(0)
let unknownTraders=finishObservation(traders,302)
doAssert not unknownTraders["ok"].getBool and unknownTraders["villagers"].kind==JNull
doAssert not unknownTraders["offers_known"].getBool and unknownTraders["offers"].kind==JNull
var rejectedTraderArgs=false
try: discard observation("inspect_villagers","{\"radius\":10000}")
except ValueError: rejectedTraderArgs=true
doAssert rejectedTraderArgs
let cattle = observation("inspect_livestock", """{"scope":"nearby"}""")
doAssert cattle.queryKind == "visibleLivestock" and cattle.queries[0].radius() == 24
doAssert traders.queries[0].radius() == 0
cattle.recordAnswer(0, """{"ok":true,"animals":[],"truncated":false,"complete":false,"scope":"visible tracked entities"}""")
let partialCattle = finishObservation(cattle, 303)
doAssert not partialCattle["complete"].getBool and partialCattle["animals"].len == 0
cattle.request.id = 1
let localSight = finishObservation(cattle, 304)
doAssert not localSight["complete"].getBool and not localSight["looked_farther"].getBool
doAssert localSight["nearby"].len == 0 and not localSight.hasKey("farther") and not localSight.hasKey("radius")
traders.request.id = 2
traders.recordAnswer(0, """{"ok":true,"complete":true,"truncated":false,"offers_known":false,"villagers":[{"type":"villager","distance":39.5,"visible":true}]}""")
let farSight = finishObservation(traders, 305)
doAssert farSight["looked_farther"].getBool and farSight["farther"]["villager"].getInt == 1
doAssert not farSight.hasKey("villagers") and not farSight.hasKey("observed_at_tick")
traders.request.read = readCall("inspect_villagers", """{"include_details":true}""")
doAssert finishObservation(traders, 306)["villagers"][0]["distance"].getFloat == 39.5
