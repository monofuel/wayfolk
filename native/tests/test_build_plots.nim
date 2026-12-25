## Protect completed builds even where the surveyed layer looks clear.
import
  std/[json, options, strutils, tables],
  bot/[build_checks, build_plots, build_site, builder, types],
  observations/[block_map],
  policy/[actors, mine_memory]

block readExactAndHistoricalFootprints:
  let memory = %*{"basePlan": {"buildings": [
    {"kind": "workshop", "x": 8, "y": 64, "z": 10, "w": 4, "d": 6}]},
    "built_landmarks": [{"kind": "ascii:copper_well_shrine", "x": -37.0, "y": 64, "z": -348.0}]}
  let folk = Folk(memory: memory)
  doAssert folk.settlementPlots().len == 2
  doAssert overlapsBuilding((-37, 66, -348), 3, 3, folk.settlementPlots())
  doAssert overlapsBuilding((-27, 70, -338), 1, 1, folk.settlementPlots())
  folk.saveBuildingFootprint("ascii:copper_well_shrine", (-37, 64, -348), 5, 3)
  let plots = folk.settlementPlots()
  doAssert plots.len == 2 and folk.memoryDirty
  doAssert folk.memory{"basePlan", "buildings"}.len == 1
  doAssert folk.observedBuildings().len == 3
  doAssert overlapsBuilding((-32, 66, -345), 1, 1, plots)
  doAssert not overlapsBuilding((-31, 66, -344), 1, 1, plots)
  doAssert not overlapsBuilding((-27, 70, -338), 1, 1, plots)
  folk.lastView.nonOverworld = true
  doAssert folk.settlementPlots().len == 0

block overlappingBuildingNamesCollidingHull:
  # #169: overlappingBuilding returns the colliding footprint so callers can name its bounds.
  let area = footprint((-37, 64, -348), 5, 3)
  let other = footprint((10, 64, 10), 4, 4)
  doAssert overlappingBuilding((-37, 66, -348), 3, 3, [area, other]).get() == area
  doAssert overlappingBuilding((10, 66, 10), 1, 1, [area, other]).get() == other
  doAssert overlappingBuilding((0, 66, 0), 1, 1, [area, other]).isNone
  doAssert overlapsBuilding((-37, 66, -348), 3, 3, [area, other])
  doAssert not overlapsBuilding((0, 66, 0), 1, 1, [area, other])

block excludeProtectedLandFromMapAndBuilderSuggestions:
  let area = footprint((-2, 62, -2), 5, 5)
  let bot: BlockPos = (0, 64, 0)
  let args = BlockMapArguments(radius: some(7), vertical: some(3))
  let flat = proc(pos: BlockPos): string =
    if pos.y == 63: "grass_block" else: "air"
  let raw = renderBlockMap(args, bot, 10, flat)
  doAssert raw.clear_plots[0].side == 11
  doAssert overlapsBuilding(raw.clear_plots[0].origin, 11, 11, [area])
  let guarded = renderBlockMap(args, bot, 10, flat, [area])
  doAssert guarded.clear_plots.len > 0
  for plot in guarded.clear_plots:
    doAssert plot.side < 11
    doAssert not overlapsBuilding(plot.origin, plot.side, plot.side, [area])

  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:fixture", buildAdditive: true,
    blueprint: Blueprint(width: 3, depth: 5, height: 1, cells: @[BlueprintCell(item: "oak_fence")]),
    origin: bot, completedPlots: @[area])
  for x in -15..15:
    for z in -15..15:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  task.pickFlatClearSite(view)
  doAssert not task.finished
  doAssert not overlapsBuilding(task.origin, task.blueprint.width, task.blueprint.depth, [area])

