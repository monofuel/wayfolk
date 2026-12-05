## Plan a recovery step from the companion's observed blocks around its feet.

import
  std/[math, options, strutils, tables],
  ../terrain_skills

type WalkExclusion* = tuple[x0, x1, z0, z1: int]

const
  WalkDirections = [(1, 0), (-1, 0), (0, 1), (0, -1)]
  LocalRadius = 4

proc localWalkStance*(support, feet, head: string): bool =
  ## Require the existing dry support and room for the body.
  support.len > 0 and support notin ["water", "lava"] and
    not support.endsWith("_fence") and not support.endsWith("_wall") and not support.endsWith("_fence_gate") and
    not support.passableBody and feet.passableBody and head.passableBody

proc localWalkStep*(origin: Feet, targetX, targetZ: float64,
    excluded: Option[WalkExclusion], blockAt: proc(cell: TerrainCell): string): Option[TerrainCell] =
  ## Find a closer supported cell and return only its first observed step.
  let
    start: TerrainCell = (0, 0, 0)
    originX = floor(origin.x).int
    originZ = floor(origin.z).int
  proc distance(cell: TerrainCell): float64 =
    hypot(originX.float64 + cell.x.float64 + 0.5 - targetX,
      originZ.float64 + cell.z.float64 + 0.5 - targetZ)
  proc allowed(x, z: int): bool =
    if excluded.isNone: return true
    let area = excluded.get()
    x + originX notin area.x0..area.x1 or z + originZ notin area.z0..area.z1
  var
    previous = {start: start}.toTable
    queue = @[start]
    head = 0
    best = start
    bestDistance = distance(start)
  while head < queue.len:
    let cell = queue[head]
    inc head
    for (dx, dz) in WalkDirections:
      let (x, z) = (cell.x + dx, cell.z + dz)
      if abs(x) > LocalRadius or abs(z) > LocalRadius or not allowed(x, z): continue
      for dy in [0, 1, -1]:
        let y = cell.y + dy
        let next: TerrainCell = (x, y, z)
        if y notin -1..1 or next in previous: continue
        if not localWalkStance(blockAt((x, y - 1, z)), blockAt(next), blockAt((x, y + 1, z))): continue
        if dy > 0 and not blockAt((cell.x, cell.y + 2, cell.z)).passableBody: continue
        previous[next] = cell
        queue.add next
        let candidateDistance = distance(next)
        if candidateDistance < bestDistance - 0.01:
          (best, bestDistance) = (next, candidateDistance)
        break
  if best == start: return
  while previous[best] != start: best = previous[best]
  some(best)
