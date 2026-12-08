## Plan ordinary workshop wood production without taking another job's materials.

import
  std/[options, strutils, tables],
  chain_planner

type
  WorkshopWoodStep* = object
    target*: int
    future*: Table[string, int]
    existingOnly*: bool

proc workshopWoodStep*(output: string; step: CraftStep; later: openArray[CraftStep];
    carried: int): Option[WorkshopWoodStep] =
  ## Keep the existing station policy and require the full observed recipe's additional output.
  if step.plan.isNone: return
  let plan = step.plan.get()
  if plan.batches <= 0 or plan.output_count <= 0: return
  some(WorkshopWoodStep(target: carried + plan.batches * plan.output_count,
    future: futureInputs(later), existingOnly: output != "stick"))

proc workshopWoodFloor*(item, protectedInput: string; reserved, protectedCount, future: int): int =
  ## Combine the current reserve with the caller's input and the remaining recipe needs.
  reserved + (if item == protectedInput: protectedCount else: 0) + future

proc workshopFenceItem*(item: string): bool =
  ## Accept a fence item ID for the normal recipe lookup, excluding gates and bare suffixes.
  item.len > "_fence".len and item.endsWith("_fence") and item.allCharsInSet({'a'..'z', '0'..'9', '_'})
