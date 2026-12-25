## Exercise signed-mine entry, stump replanting and physical coop verification.

import
  std/[json, options, strutils, tables],
  bot/[blueprints, build_preflight, build_site, coop_shell, forestry, mining, nav, types, underground_escape],
  game_actions,
  observations/block_map

block roofedSignedMine:
  let
    mark: BlockPos = (-38,69,10)
    landing: BlockPos = (-37,64,11)
    walker = ActorView(x: -36.5, y: 68.0, z: 11.5, onGround: true)
    stairs = @["-37,63,11,dirt_path", "-37,62,11,stone", "-37,66,11,stone_bricks",
      "-38,62,11,stone", "-38,61,12,cobbled_deepslate", "-37,64,12,water",
      "-36,64,11,stone_bricks"]
  for fault in ["", "lava", "wall", "hole", "ice"]:
    var
      task = BotTask(kind: tkMineResource, minePhase: mnPickShaft, mineSign: some(mark),
        skippedTrees: @[(-37,67,11)])
      survey = stairs
    case fault
    of "lava": survey.add "-38,63,11,lava"
    of "wall": survey.add "-38,64,11,stone_bricks"
    of "hole": survey.delete(4)
    of "ice": survey[0] = "-37,63,11,ice"
    else: discard
    task.handleMineReply(walker,"region",survey.join(";"))
    if fault == "":
      doAssert task.minePhase == mnWalkShaft and task.mineWaypoints == @[landing]
      doAssert task.mineDirX == -1 and task.mineDirZ == 0 and task.nav.radius <= 0.2
      task.minePhase = mnShaftCheck
      task.mineDropItem = "cobblestone"
      task.mineTargetY = 60
      let onPath = ActorView(x: -36.5, y: 63.9375, z: 11.5, onGround: true)
      task.handleMineReply(onPath,"region",survey.join(";"))
      doAssert task.minePhase == mnShaftStep and task.mineNextPos == (-38,63,11)
    else:
      doAssert task.finished and task.mineWaypoints.len == 0

block replantOnlyInTheClear:
  let walker = ActorView(x: 0.5, y: 70, z: 1.5, tick: 1,
    inventory: @[InvItem(item: "oak_log", count: 4), InvItem(item: "oak_sapling", count: 1)])
  for obstacle in ["", "5,70,0,cobbled_deepslate_wall", "0,77,5,oak_planks",
                   "0,72,7,nether_portal", "3,69,4,dirt_path", "0,70,0,stone_bricks", "unknown"]:
    var
      task = BotTask(kind: tkHarvestTrees, forestPhase: fsPickup, pickupTicks: 16,
        logsWanted: 4, treeSapling: "oak_sapling", stumpPos: some((0,70,0)), deadlineTick: 100)
      input: ActorInput
      query: Option[BotQueryReq]
    let ids = initTable[string,int32]()
    task.stepForestry(walker,input,query)
    doAssert task.forestPhase == fsCheckReplant and query.isNone
    task.stepForestry(walker,input,query)
    doAssert query.get().payload == "-7,67,-7,7,82,7"
    let reply = if obstacle == "unknown": "error: chunk unavailable"
      elif obstacle.len == 0: "0,69,0,dirt"
      else: "0,69,0,dirt;" & obstacle
    task.handleForestryReply(walker,"region",reply)
    if obstacle.len == 0:
      doAssert task.forestPhase == fsReplant
      task.stepForestry(walker,input,query)
      doAssert query.get().kind == "interact" and "oak_sapling" in query.get().payload
    else:
      doAssert task.forestPhase == fsFindChest and task.stumpPos.isNone

block foxProofCoopInAllOrientations:
  for facing in 0..3:
    var task = BotTask(buildFacing: facing,
      blueprint: rotateBlueprint(resolveBlueprint("chicken_coop","oak"),facing))
    for cell in task.blueprint.cells:
      task.siteBlocks[(cell.dx,cell.dy,cell.dz)] = cell.item
      if cell.item == "oak_door":
        task.entryDoor = cell
        task.siteBlocks[(cell.dx,cell.dy+1,cell.dz)] = cell.item
    doAssert task.coopShellIssue() == ""
    task.siteBlocks[(0,2,2)] = "oak_fence"
    if task.entryDoor.dx != 0:
      doAssert "fox-proof coop wall" in task.coopShellIssue()
    else:
      doAssert "Incomplete coop door" in task.coopShellIssue()
    task.siteBlocks[(0,2,2)] = if task.entryDoor.dx == 0: "oak_door" else: "cobblestone"
    task.siteBlocks.del((2,3,2))
    doAssert "fox-proof coop roof" in task.coopShellIssue()

