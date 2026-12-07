## Keep requested timber and confirmed harvest receipts tied to the same goal.

import
  std/[algorithm, options, strutils, tables],
  crafting_skills, game_actions, storage_skills/recipe_budget

type
  HarvestGoal* = object
    item*: string
    count*: int

  HarvestFinish* = object
    delivered*: int
    retryHarvest*: bool
    retryGoal*: Option[int]
    blocker*: string

proc naturalLog(item: string): bool =
  ## A natural timber skill may harvest live trees of an observed log family.
  item.endsWith("_log") and not item.startsWith("stripped_")

proc harvestGoal*(items: openArray[RequestedItem], malformed: bool,
    registry: Table[string, int32]): tuple[goal: HarvestGoal, issue: string] =
  ## Retain the selected log species and counts without interpreting chat text.
  if malformed: return (HarvestGoal(), "I couldn't verify the requested timber quantity.")
  for output in items:
    let item = if output.item == "logs": "logs" else: canonicalCraftItem(output.item, registry)
    if (item != "logs" and not naturalLog(item)) or output.count <= 0 or
        output.count > int.high - result.goal.count:
      return (HarvestGoal(), "I couldn't match the requested output to logs from a natural tree.")
    if result.goal.item != "" and result.goal.item != item:
      return (HarvestGoal(), "Which type of log should I gather first?")
    result.goal.item = item
    result.goal.count += output.count

proc harvestDelivery*(before, carried, stored: Table[string, int], goal: HarvestGoal): Table[string, int] =
  ## Deliver only new ordinary logs, accounting for already stored items.
  result = stored
  var remaining = if goal.count > 0: goal.count else: int.high
  if goal.count > 0:
    for count in stored.values: remaining = max(0, remaining - count)
  var names: seq[string]
  for item in carried.keys:
    if naturalLog(item) and goal.item in ["", "logs", item]:
      names.add item
  names.sort()
  for item in names:
    let gained = min(remaining, max(0, carried[item] - before.getOrDefault(item)))
    if gained > 0:
      result[item] = stored.getOrDefault(item) + gained
      remaining -= gained

proc observedTimber*(stock: CarriedStock, species: string): Option[Table[string, int]] =
  ## Use only ordinary logs that can participate in the existing natural harvest.
  var carried: Table[string, int]
  for item, count in stock.counts:
    if not naturalLog(item) or (species != "" and species != item): continue
    if stock.unverified.getOrDefault(item): return
    carried[item] = count
  some(carried)

proc finishHarvest*(stored: Table[string, int], goal: HarvestGoal, carried, replants, felledNow: int;
    felledBefore: Option[int]; pendingCut: bool; plantingIssue: string; pickupIssue = ""): HarvestFinish =
  ## Finish the same goal only after delivery and completing its physical replant obligations.
  for count in stored.values: result.delivered += count
  if pickupIssue != "":
    result.blocker = pickupIssue
    result.retryHarvest = true
    if goal.count > result.delivered: result.retryGoal = some(carried + goal.count - result.delivered)
  elif pendingCut or replants > 0:
    result.blocker = if plantingIssue != "": plantingIssue else: "the harvested trees still need replanting"
  elif result.delivered < goal.count:
    result.retryHarvest = true
    result.retryGoal = some(carried + goal.count - result.delivered)
    result.blocker = "I confirmed " & $result.delivered & " of " & $goal.count &
      " requested logs stored in the destination chest"
  elif result.delivered <= 0:
    result.retryHarvest = true
    result.blocker = "no harvested logs were confirmed in the destination chest"
  elif felledBefore.isNone:
    result.blocker = "the retained harvest has no confirmed starting count for felled trees"
  elif felledNow <= felledBefore.get():
    result.retryHarvest = true
    result.blocker = "I haven't verified felling a new tree yet"
