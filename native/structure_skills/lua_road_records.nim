## Decode the saved road positions and lanes shared by the Lua adapters.

import
  std/[algorithm, options, sets, strutils],
  ../[lua53, lua_fields, lua_values, navigation],
  road_records

proc readRoadSteps*(L: PState, index: cint, tiles: var seq[SavedRoadTile]) =
  ## Attach the saved full-step markers to the exact lane cells.
  if L.kind(index) != TTABLE: return
  for tile in tiles.mitems:
    if L.boolField(index, tile.positionKey().cstring): tile.double = some(true)

proc roadPosition*(L: PState, index: cint): RouteCell =
  ## Decode the exact retained road or observed floor position.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc observedRoadTiles*(L: PState, list: cint): seq[SavedRoadTile] =
  ## Decode an ordered list of observed tiles without interpreting their material.
  var row = 1
  while L.geti(list, row) == TTABLE:
    let
      index = L.gettop()
      (x, y, z) = L.roadPosition(index)
    result.add SavedRoadTile(x: x, y: y, z: z, `block`: L.textField(index, "block"))
    L.pop()
    inc row
  L.pop()

proc recordedRoad*(L: PState, value: cint, includeRetained = true, includeSteps = true): seq[SavedRoadTile] =
  ## Decode the lanes and optional retained surfaces of a saved road.
  let
    index = L.absIndex(value)
    material = L.optionalTextField(index, "block")
  let retained = if includeRetained: L.textField(index, "retained") else: ""
  result = readRoadTiles([L.textField(index, "route"), L.textField(index, "shoulder"), retained], material)
  if includeSteps:
    discard L.getfield(index, "steps")
    L.readRoadSteps(L.absIndex(-1), result)
    L.pop()

proc roadPointField*(L: PState, index: cint, name: cstring): Option[RouteCell] =
  ## Preserve an unavailable road link or source instead of guessing coordinates.
  if L.getfield(index, name) == TTABLE:
    let (x, y, z) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"))
    if x.isSome and y.isSome and z.isSome: result = some((x.get(), y.get(), z.get()))
  L.pop()

proc roadKeySet*(L: PState, row: cint): HashSet[string] =
  ## Keep exact cell keys from a retained working or shared road.
  if L.kind(row) != TTABLE: return
  L.pushnil()
  while L.next(row) != 0:
    if L.toBool(-1): result.incl L.toString(-2)
    L.pop()

proc roadWalkLayout*(L: PState; road: cint): string =
  ## Include the exact lane offset and full-step positions in the saved geometry.
  var x, z: int
  if L.getfield(road, "offset") == TTABLE:
    x = L.intField(-1, "x").get(0)
    z = L.intField(-1, "z").get(0)
  L.pop()
  discard L.getfield(road, "steps")
  var steps: seq[string]
  for key in L.roadKeySet(L.gettop()): steps.add key
  L.pop()
  steps.sort()
  $x & "," & $z & ":" & steps.join(";")

proc completeRoadBuild*(L: PState, road: cint) =
  ## Finish the road's durable row and release only its temporary build supply records.
  L.pushstring("complete")
  L.setfield(road, "state")
  L.pushinteger(2)
  L.setfield(road, "width")
  for field in ["raised", "slabSupply", "slabPlanks", "slabLogs", "restorationSupply"]:
    L.pushnil()
    L.setfield(road, field.cstring)
