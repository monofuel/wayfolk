## Unit checks for creative showcase blueprints, ASCII blueprint parser safety, plaques, rails, and dwarven halls.

import
  std/[json, options, strutils, tables],
  jsony,
  game_actions, lua53, minecraftfacts,
  bot/[blueprints, build_checks, build_site, builder, crafting, creative, mining, road_review, roads, runner, smelting, types, upkeep],
  bot/lua_api,
  observations/block_map,
  policy/actors,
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

block fluidPaletteRejected:
  let parsed = parseAsciiBlueprint("pool", {'W': "water"}.toTable, @["WWW", "WWW"])
  doAssert not parsed.ok
  doAssert "fluids cannot be placed in build_design" in parsed.err
  # #218: fluid buckets are rejected with the same fluids hint.
  let bucketParsed = parseAsciiBlueprint("pool", {'W': "water_bucket"}.toTable, @["WWW", "WWW"])
  doAssert not bucketParsed.ok
  doAssert "fluids cannot be placed in build_design" in bucketParsed.err

block modelDesign:
  let offered = {"build_design": "build an original design"}.toOrderedTable
  let action = validateAction("""{"action":"build_design","name":"arch",
    "design":{"palette":[{"symbol":"S","item":"cobblestone"}],"layers":[["S.S","S.S"],["SSS"]]}}""",
    offered, 8, idle = true)
  let annex = validateAction("""{"action":"build_design","name":"annex",
    "design":{"palette":[{"symbol":"S","item":"cobblestone"},{"symbol":"D","item":"oak_door"}],
      "layers":[["SSS","S.S"],["SSS"]]}}""", offered, 8, idle = true)
  doAssert annex.arguments.design.get().palette == @[PaletteEntry(symbol: "S", item: "cobblestone")]
  try:
    discard validateAction("""{"action":"build_design","name":"annex",
      "design":{"palette":[{"symbol":"S","item":"cobblestone"}],
      "layers":[["SSS","S.A"],["SSS"]]}}""", offered, 8, idle = true)
    doAssert false, "undefined symbols must be reported before building"
  except ValueError as error:
    doAssert "Undefined symbol 'A' in layer 1, row 2, column 3" in error.msg
  let spec = action.arguments.design.get()
  let parsed = parseAsciiBlueprint("arch", {'S': "cobblestone"}.toTable,
    @[spec.layers[0].replace('/', '\n'), spec.layers[1]])
  doAssert parsed.ok
  let view = ActorView(tick: 100, x: -15.5, y: 71.0, z: -20.5)
  var task, resumed: BotTask
  startBuilding(task, view, parsed.bp.name, custom = some(parsed.bp))
  task.buildAdditive = true
  doAssert resumeTask(resumed, view, task.buildSnapshot())
  doAssert resumed.buildAdditive and resumed.blueprint.cells == parsed.bp.cells
  let existing = {resumed.origin: "torch"}.toTable
  resumed.planClearance(existing, resumed.blueprint.cells)
  doAssert resumed.finished and not resumed.ok and resumed.clearCells.len == 0

block spaceAsAirInDesign:
  # #150: local models pass ' ' for air in ASCII layers; normalize it to '.' instead of rejecting.
  let offered = {"build_design": "build an original design"}.toOrderedTable
  let action = validateAction("""{"action":"build_design","name":"arch",
    "design":{"palette":[{"symbol":"S","item":"cobblestone"}],"layers":[["S S","S.S"],["SSS"]]}}""",
    offered, 8, idle = true)
  let spec = action.arguments.design.get()
  doAssert spec.layers[0] == "S.S/S.S", "space must encode as air: " & spec.layers[0]
  try:
    discard validateAction("""{"action":"build_design","name":"arch",
      "design":{"palette":[{"symbol":"S","item":"cobblestone"}],"layers":[["S A"]]}}""",
      offered, 8, idle = true)
    doAssert false, "undeclared letters must still be rejected"
  except ValueError as error:
    doAssert "Undefined symbol 'A'" in error.msg

block spatialObservation:
  let args = BlockMapArguments(radius: some(1), vertical: some(1))
  let scan = renderBlockMap(args, (-8, 68, -2), 42, proc(pos: BlockPos): string =
    if pos.y == 67: "stone"
    elif pos.x == -9: ""
    elif pos == (-8, 68, -2): "water"
    else: "air")
  doAssert scan.bot == (-8, 68, -2) and scan.observed_at_tick == 42
  doAssert "X=-9..-7 right (+east), Z=-3..-1 down (+south), Y=67..69" in scan.map
  doAssert "Y=68\n?..\n?A.\n?..\nY=67\nBBB" in scan.map
  doAssert "A water, B stone" in scan.map
  doAssert (-7, 68, -2) in scan.walk_targets and (-9, 68, -2) notin scan.walk_targets

block additivePlotBetweenWalls:
  let parsed = parseAsciiBlueprint("shelter", {'S': "cobblestone"}.toTable, @["SSS\nS.S\nSSS"])
  doAssert parsed.ok
  let view = ActorView(x: 1.5, y: 64, z: 3.5)
  var ground: Table[BlockPos, string]
  for z in 0 .. 4:
    for x in 0 .. 2: ground[(x, 63, z)] = "grass_block"
    for y in 64 .. 66:
      ground[(-1, y, z)] = "stone_bricks"
      ground[(3, y, z)] = "stone_bricks"
  var task = BotTask(blueprint: parsed.bp, buildAdditive: true, siteBlocks: ground)
  pickFlatClearSite(task, view)
  doAssert task.buildPhase == bsCheckSiteReach and task.origin.x == 0, task.message
  for z in 0 .. 4: ground[(1, 63, z)] = "dirt_path"
  task = BotTask(blueprint: parsed.bp, buildAdditive: true, siteBlocks: ground)
  pickFlatClearSite(task, view)
  doAssert task.finished and not task.ok and "3x3 plot" in task.message

