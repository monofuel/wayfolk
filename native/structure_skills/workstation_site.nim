## Select workstation locations from an observed floor and placement ray.

import
  std/[math, options, tables],
  ../[placement_skills, terrain_skills],
  ./building

type WorkstationConstraints* = object
  preferred*, excluded*: Option[TerrainCell]
  footprint*: Option[Footprint]

const NearbySites = [(2, 0), (-2, 0), (0, 2), (0, -2), (2, 2), (-2, -2)]

proc workstationSites*(site: ObservedBox, feet: Feet, reach: float,
    sites = WorkstationConstraints()): seq[TerrainCell] =
  ## Find positions that can be reached from the current stance without editing the site.
  let (x, y, z) = (floor(feet.x).int, floor(feet.y + 0.05).int, floor(feet.z).int)
  let eye = [feet.x, feet.y + 1.27, feet.z]
  let solid: SolidCell = proc(cell: TerrainCell): bool =
    let name = site.blocks.getOrDefault(cell)
    name != "" and not name.passableBody()
  for (dx, dz) in NearbySites:
    let cell: TerrainCell = (x + dx, y, z + dz)
    if sites.excluded.isSome and sites.excluded.get() == cell: continue
    if sites.footprint.isSome:
      let area = sites.footprint.get()
      if cell.x in area.x0..area.x1 and cell.z in area.z0..area.z1: continue
    let head: TerrainCell = (cell.x, y + 1, cell.z)
    let support: TerrainCell = (cell.x, y - 1, cell.z)
    if not site.clearBodyAt(cell) or not site.clearBodyAt(head): continue
    if site.blocks.getOrDefault(cell) notin ["", "air", "cave_air"] or
        site.blocks.getOrDefault(head) notin ["", "air", "cave_air"] or
        not site.blocks.getOrDefault(support).clearSupport(): continue
    if placementFace(solid, eye, cell, reach, 0, visible = true, belowOnly = true).isSome:
      if sites.preferred.isSome and sites.preferred.get() == cell:
        result.insert(cell, 0)
      else:
        result.add cell

proc workstationOccupied*(cell: TerrainCell, player: Feet): bool =
  ## Leave room for a player standing in or immediately beside the proposed cell.
  let (dx, dz) = (player.x - cell.x.float - 0.5, player.z - cell.z.float - 0.5)
  dx * dx + dz * dz < 1 and abs(player.y - cell.y.float) < 2

proc levelWorkstationStance*(y: float, grounded: bool): bool =
  grounded and abs(y - floor(y + 0.05)) <= 0.2
