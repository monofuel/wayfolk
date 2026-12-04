## Select natural trunk cells and classify the live Minecraft aiming ray.

import
  std/[options, strutils]

type
  TreeCell* = object
    x*, y*, z*: int

  TrunkColumn* = object
    base*: TreeCell
    top*: Option[int]

  TreeCrown* = object
    base*: TreeCell
    top*: int
    columns*: seq[TrunkColumn]

  TreeHit* = object
    cell*: TreeCell
    blockName*: string

  TreeRay* = enum
    foreignRay, trunkRay, crownRay

  TreeFootprint* = object
    cells*: seq[TreeCell]
    reason*: string

const
  NaturalTreeSpecies = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"]
  UnknownNeighbour = "The neighbouring trunk cells could not be observed."
  NearbyConstruction = "neighbouring logs look built"

proc logSpecies*(item: string): string =
  ## Return the vanilla natural tree species for a matching full log ID.
  if item.endsWith("_log"):
    let species = item[0..^5]
    if species in NaturalTreeSpecies: return species

proc treeFoliage*(log: string): seq[string] =
  ## Azaleas grow oak trunks with two additional kinds of leaves.
  let species = logSpecies(log)
  if species == "": return
  result = @[species & "_leaves"]
  if species == "oak": result.add ["azalea_leaves", "flowering_azalea_leaves"]

proc trunkFootprint*(base: TreeCell, log: string, neighbours: array[8, string]): TreeFootprint =
  ## Recognize one rooted column or a complete two-by-two from eight block observations.
  var
    index, matching, dxTotal, dzTotal: int
  for dx in -1..1:
    for dz in -1..1:
      if dx == 0 and dz == 0: continue
      let observed = neighbours[index]
      inc index
      if observed == "":
        return TreeFootprint(reason: UnknownNeighbour)
      if observed == log:
        inc matching
        dxTotal += dx
        dzTotal += dz
      elif observed.endsWith("_log"):
        return TreeFootprint(reason: NearbyConstruction)
  if matching == 0:
    return TreeFootprint(cells: @[base])
  if matching != 3 or abs(dxTotal) != 2 or abs(dzTotal) != 2:
    return TreeFootprint(reason: NearbyConstruction)
  let
    x = min(base.x, base.x + dxTotal div 2)
    z = min(base.z, base.z + dzTotal div 2)
  TreeFootprint(cells: @[
    TreeCell(x: x, y: base.y, z: z), TreeCell(x: x + 1, y: base.y, z: z),
    TreeCell(x: x, y: base.y, z: z + 1), TreeCell(x: x + 1, y: base.y, z: z + 1)])

proc nearRoots*(tree: TreeCrown, x, z, radius: int): bool =
  ## Match a horizontal neighbourhood around any selected trunk column.
  if tree.columns.len == 0:
    return abs(x - tree.base.x) <= radius and abs(z - tree.base.z) <= radius
  for column in tree.columns:
    if abs(x - column.base.x) <= radius and abs(z - column.base.z) <= radius:
      return true

proc classifyTreeRay*(tree: TreeCrown, log: string, hit: TreeHit): TreeRay =
  ## Accept an occluding part of this trunk or a nearby leaf of its species.
  let cell = hit.cell
  if hit.blockName == log and cell.y in tree.base.y..tree.top:
    if tree.columns.len == 0:
      if cell.x == tree.base.x and cell.z == tree.base.z: return trunkRay
    else:
      for column in tree.columns:
        if cell.x == column.base.x and cell.z == column.base.z and cell.y <= column.top.get(tree.top):
          return trunkRay
  if cell.y in (tree.base.y + 2)..(tree.top + 2) and
      tree.nearRoots(cell.x, cell.z, 3) and hit.blockName in treeFoliage(log):
    return crownRay
  foreignRay

proc treeLift*(x, top, z: int, feetX, feetY, feetZ, eyeHeight, reach: float, maxLift: int): Option[int] =
  ## Find the lowest supplied scaffold height inside the actor's reach.
  let
    dx = x.float + 0.5 - feetX
    dz = z.float + 0.5 - feetZ
    dy = top.float + 0.5 - feetY - eyeHeight
  for height in 0..maxLift:
    let raised = dy - height.float
    if dx * dx + raised * raised + dz * dz <= reach * reach:
      return some(height)
