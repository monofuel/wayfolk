import
  std/[json, strutils],
  jsony,
  chattools, observations, fixture_observation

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
  beginFixtureObservation(ToolRequest(name:name,arguments:arguments),memory,inventory,position,100)

proc finishObservation(observation: Observation, tick: int64): JsonNode =
  ## Assert the returned wire contract without adapting the production result.
  parseJson(observations.finishObservation(observation, tick))

let stock=observation("inspect_storage","{\"category\":\"all\",\"item\":\"wheat\"}")
doAssert stock.queries.len==3 and stock.itemValidation
stock.answers[^1]= %*{"ok":true,"registered_item":true}
stock.answers[0]= %*{"ok":true,"block":"chest","items":[{"item":"wheat","count":38},{"item":"wheat_seeds","count":64}]}
stock.answers[1]= %*{"ok":true,"block":"chest","items":[]}
let counted=finishObservation(stock,101)
doAssert counted["complete"].getBool
doAssert counted["counts"]["wheat"].getInt==38
stock.answers[1]= %*{"ok":false,"error":"outside read range"}
let partial=finishObservation(stock,102)
doAssert not partial["complete"].getBool
doAssert partial["counts"].kind==JNull
doAssert partial["known_counts"]["wheat"].getInt==38
stock.answers[0]= %*{"ok":true,"block":"stone"}
doAssert finishObservation(stock,103)["counts"].kind==JNull
stock.answers[0]= %*{"ok":true,"block":"chest","items":[]}
stock.answers[1]= %*{"ok":true,"block":"chest","items":[]}
doAssert finishObservation(stock,104)["counts"]["wheat"].getInt==0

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

block pickaxeStock:
  let read=observation("inspect_shared_storage", "{\"category\":\"all\",\"item\":\"pickaxes\"}")
  read.answers[0]= %*{"ok":true,"block":"chest","items":[{"item":"stone_pickaxe","count":2},
    {"item":"iron_pickaxe","count":1},{"item":"iron_axe","count":4}]}
  read.answers[1]= %*{"ok":false,"status":"unverified_registration"}
  let stock=finishObservation(read,105)
  doAssert stock["ok"].getBool and not read.itemValidation
  doAssert stock["known_counts"] == %*{"pickaxes":3}
  doAssert stock["counts"].kind==JNull
  doAssert "re-registered" in stock["containers"][1]["reason"].getStr
  read.answers[1]= %*{"ok":true,"block":"chest","items":[]}
  doAssert finishObservation(read,106)["counts"] == %*{"pickaxes":3}

