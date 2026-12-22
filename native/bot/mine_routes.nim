## Discover marked mine access and protect the way back at the point of excavation.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  YardRadius = 48
  SurfaceDepth = 12
  MineLinkDirectDistance = 38.0
  MineLinkHop = 32.0
  MineLinkDepth = 8
  MineLandingSurveyDistance = 24.0

proc isLavaFluid*(name: string): bool =
  ## Recognize the lava fluids a miner must avoid.
  name in ["lava", "flowing_lava"]

proc isWaterFluid*(name: string): bool =
  ## Recognize the water fluids that cannot be dug.
  name in ["water", "flowing_water"]

proc isUnsafeFluid*(name: string): bool =
  ## Identify a fluid that must stay outside the planned excavation.
  isLavaFluid(name) or isWaterFluid(name)

proc pickBridgeItem*(view: ActorView): string =
  ## Pick a carried solid for a permitted cave bridge.
  for item in ["cobblestone", "cobbled_deepslate", "dirt", "andesite", "diorite", "granite", "tuff"]:
    if view.countCarried(item) > 0: return item
  ""

proc blockedMine*(task: var BotTask, reason: string) =
  ## End a blocked excavation without reporting a delivery or losing carried drops.
  task.finished = true
  task.ok = false
  task.message = reason
  task.status = reason

proc rotateMineDirSafely*(task: var BotTask, stairMode: bool, descendingTurn = false) =
  ## Rotate the mining direction 90 degrees, never reversing 180 into our own stairs (#101).
  let oldX = task.mineDirX
  task.mineDirX = -task.mineDirZ
  task.mineDirZ = oldX
  inc task.mineTurns
  if stairMode and (task.mineLastDirX != 0 or task.mineLastDirZ != 0) and
      (task.mineDirX, task.mineDirZ) == (-task.mineLastDirX, -task.mineLastDirZ):
    # A single 90-degree turn would point straight back up the flight we just cut.
    let secondX = task.mineDirX
    task.mineDirX = -task.mineDirZ
    task.mineDirZ = secondX
    inc task.mineTurns
  if descendingTurn and task.mineTurns < 4:
    # Give the descent a 2-block flat horizontal landing before resuming (#101).
    task.mineBypassSteps = max(task.mineBypassSteps, 2)

proc isStairSupportBlock*(task: BotTask, p: BlockPos): bool =
  ## True when p is the recorded support block below a saved mine waypoint (#101).
  for wp in task.mineWaypoints:
    if p == (wp.x, wp.y - 1, wp.z): return true
  false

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
    name.endsWith("_rail") or name.endsWith("_bricks") or name.endsWith("_tiles") or name.endsWith("_sign")

proc isAirLike*(name: string): bool =
  ## Blocks that need no mining to walk through.
  name in ["", "air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern",
    "large_fern", "torch", "wall_torch", "glow_lichen", "rail"]

proc signedClearance*(name: string): bool =
  ## Signs have no walking collision but remain protected from mining.
  isAirLike(name) or name.endsWith("_sign")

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

proc isNaturalMineRock*(name: string): bool =
  ## Natural unmined rock and ore safe to extend past the end of a signed mine flight (#118).
  ## Never matches player building blocks, planks, masonry, rails, fluids, or bedrock.
  name in ["stone", "andesite", "diorite", "granite", "deepslate", "tuff", "calcite",
    "dirt", "gravel", "coal_ore", "deepslate_coal_ore", "iron_ore", "deepslate_iron_ore",
    "copper_ore", "deepslate_copper_ore", "gold_ore", "deepslate_gold_ore",
    "redstone_ore", "deepslate_redstone_ore", "lapis_ore", "deepslate_lapis_ore",
    "diamond_ore", "deepslate_diamond_ore", "emerald_ore", "deepslate_emerald_ore"]

