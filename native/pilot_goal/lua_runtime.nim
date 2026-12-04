## Apply typed Autopilot lifecycle and output decisions to the saved Lua fields.

import
  std/options,
  ../[lua53, lua_fields],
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

proc luaPilotOutputProgress(L: PState): cint {.cdecl.} =
  var receipt = PilotStepReceipt(requested: L.intField(1, "count").get(0),
    harvested: L.intField(1, "harvested").get(0), target: L.intField(1, "target"),
    cutPending: L.truthyField(1, "cut") or L.truthyField(2, "workBlock"),
    extracting: L.textField(2, "action") == "mine_resource")
  if L.getfield(1, "smelt") == TTABLE:
    receipt.furnacePending = L.truthyField(L.gettop(), "pending")
  L.pop()
  if L.getfield(2, "tree") == TTABLE:
    let tree = L.gettop()
    receipt.treeStarted = L.truthyField(tree, "started") and not L.truthyField(tree, "finished")
  L.pop()
  L.pushRecord(pilotOutputProgress(receipt, L.toInt(3).int))
  1

proc registerPilotRuntime*(L: PState) =
  L.register("nativePilotControlDecision", luaPilotControlDecision)
  L.register("nativePilotOutputProgress", luaPilotOutputProgress)
