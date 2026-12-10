## Unit checks for core A* navigation, survival blueprints, and unified bot action dispatch.

import
  std/[options, tables],
  navigation,
  bot/[blueprints, nav, runner, types]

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
