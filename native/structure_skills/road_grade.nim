## Preserve existing physical road surfaces before levelling a recorded route.

import
  std/[algorithm, options, sets, strutils, tables],
  ./[building, road_records]

type
  RoadGradeCheck* = object
    cell*: SavedRoadTile
    owner*: string
    canObserve*, confirmed*: bool

  RoadGradeCell* = object
    x*, y*, z*: int
    done*: bool

  RoadGradeAdmission* = object
    kept*: Table[string, bool]
    journal*: Option[Table[string, RoadGradeCell]]
    problem*: string

  RoadRestoreStep* = enum
    restoreUnreadable, restorePreserve, restoreCut, restoreComplete, restoreProtected, restoreSkip

  RoadRestorationProgress* = object
    phase*, road*: string

  RoadRestorationMaterials* = object
    item*: string
    count*: int

  RoadRestorationCursor* = object
    surveyed*, restored*: int

const
  CardinalOffsets = [(-1, 0), (1, 0), (0, -1), (0, 1)]
  RoadGradeYieldTiles = 256

proc roadGradeFloor*(material: string; source, target: Option[int]; levelled: bool): Option[int] =
  ## Grade equal-height slab-road endpoints once at the floor immediately below them.
  if not levelled and material.endsWith("_slab") and source.isSome and target == source:
    some(source.get() - 1)
  else:
    none(int)

proc roadGradeBatchSize*(examined: int): int =
  ## Keep the original cooperative yield after each group of indexed road cells.
  RoadGradeYieldTiles - examined mod RoadGradeYieldTiles

proc lowerRoadCells*(nodes, saved: openArray[SavedRoadTile]; floor: int): seq[SavedRoadTile] =
  ## Preserve the cells already journaled even if the original route has since changed.
  for cell in nodes:
    if cell.y < floor: result.add cell
  result.add saved

proc roadGradeChecks*(cells: openArray[SavedRoadTile]; shared: Table[string, string];
    steps, saved: HashSet[string]; floor: int): seq[RoadGradeCheck] =
  ## Only a distinct ungraded shared step immediately below the floor can be kept.
  var issued: HashSet[string]
  for cell in cells:
    let key = cell.positionKey()
    let owner = shared.getOrDefault(key)
    if owner == "" or key in issued: continue
    issued.incl key
    result.add RoadGradeCheck(cell: cell, owner: owner,
      canObserve: key in steps and cell.y == floor - 1 and key notin saved)

proc roadGradeStepProblem(cell: SavedRoadTile): string =
  ## Identify the shared surface whose existing height must be preserved.
  "levelling the road would replace another road's tile at " & $cell.x & ", " & $cell.z & "; preserving it"

proc confirmRoadGradeStep*(check: var RoadGradeCheck; blockName, slabType: string; dry: bool): string =
  ## Keep only an eligible step positively observed as the same dry, full slab.
  check.confirmed = check.canObserve and check.cell.`block` != "" and
    check.cell.`block` == blockName and slabType == "double" and dry
  if not check.confirmed: check.cell.roadGradeStepProblem()
  else: ""

proc roadGradeSlope*(nodes, cells, kept: openArray[SavedRoadTile];
    steps, ownSteps: HashSet[string]; floor: int): string =
  ## Test the final walk heights before fetching dirt or recording any elevation change.
  for cell in cells:
    if floor - cell.y > 1:
      return "the road needs more than one block of grading at " & $cell.x & ", " & $cell.z
  var height: Table[(int, int), int]
  for node in nodes: height[(node.x, node.z)] = max(node.y, floor)
  for node in kept: height[(node.x, node.z)] = node.y
  for point in kept:
    for (dx, dz) in CardinalOffsets:
      let
        x = point.x + dx
        z = point.z + dz
      if (x, z) notin height: continue
      let y = height[(x, z)]
      if y <= point.y: continue
      var raised = y > floor
      if y == floor:
        let key = SavedRoadTile(x: x, y: y, z: z).positionKey()
        raised = key in steps or key in ownSteps
        for (nx, nz) in CardinalOffsets:
          if height.getOrDefault((x + nx, z + nz), int.low) == floor + 1: raised = true
      if raised:
        return "the shared road step at " & $point.x & ", " & $point.z &
          " would be a full block below this road; preserving it"

proc planRoadGrade*(nodes: openArray[SavedRoadTile]; kept: HashSet[string];
    floor: int): Table[string, RoadGradeCell] =
  ## Prepare a durable journal only for this route's lower, unshared cells.
  for node in nodes:
    let key = node.positionKey()
    if node.y < floor and key notin kept:
      result[key] = RoadGradeCell(x: node.x, y: node.y, z: node.z)