proc pastRampEnd*(task: BotTask, p: BlockPos): bool =
  ## True when p lies strictly ahead of the recorded bottom landing of a player-signed ramp.
  if task.mineRampEndPos.isNone: return false
  let
    e = task.mineRampEndPos.get()
    (dx, dz) = task.mineRampDir
  if dx == 0 and dz == 0: return false
  (p.x - e.x) * dx + (p.z - e.z) * dz > 0

proc canContinueSignedRamp*(task: BotTask, blocks: Table[BlockPos, string],
    curPos, nextPos: BlockPos): bool =
  ## Allow structured continuation past the bottom of an open marked flight ONLY when
  ## below the protected surface yard, past the sign halo, after walking a real flight,
  ## and facing pure natural unmined underground rock (#118).
  if task.mineSign.isNone or task.mineWaypoints.len < 3: return false
  if task.inYard(nextPos): return false
  let sign = task.mineSign.get()
  if abs(nextPos.x - sign.x) <= 2 and abs(nextPos.z - sign.z) <= 2: return false
  var sawRock = false
  for y in nextPos.y .. curPos.y + 2:
    let b = blocks.getOrDefault((nextPos.x, y, nextPos.z), "")
    if isAirLike(b): continue
    if not isNaturalMineRock(b): return false
    sawRock = true
  sawRock

proc structuredBranchStep*(task: var BotTask, curPos: BlockPos): bool =
  ## Drive a deliberate horizontal main gallery with perpendicular 6-block side branches
  ## spaced every 3 blocks (leaving 2-block solid pillars) at ore depth (#118).
  ## Returns true when the direction was updated by the structured branch planner.
  const
    BranchSpacing = 3
    BranchDepth = 6
  if task.mineBranchOrigin.isNone:
    task.mineBranchOrigin = some(curPos)
    task.mineBranchDir = (task.mineDirX, task.mineDirZ)
    task.mineBranchSide = 1
    task.mineBranchLen = 0
    task.mineBranchReturning = false
    return false
  let (mx, mz) = task.mineBranchDir
  if mx == 0 and mz == 0: return false
  let
    onMain = (task.mineDirX == mx and task.mineDirZ == mz)
    (sx, sz) = (-mz * task.mineBranchSide, mx * task.mineBranchSide)
  if onMain:
    let
      o = task.mineBranchOrigin.get()
      along = (curPos.x - o.x) * mx + (curPos.z - o.z) * mz
    if along > 0 and along mod BranchSpacing == 0:
      task.mineDirX = sx
      task.mineDirZ = sz
      task.mineBranchLen = 0
      task.mineBranchReturning = false
      return true
  elif not task.mineBranchReturning:
    inc task.mineBranchLen
    if task.mineBranchLen >= BranchDepth:
      task.mineDirX = -sx
      task.mineDirZ = -sz
      task.mineBranchReturning = true
      return true
  else:
    dec task.mineBranchLen
    if task.mineBranchLen <= 0:
      task.mineDirX = mx
      task.mineDirZ = mz
      task.mineBranchSide = -task.mineBranchSide
      task.mineBranchReturning = false
      return true
  false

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
  if task.mineSign.isSome and insideRamp(task.mineSign.get(),p) and not task.pastRampEnd(p):
    return true
  for steps in [task.mineRoute, task.mineWaypoints]:
    for step in steps:
      # Protect the 2-block solid floor/subfloor and 2-high walkway of every step without
      # blocking ceiling ore (step.y + 2) or deeper spiral flights 20+ blocks below (#118).
      if step.x == p.x and step.z == p.z and p.y in step.y - 2 .. step.y + 1: return true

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

proc reusableEntrance*(task: BotTask, p: BlockPos): bool =
  ## Two drops beside a torch can be yard damage. Require the actual
  ## mine marker inside the settlement, even when no new shaft is needed.
  if task.mineSign.isSome: return nearMineMarker(task.mineSign.get(),p.x,p.z)
  task.mineHome.isSome and not task.inYard(p)

