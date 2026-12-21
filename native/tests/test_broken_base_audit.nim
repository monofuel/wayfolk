## Realistic broken-base integration test (#94, #85, #91, #95, #97, #98).
## Exercises messy terrain containing:
##   1. An open unroofed/missing-wall enchanting room (#85 enclosure BFS + dark/no-door checks).
##   2. Three enclosed deep yard pits (#94 bottom-up yard backfill plan).
##   3. A 1-block exterior wall torch crawl gap alongside a lit paved interior courtyard road (#98),
##      verifying true exterior breaches are caught while interior courtyard survey edges do not
##      false-positive, AND unlit wilderness edges inside an L-shaped hull still trigger breaches.
##   4. Wall-aware site selection enforcing >=4-block outer perimeter setback (#97).
##   5. Shared BasePlan building footprint persistence protecting building walls (#91).
##   6. Roof/battlement eye-reach geometry verification across named blueprints (#95).

import
  std/[json, math, options, strformat, strutils, tables],
  bot/[blueprints, breach_audit, build_site, nav, perimeter_wall, remodel, types, yard],
  policy/[actors, mine_memory]

proc makeBaseWorld(): tuple[blocks: Table[BlockPos, string], light: Table[BlockPos, int], hull: BaseHull] =
  var blocks: Table[BlockPos, string]
  var light: Table[BlockPos, int]
  # Solid flat grass ground y=63, subsoil y=61..62 across [-18..18, -18..18].
  for x in -18..18:
    for z in -18..18:
      blocks[(x, 61, z)] = "stone"
      blocks[(x, 62, z)] = "dirt"
      blocks[(x, 63, z)] = "grass_block"
      for y in 64..70:
        light[(x, y, z)] = 0
  # Outer perimeter wall on |x| == 12 or |z| == 12 (y=64..66), lit interior courtyard.
  for x in -12..12:
    for z in -12..12:
      if abs(x) == 12 or abs(z) == 12:
        for y in 64..66:
          blocks[(x, y, z)] = "cobbled_deepslate"
      else:
        for y in 64..68:
          light[(x, y, z)] = 11
  # Paved interior courtyard road running east-west at z = -6.
  for x in -11..11:
    blocks[(x, 63, -6)] = "dirt_path"
  # 1-block crawl gap with torch on south exterior wall at (0, 64, 12).
  blocks[(0, 64, 12)] = "torch"
  # Open enchanting room at (-2..2, 64..67, -2..2): floor + N/S/W walls, missing E wall & roof.
  for dx in -2..2:
    for dz in -2..2:
      blocks[(dx, 63, dz)] = "spruce_planks"
      if dx == -2 or dz == -2 or dz == 2:
        for y in 64..66:
          blocks[(dx, y, dz)] = "stone_bricks"
  blocks[(0, 64, 0)] = "enchanting_table"
  blocks[(0, 64, -2)] = "spruce_door"
  blocks[(0, 65, -2)] = "spruce_door"
  (blocks, light, BaseHull(minX: -12, maxX: 12, minZ: -12, maxZ: 12))