block authoredSouthEntrance:
  let design = parseAsciiBlueprint("workshop", {'S': "cobblestone"}.toTable,
    @["SSS\nSSS\nSSS", "SSS\nS.S\nS.S", "SSS\nS.S\nS.S", "SSS\nSSS\nSSS"])
  doAssert design.ok
  let oriented = design.bp.prepareAuthoredBlueprint()
  for cell in oriented.cells:
    doAssert (cell.dx, cell.dy, cell.dz) notin [(1,1,0), (1,2,0)]
  let lowRoof = parseAsciiBlueprint("shelter", {'S': "cobblestone"}.toTable,
    @["SSS\nSSS\nSSS", "S.S\n...\nS.S", "SSS\nSSS\nSSS"])
  doAssert lowRoof.ok
  try:
    discard lowRoof.bp.prepareAuthoredBlueprint()
    doAssert false, "a roofed room needs standing headroom"
  except ValueError as error:
    doAssert "headroom" in error.msg
    doAssert "3x3 footprint" in error.msg, "rejection must name the design footprint: " & error.msg
    doAssert "(1, 1..2, 1)" in error.msg, "rejection must name the blocked center column: " & error.msg
    doAssert "at least 4 layers" in error.msg, "height-3 roof must get the raise-the-roof guidance: " & error.msg
  let sealed5x5 = parseAsciiBlueprint("vault", {'S': "cobblestone"}.toTable,
    @["SSSSS\nSSSSS\nSSSSS\nSSSSS\nSSSSS",
      "SSSSS\nS...S\nS...S\nS...S\nSSSSS",
      "SSSSS\nS...S\nS...S\nS...S\nSSSSS",
      "SSSSS\nSSSSS\nSSSSS\nSSSSS\nSSSSS"])
  doAssert sealed5x5.ok
  try:
    discard sealed5x5.bp.prepareAuthoredBlueprint()
    doAssert false, "a sealed 5x5 room needs an entrance"
  except ValueError as error:
    doAssert "headroom" in error.msg
    doAssert "dy=1..2" in error.msg, "sealed large room must mention dy=1..2 edge guidance: " & error.msg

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

  # Air palette entries (air, minecraft:air, cave_air, void_air) are empty spaces and must never require carried items.
  let airPal = {'S': "cobblestone", 'A': "air", 'C': "minecraft:cave_air", 'V': "void_air"}.toTable
  let airParsed = parseAsciiBlueprint("enclosure_patch_air", airPal, @["SAS\nACA\nSVS"])
  doAssert airParsed.ok, "blueprint with explicit air symbols should parse cleanly: " & airParsed.err
  doAssert airParsed.bp.cells.len == 4
  let airCounts = materialCounts(airParsed.bp)
  doAssert airCounts.getOrDefault("cobblestone") == 4
  doAssert "air" notin airCounts and "cave_air" notin airCounts and "void_air" notin airCounts
  var manualBp = Blueprint(name: "manual_air", width: 2, height: 1, depth: 1, cells: @[
    BlueprintCell(dx: 0, dy: 0, dz: 0, item: "stone_bricks"),
    BlueprintCell(dx: 1, dy: 0, dz: 0, item: "air"),
    BlueprintCell(dx: 1, dy: 1, dz: 0, item: "minecraft:air"),
    BlueprintCell(dx: 1, dy: 2, dz: 0, item: "cave_air")
  ])
  let manualCounts = materialCounts(manualBp)
  doAssert manualCounts.len == 1 and manualCounts.getOrDefault("stone_bricks") == 1

  # Unknown symbols and oversized footprints must be rejected.
  doAssert not parseAsciiBlueprint("unknown", pal, @["Z"]).ok
  doAssert not parseAsciiBlueprint("too_wide", pal, @["SSSSSSSSSSSSSS"]).ok

  # #128 Creative scale upgrade: 10-symbol, 9-layer tower with roofs, lanterns, flower pots, banners & stairs
  # must validate cleanly through BOTH validateAction (1..12 palette, 1..10 layers) AND parseAsciiBlueprint!
  let towerPalette = {
    'S': "stone_bricks", 'P': "spruce_planks", 'R': "spruce_stairs", 'L': "lantern",
    'F': "flower_pot", 'B': "red_banner", 'G': "glass_pane", 'C': "copper_block",
    'D': "spruce_door", 'N': "spruce_fence"
  }.toTable
  let towerLayers = @[
    "SSS\nSPS\nSDS",
    "SGS\nP.P\nS.S",
    "SFS\nP.P\nSBS",
    "SSS\nPNP\nSSS",
    "SGS\nP.P\nSLS",
    "SSS\nPCP\nSSS",
    "RRR\nRPR\nRRR",
    ".C.\nCLC\n.C.",
    "...\n.L.\n..."
  ]
  let towerParsed = parseAsciiBlueprint("lantern_belltower", towerPalette, towerLayers)
  doAssert towerParsed.ok, "10-symbol 9-layer design should parse cleanly: " & towerParsed.err
  doAssert towerParsed.bp.height == 9 and towerParsed.bp.cells.len > 40

  var offered = initOrderedTable[string, string]()
  offered["build_design"] = "build an original structure"
  var palJson = newJArray()
  for sym, item in towerPalette:
    palJson.add %*{"symbol": $sym, "item": item}
  var layersJson = newJArray()
  for layer in towerLayers:
    var rowArr = newJArray()
    for row in layer.split('\n'): rowArr.add %row
    layersJson.add rowArr
  let validCall = %*{"action": "build_design", "name": "lantern_belltower",
    "design": {"palette": palJson, "layers": layersJson}}
  let validated = validateAction($validCall, offered, 8, idle = true)
  doAssert validated.choice == "build_design" and validated.arguments.design.isSome
  doAssert validated.arguments.design.get().palette.len == 10
  doAssert validated.arguments.design.get().layers.len == 9

  # Over-cap designs (>12 palette entries or >10 layers) must still be rejected cleanly.
  var tooManyLayers = newJArray()
  for _ in 0 .. 10: tooManyLayers.add %*["SSS"]
  var rejectedLayers = false
  try:
    discard validateAction($(%*{"action": "build_design", "name": "too_tall",
      "design": {"palette": [{"symbol": "S", "item": "stone_bricks"}], "layers": tooManyLayers}}),
      offered, 8, idle = true)
  except ValueError as err:
    rejectedLayers = "1 to 10 layers" in err.msg
  doAssert rejectedLayers, "11-layer design must be rejected"
  doAssert not parseAsciiBlueprint("too_tall_bp", {'S': "stone_bricks"}.toTable,
    @["S", "S", "S", "S", "S", "S", "S", "S", "S", "S", "S"]).ok

  var tooManyPal = newJArray()
  for i in 0 .. 12:
    tooManyPal.add %*{"symbol": $char(ord('A') + i), "item": "stone_bricks"}
  var rejectedPal = false
  try:
    discard validateAction($(%*{"action": "build_design", "name": "too_many_syms",
      "design": {"palette": tooManyPal, "layers": [["A"]]}}), offered, 8, idle = true)
  except ValueError as err:
    rejectedPal = "1 to 12 palette" in err.msg
  doAssert rejectedPal, "13-symbol design must be rejected"

  # Thin snow layers + gentle 1-block terrace + overhanging spruce leaves for build_design (buildAdditive)
  # must succeed in pickFlatClearSite, while steep cliffs (slope >= 2) are still rejected.
  let wellBp = parseAsciiBlueprint("stone_courtyard_well", {'S': "stone_bricks", 'L': "lantern"}.toTable,
    @["SSS\nS.S\nSSS", "S.S\n...\nS.S", "SSS\nSLS\nSSS"])
  doAssert wellBp.ok
  var snowTask = BotTask(kind: tkBuild, buildingKind: wellBp.bp.name, blueprint: wellBp.bp,
    buildAdditive: true, buildPhase: bsPickSite, buildAnchorPos: some((0, 71, 0)))
  for x in -14 .. 14:
    for z in -14 .. 14:
      let gy = if x >= 1: 71 else: 70 # gentle 1-block terrace across the yard
      snowTask.siteBlocks[(x, gy, z)] = if x == 1: "cobblestone" else: "grass_block"
      snowTask.siteBlocks[(x, gy + 1, z)] = if (x + z) mod 2 == 0: "snow" else: "short_grass"
      if x in -1 .. 4 and z in -1 .. 4:
        snowTask.siteBlocks[(x, gy + 4, z)] = "spruce_leaves"
  pickFlatClearSite(snowTask, ActorView(x: 0.5, y: 71.0, z: 0.5))
  doAssert not snowTask.finished and snowTask.buildPhase == bsCheckSiteReach,
    "thin snow + gentle 1-block terrace + overhead spruce leaves must allow build_design: " & snowTask.message

  var cliffTask = BotTask(kind: tkBuild, buildingKind: wellBp.bp.name, blueprint: wellBp.bp,
    buildAdditive: true, buildPhase: bsPickSite, buildAnchorPos: some((0, 71, 0)))
  for x in -14 .. 14:
    for z in -14 .. 14:
      let gy = 70 + (abs(x) mod 3) * 2 # steep 2-to-4-block jagged cliffs everywhere
      cliffTask.siteBlocks[(x, gy, z)] = "stone"
  pickFlatClearSite(cliffTask, ActorView(x: 0.5, y: 71.0, z: 0.5))
  doAssert cliffTask.finished and not cliffTask.ok, "steep cliffs must still be rejected for build_design"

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

  stepCrafting(craftPlace, chestView, inp, q, initTable[string, int32]())
  doAssert q.isNone and craftPlace.kind == tkBaseUpkeep
  handleUpkeepReply(craftPlace,chestView,"craftIngredients","""{"ok":true,"chests":[]}""")
  handleUpkeepReply(craftPlace,chestView,"chestDestinations","""{"ok":true,"chests":[]}""")
  doAssert craftPlace.finished and not craftPlace.ok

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
  doAssert not craftChest.finished and craftChest.craftPhase == cfFindChestOut
  handleCraftReply(craftChest,signView,"chestDestinations","""{"ok":true,"chests":[]}""")
  doAssert craftChest.finished and not craftChest.ok and craftChest.targetChest.isNone

  # 4. Smelting places a carried furnace directly when none is found within 32 blocks.
  var smeltTask: BotTask
  let furnView = ActorView(tick: 200, name: "Racha", x: 0.5, y: 63.0, z: 0.5,
    inventory: @[InvItem(slot: 0, item: "furnace", id: 4, count: 1), InvItem(slot: 1, item: "oak_log", id: 1, count: 16)])
  # Snowhaven: an invented recipe put twelve finished torches in the input slot.
  var torchView = furnView
  torchView.inventory.add InvItem(slot: 2, item: "torch", count: 12)
  startSmelting(smeltTask, torchView, "torch", 12)
  handleSmeltReply(smeltTask, torchView, "craftIngredients", """{"ok":true,"chests":[]}""")
  handleSmeltReply(smeltTask, torchView, "findBlocks", """{"rows":[{"x":1,"y":63,"z":1}]}""")
  doAssert smeltTask.finished and not smeltTask.ok and smeltTask.smeltInput.len == 0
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
  var quadrants: array[4,string]
  for x in -12..12:
    for z in -12..12:
      let index = ord(x > 0) + 2*ord(z > 0)
      if quadrants[index].len > 0: quadrants[index].add ';'
      quadrants[index].add $x & ",63," & $z & ",farmland"
  for farmReply in quadrants:
    handleBuildReply(farmBuild, farmView, "region", farmReply)
  doAssert farmBuild.finished and not farmBuild.ok and "crops" in farmBuild.message

  # 9. Mob knowledge base documents explosion spilled-loot salvage and baby zombie / spider mob-proofing.
  let mobRes = parseJson(toJson(lookupMinecraftFact("creeper explosion spilled loot baby zombie mob-proofing")))
  doAssert mobRes["ok"].getBool and mobRes["known"].getBool, "mob-proofing lookup failed: " & $mobRes
  doAssert "5 minutes" in mobRes["facts"][0]["fact"].getStr
  doAssert isSalvageValuable("diamond") and isSalvageValuable("chest") and isSalvageValuable("iron_pickaxe")
  doAssert not isSalvageValuable("dirt")

