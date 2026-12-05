## Plan two-wide roads using observed, supported columns and existing road surfaces.

import
  std/[options, sets, strutils, tables],
  ../navigation

type
  RoadTile* = object
    x*, y*, z*: int
    `block`*, actual*: string
    double*, sharedBottom*, preferred*: bool

  WideRoadSurvey* = object
    low*, high*: RouteCell
    surfaces*: Table[tuple[x, z: int], RoadTile]

  WideRoadPlan* = object
    route*, shoulder*: seq[RoadTile]
    dx*, dz*, cost*: int

  WideRoadChoice* = object
    plan*: Option[WideRoadPlan]
    blocked*: string

proc position(tile: RoadTile): RouteCell =
  ## Address one physical road surface at its exact elevation.
  (tile.x, tile.y, tile.z)

proc square(survey: WideRoadSurvey, x, z, dx, dz: int, blocked: var string): seq[RoadTile] =
  ## Reject a missing column or a step that would require changing another road.
  for (ox, oz) in [(0, 0), (dx, 0), (0, dz), (dx, dz)]:
    let key = (x + ox, z + oz)
    if key notin survey.surfaces:
      blocked = $key[0] & "," & $key[1]
      return @[]
    result.add survey.surfaces[key]
  for lower in result:
    if lower.`block`.endsWith("_slab") and not lower.double and lower.sharedBottom:
      for upper in result:
        if upper.y == lower.y + 1 and abs(upper.x - lower.x) + abs(upper.z - lower.z) == 1:
          return @[]

proc consider(survey: WideRoadSurvey, centers: openArray[RouteCell], dx, dz: int): WideRoadChoice =
  ## Count exact edits and return each distinct center and shoulder tile in travel order.
  var
    plan = WideRoadPlan(dx: dx, dz: dz, cost: centers.len)
    tiles: seq[RoadTile]
    visited, onCenter: HashSet[RouteCell]
  for center in centers:
    let quad = survey.square(center.x, center.z, dx, dz, result.blocked)
    if quad.len == 0: return
    plan.route.add quad[0]
    onCenter.incl quad[0].position
    for tile in quad:
      if tile.position in visited: continue
      visited.incl tile.position
      tiles.add tile
      if tile.actual != tile.`block`: plan.cost += 2
  for tile in tiles:
    if tile.position notin onCenter: plan.shoulder.add tile
  result.plan = some(plan)

proc wideRoadChoice*(survey: WideRoadSurvey, source, target: RouteCell,
    original: openArray[RouteCell], dx, dz: int, reroute: bool): WideRoadChoice =
  ## Try one alignment or detour using the established survey size and route step limits.
  if not reroute: return survey.consider(original, dx, dz)
  let height = survey.high.y - survey.low.y + 1
  if height notin 1..16: return
  var
    terrain = Terrain(low: survey.low, high: survey.high)
    blocked: string
  for x in survey.low.x..survey.high.x:
    for z in survey.low.z..survey.high.z:
      let key = (x, z)
      if key in survey.surfaces and (key in [(source.x, source.z), (target.x, target.z)] or
          survey.square(x, z, dx, dz, blocked).len > 0):
        let ground = survey.surfaces[key]
        terrain.blocks[ground.position] = ground.`block`
        if ground.preferred: terrain.preferred[ground.position] = true
      else:
        for y in survey.low.y + 1..survey.high.y: terrain.blocks[(x, y, z)] = "bedrock"
  let path = planRoute(terrain, source, target.x.float + 0.5, target.z.float + 0.5, 0.2, 0)
  if path.steps.len notin 1..128: return
  var centers: seq[RouteCell]
  for step in path.steps:
    if (step.cell.x, step.cell.z) != (target.x, target.z): centers.add step.cell
  survey.consider(centers, dx, dz)
