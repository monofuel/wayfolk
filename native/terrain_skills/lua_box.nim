## Read the sparse block observations shared by the survival Lua adapters.

import
  std/[parseutils, tables],
  ../[lua53, terrain_skills]

proc readBounds*(L: PState, bounds: cint): ObservedBox =
  ## Read the six coordinates bounding the current observed volume.
  var corners: array[6, int]
  for index in 0..<corners.len:
    discard L.geti(bounds, index + 1)
    corners[index] = L.toInt(-1).int
    L.pop()
  result.low = (corners[0], corners[1], corners[2])
  result.high = (corners[3], corners[4], corners[5])

proc readCellKey(key: string): TerrainCell =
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