block railTurnsPortalSuppliesAndAquiferAscent:
  # 1. Powered rails CANNOT curve on 90-degree turns and must never be placed unpowered.
  let lCells: seq[BlockPos] = @[(0, 71, 0), (1, 71, 0), (2, 71, 0), (2, 71, 1), (2, 71, 2)]
  doAssert not isRailTurn(lCells, 0)
  doAssert not isRailTurn(lCells, 1)
  doAssert isRailTurn(lCells, 2), "90-degree bend at index 2 must be detected as a turn"
  doAssert not isRailTurn(lCells, 3)
  doAssert not isRailTurn(lCells, 4)

  var railTask = BotTask(
    kind: tkLayRails, railPhase: rlInspectCol, railCells: lCells, railIdx: 2,
    deadlineTick: 5000
  )
  let railView = ActorView(
    tick: 100, x: 2.5, y: 71.0, z: 0.5,
    inventory: @[
      InvItem(item: "rail", count: 8),
      InvItem(item: "powered_rail", count: 4),
      InvItem(item: "redstone_torch", count: 4),
    ]
  )
  # Flat solid ground at Y=70 around (2, 71, 0) with air at Y=71.
  var railRegion = ""
  for dx in -1..1:
    for dz in -1..1:
      if railRegion.len > 0: railRegion.add ';'
      railRegion.add $(2 + dx) & ",70," & $(0 + dz) & ",stone"
  handleLayRailsReply(railTask, railView, "region", railRegion)
  doAssert railTask.targetItem == "rail",
    "index 2 is a 90-degree turn and must use regular rail, got: " & railTask.targetItem

  # On a straight segment WITHOUT redstone torches, must use regular rail (never unpowered powered_rail brake).
  var unpowTask = BotTask(
    kind: tkLayRails, railPhase: rlInspectCol,
    railCells: @[(0, 71, 0), (1, 71, 0), (2, 71, 0), (3, 71, 0)], railIdx: 2,
    deadlineTick: 5000
  )
  let noTorchView = ActorView(
    tick: 100, x: 2.5, y: 71.0, z: 0.5,
    inventory: @[InvItem(item: "rail", count: 8), InvItem(item: "powered_rail", count: 4)]
  )
  handleLayRailsReply(unpowTask, noTorchView, "region", railRegion)
  doAssert unpowTask.targetItem == "rail",
    "straight powered_rail without redstone_torch must fall back to regular rail, got: " & unpowTask.targetItem

  for street in ["cobblestone", "bricks", "cobbled_deepslate", "gravel", "dirt_path", "spruce_planks"]:
    var crossing = BotTask(kind: tkLayRails, railPhase: rlInspectCol, railCells: lCells, railIdx: 2)
    crossing.handleLayRailsReply(railView, "region", "2,70,0," & street)
    doAssert crossing.finished and not crossing.ok and crossing.railIdx == 2

  # Short dead-end rail stub (< 6 blocks) must be refused upfront.
  var stubRail: BotTask
  startLayRails(stubRail, railView, 0, 71, 0, 3, 71, 0)
  doAssert stubRail.finished and not stubRail.ok and "stub" in stubRail.message

  # 2. Knowledgebase documents powered rails cannot curve on turns.
  let railFact = parseJson(toJson(lookupMinecraftFact("powered rails turns corners")))
  doAssert railFact["ok"].getBool and railFact["known"].getBool, "rail turn lookup failed: " & $railFact
  doAssert "playing-minecraft.md" in railFact["facts"][0]["source"].getStr
  doAssert "curve" in railFact["facts"][0]["fact"].getStr.toLowerAscii

  # 3. Partial Nether portal & masonry guard: refuse upfront when short instead of placing floating blocks.
  var portalTask: BotTask
  let poorView = ActorView(
    tick: 400, name: "Wayfarer", x: 0.5, y: 71.0, z: 0.5,
    inventory: @[InvItem(item: "obsidian", count: 2), InvItem(item: "cobblestone", count: 64)]
  )
  startBuild(portalTask, poorView, "nether_portal", some(0), some(71), some(0), "")
  handleBuildReply(portalTask, poorView, "craftIngredients", """{"ok":true,"chests":[]}""")
  doAssert portalTask.finished and not portalTask.ok and "obsidian" in portalTask.message,
    "nether_portal with only 2 obsidian must refuse upfront: " & portalTask.message

  var poorTower: BotTask
  let poorStoneView = ActorView(
    tick: 400, name: "Wayfarer", x: 0.5, y: 71.0, z: 0.5,
    inventory: @[InvItem(item: "cobblestone", count: 20), InvItem(item: "spruce_log", count: 16)]
  )
  startBuild(poorTower, poorStoneView, "watchtower", some(0), some(71), some(0), "")
  handleBuildReply(poorTower, poorStoneView, "craftIngredients", """{"ok":true,"chests":[]}""")
  doAssert poorTower.finished and not poorTower.ok and "not starting a partial build" in poorTower.message,
    "watchtower with only 20 cobble must refuse upfront: " & poorTower.message

  # 4. Redesigned guard tower: 7x6x7 spider-proof overhang deck (dy=4) + eye-level fence slits on all 4 sides.
  let wt = resolveBlueprint("watchtower", "spruce")
  doAssert wt.width == 7 and wt.depth == 7 and wt.height == 6
  var eyeSlits = 0
  var overhangEdge = 0
  var ladderLevels: set[1..4]
  for c in wt.cells:
    if c.dy == 2 and c.item == "spruce_fence": inc eyeSlits
    if c.dy == 4 and (c.dx == 0 or c.dx == 6 or c.dz == 0 or c.dz == 6): inc overhangEdge
    if c.dx == 3 and c.dz == 4 and c.dy in 1..4 and c.item == "ladder" and c.facing == "north":
      ladderLevels.incl c.dy
  doAssert eyeSlits == 6, "watchtower should have sightlines on all four walls"
  doAssert ladderLevels == {1, 2, 3, 4}, "the lookout ladder must reach through the deck"
  doAssert overhangEdge == 24, "watchtower must have full 1-block outward anti-spider overhang lip, got " & $overhangEdge

  # Fishing pier back railing (dz=6) must be fully fenced so players cannot walk off the back edge.
  let pier = resolveBlueprint("fishing_pier", "spruce")
  var backFences = 0
  for c in pier.cells:
    if c.dz == 6 and c.dy == 1 and c.item == "spruce_fence": inc backFences
  doAssert backFences == 5, "fishing_pier back edge must be fully fenced, got " & $backFences

  # 5. Roads are 3 blocks wide with clean corner junctions.
  var obstacle: BlockPos
  var shop = initTable[BlockPos,string]()
  for x in -19.. -17: shop[(x,71,10)] = "spruce_slab"
  doAssert shop.roadDefect((-18,71,10),false,obstacle) == ""
  shop[(-19,72,10)] = "cobblestone"
  doAssert "obstructs" in shop.roadDefect((-18,71,10),false,obstacle)
  shop.del((-19,72,10))
  shop[(-17,74,10)] = "vine"
  doAssert "vine" in shop.roadDefect((-18,71,10),false,obstacle) and obstacle == (-17,74,10)
  shop.del((-17,74,10))

  # #175: passable road fixtures (torches, signs, plates, carpets) must not fail
  # road verification, while real obstructions like cobblestone and fern still do.
  for fixture in ["torch", "wall_torch", "soul_torch", "redstone_wall_torch",
      "oak_sign", "oak_wall_sign", "oak_pressure_plate", "oak_button",
      "red_carpet", "moss_carpet", "cave_air", "snow_layer"]:
    shop[(-19,72,10)] = fixture
    doAssert shop.roadDefect((-18,71,10),false,obstacle) == "",
      "passable fixture " & fixture & " must not obstruct the road"
    shop.del((-19,72,10))
  shop[(-19,72,10)] = "cobblestone"
  doAssert "obstructs" in shop.roadDefect((-18,71,10),false,obstacle),
    "cobblestone in road headroom must still be flagged"
  shop.del((-19,72,10))
  shop[(-18,73,10)] = "fern"
  doAssert "fern" in shop.roadDefect((-18,71,10),false,obstacle),
    "fern in road headroom must still be flagged"
  shop.del((-18,73,10))

  shop.del((-18,71,10))
  shop[(-18,70,10)] = "spruce_slab"
  shop.del((-17,71,10))
  doAssert "Missing" in shop.roadDefect((-18,70,10),false,obstacle)

  let road = buildRoadCells(0, 0, 5, 0, 64)
  var flatLane = initTable[BlockPos,string]()
  for z in -344.. -342: flatLane[(-12,64,z)] = "dirt_path"
  for x in [-13,-11]: flatLane[(x,64,-343)] = "dirt_path"
  doAssert flatLane.roadDefect((-12,64,-343),true,obstacle) == ""
  flatLane.del((-12,64,-343))
  flatLane[(-12,65,-343)] = "dirt_path"
  doAssert "grade" in flatLane.roadDefect((-12,65,-343),true,obstacle)
  var laneNeg, laneZero, lanePos = 0
  for cell in road:
    if cell.z == -1: inc laneNeg
    elif cell.z == 0: inc laneZero
    elif cell.z == 1: inc lanePos
  doAssert laneNeg >= 5 and laneZero >= 5 and lanePos >= 5, "road must be 3 blocks wide"

  # The deduplicated inside bend shares an edge with the next leg.
  var bend: BotTask
  bend.startBuildRoad(ActorView(y:64),0,0,5,5)
  bend.targetPos = (4,63,1)
  doAssert bend.verge.isNone
  bend.targetPos = (2,63,1)
  doAssert bend.verge.get == (2,63,2)
  doAssert not bend.verge.get.clearVerge("2,63,2,grass_block;2,62,2,dirt;2,64,3,oak_door",ActorView())

  bend.roadPhase = rdPlaceCobble
  doAssert bend.verge.get == (1,63,2)
  doAssert bend.verge.get.clearVerge("1,63,2,grass_block;1,62,2,stone;2,63,2,water",ActorView())

  # Snowhaven turn. Keep a plain verge and crops, join the missing inside tile.
  var shoulder: Table[BlockPos,string]
  shoulder[(-6,69,34)] = "grass_block"
  shoulder[(-6,68,34)] = "dirt"
  shoulder[(-7,69,34)] = "dirt_path"
  doAssert not shoulder.missingShoulder((-6,69,34))
  shoulder[(-6,69,35)] = "dirt_path"
  doAssert shoulder.missingShoulder((-6,69,34))
  shoulder[(-5,69,34)] = "farmland"
  doAssert not shoulder.missingShoulder((-6,69,34))

  # A partial road that times out after a skipped door is not a finished route.
  var partial: BotTask
  var roadInput: ActorInput
  var roadQuery: Option[BotQueryReq]
  partial.startBuildRoad(ActorView(y:64),0,0,5,0)
  partial.roadPlaced = 1
  partial.stepRoadOrFarm(ActorView(tick:partial.deadlineTick),roadInput,roadQuery)
  doAssert partial.finished and not partial.ok and "Deadline" in partial.message

  # 6. Standing sign overhead-clearance check nudges out from under overhanging stone_bricks.
  var signTask: BotTask
  let signView = ActorView(tick: 450, x: 5.5, y: 71.0, z: 5.5,
    inventory: @[InvItem(item: "oak_sign", count: 1)])
  startPlaceSign(signTask, signView, (5, 71, 6), ["Vaulted Gallery", "", "", ""])
  signTask.signPhase = sgInspectSpot
  var signRegion = "5,70,6,grass_block;5,71,6,air;5,72,6,stone_bricks;" &
    "6,70,6,grass_block;6,71,6,air;6,72,6,air"
  handlePlaceSignReply(signTask, signView, "region", signRegion)
  doAssert not signTask.finished and signTask.signPhase == sgPlace and signTask.targetPos == (6, 71, 6),
    "sign under overhanging block must nudge to clear open neighbor, got: " & $signTask.targetPos

  for below in ["dirt_path", "stone_stairs", "spruce_slab", "torch", "rail", "farmland", "chest"]:
    var blocked = BotTask(kind: tkPlaceSign, targetPos: (0, 1, 0), signPhase: sgInspectSpot)
    blocked.handlePlaceSignReply(signView, "region", "0,0,0," & below)
    doAssert blocked.finished and not blocked.ok
  var lane = BotTask(kind: tkPlaceSign, targetPos: (0, 1, 0), signPhase: sgInspectSpot)
  lane.handlePlaceSignReply(signView, "region", "0,0,0,stone;-1,0,0,spruce_slab;1,0,0,spruce_slab")
  doAssert lane.finished and not lane.ok
  signTask.signPhase = sgWrite
  signTask.handlePlaceSignReply(signView, "interact", """{"ok":true}""")
  doAssert not signTask.finished and signTask.signPhase == sgVerify
  var unreadable = signTask
  unreadable.handlePlaceSignReply(signView, "inspect",
    """{"ok":true,"block":"oak_sign","front":["","","",""],"back":["Vaulted Gallery","","",""]}""")
  doAssert unreadable.finished and not unreadable.ok
  signTask.handlePlaceSignReply(signView, "inspect",
    """{"ok":true,"block":"oak_sign","front":["Vaulted Gallery","","",""],"back":["Vaulted Gallery","","",""]}""")
  doAssert signTask.finished and signTask.ok

  # Midair sign target snaps straight down to solid ground beneath it.
  var midair = BotTask(kind: tkPlaceSign, targetPos: (-22, 70, -343), signPhase: sgInspectSpot)
  let midairRegion = "-22,67,-343,grass_block;-22,68,-343,air;-22,69,-343,air"
  midair.handlePlaceSignReply(signView, "region", midairRegion)
  doAssert not midair.finished and midair.signPhase == sgPlace and midair.targetPos == (-22, 68, -343),
    "midair sign must snap down to ground, got: " & $midair.targetPos

  # 7. Existing mineshaft reuse + surface escape finishes cleanly without claiming cobblestone mined.
  var reuseMine: BotTask
  let surfView = ActorView(tick: 480, x: 0.5, y: 71.0, z: 0.5,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1)])
  startMiningResource(reuseMine, surfView, "iron", 8, "")
  reuseMine.minePhase = mnPickShaft
  # Build a carved 3-step descending stone staircase heading +X from (2, 71, 0).
  var shaftRegion = "2,70,0,stone;2,71,0,air;2,72,0,air;" &
    "3,69,0,stone;3,70,0,air;3,71,0,air;" &
    "4,68,0,stone;4,69,0,air;4,70,0,air;" &
    "5,67,0,stone;5,68,0,air;5,69,0,air"
  handleMineReply(reuseMine, surfView, "region", shaftRegion)
  doAssert reuseMine.minePhase == mnWalkShaft and reuseMine.mineWaypoints.len == 1 and
    reuseMine.mineWaypoints[0] == (2, 71, 0) and reuseMine.mineDirX == 1,
    "mnPickShaft must reuse existing descending mineshaft instead of digging a new hole"

  var ascDone: BotTask
  let topView = ActorView(tick: 490, x: 0.5, y: 71.0, z: 0.5, onGround: true)
  startMiningResource(ascDone, topView, "surface", 1, "")
  handleMineReply(ascDone, topView, "region", "0,72,0,air;0,73,0,air")
  doAssert ascDone.finished and ascDone.ok and "cobblestone" notin ascDone.message.toLowerAscii,
    "surface escape must never claim cobblestone mined: " & ascDone.message

  # Direct tool calls must not start the old westward shaft below a known base.
  block:
    var
      direct: BotTask
      controls: ActorInput
      request: Option[BotQueryReq]
    startMiningResource(direct, surfView, "surface", 1)
    direct.mineHome = some((0,85,0))
    direct.mineRoute = @[(3,74,0),(2,73,0),(0,71,0)]
    direct.stepMiningResource(surfView,controls,request,initTable[string,int32]())
    doAssert direct.minePhase == mnReturnSurface and not controls.mine
    doAssert direct.mineWaypoints == @[(0,85,0),(3,74,0),(2,73,0)]

  # 8. Dry ascending shaft hitting overhead water must bypass horizontally instead of digging into the aquifer.
  var ascTask: BotTask
  let dryDeep = ActorView(
    tick: 500, x: 0.5, y: 32.0, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1)]
  )
  startMiningResource(ascTask, dryDeep, "surface", 1, "")
  ascTask.mineShaftRetries = 10 # even after >=8 retries, dry ascent must keep bypassing up to 24!
  ascTask.mineTurns = 3
  # Surround (nx, ny+1, nz) with water in all directions.
  var wetCeiling = ""
  for x in -3..3:
    for z in -3..3:
      if wetCeiling.len > 0: wetCeiling.add ';'
      wetCeiling.add $x & ",34," & $z & ",water"
  handleMineReply(ascTask, dryDeep, "region", wetCeiling)
  doAssert ascTask.mineAscending and ascTask.mineBypassSteps == 8 and ascTask.minePhase == mnShaftCheck,
    "dry ascending must bypass overhead aquifer horizontally instead of carving into water"

