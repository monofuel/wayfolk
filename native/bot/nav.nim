## Survival walking, aiming, and Minecraft path-following controller.

import
  std/[json, math, options],
  ./types

const
  EyeHeight* = 1.62
  RepathInterval = 30
  MaxStuckTicks = 60

proc aimAt*(view: ActorView, x, y, z: float64, input: var ActorInput) =
  ## Aim the actor's eyes directly at a world coordinate.
  let
    dx = x - view.x
    dy = y - (view.y + EyeHeight)
    dz = z - view.z
    horiz = sqrt(dx * dx + dz * dz)
  input.yaw = radToDeg(arctan2(-dx, dz)).float32
  input.pitch = clamp(-radToDeg(arctan2(dy, max(horiz, 1e-6))), -90.0, 90.0).float32

proc initNav*(x, y, z: float64, radius = 1.5): NavState =
  ## Initialize a fresh navigation state toward a target position.
  NavState(targetX: x, targetY: y, targetZ: z, radius: max(radius, 0.4), repathAt: 0)

proc applyPathReply*(nav: var NavState, rawJson: string, tick: int64) =
  ## Parse a Minecraft Queries.walkingPath reply into waypoints.
  nav.waitingPath = false
  nav.repathAt = tick + RepathInterval
  nav.waypoints.setLen(0)
  nav.waypointIdx = 0
  try:
    let doc = parseJson(rawJson)
    if doc{"ok"}.getBool() and doc{"nodes"} != nil and doc{"nodes"}.kind == JArray:
      for node in doc["nodes"]:
        nav.waypoints.add PathPoint(
          x: node{"x"}.getFloat(),
          y: node{"y"}.getFloat(),
          z: node{"z"}.getFloat()
        )
  except CatchableError:
    discard

proc stepNav*(view: ActorView, nav: var NavState, input: var ActorInput,
    outQuery: var Option[BotQueryReq]): bool =
  ## Advance walking toward nav's target. Returns true when within radius.
  let dHoriz = dist2(view.x, view.z, nav.targetX, nav.targetZ)
  let dVert = abs(view.y - nav.targetY)
  if dHoriz <= nav.radius and dVert <= max(2.2, nav.radius + 0.5):
    return true

  # Request vanilla pathfinder periodically when farther than 2.5 blocks or blocked.
  # Queries.walkingPath is bounded to +-48 horizontally and +-12 vertically, so for long
  # hikes we request a path to an intermediate point 40 blocks along the direction vector.
  if not nav.waitingPath and dHoriz > 2.5 and
      (nav.waypoints.len == 0 or view.tick >= nav.repathAt or nav.stuckTicks >= 15):
    nav.waitingPath = true
    var reqX = nav.targetX
    var reqZ = nav.targetZ
    var reqY = clamp(nav.targetY, view.y - 10.0, view.y + 10.0)
    if dHoriz > 44.0:
      let scale = 40.0 / dHoriz
      reqX = view.x + (nav.targetX - view.x) * scale
      reqZ = view.z + (nav.targetZ - view.z) * scale
      reqY = view.y
    let req = %*{
      "x": reqX,
      "z": reqZ,
      "targetY": reqY,
      "radius": clamp(nav.radius, 0.5, 4.0)
    }
    outQuery = some(BotQueryReq(kind: "path", payload: $req, radius: 0))

  # Track real horizontal progress (requiring >= 0.8 blocks from anchor so strafe-bouncing
  # against a fence/ledge never resets stuckTicks and traps the bot forever).
  if nav.lastX == 0.0 and nav.lastZ == 0.0:
    nav.lastX = view.x
    nav.lastZ = view.z
  elif dist2(view.x, view.z, nav.lastX, nav.lastZ) < 0.8:
    inc nav.stuckTicks
  else:
    nav.stuckTicks = 0
    nav.lastX = view.x
    nav.lastZ = view.z

  # Advance waypoint index as we pass each node.
  while nav.waypointIdx < nav.waypoints.len:
    let wp = nav.waypoints[nav.waypointIdx]
    if dist2(view.x, view.z, wp.x, wp.z) < 0.75 and abs(view.y - wp.y) < 1.5:
      inc nav.waypointIdx
    else:
      break

  var
    tx = nav.targetX
    ty = nav.targetY
    tz = nav.targetZ
  if nav.waypointIdx < nav.waypoints.len:
    let wp = nav.waypoints[nav.waypointIdx]
    tx = wp.x
    ty = wp.y
    tz = wp.z

  let dx = tx - view.x
  let dz = tz - view.z
  input.yaw = radToDeg(arctan2(-dx, dz)).float32
  input.pitch = 0.0'f32
  input.forward = 1.0'f32
  input.sprint = dHoriz > 4.0 and nav.stuckTicks < 5

  # Jump over 1-block rises or horizontal collisions.
  if (ty > view.y + 0.4 or view.blocked or (nav.stuckTicks > 8 and (view.tick mod 6) == 0)) and view.onGround:
    input.jump = true
  # Gentle sidestep if wedged on a corner.
  if nav.stuckTicks > 14:
    input.strafe = if ((view.tick div 10) mod 2) == 0: 0.7'f32 else: -0.7'f32
  if nav.stuckTicks > MaxStuckTicks:
    nav.failed = true
    nav.failReason = "could not walk around an obstacle"
  false