block defect1_enclosureAuditAndRepair:
  var w = makeBaseWorld()
  let leaksOpen = findBuildingEnclosureLeaks(w.blocks, w.light, -10, 10, 62, 70, -10, 10)
  doAssert leaksOpen.len == 1 and leaksOpen[0].kind == blkEnclosureLeak
  doAssert "building enclosure leak at" in leaksOpen[0].formatBuildingLeak()

  # Repair missing east wall and roof -> enclosed, lit, with doorway => 0 leaks.
  for dz in -2..2:
    for y in 64..66:
      w.blocks[(2, y, dz)] = "stone_bricks"
  for dx in -2..2:
    for dz in -2..2:
      w.blocks[(dx, 67, dz)] = "spruce_planks"
  let leaksRepaired = findBuildingEnclosureLeaks(w.blocks, w.light, -10, 10, 62, 70, -10, 10)
  doAssert leaksRepaired.len == 0, "repaired room should have 0 leaks, got " & $leaksRepaired.len

  # Dark interior (light = 3) flags blkDarkInterior.
  var darkLight = w.light
  darkLight[(1, 64, 0)] = 3
  let leaksDark = findBuildingEnclosureLeaks(w.blocks, darkLight, -10, 10, 62, 70, -10, 10)
  doAssert leaksDark.len == 1 and leaksDark[0].kind == blkDarkInterior
  doAssert "dark building interior at" in leaksDark[0].formatBuildingLeak()

  # Sealed room with no doorway flags blkMissingDoorway.
  w.blocks[(0, 64, -2)] = "stone_bricks"
  w.blocks[(0, 65, -2)] = "stone_bricks"
  let leaksNoDoor = findBuildingEnclosureLeaks(w.blocks, w.light, -10, 10, 62, 70, -10, 10)
  doAssert leaksNoDoor.len == 1 and leaksNoDoor[0].kind == blkMissingDoorway
  doAssert "missing doorway at" in leaksNoDoor[0].formatBuildingLeak()

  # Outdoor chest sitting on grass outside a building wall must NOT trigger an indoor enclosure leak,
  # and a tall enclosed hall whose roof sits above a truncated survey top (y1 < anchor.y + 5) must NOT false-flag.
  w.blocks[(0, 64, -2)] = "spruce_door"
  w.blocks[(0, 65, -2)] = "spruce_door"
  w.blocks[(0, 64, -4)] = "chest" # outdoor chest on grass outside north wall
  let leaksOutdoor = findBuildingEnclosureLeaks(w.blocks, w.light, -10, 10, 62, 66, -10, 10)
  doAssert leaksOutdoor.len == 0, "outdoor chest & truncated roof ceiling must not false-flag, got " & $leaksOutdoor.len

block defect2_threeDeepYardHoles:
  var task = BotTask(kind: tkTidyBase, tidyCenter: (-6, 64, -6), tidyRadius: 6)
  for x in -12..0:
    for z in -12..0:
      task.tidyBlocks[(x, 60, z)] = "stone"
      task.tidyBlocks[(x, 61, z)] = "stone"
      task.tidyBlocks[(x, 62, z)] = "dirt"
      task.tidyBlocks[(x, 63, z)] = "grass_block"
      for y in 62..65:
        task.tidyLight[(x, y, z)] = 11
  # Carve 3 separate enclosed 2-deep yard pits.
  for hole in [(-5, -5), (-8, -5), (-5, -8)]:
    task.tidyBlocks.del((hole[0], 63, hole[1]))
    task.tidyBlocks.del((hole[0], 62, hole[1]))
  task.planTidyHoles()
  doAssert task.roadCells.len == 6, "expected 6 cells across 3 2-deep pits, got " & $task.roadCells.len
  # Bottom layer (y=62) must all be scheduled before top cap layer (y=63).
  doAssert task.roadCells[0].y == 62 and task.roadCells[1].y == 62 and task.roadCells[2].y == 62
  doAssert task.roadCells[3].y == 63 and task.roadCells[4].y == 63 and task.roadCells[5].y == 63

block defect3_crawlBreachVsInteriorCourtyardSeed:
  var w = makeBaseWorld()
  # Survey box centered at (0, 64, 4) with r=10:
  #   z=14 is outside south hull (must seed & catch crawl gap at (0,64,12))
  #   z=-6 is strictly inside hull along lit dirt_path courtyard (must NOT false-positive).
  let repBefore = findMobBreaches(w.blocks, -10, 10, 62, 68, -6, 14, (0, 64, 4), some(w.hull), w.light)
  doAssert repBefore.breached and repBefore.kind == bkCrawl
  doAssert repBefore.breachPos == (0, 64, 12) and repBefore.hasTorch,
    "expected exact torch crawl-gap cell (0,64,12), got " & repBefore.formatBreach()
  doAssert "(torch, " in repBefore.formatBreach()

  # Seal the 1-block torch crawl gap -> 0 breaches AND 0 courtyard survey-edge false positives!
  w.blocks[(0, 64, 12)] = "cobbled_deepslate"
  let repAfter = findMobBreaches(w.blocks, -10, 10, 62, 68, -6, 14, (0, 64, 4), some(w.hull), w.light)
  doAssert not repAfter.breached, "sealed perimeter with lit courtyard edge should report 0 breaches, got: " & repAfter.formatBreach()

  # Unlit wilderness edge even inside an L-shaped bounding hull (no light, no nearby built markers)
  # MUST still seed and report a real exterior breach when no wall blocks it!
  var wildBlocks: Table[BlockPos, string]
  var wildLight: Table[BlockPos, int]
  for x in -10..10:
    for z in -10..10:
      wildBlocks[(x, 63, z)] = "grass_block"
      wildLight[(x, 64, z)] = 0
  let bigHull = BaseHull(minX: -20, maxX: 20, minZ: -20, maxZ: 20)
  let repWild = findMobBreaches(wildBlocks, -8, 8, 62, 67, -8, 8, (0, 64, 0), some(bigHull), wildLight)
  doAssert repWild.breached and repWild.kind == bkWalk,
    "unlit wilderness edge inside L-shaped hull must never be skipped"

