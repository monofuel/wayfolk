## Typed saved food transfers and their final job outcome.

import
  std/options,
  jsony,
  wire_fields, work_requests

type
  FoodChest = object
    x, y, z: int
    storageId: Option[string]

  FoodLoan = object
    source, target: FoodChest
    item, sourceBlock, targetBlock, stage: string
    count, sourceSlot, sourceCount, targetSlot, targetCount, maxCount, sequence: int
    fromSlot: Option[int]

  FoodTransfer = object
    source, target: FoodChest
    leg, item: string
    count, sourceSlot, targetSlot, sequence: int

  FoodProgress = object
    schema, sequence, moved, freedSlots, transfers, returned, scanned: Option[int]
    phase: Option[string]
    batch: Option[FoodLoan]
    last: Option[FoodTransfer]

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

proc dumpHook*(wire: var string, chest: FoodChest) =
  ## Include an identity only when it was present in the saved location.
  wire.dumpPresent(chest)

proc dumpHook*(wire: var string, loan: FoodLoan) =
  ## Encode a loan and its available exact slot evidence.
  wire.dumpPresent(loan)

proc dumpHook*(wire: var string, progress: FoodProgress) =
  ## Keep pending and completed transfer records in their original fields.
  wire.dumpPresent(progress)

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
