## Assemble bounded rows of the surveyed route preview and select its material.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ../terrain_skills/survey_windows,
  ./[building, lua_protection, lua_road_records, road_materials, road_traversal, wide_roads]

const RoadMaskCellsPerSlice = 128

proc requestedRoadSurface(L: PState, repair: cint): Option[string] =
  ## Keep a retained road's material decision, including an explicitly empty legacy surface.
  if L.kind(repair) == TTABLE: L.optionalTextField(repair, "surface")
  else: none(string)

proc luaRoadSurveyStockItems(L: PState): cint {.cdecl.} =
  ## List the ordinary stacks needed for this decision before any yielding storage observation.
  L.pushRecord(roadSurveyStockItems(L.toString(1), L.requestedRoadSurface(2), L.toInt(3).int, L.toBool(4)))
  1

proc surveyStock(L: PState, carried, supplies, reserves: cint, item: string): RoadStock =
  ## Read one material's verified carried count, ordinary loaded supply and held amount.
  let key = item.cstring
  if L.kind(carried) == TTABLE:
    let unverified = L.getfield(carried, "unverified") == TTABLE and L.boolField(-1, key)
    L.pop()
    if not unverified:
      if L.getfield(carried, "counts") == TTABLE: result.carried = L.intField(-1, key).get(0)
      L.pop()
  if L.kind(supplies) == TTABLE:
    if L.getfield(supplies, key) == TTABLE: result.stored = L.intField(-1, "count").get(0)
    L.pop()
  result.reserved = L.intField(reserves, key).get(0)

proc luaRoadSurveyMaterial(L: PState): cint {.cdecl.} =
  ## Select the preview surface from the observed material budget or the retained repair.
  let
    wood = L.toString(1)
    previous = L.requestedRoadSurface(2)
    soil = L.toInt(3).int
    hasShovel = L.toBool(4)
    source = L.roadPosition(5)
    target = L.roadPosition(6)
    priorBlock = if L.kind(2) == TTABLE: L.textField(2, "block") else: ""
    items = roadSurveyStockItems(wood, previous, soil, hasShovel)
  var stocks: array[3, RoadStock]
  for i, item in items:
    stocks[i] = L.surveyStock(7, 8, 9, item)
  L.pushRecord(roadSurveyMaterial(wood, previous.get(""), priorBlock, soil, hasShovel,
    source, target, stocks[0], stocks[1], stocks[2]))
  1

proc surveyWindow(L: PState, index: cint): RoadSurveyWindow =
  ## Read the same source and destination bounds used for the live terrain query.
  RoadSurveyWindow(x0: L.intField(index, "x0").get(), y0: L.intField(index, "y0").get(),
    z0: L.intField(index, "z0").get(), x1: L.intField(index, "x1").get(),
    y1: L.intField(index, "y1").get(), z1: L.intField(index, "z1").get())

proc protectedColumn(L: PState, x, z: int; buildings, cane, farms, farm: cint): bool =
  ## Use the current crop and building observations for each bounded batch.
  let area = HorizontalBounds(x0: x.float, x1: x.float, z0: z.float, z1: z.float)
  L.roadWideningProtected(area, buildings, cane, farms, farm)

proc luaRoadSurveySoilRow(L: PState): cint {.cdecl.} =
  ## Count one X row of soil without materializing a second site map.
  proc protectedAt(x, z: int): bool =
    ## Resolve protection from this row's observation.
    L.protectedColumn(x, z, 4, 5, 6, 7)
  proc blockAt(cell: TerrainCell): string =
    ## Absent entries remain absent in the original sparse view.
    L.textField(1, cell.surveyCellKey().cstring)
  L.pushinteger(roadSurveySoilRow(L.surveyWindow(2), L.toInt(3).int, protectedAt, blockAt))
  1

proc luaAppendRoadSurveyTerrainRow(L: PState): cint {.cdecl.} =
  ## Append one ordered batch for the existing route planner without changing the source.
  let
    window = L.surveyWindow(3)
    band = RoadTerrainBand(low: window.y0, high: window.y1,
      material: L.textField(7, "material"), boardwalk: L.boolField(7, "boardwalk"))
  discard L.getfield(8, "existing")
  let existing = L.gettop()
  discard L.getfield(8, "own")
  let own = L.gettop()
  proc blockAt(cell: TerrainCell): string =
    ## Read the unchanged observation rather than a previous projected row.
    L.textField(2, cell.surveyCellKey().cstring)
  proc existingAt(cell: TerrainCell): string =
    ## Carry forward the observed and refreshed surface matches.
    L.textField(existing, cell.surveyCellKey().cstring)
  proc ownAt(cell: TerrainCell): bool =
    ## Keep repair-owned tiles outside of the shared preference.
    L.boolField(own, cell.surveyCellKey().cstring)
  proc protectedAt(x, z: int): bool =
    ## Protect existing buildings, cane and farm columns.
    L.protectedColumn(x, z, 9, 10, 11, 12)
  let rows = roadSurveyTerrainRow(window, L.toInt(4).int, band, L.roadPosition(5), L.roadPosition(6),
    protectedAt, blockAt, existingAt, ownAt)
  var index = L.rawLen(1).int
  for row in rows:
    inc index
    L.pushRecord(row)
    L.seti(1, index)
  0