block rememberedMineSignApproach:
  # #209: walk toward a remembered mine entrance before scanning for signs.
  let mark: BlockPos = (-38,69,10)
  let farView = ActorView(x: 18.5, y: 69.0, z: 10.5, onGround: true)
  var
    task = BotTask(kind: tkMineResource, minePhase: mnFindMineSign, mineSign: some(mark),
      deadlineTick: 100000)
    input: ActorInput
    query: Option[BotQueryReq]
  task.stepMiningResource(farView, input, query, initTable[string,int32]())
  doAssert query.isNone or query.get().kind != "findBlocks"
  doAssert "walking closer to remembered mine entrance" in task.status
  doAssert abs(task.nav.targetX + 37.5) < 0.1 and abs(task.nav.targetZ - 10.5) < 0.1
  # A failed approach ends the mine run with the remembered-entrance message.
  var failedTask = BotTask(kind: tkMineResource, minePhase: mnFindMineSign,
    mineSign: some(mark), deadlineTick: 100000)
  failedTask.nav = initNav(-37.5, 69.0, 10.5, 16.0)
  failedTask.nav.failed = true
  query = none(BotQueryReq)
  failedTask.stepMiningResource(farView, input, query, initTable[string,int32]())
  doAssert failedTask.finished and not failedTask.ok
  doAssert failedTask.message == "Couldn't reach the remembered mine entrance."
  # Within 36 blocks the sign scan is issued as before.
  let nearView = ActorView(x: -30.5, y: 69.0, z: 10.5, onGround: true)
  var closeTask = BotTask(kind: tkMineResource, minePhase: mnFindMineSign,
    mineSign: some(mark), deadlineTick: 100000)
  query = none(BotQueryReq)
  closeTask.stepMiningResource(nearView, input, query, initTable[string,int32]())
  doAssert query.isSome and query.get().kind == "findBlocks"

block nearestInRangeBoxHint:
  # #213/#288: an edge-overhang box whose center is inside perception range is
  # clamped to the nearest in-range box and returned cleanly (no longer raises).
  let bot: BlockPos = (-33, 65, -358)
  let clamped = resolveBlockMapBounds(BlockMapArguments(
    x1: some(-59), y1: some(59), z1: some(-362),
    x2: some(-49), y2: some(65), z2: some(-352)), bot)
  doAssert clamped.xMin == -57 and clamped.xMax == -49
  doAssert clamped.yMin == 59 and clamped.yMax == 65
  doAssert clamped.zMin == -362 and clamped.zMax == -352
  # A completely disjoint box omits the nearest-box hint.
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-59), y1: some(59), z1: some(-410),
      x2: some(-49), y2: some(65), z2: some(-400)), bot)
    doAssert false, "disjoint box must be rejected"
  except ValueError as error:
    doAssert "extends past perception range" in error.msg, error.msg
    doAssert "nearest in-range box" notin error.msg, error.msg
    doAssert "walk_to closer toward (-54,62,-405)" in error.msg, error.msg

block clampedSpanHint:
  # #218: an oversized cube within per-axis clamp limits suggests a clamped box.
  let bot: BlockPos = (-18, 68, -349)
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-22), y1: some(64), z1: some(-357),
      x2: some(-14), y2: some(70), z2: some(-342)), bot)
    doAssert false, "oversized cube must be rejected"
  except ValueError as error:
    doAssert "block cube is too wide" in error.msg, error.msg
    doAssert "try clamped box X=-22..-14, Y=64..70, Z=-357..-343" in error.msg, error.msg
  # A clamped box that would exceed the cell-volume limit omits the hint (#218 review).
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-22), y1: some(64), z1: some(-357),
      x2: some(-8), y2: some(74), z2: some(-342)), bot)
    doAssert false, "volume-exceeding cube must be rejected"
  except ValueError as error:
    doAssert "block cube is too wide" in error.msg, error.msg
    doAssert "try clamped box" notin error.msg, error.msg
  # A span beyond the clamp limits omits the clamped-box hint.
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-48), y1: some(64), z1: some(-357),
      x2: some(11), y2: some(70), z2: some(-342)), bot)
    doAssert false, "huge cube must be rejected"
  except ValueError as error:
    doAssert "block cube is too wide" in error.msg, error.msg
    doAssert "try clamped box" notin error.msg, error.msg

