## Choose a nearby observed item and the movement needed to collect it.

import
  std/[math, options],
  ../terrain_skills

type
  PickupMode* = enum walk, jumpFromBelow, approachLedge, checkLowerGround

  PickupApproach* = object
    drop*: Feet
    mode*: PickupMode
    dx*, dy*, dz*: int

proc horizontalDistance(a, b: Feet): float =
  let (dx, dz) = (a.x - b.x, a.z - b.z)
  sqrt(dx * dx + dz * dz)

proc pickupApproach*(drops: openArray[Feet]; actor: Feet; grounded: bool;
    radius: float; source: Option[Feet]): Option[PickupApproach] =
  ## Keep the collection radius around the original cut when that point is supplied.
  var closest: Option[Feet]
  var distance = Inf
  for drop in drops:
    let travel = horizontalDistance(drop, actor)
    let within = if source.isSome: horizontalDistance(drop, source.get()) else: travel
    if within <= radius and travel <= distance:
      closest = some(drop)
      distance = travel
  if closest.isNone: return none(PickupApproach)
  let drop = closest.get()
  var approach = PickupApproach(drop: drop)
  if drop.y > actor.y + 1.5 and drop.y < actor.y + 3.5:
    approach.mode = if distance < 1.5 and grounded: jumpFromBelow else: approachLedge
  elif drop.y < actor.y - 0.5:
    approach.mode = checkLowerGround
    approach.dx = floor(drop.x).int - floor(actor.x).int
    approach.dy = floor(drop.y).int - floor(actor.y).int
    approach.dz = floor(drop.z).int - floor(actor.z).int
  some(approach)
