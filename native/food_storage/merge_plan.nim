## Plan exact food loans from confirmed container slots.

import
  std/[options, sets],
  ../[food_storage, storage_skills]

type
  FoodChestView* = object
    location*: FoodChest
    blockName*: string
    slots*: ExactFoodSlots

  FoodMergePlan* = object
    loan*: FoodLoan
    sourceView*, targetView*: int

  ExactFoodTransfer* = object
    `block`*, storageId*: string
    count*, maxCount*: int
    restore*: bool

  FoodTransferGuard* = object
    exact*: Option[ExactFoodTransfer]
    problem*: string

  FoodTransferIdentities* = object
    selected*, source*, target*: Option[string]

  FoodMergeDelivery* = object
    delivered*, restore*: bool
    problem*: string

  FoodMergeEndpoints* = object
    sourceIntact*: bool
    problem*: Option[string]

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

proc chooseFoodMerge*(offers: openArray[string], carried, available: HashSet[string]): Option[int] =
  ## Keep the planned order while leaving held stock and carried lookalikes alone.
  for index, item in offers:
    if item in available and item notin carried: return some(index + 1)

proc foodMergeEndpoints*(loan: FoodLoan, identities: FoodTransferIdentities,
    unavailable: Option[string]): FoodMergeEndpoints =
  ## A failed destination allows return only to the original confirmed source.
  if unavailable.isSome: return FoodMergeEndpoints(problem: unavailable)
  result.sourceIntact = loan.source.matchesFoodChest(identities.source)
  if not result.sourceIntact or not loan.target.matchesFoodChest(identities.target):
    result.problem = some("the requested food chests changed")

proc foodSlotAfterMerge*(before: Option[FoodSlotObservation], loan: FoodLoan,
    expected, count: int): Option[FoodSlotObservation] =
  ## Update the planning view only after a confirmed transfer, retaining its observed slot metadata.
  if not matchesFoodSlot(before, loan.item, expected, loan.maxCount):
    raise newException(ValueError, "the confirmed food transfer no longer matches its planning view")
  if count > 0:
    var stack = before.get()
    stack.count = some(count)
    result = some(stack)

proc foodCustodyNotice*(item: string, count: int, problem: string): string =
  problem & "; " & $count & " " & item & " remain in custody"

proc foodMergeDelivery*(item: string, count, moved: int, pending, sourceIntact: bool,
    problem: Option[string]): FoodMergeDelivery =
  ## An unresolved physical move needs reconciliation before a return can be attempted.
  if moved == count: return FoodMergeDelivery(delivered: true)
  let reason = problem.get("the destination chest refused the merge")
  if pending: return FoodMergeDelivery(problem: reason)
  if sourceIntact: return FoodMergeDelivery(restore: true, problem: reason)
  FoodMergeDelivery(problem: foodCustodyNotice(item, count, reason))

proc foodMergeRestoreNotice*(item: string, count, restored: int, problem: string,
    restoreProblem: Option[string]): string =
  if restored == count: return problem & "; the borrowed food was returned to its original slot"
  let combined = if restoreProblem.isSome: problem & "; " & restoreProblem.get() else: problem
  foodCustodyNotice(item, count, combined)

proc foodSurveyProblem*(unavailable: Option[string], held: bool): Option[string] =
  if unavailable.isSome: return unavailable
  if held: return some("remaining matching food is reserved or already carried")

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
      targetView: choice.destination.view + 1)
