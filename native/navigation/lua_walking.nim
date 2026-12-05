## Supply confirmed route legs to the actor's ordinary walking controls.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ./walking

proc readFeet(L: PState, index: cint): Feet =
  ## Read the position from the latest actor snapshot.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc readNode(L: PState, index: cint): WalkNode =
  ## Keep the actual node position, observed water flag and gate elevation.
  let row = L.absIndex(index)
  result = WalkNode(x: L.numberField(row, "x"), y: L.numberField(row, "y"),
    z: L.numberField(row, "z"), gateY: L.intField(row, "gateY"))
  if L.getfield(row, "water") == TBOOLEAN: result.water = some(L.toBool(-1))
  L.pop()

proc readSupport(L: PState, index: cint): Option[TerrainCell] =
  ## Keep an explicit excluded floor block distinct from ordinary walking.
  if L.kind(index) == TTABLE:
    some((L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get()))
  else: none(TerrainCell)

proc luaWalkWaypoints(L: PState): cint {.cdecl.} =
  ## Return candidate query waypoints toward the original destination.
  L.pushRecord(walkWaypoints(L.toNumber(1), L.toNumber(2), L.readFeet(3)))
  1

proc luaUsesWalkSupport(L: PState): cint {.cdecl.} =
  ## Check the real standing support against the explicit protected cell.
  let support = L.readSupport(4)
  L.pushbool(support.isSome and Feet(x: L.toNumber(1), y: L.toNumber(2),
    z: L.toNumber(3)).usesWalkSupport(support.get()))
  1

proc luaWalkingCourse(L: PState): cint {.cdecl.} =
  ## Read the actual engine path once and return reusable straight runs.
  var
    nodes: seq[WalkNode]
    index = 1
  while L.geti(1, index) == TTABLE:
    nodes.add L.readNode(-1)
    L.pop()
    inc index
  L.pop()
  L.pushRecord(walkingCourse(nodes, L.readSupport(2)))
  1

proc courseNode(L: PState, course: cint, index: int): WalkNode =
  ## Read the path node retained in a typed course entry.
  discard L.geti(course, index)
  discard L.getfield(-1, "node")
  result = L.readNode(-1)
  L.pop(2)

proc luaWalkingLeg(L: PState): cint {.cdecl.} =
  ## Choose the actual next walking leg from the live actor position.
  let
    index = L.toInt(2).int
    actor = L.readFeet(3)
    node = L.courseNode(1, index)
  discard L.geti(1, index)
  let row = WalkCourseNode(node: node, last: L.intField(-1, "last").get(index),
    axis: case L.textField(-1, "axis")
      of "x": waX
      of "z": waZ
      else: waNone)
  L.pop()
  let
    last = walkingLegEnd(row, index, actor)
    target = if last == index: node else: L.courseNode(1, last)
    previous = if index > 1: some(L.courseNode(1, index - 1)) else: none(WalkNode)
  L.pushRecord(walkingLeg(target, previous, last, actor))
  1

proc registerWalking*(L: PState) =
  ## Share route decisions between ordinary companions and the Autopilot adapter.
  L.register("nativeWalkWaypoints", luaWalkWaypoints)
  L.register("nativeUsesWalkSupport", luaUsesWalkSupport)
  L.register("nativeWalkingCourse", luaWalkingCourse)
  L.register("nativeWalkingLeg", luaWalkingLeg)
