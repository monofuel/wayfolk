## Adapt the observed road survey to one two-wide route comparison.

import
  std/[algorithm, options, sets, strutils, tables],
  ../[lua53, lua_fields, lua_values, navigation],
  ../observations/queries,
  ../terrain_skills,
  ../terrain_skills/[lua_box, survey_windows],
  ./[building, lua_plan, lua_protection, lua_road_endpoints, lua_road_records, lua_road_restoration,
    lua_road_survey, road_grade, road_materials, road_records, road_traversal, wide_roads]

type
  RoadSourcePlan = object
    source: Option[BlockPosition]
    road: string
    roads, count, approachRange: int
    candidates: seq[RoadSourceCandidate]

  WideningLandUse = tuple[buildings, cane, farms, farm: cint]

proc luaPendingRoadDestination(L: PState): cint {.cdecl.} =
  ## Read the same saved road order and currently known destination IDs used for homestead work.
  discard L.getfield(1, "home")
  let homeKnown = L.toBool(-1)
  L.pop()
  var destinations: seq[string]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING:
      let id = L.toString(-2)
      if id != "home": destinations.add id
    L.pop()
  var roads: seq[RetainedRoadWork]
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-1) == TTABLE:
      let row = L.gettop()
      roads.add RetainedRoadWork(destination: L.textField(row, "destination"), state: L.textField(row, "state"),
        progress: L.intField(row, "progress").get(0), width: L.intField(row, "width").get(0))
    L.pop()
  L.pushRecord(pendingRoadDestination(homeKnown, destinations, roads))
  1

proc luaRoadTiles(L: PState): cint {.cdecl.} =
  ## Expose saved positions and confirmed slab steps without changing the saved format.
  let fallback = if L.kind(1) == TSTRING: some(L.toString(1)) else: none(string)
  try:
    var tiles = readRoadTiles([L.toString(2), L.toString(3), L.toString(4)], fallback)
    L.readRoadSteps(5, tiles)
    L.pushRecord(tiles)
    1
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
    2

proc luaRequestedRoadId(L: PState): cint {.cdecl.} =
  ## Return the same identity used to retain this requested connection.
  L.pushstring(requestedRoadId(L.toString(1), L.roadPosition(2), L.roadPosition(3)))
  1

proc luaRoadSurveyWindow(L: PState): cint {.cdecl.} =
  ## Return the bounded geometry of one road survey, if the endpoints fit.
  L.pushRecord(roadSurveyWindow(L.roadPosition(1), L.roadPosition(2)))
  1

proc roadPositions(L: PState, list: cint): seq[RouteCell] =
  var row = 1
  while L.geti(list, row) == TTABLE:
    result.add L.roadPosition(L.gettop())
    L.pop()
    inc row
  L.pop()

proc luaSavedRoadPlan(L: PState): cint {.cdecl.} =
  ## Turn the actual route and surveyed support into one durable road row.
  if L.kind(1) != TTABLE or not requestedRoadRouteFits(L.rawLen(1).int):
    L.pushnil()
    L.pushstring("no short supported road route preserves the buildings and farm")
    return 2
  var request = RoadRequestPlan(source: L.roadPosition(2), target: L.roadPosition(3),
    destination: L.textField(4, "destination"), label: L.textField(4, "label"),
    surface: L.textField(4, "surface"), material: L.textField(4, "block"), sourceRoad: L.optionalTextField(4, "sourceRoad"))
  if L.kind(7) == TTABLE:
    request.previousRoute = L.optionalTextField(7, "route")
    request.previousShoulder = L.optionalTextField(7, "shoulder")
    request.previousRetained = L.optionalTextField(7, "retained")
  proc existingAt(cell: RouteCell): string =
    ## Keep the surface of a previously observed physical road.
    L.textField(5, cell.surveyCellKey().cstring)
  proc observedAt(cell: RouteCell): string =
    ## Read the actual support below this planned foot position.
    L.textField(6, cell.surveyCellKey().cstring)
  let plan = savedRoadPlan(request, L.roadPositions(1), existingAt, observedAt)
  L.pushRecord(plan)
  if plan.isNone:
    L.pushstring("road route has unknown support")
    return 2
  1

proc observedRoadTiles(L: PState, list: cint): seq[SavedRoadTile] =
  var row = 1
  while L.geti(list, row) == TTABLE:
    let
      index = L.gettop()
      (x, y, z) = L.roadPosition(index)
    result.add SavedRoadTile(x: x, y: y, z: z, `block`: L.textField(index, "block"))
    L.pop()
    inc row
  L.pop()

proc luaRoadEncoding(L: PState): cint {.cdecl.} =
  L.pushstring(writeRoadTiles(L.observedRoadTiles(1)))
  1

proc luaWideRoadSurveyPlan(L: PState): cint {.cdecl.} =
  let farm = if L.kind(4) == TTABLE: some(L.footprint(4)) else: none(Footprint)
  let floor = if farm.isSome: L.intField(4, "floorY").get() else: 0
  L.pushRecord(wideRoadSurveyPlan(L.roadPosition(1), L.roadPosition(2), L.roadPositions(3), farm, floor))
  1

proc luaWideRoadAttempts(L: PState): cint {.cdecl.} =
  L.pushRecord(wideRoadAttempts(L.roadPositions(1), L.toBool(2)))
  1