block runnerSplitRoundtrip:
  var t: BotTask
  let v = ActorView(tick: 400, x: 2.0, y: 64.0, z: 3.0, health: 20, onGround: true,
    players: @[PlayerInfo(id: 7, name: "Monofuel", x: 10.0, y: 64.0, z: 3.0)])
  let res = dispatchActionJson(t, v, """{"action":"join_party","leader":"Monofuel","role":"scout","goal":"explore"}""")
  doAssert res.ok and t.kind == tkParty and t.partyRole == "scout" and t.partyGoal == "explore"
  let saved = serializeTask(t)
  doAssert saved != nil and saved{"kind"}.getStr == "party" and saved{"leader"}.getStr == "Monofuel"
  var resumed: BotTask
  doAssert resumeTask(resumed, v, saved)
  doAssert resumed.kind == tkParty and resumed.partyRole == "scout" and resumed.partyGoal == "explore"
  var inp = neutralInput(0, 0)
  var q = none(BotQueryReq)
  stepTask(resumed, v, inp, q, initTable[string, int32]())
  doAssert q.isSome and q.get().kind == "survival"
  clearTask(resumed)
  doAssert resumed.kind == tkNone

block asciiDoorHeadroomValidation:
  let blocked = parseAsciiBlueprint("stone_well_shelter",
    {'C': "cobblestone", 'D': "iron_door"}.toTable,
    @["CCC\nCCC\nCCC", "CDC\nC.C\nCCC", "CCC\nC.C\nCCC"])
  doAssert not blocked.ok and "blocked overhead" in blocked.err,
    "door blocked by cobblestone at dy+1 must be rejected"

  let twoLayerDoor = parseAsciiBlueprint("oak_shed",
    {'C': "cobblestone", 'D': "oak_door"}.toTable,
    @["CCC\nCCC\nCCC", "CDC\nC.C\nCCC", "CDC\nC.C\nCCC", "CCC\nCCC\nCCC"])
  doAssert twoLayerDoor.ok, "explicit upper door half must be accepted: " & twoLayerDoor.err
  var doorCells = 0
  for c in twoLayerDoor.bp.cells:
    if c.item == "oak_door": inc doorCells
  doAssert doorCells == 1, "upper door half must deduplicate to 1 lower placement, got " & $doorCells

