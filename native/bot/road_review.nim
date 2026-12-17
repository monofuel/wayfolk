## Prove the requested L route on foot after laying the three-wide road.
import
  std/[json, math, options, strformat, strutils, tables],
  ./[farm_terrace, nav, types]
from ./mine_routes import parseRegionMap

proc roadBlocked*(task: var BotTask, reason: string) =
  ## Placement counts are progress only.
  task.finished = true
  task.ok = false
  task.message = &"Road incomplete after {task.roadPlaced} placements. {reason}"

proc nextStep(task: var BotTask) =
  let
    p = task.roadCells[task.roadIdx]
    opened = task.nav.openedDoors
  task.nav = initNav(p.x.float+0.5, -999.0, p.z.float+0.5, 0.3)
  task.nav.radius = 0.28
  task.nav.openedDoors = opened
  task.roadRetried = false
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
  if task.roadPhase == rdRetryPath:
    let g = task.targetPos
    let req = %*{"action":"path","x":g.x,"y":g.y,"z":g.z}
    query = some(BotQueryReq(kind:"interact",payload: $req))
  elif task.roadPhase == rdReadRoad:
    let y = floor(view.y).int
    query = some(BotQueryReq(kind:"region",payload: &"{p.x - 1},{y - 3},{p.z - 1},{p.x + 1},{y + 3},{p.z + 1}"))
  else:
    let reached = stepNav(view,task.nav,input,query)
    if input.mine or task.nav.failed:
      input.mine = false
      task.roadBlocked(&"No safe walk to {p.x}, {p.z}.")
    elif reached and view.onGround:
      task.roadPhase = rdReadRoad

proc readRoad*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Read back even a successful shovel action. Retry only a bare, supported gap once.
  if task.roadPhase == rdRetryPath:
    task.roadPhase = rdReadRoad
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
    else:
      task.roadBlocked(&"Unpaved gap at {ground}.")
    return
  if surface notin ["cobblestone","cobbled_deepslate","dirt_path","stone_bricks","gravel","bricks"] and
      not (surface.endsWith("_slab") or surface.endsWith("_stairs") or
        surface.endsWith("_planks") or feet.endsWith("rail") or door):
    task.roadBlocked(&"Unverified road surface at {p.x}, {y - 1}, {p.z}.")
    return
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
    task.ok = task.nav.openedDoors.len == 0
    task.message = if task.ok: &"Walked the road both ways. {task.roadPlaced} placements."
      else: "Road crossed but a door remains unverified."
    return
  task.roadIdx += (if task.roadReturn: -1 else: 1)
  task.nextStep()