block rejectBeforeTravelAndAtFinalPreflight:
  let area = footprint((-37, 64, -348), 5, 3)
  let view = ActorView(x: -37.5, y: 66, z: -347.5)
  for phase in [bsCheckSiteReach, bsSurveySite]:
    for x in [-37, -32, -31]:
      var task = BotTask(kind: tkBuild, buildingKind: "ascii:carpenter", buildAdditive: true,
        origin: (x, 66, -348), buildPhase: phase, completedPlots: @[area], deadlineTick: 100,
        blueprint: Blueprint(width: 2, depth: 3, height: 1, cells: @[BlueprintCell(item: "oak_planks")]))
      var query: Option[BotQueryReq]
      var input: ActorInput
      if phase == bsCheckSiteReach:
        task.stepBuild(view, input, query, initTable[string, int32]())
        doAssert query.isSome == (x == -31)
        if query.isSome: doAssert query.get().kind == "path"
      else:
        task.handleBuildReply(view, "region", "error: chunk unavailable")
      doAssert ("completed build" in task.message) == (x != -31)
      if x != -31: doAssert task.finished and not task.ok

block widenAsciiSiteSearchRadius:
  # #132: ascii designs search up to 36 blocks; the default survey stays at 13.
  var wideCount = 0
  var foundFarOrigin = false
  for (x, z) in siteOrigins(0, 0, 1, 1, 36):
    inc wideCount
    if x == 30 and z == 30: foundFarOrigin = true
  doAssert wideCount == 72 * 72
  doAssert foundFarOrigin
  var defaultCount = 0
  var farInDefault = false
  for (x, z) in siteOrigins(0, 0, 1, 1):
    inc defaultCount
    if abs(x) > 13 or abs(z) > 13: farInDefault = true
  doAssert defaultCount == 26 * 26
  doAssert not farInDefault

block asciiOuterRingSiteExpansion:
  # #118/#132: an ascii design keeps surveying when no flat plot fits the inner
  # 13-block search, then picks the outer-ring plot at (20, 63, 20). The 5x5
  # footprint plus its north apron is the only clear flat plot in the survey.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: Blueprint(width: 5, depth: 5, height: 1, cells: @[BlueprintCell(item: "oak_planks")]),
    origin: (0, 64, 0), buildPhase: bsPickSite, siteTileIdx: 4)
  for x in 20..24:
    for z in 18..24:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  # The inner search (radius 13) cannot reach (20, 20); allowExpand keeps the build alive.
  task.pickFlatClearSite(view, searchRadius = 13, allowExpand = true)
  doAssert not task.finished
  doAssert task.buildPhase == bsPickSite
  doAssert task.siteTileIdx == 4
  # After the outer ring tiles are surveyed, the final 28-block search finds the plot.
  task.siteTileIdx = 16
  task.pickFlatClearSite(view, searchRadius = 28, allowExpand = false)
  doAssert not task.finished
  doAssert task.buildPhase == bsCheckSiteReach
  doAssert task.origin.x == 20 and task.origin.y == 64 and task.origin.z == 20

block rejectDirtPathGroundInAutoSite:
  # Preflight parity: a plot whose ground is dirt_path is rejected by
  # pickFlatClearSite, while an identical grass_block plot is accepted.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  for ground in ["dirt_path", "grass_block"]:
    var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
      blueprint: Blueprint(width: 1, depth: 1, height: 1, cells: @[BlueprintCell(item: "oak_planks")]),
      origin: (0, 64, 0), buildPhase: bsPickSite)
    for x in -3..3:
      for z in -3..3:
        task.siteBlocks[(x, 63, z)] = ground
    task.pickFlatClearSite(view)
    if ground == "dirt_path":
      doAssert task.finished and not task.ok
    else:
      doAssert not task.finished
      doAssert task.buildPhase == bsCheckSiteReach

