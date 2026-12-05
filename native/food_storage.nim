## Typed saved food transfers and their final job outcome.

import
  std/[options, strutils, tables],
  jsony,
  wire_fields, work_requests

type
  FoodChest* = object
    x*, y*, z*: int
    storageId*: Option[string]

  FoodSlotObservation* = object
    index*, count*, maximum*: Option[int]
    item*: Option[string]
    custom*, food*: Option[bool]

  FoodContainer* = object
    blockName*, identity*: string
    paired*, guarded*, hasItems*: bool
    slots*: int
    locked*: Option[bool]
    items*: seq[FoodSlotObservation]

  FoodChestLayout* = object
    locations*: seq[FoodChest]
    identities*: OrderedTable[string, string]
    failure*: string

  ExactFoodSlots* = object
    items*: array[0..26, Option[FoodSlotObservation]]
    failure*: string

  FoodCarry* = object
    slot*: Option[int]
    room*: bool
    failure*: string

  FoodLoan* = object
    source*, target*: FoodChest
    item*, sourceBlock*, targetBlock*, stage*: string
    count*, sourceSlot*, sourceCount*, targetSlot*, targetCount*: int
    maxCount*, sequence*: int
    fromSlot: Option[int]

  FoodTransfer* = object
    source*, target*: FoodChest
    leg*, item*: string
    count*, sourceSlot*, targetSlot*, sequence*: int

  FoodProgress* = object
    schema, sequence: Option[int]
    moved*, freedSlots*, transfers*, returned*: Option[int]
    scanned: Option[int]
    phase: Option[string]
    batch*: Option[FoodLoan]
    last*: Option[FoodTransfer]

  FoodReceipt* = object
    direction*, item*, leg*: string
    exact*: bool
    count*, sequence*, slot*: int
    target*: Option[FoodChest]

  FoodStackGuard* = object
    blockName*, storageId*: string
    count*, maxCount*: int

  FoodRecovery* = object
    expected*: int
    failure*: string

  FoodMove* = object
    chest*: FoodChest
    blockName*, direction*: string
    slot*, expected*, beforeHave*: int
    deposit*, restore*: bool

  FoodRequest* = object of SavedWorkRequest
    cancelRequested, autoDiscover, exact: Option[bool]
    locations: Option[seq[FoodChest]]
    consolidation: Option[FoodProgress]

  FoodTurnStatus = enum
    ftParked = "parked"
    ftCancelled = "cancelled"
    ftDone = "done"
    ftBlocked = "blocked"

  FoodTurnOutcome* = object
    status*: FoodTurnStatus
    notice*: string
    blockedAt*, retryAt*: Option[int64]

  PendingFoodWork* = enum
    pfSurvey = "survey"
    pfDiscardPlan = "discard"
    pfMerge = "merge"
    pfReturn = "return"
    pfUnverified = "unverified"

proc pendingFoodWork*(stage: Option[string], cancelled: bool): PendingFoodWork =
  ## Select the next action after reconciling any transfer already in flight.
  if stage.isNone: return pfSurvey
  case stage.get()
  of "planned": pfDiscardPlan
  of "carried":
    if cancelled: pfReturn else: pfMerge
  else: pfUnverified

proc dumpHook*(wire: var string, chest: FoodChest) =
  ## Include an identity only when it was present in the saved location.
  wire.dumpPresent(chest)

proc chestKey*(chest: FoodChest): string =
  ## Keep the established Lua map key for observed chest cells.
  $chest.x & "," & $chest.y & "," & $chest.z

proc selectedFoodChests*(locations: openArray[Option[FoodChest]]): FoodChestLayout =
  ## Retain each actual chest at its recorded location and refuse contradictory identities.
  for observed in locations:
    if observed.isNone or observed.get().storageId.get("").len != 36:
      result.failure = "the request's food chest is missing its recorded block identity"
      return
    let chest = observed.get()
    let key = chest.chestKey()
    let identity = chest.storageId.get()
    if key notin result.identities:
      result.locations.add chest
      result.identities[key] = identity
    elif result.identities[key] != identity:
      result.failure = "the request records two block identities at " & key
      return

