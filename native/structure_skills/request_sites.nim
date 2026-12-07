## Choose an observed natural footprint for the player's retained structure.

import
  std/[math, options, tables],
  ../[structure_skills, terrain_skills],
  ../observations/queries

type
  StructureSiteCandidate* = object
    origin*: BlockPosition
    bounds*: seq[int]

  StructureSitePlan* = object
    cells*: seq[BlockPosition]
    spots*: seq[Feet]
    bounds*: seq[int]
    placed*: int

const LocalSiteOffsets = [(4, 0), (-4, 0), (0, 4), (0, -4)]

proc structureSiteCandidates*(anchor: Feet, spec: StructureSpec): seq[StructureSiteCandidate] =
  ## Preserve the nearby candidate order and survey the entire foundation and perimeter.
  if spec.structureProblem() != "": return
  for (dx, dz) in LocalSiteOffsets:
    let
      x = floor(anchor.x).int + dx - spec.width div 2
      y = floor(anchor.y).int
      z = floor(anchor.z).int + dz - spec.depth div 2
    result.add StructureSiteCandidate(origin: BlockPosition(x: x, y: y, z: z),
      bounds: @[x - 1, y - 1, z - 1, x + spec.width, y + spec.height + 1, z + spec.depth])

proc clearStructurePlan*(candidate: StructureSiteCandidate, spec: StructureSpec, observed: ObservedBox,
    occupied: proc(x, z: int): bool): Option[StructureSitePlan] =
  ## Require observed natural support, clearance and unoccupied ground before binding an exact site.
  if spec.structureProblem() != "": return
  let origin = candidate.origin
  for dx in -1..spec.width:
    for dz in -1..spec.depth:
      let
        x = origin.x + dx
        z = origin.z + dz
        ground = observed.blocks.getOrDefault((x, origin.y - 1, z))
      if not observed.standable((x, origin.y, z)) or not ground.naturalFieldGround() or occupied(x, z):
        return
  var plan = StructureSitePlan(bounds: candidate.bounds)
  for offset in spec.structureCells():
    let point: TerrainCell = (origin.x + offset.x, origin.y + offset.y, origin.z + offset.z)
    if point in observed.blocks: return
    plan.cells.add BlockPosition(x: point.x, y: point.y, z: point.z)
  for dx in -1..spec.width:
    for dz in -1..spec.depth:
      if dx == -1 or dx == spec.width or dz == -1 or dz == spec.depth:
        plan.spots.add Feet(x: (origin.x + dx).float + 0.5, y: origin.y.float, z: (origin.z + dz).float + 0.5)
  some(plan)
