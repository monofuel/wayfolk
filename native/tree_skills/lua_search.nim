## Decode observed log coordinates and per-trip search receipts.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields, terrain_skills, tree_skills],
  ./[lua_crown, search]

proc observedLogs(L: PState, rows: cint): seq[TreeCell] =
  var index = 1
  while L.geti(rows, index) == TTABLE:
    result.add L.cellAt(-1)
    L.pop()
    inc index
  L.pop()

proc checkedColumns(L: PState, index: cint): HashSet[string] =
  if L.kind(index) != TTABLE: return
  L.pushnil()
  while L.next(index) != 0:
    if L.toBool(-1): result.incl L.toString(-2)
    L.pop()

proc luaWoodSearchColumns(L: PState): cint {.cdecl.} =
  var
    skipped: Table[string, int]
    grown: Table[string, string]
    unsupplied: HashSet[string]
  L.pushnil()
  while L.next(2) != 0:
    skipped[L.toString(-2)] = L.toInt(-1).int
    L.pop()
  L.pushnil()
  while L.next(3) != 0:
    grown[L.toString(-2)] = L.toString(-1)
    L.pop()
  L.pushnil()
  while L.next(4) != 0:
    if L.toBool(-1): unsupplied.incl L.toString(-2)
    L.pop()
  L.pushRecord(woodSearchColumns(L.observedLogs(1), skipped, grown, unsupplied,
    L.toString(5), L.toInt(6).int))
  1

proc luaRecipeTimberColumns(L: PState): cint {.cdecl.} =
  L.pushRecord(recipeTimberColumns(L.observedLogs(1), L.checkedColumns(2)))
  1

proc luaWoodSearchViewpoint(L: PState): cint {.cdecl.} =
  proc position(index: cint): WoodViewpoint =
    WoodViewpoint(x: L.numberField(index, "x"), z: L.numberField(index, "z"))
  let anchor = if L.kind(3) == TTABLE: some(position(3)) else: none(WoodViewpoint)
  L.pushRecord(woodSearchViewpoint(L.observedLogs(1), position(2), anchor, L.toInt(4).int))
  1

proc luaWoodTripDeficit(L: PState): cint {.cdecl.} =
  L.pushinteger(woodTripDeficit(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaWoodPass(L: PState): cint {.cdecl.} =
  let retained = if L.kind(1) == TTABLE:
    WoodPass(id: L.textField(1, "id"), at: L.intField(1, "at").get(0))
  else: WoodPass()
  L.pushRecord(woodPass(retained, L.toString(2), L.toString(3), L.toInt(4).int))
  1

proc luaClientTreeColumns(L: PState): cint {.cdecl.} =
  let origin = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  L.pushRecord(clientTreeColumns(L.observedLogs(1), L.checkedColumns(2), origin, L.toNumber(4), L.toNumber(5)))
  1

proc luaNearbyTreeFoliage(L: PState): cint {.cdecl.} =
  L.pushbool(nearbyTreeFoliage(L.cellAt(1), L.observedLogs(2)))
  1

proc registerWoodSearch*(L: PState) =
  ## Use live route and collection adapters for the returned actions.
  L.register("nativeWoodSearchColumns", luaWoodSearchColumns)
  L.register("nativeRecipeTimberColumns", luaRecipeTimberColumns)
  L.register("nativeWoodSearchViewpoint", luaWoodSearchViewpoint)
  L.register("nativeWoodTripDeficit", luaWoodTripDeficit)
  L.register("nativeWoodPass", luaWoodPass)
  L.register("nativeClientTreeColumns", luaClientTreeColumns)
  L.register("nativeNearbyTreeFoliage", luaNearbyTreeFoliage)
