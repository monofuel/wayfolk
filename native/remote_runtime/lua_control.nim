## Adapt the actor checkpoint and position to remote runtime decisions.

import
  std/options,
  ../[lua53, lua_fields, remote_lua_wire, remote_runtime, remote_wire],
  ./[lua_request_results, turns]

proc position(L: PState, index: cint): RemotePosition =
  RemotePosition(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaRemoteDecision(L: PState): cint {.cdecl.} =
  var current: Option[RemoteCheckpoint]
  if L.kind(4) == TTABLE:
    current = some(RemoteCheckpoint(id: L.textField(4, "id"), lease: L.textField(4, "lease"),
      state: L.textField(4, "state")))
  var work: RemoteWork
  if L.kind(5) == TTABLE:
    for key, field in work.fieldPairs: field = L.boolField(5, key.cstring)
  L.pushRecord(remoteDecision(current, work, L.toString(1), L.toString(2), L.toString(3)))
  1

proc luaRemoteWalkResult(L: PState): cint {.cdecl.} =
  let failure = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  L.pushRecord(remoteWalkResult(L.position(1), L.position(2), L.toBool(3), L.boolField(2, "onGround"), failure))
  1

proc remoteLook(L: PState, actor: cint): Option[RemoteLook] =
  if L.getfield(actor, "look") == TTABLE:
    let (x, y, z) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"))
    let name = L.optionalTextField(-1, "block")
    if x.isSome and y.isSome and z.isSome and name.isSome:
      result = some(RemoteLook(x: x.get(), y: y.get(), z: z.get(), `block`: name.get(), face: L.intField(-1, "face")))
  L.pop()

proc remoteInventory(L: PState, view: cint): Option[seq[RemoteStack]] =
  if L.kind(view) != TTABLE: return
  if L.getfield(view, "items") == TTABLE:
    let items = L.gettop()
    let size = try: L.remoteListSize(items, 4096)
      except ValueError:
        L.pop()
        return
    var stacks: seq[RemoteStack]
    for index in 1..size:
      if L.geti(items, index) != TTABLE:
        L.pop(2)
        return
      let row = L.gettop()
      let
        item = L.optionalTextField(row, "item")
        slot = L.intField(row, "slot")
        count = L.intField(row, "count")
        custom = if L.getfield(row, "custom") == TBOOLEAN: some(L.toBool(-1)) else: none(bool)
      L.pop(2)
      if item.isNone or slot.isNone or count.isNone:
        L.pop()
        return
      stacks.add RemoteStack(item: item.get(), slot: slot.get(), count: count.get(), custom: custom)
    result = some(stacks)
  L.pop()

proc luaRemoteObservation(L: PState): cint {.cdecl.} =
  let health = if L.getfield(1, "health") == TNUMBER: some(L.toNumber(-1)) else: none(float)
  L.pop()
  L.pushRecord(remoteObservation(L.position(1), L.boolField(1, "onGround"), health, L.remoteLook(1), L.remoteInventory(2)))
  1

proc luaRemoteSpeechResult(L: PState): cint {.cdecl.} =
  let sent = if L.kind(1) == TBOOLEAN: some(L.toBool(1)) else: none(bool)
  L.pushRecord(remoteSpeechResult(sent))
  1

proc setNote(L: PState, note: Option[string]) =
  L.pushRecord(note)
  L.setfield(1, "blocked")

proc savedLeg(L: PState): RemoteLeg =
  var legacyCount = 0
  if L.getfield(1, "steps") == TTABLE:
    legacyCount = L.remoteListSize(-1, 4096)
  L.pop()
  let hasPending = L.getfield(1, "pending") == TTABLE
  let pendingDone = hasPending and L.boolField(-1, "done")
  L.pop()
  let hasScript = L.getfield(1, "code") == TSTRING
  L.pop()
  nextRemoteLeg(L.boolField(1, "cancel"), L.intField(1, "next").get(1),
    legacyCount, hasScript, hasPending, pendingDone)

proc luaRemoteLeg(L: PState): cint {.cdecl.} =
  ## Return the original trusted action and any receipt; no action has run yet.
  let leg = L.savedLeg()
  L.pushRecord(leg)
  let answer = L.gettop()
  case leg.kind
  of legacy:
    discard L.getfield(1, "steps")
    discard L.geti(-1, leg.index)
    L.setfield(answer, "step")
    L.pop()
    discard L.getfield(1, "results")
    discard L.geti(-1, leg.index)
    L.setfield(answer, "recorded")
    L.pop()
  of adaptive:
    discard L.getfield(1, "pending")
    discard L.getfield(-1, "step")
    L.setfield(answer, "step")
    L.pop()
  of finished:
    if not L.boolField(1, "cancel"):
      if L.getfield(1, "pending") == TTABLE and L.boolField(-1, "done"):
        let reason = L.textField(-1, "reason")
        L.setNote(if reason == "": none(string) else: some(reason))
      L.pop()
  of interpret: discard
  1

proc clearBatchField(L: PState, key: cstring) =
  L.pushnil()
  L.setfield(1, key)

proc pendingRemoteStep(L: PState, index: int): bool =
  ## Keep the adaptive pending call ahead of the legacy preparation list.
  if L.getfield(1, "pending") == TTABLE:
    if L.getfield(-1, "step") == TTABLE: return true
    L.pop()
  L.pop()
  if L.getfield(1, "steps") == TTABLE:
    return L.geti(-1, index) == TTABLE
  false

proc recordTerminalRequest(L: PState) =
  ## Preserve any original receipt and project only the matching retained request.
  if L.kind(2) != TTABLE: return
  let request = L.intField(1, "request")
  if request.isNone or request != L.intField(2, "id"): return
  let top = L.gettop()
  if L.getfield(1, "results") == TTABLE:
    let
      results = L.gettop()
      index = L.intField(1, "next").get(1)
    discard L.geti(results, index)
    let occupied = L.toBool(-1)
    L.pop()
    if not occupied and L.pendingRemoteStep(index):
      L.pushRecord(L.projectRemoteRequest(L.gettop(), 2, "", true))
      L.seti(results, index)
  L.settop(top)

proc luaFinishRemoteBatch(L: PState): cint {.cdecl.} =
  ## Settle the original terminal result and return whether the request journal can be cleared.
  let
    completed = remoteCompletion(L.toBool(3), L.boolField(1, "cancel"), L.toBool(5),
      L.toString(4), L.optionalTextField(1, "blocked"))
    release = not L.boolField(1, "keepRequest") and not L.toBool(6) and not L.toBool(7)
  L.recordTerminalRequest()
  L.pushstring(completed.state)
  L.setfield(1, "state")
  L.setNote(completed.blocked)
  L.clearBatchField("event")
  L.pushbool(release)
  1

proc appendAdaptiveReceipt(L: PState) =
  discard L.getfield(1, "history")
  let history = L.gettop()
  let next = L.remoteListSize(history, 4096) + 1
  discard L.getfield(1, "pending")
  let pending = L.gettop()
  L.createtable(0, 2)
  discard L.getfield(pending, "call")
  L.setfield(-2, "call")
  L.pushvalue(2)
  L.setfield(-2, "receipt")
  L.seti(history, next)
  L.pop(2)

proc luaRecordRemoteLeg(L: PState): cint {.cdecl.} =
  ## Save a typed result exactly once against the original pending call.
  let
    leg = L.savedLeg()
    receipt = L.readRemoteResult(2)
    custody = RemoteCustody(retainRequest: L.boolField(1, "keepRequest"),
      pendingAction: L.toBool(3), pendingTransfer: L.toBool(4), pendingTree: L.toBool(5))
    advance = advanceRemoteLeg(leg.kind, receipt, custody)
  case leg.kind
  of legacy:
    discard L.getfield(1, "results")
    L.pushvalue(2)
    L.seti(-2, leg.index)
    L.pop()
    if not advance.stop:
      L.pushinteger(leg.index + 1)
      L.setfield(1, "next")
      L.clearBatchField("speaking")
  of adaptive:
    L.appendAdaptiveReceipt()
    L.clearBatchField("pending")
    L.clearBatchField("speaking")
  of finished, interpret: discard
  if advance.stop: L.setNote(advance.blocked)
  if advance.clearRequest: L.clearBatchField("request")
  L.pushRecord(advance)
  1

proc luaRemoteTimeToClean(L: PState): cint {.cdecl.} =
  let deadline = L.numberField(1, "deadline").int64
  L.pushbool(remoteTimeToClean(L.boolField(1, "cancel"), L.boolField(1, "cleaning"),
    L.toNumber(2).int64, deadline))
  1

proc registerRemoteRuntime*(L: PState) =
  L.registerRemoteRequestResults()
  L.register("nativeRemoteDecision", luaRemoteDecision)
  L.register("nativeFinishRemoteBatch", luaFinishRemoteBatch)
  L.register("nativeRemoteWalkResult", luaRemoteWalkResult)
  L.register("nativeRemoteObservation", luaRemoteObservation)
  L.register("nativeRemoteSpeechResult", luaRemoteSpeechResult)
  L.register("nativeRemoteLeg", luaRemoteLeg)
  L.register("nativeRecordRemoteLeg", luaRecordRemoteLeg)
  L.register("nativeRemoteTimeToClean", luaRemoteTimeToClean)
