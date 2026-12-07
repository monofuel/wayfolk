## Adapt the existing saved crafting library to the typed routine workflow.

import
  std/options,
  ../[craft_outcomes, game_actions, lua_fields, lua53, lua_values],
  ./routines

proc routineOutputs(L: PState, rows: cint): seq[RequestedItem] =
  if L.kind(rows) != TTABLE: return
  var index = 1
  while L.geti(rows, index) == TTABLE:
    result.add RequestedItem(item: L.textField(-1, "item"), count: L.intField(-1, "count").get(0))
    L.pop()
    inc index
  L.pop()

proc savedRoutine(L: PState, index: cint): CraftRoutine =
  result = CraftRoutine(key: L.textField(index, "key"), name: L.textField(index, "name"),
    owner: L.textField(index, "owner"), scope: L.textField(index, "scope"),
    source: L.optionalTextField(index, "source"), baseVersion: L.intField(index, "baseVersion"),
    version: L.intField(index, "version"), lastRequest: L.intField(index, "lastRequest"))
  discard L.getfield(index, "outputs")
  result.outputs = L.routineOutputs(L.absIndex(-1))
  L.pop()

proc library(L: PState): seq[CraftRoutine] =
  if L.kind(1) != TTABLE: return
  var index = 1
  while L.geti(1, index) == TTABLE:
    result.add L.savedRoutine(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()

proc luaVisibleRoutines(L: PState): cint {.cdecl.} =
  let entries = L.library()
  let actor = if L.kind(2) == TSTRING: L.toString(2) else: ""
  L.createtable(entries.len.cint, 0)
  var shown = 0
  for index, entry in entries:
    if routineVisible(entry.scope, entry.owner, actor, L.toBool(3)):
      discard L.geti(1, index + 1)
      inc shown
      L.seti(-2, shown)
  1

proc luaFindRoutine(L: PState): cint {.cdecl.} =
  let name = if L.kind(2) == TSTRING: L.toString(2) else: ""
  let actor = if L.kind(3) == TSTRING: L.toString(3) else: ""
  let selected = findRoutine(L.library(), name, actor, L.toBool(4))
  if selected.index >= 0:
    discard L.geti(1, selected.index + 1)
    return 1
  L.pushnil()
  L.pushstring(selected.problem)
  2

proc luaDraftRoutine(L: PState): cint {.cdecl.} =
  let name = if L.kind(2) == TSTRING: L.toString(2) else: ""
  let actor = if L.kind(4) == TSTRING: L.toString(4) else: ""
  let source = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  let drafted = draftRoutine(L.library(), name, actor, source, L.toBool(6), L.routineOutputs(3))
  L.pushRecord(drafted.routine)
  if drafted.routine.isSome: return 1
  L.pushstring(drafted.problem)
  2

proc deliveredOutputs(L: PState): seq[CraftOutputProgress] =
  if L.getfield(2, "outputs") == TTABLE:
    let rows = L.absIndex(-1)
    var index = 1
    while L.geti(rows, index) == TTABLE:
      result.add CraftOutputProgress(count: L.intField(-1, "count").get(0),
        delivered: L.intField(-1, "delivered").get(0), unsupported: L.optionalTextField(-1, "unsupported"))
      L.pop()
      inc index
    L.pop()
  L.pop()

proc luaCompleteRoutine(L: PState): cint {.cdecl.} =
  if L.kind(2) != TTABLE or L.boolField(2, "skillRecorded"): return 0
  if L.getfield(2, "skill") != TTABLE: return 0
  let spec = L.savedRoutine(L.absIndex(-1))
  L.pop()
  let identity = L.intField(2, "id")
  let completion = completeRoutine(L.library(), spec, L.deliveredOutputs(), identity, L.boolField(2, "learnSkill"))
  if completion.learned.isSome:
    L.pushRecord(completion.learned.get())
    L.seti(1, completion.index + 1)
  elif completion.recordRun:
    discard L.geti(1, completion.index + 1)
    L.pushinteger(L.intField(-1, "successes").get(0) + 1)
    L.setfield(-2, "successes")
    L.pushRecord(identity)
    L.setfield(-2, "lastRequest")
    L.pop()
  if completion.notice != "": L.pushstring(completion.notice) else: L.pushnil()
  L.pushbool(completion.recorded)
  L.pushbool(completion.recordRun or completion.learned.isSome)
  3

proc registerCraftRoutines*(L: PState) =
  L.register("nativeVisibleRoutines", luaVisibleRoutines)
  L.register("nativeFindRoutine", luaFindRoutine)
  L.register("nativeDraftRoutine", luaDraftRoutine)
  L.register("nativeCompleteRoutine", luaCompleteRoutine)
