## Unit tests for #136 stacked Y-level ASCII 3D block-cube observation,
## region omitted-air decoding, bounds/perception validation, and chat build_design.

import
  std/[json, options, sequtils, strutils, tables],
  chattools, game_actions, observations,
  bot/types,
  observations/[arguments, block_map, outcomes]

block botInAirAndPreservedBlock:
  # When standing in air, @ marks the bot and legend includes "@ bot in air".
  let args = BlockMapArguments(x: some(10), y: some(64), z: some(20), radius: some(1), vertical: some(1))
  let scan = renderBlockMap(args, (10, 64, 20), 77, proc(pos: BlockPos): string =
    if pos.y == 63: "stone"
    elif pos == (11, 64, 21): "lava"
    elif pos.y in 64..65 and (pos.x == 9 or pos.z == 19 or (pos.z == 21 and pos.x <= 10)): "stone"
    else: "air")
  doAssert scan.ok and scan.bot == (10, 64, 20)
  doAssert "X=9..11 right (+east), Z=19..21 down (+south), Y=63..65" in scan.map
  doAssert "Bot=(10,64,20) in air" in scan.map
  doAssert "@ bot in air" in scan.map
  doAssert "Y=64\nAAA\nA@.\nAAB\n" in scan.map, scan.map
  # East opening (11, 64, 20) is safe; SE (11, 64, 21) is lava so NOT a walk target!
  doAssert (11, 64, 20) in scan.walk_targets
  doAssert (11, 64, 21) notin scan.walk_targets

  # When standing in a non-air block (e.g. water or snow), preserve that block's symbol.
  let wet = renderBlockMap(BlockMapArguments(radius: some(1), vertical: some(1)), (-5, 70, -5), 88,
    proc(pos: BlockPos): string =
      if pos == (-5, 70, -5): "snow"
      elif pos.y == 69: "dirt"
      else: "air")
  doAssert "Bot=(-5,70,-5) in snow" in wet.map
  doAssert "@ bot in air" notin wet.map
  doAssert "Y=70\n...\n.A.\n..." in wet.map
  doAssert "A snow, B dirt" in wet.map

block inclusiveBoundsAndLimits:
  # Inclusive bounds work with reversed endpoints and negative coordinates.
  let rev = BlockMapArguments(
    x1: some(-10), y1: some(66), z1: some(-2),
    x2: some(-14), y2: some(62), z2: some(-6)
  )
  let bot: BlockPos = (-12, 64, -4)
  let b = resolveBlockMapBounds(rev, bot)
  doAssert b.xMin == -14 and b.xMax == -10
  doAssert b.yMin == 62 and b.yMax == 66
  doAssert b.zMin == -6 and b.zMax == -2
  doAssert b.fitsLocalSnapshot(bot)

  # Wider 11x7x11 cube exceeds local 9x5x9 snapshot so it routes to Queries.region.
  let wide = BlockMapArguments(radius: some(5), vertical: some(3))
  let wb = resolveBlockMapBounds(wide, bot)
  doAssert not wb.fitsLocalSnapshot(bot)

  # Oversized / mixed / partial / out-of-perception / unknown args must raise cleanly (no silent cropping!).
  template expectFail(label: string, body: untyped) =
    var failed = false
    try:
      body
    except ValueError:
      failed = true
    doAssert failed, "expected failure for " & label

  expectFail("mixing center and bounds"):
    discard resolveBlockMapBounds(BlockMapArguments(x: some(0), x1: some(-1), y1: some(64), z1: some(-1),
      x2: some(1), y2: some(65), z2: some(1)), (0, 64, 0))
  expectFail("partial inclusive bounds"):
    discard resolveBlockMapBounds(BlockMapArguments(x1: some(-1), y1: some(64), z1: some(-1),
      x2: some(1), y2: some(65)), (0, 64, 0))
  expectFail("radius > MaxMapRadius"):
    discard resolveBlockMapBounds(BlockMapArguments(radius: some(8)), (0, 64, 0))
  expectFail("vertical > MaxMapVertical"):
    discard resolveBlockMapBounds(BlockMapArguments(vertical: some(6)), (0, 64, 0))
  expectFail("volume > MaxCubeVolume (15x11x15 = 2475)"):
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-7), y1: some(60), z1: some(-7),
      x2: some(7), y2: some(70), z2: some(7)), (0, 65, 0))
  expectFail("beyond horizontal perception (25 blocks away)"):
    discard resolveBlockMapBounds(BlockMapArguments(x: some(25), y: some(64), z: some(0),
      radius: some(1), vertical: some(1)), (0, 64, 0))
  expectFail("beyond vertical perception (17 blocks away)"):
    discard resolveBlockMapBounds(BlockMapArguments(x: some(0), y: some(82), z: some(0),
      radius: some(1), vertical: some(1)), (0, 64, 0))
  expectFail("unknown argument rejected via renameHook"):
    discard readCall(BlockMapTool, """{"bogus": 3}""")

