## Prove the requested L route on foot after laying the three-wide road.
import
  std/[json, math, options, strformat, strutils, tables],
  ./[exact_mine, farm_terrace, nav, slab_roads, types]
from ./mine_routes import parseRegionMap

proc roadBlocked*(task: var BotTask, reason: string) =
  ## Placement counts are progress only.
  task.finished = true
  task.ok = false
  task.message = &"Road incomplete after {task.roadPlaced} placements. {reason}"

proc unpavedGapNoShovel*(task: var BotTask, view: ActorView, p: BlockPos, groundY: int): bool =
  ## #187: fail fast on an unpaved dirt gap when no shovel is carried, instead of
  ## silently skipping every dirt tile until the deadline.
  if task.roadIsFarm: return false
  if findCarriedShovel(view) >= 0: return false
  task.roadBlocked(&"Unpaved gap at ({p.x}, {groundY}, {p.z}) — no shovel carried; craft a stone or iron shovel before building roads.")
  true

proc noteRoadNavFail*(task: var BotTask): bool =
  ## Count consecutive unreachable road cells; fail fast after six (#178).
  inc task.placeRetries
  if task.kind == tkBuildRoad and not task.roadIsFarm and task.placeRetries >= 6:
    let p = if task.roadIdx < task.roadCells.len: task.roadCells[task.roadIdx] else: task.roadCenter
    task.roadBlocked(&"Road route blocked near ({p.x}, {p.z}) after {task.placeRetries} consecutive unreachable cells.")
    return true
  false

proc nextStep(task: var BotTask) =
  let
    p = task.roadCells[task.roadIdx]
    opened = task.nav.openedDoors
  task.nav = initNav(p.x.float+0.5, -999.0, p.z.float+0.5, 0.3)
  task.nav.radius = 0.28
  task.nav.openedDoors = opened
  task.roadRetried = false
  task.roadSlabReads.setLen(0)
  task.roadSlabHeights.clear()
  task.pickupTicks = 0
  task.roadPhase = rdWalkRoad
  task.status = &"checking road at {p.x}, {p.z}"

proc beginRoadReview*(task: var BotTask) =
  ## Follow the same corner as buildRoadCells, never a shortcut between endpoints.
  var p = task.roadStart
  let dst = task.roadCenter
  if task.roadIdx < task.roadCells.len or p == dst or abs(dst.x-p.x)+abs(dst.z-p.z) > 256:
    task.roadBlocked("Route incomplete or outside the road length limit.")
    return
  task.finished = false
  task.roadCells = @[p]
  while p.x != dst.x:
    p.x += cmp(dst.x,p.x)
    task.roadCells.add p
  while p.z != dst.z:
    p.z += cmp(dst.z,p.z)
    task.roadCells.add p
  task.roadIdx = 0
  task.nextStep()

proc walkRoad*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Check the actual standing surface. A pathfinder arrival can be two blocks off in Y.
  let p = task.roadCells[task.roadIdx]
  if task.roadPhase in {rdShutRoadDoor,rdCheckRoadDoor}:
    let d = task.roadDoor.get()
    var req = %*{"x":d.x,"y":d.y,"z":d.z}
    if task.roadPhase == rdShutRoadDoor:
      req["action"] = %"closeDoor"
      query = some(BotQueryReq(kind:"interact",payload: $req))
    else: query = some(BotQueryReq(kind:"inspect",payload: $req))
  elif task.roadPhase == rdTrimRoad:
    task.alignTarget(view,input,query)
  elif task.roadPhase == rdRetryPath:
    let g = task.targetPos
    let req = %*{"action":"path","x":g.x,"y":g.y,"z":g.z}
    query = some(BotQueryReq(kind:"interact",payload: $req))
  elif task.roadPhase == rdReadRoad:
    if task.roadSlabReads.len > 0:
      let slab = task.roadSlabReads[0]
      query = some(BotQueryReq(kind:"inspect",payload: $(%*{"x":slab.x,"y":slab.y,"z":slab.z})))
    else:
      let y = floor(view.y).int
      query = some(BotQueryReq(kind:"region",payload: &"{p.x - 1},{y - 3},{p.z - 1},{p.x + 1},{y + 4},{p.z + 1}"))
  else:
    let reached = stepNav(view,task.nav,input,query)
    input.sprint = false
    if input.mine or task.nav.failed:
      input.mine = false
      task.roadBlocked(&"No safe walk to {p.x}, {p.z}.")
    elif reached and view.onGround:
      inc task.pickupTicks
      if task.pickupTicks >= 4:
        task.roadPhase = if task.roadDoor.isSome: rdShutRoadDoor else: rdReadRoad
    else:
      task.pickupTicks = 0

