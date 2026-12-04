## Bind the ordinary supply reservation calculation to the actor.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ./supply

proc luaMaterialSupply(L: PState): cint {.cdecl.} =
  var previous: MaterialSupply
  if L.kind(4) == TTABLE:
    previous = MaterialSupply(item: L.textField(4, "item"),
      reserved: L.intField(4, "reserved").get(0), held: L.intField(4, "held").get(0))
  L.pushRecord(materialSupply(L.toString(1), L.toInt(2).int, L.toInt(3).int, previous))
  1

proc luaMaterialSlotReady(L: PState): cint {.cdecl.} =
  var stacks: seq[MaterialStack]
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    stacks.add MaterialStack(item: L.textField(row, "item"), slot: L.intField(row, "slot").get(-1),
      count: L.intField(row, "count").get(0), plain: L.provenFalse(row, "custom"))
    L.pop()
    inc index
  L.pop()
  L.pushbool(materialSlotReady(stacks, L.textField(2, "item"), L.toInt(3).int,
    L.intField(2, "held").get(0)))
  1

proc registerSupply*(L: PState) =
  L.register("nativeMaterialSupply", luaMaterialSupply)
  L.register("nativeMaterialSlotReady", luaMaterialSlotReady)
