## Size recipe batches and reconcile their confirmed inventory deltas.

import std/[options, tables]

type
  CraftBatchStock* = object
    ordinary*: Option[int]
    carried*, retained*: int

proc craftBatchInputProblem*(allowance: Table[string, int], stock: Table[string, CraftBatchStock]): string =
  ## Verify each batch can preserve the current ordinary material holds.
  for item, count in allowance:
    let have = stock.getOrDefault(item)
    if have.ordinary.isNone: return "carried ingredient metadata is unavailable"
    if have.ordinary.get() < have.retained + count:
      return "the plain ingredients do not cover the retained supplies"

proc debitedCraftBatch*(allowance: Table[string, int], before: Table[string, CraftBatchStock],
    after: Table[string, int]): Table[string, int] =
  ## An unrelated amount gained while crafting cannot enlarge the accepted input allowance.
  for item, count in allowance:
    let consumed = if item in before and item in after: max(0, before[item].carried - after[item]) else: 0
    result[item] = max(0, count - consumed)

proc prefetchCraftSlots*(output: int, allowances: Table[string, int], stock: Table[string, CraftBatchStock],
    remainders: Table[string, int]): int =
  ## Estimate prefetch slots only. Minecraft checks the final inventory after spending ingredients.
  result = ord(output == 0)
  for item, count in allowances:
    let have = stock.getOrDefault(item)
    let short = have.retained + count - have.carried
    if short > 0: result += 1 + (short - 1) div 64
  for count in remainders.values:
    if count == 0: inc result