block defect4_siegeRampSetback97:
  # Exact base hull X=-6..6, Z=-6..6. Only clear spot on east side at x=8..12 (2 blocks outside wall)
  # must be REJECTED (outerClearance < 4), while x=11..15 (5 blocks outside wall) is ACCEPTED.
  var blocksClose: Table[BlockPos, string]
  for x in -10..18:
    for z in -10..10:
      blocksClose[(x, 63, z)] = "grass_block"
      # Block interior & far exterior with water so ONLY x=7..13, z=-2..4 is dry land.
      if x < 7 or x > 13 or z < -3 or z > 5:
        blocksClose[(x, 63, z)] = "water"
  var taskReject = BotTask(
    kind: tkBuild,
    buildingKind: "house",
    blueprint: houseBlueprint("spruce"),
    buildAnchorPos: some((10, 64, 0)),
    mineHull: some(BaseHull(minX: -6, maxX: 6, minZ: -6, maxZ: 6)),
    siteBlocks: blocksClose
  )
  pickFlatClearSite(taskReject, ActorView(x: 10, y: 64, z: 0))
  doAssert taskReject.finished and not taskReject.ok,
    "building 0..3 blocks outside perimeter hull must be rejected (#97)"

  # Now open clear ground 5..11 blocks outside east wall (x=11..18) -> accepted with >=4 setback!
  var blocksFar: Table[BlockPos, string]
  for x in -4..22:
    for z in -10..10:
      blocksFar[(x, 63, z)] = if x >= 11 and x <= 18 and z >= -4 and z <= 4: "grass_block" else: "water"
  var taskAccept = BotTask(
    kind: tkBuild,
    buildingKind: "house",
    blueprint: houseBlueprint("spruce"),
    buildAnchorPos: some((14, 64, 0)),
    mineHull: some(BaseHull(minX: -6, maxX: 6, minZ: -6, maxZ: 6)),
    siteBlocks: blocksFar
  )
  pickFlatClearSite(taskAccept, ActorView(x: 14, y: 64, z: 0))
  doAssert not taskAccept.finished and taskAccept.origin.x >= 10,
    "building >=4 blocks outside hull must be accepted (#97), got origin=" & $taskAccept.origin

block defect5_basePlanBuildingPersistence91:
  var folk = Folk(name: "Wayfarer", memory: %*{"basePlan": {"doorHull": [-10, -10, 10, 10], "hull": [-20, -20, 20, 20]}})
  folk.saveBuildingFootprint("enchanting_building", (4, 64, 4), 5, 5)
  # Duplicate save must be a no-op.
  folk.saveBuildingFootprint("enchanting_building", (4, 64, 4), 5, 5)
  doAssert folk.memory["basePlan"]["buildings"].len == 1
  let bpts = folk.observedBuildings()
  doAssert bpts.len == 3 and (4, 64, 4) in bpts and (8, 64, 8) in bpts
  # Protected building walls from basePlan.buildings must not be flagged obsolete.
  var bldgWall: Table[BlockPos, string]
  for x in 4..8:
    for y in 64..66:
      bldgWall[(x, y, 4)] = "cobblestone"
    bldgWall[(x, 63, 2)] = "dirt_path"
    bldgWall[(x, 63, 6)] = "dirt_path"
  doAssert findObsoleteInteriorWalls(bldgWall, BaseHull(minX: -10, maxX: 10, minZ: -10, maxZ: 10),
    bpts, 63).len == 0
  # Saving an outlying building extends doorHull.
  folk.saveBuildingFootprint("watchtower", (12, 64, 2), 5, 5)
  let ex = folk.observedExactHull()
  doAssert ex.isSome and ex.get().maxX == 16

