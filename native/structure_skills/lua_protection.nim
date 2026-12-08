## Read settlement facts and expose the same protection rules to both surveys.

import
  std/[algorithm, options],
  jsony,
  ../[lua53, lua_fields, lua_values],
  ./[building, protection, road_records]

type
  FootprintInput = tuple[x0, x1, z0, z1: Option[float]]
  BuildingInput = tuple[id: string, footprint: FootprintInput]
  RoadInput = tuple[id: string, route, shoulder, retained, material: Option[string]]
  CaneInput = tuple[x, z: Option[float]]
  ProtectionInputs = object
    buildings: seq[BuildingInput]
    roads: seq[RoadInput]
    cane: seq[CaneInput]
    farms: seq[FootprintInput]

proc horizontalBounds*(L: PState, index: cint): HorizontalBounds =
  ## Preserve fractional requests; the road lookup decides whether it covers them.
  HorizontalBounds(x0: L.numberField(index, "x0"), x1: L.numberField(index, "x1"),
    z0: L.numberField(index, "z0"), z1: L.numberField(index, "z1"))

iterator buildingFootprints(L: PState, index: cint, exceptId: Option[string]): HorizontalBounds =
  ## Read each planned footprint, skipping only the named building being worked on.
  L.pushnil()
  while L.next(index) != 0:
    if exceptId.isNone or L.kind(-2) != TSTRING or L.toString(-2) != exceptId.get():
      if L.getfield(-1, "footprint") != TTABLE:
        raise newException(LuaError, "building has no footprint")
      let area = L.horizontalBounds(L.absIndex(-1))
      L.pop()
      yield area
    L.pop()

proc readRoad(L: PState, index: cint): seq[SavedRoadTile] =
  ## Share the retained geometry format with normal construction and repair.
  readRoadTiles([L.textField(index, "route"), L.textField(index, "shoulder"),
    L.textField(index, "retained")], L.optionalTextField(index, "block"))

proc sawFields(L: PState, index: cint, plan: HorizontalBounds, margin: int): bool =
  ## Compare directly with the observed field footprints.
  if L.kind(index) != TTABLE: return false
  var row = 1
  while L.geti(index, row) == TTABLE:
    let hit = plan.overlaps(L.horizontalBounds(L.absIndex(-1)), margin.float)
    L.pop()
    if hit: return true
    inc row
  L.pop()

proc sawCane(L: PState, index: cint, plan: HorizontalBounds, margin: int): bool =
  ## Cane records columns rather than rectangular fields.
  if L.kind(index) != TTABLE: return false
  var row = 1
  while L.geti(index, row) == TTABLE:
    let cell = L.absIndex(-1)
    let hit = plan.containsColumn(L.numberField(cell, "x"), L.numberField(cell, "z"), margin)
    L.pop()
    if hit: return true
    inc row
  L.pop()

proc sawRoads(L: PState, index: cint, plan: HorizontalBounds, margin: int): bool =
  ## Compare saved tiles where a bounded survey lookup cannot answer.
  L.pushnil()
  while L.next(index) != 0:
    for tile in L.readRoad(L.absIndex(-1)):
      if plan.containsColumn(tile.x.float, tile.z.float, margin):
        L.pop(2)
        return true
    L.pop()

proc sawCachedRoads(L: PState, index: cint, plan: HorizontalBounds, margin: int): bool =
  ## Check only columns in the actual footprint against the sparse per-survey index.
  for x in plan.x0.int - margin .. plan.x1.int + margin:
    if L.geti(index, x) == TTABLE:
      let column = L.absIndex(-1)
      for z in plan.z0.int - margin .. plan.z1.int + margin:
        let found = L.geti(column, z) == TBOOLEAN and L.toBool(-1)
        L.pop()
        if found:
          L.pop()
          return true
    L.pop()

proc readExcept(L: PState, index: cint): Option[string] =
  ## Distinguish repairs of a named building from surveys for new work.
  if L.toBool(index): some(L.toString(index)) else: none(string)

proc luaProtectedSite(L: PState): cint {.cdecl.} =
  ## Decide whether new work or repair intersects the current saved features.
  let
    plan = L.horizontalBounds(1)
    exceptId = L.readExcept(4)
    purpose = if exceptId.isSome: workAtExistingSite elif L.toBool(7): requestedFarm else: newWork
  for area in L.buildingFootprints(2, exceptId):
    if plan.overlaps(area, purpose.margin(buildingGround).float):
      L.pushbool(true)
      return 1
  L.pushbool(L.sawRoads(3, plan, purpose.margin(roadGround)) or
    L.sawCane(5, plan, purpose.margin(caneGround)) or
    L.sawFields(6, plan, purpose.margin(farmGround)))
  1

