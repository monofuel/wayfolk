## Discover marked mine access and protect the way back at the point of excavation.

import
  std/[json, options, strformat, strutils, tables],
  ./[nav, types]

const
  YardRadius = 48
  SurfaceDepth = 12

proc blockedMine*(task: var BotTask, reason: string) =
  ## End a blocked excavation without reporting a delivery or losing carried drops.
  task.finished = true
  task.ok = false
  task.message = reason
  task.status = reason

proc contains*(bounds: BaseHull, x,z: int): bool =
  ## Include the protected perimeter itself when checking a target column.
  x in bounds.minX..bounds.maxX and z in bounds.minZ..bounds.maxZ

proc inYard*(task: BotTask, p: BlockPos): bool =
  ## Protect the surface around observed home even when no wall has been built yet.
  if task.mineHome.isNone: return false
  let home = task.mineHome.get()
  let inside = (abs(home.x-p.x) <= YardRadius and abs(home.z-p.z) <= YardRadius) or
    (task.mineHull.isSome and task.mineHull.get.contains(p.x,p.z))
  inside and (task.kind == tkEscapePit or p.y >= home.y - SurfaceDepth)

proc isShaftBuildingHazard*(name: string): bool =
  ## Treat masonry, portal frames, paths and farms as structures even below ground.
  (isBuildingBlock(name) and name notin ["torch", "wall_torch"]) or
    name in ["cobbled_deepslate", "obsidian", "nether_portal", "rail", "farmland",
      "wheat", "carrots", "potatoes", "beetroots", "sugar_cane", "dirt_path"] or
    name.endsWith("_rail") or name.endsWith("_bricks") or name.endsWith("_tiles")

proc isAirLike*(name: string): bool =
  ## Blocks that need no mining to walk through.
  name in ["", "air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern",
    "large_fern", "torch", "wall_torch", "glow_lichen", "rail"]

proc parseRegionMap*(reply: string): Table[BlockPos, string] =
  ## Parse a "x,y,z,block;..." region query reply into a coordinate table.
  if reply.startsWith("error:") or reply.len == 0: return
  for entry in reply.split(';'):
    let parts = entry.split(',')
    if parts.len == 4:
      try:
        result[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
      except ValueError:
        discard

proc insideRamp*(sign,p: BlockPos): bool =
  ## A wall marker may sit two blocks above a three-wide descending lane.
  ## Include the whole grade through a missing tread, not just the sign radius.
  let
    dx = abs(p.x-sign.x)
    dz = abs(p.z-sign.z)
    run = max(dx,dz)
    rise = abs(p.y-sign.y)
  min(dx,dz) <= 3 and abs(rise-run) <= 5

proc protectedTravel*(task: BotTask, p: BlockPos): bool =
  ## Reserve tread, support and jumping clearance also on the neighboring lanes.
  if task.mineSign.isSome and insideRamp(task.mineSign.get(),p): return true
  for steps in [task.mineRoute, task.mineWaypoints]:
    for step in steps:
      if step.x == p.x and step.z == p.z and p.y <= step.y+2: return true

proc bridgeAllowed*(task: BotTask, p: BlockPos): bool =
  ## Ordinary cavern bridging cannot reconstruct missing access without a survey.
  not task.inYard(p) and not task.protectedTravel(p)

proc protectedDig*(task: BotTask, p: BlockPos, name: string): bool =
  ## Check the actual hit, including occluders, against the yard and all saved stair supports.
  if task.inYard(p) or name in ["", "bedrock", "lava", "water"]: return true
  if isShaftBuildingHazard(name) and not (name == "obsidian" and name in task.mineBlocks and
      task.minePhase == mnMine and p == task.targetPos):
    return true
  task.protectedTravel(p)

proc signPattern*(task: BotTask): string =
  ## Continue the host's rotating page from the last observed coordinate.
  if task.candidates.len == 0: return "*_sign"
  let
    p = task.candidates[^1]
    cursor = &"{p.x},{p.y},{p.z}"
  $(%*{"pattern": "*_sign", "after": cursor})

proc readSignPage*(task: var BotTask, reply: string) =
  ## Accumulate unique signs until the server wraps to the first page.
  if not reply.startsWith("{"):
    task.blockedMine("Mine signs could not be checked.")
    return
  let doc = parseJson(reply)
  if not doc.hasKey("rows") or doc["rows"].kind != JArray:
    task.blockedMine("Mine sign scan missing rows.")
    return
  var wrapped = false
  for row in doc["rows"]:
    let p: BlockPos = (row["x"].getInt(), row["y"].getInt(), row["z"].getInt())
    if p in task.candidates:
      wrapped = true
      break
    task.candidates.add p
  if doc{"truncated"}.getBool() and not wrapped and doc["rows"].len > 0:
    return
  task.candidateIdx = 0
  if task.candidates.len == 0 and task.mineSign.isSome:
    task.blockedMine("The remembered mine marker is no longer visible.")
    return
  task.minePhase = if task.candidates.len == 0: mnScan else: mnReadMineSign

proc nearMineMarker*(sign: BlockPos, x,z: int): bool =
  ## The same horizontal opening can be approached from any of four diagonal quadrants.
  abs(sign.x-x) <= 4 and abs(sign.z-z) <= 4

proc mineLabel*(doc: JsonNode): bool =
  ## Read either side, excluding minecart stations and unrelated labels.
  for side in ["front", "back"]:
    if not doc.hasKey(side) or doc[side].kind != JArray: continue
    for line in doc[side]:
      let label = line.getStr().strip().toLowerAscii()
      if label in ["mine", "quarry", "mineshaft"] or label.endsWith(" mine") or label.startsWith("mine "):
        return true

proc readMineSign*(task: var BotTask, reply: string) =
  ## Recognize a mine marker on either face, excluding unrelated signs such as minecart stops.
  if not reply.startsWith("{") or task.candidateIdx >= task.candidates.len:
    task.blockedMine("Mine marker unavailable.")
    return
  if mineLabel(parseJson(reply)):
    let sp = task.candidates[task.candidateIdx]
    task.mineSign = some(sp)
    task.mineWaypoints.setLen(0)
    task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 2.5)
    task.minePhase = mnWalkShaft
    task.status = &"heading to signed mine entrance at ({sp.x}, {sp.y}, {sp.z})"
    return
  inc task.candidateIdx
  if task.candidateIdx >= task.candidates.len:
    if task.mineSign.isSome:
      task.blockedMine("The remembered mine marker is no longer visible.")
    else:
      task.minePhase = mnScan

