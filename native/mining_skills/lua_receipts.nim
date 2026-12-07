## Carry confirmed inventory, pickup, and transfer observations into the ore ledger.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ./[receipts, resource_trip]

proc mineCounts(L: PState, index: cint): MineCounts =
  ## An absent map in an older saved request means no recorded quantity.
  if L.kind(index) != TTABLE: return
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) != TSTRING:
      raise newException(LuaError, "expected an ore item name")
    result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

proc countField(L: PState, index: cint, name: cstring): MineCounts =
  ## Read one independent ledger map without translating the full saved request.
  discard L.getfield(index, name)
  result = L.mineCounts(L.absIndex(-1))
  L.pop()

proc miningStock(L: PState, index: cint): MiningStock =
  ## Decode the stock currently bound to this request.
  MiningStock(original: L.countField(index, "original"), preexisting: L.countField(index, "preexisting"),
    mined: L.countField(index, "yield"), stored: L.countField(index, "stored"), lost: L.countField(index, "lost"))

proc luaMiningProgress(L: PState): cint {.cdecl.} =
  ## Preserve the user's unit of work as blocks or as collected items.
  let amount = if L.textField(1, "unit") == "blocks": L.intField(1, "minedBlocks").get(0)
    else: L.countField(1, "yield").getOrDefault(L.textField(1, "item"))
  L.pushinteger(amount)
  1

proc luaMiningOwed(L: PState): cint {.cdecl.} =
  ## Count only confirmed mined stock left to deliver.
  let stock = MiningStock(mined: L.countField(1, "yield"), stored: L.countField(1, "stored"))
  L.pushinteger(stock.owed(L.toString(2)))
  1

proc luaMiningStartingStock(L: PState): cint {.cdecl.} =
  ## Record only the first physically observed baseline for each mined item.
  L.pushRecord(accountStartingStock(L.miningStock(1), L.mineCounts(2)))
  1

proc luaMiningIncidentalStock(L: PState): cint {.cdecl.} =
  ## Retain ordinary pickups which took place before the ore swing.
  L.pushRecord(accountIncidentalStock(L.miningStock(1), L.mineCounts(2)))
  1

proc luaReconcileMiningCarry(L: PState): cint {.cdecl.} =
  ## Decide which untransferred mined stock the actor no longer carries.
  L.pushRecord(reconcileMiningCarry(L.miningStock(1), L.mineCounts(2)))
  1

proc luaMiningDropCounts(L: PState): cint {.cdecl.} =
  ## Count the matching item entities within the observed pickup area.
  var
    wanted: Table[string, bool]
    drops: seq[MiningDrop]
    row = 1
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-2) == TSTRING: wanted[L.toString(-2)] = L.toBool(-1)
    L.pop()
  while L.geti(3, row) == TTABLE:
    let index = L.absIndex(-1)
    drops.add MiningDrop(x: L.numberField(index, "x"), z: L.numberField(index, "z"),
      item: L.textField(index, "item"), count: L.intField(index, "count").get(0))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(nearbyMiningDrops(L.intField(1, "x").get(), L.intField(1, "z").get(), wanted, drops))
  1

proc luaMiningPickupWork(L: PState): cint {.cdecl.} =
  let observed = if L.kind(2) == TTABLE: L.optionalTextField(2, "block") else: none(string)
  L.pushRecord(miningPickupWork(L.textField(1, "phase") == "preexisting", L.boolField(1, "broken"),
    L.textField(1, "block"), observed))
  1

proc luaPickupGroundState(L: PState): cint {.cdecl.} =
  L.pushRecord(pickupGroundState(L.mineCounts(1), L.toBool(2)))
  1

proc luaConfirmResourcePickup(L: PState): cint {.cdecl.} =
  let
    before = if L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
    carried = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  L.pushRecord(confirmResourcePickup(before, carried, L.mineCounts(3), L.toBool(4), L.toInt(5).int))
  1

proc luaMiningPickupUpdate(L: PState): cint {.cdecl.} =
  ## Read typed balances from the exact open receipt and return its persisted update.
  let
    pickup = MiningPickup(preexisting: L.textField(1, "phase") == "preexisting",
      baseline: L.countField(1, "baseline"), totalBaseline: L.countField(1, "totalBaseline"),
      expected: L.countField(1, "expected"))
    cell = MinedCell(x: L.intField(1, "x").get(), y: L.intField(1, "y").get(), z: L.intField(1, "z").get(),
      `block`: L.textField(1, "block"), tool: L.optionalTextField(1, "tool"))
  L.pushRecord(miningPickupUpdate(pickup, L.mineCounts(2), L.mineCounts(3), L.mineCounts(4),
    L.mineCounts(5), L.toBool(6), cell, L.toInt(7).int, L.toInt(8).int))
  1

proc luaResourceTripAction(L: PState): cint {.cdecl.} =
  ## Choose a retained trip action without renewing its search or job identity.
  var state = ResourceTripState(finishing: L.toBool(2), sameJob: L.toBool(3))
  if L.kind(1) == TTABLE:
    state.exists = true
    state.returned = L.boolField(1, "returned")
    state.exhausted = L.boolField(1, "exhausted")
  L.pushRecord(resourceTripAction(state))
  1

proc resourceFeet(L: PState, index: cint): Feet =
  ## Read one actual or persisted feet position.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaResourceReturnReached(L: PState): cint {.cdecl.} =
  ## Require a grounded arrival at the saved material origin.
  L.pushbool(L.boolField(1, "onGround") and resourcePositionNear(L.resourceFeet(1), L.resourceFeet(2), 0.3))
  1

proc luaResourceSourceReentry(L: PState): cint {.cdecl.} =
  ## Read the original source only while additional extraction is still owed.
  L.pushbool(resourceSourceReentry(L.toBool(1), L.intField(2, "harvested").get(0),
    L.intField(2, "count").get(), L.resourceFeet(3), L.resourceFeet(4)))
  1

proc registerMiningReceipts*(L: PState) =
  ## Let the actor adapters retain queries and world actions; the ledger is shared.
  L.register("nativeMiningProgress", luaMiningProgress)
  L.register("nativeMiningOwed", luaMiningOwed)
  L.register("nativeMiningStartingStock", luaMiningStartingStock)
  L.register("nativeMiningIncidentalStock", luaMiningIncidentalStock)
  L.register("nativeReconcileMiningCarry", luaReconcileMiningCarry)
  L.register("nativeMiningDropCounts", luaMiningDropCounts)
  L.register("nativePickupGroundState", luaPickupGroundState)
  L.register("nativeConfirmResourcePickup", luaConfirmResourcePickup)
  L.register("nativeResourceTripAction", luaResourceTripAction)
  L.register("nativeResourceReturnReached", luaResourceReturnReached)
  L.register("nativeResourceSourceReentry", luaResourceSourceReentry)
  L.register("nativeMiningPickupWork", luaMiningPickupWork)
  L.register("nativeMiningPickupUpdate", luaMiningPickupUpdate)
