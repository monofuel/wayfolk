## Select ordinary player tools from observed inventory and durability.

import
  std/[options, strutils, tables]

type
  ToolCondition* = enum healthy, unknown, worn, custom

  Durability* = object
    damage*, maximum*: Option[float64]
    custom*: Option[bool]

  ObservedTool* = object
    item*: string
    slot*: int
    durability*: Durability
    count*: Option[int]

  OrdinaryHotbarPlan* = object
    source*, slot*: int
    count*: Option[int]
    issue*: string

  HotbarSwap* = object
    source*, hotbar*: int

  EmptyHandPlan* = object
    slot*: int
    bag*: Option[int]
    issue*: string

  PatternInventorySlot* = object
    slot*: int
    matching*, retained*: bool

  StoredSpare* = object
    kind*: string
    count*: int
    durability*: Durability

  StoredSpareCounts* = object
    counts*: Table[string, int]
    complete*: bool

  ToolUpkeepPlan* = object
    condition*: string
    arrangement*: Option[HotbarSwap]
    retireSlot*, spareSlot*: Option[int]
    healthyCount*: int

const Tiers = ["netherite", "diamond", "iron", "stone", "golden", "wooden"]

proc condition*(metadata: Durability, minimum, fraction: float64): ToolCondition =
  ## Classify a tool using its recorded condition and named-stack flag.
  if metadata.damage.isNone or metadata.maximum.get(0) <= 0 or metadata.custom.isNone:
    return unknown
  if metadata.custom.get(): return custom
  let remaining = metadata.maximum.get() - metadata.damage.get()
  if remaining <= minimum or remaining <= metadata.maximum.get() * fraction: worn
  else: healthy

proc toolTier*(item: string): tuple[tier, kind: string] =
  ## Split a vanilla tool ID into its tier and suffix.
  let split = item.find('_')
  if split < 1 or split + 1 >= item.len: return
  let kind = item[split + 1..^1]
  if not kind.allCharsInSet({'a'..'z','A'..'Z'}): return
  let tier = item[0..<split]
  if tier in Tiers: result = (tier, kind)

proc bestCarriedTool*(inventory: openArray[ObservedTool], kind: string,
    minimum, fraction: float64): Option[int] =
  ## Prefer observed healthy tools, then material tier, preserving the first equivalent slot.
  var best = custom
  for tier in Tiers:
    let item = tier & "_" & kind
    for stack in inventory:
      if stack.item != item: continue
      let quality = stack.durability.condition(minimum, fraction)
      if result.isNone or quality < best:
        result = some(stack.slot)
        best = quality

proc bestWorkingTool*(inventory: openArray[ObservedTool], item: string,
    minimum, fraction: float64): bool =
  ## Retain the preferred work tool for each supported tool type.
  let kind = toolTier(item).kind
  if kind notin ["axe", "pickaxe", "hoe", "shovel", "sword"]: return false
  let best = bestCarriedTool(inventory, kind, minimum, fraction)
  if best.isNone: return false
  for stack in inventory:
    if stack.slot == best.get(): return stack.item == item

proc bestStoredTool*(inventory: openArray[ObservedTool], minimum, fraction: float64): Option[ObservedTool] =
  ## Prefer healthy lower-cost spares, then the least worn matching slot.
  const Order = ["iron", "stone", "wooden", "diamond"]
  var
    bestTier = int.high
    bestDamage = Inf
  for entry in inventory:
    if entry.durability.condition(minimum, fraction) != healthy: continue
    let tier = toolTier(entry.item).tier
    if tier == "": continue
    let index = Order.find(tier)
    let preference = if index >= 0: index else: Order.len
    let damage = entry.durability.damage.get()
    if (preference, damage) < (bestTier, bestDamage):
      (bestTier, bestDamage) = (preference, damage)
      result = some(entry)

proc countStoredSpares*(stock: openArray[StoredSpare], minimum, fraction: float64): StoredSpareCounts =
  ## Count observed undamaged ordinary tools without counting a named or unverified copy.
  result.complete = true
  for spare in stock:
    let state = spare.durability.condition(minimum, fraction)
    if state == unknown:
      result.complete = false
    elif state == healthy and spare.durability.damage.get() == 0:
      result.counts.mgetOrPut(spare.kind, 0) += spare.count

proc occupiedSlots(inventory: openArray[ObservedTool]): set[0..35] =
  ## Limit occupancy to the player inventory slots that can hold supplies.
  for stack in inventory:
    if stack.slot in 0..35: result.incl stack.slot