block waterBasinUndergroundEscape:
  # #229 live Snowhaven regression: a bot trapped in a steep-walled flooded stone
  # basin at (19, 62, 41) must swim across the pool, dig through the 1-block wall
  # at X=18 and land on dry ground at (17, 63, 41) instead of looping dead ends.
  var blocks: Table[BlockPos, string]
  for x in 16 .. 22:
    for z in 39 .. 43:
      blocks[(x, 61, z)] = "stone"
  for x in 18 .. 21:
    for z in 40 .. 42:
      for y in 62 .. 65:
        blocks[(x, y, z)] = "stone"
  for x in 19 .. 20:
    blocks[(x, 62, 41)] = "water"
    for y in 63 .. 65:
      blocks[(x, y, 41)] = "air"
  blocks[(17, 62, 41)] = "stone"
  for y in 63 .. 65:
    blocks[(17, y, 41)] = "air"
  let plan = planUndergroundEscape(blocks, (20, 62, 41), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), true, 4)
  doAssert plan.found, "flooded basin must escape via swim + wall dig: " & plan.reason
  doAssert plan.targetPos.y >= 63, "escape must land on dry ground: " & $plan.targetPos
  doAssert blocks.getOrDefault(plan.targetPos) != "water",
    "final landing must not be water: " & $plan.targetPos
  var swam = false
  var clearedWall = false
  for st in plan.steps:
    if st.pos == (19, 62, 41): swam = true
    for cb in st.clearBlocks:
      if cb == (18, 63, 41) or cb == (18, 64, 41): clearedWall = true
  doAssert swam, "plan must swim across (19, 62, 41)"
  doAssert clearedWall, "plan must clear the 1-block wall at X=18"
  # Lava adjacent to the pool must never be entered by any step.
  var lavaBlocks = blocks
  lavaBlocks[(19, 62, 41)] = "lava"
  let lavaPlan = planUndergroundEscape(lavaBlocks, (20, 62, 41), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), true, 4)
  for st in lavaPlan.steps:
    doAssert st.pos != (19, 62, 41), "lava cell must never be entered"

block snowhavenFrozenOceanIcebergEscape:
  # #297 live Snowhaven regression: Wayfarer stranded at (42, 63, 11) on a sea-level
  # frozen-ocean ice floe beside a packed_ice iceberg (Y=62..65) and open water (Y=62),
  # 5 blocks from its cobblestone bridge at (38..39, 63, 7). The planner must find a
  # safe escape off the ice floe without breaking regular ice (which creates water).
  var blocks: Table[BlockPos, string]
  # Sea-level water surface at Y=62 across the surveyed area.
  for x in 34 .. 50:
    for z in 3 .. 15:
      blocks[(x, 62, z)] = "water"
  # Ice floe the bot stands on at (42, 63, 11).
  for x in 40 .. 44:
    for z in 9 .. 13:
      blocks[(x, 63, z)] = "ice"
      blocks[(x, 62, z)] = "ice"  # ice replaces water under the floe
  # Packed_ice iceberg at Y=62..65 near the floe.
  for x in 45 .. 47:
    for z in 10 .. 12:
      for y in 62 .. 65:
        blocks[(x, y, z)] = "packed_ice"
  # Cobblestone bridge at (38..39, 63, 7) — the bot's own structure.
  blocks[(38, 63, 7)] = "cobblestone"
  blocks[(39, 63, 7)] = "cobblestone"
  blocks[(38, 62, 7)] = "stone"
  blocks[(39, 62, 7)] = "stone"
  # Dry shore further out (stone at Y=63) reachable by swimming.
  for x in 34 .. 36:
    for z in 13 .. 15:
      blocks[(x, 63, z)] = "stone"
      blocks[(x, 62, z)] = "stone"
  let plan = planUndergroundEscape(blocks, (42, 63, 11), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), true, 60)
  doAssert plan.found, "frozen-ocean floe must escape: " & plan.reason
  doAssert plan.targetPos.y >= 63, "escape must land on dry ground: " & $plan.targetPos
  doAssert blocks.getOrDefault(plan.targetPos) != "water",
    "final landing must not be water: " & $plan.targetPos
  # Regular ice must never be broken (it creates water without Silk Touch).
  for st in plan.steps:
    for cb in st.clearBlocks:
      doAssert blocks.getOrDefault(cb) != "ice",
        "planner must not break regular ice at " & $cb
  # Isolated ice floe surrounded only by water can swim to a dry shore.
  var isoBlocks: Table[BlockPos, string]
  for x in 34 .. 50:
    for z in 3 .. 15:
      isoBlocks[(x, 62, z)] = "water"
  # Small ice floe at (42, 63, 11) with no packed_ice nearby.
  for x in 41 .. 43:
    for z in 10 .. 12:
      isoBlocks[(x, 63, z)] = "ice"
      isoBlocks[(x, 62, z)] = "ice"
  # Dry shore at X=34..36, Y=63.
  for x in 34 .. 36:
    for z in 13 .. 15:
      isoBlocks[(x, 63, z)] = "stone"
      isoBlocks[(x, 62, z)] = "stone"
  let isoPlan = planUndergroundEscape(isoBlocks, (42, 63, 11), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), true, 60)
  doAssert isoPlan.found, "isolated floe must swim to shore: " & isoPlan.reason
  doAssert isoPlan.targetPos.y >= 63, "swim escape must land dry: " & $isoPlan.targetPos
  doAssert isoBlocks.getOrDefault(isoPlan.targetPos) != "water",
    "swim landing must not be water: " & $isoPlan.targetPos

