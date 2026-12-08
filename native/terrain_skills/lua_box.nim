## Read the sparse block observations shared by the survival Lua adapters.

import
  std/[options, parseutils, tables],
  ../[lua53, lua_fields, terrain_skills],
  ./survey_windows

proc readBounds*(L: PState, bounds: cint): ObservedBox =
  ## Read the six coordinates bounding the current observed volume.
  var corners: array[6, int]
  for index in 0..<corners.len:
    discard L.geti(bounds, index + 1)
    corners[index] = L.toInt(-1).int
    L.pop()
  result.low = (corners[0], corners[1], corners[2])
  result.high = (corners[3], corners[4], corners[5])

proc readCellKey*(key: string): TerrainCell =
  ## Read the existing coordinate key without allocating a substring for each axis.
  var cursor = parseutils.parseInt(key, result.x)
  if cursor == 0 or cursor >= key.len or key[cursor] != ',':
    raise newException(ValueError, "invalid observed block coordinate")
  inc cursor
  let ySize = parseutils.parseInt(key, result.y, cursor)
  cursor += ySize
  if ySize == 0 or cursor >= key.len or key[cursor] != ',':
    raise newException(ValueError, "invalid observed block coordinate")
  inc cursor
  let zSize = parseutils.parseInt(key, result.z, cursor)
  if zSize == 0 or cursor + zSize != key.len:
    raise newException(ValueError, "invalid observed block coordinate")

proc readSparseCells*(L: PState, blocks: cint): Table[TerrainCell, string] =
  ## Decode the positions present in a site's sparse observation.
  L.pushnil()
  while L.next(blocks) != 0:
    result[readCellKey(L.toString(-2))] = L.toString(-1)
    L.pop()

proc readBox*(L: PState, bounds, blocks: cint): ObservedBox =
  ## Decode names and the volume they describe.
  result = L.readBounds(bounds)
  result.blocks = L.readSparseCells(blocks)

proc luaNextSiteWindow(L: PState): cint {.cdecl.} =
  ## Supply one exact bounded observation, leaving the actor to request it.
  let
    bounds = L.readBounds(1)
    previous = if L.kind(2) == TTABLE: some(L.readBounds(2).low) else: none(TerrainCell)
    piece = nextSurveyWindow(SurveyWindow(low: bounds.low, high: bounds.high), previous)
  if piece.isNone:
    L.pushnil()
  else:
    let (low, high) = (piece.get().low, piece.get().high)
    L.pushRecord(@[low.x, low.y, low.z, high.x, high.y, high.z])
  1

proc luaApplySiteWindow(L: PState): cint {.cdecl.} =
  ## Replace only this successfully observed tile, including newly empty cells.
  let bounds = L.readBounds(2)
  for cell in SurveyWindow(low: bounds.low, high: bounds.high).surveyCells():
    L.pushnil()
    L.setfield(1, cell.surveyCellKey().cstring)
  var row = 1
  while L.geti(3, row) == TTABLE:
    let cell: TerrainCell = (L.intField(-1, "x").get(), L.intField(-1, "y").get(), L.intField(-1, "z").get())
    discard L.getfield(-1, "block")
    L.setfield(1, cell.surveyCellKey().cstring)
    L.pop()
    inc row
  L.pop()
  0

proc registerSiteSurvey*(L: PState) =
  ## Bind survey planning and sparse snapshots for all actors.
  L.register("nativeNextSiteWindow", luaNextSiteWindow)
  L.register("nativeApplySiteWindow", luaApplySiteWindow)
