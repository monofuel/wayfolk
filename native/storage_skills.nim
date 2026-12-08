## Choose destinations from the observed chests in the actor's current level.

import
  std/[algorithm, options, strutils, tables],
  observations/queries,
  tree_skills

type
  ChestRead* = enum first, alreadyCounted, connectionChanged

  ObservedChest* = object
    cell*: BlockPosition
    labels*: seq[string]

  RankedChest = object
    cell: BlockPosition
    rank: int
    distance: float64

  IngredientChest* = object
    cell*: BlockPosition
    items*: Table[string, int]

  IngredientSource* = object
    cell*: BlockPosition
    count*: int

  IngredientSupply* = object
    count*: int
    sources*: seq[IngredientSource]

  IngredientOption* = object
    item*: string
    nearest*: BlockPosition

  OrdinaryStockSlot* = object
    item*: string
    slot*, count*: int

  ObservedStockSlot* = object
    item*: string
    slot*, count*: Option[int]
    custom*: Option[bool]

  OrdinaryInventorySelection* = object
    rows*: seq[ObservedStockSlot]
    total*: int
    complete*: bool

  OrdinaryWithdrawal* = object
    slot*, count*, held*: int

  ChestStackRoom* = object
    item*: string
    count*: int
    maximum*, slot*: Option[int]
    custom*: Option[bool]

  ChestRoomRead* = object
    slots*: int
    stacks*: seq[ChestStackRoom]

proc selectOrdinaryInventory*(stacks: openArray[ObservedStockSlot]): OrdinaryInventorySelection =
  ## Retain the exact matching ordinary slots, refusing an incomplete matching observation.
  result.complete = true
  for stack in stacks:
    if stack.custom.isNone or stack.slot.isNone or stack.count.isNone:
      return OrdinaryInventorySelection()
    if not stack.custom.get() and stack.count.get() > 0:
      result.rows.add stack
      result.total += stack.count.get()

proc ordinaryStockSlot*(stock: ObservedStockSlot): Option[OrdinaryStockSlot] =
  ## Keep the exact ordinary slot only when its item metadata and count were observed.
  if stock.custom == some(false) and stock.slot.isSome and stock.count.isSome:
    result = some(OrdinaryStockSlot(item: stock.item, slot: stock.slot.get(), count: stock.count.get()))

proc sameWithdrawalContainer*(blockName, observed: string; slots, observedSlots: Option[int]): bool =
  ## Recheck the original block kind and available inventory shape before spending a slot observation.
  blockName == observed and slots == observedSlots

proc ordinaryChestRoom*(slots: int, stacks: openArray[ChestStackRoom], item: string): Option[bool] =
  ## Report known capacity for an exact item or for a still-unspecified natural log.
  if slots <= 0 or stacks.len > slots: return none(bool)
  if stacks.len < slots: return some(true)
  var unknown = false
  for stack in stacks:
    if stack.item == "":
      unknown = true
      continue
    if (item != "" and stack.item != item) or (item == "" and stack.item.logSpecies == ""):
      continue
    if stack.custom.get(false): continue
    if stack.maximum.isSome and stack.count >= stack.maximum.get(): continue
    if stack.custom.isNone or stack.maximum.isNone or stack.count <= 0:
      unknown = true
    else:
      return some(true)
  if unknown: none(bool) else: some(false)

proc inventoryRead*(key, peer: string, previous, previousPeer: Option[string]): ChestRead =
  ## Compare both recorded directions before counting the same inventory again.
  if previous.get(peer) != peer or previousPeer.get(key) != key: return connectionChanged
  if previous.isSome: alreadyCounted else: first

proc joinedChests*(first, second: BlockPosition, firstPeer, secondPeer: Option[BlockPosition],
    firstSlots, secondSlots: int): bool =
  ## Verify both observations name the same reciprocal vanilla double chest.
  first != second and firstSlots == 54 and secondSlots == 54 and
    firstPeer == some(second) and secondPeer == some(first)

