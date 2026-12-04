## Choose physically supported stances for a requested structure cell.

import
  std/[algorithm, options, tables],
  ../[placement_skills, terrain_skills]

proc canPlaceStructure*(solid: SolidCell; stance: Feet; target: TerrainCell; eyeHeight, reach: float): bool =
  ## Confirm body clearance and a visible support face from the actual stance.
  let feet = [stance.x, stance.y, stance.z]
  let eye = [stance.x, stance.y + eyeHeight, stance.z]
  not bodyOverlaps(feet, target) and placementFace(solid, eye, target, reach, 0, true, false).isSome

proc structureStances*(survey: ObservedBox; actor: Feet; target: TerrainCell;
    eyeHeight, reach: float): seq[Feet] =
  ## Walkable lower layers can support placement after Minecraft confirms them.
  let solid = proc(cell: TerrainCell): bool =
    cell in survey.blocks and not survey.blocks[cell].passableBody
  for y in survey.low.y + 1 .. survey.high.y - 1:
    for x in survey.low.x .. survey.high.x:
      for z in survey.low.z .. survey.high.z:
        let stance = Feet(x: x.float + 0.5, y: y.float, z: z.float + 0.5)
        if survey.standable((x, y, z)) and solid.canPlaceStructure(stance, target, eyeHeight, reach):
          result.add stance
  proc distanceSquared(point: Feet): float =
    let
      dx = point.x - actor.x
      dy = point.y - actor.y
      dz = point.z - actor.z
    dx * dx + dy * dy + dz * dz
  result.sort(proc(a, b: Feet): int = cmp(distanceSquared(a), distanceSquared(b)))