block defect6_roofReachGeometry95:
  # Verify standing on the interior floor (origin.y + 1, eyes at origin.y + 2.62) reaches
  # every dy=4..5 roof/battlement cell within 4.2 blocks for all core blueprints (#95).
  for kind in ["house", "large_house", "watchtower", "enchanting_building", "stone_storage_hall"]:
    let bp = resolveBlueprint(kind, "spruce")
    for cell in bp.cells:
      if cell.dy < 4: continue
      let sx = if bp.width <= 5 and bp.depth <= 5: 2.5
               else: clamp(cell.dx.float64 + 0.5, 1.5, bp.width.float64 - 1.5)
      let sz = if bp.width <= 5 and bp.depth <= 5: 2.5
               else: clamp(cell.dz.float64 + 0.5, 1.5, bp.depth.float64 - 1.5)
      let d = sqrt((sx - (cell.dx.float64 + 0.5))^2 + ((1.0 + EyeHeight) - (cell.dy.float64 + 0.5))^2 + (sz - (cell.dz.float64 + 0.5))^2)
      doAssert d <= 4.2, &"#95 roof cell ({cell.dx},{cell.dy},{cell.dz}) of {kind} out of reach: {d:.2f}"

block defect7_inPlaceRemodelPlanner64:
  # Verify planRemodel detects Snowhaven-style open-west 5x4x5 spruce storage shed,
  # preserves chests/crafting_table, fences 1x1 windows, and installs a west-facing spruce_door.
  var shed: Table[BlockPos, string]
  for x in -17..(-5):
    for z in 31..43:
      shed[(x, 69, z)] = "grass_block"
  for x in -13..(-9):
    for z in 35..39:
      shed[(x, 70, z)] = "spruce_planks"
      shed[(x, 73, z)] = "spruce_planks"
      if x == -9 or z == 35 or z == 39:
        for y in 71..72:
          if (z in [35, 39] and x == -11 and y == 72) or (x == -9 and z == 37 and y == 72): continue
          shed[(x, y, z)] = "spruce_planks"
  shed[(-13, 71, 38)] = "crafting_table"
  shed[(-10, 71, 36)] = "chest"
  shed[(-11, 71, 36)] = "chest"
  shed[(-10, 71, 38)] = "chest"
  shed[(-11, 71, 38)] = "chest"
  shed[(-10, 71, 37)] = "torch"
  let planOpt = planRemodel(shed, (-11, 71, 37), "oak")
  doAssert planOpt.isSome
  let plan = planOpt.get()
  doAssert plan.origin == (-13, 70, 35) and plan.wood == "spruce" and plan.facing == 3
  var hasDoor = false
  var fenceCount = 0
  for c in plan.blueprint.cells:
    # Must NEVER overwrite existing crafting_table at (-13, 71, 38) -> dx=0, dy=1, dz=3!
    doAssert not (c.dx == 0 and c.dy == 1 and c.dz == 3), "remodel must preserve existing crafting_table"
    if c.item == "spruce_door" and c.dx == 0 and c.dy == 1 and c.dz == 2: hasDoor = true
    if c.item == "spruce_fence": inc fenceCount
  doAssert hasDoor and fenceCount == 3, "expected west spruce_door and 3 fenced windows, got fences=" & $fenceCount

  # #64 balcony & expand remodel planners: verify attached 3x2 fenced balcony + doorway cutout,
  # and +3-block contiguous expansion wing + 2x2 archway without overwriting existing stations.
  # First close the shed so it represents a finished existing house to add a balcony / expand!
  for y in 71..72:
    shed[(-13, y, 36)] = "spruce_planks"
    shed[(-13, y, 38)] = "spruce_planks"
  shed[(-13, 71, 37)] = "spruce_door"
  shed[(-13, 72, 37)] = "spruce_door"
  let balOpt = planRemodel(shed, (-11, 71, 37), "spruce", feature = "balcony")
  doAssert balOpt.isSome, "#64 balcony remodel plan must succeed on enclosed house"
  let bal = balOpt.get()
  var balFences = 0
  var balTorches = 0
  for c in bal.blueprint.cells:
    if c.item == "spruce_fence": inc balFences
    if c.item == "torch": inc balTorches
  doAssert balFences >= 4 and balTorches >= 1 and bal.clearCells.len >= 1,
    "#64 balcony must place fenced deck, torch, and doorway cutout"
  let expOpt = planRemodel(shed, (-11, 71, 37), "spruce", feature = "expand")
  doAssert expOpt.isSome, "#64 expand remodel plan must succeed on enclosed house"
  let exp = expOpt.get()
  doAssert exp.blueprint.cells.len >= 20 and exp.clearCells.len >= 1,
    "#64 expand must add contiguous wing blocks and interior archway"