block roadNavFailAbortsAfterSixUnreachableCells:
  # #178: consecutive unreachable road cells must fail fast instead of walking every remaining tile.
  var cells: seq[BlockPos]
  for i in 0..<10: cells.add (-3 + i, 67, -11)
  var task = BotTask(kind: tkBuildRoad, roadPhase: rdWalkCell, deadlineTick: 100000,
    roadCells: cells, roadIdx: 0, roadCenter: (-3, 67, -11))
  var view = ActorView(x: 40.5, y: 67.0, z: 40.5, tick: 10, onGround: true)
  var input: ActorInput
  var query: Option[BotQueryReq]
  for i in 1..6:
    task.nav.failed = true
    task.stepRoadOrFarm(view, input, query)
    if task.finished: break
  doAssert task.finished and not task.ok, task.message
  doAssert "consecutive unreachable cells" in task.message, task.message
  doAssert task.placeRetries == 6
  doAssert task.roadIdx < task.roadCells.len, "must abort before walking all remaining cells"

block roadArrivalResetsNavFailCounter:
  # #178: a successful arrival at a road cell resets the consecutive-failure counter.
  var cells: seq[BlockPos]
  for i in 0..<4: cells.add (-3 + i, 67, -11)
  var task = BotTask(kind: tkBuildRoad, roadPhase: rdWalkCell, deadlineTick: 100000,
    roadCells: cells, roadIdx: 1, roadCenter: (-3, 67, -11), placeRetries: 4)
  var view = ActorView(x: -1.5, y: 67.0, z: -10.5, tick: 10, onGround: true)
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.stepRoadOrFarm(view, input, query)
  doAssert task.placeRetries == 0 and task.roadPhase == rdInspectCol, task.message