proc freeInventorySlots*(inventory: openArray[ObservedTool]): int =
  ## Count observed empty inventory slots without counting armor or the offhand.
  36 - inventory.occupiedSlots.card

proc firstOpenHotbar(occupied: set[0..35]): Option[int] =
  ## Keep the first available hotbar slot in inventory order.
  for slot in 0..8:
    if slot notin occupied: return some(slot)

proc emptyHotbarSlot*(inventory: openArray[ObservedTool]): Option[int] =
  ## Return the first unoccupied hotbar slot from a complete carried inventory.
  firstOpenHotbar(inventory.occupiedSlots)

proc emptyHandPlan*(inventory: openArray[ObservedTool], movable: set[0..8],
    transferPending, keepTools: bool): EmptyHandPlan =
  ## Use a free hand or park one eligible ordinary stack in an observed empty bag slot.
  var occupied: set[0..35]
  for stack in inventory:
    if stack.slot notin 0..35: continue
    if stack.slot in occupied:
      return EmptyHandPlan(slot: -1, issue: "the carried slots could not be verified")
    occupied.incl stack.slot
  let empty = firstOpenHotbar(occupied)
  if empty.isSome: return EmptyHandPlan(slot: empty.get())
  if transferPending:
    return EmptyHandPlan(slot: -1, issue: "the current inventory transfer must settle before freeing a hand")
  var bag = none(int)
  for slot in 9..35:
    if slot notin occupied:
      bag = some(slot)
      break
  if bag.isNone:
    return EmptyHandPlan(slot: -1, issue: "the hotbar and carried inventory are full")
  result = EmptyHandPlan(slot: -1, issue: "no ordinary hotbar stack is available to move")
  for stack in inventory:
    if stack.slot notin 0..8 or stack.slot notin movable or stack.item.len == 0 or
        stack.count.get(0) <= 0 or stack.durability.custom != some(false) or
        (keepTools and stack.durability.maximum != some(0.0)):
      continue
    if result.slot < 0 or stack.slot < result.slot:
      result = EmptyHandPlan(slot: stack.slot, bag: bag)

proc handParkingConfirmed*(before, after: openArray[ObservedTool], hand, bag: int): bool =
  ## Verify the whole stack and the newly empty hand after the physical swap.
  if hand notin 0..8 or bag notin 9..35: return false
  var original: Option[ObservedTool]
  for stack in before:
    if stack.slot == bag: return false
    if stack.slot == hand:
      if original.isSome: return false
      original = some(stack)
  if original.isNone: return false
  let stack = original.get()
  if stack.item == "" or stack.count.get(0) <= 0 or stack.durability.custom != some(false): return false
  var found = false
  for actual in after:
    if actual.slot == hand: return false
    if actual.slot == bag:
      if found or actual.item != stack.item or actual.count != stack.count or actual.durability != stack.durability:
        return false
      found = true
  found

proc toolUpkeepPlan*(inventory: openArray[ObservedTool]; kind: string;
    tiers: Table[string, bool]; minimum, fraction: float64; wornOnly: bool): ToolUpkeepPlan =
  ## Retain the best working copy and identify the exact other slots to arrange, store, or spare.
  let working = bestCarriedTool(inventory, kind, minimum, fraction)
  result.condition = "missing"
  if working.isNone: return
  let worker = working.get()
  var
    swapTarget = none(int)
    fresh = none(int)
  for entry in inventory:
    let parsed = entry.item.toolTier()
    if parsed.kind != kind: continue
    let quality = entry.durability.condition(minimum, fraction)
    if entry.slot == worker: result.condition = $quality
    if quality == healthy:
      inc result.healthyCount
      if tiers.getOrDefault(parsed.tier) and entry.durability.damage.get() == 0 and
          (fresh.isNone or (fresh.get() == worker and entry.slot != worker)):
        fresh = some(entry.slot)
    elif entry.slot != worker:
      if entry.slot < 9 and (swapTarget.isNone or entry.slot < swapTarget.get()):
        swapTarget = some(entry.slot)
      if result.retireSlot.isNone and (quality == worn or (not wornOnly and quality == custom)):
        result.retireSlot = some(entry.slot)
  if result.condition != "healthy":
    result.retireSlot = none(int)
    return
  if result.healthyCount > 1: result.spareSlot = fresh
  if swapTarget.isNone and worker >= 9: swapTarget = inventory.emptyHotbarSlot()
  if swapTarget.isSome and (worker >= 9 or swapTarget.get() < worker):
    result.arrangement = some(HotbarSwap(source: worker, hotbar: swapTarget.get()))

