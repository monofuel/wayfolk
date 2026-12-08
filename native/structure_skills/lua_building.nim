## Present typed house plans and observed shell geometry to the placement adapter.

import
  std/[options, sets, strformat, tables],
  ../[lua53, lua_fields, structure_skills, terrain_skills, tree_skills],
  ../terrain_skills/lua_box,
  ../navigation/[passage_search, recorded_route_lua, resource_search],
  ../observations/queries,
  ../storage_skills/physical_chests,
  ../tree_skills/ground,
  ./[blueprint, building, clearance, furniture, level_sites, lua_plan, lua_portals, lua_protection, lua_road_lighting, lua_road_records, lua_wide_roads,
    placement, request_sites, road_materials, road_records, survey, workstation_site]

proc readStructureSpec*(L: PState, index: cint): StructureSpec =
  ## Decode the same requested shape and dimensions for preview and construction.
  StructureSpec(shape: L.textField(index, "shape"), width: L.intField(index, "width").get(0),
    height: L.intField(index, "height").get(0), depth: L.intField(index, "depth").get(0))

proc anchorCoordinate(L: PState, index: cint, name: cstring): Option[float] =
  if L.getfield(index, name) == TNUMBER: result = some(L.coordinateNumber(-1))
  L.pop()

proc readAnchor(L: PState, index: cint): Option[TerrainCell] =
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.anchorCoordinate(index, "x"), L.anchorCoordinate(index, "y"), L.anchorCoordinate(index, "z"))
  if x.isSome and y.isSome and z.isSome:
    result = some(buildingAnchor(Feet(x: x.get(), y: y.get(), z: z.get())))

proc luaBuildingAnchor(L: PState): cint {.cdecl.} =
  ## Give the actor the exact floor and center to survey.
  let anchor = L.readAnchor(1)
  if anchor.isSome:
    let p = anchor.get()
    L.pushRecord(BlockPosition(x: p.x, y: p.y, z: p.z))
  else: L.pushnil()
  1

proc buildingRequest(L: PState, index: cint): BuildingRequest =
  let strict = not L.provenFalse(index, "siteStrict")
  discard L.getfield(index, "target")
  let anchor = L.readAnchor(-1)
  L.pop()
  BuildingRequest(kind: L.textField(index, "kind"), status: L.textField(index, "status"),
    material: L.textField(index, "material"), strict: strict, anchor: anchor)

proc luaRepeatsBuilding(L: PState): cint {.cdecl.} =
  ## Compare the retained job with a request already scoped to the same player.
  L.pushbool(repeatsBuilding(L.buildingRequest(1), L.buildingRequest(2)))
  1

proc buildingApproach(L: PState, index: cint): Option[BuildingApproach] =
  let point = L.observedRoutePoint(index)
  if point.isSome:
    result = some(BuildingApproach(x: point.get().x, z: point.get().z))

proc luaPlanBuildingWork(L: PState): cint {.cdecl.} =
  ## Pass the retained site or precise new approach to the movement adapter.
  L.pushRecord(planBuildingWork(L.toString(1), L.toString(2), L.buildingApproach(3),
    L.buildingApproach(4), L.toBool(5)))
  1

proc luaAdmitBuildingWork(L: PState): cint {.cdecl.} =
  ## Update metadata only for the exact accepted entry when the material still matches.
  let material = if L.kind(2) == TSTRING: some(L.toString(2)) else: none(string)
  let kind = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  let plan = if L.getfield(1, "plan") == TTABLE:
      BuildingPlan(material: L.optionalTextField(-1, "material"), planks: L.textField(-1, "planks"))
    else: BuildingPlan()
  L.pop()
  let admission = admitBuildingWork(plan, material, kind, L.toBool(4))
  if admission.requestedKind.isSome:
    L.pushbool(true)
    L.setfield(1, "requestedStorage")
    L.pushRecord(admission.requestedKind)
    L.setfield(1, "requestedKind")
  L.pushRecord(admission)
  1

proc luaFinishBuildingWork(L: PState): cint {.cdecl.} =
  ## Reflect observed shell and furniture completion on the original saved entry.
  let problem = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  let outcome = finishBuildingWork(L.toString(2), L.textField(1, "state"), L.toBool(3), problem)
  if outcome.state.isSome:
    L.pushRecord(outcome.state)
    L.setfield(1, "state")
  L.pushRecord(outcome.blocker)
  L.setfield(1, "blocker")
  L.pushRecord(outcome)
  1

proc luaHousePlan(L: PState): cint {.cdecl.} =
  ## Create the same footprint and centered opening from actual block coordinates.
  let area = Footprint(x0: L.toInt(1).int, z0: L.toInt(2).int, x1: L.toInt(3).int, z1: L.toInt(4).int)
  let side = if L.gettop() < 7 or L.kind(7) == TNIL: "west" else: L.toString(7)
  L.pushRecord(housePlan(area, L.toInt(5).int, L.toString(6), side))
  1

proc luaInside(L: PState): cint {.cdecl.} =
  ## Classify a cell against its exact building footprint.
  L.pushbool(L.footprint(1).inside(L.toInt(2).int, L.toInt(3).int))
  1

proc luaDoorInward(L: PState): cint {.cdecl.} =
  ## Supply the approach vector to the actor's walker.
  let offset = L.plan(1).doorInward
  L.pushinteger(offset.x)
  L.pushinteger(offset.z)
  2

proc luaOverlaps(L: PState): cint {.cdecl.} =
  ## Compare two retained structures using the original requested margin.
  L.pushbool(overlaps(L.horizontalBounds(1), L.horizontalBounds(2), L.toNumber(3)))
  1

proc luaShellCells(L: PState): cint {.cdecl.} =
  ## Present the complete typed placement order.
  L.pushRecord(L.plan(1).shellCells)
  1

