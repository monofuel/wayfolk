## Choose a nearby observed item and the movement needed to collect it.

import
  std/[math, options, sets],
  ../terrain_skills

type
  PickupMode* = enum walk, jumpFromBelow, approachLedge, checkLowerGround

  PickupApproach* = object
    drop*: Feet
    mode*: PickupMode
    dx*, dy*, dz*: int
    cellKey*: string

  PickupSelection* = object
    approach*: Option[PickupApproach]
    observed*: bool

  PickupSource* = object
    x*, z*: float64

  PickupRead* = object
    radius*: float64
    source*: Option[PickupSource]
    items*: seq[string]

  PickupDrop* = object
    x*, y*, z*: float64
    item*: string
    count*: int

  PickupAnswer* = object
    ok*, complete*: bool
    drops*: seq[PickupDrop]
    error*: string

proc horizontalDistance(a, b: Feet): float =
  let (dx, dz) = (a.x - b.x, a.z - b.z)
  sqrt(dx * dx + dz * dz)

proc pickupInReach*(drops: openArray[Feet]; stance, source: Feet; radius: float): bool =
  ## Use the vanilla pickup box from a verified standing cell beside an overhang.
  const
    HorizontalReach = 1.4
    ReachBelow = 0.5
    ReachAbove = 2.3
  for drop in drops:
    if horizontalDistance(drop, source) <= radius and
        abs(drop.x - stance.x) <= HorizontalReach and abs(drop.z - stance.z) <= HorizontalReach and
        drop.y >= stance.y - ReachBelow and drop.y <= stance.y + ReachAbove:
      return true

proc pickupCell(drop: Feet): string =
  $floor(drop.x).int & "," & $floor(drop.y).int & "," & $floor(drop.z).int

proc pickupApproach*(drops: openArray[Feet]; actor: Feet; grounded: bool;
    radius: float; source: Option[Feet]; unreachable: HashSet[string]): PickupSelection =
  ## Keep the collection radius around the original cut when that point is supplied.
  var closest: Option[Feet]
  var distance = Inf
  for drop in drops:
    let travel = horizontalDistance(drop, actor)
    let within = if source.isSome: horizontalDistance(drop, source.get()) else: travel
    if within > radius: continue
    result.observed = true
    if travel > distance or drop.pickupCell in unreachable: continue
    closest = some(drop)
    distance = travel
  if closest.isNone: return
  let drop = closest.get()
  var approach = PickupApproach(drop: drop, cellKey: drop.pickupCell)
  if drop.y > actor.y + 1.5 and drop.y < actor.y + 3.5:
    approach.mode = if distance < 1.5 and grounded: jumpFromBelow else: approachLedge
  elif drop.y < actor.y - 0.5:
    approach.mode = checkLowerGround
    approach.dx = floor(drop.x).int - floor(actor.x).int
    approach.dy = floor(drop.y).int - floor(actor.y).int
    approach.dz = floor(drop.z).int - floor(actor.z).int
  result.approach = some(approach)
