## Expose shared supported-passage decisions to the Minecraft action adapters.

import
  std/[options, sets],
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../observations/queries,
  ../policy/query_payloads,
  ../structure_skills/building,
  ../terrain_skills/lua_box,
  ./[mine_return, passage_search, recorded_route_lua, recorded_routes, resource_search]

proc numberAt(L: PState, index: cint, key: cstring): float64 =
  ## Read the position or count provided by the observed Lua snapshot.
  discard L.getfield(index, key)
  result = L.toNumber(-1)
  L.pop()

proc feetAt(L: PState, index: cint): Feet =
  ## Preserve fractional actor positions and prior observed arrivals.
  Feet(x: L.numberAt(index, "x"), y: L.numberAt(index, "y"), z: L.numberAt(index, "z"))

proc pointList(L: PState, index: cint): seq[Feet] =
  ## Read visited or refused points in the actual search history.
  var key = 1
  while L.geti(index, key) == TTABLE:
    result.add L.feetAt(L.absIndex(-1))
    L.pop()
    inc key
  L.pop()

proc keyNumber(L: PState, name: cstring, value: int) =
  ## Store integral coordinates and route cost on the top table.
  L.pushinteger(value)
  L.setfield(-2, name)

proc pushPassage(L: PState, passage: PassageCell) =
  ## Keep the old coordinate and walk distance format for route consumers.
  L.createtable(0, 7)
  L.keyNumber("x", passage.cell.x)
  L.keyNumber("y", passage.cell.y)
  L.keyNumber("z", passage.cell.z)
  L.keyNumber("steps", passage.steps)

proc luaPassageStand(L: PState): cint {.cdecl.} =
  ## Check just the relevant cells for an isolated standing-position query.
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushbool(false)
    return 1
  let bounds = L.readBounds(1)
  let cell: TerrainCell = (L.toInt(3).int, L.toInt(4).int, L.toInt(5).int)
  let supported = observedStanding(bounds, cell, proc(point: TerrainCell): string =
    let key = passageKey(point)
    discard L.getfield(2, key.cstring)
    result = L.toString(-1)
    L.pop())
  L.pushbool(supported)
  1

proc luaReachablePassages(L: PState): cint {.cdecl.} =
  ## Read the observed volume once, then compute its connected floor cells.
  let survey = L.readBox(1, 2)
  let origin = L.feetAt(3)
  let domain = if L.kind(4) == TTABLE:
      some(PassageDomain(center: L.feetAt(4), radius: L.toNumber(5), depth: L.toNumber(6)))
    else: none(PassageDomain)
  let reached = reachablePassages(survey, origin, domain)
  L.createtable(0, reached.len.cint)
  for point in reached:
    let key = passageKey(point.cell)
    L.pushPassage(point)
    L.setfield(-2, key.cstring)
  # The Lua search yielded after its first eleven expansions. Keep a tick
  # boundary even though Nim now completes the pass in one call.
  L.pushbool(reached.len >= 11)
  2

proc luaPassageWalkStep(L: PState): cint {.cdecl.} =
  ## Bound observation, expansion and Lua output together so a large open
  ## floor cannot overrun the actor's tick budget. This cursor is task-local.
  let bounds = L.readBounds(1)
  let domain = if L.kind(4) == TTABLE:
      some(PassageDomain(center: L.feetAt(4), radius: L.toNumber(5), depth: L.toNumber(6)))
    else: none(PassageDomain)
  let resumed = L.kind(7) == TTABLE
  if resumed: L.pushvalue(7)
  else: L.createtable(0, 4)
  let state = L.absIndex(-1)
  if resumed: discard L.getfield(state, "reached")
  else:
    L.createtable(0, 0)
    L.pushvalue(-1)
    L.setfield(state, "reached")
  let reached = L.absIndex(-1)
  if resumed: discard L.getfield(state, "queue")
  else:
    L.createtable(0, 0)
    L.pushvalue(-1)
    L.setfield(state, "queue")
  let queue = L.absIndex(-1)
  var tail = if resumed: L.numberAt(state, "tail").int else: 0
  var head = if resumed: L.numberAt(state, "head").int else: 1
  proc blockAt(cell: TerrainCell): string =
    let key = passageKey(cell)
    discard L.getfield(2, key.cstring)
    result = L.toString(-1)
    L.pop()
  proc append(passage: PassageCell) =
    if not domain.withinPassages(passage.cell): return
    let key = passageKey(passage.cell)
    let seen = L.getfield(reached, key.cstring) != TNIL
    L.pop()
    if seen: return
    inc tail
    L.pushPassage(passage)
    L.pushvalue(-1)
    L.seti(queue, tail)
    L.setfield(reached, key.cstring)
  if not resumed:
    for passage in passageSeeds(bounds, L.feetAt(3), blockAt): append(passage)
  for _ in 0..<24:
    if head > tail: break
    discard L.geti(queue, head)
    let index = L.absIndex(-1)
    let pos = L.feetAt(index)
    let passage = PassageCell(cell: (pos.x.int, pos.y.int, pos.z.int), steps: L.numberAt(index, "steps").int)
    L.pop()
    inc head
    for neighbor in passageNeighbors(bounds, passage, blockAt): append(neighbor)
  L.pop(2)
  L.keyNumber("head", head)
  L.keyNumber("tail", tail)
  L.pushbool(head > tail)
  2

