## Present the inventory-derived timber plan without changing the saved receipt format.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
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

proc registerWorksiteTimber*(L: PState) =
  L.register("nativePlanWorksiteTimber", luaPlanWorksiteTimber)
