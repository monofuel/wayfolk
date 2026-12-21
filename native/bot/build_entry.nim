## Survey and provision the small supported apron before placing a blueprint.

import
  std/[strutils, tables],
  ./[blueprints, build_site, demolition, types]

proc entranceLanding*(task: BotTask, blocks: Table[BlockPos, string]): seq[BlockPos] =
  ## Return the required full-block ramp in bottom-up order, leaving existing hard surfaces in place.
  if task.buildPlan.len != 0 or task.buildingKind in ["nether_portal", "pasture"]: return
  let direction = entranceDir(task.buildFacing)
  let edge = entranceCenter(task.blueprint, task.buildFacing)
  var col = edge
  var found = false
  for cell in task.blueprint.cells:
    if cell.dy != 1 or not cell.item.endsWith("_door"): continue
    if task.buildingKind == "remodel" or
        (if direction.dx == 0: cell.dz == edge.dz else: cell.dx == edge.dx):
      col = (cell.dx, cell.dz)
      found = true
      break
  if not found: return
  template p(distance, level: int): BlockPos =
    (task.origin.x + col.dx + direction.dx * distance, task.origin.y + level,
     task.origin.z + col.dz + direction.dz * distance)
  template tile(distance, level: int): string = blocks.getOrDefault(p(distance, level))
  template clear(b: string): bool = isReplaceable(b) or entranceClutter(b)
  proc support(name: string): bool =
    ## Require dry, full footing and leave paths, rails, stairs and slabs exposed.
    not clear(name) and not isHazardFluid(name) and not isRoadSurface(name) and
      not preserveSite(name) and name notin ["sand", "gravel"]

  for distance in 1..2:
    for level in 1..2:
      if not clear(tile(distance, level)): return
  if not clear(tile(1, 0)): return
  if support(tile(1, -1)):
    return @[p(1, 0)]
  if clear(tile(1, -1)) and support(tile(1, -2)) and clear(tile(2, -1)) and
      support(tile(2, -2)) and clear(tile(2, 0)):
    return @[p(1, -1), p(2, -1), p(1, 0)]

proc landingMaterial*(task: BotTask, view: ActorView, required: OrderedTable[string, int],
    count: int): string =
  ## Prefer usable carried or stocked filler; a plank reserve can use the existing wood-gathering plan.
  let planks = task.woodPrefix & "_planks"
  for item in ["cobblestone", planks, "dirt"]:
    var available = view.countCarried(item) - required.getOrDefault(item)
    if available >= count: return item
    for chest in task.chests:
      if chest.pos notin task.buildFailedSources:
        available += chest.items.getOrDefault(item)
    if available >= count: return item
  planks
