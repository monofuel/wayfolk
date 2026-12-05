## Find safe stances for signs attached to an observed chest.

import
  std/[algorithm, strutils, tables],
  ../terrain_skills

type LabelStance* = object
  x*, y*, z*, dx*, dz*, face*, standY*: int
  facing*: string

const ChestSides = [(0, 1, 3, "south"), (-1, 0, 4, "west"),
  (0, -1, 2, "north"), (1, 0, 5, "east")]

proc labelStances*(site: ObservedBox, chest: TerrainCell, feet: Feet): seq[LabelStance] =
  ## Rank supported approaches to free or already signed chest faces.
  if site.blocks.getOrDefault(chest) != "chest": return
  let (x, y, z) = chest
  for (dx, dz, face, name) in ChestSides:
    let (sx, sz) = (x + dx, z + dz)
    let blockName = site.blocks.getOrDefault((sx, y, sz))
    if blockName notin ["", "air", "snow"] and not blockName.endsWith("_wall_sign"): continue
    for standY in [y, y - 1]:
      if not site.standable((sx, standY, sz)): continue
      result.add LabelStance(x: sx, y: y, z: sz, dx: dx, dz: dz, face: face,
        standY: standY, facing: name)
      break
  proc distance(pos: LabelStance): float =
    let dx = pos.x.float + 0.5 - feet.x
    let dz = pos.z.float + 0.5 - feet.z
    dx * dx + dz * dz
  result.sort(proc(a, b: LabelStance): int = cmp(distance(a), distance(b)))
