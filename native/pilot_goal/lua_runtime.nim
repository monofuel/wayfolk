## Apply typed Autopilot lifecycle and output decisions to the saved Lua fields.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ./runtime

proc truthyField(L: PState, index: cint, key: cstring): bool =
  discard L.getfield(index, key)
  result = L.toBool(-1)
  L.pop()

proc luaPilotControlDecision(L: PState): cint {.cdecl.} =
  var state: PilotControlState
  if L.kind(3) == TTABLE:
    state = PilotControlState(exists: true, planned: L.truthyField(3, "plan"),
      retainsCut: L.truthyField(3, "workBlock"), phase: L.textField(3, "phase"),
      previous: L.textField(3, "previous"))
    let key = L.textField(3, "key")
    state.pending = key != "" and key == L.toString(4)
  L.pushRecord(pilotControlDecision(L.toString(1), L.toString(2), state))
  1

proc pilotReceipt(L: PState, extracting: bool): PilotStepReceipt =
  result = PilotStepReceipt(requested: L.intField(1, "count").get(0),
    harvested: L.intField(1, "harvested").get(0), target: L.intField(1, "target"),
    cutPending: L.truthyField(1, "cut") or L.truthyField(2, "workBlock"), extracting: extracting)
  if L.getfield(1, "smelt") == TTABLE:
    result.furnacePending = L.truthyField(L.gettop(), "pending")
  L.pop()
  if L.getfield(2, "tree") == TTABLE:
    let tree = L.gettop()
    result.treeStarted = L.truthyField(tree, "started") and not L.truthyField(tree, "finished")
  L.pop()

proc luaPilotOutputProgress(L: PState): cint {.cdecl.} =
  let receipt = L.pilotReceipt(L.textField(2, "action") == "mine_resource")
  L.pushRecord(pilotOutputProgress(receipt, L.toInt(3).int))
  1

proc luaSettlePilotOutput(L: PState): cint {.cdecl.} =
  let item = L.textField(1, "item")
  let confirmation = pilotOutputConfirmation(item, L.intField(1, "target"),
    L.intField(3, item.cstring).get(0), L.intField(2, "index").get())
  if confirmation.count.isNone:
    L.pushstring(confirmation.problem)
    return 1
  L.pushinteger(confirmation.count.get())
  L.setfield(1, "confirmed")
  L.pushinteger(confirmation.index)
  L.setfield(2, "index")
  L.pushnil()
  1

proc luaPilotAcquisition(L: PState): cint {.cdecl.} =
  let receipt = L.pilotReceipt(L.truthyField(1, "extractOnly"))
  L.pushRecord(pilotAcquisition(L.textField(1, "item"), receipt, L.toInt(3).int))
  1

proc feet(L: PState, row: cint): Feet =
  Feet(x: L.numberField(row, "x"), y: L.numberField(row, "y"), z: L.numberField(row, "z"))

proc luaPilotSupplyWork(L: PState): cint {.cdecl.} =
  let hasBatch = L.kind(1) == TTABLE
  let pending = hasBatch and L.truthyField(1, "cut")
  let requested = if hasBatch: L.intField(1, "count").get(0) else: 0
  let harvested = if hasBatch: L.intField(1, "harvested").get(0) else: 0
  L.pushRecord(pilotSupplyWork(hasBatch, pending, requested, harvested, L.toInt(2).int, L.toInt(3).int))
  1

proc luaFarthestBuildCell(L: PState): cint {.cdecl.} =
  var coordinates: array[6, int]
  for i in 0..<coordinates.len:
    discard L.geti(1, i + 1)
    coordinates[i] = L.toInt(-1).int
    L.pop()
  let low = PilotCell(x: coordinates[0], y: coordinates[1], z: coordinates[2])
  let high = PilotCell(x: coordinates[3], y: coordinates[4], z: coordinates[5])
  L.pushRecord(farthestBuildCell(low, high, L.feet(2)))
  1

proc luaRecordedWalkSupport(L: PState): cint {.cdecl.} =
  L.pushstring(recordedWalkSupport(L.feet(1)))
  1

proc luaPilotTurn(L: PState): cint {.cdecl.} =
  L.pushRecord(pilotTurn(L.toString(1), L.toBool(2), L.toBool(3)))
  1

proc registerPilotRuntime*(L: PState) =
  L.register("nativePilotControlDecision", luaPilotControlDecision)
  L.register("nativePilotOutputProgress", luaPilotOutputProgress)
  L.register("nativeSettlePilotOutput", luaSettlePilotOutput)
  L.register("nativePilotAcquisition", luaPilotAcquisition)
  L.register("nativePilotSupplyWork", luaPilotSupplyWork)
  L.register("nativeFarthestBuildCell", luaFarthestBuildCell)
  L.register("nativeRecordedWalkSupport", luaRecordedWalkSupport)
  L.register("nativePilotTurn", luaPilotTurn)
