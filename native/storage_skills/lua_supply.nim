## Bind ordinary supply reservations and interrupted transfers to the actor.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ../observations/queries,
  ./[bulk_transfer, drop_off, lua_recipe_budget, lua_request_reserves, lua_worksite_timber, physical_chests,
    supply, transfer_recovery]

proc materialCount*(L: PState, index: cint): Option[int] =
  ## Read a confirmed ordinary count without counting an unavailable observation as empty.
  if L.kind(index) == TNUMBER: some(L.toInt(index).int) else: none(int)

proc retainedMaterialSupply*(L: PState, index: cint): Option[MaterialSupply] =
  ## Read the saved item and exact carried and stored reserve without inventing missing counts.
  if L.kind(index) != TTABLE: return
  let
    item = L.textField(index, "item")
    held = L.intField(index, "held")
    reserved = L.intField(index, "reserved")
  if item.len == 0 or held.isNone or reserved.isNone: return
  var spendWorking: Option[bool]
  if L.getfield(index, "spendWorking") == TBOOLEAN: spendWorking = some(L.toBool(-1))
  L.pop()
  some(MaterialSupply(item: item, held: held.get(), reserved: reserved.get(), spendWorking: spendWorking))

proc luaMaterialSupply(L: PState): cint {.cdecl.} =
  ## Retain an existing material reservation and its working-stock policy.
  let carried = L.materialCount(2)
  if carried.isNone:
    L.pushnil()
    L.pushstring("ordinary building inventory is unavailable")
    return 2
  var previous: MaterialSupply
  if L.kind(4) == TTABLE:
    previous = MaterialSupply(item: L.textField(4, "item"),
      reserved: L.intField(4, "reserved").get(0), held: L.intField(4, "held").get(0))
  L.pushRecord(materialSupply(L.toString(1), carried.get(), L.toInt(3).int, previous, L.toBool(5)))
  1

proc luaMaterialWithdrawal(L: PState): cint {.cdecl.} =
  ## Prepare the missing quantity and the unchanged reserve floor for the loaded source scan.
  if L.kind(4) == TSTRING and L.textField(1, "item") != L.toString(4):
    L.pushnil()
    return 1
  L.pushRecord(materialWithdrawal(L.toInt(2).int, L.materialCount(3),
    L.intField(1, "held"), L.intField(1, "reserved")))
  1

proc luaMaterialReservationCurrent(L: PState): cint {.cdecl.} =
  ## Check the current reservation against the original admission before spending.
  L.pushbool(materialReservationCurrent(L.intField(1, "reserved"), L.toInt(2).int))
  1

proc luaConfirmMaterialWithdrawal(L: PState): cint {.cdecl.} =
  ## Compare the physical withdrawal result and the following ordinary inventory snapshot.
  let receipt = confirmMaterialWithdrawal(L.toInt(2).int, L.toInt(3).int,
    L.materialCount(4), L.materialCount(5), L.intField(1, "held"))
  L.pushRecord(receipt.remaining)
  if receipt.remaining.isNone:
    L.pushstring(receipt.problem)
    return 2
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

proc luaMaterialSlotCount(L: PState): cint {.cdecl.} =
  L.pushRecord(materialSlotCount(L.readMaterialStacks(), L.toString(2), L.toInt(3).int, L.toInt(4).int))
  1

proc luaMaterialShortfall(L: PState): cint {.cdecl.} =
  let held = L.intField(1, "held")
  let carried = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  if held.isNone or carried.isNone: L.pushnil()
  else: L.pushRecord(materialShortfall(L.toInt(2).int, carried.get(), held.get()))
  1

proc luaMaterialCraftFloor(L: PState): cint {.cdecl.} =
  ## Apply the current reservation to the same retained ordinary supply.
  let reserved = L.toInt(2).int
  if L.kind(4) == TSTRING and L.textField(1, "item") != L.toString(4):
    L.pushinteger(reserved)
    return 1
  let supply = MaterialSupply(held: L.intField(1, "held").get(), reserved: L.intField(1, "reserved").get())
  L.pushRecord(materialCraftFloor(supply, reserved, L.toInt(3).int))
  1

