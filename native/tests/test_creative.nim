## Unit checks for creative showcase blueprints, ASCII blueprint parser safety, plaques, rails, and dwarven halls.

import
  std/[json, options, strutils, tables],
  jsony,
  minecraftfacts,
  bot/[blueprints, builder, crafting, mining, runner, smelting, types, upkeep],
  voice/speech

block creativeBlueprints:
  for kind in ["pyramid", "monument", "hanging_garden", "watchtower", "fishing_pier"]:
    let bp = resolveBlueprint(kind, "spruce")
    doAssert bp.name == kind, "unexpected blueprint name: " & bp.name
    doAssert bp.width <= 13 and bp.depth <= 13 and bp.height <= 8, "blueprint out of bounds: " & kind
    doAssert bp.cells.len >= 30 and bp.cells.len <= 450, "unexpected cell count: " & kind
  doAssert materialCounts(resolveBlueprint("pyramid")).getOrDefault("copper_block") >= 10
  doAssert materialCounts(resolveBlueprint("monument")).getOrDefault("copper_block") >= 8
  doAssert materialCounts(resolveBlueprint("hanging_garden", "spruce")).getOrDefault("dirt") == 9

block asciiBlueprintSafety:
  let pal = {'S': "minecraft:stone_bricks", 'C': "copper_block", 'T': "torch"}.toTable
  let layers = @[
    "SSS\nSCS\nSSS",
    ".S.\nSCS\n.S.",
    "...\n.T.\n..."
  ]
  let parsed = parseAsciiBlueprint("Mini Obelisk", pal, layers)
  doAssert parsed.ok, "expected valid ASCII blueprint: " & parsed.err
  doAssert parsed.bp.name == "ascii:mini_obelisk"
  doAssert parsed.bp.width == 3 and parsed.bp.depth == 3 and parsed.bp.height == 3
  doAssert parsed.bp.cells.len == 15

  # Disallowed blocks (tnt, lava, bedrock) must be rejected.
  let badPal = {'X': "tnt"}.toTable
  doAssert not parseAsciiBlueprint("boom", badPal, @["X"]).ok
  let badLava = {'L': "minecraft:lava_bucket"}.toTable
  doAssert not parseAsciiBlueprint("lava", badLava, @["L"]).ok

  # Unknown symbols and oversized footprints must be rejected.
  doAssert not parseAsciiBlueprint("unknown", pal, @["Z"]).ok
  doAssert not parseAsciiBlueprint("too_wide", pal, @["SSSSSSSSSSSSSS"]).ok

block creativeActionDispatch:
  var task: BotTask
  let view = ActorView(tick: 100, name: "Wayfarer", x: 0.5, y: 71.0, z: 0.5)

  let rSign = dispatchActionJson(task, view,
    """{"action":"place_sign","x":5,"y":71,"z":6,"lines":["Monument to","Human Stupidity","","- Wayfarer"]}""")
  doAssert rSign.ok and task.kind == tkPlaceSign and task.signLines[0] == "Monument to"

  let rRail = dispatchActionJson(task, view,
    """{"action":"lay_rails","x1":0,"y1":71,"z1":0,"x2":12,"y2":71,"z2":0}""")
  doAssert rRail.ok and task.kind == tkLayRails and task.railCells.len == 13

  let rHall = dispatchActionJson(task, view,
    """{"action":"dwarven_hall","length":10,"dir":"north","x":0,"y":60,"z":0}""")
  doAssert rHall.ok and task.kind == tkDwarvenHall and task.dwarvenLen == 10 and task.dwarvenDirZ == -1

  let rAscii = dispatchActionJson(task, view,
    """{"action":"build_ascii","name":"copper_arch","palette":{"S":"stone_bricks","C":"copper_block"},"layers":["S.S","S.S","SCS"]}""")
  doAssert rAscii.ok and task.kind == tkBuild and task.buildingKind == "ascii:copper_arch" and task.blueprint.cells.len == 7

