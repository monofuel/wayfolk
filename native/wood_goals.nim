## Keep requested timber and confirmed harvest receipts tied to the same goal.

import
  std/[algorithm, strutils, tables],
  crafting_skills, game_actions

type
  HarvestGoal* = object
    item*: string
    count*: int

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