proc luaShellMaterialFloor(L: PState): cint {.cdecl.} =
  ## Apply live commitments and the later-step plan to the matching retained material.
  let
    item = L.toString(2)
    reserved = L.toInt(3).int
  var
    source: MaterialSupply
    later = 0
  if L.kind(1) == TTABLE:
    source = MaterialSupply(item: L.textField(1, "item"),
      held: L.intField(1, "held").get(0), reserved: L.intField(1, "reserved").get(reserved))
  if L.kind(4) == TTABLE: later = L.intField(4, item.cstring).get(0)
  L.pushinteger(shellMaterialFloor(item, source, reserved, later))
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

proc luaWorkshopStock(L: PState): cint {.cdecl.} =
  var ordinary: Table[string, int]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
      ordinary[L.toString(-2)] = L.intField(-1, "count").get(0)
    L.pop()
  L.pushRecord(workshopStock(L.toString(2), L.toInt(3).int, ordinary))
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

proc luaOrdinaryDepositSlot(L: PState): cint {.cdecl.} =
  L.pushRecord(ordinaryDepositSlot(L.readMaterialStacks(), L.toString(2), L.toInt(3).int, L.toInt(4).int))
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

proc luaTransferAdmission(L: PState): cint {.cdecl.} =
  ## Bound the submitted count while validating the effective handler.
  let plan = if L.kind(2) == TNUMBER: transferAdmission(L.toString(1), L.toInt(2).int, L.toBool(3))
    else: TransferAdmission(problem: "invalid container transfer quantity")
  L.pushRecord(plan)
  1

proc luaTransferHeader(L: PState): cint {.cdecl.} =
  ## Bind observed slots without carrying a reference to actor-specific payloads.
  let
    slot = if L.kind(6) == TNUMBER: some(L.toInt(6).int) else: none(int)
    source = if L.kind(7) == TNUMBER: some(L.toInt(7).int) else: none(int)
    ordinary = if L.kind(8) == TBOOLEAN: some(L.toBool(8)) else: none(bool)
  L.pushRecord(transferHeader(L.toString(1), L.toString(2), L.toString(3), L.toInt(4).int,
    L.toInt(5).int, slot, source, ordinary, L.kind(9) > TNIL))
  1

proc luaTransferRetryAt(L: PState): cint {.cdecl.} =
  ## Use the actual current tick without treating it as a world coordinate.
  L.pushinteger(transferRetryAt(L.toNumber(1).int64))
  1

proc luaTransferGate(L: PState): cint {.cdecl.} =
  ## Preserve the persisted cooldown and validate the current handler before checking stock.
  var deadline: Option[float64]
  if L.getfield(1, "retryAt") == TNUMBER: deadline = some(L.toNumber(-1))
  L.pop()
  let supported = L.getfield(1, "schema") == TNUMBER and L.toNumber(-1) == 1
  L.pop()
  L.pushRecord(transferGate(supported, L.toBool(2), deadline, L.toNumber(3),
    L.optionalTextField(1, "error")))
  1

proc luaValidTransferConfirmation(L: PState): cint {.cdecl.} =
  ## Confirm that the returned quantity corresponds to the exact submitted action.
  L.pushbool(L.kind(1) == TNUMBER and L.kind(2) == TNUMBER and
    validTransferConfirmation(L.toInt(1).int, L.toInt(2).int))
  1

proc luaConfirmedStockDifference(L: PState): cint {.cdecl.} =
  ## Preserve unavailable receipts while splitting a known withdrawal into its exact parts.
  if L.kind(2) != TNUMBER: L.pushnil()
  else: L.pushRecord(confirmedStockDifference(L.toWholeNumber(1).int, L.toWholeNumber(2).int))
  1

