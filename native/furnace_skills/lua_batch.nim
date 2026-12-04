## Read typed smelting state at the Lua boundary and apply verified deltas.

import
  std/options,
  ../[lua53, lua_fields],
  ./batch

proc furnaceBatch(L: PState, index: cint): FurnaceBatch =
  FurnaceBatch(input: L.textField(index, "input"), output: L.textField(index, "output"),
    fuel: L.textField(index, "fuel"), inputRemaining: L.intField(index, "inputRemaining").get(0),
    remaining: L.intField(index, "remaining").get(0), fuelCount: L.intField(index, "fuelCount").get(0),
    fuelRemaining: L.intField(index, "fuelRemaining").get(0), collected: L.intField(index, "collected").get(0))

proc luaSmeltBatchLimit(L: PState): cint {.cdecl.} =
  var limit: Option[int]
  if L.gettop() > 0 and L.kind(1) != TNIL:
    if L.kind(1) != TNUMBER:
      L.pushnil()
      return 1
    try: limit = some(L.toInt(1).int)
    except LuaError:
      L.pushnil()
      return 1
  let count = smeltBatchLimit(limit)
  if count.isSome: L.pushinteger(count.get())
  else: L.pushnil()
  1

proc luaRequestedSmeltBatch(L: PState): cint {.cdecl.} =
  L.pushinteger(requestedSmeltBatch(L.intField(1, "requestedCount"),
    L.intField(1, "delivered").get(0), L.toBool(2)))
  1

proc luaHeldSmeltingStock(L: PState): cint {.cdecl.} =
  let held = if L.kind(1) == TTABLE: heldSmeltingStock(L.furnaceBatch(1), L.toString(2)) else: 0
  L.pushinteger(held)
  1

proc luaReadFieldFurnace(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushRecord(FieldFurnaceRead(problem: "the field furnace inventory is unavailable"))
    return 1
  var stacks: seq[FurnaceStack]
  var index = 1
  while L.geti(2, index) == TTABLE:
    let row = L.gettop()
    stacks.add FurnaceStack(item: L.textField(row, "item"), slot: L.intField(row, "slot").get(-1),
      count: L.intField(row, "count").get(0), ordinary: L.provenFalse(row, "custom"))
    L.pop()
    inc index
  L.pop()
  L.pushRecord(readFieldFurnace(L.furnaceBatch(1), stacks))
  1

proc luaConfirmFurnaceTransfer(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushRecord(FurnaceTransferPatch(problem: "the retained furnace transfer is unavailable"))
    return 1
  if L.getfield(2, "payload") != TTABLE:
    L.pop()
    L.pushRecord(FurnaceTransferPatch(problem: "metal transfer payload is unavailable"))
    return 1
  let payload = L.gettop()
  discard L.getfield(payload, "key")
  let field = L.toBool(-1)
  L.pop()
  let receipt = FurnaceTransfer(operation: L.textField(payload, "operation"), item: L.textField(2, "item"),
    direction: L.textField(2, "direction"), field: field, remaining: L.intField(payload, "remaining").get(0),
    inputRemaining: L.intField(payload, "inputRemaining").get(0), fuelRemaining: L.intField(payload, "fuelRemaining").get(0),
    collected: L.intField(payload, "collected").get(0), delivered: L.intField(payload, "delivered").get(0))
  L.pop()
  L.pushRecord(confirmFurnaceTransfer(L.furnaceBatch(1), receipt, L.toInt(3).int))
  1

proc registerFurnaceBatch*(L: PState) =
  L.register("nativeSmeltBatchLimit", luaSmeltBatchLimit)
  L.register("nativeRequestedSmeltBatch", luaRequestedSmeltBatch)
  L.register("nativeHeldSmeltingStock", luaHeldSmeltingStock)
  L.register("nativeReadFieldFurnace", luaReadFieldFurnace)
  L.register("nativeConfirmFurnaceTransfer", luaConfirmFurnaceTransfer)
