## Select workstation locations from an observed floor and placement ray.

import
  std/[math, options, tables],
  ../[placement_skills, terrain_skills]

const NearbySites = [(2, 0), (-2, 0), (0, 2), (0, -2), (2, 2), (-2, -2)]

proc workstationSites*(site: ObservedBox, feet: Feet, reach: float): seq[TerrainCell] =
  ## Find positions that can be reached from the current stance without editing the site.
  let (x, y, z) = (floor(feet.x).int, floor(feet.y + 0.05).int, floor(feet.z).int)
  let eye = [feet.x, feet.y + 1.27, feet.z]
  let solid: SolidCell = proc(cell: TerrainCell): bool =
    let name = site.blocks.getOrDefault(cell)
    name != "" and not name.passableBody()
  for (dx, dz) in NearbySites:
    let cell: TerrainCell = (x + dx, y, z + dz)
    let head: TerrainCell = (cell.x, y + 1, cell.z)
    let support: TerrainCell = (cell.x, y - 1, cell.z)
    if not site.clearBodyAt(cell) or not site.clearBodyAt(head): continue
    if site.blocks.getOrDefault(cell) notin ["", "air", "cave_air"] or
        site.blocks.getOrDefault(head) notin ["", "air", "cave_air"] or
        not site.blocks.getOrDefault(support).clearSupport(): continue
    if placementFace(solid, eye, cell, reach, 0, visible = true, belowOnly = true).isSome:
      result.add cell
