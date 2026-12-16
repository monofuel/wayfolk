## Unit checks for core A* navigation, survival blueprints, and unified bot action dispatch.

import
  std/[options, tables],
  navigation,
  bot/[blueprints, mining, nav, runner, types]

block routePlanning:
  var terrain = Terrain(low: (-2, 62, -2), high: (6, 67, 4))
  for x in -2..6:
    for z in -2..4:
      terrain.blocks[(x, 63, z)] = "stone"
  # Place a 2-high wall blocking the straight line at x=2, z=-1..1.
  for z in -1..1:
    terrain.blocks[(2, 64, z)] = "cobblestone"
    terrain.blocks[(2, 65, z)] = "cobblestone"
  let route = planRoute(terrain, (0, 64, 0), 4.5, 0.5, 0.5, 0)
  doAssert route.steps.len > 0, "expected a detour route around the wall"
  for step in route.steps:
    doAssert not (step.cell.x == 2 and step.cell.z in -1..1), "route passed through wall"

block buildingBlueprints:
  for kind in ["house", "crafting_building", "storage_building"]:
    let bp = resolveBlueprint(kind, "spruce")
    doAssert bp.cells.len > 30, "blueprint too small: " & kind
    let mats = materialCounts(bp)
    doAssert mats.getOrDefault("spruce_planks") > 0, "blueprint did not adapt wood species"
  doAssert materialCounts(resolveBlueprint("house")).getOrDefault("oak_door") == 1
  doAssert materialCounts(resolveBlueprint("crafting_building")).getOrDefault("crafting_table") == 1
  doAssert materialCounts(resolveBlueprint("storage_building")).getOrDefault("chest") >= 4

block unifiedActionDispatch:
  var task: BotTask
  let view = ActorView(tick: 10, name: "Wayfarer", x: 0.5, y: 64.0, z: 0.5)
  let r1 = dispatchActionJson(task, view, """{"action":"harvest_trees","count":12}""")
  doAssert r1.ok and task.kind == tkHarvestTrees and task.logsWanted == 12
  let r2 = dispatchActionJson(task, view, """{"action":"build","building":"storage_building"}""")
  doAssert r2.ok and task.kind == tkBuild and task.buildingKind == "storage_building"
  let r3 = dispatchActionJson(task, view, """{"action":"stop"}""")
  doAssert r3.ok and task.kind == tkNone

  # Verify Eye-of-Ender two-ray Stronghold triangulation math.
  let tri = triangulateRays(0.0, 0.0, 1.0, 1.0, 0.0, 200.0, 1.0, -1.0)
  doAssert tri.isSome
  doAssert abs(tri.get().x - 100.0) < 0.01 and abs(tri.get().z - 100.0) < 0.01
  # Parallel rays must return none.
  doAssert triangulateRays(0.0, 0.0, 1.0, 0.0, 0.0, 50.0, 1.0, 0.0).isNone
  # Cliff-direction mask check (bit 6 = +X direction).
  var cliffView = ActorView(cliffDirMask: 1'u8 shl 6)
  doAssert isCliffDirection(cliffView, 1.0, 0.0)
  doAssert not isCliffDirection(cliffView, -1.0, 0.0)

  # Walking down a 1-block-per-step staircase (no sheer cliff mask) must NOT hold sneak and freeze at the top.
  var stairNav = initNav(4.5, 58.0, 0.5, 1.0)
  stairNav.waypoints = @[PathPoint(x: 3.5, y: 60.0, z: 0.5)]
  let stairView = ActorView(tick: 10, x: 0.5, y: 64.0, z: 0.5, onGround: true, cliffDirMask: 0'u8)
  var stairIn = neutralInput(0, 0)
  var stairQ: Option[BotQueryReq]
  discard stepNav(stairView, stairNav, stairIn, stairQ)
  doAssert not stairIn.sneak and stairIn.forward > 0.5'f32, "stair descent must not edge-clamp sneak"

  # Swimming sideways back-and-forth below a sheer cliff target must NOT loop forever even when
  # lateral drift > 0.8 blocks resets stuckTicks.
  var cliffWaterNav = initNav(29.5, 67.0, -8.5, 1.0)
  for t in 1..180:
    let wobbleX = 29.0 + (if (t div 20) mod 2 == 0: 0.0 else: 1.5)
    let wView = ActorView(tick: t.int64, x: wobbleX, y: 62.5, z: -12.2, inWater: true, blocked: true)
    var wIn = neutralInput(0, 0)
    var wQ: Option[BotQueryReq]
    discard stepNav(wView, cliffWaterNav, wIn, wQ)
    if cliffWaterNav.failed: break
  doAssert cliffWaterNav.failed, "water-cliff oscillation must fail cleanly via noProgressTicks"

block miningPickaxeAndAscent:
  # 1. Partial-stick pickaxe crafting: wanting 5 stone pickaxes with 5 sticks + 149 cobble
  #    must craft 2 stone pickaxes instead of aborting all-or-nothing.
  let invView = ActorView(
    tick: 101, x: 0.5, y: 64.0, z: 0.5,
    inventory: @[
      InvItem(item: "cobblestone", count: 149),
      InvItem(item: "stick", count: 5),
    ]
  )
  var ironTask: BotTask
  startMiningResource(ironTask, invView, "iron", 8, "")
  handleMineReply(ironTask, invView, "craftIngredients", """{"ok":true,"chests":[]}""")
  doAssert not ironTask.finished, "partial sticks must not abort iron mining: " & ironTask.message
  var craftedStonePicks = 0
  for step in ironTask.craftQueue:
    if step.item == "stone_pickaxe": craftedStonePicks += step.count
  doAssert craftedStonePicks == 2, "expected 2 stone pickaxes queued from 5 sticks, got " & $craftedStonePicks

  # 2. Pickaxe-less underground emergency ascent must NOT abort to mnFindChestOut at Y=52.
  let deepView = ActorView(tick: 201, x: -33.3, y: 52.0, z: -349.3, onGround: true)
  var ascTask: BotTask
  startMiningResource(ascTask, deepView, "surface", 1, "")
  var ascIn = neutralInput(0, 0)
  var ascQ: Option[BotQueryReq]
  var emptyItems = initTable[string, int32]()
  stepMiningResource(ascTask, deepView, ascIn, ascQ, emptyItems)
  doAssert ascTask.mineAscending and ascTask.minePhase == mnShaftCheck,
    "bare-hand emergency ascent must stay ascending underground"
  doAssert ascQ.isSome and ascQ.get().kind == "survival"
  handleMineReply(ascTask, deepView, "survival", """{"blockLight":8}""")
  ascQ = none(BotQueryReq)
  stepMiningResource(ascTask, deepView, ascIn, ascQ, emptyItems)
  doAssert ascQ.isSome and ascQ.get().kind == "region",
    "bare-hand emergency ascent must scan the next ascending shaft step"
