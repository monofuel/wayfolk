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

for height in 1..3:
  terrain=Terrain(low:(0,-1,0),high:(4,5,0))
  for x in 0..4: terrain.blocks[(x,0,0)]="grass_block"
  for y in 1..height: terrain.blocks[(2,y,0)]="sugar_cane"
  let caneRoute=planRoute(terrain,start,4.5,0.5,0.15,0)
  doAssert caneRoute.steps.len==4
  for step in caneRoute.steps:
    doAssert step.cell.y==1 and step.clear.len==0,"cane is passable vegetation, never support or navigation clearing"
  doAssert terrain.blocks[(2,1,0)]=="sugar_cane"

for obstacle in ["oak_fence","cobblestone_wall","oak_fence_gate"]:
  terrain=Terrain(low:(0,-1,0),high:(4,5,2))
  for x in 0..4:
    for z in 0..2: terrain.blocks[(x,0,z)]="stone"
  terrain.blocks[(2,1,1)]=obstacle
  let around=planRoute(terrain,(0,1,1),4.5,1.5,0.15,0)
  doAssert around.steps.len>4,obstacle
  for step in around.steps:
    doAssert step.cell!=(2,2,1),obstacle
    doAssert step.cell.y==1,obstacle

terrain=Terrain(low:(0,-1,0),high:(8,4,3))
for x in 0..8:
  for z in 0..3: terrain.blocks[(x,0,z)]="grass_block"
for x in 0..8:
  terrain.blocks[(x,0,0)]="spruce_slab"
  terrain.preferred[(x,0,0)]=true
let reused=planRoute(terrain,(0,1,2),8.5,2.5,0.15,0)
var roadSteps=0
for step in reused.steps:
  if step.cell.z==0: inc roadSteps
doAssert roadSteps>=7,"the planner cut a parallel route instead of reusing the existing road"