proc luaRetainRoadSurfaces(L: PState): cint {.cdecl.} =
  let material = if L.kind(2) == TSTRING: some(L.toString(2)) else: none(string)
  let kept = readRoadTiles([L.toString(1)], material)
  var centre, observed: HashSet[string]
  for tile in L.observedRoadTiles(4): centre.incl tile.positionKey()
  L.pushnil()
  while L.next(5) != 0:
    if L.toBool(-1): observed.incl L.toString(-2)
    L.pop()
  L.pushstring(writeRoadTiles(retainRoadSurfaces(kept, L.observedRoadTiles(3), centre, observed)))
  1

proc luaRoadSurfaceSurvey(L: PState): cint {.cdecl.} =
  ## Bind reached surfaces to the snapshot and queue detailed reads in its original order.
  try:
    var lanes: seq[ReachedRoadLane]
    L.pushnil()
    while L.next(2) != 0:
      if L.kind(-1) == TTABLE:
        let index = L.gettop()
        lanes.add ReachedRoadLane(id: L.textField(index, "id"), progress: L.intField(index, "progress").get(0),
          tiles: L.recordedRoad(index))
      L.pop()
    let repair = if L.kind(3) == TTABLE: L.recordedRoad(3) else: @[]
    proc blockAt(cell: RouteCell): string =
      ## Match a recorded block against the actual survey entry.
      L.textField(1, cell.surveyCellKey().cstring)
    let ledger = roadSurfaceLedger(lanes, repair, L.toString(4), blockAt)
    var candidates: seq[BlockPosition]
    L.pushnil()
    while L.next(1) != 0:
      if roadSurfaceCandidate(L.toString(-1)):
        let cell = readCellKey(L.toString(-2))
        candidates.add BlockPosition(x: cell.x, y: cell.y, z: cell.z)
      L.pop()
    L.pushRecord(ledger)
    L.pushRecord(candidates)
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
  2

proc luaRefreshRoadSurface(L: PState): cint {.cdecl.} =
  ## Replace a stale snapshot entry only with a detailed observation of the queried cell.
  if L.kind(4) != TTABLE: return 0
  let fresh = L.textField(4, "block")
  if fresh == "": return 0
  let key = L.roadPosition(3).surveyCellKey()
  let changed = L.textField(1, key.cstring) != fresh
  if changed:
    if fresh in ["air", "cave_air", "void_air"]: L.pushnil()
    else: L.pushstring(fresh)
    L.setfield(1, key.cstring)
    discard L.getfield(2, "repair")
    let repair = L.boolField(-1, key.cstring)
    L.pop()
    if repair:
      discard L.getfield(2, "own")
      L.pushbool(true)
      L.setfield(-2, key.cstring)
      L.pop()
  let reusable = looseRoadSurface(fresh, L.textField(4, "slabType"), L.provenFalse(4, "waterlogged"))
  if changed or reusable:
    discard L.getfield(2, "existing")
    if reusable: L.pushstring(fresh)
    else: L.pushnil()
    L.setfield(-2, key.cstring)
  0

proc luaRecessRoads(L: PState): cint {.cdecl.} =
  ## Find or record legacy plank renovations without changing the world or other saved work.
  let apply = L.toBool(2)
  var changed = false
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-1) == TTABLE:
      let row = L.gettop()
      if not apply:
        if needsRoadRecession(L.recordedRoad(row)):
          L.pushbool(true)
          return 1
      else:
        let
          material = L.optionalTextField(row, "block")
          renovation = recessedRoadPlan(readRoadTiles([L.textField(row, "route")], material),
            readRoadTiles([L.textField(row, "shoulder")], material),
            readRoadTiles([L.textField(row, "retained")], material), material.get(""))
        if renovation.isSome:
          L.pushRecord(renovation.get())
          let fields = L.gettop()
          L.pushnil()
          while L.next(fields) != 0:
            L.setfield(row, L.toString(-2).cstring)
          L.pop()
          changed = true
    L.pop()
  L.pushbool(changed)
  1

proc luaRoadSourcePlan(L: PState): cint {.cdecl.} =
  ## Decode the retained network and give the actor only the stances to check.
  let
    home = L.roadPosition(2)
    target = L.roadPosition(3)
    destination = L.toString(4)
  var links: Table[string, RoadSourceLink]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
      let id = L.toString(-2)
      links[id] = RoadSourceLink(complete: L.textField(-1, "state") == "complete",
        source: L.roadPointField(-1, "source"), parent: L.optionalTextField(-1, "sourceRoad"))
    L.pop()
  let connected = links.connectedRoadSources(home)
  if L.kind(5) == TTABLE and L.textField(5, "destination") == destination and
      L.roadPointField(5, "target") == some(target):
    let
      road = L.textField(5, "road")
      source = L.roadPointField(5, "source")
    if road in connected and source.isSome:
      let (x, y, z) = source.get()
      L.pushRecord(RoadSourcePlan(source: some(BlockPosition(x: x, y: y, z: z)), road: road))
      return 1
  var lanes: seq[RoadSourceLanes]
  for id in connected:
    discard L.getfield(1, id.cstring)
    lanes.add RoadSourceLanes(id: id, tiles: L.recordedRoad(-1, includeRetained = false))
    L.pop()
  let survey = lanes.roadSourceSurvey(target)
  L.pushRecord(RoadSourcePlan(roads: connected.len, count: survey.count, candidates: survey.candidates,
    approachRange: RoadSourceRange))
  1

proc luaRoadSourceStandable(L: PState): cint {.cdecl.} =
  ## Check the freshly observed lane cell without changing the saved source.
  for index in 1.cint..4.cint:
    if L.kind(index) != TTABLE:
      L.pushbool(false)
      return 1
  let tile = SavedRoadTile(y: L.intField(1, "y").get(), `block`: L.textField(1, "block"),
    double: some(L.boolField(1, "double")))
  L.pushbool(roadSourceStandable(tile, L.textField(2, "block"), L.textField(2, "slabType"),
    L.textField(3, "block"), L.textField(4, "block"), L.boolField(2, "waterlogged")))
  1