proc passagesAt(L: PState, tableIndex: cint): seq[PassageCell] =
  ## Decode the connected observed cells with their existing route costs.
  L.pushnil()
  while L.next(tableIndex) != 0:
    let index = L.absIndex(-1)
    let point = L.feetAt(index)
    result.add PassageCell(cell: (point.x.int, point.y.int, point.z.int),
      steps: L.numberAt(index, "steps").int, key: L.toString(-2))
    L.pop()

proc luaPassageFrontiers(L: PState): cint {.cdecl.} =
  ## Rank the connected passage edges with the same saved survey history.
  let bounds = L.readBounds(1)
  let reached = L.passagesAt(2)
  let domain = PassageDomain(center: L.feetAt(3), radius: L.toNumber(4), depth: L.toNumber(5))
  let ranked = passageFrontiers(bounds, reached, L.pointList(6), L.pointList(7), domain,
    L.toNumber(8), L.toBool(9))
  L.createtable(ranked.len.cint, 0)
  for index, frontier in ranked:
    L.pushPassage(frontier.reached)
    L.pushstring(frontier.reached.key)
    L.setfield(-2, "key")
    L.pushnumber(frontier.lower)
    L.setfield(-2, "lower")
    L.pushnumber(frontier.score)
    L.setfield(-2, "score")
    L.seti(-2, index + 1)
  1

proc luaResourceInside(L: PState): cint {.cdecl.} =
  L.pushbool(resourceInside(L.feetAt(2), L.feetAt(1), L.toNumber(3), L.toNumber(4)))
  1

proc luaResourceSearchBudget(L: PState): cint {.cdecl.} =
  ## Keep both exploration entry points on the same limits and saved visit arrays.
  discard L.getfield(1, "visited")
  let visits = L.rawLen(-1).int
  L.pop()
  let budget = resourceSearchBudget(L.intField(1, "workHops").get(0), visits, L.toInt(2).int, L.toInt(3).int)
  if budget != searchSegment:
    for field in ["visited", "blocked"]:
      discard L.getfield(1, field.cstring)
      let exists = L.toBool(-1)
      L.pop()
      if not exists:
        L.createtable(0, 0)
        L.setfield(1, field.cstring)
  case budget
  of searchReady: return 0
  of searchSegment: L.pushstring("segment")
  of searchExhausted: L.pushstring("the finite resource search has exhausted its reached-area budget")
  L.pushRecord(budget)
  2

proc luaPassageDomain(L: PState): cint {.cdecl.} =
  let domain = PassageDomain(center: L.feetAt(1), radius: L.toNumber(5), depth: L.toNumber(6))
  L.pushbool(domain.contains(Feet(x: L.toNumber(2), y: L.toNumber(3), z: L.toNumber(4))))
  1

proc luaResourceLegs(L: PState): cint {.cdecl.} =
  var search = ResourceSearch(origin: L.feetAt(2), center: L.feetAt(3), wood: L.toString(5) == "wood",
    range: L.toNumber(6), depth: L.toNumber(7), followLevel: L.boolField(4, "followLevel"),
    flatHops: L.intField(4, "flatHops").get(0), tries: L.intField(8, "tries").get(0))
  if L.getfield(4, "mineDomain") == TTABLE:
    search.mine = some(PassageDomain(center: L.feetAt(-1),
      radius: L.numberField(8, "range"), depth: L.numberField(8, "depth")))
  L.pop()
  L.pushRecord(resourceLegs(L.pointList(1), search))
  1

proc luaRecordResourceLeg(L: PState): cint {.cdecl.} =
  ## Append one grounded arrival with its counters, or retain the bounded failed leg.
  let actual = L.observedRoutePoint(4)
  let arrival = if actual.isSome:
      resourceArrival(L.feetAt(2), L.feetAt(3), L.feetAt(4), L.boolField(4, "onGround"), L.toBool(5),
        L.intField(1, "flatHops").get(0), L.intField(1, "workHops").get(0))
    else: none(ResourceArrival)
  var changed = false
  if arrival.isSome:
    if L.getfield(1, "visited") != TTABLE:
      raise newException(LuaError, "invalid saved resource visits")
    let
      history = L.gettop()
      size = L.rawLen(history).int
      reached = arrival.get()
    let last = if size > 0:
        discard L.geti(history, size)
        L.observedRoutePoint(-1)
      else: none(RoutePoint)
    if last != actual:
      L.pushRecord(reached.point)
      L.seti(history, size + 1)
      L.pushinteger(reached.flatHops)
      L.setfield(1, "flatHops")
      L.pushinteger(reached.workHops)
      L.setfield(1, "workHops")
      changed = true
  else:
    if L.getfield(1, "blocked") != TTABLE:
      raise newException(LuaError, "invalid saved resource failures")
    let size = L.rawLen(-1).int
    if size < L.toInt(6).int:
      L.pushvalue(2)
      L.seti(-2, size + 1)
      changed = true
  L.pushbool(arrival.isSome)
  L.pushbool(changed)
  2

proc luaGroundedResourcePoint(L: PState): cint {.cdecl.} =
  let heightTolerance = if L.kind(4) == TNUMBER: L.toNumber(4) else: 0.2
  L.pushbool(groundedResourcePoint(L.feetAt(2), L.feetAt(1), L.boolField(2, "onGround"),
    L.toNumber(3), heightTolerance))
  1

proc observedCoordinate(L: PState, table: cint, key: cstring): float =
  defer: L.pop()
  if L.getfield(table, key) != TNUMBER: raise newException(LuaError, "missing mine entrance coordinate")
  L.coordinateNumber(-1)

proc surveyCell(L: PState, table: cint): TerrainCell =
  (L.requiredInt(table, "x").int, L.requiredInt(table, "y").int, L.requiredInt(table, "z").int)

