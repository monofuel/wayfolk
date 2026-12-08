## Plan two-wide roads using observed, supported columns and existing road surfaces.

import
  std/[math, options, sets, strutils, tables],
  ../[navigation, terrain_skills],
  ./[building, road_lighting, road_materials, road_records, road_traversal]

type
  RoadTile* = object
    x*, y*, z*: int
    `block`*, actual*: string
    double*, sharedBottom*, preferred*: bool

  WideRoadSurfaceBand* = object
    low*, high*, sourceFloor*: int
    material*: string
    raised*, dirtPath*: bool

  ObservedRoadSurface* = object
    existing*: string
    double*, sharedBottom*, confirmedFull*: bool

  WideningRoadPost* = object
    cell*: TerrainCell
    fence*: string

  WideRoadObstruction* = object
    x*, y*, z*: int
    expected*: string

  WideningObservations* = object
    existing*: Table[string, string]
    sharedBottom*, sharedDouble*, confirmedFull*: Table[string, bool]
    clear*: seq[WideRoadObstruction]

  WideRoadSurvey* = object
    low*, high*: RouteCell
    surfaces*: Table[tuple[x, z: int], RoadTile]

  WideRoadPlan* = object
    route*, shoulder*: seq[RoadTile]
    dx*, dz*, cost*: int
    target*: Option[RoadSurveyPoint]

  WideRoadChoice* = object
    plan*: Option[WideRoadPlan]
    blocked*: string

  RoadSurveyPoint* = object
    x*, y*, z*: int

  WideRoadSlabRead* = object
    x*, y*, z*: int
    sharedFull*: bool

  WideRoadSurveyPlan* = object
    targets*: seq[RoadSurveyPoint]
    x0*, x1*, z0*, z1*, lowFloor*, highFloor*: int
    middle*: RoadSurveyPoint
    problem*: string

  WideRoadAttempt* = object
    target*: RoadSurveyPoint
    dx*, dz*: int
    reroute*: bool

  WideRoadUpdate* = object
    route*, shoulder*, retained*, state*: string
    target*: RoadSurveyPoint
    offset*: RoadColumnOffset
    widthPlan*, progress*: int

  RoadColumnOffset* = object
    x*, z*: int

const
  SurveyMargin = 3
  MaxSurveySpan = 31
  WideRoadSlabReadRange = 23.0
  RoadAlignments = [(-1, 1), (-1, -1), (1, 1), (1, -1)]

proc surveyPoint(point: RouteCell): RoadSurveyPoint =
  RoadSurveyPoint(x: point.x, y: point.y, z: point.z)

proc wideRoadSurveyPlan*(source, target: RouteCell; original: openArray[RouteCell];
    farm: Option[Footprint]; farmFloor: int): WideRoadSurveyPlan =
  ## Describe the same observed work area and potential exits before walking.
  if original.len == 0:
    result.problem = "cannot widen an empty road"
    return
  result.lowFloor = min(source.y, target.y) - 2
  result.highFloor = max(source.y, target.y)
  result.middle = original[(original.len - 1) div 2].surveyPoint()
  var targets = @[target]
  if farm.isSome:
    let site = farm.get()
    let x = floorDiv(site.x0 + site.x1, 2)
    let z = floorDiv(site.z0 + site.z1, 2)
    targets.add [(x, farmFloor + 1, site.z1 + 1), (x, farmFloor + 1, site.z0 - 1),
      (site.x1 + 1, farmFloor + 1, z)]
  var
    lowX = source.x
    highX = source.x
    lowZ = source.z
    highZ = source.z
  for points in [@original, targets]:
    for point in points:
      lowX = min(lowX, point.x)
      highX = max(highX, point.x)
      lowZ = min(lowZ, point.z)
      highZ = max(highZ, point.z)
  for point in targets: result.targets.add point.surveyPoint()
  (result.x0, result.x1, result.z0, result.z1) =
    (lowX - SurveyMargin, highX + SurveyMargin, lowZ - SurveyMargin, highZ + SurveyMargin)
  if result.x1 - result.x0 > MaxSurveySpan or result.z1 - result.z0 > MaxSurveySpan:
    result.problem = "wider road exceeds the local survey range"

proc wideRoadNeedsMidpoint*(bounds: HorizontalBounds; actorX, actorZ: float): bool =
  ## Reposition when the detailed survey would extend past the current stance's local read range.
  let
    dx = max(abs(bounds.x0 - actorX), abs(bounds.x1 - actorX))
    dz = max(abs(bounds.z0 - actorZ), abs(bounds.z1 - actorZ))
  dx * dx + dz * dz > WideRoadSlabReadRange * WideRoadSlabReadRange

proc wideRoadAttempts*(targets: openArray[RouteCell], reroute: bool): seq[WideRoadAttempt] =
  ## Keep alignment precedence so equally good plans preserve their prior selection.
  for target in targets:
    for (dx, dz) in RoadAlignments:
      result.add WideRoadAttempt(target: target.surveyPoint(), dx: dx, dz: dz, reroute: reroute)

