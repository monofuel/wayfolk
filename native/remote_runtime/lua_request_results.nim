## Project saved actor requests into typed remote action receipts.

import
  std/[options, strutils],
  ../[lua53, lua_fields, remote_wire],
  ../policy/actors,
  ../structure_skills/lua_building,
  request_results

proc storedItem(L: PState; row: cint; item: string): int =
  ## Read the confirmed number stored for the original item.
  if L.getfield(row, "stored") == TTABLE:
    result = L.intField(-1, item.cstring).get(0)
  L.pop()

proc requestProgress(L: PState; goal: RemoteRequestGoal; request: cint): RemoteRequestProgress =
  ## Read only the saved effects relevant to this kind of request.
  if L.kind(request) != TTABLE: return
  result.done = L.textField(request, "status") == "done"
  result.error = L.optionalTextField(request, "error")
  case goal.skill
  of rsWood:
    if L.getfield(request, "wood") == TTABLE: result.count = L.storedItem(-1, goal.item)
    L.pop()
  of rsCraft:
    if L.getfield(request, "outputs") == TTABLE:
      if L.geti(-1, 1) == TTABLE:
        result.count = L.intField(-1, "delivered").get(0)
        result.unsupported = L.optionalTextField(-1, "unsupported")
      L.pop()
    L.pop()
  of rsMine:
    result.count = L.storedItem(request, goal.item)
  of rsBuild:
    if L.getfield(request, "structurePlan") == TTABLE:
      result.placed = L.intField(-1, "placed").get(0)
      if L.getfield(-1, "cells") == TTABLE:
        result.needed = some(L.rawLen(-1).int)
      L.pop()
    L.pop()
  of rsWalk, rsSay, rsObserve: discard

proc projectRemoteRequest*(L: PState; step, request: cint; category: string; incomplete: bool): RemoteResult =
  ## Project the exact request and saved effects into the controller result.
  let goal = RemoteRequestGoal(skill: parseEnum[RemoteSkill](L.textField(step, "skill")),
    item: L.textField(step, "item"), count: L.intField(step, "count").get(0),
    shape: L.textField(step, "shape"), material: L.textField(step, "material"),
    destination: L.optionalTextField(step, "destination"), category: category)
  remoteRequestResult(goal, L.requestProgress(goal, request), incomplete)

proc luaRemoteRequestResult(L: PState): cint {.cdecl.} =
  L.pushRecord(L.projectRemoteRequest(1, 2, L.toString(3), L.toBool(4)))
  1

proc luaRemoteMiningRequest(L: PState): cint {.cdecl.} =
  L.pushRecord(remoteMiningRequest(L.textField(1, "item"), L.intField(1, "count").get(0),
    L.toBool(2), L.toString(3), L.optionalTextField(1, "destination")))
  1

proc luaRemoteCraftRequest(L: PState): cint {.cdecl.} =
  ## Bind a validated craft to the normal actor request format.
  L.pushRecord(remoteCraftRequest(L.textField(1, "item"), L.intField(1, "count").get(0),
    L.optionalTextField(1, "destination"), itemIds))
  1

proc luaRemoteStructureRequest(L: PState): cint {.cdecl.} =
  ## Bind the valid original structure before performing any physical site observation.
  L.pushRecord(remoteStructureRequest(L.readStructureSpec(1), L.textField(1, "material"), itemIds))
  1

proc optionalNumber(L: PState, row: cint, name: cstring): Option[float] =
  if L.getfield(row, name) == TNUMBER: result = some(L.toNumber(-1))
  L.pop()

proc luaRemoteRetryWait(L: PState): cint {.cdecl.} =
  let
    skill = parseEnum[RemoteSkill](L.textField(1, "skill"))
    request = RemoteRequestRetry(status: L.textField(2, "status"), reason: L.textField(2, "error"),
      at: L.optionalNumber(2, "retryAt"), noProgress: L.optionalNumber(2, "noProgress"))
  L.pushRecord(remoteRetryWait(skill, request, L.toNumber(3), L.toNumber(4)))
  1

proc registerRemoteRequestResults*(L: PState) =
  ## Use one saved-work projection for ordinary and interrupted remote outcomes.
  L.register("nativeRemoteRequestResult", luaRemoteRequestResult)
  L.register("nativeRemoteMiningRequest", luaRemoteMiningRequest)
  L.register("nativeRemoteCraftRequest", luaRemoteCraftRequest)
  L.register("nativeRemoteStructureRequest", luaRemoteStructureRequest)
  L.register("nativeRemoteRetryWait", luaRemoteRetryWait)
