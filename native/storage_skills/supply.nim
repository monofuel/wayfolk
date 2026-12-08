## Account for carried and stored portions of an existing material reservation.

import
  std/[options, strutils, tables],
  ./transfer_recovery

type
  MaterialSupply* = object
    item*: string
    reserved*, held*: int
    spendWorking*: Option[bool]

  MaterialWithdrawal* = object
    remaining*, keepStored*: int

  MaterialWithdrawalReceipt* = object
    remaining*: Option[int]
    problem*: string

  MaterialStack* = object
    item*: string
    slot*, count*: int
    plain*: bool

  StockRestock* = object
    produce*, deliver*: int

  WorkshopStock* = object
    stored*, needed*: int
    category*, unavailable*: string

  StockDeposit* = object
    item*: string
    count*: int

  OrdinaryDepositSlot* = object
    slot*, count*: int

  PillarMaterial* = object
    item*: string
    slot*, held*: int

proc materialSupply*(item: string, carried, reserved: int, previous: MaterialSupply,
    spendWorking = false): MaterialSupply =
  ## Keep the prior carried reserve when additional ordinary stock arrives.
  result = MaterialSupply(item: item, reserved: reserved, held: min(carried, reserved))
  if spendWorking: result.spendWorking = some(true)
  if previous.item == item:
    result.held = min(result.held, previous.held + max(0, reserved - previous.reserved))

proc materialSlotCount*(stacks: openArray[MaterialStack], item: string, slot, held: int): Option[int] =
  ## Observe the ordinary total and the exact usable slot together.
  var found = false
  var ordinary = 0
  for stack in stacks:
    if stack.item != item or not stack.plain or stack.count <= 0: continue
    ordinary += stack.count
    if stack.slot == slot: found = true
  if found and ordinary > held: some(ordinary) else: none(int)

proc materialSlotReady*(stacks: openArray[MaterialStack], item: string, slot, held: int): bool =
  ## Leave the retained quantity carried when using the selected slot.
  materialSlotCount(stacks, item, slot, held).isSome

proc materialShortfall*(wanted, carried, held: int): Option[int] =
  ## A new pickup cannot cover construction until the retained stock is observed.
  if held < 0 or carried < held: return none(int)
  some(max(0, wanted - (carried - held)))

proc materialWithdrawal*(wanted: int; carried, held, reserved: Option[int]): Option[MaterialWithdrawal] =
  ## Derive the actual ordinary deficit and the portion of the reserve still in storage.
  if carried.isNone or held.isNone: return
  let remaining = materialShortfall(wanted, carried.get(), held.get())
  if remaining == some(0): return some(MaterialWithdrawal())
  if remaining.isSome and reserved.isSome:
    result = some(MaterialWithdrawal(remaining: remaining.get(), keepStored: reserved.get() - held.get()))

proc materialReservationCurrent*(admitted: Option[int]; reserved: int): bool =
  ## Keep the admitted reserve floor, and stop before spending against a newly larger hold.
  admitted.isSome and reserved <= admitted.get()

proc confirmMaterialWithdrawal*(wanted, requested: int; moved, carried, held: Option[int]): MaterialWithdrawalReceipt =
  ## Require the actual transfer result and recalculate from freshly observed ordinary inventory.
  if moved.isNone or not validTransferConfirmation(moved.get(), requested):
    return MaterialWithdrawalReceipt(problem: "the ordinary withdrawal could not be confirmed")
  if held.isSome and carried.isSome:
    result.remaining = materialShortfall(wanted, carried.get(), held.get())
  if result.remaining.isNone: result.problem = "the retained building supplies changed"

proc materialCraftFloor*(supply: MaterialSupply; reserved, otherUse: int): int =
  ## Leave the retained carried stock and any newly reserved quantity untouched.
  supply.held + otherUse + max(0, reserved - supply.reserved)

proc shellMaterialFloor*(item: string; source: MaterialSupply; reserved, later: int): int =
  ## Preserve matched carried logs and reserve only the extra inputs needed by later steps.
  let floor = if source.item == item: max(reserved, materialCraftFloor(source, reserved, 0)) else: reserved
  floor + later

proc stockRestock*(target, stored, available: int): StockRestock =
  ## Fill the observed shortage using ordinary surplus before producing more.
  result.deliver = max(0, target - stored)
  result.produce = max(0, result.deliver - available)

proc workshopStock*(item: string, target: int, ordinary: Table[string, int]): WorkshopStock =
  ## Count the stock the chore replenishes from the real loaded inventories.
  if item.endsWith("_planks"):
    result.category = "wood"
    result.unavailable = "there is no loaded chest for the building planks"
    for name, count in ordinary:
      if name.endsWith("_planks"): result.stored += count
  else:
    result.category = "stone"
    result.unavailable = if item == "torch": "there is no loaded chest for the torches"
      else: "there is no loaded chest for cobblestone"
    result.stored = ordinary.getOrDefault(item)
  result.needed = max(0, target - result.stored)

proc ordinaryStockCounts*(stacks: openArray[MaterialStack]): OrderedTable[string, int] =
  ## Count observed ordinary items without treating unconfirmed metadata as stock.
  for stack in stacks:
    if stack.item != "" and stack.plain and stack.count > 0:
      result.mgetOrPut(stack.item, 0) += stack.count

proc ordinaryDepositSlot*(stacks: openArray[MaterialStack], item: string,
    quantity, held: int): Option[OrdinaryDepositSlot] =
  ## Choose one physical slot only when the full amount and the retained stock are observed.
  if quantity <= 0 or held < 0: return
  var slot: Option[OrdinaryDepositSlot]
  var ordinary = 0
  for stack in stacks:
    if stack.item != item or not stack.plain or stack.slot < 0 or stack.count <= 0: continue
    ordinary += stack.count
    if slot.isNone: slot = some(OrdinaryDepositSlot(slot: stack.slot, count: min(quantity, stack.count)))
  if ordinary - held >= quantity: return slot

proc ordinaryPillarMaterial*(stacks: openArray[MaterialStack], allowed: set[0..35],
    reserve: Table[string, int], defaults: bool): Option[PillarMaterial] =
  ## Prefer existing hotbar stock, leaving named stacks and accepted holds alone.
  const materials = ["dirt", "cobblestone", "cobbled_deepslate", "netherrack"]
  var counts: Table[string, int]
  for stack in stacks:
    if stack.slot in 0..35 and stack.plain and stack.count>0:
      counts.mgetOrPut(stack.item, 0) += stack.count
  var best = (int.high, int.high, int.high)
  for stack in stacks:
    if stack.slot notin 0..35 or stack.slot notin allowed or not stack.plain or stack.count <= 0: continue
    let rank = if defaults: materials.find(stack.item) else: 0
    if rank < 0: continue
    let held = reserve.getOrDefault(stack.item)
    let score = (ord(stack.slot > 8), rank, stack.slot)
    if counts.getOrDefault(stack.item) > held and score < best:
      best = score
      result = some(PillarMaterial(item: stack.item, slot: stack.slot, held: held))

proc stockDepositPlan*(stacks: openArray[MaterialStack]; reserves: Table[string, int];
    limit: Option[int]): seq[StockDeposit] =
  ## Plan transfers from ordinary inventory only, keeping each item's reserve carried.
  var remaining = limit.get(int.high)
  for item, count in stacks.ordinaryStockCounts().pairs:
    if remaining <= 0: break
    let move = min(remaining, count - reserves.getOrDefault(item))
    if move <= 0: continue
    result.add StockDeposit(item: item, count: move)
    remaining -= move