block regionObservationOmittedAirAndUnloaded:
  # End-to-end wide cube through beginObservation -> oqRegion -> recordAnswer -> completeObservation.
  let call = readCall(BlockMapTool, """{"x1":-2,"y1":63,"z1":-2,"x2":8,"y2":67,"z2":8}""")
  let req = ToolRequest(id: 1, generation: 1, folk: "Wayfarer", read: call)
  let snap = ActorSnapshot(position: some(ActorPosition(x: some(3.5), y: some(64.0), z: some(3.5))))
  let obs = beginObservation(req, newJObject(), snap, 100)
  doAssert obs.queries.len == 1 and obs.queryKind(0) == "region"
  doAssert obs.queries[0].kind == oqRegion
  doAssert obs.queries[0].region.x1 == -2 and obs.queries[0].region.x2 == 8
  doAssert obs.queries[0].region.y1 == 63 and obs.queries[0].region.y2 == 67

  # Queries.region omits air; only non-air blocks appear in the wire string.
  var wire = ""
  for x in -2..8:
    for z in -2..8:
      if wire.len > 0: wire.add ';'
      wire.add $x & ",63," & $z & ",stone"
  wire.add ";4,64,3,oak_stairs;5,65,3,oak_stairs;5,64,5,lava;3,67,3,oak_planks"
  obs.recordAnswer(0, wire)
  let outcome = obs.completeObservation(101)
  doAssert outcome.kind == readBlockMap and outcome.blocks.ok
  doAssert "X=-2..8 right (+east), Z=-2..8 down (+south), Y=63..67" in outcome.blocks.map
  doAssert "Bot=(3,64,3) in air" in outcome.blocks.map
  doAssert "oak_stairs" in outcome.blocks.map
  doAssert "oak_planks" in outcome.blocks.map
  doAssert "lava" in outcome.blocks.map
  doAssert "@ bot in air" in outcome.blocks.map
  # Walk target reaches up to 5 blocks east/north/west/south inside the 11x5x11 cube, avoiding lava at (5,64,5).
  doAssert outcome.blocks.walk_targets.len >= 4
  doAssert (5, 64, 5) notin outcome.blocks.walk_targets

  # Unloaded chunks must fail explicitly without fabricating air!
  let unloadedObs = beginObservation(req, newJObject(), snap, 102)
  unloadedObs.recordAnswer(0, "error: chunk unavailable")
  let unloadedOutcome = unloadedObs.completeObservation(103)
  doAssert unloadedOutcome.kind == readFailure

block companionToolsAndChatBuildDesign:
  # inspect_block_map must be offered in companion chat definitions().
  let defs = chattools.definitions()
  doAssert defs.anyIt(it.name == BlockMapTool), "inspect_block_map must be in companion chat tools"

  # build_design must validate cleanly in companion chat (idle = false) up to 8 layers x 11x11!
  let offered = {"build_design": "design and build an original survival structure"}.toOrderedTable
  let tower = validateAction("""{
    "action": "build_design",
    "name": "lantern_tower",
    "design": {
      "palette": [
        {"symbol": "S", "item": "stone_bricks"},
        {"symbol": "P", "item": "spruce_planks"},
        {"symbol": "T", "item": "torch"}
      ],
      "layers": [
        ["SSS","SSS","SSS"],
        ["S.S","...","S.S"],
        ["S.S","...","S.S"],
        ["PPP","PPP","PPP"],
        ["P.P","...","P.P"],
        ["P.P","...","P.P"],
        ["SSS","STS","SSS"],
        ["...",".T.","..."]
      ]
    }
  }""", offered, 8, idle = false)
  doAssert tower.choice == "build_design" and tower.arguments.name == "lantern_tower"
  doAssert tower.arguments.design.isSome and tower.arguments.design.get().layers.len == 8

echo "PASS block_map (#136 stacked Y-level ASCII cube, region omitted-air, bounds, chat build_design)"
