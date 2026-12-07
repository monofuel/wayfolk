## Rank level footprints using only the terrain received by the actor.

import
  std/[algorithm, options, tables],
  ../[pasture_skills, terrain_skills],
  ./[building, portals, survey]

type
  LevelSiteKind* = enum
    buildingSite, pastureSite, portalSite

  LevelSiteShape* = object
    footprint*: Footprint
    origin*: Option[Feet]
    range*: float

  LevelSiteRegion* = object
    x0*, x1*, y0*, y1*, z0*, z1*: int

  LevelSiteBlock* = object
    x*, y*, z*: int
    name*: string

  LevelSiteCandidate* = object
    x*, y*, z*, d*: int
    protection*: Footprint

const
  LevelSiteRadius = 14
  LevelSiteDrop = 4
  LevelSiteRise = 4
  LevelSiteHeadroom = 5
  LevelSitePage = 16
  LevelSitePathChecks* = 8

proc levelSiteRegions*(center: TerrainCell, shape: Option[LevelSiteShape]): seq[LevelSiteRegion] =
  ## Include each candidate's full footprint in the existing bounded terrain survey.
  let
    offset = shape.get(LevelSiteShape(footprint: Footprint(x0: -3, x1: 3, z0: -3, z1: 3))).footprint
    radius = LevelSiteRadius + max(max(abs(offset.x0), abs(offset.x1)), max(abs(offset.z0), abs(offset.z1)))
  for x in countup(center.x - radius, center.x + radius, LevelSitePage):
    for z in countup(center.z - radius, center.z + radius, LevelSitePage):
      result.add LevelSiteRegion(x0: x, x1: min(x + LevelSitePage - 1, center.x + radius),
        y0: center.y - LevelSiteDrop, y1: center.y + LevelSiteRise + LevelSiteHeadroom,
        z0: z, z1: min(z + LevelSitePage - 1, center.z + radius))

proc openCover(kind: LevelSiteKind, name: string): bool =
  case kind
  of buildingSite: name.replaceableSite
  of pastureSite: name.pastureAir
  of portalSite: name.portalCover

proc supportedGround(kind: LevelSiteKind, name: string): bool =
  case kind
  of buildingSite: name.naturalFloor
  of pastureSite: name.pastureGround
  of portalSite: name.portalGround

proc levelSiteCandidates*(kind: LevelSiteKind, center: TerrainCell, shape: Option[LevelSiteShape],
    observed: openArray[LevelSiteBlock]): seq[LevelSiteCandidate] =
  ## Unknown columns and windows spanning different levels provide no evidence of a site.
  let
    limit = shape.get(LevelSiteShape(footprint: Footprint(x0: -3, x1: 3, z0: -3, z1: 3)))
    footprint = limit.footprint
    protectedArea = if shape.isSome: footprint else: Footprint(x0: -2, x1: 2, z0: -2, z1: 2)
  var top: Table[tuple[x, z: int], LevelSiteBlock]
  for cell in observed:
    let column = (cell.x, cell.z)
    if not kind.openCover(cell.name) and (column notin top or cell.y > top[column].y):
      top[column] = cell
  var floors: Table[tuple[x, z: int], int]
  for column, cell in top:
    if cell.y <= center.y + LevelSiteRise and kind.supportedGround(cell.name):
      floors[column] = cell.y
  proc level(x, z: int): Option[int] =
    if (x, z) notin floors: return
    if limit.origin.isSome:
      let
        origin = limit.origin.get()
        dx = x.float + 0.5 - origin.x
        dz = z.float + 0.5 - origin.z
      if dx * dx + dz * dz > limit.range * limit.range: return
    let height = floors[(x, z)]
    for dx in footprint.x0..footprint.x1:
      for dz in footprint.z0..footprint.z1:
        let cell = (x + dx, z + dz)
        if cell notin floors or floors[cell] != height: return
    some(height)
  for x in center.x - LevelSiteRadius..center.x + LevelSiteRadius:
    for z in center.z - LevelSiteRadius..center.z + LevelSiteRadius:
      let height = level(x, z)
      if height.isNone: continue
      let (dx, dz) = (x - center.x, z - center.z)
      result.add LevelSiteCandidate(x: x, y: height.get(), z: z, d: dx * dx + dz * dz,
        protection: Footprint(x0: x + protectedArea.x0, x1: x + protectedArea.x1,
          z0: z + protectedArea.z0, z1: z + protectedArea.z1))
  result.sort(proc(a, b: LevelSiteCandidate): int = cmp(a.d, b.d))