proc otherRoads(L: PState, index: cint, id: string): seq[SavedRoadTile] =
  if L.kind(index) != TTABLE: return
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-1) == TTABLE and L.textField(-1, "id") != id:
      result.add L.recordedRoad(-1)
    L.pop()

proc luaCommitRoadEndpoint(L: PState): cint {.cdecl.} =
  ## Store the exact destination-column shoulder once, preserving the other lanes.
  if L.boolField(1, "endpointPaved"):
    L.pushbool(false)
    return 1
  let target = L.roadPointField(1, "target")
  if target.isNone:
    L.pushnil()
    L.pushstring("road destination is unavailable")
    return 2
  let material = L.optionalTextField(1, "block")
  try:
    let shoulder = readRoadTiles([L.textField(1, "shoulder")], material)
    let planned = roadEndpointShoulder(L.recordedRoad(1), shoulder, target.get(), material.get(""))
    L.pushstring(writeRoadTiles(planned))
    L.setfield(1, "shoulder")
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
    return 2
  L.pushbool(true)
  L.setfield(1, "endpointPaved")
  L.pushbool(true)
  1

proc roadStepPlan(L: PState): RoadStepPlan =
  ## Share the existing step geometry between the planner and durable road adapter.
  planRoadSteps(L.recordedRoad(1), L.otherRoads(2, L.textField(1, "id")))

proc luaPlanRoadSteps(L: PState): cint {.cdecl.} =
  ## Preview the steps without changing the saved road.
  L.pushRecord(L.roadStepPlan())
  1

proc luaCommitRoadSteps(L: PState): cint {.cdecl.} =
  ## Retain step keys and invalidate the width plan when a shared surface requires a new route.
  if L.boolField(1, "stepsPlanned") or L.textField(1, "state") == "complete":
    L.pushRecord(roadStepsUnchanged)
    return 1
  let plan = L.roadStepPlan()
  if L.getfield(1, "steps") != TTABLE:
    L.pop()
    L.createtable(0, plan.steps.len.cint)
    L.pushvalue(-1)
    L.setfield(1, "steps")
  for key in plan.steps:
    L.pushbool(true)
    L.setfield(-2, key.cstring)
  if plan.replan:
    L.pushnil()
    L.setfield(1, "widthPlan")
    L.pushRecord(roadStepsNeedReplan)
  else:
    L.pushbool(true)
    L.setfield(1, "stepsPlanned")
    L.pushRecord(roadStepsPlanned)
  1

proc luaProtectedRoadSteps(L: PState): cint {.cdecl.} =
  let keys = protectedRoadSteps(L.otherRoads(2, L.toString(1)))
  L.createtable(0, keys.len.cint)
  for key in keys:
    L.pushbool(true)
    L.setfield(-2, key.cstring)
  1

proc readRoadWalkCells(L: PState; road: cint): seq[RoadWalkCell] =
  ## Decode both walked lanes with the original saved road order and surface flags.
  let centres = readRoadTiles([L.textField(road, "route")], L.optionalTextField(road, "block"))
  discard L.getfield(road, "offset")
  let (dx, dz) = (L.intField(-1, "x").get(), L.intField(-1, "z").get())
  L.pop()
  roadWalkCells(centres, L.recordedRoad(road), dx, dz)

proc luaRoadWalkCells(L: PState): cint {.cdecl.} =
  ## Expose the current road lanes to the actor.
  L.pushRecord(L.readRoadWalkCells(1))
  1

const RoadWalkIdentity = ["id", "destination", "block", "route", "shoulder", "retained"]

proc roadWalkLayout(L: PState; road: cint): string =
  ## Include the exact lane offset and full-step positions in the verified geometry.
  discard L.getfield(road, "offset")
  let x = L.intField(-1, "x").get(0)
  let z = L.intField(-1, "z").get(0)
  L.pop()
  discard L.getfield(road, "steps")
  var steps: seq[string]
  for key in L.roadKeySet(L.gettop()): steps.add key
  L.pop()
  steps.sort()
  $x & "," & $z & ":" & steps.join(";")

proc luaBeginRoadVerification(L: PState): cint {.cdecl.} =
  ## Retain one fresh physical verification, bound to the original road and destination.
  let target = L.roadPointField(1, "target")
  if target.isNone:
    L.pushnil()
    return 1
  let cells = L.readRoadWalkCells(1)
  L.pushRecord(RoadWalkProgress(count: cells.len))
  let walk = L.gettop()
  for field in RoadWalkIdentity:
    discard L.getfield(1, field.cstring)
    L.setfield(walk, field.cstring)
  L.pushstring(L.roadWalkLayout(1))
  L.setfield(walk, "layout")
  let point = target.get()
  L.pushRecord(BlockPosition(x: point.x, y: point.y, z: point.z))
  L.setfield(walk, "target")
  L.pushRecord(cells)
  L.setfield(walk, "cells")
  1

proc roadWalkProgress(L: PState; walk: cint): RoadWalkProgress =
  ## Read the transient verification counters from the same invocation of the road builder.
  RoadWalkProgress(visited: L.intField(walk, "visited").get(-1), count: L.intField(walk, "count").get(-1),
    destinationReached: L.boolField(walk, "destinationReached"))