block loadedSharedStorage:
  const leftId="11111111-1111-4111-8111-111111111111"
  const rightId="22222222-2222-4222-8222-222222222222"
  let registered= %*{
    "storage":{"food":[{"x":44,"y":71,"z":0,"storageId":leftId},{"x":45,"y":71,"z":0,"storageId":rightId},
        {"x":7000,"y":71,"z":0},{"x":46,"y":71,"z":3},{"x":48,"y":71,"z":3}],
      "private":[{"x":47,"y":71,"z":3}]},
    "chest":{"x":49,"y":71,"z":3},
    "storage_signs":{"44,71,0":{"x":44,"y":71,"z": -1}}}
  let read=beginFixtureObservation(ToolRequest(name:"inspect_shared_storage",arguments:"{\"item\":\"wheat\"}"),
    registered,inventory,position,120)
  doAssert read.queryKind=="inspectSharedStorage" and stock.queryKind=="inspectSharedStorage"
  doAssert read.queries.len==6 and read.itemValidation
  doAssert parseJson(toJson(read.queries[0])) == %*{"x":44,"y":71,"z":0,"storageId":leftId,"labelSide":"north","sharedPeerIds":{"east":rightId}}
  doAssert parseJson(toJson(read.queries[1]))["sharedPeerIds"] == %*{"west":leftId}
  doAssert not parseJson(toJson(read.queries[3])).hasKey("sharedPeerIds") # the adjacent private chest is not authorized
  doAssert not parseJson(toJson(read.queries[3])).hasKey("storageId") # coordinate-only registrations stay unresolved
  read.answers[0]= %*{"ok":true,"block":"chest","chestPeer":{"x":45,"y":71,"z":0},
    "containerSlots":54,"storageId":leftId,"items":[{"item":"wheat","count":16}],"chestLabelObserved":true,"chestLabel":"Bulk wheat"}
  read.answers[1]= %*{"ok":true,"block":"chest","chestPeer":{"x":44,"y":71,"z":0},
    "containerSlots":54,"storageId":rightId,"items":[{"item":"wheat","count":16}]}
  read.answers[2]= %*{"ok":false,"status":"unloaded"}
  read.answers[3]= %*{"ok":false,"status":"unshared_peer"}
  read.answers[4]= %*{"ok":true,"block":"stone"}
  read.answers[^1]= %*{"ok":true,"registered_item":true}
  let receipt=finishObservation(read,121)
  doAssert not receipt["complete"].getBool and receipt["counts"].kind==JNull
  doAssert receipt["known_counts"] == %*{"wheat":16} and receipt["observed_containers"].getInt==1
  doAssert receipt["unobserved_by_storage_category"] == %*{"food":3}
  doAssert receipt["containers"][0]["label"].getStr=="Bulk wheat"
  doAssert "unloaded" in receipt["containers"][2]["reason"].getStr and "24" notin receipt["containers"][2]["reason"].getStr
  doAssert "not registered" in receipt["containers"][3]["reason"].getStr
  doAssert "stone" in receipt["containers"][4]["reason"].getStr
  let filtered=beginFixtureObservation(ToolRequest(name:"inspect_shared_storage",arguments:"{\"category\":\"food\",\"item\":\"\"}"),
    %*{"storage":{"food":[{"x":44,"y":71,"z":0,"storageId":leftId}],"wood":[{"x":45,"y":71,"z":0,"storageId":rightId}]}},inventory,position,120)
  doAssert filtered.queries.len==1 and filtered.locations[0]["category"].getStr=="food"
  doAssert parseJson(toJson(filtered.queries[0]))["sharedPeerIds"] == %*{"east":rightId}
  let legacy=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"category\":\"food\",\"item\":\"wheat\"}"),
    %*{"storage":{"food":[{"x":44,"y":71,"z":0,"storageId":leftId}],"wood":[{"x":45,"y":71,"z":0}]}},inventory,position,120)
  doAssert legacy.queryKind=="inspectSharedStorage" and parseJson(toJson(legacy.queries[0])) == %*{"x":44,"y":71,"z":0,"storageId":leftId}
  var invalid=false
  try: discard observation("inspect_shared_storage","{\"item\":\"wheat\",\"x\":44}")
  except ValueError: invalid=true
  doAssert invalid
  let many= %*{"storage":{"food":[]}}
  for x in 0..<33: many["storage"]["food"].add %*{"x":x,"y":71,"z":0}
  invalid=false
  try:
    discard beginFixtureObservation(ToolRequest(name:"inspect_shared_storage",arguments:"{\"item\":\"wheat\"}"),
      many,inventory,position,120)
  except ValueError: invalid=true
  doAssert invalid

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
let publicPending=finishObservation(beginFixtureObservation(ToolRequest(name:"inspect_self",arguments:"{}"),pendingMemory,inventory,position,100),100)
doAssert publicPending["mode"].getStr=="thinking"
doAssert publicPending["pending_interpretations"].len==1 and publicPending["pending_interpretations"][0]["sender"].getStr=="Bob"
let privatePending=finishObservation(beginFixtureObservation(ToolRequest(name:"inspect_self",arguments:"{}",recipient:"alice"),pendingMemory,inventory,position,100),100)
doAssert privatePending["pending_interpretations"].len==2 and privatePending["pending_interpretations"][0]["waiting_ticks"].getInt==90
doAssert not privatePending["pending_interpretations"][0]["accepted"].getBool
pendingMemory["pending_chats"][1]["suspended"]= %true
pendingMemory["pending_chats"][1]["providerFailures"]= %3
let failedProvider=finishObservation(beginFixtureObservation(ToolRequest(name:"inspect_self",arguments:"{}"),pendingMemory,inventory,position,100),100)
doAssert failedProvider["pending_interpretations"][0]["phase"].getStr=="model request failed; retained without starting work"
doAssert not failedProvider["pending_interpretations"][0]["automatic_retry"].getBool

