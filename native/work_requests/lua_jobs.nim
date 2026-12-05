## Retain the same durable job and decide which checkpoints may yield.

import
  ../[lua53, lua_fields],
  ./journal

proc pushPayloadId(L: PState, payload: cint) =
  if L.kind(payload) == TTABLE: discard L.getfield(payload, "id")
  else: L.pushnil()

proc luaStartJob(L: PState): cint {.cdecl.} =
  ## Preserve the existing job table on an exact kind and payload-ID match.
  let kind = L.toString(2)
  var same = false
  if L.kind(1) == TTABLE and L.textField(1, "kind") == kind:
    discard L.getfield(1, "payload")
    L.pushPayloadId(-1)
    L.pushPayloadId(3)
    same = L.rawEqual(-1, -2) != 0
    L.pop(3)
  if same:
    L.pushvalue(1)
  else:
    L.pushRecord(startingJob(L.toString(4), kind, L.toInt(5)))
    for field in ["payload".cstring, "plan"]:
      if L.toBool(3): L.pushvalue(3)
      else: L.createtable(0, 0)
      L.setfield(-2, field)
    for field in ["progress".cstring, "temporary", "excavations"]:
      L.createtable(0, 0)
      L.setfield(-2, field)
  L.pushbool(same)
  2

proc luaUpdateJobPlan(L: PState): cint {.cdecl.} =
  ## Carry interrupted tool, trade and scaffold work forward in the same plan.
  let previous = L.getfield(1, "plan")
  for field in ["toolPreparation".cstring, "trade", "treeScaffold"]:
    discard L.getfield(2, field)
    let supplied = L.toBool(-1)
    L.pop()
    if not supplied:
      if previous == TTABLE: discard L.getfield(-1, field)
      else: L.pushnil()
      L.setfield(2, field)
  L.pushvalue(2)
  L.setfield(1, "plan")
  0

proc luaUpdateJobCheckpoint(L: PState): cint {.cdecl.} =
  ## Survival can update the actual pose without replacing interrupted job progress.
  if L.toBool(2) and not L.toBool(4):
    discard L.getfield(2, "phase")
    if L.toBool(-1): L.setfield(1, "phase")
    else: L.pop()
    L.pushvalue(2)
    L.setfield(1, "progress")
  L.pushRecord(JobPose(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z")))
  L.setfield(1, "position")
  0

proc luaJobCanYield(L: PState): cint {.cdecl.} =
  ## Wait for grounded feet and a settled action before handing over control.
  discard L.getfield(1, "pending")
  L.pushbool(jobCanYield(L.toBool(2), L.toBool(-1)))
  1

proc registerJobCheckpoints*(L: PState) =
  ## Support the shared actor task runner without moving game inputs into the journal.
  L.register("nativeStartJob", luaStartJob)
  L.register("nativeUpdateJobPlan", luaUpdateJobPlan)
  L.register("nativeUpdateJobCheckpoint", luaUpdateJobCheckpoint)
  L.register("nativeJobCanYield", luaJobCanYield)