iterator surveyEntries(L: PState, array: cint, limit: int): cint =
  for key in 1 .. limit + 1:
    if L.geti(array, key) == TNIL:
      L.pop()
      break
    if key > limit: raise newException(LuaError, "invalid mine survey length")
    yield L.absIndex(-1)
    L.pop()

proc readMineSurvey(L: PState, explore: cint, limit: int): MineSurvey =
  ## Decode ordered observations and active route indices without mutating the save.
  if L.getfield(explore, "visited") != TTABLE: raise newException(LuaError, "missing mine survey history")
  for entry in L.surveyEntries(L.absIndex(-1), limit):
    if L.kind(entry) != TTABLE: raise newException(LuaError, "invalid reached survey cell")
    result.visited.add L.surveyCell(entry)
  L.pop()
  case L.getfield(explore, "center")
  of TNIL: discard
  of TTABLE: result.center = some(L.surveyCell(L.absIndex(-1)))
  else: raise newException(LuaError, "invalid mine survey center")
  L.pop()
  case L.getfield(explore, "route")
  of TNIL: discard
  of TTABLE:
    var indices: seq[int]
    for entry in L.surveyEntries(L.absIndex(-1), limit):
      if L.kind(entry) != TNUMBER: raise newException(LuaError, "invalid mine survey index")
      indices.add L.toInt(entry).int
    result.indices = some(indices)
  else: raise newException(LuaError, "invalid mine survey route")
  L.pop()
  result.schema = L.optionalInt(explore, "pathSchema").map(proc (x: int64): int = x.int)
  result.hops = L.optionalInt(explore, "hops").map(proc (x: int64): int = x.int)

proc observedMineRoute(L: PState, target, explore: cint, limit: int): Option[MineSurveyRoute] =
  ## An incomplete or incompatible saved route does not establish a parent.
  let top = L.gettop()
  try:
    if L.kind(target) == TTABLE and L.kind(explore) == TTABLE:
      let entrance = Feet(x: L.observedCoordinate(target, "x"), y: L.observedCoordinate(target, "y"),
        z: L.observedCoordinate(target, "z"))
      result = mineSurveyRoute(entrance, L.readMineSurvey(explore, limit), limit)
  except ValueError, LuaError:
    discard
  finally:
    L.settop(top)

proc requestMineRoute(L: PState, request, explore: cint, limit: int): Option[MineSurveyRoute] =
  ## Use the request's original entrance, even when its reached center has moved.
  discard L.getfield(request, "target")
  result = L.observedMineRoute(L.gettop(), explore, limit)
  L.pop()

proc optionalBool(L: PState, table: cint, name: cstring): Option[bool] =
  ## Preserve an omitted legacy flag independently of an explicit false.
  if L.getfield(table, name) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc readMineBacktrack(L: PState, pending: cint): Option[MineBacktrack] =
  ## Read the exact pending request instead of reconstructing it from fresh indices.
  if L.kind(pending) != TTABLE: return
  let (leaf, parent) = (L.intField(pending, "from"), L.intField(pending, "parent"))
  if leaf.isSome and parent.isSome:
    result = some(MineBacktrack(`from`: leaf.get(), parent: parent.get(),
      countWork: L.optionalBool(pending, "countWork")))

proc writeMineRoute(L: PState, explore: cint, indices: seq[int]) =
  ## Persist the current route with its existing schema, retaining coverage rows.
  L.pushRecord(indices)
  L.setfield(explore, "route")
  L.pushinteger(1)
  L.setfield(explore, "pathSchema")

proc beginMineBacktrack(L: PState): bool =
  ## Start a recorded parent move without crediting any motion or changing history.
  if L.getfield(1, "explore") != TTABLE: return false
  let explore = L.gettop()
  let route = L.requestMineRoute(1, explore, L.toInt(3).int)
  if route.isNone: return false
  let countWork = if L.kind(2) == TBOOLEAN: some(L.toBool(2)) else: none(bool)
  var spent = L.intField(explore, "workHops").get(L.intField(explore, "hops").get(0))
  if L.getfield(1, "prospect") == TTABLE: spent += L.intField(-1, "work").get(0)
  let pending = route.get().planMineBacktrack(countWork, spent, L.toInt(4).int)
  if pending.isNone: return false
  L.writeMineRoute(explore, route.get().indices)
  L.pushRecord(pending.get())
  L.setfield(explore, "backtrack")
  true

proc luaBeginMineBacktrack(L: PState): cint {.cdecl.} =
  ## Schedule the previous actual junction in the durable survey.
  L.pushbool(L.beginMineBacktrack())
  1

proc luaMineBacktrackTarget(L: PState): cint {.cdecl.} =
  ## Return the saved pending row and the observed parent for the actor to walk toward.
  if L.getfield(1, "explore") == TTABLE:
    let explore = L.gettop()
    let route = L.requestMineRoute(1, explore, L.toInt(2).int)
    discard L.getfield(explore, "backtrack")
    let pending = L.readMineBacktrack(L.gettop())
    if route.isSome and pending.isSome:
      let target = route.get().mineBacktrackTarget(pending.get())
      if target.isSome:
        L.pushRecord(target.get())
        return 2
  L.pushnil()
  1

proc observedFeet(L: PState, index: cint): Option[Feet] =
  ## Keep absent actor coordinates distinct from a legitimate position at zero.
  L.observedRoutePoint(index).map(proc (p: RoutePoint): Feet = Feet(x: p.x, y: p.y, z: p.z))