block readRoadWithoutShovelHintsCrafting:
  # #178: an unpaved dirt gap with no shovel carried must tell the LLM to craft one first.
  var task = BotTask(kind: tkBuildRoad, roadPhase: rdReadRoad, deadlineTick: 100000,
    roadCells: @[(-3, 67, -11)], roadIdx: 0, roadCenter: (-3, 67, -11), roadHeight: 67)
  var view = ActorView(x: -2.5, y: 67.0, z: -10.5, tick: 10, onGround: true)
  task.readRoad(view, "region", "-3,66,-11,grass_block")
  doAssert task.finished and not task.ok, task.message
  doAssert "Unpaved gap at " in task.message, task.message
  doAssert "no shovel carried; craft a stone or iron shovel" in task.message, task.message

block buildRoadFailsFastOnUnpavedDirtWithoutShovel:
  # #187: an unpaved dirt gap with no shovel must fail fast instead of silently
  # skipping every dirt tile until the deadline.
  var task = BotTask(kind: tkBuildRoad, roadPhase: rdInspectCol, deadlineTick: 100000,
    roadCells: @[(-3, 67, -11)], roadIdx: 0, roadCenter: (-3, 67, -11))
  var view = ActorView(x: -3.5, y: 67.0, z: -11.5, tick: 10, onGround: true)
  task.handleRoadReply(view, "region", "-3,66,-11,grass_block;-3,67,-11,air;-3,65,-11,stone")
  doAssert task.finished and not task.ok, task.message
  doAssert "no shovel carried; craft a stone or iron shovel" in task.message, task.message

