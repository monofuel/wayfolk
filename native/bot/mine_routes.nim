## Discover marked mine access and protect the way back at the point of excavation.

import
  std/[json, options, strformat, strutils],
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

proc inYard*(task: BotTask, p: BlockPos): bool =
  ## Protect the surface around observed home even when no wall has been built yet.
  if task.mineHome.isNone: return false
  let home = task.mineHome.get()
  abs(home.x - p.x) <= YardRadius and abs(home.z - p.z) <= YardRadius and
    p.y >= home.y - SurfaceDepth

proc isShaftBuildingHazard*(name: string): bool =
  ## Treat masonry, portal frames, paths and farms as structures even below ground.
  (isBuildingBlock(name) and name notin ["torch", "wall_torch"]) or
    name in ["cobbled_deepslate", "obsidian", "nether_portal", "rail", "farmland",
      "wheat", "carrots", "potatoes", "beetroots", "sugar_cane", "dirt_path"] or
    name.endsWith("_rail") or name.endsWith("_bricks") or name.endsWith("_tiles")

proc protectedDig*(task: BotTask, p: BlockPos, name: string): bool =
  ## Check the actual hit, including occluders, against the yard and all saved stair supports.
  if task.inYard(p) or name in ["", "bedrock", "lava", "water"]: return true
  if isShaftBuildingHazard(name) and not (name == "obsidian" and name in task.mineBlocks and
      task.minePhase == mnMine and p == task.targetPos):
    return true
  for step in task.mineRoute:
    if p.x == step.x and p.z == step.z and p.y < step.y: return true
  for step in task.mineWaypoints:
    if p.x == step.x and p.z == step.z and p.y < step.y: return true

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
