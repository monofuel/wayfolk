## Expose shared survival decisions to the actor's existing observation/action loop.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, survival_skills],
  ../observations/entities

proc real(L: PState, index: cint, field: cstring): Option[float64] =
  if L.getfield(index, field) == TNUMBER: result = some(L.toNumber(-1))
  L.pop()

proc hostile(L: PState, index: cint): Hostile =
  Hostile(id: L.intField(index, "id"), target: L.intField(index, "target"),
    `type`: L.optionalTextField(index, "type"), x: L.real(index, "x"),
    y: L.real(index, "y"), z: L.real(index, "z"), distance: L.real(index, "distance"),
    visible: some(L.boolField(index, "visible")), neutral: some(L.boolField(index, "neutral")),
    attackable: some(not L.provenFalse(index, "attackable")))

proc survivalRead(L: PState, index: cint): SurvivalRead =
  result = SurvivalRead(health: L.real(index, "health"), maxHealth: L.real(index, "maxHealth"),
    food: L.intField(index, "food"))
  var enemies: seq[Hostile]
  if L.getfield(index, "hostiles") == TTABLE:
    let rows = L.absIndex(-1)
    var i = 1
    while L.geti(rows, i) == TTABLE:
      enemies.add L.hostile(L.absIndex(-1))
      L.pop()
      inc i
    L.pop()
  L.pop()
  result.hostiles = some(enemies)

proc luaThreat(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.toNumber(3) - L.numberField(1, "at") > 60:
    L.pushnil()
    return 1
  let
    view = L.survivalRead(1)
    enemies = view.hostiles.get()
    tick = L.toNumber(3)
  var delays: Table[int, HostileDelay]
  L.pushnil()
  while L.next(2) != 0:
    let row = L.absIndex(-1)
    delays[L.toInt(-2).int] = HostileDelay(untilAt: L.numberField(row, "untilAt"),
      health: L.numberField(row, "health"), hidden: L.boolField(row, "hidden"), x: L.numberField(row, "x"),
      y: L.numberField(row, "y"), z: L.numberField(row, "z"))
    L.pop()
  for id in staleHostileDelays(enemies, delays, tick):
    delays.del id
    L.pushnil()
    L.seti(2, id)
  let chosen = selectThreat(enemies, delays, L.toInt(4).int, tick, view.health.get(0))
  if chosen.isNone:
    L.pushnil()
  else:
    discard L.getfield(1, "hostiles")
    discard L.geti(L.absIndex(-1), chosen.get() + 1)
  1

proc luaDefer(L: PState): cint {.cdecl.} =
  L.pushRecord(deferHostile(L.hostile(1), L.toNumber(2), L.toNumber(3)))
  1

proc luaResponse(L: PState): cint {.cdecl.} =
  L.pushRecord(defensiveResponse(L.hostile(1), L.survivalRead(2), L.toInt(3).int))
  1

proc luaRetreat(L: PState): cint {.cdecl.} =
  let offsets = retreatOffsets(L.toNumber(1), L.toNumber(2), L.hostile(3))
  L.pushRecord(@offsets)
  1

proc luaCounterstrike(L: PState): cint {.cdecl.} =
  L.pushbool(L.kind(1) == TTABLE and mayCounterstrike(L.hostile(1)))
  1

proc luaCare(L: PState): cint {.cdecl.} =
  L.pushbool(L.kind(1) == TTABLE and needsCare(L.survivalRead(1)))
  1

proc registerSurvival*(L: PState) =
  L.register("nativeSurvivalThreat", luaThreat)
  L.register("nativeSurvivalDelay", luaDefer)
  L.register("nativeDefensiveResponse", luaResponse)
  L.register("nativeRetreatOffsets", luaRetreat)
  L.register("nativeMayCounterstrike", luaCounterstrike)
  L.register("nativeNeedsSurvivalCare", luaCare)