proc alcoveBlueprint(): Blueprint =
  ## 3x3x4 roofed alcove: floor dy=0, roof dy=3, walls dy=1..2 on south/east/west,
  ## leaving only north (1, 1..2, 0) open so openAuthoredFaces == {0}.
  var cells: seq[BlueprintCell] = @[]
  for dx in 0..2:
    for dz in 0..2:
      cells.add BlueprintCell(dx: dx, dy: 0, dz: dz, item: "cobblestone")
      cells.add BlueprintCell(dx: dx, dy: 3, dz: dz, item: "oak_planks")
  for dy in 1..2:
    for dx in 0..2:
      cells.add BlueprintCell(dx: dx, dy: dy, dz: 2, item: "cobblestone")  # south wall
    for dz in 0..2:
      cells.add BlueprintCell(dx: 2, dy: dy, dz: dz, item: "cobblestone")  # east wall
      cells.add BlueprintCell(dx: 0, dy: dy, dz: dz, item: "cobblestone")  # west wall
  Blueprint(width: 3, depth: 3, height: 4, cells: cells)

block pickFlatClearSiteSkipsPlotWithNoDryAuthoredApproach:
  # #189: an additive ascii:* blueprint with an authored opening skips a closer
  # plot whose entrance steps off a drop and picks a valid plot with dry approach.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(),
    origin: (0, 64, 0), buildPhase: bsPickSite, buildAdditive: true)
  # Closer plot (0,64,0) has a 1-block lower step at the authored entrance.
  for x in -3..3:
    for z in -3..3:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  task.siteBlocks[(1, 62, -1)] = "grass_block"  # lower step at entrance
  task.siteBlocks[(1, 63, -1)] = "air"  # air above the step
  # Farther plot (4,64,0) has dry grass approach.
  for x in 2..6:
    for z in -3..3:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  let survey = task.siteBlocks
  task.pickFlatClearSite(view)
  doAssert not task.finished
  doAssert task.buildPhase == bsCheckSiteReach
  doAssert openAuthoredApproach(survey, task.blueprint, task.origin, task.buildFacing, task.openAuthoredFaces()).isSome

block openAuthoredApproachAcceptsGroundCover:
  # #189: harmless walkable ground cover never rejects a dry authored entrance.
  let bp = alcoveBlueprint()
  var blocks = initTable[BlockPos, string]()
  for x in -3..3:
    for z in -3..3:
      blocks[(x, 63, z)] = "grass_block"
  # Add ground cover on north approach cells.
  blocks[(1, 64, -1)] = "short_grass"
  blocks[(1, 64, -2)] = "poppy"
  let faces = openAuthoredFaces(bp, true)
  doAssert faces == {0}
  let approach = openAuthoredApproach(blocks, bp, (0, 64, 0), 0, faces)
  doAssert approach.isSome

block rejectTorchInsideAdditiveFootprintAllowInMargin:
  # #193: an additive footprint rejects a torch inside it, but a margin torch is fine.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite,
    buildAdditive: true)
  for x in -7..7:
    for z in -7..7:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  task.siteBlocks[(0, 64, 0)] = "torch"
  task.pickFlatClearSite(view)
  doAssert not task.finished
  let ox = task.origin.x
  let oz = task.origin.z
  doAssert not ((0 in ox ..< ox + 3) and (0 in oz ..< oz + 3))
  # A torch one block outside a 3x3 plot still allows picking (0, 64, 0).
  var marginTask = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite,
    buildAdditive: true)
  for x in -1..3:
    for z in -1..3:
      marginTask.siteBlocks[(x, 63, z)] = "grass_block"
  marginTask.siteBlocks[(-1, 64, 1)] = "torch"
  marginTask.pickFlatClearSite(view)
  doAssert not marginTask.finished
  let mx = marginTask.origin.x
  let mz = marginTask.origin.z
  doAssert not ((-1 in mx ..< mx + 3) and (1 in mz ..< mz + 3))

