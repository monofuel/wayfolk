## Plan exact food loans from confirmed container slots.

import
  std/options,
  ../[food_storage, storage_skills]

type
  FoodChestView* = object
    location*: FoodChest
    blockName*: string
    slots*: ExactFoodSlots

  FoodMergePlan* = object
    loan*: FoodLoan
    sourceView*, targetView*: int
    sourceAfter*, targetAfter*: int

proc foodMergePlans*(views: openArray[FoodChestView], sequence: int): seq[FoodMergePlan] =
  ## Bind the ordinary stack pair to its physical containers and expected stack counts.
  var slots: seq[FoodSlot]
  for index, view in views:
    if view.location.storageId.get("").len != 36 or view.blockName notin ["chest", "trapped_chest"]:
      continue
    for i, observed in view.slots.items:
      if observed.isNone: continue
      let
        stack = observed.get()
        item = stack.item.get("")
        count = stack.count.get(0)
        maximum = stack.maximum.get(0)
      if stack.index == some(i.int) and count > 0 and matchesFoodSlot(observed, item, count, maximum):
        slots.add FoodSlot(view: index, slot: i, item: item, count: count, maximum: maximum)
  for choice in foodMergeCandidates(slots):
    let
      source = views[choice.source.view]
      target = views[choice.destination.view]
      loan = FoodLoan(
        sequence: sequence, stage: "planned", item: choice.item, count: choice.count,
        source: source.location, sourceSlot: choice.source.slot, sourceBlock: source.blockName,
        sourceCount: choice.source.count, target: target.location,
        targetSlot: choice.destination.slot, targetBlock: target.blockName,
        targetCount: choice.destination.count, maxCount: choice.source.maximum
      )
    result.add FoodMergePlan(loan: loan, sourceView: choice.source.view + 1,
      targetView: choice.destination.view + 1, sourceAfter: loan.sourceCount - loan.count,
      targetAfter: loan.targetCount + loan.count)