proc transitionToSurfaceReturn*(task: var BotTask, view: ActorView, reason = "") =
  ## Climb back up saved shaft waypoints to the surface entrance, then deposit in a chest.
  if task.mineWaypoints.len > 0:
    let wp = task.mineWaypoints[^1]
    task.nav = initNav(wp.x.float64 + 0.5, wp.y.float64, wp.z.float64 + 0.5, 1.8)
    task.minePhase = mnReturnSurface
    task.chopTicks = 0
    task.status = if reason != "": reason else: &"climbing back up with {task.mineGained} {task.mineDropItem}"
  else:
    task.minePhase = mnFindChestOut
    task.status = &"depositing {task.mineGained} {task.mineDropItem}"

proc onLanding*(task: var BotTask, view: ActorView, y: float64): bool =
  ## Horizontal arrival can precede the first falling tick. Only record a grounded tread.
  if view.onGround and abs(view.y-y) <= 0.5:
    task.mineLandingTicks = 0
    return true
  inc task.mineLandingTicks
  if task.mineLandingTicks >= 12:
    if task.minePhase == mnWalkShaft:
      task.blockedMine(&"Stair landing Y={y} missed at {view.x},{view.y},{view.z}.")
    else:
      task.transitionToSurfaceReturn(view,"Missed signed stair landing.")

proc walkToShaft*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Approach the marked flight without replacing an unreachable entrance.
  if stepNav(view, task.nav, input, outQuery):
    if task.mineSign.isSome and task.mineWaypoints.len > 0:
      if not task.onLanding(view,task.nav.targetY): return
    task.minePhase = if task.mineWaypoints.len == 0: mnPickShaft else: mnShaftCheck
  elif task.nav.failed:
    if task.mineSign.isSome:
      task.blockedMine("The signed mine entrance is unreachable.")
      return
    if task.mineWaypoints.len > 0:
      # Couldn't reach the chosen mine entrance (e.g. riverbank cliff) — mark it skipped and search elsewhere!
      task.skippedTrees.add task.mineWaypoints[0]
      task.mineWaypoints.setLen(0)
    if view.inWater and task.mineShaftRetries < 6:
      const offsets = [(18, 0), (0, -22), (18, 18), (-36, 0), (0, 26), (24, -24)]
      let (ox, oz) = offsets[task.mineShaftRetries mod 6]
      inc task.mineShaftRetries
      task.nav = initNav(view.x + ox.float64, -999.0, view.z + oz.float64, 2.5)
      task.status = &"climbing out of water to find dry mine ground ({task.mineShaftRetries}/6)"
    else:
      task.minePhase = mnPickShaft