proc admitRoadGrade*(nodes, cells: openArray[SavedRoadTile]; checks: openArray[RoadGradeCheck];
    steps, ownSteps: HashSet[string]; floor: int; alreadyRecorded: bool): RoadGradeAdmission =
  ## Admit a grade only after all shared steps and their neighboring heights agree.
  ## Use the saved journal, including completed cells, whenever one exists.
  var
    confirmed: seq[SavedRoadTile]
    keys: HashSet[string]
  for check in checks:
    if not check.confirmed or not check.canObserve:
      return RoadGradeAdmission(problem: check.cell.roadGradeStepProblem())
    let key = check.cell.positionKey()
    if key notin keys:
      keys.incl key
      confirmed.add check.cell
  if cells.len > 0:
    result.problem = roadGradeSlope(nodes, cells, confirmed, steps, ownSteps, floor)
    if result.problem != "": return
  for key in keys: result.kept[key] = true
  if not alreadyRecorded: result.journal = some(planRoadGrade(nodes, keys, floor))

proc levelRoadTiles*(nodes: openArray[SavedRoadTile]; kept: HashSet[string];
    floor: int): seq[SavedRoadTile] =
  ## Raise only this route's cells after their checked physical restoration.
  for observed in nodes:
    var node = observed
    if node.positionKey() notin kept: node.y = max(node.y, floor)
    result.add node

proc levelRoadSegment*(segment: string; material: Option[string]; kept: HashSet[string]; floor: int): string =
  ## Apply the checked level to this lane while preserving its saved materials and order.
  writeRoadTiles(levelRoadTiles(readRoadTiles([segment], material), kept, floor))

proc roadRestorationProgress*(road: string; spur: bool): RoadRestorationProgress =
  RoadRestorationProgress(road: road,
    phase: if spur: "recovering the redundant road spur" else: "levelling the connecting road")

proc pendingRoadGrade*(cells: openArray[RoadGradeCell]; material: string): seq[SavedRoadTile] =
  ## Keep the original lower positions that have not been restored.
  for cell in cells:
    if not cell.done:
      result.add SavedRoadTile(x: cell.x, y: cell.y, z: cell.z, `block`: material)
  result.sort(proc(a, b: SavedRoadTile): int = cmp((a.x, a.y, a.z), (b.x, b.y, b.z)))

proc pendingRoadSpur*(previous, kept: openArray[SavedRoadTile]; retired: HashSet[string]): seq[SavedRoadTile] =
  ## Restore an obsolete surface once, excluding every still-used road tile.
  var excluded = retired
  for node in kept: excluded.incl node.positionKey()
  for node in previous:
    let key = node.positionKey()
    if key notin excluded:
      excluded.incl key
      result.add node

proc roadRestoreStep*(material, actual: string; spur: bool): RoadRestoreStep =
  ## Repair only the previous material, leaving a different terrain edit intact.
  if actual == "": return restoreUnreadable
  if actual == "dirt": return restoreComplete
  if actual == material: return restoreCut
  if spur or actual == "air" or actual.naturalFloor: return restoreComplete
  restorePreserve

proc surveyRoadRestoration*(material, actual: string; spur, protected: bool): RoadRestoreStep =
  ## Leave a protected obsolete spur alone and stop a grade that intersects protected ground.
  if protected:
    return if spur: restoreSkip else: restoreProtected
  roadRestoreStep(material, actual, spur)

proc roadRestorationProblem*(step: RoadRestoreStep): Option[string] =
  ## Report the observed blocker before withdrawing dirt or editing a cell.
  case step
  of restoreProtected: some("the lower road cell now intersects a building or farm")
  of restorePreserve, restoreUnreadable: some("the lower road cell changed; preserving it")
  else: none(string)

proc roadRestorationMaterials*(cuts: int): Option[RoadRestorationMaterials] =
  ## Each queued physical cut needs exactly one dirt refill.
  if cuts > 0: some(RoadRestorationMaterials(item: "dirt", count: cuts))
  else: none(RoadRestorationMaterials)

proc nextRoadRestorationSurvey*(cursor: RoadRestorationCursor; cells: int): Option[int] =
  ## Survey in retained order, stopping before the dirt acquisition and cut pass.
  if cursor.surveyed >= 0 and cursor.surveyed < cells:
    result = some(cursor.surveyed + 1)

proc roadRestorationDemand*(cursor: RoadRestorationCursor; cells, cuts: int): Option[RoadRestorationMaterials] =
  ## Quote the remaining observed cuts only after every candidate has been inspected.
  if cursor.surveyed == cells:
    result = roadRestorationMaterials(cuts - cursor.restored)

proc nextRoadRestorationCut*(cursor: RoadRestorationCursor; cells, cuts: int): Option[int] =
  ## Use the original survey order for the pending cuts, with no cut before a complete survey.
  if cursor.surveyed == cells and cursor.restored >= 0 and cursor.restored < cuts:
    result = some(cursor.restored + 1)