proc entranceLabel(doc: JsonNode): bool =
  ## A hand-marked entrance takes precedence over a legacy Mine sign.
  for side in ["front","back"]:
    if doc{side}.isNil or doc[side].kind != JArray: continue
    var words: seq[string]
    for line in doc[side]: words.add line.getStr.toLowerAscii.splitWhitespace
    if words == @["mine","entrance"]: return true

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
  let doc = parseJson(reply)
  if not doc.entranceLabel:
    if task.fallbackMarker.isNone and doc.mineLabel:
      task.fallbackMarker = some(task.candidates[task.candidateIdx])
    inc task.candidateIdx
    if task.candidateIdx < task.candidates.len: return
  let selected = if task.candidateIdx < task.candidates.len:
      some(task.candidates[task.candidateIdx])
    else: task.fallbackMarker
  if selected.isSome:
    let sp = selected.get
    task.mineSign = some(sp)
    task.mineWaypoints.setLen(0)
    task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 2.5)
    task.minePhase = mnWalkShaft
    task.status = &"heading to signed mine entrance at ({sp.x}, {sp.y}, {sp.z})"
    return
  if task.mineSign.isSome:
    task.blockedMine("The remembered mine marker is no longer visible.")
  else:
    task.minePhase = mnScan

proc markedFlight*(task: BotTask, p: BlockPos): bool =
  ## Stay on the existing grade until the marked flight ends.
  task.mineSign.isSome and insideRamp(task.mineSign.get(),p) and not task.pastRampEnd(p)

proc nextReturnStep*(task: var BotTask) =
  ## A wide arrival radius can consume two adjacent steps without climbing either.
  let
    wp = task.mineWaypoints[^1]
    narrow = task.mineDropItem != "surface" and task.markedFlight(wp)
  task.nav = initNav(wp.x.float+0.5,wp.y.float,wp.z.float+0.5,if narrow: 0.4 else: 1.8)

proc returnDestination(task: BotTask): Option[BlockPos] =
  ## Prefer the dry settlement departure point over its approximate center.
  if task.mineReturnAnchor.isSome: task.mineReturnAnchor else: task.mineHome

proc transitionToSurfaceReturn*(task: var BotTask, view: ActorView, reason = "") =
  ## Climb back up saved shaft waypoints to the surface entrance, then deposit in a chest.
  if task.mineWaypoints.len > 0:
    let destination = task.returnDestination()
    if task.mineDropItem != "surface" and task.mineSign.isSome and destination.isSome and
        task.mineWaypoints[0] != destination.get():
      task.mineWaypoints.insert(destination.get(),0)
    task.nextReturnStep()
    task.minePhase = mnReturnSurface
    task.chopTicks = 0
    task.status = if reason != "": reason else: &"climbing back up with {task.mineGained} {task.mineDropItem}"
  else:
    task.minePhase = mnFindChestOut
    task.status = &"depositing {task.mineGained} {task.mineDropItem}"

proc retreatFloodedFlight*(task: var BotTask, view: ActorView): bool =
  ## Leave a signed flight on first water contact using the last grounded dry tread.
  if task.mineSign.isNone or task.mineAscending or task.mineDropItem == "surface" or
      task.minePhase notin {mnWalkShaft,mnShaftCheck,mnShaftDig,mnShaftStep,mnBranchScan}:
    return false
  if not (view.inWater or view.headInWater):
    if view.onGround and not view.inLava:
      task.mineLastDry = some((floor(view.x).int,floor(view.y).int,floor(view.z).int))
    return false
  if task.mineLastDry.isNone: return false
  let dry = task.mineLastDry.get()
  if task.minePhase == mnWalkShaft:
    # A proposed entrance is not a finished waypoint while we are still approaching it.
    task.mineWaypoints = @[dry]
  else:
    let recorded = task.mineWaypoints.find(dry)
    if recorded >= 0: task.mineWaypoints.setLen(recorded+1)
    else: task.mineWaypoints.add dry
  task.transitionToSurfaceReturn(view,"Water entered the mine route. Returning along the last dry tread.")
  true