proc recordWalkCell(L: PState; walk, cell: cint): bool =
  ## Advance only the next retained cell after the actual current surface and feet were verified.
  let next = nextRoadWalkCell(L.roadWalkProgress(walk))
  if next.isNone or L.getfield(walk, "cells") != TTABLE: return false
  discard L.geti(-1, next.get())
  if L.rawEqual(-1, cell) == 0: return false
  L.pushinteger(next.get())
  L.setfield(walk, "visited")
  true

proc luaRoadWalkingHeight(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE: return 0
  let tile = SavedRoadTile(y: L.intField(1, "y").get(), `block`: L.textField(1, "block"),
    double: some(L.boolField(1, "double")))
  L.pushRecord(roadWalkingHeight(tile, L.textField(2, "block"), L.textField(2, "slabType"),
    L.boolField(2, "waterlogged")))
  1

proc readRoadWalkTarget(L: PState; cell, observed: cint): Option[RoadWalkTarget] =
  ## Bind the result of the exact cell inspection to the selected lane position.
  if L.kind(cell) != TTABLE or L.kind(observed) != TTABLE: return
  let x = L.intField(cell, "x")
  let z = L.intField(cell, "z")
  if x.isNone or z.isNone or L.getfield(cell, "surface") != TTABLE: return
  let
    (sx, sy, sz) = L.roadPosition(L.gettop())
    surface = SavedRoadTile(x: sx, y: sy, z: sz, `block`: L.textField(-1, "block"),
      double: some(L.boolField(-1, "double")))
  roadWalkTarget(RoadWalkCell(x: x.get(), z: z.get(), surface: some(surface)),
    L.textField(observed, "block"), L.textField(observed, "slabType"), L.provenFalse(observed, "waterlogged"))

proc luaRoadWalkTarget(L: PState): cint {.cdecl.} =
  ## Project the next walking destination from its fresh physical surface.
  L.pushRecord(L.readRoadWalkTarget(1, 2))
  1

proc luaRoadWalkArrived(L: PState): cint {.cdecl.} =
  ## Credit the exact surface again after the walk, with a currently grounded actor at that height.
  let tracking = L.kind(8) == TTABLE
  let target = L.readRoadWalkTarget(1, 2)
  if target.isNone or L.kind(3) != TTABLE:
    L.pushbool(false)
    return 1
  let feet = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  let arrived = roadWalkArrived(target.get(), feet, L.boolField(3, "onGround"), L.toBool(4),
    L.toString(5), L.toString(6), L.toString(7))
  L.pushbool(arrived and (not tracking or L.recordWalkCell(8, 1)))
  1

proc luaRoadWalkDestination(L: PState): cint {.cdecl.} =
  ## Only request the retained destination after every previously checked lane position.
  let progress = L.roadWalkProgress(1)
  let cell = L.roadPointField(1, "target")
  if progress.visited != progress.count or cell.isNone:
    L.pushnil()
  else:
    L.pushRecord(roadEndpointTarget(cell.get()))
  1

proc luaConfirmRoadWalkDestination(L: PState): cint {.cdecl.} =
  ## Record the grounded destination before the actor proceeds to obsolete-spur cleanup.
  let progress = L.roadWalkProgress(1)
  let cell = L.roadPointField(1, "target")
  if progress.visited != progress.count or cell.isNone or L.kind(2) != TTABLE:
    L.pushbool(false)
    return 1
  let feet = Feet(x: L.numberField(2, "x"), y: L.numberField(2, "y"), z: L.numberField(2, "z"))
  let reached = roadWalkArrived(roadEndpointTarget(cell.get()), feet, L.boolField(2, "onGround"),
    L.toBool(3), L.toString(4), L.toString(5), L.toString(6))
  if reached:
    L.pushbool(true)
    L.setfield(1, "destinationReached")
  L.pushbool(reached)
  1

proc luaFinishRoadVerification(L: PState): cint {.cdecl.} =
  ## Complete the same saved lane geometry only once full physical verification has finished.
  if L.textField(1, "state") != "building" or not roadWalkComplete(L.roadWalkProgress(2)) or
      L.roadPointField(1, "target") != L.roadPointField(2, "target") or
      L.roadWalkLayout(1) != L.textField(2, "layout"):
    L.pushbool(false)
    return 1
  for field in RoadWalkIdentity:
    if L.textField(1, field.cstring) != L.textField(2, field.cstring):
      L.pushbool(false)
      return 1
  L.completeRoadBuild(1)
  L.pushbool(true)
  1

proc luaBeginRoadBuild(L: PState): cint {.cdecl.} =
  ## Enter the existing construction state while preserving all previously saved progress and supply.
  L.pushstring("building")
  L.setfield(1, "state")
  0

proc luaRoadTileCheckpoint(L: PState): cint {.cdecl.} =
  ## Update the original saved progress only once this pass's exact tile is physically observed.
  let ordinal = L.toInt(3).int
  if ordinal <= 0 or L.kind(4) != TTABLE or L.geti(2, ordinal) != TTABLE:
    L.pushnil()
    return 1
  let row = L.gettop()
  let (x, y, z) = L.roadPosition(row)
  let tile = SavedRoadTile(x: x, y: y, z: z, `block`: L.textField(row, "block"),
    double: some(L.boolField(row, "double")))
  let checkpoint = roadTileCheckpoint(L.textField(1, "id"), L.textField(1, "state"), ordinal, tile,
    L.textField(4, "block"), L.textField(4, "slabType"), L.provenFalse(4, "waterlogged"))
  if checkpoint.isSome:
    L.pushinteger(ordinal)
    L.setfield(1, "progress")
  L.pushRecord(checkpoint)
  1

proc luaWideningObservations(L: PState): cint {.cdecl.} =
  ## Project actual surveyed slabs and eligible owned obstructions without modifying live blocks.
  var
    lanes: seq[RoadSourceLanes]
    posts: seq[WideningRoadPost]
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-1) == TTABLE:
      let index = L.gettop()
      lanes.add RoadSourceLanes(id: L.textField(index, "id"), tiles: L.recordedRoad(index))
    L.pop()
  if L.kind(3) == TTABLE:
    var row = 1
    while L.geti(3, row) == TTABLE:
      let index = L.gettop()
      if L.textField(index, "state") == "complete":
        posts.add WideningRoadPost(cell: L.roadPosition(index), fence: L.textField(index, "fence"))
      L.pop()
      inc row
    L.pop()
  let raised = if L.kind(5) == TTABLE: L.observedRoadTiles(5) else: @[]
  proc blockAt(cell: RouteCell): string =
    ## Read a witnessed snapshot entry without treating missing data as material.
    L.textField(1, cell.surveyCellKey().cstring)
  L.pushRecord(wideningObservations(lanes, L.toString(4), posts, raised, blockAt))
  1

