## Convert Lua's observed route map into the shared recorded-route planner.

import
  std/[math, options, tables],
  ../[lua53, lua_fields, lua_values],
  ./recorded_routes

proc coordinate(L: PState, index: cint, key: cstring): Option[float64] =
  ## A missing observation cannot provide a route endpoint.
  if L.getfield(index, key) == TNUMBER:
    let value = L.toNumber(-1)
    if value.classify notin {fcNan, fcInf, fcNegInf}: result = some(value)
  L.pop()

proc observedRoutePoint*(L: PState, index: cint): Option[RoutePoint] =
  ## Read a reached point without rounding away its exact position.
  if L.kind(index) != TTABLE: return
  let
    x = L.coordinate(index, "x")
    y = L.coordinate(index, "y")
    z = L.coordinate(index, "z")
  if x.isSome and y.isSome and z.isSome:
    result = some((x.get(), y.get(), z.get()))

proc route(L: PState, index: cint): WalkedRoute =
  ## Retain the observed graph and its traversal order without inventing links.
  if L.kind(index) != TTABLE: return
  if L.getfield(index, "nodes") == TTABLE:
    let nodes = L.absIndex(-1)
    L.pushnil()
    while L.next(nodes) != 0:
      if L.kind(-2) == TSTRING:
        let at = L.observedRoutePoint(-1)
        if at.isSome: result.nodes[L.toString(-2)] = at.get()
      L.pop()
  L.pop()
  if L.getfield(index, "edges") == TTABLE:
    let edges = L.absIndex(-1)
    L.pushnil()
    while L.next(edges) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
        let start = L.toString(-2)
        let neighbors = L.absIndex(-1)
        L.pushnil()
        while L.next(neighbors) != 0:
          if L.kind(-2) == TSTRING and L.kind(-1) == TBOOLEAN and L.toBool(-1):
            result.edges.mgetOrPut(start, @[]).add L.toString(-2)
          L.pop()
      L.pop()
  L.pop()

proc luaLocalRouteLeg(L: PState): cint {.cdecl.} =
  ## Apply the same observation window to every candidate and executed leg.
  let (feet, target) = (L.observedRoutePoint(1), L.observedRoutePoint(2))
  L.pushbool(feet.isSome and target.isSome and localRouteLeg(feet.get(), target.get(), L.toNumber(3)))
  1

proc luaRouteKey(L: PState): cint {.cdecl.} =
  let observed = L.observedRoutePoint(1)
  if observed.isSome: L.pushstring(observed.get().routeKey)
  else: L.pushnil()
  1

proc luaReachedRouteEndpoint(L: PState): cint {.cdecl.} =
  let (feet, target) = (L.observedRoutePoint(1), L.observedRoutePoint(2))
  L.pushbool(feet.isSome and target.isSome and reachedRouteEndpoint(feet.get(), target.get(),
    L.toNumber(3, 1), L.boolField(1, "grounded"), L.toBool(4)))
  1

proc rememberWalkedLeg(L: PState): bool =
  ## Update the original durable graph only after a grounded leg; preserve its exact wire shape.
  let (before, after) = (L.observedRoutePoint(2), L.observedRoutePoint(3))
  if L.kind(1) != TTABLE or before.isNone or after.isNone or
      L.provenFalse(2, "grounded") or not L.boolField(3, "grounded"): return false
  if L.getfield(1, "nodes") != TTABLE or L.getfield(1, "edges") != TTABLE: return false
  let
    nodes = L.absIndex(-2)
    edges = L.absIndex(-1)
    start = before.get().routeKey
    finish = after.get().routeKey
  for (key, row, neighbor) in [(start, 2.cint, finish), (finish, 3.cint, start)]:
    L.pushvalue(row)
    L.setfield(nodes, key.cstring)
    if L.getfield(edges, key.cstring) != TTABLE:
      L.pop()
      L.createtable(0, 1)
      L.pushvalue(-1)
      L.setfield(edges, key.cstring)
    if key != neighbor:
      L.pushbool(true)
      L.setfield(-2, neighbor.cstring)
    L.pop()
  true

