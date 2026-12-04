## Bind the ordinary supply reservation calculation to the actor.

import
  std/options,
  ../[lua53, lua_fields],
  ./supply

proc luaMaterialSupply(L: PState): cint {.cdecl.} =
  var previous: MaterialSupply
  if L.kind(4) == TTABLE:
    previous = MaterialSupply(item: L.textField(4, "item"),
      reserved: L.intField(4, "reserved").get(0), held: L.intField(4, "held").get(0))
  L.pushRecord(materialSupply(L.toString(1), L.toInt(2).int, L.toInt(3).int, previous))
  1

proc registerSupply*(L: PState) =
  L.register("nativeMaterialSupply", luaMaterialSupply)