block bsCheckSiteReachFallsBackToBackupCandidate:
  # #193: an unreachable auto-picked plot falls back to spatially distinct backups.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite)
  for x in -12..12:
    for z in -12..12:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  task.pickFlatClearSite(view)
  doAssert not task.finished
  doAssert task.candidates.len >= 1
  let firstOrigin = task.origin
  task.handleBuildReply(view, "path", """{"ok":true,"reached":false,"nodes":[]}""")
  doAssert not task.finished
  doAssert task.buildPhase == bsCheckSiteReach
  doAssert task.origin != firstOrigin
  var steps = 0
  while not task.finished and steps < 10:
    inc steps
    task.handleBuildReply(view, "path", """{"ok":true,"reached":false,"nodes":[]}""")
  doAssert task.finished and not task.ok
  doAssert "Couldn't reach build site" in task.message

block additiveSiteAvoidsLeavesInsideFootprint:
  # #194: an additive auto-site must avoid oak_leaves directly inside the footprint.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite,
    buildAdditive: true)
  for x in -7..7:
    for z in -7..7:
      task.siteBlocks[(x, 63, z)] = "grass_block"
  task.siteBlocks[(0, 64, 0)] = "oak_leaves"
  task.pickFlatClearSite(view)
  doAssert not task.finished
  let ox = task.origin.x
  let oz = task.origin.z
  doAssert not ((0 in ox ..< ox + 3) and (0 in oz ..< oz + 3))

block openAuthoredApproachAcceptsSlabRoadAndSideOffset:
  # #198: settlement slab roads are walkable approach ground, and a blocked center
  # approach falls back to the ±1 column along the facade.
  let bp = alcoveBlueprint()
  var blocks = initTable[BlockPos, string]()
  # Case A: cobblestone_slab road at the center approach cells.
  blocks[(1, 63, -1)] = "cobblestone_slab"
  blocks[(1, 63, -2)] = "cobblestone_slab"
  doAssert openAuthoredApproach(blocks, bp, (0, 64, 0), 0, {0}).isSome
  # Case B: center approach blocked by water; the side=-1 column is open.
  blocks[(1, 63, -1)] = "water"
  blocks[(0, 63, -1)] = "cobblestone_slab"
  blocks[(0, 63, -2)] = "cobblestone_slab"
  let app = openAuthoredApproach(blocks, bp, (0, 64, 0), 0, {0})
  doAssert app.isSome and app.get().feet.x == 0

block tryNextBuildSiteExpandsInnerRingBackups:
  # #201: exhausted inner-ring backups on an ascii/additive build resume plot
  # search at the same survey tile instead of failing the build.
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo", buildAdditive: true,
    blueprint: Blueprint(width: 1, depth: 1, height: 1, cells: @[BlueprintCell(item: "oak_planks")]),
    origin: (0, 64, 0), buildPhase: bsCheckSiteReach, siteTileIdx: 4)
  task.candidates = @[(1, 64, 0), (2, 64, 0)]
  task.candidateIdx = 2
  doAssert tryNextBuildSite(task)
  doAssert task.buildPhase == bsPickSite and task.siteTileIdx == 4
  doAssert task.candidates.len == 0 and task.candidateIdx == 0
  task.siteTileIdx = 16
  doAssert not tryNextBuildSite(task)

block originalPlotsCappedAt96:
  # #205: basePlan.originalPlots stays bounded at 96 entries for ascii designs.
  var plots = newJArray()
  for i in 0 ..< 100:
    plots.add %*{"kind": "ascii:old_shed", "x": i, "y": 64, "z": 0, "w": 3, "d": 3}
  let folk = Folk(memory: %*{"basePlan": {"originalPlots": plots}})
  folk.saveBuildingFootprint("ascii:new_shed", (500, 64, 0), 3, 3)
  let capped = folk.memory{"basePlan", "originalPlots"}
  doAssert capped.len == 96
  doAssert capped.elems[^1]{"kind"}.getStr == "ascii:new_shed"