proc luaRememberWalkedLeg(L: PState): cint {.cdecl.} =
  let top = L.gettop()
  let recorded = L.rememberWalkedLeg()
  L.settop(top)
  L.pushbool(recorded)
  1

proc luaLastLocalWaypoint(L: PState): cint {.cdecl.} =
  let start = L.toInt(3).int
  let feet = L.observedRoutePoint(4)
  var last = start
  if feet.isSome and L.kind(1) == TTABLE and L.kind(2) == TTABLE:
    if L.getfield(1, "nodes") == TTABLE:
      let nodes = L.absIndex(-1)
      last = lastLocalWaypoint(feet.get(), start, L.rawLen(2).int, proc(index: int): Option[RoutePoint] =
        if L.geti(2, index) == TSTRING:
          discard L.getfield(nodes, L.toString(-1).cstring)
          result = L.observedRoutePoint(-1)
          L.pop()
        L.pop())
    L.pop()
  L.pushinteger(last)
  1

proc luaRecordedReturn(L: PState): cint {.cdecl.} =
  ## Return the exact waypoint keys; movement still rechecks its real endpoint.
  let (feet, target) = (L.observedRoutePoint(2), L.observedRoutePoint(3))
  let path = if feet.isSome and target.isSome: returnWaypoints(L.route(1), feet.get(), target.get()) else: @[]
  if path.len == 0:
    L.pushnil()
  else:
    L.createtable(path.len.cint, 0)
    for index, key in path:
      L.pushstring(key)
      L.seti(-2, index + 1)
  1

proc luaResourceNeedsWalk(L: PState): cint {.cdecl.} =
  ## Use the supplied route walker only beyond a local leg and without a recorded connection.
  let (feet, target) = (L.observedRoutePoint(2), L.observedRoutePoint(3))
  let connected = feet.isSome and target.isSome and
    (localRouteLeg(feet.get(), target.get()) or
      (L.kind(1) == TTABLE and returnWaypoints(L.route(1), feet.get(), target.get()).len > 0))
  L.pushbool(not connected)
  1

proc routeSupport*(L: PState, request: cint, x, y, z: int): bool =
  ## Never cut an owned return endpoint while the travel graph is still being built.
  let top = L.gettop()
  defer: L.settop(top)
  let key = $x & "," & $y & "," & $z
  if L.getfield(request, "walkedSupports") == TTABLE:
    discard L.getfield(L.absIndex(-1), key.cstring)
    let found = L.toBool(-1)
    L.pop()
    if found: return true
  L.pop()
  discard L.getfield(request, "returnTo")
  let retained = L.observedRoutePoint(L.absIndex(-1))
  L.pop()
  if retained.isSome and retained.get().supportsRoutePoint(x, y, z): return true
  if L.getfield(request, "travel") == TTABLE and L.getfield(L.absIndex(-1), "nodes") == TTABLE:
    let nodes = L.absIndex(-1)
    L.pushnil()
    while L.next(nodes) != 0:
      let candidate = L.observedRoutePoint(L.absIndex(-1))
      if candidate.isSome and candidate.get().supportsRoutePoint(x, y, z): return true
      L.pop()
  false

proc luaRouteSupport(L: PState): cint {.cdecl.} =
  ## Expose the retained support check to actor workflows.
  L.pushbool(L.routeSupport(1, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc registerRecordedRoutes*(L: PState) =
  ## Expose one return-route selector to companion, remote and client Lua skills.
  L.register("nativeLocalRouteLeg", luaLocalRouteLeg)
  L.register("nativeRouteKey", luaRouteKey)
  L.register("nativeReachedRouteEndpoint", luaReachedRouteEndpoint)
  L.register("nativeRememberWalkedLeg", luaRememberWalkedLeg)
  L.register("nativeLastLocalWaypoint", luaLastLocalWaypoint)
  L.register("nativeRecordedReturn", luaRecordedReturn)
  L.register("nativeResourceNeedsWalk", luaResourceNeedsWalk)
  L.register("nativeRouteSupport", luaRouteSupport)