proc nextWideRoadAttempt*(completed: int; originalTarget: RouteCell;
    fallbackTargets: openArray[RouteCell]; hasPlan: bool): Option[WideRoadAttempt] =
  ## Try each original alignment first. If none fits, try each fallback in survey order.
  if completed < 0: return
  let
    reroute = completed >= RoadAlignments.len
    fallbackIndex = completed div RoadAlignments.len - 1
  if reroute and (fallbackIndex >= fallbackTargets.len or (completed == RoadAlignments.len and hasPlan)):
    return
  let
    target = if reroute: fallbackTargets[fallbackIndex] else: originalTarget
    (dx, dz) = RoadAlignments[completed mod RoadAlignments.len]
  some(WideRoadAttempt(target: target.surveyPoint(), dx: dx, dz: dz, reroute: reroute))

proc wideningObservations*(lanes: openArray[RoadSourceLanes]; current: string;
    posts: openArray[WideningRoadPost]; raised: openArray[SavedRoadTile];
    blockAt: proc(cell: TerrainCell): string): WideningObservations =
  ## Record only matching stored surfaces and mask only observed, owned obstacles in the planning snapshot.
  for lane in lanes:
    for tile in lane.tiles:
      if blockAt((tile.x, tile.y, tile.z)) != tile.`block`: continue
      let key = tile.positionKey()
      result.existing[key] = tile.`block`
      if lane.id != current:
        if tile.double.get(false): result.sharedDouble[key] = true
        else: result.sharedBottom[key] = true
  for post in posts:
    let
      (x, y, z) = post.cell
      fence = blockAt(post.cell)
      lamp = blockAt((x, y + 1, z))
    if roadPostLit(post.fence, fence, lamp):
      result.clear.add [WideRoadObstruction(x: x, y: y, z: z, expected: fence),
        WideRoadObstruction(x: x, y: y + 1, z: z, expected: lamp)]
  for tile in raised:
    if not tile.`block`.endsWith("_slab"): continue
    let planks = roadRaisedMaterial(tile.`block`)
    if blockAt((tile.x, tile.y + 1, tile.z)) == planks:
      result.clear.add WideRoadObstruction(x: tile.x, y: tile.y + 1, z: tile.z, expected: planks)

proc wideRoadSurface*(column: RoadColumn; band: WideRoadSurfaceBand;
    blockAt: proc(cell: TerrainCell): string;
    knownAt: proc(cell: TerrainCell): ObservedRoadSurface): Option[RoadTile] =
  ## Select the highest dry, supported surface in the surveyed band and retain shared slab details.
  let (x, z) = column
  for y in countdown(band.high, band.low):
    let
      cell: TerrainCell = (x, y, z)
      ground = blockAt(cell)
      known = knownAt(cell)
      preferred = known.existing != ""
    if band.raised and y > band.sourceFloor and not preferred: continue
    if not (ground.naturalFloor or ground == "dirt_path" or preferred): continue
    if not blockAt((x, y + 1, z)).roadClearance or not blockAt((x, y + 2, z)).roadClearance: continue
    let keptFull = preferred and ground == known.existing and known.double and known.confirmedFull and
      roadDrySides(cell, blockAt)
    if not keptFull and not roadRecessibleGround(cell, blockAt): continue
    let material =
      if preferred: known.existing
      elif not band.dirtPath: band.material
      elif ground.pathSoil: "dirt_path"
      else: ground
    if material != "":
      return some(RoadTile(x: x, y: y, z: z, `block`: material, actual: ground,
        preferred: preferred, sharedBottom: known.sharedBottom, double: known.double))

proc wideRoadSlabReads*(x, floor, firstZ, lastZ: int; material: string;
    blockAt: proc(cell: TerrainCell): string): seq[WideRoadSlabRead] =
  ## Keep detailed slab queries on the matching source-floor blocks in this surveyed row.
  if not material.endsWith("_slab"): return
  for z in firstZ..lastZ:
    let cell: TerrainCell = (x, floor, z)
    if blockAt(cell) == material: result.add WideRoadSlabRead(x: x, y: floor, z: z)

proc wideRoadFullStepReads*(x, low, high, firstZ, lastZ: int;
    blockAt: proc(cell: TerrainCell): string; sharedAt: proc(cell: TerrainCell): bool): seq[WideRoadSlabRead] =
  ## Recheck a retained lower full step when the surface must bear the walk itself.
  for z in firstZ..lastZ:
    for y in low..high:
      let cell: TerrainCell = (x, y, z)
      if sharedAt(cell) and not roadRecessibleGround(cell, blockAt) and roadDrySides(cell, blockAt):
        result.add WideRoadSlabRead(x: x, y: y, z: z, sharedFull: true)

proc observedWideRoadSlab*(material, actual, shape: string; dry: bool): Option[string] =
  ## Prefer only a freshly confirmed dry bottom slab of the intended original material.
  if dry and roadHalfStepState(material, actual, shape, false) == halfStepBottom:
    some(material)
  else:
    none(string)

proc observedWideRoadFullStep*(material, actual, shape: string; dry: bool): bool =
  ## The existing full block must still be the same dry slab before reusing it.
  dry and material.endsWith("_slab") and roadHalfStepState(material, actual, shape, false) == halfStepDouble