proc availableStock*(stock, held: Table[string, int64]): int64 =
  ## Deduct each accepted reserve from the independently observed item count.
  for item, count in stock:
    result += max(0'i64, count - held.getOrDefault(item))

proc squaredDistance(cell: BlockPosition, x, y, z: float64): float64 =
  ## Compare chest candidates in the current level using the actor's position.
  let
    dx = cell.x.float64 + 0.5 - x
    dy = cell.y.float64 - y
    dz = cell.z.float64 + 0.5 - z
  dx * dx + dy * dy + dz * dz

proc ingredientOrder*(options: openArray[IngredientOption], x, y, z: float64): seq[string] =
  ## Try an interchangeable ingredient's nearest observed source first.
  var ranked = @options
  ranked.sort(proc(a, b: IngredientOption): int =
    result = cmp(a.nearest.squaredDistance(x, y, z), b.nearest.squaredDistance(x, y, z))
    if result == 0: result = cmp(a.item, b.item))
  for supply in ranked: result.add supply.item

proc ingredientCensus*(chests: openArray[IngredientChest], x, y, z: float64): Table[string, IngredientSupply] =
  ## Combine physical ordinary stock and order each ingredient's source cells by distance.
  for chest in chests:
    for item, count in chest.items:
      if count <= 0: continue
      let source = IngredientSource(cell: chest.cell, count: count)
      result.mgetOrPut(item, IngredientSupply()).sources.add source
      result[item].count += count
  for supply in result.mvalues:
    supply.sources.sort(proc(a, b: IngredientSource): int =
      ## Ties use the positions so two loaded sweeps retain the same order.
      result = cmp(a.cell.squaredDistance(x, y, z), b.cell.squaredDistance(x, y, z))
      if result == 0: result = cmp((a.cell.x, a.cell.y, a.cell.z), (b.cell.x, b.cell.y, b.cell.z)))

proc plannedWithdrawals*(stock: openArray[OrdinaryStockSlot], item: string,
    requested, keep: int): tuple[withdrawals: seq[OrdinaryWithdrawal], keep, observed: int] =
  ## Cover reserves before choosing slots and report the ordinary count just observed.
  var remaining = requested
  result.keep = keep
  for entry in stock:
    if entry.item != item or entry.count <= 0: continue
    result.observed += entry.count
    if remaining <= 0 and result.keep <= 0: continue
    let held = min(result.keep, entry.count)
    result.keep -= held
    let count = min(remaining, entry.count - held)
    if count <= 0: continue
    result.withdrawals.add OrdinaryWithdrawal(slot: entry.slot, count: count, held: held)
    remaining -= count

proc confirmsWithdrawalSlot*(stock: OrdinaryStockSlot, item: string, planned: OrdinaryWithdrawal): bool =
  ## Recheck the exact observed slot without consuming the amount retained there.
  stock.slot == planned.slot and stock.item == item and planned.count > 0 and planned.held >= 0 and
    stock.count >= planned.count and stock.count - planned.count >= planned.held

proc revisedIngredientTotal*(previousTotal, previousSource, currentSource: int64): int64 =
  ## Replace one observed contribution while retaining the other loaded inventories.
  max(0'i64, previousTotal - previousSource) + currentSource

proc storageLabelCategory*(label: string): string =
  ## Recognize storage signs from their descriptive words.
  let title = label.toLowerAscii()
  let words = title.split(AllChars - Letters)
  if "unsorted" in title or "drop off" in title or "drop-off" in title: "inbox"
  elif "food" in words or "seed" in words or "seeds" in words: "food"
  elif "tool" in words or "tools" in words: "tools"
  elif "metal" in words or "metals" in words or "ore" in words or "ores" in words or "iron" in words: "metals"
  elif "stone" in words: "stone"
  elif "wood" in words or "log" in words or "logs" in words: "wood"
  else: ""

proc labelRank(chest: ObservedChest, full, short, category: string): int =
  ## Prefer exact titles, followed by the relevant descriptive category.
  result = 2
  for label in chest.labels:
    let actual = label.toLowerAscii()
    if actual == full: return 0
    if (short != "" and actual == short) or (category != "" and storageLabelCategory(actual) == category):
      result = 1

proc chestDestinations*(chests: openArray[ObservedChest], x, y, z: float64,
    categoryLabel, requestedLabel: string, retained = none(BlockPosition)): seq[BlockPosition] =
  ## Rank loaded chests by title and distance without changing a retained destination.
  let
    title = (if requestedLabel == "": categoryLabel else: requestedLabel).toLowerAscii()
    short = if requestedLabel != "" and title.endsWith(" chest"): title[0 ..< title.len - 6] else: ""
    category = if requestedLabel == "": storageLabelCategory(title) else: ""
  var ranked: seq[RankedChest]
  for chest in chests:
    if retained.isSome and chest.cell != retained.get(): continue
    let rank = chest.labelRank(title, short, category)
    if requestedLabel != "" and rank == 2: continue
    ranked.add RankedChest(cell: chest.cell, rank: rank, distance: chest.cell.squaredDistance(x, y, z))
  ranked.sort(proc(a, b: RankedChest): int =
    ## Sort descriptive matches before using distance to break ties.
    result = cmp(a.rank, b.rank)
    if result == 0: result = cmp(a.distance, b.distance))
  for chest in ranked:
    if requestedLabel != "" and chest.rank != ranked[0].rank: break
    result.add chest.cell

proc storageAddress*(label, coordinates: string): string =
  ## Describe the actual confirmed container for a delivered request.
  result = if label == "": "the chest" else: "the chest labeled " & label
  result.add " at " & coordinates

const
  PreparedMeals* = ["cooked_beef", "cooked_porkchop", "cooked_mutton", "cooked_chicken",
    "bread", "baked_potato", "carrot"]

  BuildingStock = ["granite", "diorite", "andesite", "tuff", "calcite", "moss_block",
    "moss_carpet", "clay_ball", "flint", "snowball", "chest", "furnace", "obsidian", "bookshelf"]

  WoodTypes = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak",
    "mangrove", "cherry", "bamboo", "crimson", "warped"]

proc matchesEnding(item: string, endings: openArray[string]): bool =
  ## Check the suffixes that describe a family of Minecraft item IDs.
  for ending in endings:
    if item.endsWith(ending): return true

proc containsPart(item: string, parts: openArray[string]): bool =
  ## Recognize the same material or product words in compound item IDs.
  for part in parts:
    if part in item: return true

proc stockCategory*(item: string): string =
  ## Suggest a storage label for an observed item. Unknown items can remain unsorted.
  if item in PreparedMeals: return "food"
  if item in BuildingStock: return "stone"
  if item in ["shears", "bow", "fishing_rod", "compass", "clock"] or
      item.matchesEnding(["_axe", "_pickaxe", "_hoe", "_shovel", "_sword"]): return "tools"
  if item in ["coal", "charcoal", "diamond", "emerald", "redstone", "lapis_lazuli"] or
      item.startsWith("raw_") or item.matchesEnding(["_ingot", "_nugget", "_ore"]): return "metals"
  if item in ["wheat", "sugar_cane"] or
      item.containsPart(["seed", "carrot", "potato", "beetroot", "apple", "berries"]): return "food"
  for suffix in ["_slab", "_fence", "_fence_gate", "_stairs"]:
    if item.endsWith(suffix) and item[0 ..< item.len - suffix.len] in WoodTypes: return "wood"
  if item == "stick" or item.matchesEnding(["_log", "_wood", "_planks", "_sapling", "_door", "_sign"]):
    return "wood"
  if item in ["dirt", "gravel", "torch"] or
      item.containsPart(["stone", "deepslate", "brick", "sand", "glass"]): return "stone"

proc storageGroups*(items: openArray[string]): OrderedTable[string, seq[string]] =
  ## Group distinct observed item IDs by destination label in deterministic item order.
  for item in items:
    let category = stockCategory(item)
    if category != "" and item notin result.mgetOrPut(category, @[]):
      result[category].add item
  for names in result.mvalues:
    names.sort()

proc closestGroup*(distances: openArray[tuple[category: string, distance: float64]]): string =
  ## Choose the nearest observed category, breaking equal distances by label key.
  var best = Inf
  for candidate in distances:
    let (category, distance) = candidate
    if result == "" or distance < best or (distance == best and category < result):
      result = category
      best = distance

type
  FoodSlot* = object
    view*, slot*, count*, maximum*: int
    item*: string

  FoodMerge* = object
    item*: string
    count*: int
    source*, destination*: FoodSlot

proc foodMergeCandidates*(recorded: openArray[FoodSlot]): seq[FoodMerge] =
  ## Pick one exact cross-container merge per item before checking current custody.
  var byItem: Table[string, seq[FoodSlot]]
  for stack in recorded:
    if stack.count > 0 and stack.count < stack.maximum:
      byItem.mgetOrPut(stack.item, @[]).add stack
  var names: seq[string]
  for item in byItem.keys: names.add item
  names.sort()
  for item in names:
    var rows = byItem[item]
    rows.sort(proc(a, b: FoodSlot): int =
      ## Start with the smallest stack and preserve the observed slot order at equal counts.
      result = cmp(a.count, b.count)
      if result == 0: result = cmp(a.view, b.view)
      if result == 0: result = cmp(a.slot, b.slot))
    block selected:
      for i, source in rows:
        for j in countdown(rows.high, i + 1):
          let target = rows[j]
          if source.view == target.view or source.maximum != target.maximum: continue
          result.add FoodMerge(item: item, count: min(source.count, target.maximum - target.count),
            source: source, destination: target)
          break selected