block defect8_outdoorChestAndUndergroundBasementFalsePositives:
  # Outdoor courtyard chest sitting on stone beside 2 exterior walls under open sky (Snowhaven -7,71,4)
  # must NOT false-flag as an unsealed indoor building, whereas an unroofed 3-walled room still does!
  var yardBlocks: Table[BlockPos, string]
  var yardLight: Table[BlockPos, int]
  for x in -12..0:
    for z in 0..12:
      yardBlocks[(x, 70, z)] = "stone_bricks"
      for y in 71..76:
        yardLight[(x, y, z)] = 11
  for z in 2..10:
    for y in 71..73:
      yardBlocks[(-6, y, z)] = "stone_bricks"
  for x in -10..(-6):
    for y in 71..73:
      yardBlocks[(x, y, 10)] = "stone_bricks"
  yardBlocks[(-7, 71, 4)] = "chest"
  let outdoorLeaks = findBuildingEnclosureLeaks(yardBlocks, yardLight, -12, 0, 69, 76, 0, 12)
  doAssert outdoorLeaks.len == 0, "outdoor courtyard chest under open sky must not false-flag, got " & $outdoorLeaks.len

  # Underground lit basement masonry 4 blocks below tidyCenter.y must NOT false-flag as surface masonry hole!
  var baseTask = BotTask(kind: tkTidyBase, buildingKind: "breach", tidyCenter: (0, 71, 10), tidyRadius: 10)
  for x in -4..4:
    for z in 6..14:
      baseTask.tidyBlocks[(x, 70, z)] = "grass_block"
      for y in 65..74:
        baseTask.tidyLight[(x, y, z)] = 11
  for (dx, dz) in [(1,0), (-1,0), (0,1)]:
    baseTask.tidyBlocks[(2 + dx, 67, 10 + dz)] = "cobblestone"
  baseTask.auditRemnants()
  doAssert "masonry hole" notin baseTask.message, "underground basement tunnel must not false-flag: " & baseTask.message

  # Softmax-style lit interior courtyard edge (light=5, strictly inside doorHull) must NOT spawn exterior mob breach!
  var smBlocks: Table[BlockPos, string]
  var smLight: Table[BlockPos, int]
  for x in -10..10:
    for z in -10..10:
      smBlocks[(x, 63, z)] = "grass_block"
      smLight[(x, 64, z)] = 5
  let smHull = BaseHull(minX: -20, maxX: 20, minZ: -20, maxZ: 20)
  let smRep = findMobBreaches(smBlocks, -8, 8, 62, 67, -8, 8, (0, 64, 0), some(smHull), smLight)
  doAssert not smRep.breached, "lit interior courtyard edge strictly inside doorHull must not false-flag"

echo "PASS broken_base_audit (#94, #85, #91, #95, #97, #98, #64)"
