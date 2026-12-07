## Retain the same durable job and decide which checkpoints may yield.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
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

proc sameHousePlan(L: PState, original, refreshed: cint): bool =
  ## Keep materials with the same saved shell, footprint and doorway.
  if L.textField(original, "door") == "": return false
  for field in ["x0".cstring, "x1", "z0", "z1", "floorY", "height", "doorX", "doorZ"]:
    if L.intField(original, field) != L.intField(refreshed, field): return false
  for field in ["planks".cstring, "door", "log", "material"]:
    if L.textField(original, field) != L.textField(refreshed, field): return false
  true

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
  if previous == TTABLE and L.sameHousePlan(L.absIndex(-1), 2):
    let oldPlan = L.absIndex(-1)
    let keep = L.getfield(2, "houseMaterials") == TNIL
    L.pop()
    if keep:
      discard L.getfield(oldPlan, "houseMaterials")
      L.setfield(2, "houseMaterials")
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

proc fieldPresent(L: PState, index: cint, key: cstring): bool =
  discard L.getfield(index, key)
  result = L.toBool(-1)
  L.pop()

proc readJobCustody(L: PState, index: cint, transfer: bool): JobCustody =
  if L.kind(index) != TTABLE: return
  result = JobCustody(id: L.textField(index, "id"), kind: L.textField(index, "kind"),
    pending: L.fieldPresent(index, "pending"), transfer: transfer)
  if result.kind != "trade": return
  if L.getfield(index, "plan") == TTABLE:
    if L.getfield(-1, "trade") == TTABLE:
      let row = L.gettop()
      result.cancelledTrade = L.boolField(row, "cancelled")
      result.tradeComplete = L.boolField(row, "complete")
      result.tradePending = L.fieldPresent(row, "pending")
      result.acquired = L.intField(row, "acquired")
      result.stored = L.intField(row, "stored")
      if L.getfield(row, "holding") == TTABLE:
        result.holding = L.intField(-1, "count") != some(0)
      else:
        result.holding = L.toBool(-1)
      L.pop()
    L.pop()
  L.pop()

proc luaJobConclusion(L: PState): cint {.cdecl.} =
  let returnedFalse = L.kind(2) == TBOOLEAN and not L.toBool(2)
  L.pushRecord(jobConclusion(L.toBool(1), returnedFalse, L.boolField(3, "job"),
    L.textField(3, "jobId"), L.textField(3, "name"), L.readJobCustody(4, L.toBool(5))))
  1

proc luaNextJobRecovery(L: PState): cint {.cdecl.} =
  var state = JobRecoveryRead(transfer: L.toBool(2), storageHandler: L.toBool(4),
    requestedChestHandler: L.toBool(5))
  if L.getfield(1, "plan") == TTABLE:
    let plan = L.gettop()
    state.scaffold = L.fieldPresent(plan, "treeScaffold")
    state.trade = L.fieldPresent(plan, "trade")
  L.pop()
  let kind = L.getfield(1, "pending")
  state.pending = L.toBool(-1)
  if kind == TTABLE:
    state.pendingKind = L.textField(-1, "kind")
    state.pendingOriginal = L.textField(-1, "original")
  L.pop()
  L.pushRecord(nextJobRecovery(state, L.toInt(3).int))
  1

proc registerJobCheckpoints*(L: PState) =
  ## Support the shared actor task runner without moving game inputs into the journal.
  L.register("nativeStartJob", luaStartJob)
  L.register("nativeUpdateJobPlan", luaUpdateJobPlan)
  L.register("nativeUpdateJobCheckpoint", luaUpdateJobCheckpoint)
  L.register("nativeJobCanYield", luaJobCanYield)
  L.register("nativeJobConclusion", luaJobConclusion)
  L.register("nativeNextJobRecovery", luaNextJobRecovery)
