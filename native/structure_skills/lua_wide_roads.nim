## Adapt the observed road survey to one two-wide route comparison.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, navigation],
  ../terrain_skills/lua_box,
  ./[road_records, wide_roads]

proc luaRoadTiles(L: PState): cint {.cdecl.} =
  ## Expose saved positions and confirmed slab steps without changing the saved format.
  let fallback = if L.kind(1) == TSTRING: some(L.toString(1)) else: none(string)
  try:
    var tiles = readRoadTiles([L.toString(2), L.toString(3), L.toString(4)], fallback)
    if L.kind(5) == TTABLE:
      for tile in tiles.mitems:
        let key = tile.positionKey()
        if L.boolField(5, key.cstring): tile.double = some(true)
    L.pushRecord(tiles)
    1
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
    2

proc roadPosition(L: PState, index: cint): RouteCell =
  ## Decode the exact retained road or observed floor position.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc luaWideRoadChoice(L: PState): cint {.cdecl.} =
  ## Compare one orientation between observations or cooperative yields.
  let bounds = L.readBounds(1)
  var
    survey = WideRoadSurvey(low: bounds.low, high: bounds.high)
    original: seq[RouteCell]
    row = 1
  while L.geti(2, row) == TTABLE:
    let
      index = L.absIndex(-1)
      (x, y, z) = L.roadPosition(index)
    survey.surfaces[(x, z)] = RoadTile(x: x, y: y, z: z, `block`: L.textField(index, "block"),
      actual: L.textField(index, "actual"), double: L.boolField(index, "double"),
      sharedBottom: L.boolField(index, "sharedBottom"), preferred: L.boolField(index, "preferred"))
    L.pop()
    inc row
  L.pop()
  row = 1
  while L.geti(5, row) == TTABLE:
    original.add L.roadPosition(L.absIndex(-1))
    L.pop()
    inc row
  L.pop()
  let choice = wideRoadChoice(survey, L.roadPosition(3), L.roadPosition(4), original,
    L.toInt(6).int, L.toInt(7).int, L.toBool(8))
  L.pushRecord(choice.plan)
  L.pushstring(choice.blocked)
  2

proc registerWideRoads*(L: PState) =
  ## Bind the route planner while the adapter retains walking and world queries.
  L.register("nativeRoadTiles", luaRoadTiles)
  L.register("nativeWideRoadChoice", luaWideRoadChoice)
