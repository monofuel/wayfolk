## Keep accepted requests and their outcome clocks in their original journal.

import
  std/[options, strutils],
  ../request_schedule

type
  AcceptedQueueEntry* = object
    id*: Option[float64]
    status*: string
    progressed*: bool

  AcceptedCommit* = object
    finishNow*, clearFailure*: bool
    sequence*: Option[int]

  AcceptedRetry* = object
    status*: string
    retryAt*, retryClock*, retryClockTick*: Option[float64]

  RetryBinding* = object
    retryClock*, retryClockTick*: Option[float64]

  DeliveryLedger* = enum
    dlCraftOutput, dlItemRequest, dlTimber, dlMining

  JobPose* = object
    x*, y*, z*: float64

  StartingJob* = object
    schema*: int
    id*, kind*, phase*: string

  JobCustody* = object
    id*, kind*: string
    pending*, transfer*: bool
    cancelledTrade*, tradeComplete*, tradePending*, holding*: bool
    acquired*, stored*: Option[int]

  JobConclusion* = object
    success*, clearJob*: bool

  JobRecoveryAction* = enum
    recoverTransfer, recoverScaffold, recoverTrade, recoverStorageExpansion, recoverRequestedChest,
    recoverPasture, recoverPortal, recoverRoadHalfStep, recoverRoadFloor, recoverExcavationRefill, recoverRoadPost,
    recoverOldRoadPost, recoverRoadPlank,
    recoveryPending, recoveryReady

  JobRecoveryRead* = object
    transfer*, scaffold*, trade*, pending*, storageHandler*, requestedChestHandler*: bool
    pendingKind*, pendingOriginal*: string

  JobRecoveryStep* = object
    action*: JobRecoveryAction
    order*: int

const QueueCapacity = 8

proc terminalRequest(status: string): bool =
  status in ["done", "unsupported", "rejected", "cancelled"]

proc acceptsRequestCount*(active, added: int): bool =
  ## Apply the same admission bound to one request and an entire grouped order.
  active + added <= QueueCapacity

proc acceptedQueue*(entries: openArray[AcceptedQueueEntry],
    referenced: openArray[Option[float64]]): Option[seq[int]] =
  ## Retain all active, progressed and referenced requests. Discard only
  ## finished history, then untouched parked rows, when admitting new work.
  var
    active, progressed: int
    removed = newSeq[bool](entries.len)
  for entry in entries:
    if requestActive(entry.status): inc active
    elif entry.status == "parked" and entry.progressed: inc progressed
  if not acceptsRequestCount(active, 1): return

  var needed = max(0, entries.len - progressed - QueueCapacity + 1)
  for finished in [true, false]:
    for index, entry in entries:
      if needed == 0: break
      let expired = if finished: terminalRequest(entry.status)
        else: entry.status == "parked" and not entry.progressed
      if not expired or (entry.id.isSome and entry.id in referenced): continue
      removed[index] = true
      dec needed

  var retained: seq[int]
  for index in 0..<entries.len:
    if not removed[index]: retained.add index
  some(retained)

proc acceptedCommit*(status: string, finished, ordered: bool,
    sequence: int, existingOrders: openArray[int]): AcceptedCommit =
  ## Assign a terminal timestamp once and keep monotonic completion order.
  result.finishNow = terminalRequest(status) and not finished
  if status != "done": return
  result.clearFailure = true
  if not ordered:
    var latest = sequence
    for order in existingOrders: latest = max(latest, order)
    result.sequence = some(latest + 1)

proc bindAcceptedRetry*(previous, current: AcceptedRetry, recovering: bool,
    tick: float64, wallTime: Option[float64]): RetryBinding =
  ## The old wall deadline owns the same unchanged retry; only a genuinely
  ## different retry gets a new wall deadline.
  if (current.status != "blocked" and not recovering) or current.retryAt.isNone or wallTime.isNone:
    return
  result.retryClockTick = current.retryAt
  if previous.status == current.status and previous.retryAt == current.retryAt and
      previous.retryClockTick == previous.retryAt and previous.retryClock.isSome:
    result.retryClock = previous.retryClock
  else:
    result.retryClock = some(wallTime.get() + max(0.0, current.retryAt.get() - tick) / 20)

proc deliveryLedger*(handler, kind, item: string): Option[DeliveryLedger] =
  ## An observed transfer can settle only the accepted item's original contract.
  case handler
  of "request_delivery":
    if kind == "craft": return some(dlCraftOutput)
    if (kind == "torches" and item == "torch") or (kind == "iron_pickaxe" and item == "iron_pickaxe"):
      return some(dlItemRequest)
  of "wood_delivery":
    if kind == "wood" and item.endsWith("_log"): return some(dlTimber)
  of "mining_delivery":
    if kind == "mine_ore": return some(dlMining)
  else: discard

proc confirmedDeliveryTotal*(baseline: Option[int], moved: int): Option[int] =
  ## A repeated confirmation keeps the absolute count in the original receipt.
  if baseline.isSome: some(baseline.get() + moved)
  else: none(int)

proc startingJob*(actor, kind: string, tick: int64): StartingJob =
  ## Keep the checkpoint identity anchored to its original actor tick.
  StartingJob(schema: 1, id: actor & ":" & $tick, kind: kind, phase: "starting")

proc jobCanYield*(grounded, pending: bool): bool =
  ## A pending physical effect must settle before a normal control handoff.
  grounded and not pending

proc jobConclusion*(ok, returnedFalse, durable: bool, id, kind: string, saved: JobCustody): JobConclusion =
  ## A completed coroutine may retire only its own checkpoint. A cancelled trade still owns unsettled stock.
  result.success = ok and not returnedFalse
  if not durable or id == "" or saved.id != id or saved.kind != kind: return
  result.clearJob = result.success or (kind == "trade" and saved.cancelledTrade and saved.tradeComplete and
    saved.acquired.isSome and saved.acquired == saved.stored and not saved.tradePending and
    not saved.holding and not saved.pending and not saved.transfer)

proc nextJobRecovery*(read: JobRecoveryRead, after: int): JobRecoveryStep =
  ## Resolve earlier effects first, then consider the pending edit from the refreshed checkpoint.
  for action in recoverTransfer..recoverRoadPlank:
    if action.ord <= after: continue
    let needed = case action
      of recoverTransfer: read.transfer
      of recoverScaffold: read.scaffold
      of recoverTrade: read.trade
      of recoverStorageExpansion: read.pendingKind == "storage expansion placement" and read.storageHandler
      of recoverRequestedChest: read.pendingKind == "requested chest placement" and read.requestedChestHandler
      of recoverPasture: read.pendingKind == "pasture placement"
      of recoverPortal: read.pendingKind == "portal placement"
      of recoverRoadHalfStep: read.pendingKind == "complete road half-step"
      of recoverRoadFloor: read.pendingKind in ["flattening road soil", "remove raised road", "restore lower road floor"] or
        (read.pendingKind == "replace road ground" and read.pendingOriginal != "")
      of recoverExcavationRefill: read.pendingKind == "restore excavated surface"
      of recoverRoadPost: read.pendingKind == "road post placement"
      of recoverOldRoadPost: read.pendingKind == "recovering owned torch post" and read.pendingOriginal != ""
      of recoverRoadPlank: read.pendingKind == "lay road plank"
      else: false
    if needed: return JobRecoveryStep(action: action, order: action.ord)
  JobRecoveryStep(action: (if read.pending: recoveryPending else: recoveryReady))
