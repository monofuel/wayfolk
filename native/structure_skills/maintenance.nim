## Classify observed building damage and merge durable inspection baselines.

import
  std/[options, tables],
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

proc key(cell: TerrainCell): string =
  $cell.x & "," & $cell.y & "," & $cell.z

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
