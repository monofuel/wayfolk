## Stage one observed ordinary timber stack without overshooting its real destination.

import
  std/options,
  ../observations/queries,
  ../storage_skills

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

proc worksiteWithdrawal*(stock: openArray[OrdinaryStockSlot], item: string,
    requested: int, recordedSlot: Option[int], available: bool): Option[OrdinaryWithdrawal] =
  ## Continue the saved slot or choose the first free ordinary source slot.
  if not available: return
  if recordedSlot.isSome:
    let planned = OrdinaryWithdrawal(slot: recordedSlot.get(), count: 1)
    for stack in stock:
      if confirmsWithdrawalSlot(stack, item, planned):
        return some(OrdinaryWithdrawal(slot: stack.slot, count: min(requested, stack.count)))
  else:
    let (choices, _, _) = plannedWithdrawals(stock, item, requested, 0)
    if choices.len > 0: return some(choices[0])

proc worksiteSourceIssue*(observed: bool, retainedPeer, livePeer, target: Option[BlockPosition],
    available, slotConfirmed: bool): string =
  ## Recheck the physical source continuity, held stock and exact slot before moving it.
  if not observed or livePeer != retainedPeer or (target.isSome and livePeer == target):
    return "the timber source changed"
  if not available: return "other timber work changed"
  if not slotConfirmed: return "the ordinary timber slot changed"
