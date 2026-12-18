## Unit tests for hull-driven terrain-conforming perimeter walls (#88, #112, #113, #98).

import
  std/[options, tables],
  bot/[breach_audit, perimeter_wall, runner, types]

block hullMargin:
  let anchors: seq[BlockPos] = @[(0, 71, 0), (-28, 71, 53), (18, 71, -12), (10, 71, 48)]
  let hull = computeBaseHull(anchors, 5)
  doAssert hull.minX == -33 and hull.maxX == 23
  doAssert hull.minZ == -17 and hull.maxZ == 58

block riverAndSlopeConformingWall:
  var terrain = initTable[BlockPos, string]()
  # Flat dry ground at Y=70 for x=0..8, except a 3-deep frozen stream along the wall centerline z=1 at x=3..5
  # (non-uniform across Z to verify exact-column terrain lookup at origin.z + lz - minLz).
  for x in -2..10:
    for z in -2..4:
      if x in 3..5 and z == 1:
        for y in 64..66: terrain[(x, y, z)] = "stone"
        for y in 67..69: terrain[(x, y, z)] = "water"
        terrain[(x, 70, z)] = "ice"
      else:
        for y in 64..70: terrain[(x, y, z)] = "dirt"
  let bp = buildPerimeterWallSegment((0, 71, 0), 9, 2, terrain, @[4], "spruce")
  # Must extend solid cobblestone foundation columns down through ice/water to riverbed Y=67 (dy = -4) at stream columns!
  var hasRiverFooting = false
  var hasDoor = false
  var hasOverhang = false
  for c in bp.cells:
    if c.dx == 4 and c.dy == -4 and c.item == "cobblestone":
      hasRiverFooting = true
    if c.item == "spruce_door":
      hasDoor = true
    if c.dz == 2 and c.dy >= 3 and c.item in ["cobblestone", "stone_bricks"]:
      hasOverhang = true
  doAssert hasRiverFooting, "expected riverbed footing column beneath stream"
  doAssert hasDoor, "expected road crossing gate door"
  doAssert hasOverhang, "expected outward anti-spider overhang lip"

  # Stamp the built wall into a closed enclosure and confirm #98 breach audit reports 0 breaches.
  var world = initTable[BlockPos, string]()
  for x in -2..10:
    for z in -2..10:
      world[(x, 70, z)] = "grass_block"
  # Stamp south wall along Z=8 (bp), plus matching east/west/north walls.
  for c in bp.cells:
    if c.dy >= 0:
      world[(c.dx, 71 + c.dy, 7 + c.dz)] = c.item
  for x in 0..8:
    for dy in 0..3:
      world[(x, 71 + dy, 0)] = "stone_bricks"
  for z in 0..8:
    for dy in 0..3:
      world[(0, 71 + dy, z)] = "stone_bricks"
      world[(8, 71 + dy, z)] = "stone_bricks"
  let rep = findMobBreaches(world, -2, 10, 69, 75, -2, 10, (4, 71, 4))
  doAssert not rep.breached, "terrain-conforming perimeter wall with closed gate must pass #98 breach audit: " & rep.formatBreach()

block obsoleteInteriorWallDetection:
  var world = initTable[BlockPos, string]()
  let hull = BaseHull(minX: -30, maxX: 20, minZ: -15, maxZ: 55)
  # Obsolete 1-thick curtain wall slicing east-west along Z=29 inside the expanded hull.
  for x in -15.. -5:
    world[(x, 71, 29)] = "cobblestone"
    world[(x, 72, 29)] = "stone_bricks"
    world[(x, 73, 29)] = "stone_bricks"
  # Outer hull wall at Z=55 (should NOT be flagged).
  for x in -15.. -5:
    world[(x, 71, 55)] = "cobblestone"
    world[(x, 72, 55)] = "stone_bricks"
  let obsolete = findObsoleteInteriorWalls(world, hull, @[(5, 71, 40)], 70)
  doAssert obsolete.len > 0 and obsolete[0].z == 29
  for p in obsolete:
    doAssert p.z == 29, "only obsolete interior wall should be flagged"
  # Columns touching wooden buildings, fences, chests, or signs must never be flagged as obsolete (#88).
  world[(-15, 71, 28)] = "spruce_planks"
  world[(-14, 71, 30)] = "chest"
  world[(-13, 71, 30)] = "spruce_fence"
  let guarded = findObsoleteInteriorWalls(world, hull, @[(5, 71, 40)], 70)
  for p in guarded:
    doAssert p.x notin [-15, -14, -13], "column adjacent to building/chest/fence must be preserved: " & $p

block crouchActionHoldsSneak:
  # #62: tkCrouch must hold input.sneak = true until deadline and stand up cleanly when count=0.
  var t: BotTask
  var v = ActorView(tick: 100)
  var inp: ActorInput
  var q: Option[BotQueryReq]
  startCrouch(t, v, 40)
  doAssert t.kind == tkCrouch and not t.finished
  stepTask(t, v, inp, q, initTable[string, int32]())
  doAssert inp.sneak and not t.finished
  v.tick = 140
  inp = ActorInput()
  stepTask(t, v, inp, q, initTable[string, int32]())
  doAssert inp.sneak and t.finished and t.ok
  startCrouch(t, v, 0)
  doAssert t.kind == tkNone and t.finished and t.ok
