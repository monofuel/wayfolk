## Bind retained food interruption decisions to the current actor policy.

import
  std/options,
  ../[lua53, lua_fields, lua_values, request_schedule],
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

proc luaInterruptFood(L: PState): cint {.cdecl.} =
  ## Return exact list mutations without performing game I/O inside policy state inspection.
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
  L.pushRecord(interruptFood(L.scope(3), proposals, requests, cancel, L.number(5), L.toInt(6)))
  1

proc registerFoodControls*(L: PState) =
  ## Share authoritative player matching with ordinary chat actions.
  L.register("nativeSameScope", luaSameScope)
  L.register("nativeInterruptFood", luaInterruptFood)
