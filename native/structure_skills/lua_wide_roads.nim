## Adapt the observed road survey to one two-wide route comparison.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields, lua_values, navigation],
  ../observations/queries,
  ../terrain_skills/[lua_box, survey_windows],
  ./[building, lua_plan, lua_protection, lua_road_endpoints, road_grade, road_materials, road_records, road_traversal, wide_roads]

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

proc readRoadSteps(L: PState, index: cint, tiles: var seq[SavedRoadTile]) =
  if L.kind(index) != TTABLE: return
  for tile in tiles.mitems:
    if L.boolField(index, tile.positionKey().cstring): tile.double = some(true)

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

proc roadPosition(L: PState, index: cint): RouteCell =
  ## Decode the exact retained road or observed floor position.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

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

proc recordedRoad*(L: PState, value: cint, includeRetained = true): seq[SavedRoadTile] =
  ## Decode the lanes and optional retained surfaces of a saved road.
  let
    index = L.absIndex(value)
    material = L.optionalTextField(index, "block")
  let retained = if includeRetained: L.textField(index, "retained") else: ""
  result = readRoadTiles([L.textField(index, "route"), L.textField(index, "shoulder"), retained], material)
  discard L.getfield(index, "steps")
  L.readRoadSteps(L.absIndex(-1), result)
  L.pop()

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

proc roadFloorMatches(L: PState; road, edit: cint; kind: RoadFloorEditKind; material: string): bool =
  ## Bind a floor edit or its raised plank to one recorded road tile.
  let (x, y, z) = (L.intField(edit, "x"), L.intField(edit, "y"), L.intField(edit, "z"))
  let removingRaised = kind == roadEditRaised
  let height = if removingRaised: 1 else: 0
  x.isSome and y.isSome and z.isSome and (not removingRaised or L.boolField(road, "raised")) and
    roadFloorMatches(L.recordedRoad(road), (x.get(), y.get() - height, z.get()), material)

proc luaRoadFloorMatches(L: PState): cint {.cdecl.} =
  ## Match retained road coordinates and the intended surface.
  let kind = roadFloorEditKind(L.textField(2, "kind")).get(roadEditGround)
  L.pushbool(L.roadFloorMatches(1, 2, kind, L.textField(2, "material")))
  1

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

proc roadPointField(L: PState, index: cint, name: cstring): Option[RouteCell] =
  ## Preserve an unavailable road link or source instead of guessing coordinates.
  if L.getfield(index, name) == TTABLE:
    let (x, y, z) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"))
    if x.isSome and y.isSome and z.isSome: result = some((x.get(), y.get(), z.get()))
  L.pop()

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

proc luaRoadWalkCells(L: PState): cint {.cdecl.} =
  let centres = readRoadTiles([L.textField(1, "route")], L.optionalTextField(1, "block"))
  discard L.getfield(1, "offset")
  let (dx, dz) = (L.intField(-1, "x").get(), L.intField(-1, "z").get())
  L.pop()
  L.pushRecord(roadWalkCells(centres, L.recordedRoad(1), dx, dz))
  1

