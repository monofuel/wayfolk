## Rank level footprints using only the terrain received by the actor.

import
  std/[algorithm, math, options, tables],
  ../[pasture_skills, terrain_skills],
  ../observations/queries,
  ./[building, portals, survey]

type
  LevelSiteKind* = enum
    buildingSite, pastureSite, portalSite

  LevelSiteShape* = object
    footprint*: Footprint
    origin*: Option[Feet]
    range*: float

  LevelSiteRegion* = object
    x0*, x1*, y0*, y1*, z0*, z1*: int

  LevelSiteBlock* = object
    x*, y*, z*: int
    name*: string

  LevelSiteCandidate* = object
    x*, y*, z*, d*: int
    protection*: Footprint

  LevelSiteProgress* = object
    page*, window*, paths*, reached*: int
    pendingPath*: bool

  LevelSitePath* = object
    x*, z*, tolerance*: float
    y*: int

  ReachedLevelSite* = object
    x*, y*, z*, d*: int

  BuildingLot* = object
    x*, z*: int
    dx*, dz*, y*: Option[int]

  BuildingSiteSearch* = object
    center*: BlockPosition
    wood*: string
    requested*, surveyTerrain*: bool
    lots*: seq[BuildingLot]

  BuildingSiteCursor* = object
    lot*, height*: int

  BuildingSiteRefusal* = object
    phase*, building*: string
    x*, z*: int

  BuildingSiteAttempt* = object
    plan*: BuildingPlan
    refusal*: BuildingSiteRefusal

const
  LevelSiteRadius = 14
  LevelSiteDrop = 4
  LevelSiteRise = 4
  LevelSiteHeadroom = 5
  LevelSitePage = 16
  LevelSitePathChecks* = 8
  LevelSiteResultLimit* = 4

proc nextLevelSitePage*(progress: var LevelSiteProgress, count: int): Option[int] =
  ## Advance even when a page could not be loaded; its absence supplies no blocks.
  if progress.page < count:
    inc progress.page
    result = some(progress.page)

proc nextLevelSiteWindow*(progress: var LevelSiteProgress; windows, limit: int): Option[int] =
  ## Keep the ranked order and let each protected or attempted window use one tick slice.
  if not progress.pendingPath and progress.window < windows and progress.reached < limit and
      progress.paths < LevelSitePathChecks:
    inc progress.window
    result = some(progress.window)

proc levelSitePath*(progress: var LevelSiteProgress; site: LevelSiteCandidate;
    protected: bool): Option[LevelSitePath] =
  ## A protected footprint spends no path budget. Other probes use the real standing height.
  if protected or progress.pendingPath or progress.paths >= LevelSitePathChecks: return
  inc progress.paths
  progress.pendingPath = true
  some(LevelSitePath(x: site.x.float + 0.5, z: site.z.float + 0.5, y: site.y + 1, tolerance: 1.5))

proc recordLevelSitePath*(progress: var LevelSiteProgress; site: LevelSiteCandidate;
    reached: bool): Option[ReachedLevelSite] =
  ## A missing or failed probe spends its path check without admitting a site.
  if not progress.pendingPath: return
  progress.pendingPath = false
  if reached:
    inc progress.reached
    result = some(ReachedLevelSite(x: site.x, y: site.y, z: site.z, d: site.d))

proc levelSiteSurveySummary*(center: TerrainCell; windows: int; progress: LevelSiteProgress): string =
  let (x, y, z) = center
  "building site survey near " & $x & "," & $y & "," & $z & ": " & $windows & " level windows, " &
    $progress.paths & " path checks, " & $progress.reached & " reachable"

const
  HomesteadBuildingSpokes = [(-1, 0), (0, -1), (1, 0), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)]
  HomesteadBuildingRadii = [10, 14, 18]
  HomesteadLocalSurveyRange = 20

proc buildingSiteSearch*(home: BuildingPlan, anchor: Option[TerrainCell], strict: bool,
    wood: string): BuildingSiteSearch =
  ## Retain the exact or flexible player anchor, or the existing local upkeep search.
  let (x, y, z) = anchor.get((floorDiv(home.x0 + home.x1, 2), home.floorY, floorDiv(home.z0 + home.z1, 2)))
  result = BuildingSiteSearch(center: BlockPosition(x: x, y: y, z: z), wood: wood,
    requested: anchor.isSome, surveyTerrain: anchor.isSome and not strict)
  if result.surveyTerrain: return
  if result.requested:
    result.lots.add BuildingLot(x: x, z: z, dx: some(-1), dz: some(0))
  else:
    for radius in HomesteadBuildingRadii:
      for (dx, dz) in HomesteadBuildingSpokes:
        result.lots.add BuildingLot(x: x + radius * dx, z: z + radius * dz, dx: some(dx), dz: some(dz))

proc buildingLotReachable(search: BuildingSiteSearch, lot: BuildingLot, actor: Option[Feet]): bool =
  ## Let the requested lot proceed to the real loaded-region and reach checks.
  if search.requested: return true
  if actor.isNone: return false
  let
    dx = lot.x.float - actor.get().x
    dz = lot.z.float - actor.get().z
  dx * dx + dz * dz <= (HomesteadLocalSurveyRange * HomesteadLocalSurveyRange).float