proc exactFoodSlots*(chest: FoodChest, view: FoodContainer): ExactFoodSlots =
  ## Verify that this actual container exposes exact guarded vanilla slots.
  let key = chest.chestKey()
  if view.blockName notin ["chest", "trapped_chest"]:
    result.failure = "the food chest changed at " & key
  elif chest.storageId.get("") != view.identity:
    result.failure = "the food chest identity changed at " & key
  elif view.paired or view.slots == 54:
    result.failure = "the food chest is part of a double chest at " & key
  elif not view.guarded:
    result.failure = "the runtime cannot guard exact food transfers"
  elif view.locked.get(false):
    result.failure = "Minecraft would not open the food chest at " & key
  elif view.locked.isNone:
    result.failure = "chest opening could not be verified at " & key
  elif view.slots != 27 or not view.hasItems:
    result.failure = "food chest slots are unverified at " & key
  if result.failure != "": return
  for stack in view.items:
    let index = stack.index.get(-1)
    let count = stack.count.get(0)
    if index notin 0..26 or result.items[index].isSome or count < 1 or
        count > stack.maximum.get(0) or stack.item.isNone or stack.custom.isNone or stack.food.isNone:
      result.failure = "food chest slots are unverified at " & key
      return
    result.items[index] = some(stack)

proc matchesFoodSlot*(slot: Option[FoodSlotObservation], item: string, count, maximum: int): bool =
  ## Confirm exactly the recorded plain food or the expected empty source slot.
  if count == 0: return slot.isNone
  if slot.isNone: return false
  let stack = slot.get()
  let name = stack.item.get("")
  stack.custom == some(false) and stack.food == some(true) and name == item and
    name.len > 0 and name.allCharsInSet({'a'..'z', '0'..'9', '_'}) and
    stack.count == some(count) and stack.maximum == some(maximum)

proc foodCarry*(inventory: openArray[FoodSlotObservation], item: string, count: int): FoodCarry =
  ## Do not mix an exact borrowed food stack with unrelated carried stock.
  for stack in inventory:
    if stack.item != some(item): continue
    if result.slot.isSome or count == 0 or stack.custom != some(false) or
        stack.count != some(count) or stack.index.get(-1) notin 0..35:
      result.slot = none(int)
      result.failure = "carried food disagrees with the exact custody record"
      return
    result.slot = stack.index
  if count == 0:
    result.room = inventory.len < 36
    if not result.room: result.failure = "no free carried inventory slot for the food transfer"
  elif result.slot.isNone:
    result.failure = "cannot find the recorded ordinary food in inventory"

proc foodMove*(loan: FoodLoan, leg: string): FoodMove =
  ## Bind each transfer to its selected slot and the exact expected ordinary count.
  case leg
  of "take":
    FoodMove(chest: loan.source, blockName: loan.sourceBlock, slot: loan.sourceSlot,
      expected: loan.sourceCount, direction: "withdraw")
  of "merge":
    FoodMove(chest: loan.target, blockName: loan.targetBlock, slot: loan.targetSlot,
      expected: loan.targetCount, direction: "deposit", deposit: true, beforeHave: loan.count)
  of "return":
    FoodMove(chest: loan.source, blockName: loan.sourceBlock, slot: loan.sourceSlot,
      expected: loan.sourceCount - loan.count, direction: "deposit", deposit: true,
      restore: true, beforeHave: loan.count)
  else: raise newException(ValueError, "unknown food transfer leg")

