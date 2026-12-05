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