proc luaProtectionFootprints(L: PState): cint {.cdecl.} =
  ## Keep just the building geometry required for repeated queries during a survey.
  var footprints: seq[HorizontalBounds]
  for area in L.buildingFootprints(1, L.readExcept(2)): footprints.add area
  L.pushRecord(footprints)
  1

proc luaIndexProtectedRoad(L: PState): cint {.cdecl.} =
  ## Fill the sparse lookup for one observed road; Lua owns cooperative scheduling.
  let
    bounded = L.kind(2) == TTABLE
    bounds = if bounded: L.horizontalBounds(2) else: HorizontalBounds()
    purpose = if L.readExcept(3).isSome: workAtExistingSite else: newWork
    tiles = L.readRoad(4)
  for tile in tiles:
    if bounded and not bounds.containsColumn(tile.x.float, tile.z.float, purpose.margin(roadGround)): continue
    if L.geti(1, tile.x) != TTABLE:
      L.pop()
      L.createtable(0, 0)
      L.pushvalue(-1)
      L.seti(1, tile.x)
    L.pushbool(true)
    L.seti(-2, tile.z)
    L.pop()
  L.pushinteger(tiles.len)
  1

proc protectionAt*(L: PState, lookup: cint, plan: HorizontalBounds): Option[bool] =
  ## Return unknown outside the cached whole-column survey.
  if not plan.wholeColumns(): return
  let covered = L.getfield(lookup, "bounds") != TTABLE or L.horizontalBounds(L.absIndex(-1)).covers(plan)
  L.pop()
  if not covered: return
  discard L.getfield(lookup, "except")
  let purpose = if L.readExcept(L.absIndex(-1)).isSome: workAtExistingSite else: newWork
  L.pop()
  discard L.getfield(lookup, "buildings")
  discard L.getfield(lookup, "roads")
  discard L.getfield(lookup, "cane")
  discard L.getfield(lookup, "farms")
  let fields = L.absIndex(-1)
  result = some(L.sawFields(fields - 3, plan, purpose.margin(buildingGround)) or
    L.sawCachedRoads(fields - 2, plan, purpose.margin(roadGround)) or
    L.sawCane(fields - 1, plan, purpose.margin(caneGround)) or
    L.sawFields(fields, plan, purpose.margin(farmGround)))
  L.pop(4)

proc luaProtectedBySurvey(L: PState): cint {.cdecl.} =
  ## Ask for current saved features when the cached geometry does not cover the query.
  L.pushRecord(L.protectionAt(1, L.horizontalBounds(2)))
  1

proc queryProtectedColumn*(L: PState, lookup, observer: cint, x, z: int): bool =
  ## Ask the current protection adapter about a single exact column.
  let plan = HorizontalBounds(x0: x.float, x1: x.float, z0: z.float, z1: z.float)
  L.pushvalue(observer)
  L.pushvalue(lookup)
  L.pushRecord(plan)
  let issue = L.call(2, 1)
  if issue != "": raise newException(LuaError, issue)
  result = L.toBool(-1)
  L.pop()

proc protectedSurveyColumn*(L: PState, lookup, outsideLookup: cint, x, z: int): bool =
  ## Use cached protection inside the scan and current recorded geometry outside it.
  let plan = HorizontalBounds(x0: x.float, x1: x.float, z0: z.float, z1: z.float)
  let known = L.protectionAt(lookup, plan)
  if known.isSome: known.get()
  else: L.queryProtectedColumn(lookup, outsideLookup, x, z)

proc luaUnprotectedSurveyColumns(L: PState): cint {.cdecl.} =
  ## Keep ranked excavation or pickup rows in order, retaining their original observations.
  let firstOnly = L.toBool(4)
  L.createtable(0, 0)
  let kept = L.absIndex(-1)
  var count = 0
  for row in 1..L.rawLen(1).int:
    discard L.geti(1, row)
    let candidate = L.absIndex(-1)
    let x = L.intField(candidate, "x").get()
    let z = L.intField(candidate, "z").get()
    let protected = L.protectedSurveyColumn(2, 3, x, z)
    if protected:
      L.pop()
      continue
    inc count
    L.seti(kept, count)
    if firstOnly: break
  1