proc luaWideningObservations(L: PState): cint {.cdecl.} =
  ## Project actual surveyed slabs and eligible owned obstructions without modifying live blocks.
  let road = L.kind(4) == TTABLE
  let current = if road: L.textField(4, "id") else: L.toString(4)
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
  let raised = if L.kind(5) == TTABLE and (not road or L.boolField(4, "raised")):
    L.observedRoadTiles(5)
  else:
    @[]
  proc blockAt(cell: TerrainCell): string =
    ## Read a witnessed snapshot entry without treating missing data as material.
    L.textField(1, cell.surveyCellKey().cstring)
  L.pushRecord(wideningObservations(lanes, current, posts, raised, blockAt))
  1

proc luaWideRoadSurveyMidpoint(L: PState): cint {.cdecl.} =
  ## Return the recorded midpoint when the actor needs to reposition for the detailed reads.
  if not wideRoadNeedsMidpoint(L.horizontalBounds(1), L.numberField(2, "x"), L.numberField(2, "z")):
    return 0
  discard L.getfield(1, "middle")
  1

proc luaApplyWideRoadSurveyMask(L: PState): cint {.cdecl.} =
  ## Omit matching owned obstructions in bounded batches from this survey snapshot.
  discard L.getfield(2, "clear")
  let
    mask = L.gettop()
    first = L.toInt(3).int
    count = L.rawLen(mask).int
  if first notin 1..count: return 0
  let last = min(count, first + RoadMaskCellsPerSlice - 1)
  for row in first..last:
    discard L.geti(mask, row)
    let
      cell = L.gettop()
      key = L.roadPosition(cell).surveyCellKey()
      expected = L.textField(cell, "expected")
    if expected != "" and L.textField(1, key.cstring) == expected:
      L.pushnil()
      L.setfield(1, key.cstring)
    L.pop()
  if last == count: return 0
  L.pushinteger(last + 1)
  1

proc luaWideRoadSlabReads(L: PState): cint {.cdecl.} =
  ## List only the snapshot cells that need an actual detailed slab read.
  let source = L.roadPointField(3, "source")
  if source.isNone: return 0
  proc blockAt(cell: TerrainCell): string =
    ## Look up the selected row without inventing any unobserved cells.
    L.textField(2, cell.surveyCellKey().cstring)
  let
    x = L.toInt(4).int
    floor = source.get().y - 1
    firstZ = L.intField(1, "z0").get()
    lastZ = L.intField(1, "z1").get()
  var reads = wideRoadSlabReads(x, floor, firstZ, lastZ, L.textField(3, "block"), blockAt)
  if L.kind(5) == TTABLE and L.getfield(5, "sharedDouble") == TTABLE:
    let shared = L.gettop()
    proc sharedAt(cell: TerrainCell): bool =
      ## Require a match from the same recorded road observation.
      L.boolField(shared, cell.surveyCellKey().cstring)
    reads.add wideRoadFullStepReads(x, L.intField(1, "lowFloor").get(), floor - 1,
      firstZ, lastZ, blockAt, sharedAt)
  L.pushRecord(reads)
  1

proc luaRecordWideRoadSlab(L: PState): cint {.cdecl.} =
  ## Record only the exact detailed result for this physical inspection.
  let seen = L.kind(3) == TTABLE
  let key = L.roadPosition(2).surveyCellKey()
  if L.boolField(2, "sharedFull"):
    if L.kind(5) != TTABLE or L.getfield(5, "confirmedFull") != TTABLE: return 0
    let confirmed = seen and observedWideRoadFullStep(L.textField(1, key.cstring), L.textField(3, "block"),
      L.textField(3, "slabType"), L.provenFalse(3, "waterlogged"))
    L.pushbool(confirmed)
    L.setfield(-2, key.cstring)
    return 0
  let observed = if seen: observedWideRoadSlab(L.toString(4), L.textField(3, "block"),
    L.textField(3, "slabType"), L.provenFalse(3, "waterlogged")) else: none(string)
  L.pushRecord(observed)
  L.setfield(1, key.cstring)
  0

proc luaNextWideRoadSlabRead(L: PState): cint {.cdecl.} =
  ## Check protection at the time of the next observation and keep the row's original query order.
  let count = L.rawLen(1).int
  for row in max(1, L.toInt(2).int)..count:
    if L.geti(1, row) == TTABLE:
      let (x, _, z) = L.roadPosition(L.gettop())
      if not L.protectedColumn(x, z, 3, 4, 5, 6):
        if row == count: L.pushnil()
        else: L.pushinteger(row + 1)
        return 2
    L.pop()
  0

proc registerRoadSurvey*(L: PState) =
  ## Expose deterministic per-row work and material choice to the yielding observer.
  L.register("nativeRoadSurveyStockItems", luaRoadSurveyStockItems)
  L.register("nativeRoadSurveyMaterial", luaRoadSurveyMaterial)
  L.register("nativeRoadSurveySoilRow", luaRoadSurveySoilRow)
  L.register("nativeAppendRoadSurveyTerrainRow", luaAppendRoadSurveyTerrainRow)
  L.register("nativeWideningObservations", luaWideningObservations)
  L.register("nativeWideRoadSurveyMidpoint", luaWideRoadSurveyMidpoint)
  L.register("nativeApplyWideRoadSurveyMask", luaApplyWideRoadSurveyMask)
  L.register("nativeWideRoadSlabReads", luaWideRoadSlabReads)
  L.register("nativeNextWideRoadSlabRead", luaNextWideRoadSlabRead)
  L.register("nativeRecordWideRoadSlab", luaRecordWideRoadSlab)
