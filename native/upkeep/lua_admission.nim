## Present native upkeep admission over the actual observations consumed by Lua.

import
  std/[options, tables],
  ../[lua53, lua_fields, upkeep],
  ./stock_read

proc observed(L: PState): UpkeepObservations =
  ## Missing stock is unknown; explicit observational booleans use their actual value.
  for key, field in result.fieldPairs:
    when field is Option[int]: field = L.intField(1, key.cstring)
    elif field is int: field = L.intField(1, key.cstring).get(0)
    elif field is bool: field = L.boolField(1, key.cstring)

proc luaCaneWorkReady(L: PState): cint {.cdecl.} =
  let retry = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  L.pushbool(caneWorkReady(L.toInt(1).int, retry))
  1

proc luaCharcoalShortfall(L: PState): cint {.cdecl.} =
  L.pushinteger(charcoalShortfall(L.observed()))
  1

proc luaFoodReserveMet(L: PState): cint {.cdecl.} =
  let ordinary = if L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
  L.pushbool(foodReserveMet(ordinary, L.toNumber(2), L.toNumber(3)))
  1

proc luaAvailableUpkeep(L: PState): cint {.cdecl.} =
  L.pushRecord(availableChores(L.observed()))
  1

proc luaUpkeepStock(L: PState): cint {.cdecl.} =
  var counts: seq[LoadedItemCount]
  if L.kind(1) == TTABLE:
    L.pushnil()
    while L.next(1) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
        counts.add LoadedItemCount(item: L.toString(-2), count: L.intField(L.gettop(), "count").get(0))
      L.pop()
  L.pushRecord(upkeepStock(counts))
  1

proc luaUpkeepMetalStock(L: PState): cint {.cdecl.} =
  var stock: seq[MetalStock]
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      let item = L.toString(-2)
      var row = MetalStock(item: item, carried: L.toInt(-1).int,
        reserved: L.intField(3, item.cstring).get(0))
      if L.getfield(1, item.cstring) == TTABLE: row.stored = L.intField(L.gettop(), "count").get(0)
      L.pop()
      stock.add row
    L.pop()
  var input: LoadedItemCount
  if L.kind(4) == TTABLE and L.provenFalse(4, "custom"):
    input = LoadedItemCount(item: L.textField(4, "item"), count: L.intField(4, "count").get(0))
  L.pushinteger(usableMetalStock(stock, input))
  1

proc offeredChores(L: PState): Table[string, bool] =
  if L.kind(1) != TTABLE:
    raise newException(ValueError, "the available chores must be a table")
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING and L.toBool(-1): result[L.toString(-2)] = true
    L.pop()

proc luaRoutineChore(L: PState): cint {.cdecl.} =
  let next = nextRoutineChore(L.offeredChores())
  if next == "": L.pushnil() else: L.pushstring(next)
  1

proc luaUrgentChore(L: PState): cint {.cdecl.} =
  let next = nextUrgentChore(L.offeredChores(), L.toBool(2), L.toBool(3))
  if next == "": L.pushnil() else: L.pushstring(next)
  1

proc luaResourceKey(L: PState): cint {.cdecl.} =
  if L.kind(1) == TSTRING: L.pushstring(resourceKey(L.toString(1)))
  elif L.kind(1) <= TNIL: L.pushnil()
  else: L.pushvalue(1)
  1

proc registerUpkeepAdmission*(L: PState) =
  L.register("nativeCaneWorkReady", luaCaneWorkReady)
  L.register("nativeCharcoalShortfall", luaCharcoalShortfall)
  L.register("nativeFoodReserveMet", luaFoodReserveMet)
  L.register("nativeAvailableUpkeep", luaAvailableUpkeep)
  L.register("nativeUpkeepStock", luaUpkeepStock)
  L.register("nativeUpkeepMetalStock", luaUpkeepMetalStock)
  L.register("chooseHomesteadChore", luaRoutineChore)
  L.register("nativeUrgentChore", luaUrgentChore)
  L.register("nativeUpkeepResourceKey", luaResourceKey)