for alias in ["sugarcane","sugar_cane","sugar cane","minecraft:sugar_cane"," Sugar Cane "]:
  let cane=observation("inspect_storage",$(%*{"category":"food","item":alias}))
  doAssert cane.context["item"].getStr=="sugar_cane"
  cane.answers[0]= %*{"ok":true,"block":"chest","items":[{"item":"sugar_cane","count":14}]}
  cane.answers[1]= %*{"ok":true,"block":"chest","items":[]}
  cane.answers[^1]= %*{"ok":true,"registered_item":true}
  doAssert finishObservation(cane,200)["counts"]["sugar_cane"].getInt==14
let unknown=observation("inspect_storage","{\"category\":\"all\",\"item\":\"not_a_real_item\"}")
unknown.answers[^1]= %*{"ok":true,"registered_item":false}
doAssert not finishObservation(unknown,200)["ok"].getBool
doAssert finishObservation(unknown,200)["counts"].kind==JNull
unknown.answers[^1]= %*{"ok":false}
doAssert not finishObservation(unknown,200)["complete"].getBool
let caneMemory=memory.copy()
caneMemory["sugar_cane_patch"]= %*{"cells":[{"x":16,"y":71,"z":0},{"x":17,"y":71,"z":0},{"x":18,"y":71,"z":0}]}
let mixed=beginFixtureObservation(ToolRequest(name:"inspect_farm",arguments:"{}"),caneMemory,inventory,position,200)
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
let resting=beginFixtureObservation(ToolRequest(name:"inspect_self",arguments:"{}"),waitingMemory,inventory,position,204)
doAssert finishObservation(resting,204)["mode"].getStr=="waiting"

# Retained checkpoints are not evidence that a stopped chore is still running.
for mode in ["stay","come","follow"]:
  let pausedMemory=memory.copy()
  pausedMemory["mode"]= %mode
  pausedMemory["__job"]= %*{"kind":"homestead","phase":"moving"}
  pausedMemory["active_chore"]= %"farm"
  let before= $pausedMemory
  let paused=finishObservation(beginFixtureObservation(ToolRequest(name:"inspect_self",arguments:"{}"),pausedMemory,inventory,position,205),205)
  doAssert paused["mode"].getStr==mode
  doAssert paused["work_paused"].getBool
  doAssert "running farm" notin paused["upkeep_status"].getStr
  doAssert $pausedMemory==before,"status inspection changed the resumable checkpoint"
  pausedMemory["__job"]= %*{"kind":"approach_player","phase":"moving"}
  let approaching=finishObservation(beginFixtureObservation(ToolRequest(name:"inspect_self",arguments:"{}"),pausedMemory,inventory,position,205),205)
  doAssert approaching["work_paused"].getBool==(mode=="stay")

for (name,args) in [("inspect_farm","{\"clear\":true}"),("inspect_storage","{\"category\":\"food\",\"item\":\"wheat.*\"}"),
    ("inspect_storage","{\"category\":\"private\",\"item\":\"wheat\"}"),("give","{}")]:
  var rejected=false
  try: discard observation(name,args)
  except ValueError: rejected=true
  doAssert rejected

let absent=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"category\":\"food\",\"item\":\"wheat\"}"),
  newJObject(),inventory,position,108)
