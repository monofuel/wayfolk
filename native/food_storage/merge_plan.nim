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

  ExactFoodTransfer* = object
    `block`*, storageId*: string
    count*, maxCount*: int
    restore*: bool

  FoodTransferGuard* = object
    exact*: Option[ExactFoodTransfer]
    problem*: string

  FoodTransferIdentities* = object
    selected*, source*, target*: Option[string]

proc matchesFoodChest*(chest: FoodChest, identity: Option[string]): bool =
  ## Bind this transfer to the current physical identity at the saved cell.
  chest.storageId.isSome and chest.storageId == identity

proc guardFoodMove*(move: FoodMove, loan: FoodLoan, identities: FoodTransferIdentities,
    actual: string, slot: Option[FoodSlotObservation], cancelled, unreserved: bool): FoodTransferGuard =
  ## Present the exact atomic precondition after observing the selected slot and request.
  if actual != move.blockName or not matchesFoodSlot(slot, loan.item, move.expected, loan.maxCount):
    return FoodTransferGuard(problem: "the recorded food slot changed at " & move.chest.chestKey())
  if not move.chest.matchesFoodChest(identities.selected):
    return FoodTransferGuard(problem: "the requested food chest changed")
  if not move.restore:
    if cancelled: return FoodTransferGuard(problem: "food consolidation was cancelled")
    if not loan.source.matchesFoodChest(identities.source) or not loan.target.matchesFoodChest(identities.target) or not unreserved:
      return FoodTransferGuard(problem: "the requested food chests changed or the food is needed for another task")
  FoodTransferGuard(exact: some(ExactFoodTransfer(`block`: move.blockName, storageId: move.chest.storageId.get(),
    count: move.expected, maxCount: loan.maxCount, restore: move.restore)))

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
