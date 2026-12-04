## Adapt persisted Lua metrics and outcomes to the typed upkeep rules.

import
  std/options,
  ../[lua53, lua_fields],
  ./chore_outcome

proc noteAt(L: PState, index: cint): Option[string] =
  if L.kind(index) == TSTRING: some(L.toString(index)) else: none(string)

proc luaChoreOutcome(L: PState): cint {.cdecl.} =
  var previous: ChoreMetrics
  if L.kind(1) == TTABLE:
    previous.completed = L.intField(1, "completed").get(0)
    previous.blocked = L.intField(1, "blocked").get(0)
    previous.waits = L.intField(1, "waits").get(0)
  L.pushRecord(choreOutcome(previous, L.toString(2), L.toString(3), L.toBool(4),
    L.toInt(5).int, L.noteAt(6), L.noteAt(7), L.noteAt(8)))
  1

proc luaHomesteadRest(L: PState): cint {.cdecl.} =
  L.pushRecord(homesteadRest(L.toBool(1), L.toString(2), L.noteAt(3), L.noteAt(4)))
  1

proc registerUpkeepOutcomes*(L: PState) =
  L.register("nativeChoreOutcome", luaChoreOutcome)
  L.register("nativeHomesteadRest", luaHomesteadRest)
