## Choose ordinary building-material batches from an observed source chest.

import
  std/[algorithm, tables],
  ../storage_skills

type BulkBatch* = object
  item*: string
  count*: int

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
