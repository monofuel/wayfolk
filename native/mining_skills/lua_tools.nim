## Read exact harvest options and pending recipe targets from each actor.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ./tools

proc luaHarvestItems(L: PState): seq[string] =
  ## Keep the Minecraft harvest list's original fallback order.
  if L.kind(1) != TTABLE: return
  var row = 1
  while L.geti(1, row) == TSTRING:
    result.add L.toString(-1)
    L.pop()
    inc row
  L.pop()

proc luaMiningOptions(L: PState): cint {.cdecl.} =
  ## Present actual alternatives in existing stocked and crafting preference order.
  var upkeep: Table[string, bool]
  if L.kind(2) == TTABLE:
    L.pushnil()
    while L.next(2) != 0:
      if L.kind(-2) == TSTRING: upkeep[L.toString(-2)] = L.toBool(-1)
      L.pop()
  L.pushRecord(miningToolOptions(L.luaHarvestItems(), upkeep))
  1

proc luaPilotMiningTool(L: PState): cint {.cdecl.} =
  ## Use only current ordinary inventory and the retained recipe's target.
  var carried, pending: Table[string, int]
  let harvest = L.luaHarvestItems()
  for item in harvest:
    let name = item.cstring
    carried[item] = L.intField(2, name).get(0)
    if L.kind(3) == TTABLE:
      if L.getfield(3, name) == TTABLE:
        let target = L.intField(L.absIndex(-1), "target")
        if target.isSome: pending[item] = target.get()
      L.pop()
  L.pushRecord(pilotMiningTool(harvest, carried, pending, L.toString(4)))
  1

proc registerMiningTools*(L: PState) =
  ## Bind the typed plans while each player host obtains the selected actual tool.
  L.register("nativeMiningOptions", luaMiningOptions)
  L.register("nativePilotMiningTool", luaPilotMiningTool)
