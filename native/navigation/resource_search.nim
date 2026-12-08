## Choose walkable resource search legs under the original goal's bounds.

import
  std/[algorithm, options, sets],
  ../terrain_skills,
  ./passage_search

type
  ResourceSearch* = object
    origin*, center*: Feet
    range*, depth*: float
    mine*: Option[PassageDomain]
    wood*, followLevel*: bool
    flatHops*, tries*: int

  ResourceLegs* = object
    points*: seq[Feet]
    needsDescent*: bool

  ResourceArrival* = object
    point*: Feet
    flatHops*, workHops*: int

  ResourceSearchBudget* = enum
    searchReady, searchSegment = "segment", searchExhausted = "exhausted"

proc resourceSearchBudget*(work, visits, workLimit, historyLimit: int): ResourceSearchBudget =
  ## Check the original work segment before the retained reached-area budget.
  if work >= workLimit: return searchSegment
  if visits >= historyLimit: return searchExhausted
  searchReady

proc horizontalDistanceSquared(point, origin: Feet): float =
  let
    dx = point.x - origin.x
    dz = point.z - origin.z
  dx * dx + dz * dz

proc resourceInside*(point, origin: Feet; range, depth: float): bool =
  ## Keep the exact accepted origin even when the current survey center moves.
  horizontalDistanceSquared(point, origin) <= range * range and abs(point.y - origin.y) <= depth

proc resourceLegs*(observed: openArray[Feet]; search: ResourceSearch): ResourceLegs =
  ## Filter already walkable frontier cells, then prioritize descent where requested.
  for cell in observed:
    if not resourceInside(cell, search.origin, search.range, search.depth): continue
    if search.wood and cell.y < search.origin.y - 4: continue
    if search.mine.isSome and not search.mine.get().contains(Feet(x: cell.x + 0.5, y: cell.y, z: cell.z + 0.5)):
      continue
    result.points.add cell
  result.points.sort(proc(a, b: Feet): int =
    if not search.wood:
      result = cmp(a.y, b.y)
      if result != 0: return
    result = cmp(horizontalDistanceSquared(a, search.origin), horizontalDistanceSquared(b, search.origin))
    if result == 0: result = cmp((b.x, b.z), (a.x, a.z)))
  if not search.wood and not search.followLevel and result.points.len > 0 and
      result.points[0].y >= search.center.y and search.flatHops >= 2:
    result.needsDescent = true
  result.points.setLen(min(result.points.len, max(0, search.tries)))

proc groundedResourcePoint*(actual, target: Feet; grounded: bool; radius: float; heightTolerance = 0.2): bool =
  ## Verify physical arrival independently of the pathfinder's final node.
  grounded and abs(actual.y - target.y) <= heightTolerance and horizontalDistanceSquared(actual, target) <= radius * radius

proc resourceArrival*(target, center, actual: Feet; grounded, reached: bool;
    flatHops, workHops: int): Option[ResourceArrival] =
  ## Count a search hop only when the grounded actor reached the intended stance.
  let stance = Feet(x: target.x + 0.5, y: target.y, z: target.z + 0.5)
  if reached and groundedResourcePoint(actual, stance, grounded, 0.25):
    some(ResourceArrival(point: actual, flatHops: if target.y < center.y: 0 else: flatHops + 1, workHops: workHops + 1))
  else:
    none(ResourceArrival)

proc resourceBacktrack*(visited: openArray[Feet]; returned: HashSet[int]): int =
  ## Reconsider earlier survey centers once, starting with the latest one.
  for index in countdown(visited.len - 1, 1):
    if index notin returned: return index
