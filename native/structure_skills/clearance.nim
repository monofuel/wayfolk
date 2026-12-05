## Select the next observed obstruction on an ordinary house site.

import
  std/[algorithm, math, options, sets, strutils, tables],
  ../placement_skills,
  ../terrain_skills,
  ./building

type
  ClearanceCell* = object
    x*, y*, z*: int
    key*, blockName*: string

  SiteClearance* = object
    tree*: Option[ClearanceCell]
    work*: seq[ClearanceCell]
    blocked*: bool

proc clearanceKey(cell: TerrainCell): string =
  $cell.x & "," & $cell.y & "," & $cell.z

proc siteContents(name: string): bool =
  ## Building around an existing container or station must leave it in place.
  "chest" in name or name == "crafting_table" or "furnace" in name or
    "_planks" in name or "_door" in name

proc distanceTo(cell: ClearanceCell, actor: Feet): float64 =
  hypot(cell.x.float64 + 0.5 - actor.x, cell.z.float64 + 0.5 - actor.z)

proc within(plan: BuildingPlan, x, z: int): bool =
  x in plan.x0..plan.x1 and z in plan.z0..plan.z1

proc canopyStances*(box: ObservedBox, target: TerrainCell, floorY: int, actor: Feet;
    eyeHeight, reach: float64): seq[Feet] =
  ## Offer actually supported feet near the leftover canopy when its first approach failed.
  if not box.blocks.getOrDefault(target).endsWith("_leaves"): return
  let
    y = floorY + 1
    targetPoint: PlacementPoint = [target.x.float64 + 0.5, target.y.float64 + 0.5, target.z.float64 + 0.5]
  let solid: SolidCell = proc(cell: TerrainCell): bool =
    let observed = box.blocks.getOrDefault(cell)
    observed != "" and not observed.passableBody
  for x in target.x - 2..target.x + 2:
    for z in target.z - 2..target.z + 2:
      if not box.standable((x, y, z)): continue
      let
        feet = Feet(x: x.float64 + 0.5, y: y.float64, z: z.float64 + 0.5)
        eye: PlacementPoint = [feet.x, feet.y + eyeHeight, feet.z]
      if rayClear(solid, eye, targetPoint, target, reach): result.add feet
  result.sort(proc(a, b: Feet): int =
    let
      left = hypot(a.x - actor.x, a.z - actor.z)
      right = hypot(b.x - actor.x, b.z - actor.z)
    result = cmp(left, right)
    if result == 0: result = cmp((a.x, a.z), (b.x, b.z)))

proc siteClearance*(plan: BuildingPlan, blocks: Table[TerrainCell, string],
    skipped: HashSet[string], actor: Feet): SiteClearance =
  ## Inspect the nearest log column first, then clear high blocks within each
  ## nearby half-block band. Already refused parts of the footprint stay blocked.
  var columns: Table[(int, int), ClearanceCell]
  for cell, name in blocks.pairs:
    let (x, y, z) = cell
    if y <= plan.floorY or name == "snow": continue
    let key = clearanceKey(cell)
    if key in skipped:
      result.blocked = result.blocked or plan.within(x, z)
      continue
    let work = ClearanceCell(x: x, y: y, z: z, key: key, blockName: name)
    if name.endsWith("_log"):
      let root = (x, z)
      if root notin columns or y < columns[root].y: columns[root] = work
    elif (name.clearableCover and name != "grass_block" and y <= plan.floorY + plan.height + 2) or
        (plan.within(x, z) and y <= plan.floorY + plan.height + 1 and not name.siteContents):
      result.work.add work
  var nearest = Inf
  for cell in columns.values:
    let distance = cell.distanceTo(actor)
    if result.tree.isNone or distance < nearest or (distance == nearest and cell.key < result.tree.get().key):
      nearest = distance
      result.tree = some(cell)
  if result.tree.isSome: return

  result.work.sort(proc(a, b: ClearanceCell): int =
    ## Sort by distance first so each subsequent near-distance group is well-defined.
    result = cmp(a.distanceTo(actor), b.distanceTo(actor))
    if result == 0: result = cmp(a.key, b.key))
  var next: seq[ClearanceCell]
  var index = 0
  while index < result.work.len and next.len < 12:
    let threshold = result.work[index].distanceTo(actor) + 0.5
    var nearby: seq[ClearanceCell]
    while index < result.work.len and result.work[index].distanceTo(actor) <= threshold:
      nearby.add result.work[index]
      inc index
    nearby.sort(proc(a, b: ClearanceCell): int =
      ## Clear taller obstacles first within reach of the same approach.
      cmp(b.y, a.y))
    for cell in nearby:
      if next.len == 12: break
      next.add cell
  result.work = next