block buildDesignNotOfferedHintAndMalformedJson:
  # #235: an unoffered build_design must only suggest walk_to when walk_to is offered,
  # and malformed build_design JSON must raise a helpful ValueError instead of a raw parse error.
  let noWalk = {"place_block": "Place", "build_road": "Road"}.toOrderedTable
  try:
    discard validateAction("""{"action":"build_design"}""", noWalk, 0)
    doAssert false, "unoffered build_design must be rejected"
  except ValueError as e:
    doAssert "walk_to" notin e.msg, "must not suggest walk_to when absent: " & e.msg
    doAssert "from the offered list above" in e.msg, e.msg
    doAssert "NOT available this turn" in e.msg, e.msg
    doAssert "do NOT call build_design" in e.msg, e.msg
  let withWalk = {"walk_to": "Walk", "place_block": "Place"}.toOrderedTable
  try:
    discard validateAction("""{"action":"build_design"}""", withWalk, 0)
    doAssert false, "unoffered build_design must be rejected"
  except ValueError as e:
    doAssert "like walk_to" in e.msg, "must suggest walk_to when offered: " & e.msg
  let offered = {"build_design": "Build"}.toOrderedTable
  try:
    discard validateIdleAction("build_design", "{not valid json", offered, 0)
    doAssert false, "malformed build_design JSON must be rejected"
  except ValueError as e:
    doAssert "Malformed JSON in build_design arguments" in e.msg, e.msg

block idleCountOverCapRejected:
  # #244: junk drops allow up to 64; over-cap counts are rejected with an
  # action-named message, and negative counts are still rejected.
  let offered = {"craft_item": "Craft", "drop_item": "Drop"}.toOrderedTable
  try:
    discard validateIdleAction("craft_item",
      """{"action":"craft_item","name":"oak_planks","count":24}""", offered, 0)
    doAssert false, "over-cap craft_item count must be rejected"
  except ValueError as e:
    doAssert "craft_item count must be between 1 and 16" in e.msg, e.msg
  let dropped = validateIdleAction("drop_item",
    """{"action":"drop_item","name":"pumpkin_seeds","count":48}""", offered, 0)
  doAssert dropped.arguments.count == some(48)
  try:
    discard validateIdleAction("craft_item",
      """{"action":"craft_item","name":"oak_planks","count":-1}""", offered, 0)
    doAssert false, "negative idle count must be rejected"
  except ValueError as e:
    doAssert "count must be between 1 and" in e.msg, e.msg
  try:
    discard validateIdleAction("drop_item",
      """{"action":"drop_item","name":"wheat_seeds","count":65}""", offered, 0)
    doAssert false, "over-cap drop_item count must be rejected, not clamped"
  except ValueError as e:
    doAssert "count must be between 1 and" in e.msg, e.msg

block lanternBlocksCenterWalkHeadroom:
  # #240: a lantern hanging in the center walk column of a roofed 5x5 gazebo must
  # steer the author to move it or raise the roof, not the generic height guidance.
  let gazebo = parseAsciiBlueprint("gazebo", {'O': "spruce_planks", 'L': "lantern"}.toTable,
    @["OOOOO\nOOOOO\nOOOOO\nOOOOO\nOOOOO",
      "OOOOO\nO...O\nO...O\nO...O\nOOOOO",
      "OOOOO\nO...O\nO.L.O\nO...O\nOOOOO",
      "OOOOO\nOOOOO\nOOOOO\nOOOOO\nOOOOO"])
  doAssert gazebo.ok, gazebo.err
  var err = ""
  try:
    discard gazebo.bp.authoredEntrances()
    doAssert false, "a roofed gazebo with a center lantern must be rejected"
  except ValueError as e:
    err = e.msg
  doAssert "blocks 2-block walking headroom" in err, err
  doAssert "layer 4/dy=3" in err, err

block authoredEntrancesAllowsWalkthroughDecor:
  # #289: non-colliding walk-through decor (signs, carpets, soul torches, etc.)
  # at the entrance must not block authoredEntrances headroom checks.
  let signBp = parseAsciiBlueprint("sign_hut", {'O': "oak_planks", 'S': "oak_sign"}.toTable,
    @["OOO\nOOO\nOOO",
      ".S.\nO.O\nOOO",
      "...\nO.O\nOOO",
      "OOO\nO.O\nOOO",
      "OOO\nOOO\nOOO"])
  doAssert signBp.ok, signBp.err
  let entrances = signBp.bp.authoredEntrances()
  doAssert entrances.len > 0, "sign at entrance must not block entrances"

  # #240 invariant: a lantern at the entrance still raises ValueError.
  let lanternBp = parseAsciiBlueprint("lantern_hut", {'O': "oak_planks", 'L': "lantern"}.toTable,
    @["OOO\nOOO\nOOO",
      ".L.\nO.O\nOOO",
      "...\nO.O\nOOO",
      "OOO\nO.O\nOOO",
      "OOO\nOOO\nOOO"])
  doAssert lanternBp.ok, lanternBp.err
  try:
    discard lanternBp.bp.authoredEntrances()
    doAssert false, "lantern at entrance must be rejected"
  except ValueError:
    discard

