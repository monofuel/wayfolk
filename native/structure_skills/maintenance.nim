## Classify observed building damage and merge durable inspection baselines.

import
  std/[options, strutils, tables],
  ../terrain_skills,
  ./[building, survey]

type
  BuildingBaseline* = object
    plan*, cells*: string
    furniture*: Table[string, string]
    door*: bool
    since*, verified*: int

  BuildingAssessment* = object
    baseline*, door*, doorPresent*, doorEdited*: bool
    total*, present*, openings*, human*, foreign*, unclaimed*: int
    cells*: seq[BlueprintCell]
    fixtureIndices*: seq[int]
    observed*: seq[bool]
    observedFurniture*: Table[string, string]

  MaintainedBuilding* = object
    id*, state*: string
    observed*, hasPlan*, hasEntrance*: bool
    pending*, blocked*: bool
    inspected*: Option[float]

  BuildingRepairTargets* = object
    cells*: seq[BlueprintCell]
    problem*: string

  PendingBuildingRepairs* = object
    cells*, furniture*: int
    door*: bool

  BuildingMaintenanceStatus* = object
    id*: string
    purpose*, state*, review*: Option[string]
    pending*: Option[PendingBuildingRepairs]
    inspected*: Option[int]
    maintained*, baseline*, staleBaseline*: bool
    humanEdits*, overflow*: int

  BuildingInspectionSummary* = object
    wouldRepair*, missingCells*, present*, total*, openings*: int
    humanProtected*, foreign*, unclaimedFurniture*: int
    wouldReview*: Option[string]
    missingCellSample*, missingFurniture*: seq[string]
    door*: string

  RepairMaterials* = object
    shell*, sign*: string
    labels*, plankCells*: int
    high*: bool

const
  MaintenanceInterval = 24000
  DefaultMaintainedBuildings = ["home", "storage_shed", "workshop", "bulk_store"]
  BaselineCellLimit* = 1024
  UnexplainedRepairLimit = 32
  InspectionSampleSize = 16
  RepairsPerPass* = 16

proc maintenanceIds*(requested: openArray[string]): seq[string] =
  result = @DefaultMaintainedBuildings
  result.add requested

proc maintainedBuilding*(entry: MaintainedBuilding, hasHome: bool): bool =
  if entry.observed or not entry.hasPlan or not entry.hasEntrance: return false
  if entry.id == "home": entry.state == "existing" and hasHome else: entry.state == "complete"

proc maintenanceDue*(entries: openArray[MaintainedBuilding], hasHome: bool, tick: float): Option[string] =
  ## Prefer recorded repairs, retaining the first due inspection in the existing order.
  for entry in entries:
    if not entry.maintainedBuilding(hasHome): continue
    if entry.pending and not entry.blocked: return some(entry.id)
    if result.isNone and entry.inspected.isNone: result = some(entry.id)
    elif result.isNone:
      let last = entry.inspected.get()
      if last > tick or tick - last >= MaintenanceInterval.float: result = some(entry.id)

proc buildingRepairTargets*(planned: openArray[BlueprintCell], observed, edits: Table[TerrainCell, string]):
    BuildingRepairTargets =
  ## Recheck the original missing cells after supply travel without repairing a player edit.
  for cell in planned:
    let at: TerrainCell = (cell.x, cell.y, cell.z)
    if at in edits: continue
    let name = observed.getOrDefault(at)
    if name.replaceableSite: result.cells.add cell
    elif not name.contains(cell.item):
      return BuildingRepairTargets(problem: "a missing building cell changed before repair")

proc repairMaterials*(plan: BuildingPlan, cells: openArray[BlueprintCell],
    furniture: openArray[FurnishedCell]): RepairMaterials =
  result.shell = plan.material.get(plan.planks)
  result.sign = if plan.planks.endsWith("_planks"): plan.planks[0..^8] & "_sign" else: plan.planks
  if result.shell == plan.planks: result.plankCells = cells.len
  for cell in cells:
    if cell.y > plan.floorY + 2: result.high = true
  for cell in furniture:
    if cell.item == "chest" and cell.hasLabel: inc result.labels

proc repairPlankTarget*(need: RepairMaterials, furniture: openArray[FurnishedCell],
    doorRecipe, dirt, chests, tables: int): int =
  ## Stage shell, joinery and the remaining familiar furniture for a single repair pass.
  result = need.plankCells + doorRecipe
  if need.high and dirt < 3: result += 3
  for cell in furniture:
    if cell.item == "chest" and chests == 0: result += 8
    elif cell.item == "crafting_table" and tables == 0: result += 4
  result = min(result, 64)

proc key(cell: TerrainCell): string =
  $cell.x & "," & $cell.y & "," & $cell.z

proc maintenanceReview*(total, missing: int; door: bool; overflow: int): Option[string] =
  if overflow > 0:
    return some("more human edits than the maintenance record can hold; accept the current building state after review")
  if total > BaselineCellLimit: return some("the building is too large for automatic maintenance")
  let unexplained = missing + (if door: 2 else: 0)
  if unexplained > UnexplainedRepairLimit:
    return some($unexplained & " previously observed blocks are missing without recorded human edits")