proc luaCaptureMineExit(L: PState): cint {.cdecl.} =
  ## Replace the return record only with the request's valid reached prefix.
  let route = L.requestMineRoute(1, 2, L.toInt(5).int)
  let id = L.intField(1, "id")
  if route.isSome and id.isSome:
    let reached = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
    let record = captureMineExit((id.get(), L.toInt(4).int), route.get(), L.textField(1, "dimension"), reached)
    if record.isSome:
      L.pushnil()
      L.setfield(1, "returnedFromMine")
      L.pushRecord(record.get())
      return 1
  L.pushnil()
  1

proc mineExitIdentity(L: PState, index: cint): Option[MineExitIdentity] =
  ## Match the owning accepted request and the tick that captured this exit.
  if L.kind(index) != TTABLE: return
  let (id, at) = (L.intField(index, "request"), L.intField(index, "at"))
  if id.isSome and at.isSome: result = some((id.get(), at.get()))

proc readLegacyMineExit(L: PState, index: cint): Option[LegacyMineExit] =
  ## Read the existing legacy shape without rounding its waypoints or mutating memory.
  let top = L.gettop()
  defer: L.settop(top)
  let identity = L.mineExitIdentity(index)
  if identity.isNone or not L.boolField(index, "legacy") or L.intField(index, "schema") != some(1): return
  let (dimension, steps) = (L.optionalTextField(index, "dimension"), L.intField(index, "steps").get(0))
  discard L.getfield(index, "entrance")
  let entrance = L.observedFeet(L.gettop())
  if dimension.isNone or steps < 0 or entrance.isNone: return
  let pendingKind = L.getfield(index, "pending")
  let pending = L.observedFeet(L.gettop())
  if pendingKind != TNIL and pending.isNone: return
  let id = identity.get()
  var route = LegacyMineExit(schema: 1, request: id.request, at: id.at, dimension: dimension.get(),
    entrance: entrance.get(), legacy: true, steps: steps, pending: pending)
  case L.getfield(index, "blocked")
  of TTABLE:
    let rows = L.gettop()
    for i in 1 .. L.rawLen(rows).int:
      discard L.geti(rows, i)
      let point = L.observedFeet(L.gettop())
      if point.isNone: return
      route.blocked.add point.get()
      L.pop()
  of TNIL: discard
  else: return
  some(route)

proc luaLegacyMineExit(L: PState): cint {.cdecl.} =
  ## Recover an existing request's real entrance when there is no recorded route.
  let feet = L.observedFeet(2)
  if feet.isNone or L.kind(1) != TTABLE:
    L.pushnil()
    return 1
  var anchors: seq[LegacyMineAnchor]
  for i in 1 .. L.rawLen(1).int:
    if L.geti(1, i) == TTABLE:
      let row = L.gettop()
      let id = L.intField(row, "id")
      if id.isSome and L.textField(row, "kind") == "mine_ore":
        discard L.getfield(row, "target")
        let entrance = L.observedFeet(L.gettop())
        if entrance.isSome:
          anchors.add LegacyMineAnchor(request: id.get(), entrance: entrance.get(),
            status: L.textField(row, "status"), dimension: L.textField(row, "dimension"),
            returned: L.boolField(row, "returnedFromMine"))
        L.pop()
    L.pop()
  L.pushRecord(legacyMineExit(anchors, feet.get(), L.toInt(3).int, L.toNumber(4), L.toNumber(5)))
  1

proc luaPlanLegacyMineAscent(L: PState): cint {.cdecl.} =
  ## Offer a pending climb or a direct entrance attempt within the actual path span.
  let route = L.readLegacyMineExit(1)
  let (plan, point) = if route.isSome: planLegacyMineAscent(route.get(), L.observedFeet(2), L.toInt(3).int)
    else: (mineAscentUnknown, none(Feet))
  L.pushRecord(plan)
  L.pushRecord(point)
  2

proc luaAscendingMineReturn(L: PState): cint {.cdecl.} =
  ## Choose a connected uphill waypoint from the observed volume and retained refusals.
  let (current, route) = (L.observedFeet(2), L.readLegacyMineExit(3))
  let point = if current.isSome and route.isSome:
      ascendingMineReturn(L.passagesAt(1), current.get(), route.get().entrance, route.get().blocked)
    else: none(Feet)
  L.pushRecord(point)
  1

proc luaStageLegacyMineAscent(L: PState): cint {.cdecl.} =
  ## Stage the observed waypoint on the still current request before starting the walk.
  let (expected, live, point) = (L.readLegacyMineExit(1), L.readLegacyMineExit(2), L.observedFeet(3))
  var ok = false
  if expected.isSome and live.isSome and point.isSome:
    var route = live.get()
    ok = stageLegacyMineAscent(expected.get(), route, point.get(), L.toInt(4).int)
    if ok:
      L.pushRecord(route.pending.get())
      L.setfield(2, "pending")
  L.pushbool(ok)
  1

proc luaCommitLegacyMineAscent(L: PState): cint {.cdecl.} =
  ## Record the real result on the same pending climb while keeping other memory fields.
  let (expected, live) = (L.readLegacyMineExit(1), L.readLegacyMineExit(2))
  var outcome = mineExitChanged
  if expected.isSome and live.isSome:
    var route = live.get()
    outcome = settleLegacyMineAscent(expected.get(), route, L.observedFeet(3), L.boolField(3, "onGround"), L.toBool(4))
    case outcome
    of mineExitChanged: discard
    of mineExitBlocked:
      L.pushRecord(route.blocked)
      L.setfield(2, "blocked")
    of mineExitReached:
      L.pushinteger(route.steps)
      L.setfield(2, "steps")
    if outcome != mineExitChanged:
      L.pushnil()
      L.setfield(2, "pending")
  L.pushRecord(outcome)
  1

