## Reconcile a retained mine exit with actual connected standing space.

import
  std/[math, options],
  ../structure_skills/building,
  ../terrain_skills,
  passage_search

proc distance(a, b: Feet): float =
  ## Use the actual block height when comparing routes out of a shaft.
  let (x, y, z) = (a.x - b.x, a.y - b.y, a.z - b.z)
  sqrt(x * x + y * y + z * z)

proc ascendingMineReturn*(passages: openArray[PassageCell], current, entrance: Feet,
    refused: openArray[Feet]): Option[Feet] =
  ## Select the closest connected uphill cell without reusing a refused leg.
  let limit = current.distance(entrance) - 0.5
  var best: tuple[distance: float, steps: int, key: string]
  for passage in passages:
    if passage.cell.y.float <= current.y + 0.5: continue
    let point = Feet(x: passage.cell.x.float + 0.5, y: passage.cell.y.float, z: passage.cell.z.float + 0.5)
    let score = point.distance(entrance)
    if score >= limit: continue
    var blocked = false
    for previous in refused:
      if point.distance(previous) < 1:
        blocked = true
        break
    if blocked: continue
    let rank = (score, passage.steps, passage.key)
    if result.isNone or rank < best:
      best = rank
      result = some(point)

proc mineReturnBaseFloor*(current: Feet, grounded: bool, footprint: Footprint,
    floorY: int): Option[TerrainCell] =
  ## Request the actual support only when the actor stands inside the retained base on its floor.
  let
    x = floor(current.x).int
    z = floor(current.z).int
  if grounded and footprint.inside(x, z) and abs(current.y - (floorY + 1).float) <= 0.6:
    some((x, floorY, z))
  else:
    none(TerrainCell)