proc inspectionSummary*(report: BuildingAssessment, furniture: openArray[FurnishedCell],
    overflow: int): BuildingInspectionSummary =
  ## Summarize one real scan without inventing damage in a first inspection.
  result = BuildingInspectionSummary(
    missingCells: report.cells.len, present: report.present, total: report.total, openings: report.openings,
    humanProtected: report.human, foreign: report.foreign, unclaimedFurniture: report.unclaimed)
  result.door = if report.door: "missing" elif report.doorPresent: "present" else: "not repaired"
  if report.baseline:
    result.wouldRepair = report.cells.len + furniture.len + (if report.door: 2 else: 0)
    result.wouldReview = maintenanceReview(report.total, report.cells.len, report.door, overflow)
  for i in 0 ..< min(report.cells.len, InspectionSampleSize):
    let cell = report.cells[i]
    result.missingCellSample.add key((cell.x, cell.y, cell.z))
  for i in 0 ..< min(furniture.len, InspectionSampleSize):
    let cell = furniture[i]
    result.missingFurniture.add cell.item & "@" & key((cell.x, cell.y, cell.z))

proc planSignature*(plan: BuildingPlan): string =
  ## Keep existing saved signatures compatible with the typed building plan.
  result = $plan.x0 & "," & $plan.z0 & "," & $plan.x1 & "," & $plan.z1 & "," &
    $plan.floorY & "," & $plan.height & "," & plan.planks & "," & plan.door & "," &
    $plan.doorX & "," & $plan.doorZ
  if plan.material.isSome: result.add "," & plan.material.get()

proc doorEdited*(plan: BuildingPlan, edits: Table[TerrainCell, string]): bool =
  ## An edit to either half protects the whole doorway.
  (plan.doorX, plan.floorY + 1, plan.doorZ) in edits or
    (plan.doorX, plan.floorY + 2, plan.doorZ) in edits

proc assessBuilding*(plan: BuildingPlan, observed, edits: Table[TerrainCell, string],
    fixtures: openArray[FurnishedCell], baseline: Option[BuildingBaseline]): BuildingAssessment =
  ## Compare actual materials with the retained plan and the server's recorded edits.
  let
    blueprint = plan.shellCells()
    expected = plan.material.get(plan.planks)
    truth = baseline.get(BuildingBaseline())
  result.baseline = baseline.isSome
  result.total = blueprint.len
  result.observed = newSeq[bool](blueprint.len)
  for index, cell in blueprint:
    let at: TerrainCell = (cell.x, cell.y, cell.z)
    let name = observed.getOrDefault(at)
    let matches = if cell.floor.get(false): name.clearSupport()
      else: not name.replaceableSite and name == expected
    if matches:
      inc result.present
      result.observed[index] = at notin edits
    elif not name.replaceableSite: inc result.foreign
    elif at in edits: inc result.human
    elif index < truth.cells.len and truth.cells[index] == '1': result.cells.add cell
    else: inc result.openings

  let
    lower = observed.getOrDefault((plan.doorX, plan.floorY + 1, plan.doorZ))
    upper = observed.getOrDefault((plan.doorX, plan.floorY + 2, plan.doorZ))
  result.doorEdited = plan.doorEdited(edits)
  if lower == plan.door and upper == plan.door: result.doorPresent = true
  elif lower.replaceableSite and upper.replaceableSite:
    if result.doorEdited: result.human += 2
    elif truth.door: result.door = true
    else: result.openings += 2
  else: inc result.foreign

  for index, fixture in fixtures:
    let at: TerrainCell = (fixture.x, fixture.y, fixture.z)
    let name = observed.getOrDefault(at)
    if name == fixture.item:
      if at notin edits: result.observedFurniture[at.key()] = fixture.item
    elif not name.replaceableSite: inc result.foreign
    elif at in edits: inc result.human
    elif truth.furniture.getOrDefault(at.key()) == fixture.item: result.fixtureIndices.add index + 1
    else: inc result.unclaimed

proc mergeBuildingBaseline*(signature: string, previous: Option[BuildingBaseline],
    observed: openArray[bool], furniture: Table[string, string], knownDoor: bool, tick: int,
    furnitureLimit: int): BuildingBaseline =
  ## Keep earlier confirmed repairs and add newly observed, unedited cells.
  result = previous.get(BuildingBaseline(since: tick))
  result.plan = signature
  result.verified = tick
  result.door = result.door or knownDoor
  var cells = newStringOfCap(observed.len)
  for index, confirmed in observed:
    let known = index < result.cells.len and result.cells[index] == '1'
    cells.add(if known or confirmed: '1' else: '0')
  result.cells = cells
  for at, item in furniture:
    if at in result.furniture or result.furniture.len < furnitureLimit:
      result.furniture[at] = item
