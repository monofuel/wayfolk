## Survival walking, aiming, and Minecraft path-following controller.

import
  std/[json, math, options, strformat, strutils],
  ./types

const
  EyeHeight* = 1.62
  RepathInterval = 30
  MaxStuckTicks = 60
  DoorCloseMinDist = 1.15
  DoorCloseMaxDist = 3.6
  DoorCloseExpireTicks = 120
  MaxTrackedDoors = 2
  TriggerCooldownTicks = 24
  DoorCloseAimOffsets* = [
    (0.08, 0.50, 0.50), (0.92, 0.50, 0.50), (0.50, 0.50, 0.08),
    (0.50, 0.50, 0.92), (0.50, 0.50, 0.50)
  ]
  TrapdoorAimOffsets* = [
    (0.08, 0.50, 0.50), (0.92, 0.50, 0.50), (0.50, 0.50, 0.08),
    (0.50, 0.50, 0.92), (0.50, 0.08, 0.50), (0.50, 0.92, 0.50),
    (0.50, 0.50, 0.50)
  ]
  TriggerAimOffsets = [
    (0.50, 0.50, 0.50), (0.06, 0.50, 0.50), (0.94, 0.50, 0.50),
    (0.50, 0.50, 0.06), (0.50, 0.50, 0.94), (0.50, 0.06, 0.50),
    (0.50, 0.94, 0.50)
  ]

proc isInteractiveDoorOrGate*(blockName: string): bool =
  ## True for wooden doors and fence gates that open and close via right-click.
  (blockName.endsWith("_door") and blockName != "iron_door") or blockName.endsWith("_fence_gate")

proc isWoodenTrapdoor*(blockName: string): bool =
  ## True for wooden trapdoors that open and close via right-click.
  blockName.endsWith("_trapdoor") and blockName != "iron_trapdoor"

proc isIronPassage*(blockName: string): bool =
  ## True for iron doors and iron trapdoors that require a redstone trigger.
  blockName == "iron_door" or blockName == "iron_trapdoor"

proc hasAdjacentPressurePlate*(view: ActorView, pos: BlockPos): bool =
  ## True when a pressure plate sits directly beside `pos` so manual closing would risk re-opening it.
  for pp in view.nearPressurePlates:
    if abs(pp.x - pos.x) <= 1 and abs(pp.z - pos.z) <= 1 and abs(pp.y - pos.y) <= 1:
      return true
  false

proc rememberOpenedDoor(view: ActorView, nav: var NavState, pos: BlockPos,
    isTrapdoor = false, isCeiling = false) =
  ## Track up to two opened wooden doors, gates, or trapdoors (for double doors) unless plate-controlled.
  if hasAdjacentPressurePlate(view, pos):
    return
  for i in 0 ..< nav.openedDoors.len:
    if nav.openedDoors[i].pos.x == pos.x and nav.openedDoors[i].pos.z == pos.z and
        abs(nav.openedDoors[i].pos.y - pos.y) <= 1:
      nav.openedDoors[i].openedTick = view.tick
      return
  if nav.openedDoors.len >= MaxTrackedDoors:
    nav.openedDoors.delete(0)
  # Against the far edge of a closed leaf the actor's center can already be
  # beyond the door midpoint. Use the entry heading for this narrow case.
  let
    cx = pos.x.float64 + 0.5
    cz = pos.z.float64 + 0.5
    pressed = not isTrapdoor and isInteractiveDoorOrGate(view.lookBlock) and
      dist2(view.x, view.z, cx, cz) < 0.8
    heading = degToRad(view.yaw.float64)
  nav.openedDoors.add OpenedDoor(
    pos: pos,
    startX: if pressed: cx + sin(heading) else: view.x,
    startZ: if pressed: cz - cos(heading) else: view.z,
    woodenDoor: not isTrapdoor and isInteractiveDoorOrGate(view.lookBlock),
    gateBlock: if view.lookBlock.endsWith("_fence_gate"): view.lookBlock else: "",
    openedTick: view.tick,
    isTrapdoor: isTrapdoor,
    isCeiling: isCeiling
  )

proc aimAt*(view: ActorView, x, y, z: float64, input: var ActorInput) =
  ## Aim the actor's eyes directly at a world coordinate.
  let
    dx = x - view.x
    dy = y - (view.y + EyeHeight)
    dz = z - view.z
    horiz = sqrt(dx * dx + dz * dz)
  input.yaw = radToDeg(arctan2(-dx, dz)).float32
  input.pitch = clamp(-radToDeg(arctan2(dy, max(horiz, 1e-6))), -90.0, 90.0).float32

proc requestCloseDoor*(view: ActorView, pos: BlockPos, input: var ActorInput,
    outQuery: var Option[BotQueryReq]): bool =
  ## Close only the surveyed leaf, without toggling it if another task beat us.
  let x = pos.x.float64 + 0.5
  let z = pos.z.float64 + 0.5
  if view.hasAdjacentPressurePlate(pos) or dist2(view.x, view.z, x, z) < 0.9:
    return false
  for player in view.players:
    if abs(player.y - pos.y.float64) <= 2 and dist2(player.x, player.z, x, z) < 1.5:
      return false
  aimAt(view, x, pos.y.float64 + 0.5, z, input)
  let req = %*{"action": "closeDoor", "x": pos.x, "y": pos.y, "z": pos.z}
  outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
  true

proc aimToCloseGate*(view: ActorView, p: BlockPos, name: string, attempt: int,
    input: var ActorInput): bool =
  ## An open leaf may be seen from a corner of its outline, or above a sill.
  ## Wait for the host's latest ray before handing the hit to the survival bridge.
  const faces = [(0.50,0.50,0.50), (0.50,0.78,0.50), (0.35,0.66,0.50),
    (0.65,0.66,0.50), (0.50,0.66,0.35), (0.50,0.66,0.65)]
  let (x,y,z) = faces[min(faces.high, attempt div 3)]
  if view.hasLook and view.look == p and view.lookBlock == name:
    input.yaw = view.yaw
    input.pitch = view.pitch
    return true
  aimAt(view, p.x.float+x, p.y.float+y, p.z.float+z, input)

proc closeGateRequest*(p: BlockPos, name: string): string =
  $(%*{"action": "setGate", "x": p.x, "y": p.y, "z": p.z, "block": name, "open": false})

