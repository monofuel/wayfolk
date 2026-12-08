## Expose established building and farm entrances to the road planner.

import
  std/options,
  ../[lua53, lua_fields],
  ../observations/queries,
  ./[lua_road_records, road_traversal]

proc findRoad(L: PState, roads: cint, destination: string): bool =
  ## Leave the matched road and its key on the stack so callers can retain the exact table.
  if L.kind(roads) != TTABLE: return false
  L.pushnil()
  while L.next(roads) != 0:
    if L.kind(-1) == TTABLE and L.optionalTextField(-1, "destination") == some(destination): return true
    L.pop()

proc luaRoadForDestination(L: PState): cint {.cdecl.} =
  ## Return the original saved road table for this destination.
  let destination = L.toString(2)
  discard L.getfield(1, "roads")
  if not L.findRoad(L.gettop(), destination): L.pushnil()
  1

proc luaRoadPlanAdmission(L: PState): cint {.cdecl.} =
  ## Select the original saved road table or the exact entrances for a physical survey.
  let
    destination = L.toString(3)
    source = L.roadPointField(2, "home")
    target = L.roadPointField(2, destination.cstring)
    repair = L.kind(4) == TTABLE
  discard L.getfield(1, "roads")
  let remembered = not repair and L.findRoad(L.gettop(), destination)
  let rememberedRoad = L.gettop()
  let action = roadPlanAdmission(source, target, remembered, repair)
  if action == roadPlanMissingEndpoints:
    L.pushnil()
    L.pushstring("road endpoints are not remembered")
    return 2
  L.createtable(0, 4)
  let plan = L.gettop()
  if action == roadPlanReuse:
    L.pushvalue(rememberedRoad)
    L.setfield(plan, "road")
    return 1
  if not repair or L.getfield(4, "source") != TTABLE:
    if repair: L.pop()
    discard L.getfield(2, "home")
  L.setfield(plan, "source")
  discard L.getfield(2, destination.cstring)
  L.setfield(plan, "target")
  if repair:
    discard L.getfield(4, "sourceRoad")
    L.setfield(plan, "sourceRoad")
  L.pushbool(action == roadPlanConnect)
  L.setfield(plan, "connect")
  1

proc farmEntrance(L: PState, index: cint, requested: bool): Option[BlockPosition] =
  ## Decode the established plot bounds and actual floor used for road planning.
  let
    x0 = L.intField(index, "x0")
    z0 = L.intField(index, "z0")
    x1 = if requested: L.intField(index, "x1") else: x0
    z1 = if requested: z0 else: L.intField(index, "z1")
    floor = L.intField(index, "floorY")
  if x0.isSome and z0.isSome and x1.isSome and z1.isSome and floor.isSome:
    some(farmRoadEntrance(x0.get(), x1.get(), z0.get(), z1.get(), floor.get(), requested))
  else:
    none(BlockPosition)

proc luaRoadEndpoints(L: PState): cint {.cdecl.} =
  ## Resolve building entrances, finished requested plots and the main farm's retained road target.
  let hasFarm = L.kind(2) == TTABLE
  let hasPlots = L.kind(3) == TTABLE
  L.createtable(0, 0)
  let entrances = L.gettop()
  if L.getfield(1, "buildings") == TTABLE:
    let buildings = L.gettop()
    L.pushnil()
    while L.next(buildings) != 0:
      if L.kind(-1) == TTABLE and L.kind(-2) == TSTRING and roadBuildingReady(L.textField(-1, "state")):
        let id = L.toString(-2)
        if L.getfield(-1, "entrance") == TTABLE: L.setfield(entrances, id.cstring)
        else: L.pop()
      L.pop()
  L.pop()
  if hasPlots:
    var index = 1
    while L.geti(3, index) == TTABLE:
      let plot = L.gettop()
      if L.boolField(plot, "requested") and L.textField(plot, "state") == "complete":
        let id = L.optionalTextField(plot, "id")
        if id.isSome:
          L.pushRecord(L.farmEntrance(plot, true))
          L.setfield(entrances, id.get().cstring)
      L.pop()
      inc index
    L.pop()
  if hasFarm:
    discard L.getfield(1, "roads")
    let retained = L.findRoad(L.gettop(), "farm") and L.intField(-1, "widthPlan") == some(2)
    if retained: discard L.getfield(-1, "target")
    if not retained or L.kind(-1) != TTABLE: L.pushRecord(L.farmEntrance(2, false))
    L.setfield(entrances, "farm")
  L.pushvalue(entrances)
  1

proc point(L: PState, index: cint): Option[BlockPosition] =
  ## Read the exact coordinates already bound by the road survey.
  if L.kind(index) != TTABLE: return
  let
    x = L.intField(index, "x")
    y = L.intField(index, "y")
    z = L.intField(index, "z")
  if x.isSome and y.isSome and z.isSome:
    some(BlockPosition(x: x.get(), y: y.get(), z: z.get()))
  else:
    none(BlockPosition)

proc luaChosenRoadSource(L: PState): cint {.cdecl.} =
  ## Bind the reached path result to the selected lane and the original destination.
  if L.kind(4) != TTABLE or not L.boolField(4, "reached"):
    L.pushnil()
    return 1
  let road = L.optionalTextField(1, "road")
  discard L.getfield(1, "node")
  let tile = L.point(-1)
  if road.isSome and tile.isSome and L.point(3).isSome:
    L.pushRecord(chosenRoadSource(road.get(), L.toString(2), tile.get()))
    L.pushvalue(3)
    L.setfield(-2, "target")
  else:
    L.pushnil()
  1

proc registerRoadEndpoints*(L: PState) =
  ## Bind road destinations to existing settlement records for all callers.
  L.register("nativeRoadForDestination", luaRoadForDestination)
  L.register("nativeRoadPlanAdmission", luaRoadPlanAdmission)
  L.register("nativeRoadEndpoints", luaRoadEndpoints)
  L.register("nativeChosenRoadSource", luaChosenRoadSource)
