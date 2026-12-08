## Supply current table observations and candidates from the shared Lua action adapter.

import
  std/options,
  ../[lua53, lua_fields],
  ../observations/queries,
  ./[lua_wire, stations]

proc tableCell(L: PState, index: cint): Option[BlockPosition] =
  if L.kind(index) != TTABLE: return none(BlockPosition)
  let x = L.intField(index, "x")
  let y = L.intField(index, "y")
  let z = L.intField(index, "z")
  if x.isSome and y.isSome and z.isSome:
    some(BlockPosition(x: x.get(), y: y.get(), z: z.get()))
  else:
    none(BlockPosition)

proc tableCells(L: PState, index: cint): seq[BlockPosition] =
  if L.kind(index) != TTABLE: return
  var item = 1
  while L.geti(index, item) == TTABLE:
    let cell = L.tableCell(-1)
    if cell.isSome: result.add cell.get()
    L.pop()
    inc item
  L.pop()

proc luaTableObservation(L: PState): cint {.cdecl.} =
  let blockName = if L.kind(2) == TSTRING: some(L.toString(2)) else: none(string)
  L.pushRecord(tableObservation(L.tableCell(1), L.tableCell(3), blockName))
  1

proc luaChooseTable(L: PState): cint {.cdecl.} =
  L.pushRecord(chooseTable(L.tableCell(1), L.kind(2) == TNIL, L.tableCells(3)))
  1

proc luaAlternateTables(L: PState): cint {.cdecl.} =
  L.pushRecord(alternateTables(L.tableCell(1), L.tableCells(2)))
  1

proc requestFieldTable(L: PState, index: cint): RequestFieldTable =
  ## Project the request's retained table and receipt without changing their saved shape.
  if L.kind(index) != TTABLE: return
  result.retained = true
  discard L.getfield(index, "position")
  result.placed = L.toBool(-1)
  L.pop()
  discard L.getfield(index, "pending")
  result.pending = L.toBool(-1)
  L.pop()

proc luaPrepareRequestTable(L: PState): cint {.cdecl.} =
  ## Decide whether to try the observed station or keep this output's own field work.
  let ready = if L.kind(5) == TBOOLEAN: some(L.toBool(5)) else: none(bool)
  L.pushRecord(prepareRequestTable(L.toString(1), L.requestFieldTable(2),
    L.toBool(3), L.toBool(4), ready))
  1

proc luaRequestTableRecoveryStep(L: PState): cint {.cdecl.} =
  ## Choose the next step after the current physical preparation pass.
  L.pushRecord(requestTableRecoveryStep(L.requestFieldTable(1), L.toInt(2).int))
  1

proc luaResumeRequestTable(L: PState): cint {.cdecl.} =
  ## Check whether the tool chain owns a pending field table to resume.
  L.pushbool(resumeRequestTable(L.requestFieldTable(1), L.toBool(2)))
  1

proc luaRecoverStation(L: PState): cint {.cdecl.} =
  let before = if L.kind(5) == TNUMBER: L.toInt(5) else: -1
  let carried = if L.kind(6) == TNUMBER: L.toInt(6) else: -1
  L.pushRecord(recoverStation(L.toString(1), L.toString(2), L.toBool(3), L.toBool(4), before, carried))
  1

proc luaSettleStation(L: PState): cint {.cdecl.} =
  ## Commit the matching receipt while keeping the companion, furnace, and client save layouts.
  let fieldFurnace = L.kind(6) == TTABLE
  if fieldFurnace:
    discard L.getfield(6, "station")
    let sameWork = L.rawEqual(1, -1) != 0
    L.pop()
    if not sameWork or L.toString(2) != "furnace":
      L.pushRecord(stationUnconfirmed)
      return 1
  let
    owner = if fieldFurnace: 6.cint else: 1.cint
    member = if fieldFurnace: "furnace".cstring else: "position".cstring
    hasFieldCell = L.getfield(1, "cell") == TTABLE
    fieldCell = L.gettop()
    pendingKind = L.getfield(1, "pending")
    pending = L.gettop()
    settledKind = L.getfield(owner, member)
    target = L.tableCell(3)
    settled = L.tableCell(-1)
    fieldPosition = L.tableCell(fieldCell)
    pendingCell = if pendingKind == TTABLE:
        (if hasFieldCell: fieldPosition else: L.tableCell(pending))
      else: none(BlockPosition)
    before = if pendingKind == TTABLE: L.intField(pending, "before").get(-1) else: -1
    carried = if L.kind(5) == TNUMBER: L.toInt(5) else: -1
  let outcome = if (hasFieldCell and fieldPosition != target) or
      (settledKind != TNIL and settled.isNone) or (pendingKind != TNIL and pendingCell.isNone):
      stationUnconfirmed
    else: settleStation(L.toString(2), L.toString(4), target, settled, pendingCell, before.int64, carried)
  if outcome == stationConfirmed:
    if hasFieldCell: L.pushvalue(fieldCell)
    else: L.pushRecord(target.get())
    L.setfield(owner, member)
    L.pushnil()
    L.setfield(1, "pending")
  L.pushRecord(outcome)
  1

proc luaStationSurveyWindow(L: PState): cint {.cdecl.} =
  ## Bind the native survey to the caller's observed standing position.
  L.pushRecord(stationSurveyWindow(L.numberField(1, "x"), L.numberField(1, "y"), L.numberField(1, "z")))
  1

proc luaStageStation(L: PState): cint {.cdecl.} =
  ## Save the before-count on the actor's own pending layout without changing its chosen site.
  let
    hasFieldCell = L.getfield(1, "cell") == TTABLE
    fixedCell = L.tableCell(-1)
    before = if L.kind(3) == TNUMBER: L.toInt(3) else: -1
    ready = (not hasFieldCell or fixedCell.isSome) and stationPlacementReady(L.tableCell(2), fixedCell, before)
  if ready:
    if hasFieldCell: L.createtable(0, 1)
    else: L.pushvalue(2)
    L.pushinteger(before)
    L.setfield(-2, "before")
    L.setfield(1, "pending")
  L.pushbool(ready)
  1

proc luaStationReserves(L: PState): cint {.cdecl.} =
  ## Return a fresh reservation preserving the request's original ingredient floor.
  L.pushItemMap(stationReserves(L.itemCounts(1), L.itemCounts(2)))
  1

proc registerCraftingStations*(L: PState) =
  ## Expose the same station decisions to Wayfarer and the Autopilot client.
  L.register("nativeTableObservation", luaTableObservation)
  L.register("nativeChooseTable", luaChooseTable)
  L.register("nativeAlternateTables", luaAlternateTables)
  L.register("nativePrepareRequestTable", luaPrepareRequestTable)
  L.register("nativeRequestTableRecoveryStep", luaRequestTableRecoveryStep)
  L.register("nativeResumeRequestTable", luaResumeRequestTable)
  L.register("nativeRecoverStation", luaRecoverStation)
  L.register("nativeSettleStation", luaSettleStation)
  L.register("nativeStationSurveyWindow", luaStationSurveyWindow)
  L.register("nativeStageStation", luaStageStation)
  L.register("nativeStationReserves", luaStationReserves)
