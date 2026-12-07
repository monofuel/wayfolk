## Plan the retained wood request around actual carried logs and storage receipts.

import
  std/[algorithm, options, tables],
  ../wood_goals,
  ../game_actions

type
  WoodStage* = enum
    prepareWood, harvestWood, deliverWood

  WoodOrder* = object
    stage*: WoodStage
    destination*, species*: Option[string]
    pattern*: string
    requested*: int

proc woodOrder*(recorded, explicitName, previousName: Option[string];
    goal: HarvestGoal; phase: string; requested: int): WoodOrder =
  ## Keep the requested label, log species and quantity as the actor changes phases.
  result.stage = case phase
    of "preparing": prepareWood
    of "harvesting": harvestWood
    else: deliverWood
  result.destination = if recorded.isSome: recorded
    elif explicitName.isSome: explicitName
    else: previousName
  if goal.item.len > 0 and goal.item != "logs":
    result.species = some(goal.item)
    result.pattern = "^" & goal.item & "$"
  else:
    result.pattern = "_log$"
  result.requested = requested

proc woodDeliveryPlan*(harvested, stored: Table[string, int]): seq[RequestedItem] =
  ## Plan only the remaining part of each existing harvest receipt.
  for item, amount in harvested:
    let count = amount - stored.getOrDefault(item)
    if count > 0: result.add RequestedItem(item: item, count: count)
  result.sort(proc(a, b: RequestedItem): int = cmp(a.item, b.item))
