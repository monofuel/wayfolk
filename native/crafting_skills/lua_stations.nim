## Supply current table observations and candidates from the shared Lua action adapter.

import
  std/options,
  ../[lua53, lua_fields],
  ../observations/queries,
  stations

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

proc registerCraftingStations*(L: PState) =
  ## Expose the same station decisions to Wayfarer and the Autopilot client.
  L.register("nativeTableObservation", luaTableObservation)
  L.register("nativeChooseTable", luaChooseTable)
  L.register("nativeAlternateTables", luaAlternateTables)
  L.register("nativeRecoverStation", luaRecoverStation)
  L.register("nativeSettleStation", luaSettleStation)
