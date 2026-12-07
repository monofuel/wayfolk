## Verify requested structure placements against the observed world and inventory.

import
  std/[algorithm, options, tables],
  ../[crafting_skills, placement_skills, storage_skills, terrain_skills],
  ./survey

type
  SideAccess* = enum furniture, sapling, recessedRoad, dirtPath

  StructureInventory* = object
    count*: int
    selected*: bool

  StructurePlacement* = enum retainedPlacement, settledPlacement, retryPlacement

proc structureInventory*(ordinary: openArray[OrdinaryStockSlot], material: string,
    selected: Option[int]): StructureInventory =
  ## Count ordinary material and verify the exact selected placement slot.
  for stack in ordinary:
    if stack.item != material: continue
    result.count += stack.count
    if selected == some(stack.slot): result.selected = true

proc settleStructurePlacement*(material, observed: string, before, carried: int,
    allowRetry: bool): StructurePlacement =
  ## Retain uncertain debits and retry only a physically unchanged cell during recovery.
  case workstationPlacement(material, observed, before, carried)
  of wpConfirmed: settledPlacement
  of wpUnchanged:
    if allowRetry: retryPlacement else: retainedPlacement
  of wpUnknown: retainedPlacement

proc sideAccessStances*(target: TerrainCell; actor: Feet; access: SideAccess;
    observed: proc(cell: TerrainCell): string): seq[TerrainCell] =
  ## Rank the usable cardinal approaches before movement from the current actor.
  var offsets = case access
    of furniture: [(0, 1), (-1, 0), (0, -1), (1, 0)]
    of sapling: [(1, 0), (-1, 0), (0, 1), (0, -1)]
    of recessedRoad, dirtPath: [(-1, 0), (1, 0), (0, -1), (0, 1)]
  let
    centerOffset = if access == furniture: 0.0 else: 0.5
    lowerStep = if access == dirtPath: 1 else: 0
    upperStep = if access == recessedRoad: 2 else: 0
  proc distance(offset: (int, int)): float =
    let
      dx = (target.x + offset[0]).float + centerOffset - actor.x
      dz = (target.z + offset[1]).float + centerOffset - actor.z
    dx * dx + dz * dz
  offsets.sort(proc(a, b: (int, int)): int = cmp(distance(a), distance(b)))
  for (dx, dz) in offsets:
    let (x, z) = (target.x + dx, target.z + dz)
    for y in target.y + lowerStep .. target.y + lowerStep + upperStep:
      let floor = observed((x, y - 1, z))
      if floor == "" or floor.passableBody or (access == sapling and floor == "farmland"): continue
      let body = observed((x, y, z))
      let head = observed((x, y + 1, z))
      if access == dirtPath:
        if body.replaceableSite and head.replaceableSite: result.add (x, y, z)
      elif (body == "" or body.passableBody) and (head == "" or head.passableBody):
        result.add (x, y, z)

proc canPlaceStructure*(solid: SolidCell; stance: Feet; target: TerrainCell; eyeHeight, reach: float;
    visible = true): bool =
  ## Check body clearance and support with the caller's ray-visibility requirement.
  let feet = [stance.x, stance.y, stance.z]
  let eye = [stance.x, stance.y + eyeHeight, stance.z]
  not bodyOverlaps(feet, target) and placementFace(solid, eye, target, reach, 0, visible, false).isSome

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