doAssert not finishObservation(absent,108)["ok"].getBool
doAssert not finishObservation(absent,108)["complete"].getBool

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
let drop=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"category\":\"all\",\"item\":\"\"}"),dropMemory,inventory,position,110)
drop.answers[0]= %*{"ok":true,"block":"chest","containerSlots":54,"items":[{"item":"paper","count":30}]}
drop.answers[1]= %*{"ok":false}
let dropResult=finishObservation(drop,110)
let allStorage=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"item\":\"\"}"),dropMemory,inventory,position,110)
doAssert allStorage.locations.len==drop.locations.len,"model-facing storage read omitted a remembered category"
doAssert not dropResult["complete"].getBool
doAssert dropResult["containers"][0]["purpose"].getStr=="Drop Off"
doAssert dropResult["containers"][0]["label"].kind==JNull
doAssert dropResult["containers"][0]["free_slots"].getInt==53
doAssert dropResult["containers"][1]["purpose"].kind==JNull
let places=finishObservation(beginFixtureObservation(ToolRequest(name:"inspect_settlement",arguments:"{}"),dropMemory,inventory,position,110),110)
doAssert places["drop_off"]==dropMemory["drop_off"]
recipe.recordAnswer(0, """{"ok":true,"complete":true,"recipes":[],"scope":"fixed recipes only"}""")
doAssert finishObservation(recipe,111)["recipes"].len==0
recipe.recordAnswer(0, """{"ok":false,"error":"unavailable"}""")
doAssert not finishObservation(recipe,112)["ok"].getBool
for args in ["{}","{\"item\":\"\"}","{\"item\":\"iron*\"}","{\"item\":\"other:iron\"}","{\"item\":\"minecraft:minecraft:iron\"}","{\"item\":\"torch\",\"craft\":true}","{\"item\":\"torch\",\"include_layout\":\"false\"}"]:
  var rejected=false
  try: discard observation("lookup_recipe",args)
  except ValueError: rejected=true
  doAssert rejected,args
doAssert $memory==original

# An unregistered plural or category name never becomes zero or one silently
# chosen item: matching registered stack IDs are listed separately.
let twoChests= %*{"storage":{"wood":[{"x":7,"y":71,"z": -2}],"stone":[{"x":40,"y":71,"z":0}]}}
let labelMemory=twoChests.copy()
labelMemory["storage_signs"]= %*{"7,71,-2":{"x":8,"y":71,"z": -2},"40,71,0":{"x":43,"y":71,"z":0}}
let labels=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"item\":\"\"}"),labelMemory,inventory,position,300)
doAssert labels.queries.len==2 and parseJson(toJson(labels.queries[0]))["labelSide"].getStr=="east" and not parseJson(toJson(labels.queries[1])).hasKey("labelSide")
labels.answers[0]= %*{"ok":true,"block":"chest","containerSlots":27,"items":[{"item":"oak_log","count":11}]}
labels.answers[1]= %*{"ok":false,"error":"outside observation range"}
let unknownLabel=finishObservation(labels,300)["containers"][0]
doAssert not unknownLabel["label_observed"].getBool and unknownLabel["label"].kind==JNull
labels.answers[0]["chestLabelObserved"]= %true
labels.answers[0]["chestLabel"]= %"North wood"
let knownLabel=finishObservation(labels,301)["containers"][0]
doAssert knownLabel["label_observed"].getBool and knownLabel["label"].getStr=="North wood"
doAssert not knownLabel["position"].hasKey("labelSide") and knownLabel["items"]["oak_log"].getInt==11
labels.answers[0].delete("chestLabel")
let clearedLabel=finishObservation(labels,302)["containers"][0]
doAssert clearedLabel["label_observed"].getBool and clearedLabel["label"].kind==JNull

let pairStorage= %*{"storage":{"food":[{"x":7,"y":71,"z":0},{"x":8,"y":71,"z":0}]}}
let pair=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"category\":\"food\",\"item\":\"seeds\"}"),
  pairStorage,inventory,position,300)
pair.answers[0]= %*{"ok":true,"block":"chest","chestPeer":{"x":8,"y":71,"z":0},"containerSlots":54,
  "items":[{"item":"wheat_seeds","count":7},{"item":"wheat_seeds","count":9}]}
pair.answers[1]=pair.answers[0].copy()
pair.answers[1]["chestPeer"]= %*{"x":7,"y":71,"z":0}
pair.answers[^1]= %*{"ok":true,"registered_item":false}
let joined=finishObservation(pair,300)
doAssert joined["matching_observed_items"]== %*{"wheat_seeds":16}
doAssert joined["observed_containers"].getInt==1 and joined["complete"].getBool
doAssert joined["containers"][0]["included_in_totals"].getBool and
  not joined["containers"][1]["included_in_totals"].getBool
