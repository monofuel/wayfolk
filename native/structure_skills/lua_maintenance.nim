## Connect the typed repair assessment to existing inspection and placement calls.

import
  std/[options, strutils, tables],
  ../[lua53, lua_fields, lua_values],
  ../crafting_skills/materials,
  ../storage_skills/lua_supply,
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

proc luaMaintainedIds(L: PState): cint {.cdecl.} =
  var requested: seq[string]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-1) == TTABLE and L.truthy(L.gettop(), "requestedStorage"):
      requested.add L.toString(-2)
    L.pop()
  L.pushRecord(maintenanceIds(requested))
  1

proc buildingMaintenanceStatus(L: PState, id: string, entry: cint): BuildingMaintenanceStatus =
  result = BuildingMaintenanceStatus(id: id, purpose: L.optionalTextField(entry, "purpose"),
    state: L.optionalTextField(entry, "state"), maintained: L.maintainedBuilding(entry, id).maintainedBuilding(L.toBool(7)),
    overflow: L.intField(6, id.cstring).get(0))
  if L.getfield(4, id.cstring) == TTABLE:
    let savedSignature = L.textField(L.gettop(), "plan")
    if L.getfield(entry, "plan") == TTABLE:
      result.baseline = L.plan(L.gettop()).planSignature() == savedSignature
      result.staleBaseline = not result.baseline
    L.pop()
  L.pop()
  if L.getfield(3, "review") == TTABLE:
    if L.getfield(-1, id.cstring) == TTABLE:
      result.review = L.optionalTextField(L.gettop(), "reason")
    L.pop()
  L.pop()
  if L.getfield(3, "pending") == TTABLE:
    if L.getfield(-1, id.cstring) == TTABLE:
      let pending = L.gettop()
      result.pending = some(PendingBuildingRepairs(cells: L.intField(pending, "cells").get(0),
        furniture: L.intField(pending, "furniture").get(0), door: L.boolField(pending, "door")))
    L.pop()
  L.pop()
  if L.getfield(3, "inspected") == TTABLE: result.inspected = L.intField(L.gettop(), id.cstring)
  L.pop()

proc luaBuildingMaintenanceStatus(L: PState): cint {.cdecl.} =
  ## Join existing inspection records by building without observing or modifying the world.
  var
    statuses: seq[BuildingMaintenanceStatus]
    humanEdits: CountTable[string]
    row = 1
  L.pushnil()
  while L.next(5) != 0:
    humanEdits.inc L.toString(-1).split('|', maxsplit = 1)[0]
    L.pop()
  while L.geti(1, row) == TSTRING:
    let id = L.toString(-1)
    L.pop()
    if L.getfield(2, id.cstring) == TTABLE:
      var status = L.buildingMaintenanceStatus(id, L.gettop())
      status.humanEdits = humanEdits.getOrDefault(id)
      statuses.add status
    L.pop()
    inc row
  L.pop()
  L.pushRecord(statuses)
  1

proc luaBuildingMaintenanceReview(L: PState): cint {.cdecl.} =
  L.pushRecord(maintenanceReview(L.toInt(1).int, L.toInt(2).int, L.toBool(3), L.toInt(4).int))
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

proc luaBuildingInspectionSummary(L: PState): cint {.cdecl.} =
  var report = BuildingAssessment(baseline: L.boolField(1, "baseline"), door: L.boolField(1, "door"),
    doorPresent: L.boolField(1, "doorPresent"), total: L.intField(1, "total").get(0),
    present: L.intField(1, "present").get(0), openings: L.intField(1, "openings").get(0),
    human: L.intField(1, "human").get(0), foreign: L.intField(1, "foreign").get(0),
    unclaimed: L.intField(1, "unclaimed").get(0))
  discard L.getfield(1, "cells")
  let cells = L.gettop()
  report.cells = L.repairCells(cells, L.rawLen(cells).int)
  L.pop()
  L.pushRecord(inspectionSummary(report, L.furnishings(2), L.toInt(3).int))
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