proc readRecordedMineExit(L: PState, index: cint, limit: int): Option[RecordedMineExit] =
  ## Read the exact reverse route and cursor from the existing schema-one record.
  let top = L.gettop()
  defer: L.settop(top)
  let identity = L.mineExitIdentity(index)
  if identity.isNone or L.boolField(index, "legacy") or L.intField(index, "schema") != some(1): return
  let (cursor, dimension) = (L.intField(index, "next"), L.optionalTextField(index, "dimension"))
  discard L.getfield(index, "entrance")
  let entrance = L.observedFeet(L.gettop())
  if cursor.isNone or dimension.isNone or entrance.isNone or L.getfield(index, "points") != TTABLE: return
  let count = L.rawLen(-1).int
  if count notin 1 .. limit or cursor.get() notin 0 .. count: return
  let array = L.gettop()
  var points = newSeqOfCap[Feet](count)
  for i in 1 .. count:
    discard L.geti(array, i)
    let point = L.observedFeet(L.gettop())
    if point.isNone: return
    points.add point.get()
    L.pop()
  if points[0] != entrance.get(): return
  let id = identity.get()
  some(RecordedMineExit(schema: 1, request: id.request, at: id.at, dimension: dimension.get(),
    entrance: entrance.get(), points: points, next: cursor.get()))

proc sameMineExit(L: PState, expected, current: cint, limit: int): bool =
  ## Require the same owned and reached exit after a yielding observation or walk.
  if L.kind(expected) != TTABLE or L.kind(current) != TTABLE: return false
  if L.boolField(expected, "legacy"):
    let route = L.readLegacyMineExit(expected)
    return route.isSome and route == L.readLegacyMineExit(current)
  let route = L.readRecordedMineExit(expected, limit)
  route.isSome and route == L.readRecordedMineExit(current, limit)

proc luaMineExitCurrent(L: PState): cint {.cdecl.} =
  ## Check that an intervening policy update has not superseded the route.
  L.pushbool(L.sameMineExit(1, 2, L.toInt(3).int))
  1

proc luaMineExitWaypoint(L: PState): cint {.cdecl.} =
  ## Return the next waypoint or a fully traversed recorded-route indicator.
  let route = L.readRecordedMineExit(1, L.toInt(2).int)
  let point = if route.isSome: route.get().mineExitWaypoint() else: none(Feet)
  L.pushRecord(point)
  L.pushbool(route.isSome and route.get().next == 0)
  2

proc luaCommitMineExitLeg(L: PState): cint {.cdecl.} =
  ## Update only the live cursor after physical arrival, leaving other saved fields intact.
  let limit = L.toInt(5).int
  let (expected, current) = (L.readRecordedMineExit(1, limit), L.readRecordedMineExit(2, limit))
  if expected.isNone or current.isNone:
    L.pushRecord(mineExitChanged)
    return 1
  var route = current.get()
  let outcome = settleMineExitLeg(expected.get(), route, L.observedFeet(3), L.boolField(3, "onGround"), L.toBool(4))
  if outcome == mineExitReached:
    L.pushinteger(route.next)
    L.setfield(2, "next")
  L.pushRecord(outcome)
  1

proc luaCompleteMineExit(L: PState): cint {.cdecl.} =
  ## Mark only the request that owned the confirmed exit, leaving the other rows intact.
  let same = L.kind(1) == TTABLE and L.sameMineExit(2, 3, L.toInt(4).int)
  if same:
    let id = L.mineExitIdentity(2).get().request
    for row in 1 .. L.rawLen(1).int:
      if L.geti(1, row) == TTABLE and L.intField(-1, "id") == some(id):
        L.pushbool(true)
        L.setfield(-2, "returnedFromMine")
      L.pop()
  L.pushbool(same)
  1

proc finishMineBacktrack(L: PState): MineBacktrackOutcome =
  ## Revalidate the original pending move before changing the current route.
  if L.getfield(1, "explore") != TTABLE: return mineJunctionChanged
  let explore = L.gettop()
  let route = L.requestMineRoute(1, explore, L.toInt(6).int)
  let pending = L.readMineBacktrack(2)
  discard L.getfield(explore, "backtrack")
  if route.isNone or pending.isNone or L.readMineBacktrack(L.gettop()) != pending: return mineJunctionChanged
  let target = L.observedFeet(3)
  if target.isNone: return mineJunctionChanged
  let path = route.get()
  result = path.mineBacktrackOutcome(pending.get(), target.get(), L.observedFeet(4),
    L.kind(4) == TTABLE and L.boolField(4, "onGround"), L.toBool(5))
  case result
  of mineJunctionChanged: discard
  of mineParentBlocked:
    L.pushRecord(target.get())
    L.keyNumber("leg", path.indices.len - 1)
    L.setfield(explore, "approachBlocked")
  of mineParentReached:
    let parent = pending.get()
    discard L.getfield(explore, "visited")
    discard L.geti(-1, parent.parent)
    let (x, y, z) = L.surveyCell(L.gettop())
    L.writeMineRoute(explore, path.indices[0 ..< path.indices.high])
    L.pushRecord(BlockPosition(x: x, y: y, z: z))
    L.setfield(explore, "center")
    if parent.countWork.get(false):
      L.pushinteger(L.intField(explore, "workHops").get(0) + 1)
      L.setfield(explore, "workHops")
    for field in ["backtrack", "approachBlocked"]:
      L.pushnil()
      L.setfield(explore, field.cstring)
    L.pushinteger(path.indices.len)
    L.setfield(explore, "approachNext")

