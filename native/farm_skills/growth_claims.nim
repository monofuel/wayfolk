## Project existing farm, road and building footprints onto candidate planting cells.

import
  std/sets,
  ../structure_skills/[building, road_records],
  wheat_growth

type
  FarmGrowthClaims* = object
    occupied*: HashSet[WheatPosition]
    plots*, buildings*: seq[Footprint]

const RoadShoulders = [(1, 0), (-1, 0), (0, 1), (0, -1)]

proc claimRoad*(claims: var FarmGrowthClaims, tiles: openArray[SavedRoadTile], mayWiden: bool) =
  ## The existing road owns its route, including saved shoulder and retained tiles.
  for tile in tiles:
    claims.occupied.incl (tile.x, tile.z)
    if mayWiden:
      for (dx, dz) in RoadShoulders:
        claims.occupied.incl (tile.x + dx, tile.z + dz)

proc claimsCell*(claims: FarmGrowthClaims, x, z: int): bool =
  if (x, z) in claims.occupied: return true
  for plot in claims.plots:
    if x in plot.x0..plot.x1 and z in plot.z0..plot.z1: return true
  for site in claims.buildings:
    if x in site.x0 - 1..site.x1 + 1 and z in site.z0 - 1..site.z1 + 1: return true

proc claimedCell*(claims: FarmGrowthClaims, x, z: int, rows: var seq[WheatGrowthCell]) =
  if claims.claimsCell(x, z): rows.add WheatGrowthCell(x: x, z: z)