proc isPassableRoadFixture(name: string): bool =
  ## Road-side fixtures that never obstruct walking: torches, signs, plates,
  ## buttons, carpets and thin snow/cave air (#175).
  name in ["cave_air", "snow_layer", "torch", "wall_torch", "soul_torch",
    "soul_wall_torch", "redstone_torch", "redstone_wall_torch", "moss_carpet"] or
    name.endsWith("_carpet") or name.endsWith("_pressure_plate") or
    name.endsWith("_button") or name.endsWith("_sign")

proc roadDefect*(blocks: Table[BlockPos,string], p: BlockPos, alongX: bool,
                 obstacle: var BlockPos): string =
  ## Check a measured road cross-section. A pass along the middle alone misses
  ## the absent slab and the cobble shelf at the west shop.
  let
    dx = ord(not alongX)
    dz = ord(alongX)
  for lane in -1..1:
    let
      x = p.x+dx*lane
      z = p.z+dz*lane
    var y = p.y
    if lane != 0 and not blocks.getOrDefault((x,y,z)).roadTile:
      if blocks.getOrDefault((x,y+1,z)).roadTile: inc y
      elif blocks.getOrDefault((x,y-1,z)).roadTile: dec y
    let tile = blocks.getOrDefault((x,y,z))
    if tile == "dirt_path":
      # Softmax: two flat neighbors on the same lane, one raised tile.
      # Preserve sustained slopes and junctions with deliberate steps.
      for h in [y-1,y+1]:
        if blocks.getOrDefault((x-dz,h,z-dx)) == "dirt_path" and
            blocks.getOrDefault((x+dz,h,z+dx)) == "dirt_path":
          return &"Isolated change of grade at {x},{y},{z}."
    if not tile.roadTile and not blocks.getOrDefault((x,y+1,z)).endsWith("rail"):
      return &"Missing road tile at {x},{y},{z}."
    for h in countdown(y+3,y+1):
      let b = blocks.getOrDefault((x,h,z))
      if b in ["","air","snow"] or isPassableRoadFixture(b) or (h == y+1 and b.endsWith("rail")): continue
      obstacle = (x,h,z)
      return &"{b} obstructs the road at {x},{h},{z}."

