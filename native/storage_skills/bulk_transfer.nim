## Plan and account for batches moved between physical inventories.

import
  std/[algorithm, options, tables],
  ../observations/queries,
  ../storage_skills

type
  BulkBatch* = object
    item*: string
    count*: int

  MovementProgress* = object
    collected*, stored*: int

  StorageMovement* = object
    item*, purpose*: string
    source*, target*: Option[BlockPosition]
    count*: int
    progress*: MovementProgress

  MovementReceipt* = object
    item*, direction*: string
    target*: Option[BlockPosition]
    before*, moved*: int

proc bulkBatches*(stock: openArray[OrdinaryStockSlot]): seq[BulkBatch] =
  ## Keep named stacks out of the ledger and prefer freeing the most ordinary stock.
  var counts: Table[string, int]
  for stack in stock:
    if stack.count > 0 and stack.item.stockCategory == "stone":
      counts[stack.item] = counts.getOrDefault(stack.item) + stack.count
  for item, count in counts:
    result.add BulkBatch(item: item, count: count)
  result.sort(proc(a, b: BulkBatch): int =
    result = cmp(b.count, a.count)
    if result == 0: result = cmp(a.item, b.item))
  for batch in result.mitems: batch.count = min(128, batch.count)

proc confirmedMovement*(batch: StorageMovement; receipt: MovementReceipt): Option[MovementProgress] =
  ## Apply a confirmed part of the retained batch, including an already-applied receipt.
  let progress = batch.progress
  if batch.item == "" or batch.item != receipt.item or receipt.before < 0 or receipt.moved < 0 or
      batch.source.isNone or receipt.target.isNone or
      progress.stored < 0 or progress.stored > progress.collected or progress.collected > batch.count:
    return
  var updated = progress
  case receipt.direction
  of "withdraw":
    if receipt.target != batch.source or receipt.before > batch.count or
        receipt.moved > batch.count - receipt.before:
      return
    updated.collected = receipt.before + receipt.moved
    if progress.collected notin [receipt.before, updated.collected] or updated.collected < progress.stored:
      return
  of "deposit":
    # Drop-off sorting can use another reached chest as the first destination fills.
    if receipt.target == batch.source or (batch.purpose != "drop_off" and receipt.target != batch.target) or
        receipt.before > progress.collected or receipt.moved > progress.collected - receipt.before:
      return
    updated.stored = receipt.before + receipt.moved
    if progress.stored notin [receipt.before, updated.stored]:
      return
  else: return
  some(updated)
