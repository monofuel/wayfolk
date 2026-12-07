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
    stalledCell*: Option[string]
    observed*: bool

  PickupAction* = enum pickupMove, pickupSurvey, pickupDone, pickupBlocked

  PickupStep* = object
    action*: PickupAction
    approach*: Option[PickupApproach]
    stalledCell*: Option[string]

  PickupMotion* = object
    x*, z*, distance*: float
    y*: Option[int]
    cropEdgeDistance*: Option[float]
    jumpTicks*: int
    contact*: bool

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

const
  PickupStandRadius = 0.15
  StandingHeightTolerance = 0.3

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

proc pickupStanceMotion*(drops: openArray[Feet]; stance, source: Feet; radius: float): Option[PickupMotion] =
  ## Approach a previously surveyed standing cell only if a matching drop is within pickup reach.
  let center = Feet(x: stance.x + 0.5, y: stance.y, z: stance.z + 0.5)
  if pickupInReach(drops, center, source, radius):
    some(PickupMotion(x: center.x, z: center.z, y: some(stance.y.int), distance: PickupStandRadius))
  else: none(PickupMotion)

proc pickupStanceReached*(actor, stance: Feet; grounded: bool): bool =
  ## Confirm actual feet at the intended height and column, independently of a path response.
  grounded and floor(actor.x) == floor(stance.x) and floor(actor.z) == floor(stance.z) and
    abs(actor.y - stance.y) < StandingHeightTolerance

proc pickupCell(drop: Feet): string =
  $floor(drop.x).int & "," & $floor(drop.y).int & "," & $floor(drop.z).int

proc pickupApproach*(drops: openArray[Feet]; actor: Feet; grounded: bool;
    radius: float; source: Option[Feet]; unreachable: HashSet[string];
    lastContact = none(Feet)): PickupSelection =
  ## Keep the collection radius around the original cut when that point is supplied.
  var closest: Option[Feet]
  var distance = Inf
  for drop in drops:
    let travel = horizontalDistance(drop, actor)
    let within = if source.isSome: horizontalDistance(drop, source.get()) else: travel
    if within > radius: continue
    result.observed = true
    if lastContact == some(drop):
      result.stalledCell = some(drop.pickupCell)
      continue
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

proc pickupStep*(selection: PickupSelection; complete, canSurvey: bool): PickupStep =
  ## A partial empty snapshot cannot confirm that the targeted drops are gone.
  result.approach = selection.approach
  result.stalledCell = selection.stalledCell
  result.action =
    if selection.approach.isSome: pickupMove
    elif not complete and canSurvey: pickupSurvey
    elif complete and not selection.observed: pickupDone
    else: pickupBlocked

proc pickupMotion*(approach: PickupApproach, lowerStand: bool): PickupMotion =
  ## Give the actor its actual walk or jump. Ledge approaches only stage a later pickup.
  let drop = approach.drop
  case approach.mode
  of jumpFromBelow:
    return PickupMotion(jumpTicks: 6)
  of approachLedge:
    return PickupMotion(x: drop.x, z: drop.z, distance: 1.2)
  of checkLowerGround:
    if lowerStand:
      return PickupMotion(x: floor(drop.x) + 0.5, z: floor(drop.z) + 0.5,
        y: some(floor(drop.y).int), distance: 0.15, contact: true)
  of walk: discard
  PickupMotion(x: drop.x, z: drop.z, distance: 0.35, cropEdgeDistance: some(1.2), contact: true)