proc toolUpkeepNeed*(plan: ToolUpkeepPlan; hasStorage: bool; spares: Option[int];
    target: int): string =
  ## Select one upkeep operation from the live work tool, retired slots, and observed spare count.
  case plan.condition
  of "unknown": "verify carried durability"
  of "missing", "worn", "custom": "replace " & plan.condition
  of "healthy":
    if hasStorage and plan.retireSlot.isSome: "store retired"
    elif spares.isSome and spares.get() < target: "spare"
    else: ""
  else: ""

proc patternHotbarSwap*(slots: openArray[PatternInventorySlot]): Option[HotbarSwap] =
  ## Keep an existing hotbar match, or move the first bag match to a replaceable slot.
  var
    source = none(int)
    occupied, retained: set[0..35]
  for entry in slots:
    if entry.slot notin 0..35: continue
    occupied.incl entry.slot
    if entry.retained: retained.incl entry.slot
    if not entry.matching: continue
    if entry.slot < 9: return some(HotbarSwap(source: entry.slot, hotbar: entry.slot))
    if source.isNone: source = some(entry.slot)
  if source.isNone: return
  let empty = firstOpenHotbar(occupied)
  if empty.isSome: return some(HotbarSwap(source: source.get(), hotbar: empty.get()))
  for slot in countdown(8, 0):
    if slot notin retained: return some(HotbarSwap(source: source.get(), hotbar: slot))

proc parkCarriedOutput*(inventory: openArray[ObservedTool], item: string): Option[seq[HotbarSwap]] =
  ## Move one existing copy into the highest carried slots without spending it.
  const LastHotbarSlot = 8
  if item.len == 0: return
  var occupied, copies: set[0..35]
  for stack in inventory:
    if stack.slot notin 0..35: continue
    if stack.slot in occupied: return
    occupied.incl stack.slot
    if stack.item == item: copies.incl stack.slot
  let tail = 36 - copies.card
  for source in copies:
    if source >= tail: break
    for target in countdown(35, tail):
      if target in copies: continue
      if source <= LastHotbarSlot:
        return some(@[HotbarSwap(source: target, hotbar: source)])
      return some(@[HotbarSwap(source: source, hotbar: LastHotbarSlot),
        HotbarSwap(source: target, hotbar: LastHotbarSlot)])
  some(newSeq[HotbarSwap]())

proc ordinaryHotbarPlan*(inventory: openArray[ObservedTool], item: string,
    allowed: set[0..35]): OrdinaryHotbarPlan =
  ## Use the lowest matching ordinary slot and move it only to a safe hotbar slot.
  result = OrdinaryHotbarPlan(source: -1, slot: -1)
  let vanilla = "minecraft:" & item
  var replace = -1
  var tool = -1
  for stack in inventory:
    if stack.slot notin 0..35 or stack.durability.custom != some(false): continue
    if stack.slot < 9:
      if stack.durability.maximum == some(0.0): replace = max(replace, stack.slot)
      elif stack.durability.maximum.get(0) > 0: tool = max(tool, stack.slot)
    if stack.slot in allowed and stack.item in [item, vanilla]:
      if result.source < 0 or stack.slot < result.source:
        result.source = stack.slot
        result.count = stack.count
  if result.source < 0:
    result.issue = "need an ordinary " & item & "; preserving named or custom items"
  elif result.source < 9:
    result.slot = result.source
  else:
    result.slot = inventory.emptyHotbarSlot.get(if replace >= 0: replace else: tool)
    if result.slot < 0: result.issue = "no empty or ordinary hotbar slot for the " & item

proc harvestSlot*(inventory: openArray[ObservedTool], kind: string): Option[int] =
  ## Use an ordinary tool with a remaining swing, an empty hand, or a plain non-tool.
  var fallback: Option[int]
  for stack in inventory:
    if stack.slot notin 0..8 or stack.durability.custom.get(true): continue
    let maximum = stack.durability.maximum.get(-1)
    if stack.item.endsWith("_" & kind) and stack.durability.damage.isSome and
        maximum > stack.durability.damage.get():
      return some(stack.slot)
    if maximum == 0: fallback = some(stack.slot)
  let empty = inventory.emptyHotbarSlot()
  if empty.isSome: empty else: fallback