proc recordMineDepth*(task: var BotTask, view: ActorView) =
  ## Track the deepest actually grounded underground block visited during this mining job (#118).
  if not view.onGround: return
  let p: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
  if not task.mineDeepestGrounded or p.y < task.mineDeepestPos.y:
    task.mineDeepestPos = p
    task.mineDeepestGrounded = true

proc depthSummary*(task: BotTask, view: ActorView): string =
  ## Append observed grounded deepest tread and return position for honest #118 attribution.
  if not task.mineDeepestGrounded: return ""
  let
    d = task.mineDeepestPos
    rx = floor(view.x).int
    ry = floor(view.y).int
    rz = floor(view.z).int
  &" [deepest={d.x},{d.y},{d.z} onGround=true; return={rx},{ry},{rz} onGround={view.onGround}]"

proc onSignedTread*(view: ActorView, p: BlockPos): bool =
  ## Accept the surveyed dry cell once the actor is physically grounded on it.
  view.onGround and not (view.inWater or view.headInWater or view.inLava) and
    floor(view.x).int == p.x and floor(view.z).int == p.z and abs(view.y-p.y.float64) <= 0.5

proc onLanding*(task: var BotTask, view: ActorView, y: float64): bool =
  ## Horizontal arrival can precede the first falling tick. Only record a grounded tread.
  if view.onGround and abs(view.y-y) <= 0.5:
    task.mineLandingTicks = 0
    return true
  inc task.mineLandingTicks
  let settleTicks = if abs(view.y-y) <= 0.5 and not view.inWater: 24 else: 12
  if task.mineLandingTicks >= settleTicks:
    if task.minePhase == mnWalkShaft:
      task.blockedMine(&"Stair landing Y={y} missed at {view.x},{view.y},{view.z}.")
    else:
      let target = task.mineNextPos
      task.transitionToSurfaceReturn(view, &"Missed signed stair landing at {target} from {view.x:.2f},{view.y:.2f},{view.z:.2f}.")

proc walkDryMineLink(view: ActorView, nav: var NavState, lowestY: int,
    input: var ActorInput, outQuery: var Option[BotQueryReq]): bool =
  ## Follow a surveyed dry path toward the mine entrance, its landing, or the base.
  if view.y < lowestY.float or view.inWater or view.headInWater or view.inLava:
    nav.failed = true
    return false
  for index, point in nav.waypoints:
    if point.water or point.y < lowestY.float or
        (index > 0 and nav.waypoints[index - 1].y - point.y > 2.001):
      nav.failed = true
      return false
  nav.arrivalY = 1.2
  let arrived = stepNav(view, nav, input, outQuery)
  let centering = view.onGround and nav.waypoints.len > 0 and
    floor(view.x) == floor(nav.targetX) and floor(view.z) == floor(nav.targetZ) and
    floor(nav.waypoints[^1].x) == floor(nav.targetX) and floor(nav.waypoints[^1].z) == floor(nav.targetZ) and
    abs(view.y - nav.waypoints[^1].y) <= 0.5
  if not nav.completePath or (nav.waypointIdx >= nav.waypoints.len and not centering):
    # A partial path, including its last point, supplies no onward walking evidence.
    input.forward = 0
    input.strafe = 0
    input.jump = false
    input.sprint = false
    if not arrived and not nav.failed and not nav.waitingPath and outQuery.isNone:
      let target = %*{"x": nav.targetX, "targetY": nav.targetY, "z": nav.targetZ,
        "radius": clamp(nav.radius, 0.5, 4.0)}
      nav.waitingPath = true
      outQuery = some(BotQueryReq(kind: "path", payload: $target))
  arrived and view.onGround

