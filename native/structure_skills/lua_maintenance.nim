## Connect the typed repair assessment to existing inspection and placement calls.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ../terrain_skills/lua_box,
  ./[building, lua_plan, maintenance, survey]

proc truthy(L: PState, index: cint, field: cstring): bool =
  discard L.getfield(index, field)
  result = L.toBool(-1)
  L.pop()

proc furnishings(L: PState, index: cint): seq[FurnishedCell] =
  var row = 1
  while L.geti(index, row) == TTABLE:
    let at = L.absIndex(-1)
    result.add FurnishedCell(x: L.intField(at, "x").get(), y: L.intField(at, "y").get(),
      z: L.intField(at, "z").get(), item: L.textField(at, "item"), hasLabel: L.truthy(at, "category"))
    L.pop()
    inc row
  L.pop()

proc stringMapField(L: PState, index: cint, field: cstring): Table[string, string] =
  if L.getfield(index, field) == TTABLE:
    let map = L.absIndex(-1)
    L.pushnil()
    while L.next(map) != 0:
      result[L.toString(-2)] = L.toString(-1)
      L.pop()
  L.pop()

proc baseline(L: PState, index: cint, tick: int): Option[BuildingBaseline] =
  if L.kind(index) != TTABLE: return none(BuildingBaseline)
  some(BuildingBaseline(plan: L.textField(index, "plan"), cells: L.textField(index, "cells"),
    furniture: L.stringMapField(index, "furniture"), door: L.boolField(index, "door"),
    since: L.intField(index, "since").get(tick)))

proc luaMaintenanceSignature(L: PState): cint {.cdecl.} =
  L.pushstring(L.plan(1).planSignature())
  1

proc luaMaintenanceDoorEdits(L: PState): cint {.cdecl.} =
  L.pushbool(L.plan(1).doorEdited(L.readSparseCells(2)))
  1

proc luaBuildingAssessment(L: PState): cint {.cdecl.} =
  ## Map repair indices back to the original furniture records in the caller.
  L.pushRecord(assessBuilding(L.plan(1), L.readSparseCells(2), L.readSparseCells(5),
    L.furnishings(3), L.baseline(4, 0)))
  1

proc luaMergeBuildingBaseline(L: PState): cint {.cdecl.} =
  ## Persist only the supported saved fields, using the current inspection time.
  var observed: seq[bool]
  if L.getfield(3, "observed") == TTABLE:
    let rows = L.absIndex(-1)
    var row = 1
    while L.geti(rows, row) == TBOOLEAN:
      observed.add L.toBool(-1)
      L.pop()
      inc row
    L.pop()
  L.pop()
  let knownDoor = L.boolField(3, "doorPresent") and not L.boolField(3, "doorEdited")
  let tick = L.toInt(4).int
  L.pushRecord(mergeBuildingBaseline(L.toString(1), L.baseline(2, tick), observed,
    L.stringMapField(3, "observedFurniture"), knownDoor, tick, L.toInt(5).int))
  1

proc maintainedBuilding(L: PState, index: cint, id: string): MaintainedBuilding =
  result.id = id
  if L.kind(index) != TTABLE: return
  result.state = L.textField(index, "state")
  result.observed = L.truthy(index, "observed")
  result.hasPlan = L.truthy(index, "plan")
  result.hasEntrance = L.truthy(index, "entrance")

proc luaMaintainedBuilding(L: PState): cint {.cdecl.} =
  L.pushbool(L.maintainedBuilding(2, L.toString(1)).maintainedBuilding(L.toBool(3)))
  1

proc maintenanceFlag(L: PState, field: cstring, id: string): bool =
  if L.getfield(3, field) == TTABLE: result = L.truthy(L.gettop(), id.cstring)
  L.pop()

proc luaBuildingMaintenanceDue(L: PState): cint {.cdecl.} =
  var
    entries: seq[MaintainedBuilding]
    row = 1
  while L.geti(1, row) == TSTRING:
    let id = L.toString(-1)
    L.pop()
    discard L.getfield(2, id.cstring)
    var entry = L.maintainedBuilding(L.gettop(), id)
    L.pop()
    entry.pending = L.maintenanceFlag("pending", id)
    entry.blocked = L.maintenanceFlag("review", id)
    if L.getfield(3, "inspected") == TTABLE:
      if L.getfield(-1, id.cstring) == TNUMBER: entry.inspected = some(L.toNumber(-1))
      L.pop()
    L.pop()
    entries.add entry
    inc row
  L.pop()
  L.pushRecord(maintenanceDue(entries, L.toBool(4), L.toNumber(5)))
  1

proc repairCells(L: PState, index: cint, limit: int): seq[BlueprintCell] =
  for row in 1..limit:
    if L.geti(index, row) != TTABLE:
      L.pop()
      break
    let at = L.gettop()
    let floor = if L.getfield(at, "floor") == TBOOLEAN: some(L.toBool(-1)) else: none(bool)
    L.pop()
    result.add BlueprintCell(x: L.intField(at, "x").get(), y: L.intField(at, "y").get(),
      z: L.intField(at, "z").get(), item: L.textField(at, "item"), floor: floor)
    L.pop()

proc luaBuildingRepairCells(L: PState): cint {.cdecl.} =
  L.pushRecord(L.repairCells(1, RepairsPerPass))
  1

proc luaBuildingRepairTargets(L: PState): cint {.cdecl.} =
  L.pushRecord(buildingRepairTargets(L.repairCells(1, RepairsPerPass), L.readSparseCells(2), L.readSparseCells(3)))
  1

proc luaBuildingRepairMaterials(L: PState): cint {.cdecl.} =
  L.pushRecord(repairMaterials(L.plan(1), L.repairCells(2, RepairsPerPass), L.furnishings(3)))
  1

proc luaBuildingRepairPlankTarget(L: PState): cint {.cdecl.} =
  let need = RepairMaterials(plankCells: L.intField(1, "plankCells").get(0), high: L.boolField(1, "high"))
  L.pushinteger(repairPlankTarget(need, L.furnishings(2), L.toInt(3).int, L.toInt(4).int,
    L.toInt(5).int, L.toInt(6).int))
  1

proc registerBuildingMaintenance*(L: PState) =
  L.register("nativeMaintenanceSignature", luaMaintenanceSignature)
  L.register("nativeMaintenanceDoorEdits", luaMaintenanceDoorEdits)
  L.register("nativeBuildingAssessment", luaBuildingAssessment)
  L.register("nativeMergeBuildingBaseline", luaMergeBuildingBaseline)
  L.register("nativeMaintainedBuilding", luaMaintainedBuilding)
  L.register("nativeBuildingMaintenanceDue", luaBuildingMaintenanceDue)
  L.register("nativeBuildingRepairCells", luaBuildingRepairCells)
  L.register("nativeBuildingRepairTargets", luaBuildingRepairTargets)
  L.register("nativeBuildingRepairMaterials", luaBuildingRepairMaterials)
  L.register("nativeBuildingRepairPlankTarget", luaBuildingRepairPlankTarget)