proc luaFinishMineBacktrack(L: PState): cint {.cdecl.} =
  ## Publish whether a parent move was reached, blocked or superseded.
  L.pushRecord(L.finishMineBacktrack())
  1

proc optionalSurveyCell(L: PState, row: cint): Option[TerrainCell] =
  ## Missing coordinates cannot supply a frontier or a recorded refusal.
  if L.kind(row) != TTABLE: return
  let (x, y, z) = (L.intField(row, "x"), L.intField(row, "y"), L.intField(row, "z"))
  if x.isSome and y.isSome and z.isSome: result = some((x.get(), y.get(), z.get()))

proc readMineFrontier(L: PState, row: cint): Option[MineFrontierAttempt] =
  ## Read the exact interrupted attempt using the existing saved row.
  let cell = L.optionalSurveyCell(row)
  if cell.isNone: return
  let tries = L.intField(row, "tries")
  if tries.isSome:
    let (x, y, z) = cell.get()
    result = some(MineFrontierAttempt(x: x, y: y, z: z, tries: tries.get()))

proc rememberMineCell(L: PState, rows: cint, cell: TerrainCell, limit: int) =
  ## Keep the original chronological limit while preserving each retained row.
  if limit < 1: return
  let size = L.rawLen(rows).int
  let retireOldest = size >= limit
  if retireOldest:
    for index in 1 ..< size:
      discard L.geti(rows, index + 1)
      L.seti(rows, index)
  let (x, y, z) = cell
  L.pushRecord(BlockPosition(x: x, y: y, z: z))
  L.seti(rows, size + 1 - ord(retireOldest))

proc luaRememberMineCell(L: PState): cint {.cdecl.} =
  ## Append a known reached or attempted cell from the actor's survey flow.
  let cell = L.optionalSurveyCell(2)
  if L.kind(1) == TTABLE and cell.isSome: L.rememberMineCell(1, cell.get(), L.toInt(3).int)
  0

proc luaBeginMineFrontier(L: PState): cint {.cdecl.} =
  ## Persist the selected frontier and its retry before the physical walk.
  let cell = L.optionalSurveyCell(2)
  if cell.isSome and L.getfield(1, "explore") == TTABLE:
    let
      explore = L.gettop()
      limit = L.toInt(3).int
      route = L.requestMineRoute(1, explore, limit)
    if route.isSome and L.getfield(explore, "visited") == TTABLE and L.rawLen(-1).int < limit:
      discard L.getfield(explore, "pending")
      let attempt = nextMineFrontierAttempt(cell.get(), L.readMineFrontier(L.gettop()))
      if attempt.tries > L.toInt(4).int:
        if L.getfield(explore, "blocked") == TTABLE:
          L.rememberMineCell(L.gettop(), attempt.cell, limit)
          L.pushnil()
          L.setfield(explore, "pending")
          L.pushRecord(mineFrontierSpent)
          L.pushRecord(attempt)
          return 2
      else:
        L.pushRecord(mineFrontierPlanned)
        L.pushRecord(attempt)
        L.pushvalue(-1)
        L.setfield(explore, "pending")
        L.pushRecord(route.get().indices)
        return 3
  L.pushRecord(mineFrontierStale)
  1

proc sameMineRoute(L: PState, indices: cint, route: MineSurveyRoute): bool =
  ## Do not append a reached cell onto a different active prefix after a yield.
  if L.kind(indices) != TTABLE or L.rawLen(indices).int != route.indices.len: return false
  for offset, expected in route.indices:
    let matches = L.geti(indices, offset + 1) == TNUMBER and L.toInt(-1).int == expected
    L.pop()
    if not matches: return false
  true

proc mineExitOwned(L: PState, idx, request: cint): bool =
  ## Let an empty exit or this request's own exit carry the next confirmed leg.
  if L.kind(idx) == TNIL: return true
  if L.kind(idx) != TTABLE: return false
  let owner = L.intField(idx, "request")
  owner.isSome and owner == L.intField(request, "id")

proc pushMineApproach(L: PState, plan: MineApproachPlan, first = 0, last = 0): cint =
  ## Pass the walk range to the actor adapter only when movement is needed.
  L.pushRecord(plan)
  if plan != mineApproachWalk: return 1
  L.pushinteger(first)
  L.pushinteger(last)
  3

proc luaPlanMineApproach(L: PState): cint {.cdecl.} =
  ## Plan re-entry on the request's actual current prefix and recorded cursor.
  if L.getfield(1, "explore") != TTABLE: return L.pushMineApproach(mineApproachReady)
  let explore = L.gettop()
  if L.getfield(explore, "center") == TNIL: return L.pushMineApproach(mineApproachReady)
  let route = L.requestMineRoute(1, explore, L.toInt(4).int)
  if route.isNone: return L.pushMineApproach(mineApproachUnavailable)
  let pendingKind = L.getfield(explore, "backtrack")
  let backtrack = L.readMineBacktrack(L.gettop())
  if pendingKind != TNIL and backtrack.isNone: return L.pushMineApproach(mineApproachJunctionChanged)
  let (plan, first, last) = route.get().planMineApproach(backtrack, L.observedFeet(2),
    L.boolField(2, "onGround"), L.mineExitOwned(3, 1), L.boolField(1, "returnedFromMine"),
    L.intField(explore, "approachNext").get(1), L.toNumber(5), L.toNumber(6))
  L.pushMineApproach(plan, first, last)

