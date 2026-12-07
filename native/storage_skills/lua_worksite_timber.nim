## Present the inventory-derived timber plan without changing the saved receipt format.

import
  std/options,
  ../[lua53, lua_fields, lua_values, storage_skills],
  ../observations/queries,
  ./[physical_chests, worksite_timber]

proc readTimberStock(L: PState, row: cint): TimberStock =
  result = TimberStock(item: L.textField(row, "item"), carried: L.intField(row, "carried").get(0),
    reserved: L.intField(row, "reserved").get(0))
  if L.getfield(row, "sources") == TTABLE:
    let entries = L.gettop()
    var index = 1
    while L.geti(entries, index) == TTABLE:
      let (x, y, z, count) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"), L.intField(-1, "count"))
      if x.isSome and y.isSome and z.isSome and count.isSome:
        result.sources.add TimberSource(x: x.get(), y: y.get(), z: z.get(), count: count.get())
      L.pop()
      inc index
    L.pop()
  L.pop()

proc luaPlanWorksiteTimber(L: PState): cint {.cdecl.} =
  let room = L.readChestRoom(2)
  if room.isNone:
    L.pushnil()
    return 1
  let target = BlockPosition(x: L.intField(1, "x").get(), y: L.intField(1, "y").get(), z: L.intField(1, "z").get())
  var stocks: seq[TimberStock]
  var row = 1
  while L.geti(3, row) == TTABLE:
    stocks.add L.readTimberStock(L.absIndex(-1))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(planWorksiteTimber(target, room.get(), stocks, L.toInt(4).int))
  1

proc luaWorksiteWithdrawal(L: PState): cint {.cdecl.} =
  ## Select an ordinary slot from the freshly reached source container.
  var stock: seq[OrdinaryStockSlot]
  if L.kind(1) == TTABLE and L.textField(1, "block") in ["chest", "trapped_chest"]:
    if L.getfield(1, "items") == TTABLE: stock = L.readOrdinaryStock(L.absIndex(-1))
    L.pop()
  L.pushRecord(worksiteWithdrawal(stock, L.textField(2, "item"), L.intField(2, "count").get(0),
    L.intField(2, "slot"), L.toBool(3)))
  1

proc luaWorksiteSourceIssue(L: PState): cint {.cdecl.} =
  ## Preserve the observed peer and recheck exactly the saved quantity and slot.
  var
    observed = false
    confirmed = false
  if L.kind(2) == TTABLE:
    if L.getfield(2, "items") == TTABLE:
      observed = true
      let planned = OrdinaryWithdrawal(slot: L.intField(3, "slot").get(-1), count: L.toInt(4).int)
      let item = L.textField(3, "item")
      for stack in L.readOrdinaryStock(L.absIndex(-1)):
        if confirmsWithdrawalSlot(stack, item, planned):
          confirmed = true
          break
    L.pop()
  discard L.getfield(3, "target")
  let target = L.observedPosition(-1)
  L.pop()
  let issue = worksiteSourceIssue(observed, L.observedChestPeer(1),
    L.observedChestPeer(2), target, L.toBool(5), confirmed)
  if issue == "": L.pushnil()
  else: L.pushstring(issue)
  1

proc registerWorksiteTimber*(L: PState) =
  L.register("nativePlanWorksiteTimber", luaPlanWorksiteTimber)
  L.register("nativeWorksiteWithdrawal", luaWorksiteWithdrawal)
  L.register("nativeWorksiteSourceIssue", luaWorksiteSourceIssue)