proc walkToShaft*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Approach the marked flight without replacing an unreachable entrance.
  ## Use dry links between the base and a distant signed entrance (#118, #132).
  if task.mineSign.isSome:
    let
      goal = if task.mineWaypoints.len > 0: task.mineWaypoints[0] else: task.mineSign.get()
      gx = goal.x.float64 + 0.5
      gz = goal.z.float64 + 0.5
      finalRadius = if task.mineWaypoints.len > 0: 0.35 else: 2.5
      distGoal = dist2(view.x, view.z, gx, gz)
      lowestY = min(goal.y, task.mineHome.get(goal).y) - MineLinkDepth
      surveyDistance = if abs(view.y - goal.y.float) <= MineLinkDepth.float: MineLandingSurveyDistance else: 10.0
    if task.mineWaypoints.len == 0 and distGoal <= surveyDistance and view.onGround and
        view.y >= lowestY.float and view.y <= goal.y.float + 12 and
        not (view.inWater or view.headInWater or view.inLava):
      # The sign identifies the flight. Its own column can be on a wall or above
      # an undercut; survey the actual supported landing before approaching it.
      task.minePhase = mnPickShaft
      return
    if distGoal > MineLinkDirectDistance and dist2(task.nav.targetX, task.nav.targetZ, gx, gz) < 2.0:
      let
        hopX = view.x + (gx - view.x) / distGoal * MineLinkHop
        hopZ = view.z + (gz - view.z) / distGoal * MineLinkHop
      task.nav = initNav(hopX, view.y, hopZ, 4.0)
    if walkDryMineLink(view, task.nav, lowestY, input, outQuery):
      let atGoalTarget = dist2(task.nav.targetX, task.nav.targetZ, gx, gz) < 2.0
      if not atGoalTarget:
        if distGoal > MineLinkDirectDistance:
          let
            hopX = view.x + (gx - view.x) / distGoal * MineLinkHop
            hopZ = view.z + (gz - view.z) / distGoal * MineLinkHop
          task.nav = initNav(hopX, view.y, hopZ, 4.0)
        else:
          task.nav = initNav(gx, goal.y.float64, gz, finalRadius)
          if task.mineWaypoints.len > 0: task.nav.radius = finalRadius
        return
      if task.mineWaypoints.len > 0:
        if not task.onLanding(view, task.nav.targetY): return
      task.mineShaftRetries = 0
      task.minePhase = if task.mineWaypoints.len == 0: mnPickShaft else: mnShaftCheck
      return
    elif task.nav.failed:
      if task.mineShaftRetries < 6 and
          view.y >= lowestY.float and not (view.inWater or view.headInWater or view.inLava):
        if task.mineWaypoints.len > 0 and task.mineShaftRetries mod 2 != 0:
          # A staircase can look intact from above yet be inaccessible from this
          # side. Try another tread after giving the dry approach a detour.
          task.skippedTrees.add task.mineWaypoints[0]
          task.mineWaypoints.setLen(0)
          inc task.mineShaftRetries
          task.minePhase = mnPickShaft
          task.status = "surveying another signed mine landing"
          outQuery.reset()
          return
        # Perimeter walls can block a direct chord; detour laterally toward gates before retrying the sign.
        const detours = [(0, -16), (-16, -12), (0, 16), (-16, 12), (16, -12), (16, 12)]
        let (ox, oz) = detours[task.mineShaftRetries]
        inc task.mineShaftRetries
        task.nav = initNav(view.x + ox.float64, view.y, view.z + oz.float64, 4.0)
        task.status = &"routing around perimeter to signed mine ({task.mineShaftRetries}/6)"
        return
      task.blockedMine("The signed mine entrance is unreachable.")
    return
  if stepNav(view, task.nav, input, outQuery):
    task.minePhase = if task.mineWaypoints.len == 0: mnPickShaft else: mnShaftCheck
  elif task.nav.failed:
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

