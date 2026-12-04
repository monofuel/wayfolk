## Decode the already identified trunk and present its confirmed cells to Lua.

import
  std/options,
  ../[lua53, lua_fields, lua_values, tree_skills],
  ../terrain_skills/lua_box,
  crown

proc cellAt*(L: PState, idx: cint): TreeCell =
  ## Read the coordinates of a game block observation.
  TreeCell(x: L.intField(idx, "x").get, y: L.intField(idx, "y").get, z: L.intField(idx, "z").get)

proc pushCell*(L: PState, cell: TreeCell) =
  ## Return a selected block cell to the Lua action adapter.
  L.createtable(0, 3)
  L.pushinteger(cell.x)
  L.setfield(-2, "x")
  L.pushinteger(cell.y)
  L.setfield(-2, "y")
  L.pushinteger(cell.z)
  L.setfield(-2, "z")

proc readCrown*(L: PState, idx: cint, defaultHeight = 1): TreeCrown =
  ## Restore the selected footprint and top from either actor's tree state.
  let idx = L.absIndex(idx)
  result.base = L.cellAt(idx)
  let height = L.intField(idx, "height").get(L.intField(idx, "logs").get(defaultHeight))
  result.top = L.intField(idx, "top").get(result.base.y + height - 1)
  if L.getfield(idx, "cells") == TTABLE:
    let columns = L.absIndex(-1)
    L.pushnil()
    while L.next(columns) != 0:
      result.columns.add TrunkColumn(base: L.cellAt(-1), top: L.intField(-1, "top"))
      L.pop()
  L.pop()

proc recordedCrown(L: PState, index: cint, defaultHeight = 1): TreeCrown =
  ## Preserve the single-column shape of older recorded cuts.
  result = L.readCrown(index, defaultHeight)
  if result.columns.len == 0: result.columns.add TrunkColumn(base: result.base)

proc luaTreeProfile(L: PState): cint {.cdecl.} =
  ## Summarize actual independent column caps from either kind of host observation.
  var tree = L.recordedCrown(1)
  if L.kind(2) == TTABLE and not tree.observeCrown(L.readBox(2, 3), L.toString(4)):
    L.pushnil()
  else:
    L.pushRecord(tree.profileCrown())
  1

proc luaTrunkCells(L: PState): cint {.cdecl.} =
  ## Return every candidate cell in the retained trunk, even after visibility changes.
  let cells = L.recordedCrown(1, 6).trunkCells(L.toBool(2))
  L.createtable(cells.len.cint, 0)
  for index, cell in cells:
    L.pushCell(cell)
    L.seti(-2, index + 1)
  1

proc luaTrunkBounds(L: PState): cint {.cdecl.} =
  ## Return exact survey bounds for the accepted rooted columns.
  let (low, high) = L.recordedCrown(1).trunkBounds()
  for coordinate in [low.x, low.y, low.z, high.x, high.y, high.z]:
    L.pushinteger(coordinate)
  6

proc luaRemainingTrunk(L: PState): cint {.cdecl.} =
  ## Confirm the still present logs against the selected columns and caps.
  let logs = L.recordedCrown(1).remainingLogs(L.readBox(2, 3), L.toString(4))
  L.createtable(logs.len.cint, 0)
  for index, log in logs:
    L.pushCell(log.cell)
    L.pushstring(log.blockName)
    L.setfield(-2, "block")
    L.seti(-2, index + 1)
  1

proc registerCrown*(L: PState) =
  ## Expose the same measured trunk profile and cut scope to both actor adapters.
  L.register("nativeTreeProfile", luaTreeProfile)
  L.register("nativeTrunkCells", luaTrunkCells)
  L.register("nativeTrunkBounds", luaTrunkBounds)
  L.register("nativeRemainingTrunk", luaRemainingTrunk)
