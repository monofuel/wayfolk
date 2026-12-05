## Verify both lanes using retained road cells and newly observed surfaces.

import
  std/[options, sets, strutils, tables],
  ./road_records

type
  RoadWalkCell* = object
    x*, z*: int
    surface*: Option[SavedRoadTile]

  RoadStepPlan* = object
    steps*: seq[string]
    replan*: bool

proc protectedRoadSteps*(shared: openArray[SavedRoadTile]): HashSet[string] =
  ## A doubly laid step from an existing road must stay undisturbed.
  for tile in shared:
    if tile.double.get(false): result.incl tile.positionKey()

proc planRoadSteps*(nodes, shared: openArray[SavedRoadTile]): RoadStepPlan =
  ## Carry over existing steps and identify the foot of each one-block rise.
  let inherited = protectedRoadSteps(shared)
  var
    sharedCells: HashSet[string]
    surfaces: Table[tuple[x, z: int], SavedRoadTile]
  for tile in shared: sharedCells.incl tile.positionKey()
  for tile in nodes: surfaces[(tile.x, tile.z)] = tile
  for key in inherited: result.steps.add key
  for tile in nodes:
    let key = tile.positionKey()
    if not tile.`block`.endsWith("_slab") or tile.double.get(false) or key in inherited: continue
    for (dx, dz) in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
      let next = (tile.x + dx, tile.z + dz)
      if next notin surfaces or surfaces[next].y != tile.y + 1: continue
      if key in sharedCells:
        result.replan = true
        return
      result.steps.add key
      break

proc roadWalkCells*(centres, nodes: openArray[SavedRoadTile], dx, dz: int): seq[RoadWalkCell] =
  ## Preserve traversal order and retain each expected surface, including any gap.
  var surfaces: Table[tuple[x, z: int], SavedRoadTile]
  for tile in nodes: surfaces[(tile.x, tile.z)] = tile
  for centre in centres:
    for (ox, oz) in [(0, 0), (dx, 0), (0, dz), (dx, dz)]:
      let (x, z) = (centre.x + ox, centre.z + oz)
      let surface = if (x, z) in surfaces: some(surfaces[(x, z)]) else: none(SavedRoadTile)
      result.add RoadWalkCell(x: x, z: z, surface: surface)

proc roadWalkingHeight*(surface: SavedRoadTile, actual, slabType: string, waterlogged: bool): Option[float64] =
  ## Separate an observed dry bottom slab from a full height step.
  if actual != surface.`block` or actual.len == 0: return
  if not surface.`block`.endsWith("_slab"): return some(surface.y.float64 + 1.0)
  let double = surface.double.get(false)
  if waterlogged or slabType != (if double: "double" else: "bottom"): return
  some(surface.y.float64 + (if double: 1.0 else: 0.5))
