## Geometry and exact placement decisions for observed Nether portals.

import
  std/[options, sets, tables],
  ../[crafting_skills, terrain_skills],
  ./[building, survey]

type
  PortalPoint* = object
    x*, y*, z*: int

  PortalFootprint* = object of Footprint
    y0*, y1*: int

  PortalPlan* = object
    x*, y*, z*: int
    footprint*: PortalFootprint
    cells*: seq[BlueprintCell]

  PortalFrame* = object
    x*, y*, z*: int
    axis*: string

  PortalArrival* = object
    frame*: Option[PortalFrame]
    reason*: string

  PortalIgnition* = object
    ignitionSlot*, toolDamage*, toolMaxDamage*: int

proc portalIgnitionTool*(item: string, custom: Option[bool], damage, maximum: int): bool =
  ## Keep the ordinary observed working tool distinct from named or last-use copies.
  item == "flint_and_steel" and custom == some(false) and damage >= 0 and maximum - damage >= 2

proc portalAir*(name: string): bool =
  ## Recognize the ordinary empty block states in a portal opening.
  name in ["", "air", "cave_air", "void_air"]

proc portalCover*(name: string): bool =
  ## Restrict site clearing to air and the existing removable thin vegetation.
  name.portalAir or name.replaceableSite

proc portalGround*(name: string): bool =
  ## Recognize the supported, non-falling terrain of an ordinary new site.
  name in ["grass_block", "dirt", "stone", "cobblestone", "deepslate", "podzol"]

proc portalFootprint*(site: TerrainCell): PortalFootprint =
  ## Reserve the original area for the frame, its approaches and overhead room.
  PortalFootprint(x0: site.x - 2, x1: site.x + 5, y0: site.y, y1: site.y + 6,
    z0: site.z - 3, z1: site.z + 3)

proc portalPlan*(site: TerrainCell, observed: Table[TerrainCell, string]): Option[PortalPlan] =
  ## Verify the whole scanned site and return the full fourteen-block frame.
  let footprint = portalFootprint(site)
  for x in footprint.x0..footprint.x1:
    for z in footprint.z0..footprint.z1:
      if not observed.getOrDefault((x, site.y, z)).portalGround: return
      for y in site.y + 1..footprint.y1:
        if not observed.getOrDefault((x, y, z)).portalCover: return
  var plan = PortalPlan(x: site.x, y: site.y + 1, z: site.z, footprint: footprint)
  for y in 0..4:
    for x in 0..3:
      if y in [0, 4] or x in [0, 3]:
        plan.cells.add BlueprintCell(x: plan.x + x, y: plan.y + y, z: plan.z, item: "obsidian")
  some(plan)

proc portalPlacement*(observed: string, before, carried: int64): WorkstationPlacement =
  ## Reuse exact ordinary material debit while honoring the original site-cover rule.
  let blockName = if observed.len > 0 and observed.portalCover: "air" else: observed
  workstationPlacement("obsidian", blockName, before, carried)

proc portalPoint(frame: PortalFrame, u, v: int): TerrainCell =
  ## Convert an aperture-relative coordinate into an actual world position.
  if frame.axis == "x": (frame.x + u, frame.y + v, frame.z)
  else: (frame.x, frame.y + v, frame.z + u)

proc insidePortal*(frame: PortalFrame, at: TerrainCell): bool =
  ## Restrict a portal touch to its own two-by-three opening.
  for u in 0..1:
    for v in 0..2:
      if frame.portalPoint(u, v) == at: return true

proc portalFrameIssue*(frame: PortalFrame, observed: Table[TerrainCell, string]): string =
  ## Verify the lit opening and its actual base, roof and side columns.
  for u in 0..1:
    for v in 0..2:
      if observed.getOrDefault(frame.portalPoint(u, v)) != "nether_portal":
        return "the observed portal is no longer lit"
    for v in [-1, 3]:
      if observed.getOrDefault(frame.portalPoint(u, v)) != "obsidian":
        return "the observed portal frame changed"
  for u in [-1, 2]:
    for v in 0..2:
      if observed.getOrDefault(frame.portalPoint(u, v)) != "obsidian":
        return "the observed portal side changed"

proc arrivalPortal*(cells: openArray[TerrainCell]): PortalArrival =
  ## Describe only a single, fully observed opening with six distinct cells.
  result.reason = "need one fully observed six-cell arrival portal"
  if cells.len != 6: return
  var
    low = cells[0]
    high = cells[0]
    unique: HashSet[TerrainCell]
  for cell in cells:
    unique.incl cell
    low = (min(low.x, cell.x), min(low.y, cell.y), min(low.z, cell.z))
    high = (max(high.x, cell.x), max(high.y, cell.y), max(high.z, cell.z))
  if unique.len != 6 or high.y - low.y != 2: return
  let axis = if high.x - low.x == 1 and high.z == low.z: "x"
    elif high.z - low.z == 1 and high.x == low.x: "z"
    else: ""
  if axis == "":
    result.reason = "the arrival portal orientation is ambiguous"
    return
  result.frame = some(PortalFrame(x: low.x, y: low.y, z: low.z, axis: axis))
  result.reason = ""

proc portalExits*(frame: PortalFrame, observed: ObservedBox): seq[PortalPoint] =
  ## Try actual supported positions on both sides and at both plausible elevations.
  let exits = if frame.axis == "x":
      [(frame.x, frame.z - 1), (frame.x, frame.z + 1), (frame.x + 1, frame.z - 1), (frame.x + 1, frame.z + 1)]
    else:
      [(frame.x - 1, frame.z), (frame.x + 1, frame.z), (frame.x - 1, frame.z + 1), (frame.x + 1, frame.z + 1)]
  for (x, z) in exits:
    for y in [frame.y, frame.y - 1]:
      if observedStanding(observed, (x, y, z), proc(cell: TerrainCell): string =
          observed.blocks.getOrDefault(cell)):
        result.add PortalPoint(x: x, y: y, z: z)
