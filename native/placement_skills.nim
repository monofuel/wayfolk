## Plan survival placements from the blocks observed by either actor.

import
  std/[math, options],
  terrain_skills

type
  PlacementPoint* = array[3, float64]
  SolidCell* = proc(cell: TerrainCell): bool {.closure.}
  PlacementFace* = object
    cell*: TerrainCell
    aim*: PlacementPoint
    face*, order*: int

  SnowPlacementProbe* = object
    x*, y*, z*: float64
    axis*, target*, behind*: int

  TopUseAim* = object
    x*, y*, z*: float64
    attempts*: int

  OrdinaryTopUseOutcome* = enum
    topUseApplied, topUseRetry, topUseFailed

proc rayClear*(solid: SolidCell, eye, aim: PlacementPoint, support: TerrainCell, reach: float): bool =
  ## Follow the voxel crossings up to the selected block face or first obstruction.
  let delta = [aim[0] - eye[0], aim[1] - eye[1], aim[2] - eye[2]]
  if not (delta[0]^2 + delta[1]^2 + delta[2]^2 <= reach^2): return false
  var current: array[3, int]
  var step: array[3, int]
  var stride, crossing: PlacementPoint
  for axis in 0..2:
    current[axis] = floor(eye[axis]).int
    step[axis] = if delta[axis] > 0: 1 else: -1
    if delta[axis] == 0:
      stride[axis] = Inf
      crossing[axis] = Inf
    else:
      stride[axis] = abs(1 / delta[axis])
      let boundary = current[axis].float + (if step[axis] > 0: 1.0 else: 0.0)
      crossing[axis] = (boundary - eye[axis]) / delta[axis]
  const Epsilon = 0.00001
  while true:
    let cell: TerrainCell = (current[0], current[1], current[2])
    if cell == support: return true
    if solid(cell): return false
    let next = min(crossing[0], min(crossing[1], crossing[2]))
    if next >= 1 - Epsilon: return true
    for axis in 0..2:
      if crossing[axis] <= next + Epsilon:
        current[axis] += step[axis]
        crossing[axis] += stride[axis]

proc placementFace*(solid: SolidCell, eye: PlacementPoint, target: TerrainCell, reach: float,
    after: int, visible, belowOnly: bool): Option[PlacementFace] =
  ## Prefer the support below the cell, then try alternate faces in their existing order.
  for index, offset in Neighbours:
    if index < after or (belowOnly and index != 0): continue
    let (x, y, z) = offset
    let support: TerrainCell = (target.x + x, target.y + y, target.z + z)
    if not solid(support): continue
    let aim = [target.x.float + 0.5 + x.float * 0.5, target.y.float + 0.5 + y.float * 0.5,
      target.z.float + 0.5 + z.float * 0.5]
    let dx = eye[0] - aim[0]
    let dy = eye[1] - aim[1]
    let dz = eye[2] - aim[2]
    if -(dx * x.float + dy * y.float + dz * z.float) > 0.05 and
        sqrt(dx^2 + dy^2 + dz^2) <= reach - 0.25 and
        (not visible or solid.rayClear(eye, aim, support, reach)):
      return some(PlacementFace(cell: support, aim: aim, face: index xor 1, order: index + 1))

proc placementAims*(solid: SolidCell; eye: PlacementPoint; support: PlacementFace;
    reach: float): seq[PlacementPoint] =
  ## Try the center first, then nearby points on the same reachable support face.
  for (a, b) in [(0.0, 0.0), (0.25, 0.0), (-0.25, 0.0), (0.0, 0.25), (0.0, -0.25)]:
    var point = support.aim
    case support.face
    of 0, 1:
      point[0] += a
      point[2] += b
    of 2, 3:
      point[0] += a
      point[1] += b
    of 4, 5:
      point[2] += a
      point[1] += b
    else: return
    if solid.rayClear(eye, point, support.cell, reach): result.add point

proc placementHit*(target, support, seen: TerrainCell; wantedFace, actualFace: int;
    replaceable: bool): bool =
  ## Accept the actual support face or a hit on the replaceable target itself.
  (seen == support and actualFace == wantedFace) or (seen == target and replaceable)

proc topUseAim*(target: TerrainCell; ordinary: bool; height = 0.9): TopUseAim =
  ## Preserve the top-face aim and allow one slot refresh for ordinary placement.
  TopUseAim(x: target.x.float + 0.5, y: target.y.float + height, z: target.z.float + 0.5,
    attempts: if ordinary: 2 else: 1)

proc topUseHit*(target, seen: TerrainCell; face: int; actual: string; original: Option[string]): bool =
  ## Require the exact block and its top, including the old material for a retained edit.
  seen == target and face == 1 and (original.isNone or actual == original.get())

proc ordinaryPlacementNeedsSlotRefresh*(applied: bool, reason: string): bool =
  ## Refresh a selected slot only when the game refused the ordinary stack before use.
  not applied and reason == "the ordinary block supply changed"

proc ordinaryTopUseOutcome*(reported: Option[string]; expected, reason: string): OrdinaryTopUseOutcome =
  ## Confirm the game result or permit a fresh slot only for a supply change.
  if reported.isSome:
    return if reported.get() == expected: topUseApplied else: topUseFailed
  if ordinaryPlacementNeedsSlotRefresh(false, reason): topUseRetry else: topUseFailed

proc placementReadOffset*(feet: PlacementPoint; target: TerrainCell): TerrainCell =
  ## Read the same world cell from the current actor-relative block snapshot.
  (target.x - floor(feet[0]).int, target.y - floor(feet[1]).int, target.z - floor(feet[2]).int)

proc bodyOverlaps*(feet: PlacementPoint, cell: TerrainCell): bool =
  ## Test the standing actor's collision box against a full block.
  cell.x.float < feet[0] + 0.3 and cell.x.float + 1 > feet[0] - 0.3 and
    cell.y.float < feet[1] + 1.8 and cell.y.float + 1 > feet[1] and
    cell.z.float < feet[2] + 0.3 and cell.z.float + 1 > feet[2] - 0.3

proc snowPlacementProbe*(feet: PlacementPoint, cell: TerrainCell): SnowPlacementProbe =
  ## Probe beyond a snow layer from the actor's dominant approach axis.
  let
    dx = feet[0] - cell.x.float64 - 0.5
    dz = feet[2] - cell.z.float64 - 0.5
  result = SnowPlacementProbe(x: cell.x.float64 + 0.5, y: cell.y.float64 + 0.2, z: cell.z.float64 + 0.5)
  if abs(dx) >= abs(dz):
    result.axis = 0
    result.target = cell.x
    result.behind = if dx < 0: 1 else: -1
    result.x = cell.x.float64 + (if dx < 0: 0.99 else: 0.01)
  else:
    result.axis = 2
    result.target = cell.z
    result.behind = if dz < 0: 1 else: -1
    result.z = cell.z.float64 + (if dz < 0: 0.99 else: 0.01)

proc snowRayContinues*(probe: SnowPlacementProbe, observed: int): bool =
  ## A hit behind the selected cell confirms the ray passed the thin layer.
  if probe.behind > 0: observed > probe.target else: observed < probe.target
