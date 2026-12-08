## Verify both lanes using retained road cells and newly observed surfaces.

import
  std/[algorithm, math, options, sets, strformat, strutils, tables],
  ../terrain_skills,
  ../navigation/[recorded_routes, walking_motion],
  ../observations/queries,
  ./[road_materials, road_records]

type
  RoadWalkCell* = object
    x*, z*: int
    surface*: Option[SavedRoadTile]

  RoadWalkTarget* = object
    x*, y*, z*, radius*: float64

  RoadWalkFooting* = object
    body*, level*, support*: int

  RoadTileCheckpoint* = object
    phase*, road*: string
    tile*: int

  RoadWalkProgress* = object
    visited*, count*: int
    destinationReached*: bool

  RoadStepPlan* = object
    steps*: seq[string]
    replan*: bool

  RoadStepCommit* = enum
    roadStepsUnchanged, roadStepsPlanned, roadStepsNeedReplan

  RoadPlanAdmission* = enum
    roadPlanMissingEndpoints, roadPlanReuse, roadPlanSurvey, roadPlanConnect

  RoadPreparation* = enum
    roadPrepStart, roadPrepFloor, roadPrepRecord, roadPrepWiden, roadPrepLights,
    roadPrepGrade, roadPrepReplan, roadPrepWidenRepair, roadPrepGradeRepair,
    roadPrepEndpoint, roadPrepSteps, roadPrepReady

  RoadPreparedSteps* = object
    save*: bool
    reason*: Option[string]

  RoadRequestPlan* = object
    destination*, label*, surface*, material*: string
    source*, target*: TerrainCell
    sourceRoad*, previousRoute*, previousShoulder*, previousRetained*: Option[string]

  SavedRoadPlan* = object
    id*, destination*, label*, surface*, route*, `block`*, state*: string
    source*, target*: BlockPosition
    recessed*: bool
    progress*, networkRouting*: int
    sourceRoad*, previousRoute*, previousShoulder*, previousRetained*: Option[string]

  RoadSourceLink* = object
    complete*: bool
    source*: Option[TerrainCell]
    parent*: Option[string]

  RoadSourceLanes* = object
    id*: string
    tiles*: seq[SavedRoadTile]

  RoadSurveyWindow* = object
    x0*, y0*, z0*, x1*, y1*, z1*: int

  RoadTerrainRow* = object
    x*, y*, z*: int
    `block`*: string
    preferred*: bool

  ReachedRoadLane* = object
    id*: string
    progress*: int
    tiles*: seq[SavedRoadTile]

  RoadSurfaceLedger* = object
    existing*: Table[string, string]
    own*, repair*: Table[string, bool]

  RoadSourceCandidate* = object
    road*: string
    node*: SavedRoadTile

  RoadSourceSurvey* = object
    count*: int
    candidates*: seq[RoadSourceCandidate]

  RoadSourceChoice* = object
    destination*, road*: string
    source*: BlockPosition

const
  RoadWalkRadius = 0.2
  RoadSourceRange* = 24
  RoadSourceRise = 8
  RoadSourceChecks = 4
  MaxRequestedRoadSteps = 128
  ConnectedRoadRoutingVersion = 2

proc requestedRoadId*(destination: string; source, target: TerrainCell): string =
  ## Retain the established road identity for its destination and exact endpoints.
  &"home:{destination}:{source.x},{source.y},{source.z}:{target.x},{target.y},{target.z}"

proc savedRoadPlan*(request: RoadRequestPlan; route: openArray[TerrainCell];
    existingAt, observedAt: proc(cell: TerrainCell): string): Option[SavedRoadPlan] =
  ## Record the supported route in order and leave the destination to the shoulder planner.
  var tiles: seq[SavedRoadTile]
  for step in route:
    if (step.x, step.z) == (request.target.x, request.target.z): continue
    let floor: TerrainCell = (step.x, step.y - 1, step.z)
    var material = existingAt(floor)
    if material == "":
      if request.surface == "dirt_path":
        let support = observedAt(floor)
        material = if support.pathSoil: "dirt_path" else: support
      else:
        material = request.material
    if material == "": return
    tiles.add SavedRoadTile(x: floor.x, y: floor.y, z: floor.z, `block`: material)
  let
    source = BlockPosition(x: request.source.x, y: request.source.y, z: request.source.z)
    target = BlockPosition(x: request.target.x, y: request.target.y, z: request.target.z)
  some(SavedRoadPlan(id: requestedRoadId(request.destination, request.source, request.target),
    source: source, target: target, destination: request.destination, recessed: true,
    label: request.label, surface: request.surface, route: writeRoadTiles(tiles), `block`: request.material,
    state: "planned", networkRouting: ConnectedRoadRoutingVersion, sourceRoad: request.sourceRoad, previousRoute: request.previousRoute,
    previousShoulder: request.previousShoulder, previousRetained: request.previousRetained))

