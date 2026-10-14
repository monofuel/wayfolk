import
  std/tables,
  ../navigation

var terrain = Terrain(low: (0, -1, 0), high: (4, 7, 0))
terrain.blocks[(0, 0, 0)] = "grass_block"
for x in 1 .. 4:
  for y in 0 .. 3:
    terrain.blocks[(x, y, 0)] = "stone"
let start: RouteCell = (0, 1, 0)
doAssert planRoute(terrain, start, 4.5, 0.5, 0.15, 0).steps.len == 0
doAssert planRoute(terrain, start, 4.5, 0.5, 0.15, 1).steps.len == 0
let route = planRoute(terrain, start, 4.5, 0.5, 0.15, 2)
doAssert route.climb == 2
doAssert route.steps.len == 4
doAssert route.steps[^1].cell == (4, 4, 0)
doAssert (0, 1, 0) notin terrain.blocks
terrain.blocks[(0, 3, 0)] = "stone"
doAssert planRoute(terrain, start, 4.5, 0.5, 0.15, 3).steps.len == 0

terrain = Terrain(low: (-2, -1, -3), high: (4, 6, 3))
for x in -2 .. 4:
  for z in -3 .. 3:
    terrain.blocks[(x, 0, z)] = "stone"
for z in -1 .. 1:
  for y in 1 .. 4:
    terrain.blocks[(1, y, z)] = "stone"
let detour = planRoute(terrain, start, 3.5, 0.5, 0.15, 0)
doAssert detour.steps.len > 3
doAssert detour.steps[^1].cell == (3, 1, 0)
var wentAround = false
for step in detour.steps:
  if abs(step.cell.z) > 1: wentAround = true
doAssert wentAround
for z in -3 .. 3:
  terrain.blocks[(1, 0, z)] = "water"
doAssert planRoute(terrain, start, 3.5, 0.5, 0.15, 0).steps.len == 0

terrain = Terrain(low: (0, -1, 0), high: (4, 4, 0))
for x in 0 .. 4:
  terrain.blocks[(x, 0, 0)] = "stone"
terrain.blocks[(0, 2, 0)] = "spruce_sign"
terrain.blocks[(2, 1, 0)] = "spruce_wall_sign"
let signedRoute = planRoute(terrain, start, 4.5, 0.5, 0.15, 0)
doAssert signedRoute.climb == 0
doAssert signedRoute.steps.len == 4
doAssert signedRoute.steps[^1].cell == (4, 1, 0)