block buildRoadAllowsCobbleOverWaterWithoutShovel:
  # #187: water tiles still accept carried cobblestone without a shovel.
  var task = BotTask(kind: tkBuildRoad, roadPhase: rdInspectCol, deadlineTick: 100000,
    roadCells: @[(-3, 67, -11)], roadIdx: 0, roadCenter: (-3, 67, -11))
  var view = ActorView(x: -3.5, y: 67.0, z: -11.5, tick: 10, onGround: true,
    inventory: @[InvItem(item: "cobblestone", count: 64)])
  task.handleRoadReply(view, "region", "-3,66,-11,water;-3,67,-11,air")
  doAssert not task.finished, task.message
  doAssert task.roadPhase == rdPlaceCobble and task.targetItem == "cobblestone", task.message

block buildDesignRangeRejectionNamesSiteAndOmitHint:
  # #179: an out-of-range explicit build site must name the requested coords,
  # footprint size, bot position, and the omit-x/y/z hint instead of a bare warning.
  var L = newstate()
  defer: L.close()
  L.openlibs()
  cur = Folk(name: "TestFolk", entityId: 1, slot: 0, memory: %*{},
    lastView: ActorView(x: 10.0, y: 64.0, z: -28.0))
  registerBotApi(L)
  let err = L.load("""
    local ok, msg = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS" }, 40, 64, 40, true)
    assert(ok == false, "out-of-range site must be rejected")
    assert(msg:find("The footprint must fit within 24 blocks on X/Z and its floor within 12 on Y.", 1, true), msg)
    assert(msg:find("Requested (40,64,40) (3x1) from your position (10,64,-28)", 1, true), msg)
    assert(msg:find("omit x/y/z for automatic plot selection", 1, true), msg)
  """, "range_check")
  doAssert err == "", "build_design range rejection check failed: " & err

block buildDesignRangeRejectionAddsBoundsHint:
  # #221: an out-of-range explicit build site lists the allowed origin bounds
  # unless a sign-flip hint already applies.
  var L = newstate()
  defer: L.close()
  L.openlibs()
  cur = Folk(name: "TestFolk", entityId: 1, slot: 0, memory: %*{},
    lastView: ActorView(x: 10.0, y: 64.0, z: -28.0))
  registerBotApi(L)
  let err = L.load("""
    local ok, msg = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS" }, 40, 64, -10, true)
    assert(ok == false, "out-of-range site must be rejected")
    assert(msg:find("Allowed origin X=", 1, true), msg)
    assert(msg:find("Z=", 1, true), msg)
    assert(not msg:find("Did you mean", 1, true), msg)
    assert(msg:find("Walk closer first: walk_to (41,64,-10).", 1, true), msg)
    local ok2, msg2 = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS" }, 10, 64, 30, true)
    assert(ok2 == false, "sign-flipped site must be rejected")
    assert(msg2:find("Did you mean", 1, true), msg2)
    assert(not msg2:find("Allowed origin", 1, true), msg2)
    assert(not msg2:find("Walk closer first", 1, true), msg2)
    local ok3, msg3 = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS" }, 120, 90, -120, true)
    assert(ok3 == false, "far site must be rejected")
    assert(msg3:find("Walk closer first: walk_to (58,76,-76).", 1, true), msg3)
  """, "bounds_check")
  doAssert err == "", "build_design bounds hint check failed: " & err

block buildAsciiCollisionNamesClearOriginShifts:
  # #226: a footprint colliding with a completed build names exact non-colliding origin shifts.
  var L = newstate()
  defer: L.close()
  L.openlibs()
  cur = Folk(name: "TestFolk", entityId: 1, slot: 0,
    memory: %*{"basePlan": {"buildings": [
      {"kind": "workshop", "x": -30, "y": 64, "z": -303, "w": 3, "d": 3}]}},
    lastView: ActorView(x: -30.0, y: 64.0, z: -302.0))
  registerBotApi(L)
  let err = L.load("""
    local ok, msg = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS", "SSS", "SSS" }, -31, 64, -303, true)
    assert(ok == false, "colliding site must be rejected")
    assert(msg:find("clear origin shifts: X<=", 1, true), msg)
    assert(msg:find("Z<=", 1, true), msg)
  """, "collision_check")
  doAssert err == "", "build_design collision shift check failed: " & err
  # #279: distant colliding site fails immediately on overlap before asking to walk closer;
  # non-colliding distant site still returns Walk closer first (same-sign X=-80 avoids sign flip).
  cur.lastView = ActorView(x: -80.0, y: 64.0, z: -302.0)
  let errFar = L.load("""
    local ok1, msg1 = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS", "SSS", "SSS" }, -31, 64, -303, true)
    assert(ok1 == false and msg1:find("too close to a completed build", 1, true), msg1)
    assert(msg1:find("clear origin shifts:", 1, true) and not msg1:find("Walk closer first", 1, true), msg1)
    local ok2, msg2 = bot.build_ascii("test_hut", { S = "cobblestone" }, { "SSS", "SSS", "SSS" }, -50, 64, -303, true)
    assert(ok2 == false and msg2:find("Walk closer first", 1, true), msg2)
  """, "distant_collision_check")
  doAssert errFar == "", "distant build_design collision check failed: " & errFar