proc luaRoadSoilColumn(L: PState): cint {.cdecl.} =
  ## Count a column of the caller's completed physical road survey.
  proc blockAt(cell: RouteCell): string =
    ## Keep sparse observations in the same surveyed coordinates.
    L.textField(1, cell.surveyCellKey().cstring)
  let count = roadSoilColumn((L.toInt(2).int, L.toInt(3).int), L.toInt(4).int, L.toInt(5).int, blockAt)
  L.pushinteger(count)
  1

proc luaProjectRoadTerrainColumn(L: PState): cint {.cdecl.} =
  ## Apply a hypothetical route column to the planner's copy, preserving its source observations.
  let
    x = L.toInt(4).int
    z = L.toInt(5).int
    source = L.roadPointField(6, "source").get()
    target = L.roadPointField(6, "target").get()
    endpoint = (x, z) in [(source.x, source.z), (target.x, target.z)]
    band = RoadTerrainBand(low: L.intField(6, "low").get(), high: L.intField(6, "high").get(),
      material: L.textField(6, "material"), boardwalk: L.boolField(6, "boardwalk"))
  proc blockAt(cell: RouteCell): string =
    ## Read the same surveyed column independently of the planner copy.
    L.textField(1, cell.surveyCellKey().cstring)
  proc existingAt(cell: RouteCell): string =
    ## Preserve the remembered lane only when it matched the current observation.
    L.textField(3, cell.surveyCellKey().cstring)
  for edit in roadTerrainColumn((x, z), band, L.toBool(7), endpoint, blockAt, existingAt):
    L.pushstring(edit.material)
    L.setfield(2, surveyCellKey((x, edit.y, z)).cstring)
  0

proc wideRoadSurfaceRow(L: PState; survey, cells, road, existing, sharedBottom, sharedDouble, confirmedFull: cint;
    x, firstZ, lastZ: int; protection: Option[WideningLandUse]): seq[RoadTile] =
  ## Select actual supported surfaces without changing either the survey or the saved road.
  let source = L.roadPointField(road, "source")
  if source.isNone: return
  let band = WideRoadSurfaceBand(low: L.intField(survey, "lowFloor").get(), high: L.intField(survey, "highFloor").get(),
    sourceFloor: source.get().y - 1, material: L.textField(road, "block"), raised: L.boolField(road, "raised"),
    dirtPath: L.textField(road, "surface") == "dirt_path")
  let hasConfirmed = L.kind(confirmedFull) == TTABLE
  let hasSteps = L.getfield(road, "steps") == TTABLE
  let steps = L.gettop()
  proc blockAt(cell: RouteCell): string =
    ## Keep an absent observed block empty so it cannot prove support.
    L.textField(cells, cell.surveyCellKey().cstring)
  proc knownAt(cell: RouteCell): ObservedRoadSurface =
    ## Reuse recorded material only where the observed surface matched it.
    let key = cell.surveyCellKey()
    ObservedRoadSurface(existing: L.textField(existing, key.cstring), sharedBottom: L.boolField(sharedBottom, key.cstring),
      double: L.boolField(sharedDouble, key.cstring) or (hasSteps and L.boolField(steps, key.cstring)),
      confirmedFull: hasConfirmed and L.boolField(confirmedFull, key.cstring))
  for z in firstZ..lastZ:
    if protection.isSome:
      let
        area = HorizontalBounds(x0: x.float, x1: x.float, z0: z.float, z1: z.float)
        use = protection.get()
      if L.roadWideningProtected(area, use.buildings, use.cane, use.farms, use.farm): continue
    let surface = wideRoadSurface((x, z), band, blockAt, knownAt)
    if surface.isSome: result.add surface.get()
  L.pop()

proc luaWideRoadSurface(L: PState): cint {.cdecl.} =
  ## Project a single selected column for the previously mounted bundle.
  let z = L.toInt(3).int
  let row = L.wideRoadSurfaceRow(1, 4, 5, 6, 7, 8, 9, L.toInt(2).int, z, z, none(WideningLandUse))
  if row.len == 0: L.pushnil()
  else: L.pushRecord(row[0])
  1

