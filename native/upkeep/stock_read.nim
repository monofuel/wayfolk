## Count the ordinary loaded stock that the upkeep selector can use.

import
  std/strutils

type
  LoadedItemCount* = object
    item*: string
    count*: int

  UpkeepStock* = object
    logs*, planks*, torches*, fuel*, cobblestone*, seeds*: int

  MetalStock* = object
    item*: string
    carried*, stored*, reserved*: int

proc upkeepStock*(counts: openArray[LoadedItemCount]): UpkeepStock =
  ## Group actual vanilla items without making a label part of their identity.
  for entry in counts:
    if entry.count <= 0: continue
    case entry.item
    of "torch": result.torches += entry.count
    of "coal", "charcoal": result.fuel += entry.count
    of "cobblestone": result.cobblestone += entry.count
    of "wheat_seeds": result.seeds += entry.count
    else:
      if entry.item.endsWith("_log"): result.logs += entry.count
      elif entry.item.endsWith("_planks"): result.planks += entry.count

proc usableMetalStock*(stock: openArray[MetalStock], input: LoadedItemCount): int =
  ## Apply each other-request reserve once to the physical item it covers.
  for entry in stock:
    let inFurnace = if entry.item == input.item: input.count else: 0
    result += max(0, entry.carried + entry.stored + inFurnace - entry.reserved)
