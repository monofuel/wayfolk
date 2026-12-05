## Account for carried and stored portions of an existing material reservation.

import
  std/[options, tables]

type
  MaterialSupply* = object
    item*: string
    reserved*, held*: int

  MaterialStack* = object
    item*: string
    slot*, count*: int
    plain*: bool

  StockRestock* = object
    produce*, deliver*: int

  StockDeposit* = object
    item*: string
    count*: int

proc materialSupply*(item: string, carried, reserved: int, previous: MaterialSupply): MaterialSupply =
  ## Keep the prior carried reserve when additional ordinary stock arrives.
  result = MaterialSupply(item: item, reserved: reserved, held: min(carried, reserved))
  if previous.item == item:
    result.held = min(result.held, previous.held + max(0, reserved - previous.reserved))

proc materialSlotReady*(stacks: openArray[MaterialStack], item: string, slot, held: int): bool =
  ## Confirm the exact ordinary slot and leave the retained quantity carried.
  var found = false
  var ordinary = 0
  for stack in stacks:
    if stack.item != item or not stack.plain or stack.count <= 0: continue
    ordinary += stack.count
    if stack.slot == slot: found = true
  found and ordinary > held

proc stockRestock*(target, stored, available: int): StockRestock =
  ## Fill the observed shortage using ordinary surplus before producing more.
  result.deliver = max(0, target - stored)
  result.produce = max(0, result.deliver - available)

proc ordinaryStockCounts*(stacks: openArray[MaterialStack]): OrderedTable[string, int] =
  ## Count observed ordinary items without treating unconfirmed metadata as stock.
  for stack in stacks:
    if stack.item != "" and stack.plain and stack.count > 0:
      result.mgetOrPut(stack.item, 0) += stack.count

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