proc verifiedClosedGate*(doc: JsonNode, name: string): bool =
  doc{"ok"}.getBool() and doc{"block"}.getStr() == name and not doc{"open"}.getBool(true)

proc verifiedClosed(doc: JsonNode): bool =
  ## Require a closed wooden door in the post-interaction block state.
  let name = doc{"block"}.getStr()
  doc{"ok"}.getBool() and name.endsWith("_door") and name != "iron_door" and
    not doc{"open"}.getBool(true)

proc verifiedClosed*(reply: string): bool =
  ## Reject missing or malformed interaction results.
  try: verifiedClosed(parseJson(reply))
  except ValueError: false

proc initNav*(x, y, z: float64, radius = 1.5): NavState =
  ## Initialize a fresh navigation state toward a target position.
  NavState(targetX: x, targetY: y, targetZ: z, radius: max(radius, 0.4), repathAt: 0,
    bestDist: 1e18, lastTargetX: x, lastTargetZ: z)

proc applyPathReply*(nav: var NavState, rawJson: string, tick: int64) =
  ## Parse a Minecraft Queries.walkingPath reply into waypoints.
  nav.waitingPath = false
  nav.repathAt = tick + RepathInterval
  nav.waypoints.setLen(0)
  nav.waypointIdx = 0
  nav.completePath = false
  try:
    let doc = parseJson(rawJson)
    if doc{"ok"}.getBool() and doc{"nodes"} != nil and doc{"nodes"}.kind == JArray:
      nav.completePath = doc{"reached"}.getBool()
      for node in doc["nodes"]:
        let point = PathPoint(
          x: node{"x"}.getFloat(),
          y: node{"y"}.getFloat(),
          z: node{"z"}.getFloat(),
          water: node{"water"}.getBool()
        )
        let belowRoute = nav.minimumRouteY.isSome and point.y < nav.minimumRouteY.get()
        let drop = nav.waypoints.len > 0 and nav.waypoints[^1].y - point.y > 1.25
        if not point.water and (belowRoute or (drop and (nav.guardDrops or nav.minimumRouteY.isSome))):
          nav.completePath = false
          break
        nav.waypoints.add point
  except CatchableError:
    discard

