## Validate actual Minecraft blocks before starting or continuing a building.

import
  std/[options, strutils, tables],
  ../terrain_skills,
  building

type
  SurveyState* = enum
    siteClear, needsSlabObservation, unsupportedFloor, occupiedSpace

  SiteSurvey* = object
    state*: SurveyState
    position*: TerrainCell
    blockName*: string

  FurnishedCell* = object
    x*, y*, z*: int
    item*: string
    hasLabel*: bool

proc replaceableSite*(name: string): bool =
  ## Recognize the air and thin vegetation the placement adapter can clear.
  name in ["", "air", "snow", "grass", "tall_grass", "fern", "large_fern", "dead_bush"]

proc expectedBuilding(plan: BuildingPlan, furniture: openArray[FurnishedCell],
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

proc surveyBuilding*(plan: BuildingPlan, observed, borderingRoads: Table[TerrainCell, string],
    slabs: Table[TerrainCell, bool], furniture: openArray[FurnishedCell],
    labels: openArray[TerrainCell], resume: bool): SiteSurvey =
  ## Report the first physical conflict or ask the adapter to inspect a border slab.
  let expected = if resume: expectedBuilding(plan, furniture, labels)
    else: default(Table[TerrainCell, string])
  for x in plan.x0 - 1..plan.x1 + 1:
    for z in plan.z0 - 1..plan.z1 + 1:
      let
        outside = x notin plan.x0..plan.x1 or z notin plan.z0..plan.z1
        floor: TerrainCell = (x, plan.floorY, z)
        support = observed.getOrDefault(floor)
      var border = outside and (support == "dirt_path" or borderingRoads.getOrDefault(floor) == support)
      if outside and support.endsWith("_slab"):
        if floor notin slabs: return SiteSurvey(state: needsSlabObservation, position: floor)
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
