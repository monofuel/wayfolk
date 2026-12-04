## Select accepted requests using their saved state and custody.

import std/[math, options]

type
  RequestSchedule* = object
    id*: Option[float64]
    kind*, status*: string
    retryAt*: float64
    carriesFoodBatch*: bool

  RetryCheckpoint* = object
    retryAt*: float64
    blockedAt*, retryClock*, retryClockTick*: Option[float64]

proc restoreRetry*(saved: RetryCheckpoint, tick: float64, wallTime: Option[float64]): RetryCheckpoint =
  ## Rebind uptime ticks while retaining the original observed wall deadline.
  result = saved
  let originalDelay = max(0.0, saved.retryAt - saved.blockedAt.get(saved.retryAt))
  if wallTime.isSome:
    let now = wallTime.get()
    if saved.retryClock.isSome and saved.retryClockTick == some(saved.retryAt):
      let remaining = min(originalDelay, max(0.0, (saved.retryClock.get() - now) * 20))
      result.retryAt = tick + ceil(remaining)
    else:
      if saved.blockedAt.get(0.0) > tick: result.retryAt = tick + originalDelay
      result.retryClock = some(now + max(0.0, result.retryAt - tick) / 20)
    result.retryClockTick = some(result.retryAt)
  elif saved.blockedAt.get(0.0) > tick:
    result.retryAt = tick + originalDelay
  if saved.blockedAt.get(0.0) > tick: result.blockedAt = some(tick)

proc requestActive*(status: string): bool =
  ## Count unfinished work without admitting parked or terminal requests.
  status in ["queued", "working", "blocked"]

proc recoveringFood*(request: RequestSchedule, transferOwner: Option[float64]): bool =
  ## A parked food request runs only to recover its own outstanding custody.
  request.kind == "consolidate_food" and request.status == "parked" and
    (request.carriesFoodBatch or request.id.isSome and request.id == transferOwner)

proc readyRequestIndex*(requests: openArray[RequestSchedule], transferOwner: Option[float64],
    tick: float64): Option[int] =
  ## Recover held food first, then retain the existing priority and admission order.
  var firstOrdinary, firstPriority: Option[int]
  for index, request in requests:
    if request.recoveringFood(transferOwner) and request.retryAt <= tick:
      return some(index)
    if not requestActive(request.status) or (request.status == "blocked" and request.retryAt > tick):
      continue
    if firstOrdinary.isNone: firstOrdinary = some(index)
    if firstPriority.isNone and request.kind in ["iron_pickaxe", "sugar_cane", "craft"]:
      firstPriority = some(index)
  if firstPriority.isSome: firstPriority else: firstOrdinary
