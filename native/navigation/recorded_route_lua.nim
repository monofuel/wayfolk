## Convert Lua's observed route map into the shared recorded-route planner.

import
  std/[options, tables],
  ../[lua53, lua_values],
  ./recorded_routes

proc coordinate(L: PState, index: cint, key: cstring): Option[float64] =
  ## A missing observation cannot provide a route endpoint.
  if L.getfield(index, key) == TNUMBER: result = some(L.toNumber(-1))
  L.pop()

proc point(L: PState, index: cint): Option[RoutePoint] =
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
        let at = L.point(-1)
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
  let (feet, target) = (L.point(1), L.point(2))
  L.pushbool(feet.isSome and target.isSome and localRouteLeg(feet.get(), target.get(), L.toNumber(3)))
  1

proc luaRecordedReturn(L: PState): cint {.cdecl.} =
  ## Return the exact waypoint keys; movement still rechecks its real endpoint.
  let (feet, target) = (L.point(2), L.point(3))
  let path = if feet.isSome and target.isSome: returnWaypoints(L.route(1), feet.get(), target.get()) else: @[]
  if path.len == 0:
    L.pushnil()
  else:
    L.createtable(path.len.cint, 0)
    for index, key in path:
      L.pushstring(key)
      L.seti(-2, index + 1)
  1

proc luaRouteSupport(L: PState): cint {.cdecl.} =
  ## Never cut an owned return endpoint while the travel graph is still being built.
  let
    x = L.toInt(2).int
    y = L.toInt(3).int
    z = L.toInt(4).int
    key = $x & "," & $y & "," & $z
  if L.getfield(1, "walkedSupports") == TTABLE:
    discard L.getfield(L.absIndex(-1), key.cstring)
    let found = L.toBool(-1)
    L.pop()
    if found:
      L.pushbool(true)
      return 1
  L.pop()
  discard L.getfield(1, "returnTo")
  let retained = L.point(L.absIndex(-1))
  L.pop()
  if retained.isSome and retained.get().supportsRoutePoint(x, y, z):
    L.pushbool(true)
    return 1
  if L.getfield(1, "travel") == TTABLE and L.getfield(L.absIndex(-1), "nodes") == TTABLE:
    let nodes = L.absIndex(-1)
    L.pushnil()
    while L.next(nodes) != 0:
      let candidate = L.point(L.absIndex(-1))
      if candidate.isSome and candidate.get().supportsRoutePoint(x, y, z):
        L.pushbool(true)
        return 1
      L.pop()
  L.pushbool(false)
  1

proc registerRecordedRoutes*(L: PState) =
  ## Expose one return-route selector to companion, remote and client Lua skills.
  L.register("nativeLocalRouteLeg", luaLocalRouteLeg)
  L.register("nativeRecordedReturn", luaRecordedReturn)
  L.register("nativeRouteSupport", luaRouteSupport)