proc recordedCoordinate(L: PState, index: cint, key: cstring): Option[float] =
  ## Keep an omitted coordinate distinct from a known value of zero.
  if L.getfield(index, key) == TNUMBER:
    let value = L.toNumber(-1)
    result = some(if value == 0: 0.0 else: value)
  L.pop()

proc footprintInput(L: PState, index: cint): FootprintInput =
  ## Capture only horizontal geometry that can affect a protection query.
  (L.recordedCoordinate(index, "x0"), L.recordedCoordinate(index, "x1"),
    L.recordedCoordinate(index, "z0"), L.recordedCoordinate(index, "z1"))

proc buildingInputs(L: PState, index: cint): seq[BuildingInput] =
  ## Order building inputs by saved identity independently of map iteration.
  L.pushnil()
  while L.next(index) != 0:
    let id = L.toString(-2)
    if L.getfield(-1, "footprint") != TTABLE:
      raise newException(LuaError, "building has no footprint")
    result.add (id, L.footprintInput(L.absIndex(-1)))
    L.pop(2)
  result.sort(proc(a, b: BuildingInput): int = cmp(a.id, b.id))

proc roadInputs(L: PState, index: cint): seq[RoadInput] =
  ## Keep all original lane encodings and legacy material without decoding the tiles.
  L.pushnil()
  while L.next(index) != 0:
    let
      id = L.toString(-2)
      road = L.absIndex(-1)
    result.add (id, L.optionalTextField(road, "route"), L.optionalTextField(road, "shoulder"),
      L.optionalTextField(road, "retained"), L.optionalTextField(road, "block"))
    L.pop()
  result.sort(proc(a, b: RoadInput): int = cmp(a.id, b.id))

proc luaProtectionInputs(L: PState): cint {.cdecl.} =
  ## Capture an exact transient geometry value across protection refreshes and checkpoints.
  var inputs: ProtectionInputs
  discard L.getfield(1, "buildings")
  inputs.buildings = L.buildingInputs(L.absIndex(-1))
  L.pop()
  discard L.getfield(1, "roads")
  inputs.roads = L.roadInputs(L.absIndex(-1))
  L.pop()
  if L.kind(2) == TTABLE:
    for row in 1..L.rawLen(2).int:
      discard L.geti(2, row)
      let cell = L.absIndex(-1)
      inputs.cane.add (L.recordedCoordinate(cell, "x"), L.recordedCoordinate(cell, "z"))
      L.pop()
  for row in 1..L.rawLen(3).int:
    discard L.geti(3, row)
    inputs.farms.add L.footprintInput(L.absIndex(-1))
    L.pop()
  L.pushstring(inputs.toJson())
  1

proc roadWideningProtected*(L: PState, plan: HorizontalBounds, buildings, cane, farms, farm: cint): bool =
  ## Preserve exact buildings and crops; widening can reuse other observed road tiles.
  for area in L.buildingFootprints(buildings, none(string)):
    if plan.overlaps(area, widenRoad.margin(buildingGround).float):
      L.pop(2)
      return true
  L.sawCane(cane, plan, widenRoad.margin(caneGround)) or
    L.sawFields(farms, plan, widenRoad.margin(farmGround)) or
    (L.kind(farm) == TTABLE and plan.overlaps(L.horizontalBounds(farm), widenRoad.margin(farmGround).float))

proc luaRoadWideningProtected(L: PState): cint {.cdecl.} =
  ## Check a proposed width against the current saved buildings and occupied plots.
  L.pushbool(L.roadWideningProtected(L.horizontalBounds(1), 2, 3, 4, 5))
  1

proc registerProtection*(L: PState) =
  ## Bind pure geometry independently of digging, placing, and walking.
  L.register("nativeProtectedSite", luaProtectedSite)
  L.register("nativeProtectionFootprints", luaProtectionFootprints)
  L.register("nativeIndexProtectedRoad", luaIndexProtectedRoad)
  L.register("nativeProtectedBySurvey", luaProtectedBySurvey)
  L.register("nativeUnprotectedSurveyColumns", luaUnprotectedSurveyColumns)
  L.register("nativeProtectionInputs", luaProtectionInputs)
  L.register("nativeRoadWideningProtected", luaRoadWideningProtected)