proc luaPlanBuildingRepairSupplies(L: PState): cint {.cdecl.} =
  ## Expose the original repair's ordered supply actions without changing its cells.
  L.pushRecord(repairSupplyPlan(L.plan(1), L.repairCells(2, RepairsPerPass), L.toBool(3), L.furnishings(4)))
  1

proc luaBuildingRepairLabelShortfall(L: PState): cint {.cdecl.} =
  ## Use the actor's observed label count for the existing best-effort fetch.
  L.pushinteger(repairLabelShortfall(L.intField(1, "labels").get(0), L.toInt(2).int))
  1

proc luaBuildingRepairStockReceipt(L: PState): cint {.cdecl.} =
  ## Read the observed ordinary withdrawal while retaining the next exact recipe request.
  let
    kind = if L.textField(1, "kind") == "repairDoorStock": repairDoorStock else: repairWallStock
    action = RepairSupplyAction(kind: kind, item: L.textField(1, "item"), count: L.intField(1, "count").get(0))
    failure = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  L.pushRecord(repairSupplyReceipt(action, L.toString(2), L.retainedMaterialSupply(3), L.materialCount(4), failure))
  1

proc luaBuildingRepairJoinery(L: PState): cint {.cdecl.} =
  ## Derive the combined timber target and the hold that a door recipe cannot consume.
  var recipe: Option[MaterialRecipeWork]
  if L.kind(3) == TTABLE:
    recipe = some(MaterialRecipeWork(item: L.textField(3, "item"), ingredient: L.textField(3, "ingredient"),
      count: L.intField(3, "count").get(0), units: L.intField(3, "units").get(0)))
  var work = RepairSupplyPlan(door: L.textField(1, "door"), planks: L.textField(1, "planks"), log: L.textField(1, "log"))
  if L.getfield(1, "need") == TTABLE:
    work.need = RepairMaterials(shell: L.textField(-1, "shell"), plankCells: L.intField(-1, "plankCells").get(0),
      high: L.boolField(-1, "high"))
  L.pop()
  L.pushRecord(repairJoinery(work, L.furnishings(2), recipe, L.toInt(4).int, L.toInt(5).int, L.toInt(6).int))
  1

proc luaConfirmBuildingRepairDoor(L: PState): cint {.cdecl.} =
  ## Check stock above the retained hold before returning the crafted door to maintenance.
  L.pushRecord(confirmRepairDoor(L.retainedMaterialSupply(1), L.toString(2), L.materialCount(3), L.materialCount(4)))
  1

proc registerBuildingMaintenance*(L: PState) =
  L.register("nativeMaintenanceSignature", luaMaintenanceSignature)
  L.register("nativeMaintenanceDoorEdits", luaMaintenanceDoorEdits)
  L.register("nativeBuildingAssessment", luaBuildingAssessment)
  L.register("nativeMergeBuildingBaseline", luaMergeBuildingBaseline)
  L.register("nativeMaintainedBuilding", luaMaintainedBuilding)
  L.register("nativeMaintainedIds", luaMaintainedIds)
  L.register("nativeBuildingMaintenanceStatus", luaBuildingMaintenanceStatus)
  L.register("nativeBuildingMaintenanceReview", luaBuildingMaintenanceReview)
  L.register("nativeBuildingInspectionSummary", luaBuildingInspectionSummary)
  L.register("nativeBuildingMaintenanceDue", luaBuildingMaintenanceDue)
  L.register("nativeBuildingRepairCells", luaBuildingRepairCells)
  L.register("nativeBuildingRepairTargets", luaBuildingRepairTargets)
  L.register("nativeBuildingRepairMaterials", luaBuildingRepairMaterials)
  L.register("nativeBuildingRepairPlankTarget", luaBuildingRepairPlankTarget)
  L.register("nativePlanBuildingRepairSupplies", luaPlanBuildingRepairSupplies)
  L.register("nativeBuildingRepairLabelShortfall", luaBuildingRepairLabelShortfall)
  L.register("nativeBuildingRepairStockReceipt", luaBuildingRepairStockReceipt)
  L.register("nativeBuildingRepairJoinery", luaBuildingRepairJoinery)
  L.register("nativeConfirmBuildingRepairDoor", luaConfirmBuildingRepairDoor)
