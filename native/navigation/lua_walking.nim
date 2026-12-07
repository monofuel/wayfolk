## Supply confirmed route legs to the actor's ordinary walking controls.

import
  std/[math, options, tables],
  ../[lua53, lua_fields, lua_values, navigation, terrain_skills],
  ../terrain_skills/survey_windows,
  ./[local_walk, lua_motion, survey_walk, walking]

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
  L.pushRecord(walkWaypoints(L.toNumber(1), L.toNumber(2), L.readFeet(3), L.toBool(4)))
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

proc luaLocalWalkStance(L: PState): cint {.cdecl.} =
  L.pushbool(localWalkStance(L.toString(1), L.toString(2), L.toString(3)))
  1

proc walkingExclusion(L: PState, index: cint): Option[WalkExclusion] =
  ## Decode the optional crop footprint for the current walking job.
  if L.kind(index) != TTABLE: return
  some((L.intField(index, "x0").get(), L.intField(index, "x1").get(),
    L.intField(index, "z0").get(), L.intField(index, "z1").get()))

proc luaSurveyWalkWindow(L: PState): cint {.cdecl.} =
  ## Return the block observations needed for this recovery leg.
  L.pushRecord(surveyWalkWindow(L.readFeet(1), L.toNumber(2), L.toNumber(3)))
  1

proc surveyCoordinate(L: PState, index: cint): RouteCell =
  ## Read an exact observed block coordinate.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc surveyCorner(L: PState, bounds: cint, side: cstring): RouteCell =
  ## Read one named corner of the retained survey.
  discard L.getfield(bounds, side)
  result = L.surveyCoordinate(L.absIndex(-1))
  L.pop()

proc readSurveyTerrain(L: PState, bounds, batches: cint): Terrain =
  ## Keep the separate observed boxes and their real block names.
  result.low = L.surveyCorner(bounds, "low")
  result.high = L.surveyCorner(bounds, "high")
  for batchIndex in 1..SurveyPieceCount:
    if L.geti(batches, batchIndex) != TTABLE:
      raise newException(ValueError, "the walking terrain observation is incomplete")
    let batch = L.absIndex(-1)
    for row in 1..SurveyTileEdge ^ 3:
      let kind = L.geti(batch, row)
      if kind == TTABLE:
        let point = L.surveyCoordinate(L.absIndex(-1))
        result.blocks[point] = L.textField(-1, "block")
        if L.boolField(-1, "preferred"): result.preferred[point] = true
      L.pop()
      if kind != TTABLE: break
    L.pop()

proc luaSurveyWalkCourse(L: PState): cint {.cdecl.} =
  ## Produce supported movement legs from the completed actor observations.
  var terrain = L.readSurveyTerrain(1, 2)
  let actor = L.readFeet(3)
  let start: RouteCell = (floor(actor.x).int, L.toInt(4).int, floor(actor.z).int)
  let course = surveyWalkCourse(terrain, L.walkingExclusion(8), start,
    L.toNumber(5), L.toNumber(6), L.toNumber(7), L.toInt(9).int)
  L.pushRecord(course)
  1

proc luaLocalWalkStep(L: PState): cint {.cdecl.} =
  ## Memoize only the cells the typed recovery planner needs from the actor.
  var observed: Table[TerrainCell, string]
  proc blockAt(cell: TerrainCell): string =
    if cell in observed: return observed[cell]
    L.pushvalue(4)
    L.pushinteger(cell.x)
    L.pushinteger(cell.y)
    L.pushinteger(cell.z)
    let issue = L.call(3, 1, 240)
    if issue.len > 0: raise newException(ValueError, issue)
    result = L.toString(-1)
    L.pop()
    observed[cell] = result
  let top = L.gettop()
  try:
    let step = localWalkStep(L.readFeet(3), L.toNumber(1), L.toNumber(2), L.walkingExclusion(5), blockAt)
    if step.isSome:
      let (x, y, z) = step.get()
      L.pushRecord(@[x, y, z])
    else: L.pushnil()
  except ValueError:
    L.settop(top)
    L.pushnil()
  1

proc registerWalking*(L: PState) =
  ## Share route decisions between ordinary companions and the Autopilot adapter.
  L.registerWalkingMotion()
  L.register("nativeWalkWaypoints", luaWalkWaypoints)
  L.register("nativeUsesWalkSupport", luaUsesWalkSupport)
  L.register("nativeWalkingCourse", luaWalkingCourse)
  L.register("nativeWalkingLeg", luaWalkingLeg)
  L.register("nativeSurveyWalkWindow", luaSurveyWalkWindow)
  L.register("nativeSurveyWalkCourse", luaSurveyWalkCourse)
  L.register("nativeLocalWalkStance", luaLocalWalkStance)
  L.register("nativeLocalWalkStep", luaLocalWalkStep)