proc beginMineApproach(L: PState): Option[MineApproachLeg] =
  ## Keep the old saved cursor and retain the leg identity for the upcoming walk.
  if L.getfield(1, "explore") != TTABLE: return
  let explore = L.gettop()
  let (id, route) = (L.intField(1, "id"), L.requestMineRoute(1, explore, L.toInt(3).int))
  if id.isNone or route.isNone: return
  let cursor = L.toInt(2).int
  let pendingKind = L.getfield(explore, "backtrack")
  let backtrack = L.readMineBacktrack(L.gettop())
  if pendingKind != TNIL and backtrack.isNone: return
  let path = route.get()
  if cursor notin 1 .. path.mineApproachLimit(backtrack): return
  L.pushinteger(cursor)
  L.setfield(explore, "approachNext")
  some(MineApproachLeg(request: id.get(), leg: cursor, point: path.points[cursor - 1],
    indices: path.indices, backtrack: backtrack, returned: L.boolField(1, "returnedFromMine")))

proc luaBeginMineApproach(L: PState): cint {.cdecl.} =
  ## Store the departure cursor before letting the adapter yield.
  L.pushRecord(L.beginMineApproach())
  1

proc finishMineApproach(L: PState): MineApproachOutcome =
  ## Apply an observed walk only to its original request, waypoint and pending cursor.
  if L.kind(2) != TTABLE or L.getfield(1, "explore") != TTABLE: return mineApproachChanged
  let explore = L.gettop()
  let id = L.intField(2, "request")
  let leg = L.intField(2, "leg")
  if id.isNone or L.intField(1, "id") != id or leg.isNone or L.intField(explore, "approachNext") != leg or
      L.boolField(1, "returnedFromMine") != L.boolField(2, "returned"):
    return mineApproachChanged
  let route = L.requestMineRoute(1, explore, L.toInt(6).int)
  if route.isNone: return mineApproachChanged
  discard L.getfield(2, "indices")
  if not L.sameMineRoute(L.gettop(), route.get()): return mineApproachChanged
  discard L.getfield(2, "backtrack")
  let backtrack = L.readMineBacktrack(L.gettop())
  let pendingKind = L.getfield(explore, "backtrack")
  if (pendingKind != TNIL and backtrack.isNone) or L.readMineBacktrack(L.gettop()) != backtrack:
    return mineApproachChanged
  let cursor = leg.get()
  if cursor notin 1 .. route.get().mineApproachLimit(backtrack): return mineApproachChanged
  let target = route.get().points[cursor - 1]
  discard L.getfield(2, "point")
  if L.observedFeet(L.gettop()) != some(target): return mineApproachChanged
  if not L.mineExitOwned(5, 1): return mineApproachExitChanged
  if not reachedMineApproach(L.observedFeet(3), target, L.boolField(3, "onGround"), L.toBool(4)):
    L.pushRecord(target)
    L.keyNumber("leg", cursor)
    L.setfield(explore, "approachBlocked")
    return mineApproachBlocked
  L.pushinteger(cursor + 1)
  L.setfield(explore, "approachNext")
  L.pushnil()
  L.setfield(explore, "approachBlocked")
  mineApproachReached

proc luaFinishMineApproach(L: PState): cint {.cdecl.} =
  ## Return the actual waypoint result for publication and exit capture.
  L.pushRecord(L.finishMineApproach())
  1

proc finishMineFrontier(L: PState): MineFrontierOutcome =
  ## Apply one observed movement to the original pending attempt and route.
  let pending = L.readMineFrontier(2)
  if pending.isNone or L.getfield(1, "explore") != TTABLE: return mineFrontierStale
  let
    explore = L.gettop()
    limit = L.toInt(6).int
    path = L.requestMineRoute(1, explore, limit)
  discard L.getfield(explore, "pending")
  if L.readMineFrontier(L.gettop()) != pending or path.isNone or not L.sameMineRoute(3, path.get()):
    return mineFrontierStale
  let
    attempt = pending.get()
    actual = L.observedFeet(4)
    reached = actual.isSome and reachedMineFrontier(attempt, actual.get(), L.boolField(4, "onGround"), L.toBool(5))
  if not reached:
    if L.getfield(explore, "blocked") != TTABLE: return mineFrontierStale
    L.rememberMineCell(L.gettop(), attempt.cell, limit)
    result = mineFrontierFailed
  else:
    if L.getfield(explore, "visited") != TTABLE or L.rawLen(-1).int >= limit: return mineFrontierStale
    let
      history = L.gettop()
      next = L.rawLen(history).int + 1
      center = BlockPosition(x: attempt.x, y: attempt.y, z: attempt.z)
    L.rememberMineCell(history, attempt.cell, limit)
    L.writeMineRoute(explore, path.get().indices & @[next])
    L.pushRecord(center)
    L.setfield(explore, "center")
    for field in ["hops", "workHops"]:
      L.pushinteger(L.intField(explore, field.cstring).get(0) + 1)
      L.setfield(explore, field.cstring)
    result = mineFrontierReached
  L.pushnil()
  L.setfield(explore, "pending")

proc luaFinishMineFrontier(L: PState): cint {.cdecl.} =
  ## Report actual completion, failure, or a superseded attempt to the adapter.
  L.pushRecord(L.finishMineFrontier())
  1

