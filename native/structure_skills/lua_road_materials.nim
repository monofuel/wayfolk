## Adapt the road material survey and its physical observations to Lua.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ../observations/queries,
  ../storage_skills/physical_chests,
  ./[building, lua_protection, road_materials, road_records]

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
  L.register("nativeRoadTileReadPlan", luaRoadTileReadPlan)
  L.register("nativeRoadTileWork", luaRoadTileWork)