proc readRoad*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Read back even a successful shovel action. Retry only a bare, supported gap once.
  if task.roadPhase == rdTrimRoad:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if kind == "inspect" and doc{"ok"}.getBool and doc{"block"}.getStr == "air":
      task.roadPhase = rdReadRoad
    else:
      task.roadBlocked(&"Could not clear {task.targetItem} at {task.targetPos}.")
    return
  if task.roadPhase == rdShutRoadDoor:
    task.roadPhase = rdCheckRoadDoor
    return
  if task.roadPhase == rdCheckRoadDoor:
    let
      d = task.roadDoor.get()
      p = task.roadCells[task.roadIdx]
      doc = (try: parseJson(reply) except CatchableError: newJObject())
      facing = doc{"facing"}.getStr()
    if not doc{"block"}.getStr().endsWith("_door") or doc{"open"}.getBool(true):
      task.roadBlocked(&"Door closure unverified at {d}.")
    elif not ((p.x == d.x and facing in ["north","south"]) or
        (p.z == d.z and facing in ["east","west"])):
      task.roadBlocked(&"Door faces across the route at {d}.")
    else:
      task.roadDoor = none(BlockPos)
      task.roadPhase = rdReadRoad
    return
  if task.roadPhase == rdRetryPath:
    task.roadPhase = rdReadRoad
    return
  if task.roadSlabReads.len > 0:
    let
      p = task.roadSlabReads[0]
      doc = (try: parseJson(reply) except CatchableError: newJObject())
      shape = doc{"slabType"}.getStr()
    if kind != "inspect" or not doc{"ok"}.getBool() or not doc{"block"}.getStr().endsWith("_slab") or
        shape notin ["top", "bottom", "double"]:
      task.roadBlocked(&"Unverified slab surface at {p}.")
      return
    task.roadSlabHeights[p] = if shape == "bottom": 0.5 else: 1.0
    task.roadSlabReads.delete(0)
    return
  let
    i = task.roadIdx
    p = task.roadCells[i]
    y = ceil(view.y).int
    blocks = parseRegionMap(reply)
    surface = blocks.getOrDefault((p.x,y - 1,p.z))
    feet = blocks.getOrDefault((p.x,y,p.z))
    door = feet.endsWith("_door") or feet.endsWith("_fence_gate")
  if kind != "region" or not view.onGround or floor(view.x).int != p.x or
      floor(view.z).int != p.z or ((i > 0 or task.roadReturn) and abs(view.y-task.roadHeight) > 1.1):
    task.roadBlocked(&"Missed the grade at {p.x}, {y}, {p.z}.")
    return
  if isGroundDirt(surface) and not door and not feet.endsWith("rail"):
    let ground = (p.x,y - 1,p.z)
    if not task.roadRetried and feet == "" and findCarriedShovel(view) >= 0 and
        isGroundDirt(blocks.getOrDefault((p.x,y - 2,p.z))) and not view.occupiedCrop(ground):
      task.targetPos = ground
      task.roadRetried = true
      task.roadPhase = rdRetryPath
    elif findCarriedShovel(view) < 0:
      task.roadBlocked(&"Unpaved gap at {ground} — no shovel carried; craft a stone or iron shovel before building roads.")
    else:
      task.roadBlocked(&"Unpaved gap at {ground}.")
    return
  if not (surface.roadTile or feet.endsWith("rail") or door):
    task.roadBlocked(&"Unverified road surface at {p.x}, {y - 1}, {p.z}.")
    return
  # A one-wide door and the extra step indoors are not outdoor paving.
  let
    a = task.roadStart
    b = task.roadCenter
    bend = abs(a.x-b.x)
    last = bend + abs(a.z-b.z)
  if not door and i <= last:
    for alongX in [true,false]:
      if alongX and (bend == 0 or i > bend): continue
      if not alongX and (bend == last or i < bend): continue
      var obstacle: BlockPos = (p.x,y-1,p.z)
      let defect = blocks.roadDefect((p.x,y-1,p.z),alongX,obstacle)
      if defect != "":
        let plant = blocks.getOrDefault(obstacle)
        if plant in ["vine","grass","tall_grass","short_grass","fern","large_fern","dead_bush"]:
          task.targetPos = obstacle
          task.targetItem = plant
          task.mineAttempted = false
          task.chopTicks = 0
          task.roadPhase = rdTrimRoad
        else:
          task.roadBlocked(defect)
        return
    let slab = checkSlabRoad(blocks, (p.x,y-1,p.z), a, b, task.roadSlabHeights)
    if slab.issue != "":
      task.roadBlocked(slab.issue)
      return
    if slab.inspect.len > 0:
      task.roadSlabReads = slab.inspect
      return
  if feet.endsWith("_door"):
    task.roadDoor = some((p.x,y,p.z))
  task.roadHeight = view.y
  if not task.roadReturn and i == task.roadCells.high:
    let
      prev = task.roadCells[i-1]
      dx = p.x-prev.x
      dz = p.z-prev.z
    var ahead = false
    for h in y - 1..y + 1:
      let b = blocks.getOrDefault((p.x+dx,h,p.z+dz))
      if b.endsWith("_door") or b.endsWith("_fence_gate"): ahead = true
    if (door or ahead) and i <= 257:
      task.roadCells.add (p.x+dx,y,p.z+dz)
    else:
      task.roadReturn = true
  if task.roadReturn and i == 0:
    task.finished = true
    task.ok = task.nav.openedDoors.len == 0 and task.roadDoor.isNone
    task.message = if task.ok: &"Walked the road both ways. {task.roadPlaced} placements."
      else: "Road crossed but a door remains unverified."
    return
  task.roadIdx += (if task.roadReturn: -1 else: 1)
  task.nextStep()