block controlsKnowledgeAndVaultRouting:
  for q in ["VR controls", "Vivecraft inventory hotbar radial", "flatscreen PC controls", "Wayfolk voice mute HUD"]:
    let res = parseJson(toJson(lookupMinecraftFact(q)))
    doAssert res["ok"].getBool and res["known"].getBool, "controls query failed: " & q & " -> " & $res
    let src = res["facts"][0]["source"].getStr
    doAssert src.startsWith("knowledge/controls-and-vr.md#"), "unexpected source for " & q & ": " & src

  doAssert isValuableItem("diamond")
  doAssert isValuableItem("iron_ingot")
  doAssert isValuableItem("diamond_chestplate")
  doAssert not isValuableItem("wheat")

  let chests = @[
    ChestInfo(pos: (10, 71, 0), labels: @["Ore & Stone"]),
    ChestInfo(pos: (-12, 71, 3), labels: @["Dropoff"]),
    ChestInfo(pos: (-13, 71, 8), labels: @["Vault Valuables"]),
  ]
  let destDiamond = findSortDestination(chests, (-12, 71, 3), "diamond")
  doAssert destDiamond.isSome and destDiamond.get() == (-13, 71, 8), "diamonds must route to Vault Valuables"
  let destIron = findSortDestination(chests, (-12, 71, 3), "iron_ingot")
  doAssert destIron.isSome and destIron.get() == (-13, 71, 8), "iron ingots must route to Vault Valuables"
  let destCobble = findSortDestination(chests, (-12, 71, 3), "cobblestone")
  doAssert destCobble.isSome and destCobble.get() == (10, 71, 0), "cobblestone still routes to Ore & Stone"

