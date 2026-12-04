## Adapt the actor checkpoint and position to remote runtime decisions.

import
  std/options,
  ../[lua53, lua_fields, remote_runtime, remote_wire]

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

proc luaRemoteCompletion(L: PState): cint {.cdecl.} =
  let blocked = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  L.pushRecord(remoteCompletion(L.toBool(1), L.toBool(2), L.toBool(3), L.toString(4), blocked))
  1

proc luaRemoteWalkResult(L: PState): cint {.cdecl.} =
  let failure = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  L.pushRecord(remoteWalkResult(L.position(1), L.position(2), L.toBool(3), L.boolField(2, "onGround"), failure))
  1

proc registerRemoteRuntime*(L: PState) =
  L.register("nativeRemoteDecision", luaRemoteDecision)
  L.register("nativeRemoteCompletion", luaRemoteCompletion)
  L.register("nativeRemoteWalkResult", luaRemoteWalkResult)