proc luaRoadWalkingHeight(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE: return 0
  let tile = SavedRoadTile(y: L.intField(1, "y").get(), `block`: L.textField(1, "block"),
    double: some(L.boolField(1, "double")))
  L.pushRecord(roadWalkingHeight(tile, L.textField(2, "block"), L.textField(2, "slabType"),
    L.boolField(2, "waterlogged")))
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

proc wideRoadSurfaceRow(L: PState; survey, cells, road, existing, sharedBottom, sharedDouble: cint;
    x, firstZ, lastZ: int; protection: Option[WideningLandUse]): seq[RoadTile] =
  ## Select actual supported surfaces without changing either the survey or the saved road.
  let source = L.roadPointField(road, "source")
  if source.isNone: return
  let band = WideRoadSurfaceBand(low: L.intField(survey, "lowFloor").get(), high: L.intField(survey, "highFloor").get(),
    sourceFloor: source.get().y - 1, material: L.textField(road, "block"), raised: L.boolField(road, "raised"),
    dirtPath: L.textField(road, "surface") == "dirt_path")
  let hasSteps = L.getfield(road, "steps") == TTABLE
  let steps = L.gettop()
  proc blockAt(cell: RouteCell): string =
    ## Keep an absent observed block empty so it cannot prove support.
    L.textField(cells, cell.surveyCellKey().cstring)
  proc knownAt(cell: RouteCell): ObservedRoadSurface =
    ## Reuse recorded material only where the observed surface matched it.
    let key = cell.surveyCellKey()
    ObservedRoadSurface(existing: L.textField(existing, key.cstring), sharedBottom: L.boolField(sharedBottom, key.cstring),
      double: L.boolField(sharedDouble, key.cstring) or (hasSteps and L.boolField(steps, key.cstring)))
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
  let row = L.wideRoadSurfaceRow(1, 4, 5, 6, 7, 8, L.toInt(2).int, z, z, none(WideningLandUse))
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
  L.pushRecord(wideRoadSlabReads(L.toInt(4).int, source.get().y - 1, L.intField(1, "z0").get(),
    L.intField(1, "z1").get(), L.textField(3, "block"), blockAt))
  1

proc luaRecordWideRoadSlab(L: PState): cint {.cdecl.} =
  ## Record only the exact detailed result for this physical inspection.
  let seen = L.kind(3) == TTABLE
  let observed = if seen: observedWideRoadSlab(L.toString(4), L.textField(3, "block"),
    L.textField(3, "slabType"), L.provenFalse(3, "waterlogged")) else: none(string)
  L.pushRecord(observed)
  L.setfield(1, L.roadPosition(2).surveyCellKey().cstring)
  0

proc luaAppendWideRoadSurfaces(L: PState): cint {.cdecl.} =
  ## Append one bounded row of unprotected, actually observed surfaces in order.
  let protection: WideningLandUse = (7.cint, 8.cint, 9.cint, 10.cint)
  let observed = L.absIndex(6)
  discard L.getfield(observed, "existing")
  discard L.getfield(observed, "sharedBottom")
  discard L.getfield(observed, "sharedDouble")
  let last = L.gettop()
  let surfaces = L.wideRoadSurfaceRow(2, 4, 5, last - 2, last - 1, last, L.toInt(3).int,
    L.intField(2, "z0").get(), L.intField(2, "z1").get(), some(protection))
  var index = L.rawLen(1).int
  for surface in surfaces:
    inc index
    L.pushRecord(surface)
    L.seti(1, index)
  0
proc roadSurvey(L: PState): WideRoadSurvey =
  ## Decode the observed surface for each column of one widening survey.
  let bounds = L.readBounds(1)
  result = WideRoadSurvey(low: bounds.low, high: bounds.high)
  var row = 1
  while L.geti(2, row) == TTABLE:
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
  let choice = wideRoadChoice(L.roadSurvey(), L.roadPosition(3), L.roadPosition(4), L.roadPositions(5),
    L.toInt(6).int, L.toInt(7).int, L.toBool(8))
  L.pushRecord(choice.plan)
  L.pushstring(choice.blocked)
  2

proc luaConsiderWideRoad(L: PState): cint {.cdecl.} =
  ## Rank one observed alignment at a time and retain its actual blocker for the original target.
  let target = L.roadPointField(4, "target").get()
  let attempt = WideRoadAttempt(target: RoadSurveyPoint(x: target.x, y: target.y, z: target.z),
    dx: L.intField(4, "dx").get(), dz: L.intField(4, "dz").get(), reroute: L.boolField(4, "reroute"))
  let choice = wideRoadChoice(L.roadSurvey(), L.roadPosition(3), target, L.roadPositions(5),
    attempt.dx, attempt.dz, attempt.reroute)
  let previousCost = if L.kind(6) == TTABLE: L.intField(6, "cost") else: none(int)
  L.pushRecord(selectedWideRoad(choice, attempt, previousCost))
  if choice.plan.isNone and not attempt.reroute:
    let blocked = if choice.blocked == "": "nil" else: choice.blocked
    L.pushstring($attempt.dx & "," & $attempt.dz & " at " & blocked)
    return 2
  1

proc roadKeySet(L: PState, row: cint): HashSet[string] =
  ## Keep exact cell keys from a retained working or shared road.
  if L.kind(row) != TTABLE: return
  L.pushnil()
  while L.next(row) != 0:
    if L.toBool(-1): result.incl L.toString(-2)
    L.pop()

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

proc gradeStepIssue(L: PState, cell: SavedRoadTile, observed: cint): string =
  ## Confirm the original dry full slab by its actual observed identifying fields.
  if L.kind(observed) == TTABLE:
    roadGradeStepProblem(cell, L.textField(observed, "block"), L.textField(observed, "slabType"),
      L.provenFalse(observed, "waterlogged"))
  else:
    roadGradeStepProblem(cell, "", "", false)

proc luaRoadGradeStepProblem(L: PState): cint {.cdecl.} =
  ## Return the original grade conflict when this full step no longer matches.
  L.pushstring(L.gradeStepIssue(L.readGradeTile(1), 2))
  1

proc luaAcceptRoadGradeStep(L: PState): cint {.cdecl.} =
  ## Keep this observed full slab for the later slope check and unchanged road record.
  let
    cell = L.readGradeTile(1)
    issue = L.gradeStepIssue(cell, 2)
    key = cell.positionKey()
  if issue != "":
    L.pushstring(issue)
    L.pushstring(key)
    return 2
  L.pushbool(true)
  L.setfield(3, key.cstring)
  L.pushvalue(1)
  L.seti(4, L.rawLen(4).int + 1)
  L.pushnil()
  1

proc luaRoadGradeSlope(L: PState): cint {.cdecl.} =
  ## Validate height transitions only after the physical shared steps have been observed.
  L.pushstring(roadGradeSlope(L.observedRoadTiles(1), L.observedRoadTiles(2),
    L.observedRoadTiles(3), L.roadKeySet(4), L.roadKeySet(5), L.toInt(6).int))
  1

proc luaPlanRoadGrade(L: PState): cint {.cdecl.} =
  ## Create the exact initial floor-restoration journal.
  L.pushRecord(planRoadGrade(L.observedRoadTiles(1), L.roadKeySet(2), L.toInt(3).int))
  1

proc luaLevelRoadTiles(L: PState): cint {.cdecl.} =
  ## Return the adjusted route without rewriting the shared physical steps.
  L.pushRecord(levelRoadTiles(L.observedRoadTiles(1), L.roadKeySet(2), L.toInt(3).int))
  1

proc roadRestorations(L: PState, road, allRoads: cint, spur: bool): seq[SavedRoadTile] =
  ## Decode the current grade journal or the no-longer-used part of a prior route.
  let material = L.textField(road, "block")
  if spur:
    if L.boolField(road, "spurRetired"): return
    let previous = readRoadTiles([L.textField(road, "previousRoute"), L.textField(road, "previousShoulder"),
      L.textField(road, "previousRetained")], some(material))
    var kept: seq[SavedRoadTile]
    if L.kind(allRoads) == TTABLE:
      L.pushnil()
      while L.next(allRoads) != 0:
        kept.add L.recordedRoad(-1)
        L.pop()
    discard L.getfield(road, "retired")
    let retired = L.roadKeySet(L.absIndex(-1))
    L.pop()
    return pendingRoadSpur(previous, kept, retired)
  var cells: seq[RoadGradeCell]
  if L.getfield(road, "grade") == TTABLE:
    let grade = L.absIndex(-1)
    L.pushnil()
    while L.next(grade) != 0:
      let (x, y, z) = L.roadPosition(-1)
      cells.add RoadGradeCell(x: x, y: y, z: z, done: L.boolField(-1, "done"))
      L.pop()
  L.pop()
  result = pendingRoadGrade(cells, material)

proc luaRoadRestorations(L: PState): cint {.cdecl.} =
  ## Present pending cells in the original grade or spur to the executor.
  L.pushRecord(L.roadRestorations(1, 2, L.toBool(3)))
  1

proc luaRecordRestoredRoadCell(L: PState): cint {.cdecl.} =
  ## Retain exact progress for one physically restored grade or retired spur.
  let
    (x, y, z) = L.roadPosition(2)
    key = SavedRoadTile(x: x, y: y, z: z).positionKey()
    spur = L.toBool(3)
  if spur:
    discard L.getfield(1, "retired")
    L.pushbool(true)
    L.setfield(-2, key.cstring)
  else:
    discard L.getfield(1, "grade")
    discard L.getfield(-1, key.cstring)
    L.pushbool(true)
    L.setfield(-2, "done")
  L.pushRecord(roadRestorationProgress(L.textField(1, "id"), spur))
  1

proc luaFinishRoadRestorations(L: PState): cint {.cdecl.} =
  ## Commit route encodings together after the actual floor or spur work has finished.
  if L.toBool(2):
    L.pushbool(true)
    L.setfield(1, "spurRetired")
  else:
    const segments = ["route".cstring, "shoulder", "retained"]
    let
      material = L.optionalTextField(1, "block")
      kept = L.roadKeySet(3)
      floor = L.toInt(4).int
    var restored: array[segments.len, string]
    try:
      for i, segment in segments:
        restored[i] = levelRoadSegment(L.textField(1, segment), material, kept, floor)
    except ValueError as failure:
      L.pushnil()
      L.pushstring(failure.msg)
      return 2
    for i, segment in segments:
      L.pushstring(restored[i])
      L.setfield(1, segment)
    L.pushbool(true)
    L.setfield(1, "levelled")
    L.pushinteger(0)
    L.setfield(1, "progress")
  L.pushbool(true)
  1

proc roadRestorationMatches(L: PState; road, roads, edit: cint): bool =
  ## Match both the retained cell and the original slab, leaving shared roads alone.
  let (x, y, z) = (L.intField(edit, "x"), L.intField(edit, "y"), L.intField(edit, "z"))
  if x.isNone or y.isNone or z.isNone: return false
  let
    position = (x.get(), y.get(), z.get())
    spur = L.boolField(edit, "spur")
  var matches = roadTileMatches(
    L.roadRestorations(road, roads, spur), position, L.textField(edit, "original"))
  if matches and not spur and L.kind(roads) == TTABLE:
    L.pushnil()
    while L.next(roads) != 0:
      if L.rawEqual(-1, road) == 0:
        for tile in L.recordedRoad(-1):
          if (tile.x, tile.y, tile.z) == position: matches = false
      L.pop()
  matches

proc luaRoadRestorationMatches(L: PState): cint {.cdecl.} =
  ## Validate the exact original lower slab on this grade or spur.
  L.pushbool(L.roadRestorationMatches(1, 2, 3))
  1

proc resolveRoadFloorEdit(L: PState; road, roads, edit: cint): bool =
  if L.kind(road) != TTABLE or L.kind(edit) != TTABLE: return false
  let kind = roadFloorEditKind(L.textField(edit, "kind"))
  if kind.isNone: return false
  let material = roadFloorEditMaterial(kind.get(), L.optionalTextField(edit, "material"), L.textField(road, "block"))
  let matches = if kind.get() == roadEditLower: L.roadRestorationMatches(road, roads, edit)
    else: L.roadFloorMatches(road, edit, kind.get(), material)
  if matches:
    L.pushstring(material)
    L.setfield(edit, "material")
  matches

proc luaResolveRoadFloorEdit(L: PState): cint {.cdecl.} =
  ## Resolve legacy material fields only for the edit still attached to this recorded road.
  L.pushbool(L.resolveRoadFloorEdit(1, 2, 3))
  1

proc currentRoadFloorEdit(L: PState; edit: cint): Option[RoadFloorEdit] =
  if L.kind(edit) != TTABLE: return
  let
    kind = roadFloorEditKind(L.textField(edit, "kind"))
    x = L.intField(edit, "x")
    y = L.intField(edit, "y")
    z = L.intField(edit, "z")
  if kind.isNone or x.isNone or y.isNone or z.isNone: return
  let spur = if L.getfield(edit, "spur") == TBOOLEAN: some(L.toBool(-1)) else: none(bool)
  L.pop()
  some(RoadFloorEdit(kind: kind.get(), x: x.get(), y: y.get(), z: z.get(),
    material: L.textField(edit, "material"), original: L.textField(edit, "original"),
    cover: L.optionalTextField(edit, "cover"), slabType: L.optionalTextField(edit, "slabType"), spur: spur))

proc luaReconcileRoadFloorConflict(L: PState): cint {.cdecl.} =
  ## Use the current saved road and exact observed edit before mutating its conflict.
  let
    id = L.textField(1, "id")
    hasRoads = L.kind(2) == TTABLE
    checking = L.toBool(5)
    receipt = roadFloorReceipt(L.toString(4))
  if id == "" or not hasRoads or L.getfield(2, id.cstring) != TTABLE:
    L.pushRecord(floorConflictPending)
    return 1
  let road = L.gettop()
  let conflictKind = L.getfield(road, "floorConflict")
  let
    conflict = L.currentRoadFloorEdit(L.gettop())
    observed = L.currentRoadFloorEdit(3)
    sameEdit = observed.isSome and (conflict == observed or
      (not checking and conflictKind == TNIL and receipt == roadFloorChanged and
        L.resolveRoadFloorEdit(road, 2, 3)))
    outcome = roadFloorConflict(receipt, checking, sameEdit)
  case outcome
  of floorConflictPending: discard
  of floorConflictRecorded:
    L.pushvalue(3)
    L.setfield(road, "floorConflict")
    L.pushvalue(3)
    L.setfield(1, "floorConflict")
  of floorConflictCleared:
    L.pushnil()
    L.setfield(road, "floorConflict")
    L.pushnil()
    L.setfield(1, "floorConflict")
  L.pushRecord(outcome)
  1

proc luaResolveRoadHalfStep(L: PState): cint {.cdecl.} =
  ## Match this road's exact saved full-step cell before observing the outcome.
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushbool(false)
    return 1
  let materialKind = L.getfield(2, "material")
  L.pop()
  if materialKind notin [TNIL, TSTRING]:
    L.pushbool(false)
    return 1
  let
    (x, y, z) = (L.intField(2, "x"), L.intField(2, "y"), L.intField(2, "z"))
    material = L.textField(1, "block")
    saved = L.optionalTextField(2, "material")
  if x.isNone or y.isNone or z.isNone or material == "" or saved.get(material) != material:
    L.pushbool(false)
    return 1
  let key = SavedRoadTile(x: x.get(), y: y.get(), z: z.get()).positionKey()
  let matches = L.getfield(1, "steps") == TTABLE and L.boolField(-1, key.cstring)
  if matches and saved.isNone:
    L.pushstring(material)
    L.setfield(2, "material")
  L.pushbool(matches)
  1

proc luaRoadRestoreStep(L: PState): cint {.cdecl.} =
  ## Classify current terrain before withdrawing or spending any dirt.
  L.pushRecord(roadRestoreStep(L.toString(1), L.toString(2), L.toBool(3)))
  1

proc luaSurveyRoadRestoration(L: PState): cint {.cdecl.} =
  ## Add only an observed cut to the same ordered survey and report completion or a blocker.
  let actual = if L.kind(3) == TTABLE: L.textField(3, "block") else: ""
  let step = surveyRoadRestoration(L.textField(2, "block"), actual, L.toBool(4), L.toBool(5))
  if step == restoreCut:
    L.pushvalue(2)
    L.seti(1, L.rawLen(1).int + 1)
  L.pushbool(step == restoreComplete)
  L.pushRecord(roadRestorationProblem(step))
  2

proc luaRoadRestorationMaterials(L: PState): cint {.cdecl.} =
  ## Quote the exact ordinary material needed by the observed cut list.
  L.pushRecord(roadRestorationMaterials(L.rawLen(1).int))
  1

proc registerWideRoads*(L: PState) =
  L.register("nativePendingRoadDestination", luaPendingRoadDestination)
  L.registerRoadEndpoints()
  ## Bind the route planner while the adapter retains walking and world queries.
  L.register("nativeRoadTiles", luaRoadTiles)
  L.register("nativeRoadFloorMatches", luaRoadFloorMatches)
  L.register("nativeRecessRoads", luaRecessRoads)
  L.register("nativeRoadRestorations", luaRoadRestorations)
  L.register("nativeRecordRestoredRoadCell", luaRecordRestoredRoadCell)
  L.register("nativeFinishRoadRestorations", luaFinishRoadRestorations)
  L.register("nativeRoadRestorationMatches", luaRoadRestorationMatches)
  L.register("nativeResolveRoadFloorEdit", luaResolveRoadFloorEdit)
  L.register("nativeReconcileRoadFloorConflict", luaReconcileRoadFloorConflict)
  L.register("nativeResolveRoadHalfStep", luaResolveRoadHalfStep)
  L.register("nativeRoadRestoreStep", luaRoadRestoreStep)
  L.register("nativeSurveyRoadRestoration", luaSurveyRoadRestoration)
  L.register("nativeRoadRestorationMaterials", luaRoadRestorationMaterials)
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
  L.register("nativeRoadSourcePlan", luaRoadSourcePlan)
  L.register("nativeRoadSourceStandable", luaRoadSourceStandable)
  L.register("nativeLowerRoadCells", luaLowerRoadCells)
  L.register("nativeRoadGradeChecks", luaRoadGradeChecks)
  L.register("nativeIndexGradeRoad", luaIndexGradeRoad)
  L.register("nativeAcceptRoadGradeStep", luaAcceptRoadGradeStep)
  L.register("nativeRoadGradeStepProblem", luaRoadGradeStepProblem)
  L.register("nativeRoadGradeSlope", luaRoadGradeSlope)
  L.register("nativePlanRoadGrade", luaPlanRoadGrade)
  L.register("nativeLevelRoadTiles", luaLevelRoadTiles)
