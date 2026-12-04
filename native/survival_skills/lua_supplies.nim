## Read observed stock from the Lua actor and return typed survival decisions.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ./supplies

proc residentSupplies(L: PState): seq[Provision] =
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    result.add Provision(slot: L.intField(row, "slot").get(), count: L.intField(row, "count").get(0),
      nutrition: L.intField(row, "nutrition").get(0), item: L.textField(row, "item"),
      custom: not L.provenFalse(row, "custom"), reserved: L.boolField(row, "reserved"),
      healthy: L.boolField(row, "healthy"))
    L.pop()
    inc index
  L.pop()

proc luaMeals(L: PState): cint {.cdecl.} =
  let deficit = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  let meals = residentSupplies(L).carriedMeals(deficit, L.toBool(3))
  L.pushRecord(meals.slot)
  L.pushinteger(meals.total)
  L.pushRecord(meals.retainMeals(L.toInt(4).int))
  3

proc luaWeapon(L: PState): cint {.cdecl.} =
  L.pushRecord(residentSupplies(L).chooseWeapon())
  1

proc luaArmorOrder(L: PState): cint {.cdecl.} =
  L.pushRecord(residentSupplies(L).armorOrder())
  1

proc registerSurvivalSupplies*(L: PState) =
  L.register("nativeCarriedMeals", luaMeals)
  L.register("nativeSurvivalWeapon", luaWeapon)
  L.register("nativeSurvivalArmorOrder", luaArmorOrder)
