## Determine ordinary pillar movement from the actor's live feet and velocity.

import
  std/[math, options]

type
  PillarCell* = object
    x*, y*, z*: int
    key*: string

  PillarPose* = object
    x*, y*, z*, vx*, vz*: float64
    grounded*: bool

  PillarCentering* = object
    x*, z*, speed*: float64
    centered*, walkFirst*: bool

  PillarHeight* = object
    jump*, clearsPlacement*, landedAbove*, settledBelow*: bool

  TemporarySoilCell* = object
    x*, y*, z*, dx*, dz*: int

proc pillarCell*(x, y, z: int): PillarCell =
  ## Keep the existing coordinate key used by saved owned placements.
  PillarCell(x: x, y: y, z: z, key: $x & "," & $y & "," & $z)

proc pillarCell*(pose: PillarPose, offset: int): PillarCell =
  ## Use the built-in feet rounding for whole blocks and watched supports.
  pillarCell(floor(pose.x).int, floor(pose.y + 0.01).int + offset, floor(pose.z).int)

proc centerDistance(column: PillarCell, pose: PillarPose): float64 =
  ## Measure the horizontal gap to the center of the exact block.
  let
    dx = column.x.float64 + 0.5 - pose.x
    dz = column.z.float64 + 0.5 - pose.z
  sqrt(dx * dx + dz * dz)

proc highestNearbyPillar*(owned: openArray[PillarCell], pose: PillarPose): Option[PillarCell] =
  ## Start descent above an owned nearby column only.
  for cell in owned:
    if cell.centerDistance(pose) < 1.5 and (result.isNone or cell.y > result.get().y):
      result = some(cell)

proc pillarCentering*(column: PillarCell, pose: PillarPose, requireGround: bool): PillarCentering =
  ## Slow down on the exact block center before issuing jump or descent.
  let distance = column.centerDistance(pose)
  result.x = column.x.float64 + 0.5
  result.z = column.z.float64 + 0.5
  result.centered = distance < 0.05 and pose.vx * pose.vx + pose.vz * pose.vz < 0.0001 and
    (not requireGround or pose.grounded)
  result.walkFirst = distance >= 0.15
  if distance >= 0.05: result.speed = min(0.3, distance)

proc pillarHeight*(reference: int, pose: PillarPose): PillarHeight =
  ## Wait for actual airborne clearance and actual grounded placement or descent.
  let y = reference.float64
  PillarHeight(jump: pose.grounded and pose.y < y + 0.3,
    clearsPlacement: pose.y >= y + 1.05,
    landedAbove: pose.grounded and floor(pose.y + 0.01).int == reference + 1,
    settledBelow: pose.grounded and pose.y <= y + 0.01)

proc pillarPlacementCover*(observed: string): Option[string] =
  ## Bind the ordinary placement to the actual replaceable block below the jump.
  case observed
  of "air", "cave_air", "void_air": some("air")
  of "snow", "grass", "fern", "dead_bush": some(observed)
  else: none(string)

proc temporarySoilCells*(pose: PillarPose): seq[TemporarySoilCell] =
  ## Keep the original ring of foot-level dirt candidates away from the actor's support.
  let floor = pose.pillarCell(-1)
  for dx in -3..3:
    for dz in -3..3:
      if max(abs(dx), abs(dz)) >= 2:
        result.add TemporarySoilCell(x: floor.x + dx, y: floor.y, z: floor.z + dz, dx: dx, dz: dz)
