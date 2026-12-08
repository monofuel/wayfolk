## Bind the retained building and the ordered site surveys without yielding inside Nim.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ../navigation/recorded_route_lua,
  ../observations/queries,
  ./[building, level_sites, lua_plan]

proc readBuildingSearch(L: PState, home, target: cint): Option[BuildingSiteSearch] =
  if L.kind(home) != TTABLE: return
  let anchor = L.readAnchor(target)
  if L.gettop() >= target and L.kind(target) != TNIL and anchor.isNone: return
  var base: BuildingPlan
  if anchor.isNone:
    Footprint(base) = L.footprint(home)
    base.floorY = L.intField(home, "floorY").get()
  let wood = L.optionalTextField(home, "wood").get("oak")
  some(buildingSiteSearch(base, anchor, anchor.isNone or not L.provenFalse(target, "strict"), wood))

proc siteSearch(L: PState, index: cint): BuildingSiteSearch =
  discard L.getfield(index, "center")
  let center = BlockPosition(x: L.intField(-1, "x").get(), y: L.intField(-1, "y").get(),
    z: L.intField(-1, "z").get())
  L.pop()
  BuildingSiteSearch(center: center, wood: L.textField(index, "wood"),
    requested: L.boolField(index, "requested"), surveyTerrain: L.boolField(index, "surveyTerrain"))

proc siteLot(L: PState, index: cint): BuildingLot =
  BuildingLot(x: L.intField(index, "x").get(), z: L.intField(index, "z").get(),
    dx: L.intField(index, "dx"), dz: L.intField(index, "dz"), y: L.intField(index, "y"))

proc siteActor(L: PState, index: cint): Option[Feet] =
  let position = L.observedRoutePoint(index)
  if position.isSome:
    let (x, y, z) = position.get()
    result = some(Feet(x: x, y: y, z: z))

proc requestedMaterial(L: PState, index: cint): Option[string] =
  if L.kind(index) == TSTRING: some(L.toString(index)) else: none(string)

proc pushRetainedBuilding(L: PState, buildings: cint, id: string): bool =
  ## Return the original row intact, including fields and work owned by other skills.
  if L.getfield(buildings, id.cstring) == TTABLE: return true
  L.pop()
  false

proc pushBuildingEntry(L: PState, id, purpose, state: string; planIndex: cint) =
  L.pushRecord(buildingEntry(id, purpose, state, L.plan(planIndex)))
  L.pushvalue(planIndex)
  L.setfield(-2, "plan")

proc luaBuildingEntry(L: PState): cint {.cdecl.} =
  L.pushBuildingEntry(L.toString(1), L.toString(2), L.toString(4), 3)
  1

proc luaBuildingSiteSearch(L: PState): cint {.cdecl.} =
  ## The previous Lua bundle can still use the same planner during native activation.
  L.pushRecord(L.readBuildingSearch(1, 2))
  1

proc luaBuildingLotPlans(L: PState): cint {.cdecl.} =
  L.pushRecord(buildingLotPlans(L.siteSearch(1), L.siteLot(2), L.requestedMaterial(3), L.siteActor(4)))
  1

proc luaBeginBuildingSite(L: PState): cint {.cdecl.} =
  ## Existing entries resume without another terrain query or a replacement plan.
  if L.pushRetainedBuilding(1, L.toString(2)): return 1
  L.pushnil()
  let search = L.readBuildingSearch(3, 4)
  L.pushRecord(search)
  if search.isSome: return 2
  L.pushstring(if L.kind(3) != TTABLE: "need a remembered home before choosing a building site"
    else: "the requested building site is unavailable")
  3

proc luaNextBuildingSite(L: PState): cint {.cdecl.} =
  ## Issue one exact plan and carry the lot/height cursor across the physical survey.
  let search = L.siteSearch(1)
  var lots: seq[BuildingLot]
  while L.geti(2, lots.len + 1) == TTABLE:
    lots.add L.siteLot(-1)
    L.pop()
  L.pop()
  var cursor = BuildingSiteCursor(lot: L.intField(1, "lotIndex").get(0),
    height: L.intField(1, "heightIndex").get(0))
  let attempt = nextBuildingSiteAttempt(search, lots, cursor, L.toString(3),
    L.requestedMaterial(4), L.siteActor(5))
  L.pushRecord(attempt)
  if attempt.isNone:
    let problem = if L.kind(6) == TSTRING: some(L.toString(6)) else: none(string)
    L.pushstring(search.buildingSiteFailure(problem))
    return 2
  L.pushinteger(cursor.lot)
  L.setfield(1, "lotIndex")
  L.pushinteger(cursor.height)
  L.setfield(1, "heightIndex")
  1

proc luaReserveBuildingSite(L: PState): cint {.cdecl.} =
  ## Commit only after the observed clear survey and keep any row saved during the yield.
  let id = L.toString(2)
  if L.pushRetainedBuilding(1, id): return 1
  if not L.toBool(5):
    L.pushnil()
    L.pushvalue(6)
    return 2
  L.pushBuildingEntry(id, L.toString(3), "planned", 4)
  L.pushvalue(-1)
  L.setfield(1, id.cstring)
  L.pushRecord(BuildingShellCheckpoint(phase: "planning building", building: id))
  2

proc registerBuildingSites*(L: PState) =
  L.register("nativeBuildingEntry", luaBuildingEntry)
  L.register("nativeBuildingSiteSearch", luaBuildingSiteSearch)
  L.register("nativeBuildingLotPlans", luaBuildingLotPlans)
  L.register("nativeBeginBuildingSite", luaBeginBuildingSite)
  L.register("nativeNextBuildingSite", luaNextBuildingSite)
  L.register("nativeReserveBuildingSite", luaReserveBuildingSite)
