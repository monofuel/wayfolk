## Read the sparse block observations shared by the survival Lua adapters.

import
  std/[strutils, tables],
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

proc readSparseCells*(L: PState, blocks: cint): Table[TerrainCell, string] =
  ## Decode the positions present in a site's sparse observation.
  L.pushnil()
  while L.next(blocks) != 0:
    let key = L.toString(-2).split(',')
    if key.len != 3: raise newException(ValueError, "invalid observed block coordinate")
    let cell: TerrainCell = (parseInt(key[0]), parseInt(key[1]), parseInt(key[2]))
    result[cell] = L.toString(-1)
    L.pop()

proc readBox*(L: PState, bounds, blocks: cint): ObservedBox =
  ## Decode names and the volume they describe.
  result = L.readBounds(bounds)
  result.blocks = L.readSparseCells(blocks)
