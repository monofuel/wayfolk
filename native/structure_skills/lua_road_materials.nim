## Adapt the road material survey and its physical observations to Lua.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../crafting_skills/materials,
  ../observations/queries,
  ../storage_skills/[lua_supply, physical_chests, supply],
  ./[building, lua_protection, lua_road_records, road_materials, road_records]

proc roadMaterialTile*(L: PState, node: cint): RoadMaterialTile =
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

proc readRoadSurface(L: PState, observation: cint; tile: RoadMaterialTile; detailed: bool): RoadSurface =
  ## Decode the actual block and the detailed slab properties when that read was available.
  result = RoadSurface(material: tile.`block`, double: tile.double, sharedStep: tile.sharedStep)
  if detailed:
    if L.kind(observation) == TTABLE:
      result.actual = L.textField(observation, "block")
      result.slabType = L.textField(observation, "slabType")
      result.waterlogged = L.boolField(observation, "waterlogged")
  else:
    result.actual = L.roadSurveyBlock(observation, tile)

proc luaRoadMaterialSurvey(L: PState): cint {.cdecl.} =
  ## Count confirmed demand while keeping the ordinary region and slab reads distinct.
  var previous = RoadMaterialSurvey()
  if L.kind(1) == TTABLE:
    previous = RoadMaterialSurvey(slabs: L.intField(1, "slabs").get(0),
      shovel: L.boolField(1, "shovel"), reason: L.textField(1, "reason"))
  let tile = L.roadMaterialTile(2)
  let detailed = L.toBool(5)
  let surface = L.readRoadSurface(3, tile, detailed)
  if surface.actual == "":
    previous.reason = RoadTerrainUnavailable
    L.pushRecord(previous)
    return 1
  L.pushRecord(roadMaterialSurvey(previous, surface, L.toString(4), detailed))
  1

proc publishRoadMaterialRead(L: PState, survey, tiles: cint; cursor: RoadMaterialCursor) =
  ## Retain the measured demand and publish only the next read of the actor's current tile.
  L.pushRecord(cursor)
  L.setfield(survey, "cursor")
  var read: Option[RoadMaterialRead]
  if not cursor.failed:
    if L.geti(tiles, cursor.ordinal) == TTABLE:
      read = some(roadMaterialRead(cursor, L.roadMaterialTile(-1)))
    L.pop()
  L.pushRecord(read)
  L.setfield(survey, "read")

proc luaBeginRoadMaterialScan(L: PState): cint {.cdecl.} =
  ## Start an in-memory scan of the exact tiles in their retained build order.
  L.createtable(0, 4)
  let survey = L.gettop()
  L.pushvalue(1)
  L.setfield(survey, "tiles")
  L.pushvalue(2)
  L.setfield(survey, "material")
  L.publishRoadMaterialRead(survey, 1, RoadMaterialCursor(ordinal: 1))
  1

proc luaAdvanceRoadMaterialScan(L: PState): cint {.cdecl.} =
  ## Settle the current read and either advance the tile or request its detailed slab state.
  if L.getfield(1, "read") != TTABLE: return 0
  discard L.getfield(1, "cursor")
  let state = L.gettop()
  var cursor = RoadMaterialCursor(ordinal: L.intField(state, "ordinal").get(),
    slabs: L.intField(state, "slabs").get(), shovel: L.boolField(state, "shovel"),
    detailed: L.boolField(state, "detailed"))
  discard L.getfield(1, "tiles")
  let tiles = L.gettop()
  if L.geti(tiles, cursor.ordinal) == TTABLE:
    let
      tile = L.roadMaterialTile(-1)
      surface = L.readRoadSurface(2, tile, cursor.detailed)
      issue = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
    cursor.advanceRoadMaterialCursor(surface, L.textField(1, "material"), L.toBool(2), issue)
  else:
    cursor.failed = true
    cursor.reason = some(RoadTerrainUnavailable)
  L.publishRoadMaterialRead(1, tiles, cursor)
  0

proc luaRoadSlabWork(L: PState): cint {.cdecl.} =
  ## Plan the retained timber only when verified ordinary slabs fell short.
  L.pushRecord(roadSlabWork(L.toString(1), L.toInt(2).int))
  1

proc readSlabRoad(L: PState; index: cint; planned = false): RoadSlabIdentity =
  if L.kind(index) != TTABLE: return
  let row = L.absIndex(index)
  result = RoadSlabIdentity(id: L.textField(row, "id"), destination: L.textField(row, "destination"),
    route: L.textField(row, "route"), shoulder: L.textField(row, "shoulder"),
    retained: L.textField(row, "retained"))
  if planned:
    result.material = L.textField(row, "material")
    result.layout = L.textField(row, "layout")
  else:
    result.material = L.textField(row, "block")
    result.layout = L.roadWalkLayout(row)
  if L.getfield(row, "target") == TTABLE: result.target = L.observedPosition(-1)
  L.pop()