proc requestedRoadRouteFits*(steps: int): bool =
  ## Keep the existing bounded route work for one connection.
  steps <= MaxRequestedRoadSteps

proc roadSurveyWindow*(source, target: TerrainCell): Option[RoadSurveyWindow] =
  ## Fit one connection in the existing geometry window after connected-source selection.
  let
    dx = abs(source.x - target.x)
    dz = abs(source.z - target.z)
  if dx > RoadSourceRange or dz > RoadSourceRange or abs(source.y - target.y) > RoadSourceRise: return
  let
    marginX = min(5, (31 - dx) div 2)
    marginZ = min(5, (31 - dz) div 2)
    y1 = max(source.y, target.y) + 4
  some(RoadSurveyWindow(x0: min(source.x, target.x) - marginX, x1: max(source.x, target.x) + marginX,
    z0: min(source.z, target.z) - marginZ, z1: max(source.z, target.z) + marginZ,
    y0: max(min(source.y, target.y) - 4, y1 - 15), y1: y1))

proc roadPlanAdmission*(source, target: Option[TerrainCell]; remembered, repair: bool): RoadPlanAdmission =
  ## Reuse the existing road or survey the requested endpoints, preserving a repair's source.
  if source.isNone or target.isNone: return roadPlanMissingEndpoints
  if repair: return roadPlanSurvey
  if remembered: return roadPlanReuse
  if roadSurveyWindow(source.get(), target.get()).isNone: roadPlanConnect
  else: roadPlanSurvey

proc nextRoadPreparation*(previous: RoadPreparation; repair: bool; networkRouting: Option[int]): RoadPreparation =
  ## Order physical preparation before a requested legacy replan and before admitting the endpoint.
  case previous
  of roadPrepGrade:
    if repair and networkRouting != some(ConnectedRoadRoutingVersion): roadPrepReplan
    else: roadPrepEndpoint
  of roadPrepReady: roadPrepReady
  else: succ(previous)

proc preparedRoadSteps*(outcome: RoadStepCommit): RoadPreparedSteps =
  ## Save the actual step change before reporting a protected shared step that needs a replan.
  result.save = outcome != roadStepsUnchanged
  if outcome == roadStepsNeedReplan:
    result.reason = some("replanning the height change to preserve the shared road surface")

proc roadSurveySoilRow*(window: RoadSurveyWindow; x: int; protectedAt: proc(x, z: int): bool;
    blockAt: proc(cell: TerrainCell): string): int =
  ## Count usable soil in one survey row, excluding current crop and building columns.
  for z in window.z0..window.z1:
    if not protectedAt(x, z):
      result += roadSoilColumn((x, z), window.y0, window.y1, blockAt)

proc roadSurveyTerrainRow*(window: RoadSurveyWindow; x: int; band: RoadTerrainBand;
    source, target: TerrainCell; protectedAt: proc(x, z: int): bool;
    blockAt, existingAt: proc(cell: TerrainCell): string; ownAt: proc(cell: TerrainCell): bool): seq[RoadTerrainRow] =
  ## Emit one sparse route row in column and height order, leaving the observed site untouched.
  for z in window.z0..window.z1:
    let endpoint = (x, z) in [(source.x, source.z), (target.x, target.z)]
    var projected: Table[int, string]
    for edit in roadTerrainColumn((x, z), band, protectedAt(x, z), endpoint, blockAt, existingAt):
      projected[edit.y] = edit.material
    for y in window.y0..window.y1:
      let
        cell: TerrainCell = (x, y, z)
        material = if y in projected: projected[y] else: blockAt(cell)
      if material != "":
        result.add RoadTerrainRow(x: x, y: y, z: z, `block`: material,
          preferred: existingAt(cell) != "" and not ownAt(cell))

proc roadSurfaceLedger*(lanes: openArray[ReachedRoadLane]; repair: openArray[SavedRoadTile];
    road: string; blockAt: proc(cell: TerrainCell): string): RoadSurfaceLedger =
  ## Reuse only reached matching tiles, leaving original repair cells unpreferred unless another road reached them.
  for tile in repair:
    let key = tile.positionKey()
    result.repair[key] = true
    result.own[key] = true
  for lane in lanes:
    for i in 0..<min(lane.progress, lane.tiles.len):
      let tile = lane.tiles[i]
      if blockAt((tile.x, tile.y, tile.z)) != tile.`block`: continue
      let key = tile.positionKey()
      result.existing[key] = tile.`block`
      if lane.id != road: result.own.del(key)