block slabCollisionNamesShiftBounds:
  # #236: a build footprint colliding with a protected road/path/slab/stair/rail/farmland
  # cell must append exact clear-origin shift bounds (matching #226) after the Keep prefix.
  var task = BotTask(kind: tkBuild, buildingKind: "custom", origin: (-3, 71, -4),
    blueprint: Blueprint(name: "hut", width: 7, height: 5, depth: 5, cells: @[
      BlueprintCell(dx: 0, dy: 0, dz: 0, item: "cobblestone")]))
  let view = ActorView(tick: 10)
  # spruce_slab at (3,70,-2) sits inside the 7x5 footprint (X -3..3, Z -4..0, Y 70..71).
  task.prepareBuildSite(view, "region", "3,70,-2,spruce_slab")
  doAssert task.finished and not task.ok, task.message
  # stopBuild prepends "Unfinished {kind} at {origin}. ", so check the Keep prefix is present.
  doAssert "Keep spruce_slab clear at 3,70,-2." in task.message, task.message
  doAssert "X<=-4 or X>=4, Z<=-7 or Z>=-1" in task.message, task.message
  doAssert "omit x/y/z" in task.message, task.message

block groundHintCoversNaturalTerrain:
  # #237: a dy==0 natural stone/soil terrain block (e.g. andesite) must emit the
  # "inside the ground" hint, while a built block like cobblestone must not.
  var andesiteTask = BotTask(kind: tkBuild, buildingKind: "custom", origin: (0, 64, 0),
    buildAdditive: true,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 0, dz: 0, item: "cobblestone")]))
  andesiteTask.planClearance({(0, 64, 0): "andesite"}.toTable, andesiteTask.blueprint.cells)
  doAssert andesiteTask.finished and not andesiteTask.ok, andesiteTask.message
  doAssert "Your origin y=64 is inside the ground—try y=65 to build on top of terrain." in andesiteTask.message, andesiteTask.message
  var cobbleTask = BotTask(kind: tkBuild, buildingKind: "custom", origin: (0, 64, 0),
    buildAdditive: true,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 0, dz: 0, item: "stone")]))
  cobbleTask.planClearance({(0, 64, 0): "cobblestone"}.toTable, cobbleTask.blueprint.cells)
  doAssert cobbleTask.finished and not cobbleTask.ok, cobbleTask.message
  doAssert "is inside the ground" notin cobbleTask.message, cobbleTask.message

block additiveBuildQueuesLeavesForClearance:
  # #291: overhanging *_leaves in an additive build_design are queued into
  # clearCells for bsClearWalk/bsClearMine instead of aborting the build.
  let origin: BlockPos = (10, 70, -20)
  var leafTask = BotTask(kind: tkBuild, buildingKind: "custom", origin: origin,
    buildAdditive: true,
    blueprint: Blueprint(width: 3, height: 3, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 1, dz: 0, item: "oak_planks"),
      BlueprintCell(dx: 1, dy: 1, dz: 0, item: "oak_planks"),
      BlueprintCell(dx: 2, dy: 2, dz: 0, item: "oak_planks")]))
  let leafExisting = {
    (10, 71, -20): "birch_leaves",
    (11, 71, -20): "oak_leaves",
    (12, 72, -20): "spruce_leaves"
  }.toTable
  leafTask.planClearance(leafExisting, leafTask.blueprint.cells)
  doAssert not leafTask.finished, "leaves must not stop an additive build"
  doAssert leafTask.clearCells.len == 3, "all three leaf cells queued: " & $leafTask.clearCells
  # Deduplicates when planClearance runs again over the same leaves.
  leafTask.planClearance(leafExisting, leafTask.blueprint.cells)
  doAssert leafTask.clearCells.len == 3, "duplicate leaf cells must not be re-added: " & $leafTask.clearCells
  # Tree trunks still stop the build.
  var logTask = BotTask(kind: tkBuild, buildingKind: "custom", origin: origin,
    buildAdditive: true,
    blueprint: Blueprint(width: 1, height: 2, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 1, dz: 0, item: "oak_planks")]))
  logTask.planClearance({(10, 71, -20): "birch_log"}.toTable, logTask.blueprint.cells)
  doAssert logTask.finished and not logTask.ok, "a trunk must still stop the build"
  # Solid building blocks still stop the build.
  var plankTask = BotTask(kind: tkBuild, buildingKind: "custom", origin: origin,
    buildAdditive: true,
    blueprint: Blueprint(width: 1, height: 2, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 1, dz: 0, item: "oak_planks")]))
  plankTask.planClearance({(10, 71, -20): "oak_planks"}.toTable, plankTask.blueprint.cells)
  doAssert plankTask.finished and not plankTask.ok, "oak_planks must still stop the build"