block earlySurvivalAndSttPayloads:
  # 1. Cobblestone mining enables underground staircase fallback when surface stone is buried under swamp/dirt.
  let cobbleSpec = resolveMineTarget("cobblestone")
  doAssert cobbleSpec.underground and cobbleSpec.minTier == 0 and cobbleSpec.targetY == 52

  # 2. Mining cobblestone with 0 cobble and only oak logs auto-crafts a wooden_pickaxe.
  var mineTask: BotTask
  let woodView = ActorView(tick: 200, name: "Racha", x: 0.5, y: 63.0, z: 0.5,
    inventory: @[InvItem(slot: 0, item: "oak_log", id: 1, count: 3)])
  startMiningResource(mineTask, woodView, "cobblestone", 8)
  doAssert mineTask.minePhase == mnCheckChests
  handleMineReply(mineTask, woodView, "craftIngredients", """{"ok":true,"chests":[]}""")
  doAssert not mineTask.finished, "should plan wooden_pickaxe instead of failing: " & mineTask.message
  doAssert mineTask.craftQueue.len >= 3 and mineTask.craftQueue[^1].item == "wooden_pickaxe"

  # 3. Craft keep ("") keeps tool without dropping; "@place" enters cfPlace.
  var craftKeep: BotTask
  let pickView = ActorView(tick: 200, name: "Racha", x: 0.5, y: 63.0, z: 0.5,
    inventory: @[InvItem(slot: 2, item: "wooden_pickaxe", id: 2, count: 1)])
  startCraft(craftKeep, pickView, "wooden_pickaxe", 1, "")
  craftKeep.craftPhase = cfCraft
  craftKeep.craftStartCount = 0
  craftKeep.craftQueue.setLen(0)
  var inp = neutralInput(0, 0)
  var q: Option[BotQueryReq]
  stepCrafting(craftKeep, pickView, inp, q, initTable[string, int32]())
  doAssert craftKeep.finished and craftKeep.ok and "kept it" in craftKeep.message
  doAssert inp.selectSlot == 2

  var craftPlace: BotTask
  let chestView = ActorView(tick: 200, name: "Racha", x: 0.5, y: 63.0, z: 0.5,
    inventory: @[InvItem(slot: 0, item: "chest", id: 3, count: 1)])
  startCraft(craftPlace, chestView, "chest", 1, "@place")
  craftPlace.craftPhase = cfCraft
  craftPlace.craftStartCount = 0
  craftPlace.craftQueue.setLen(0)
  inp = neutralInput(0, 0)
  q = none(BotQueryReq)
  stepCrafting(craftPlace, chestView, inp, q, initTable[string, int32]())
  doAssert not craftPlace.finished and craftPlace.craftPhase == cfPlace

  var craftChest: BotTask
  let signView = ActorView(tick: 200, name: "Racha", x: 0.5, y: 63.0, z: 0.5,
    inventory: @[InvItem(slot: 0, item: "oak_sign", id: 5, count: 3)])
  startCraft(craftChest, signView, "oak_sign", 2, "@chest")
  craftChest.chests = @[ChestInfo(pos: (2, 63, 0))]
  craftChest.craftPhase = cfCraft
  craftChest.craftStartCount = 0
  craftChest.craftQueue.setLen(0)
  inp = neutralInput(0, 0)
  q = none(BotQueryReq)
  stepCrafting(craftChest, signView, inp, q, initTable[string, int32]())
  doAssert not craftChest.finished and craftChest.craftPhase == cfWalkChestOut

  # 4. Smelting places a carried furnace directly when none is found within 32 blocks.
  var smeltTask: BotTask
  let furnView = ActorView(tick: 200, name: "Racha", x: 0.5, y: 63.0, z: 0.5,
    inventory: @[InvItem(slot: 0, item: "furnace", id: 4, count: 1), InvItem(slot: 1, item: "oak_log", id: 1, count: 16)])
  startSmelting(smeltTask, furnView, "charcoal", 8)
  handleSmeltReply(smeltTask, furnView, "craftIngredients", """{"ok":true,"chests":[]}""")
  handleSmeltReply(smeltTask, furnView, "findBlocks", """{"rows":[]}""")
  doAssert not smeltTask.finished and smeltTask.smeltPhase == smPlaceFurnace

  # 5. STT payload: LFM keeps short ASR trigger; OpenRouter omni model gets strict verbatim prompt + reasoning disabled.
  let lfmBody = parseJson(buildTranscriptionPayload(
    SpeechConfig(baseUrl: "http://127.0.0.1:8001/v1", model: "lfm3-audio"), "\x00\x00"))
  doAssert lfmBody["messages"][0]["content"].getStr.strip == "Perform ASR in English."
  doAssert not lfmBody.hasKey("reasoning")

  let omniBody = parseJson(buildTranscriptionPayload(
    SpeechConfig(baseUrl: "https://openrouter.ai/api/v1", model: "qwen/qwen3.8-omni-flash"), "\x00\x00"))
  doAssert "strict verbatim speech-to-text" in omniBody["messages"][0]["content"].getStr
  doAssert omniBody["messages"][1]["content"].len == 2
  doAssert omniBody["messages"][1]["content"][0]["type"].getStr == "input_audio"
  doAssert omniBody["temperature"].getFloat == 0.0
  doAssert omniBody["max_tokens"].getInt == 160
  doAssert omniBody["reasoning"]["effort"].getStr == "none"

  # 6. Bundled knowledge base documents 1x2 player dimensions and doorway clearance.
  let dimRes = parseJson(toJson(lookupMinecraftFact("player dimensions doorway height")))
  doAssert dimRes["ok"].getBool and dimRes["known"].getBool, "player dimensions lookup failed: " & $dimRes
  doAssert "1 block wide and" in dimRes["facts"][0]["fact"].getStr
  doAssert "2 blocks tall" in dimRes["facts"][0]["fact"].getStr

  # 7. All core base blueprints have 3-block interior headroom (height 6), a door, and a clear 1x2 doorway.
  for kind in ["house", "large_house", "crafting_building", "storage_building"]:
    let bp = resolveBlueprint(kind, "oak")
    doAssert bp.height == 6, "expected 3-block headroom on " & kind
    doAssert materialCounts(bp).getOrDefault("oak_door") == 1, "expected mob-proof door on " & kind
    let doorX = bp.width div 2
    var hasDoor = false
    var blockedUpperDoorway = false
    for c in bp.cells:
      if c.dx == doorX and c.dz == 0 and c.dy == 1 and c.item == "oak_door": hasDoor = true
      if c.dx == doorX and c.dz == 0 and c.dy == 2: blockedUpperDoorway = true
    doAssert hasDoor and not blockedUpperDoorway, "doorway check failed on " & kind
  let bigHouseBp = resolveBlueprint("large_house", "oak")
  doAssert bigHouseBp.width == 7 and bigHouseBp.depth == 7 and bigHouseBp.height == 6
  doAssert materialCounts(bigHouseBp).getOrDefault("chest") == 2

  # 8. Builder site-picker refuses to crush farmland instead of falling back onto crops.
  var farmBuild: BotTask
  let farmView = ActorView(tick: 300, name: "Racha", x: 0.5, y: 64.0, z: 0.5)
  startBuild(farmBuild, farmView, "house", none(int), none(int), none(int), "")
  var farmReply = ""
  for x in -12..12:
    for z in -12..12:
      if farmReply.len > 0: farmReply.add ';'
      farmReply.add $x & ",63," & $z & ",farmland"
  for _ in 0..3:
    handleBuildReply(farmBuild, farmView, "region", farmReply)
  doAssert farmBuild.finished and not farmBuild.ok and "crops" in farmBuild.message

  # 9. Mob knowledge base documents explosion spilled-loot salvage and baby zombie / spider mob-proofing.
  let mobRes = parseJson(toJson(lookupMinecraftFact("creeper explosion spilled loot baby zombie mob-proofing")))
  doAssert mobRes["ok"].getBool and mobRes["known"].getBool, "mob-proofing lookup failed: " & $mobRes
  doAssert "5 minutes" in mobRes["facts"][0]["fact"].getStr
  doAssert isSalvageValuable("diamond") and isSalvageValuable("chest") and isSalvageValuable("iron_pickaxe")
  doAssert not isSalvageValuable("dirt")