proc luaWideRoadSlabReads(L: PState): cint {.cdecl.} =
  ## List only the snapshot cells that need an actual detailed slab read.
  let source = L.roadPointField(3, "source")
  if source.isNone: return 0
  proc blockAt(cell: RouteCell): string =
    ## Look up the selected row without inventing any unobserved cells.
    L.textField(2, cell.surveyCellKey().cstring)
  let
    x = L.toInt(4).int
    floor = source.get().y - 1
    firstZ = L.intField(1, "z0").get()
    lastZ = L.intField(1, "z1").get()
  var reads = wideRoadSlabReads(x, floor, firstZ, lastZ, L.textField(3, "block"), blockAt)
  if L.kind(5) == TTABLE and L.getfield(5, "sharedDouble") == TTABLE:
    let shared = L.gettop()
    proc sharedAt(cell: RouteCell): bool =
      ## Require a match from the same recorded road observation.
      L.boolField(shared, cell.surveyCellKey().cstring)
    reads.add wideRoadFullStepReads(x, L.intField(1, "lowFloor").get(), floor - 1,
      firstZ, lastZ, blockAt, sharedAt)
  L.pushRecord(reads)
  1

proc luaRecordWideRoadSlab(L: PState): cint {.cdecl.} =
  ## Record only the exact detailed result for this physical inspection.
  let seen = L.kind(3) == TTABLE
  let key = L.roadPosition(2).surveyCellKey()
  if L.boolField(2, "sharedFull"):
    if L.kind(5) != TTABLE or L.getfield(5, "confirmedFull") != TTABLE: return 0
    let confirmed = seen and observedWideRoadFullStep(L.textField(1, key.cstring), L.textField(3, "block"),
      L.textField(3, "slabType"), L.provenFalse(3, "waterlogged"))
    L.pushbool(confirmed)
    L.setfield(-2, key.cstring)
    return 0
  let observed = if seen: observedWideRoadSlab(L.toString(4), L.textField(3, "block"),
    L.textField(3, "slabType"), L.provenFalse(3, "waterlogged")) else: none(string)
  L.pushRecord(observed)
  L.setfield(1, key.cstring)
  0

proc luaAppendWideRoadSurfaces(L: PState): cint {.cdecl.} =
  ## Append one bounded row of unprotected, actually observed surfaces in order.
  let protection: WideningLandUse = (7.cint, 8.cint, 9.cint, 10.cint)
  let observed = L.absIndex(6)
  discard L.getfield(observed, "existing")
  discard L.getfield(observed, "sharedBottom")
  discard L.getfield(observed, "sharedDouble")
  discard L.getfield(observed, "confirmedFull")
  let last = L.gettop()
  let surfaces = L.wideRoadSurfaceRow(2, 4, 5, last - 3, last - 2, last - 1, last, L.toInt(3).int,
    L.intField(2, "z0").get(), L.intField(2, "z1").get(), some(protection))
  var index = L.rawLen(1).int
  for surface in surfaces:
    inc index
    L.pushRecord(surface)
    L.seti(1, index)
  0
proc roadSurvey(L: PState, window, surfaces: cint): WideRoadSurvey =
  ## Decode the observed surface for each column of one widening survey.
  let bounds = L.readBounds(window)
  result = WideRoadSurvey(low: bounds.low, high: bounds.high)
  var row = 1
  while L.geti(surfaces, row) == TTABLE:
    let
      index = L.absIndex(-1)
      (x, y, z) = L.roadPosition(index)
    result.surfaces[(x, z)] = RoadTile(x: x, y: y, z: z, `block`: L.textField(index, "block"),
      actual: L.textField(index, "actual"), double: L.boolField(index, "double"),
      sharedBottom: L.boolField(index, "sharedBottom"), preferred: L.boolField(index, "preferred"))
    L.pop()
    inc row
  L.pop()

proc luaWideRoadChoice(L: PState): cint {.cdecl.} =
  ## Compare one orientation without applying any geometry.
  let choice = wideRoadChoice(L.roadSurvey(1, 2), L.roadPosition(3), L.roadPosition(4), L.roadPositions(5),
    L.toInt(6).int, L.toInt(7).int, L.toBool(8))
  L.pushRecord(choice.plan)
  L.pushstring(choice.blocked)
  2

proc luaConsiderWideRoad(L: PState): cint {.cdecl.} =
  ## Rank one observed alignment at a time and retain its actual blocker for the original target.
  let target = L.roadPointField(4, "target").get()
  let attempt = WideRoadAttempt(target: RoadSurveyPoint(x: target.x, y: target.y, z: target.z),
    dx: L.intField(4, "dx").get(), dz: L.intField(4, "dz").get(), reroute: L.boolField(4, "reroute"))
  let choice = wideRoadChoice(L.roadSurvey(1, 2), L.roadPosition(3), target, L.roadPositions(5),
    attempt.dx, attempt.dz, attempt.reroute)
  let previousCost = if L.kind(6) == TTABLE: L.intField(6, "cost") else: none(int)
  L.pushRecord(selectedWideRoad(choice, attempt, previousCost))
  let blocked = originalWideRoadBlocker(choice, attempt)
  if blocked != "":
    L.pushstring(blocked)
    return 2
  1

proc luaStepWideRoadSearch(L: PState): cint {.cdecl.} =
  ## Perform one attempt, allowing the actor to yield before the next attempt or final commit.
  let
    completed = L.intField(1, "completed").get(0)
    hasBest = L.getfield(1, "best") == TTABLE
    bestCost = if hasBest: L.intField(-1, "cost") else: none(int)
  L.pop()
  let next = nextWideRoadAttempt(completed, L.roadPosition(5), L.roadPositions(6), hasBest)
  if next.isNone:
    L.pushbool(false)
    return 1
  let
    attempt = next.get()
    target = (attempt.target.x, attempt.target.y, attempt.target.z)
    choice = wideRoadChoice(L.roadSurvey(2, 3), L.roadPosition(4), target, L.roadPositions(7),
      attempt.dx, attempt.dz, attempt.reroute)
    preferred = selectedWideRoad(choice, attempt, bestCost)
    blocked = originalWideRoadBlocker(choice, attempt)
  if preferred.isSome:
    L.pushRecord(preferred.get())
    L.setfield(1, "best")
  if blocked != "":
    let previous = L.textField(1, "blocked")
    L.pushstring(if previous == "": blocked else: previous & "; " & blocked)
    L.setfield(1, "blocked")
  L.pushinteger(completed + 1)
  L.setfield(1, "completed")
  L.pushbool(true)
  1