proc buildingLotPlans(search: BuildingSiteSearch, lot: BuildingLot, material: Option[string]): seq[BuildingPlan] =
  ## Keep the original heights, direction and requested material for one admitted lot.
  let
    dz = lot.dz.get(lot.z - search.center.z)
    offsetX = lot.dx.get(lot.x - search.center.x)
    dx = if abs(dz) > abs(offsetX): 0 else: offsetX
    door = if dx < 0: "east" elif dx > 0: "west" elif dz < 0: "south" elif dz > 0: "north" else: "east"
    area = Footprint(x0: lot.x - 2, z0: lot.z - 2, x1: lot.x + 2, z1: lot.z + 2)
    y = search.center.y
    floors = if lot.y.isSome: @[lot.y.get()] else: @[y, y - 1, y + 1]
  for height in floors:
    var plan = housePlan(area, height, search.wood, door)
    plan.material = material
    result.add plan

proc buildingLotPlans*(search: BuildingSiteSearch, lot: BuildingLot, material: Option[string],
    actor: Option[Feet]): seq[BuildingPlan] =
  if search.buildingLotReachable(lot, actor): search.buildingLotPlans(lot, material) else: @[]

proc nextBuildingSiteAttempt*(search: BuildingSiteSearch, lots: openArray[BuildingLot],
    cursor: var BuildingSiteCursor; id: string; material: Option[string]; actor: Option[Feet]): Option[BuildingSiteAttempt] =
  ## Admit a lot once, then try its heights in order across the actor's survey yields.
  while cursor.lot < lots.len:
    let lot = lots[cursor.lot]
    if cursor.height > 0 or search.buildingLotReachable(lot, actor):
      let plans = search.buildingLotPlans(lot, material)
      let attempt = BuildingSiteAttempt(plan: plans[cursor.height],
        refusal: BuildingSiteRefusal(phase: "surveying building sites", building: id, x: lot.x, z: lot.z))
      inc cursor.height
      if cursor.height == plans.len:
        inc cursor.lot
        cursor.height = 0
      return some(attempt)
    inc cursor.lot

proc buildingSiteFailure*(search: BuildingSiteSearch, lastProblem: Option[string]): string =
  ## Preserve the actual last refusal and the terrain survey's empty-result reason.
  let fallback = if search.surveyTerrain: "no reachable, unprotected level ground was observed nearby"
    else: "the nearby survey found no candidate"
  "no clear, level building site found: " & lastProblem.get(fallback)

proc levelSiteRegions*(center: TerrainCell, shape: Option[LevelSiteShape]): seq[LevelSiteRegion] =
  ## Include each candidate's full footprint in the existing bounded terrain survey.
  let
    offset = shape.get(LevelSiteShape(footprint: Footprint(x0: -3, x1: 3, z0: -3, z1: 3))).footprint
    radius = LevelSiteRadius + max(max(abs(offset.x0), abs(offset.x1)), max(abs(offset.z0), abs(offset.z1)))
  for x in countup(center.x - radius, center.x + radius, LevelSitePage):
    for z in countup(center.z - radius, center.z + radius, LevelSitePage):
      result.add LevelSiteRegion(x0: x, x1: min(x + LevelSitePage - 1, center.x + radius),
        y0: center.y - LevelSiteDrop, y1: center.y + LevelSiteRise + LevelSiteHeadroom,
        z0: z, z1: min(z + LevelSitePage - 1, center.z + radius))

proc openCover(kind: LevelSiteKind, name: string): bool =
  case kind
  of buildingSite: name.replaceableSite
  of pastureSite: name.pastureAir
  of portalSite: name.portalCover

proc supportedGround(kind: LevelSiteKind, name: string): bool =
  case kind
  of buildingSite: name.naturalFloor
  of pastureSite: name.pastureGround
  of portalSite: name.portalGround

proc levelSiteCandidates*(kind: LevelSiteKind, center: TerrainCell, shape: Option[LevelSiteShape],
    observed: openArray[LevelSiteBlock]): seq[LevelSiteCandidate] =
  ## Unknown columns and windows spanning different levels provide no evidence of a site.
  let
    limit = shape.get(LevelSiteShape(footprint: Footprint(x0: -3, x1: 3, z0: -3, z1: 3)))
    footprint = limit.footprint
    protectedArea = if shape.isSome: footprint else: Footprint(x0: -2, x1: 2, z0: -2, z1: 2)
  var top: Table[tuple[x, z: int], LevelSiteBlock]
  for cell in observed:
    let column = (cell.x, cell.z)
    if not kind.openCover(cell.name) and (column notin top or cell.y > top[column].y):
      top[column] = cell
  var floors: Table[tuple[x, z: int], int]
  for column, cell in top:
    if cell.y <= center.y + LevelSiteRise and kind.supportedGround(cell.name):
      floors[column] = cell.y
  proc level(x, z: int): Option[int] =
    if (x, z) notin floors: return
    if limit.origin.isSome:
      let
        origin = limit.origin.get()
        dx = x.float + 0.5 - origin.x
        dz = z.float + 0.5 - origin.z
      if dx * dx + dz * dz > limit.range * limit.range: return
    let height = floors[(x, z)]
    for dx in footprint.x0..footprint.x1:
      for dz in footprint.z0..footprint.z1:
        let cell = (x + dx, z + dz)
        if cell notin floors or floors[cell] != height: return
    some(height)
  for x in center.x - LevelSiteRadius..center.x + LevelSiteRadius:
    for z in center.z - LevelSiteRadius..center.z + LevelSiteRadius:
      let height = level(x, z)
      if height.isNone: continue
      let (dx, dz) = (x - center.x, z - center.z)
      result.add LevelSiteCandidate(x: x, y: height.get(), z: z, d: dx * dx + dz * dz,
        protection: Footprint(x0: x + protectedArea.x0, x1: x + protectedArea.x1,
          z0: z + protectedArea.z0, z1: z + protectedArea.z1))
  result.sort(proc(a, b: LevelSiteCandidate): int = cmp(a.d, b.d))