block additiveBuildQueuesLilyPadForClearance:
  # #296: floating lily_pad in an additive build_design is queued into clearCells
  # for bsClearMine instead of aborting the build, and counts as entrance clutter.
  doAssert entranceClutter("lily_pad"), "lily_pad must be entrance clutter"
  let origin: BlockPos = (10, 70, -20)
  var padTask = BotTask(kind: tkBuild, buildingKind: "custom", origin: origin,
    buildAdditive: true,
    blueprint: Blueprint(width: 2, height: 2, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 1, dz: 0, item: "cobblestone"),
      BlueprintCell(dx: 1, dy: 1, dz: 0, item: "cobblestone")]))
  let padExisting = {
    (10, 71, -20): "lily_pad",
    (11, 71, -20): "lily_pad"
  }.toTable
  padTask.planClearance(padExisting, padTask.blueprint.cells)
  doAssert not padTask.finished, "lily_pad must not stop an additive build"
  doAssert padTask.clearCells.len == 2, "both lily_pad cells queued: " & $padTask.clearCells
  # Deduplicates when planClearance runs again over the same lily pads.
  padTask.planClearance(padExisting, padTask.blueprint.cells)
  doAssert padTask.clearCells.len == 2, "duplicate lily_pad cells must not be re-added: " & $padTask.clearCells

block unofferedToolMessageSteersIdleCallers:
  # #237: unoffered tool messages must steer idle callers to game_action and explain
  # build_design cooldown, instead of a bare "not offered".
  let actions = {"walk_to": "Walk", "place_block": "Place"}.toOrderedTable
  doAssert unofferedToolMessage("walk_to", false, actions) == "this tool was not offered"
  doAssert unofferedToolMessage("walk_to", true, actions) ==
    "Use game_action with {\"action\":\"walk_to\", ...} (walk_to is an offered action inside game_action, not a separate tool)."
  doAssert unofferedToolMessage("build_design", true, actions) ==
    "build_design is currently on cooldown and not offered this turn. Call game_action with one of the offered actions instead."
  doAssert unofferedToolMessage("mystery_tool", true, actions) ==
    "This tool was not offered. Call game_action for a skill or build_design for a new blueprint when offered."