pair.answers[1].delete("chestPeer")
pair.answers[1]["containerSlots"]= %27
let changedPair=finishObservation(pair,301)
doAssert not changedPair["complete"].getBool and changedPair["unobserved_containers"].getInt==2
doAssert changedPair["matching_observed_items"].len==0

for name in ["seed","seeds","Seeds"]:
  let seeds=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments: $(%*{"item":name})),twoChests,inventory,position,300)
  seeds.answers[0]= %*{"ok":true,"block":"chest","containerSlots":27,"items":[{"item":"wheat_seeds","count":12},
    {"item":"wheat","count":9},{"item":"beetroot_seeds","count":3},{"item":"wheat_seeds","count":5}]}
  seeds.answers[1]= %*{"ok":false,"error":"block unavailable or outside observation range"}
  seeds.answers[^1]= %*{"ok":true,"registered_item":false}
  let unresolved=finishObservation(seeds,300)
  doAssert not unresolved["ok"].getBool and unresolved["invalid_query"].getBool
  doAssert unresolved["counts"].kind==JNull and not unresolved.hasKey("known_counts")
  doAssert unresolved["matching_observed_items"]== %*{"wheat_seeds":17,"beetroot_seeds":3},$unresolved
  doAssert not unresolved["complete"].getBool and "unknown" in unresolved["matching_scope"].getStr
let carrots=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"item\":\"carrots\"}"),twoChests,inventory,position,301)
carrots.answers[0]= %*{"ok":true,"block":"chest","items":[{"item":"carrot","count":4},{"item":"golden_carrot","count":1}]}
carrots.answers[1]= %*{"ok":true,"block":"chest","items":[]}
carrots.answers[^1]= %*{"ok":true,"registered_item":false}
let carrotResult=finishObservation(carrots,301)
doAssert carrotResult["complete"].getBool and carrotResult["matching_observed_items"]== %*{"carrot":4,"golden_carrot":1}
let nothing=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"item\":\"zzz\"}"),twoChests,inventory,position,302)
nothing.answers[0]= %*{"ok":true,"block":"chest","items":[{"item":"wheat","count":4}]}
nothing.answers[1]= %*{"ok":true,"block":"chest","items":[]}
nothing.answers[^1]= %*{"ok":true,"registered_item":false}
doAssert finishObservation(nothing,302)["matching_observed_items"].len==0
nothing.answers[^1]= %*{"ok":false}
doAssert not finishObservation(nothing,302).hasKey("invalid_query"),"an unavailable registry check is not a definitive answer"

# A partly observed search keeps a verified zero per chest, an unknown total,
# the chest's role apart from its material, and range apart from reachability.
let diamonds=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments:"{\"item\":\"diamond\"}"),twoChests,inventory,position,303)
diamonds.answers[0]= %*{"ok":true,"block":"chest","containerSlots":27,"items":[{"item":"cobblestone","count":64}]}
diamonds.answers[1]= %*{"ok":false,"error":"block unavailable or outside observation range"}
diamonds.answers[^1]= %*{"ok":true,"registered_item":true}
let partialDiamonds=finishObservation(diamonds,303)
doAssert partialDiamonds["counts"].kind==JNull and partialDiamonds["known_counts"]["diamond"].getInt==0
doAssert "observed chests only" in partialDiamonds["known_counts_scope"].getStr
doAssert partialDiamonds["containers"][0]["items"]["diamond"].getInt==0 and partialDiamonds["containers"][0]["block"].getStr=="chest"
let stoneChest=partialDiamonds["containers"][1]
doAssert stoneChest["storage_category"].getStr=="stone" and not stoneChest.hasKey("category")
doAssert stoneChest["contents"].getStr=="unknown" and "not a pathfinding or reachability result" in stoneChest["reason"].getStr
doAssert partialDiamonds["unobserved_containers"].getInt==1 and partialDiamonds["unobserved_by_storage_category"]== %*{"stone":1}
diamonds.answers[1]= %*{"ok":true,"block":"barrel","items":[]}
doAssert "the block there is barrel" in finishObservation(diamonds,304)["containers"][1]["reason"].getStr