proc walkBack*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Retrace the marked grade without abandoning a missed tread.
  if task.mineWaypoints.len == 0:
    if floor(view.y).int < 56:
      task.blockedMine("The return route ended underground. No new shaft was dug.")
      return
    task.minePhase = mnFindChestOut
    return
  if view.headInWater or (not view.onGround and view.vy < 0.05): input.jump = true
  let destination = task.returnDestination()
  let surfaceHomeLeg = task.mineSign.isSome and task.mineDropItem != "surface" and
    task.mineWaypoints.len == 1 and destination.isSome and task.mineWaypoints[0] == destination.get()
  let lowestY = if surfaceHomeLeg: destination.get().y - MineLinkDepth else: 0
  let narrowTread = not surfaceHomeLeg and task.nav.radius < 1.0
  if narrowTread:
    # Generic navigation accepts a nearby height. A signed tread is reached
    # only after the miner settles onto the actual recorded floor.
    task.nav.arrivalY = 0.5
  if surfaceHomeLeg:
    let
      h = destination.get()
      hx = h.x.float64 + 0.5
      hz = h.z.float64 + 0.5
      dHome = dist2(view.x, view.z, hx, hz)
    if dHome > MineLinkDirectDistance and dist2(task.nav.targetX, task.nav.targetZ, hx, hz) < 2.0:
      let
        hopX = view.x + (hx - view.x) / dHome * MineLinkHop
        hopZ = view.z + (hz - view.z) / dHome * MineLinkHop
      task.nav = initNav(hopX, view.y, hopZ, 4.0)
  let reachedBase = surfaceHomeLeg and view.onGround and not (view.inWater or view.headInWater or view.inLava) and
    dist2(view.x, view.z, destination.get().x.float + 0.5, destination.get().z.float + 0.5) <= 2.5 and
    view.y - destination.get().y.float in 0.0..2.1
  # A dry, grounded landing slightly above the departure cell is already back
  # in the settlement. Do not route out again just to descend onto that cell.
  let arrived = if reachedBase:
    true
  elif surfaceHomeLeg:
    walkDryMineLink(view, task.nav, lowestY, input, outQuery)
  elif narrowTread and view.onSignedTread(task.mineWaypoints[^1]):
    true
  else: stepNav(view, task.nav, input, outQuery)
  if arrived:
    if surfaceHomeLeg and not reachedBase:
      let
        h = destination.get()
        hx = h.x.float64 + 0.5
        hz = h.z.float64 + 0.5
        dHome = dist2(view.x, view.z, hx, hz)
      if dist2(task.nav.targetX, task.nav.targetZ, hx, hz) >= 2.0:
        if dHome > MineLinkDirectDistance:
          let
            hopX = view.x + (hx - view.x) / dHome * MineLinkHop
            hopZ = view.z + (hz - view.z) / dHome * MineLinkHop
          task.nav = initNav(hopX, view.y, hopZ, 4.0)
        else:
          task.nav = initNav(hx, h.y.float64, hz, 2.5)
        return
    if narrowTread and not view.onSignedTread(task.mineWaypoints[^1]): return
    task.chopTicks = 0
  elif task.nav.failed:
    if surfaceHomeLeg and task.mineShaftRetries < 6 and
        view.y >= lowestY.float and not (view.inWater or view.headInWater or view.inLava):
      # Surface return from a distant signed mine can cross a perimeter wall; detour laterally toward gates (#118).
      const detours = [(0, 16), (16, 12), (0, -16), (16, -12), (-16, 12), (-16, -12)]
      let (ox, oz) = detours[task.mineShaftRetries]
      inc task.mineShaftRetries
      task.nav = initNav(view.x + ox.float64, view.y, view.z + oz.float64, 4.0)
      task.status = &"routing around perimeter back to base ({task.mineShaftRetries}/6)"
      return
    if surfaceHomeLeg:
      if task.mineReturnAnchor.isSome and task.mineHome.isSome and task.mineHome != destination and
          view.y >= lowestY.float and not (view.inWater or view.headInWater or view.inLava):
        # The departure area can lose a dry connection during the expedition.
        # Try the configured base arrival once, under the same dry-path checks.
        task.mineReturnAnchor.reset()
        task.mineWaypoints[0] = task.mineHome.get()
        task.mineShaftRetries = 0
        task.nextReturnStep()
        task.status = "surveying the route to base home"
        outQuery.reset()
        return
      task.blockedMine("No surveyed dry walk back to the base. No new shaft was dug.")
      return
    inc task.chopTicks
    if task.mineWaypoints.len <= 1 or task.chopTicks >= 3:
      task.blockedMine("The return stairs are obstructed. No new shaft was dug.")
      return
    if task.nav.radius < 1.0:
      # Retry transient stair-step stall cleanly on the same tread before failing (#118).
      task.nextReturnStep()
      return
  else: return
  discard task.mineWaypoints.pop()
  if task.mineWaypoints.len > 0: task.nextReturnStep()

