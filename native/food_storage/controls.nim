## Decide which accepted food requests an authoritative player may stop.

import
  std/options,
  ../request_schedule

type
  ConversationScope* = object
    recipient*, actor*: string
    sender*: Option[string]

  ScopedFoodRequest* = object
    scope*: ConversationScope
    work*: RequestSchedule

  FoodCancellation* = object
    index*: int
    status*: string
    finishedAt*: Option[int64]

  FoodInterruption* = object
    discardProposals*: seq[int]
    requests*: seq[FoodCancellation]
    stopActive*: bool
    notice*: string

proc sameScope*(a, b: ConversationScope): bool =
  ## Prefer the authenticated actor and channel, with older records retaining sender identity.
  if a.recipient != b.recipient: return false
  if a.actor != "" or b.actor != "": return a.actor == b.actor
  a.sender == b.sender

proc interruptFood*(actor: ConversationScope, proposals: openArray[ConversationScope],
    requests: openArray[ScopedFoodRequest], cancel: bool, activeId: Option[float64],
    tick: int64): FoodInterruption =
  ## Cancel only this player's requests, retaining a queued return for real custody.
  for index in countdown(proposals.high, 0):
    if actor.sameScope(proposals[index]): result.discardProposals.add index + 1
  if not cancel: return
  var custody = false
  for index, request in requests:
    let work = request.work
    if work.kind != "consolidate_food" or not requestActive(work.status) or not actor.sameScope(request.scope):
      continue
    if work.id.isSome and work.id == activeId: result.stopActive = true
    if work.carriesFoodBatch:
      custody = true
      result.requests.add FoodCancellation(index: index + 1, status: "queued")
    else:
      result.requests.add FoodCancellation(index: index + 1, status: "cancelled", finishedAt: some(tick))
  result.notice = if custody:
    "I stopped consolidating. I'll try to return any borrowed food to its original slot when I can work again."
  else: "Food consolidation is cancelled."