proc luaShellStands(L: PState): cint {.cdecl.} =
  ## Select candidate stances from the caller's actual site scan.
  L.pushRecord(shellStands(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc luaMissingShellBlocks(L: PState): cint {.cdecl.} =
  ## Count the real unfilled blocks of the chosen shell.
  L.pushinteger(missingShellBlocks(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc luaSiteClearance(L: PState): cint {.cdecl.} =
  ## Plan this pass using only the actual site survey and prior failed cells.
  var skipped: HashSet[string]
  L.pushnil()
  while L.next(3) != 0:
    if L.toBool(-1): skipped.incl L.toString(-2)
    L.pop()
  let actor = Feet(x: L.numberField(4, "x"), y: L.numberField(4, "y"), z: L.numberField(4, "z"))
  L.pushRecord(siteClearance(L.plan(1), L.readSparseCells(2), skipped, actor))
  1

proc luaSiteClearanceTree(L: PState): cint {.cdecl.} =
  ## Resolve the chosen log against the current trunk, canopy and surrounding ground.
  let seed = TreeCell(x: L.intField(1, "x").get(), y: L.intField(1, "y").get(), z: L.intField(1, "z").get())
  L.pushRecord(inspectRootedTree(seed, L.readBox(2, 3)).tree)
  1

proc luaCanopyStances(L: PState): cint {.cdecl.} =
  ## Decode the same observed house site and target for a better cover-removal angle.
  let
    cell: TerrainCell = (L.intField(3, "x").get(), L.intField(3, "y").get(), L.intField(3, "z").get())
    actor = Feet(x: L.numberField(5, "x"), y: L.numberField(5, "y"), z: L.numberField(5, "z"))
  L.pushRecord(canopyStances(L.readBox(1, 2), cell, L.toInt(4).int, actor, L.toNumber(6), L.toNumber(7)))
  1

proc luaNaturalFloor(L: PState): cint {.cdecl.} =
  ## Apply the same floor rule to planning and completion.
  L.pushbool(naturalFloor(L.toString(1)))
  1

proc luaShellComplete(L: PState): cint {.cdecl.} =
  ## Read back the original shell and both door halves after physical actions.
  L.pushbool(shellComplete(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc luaReplaceableSite(L: PState): cint {.cdecl.} =
  ## Keep site checks and the real placement ray on the same replacement rule.
  let name = if L.kind(1) == TSTRING: L.toString(1) else: ""
  L.pushbool(name.replaceableSite)
  1

proc surveyedCell(L: PState, index: cint): TerrainCell =
  ## Decode a single observed coordinate from the placement or sign record.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc luaBuildingEntry(L: PState): cint {.cdecl.} =
  ## Preserve the saved plan itself, including fields owned by other skills.
  L.pushRecord(buildingEntry(L.toString(1), L.toString(2), L.toString(4), L.plan(3)))
  L.pushvalue(3)
  L.setfield(-2, "plan")
  1

proc luaEnterBuilding(L: PState): cint {.cdecl.} =
  ## Decode the actual retained doorway and current position for the movement adapter.
  let actor = L.observedRoutePoint(2)
  if actor.isNone or L.getfield(1, "entrance") != TTABLE:
    L.pushnil()
    return 1
  let (x, y, z) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"))
  L.pop()
  if x.isNone or y.isNone or z.isNone or L.getfield(1, "plan") != TTABLE:
    L.pushnil()
    return 1
  let plan = L.plan(-1)
  L.pop()
  let (ax, ay, az) = actor.get()
  let entrance = BlockPosition(x: x.get(), y: y.get(), z: z.get())
  L.pushRecord(enterBuilding(plan, entrance, Feet(x: ax, y: ay, z: az)))
  1

proc siteSurveyShape(L: PState, index: cint): Option[LevelSiteShape] =
  ## Read the original footprint and optional distance from the player's anchor.
  if L.kind(index) != TTABLE: return
  var shape = LevelSiteShape(footprint: L.footprint(index), range: L.numberField(index, "range"))
  if L.getfield(index, "origin") == TTABLE:
    shape.origin = some(Feet(x: L.numberField(-1, "x"), z: L.numberField(-1, "z")))
  L.pop()
  some(shape)

proc luaLevelSiteRegions(L: PState): cint {.cdecl.} =
  ## Request bounded terrain pages through the existing actor observation adapter.
  L.pushRecord(levelSiteRegions(L.surveyedCell(1), L.siteSurveyShape(2)))
  1

proc luaBuildingSiteSearch(L: PState): cint {.cdecl.} =
  ## Decode the existing home area and the accepted fractional player anchor.
  let anchor = L.readAnchor(2)
  if L.gettop() >= 2 and L.kind(2) != TNIL and anchor.isNone:
    L.pushnil()
    return 1
  var home: BuildingPlan
  if anchor.isNone:
    Footprint(home) = L.footprint(1)
    home.floorY = L.intField(1, "floorY").get()
  let wood = L.optionalTextField(1, "wood").get("oak")
  let strict = anchor.isNone or not L.provenFalse(2, "strict")
  L.pushRecord(buildingSiteSearch(home, anchor, strict, wood))
  1

proc luaBuildingLotPlans(L: PState): cint {.cdecl.} =
  ## Present the exact proposed footprints in their existing survey order.
  discard L.getfield(1, "center")
  let (cx, cy, cz) = L.surveyedCell(-1)
  L.pop()
  let search = BuildingSiteSearch(center: BlockPosition(x: cx, y: cy, z: cz), wood: L.textField(1, "wood"),
    requested: L.boolField(1, "requested"))
  let lot = BuildingLot(x: L.intField(2, "x").get(), z: L.intField(2, "z").get(),
    dx: L.intField(2, "dx"), dz: L.intField(2, "dz"), y: L.intField(2, "y"))
  let material = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  let at = L.observedRoutePoint(4)
  let actor = if at.isSome: some(Feet(x: at.get().x, y: at.get().y, z: at.get().z)) else: none(Feet)
  L.pushRecord(buildingLotPlans(search, lot, material, actor))
  1

proc levelSiteBlocks(L: PState, pages: cint): seq[LevelSiteBlock] =
  ## Decode returned pages without filling unavailable columns.
  var page = 1
  while L.geti(pages, page) == TTABLE:
    let index = L.gettop()
    var row = 1
    while L.geti(index, row) == TTABLE:
      let (x, y, z) = L.surveyedCell(-1)
      result.add LevelSiteBlock(x: x, y: y, z: z, name: L.textField(-1, "block"))
      L.pop()
      inc row
    L.pop(2)
    inc page
  L.pop()

proc luaLevelSiteWindows(L: PState): cint {.cdecl.} =
  ## Return only full windows with the right actual support and headroom.
  let kind = case L.toString(1)
    of "building": buildingSite
    of "pasture": pastureSite
    of "portal": portalSite
    else: raise newException(ValueError, "unknown level site kind")
  L.pushRecord(levelSiteCandidates(kind, L.surveyedCell(2), L.siteSurveyShape(3), L.levelSiteBlocks(4)))
  L.pushinteger(LevelSitePathChecks)
  2

proc inwardCell(L: PState, index: cint): Option[TerrainCell] =
  ## Use the actual retained entrance and footprint when both were observed.
  if L.kind(index) != TTABLE: return
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(index, "entrance") != TTABLE: return
  let outer = L.surveyedCell(-1)
  if L.getfield(index, "footprint") != TTABLE: return
  some(insideEntrance(outer, L.footprint(-1)))

proc buildingRoom(L: PState, index: cint): BuildingPlan =
  ## Read only the footprint and floor required to arrange furniture.
  discard L.getfield(index, "plan")
  Footprint(result) = L.footprint(-1)
  result.floorY = L.intField(-1, "floorY").get()
  L.pop()

proc pushBuildingCell(L: PState, cell: Option[TerrainCell]) =
  ## Return coordinates without changing the caller's saved furniture metadata.
  if cell.isSome:
    let (x, y, z) = cell.get()
    L.pushRecord(BlockPosition(x: x, y: y, z: z))
  else:
    L.pushnil()

proc luaInsideEntrance(L: PState): cint {.cdecl.} =
  ## Share the same doorway waypoint between navigation and layout.
  L.pushBuildingCell(L.inwardCell(1))
  1

proc recordedDeparture(L: PState, building: cint, feet: Feet):
    tuple[inner: Option[TerrainCell], outer: TerrainCell] =
  ## Match the first room with an existing planned and observed doorway.
  if L.kind(building) != TTABLE: return
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(building, "plan") != TTABLE or L.intField(-1, "doorX").isNone or
      L.intField(-1, "doorZ").isNone: return
  if L.getfield(building, "entrance") != TTABLE: return
  if L.observedRoutePoint(-1).isNone: return
  result.outer = L.surveyedCell(-1)
  if L.getfield(building, "footprint") == TTABLE:
    result.inner = roomDeparture(feet, L.footprint(-1), result.outer)

proc luaResourceDeparture(L: PState): cint {.cdecl.} =
  ## Give the walker the known doorway without fixing the height of either reached floor.
  let point = L.observedRoutePoint(2)
  if L.kind(1) == TTABLE and point.isSome:
    let p = point.get()
    let feet = Feet(x: p.x, y: p.y, z: p.z)
    L.pushnil()
    while L.next(1) != 0:
      let departure = L.recordedDeparture(L.gettop(), feet)
      L.pop()
      if departure.inner.isNone: continue
      let (x, y, z) = departure.outer
      let origin = L.observedRoutePoint(3)
      if origin.isSome:
        let anchor = origin.get()
        if resourceInside(Feet(x: x.float, y: y.float, z: z.float),
            Feet(x: anchor.x, y: anchor.y, z: anchor.z), L.toNumber(4), L.toNumber(5)):
          L.pushBuildingCell(departure.inner)
          L.pushBuildingCell(some(departure.outer))
          return 2
      L.pushnil()
      L.pushnil()
      L.pushstring("the recorded building exit is outside the resource search domain")
      return 3
  0

proc luaFurniturePoint(L: PState): cint {.cdecl.} =
  ## Keep the preferred point unless it obstructs the way in or another fixture.
  let entrance = L.inwardCell(1)
  let wanted = L.surveyedCell(2)
  if entrance.isNone:
    L.pushBuildingCell(some(wanted))
    return 1
  var occupied: seq[TerrainCell]
  if L.kind(3) == TTABLE:
    let entry = L.toPointer(2)
    var row = 1
    while L.geti(3, row) == TTABLE:
      if L.toPointer(-1) != entry: occupied.add L.surveyedCell(-1)
      L.pop()
      inc row
    L.pop()
  L.pushBuildingCell(L.buildingRoom(1).furniturePosition(entrance.get(), wanted, occupied))
  1

proc luaFurniturePlan(L: PState): cint {.cdecl.} =
  ## Present the typed layout chosen for the existing building purpose.
  let layout = L.buildingRoom(1).furniturePlan(L.inwardCell(1), L.textField(1, "id"),
    L.textField(1, "requestedKind"))
  L.pushRecord(layout)
  if layout.isNone:
    L.pushstring("the managed room has no furniture space outside its entrance")
    return 2
  1

proc furnitureRead(L: PState, cell, seen: cint): FurnitureRead =
  result.item = L.textField(cell, "item")
  if L.kind(seen) == TTABLE: result.blockName = L.optionalTextField(seen, "block")

proc luaFurnitureObservation(L: PState): cint {.cdecl.} =
  ## Classify the just-observed original cell before any placement.
  L.pushRecord(L.furnitureRead(1, 2).fixtureObservation)
  1

proc luaFurnitureRemaining(L: PState): cint {.cdecl.} =
  ## Tally unfinished furniture from the current block observations.
  var reads: seq[FurnitureRead]
  var index = 1
  while L.geti(1, index) == TTABLE:
    reads.add FurnitureRead(item: L.textField(-1, "item"), blockName: L.optionalTextField(-1, "block"))
    L.pop()
    inc index
  L.pop()
  L.pushRecord(furnitureRemaining(reads))
  1

proc luaFurnitureBudget(L: PState): cint {.cdecl.} =
  L.pushRecord(furnitureBudget(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int, L.toInt(5).int))
  1

proc luaFurnitureReceipt(L: PState): cint {.cdecl.} =
  ## Add the optional actual chest identity without making it a supply prerequisite.
  let (x, y, z) = L.surveyedCell(2)
  let cell = FurnitureCell(x: x, y: y, z: z, item: L.textField(2, "item"), category: L.optionalTextField(2, "category"))
  let receipt = furnitureReceipt(L.textField(1, "id"), cell, L.furnitureRead(2, 3),
    L.optionalTextField(1, "requestedKind").isSome)
  if receipt.isSome and cell.category.isSome:
    discard L.getfield(3, "storageId")
    L.setfield(2, "storageId")
  L.pushRecord(receipt)
  1

proc luaSurveyBuilding(L: PState): cint {.cdecl.} =
  ## Keep slab shape observations and world scanning in the host adapter.
  var
    furniture: seq[FurnishedCell]
    labels: seq[TerrainCell]
    slabs: Table[TerrainCell, bool]
    row = 1
  while L.geti(5, row) == TTABLE:
    let (x,y,z) = L.surveyedCell(-1)
    furniture.add FurnishedCell(x: x, y: y, z: z, item: L.textField(-1, "item"),
      hasLabel: L.optionalTextField(-1, "category").isSome)
    L.pop()
    inc row
  L.pop()
  row = 1
  while L.geti(6, row) == TTABLE:
    labels.add L.surveyedCell(-1)
    L.pop()
    inc row
  L.pop()
  row = 1
  while L.geti(4, row) == TTABLE:
    slabs[L.surveyedCell(-1)] = L.textField(-1, "slabType") == "bottom" and L.provenFalse(-1, "waterlogged")
    L.pop()
    inc row
  L.pop()
  let found = surveyBuilding(L.plan(1), L.readSparseCells(2), L.readSparseCells(3),
    slabs, furniture, labels, L.toBool(7))
  let (x,y,z) = found.position
  case found.state
  of siteClear: L.pushnil()
  of needsSlabObservation:
    L.pushstring("inspect bordering slab")
    L.pushinteger(x)
    L.pushinteger(y)
    L.pushinteger(z)
    return 4
  of unsupportedFloor: L.pushstring("building needs level, supported natural ground")
  of occupiedSpace: L.pushstring("building site contains an existing block (" & found.blockName &
    ") at " & $x & ", " & $y & ", " & $z)
  1

proc cells(L: PState, index: cint): seq[TerrainCell] =
  ## Preserve the placement target order and original positions.
  var row = 1
  while L.geti(index, row) == TTABLE:
    result.add (L.intField(-1, "x").get(), L.intField(-1, "y").get(), L.intField(-1, "z").get())
    L.pop()
    inc row
  L.pop()

proc declined(L: PState, index: cint): HashSet[string] =
  ## Read the actual failed observations for this build pass.
  L.pushnil()
  while L.next(index) != 0:
    if L.toBool(-1): result.incl L.toString(-2)
    L.pop()

proc luaPendingLayer(L: PState): cint {.cdecl.} =
  ## Return the exact remaining count and the original indices at the lowest layer.
  L.pushRecord(pendingLayer(L.readSparseCells(1), L.cells(2)))
  1

proc luaImmediatePlacement(L: PState): cint {.cdecl.} =
  ## Offer the next originally ordered cell without mutating the site.
  let feet = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  L.pushRecord(immediatePlacement(L.readSparseCells(1), L.cells(2), feet, L.toString(4), L.declined(5),
    L.toNumber(6), L.toNumber(7)))
  1

proc luaUnchangedShell(L: PState): cint {.cdecl.} =
  ## Retain failed stance observations only for the same observed geometry.
  L.pushbool(sameBlueprintGeometry(L.readSparseCells(1), L.readSparseCells(2)))
  1

proc luaBuildingFloorPath(L: PState): cint {.cdecl.} =
  ## Use only filled supports and observed headroom in the current building scan.
  let blocks = L.readSparseCells(1)
  let start = FloorStep(x: L.toInt(2).int, z: L.toInt(3).int)
  let target = FloorStep(x: L.toInt(4).int, z: L.toInt(5).int)
  let floorY = L.toInt(6).int
  let path = shortestFloorPath(start, target, proc(step: FloorStep): bool =
    blocks.blueprintSolid((step.x, floorY, step.z)) and
      blocks.getOrDefault((step.x, floorY + 1, step.z), "air").passableBody and
      blocks.getOrDefault((step.x, floorY + 2, step.z), "air").passableBody)
  if path.isSome: L.pushRecord(path.get())
  else: L.pushnil()
  1

proc luaBestShellStand(L: PState): cint {.cdecl.} =
  ## Compare a group of candidate stances without a Lua crossing for each placement ray.
  let
    blocks = L.readSparseCells(1)
    layer = L.cells(2)
    failed = L.declined(4)
    unreachable = L.declined(5)
    floorY = L.intField(6, "floorY").get()
    scaffolds = L.intField(6, "scaffolds").get()
    current = L.intField(6, "current").get(0)
    reach = L.numberField(6, "reach")
    eye = L.numberField(6, "eye")
  var bestIndex, bestScore: int
  for index in L.toInt(7).int..L.toInt(8).int:
    if index == current: continue
    if L.geti(3, index) != TTABLE:
      L.pop()
      break
    let stand = BuildingStand(x: L.intField(-1, "x").get(), z: L.intField(-1, "z").get(),
      h: L.intField(-1, "h").get())
    L.pop()
    if stand.standKey in unreachable: continue
    let score = standScore(blocks, stand, floorY, layer, failed, scaffolds, reach, eye)
    if score > bestScore:
      bestIndex = index
      bestScore = score
  L.pushinteger(bestIndex)
  L.pushinteger(bestScore)
  2

proc luaRoadSoil(L: PState): cint {.cdecl.} =
  L.pushbool(pathSoil(L.toString(1)))
  1

proc roadStock(L: PState, index: cint): RoadStock =
  if L.kind(index) != TTABLE: return
  RoadStock(carried: L.intField(index, "carried").get(0), stored: L.intField(index, "stored").get(0),
    reserved: L.intField(index, "reserved").get(0))

proc luaRoadSurface(L: PState): cint {.cdecl.} =
  ## Match route coordinates and typed stock without inspecting or moving the actor.
  L.pushstring(roadSurface(L.toString(1), L.toInt(2).int, L.toBool(3),
    L.intField(4, "x").get(0), L.intField(4, "z").get(0), L.intField(5, "x").get(0), L.intField(5, "z").get(0),
    L.roadStock(6), L.roadStock(7), L.roadStock(8)))
  1

proc roadMaterialTile(L: PState, node: cint): RoadMaterialTile =
  ## Read a planned surface and its saved step flags.
  RoadMaterialTile(x: L.intField(node, "x").get(), y: L.intField(node, "y").get(), z: L.intField(node, "z").get(),
    `block`: L.textField(node, "block"), double: L.boolField(node, "double"), sharedStep: L.boolField(node, "sharedStep"))

proc luaRoadMaterialTiles(L: PState): cint {.cdecl.} =
  ## Resolve the protected shared step once for each retained road tile.
  var tiles: seq[RoadMaterialTile]
  for row in 1..L.rawLen(1).int:
    discard L.geti(1, row)
    var tile = L.roadMaterialTile(-1)
    L.pop()
    let key = SavedRoadTile(x: tile.x, y: tile.y, z: tile.z).positionKey()
    discard L.getfield(2, key.cstring)
    tile.sharedStep = L.toBool(-1)
    L.pop()
    tiles.add tile
  L.pushRecord(tiles)
  1

proc luaRoadMaterialApproach(L: PState): cint {.cdecl.} =
  ## Identify the approach for the planned detailed reads without moving the actor.
  var tiles: seq[RoadMaterialTile]
  for row in 1..L.rawLen(1).int:
    discard L.geti(1, row)
    tiles.add L.roadMaterialTile(-1)
    L.pop()
  let route = readRoadTiles([L.textField(2, "route")], L.optionalTextField(2, "block"))
  let actor = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  L.pushRecord(roadMaterialApproach(tiles, route, actor))
  1

proc roadSurveyBlock(L: PState, rows: cint, tile: RoadMaterialTile): string =
  ## Recognize observed air only from a successful single-cell region query.
  if L.kind(rows) != TTABLE: return ""
  if L.rawLen(rows) == 0: return "air"
  if L.rawLen(rows) != 1: return ""
  if L.geti(rows, 1) == TTABLE:
    let cell = L.observedPosition(-1)
    if cell == some(BlockPosition(x: tile.x, y: tile.y, z: tile.z)):
      result = L.textField(-1, "block")
  L.pop()

proc luaRoadMaterialSurvey(L: PState): cint {.cdecl.} =
  ## Count confirmed demand while keeping the ordinary region and slab reads distinct.
  var previous = RoadMaterialSurvey()
  if L.kind(1) == TTABLE:
    previous = RoadMaterialSurvey(slabs: L.intField(1, "slabs").get(0),
      shovel: L.boolField(1, "shovel"), reason: L.textField(1, "reason"))
  let tile = L.roadMaterialTile(2)
  let detailed = L.toBool(5)
  let actual = if detailed:
    (if L.kind(3) == TTABLE: L.textField(3, "block") else: "")
  else:
    L.roadSurveyBlock(3, tile)
  if actual == "":
    previous.reason = "road terrain is unavailable"
    L.pushRecord(previous)
    return 1
  let surface = RoadSurface(material: tile.`block`, actual: actual, double: tile.double, sharedStep: tile.sharedStep,
    slabType: (if detailed: L.textField(3, "slabType") else: ""), waterlogged: detailed and L.boolField(3, "waterlogged"))
  L.pushRecord(roadMaterialSurvey(previous, surface, L.toString(4), detailed))
  1

proc luaRoadSlabWork(L: PState): cint {.cdecl.} =
  ## Plan the retained timber only when verified ordinary slabs fell short.
  L.pushRecord(roadSlabWork(L.toString(1), L.toInt(2).int))
  1

proc luaRoadTileWork(L: PState): cint {.cdecl.} =
  ## Read the exact planned cell and its vertical neighbors from the successful site scan.
  let tile = L.roadMaterialTile(1)
  proc blockAt(y: int): string =
    let key = SavedRoadTile(x: tile.x, y: y, z: tile.z).positionKey()
    L.textField(2, key.cstring)

  let observed = RoadTileObservation(surface: blockAt(tile.y), floor: blockAt(tile.y - 1),
    body: blockAt(tile.y + 1), head: blockAt(tile.y + 2))
  L.pushRecord(roadTileWork(tile.`block`, observed))
  1

proc luaFinishRoadBuild(L: PState): cint {.cdecl.} =
  ## Settle the recorded road after both lanes, destination and obsolete spur are physically handled.
  L.completeRoadBuild(1)
  0

proc luaRaisedRoadWork(L: PState): cint {.cdecl.} =
  ## Bind the observed block above the recorded floor to the raised-road edit.
  L.pushRecord(raisedRoadWork(L.roadMaterialTile(1), L.toString(2), L.toString(3)))
  1

proc luaRecessedRoadGroundWork(L: PState): cint {.cdecl.} =
  ## Prepare the exact ground edit after the actor has reached a stance.
  L.pushRecord(recessedRoadGroundWork(L.roadMaterialTile(1), L.toString(2)))
  1

proc luaRoadFloorHit(L: PState): cint {.cdecl.} =
  ## Match the player's actual ray against the same pending floor and original block.
  let target = L.observedPosition(1)
  let hit = L.observedPosition(2)
  L.pushbool(target.isSome and target == hit and L.textField(1, "original") == L.textField(2, "block"))
  1

proc halfStepState(L: PState; material: string): RoadHalfStepState =
  if L.kind(2) != TTABLE: return halfStepUnknown
  let wet = L.getfield(2, "waterlogged")
  L.pop()
  if wet != TBOOLEAN: return halfStepUnknown
  roadHalfStepState(material, L.textField(2, "block"), L.textField(2, "slabType"),
    L.boolField(2, "waterlogged"))

proc luaRoadHalfStepState(L: PState): cint {.cdecl.} =
  L.pushRecord(L.halfStepState(L.toString(1)))
  1

proc luaRoadHalfStepEdit(L: PState): cint {.cdecl.} =
  L.pushRecord(roadHalfStepEdit(L.roadMaterialTile(1), L.toInt(2).int))
  1

proc luaRoadHalfStepApproach(L: PState): cint {.cdecl.} =
  ## Provide the original approach order and top-slab aim for this retained cell.
  let actor = Feet(x: L.numberField(2, "x"), y: L.numberField(2, "y"), z: L.numberField(2, "z"))
  L.pushRecord(roadHalfStepApproach(L.roadMaterialTile(1), actor))
  1

proc readRoadHalfStepReceipt(L: PState): RoadHalfStepReceipt =
  ## Only an omitted legacy baseline can settle without a matching inventory debit.
  let baseline = L.getfield(1, "before")
  L.pop()
  if baseline notin [TNIL, TNUMBER]: return roadSlabUncertain
  let before = L.intField(1, "before")
  let carried = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  roadHalfStepReceipt(L.halfStepState(L.textField(1, "material")), before, carried)

proc luaRoadHalfStepReceipt(L: PState): cint {.cdecl.} =
  ## Report the raw observed step receipt for existing callers.
  L.pushRecord(L.readRoadHalfStepReceipt())
  1

proc luaSettleRoadHalfStep(L: PState): cint {.cdecl.} =
  ## Return a receipt only when the current saved action can retire.
  L.pushRecord(settleRoadHalfStep(L.readRoadHalfStepReceipt()))
  1

proc luaCompleteRoadHalfStep(L: PState): cint {.cdecl.} =
  ## Surface the observation or action issue before a generic placement failure.
  let receipt = if L.toString(1) == "roadSlabApplied": roadSlabApplied else: roadSlabUncertain
  let observation = if L.kind(2) == TSTRING: some(L.toString(2)) else: none(string)
  let action = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  L.pushRecord(completeRoadHalfStep(receipt, observation, action))
  1

proc luaRoadFloorReceipt(L: PState): cint {.cdecl.} =
  ## Classify the fresh observed change at a previously planned road cell.
  L.pushRecord(roadFloorReceipt(L.toString(1), L.toString(2)))
  1

proc luaRoadFloorDecision(L: PState): cint {.cdecl.} =
  ## Reconcile the identified cut or shovel operation from its current physical receipt.
  let kind = roadFloorEditKind(L.textField(1, "kind"))
  if kind.isSome:
    L.pushRecord(roadFloorDecision(kind.get(), roadFloorReceipt(L.toString(2)), L.toBool(3)))
  else:
    L.pushRecord(RoadFloorDecision(action: floorWait, reason: some("the recorded road floor action is unavailable")))
  1

proc roadFloorObservation(L: PState; index: cint): RoadFloorObservation =
  RoadFloorObservation(`block`: L.textField(index, "block"), slabType: L.optionalTextField(index, "slabType"),
    waterlogged: not L.provenFalse(index, "waterlogged"))

proc luaLowerRoadCut(L: PState): cint {.cdecl.} =
  ## Prepare the pending cut only for the retained material and actual dry slab shape.
  if L.kind(2) == TTABLE:
    L.pushRecord(lowerRoadCut(L.roadMaterialTile(1), L.roadFloorObservation(2), L.toBool(3)))
  else: L.pushnil()
  1

proc luaRoadSoilReceipt(L: PState): cint {.cdecl.} =
  ## Classify the original shovel action from the current soil and its cover.
  L.pushRecord(roadSoilReceipt(L.toString(1), L.toString(2), L.toString(3), L.toString(4)))
  1

proc luaRoadRaisedReceipt(L: PState): cint {.cdecl.} =
  ## Reconcile the original raised plank against its actual current block.
  L.pushRecord(roadRaisedReceipt(L.toString(1), L.toString(2), L.toString(3)))
  1

proc luaRoadRestorationReceipt(L: PState): cint {.cdecl.} =
  ## Reconcile the original lower slab's actual state against its intended dirt refill.
  L.pushRecord(roadRestorationReceipt(L.textField(1, "original"), L.textField(1, "slabType"),
    L.textField(2, "block"), L.textField(2, "slabType"), not L.provenFalse(2, "waterlogged")))
  1

proc luaRoadFloorCoverCell(L: PState): cint {.cdecl.} =
  ## Ask for a cover block only for an edit whose reconciliation depends on it.
  let position = L.observedPosition(1)
  let kind = roadFloorEditKind(L.textField(1, "kind"))
  if position.isSome and kind.isSome and kind.get().roadFloorNeedsCover(L.textField(1, "material")):
    let cell = position.get()
    L.pushRecord(BlockPosition(x: cell.x, y: cell.y + 1, z: cell.z))
  else:
    L.pushnil()
  1

proc luaObserveRoadFloor(L: PState): cint {.cdecl.} =
  ## Use the appropriate receipt for the same pending road edit.
  let position = L.observedPosition(1)
  let kind = roadFloorEditKind(L.textField(1, "kind"))
  if position.isNone or kind.isNone or L.kind(2) != TTABLE:
    L.pushRecord(roadFloorUncertain)
    return 1
  let cell = position.get()
  let edit = RoadFloorEdit(kind: kind.get(), x: cell.x, y: cell.y, z: cell.z,
    material: L.textField(1, "material"), original: L.textField(1, "original"),
    cover: L.optionalTextField(1, "cover"), slabType: L.optionalTextField(1, "slabType"))
  let cover = if L.kind(3) == TTABLE: L.textField(3, "block") else: ""
  L.pushRecord(observedRoadFloorReceipt(edit, L.roadFloorObservation(2), cover))
  1

proc luaRoadFloorRefillSupply(L: PState): cint {.cdecl.} =
  ## Return the retained ordinary supply and original lower slab, when applicable.
  let restoring = roadFloorEditKind(L.textField(2, "kind")) == some(roadEditLower)
  let field = if restoring: "restorationSupply" else: "slabSupply"
  discard L.getfield(1, field.cstring)
  if restoring and not L.toBool(-1):
    L.pop()
    discard L.getfield(1, "slabSupply")
  if L.kind(-1) != TTABLE or L.textField(-1, "item") != L.textField(2, "material"):
    L.pushnil()
    return 1
  let reclaim = if restoring: L.optionalTextField(2, "original") else: none(string)
  L.pushRecord(reclaim)
  2

proc luaRoadClearance(L: PState): cint {.cdecl.} =
  ## Test clearance against a single received block name.
  L.pushbool(roadClearance(L.toString(1)))
  1

proc luaRoadRecessibleGround(L: PState): cint {.cdecl.} =
  ## Query only the required cells from the current sparse site observation.
  let target: TerrainCell = (L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)
  proc observed(cell: TerrainCell): string =
    ## Read a single surveyed block. An absent entry provides no support.
    let key = &"{cell.x},{cell.y},{cell.z}"
    discard L.getfield(1, key.cstring)
    result = L.toString(-1)
    L.pop()
  L.pushbool(roadRecessibleGround(target, observed))
  1

proc luaRoadRecession(L: PState): cint {.cdecl.} =
  ## Return the retained slab conversion plan before any digging.
  L.pushRecord(roadRecession(L.toString(1), L.toString(2), L.toString(3), L.toBool(4)))
  1

proc luaRoadGroundTool(L: PState): cint {.cdecl.} =
  ## Select the cut tool from the freshly observed floor.
  L.pushstring(roadGroundTool(L.toString(1)))
  1

proc luaRoadSoilWork(L: PState): cint {.cdecl.} =
  ## Bind the next shovel or cover action to the actual observed floor.
  L.pushRecord(roadSoilWork(L.roadMaterialTile(1), L.toString(2), L.toString(3)))
  1

proc luaStructureStances(L: PState): cint {.cdecl.} =
  ## Plan from the observed box without driving or updating the player's position.
  let actor = Feet(x: L.numberField(4, "x"), y: L.numberField(4, "y"), z: L.numberField(4, "z"))
  L.pushRecord(structureStances(L.readBox(1, 2), actor, L.surveyedCell(3), L.toNumber(5), L.toNumber(6)))
  1

proc luaStructureSiteCandidates(L: PState): cint {.cdecl.} =
  ## Supply bounded candidate survey boxes around the original site hint.
  let anchor = Feet(x: L.numberField(1, "x"), y: L.numberField(1, "y"), z: L.numberField(1, "z"))
  L.pushRecord(structureSiteCandidates(anchor, L.readStructureSpec(2)))
  1

proc luaClearStructurePlan(L: PState): cint {.cdecl.} =
  ## Bind the build to one complete observed and unoccupied footprint.
  discard L.getfield(1, "origin")
  let origin = L.surveyedCell(L.gettop())
  L.pop()
  discard L.getfield(1, "bounds")
  let observed = L.readBox(L.gettop(), 3)
  L.pop()
  let candidate = StructureSiteCandidate(origin: BlockPosition(x: origin.x, y: origin.y, z: origin.z),
    bounds: @[observed.low.x, observed.low.y, observed.low.z, observed.high.x, observed.high.y, observed.high.z])
  let spec = L.readStructureSpec(2)
  let plan = clearStructurePlan(candidate, spec, observed, proc(x, z: int): bool =
    L.protectionAt(4, HorizontalBounds(x0: x.float, x1: x.float, z0: z.float, z1: z.float)).get(true))
  L.pushRecord(plan)
  1

proc luaStructureInventory(L: PState): cint {.cdecl.} =
  ## Report only ordinary carried stock that can physically serve this placement.
  L.pushRecord(structureInventory(L.readOrdinaryStock(1), L.toString(2),
    if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)))
  1

proc luaSettleStructurePlacement(L: PState): cint {.cdecl.} =
  ## Apply a proven edit or an observed retry to the existing durable placement journal.
  let disposition = settleStructurePlacement(L.toString(3), L.textField(4, "block"),
    L.intField(2, "before").get(-1), L.toInt(5).int, L.toBool(6))
  if disposition != retainedPlacement:
    L.pushnil()
    L.setfield(2, "before")
    if disposition == settledPlacement and not L.boolField(2, "placed"):
      L.pushbool(true)
      L.setfield(2, "placed")
      L.pushinteger(L.intField(1, "placed").get(0) + 1)
      L.setfield(1, "placed")
  L.pushbool(disposition != retainedPlacement)
  1

proc luaSideAccessStances(L: PState): cint {.cdecl.} =
  ## Project only the nearby cells needed from the current construction map.
  let
    actor = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
    target = L.surveyedCell(2)
    access = case L.toString(4)
      of "furniture": SideAccess.furniture
      of "sapling": SideAccess.sapling
      of "recessedRoad": SideAccess.recessedRoad
      of "dirtPath": SideAccess.dirtPath
      else: raise newException(ValueError, "unknown placement approach")
  proc observed(cell: TerrainCell): string =
    let key = &"{cell.x},{cell.y},{cell.z}"
    L.textField(1, key.cstring)
  var positions: seq[BlockPosition]
  for (x, y, z) in sideAccessStances(target, actor, access, observed):
    positions.add BlockPosition(x: x, y: y, z: z)
  L.pushRecord(positions)
  1

proc workstationCell(L: PState, index: cint): Option[TerrainCell] =
  if L.kind(index) == TTABLE:
    let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
    if x.isSome and y.isSome and z.isSome: result = some((x.get(), y.get(), z.get()))

proc luaWorkstationSites(L: PState): cint {.cdecl.} =
  ## Use the same floor and sight geometry for companion and client placements.
  let feet = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  var sites = WorkstationConstraints(preferred: L.workstationCell(5), excluded: L.workstationCell(6))
  if L.kind(7) == TTABLE:
    let bounds = L.readBounds(7)
    sites.footprint = some(Footprint(x0: bounds.low.x, z0: bounds.low.z, x1: bounds.high.x, z1: bounds.high.z))
  let cells = L.readBox(1, 2).workstationSites(feet, L.toNumber(4), sites)
  var positions: seq[BlockPosition]
  for (x, y, z) in cells: positions.add BlockPosition(x: x, y: y, z: z)
  L.pushRecord(positions)
  1

proc luaWorkstationOccupied(L: PState): cint {.cdecl.} =
  let cell = L.surveyedCell(1)
  if L.kind(2) == TTABLE:
    var i = 1
    while L.geti(2, i) == TTABLE:
      let row = L.gettop()
      let player = Feet(x: L.numberField(row, "x"), y: L.numberField(row, "y"), z: L.numberField(row, "z"))
      L.pop()
      if workstationOccupied(cell, player):
        L.pushbool(true)
        return 1
      inc i
    L.pop()
  L.pushbool(false)
  1

proc luaLevelWorkstationStance(L: PState): cint {.cdecl.} =
  L.pushbool(levelWorkstationStance(L.numberField(1, "y"), L.boolField(1, "grounded")))
  1

proc registerBuilding*(L: PState) =
  ## Expose building geometry without moving or placing from the native planner.
  L.registerWideRoads()
  L.registerRoadLighting()
  L.registerProtection()
  L.registerPortals()
  L.registerBuildingShell()
  L.register("nativeHousePlan", luaHousePlan)
  L.register("nativeHouseInside", luaInside)
  L.register("nativeHouseDoorInward", luaDoorInward)
  L.register("nativeInsideEntrance", luaInsideEntrance)
  L.register("nativeResourceDeparture", luaResourceDeparture)
  L.register("nativeFurniturePoint", luaFurniturePoint)
  L.register("nativeFurniturePlan", luaFurniturePlan)
  L.register("nativeFurnitureObservation", luaFurnitureObservation)
  L.register("nativeFurnitureRemaining", luaFurnitureRemaining)
  L.register("nativeFurnitureBudget", luaFurnitureBudget)
  L.register("nativeFurnitureReceipt", luaFurnitureReceipt)
  L.register("nativeWorkstationSites", luaWorkstationSites)
  L.register("nativeWorkstationOccupied", luaWorkstationOccupied)
  L.register("nativeLevelWorkstationStance", luaLevelWorkstationStance)
  L.register("nativeBuildingOverlap", luaOverlaps)
  L.register("nativeBuildingAnchor", luaBuildingAnchor)
  L.register("nativeLevelSiteRegions", luaLevelSiteRegions)
  L.register("nativeLevelSiteWindows", luaLevelSiteWindows)
  L.register("nativeBuildingSiteSearch", luaBuildingSiteSearch)
  L.register("nativeBuildingLotPlans", luaBuildingLotPlans)
  L.register("nativeRepeatsBuilding", luaRepeatsBuilding)
  L.register("nativePlanBuildingWork", luaPlanBuildingWork)
  L.register("nativeAdmitBuildingWork", luaAdmitBuildingWork)
  L.register("nativeFinishBuildingWork", luaFinishBuildingWork)
  L.register("nativeBuildingEntry", luaBuildingEntry)
  L.register("nativeEnterBuilding", luaEnterBuilding)
  L.register("nativeHouseCells", luaShellCells)
  L.register("nativeHouseSpots", luaShellStands)
  L.register("nativeMissingShellBlocks", luaMissingShellBlocks)
  L.register("nativeSiteClearance", luaSiteClearance)
  L.register("nativeSiteClearanceTree", luaSiteClearanceTree)
  L.register("nativeCanopyStances", luaCanopyStances)
  L.register("nativeNaturalBuildingFloor", luaNaturalFloor)
  L.register("nativeHouseComplete", luaShellComplete)
  L.register("nativeReplaceableBuildingSite", luaReplaceableSite)
  L.register("nativeSurveyBuilding", luaSurveyBuilding)
  L.register("nativeRoadSoil", luaRoadSoil)
  L.register("nativeRoadSurface", luaRoadSurface)
  L.register("nativeRoadMaterialTiles", luaRoadMaterialTiles)
  L.register("nativeRoadMaterialApproach", luaRoadMaterialApproach)
  L.register("nativeRoadMaterialSurvey", luaRoadMaterialSurvey)
  L.register("nativeRoadSlabWork", luaRoadSlabWork)
  L.register("nativeRoadTileWork", luaRoadTileWork)
  L.register("nativeFinishRoadBuild", luaFinishRoadBuild)
  L.register("nativeRaisedRoadWork", luaRaisedRoadWork)
  L.register("nativeRecessedRoadGroundWork", luaRecessedRoadGroundWork)
  L.register("nativeRoadFloorHit", luaRoadFloorHit)
  L.register("nativeRoadHalfStepState", luaRoadHalfStepState)
  L.register("nativeRoadHalfStepEdit", luaRoadHalfStepEdit)
  L.register("nativeRoadHalfStepApproach", luaRoadHalfStepApproach)
  L.register("nativeRoadHalfStepReceipt", luaRoadHalfStepReceipt)
  L.register("nativeSettleRoadHalfStep", luaSettleRoadHalfStep)
  L.register("nativeCompleteRoadHalfStep", luaCompleteRoadHalfStep)
  L.register("nativeRoadFloorReceipt", luaRoadFloorReceipt)
  L.register("nativeRoadFloorDecision", luaRoadFloorDecision)
  L.register("nativeLowerRoadCut", luaLowerRoadCut)
  L.register("nativeRoadSoilReceipt", luaRoadSoilReceipt)
  L.register("nativeRoadRaisedReceipt", luaRoadRaisedReceipt)
  L.register("nativeRoadRestorationReceipt", luaRoadRestorationReceipt)
  L.register("nativeRoadFloorCoverCell", luaRoadFloorCoverCell)
  L.register("nativeObserveRoadFloor", luaObserveRoadFloor)
  L.register("nativeRoadFloorRefillSupply", luaRoadFloorRefillSupply)
  L.register("nativeRoadClearance", luaRoadClearance)
  L.register("nativeRoadRecessibleGround", luaRoadRecessibleGround)
  L.register("nativeRoadRecession", luaRoadRecession)
  L.register("nativeRoadGroundTool", luaRoadGroundTool)
  L.register("nativeRoadSoilWork", luaRoadSoilWork)
  L.register("nativePendingBuildingLayer", luaPendingLayer)
  L.register("nativeImmediatePlacement", luaImmediatePlacement)
  L.register("nativeUnchangedShell", luaUnchangedShell)
  L.register("nativeBuildingFloorPath", luaBuildingFloorPath)
  L.register("nativeBestShellStand", luaBestShellStand)
  L.register("nativeStructureStances", luaStructureStances)
  L.register("nativeStructureSiteCandidates", luaStructureSiteCandidates)
  L.register("nativeClearStructurePlan", luaClearStructurePlan)
  L.register("nativeStructureInventory", luaStructureInventory)
  L.register("nativeSettleStructurePlacement", luaSettleStructurePlacement)
  L.register("nativeSideAccessStances", luaSideAccessStances)