proc roadSurfaceCandidate*(blockName: string): bool =
  ## Select surfaces whose reuse needs a detailed read at the same position.
  blockName == "dirt_path" or blockName.endsWith("_slab")

proc roadBuildingReady*(state: string): bool =
  ## Count the original entrance as available once its recorded shell exists.
  state in ["existing", "shell", "complete"]

proc farmRoadEntrance*(x0, x1, z0, z1, floor: int; requested: bool): BlockPosition =
  ## Retain the default main farm entry and the north entry of completed requested plots.
  if requested:
    BlockPosition(x: floorDiv(x0 + x1, 2), y: floor + 1, z: z0 - 1)
  else:
    BlockPosition(x: x0 - 1, y: floor + 1, z: floorDiv(z0 + z1, 2))

proc chosenRoadSource*(road, destination: string; tile: BlockPosition): RoadSourceChoice =
  ## Record where the checked lane supports the actor's feet.
  RoadSourceChoice(destination: destination, road: road,
    source: BlockPosition(x: tile.x, y: tile.y + 1, z: tile.z))

proc looseRoadSurface*(blockName, slabType: string; dry: bool): bool =
  ## Reuse a fresh path or a proven dry bottom slab.
  blockName == "dirt_path" or roadHalfStepState(blockName, blockName, slabType, not dry) == halfStepBottom

proc connectedRoadSources*(links: Table[string, RoadSourceLink], home: TerrainCell): seq[string] =
  ## Only follow completed recorded links that eventually reach the home door.
  var known: Table[string, bool]
  for id in links.keys:
    var
      cursor = id
      path: seq[string]
      visiting: HashSet[string]
      connected = false
    while cursor in links and cursor notin visiting:
      if cursor in known:
        connected = known[cursor]
        break
      let link = links[cursor]
      if not link.complete: break
      visiting.incl cursor
      path.add cursor
      if link.parent.isNone:
        connected = link.source == some(home)
        break
      cursor = link.parent.get()
    for entry in path: known[entry] = connected
    if connected: result.add id
  result.sort()

proc roadSourceSurvey*(lanes: openArray[RoadSourceLanes], target: TerrainCell): RoadSourceSurvey =
  ## Rank actual recorded lane positions within one road survey, retaining tie order.
  var seen: HashSet[TerrainCell]
  for lane in lanes:
    for tile in lane.tiles:
      let
        cell: TerrainCell = (tile.x, tile.y, tile.z)
        dx = tile.x - target.x
        dz = tile.z - target.z
      if cell in seen or abs(dx) > RoadSourceRange or abs(dz) > RoadSourceRange or
          abs(tile.y + 1 - target.y) > RoadSourceRise:
        continue
      seen.incl cell
      result.candidates.add RoadSourceCandidate(road: lane.id, node: tile)
  result.count = result.candidates.len
  proc distance(candidate: RoadSourceCandidate): int =
    let (dx, dz) = (candidate.node.x - target.x, candidate.node.z - target.z)
    dx * dx + dz * dz
  result.candidates.sort(proc(a, b: RoadSourceCandidate): int = cmp(a.distance(), b.distance()))
  if result.count > RoadSourceChecks: result.candidates.setLen(RoadSourceChecks)

proc protectedRoadSteps*(shared: openArray[SavedRoadTile]): HashSet[string] =
  ## A doubly laid step from an existing road must stay undisturbed.
  for tile in shared:
    if tile.double.get(false): result.incl tile.positionKey()

proc roadEndpointShoulder*(nodes, shoulder: openArray[SavedRoadTile],
    target: TerrainCell, material: string): seq[SavedRoadTile] =
  ## Extend the shoulder below the destination only if its column has no recorded surface.
  result = @shoulder
  for tile in nodes:
    if (tile.x, tile.z) == (target.x, target.z): return
  result.add SavedRoadTile(x: target.x, y: target.y - 1, z: target.z, `block`: material)

proc planRoadSteps*(nodes, shared: openArray[SavedRoadTile]): RoadStepPlan =
  ## Carry over existing steps and identify the foot of each one-block rise.
  let inherited = protectedRoadSteps(shared)
  var
    sharedCells: HashSet[string]
    surfaces: Table[tuple[x, z: int], SavedRoadTile]
  for tile in shared: sharedCells.incl tile.positionKey()
  for tile in nodes: surfaces[(tile.x, tile.z)] = tile
  for key in inherited: result.steps.add key
  for tile in nodes:
    let key = tile.positionKey()
    if not tile.`block`.endsWith("_slab") or tile.double.get(false) or key in inherited: continue
    for (dx, dz) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
      let next = (tile.x + dx, tile.z + dz)
      if next notin surfaces or surfaces[next].y != tile.y + 1: continue
      if key in sharedCells:
        result.replan = true
        return
      result.steps.add key
      break