# Plural requests match the singular or plural word of observed registry IDs,
# including words ending in "e" (axe) and "ch" (torch). Every material/type
# stays a separate observed count, custom stacks keep their actual counts and
# nothing matches a name with no observed stack.
let mixedChest= %*{"ok":true,"block":"chest","containerSlots":27,"items":[
  {"item":"iron_axe","count":1,"custom":true},{"item":"stone_axe","count":1},{"item":"iron_pickaxe","count":1},
  {"item":"wooden_pickaxe","count":1,"custom":true},{"item":"torch","count":20},{"item":"soul_torch","count":3},
  {"item":"chest","count":2},{"item":"trapped_chest","count":1},{"item":"chest_minecart","count":1},
  {"item":"carrot","count":4},{"item":"golden_carrot","count":1},{"item":"carrot_on_a_stick","count":1},
  {"item":"wheat_seeds","count":12},{"item":"beetroot_seeds","count":3},{"item":"torch","count":5}]}
proc matched(name: string, complete = true): JsonNode =
  ## Observed matches for an unregistered name across one readable chest and
  ## one chest that is readable only when `complete` is true.
  let request=beginFixtureObservation(ToolRequest(name:"inspect_storage",arguments: $(%*{"item":name})),twoChests,inventory,position,310)
  request.answers[0]=mixedChest
  request.answers[1]=if complete: %*{"ok":true,"block":"chest","items":[]} else: %*{"ok":false,"error":"block unavailable or outside observation range"}
  request.answers[^1]= %*{"ok":true,"registered_item":false}
  let finished=finishObservation(request,310)
  doAssert finished["invalid_query"].getBool and finished["counts"].kind==JNull,name
  doAssert finished["complete"].getBool==complete,name
  result=finished["matching_observed_items"]
doAssert matched("axes")== %*{"iron_axe":1,"stone_axe":1},$matched("axes")
doAssert matched("pickaxes")== %*{"iron_pickaxe":1,"wooden_pickaxe":1},$matched("pickaxes")
doAssert matched("iron_axes")== %*{"iron_axe":1}
doAssert matched("iron axes")== %*{"iron_axe":1}
doAssert matched("torches")== %*{"torch":25,"soul_torch":3},$matched("torches")
doAssert matched("chests")== %*{"chest":2,"trapped_chest":1,"chest_minecart":1},$matched("chests")
doAssert matched("carrots")== %*{"carrot":4,"golden_carrot":1,"carrot_on_a_stick":1}
doAssert matched("seeds",complete=false)== %*{"wheat_seeds":12,"beetroot_seeds":3}
for name in ["shovels","diamonds","axess","zzz","ax"]:
  doAssert matched(name).len==0,name

let traders=observation("inspect_villagers","{}")
doAssert traders.queryKind=="villagers" and traders.queries.len==1
let traderView = %*{"ok":true,"radius":24,"villagers":[],"truncated":false,"offers_known":false,"offers":nil}
traders.recordAnswer(0, $traderView)
let emptyTraders=finishObservation(traders,300)
doAssert emptyTraders["complete"].getBool and emptyTraders["villagers"].len==0
doAssert not emptyTraders["offers_known"].getBool and emptyTraders["offers"].kind==JNull
traderView["truncated"]= %true
traders.recordAnswer(0, $traderView)
doAssert not finishObservation(traders,301)["complete"].getBool
traders.recordAnswer(0, """{"ok":false,"error":"unavailable"}""")
let unknownTraders=finishObservation(traders,302)
doAssert not unknownTraders["ok"].getBool and unknownTraders["villagers"].kind==JNull
doAssert not unknownTraders["offers_known"].getBool and unknownTraders["offers"].kind==JNull
var rejectedTraderArgs=false
try: discard observation("inspect_villagers","{\"radius\":10000}")
except ValueError: rejectedTraderArgs=true
doAssert rejectedTraderArgs