block buildDesignRecoversFencedTrailingCommaAndDoubleEncodedJson:
  let offered = {"build_design": "Build"}.toOrderedTable
  
  # (a) Trailing commas in top-level args & nested design
  let a1 = validateIdleAction("build_design", """{"name":"bench","design":{"palette":{"P":"oak_planks",},"layers":["P",],},}""", offered, 0)
  doAssert a1.choice == "build_design" and a1.arguments.design.isSome and a1.arguments.design.get().layers.len == 1
  
  # (b) Markdown-fenced stringified design
  let a2 = validateIdleAction("build_design", """{"name":"bench","design":"```json\n{\"palette\":{\"P\":\"oak_planks\"},\"layers\":[\"P\"]}\n```"}""", offered, 0)
  doAssert a2.choice == "build_design" and a2.arguments.design.isSome
  
  # (c) Double-encoded JSON string design + comma inside quoted string preserved
  let innerStr = """{"palette":{"P":"oak_planks"},"layers":["P"]}"""
  let dbl = %*{"name": "bench", "design": $(%innerStr)}
  let a3 = validateIdleAction("build_design", $dbl, offered, 0)
  doAssert a3.choice == "build_design" and a3.arguments.name == "bench" and a3.arguments.design.isSome
  
  # (d) Empty design: "" still raises ValueError
  try:
    discard validateIdleAction("build_design", """{"name":"bench","design":""}""", offered, 0)
    doAssert false, "Expected ValueError for empty design"
  except ValueError:
    discard
  
  # (e) Raw literal newline inside a stringified design parses cleanly
  let e1 = validateIdleAction("build_design",
    "{\"name\":\"bench\",\"design\":\"{\\\"palette\\\":{\\\"P\\\":\\\"oak_planks\\\"},\n\\\"layers\\\":[\\\"P\\\"]}\"}", offered, 0)
  doAssert e1.choice == "build_design" and e1.arguments.design.isSome
  
  # (f) Leading prose + // comment inside a stringified design parses cleanly
  let f1 = validateIdleAction("build_design",
    "Sure!\n{\"name\":\"bench\",\"design\":\"{\\\"palette\\\":{\\\"P\\\":\\\"oak_planks\\\"}, // wood\n\\\"layers\\\":[\\\"P\\\"]}\"}", offered, 0)
  doAssert f1.choice == "build_design" and f1.arguments.design.isSome
  
  # (g) Top-level trailing comma on game_action walk_to succeeds cleanly
  let g1 = validateAction("""{"action":"walk_to","x":1,"y":64,"z":2,}""", {"walk_to": "Walk"}.toOrderedTable, 0, idle = true)
  doAssert g1.choice == "walk_to"
  
  # (h) Genuinely malformed JSON still raises ValueError
  try:
    discard validateAction("{not valid json", {"walk_to": "Walk"}.toOrderedTable, 0, idle = true)
    doAssert false, "Expected ValueError for malformed JSON"
  except ValueError:
    discard

  # (i) #273: stray extra closing brace after balanced JSON object recovers cleanly
  let i1 = validateIdleAction("build_design",
    """{"name":"bench","design":{"palette":{"P":"oak_planks"},"layers":["P"]}}}""", offered, 0)
  doAssert i1.choice == "build_design" and i1.arguments.design.isSome

  # (j) #273: trailing prose or concatenated duplicate JSON object after balanced object recovers cleanly
  let j1 = validateIdleAction("build_design",
    """{"name":"bench","design":{"palette":{"P":"oak_planks"},"layers":["P"]}} Extra note {"name":"dup"}""", offered, 0)
  doAssert j1.choice == "build_design" and j1.arguments.name == "bench" and j1.arguments.design.isSome

  # (k) #273: closing brace inside a quoted string does not cut the object early
  let k1 = validateIdleAction("build_design",
    """{"name":"bench","project":"cozy } nook","design":{"palette":{"P":"oak_planks"},"layers":["P"]}}}""", offered, 0)
  doAssert k1.choice == "build_design" and k1.arguments.name == "bench" and k1.arguments.project == some("cozy } nook") and k1.arguments.design.isSome

  # (l) #273: truncated unclosed JSON still raises ValueError
  try:
    discard validateIdleAction("build_design",
      """{"name":"bench","design":{"palette":{"P":"oak_planks"},"layers":["P"]""", offered, 0)
    doAssert false, "Expected ValueError for truncated JSON"
  except ValueError:
    discard

block authoredEntrancesNamesClosestDoorwayFix:
  # #267: headroom rejections on 5x5+ roofed blueprints name the closest 1-based doorway fix.
  let fenced = parseAsciiBlueprint("fenced_gazebo",
    {'O': "oak_planks", 'F': "oak_fence"}.toTable,
    @["OOOOO\nOOOOO\nOOOOO\nOOOOO\nOOOOO",
      "FFFFF\nF...F\nF...F\nF...F\nFFFFF",
      ".....\n.....\n.....\n.....\n.....",
      "OOOOO\nOOOOO\nOOOOO\nOOOOO\nOOOOO"])
  doAssert fenced.ok, fenced.err
  var err1 = ""
  try:
    discard fenced.bp.authoredEntrances()
    doAssert false, "fenced gazebo must be rejected"
  except ValueError as e:
    err1 = e.msg
  doAssert "Closest doorway fix (1-based): clear/fix layer 2 row 1 col 3 (oak_fence)." in err1, err1

  let noEdgeFloor = parseAsciiBlueprint("pedestal_gazebo",
    {'O': "oak_planks"}.toTable,
    @[".....\n.OOO.\n.OOO.\n.OOO.\n.....",
      ".....\n.....\n..O..\n.....\n.....",
      ".....\n.....\n.....\n.....\n.....",
      "OOOOO\nOOOOO\nOOOOO\nOOOOO\nOOOOO"])
  doAssert noEdgeFloor.ok, noEdgeFloor.err
  var err2 = ""
  try:
    discard noEdgeFloor.bp.authoredEntrances()
    doAssert false, "gazebo without edge floor must be rejected"
  except ValueError as e:
    err2 = e.msg
  doAssert "Closest doorway fix (1-based): clear/fix missing floor at layer 1 row 1 col 3." in err2, err2

