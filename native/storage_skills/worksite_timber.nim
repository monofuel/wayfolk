## Stage one observed ordinary timber stack without overshooting its real destination.

import
  std/options,
  ../observations/queries,
  ../storage_skills,
  ./supply

type
  TimberSource* = object
    x*, y*, z*, count*: int

  TimberStock* = object
    item*: string
    sources*: seq[TimberSource]
    carried*, reserved*: int

  TimberBatch* = object
    schema*: int
    purpose*, item*: string
    target*: BlockPosition
    source*: TimberSource
    count*, collected*, stored*: int

const
  NearbyTimber = 23 * 23
  TimberStack = 64

proc nearWorksite(source: TimberSource, target: BlockPosition): bool =
  let (dx, dy, dz) = (source.x - target.x, source.y - target.y, source.z - target.z)
  dx * dx + dy * dy + dz * dz <= NearbyTimber

proc timberRoom(room: ChestRoomRead, item: string): int =
  if room.slots <= 0 or room.stacks.len > room.slots: return
  if room.stacks.len < room.slots: return TimberStack
  for stack in room.stacks:
    if stack.item == item and stack.custom == some(false) and stack.count > 0 and stack.maximum.isSome:
      result += max(0, stack.maximum.get() - stack.count)

proc planWorksiteTimber*(target: BlockPosition, room: ChestRoomRead, stocks: openArray[TimberStock],
    goal: int): Option[TimberBatch] =
  ## Existing nearby stock contributes to the working target, even if not free to move.
  var localCount = 0
  for stock in stocks:
    for source in stock.sources:
      if source.nearWorksite(target): localCount += source.count
  let shortfall = goal - localCount
  if shortfall <= 0: return
  for stock in stocks:
    if stock.carried != 0 or stock.reserved > 0: continue
    let amount = min(TimberStack, min(shortfall, room.timberRoom(stock.item)))
    if amount <= 0: continue
    for source in stock.sources:
      if source.count > 0 and not source.nearWorksite(target):
        return some(TimberBatch(schema: 1, purpose: "worksite_timber", item: stock.item, target: target,
          source: source, count: min(amount, source.count)))

proc stagedTimberDeposit*(stacks: openArray[MaterialStack], item: string, remaining: int): Option[OrdinaryWithdrawal] =
  ## Confirm the carried ordinary quantity before selecting the exact delivery slot.
  var ordinary: seq[OrdinaryStockSlot]
  for stack in stacks:
    if stack.plain and stack.slot >= 0:
      ordinary.add OrdinaryStockSlot(item: stack.item, slot: stack.slot, count: stack.count)
  let planned = plannedWithdrawals(ordinary, item, remaining, 0)
  if remaining > 0 and planned.observed >= remaining and planned.withdrawals.len > 0:
    return some(planned.withdrawals[0])