proc luaMineReturnBaseFloor(L: PState): cint {.cdecl.} =
  ## Request fresh support on the recorded home floor without consulting chest state.
  if L.kind(1) != TTABLE:
    L.pushnil()
    return 1
  let (x0, x1, z0, z1, floorY) = (L.intField(1, "x0"), L.intField(1, "x1"),
    L.intField(1, "z0"), L.intField(1, "z1"), L.intField(1, "floorY"))
  if x0.isNone or x1.isNone or z0.isNone or z1.isNone or floorY.isNone:
    L.pushnil()
    return 1
  let bounds = Footprint(x0: x0.get(), x1: x1.get(), z0: z0.get(), z1: z1.get())
  let floor = mineReturnBaseFloor(L.feetAt(2), L.boolField(2, "onGround"), bounds, floorY.get())
  if floor.isSome:
    let (x, y, z) = floor.get()
    L.pushRecord(BlockPosition(x: x, y: y, z: z))
  else:
    L.pushnil()
  1

proc luaPlanResourceBacktrack(L: PState): cint {.cdecl.} =
  ## Save the most recent eligible prior reached point before resuming movement.
  if L.getfield(1, "backtrack") == TTABLE: return 1
  if L.getfield(1, "visited") != TTABLE:
    raise newException(LuaError, "invalid saved resource visits")
  let history = L.gettop()
  let visited = L.pointList(history)
  if L.getfield(1, "backtracked") != TTABLE:
    L.pop()
    L.createtable(0, 0)
    L.pushvalue(-1)
    L.setfield(1, "backtracked")
  let backtracked = L.gettop()
  var returned: HashSet[int]
  for index in 1..<visited.len:
    if L.boolField(backtracked, ($index).cstring): returned.incl index
  let target = resourceBacktrack(visited, returned)
  if target == 0:
    L.pushnil()
  else:
    L.createtable(0, 2)
    L.keyNumber("index", target)
    discard L.geti(history, target)
    L.setfield(-2, "point")
    L.pushvalue(-1)
    L.setfield(1, "backtrack")
  1

proc commitResourceBacktrack(L: PState): bool =
  ## Mark the original row only when the same pending leg reaches its saved stance.
  if not L.toBool(4) or L.kind(2) != TTABLE or
      L.getfield(1, "backtrack") != TTABLE or L.rawEqual(-1, 2) == 0: return false
  let index = L.intField(2, "index").get(0)
  discard L.getfield(2, "point")
  let target = L.observedRoutePoint(-1)
  let actual = L.observedRoutePoint(3)
  if target.isNone or actual.isNone or not reachedRouteEndpoint(
      actual.get(), target.get(), 0.3, L.boolField(3, "onGround"), true): return false
  if L.getfield(1, "visited") != TTABLE or index < 1 or index >= L.rawLen(-1).int: return false
  discard L.geti(-1, index)
  if L.observedRoutePoint(-1) != target or L.getfield(1, "backtracked") != TTABLE: return false
  L.pushbool(true)
  L.setfield(-2, ($index).cstring)
  L.pushnil()
  L.setfield(1, "backtrack")
  true

proc luaCommitResourceBacktrack(L: PState): cint {.cdecl.} =
  ## Return whether an actual walk settled the saved backtrack.
  L.pushbool(L.commitResourceBacktrack())
  1

proc registerPassages*(L: PState) =
  ## Share observation and search rules between companion and client mining.
  L.register("nativePassageStand", luaPassageStand)
  L.register("nativeReachablePassages", luaReachablePassages)
  L.register("nativePassageWalkStep", luaPassageWalkStep)
  L.register("nativePassageFrontiers", luaPassageFrontiers)
  L.register("nativeResourceInside", luaResourceInside)
  L.register("nativeResourceSearchBudget", luaResourceSearchBudget)
  L.register("nativePassageDomain", luaPassageDomain)
  L.register("nativeResourceLegs", luaResourceLegs)
  L.register("nativeRecordResourceLeg", luaRecordResourceLeg)
  L.register("nativeGroundedResourcePoint", luaGroundedResourcePoint)
  L.register("nativeAscendingMineReturn", luaAscendingMineReturn)
  L.register("nativeLegacyMineExit", luaLegacyMineExit)
  L.register("nativePlanLegacyMineAscent", luaPlanLegacyMineAscent)
  L.register("nativeStageLegacyMineAscent", luaStageLegacyMineAscent)
  L.register("nativeCommitLegacyMineAscent", luaCommitLegacyMineAscent)
  L.register("nativeCaptureMineExit", luaCaptureMineExit)
  L.register("nativeMineExitCurrent", luaMineExitCurrent)
  L.register("nativeMineExitWaypoint", luaMineExitWaypoint)
  L.register("nativeCommitMineExitLeg", luaCommitMineExitLeg)
  L.register("nativeCompleteMineExit", luaCompleteMineExit)
  L.register("nativeBeginMineBacktrack", luaBeginMineBacktrack)
  L.register("nativeMineBacktrackTarget", luaMineBacktrackTarget)
  L.register("nativeFinishMineBacktrack", luaFinishMineBacktrack)
  L.register("nativePlanMineApproach", luaPlanMineApproach)
  L.register("nativeBeginMineApproach", luaBeginMineApproach)
  L.register("nativeFinishMineApproach", luaFinishMineApproach)
  L.register("nativeRememberMineCell", luaRememberMineCell)
  L.register("nativeBeginMineFrontier", luaBeginMineFrontier)
  L.register("nativeFinishMineFrontier", luaFinishMineFrontier)
  L.register("nativeMineReturnBaseFloor", luaMineReturnBaseFloor)
  L.register("nativePlanResourceBacktrack", luaPlanResourceBacktrack)
  L.register("nativeCommitResourceBacktrack", luaCommitResourceBacktrack)
