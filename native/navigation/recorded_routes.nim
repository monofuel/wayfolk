## Choose return legs using only the endpoints and connections actually walked.

import
  std/[algorithm, math, sets, tables]

type
  RoutePoint* = tuple[x, y, z: float64]
  WalkedRoute* = object
    nodes*: OrderedTable[string, RoutePoint]
    edges*: Table[string, seq[string]]

proc localRouteLeg*(fromPoint, toPoint: RoutePoint, margin = 0.0): bool =
  ## The local snapshot needs room for the destination, its floor and headroom.
  let reach = 12.0 - margin
  abs(fromPoint.x - toPoint.x) <= reach and abs(fromPoint.z - toPoint.z) <= reach and
    abs(fromPoint.y - toPoint.y) <= 3.0

proc supportsRoutePoint*(point: RoutePoint, x, y, z: int): bool =
  ## Preserve the floor needed to stand at an actual saved route or return point.
  floor(point.x).int == x and floor(point.y + 0.05).int - 1 == y and floor(point.z).int == z

proc squaredDistance(first, second: RoutePoint): float64 =
  ## Compare candidate entry points without losing their fractional positions.
  let (dx, dy, dz) = (first.x - second.x, first.y - second.y, first.z - second.z)
  dx*dx + dy*dy + dz*dz

proc travelledPath(parent: Table[string, string], start, finish: string): seq[string] =
  ## Reconstruct the observed connections in movement order.
  var node = finish
  result.add node
  while node != start:
    node = parent[node]
    result.add node
  result.reverse()

proc returnWaypoints*(graph: WalkedRoute, feet, target: RoutePoint): seq[string] =
  ## Prefer an endpoint with room for walking tolerance, retaining the first exact edge as fallback.
  var starts: seq[string]
  for key, point in graph.nodes:
    if localRouteLeg(feet, point): starts.add key
  starts.sort(proc(first, second: string): int =
    cmp(squaredDistance(graph.nodes[first], feet), squaredDistance(graph.nodes[second], feet)))
  var exhausted: HashSet[string]
  for start in starts:
    if start in exhausted: continue
    var
      queue = @[start]
      head = 0
      parent: Table[string, string]
    parent[start] = start
    while head < queue.len:
      let key = queue[head]
      inc head
      let point = graph.nodes[key]
      if localRouteLeg(point, target, 0.30):
        return travelledPath(parent, start, key)
      if result.len == 0 and localRouteLeg(point, target):
        result = travelledPath(parent, start, key)
      for neighbor in graph.edges.getOrDefault(key):
        if neighbor in graph.nodes and neighbor notin parent and neighbor notin exhausted:
          parent[neighbor] = key
          queue.add neighbor
    # The explored nodes cannot lead to a preferred endpoint. Reuse that
    # negative result while considering a different, reachable entry point.
    for key in queue: exhausted.incl key
