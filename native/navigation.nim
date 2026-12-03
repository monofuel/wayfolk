import
  std/[algorithm, heapqueue, math, options, strutils, tables]

type
  RouteCell* = tuple[x, y, z: int]
  Terrain* = object
    low*, high*: RouteCell
    blocks*: Table[RouteCell, string]
    preferred*: Table[RouteCell, bool]
    avoidSupport*: Option[RouteCell]
  RouteStep* = object
    cell*: RouteCell
    clear*: seq[RouteCell]
  Route* = object
    climb*: int
    steps*: seq[RouteStep]

const
  Directions = [(1, 0), (-1, 0), (0, 1), (0, -1)]
  MaxVisited = 32768
  MaxClimb = 3
  Plants = ["grass", "fern", "flower", "tulip", "orchid", "allium",
    "bluet", "daisy", "poppy", "dandelion", "sapling", "vine", "bush"]

proc clearable(name: string): bool =
  ## Identify vegetation a route may remove without digging terrain.
  if name == "grass_block": return false
  if "leaves" in name: return true
  for plant in Plants:
    if plant in name: return true

proc passable(name: string): bool =
  ## Identify air, snow layers and removable vegetation.
  name in ["", "air", "snow", "torch", "wall_torch", "wheat", "carrots", "potatoes", "beetroots", "sugar_cane"] or
    "_stem" in name or name.endsWith("_door") or name.endsWith("_sign") or clearable(name)

proc contains(terrain: Terrain, cell: RouteCell): bool =
  ## Keep route checks inside surveyed terrain, including support and headroom.
  cell.x in terrain.low.x .. terrain.high.x and
    cell.z in terrain.low.z .. terrain.high.z and
    cell.y in terrain.low.y + 1 .. terrain.high.y - 1

proc standable(terrain: Terrain, cell: RouteCell): bool =
  ## Require solid dry support and two passable body cells.
  let supportCell: RouteCell = (cell.x, cell.y - 1, cell.z)
  let support = terrain.blocks.getOrDefault(supportCell)
  terrain.contains(cell) and terrain.avoidSupport != some(supportCell) and not passable(support) and
    not support.endsWith("_fence") and not support.endsWith("_wall") and not support.endsWith("_fence_gate") and
    support notin ["water", "lava"] and
    passable(terrain.blocks.getOrDefault(cell)) and
    passable(terrain.blocks.getOrDefault((cell.x, cell.y + 1, cell.z)))

proc planRoute*(survey: Terrain, start: RouteCell, targetX, targetZ, radius: float,
    climbBlocks: int, targetY = NaN): Route =
  ## Find a supported route, trying a short starting pillar only if walking fails.
  if not survey.contains(start): return
  var terrain = survey
  for lift in 0 .. min(MaxClimb, max(0, climbBlocks)):
    if lift > 0:
      let fill: RouteCell = (start.x, start.y + lift - 1, start.z)
      let head: RouteCell = (start.x, start.y + lift + 1, start.z)
      if not passable(terrain.blocks.getOrDefault(fill)) or
          not passable(terrain.blocks.getOrDefault(head)):
        break
      terrain.blocks[fill] = "dirt"
    let origin: RouteCell = (start.x, start.y + lift, start.z)
    if not terrain.standable(origin): continue
    var
      queue = initHeapQueue[tuple[cost, order: int, cell: RouteCell]]()
      previous = initTable[RouteCell, RouteCell]()
      costs = initTable[RouteCell, int]()
      order = 0
      goal = origin
      found = false
    queue.push((0,order,origin))
    previous[origin] = origin
    costs[origin] = 0
    while queue.len > 0 and previous.len <= MaxVisited:
      let entry = queue.pop()
      let cell = entry.cell
      if entry.cost != costs[cell]: continue
      if hypot(cell.x.float + 0.5 - targetX, cell.z.float + 0.5 - targetZ) <= max(radius, 0.15) and
          (targetY.isNaN or abs(cell.y.float-targetY)<=0.2):
        goal = cell
        found = true
        break
      for direction in Directions:
        for dy in [0, 1, -1]:
          let next: RouteCell = (cell.x + direction[0], cell.y + dy, cell.z + direction[1])
          if terrain.standable(next) and
              (dy <= 0 or passable(terrain.blocks.getOrDefault((cell.x, cell.y + 2, cell.z)))):
            let cost=entry.cost+(if terrain.preferred.getOrDefault((next.x,next.y-1,next.z)):1 else:4)
            if next notin costs or cost<costs[next]:
              costs[next]=cost
              previous[next] = cell
              inc order
              queue.push((cost,order,next))
            break
    if not found: continue
    result.climb = lift
    while goal != origin:
      let prior = previous[goal]
      var step = RouteStep(cell: goal)
      for obstacle in [goal, (goal.x, goal.y + 1, goal.z),
          (prior.x, prior.y + 2, prior.z)]:
        if clearable(terrain.blocks.getOrDefault(obstacle)):
          step.clear.add(obstacle)
      result.steps.add(step)
      goal = prior
    result.steps.reverse()
    return
