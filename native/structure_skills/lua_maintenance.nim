## Connect the typed repair assessment to existing inspection and placement calls.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ../terrain_skills/lua_box,
  ./[lua_plan, maintenance, survey]

proc furnishings(L: PState, index: cint): seq[FurnishedCell] =
  var row = 1
  while L.geti(index, row) == TTABLE:
    let at = L.absIndex(-1)
    result.add FurnishedCell(x: L.intField(at, "x").get(), y: L.intField(at, "y").get(),
      z: L.intField(at, "z").get(), item: L.textField(at, "item"))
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

proc registerBuildingMaintenance*(L: PState) =
  L.register("nativeMaintenanceSignature", luaMaintenanceSignature)
  L.register("nativeMaintenanceDoorEdits", luaMaintenanceDoorEdits)
  L.register("nativeBuildingAssessment", luaBuildingAssessment)
  L.register("nativeMergeBuildingBaseline", luaMergeBuildingBaseline)