proc foodRecovery*(receipt: FoodReceipt, guard: Option[FoodStackGuard], moved: int): FoodRecovery =
  ## Determine which observed slot can confirm a possibly committed food movement.
  if guard.isNone or moved != receipt.count or moved <= 0 or
      receipt.direction notin ["withdraw", "deposit"]:
    result.failure = "cannot reconcile a non-exact food transfer"
    return
  let before = guard.get()
  if receipt.target.isNone or before.storageId.len != 36 or
      receipt.target.get().storageId != some(before.storageId):
    result.failure = "the pending transfer has no matching chest identity"
    return
  let withdraw = receipt.direction == "withdraw"
  if receipt.slot notin 0..26 or before.maxCount <= 0 or before.count notin 0..before.maxCount:
    result.failure = "cannot reconcile a non-exact food transfer"
    return
  let room = if withdraw: before.count else: before.maxCount - before.count
  if moved > room:
    result.failure = "cannot reconcile a non-exact food transfer"
  else:
    result.expected = before.count + (if withdraw: -moved else: moved)

proc dumpHook*(wire: var string, loan: FoodLoan) =
  ## Encode a loan and its available exact slot evidence.
  wire.dumpPresent(loan)

proc dumpHook*(wire: var string, progress: FoodProgress) =
  ## Keep pending and completed transfer records in their original fields.
  wire.dumpPresent(progress)

proc settleFoodReceipt*(progress: var FoodProgress, receipt: FoodReceipt, moved: int): bool =
  ## Apply only an exact confirmed transfer and never count the same finished leg twice.
  if moved == 0: return false
  if moved != receipt.count or not receipt.exact:
    raise newException(ValueError, "the guarded food transfer was not exact")
  if progress.batch.isNone and progress.last.isSome:
    let last = progress.last.get()
    if last.sequence == receipt.sequence and last.leg == receipt.leg: return false
  if progress.batch.isNone:
    raise newException(ValueError, "food custody does not match its receipt")
  let batch = progress.batch.get()
  if batch.sequence != receipt.sequence or receipt.item != batch.item or batch.count != moved:
    raise newException(ValueError, "food custody does not match its receipt")
  if receipt.leg == "take":
    if receipt.direction != "withdraw":
      raise newException(ValueError, "the food custody receipt is not a withdrawal")
    progress.batch.get().stage = "carried"
    return true
  if receipt.direction != "deposit" or batch.stage != "carried" or
      receipt.leg notin ["merge", "return"] or receipt.target.isNone:
    raise newException(ValueError, "the carried food does not match the deposit receipt")
  if receipt.leg == "merge":
    progress.moved = some(progress.moved.get(0) + moved)
    progress.transfers = some(progress.transfers.get(0) + 1)
    if batch.sourceCount == moved: progress.freedSlots = some(progress.freedSlots.get(0) + 1)
  else:
    progress.returned = some(progress.returned.get(0) + moved)
  progress.last = some(FoodTransfer(sequence: batch.sequence, leg: receipt.leg, item: batch.item,
    count: moved, source: batch.source, target: receipt.target.get(), sourceSlot: batch.sourceSlot,
    targetSlot: receipt.slot))
  progress.batch = none(FoodLoan)
  true

proc finishFoodTurn*(ok, recovering, cancelled: bool, reason: string, moved, freedSlots: int,
    tick: int64): FoodTurnOutcome =
  ## Resolve the accepted food turn after an observed transfer or return result.
  let slots = if freedSlots == 1: "slot." else: "slots."
  result.status = if recovering: ftParked elif not ok: ftBlocked elif cancelled: ftCancelled else: ftDone
  result.notice = "I moved " & $moved & " food items and freed " & $freedSlots & " chest " & slots
  if not ok:
    result.blockedAt = some(tick)
    result.retryAt = some(tick + 600)
  if recovering:
    result.notice = if ok: "That storage job stays stopped. I'm no longer holding any food from it."
      else: "That storage job stays stopped. Its food return is blocked because " & reason & "."
  elif cancelled and ok:
    result.notice.add " The job is cancelled and I'm not holding any of its food."
  elif not ok:
    result.notice.add " I stopped because " & reason & "."
  elif moved == 0:
    result.notice = "I didn't find ordinary partial food stacks I could combine."