proc roadTileField(L: PState, row: cint, name: cstring): seq[SavedRoadTile] =
  ## Read one selected lane without re-deciding its geometry.
  discard L.getfield(row, name)
  result = L.observedRoadTiles(L.gettop())
  L.pop()

proc luaApplyWideRoad(L: PState): cint {.cdecl.} =
  ## Update the saved road using the selected lanes and preserve unrelated receipt fields.
  let point = L.roadPointField(2, "target").get()
  var retained: seq[SavedRoadTile]
  try:
    retained = readRoadTiles([L.textField(1, "retained")], L.optionalTextField(1, "block"))
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
    return 2
  let update = wideRoadUpdate(L.roadTileField(2, "route"), L.roadTileField(2, "shoulder"),
    retained, L.observedRoadTiles(3), L.roadKeySet(4),
    RoadSurveyPoint(x: point.x, y: point.y, z: point.z),
    L.intField(2, "dx").get(), L.intField(2, "dz").get())
  L.pushRecord(update)
  let fields = L.gettop()
  L.pushnil()
  while L.next(fields) != 0:
    L.setfield(1, L.toString(-2).cstring)
  L.pushbool(true)
  1

proc luaLowerRoadCells(L: PState): cint {.cdecl.} =
  ## Read each previously journaled floor cell alongside the current route.
  var saved: seq[SavedRoadTile]
  if L.kind(2) == TTABLE:
    L.pushnil()
    while L.next(2) != 0:
      let (x, y, z) = L.roadPosition(-1)
      saved.add SavedRoadTile(x: x, y: y, z: z, `block`: L.textField(-1, "block"))
      L.pop()
  L.pushRecord(lowerRoadCells(L.observedRoadTiles(1), saved, L.toInt(3).int))
  1

proc luaRoadGradeChecks(L: PState): cint {.cdecl.} =
  ## Identify the exact shared tiles that need comparison with vanilla's dry slab state.
  var shared: Table[string, string]
  L.pushnil()
  while L.next(2) != 0:
    shared[L.toString(-2)] = L.toString(-1)
    L.pop()
  L.pushRecord(roadGradeChecks(L.observedRoadTiles(1), shared, L.roadKeySet(3), L.roadKeySet(4), L.toInt(5).int))
  1

proc luaIndexGradeRoad(L: PState): cint {.cdecl.} =
  ## Index the next bounded batch of exact neighboring cells and preserve any earlier full-step marker.
  let
    start = L.toInt(5).int
    examined = L.toInt(6).int
    batch = roadGradeBatchSize(examined)
  for offset in 0..<batch:
    if L.geti(1, start + offset) != TTABLE:
      L.pop()
      L.pushnil()
      L.pushinteger(examined + offset)
      return 2
    let
      row = L.gettop()
      (x, y, z) = L.roadPosition(row)
      key = SavedRoadTile(x: x, y: y, z: z).positionKey()
    L.pushvalue(2)
    L.setfield(3, key.cstring)
    if L.boolField(row, "double"):
      L.pushbool(true)
      L.setfield(4, key.cstring)
    L.pop()
  L.pushinteger(start + batch)
  L.pushinteger(examined + batch)
  2

proc readGradeTile(L: PState, index: cint): SavedRoadTile =
  ## Read the original shared tile position and expected material.
  let (x, y, z) = L.roadPosition(index)
  SavedRoadTile(x: x, y: y, z: z, `block`: L.textField(index, "block"))

proc readRoadGradeCheck(L: PState, index: cint): RoadGradeCheck =
  ## Read one transient shared-step check without changing the saved road journal.
  let row = L.absIndex(index)
  discard L.getfield(row, "cell")
  result = RoadGradeCheck(cell: L.readGradeTile(-1), owner: L.textField(row, "owner"),
    canObserve: L.boolField(row, "canObserve"), confirmed: L.boolField(row, "confirmed"))
  L.pop()

proc luaAcceptRoadGradeStep(L: PState): cint {.cdecl.} =
  ## Attach the genuine slab observation to the exact planned shared-step check.
  # Native reload can run the previous Lua bundle before the new bundle commits.
  let legacy = L.kind(3) == TTABLE
  var check = if legacy: RoadGradeCheck(cell: L.readGradeTile(1), canObserve: true)
    else: L.readRoadGradeCheck(1)
  let issue = if L.kind(2) == TTABLE:
      check.confirmRoadGradeStep(L.textField(2, "block"), L.textField(2, "slabType"),
        L.provenFalse(2, "waterlogged"))
    else:
      check.confirmRoadGradeStep("", "", false)
  if not legacy:
    L.pushbool(check.confirmed)
    L.setfield(1, "confirmed")
  if issue != "":
    L.pushstring(issue)
    L.pushstring(check.cell.positionKey())
    return 2
  if legacy:
    L.pushbool(true)
    L.setfield(3, check.cell.positionKey().cstring)
    L.pushvalue(1)
    L.seti(4, L.rawLen(4).int + 1)
  L.pushnil()
  1

