## Resolve ordinary movement through observed support, shallow water and gates.

import
  std/[math, options, strutils],
  ../terrain_skills,
  ./walking

type
  WalkingMotionKind* = enum
    wmOrdinary = "ordinary", wmGate = "gate", wmWater = "water", wmRise = "rise",
    wmDescent = "descent", wmBlocked = "blocked"

  WalkingMotion* = object
    kind*: WalkingMotionKind
    x*, z*, speed*: float64
    jump*: bool

  WalkingRiseStep* = enum riseBlocked, riseWalk, riseJump

  WalkingStall* = enum walkingProgressing, walkingTryDetour, walkingRecover

proc walkingFeetLevel*(at: Feet, onGround: bool, blockName: string): int =
  ## Minecraft reports feet inside the cell of partial-height supports.
  let
    base = floor(at.y)
    fraction = at.y - base
    pathHeight = blockName in ["dirt_path", "farmland"]
    chestHeight = blockName in ["chest", "trapped_chest", "ender_chest"] and abs(fraction - 0.875) < 0.05
    slabHeight = blockName.endsWith("_slab") and abs(fraction - 0.5) < 0.05
  if onGround and (pathHeight or chestHeight or slabHeight): base.int + 1
  else: floor(at.y + 0.01).int

proc reachedWalkingLevel*(at: Feet, onGround: bool, level: float64, waterStep: bool,
    blockName, levelBlock, support: string): bool =
  ## Accept the same partial support and shallow-water arrivals as ordinary walking.
  if waterStep and blockName == "water" and at.y >= level - 0.2 and at.y <= level + 1.2: return true
  if not onGround: return false
  if abs(at.y - level) <= 0.2: return true
  if blockName.endsWith("_slab") and level == at.walkingFeetLevel(onGround, blockName).float64 and
      abs(at.y - floor(at.y) - 0.5) < 0.05: return true
  at.y >= level and at.y < level + 1 and levelBlock == "snow" and
    support.len > 0 and support notin ["water", "lava"] and not support.passableBody

proc walkingMotion*(at: Feet, onGround: bool, destination: WalkNode, distance: float64,
    blockName: string, waterStep, collided: bool, gate: Option[WalkNode]): WalkingMotion =
  ## Leave all physical input to the adapter after choosing the observed transition.
  result = WalkingMotion(x: destination.x, z: destination.z, speed: min(1.0, distance * 2))
  let rise = destination.y - at.y
  if gate.isSome and onGround and abs(rise) <= 0.2:
    let point = gate.get()
    if abs(at.x - point.x) > 1.3 or abs(at.z - point.z) > 1.3 or
        abs(destination.x - point.x) > 1.01 or abs(destination.z - point.z) > 1.01:
      result.kind = wmBlocked
    else: result.kind = wmGate
  elif waterStep or blockName == "water":
    result.kind = wmWater
    result.jump = destination.y > at.y + 0.2
  elif onGround and (blockName in ["dirt_path", "farmland"] or blockName.endsWith("_slab")) and
      destination.y > at.y + 0.2 and rise <= 1.2 and distance <= 1.5:
    result.kind = wmRise
    result.speed = 1
    result.jump = rise > 0.6
    if collided:
      # Move the aim closer after a collision to recenter in narrow openings.
      let
        dx = destination.x - at.x
        dz = destination.z - at.z
      if abs(dx) >= abs(dz): result.x = at.x + clamp(dx, -0.2, 0.2)
      else: result.z = at.z + clamp(dz, -0.2, 0.2)
  elif at.y > destination.y + 0.2 and at.y <= destination.y + 3: result.kind = wmDescent

proc gateWalkable*(gate, support, body, head: string, opened, bodyAtGate: bool): bool =
  ## Recheck the exact gate and both body cells immediately before moving.
  opened and gate.endsWith("_fence_gate") and support.len > 0 and
    not support.passableBody and support notin ["water", "lava"] and
    not support.endsWith("_fence") and not support.endsWith("_wall") and not support.endsWith("_fence_gate") and
    body.len > 0 and (body.passableBody or bodyAtGate) and head.passableBody

proc walkingRiseStep*(support, body, head: string; jumpPreferred, collided: bool): WalkingRiseStep =
  ## Require current foot support and body clearance before walking or jumping onto a rise.
  if support == "" or support in ["water", "lava"] or support.passableBody or
      not body.passableBody or not head.passableBody:
    return riseBlocked
  if jumpPreferred or (body == "snow" and collided): riseJump else: riseWalk

proc walkingJumpClear*(current, target: string): bool =
  ## Confirm the player's and the destination's actual extra headroom immediately before jumping.
  current.passableBody and target.passableBody

proc movementInvalidatesPath*(before, after: Feet): bool =
  ## Replan when another physical action has moved the actor out of the current path leg.
  let
    dx = after.x - before.x
    dz = after.z - before.z
  dx * dx + dz * dz > 1.0 or abs(after.y - before.y) > 0.5

proc walkingProgressed*(best, observed: float): bool =
  ## Require sustained horizontal progress before refreshing the stall timer.
  observed < best - 0.3

proc walkingStall*(since, tick: int64): WalkingStall =
  ## Keep the existing detour and recovery deadlines tied to actual progress.
  let elapsed = tick - since
  if elapsed > 60: walkingRecover
  elif elapsed > 10: walkingTryDetour
  else: walkingProgressing