block longNamesAllowedForSignAndProject:
  # #196: place_sign and start_project accept up to 120-char names; other actions keep 64.
  let offered = {"place_sign": "sign", "start_project": "project", "craft_item": "craft"}.toOrderedTable
  let longName = "a".repeat(80)
  doAssert validateAction($(%*{"action": "place_sign", "name": longName}), offered, 8).choice == "place_sign"
  doAssert validateAction($(%*{"action": "start_project", "name": longName}), offered, 8).choice == "start_project"
  var rejected = false
  try:
    discard validateAction($(%*{"action": "craft_item", "name": longName}), offered, 8)
  except ValueError as e:
    rejected = true
    doAssert "name exceeds 64 characters" in e.msg, e.msg
  doAssert rejected, "80-char craft_item name must still be rejected"

block authoredEntrancesFixtureAndWideFacade:
  # #198: an open-air pedestal topped with a lantern must not be mistaken for a
  # roofed room, and a 7-wide facade must find an off-center doorway.
  let p1 = parseAsciiBlueprint("shrine", {'P': "spruce_planks", 'L': "lantern"}.toTable,
    @["PPPPP\nPPPPP\nPPPPP", ".....\n..P..\n.....", ".....\n..L..\n....."])
  doAssert p1.ok
  discard p1.bp.prepareAuthoredBlueprint()  # open-air pedestal: no headroom error
  let p2 = parseAsciiBlueprint("hall7", {'S': "cobblestone"}.toTable,
    @["SSSSSSS\nSSSSSSS\nSSSSSSS\nSSSSSSS\nSSSSSSS",
      "S.SSSSS\nS.....S\nS.....S\nS.....S\nSSSSSSS",
      "S.SSSSS\nS.....S\nS.....S\nS.....S\nSSSSSSS",
      "SSSSSSS\nSSSSSSS\nSSSSSSS\nSSSSSSS\nSSSSSSS"])
  doAssert p2.ok
  doAssert 0 in p2.bp.authoredEntrances()  # off-center doorway at dx=1, north facade
  discard p2.bp.prepareAuthoredBlueprint()

block authoredEntrancesHeightThreeRoofGuidance:
  # #228: a height-3 roofed blueprint cannot clear dy=1..2 (dy=2 IS the roof),
  # so it must get the raise-the-roof guidance instead of the impossible 3x3 hint.
  let roof3 = parseAsciiBlueprint("kiosk", {'P': "spruce_planks"}.toTable,
    @["PPP\nPPP\nPPP", "P.P\n...\nP.P", "PPP\nPPP\nPPP"])
  doAssert roof3.ok
  var err3 = ""
  try:
    discard roof3.bp.authoredEntrances()
    doAssert false, "a 3x3x3 roofed kiosk must be rejected"
  except ValueError as e:
    err3 = e.msg
  doAssert "at least 4 layers" in err3, err3
  doAssert "raise the roof to layer 4+ or omit the roof" in err3, err3
  doAssert not ("leave center dy=1..2 open" in err3), err3
  let roof4 = parseAsciiBlueprint("kiosk4", {'P': "spruce_planks"}.toTable,
    @["PPP\nPPP\nPPP", "P.P\n.P.\nP.P", "P.P\n...\nP.P", "PPP\nPPP\nPPP"])
  doAssert roof4.ok
  var err4 = ""
  try:
    discard roof4.bp.authoredEntrances()
    doAssert false, "a 3x3x4 roofed kiosk with a blocked center must be rejected"
  except ValueError as e:
    err4 = e.msg
  doAssert "On a 3x3 roofed footprint, leave center dy=1..2 open" in err4, err4

block creativeSkillsFallbackAlternateCraftingTable:
  # #262: an unreachable nearest crafting table must fall through to the next candidate, not abort.
  let view = ActorView(tick: 10, x: 40.5, y: 71.0, z: 40.5)
  var inp: ActorInput
  var q: Option[BotQueryReq]
  let noIds = initTable[string, int32]()
  let reply = """{"rows":[{"x":2,"y":71,"z":2},{"x":30,"y":71,"z":40}]}"""

  var signTask = BotTask(kind: tkPlaceSign, targetPos: (0, 71, 0), signPhase: sgFindTable, deadlineTick: 100000)
  handlePlaceSignReply(signTask, view, "findBlocks", reply)
  doAssert signTask.candidates.len == 2 and signTask.tablePos.get() == (30, 71, 40) and signTask.signPhase == sgWalkTable
  signTask.nav.failed = true
  stepPlaceSign(signTask, view, inp, q, noIds)
  doAssert not signTask.finished and signTask.candidateIdx == 1 and signTask.tablePos.get() == (2, 71, 2), signTask.message
  signTask.nav.failed = true
  stepPlaceSign(signTask, view, inp, q, noIds)
  doAssert signTask.finished and not signTask.ok and "Couldn't reach crafting table" in signTask.message, signTask.message

  var railTask = BotTask(kind: tkLayRails, railPhase: rlFindTable, railCells: @[(0, 71, 0)], deadlineTick: 100000)
  handleLayRailsReply(railTask, view, "findBlocks", reply)
  doAssert railTask.candidates.len == 2 and railTask.tablePos.get() == (30, 71, 40) and railTask.railPhase == rlWalkTable
  railTask.nav.failed = true
  stepLayRails(railTask, view, inp, q, noIds)
  doAssert not railTask.finished and railTask.candidateIdx == 1 and railTask.tablePos.get() == (2, 71, 2), railTask.message
  railTask.nav.failed = true
  stepLayRails(railTask, view, inp, q, noIds)
  doAssert railTask.finished and not railTask.ok and "Couldn't reach crafting table" in railTask.message, railTask.message
