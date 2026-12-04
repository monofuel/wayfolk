## Choose the next action for the player's retained furnace batch from a fresh menu.

import
  std/options,
  ../storage_skills/transfer_recovery,
  ./batch

type
  PlayerFurnaceBatch* = object
    input*, fuel*, output*: string
    amount*, fuelCount*, inputDeposited*, fuelDeposited*, collected*, cookingTicks*: int
    deadline*, recoveryDeadline*: Option[int64]

  FurnaceProgress* = object
    lit*: bool
    value*: int

  CookingObservation* = object
    progress*: Option[int]
    advancedAt*: Option[int64]

  PlayerFurnaceAction* = enum
    wait, input, fuel, collect

  PlayerFurnaceStep* = object
    action*: PlayerFurnaceAction
    count*: int
    observation*: CookingObservation
    recoveryDeadline*: Option[int64]
    problem*: string

proc cookingDeadline*(now: int64; outputs, cookTicks: int): int64 =
  ## Preserve the vanilla cooking estimate and the original 400-tick margin.
  now + (int64(outputs) * int64(cookTicks) + 419) div 20

proc recoverExactFurnaceTransfer*(direction: string; amount, before, current: int): TransferRecovery =
  ## A player menu leg has an exact debit; partial deltas stay unresolved.
  result = recoverTransfer(PendingTransfer(direction: direction, count: some(amount), beforeHave: some(before)), current)
  if result.failure != "" or result.moved notin [0, amount]:
    result = TransferRecovery(failure: "the interrupted furnace transfer has an ambiguous item count; its receipt is retained")

proc playerFurnaceStep*(batch: PlayerFurnaceBatch; stacks: openArray[FurnaceStack];
    cooking: Option[FurnaceProgress]; observation: CookingObservation; now: int64;
    validateOnly = false): PlayerFurnaceStep =
  ## Preserve every retained input and choose only actions supported by this observation.
  var counts: array[0..2, int]
  let items = [batch.input, batch.fuel, batch.output]
  for stack in stacks:
    if stack.slot notin 0..2 or counts[stack.slot] != 0 or stack.count <= 0 or
        not stack.ordinary or stack.item != items[stack.slot]:
      return PlayerFurnaceStep(problem: "the owned furnace now contains unrecognized supplies; they were left untouched")
    counts[stack.slot] = stack.count
  if counts[0] + counts[2] + batch.collected != batch.inputDeposited or counts[1] > batch.fuelDeposited:
    return PlayerFurnaceStep(problem: "the retained furnace supplies changed; they were left untouched")
  if validateOnly: return
  if batch.inputDeposited < batch.amount:
    return PlayerFurnaceStep(action: input, count: min(8, batch.amount - batch.inputDeposited))
  if batch.fuelDeposited < batch.fuelCount:
    return PlayerFurnaceStep(action: fuel, count: min(8, batch.fuelCount - batch.fuelDeposited))
  if counts[2] > 0: return PlayerFurnaceStep(action: collect, count: counts[2])
  result.observation = observation
  if now <= batch.deadline.get(now): return
  if batch.recoveryDeadline.isSome and now >= batch.recoveryDeadline.get():
    result.problem = "the furnace reached its recovery time limit; retained inputs were not replaced"
    return
  if cooking.isNone:
    result.problem = "the furnace cooking state is unknown; retained inputs were not replaced"
    return
  let current = cooking.get()
  if not current.lit and counts[1] == 0:
    result.problem = "the furnace is out of burning fuel; retained inputs were not replaced"
    return
  if observation.progress.isNone or (current.lit and current.value > observation.progress.get()):
    result.observation = CookingObservation(progress: some(current.value), advancedAt: some(now))
    if observation.progress.isSome and batch.recoveryDeadline.isNone:
      result.recoveryDeadline = some(cookingDeadline(now, batch.amount - batch.collected, batch.cookingTicks))
  elif now - observation.advancedAt.get(now) >= 5:
    result.problem = "the furnace is not showing cooking progress; retained inputs were not replaced"
