## Bind ordinary supply reservations and interrupted transfers to the actor.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ./[drop_off, lua_recipe_budget, lua_request_reserves, lua_worksite_timber, supply, transfer_recovery, worksite_timber]

proc luaMaterialSupply(L: PState): cint {.cdecl.} =
  var previous: MaterialSupply
  if L.kind(4) == TTABLE:
    previous = MaterialSupply(item: L.textField(4, "item"),
      reserved: L.intField(4, "reserved").get(0), held: L.intField(4, "held").get(0))
  L.pushRecord(materialSupply(L.toString(1), L.toInt(2).int, L.toInt(3).int, previous))
  1

proc readMaterialStacks(L: PState): seq[MaterialStack] =
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    result.add MaterialStack(item: L.textField(row, "item"), slot: L.intField(row, "slot").get(-1),
      count: L.intField(row, "count").get(0), plain: L.provenFalse(row, "custom"))
    L.pop()
    inc index
  L.pop()

proc luaMaterialSlotReady(L: PState): cint {.cdecl.} =
  L.pushbool(materialSlotReady(L.readMaterialStacks(), L.textField(2, "item"), L.toInt(3).int,
    L.intField(2, "held").get(0)))
  1

proc luaOrdinaryInventory(L: PState): cint {.cdecl.} =
  ## Return the carried quantity by item from the current physical slots.
  let counts = L.readMaterialStacks().ordinaryStockCounts()
  L.createtable(0, counts.len.cint)
  for item, count in counts.pairs:
    L.pushinteger(count)
    L.setfield(-2, item.cstring)
  1

proc luaPillarMaterial(L: PState): cint {.cdecl.} =
  ## Choose a usable exact stack from the driver's observations and material holds.
  var allowed: set[0..35]
  for slot in 0..35:
    if L.geti(2, slot) == TBOOLEAN and L.toBool(-1): allowed.incl slot
    L.pop()
  var reserve: Table[string, int]
  L.pushnil()
  while L.next(3) != 0:
    reserve[L.toString(-2)] = L.toInt(-1).int
    L.pop()
  L.pushRecord(ordinaryPillarMaterial(L.readMaterialStacks(), allowed, reserve, L.toBool(4)))
  1

proc luaStockRestock(L: PState): cint {.cdecl.} =
  L.pushRecord(stockRestock(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaStockDepositPlan(L: PState): cint {.cdecl.} =
  var reserves: Table[string, int]
  L.pushnil()
  while L.next(2) != 0:
    reserves[L.toString(-2)] = L.toInt(-1).int
    L.pop()
  let limit = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  L.pushRecord(stockDepositPlan(L.readMaterialStacks(), reserves, limit))
  1

proc luaPreferDepositGroup(L: PState): cint {.cdecl.} =
  ## Keep the loaded chest order inside and outside a designated worksite.
  var preferred, other: seq[int]
  var index = 1
  while L.geti(2, index) == TBOOLEAN:
    if L.toBool(-1): preferred.add index
    else: other.add index
    L.pop()
    inc index
  L.pop()
  preferred.add other
  L.createtable(preferred.len.cint, 0)
  let resultIndex = L.gettop()
  for index, chest in preferred:
    discard L.geti(1, chest)
    L.seti(resultIndex, index + 1)
  1

proc luaDropOffLoads(L: PState): cint {.cdecl.} =
  L.pushRecord(dropOffLoads(L.readMaterialStacks()))
  1

proc luaDropOffStep(L: PState): cint {.cdecl.} =
  let batch = DropOffBalance(count: L.intField(1, "count").get(0),
    baseline: L.intField(1, "baseline").get(0), collected: L.intField(1, "collected").get(0),
    stored: L.intField(1, "stored").get(0))
  L.pushRecord(dropOffStep(batch, L.toInt(2).int))
  1

proc luaDropOffContents(L: PState): cint {.cdecl.} =
  L.pushRecord(dropOffContents(L.readMaterialStacks()))
  1

proc luaStagedTimberDeposit(L: PState): cint {.cdecl.} =
  L.pushRecord(stagedTimberDeposit(L.readMaterialStacks(), L.toString(2), L.toInt(3).int))
  1

proc luaRecoverTransfer(L: PState): cint {.cdecl.} =
  ## Read the saved transfer fields and classify the observed quantity change.
  let receipt = PendingTransfer(direction: L.textField(1, "direction"),
    count: L.intField(1, "count"), beforeHave: L.intField(1, "beforeHave"), confirmed: L.intField(1, "confirmed"),
    expectedMoved: L.intField(1, "exactMoved"))
  L.pushRecord(recoverTransfer(receipt, L.toInt(2).int))
  1

proc luaRecoveryContainer(L: PState): cint {.cdecl.} =
  ## Confirm an actual inventory and match the recorded block when the receipt knows it.
  let hasItems = L.getfield(2, "items") == TTABLE
  L.pop()
  L.pushbool(recoveryContainer(L.textField(1, "block"), L.textField(2, "block"),
    L.intField(2, "containerSlots"), hasItems))
  1

proc registerSupply*(L: PState) =
  L.registerRequestReserves()
  L.registerRecipeBudget()
  L.registerWorksiteTimber()
  L.register("nativeMaterialSupply", luaMaterialSupply)
  L.register("nativeMaterialSlotReady", luaMaterialSlotReady)
  L.register("nativeOrdinaryInventory", luaOrdinaryInventory)
  L.register("nativePillarMaterial", luaPillarMaterial)
  L.register("nativeStockRestock", luaStockRestock)
  L.register("nativeStockDepositPlan", luaStockDepositPlan)
  L.register("nativePreferDepositGroup", luaPreferDepositGroup)
  L.register("nativeDropOffLoads", luaDropOffLoads)
  L.register("nativeDropOffStep", luaDropOffStep)
  L.register("nativeDropOffContents", luaDropOffContents)
  L.register("nativeStagedTimberDeposit", luaStagedTimberDeposit)
  L.register("nativeRecoverTransfer", luaRecoverTransfer)
  L.register("nativeRecoveryContainer", luaRecoveryContainer)
