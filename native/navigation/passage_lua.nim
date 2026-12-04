## Expose shared supported-passage decisions to the Minecraft action adapters.

import
  std/options,
  ../[lua53, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  ./passage_search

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

proc luaPassageFrontiers(L: PState): cint {.cdecl.} =
  ## Rank the connected passage edges with the same saved survey history.
  let bounds = L.readBounds(1)
  var reached: seq[PassageCell]
  L.pushnil()
  while L.next(2) != 0:
    let index = L.absIndex(-1)
    let point = L.feetAt(index)
    reached.add PassageCell(cell: (point.x.int, point.y.int, point.z.int),
      steps: L.numberAt(index, "steps").int, key: L.toString(-2))
    L.pop()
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

proc registerPassages*(L: PState) =
  ## Share observation and search rules between companion and client mining.
  L.register("nativePassageStand", luaPassageStand)
  L.register("nativeReachablePassages", luaReachablePassages)
  L.register("nativePassageFrontiers", luaPassageFrontiers)