proc luaRoadGradeSlope(L: PState): cint {.cdecl.} =
  ## Validate the previous bundle's already confirmed heights during native-first reload.
  L.pushstring(roadGradeSlope(L.observedRoadTiles(1), L.observedRoadTiles(2),
    L.observedRoadTiles(3), L.roadKeySet(4), L.roadKeySet(5), L.toInt(6).int))
  1

proc luaAdmitRoadGrade(L: PState): cint {.cdecl.} =
  ## Validate confirmed steps and apply only a new journal before any material is spent.
  var checks: seq[RoadGradeCheck]
  for row in 1 .. L.rawLen(4).int:
    discard L.geti(4, row)
    checks.add L.readRoadGradeCheck(-1)
    L.pop()
  discard L.getfield(1, "steps")
  let ownSteps = L.roadKeySet(L.absIndex(-1))
  L.pop()
  discard L.getfield(1, "grade")
  let alreadyRecorded = L.toBool(-1)
  L.pop()
  let admitted = admitRoadGrade(L.observedRoadTiles(2), L.observedRoadTiles(3), checks,
    L.roadKeySet(5), ownSteps, L.toInt(6).int, alreadyRecorded)
  if admitted.problem != "":
    L.pushstring(admitted.problem)
    return 1
  if admitted.journal.isSome:
    L.pushRecord(admitted.journal.get())
    L.setfield(1, "grade")
  L.pushnil()
  L.pushRecord(admitted.kept)
  L.pushbool(admitted.journal.isSome)
  3

proc luaLevelRoadTiles(L: PState): cint {.cdecl.} =
  ## Return the adjusted route without rewriting the shared physical steps.
  L.pushRecord(levelRoadTiles(L.observedRoadTiles(1), L.roadKeySet(2), L.toInt(3).int))
  1

proc registerWideRoads*(L: PState) =
  L.registerRoadSurvey()
  L.register("nativePendingRoadDestination", luaPendingRoadDestination)
  L.registerRoadEndpoints()
  L.registerRoadRestoration()
  ## Bind the route planner while the adapter retains walking and world queries.
  L.register("nativeRoadTiles", luaRoadTiles)
  L.register("nativeRecessRoads", luaRecessRoads)
  L.register("nativeRoadEncoding", luaRoadEncoding)
  L.register("nativeWideRoadSurveyPlan", luaWideRoadSurveyPlan)
  L.register("nativeWideRoadAttempts", luaWideRoadAttempts)
  L.register("nativeWideRoadSurface", luaWideRoadSurface)
  L.register("nativeWideRoadSlabReads", luaWideRoadSlabReads)
  L.register("nativeRecordWideRoadSlab", luaRecordWideRoadSlab)
  L.register("nativeAppendWideRoadSurfaces", luaAppendWideRoadSurfaces)
  L.register("nativeWideningObservations", luaWideningObservations)
  L.register("nativeRoadSoilColumn", luaRoadSoilColumn)
  L.register("nativeProjectRoadTerrainColumn", luaProjectRoadTerrainColumn)
  L.register("nativeRetainRoadSurfaces", luaRetainRoadSurfaces)
  L.register("nativeWideRoadChoice", luaWideRoadChoice)
  L.register("nativeConsiderWideRoad", luaConsiderWideRoad)
  L.register("nativeStepWideRoadSearch", luaStepWideRoadSearch)
  L.register("nativeApplyWideRoad", luaApplyWideRoad)
  L.register("nativePlanRoadSteps", luaPlanRoadSteps)
  L.register("nativeRequestedRoadId", luaRequestedRoadId)
  L.register("nativeRoadSurveyWindow", luaRoadSurveyWindow)
  L.register("nativeRoadSurfaceSurvey", luaRoadSurfaceSurvey)
  L.register("nativeRefreshRoadSurface", luaRefreshRoadSurface)
  L.register("nativeSavedRoadPlan", luaSavedRoadPlan)
  L.register("nativeCommitRoadEndpoint", luaCommitRoadEndpoint)
  L.register("nativeCommitRoadSteps", luaCommitRoadSteps)
  L.register("nativeProtectedRoadSteps", luaProtectedRoadSteps)
  L.register("nativeRoadWalkCells", luaRoadWalkCells)
  L.register("nativeRoadWalkingHeight", luaRoadWalkingHeight)
  L.register("nativeRoadWalkTarget", luaRoadWalkTarget)
  L.register("nativeRoadWalkArrived", luaRoadWalkArrived)
  L.register("nativeBeginRoadVerification", luaBeginRoadVerification)
  L.register("nativeRoadWalkDestination", luaRoadWalkDestination)
  L.register("nativeConfirmRoadWalkDestination", luaConfirmRoadWalkDestination)
  L.register("nativeFinishRoadVerification", luaFinishRoadVerification)
  L.register("nativeBeginRoadBuild", luaBeginRoadBuild)
  L.register("nativeRoadTileCheckpoint", luaRoadTileCheckpoint)
  L.register("nativeRoadSourcePlan", luaRoadSourcePlan)
  L.register("nativeRoadSourceStandable", luaRoadSourceStandable)
  L.register("nativeLowerRoadCells", luaLowerRoadCells)
  L.register("nativeRoadGradeChecks", luaRoadGradeChecks)
  L.register("nativeIndexGradeRoad", luaIndexGradeRoad)
  L.register("nativeAcceptRoadGradeStep", luaAcceptRoadGradeStep)
  L.register("nativeRoadGradeSlope", luaRoadGradeSlope)
  L.register("nativeAdmitRoadGrade", luaAdmitRoadGrade)
  L.register("nativeLevelRoadTiles", luaLevelRoadTiles)
