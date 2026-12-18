## Unit tests for hull-driven terrain-conforming perimeter walls (#88, #112, #113, #98).

import
  std/[json, options, strutils, tables],
  bot/[breach_audit, perimeter_wall, runner, types],
  policy/[actors, mine_memory]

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
  # Active north and south settlement evidence on BOTH sides of Z=29 (courtyard plaza north, outer wall/road south).
  for x in -15.. -5:
    world[(x, 70, 24)] = "spruce_slab"
    world[(x, 70, 34)] = "spruce_slab"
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

block exteriorAndRoofedWallsNeverFlaggedObsolete:
  # Regression for T153337 (-28,71,55) and T152924 (12,70,47):
  # 1) South exterior wall Z=55 with wild terrain south of Z=55 MUST NEVER be flagged obsolete even
  #    if a padded hull claims maxZ=65.
  # 2) L-shaped east exterior wall X=12 at Z=40..50 MUST NEVER be flagged obsolete even when hull.maxX=19.
  # 3) Roofed cobblestone building wall MUST NEVER be flagged obsolete.
  var world = initTable[BlockPos, string]()
  let inflatedHull = BaseHull(minX: -42, maxX: 30, minZ: -42, maxZ: 65)
  # South exterior wall at Z=55 (settlement north at Z=50, wild snow/grass south at Z=56..62).
  for x in -28.. -18:
    world[(x, 71, 55)] = "cobblestone"
    world[(x, 72, 55)] = "cobblestone"
    world[(x, 73, 55)] = "cobblestone"
    world[(x, 70, 50)] = "dirt_path"
    world[(x, 70, 58)] = "grass_block"
  # L-shaped east exterior wall at X=12, Z=40..50 (settlement west at X=8, wild terrain east at X=15..20).
  for z in 40..50:
    world[(12, 71, z)] = "cobbled_deepslate"
    world[(12, 72, z)] = "cobbled_deepslate"
    world[(8, 70, z)] = "spruce_slab"
    world[(16, 70, z)] = "grass_block"
  # Roofed cobblestone building wall along Z=23 (X=-18..-12) with 2-block-deep cobblestone roof at Y=74 on north side,
  # even with structures on both sides.
  for x in -18.. -12:
    world[(x, 71, 23)] = "cobblestone"
    world[(x, 72, 23)] = "cobblestone"
    world[(x, 73, 23)] = "cobblestone"
    world[(x, 74, 22)] = "cobblestone"
    world[(x, 74, 21)] = "cobblestone"
    world[(x, 70, 18)] = "spruce_slab"
    world[(x, 70, 27)] = "spruce_slab"
  # L-shaped west exterior wall at X=-29, Z=36..41 with a southwest corner step-out at X=-32, Z=43..47
  # (must NOT be flagged obsolete via lateral corner reach).
  for z in 36..41:
    world[(-29, 71, z)] = "cobbled_deepslate"
    world[(-29, 72, z)] = "cobbled_deepslate"
    world[(-25, 70, z)] = "spruce_slab"
  for z in 43..47:
    world[(-32, 71, z)] = "cobblestone"
    world[(-32, 72, z)] = "cobblestone"
  let flagged = findObsoleteInteriorWalls(world, inflatedHull, @[], 70)
  doAssert flagged.len == 0, "exterior or roofed building walls falsely flagged obsolete: " & $flagged

block exactHullDepadsLegacyExcavationBuffer:
  # Regression for T153337: legacy basePlan.hull stores door +/- BuildingDepth(10) for mine safety;
  # observedExactHull() must de-pad it for tkTidyBase and includeDoors() must track exact unpadded doorHull.
  var f = Folk(name: "Wayfarer", memory: %*{
    "idle": {"home": {"x": 0, "y": 71, "z": 10}},
    "basePlan": {"hull": [-42, -42, 30, 65]}
  })
  let depadded = f.observedExactHull()
  doAssert depadded.isSome
  doAssert depadded.get() == BaseHull(minX: -32, minZ: -32, maxX: 20, maxZ: 55)
  # Z=55 south exterior wall sits on depadded.maxZ (55 > innerMaxZ=52), NEVER inside inner bounds!
  f.task = BotTask(kind: tkTidyBase, buildingKind: "breach")
  f.loadMinePlan()
  doAssert f.task.mineHull == depadded
  f.includeDoors(%*[{"x": -24, "y": 71, "z": 55}, {"x": 16, "y": 71, "z": -10}])
  doAssert f.memory{"basePlan", "doorHull"} == %*[-32, -32, 20, 55]
  doAssert f.memory{"basePlan", "hull"} == %*[-42, -42, 30, 65]

block lightBaseAimsBeforeClosingAdjacentGatePanel:
  # Regression for 3-wide road gate panels: lbCloseGate must wait for look ray to lock onto
  # the target panel instead of firing setGate on a stale look target from the previous panel.
  var t = BotTask(
    kind: tkLightBase,
    lightPhase: lbCloseGate,
    lightGates: @[((-29, 72, 30), "spruce_fence_gate")],
    lightGateIdx: 0,
    deadlineTick: 500
  )
  var v = ActorView(tick: 100, x: -27.5, y: 72.0, z: 30.5, hasLook: true, look: (-29, 72, 29))
  var inp: ActorInput
  var q: Option[BotQueryReq]
  stepTask(t, v, inp, q, initTable[string, int32]())
  doAssert q.isNone, "must not fire setGate while still looking at neighbor gate panel (-29,72,29)"
  v.tick = 101
  v.look = (-29, 72, 30)
  q = none(BotQueryReq)
  stepTask(t, v, inp, q, initTable[string, int32]())
  doAssert q.isSome and q.get().kind == "interact" and "\"setGate\"" in q.get().payload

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