block buildOriginSignHintSuggestsFlippedCoords:
  # #206: a sign-flipped Z build site within reach gets a "Did you mean" hint.
  let hint = buildOriginSignHint(-32, -301, -36, 63, 302)
  doAssert "Did you mean (-36,63,-302)?" in hint, hint
  doAssert buildOriginSignHint(0, 0, 50, 64, 50) == ""
  # #207: a target barely past maxReach never suggests a bogus sign flip.
  doAssert buildOriginSignHint(1, 10, -4, 63, -16) == ""
  # #280: a near-origin bot (|bz| < 20) must not get a false-positive sign-flip hint.
  doAssert buildOriginSignHint(-20, 16, 5, 63, -34) == ""

block crossFacingBackupRotatesBlueprint:
  # #243: a backup plot whose only valid facing differs from the winner's is
  # recorded with its own facing and rotated into place on fallback.
  let view = ActorView(x: 1.5, y: 64, z: 6.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite)
  for x in 0..2:
    for z in -1..2:
      task.siteBlocks[(x, 63, z)] = "grass_block"
    task.siteBlocks[(x, 63, -2)] = "dirt_path"
  for x in 8..10:
    for z in 0..3:
      task.siteBlocks[(x, 63, z)] = "grass_block"
    task.siteBlocks[(x, 63, 4)] = "dirt_path"
  task.pickFlatClearSite(view)
  doAssert not task.finished
  doAssert task.origin == (0, 64, 0)
  doAssert task.buildFacing == 0
  doAssert task.candidates == @[(8, 64, 0)]
  doAssert task.candidateFacings == @[2]
  doAssert tryNextBuildSite(task)
  doAssert task.origin == (8, 64, 0)
  doAssert task.buildFacing == 2

block relaxedTierBackupBehindTierZeroWinner:
  # #243: soft foliage in the tier-0 margin rejects the farther island, but the
  # relaxed tier still accepts it as a backup.
  let view = ActorView(x: 1.5, y: 64, z: 6.5, onGround: true)
  var task = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite,
    buildAdditive: true)
  for x in 0..2:
    for z in -1..2:
      task.siteBlocks[(x, 63, z)] = "grass_block"
    task.siteBlocks[(x, 63, -2)] = "dirt_path"
  for x in 8..10:
    for z in -1..2:
      task.siteBlocks[(x, 63, z)] = "grass_block"
    task.siteBlocks[(x, 63, -2)] = "dirt_path"
  task.siteBlocks[(6, 64, 1)] = "oak_leaves"
  task.pickFlatClearSite(view)
  doAssert not task.finished
  doAssert task.origin == (0, 64, 0)
  doAssert (8, 64, 0) in task.candidates

block pickFlatClearSiteReportsTopBlockers:
  # #272: auto-plot failure reports the dominant final-tier rejection causes.
  let view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)

  var slopeTask = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite,
    buildAdditive: true)
  for x in -6..6:
    for z in -6..6:
      let gy = if (x + z) mod 2 == 0: 63 else: 65
      slopeTask.siteBlocks[(x, gy, z)] = "grass_block"
  slopeTask.pickFlatClearSite(view, searchRadius = 4)
  doAssert slopeTask.finished and not slopeTask.ok, slopeTask.message
  doAssert "Top blockers:" in slopeTask.message and "uneven terrain/slope" in slopeTask.message,
    slopeTask.message

  var overlapTask = BotTask(kind: tkBuild, buildingKind: "ascii:demo",
    blueprint: alcoveBlueprint(), origin: (0, 64, 0), buildPhase: bsPickSite,
    buildAdditive: true,
    completedPlots: @[BaseHull(minX: -10, minZ: -10, maxX: 10, maxZ: 10)])
  for x in -6..6:
    for z in -6..6:
      overlapTask.siteBlocks[(x, 63, z)] = "grass_block"
  overlapTask.pickFlatClearSite(view, searchRadius = 4)
  doAssert overlapTask.finished and not overlapTask.ok, overlapTask.message
  doAssert "Top blockers:" in overlapTask.message and "completed build clearance" in overlapTask.message,
    overlapTask.message
