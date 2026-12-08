## Carry one building survey's observed context across the actor's physical reads.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../observations/queries,
  ../storage_skills/physical_chests,
  ../terrain_skills/[lua_box, survey_windows],
  ./[lua_plan, lua_road_records, survey]

proc surveyPosition(L: PState, index: cint): Option[TerrainCell] =
  ## Read exact coordinates from a sign, furniture cell or pending inspection.
  let point = L.observedPosition(index)
  if point.isSome:
    let cell = point.get()
    result = some((cell.x, cell.y, cell.z))

proc surveyFurniture(L: PState, list: cint): seq[FurnishedCell] =
  ## Preserve the retained furniture cells and the signs attached to them.
  if L.kind(list) != TTABLE: return
  var ordinal = 1
  while L.geti(list, ordinal) == TTABLE:
    let cell = L.surveyPosition(-1)
    if cell.isSome:
      let (x, y, z) = cell.get()
      result.add FurnishedCell(x: x, y: y, z: z, item: L.textField(-1, "item"),
        hasLabel: L.optionalTextField(-1, "category").isSome)
    L.pop()
    inc ordinal
  L.pop()

proc surveyLabels(L: PState, records: cint): seq[TerrainCell] =
  ## Project concrete sign coordinates from the retained storage label records.
  if L.kind(records) != TTABLE: return
  L.pushnil()
  while L.next(records) != 0:
    let position = L.surveyPosition(-1)
    if position.isSome: result.add(position.get())
    L.pop()

proc pushSurveyCells(L: PState, cells: Table[TerrainCell, string]) =
  ## Use the existing sparse coordinate wire for one transient survey.
  L.createtable(0, cells.len.cint)
  for position, material in cells:
    L.pushstring(material)
    L.setfield(-2, position.surveyCellKey().cstring)

proc surveyProblem(found: SiteSurvey): string =
  ## Describe the actual obstruction consistently across the old and new bindings.
  case found.state
  of siteClear: ""
  of needsSlabObservation: "inspect bordering slab"
  of unsupportedFloor: "building needs level, supported natural ground"
  of occupiedSpace:
    let (x, y, z) = found.position
    "building site contains an existing block (" & found.blockName & ") at " & $x & ", " & $y & ", " & $z

proc luaBeginBuildingSurvey(L: PState): cint {.cdecl.} =
  ## Index once from the actual retained road progress and this building's resume state.
  let plan = L.plan(1)
  var borderingRoads, expected: Table[TerrainCell, string]
  if L.kind(2) == TTABLE:
    if L.kind(3) == TTABLE:
      L.pushnil()
      while L.next(3) != 0:
        if L.kind(-1) == TTABLE:
          let
            road = L.absIndex(-1)
            progress = L.intField(road, "progress").get(0)
          if progress > 0:
            borderingRoads.indexSurveyRoad(plan, L.recordedRoad(road, includeSteps = false), progress)
        L.pop()
    if L.textField(2, "state") != "planned":
      discard L.getfield(2, "furniture")
      let furniture = L.surveyFurniture(L.absIndex(-1))
      L.pop()
      expected = expectedBuilding(plan, furniture, L.surveyLabels(4))
  L.createtable(0, 3)
  L.pushSurveyCells(borderingRoads)
  L.setfield(-2, "roads")
  L.pushSurveyCells(expected)
  L.setfield(-2, "expected")
  L.createtable(0, 0)
  L.setfield(-2, "slabs")
  1

proc luaNextBuildingSurvey(L: PState): cint {.cdecl.} =
  ## Return the next exact slab read or a settled clear/blocked result.
  discard L.getfield(3, "roads")
  let roads = L.readSparseCells(L.absIndex(-1))
  L.pop()
  discard L.getfield(3, "expected")
  let expected = L.readSparseCells(L.absIndex(-1))
  L.pop()
  discard L.getfield(3, "slabs")
  let slabRows = L.absIndex(-1)
  var slabs: Table[TerrainCell, bool]
  L.pushnil()
  while L.next(slabRows) != 0:
    slabs[readCellKey(L.toString(-2))] = L.toBool(-1)
    L.pop()
  L.pop()
  let found = surveyBuilding(L.plan(1), L.readSparseCells(2), roads, expected, slabs)
  if found.state == needsSlabObservation:
    let (x, y, z) = found.position
    L.pushRecord(BlockPosition(x: x, y: y, z: z))
    return 1
  L.pushnil()
  if found.state == siteClear: return 1
  L.pushstring(surveyProblem(found))
  2

proc luaRecordBuildingFloor(L: PState): cint {.cdecl.} =
  ## Refresh the queried floor cell and retain its actual slab support for the next survey pass.
  let position = L.surveyPosition(3)
  if position.isNone:
    L.pushstring("the bordering slab inspection has no position")
    return 1
  var read: Option[BuildingSlabRead]
  if L.kind(4) == TTABLE:
    var wet: Option[bool]
    if L.getfield(4, "waterlogged") == TBOOLEAN: wet = some(L.toBool(-1))
    L.pop()
    read = some(BuildingSlabRead(material: L.textField(4, "block"), shape: L.textField(4, "slabType"), wet: wet))
  let
    failure = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
    receipt = buildingFloorReceipt(read, failure)
  if receipt.problem != "":
    L.pushstring(receipt.problem)
    return 1
  let key = position.get().surveyCellKey()
  L.pushstring(receipt.material)
  L.setfield(2, key.cstring)
  discard L.getfield(1, "slabs")
  L.pushRecord(receipt.slabSupport)
  L.setfield(-2, key.cstring)
  L.pop()
  0

proc luaSurveyBuilding(L: PState): cint {.cdecl.} =
  ## Serve the earlier Lua bundle during native activation using the same survey decisions.
  var slabs: Table[TerrainCell, bool]
  var row = 1
  while L.geti(4, row) == TTABLE:
    let position = L.surveyPosition(-1)
    if position.isSome:
      slabs[position.get()] = L.textField(-1, "slabType") == "bottom" and L.provenFalse(-1, "waterlogged")
    L.pop()
    inc row
  L.pop()
  let plan = L.plan(1)
  let expected = if L.toBool(7): expectedBuilding(plan, L.surveyFurniture(5), L.surveyLabels(6))
    else: default(Table[TerrainCell, string])
  let found = surveyBuilding(plan, L.readSparseCells(2), L.readSparseCells(3), expected, slabs)
  if found.state == siteClear:
    L.pushnil()
    return 1
  L.pushstring(surveyProblem(found))
  if found.state == needsSlabObservation:
    let (x, y, z) = found.position
    L.pushinteger(x)
    L.pushinteger(y)
    L.pushinteger(z)
    return 4
  1

proc registerBuildingSurvey*(L: PState) =
  ## Expose the transient survey state and the actor's physical observation boundary.
  L.register("nativeBeginBuildingSurvey", luaBeginBuildingSurvey)
  L.register("nativeNextBuildingSurvey", luaNextBuildingSurvey)
  L.register("nativeRecordBuildingFloor", luaRecordBuildingFloor)
  L.register("nativeSurveyBuilding", luaSurveyBuilding)