proc isCliffDirection*(view: ActorView, dx, dz: float64): bool =
  ## Return true when walking along (dx, dz) steps toward a >=2-block cliff drop or lava pit.
  let norm = hypot(dx, dz)
  if norm < 0.05 or view.cliffDirMask == 0'u8:
    return false
  (view.cliffDirMask and (1'u8 shl nearestCompassIdx(dx/norm,dz/norm))) != 0'u8

proc isSafeStepDirection*(view: ActorView, dx, dz: float64): bool =
  ## Return true when walking along (dx, dz) avoids cliffs and (when safeDirMask is populated) walls.
  let norm = hypot(dx, dz)
  if norm < 0.05 or isCliffDirection(view, dx, dz):
    return false
  if view.safeDirMask == 0'u8:
    return true
  (view.safeDirMask and (1'u8 shl nearestCompassIdx(dx / norm, dz / norm))) != 0'u8

proc pickLedgeBackoffDir*(view: ActorView, dirX, dirZ: float64): tuple[x, z: float64] =
  ## Pick a safe direction to back off from a ledge, preferring directions away from the cliff/target.
  var bestScore = -1e9
  var bestDir: tuple[x, z: float64] = (0.0, 0.0)
  var found = false

  # Pass 1: Check directions that are not cliffs and are safe (or safeDirMask is empty)
  for i in 0..<8:
    let d = CompassDirVecs[i]
    if (view.cliffDirMask and (1'u8 shl i)) == 0'u8 and
       (view.safeDirMask == 0'u8 or (view.safeDirMask and (1'u8 shl i)) != 0'u8):
      let score = -(d[0] * dirX + d[1] * dirZ) +
                  (if (view.nearDropDirMask and (1'u8 shl i)) == 0'u8: 0.35 else: 0.0)
      if score > bestScore:
        bestScore = score
        bestDir = (d[0], d[1])
        found = true

  # Pass 2: If no safe direction found, try non-cliff directions regardless of safeDirMask
  if not found and view.safeDirMask != 0'u8:
    for i in 0..<8:
      let d = CompassDirVecs[i]
      if (view.cliffDirMask and (1'u8 shl i)) == 0'u8:
        let score = -(d[0] * dirX + d[1] * dirZ) +
                    (if (view.nearDropDirMask and (1'u8 shl i)) == 0'u8: 0.35 else: 0.0)
        if score > bestScore:
          bestScore = score
          bestDir = (d[0], d[1])
          found = true

  # Fallback: if all directions are cliffs, normalize (-dirX, -dirZ)
  if not found:
    let norm = hypot(dirX, dirZ)
    if norm < 0.05:
      return (-1.0, 0.0)
    return (-dirX / norm, -dirZ / norm)

  return bestDir

proc stepRedstoneTrigger(view: ActorView, nav: var NavState, input: var ActorInput): bool =
  ## Aim at and press a nearby button or lever to open a blocking iron door or trapdoor.
  if nav.triggerTarget.isNone:
    return false
  let trig = nav.triggerTarget.get()
  let d = dist3(view.x, view.y + EyeHeight, view.z,
    trig.pos.x.float64 + 0.5, trig.pos.y.float64 + 0.5, trig.pos.z.float64 + 0.5)
  inc nav.triggerTicks
  if nav.triggerTicks > TriggerAimOffsets.len * 2 + 2 or d > 4.0:
    nav.triggerTarget = none(RedstoneTrigger)
    nav.triggerTicks = 0
    return false

  input.forward = 0.0'f32
  input.strafe = 0.0'f32
  input.jump = false
  input.sprint = false
  input.sneak = false

  let lockedOn = view.hasLook and view.look == trig.pos and
    (view.lookBlock.endsWith("_button") or view.lookBlock == "lever")
  if lockedOn and nav.triggerTicks >= 2:
    let (ox, oy, oz) = TriggerAimOffsets[nav.triggerAimIdx mod TriggerAimOffsets.len]
    aimAt(view, trig.pos.x.float64 + ox, trig.pos.y.float64 + oy, trig.pos.z.float64 + oz, input)
    input.use = true
    nav.lastTriggerTick = view.tick
    nav.stuckTicks = 0
    nav.waypoints.setLen(0)
    if view.nearIronPassage.isSome:
      let ip = view.nearIronPassage.get()
      nav.waypoints.add PathPoint(x: ip.x.float64 + 0.5, y: view.y, z: ip.z.float64 + 0.5)
      nav.waypointIdx = 0
    nav.triggerTarget = none(RedstoneTrigger)
    nav.triggerTicks = 0
    return true

  if nav.triggerTicks >= 2:
    inc nav.triggerAimIdx
  let (ox, oy, oz) = TriggerAimOffsets[nav.triggerAimIdx mod TriggerAimOffsets.len]
  aimAt(view, trig.pos.x.float64 + ox, trig.pos.y.float64 + oy, trig.pos.z.float64 + oz, input)
  true

proc acceptDoorReply*(nav: var NavState, kind, reply: string) =
  ## A click is not proof. Inspect the same door before releasing its crossing.
  if kind == "navGateScan":
    if reply.len == 0 or reply.startsWith("error:"): return
    var
      bestPos: BlockPos
      bestBlock = ""
      bestDist = 1e18
    for row in reply.split(';'):
      let parts = row.split(',')
      if parts.len != 4 or not parts[3].endsWith("_fence_gate"): continue
      try:
        let
          gx = parseInt(parts[0])
          gy = parseInt(parts[1])
          gz = parseInt(parts[2])
          d = dist2(nav.lastX, nav.lastZ, gx.float64 + 0.5, gz.float64 + 0.5)
        if d < bestDist:
          bestDist = d
          bestPos = (gx, gy, gz)
          bestBlock = parts[3]
      except ValueError:
        discard
    if bestBlock.len > 0:
      nav.escapeGate = some(bestPos)
      nav.escapeGateBlock = bestBlock
      nav.stuckTicks = 0
      nav.noProgressTicks = 0
      nav.waypoints.setLen(0)
      nav.repathAt = 0
    return
  for i, door in nav.openedDoors:
    if not door.woodenDoor or not door.closing: continue
    let doc = try: parseJson(reply) except ValueError: newJObject()
    if kind == "navClose" and doc{"ok"}.getBool():
      nav.openedDoors[i].aimIdx = 1
      return
    let closed = if door.gateBlock == "": verifiedClosed(doc)
                 else: verifiedClosedGate(doc, door.gateBlock)
    if kind != "navRead" or not closed:
      nav.failed = true
      nav.failReason = "Could not verify the door closed behind me."
    nav.openedDoors.delete(i)
    return

proc stepCloseOpenedDoor(view: ActorView, nav: var NavState, input: var ActorInput,
    outQuery: var Option[BotQueryReq]): bool =
  ## Close doors, fence gates, or trapdoors the bot opened once it has cleanly crossed them.
  ## Supports up to two tracked doors (double doors) and skips plate-controlled doors.
  if nav.openedDoors.len == 0:
    return false

  var idx = -1
  var i = 0
  while i < nav.openedDoors.len:
    let door = nav.openedDoors[i]
    let
      doorCx = door.pos.x.float64 + 0.5
      doorCz = door.pos.z.float64 + 0.5
      dDoor = dist2(view.x, view.z, doorCx, doorCz)
    if view.tick - door.openedTick > DoorCloseExpireTicks or dDoor > 4.5 or
        hasAdjacentPressurePlate(view, door.pos):
      nav.openedDoors.delete(i)
      continue
    if door.woodenDoor or door.isCeiling:
      for player in view.players:
        if abs(player.y - door.pos.y.float64) <= 2 and
            dist2(player.x, player.z, doorCx, doorCz) < 1.5:
          return false
    if door.closing:
      idx = i
      break
    let ready = if door.isCeiling:
        (view.y <= door.pos.y.float64 - 2.1 and nav.targetY <= door.pos.y.float64 - 2.1) or
          (view.y >= door.pos.y.float64 and dDoor in 0.85..DoorCloseMaxDist and view.onGround)
      else:
        let
          vx0 = door.startX - doorCx
          vz0 = door.startZ - doorCz
          vx1 = view.x - doorCx
          vz1 = view.z - doorCz
        let clear = if door.woodenDoor:
            max(abs(vx1), abs(vz1)) >= (if door.gateBlock.len > 0: 0.90 else: 0.80)
          else: dDoor >= DoorCloseMinDist
        let crossed = vx0 * vx1 + vz0 * vz1
        let threshold = if door.gateBlock.len > 0: -0.45 * hypot(vx0,vz0) else: -0.5
        crossed < threshold and clear and dDoor <= DoorCloseMaxDist
    if ready and idx < 0:
      idx = i
    inc i

  if idx < 0:
    return false

  var door = nav.openedDoors[idx]
  let
    doorCx = door.pos.x.float64 + 0.5
    doorCz = door.pos.z.float64 + 0.5
    dDoor = dist2(view.x, view.z, doorCx, doorCz)
  if not door.closing:
    door.closing = true
    door.aimIdx = 0
    door.closingTicks = 0

  inc door.closingTicks
  let aimLimit = if door.gateBlock.len > 0: 20
    elif door.isTrapdoor: TrapdoorAimOffsets.len * 2 + 2 else: DoorCloseAimOffsets.len * 2 + 2
  if door.closingTicks > aimLimit or dDoor > DoorCloseMaxDist:
    if door.gateBlock != "":
      nav.failed = true
      nav.failReason = "Could not reach the gate to close it."
    nav.openedDoors.delete(idx)
    return false

  input.forward = 0.0'f32
  input.strafe = 0.0'f32
  input.jump = false
  input.sprint = false
  input.sneak = false

  if door.woodenDoor:
    let p = door.pos
    # On one-block landings the open leaf can still be behind a moving
    # actor. Turn and let the last step settle before the close interaction.
    if door.aimIdx == 0 and door.closingTicks <= 2 and hypot(view.vx,view.vz) > 0.025:
      nav.openedDoors[idx] = door
      aimAt(view,doorCx,p.y.float64+0.5,doorCz,input)
      return true
    var request = $(%*{"x": p.x, "y": p.y, "z": p.z})
    if door.aimIdx == 0:
      if door.gateBlock == "":
        request = $(%*{"x": p.x, "y": p.y, "z": p.z, "action": "closeDoor"})
      else:
        if not view.aimToCloseGate(p, door.gateBlock, door.closingTicks-1, input):
          nav.openedDoors[idx] = door
          return true
        request = closeGateRequest(p, door.gateBlock)
    nav.openedDoors[idx] = door
    outQuery = some(BotQueryReq(kind: (if door.aimIdx == 0: "navClose" else: "navRead"),
      payload: request))
    return true
  let lockedOn = view.hasLook and
    view.look.x == door.pos.x and
    view.look.z == door.pos.z and
    abs(view.look.y - door.pos.y) <= 1 and
    (if door.isCeiling: view.look == door.pos and isWoodenTrapdoor(view.lookBlock)
     else: isInteractiveDoorOrGate(view.lookBlock) or isWoodenTrapdoor(view.lookBlock))

  if lockedOn and door.closingTicks >= 2:
    input.yaw = view.yaw
    input.pitch = view.pitch
    input.use = true
    nav.openedDoors.delete(idx)
    return true

  if door.closingTicks >= 2:
    inc door.aimIdx
  let (nx, ny, nz) = if door.isTrapdoor:
      TrapdoorAimOffsets[door.aimIdx mod TrapdoorAimOffsets.len]
    else:
      DoorCloseAimOffsets[door.aimIdx mod DoorCloseAimOffsets.len]
  aimAt(view, door.pos.x.float64 + nx, door.pos.y.float64 + ny, door.pos.z.float64 + nz, input)
  nav.openedDoors[idx] = door
  true

proc stepNav*(view: ActorView, nav: var NavState, input: var ActorInput,
    outQuery: var Option[BotQueryReq]): bool =
  ## Advance walking toward nav's target. Returns true when within radius.
  if stepRedstoneTrigger(view, nav, input):
    return false
  if stepCloseOpenedDoor(view, nav, input, outQuery):
    return false
  let anyY = nav.targetY <= -900.0
  let dHoriz = dist2(view.x, view.z, nav.targetX, nav.targetZ)
  let dVert = if anyY: 0.0 else: abs(view.y - nav.targetY)
  let arrivalY = if nav.arrivalY > 0: nav.arrivalY else: max(2.2, nav.radius + 0.5)
  if dHoriz <= nav.radius and (anyY or dVert <= arrivalY):
    # At a one-block landing arrival can precede body clearance by a tick.
    var crossing = false
    for door in nav.openedDoors:
      if door.isCeiling and nav.targetY >= door.pos.y.float and
          dist2(nav.targetX,nav.targetZ,door.pos.x.float+0.5,door.pos.z.float+0.5) >= 0.9:
        crossing = true
      if not door.woodenDoor: continue
      let
        cx = door.pos.x.float64 + 0.5
        cz = door.pos.z.float64 + 0.5
        dx = nav.targetX - cx
        dz = nav.targetZ - cz
      let gate = door.gateBlock.len > 0
      let threshold = if gate: -0.45 * hypot(door.startX-cx,door.startZ-cz) else: -0.5
      if (door.startX-cx)*dx + (door.startZ-cz)*dz < threshold and
          max(abs(dx),abs(dz)) >= 0.9 and
          max(abs(view.x-cx),abs(view.z-cz)) < (if gate: 0.90 else: 0.80):
        crossing = true
    if not crossing: return true

  # If trapped inside a closed fenced pen (e.g. a pasture), locate the nearest fence gate,
  # walk up to it, open it cleanly, and let stepCloseOpenedDoor close it behind us.
  if nav.escapeGate.isSome:
    let gp = nav.escapeGate.get()
    var alreadyOpened = false
    for door in nav.openedDoors:
      if door.pos == gp:
        alreadyOpened = true
        break
    if alreadyOpened or nav.stuckTicks > 35:
      nav.escapeGate = none(BlockPos)
      nav.escapeGateBlock = ""
    else:
      let
        gx = gp.x.float64 + 0.5
        gz = gp.z.float64 + 0.5
        dGate = dist2(view.x, view.z, gx, gz)
      if dGate <= 2.2:
        aimAt(view, gx, gp.y.float64 + 0.5, gz, input)
        input.jump = false
        input.sprint = false
        input.sneak = false
        input.strafe = 0.0'f32
        input.forward = if dGate > 1.05: 0.55'f32 else: 0.0'f32
        if view.hasLook and view.look == gp and view.lookBlock.endsWith("_fence_gate") and (view.tick mod 4) == 0:
          input.use = true
          rememberOpenedDoor(view, nav, gp)
          nav.escapeGate = none(BlockPos)
          nav.escapeGateBlock = ""
          nav.gateScanTick = view.tick
          nav.stuckTicks = 0
          let
            sdx = gx - view.x
            sdz = gz - view.z
            sd = max(0.01, hypot(sdx, sdz))
            outX = gx + (sdx / sd) * 1.25
            outZ = gz + (sdz / sd) * 1.25
          nav.waypoints = @[
            PathPoint(x: gx, y: gp.y.float64, z: gz),
            PathPoint(x: outX, y: gp.y.float64, z: outZ)
          ]
          nav.waypointIdx = 0
          nav.repathAt = view.tick + 20
        return false

  # An exact-floor destination also needs a route when the actor is just below or above it.
  let wrongFloor = nav.routeToFloor and view.onGround and dVert > max(0.5, arrivalY)
  # Request vanilla pathfinder periodically when farther than 2.5 blocks or on the wrong floor.
  # Queries.walkingPath is bounded to +-48 horizontally and +-12 vertically, so for long
  # hikes we request a path to an intermediate point 40 blocks along the direction vector.
  if nav.escapeGate.isNone and not nav.waitingPath and outQuery.isNone and
      not view.inWater and not view.inLava and
      view.nearIronPassage.isNone and nav.triggerTarget.isNone and
      (nav.stuckTicks >= 16 or (nav.repathRetries >= 1 and nav.stuckTicks >= 8)) and
      view.tick - nav.gateScanTick >= 80:
    nav.gateScanTick = view.tick
    let
      bx = floor(view.x).int
      by = floor(view.y).int
      bz = floor(view.z).int
    outQuery = some(BotQueryReq(kind: "navGateScan",
      payload: &"{bx - 7},{by - 1},{bz - 7},{bx + 7},{by + 1},{bz + 7}", radius: 0))
  elif not nav.waitingPath and (dHoriz > 2.5 or wrongFloor) and
      (nav.waypoints.len == 0 or view.tick >= nav.repathAt or nav.stuckTicks >= 15):
    nav.waitingPath = true
    var reqX = if nav.escapeGate.isSome: nav.escapeGate.get().x.float64 + 0.5 else: nav.targetX
    var reqZ = if nav.escapeGate.isSome: nav.escapeGate.get().z.float64 + 0.5 else: nav.targetZ
    var reqY = if nav.escapeGate.isSome: nav.escapeGate.get().y.float64
               elif anyY: view.y else: clamp(nav.targetY, view.y - 10.0, view.y + 10.0)
    let reqDist = dist2(view.x, view.z, reqX, reqZ)
    let stepDist = if anyY: 22.0 else: 40.0
    if nav.escapeGate.isNone and reqDist > stepDist + 2.0:
      let scale = stepDist / reqDist
      reqX = view.x + (nav.targetX - view.x) * scale
      reqZ = view.z + (nav.targetZ - view.z) * scale
      reqY = view.y
    if nav.escapeGate.isNone and anyY and nav.stuckTicks >= 15:
      # Probe surface elevation changes (+-6/+-10) and sidestep around hills/trees during overland hikes.
      const yOffsets = [0.0, -6.0, 6.0, -10.0, 10.0]
      let phase = int(view.tick div 20) mod 5
      reqY = view.y + yOffsets[phase]
      if nav.stuckTicks >= 25 or (nav.guardDrops and not nav.completePath):
        # Hold one sidestep direction for 12s (240 ticks) so we cleanly arc around wide cliffs/ridges.
        var side = if ((view.tick div 240) mod 2) == 0: 1.0 else: -1.0
        if nav.stuckTicks >= 35: side = -side
        let dirX = (nav.targetX - view.x) / max(dHoriz, 1.0)
        let dirZ = (nav.targetZ - view.z) / max(dHoriz, 1.0)
        let lateral = if nav.guardDrops and not nav.completePath: 12.0 else: 28.0
        reqX = view.x + dirX * 8.0 - dirZ * lateral * side
        reqZ = view.z + dirZ * 8.0 + dirX * lateral * side
        if nav.guardDrops and not nav.completePath: reqY = view.y
        if nav.guardDrops and not nav.completePath and nav.stuckTicks >= 45:
          let (bx, bz) = pickLedgeBackoffDir(view, dirX, dirZ)
          reqX = view.x + bx * 8.0
          reqZ = view.z + bz * 8.0
          reqY = view.y
    elif nav.escapeGate.isNone and not anyY and (nav.guardDrops or nav.minimumRouteY.isSome) and
        not nav.completePath and nav.stuckTicks >= 15:
      # A truncated explicit-Y guarded walk hit a drop: probe a lateral detour around it.
      var side = if ((view.tick div 120) mod 2) == 0: 1.0 else: -1.0
      if nav.stuckTicks >= 35: side = -side
      let dirX = (nav.targetX - view.x) / max(dHoriz, 1.0)
      let dirZ = (nav.targetZ - view.z) / max(dHoriz, 1.0)
      reqX = view.x + dirX * 4.0 - dirZ * 10.0 * side
      reqZ = view.z + dirZ * 4.0 + dirX * 10.0 * side
      reqY = view.y
      if (nav.guardDrops or nav.minimumRouteY.isSome) and not nav.completePath and nav.stuckTicks >= 45:
        let (bx, bz) = pickLedgeBackoffDir(view, dirX, dirZ)
        reqX = view.x + bx * 8.0
        reqZ = view.z + bz * 8.0
        reqY = view.y
    let req = %*{
      "x": reqX,
      "z": reqZ,
      "targetY": reqY,
      "radius": (if nav.escapeGate.isSome: 1.6 elif anyY and dHoriz > 12.0: 4.5 else: clamp(nav.radius, 0.5, 4.0))
    }
    outQuery = some(BotQueryReq(kind: "path", payload: $req, radius: 0))

  # Track real horizontal progress (requiring >= 0.8 blocks from anchor so strafe-bouncing
  # against a fence/ledge never resets stuckTicks and traps the bot forever), plus overall
  # goal-closing progress so swimming parallel back and forth along a cliff never loops forever.
  if nav.lastX == 0.0 and nav.lastZ == 0.0:
    nav.lastX = view.x
    nav.lastZ = view.z
  elif dist2(view.x, view.z, nav.lastX, nav.lastZ) < 0.8:
    inc nav.stuckTicks
  else:
    nav.stuckTicks = 0
    nav.lastX = view.x
    nav.lastZ = view.z
  if abs(nav.targetX - nav.lastTargetX) + abs(nav.targetZ - nav.lastTargetZ) > 0.5:
    nav.lastTargetX = nav.targetX
    nav.lastTargetZ = nav.targetZ
    nav.bestDist = 1e18
    nav.noProgressTicks = 0
    nav.repathRetries = 0
  let dGoal = if anyY: dHoriz else: dist3(view.x, view.y, view.z, nav.targetX, nav.targetY, nav.targetZ)
  if nav.bestDist <= 0.0 or dGoal < nav.bestDist - 0.45:
    nav.bestDist = dGoal
    nav.noProgressTicks = 0
  else:
    inc nav.noProgressTicks

  # Advance waypoint index as we pass each node.
  while nav.waypointIdx < nav.waypoints.len:
    let wp = nav.waypoints[nav.waypointIdx]
    if dist2(view.x, view.z, wp.x, wp.z) < 0.75 and abs(view.y - wp.y) < 1.5:
      inc nav.waypointIdx
    else:
      break

  var
    tx = if nav.escapeGate.isSome: nav.escapeGate.get().x.float64 + 0.5 else: nav.targetX
    ty = if nav.escapeGate.isSome: nav.escapeGate.get().y.float64 elif anyY: view.y else: nav.targetY
    tz = if nav.escapeGate.isSome: nav.escapeGate.get().z.float64 + 0.5 else: nav.targetZ
  if nav.waypointIdx < nav.waypoints.len:
    let wp = nav.waypoints[nav.waypointIdx]
    tx = wp.x
    ty = wp.y
    tz = wp.z

  var dx = tx - view.x
  var dz = tz - view.z

  # Right after triggering a button/lever for an iron door, align smoothly on the 1-wide doorway axis
  # and sprint straight through before the 20-tick stone button resets.
  let crossingIronDoor = view.nearIronPassage.isSome and view.tick - nav.lastTriggerTick <= 22
  if crossingIronDoor:
    let ip = view.nearIronPassage.get()
    let ipCx = ip.x.float64 + 0.5
    let ipCz = ip.z.float64 + 0.5
    let ex = ipCx - view.x
    let ez = ipCz - view.z
    if abs(ex) >= abs(ez) and abs(ez) > 0.14:
      dz = ez * 1.6
    elif abs(ez) > abs(ex) and abs(ex) > 0.14:
      dx = ex * 1.6

  # A jump under a lintel pins the actor against the jamb. Recover along
  # the center of the doorway while crossing on level ground.
  var aligningDoor = false
  if view.nearWoodDoor.isSome and not view.hasAdjacentPressurePlate(view.nearWoodDoor.get) and
      not crossingIronDoor and not view.inWater and
      ty-view.y in -1.1..0.51 and (view.blocked or nav.stuckTicks >= 2):
    let
      door = view.nearWoodDoor.get
      ex = door.x.float64+0.5-view.x
      ez = door.z.float64+0.5-view.z
    # A bench beside the exit can leave the actor one block high and
    # diagonally against the jamb. Step off toward the aisle before turning.
    if view.blocked and ty < view.y-0.5 and min(abs(ex),abs(ez)) > 0.55 and (ex*dx > 0 or ez*dz > 0):
      dx = ex
      dz = ez
      aligningDoor = true
    elif max(abs(ex),abs(ez)) < 0.55 and ty <= view.y+0.51:
      # Keep moving through the leaf even after passing its centre.
      aligningDoor = true
    elif abs(ez) > abs(ex) and ez*dz > 0 and abs(dz) >= abs(dx) and abs(ex) < 0.55:
      dx = ex
      dz = ez*0.45
      aligningDoor = true
    elif abs(ex) > abs(ez) and ex*dx > 0 and abs(dx) >= abs(dz) and abs(ez) < 0.55:
      dz = ez
      dx = ex*0.45
      aligningDoor = true

  # Reflexive lava avoidance: flee immediately if touching lava or approaching nearby lava flows
  # (extra cautious when carrying diamond/netherite gear since lava destroys dropped diamond gear).
  let lavaDotThresh = if view.carryingValuableGear: 0.05 else: 0.25
  if view.inLava or (view.nearLava and (dx * (-view.lavaRepelX) + dz * (-view.lavaRepelZ) > lavaDotThresh)):
    let fx = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelX else: -dx
    let fz = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelZ else: -dz
    input.yaw = radToDeg(arctan2(-fx, fz)).float32
    input.pitch = 0.0'f32
    input.forward = 1.0'f32
    input.sprint = true
    input.jump = view.onGround or view.inLava
    nav.waypoints.setLen(0)
    if not view.inLava:
      inc nav.stuckTicks
      if nav.stuckTicks > 20:
        nav.failed = true
        nav.failReason = "There's lava blocking the way, so I backed off."
    return false

  input.yaw = radToDeg(arctan2(-dx, dz)).float32
  input.pitch = 0.0'f32
  input.forward = 1.0'f32
  # Sneak (vanilla edge-clamp) when stepping toward an unintended sheer cliff drop (>=2 blocks)
  # or lava drop-off, without freezing at the top of normal 1-block-per-step staircases.
  let cliffAhead = (not view.inWater) and isCliffDirection(view, dx, dz)
  let belowRoute = nav.minimumRouteY.isSome and view.y < nav.minimumRouteY.get()
  let verifiedStep = (not view.nearLava) and
    (nav.completePath or hypot(dx, dz) <= 1.8) and
    nav.waypointIdx < nav.waypoints.len and
    view.y - ty <= 1.25 and
    (nav.minimumRouteY.isNone or ty >= nav.minimumRouteY.get())
  let guardedCliff = (nav.guardDrops or nav.minimumRouteY.isSome) and cliffAhead and
    ty < view.y + 0.55 and not verifiedStep
  if not view.inWater and (guardedCliff or belowRoute):
    # Stay on the ledge even when a partial path ends here or corner recovery wants to strafe.
    input.forward = 0
    input.strafe = 0
    input.jump = false
    input.sprint = false
    input.sneak = true
    if belowRoute or nav.stuckTicks >= MaxStuckTicks:
      nav.failed = true
      nav.failReason = "Stopped at an unverified drop on the walking route."
    return false
  # A lower waypoint on a level trip can be a shortcut into a trench.
  let surveyedDrop = nav.allowSurveyedDrop and nav.completePath and
    nav.waypointIdx < nav.waypoints.len and not nav.waypoints[nav.waypointIdx].water and
    hypot(dx,dz) <= 1.8 and view.y-ty in 1.2..2.001
  let intentionalSafeDrop = (not view.nearLava) and nav.waypointIdx < nav.waypoints.len and
    (surveyedDrop or (ty < view.y - 0.5 and ty >= view.y - (if not anyY and nav.targetY >= view.y-0.5: 1.2 else: 2.2)))
  if cliffAhead and view.onGround and nav.stuckTicks < 12 and view.overTread and not view.nearLava and not anyY and ty < view.y-0.5 and not surveyedDrop:
    # The cliff mask looks one column beyond the tread already under our center.
    # Settle onto this block before considering another forward step.
    let
      cx = floor(view.x)+0.5-view.x
      cz = floor(view.z)+0.5-view.z
    input.yaw = radToDeg(arctan2(-cx,cz)).float32
    input.forward = if hypot(cx,cz)>0.12: 0.55'f32 else: 0'f32
    input.sprint = false
    input.sneak = false
    return false
  if cliffAhead and (not intentionalSafeDrop) and view.onGround:
    input.sneak = true
    input.sprint = false
  else:
    input.sprint = (dHoriz > 4.0 or crossingIronDoor) and nav.stuckTicks < 5 and (ty >= view.y - 1.0)

  # Emergency under-ice breathing rescue: smash ice directly overhead instead of drowning.
  if view.iceOverhead:
    let pick = view.findBestPickaxe()
    if pick >= 0 and pick <= 8 and view.selectedSlot != pick:
      input.selectSlot = pick.int8
    input.pitch = -88.0'f32
    input.mine = true
    input.jump = true
    input.forward = 0.0'f32
    return false

  # Slice cobwebs entangling our feet/head immediately with sword or shears instead of crawling at 15% speed.
  if view.inCobweb and view.cobwebPos.isSome:
    let sliceSlot =
      block:
        let sw = view.findBestSword()
        if sw >= 0: sw else: view.findSlot("shears")
    if sliceSlot >= 9:
      input.swapFrom = sliceSlot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return false
    elif sliceSlot >= 0 and view.selectedSlot != sliceSlot:
      input.selectSlot = sliceSlot.int8
    let cp = view.cobwebPos.get()
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    input.mine = true
    input.forward = 0.0'f32
    return false

  # Break out of freezing powder snow immediately.
  if view.inPowderSnow and view.powderSnowPos.isSome:
    let pp = view.powderSnowPos.get()
    aimAt(view, pp.x.float64 + 0.5, pp.y.float64 + 0.5, pp.z.float64 + 0.5, input)
    input.mine = true
    input.jump = true
    return false

  # Open an overhead wooden trapdoor blocking ascent up a ladder or vertical shaft.
  if view.ceilingTrapdoor.isSome and (view.onLadder or nav.targetY > view.y + 1.0) and
      (view.blocked or nav.stuckTicks >= 3):
    let tp = view.ceilingTrapdoor.get()
    aimAt(view, tp.x.float64 + 0.5, tp.y.float64 + 0.12, tp.z.float64 + 0.5, input)
    input.sneak = false
    input.sprint = false
    if view.hasLook and view.look == tp and isWoodenTrapdoor(view.lookBlock) and (view.tick mod 12) == 0:
      input.use = true
      rememberOpenedDoor(view, nav, tp, isTrapdoor = true, isCeiling = true)
    return false

  # A level ray above a bottom slab passes just over a closed gate.
  # Look down before jumping so the normal interaction can see its rail.
  if view.blocked and view.onGround and abs(view.y-floor(view.y)-0.5) < 0.02 and nav.stuckTicks < 6:
    input.pitch = 38.0'f32
    aligningDoor = true

  # Automatically open closed wooden doors, fence gates, and non-floor wooden trapdoors blocking our path.
  if view.hasLook and (view.blocked or nav.stuckTicks >= 2):
    # The previous close can leave the camera on a door behind the next walk.
    let
      doorX = view.look.x.float+0.5-view.x
      doorZ = view.look.z.float+0.5-view.z
      # A curb or slab can block a walk whose destination is still outside.
      # Only interact with the leaf when the route actually reaches it.
      stopsShort = dHoriz <= 2.5 and max(abs(doorX),abs(doorZ)) >= 0.8 and
        doorX*(view.look.x.float+0.5-nav.targetX) +
        doorZ*(view.look.z.float+0.5-nav.targetZ) >= 0.8*hypot(doorX,doorZ)
      blockingDoorOrGate = not stopsShort and isInteractiveDoorOrGate(view.lookBlock) and
        (max(abs(doorX),abs(doorZ)) < 0.55 or
          doorX*dx + doorZ*dz > 0.5*hypot(doorX,doorZ)*hypot(dx,dz))
    # Never flip closed floor trapdoors underfoot (look.y < floor(view.y)), which are bridges/walkways.
    let blockingTrapdoor = isWoodenTrapdoor(view.lookBlock) and view.look.y >= floor(view.y).int
    if blockingDoorOrGate or blockingTrapdoor:
      let dDoor = dist3(view.x, view.y + EyeHeight, view.z,
        view.look.x.float64 + 0.5, view.look.y.float64 + 0.5, view.look.z.float64 + 0.5)
      if dDoor <= 2.6:
        # A manually toggled leaf can stay open after power falls.
        if not hasAdjacentPressurePlate(view, view.look):
          # Preserve the already-locked-on ray that hits the door leaf; aiming at block center (+0.5)
          # can spin 180 degrees away when pressed against a far-edge door leaf inside the door cell.
          input.yaw = view.yaw
          input.pitch = view.pitch
          input.sneak = false
          input.sprint = false
          if (view.tick mod 8) == 0:
            input.use = true
            rememberOpenedDoor(view, nav, view.look, isTrapdoor = blockingTrapdoor)
          return false
    elif (isIronPassage(view.lookBlock) or (nav.stuckTicks >= 8 and view.nearIronPassage.isSome)) and
        view.tick - nav.lastTriggerTick >= TriggerCooldownTicks:
      let doorPos =
        if isIronPassage(view.lookBlock): view.look
        else: view.nearIronPassage.get()
      let dDoor = dist3(view.x, view.y + EyeHeight, view.z,
        doorPos.x.float64 + 0.5, doorPos.y.float64 + 0.5, doorPos.z.float64 + 0.5)
      if dDoor <= 3.0:
        var bestDist = 1e9
        var bestTrig: Option[RedstoneTrigger]
        for trig in view.nearRedstoneTriggers:
          if abs(trig.pos.x - doorPos.x) <= 2 and abs(trig.pos.z - doorPos.z) <= 2 and
              abs(trig.pos.y - doorPos.y) <= 2:
            let dt = dist3(view.x, view.y + EyeHeight, view.z,
              trig.pos.x.float64 + 0.5, trig.pos.y.float64 + 0.5, trig.pos.z.float64 + 0.5)
            if dt <= 3.8 and dt < bestDist:
              bestDist = dt
              bestTrig = some(trig)
        if bestTrig.isSome:
          nav.triggerTarget = bestTrig
          nav.triggerAimIdx = 0
          nav.triggerTicks = 0
          discard stepRedstoneTrigger(view, nav, input)
          return false

  # Jump over 1-block rises or horizontal collisions, and swim upward continuously when in water.
  if view.inWater:
    input.jump = true
    input.sprint = false
    # If blocked against a steep riverbank cliff while swimming over distance, seek a climbable low bank
    # or swim parallel along the shore. When within 2.5 blocks of a specific target ledge (e.g. climbing
    # out of a shaft or pond onto shore), keep pushing straight into the target with jump held.
    if dHoriz > 2.5 and (view.blocked or nav.stuckTicks >= 10):
      # Prefer a nearby climbable bank initially, but if still wedged after 35 ticks (e.g. swamp overhang/corner),
      # break free by swimming parallel along the shoreline instead of faceplanting forever.
      if view.hasClimbableShore and nav.stuckTicks < 35:
        let sx = floor(view.x) + view.shoreDx + 0.5 - view.x
        let sz = floor(view.z) + view.shoreDz + 0.5 - view.z
        input.yaw = radToDeg(arctan2(-sx, sz)).float32
        input.forward = 1.0'f32
        input.strafe = 0.0'f32
      else:
        let side = if ((view.tick div 120) mod 2) == 0: 1.0 else: -1.0
        let norm = max(0.05, hypot(dx, dz))
        let px = (-dz / norm) * side
        let pz = (dx / norm) * side
        input.yaw = radToDeg(arctan2(-px, pz)).float32
        input.forward = 1.0'f32
        input.strafe = 0.0'f32
        nav.waypoints.setLen(0)
  elif aligningDoor or (view.nearBedSoil and not view.inLava and
      (not view.blocked or ty <= view.y+0.75)):
    input.jump = false
  elif not cliffAhead and not (view.hasLook and isIronPassage(view.lookBlock)) and
      (ty > view.y + 0.6 or view.blocked or (nav.stuckTicks > 8 and (view.tick mod 6) == 0)) and view.onGround:
    input.jump = true
  elif not cliffAhead and not view.onGround and view.vy < 0.05 and dHoriz > 1.5:
    input.jump = true
  # Gentle sidestep if wedged on a corner.
  if not aligningDoor and not view.inWater and nav.stuckTicks > 14:
    input.strafe = if ((view.tick div 10) mod 2) == 0: 0.7'f32 else: -0.7'f32
  let stuckLimit = if view.inWater: MaxStuckTicks * 3 else: MaxStuckTicks
  let noProgLimit = if view.inWater: 160 else: 400
  if nav.stuckTicks > stuckLimit or nav.noProgressTicks > noProgLimit:
    if anyY and dHoriz > 25.0 and nav.repathRetries < 2:
      inc nav.repathRetries
      nav.stuckTicks = 0
      nav.noProgressTicks = 0
      nav.bestDist = dGoal
      nav.waypoints.setLen(0)
      nav.repathAt = 0
    else:
      nav.failed = true
      nav.failReason = "I hit a dead end trying to get over there."
  false

proc stepGoto*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Finish a directed walk only after the last tracked doorway is accounted for.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = if task.replyRecipient != "": "Couldn't make it over there in time." else: ""
    return
  # Keep centered across changes of wall. A vertical climb has no X/Z
  # progress, so the normal stuck strafe would knock us off the rungs.
  let
    rise = task.nav.targetY - view.y
    offset = abs(floor(view.x)-floor(task.nav.targetX)) + abs(floor(view.z)-floor(task.nav.targetZ))
    climbing = rise > 0.05 and view.onLadder and offset <= 1
    descending = rise < -0.4 and offset == 0 and view.ladderBelow
  if not task.nav.failed and (climbing or descending) and task.nav.targetY > -900 and
      not view.inWater and not view.inLava and not view.nearLava:
    let
      dx = floor(view.x)+0.5-view.x
      dz = floor(view.z)+0.5-view.z
    # Use only a wooden hatch in this ladder column, on explicit vertical travel.
    # A ray through the center misses the upright leaf once it is open.
    let downHatch = descending and view.onGround and rise < -2 and
      abs(view.y-floor(view.y)-0.1875) < 0.01
    if climbing and view.ceilingTrapdoor.isSome and view.y+1.75 > view.ceilingTrapdoor.get.y.float:
      # The body has passed the lower leaf. Track the exit even if a previous
      # descent opened it and navigation restarted inside the passage.
      rememberOpenedDoor(view,task.nav,view.ceilingTrapdoor.get,isTrapdoor=true,isCeiling=true)
    if (downHatch or (climbing and view.ceilingTrapdoor.isSome)) and hypot(dx,dz) < 0.18:
      let hatch = if downHatch: (floor(view.x).int,floor(view.y).int,floor(view.z).int)
                  else: view.ceilingTrapdoor.get()
      aimAt(view,view.x+dx,hatch[1].float+0.1,view.z+dz,input)
      if view.hasLook and view.look == hatch and isWoodenTrapdoor(view.lookBlock) and
          abs(view.pitch) > 70 and view.tick mod 8 == 0:
        for player in view.players:
          if dist2(player.x,player.z,view.x,view.z) < 1.6: return
        input.use = true
        rememberOpenedDoor(view,task.nav,hatch,isTrapdoor=true,isCeiling=true)
    input.jump = climbing
    if task.nav.bestDist <= 0 or abs(rise) < task.nav.bestDist - 0.2:
      task.nav.bestDist = abs(rise)
      task.nav.stuckTicks = 0
    else: inc task.nav.stuckTicks
    if task.nav.stuckTicks > MaxStuckTicks:
      task.nav.failed = true
      task.nav.failReason = "Could not reach the next ladder rung."
    elif climbing and offset == 1 and rise < 0.65:
      input.yaw = radToDeg(arctan2(view.x-task.nav.targetX,task.nav.targetZ-view.z)).float32
      input.forward = 1
    elif hypot(dx,dz) > 0.01 and hypot(view.vx,view.vz) < 0.04 and not input.use:
      input.yaw = radToDeg(arctan2(-dx,dz)).float32
      # A ladder projects 3/16. With a 0.6-wide actor the last 0.0125
      # matters at a change of wall. Ease off as the center approaches.
      input.forward = min(0.25, hypot(dx,dz)*2).float32
    return
  if not task.nav.failed and stepNav(view, task.nav, input, outQuery):
    # Crossing the height of an open hatch is not a landing. A centered
    # climb ends back at the foot unless the goal is on the adjacent rim.
    if task.buildingKind != "ascent" and task.nav.radius < 0.5 and task.nav.targetY > -900 and not view.inWater:
      # The center can cross the lip while the trailing foot still has support.
      if offset == 0 and rise < -0.55 and view.onGround and
          (task.nav.targetX-view.x)*view.vx + (task.nav.targetZ-view.z)*view.vz > 0.002: return
      if offset == 0 and rise < 0 and view.vy < 0 and not view.onGround: return
      if not view.onGround and not (view.ladderBelow or view.onLadder): return
      if not view.onGround or abs(rise) > 0.55:
        task.finished = true
        task.ok = false
        task.message = "I couldn't reach a solid landing at that height."
        return
    task.finished = true
    task.ok = true
    task.message = if task.replyRecipient != "": "Made it over." else: ""
  elif task.nav.failed:
    task.finished = true
    task.ok = false
    task.message = task.nav.failReason