proc luaRecoveryContainerIssue(L: PState): cint {.cdecl.} =
  ## Test inventory availability and any actual retained container identity.
  let hasItems = L.getfield(2, "items") == TTABLE
  L.pop()
  L.pushstring(recoveryContainerIssue(L.textField(1, "block"), L.textField(2, "block"),
    L.intField(2, "containerSlots"), hasItems, L.toBool(3),
    L.optionalTextField(1, "storageId"), L.optionalTextField(2, "storageId")))
  1

proc movementCell(L: PState, index: cint, field: cstring): Option[BlockPosition] =
  discard L.getfield(index, field)
  result = L.observedPosition(-1)
  L.pop()

proc luaConfirmedMovement(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushnil()
    return 1
  let batch = StorageMovement(item: L.textField(1, "item"), purpose: L.textField(1, "purpose"),
    source: L.movementCell(1, "source"), target: L.movementCell(1, "target"),
    count: L.intField(1, "count").get(-1),
    progress: MovementProgress(collected: L.intField(1, "collected").get(-1), stored: L.intField(1, "stored").get(-1)))
  var receipt = MovementReceipt(item: L.textField(2, "item"), direction: L.textField(2, "direction"),
    target: L.movementCell(2, "target"), before: -1, moved: -1)
  if L.getfield(2, "payload") == TTABLE: receipt.before = L.intField(-1, "before").get(-1)
  L.pop()
  if L.kind(3) == TNUMBER: receipt.moved = L.toInt(3).int
  L.pushRecord(confirmedMovement(batch, receipt))
  1

proc registerSupply*(L: PState) =
  L.registerRequestReserves()
  L.registerRecipeBudget()
  L.registerWorksiteTimber()
  L.register("nativeMaterialSupply", luaMaterialSupply)
  L.register("nativeMaterialWithdrawal", luaMaterialWithdrawal)
  L.register("nativeMaterialReservationCurrent", luaMaterialReservationCurrent)
  L.register("nativeConfirmMaterialWithdrawal", luaConfirmMaterialWithdrawal)
  L.register("nativeMaterialSlotReady", luaMaterialSlotReady)
  L.register("nativeMaterialSlotCount", luaMaterialSlotCount)
  L.register("nativeMaterialShortfall", luaMaterialShortfall)
  L.register("nativeMaterialCraftFloor", luaMaterialCraftFloor)
  L.register("nativeShellMaterialFloor", luaShellMaterialFloor)
  L.register("nativeOrdinaryInventory", luaOrdinaryInventory)
  L.register("nativePillarMaterial", luaPillarMaterial)
  L.register("nativeStockRestock", luaStockRestock)
  L.register("nativeWorkshopStock", luaWorkshopStock)
  L.register("nativeStockDepositPlan", luaStockDepositPlan)
  L.register("nativePreferDepositGroup", luaPreferDepositGroup)
  L.register("nativeDropOffLoads", luaDropOffLoads)
  L.register("nativeDropOffStep", luaDropOffStep)
  L.register("nativeDropOffContents", luaDropOffContents)
  L.register("nativeStagedTimberDeposit", luaOrdinaryDepositSlot)
  L.register("nativeRecoverTransfer", luaRecoverTransfer)
  L.register("nativeRecoveryContainer", luaRecoveryContainer)
  L.register("nativeTransferAdmission", luaTransferAdmission)
  L.register("nativeTransferHeader", luaTransferHeader)
  L.register("nativeTransferRetryAt", luaTransferRetryAt)
  L.register("nativeTransferGate", luaTransferGate)
  L.register("nativeValidTransferConfirmation", luaValidTransferConfirmation)
  L.register("nativeConfirmedStockDifference", luaConfirmedStockDifference)
  L.register("nativeRecoveryContainerIssue", luaRecoveryContainerIssue)
  L.register("nativeConfirmedMovement", luaConfirmedMovement)
