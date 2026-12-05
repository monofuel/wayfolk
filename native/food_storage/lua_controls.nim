## Bind retained food interruption decisions to the current actor policy.

import
  std/options,
  ../[food_storage, lua53, lua_fields, lua_values, request_schedule],
  controls

proc scope(L: PState, index: cint): ConversationScope =
  ## Read the saved player and conversation, preserving the difference between empty and absent legacy sender.
  ConversationScope(recipient: L.textField(index, "recipient"), actor: L.textField(index, "actor"),
    sender: L.optionalTextField(index, "sender"))

proc number(L: PState, index: cint): Option[float64] =
  ## Read the same numeric identity stored by the accepted-request scheduler.
  if L.kind(index) == TNUMBER: some(L.toNumber(index))
  else: none(float64)

proc luaSameScope(L: PState): cint {.cdecl.} =
  ## Match the original request's speaker and channel.
  L.pushbool(sameScope(L.scope(1), L.scope(2)))
  1

proc discardProposals(L: PState, indices: openArray[int]) =
  ## Remove the matching proposals in reverse order without replacing other rows.
  var length = L.rawLen(1).int
  for index in indices:
    for i in index..<length:
      discard L.geti(1, i + 1)
      L.seti(1, i)
    L.pushnil()
    L.seti(1, length)
    dec length

proc applyCancellation(L: PState, changes: openArray[FoodCancellation]) =
  ## Keep each original request row, setting only the accepted cancellation fields.
  for change in changes:
    discard L.geti(2, change.index)
    L.pushbool(true)
    L.setfield(-2, "cancelRequested")
    L.pushstring(change.status)
    L.setfield(-2, "status")
    if change.finishedAt.isSome:
      L.pushinteger(change.finishedAt.get())
      L.setfield(-2, "finishedAt")
    L.pop()

proc luaInterruptFood(L: PState): cint {.cdecl.} =
  ## Apply the scoped request updates and tell the adapter whether to stop its current task.
  let cancel = L.toBool(4)
  var proposals: seq[ConversationScope]
  var requests: seq[ScopedFoodRequest]
  var index = 1
  while L.geti(1, index) == TTABLE:
    proposals.add L.scope(-1)
    L.pop()
    inc index
  L.pop()
  if cancel:
    index = 1
    while L.geti(2, index) == TTABLE:
      let request = L.absIndex(-1)
      discard L.getfield(request, "id")
      let id = L.number(-1)
      L.pop()
      var work = RequestSchedule(id: id, kind: L.textField(request, "kind"),
        status: L.textField(request, "status"))
      if L.getfield(request, "consolidation") == TTABLE:
        work.carriesFoodBatch = L.getfield(-1, "batch") == TTABLE
        L.pop()
      L.pop()
      requests.add ScopedFoodRequest(scope: L.scope(request), work: work)
      L.pop()
      inc index
    L.pop()
  let plan = interruptFood(L.scope(3), proposals, requests, cancel, L.number(5), L.toInt(6))
  L.discardProposals(plan.discardProposals)
  L.applyCancellation(plan.requests)
  L.pushRecord(plan)
  1

proc luaCommitFoodTurn(L: PState): cint {.cdecl.} =
  ## Record the observation outcome in the original row and return a notice only when it changes.
  let
    reason = if L.kind(4) == TNIL: "nil" else: L.toString(4)
    recovering = L.toBool(3)
    outcome = finishFoodTurn(L.toBool(2), recovering, L.boolField(1, "cancelRequested"),
      reason, L.intField(5, "moved").get(0), L.intField(5, "freedSlots").get(0), L.toInt(6))
    changed = L.textField(1, "notice") != outcome.notice
  L.pushstring($outcome.status)
  L.setfield(1, "status")
  L.pushvalue(4)
  L.setfield(1, "error")
  if outcome.blockedAt.isSome or recovering:
    L.pushRecord(outcome.blockedAt)
    L.setfield(1, "blockedAt")
    L.pushRecord(outcome.retryAt)
    L.setfield(1, "retryAt")
  L.pushstring(outcome.notice)
  L.setfield(1, "notice")
  if changed: L.pushstring(outcome.notice)
  else: L.pushnil()
  1

proc registerFoodControls*(L: PState) =
  ## Share authoritative player matching with ordinary chat actions.
  L.register("nativeSameScope", luaSameScope)
  L.register("nativeInterruptFood", luaInterruptFood)
  L.register("nativeCommitFoodTurn", luaCommitFoodTurn)
