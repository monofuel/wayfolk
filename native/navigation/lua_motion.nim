## Adapt live movement observations without emitting movement inputs.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ./[walking, walking_motion]

proc actorFeet(L: PState): Feet =
  Feet(x: L.numberField(1, "x"), y: L.numberField(1, "y"), z: L.numberField(1, "z"))

proc luaWalkingFeetLevel(L: PState): cint {.cdecl.} =
  L.pushinteger(walkingFeetLevel(L.actorFeet(), L.boolField(1, "onGround"), L.toString(2)))
  1

proc luaReachedWalkingLevel(L: PState): cint {.cdecl.} =
  L.pushbool(reachedWalkingLevel(L.actorFeet(), L.boolField(1, "onGround"), L.toNumber(2),
    L.toBool(3), L.toString(4), L.toString(5), L.toString(6)))
  1

proc luaWalkingMotion(L: PState): cint {.cdecl.} =
  let
    target = WalkNode(x: L.toNumber(2), y: L.toNumber(3), z: L.toNumber(4))
    gate = if L.kind(8) == TTABLE:
      some(WalkNode(x: L.numberField(8, "x"), z: L.numberField(8, "z")))
    else: none(WalkNode)
  L.pushRecord(walkingMotion(L.actorFeet(), L.boolField(1, "onGround"), target,
    L.toNumber(5), L.toString(6), L.toBool(7), L.toBool(9), gate))
  1

proc observedBlock(L: PState, index: cint): string =
  if L.kind(index) == TTABLE: L.textField(index, "block") else: ""

proc luaGateWalkable(L: PState): cint {.cdecl.} =
  let opened = L.kind(1) == TTABLE and L.boolField(1, "open")
  L.pushbool(gateWalkable(L.observedBlock(1), L.observedBlock(2), L.observedBlock(3),
    L.observedBlock(4), opened, L.toBool(5)))
  1

proc registerWalkingMotion*(L: PState) =
  L.register("nativeWalkingFeetLevel", luaWalkingFeetLevel)
  L.register("nativeReachedWalkingLevel", luaReachedWalkingLevel)
  L.register("nativeWalkingMotion", luaWalkingMotion)
  L.register("nativeGateWalkable", luaGateWalkable)