const MiningRecoveryReserve* = 4
const MiningRecoveryItems* = ["dirt", "cobblestone", "cobbled_deepslate", "spruce_planks", "oak_planks",
  "birch_planks", "dark_oak_planks", "andesite", "diorite", "granite"]

proc countMiningRecoveryBlocks*(view: ActorView): int =
  for item in MiningRecoveryItems: result += view.countCarried(item)

proc checkMiningReturnSupplies*(view: ActorView, minTier: int, requireBlocks: bool): tuple[ok: bool, reason: string] =
  ## Verify pickaxe, lighting, and (for deep signed-mine descents) recovery blocks before descending (#132).
  if view.findPickaxeOfTier(minTier) < 0 and view.findBestPickaxe() < 0:
    return (false, "Missing usable pickaxe before descending.")
  let torches = view.countCarried("torch")
  let fuel = view.countCarried("coal") + view.countCarried("charcoal")
  let sticks = view.countCarried("stick")
  if torches < 2 and not (fuel >= 1 and sticks >= 1):
    return (false, "Check base chests for torches or craft torches before mining.")
  if requireBlocks and view.countMiningRecoveryBlocks() < MiningRecoveryReserve:
    return (false, "Check base chests for cobblestone or dirt recovery blocks before mining.")
  (true, "")

proc verifyReturnStepWalkable*(blocks: Table[BlockPos, string], fromPos, prevPos: BlockPos): tuple[ok: bool, reason: string] =
  ## Confirm the immediate step back along the recorded return route still has solid footing,
  ## 2-high headroom (+ jump clearance on 1-block rise), and no fluid hazard (#132).
  let dx = abs(fromPos.x - prevPos.x)
  let dz = abs(fromPos.z - prevPos.z)
  let dy = prevPos.y - fromPos.y
  if dx + dz > 2 or abs(dy) > 1:
    return (false, &"Displaced off recorded return step ({prevPos.x},{prevPos.y},{prevPos.z}) to ({fromPos.x},{fromPos.y},{fromPos.z}).")
  let floorBlk = blocks.getOrDefault((prevPos.x, prevPos.y - 1, prevPos.z))
  if signedClearance(floorBlk) or isUnsafeFluid(floorBlk):
    return (false, &"Return tread at ({prevPos.x},{prevPos.y},{prevPos.z}) lost solid floor support ({floorBlk}).")
  for p in [prevPos, (prevPos.x, prevPos.y + 1, prevPos.z)]:
    let b = blocks.getOrDefault(p)
    if b in ["lava", "flowing_lava", "water", "flowing_water"]:
      return (false, &"Fluid hazard ({b}) entered return route at ({p.x},{p.y},{p.z}).")
    if not signedClearance(b) and b != "ladder":
      return (false, &"Return route obstructed by {b} at ({p.x},{p.y},{p.z}).")
  if dy == 1:
    let jumpHead = blocks.getOrDefault((fromPos.x, fromPos.y + 2, fromPos.z))
    if not signedClearance(jumpHead) and jumpHead != "ladder":
      return (false, &"Return jump headroom obstructed by {jumpHead} at ({fromPos.x},{fromPos.y + 2},{fromPos.z}).")
  (true, "")