proc readSlabSupply(L: PState; index: cint): Option[MaterialSupply] =
  if L.kind(index) != TTABLE: return
  let
    item = L.textField(index, "item")
    held = L.intField(index, "held")
    reserved = L.intField(index, "reserved")
  if item.len == 0 or held.isNone or reserved.isNone: return
  var spendWorking: Option[bool]
  if L.getfield(index, "spendWorking") == TBOOLEAN: spendWorking = some(L.toBool(-1))
  L.pop()
  some(MaterialSupply(item: item, held: held.get(), reserved: reserved.get(), spendWorking: spendWorking))

proc luaPrepareRoadSlabSupply(L: PState): cint {.cdecl.} =
  ## Decode the saved road and the actual ordinary withdrawal result.
  let failure = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  L.pushRecord(prepareRoadSlabSupply(L.readSlabRoad(1), L.readSlabSupply(2),
    L.toInt(3).int, L.materialCount(4), failure))
  1

proc luaRoadSlabTimberStep(L: PState): cint {.cdecl.} =
  ## Read the matched quantities while the original recipe and its remainders stay in the adapter.
  var recipe: Option[MaterialRecipeWork]
  if L.kind(2) == TTABLE:
    recipe = some(MaterialRecipeWork(item: L.textField(2, "item"), ingredient: L.textField(2, "ingredient"),
      count: L.intField(2, "count").get(0), units: L.intField(2, "units").get(0)))
  let
    work = roadSlabWork(L.textField(1, "item"), L.intField(1, "count").get(0))
    failure = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  if work.isSome: L.pushRecord(roadSlabTimberStep(work.get(), recipe, failure))
  else: L.pushRecord(RoadSlabTimberStep(problem: some("the retained road slab work changed")))
  1

proc luaRoadSlabHandoff(L: PState): cint {.cdecl.} =
  ## Match the retained supply and road before using the latest observed ordinary count.
  discard L.getfield(1, "road")
  let road = L.readSlabRoad(-1, planned = true)
  L.pop()
  discard L.getfield(1, "supply")
  let supply = L.readSlabSupply(-1)
  L.pop()
  let current = L.readSlabRoad(2)
  var actual: Option[MaterialSupply]
  if L.kind(2) == TTABLE:
    discard L.getfield(2, "slabSupply")
    actual = L.readSlabSupply(-1)
    L.pop()
  if supply.isNone:
    L.pushRecord(RoadSlabHandoff(problem: some("the retained road slab supply changed")))
    return 1
  var plan = RoadSlabPreparation(road: road, supply: supply.get(), wanted: L.intField(1, "wanted").get(0))
  if L.getfield(1, "work") == TTABLE:
    plan.work = roadSlabWork(L.textField(-1, "item"), L.intField(-1, "count").get(0))
  L.pop()
  L.pushRecord(roadSlabHandoff(plan, current, actual, L.materialCount(3), L.materialCount(4), L.toBool(5)))
  1

proc luaRoadTileReadPlan(L: PState): cint {.cdecl.} =
  ## Use the current building and crop observations to select the next physical read.
  let
    tile = L.roadMaterialTile(1)
    column = HorizontalBounds(x0: tile.x.float, x1: tile.x.float, z0: tile.z.float, z1: tile.z.float)
    protected = L.roadWideningProtected(column, 2, 3, 4, 5)
  L.pushRecord(roadTileReadPlan(tile, protected))
  1

proc luaRoadTileWork(L: PState): cint {.cdecl.} =
  ## Read the exact planned cell and its vertical neighbors from the successful site scan.
  let tile = L.roadMaterialTile(1)
  proc blockAt(y: int): string =
    let key = SavedRoadTile(x: tile.x, y: y, z: tile.z).positionKey()
    L.textField(2, key.cstring)

  let observed = RoadTileObservation(surface: blockAt(tile.y), floor: blockAt(tile.y - 1),
    body: blockAt(tile.y + 1), head: blockAt(tile.y + 2))
  L.pushRecord(roadTileWork(tile, observed))
  1

proc registerRoadMaterials*(L: PState) =
  ## Expose bounded road observations and the retained material calculation.
  L.register("nativeRoadMaterialTiles", luaRoadMaterialTiles)
  L.register("nativeRoadMaterialApproach", luaRoadMaterialApproach)
  L.register("nativeRoadMaterialSurvey", luaRoadMaterialSurvey)
  L.register("nativeBeginRoadMaterialScan", luaBeginRoadMaterialScan)
  L.register("nativeAdvanceRoadMaterialScan", luaAdvanceRoadMaterialScan)
  L.register("nativeRoadSlabWork", luaRoadSlabWork)
  L.register("nativePrepareRoadSlabSupply", luaPrepareRoadSlabSupply)
  L.register("nativeRoadSlabTimberStep", luaRoadSlabTimberStep)
  L.register("nativeRoadSlabHandoff", luaRoadSlabHandoff)
  L.register("nativeRoadTileReadPlan", luaRoadTileReadPlan)
  L.register("nativeRoadTileWork", luaRoadTileWork)