proc roadWalkCells*(centres, nodes: openArray[SavedRoadTile], dx, dz: int): seq[RoadWalkCell] =
  ## Preserve traversal order and retain each expected surface, including any gap.
  var surfaces: Table[tuple[x, z: int], SavedRoadTile]
  for tile in nodes: surfaces[(tile.x, tile.z)] = tile
  for centre in centres:
    for (ox, oz) in [(0, 0), (dx, 0), (0, dz), (dx, dz)]:
      let (x, z) = (centre.x + ox, centre.z + oz)
      let surface = if (x, z) in surfaces: some(surfaces[(x, z)]) else: none(SavedRoadTile)
      result.add RoadWalkCell(x: x, z: z, surface: surface)

proc roadWalkingHeight*(surface: SavedRoadTile, actual, slabType: string, waterlogged: bool): Option[float64] =
  ## Separate an observed dry bottom slab from a full height step.
  if actual != surface.`block` or actual.len == 0: return
  if not surface.`block`.endsWith("_slab"): return some(surface.y.float64 + 1.0)
  let double = surface.double.get(false)
  if waterlogged or slabType != (if double: "double" else: "bottom"): return
  some(surface.y.float64 + (if double: 1.0 else: 0.5))

proc roadWalkTarget*(cell: RoadWalkCell; actual, slabType: string; dry: bool): Option[RoadWalkTarget] =
  ## Ask the actor to walk to the current exact surface in this lane, including the observed slab height.
  if cell.surface.isNone: return
  let surface = cell.surface.get()
  if surface.x != cell.x or surface.z != cell.z: return
  let height = roadWalkingHeight(surface, actual, slabType, not dry)
  if height.isSome:
    result = some(RoadWalkTarget(x: cell.x.float64 + 0.5, y: height.get(),
      z: cell.z.float64 + 0.5, radius: RoadWalkRadius))

proc roadWalkFooting*(targetY, actorY: float64): RoadWalkFooting =
  ## Read the actor's current cell and the target level and support relative to those feet.
  let level = floor(targetY).int - floor(actorY).int
  RoadWalkFooting(body: 0, level: level, support: level - 1)

proc roadWalkArrived*(target: RoadWalkTarget; actual: Feet; grounded, walked: bool;
    blockName, levelBlock, support: string): bool =
  ## Confirm actual supported feet after movement using the same partial-height footing as navigation.
  walked and reachedRouteEndpoint((actual.x, actual.y, actual.z), (target.x, target.y, target.z),
    target.radius, grounded, exactLevel = false) and
    reachedWalkingLevel(actual, grounded, target.y, false, blockName, levelBlock, support)

proc roadTileCheckpoint*(road, state: string; ordinal: int; tile: SavedRoadTile;
    actual, slabType: string; dry: bool): Option[RoadTileCheckpoint] =
  ## Credit only a current observed material and slab shape on this building pass.
  if road.len > 0 and state == "building" and ordinal > 0 and
      roadWalkingHeight(tile, actual, slabType, not dry).isSome:
    result = some(RoadTileCheckpoint(phase: "building road", road: road, tile: ordinal))

proc nextRoadWalkCell*(progress: RoadWalkProgress): Option[int] =
  ## Permit the next observed cell once and in the retained two-lane order.
  if progress.visited >= 0 and progress.visited < progress.count:
    result = some(progress.visited + 1)

proc roadWalkComplete*(progress: RoadWalkProgress): bool =
  ## Settle road construction only after all planned cells and the real destination were reached.
  progress.visited >= 0 and progress.visited == progress.count and progress.destinationReached

proc roadEndpointTarget*(cell: TerrainCell): RoadWalkTarget =
  ## Keep the planned destination block and the standard walking tolerance for its feet.
  RoadWalkTarget(x: cell.x.float64 + 0.5, y: cell.y.float64, z: cell.z.float64 + 0.5, radius: RoadWalkRadius)

proc roadWalkDestination*(progress: RoadWalkProgress; cell: Option[TerrainCell]): Option[RoadWalkTarget] =
  ## Expose the original destination for observation only after all lane reads are credited.
  if progress.count >= 0 and progress.visited == progress.count and cell.isSome:
    result = some(roadEndpointTarget(cell.get()))

proc roadSourceStandable*(surface: SavedRoadTile, actual, slabType, body, head: string,
    waterlogged: bool): bool =
  ## Recheck the exact surface and clearance before requesting a path to it.
  roadWalkingHeight(surface, actual, slabType, waterlogged).isSome and body.passableBody and head.passableBody
