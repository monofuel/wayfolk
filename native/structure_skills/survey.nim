## Validate actual Minecraft blocks before starting or continuing a building.

import
  std/[options, strutils, tables],
  ../terrain_skills,
  ./[building, road_records]

type
  SurveyState* = enum
    siteClear, needsSlabObservation, unsupportedFloor, occupiedSpace

  HouseDoorObservation* = object
    lower*, upper*: Option[string]
    existing*, clear*, confirmed*: bool

  SiteSurvey* = object
    state*: SurveyState
    position*: TerrainCell
    blockName*: string

  FurnishedCell* = object
    x*, y*, z*: int
    item*: string
    hasLabel*: bool

  BuildingSlabRead* = object
    material*, shape*: string
    wet*: Option[bool]

  BuildingFloorReceipt* = object
    material*: string
    slabSupport*: Option[bool]
    problem*: string

proc replaceableSite*(name: string): bool =
  ## Recognize the air and thin vegetation the placement adapter can clear.
  name in ["", "air", "snow", "grass", "tall_grass", "fern", "large_fern", "dead_bush"]

proc houseDoorObservation*(plan: BuildingPlan; lower, upper: string): HouseDoorObservation =
  ## Classify both exact cells before using an ordinary door and after vanilla placement.
  if lower.len > 0: result.lower = some(lower)
  if upper.len > 0: result.upper = some(upper)
  result.existing = lower.existingHouseDoor
  result.clear = lower.replaceableSite and upper.replaceableSite
  result.confirmed = plan.sameHouseDoor(lower, upper)

proc expectedBuilding*(plan: BuildingPlan, furniture: openArray[FurnishedCell],
    labels: openArray[TerrainCell]): Table[TerrainCell, string] =
  ## Resolve the exact existing building and the signs that belong to it.
  let material = plan.material.get(plan.planks)
  for cell in plan.shellCells:
    if not cell.floor.get(false): result[(cell.x, cell.y, cell.z)] = material
  for y in plan.floorY + 1..plan.floorY + 2:
    result[(plan.doorX, y, plan.doorZ)] = plan.door
  for cell in furniture:
    result[(cell.x, cell.y, cell.z)] = cell.item
    if cell.hasLabel: result[(cell.x, cell.y + 1, cell.z)] = "_sign"
  for cell in labels: result[cell] = "_wall_sign"

proc indexSurveyRoad*(border: var Table[TerrainCell, string]; plan: BuildingPlan;
    tiles: openArray[SavedRoadTile]; progress: int) =
  ## Use only reached cells in the survey volume, preserving the recorded lane and overlap order.
  for index in 0 ..< min(progress, tiles.len):
    let tile = tiles[index]
    if tile.x in plan.x0 - 1 .. plan.x1 + 1 and tile.z in plan.z0 - 1 .. plan.z1 + 1 and
        tile.y in plan.floorY .. plan.floorY + plan.height + 2:
      border[(tile.x, tile.y, tile.z)] = tile.`block`

proc buildingFloorReceipt*(read: Option[BuildingSlabRead]; failure: Option[string]): BuildingFloorReceipt =
  ## Refresh the exact floor cell, then classify bottom-slab support from the physical read.
  if read.isNone or read.get().material == "":
    return BuildingFloorReceipt(problem: failure.get("cannot inspect the bordering slab"))
  let actual = read.get()
  result.material = actual.material
  if actual.material.endsWith("_slab"):
    if actual.shape == "" or actual.wet.isNone:
      return BuildingFloorReceipt(problem: "cannot verify the bordering slab's shape and waterlogging")
    result.slabSupport = some(actual.shape == "bottom" and not actual.wet.get())

proc surveyBuilding*(plan: BuildingPlan, observed, borderingRoads, expected: Table[TerrainCell, string],
    slabs: Table[TerrainCell, bool]): SiteSurvey =
  ## Report the first physical conflict or ask the adapter to inspect a border slab.
  for x in plan.x0 - 1..plan.x1 + 1:
    for z in plan.z0 - 1..plan.z1 + 1:
      let
        outside = x notin plan.x0..plan.x1 or z notin plan.z0..plan.z1
        floor: TerrainCell = (x, plan.floorY, z)
        support = observed.getOrDefault(floor)
      var border = outside and (support == "dirt_path" or borderingRoads.getOrDefault(floor) == support)
      if outside and support.endsWith("_slab"):
        if floor notin slabs: return SiteSurvey(state: needsSlabObservation, position: floor, blockName: support)
        border = slabs[floor]
      if not support.naturalFloor and not border:
        return SiteSurvey(state: unsupportedFloor, position: floor, blockName: support)
      for y in plan.floorY + 1..plan.floorY + plan.height + 2:
        let
          cell: TerrainCell = (x, y, z)
          blockName = observed.getOrDefault(cell)
          wanted = expected.getOrDefault(cell)
          matches = if wanted in ["_sign", "_wall_sign"]: blockName.endsWith(wanted)
            else: wanted == blockName
        if not blockName.replaceableSite and not matches and
            not (outside and borderingRoads.getOrDefault(cell) == blockName):
          return SiteSurvey(state: occupiedSpace, position: cell, blockName: blockName)