block buildDesignCooldownAndRowCounts:
  # #275: build_design cooldown check before JSON parsing, and row-count hints.
  var err1 = ""
  try:
    discard validateIdleAction("build_design", "{truncated bad json",
      {"walk_to": "Walk", "place_block": "Place"}.toOrderedTable, 0)
    doAssert false, "Expected ValueError for unoffered build_design"
  except ValueError as e:
    err1 = e.msg
  doAssert "NOT available this turn" in err1, err1
  doAssert "like walk_to" in err1, err1
  doAssert "Malformed JSON" notin err1, err1

  var err2 = ""
  try:
    discard validateAction("""{"action":"build_design","name":"bench","design":{"palette":{"O":"oak_planks"},"layers":[["OOOOOOOOOOOO"]]}}""",
      {"build_design": "Build"}.toOrderedTable, 0)
    doAssert false, "Expected ValueError for 12-char row"
  except ValueError as e:
    err2 = e.msg
  doAssert "needs 1 to 11 characters (got 12)" in err2, err2

  var err3 = ""
  try:
    discard validateAction("""{"action":"build_design","name":"bench","design":{"palette":{"O":"oak_planks"},"layers":[["O","O","O","O","O","O","O","O","O","O","O","O"]]}}""",
      {"build_design": "Build"}.toOrderedTable, 0)
    doAssert false, "Expected ValueError for 12 Z rows"
  except ValueError as e:
    err3 = e.msg
  doAssert "needs 1 to 11 Z rows (got 12)" in err3, err3

block normalizeNestedLayerCellsAndProjectList:
  # #281: a 3D cell-array layer and an array-formatted project list are flattened.
  let offered = {"build_design": "Build"}.toOrderedTable
  let payload = """{"action":"build_design","name":"bench","project":["step 1","step 2"],"design":{"palette":{"P":"oak_planks"},"layers":[[["P","P","P"],["P",".","P"]]]}}"""
  let res = validateIdleAction("build_design", payload, offered, 0)
  doAssert res.choice == "build_design"
  doAssert res.arguments.design.isSome
  doAssert res.arguments.design.get().layers == @["PPP/P.P"], $res.arguments.design.get().layers
  doAssert res.arguments.project == some("step 1; step 2"), $res.arguments.project
  let walkRes = validateAction("""{"action":"walk_to","project":["scout","build"]}""",
    {"walk_to": "Walk"}.toOrderedTable, 0)
  doAssert walkRes.choice == "walk_to"
  doAssert walkRes.arguments.project == some("scout; build"), $walkRes.arguments.project

block strayCoordsIgnoredOnNonCoordinateIdleActions:
  # #287: harvest_trees with stray x/y/z from the shared game_action schema
  # succeeds with coordinates cleared, while walk_to still requires all three.
  let offered = {"harvest_trees": "Harvest", "walk_to": "Walk"}.toOrderedTable
  let harvested = validateIdleAction("game_action",
    """{"action":"harvest_trees","count":4,"x":-7,"y":66,"z":-319}""", offered, 0)
  doAssert harvested.choice == "harvest_trees"
  doAssert harvested.arguments.x.isNone
  doAssert harvested.arguments.y.isNone
  doAssert harvested.arguments.z.isNone
  doAssert harvested.arguments.count == some(4)
  try:
    discard validateIdleAction("game_action",
      """{"action":"walk_to","x":-7,"y":66}""", offered, 0)
    doAssert false, "walk_to with missing z must be rejected"
  except ValueError as e:
    doAssert "Walk_to needs all three coordinates" in e.msg, e.msg
  let walked = validateIdleAction("game_action",
    """{"action":"walk_to","x":-7,"y":66,"z":-319}""", offered, 0)
  doAssert walked.arguments.x == some(-7) and walked.arguments.y == some(66)
  doAssert walked.arguments.z == some(-319)

block edgeOverhangClampsWhenCenterInRange:
  # #288: a box whose center is inside perception range but edges overhang is
  # clamped to the nearest in-range box and returned cleanly (no ValueError).
  let bot: BlockPos = (-17, 63, -333)
  let clamped = resolveBlockMapBounds(BlockMapArguments(
    x1: some(-42), y1: some(61), z1: some(-342),
    x2: some(-28), y2: some(67), z2: some(-328)), bot)
  doAssert clamped.xMin == -41 and clamped.xMax == -28
  doAssert clamped.yMin == 61 and clamped.yMax == 67
  doAssert clamped.zMin == -342 and clamped.zMax == -328
  # A sign-flipped box still raises with the sign hint.
  let flipBot: BlockPos = (30, 65, 10)
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-40), y1: some(60), z1: some(-4),
      x2: some(-30), y2: some(70), z2: some(4)), flipBot)
    doAssert false, "sign-flipped box must be rejected"
  except ValueError as e:
    doAssert "check +/- sign on X/Z" in e.msg, e.msg
  # A box whose center is outside perception range still raises.
  let farBot: BlockPos = (0, 65, 0)
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(30), y1: some(60), z1: some(-4),
      x2: some(40), y2: some(70), z2: some(4)), farBot)
    doAssert false, "center-outside box must be rejected"
  except ValueError as e:
    doAssert "completely outside" in e.msg, e.msg