proc retainRoadSurfaces*(retained, original: openArray[SavedRoadTile];
    centre, observed: HashSet[string]): seq[SavedRoadTile] =
  ## Keep physical tiles of the original route even when they fall off its new center.
  result = @retained
  for tile in original:
    let key = tile.positionKey()
    if key in observed and key notin centre: result.add tile

proc selectedWideRoad*(choice: WideRoadChoice, attempt: WideRoadAttempt,
    previousCost: Option[int]): Option[WideRoadPlan] =
  ## Prefer an earlier equal-cost alignment and bind a winning plan to this exact attempted destination.
  if choice.plan.isNone: return
  var candidate = choice.plan.get()
  if previousCost.isSome and candidate.cost >= previousCost.get(): return
  candidate.target = some(attempt.target)
  some(candidate)

proc originalWideRoadBlocker*(choice: WideRoadChoice; attempt: WideRoadAttempt): string =
  ## Describe an obstructed original alignment, retaining the exact observed column when known.
  if choice.plan.isSome or attempt.reroute: return
  let blocked = if choice.blocked == "": "nil" else: choice.blocked
  $attempt.dx & "," & $attempt.dz & " at " & blocked

proc wideRoadUpdate*(route, shoulder, retained, original: openArray[SavedRoadTile];
    observed: HashSet[string]; target: RoadSurveyPoint; dx, dz: int): WideRoadUpdate =
  ## Keep observed original surfaces outside the new centre and write the selected two lanes together.
  var centre: HashSet[string]
  for tile in route: centre.incl tile.positionKey()
  let kept = retainRoadSurfaces(retained, original, centre, observed)
  WideRoadUpdate(route: writeRoadTiles(route), shoulder: writeRoadTiles(shoulder),
    retained: writeRoadTiles(kept), target: target, offset: RoadColumnOffset(x: dx, z: dz),
    widthPlan: 2, state: "widening")

proc position(tile: RoadTile): RouteCell =
  ## Address one physical road surface at its exact elevation.
  (tile.x, tile.y, tile.z)

proc square(survey: WideRoadSurvey, x, z, dx, dz: int, blocked: var string): seq[RoadTile] =
  ## Reject a missing column or a step that would require changing another road.
  for (ox, oz) in [(0, 0), (dx, 0), (0, dz), (dx, dz)]:
    let key = (x + ox, z + oz)
    if key notin survey.surfaces:
      blocked = $key[0] & "," & $key[1]
      return @[]
    result.add survey.surfaces[key]
  for lower in result:
    if lower.`block`.endsWith("_slab") and not lower.double and lower.sharedBottom:
      for upper in result:
        if upper.y == lower.y + 1 and abs(upper.x - lower.x) + abs(upper.z - lower.z) == 1:
          return @[]

proc consider(survey: WideRoadSurvey, centers: openArray[RouteCell], dx, dz: int): WideRoadChoice =
  ## Count exact edits and return each distinct center and shoulder tile in travel order.
  var
    plan = WideRoadPlan(dx: dx, dz: dz, cost: centers.len)
    tiles: seq[RoadTile]
    visited, onCenter: HashSet[RouteCell]
  for center in centers:
    let quad = survey.square(center.x, center.z, dx, dz, result.blocked)
    if quad.len == 0: return
    plan.route.add quad[0]
    onCenter.incl quad[0].position
    for tile in quad:
      if tile.position in visited: continue
      visited.incl tile.position
      tiles.add tile
      if tile.actual != tile.`block`: plan.cost += 2
  for tile in tiles:
    if tile.position notin onCenter: plan.shoulder.add tile
  result.plan = some(plan)

proc wideRoadChoice*(survey: WideRoadSurvey, source, target: RouteCell,
    original: openArray[RouteCell], dx, dz: int, reroute: bool): WideRoadChoice =
  ## Try one alignment or detour using the established survey size and route step limits.
  if not reroute: return survey.consider(original, dx, dz)
  let height = survey.high.y - survey.low.y + 1
  if height notin 1..16: return
  var
    terrain = Terrain(low: survey.low, high: survey.high)
    blocked: string
  for x in survey.low.x..survey.high.x:
    for z in survey.low.z..survey.high.z:
      let key = (x, z)
      if key in survey.surfaces and (key in [(source.x, source.z), (target.x, target.z)] or
          survey.square(x, z, dx, dz, blocked).len > 0):
        let ground = survey.surfaces[key]
        terrain.blocks[ground.position] = ground.`block`
        if ground.preferred: terrain.preferred[ground.position] = true
      else:
        for y in survey.low.y + 1..survey.high.y: terrain.blocks[(x, y, z)] = "bedrock"
  let path = planRoute(terrain, source, target.x.float + 0.5, target.z.float + 0.5, 0.2, 0)
  if path.steps.len notin 1..128: return
  var centers: seq[RouteCell]
  for step in path.steps:
    if (step.cell.x, step.cell.z) != (target.x, target.z): centers.add step.cell
  survey.consider(centers, dx, dz)
