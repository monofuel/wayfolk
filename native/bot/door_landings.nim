## Plan and verify the ground under an exterior doorway's three-by-three approach.

import
  std/[strformat, strutils, tables],
  ./[blueprints, demolition, types, yard]

const
  LandingDepth* = 3
  LandingSupportDepth* = 3

type
  DoorLanding* = object
    fill*, clutter*: seq[BlockPos]
    columns*: seq[LandingColumn]
    issue*: string

iterator exteriorDoors(bp: Blueprint, kind: string, facing: int): BlueprintCell =
  ## Find ground-floor doors on the building's street face.
  if kind notin ["pasture", "nether_portal", "fortress_wall"]:
    let edge = entranceCenter(bp, facing)
    for cell in bp.cells:
      if cell.dy != 1 or not cell.item.endsWith("_door"): continue
      if (if facing mod 2 == 0: cell.dz == edge.dz else: cell.dx == edge.dx): yield cell

iterator landingSurface*(task: BotTask): tuple[pos: BlockPos, threshold: bool] =
  ## Cover the exterior apron without going through the door block itself.
  let d = entranceDir(task.buildFacing)
  for cell in exteriorDoors(task.blueprint, task.buildingKind, task.buildFacing):
    for step in 1..LandingDepth:
      for side in -1..1:
        let p: BlockPos = (task.origin.x + cell.dx + d.dx * step - d.dz * side,
          task.origin.y + cell.dy - 1,
          task.origin.z + cell.dz + d.dz * step + d.dx * side)
        yield (p, step == 1 and side == 0)

proc hasDoorLanding*(bp: Blueprint, kind: string, facing: int): bool =
  ## Identify a ground-floor exterior doorway using the same footprint as preflight.
  for _ in exteriorDoors(bp, kind, facing): return true

proc softLandingClutter(name: string): bool =
  ## Only natural replaceable plants and snow can be cleared from the approach.
  isReplaceable(name) or name.endsWith("_leaves") or name == "vine"

proc keepLandingSurface(name: string): bool =
  ## Keep paving, tracks and existing loose ground exposed instead of raising them.
  roadTile(name) or name in ["coarse_dirt", "andesite", "sand", "red_sand"] or name.endsWith("rail")

proc stableLandingSupport(name: string): bool =
  ## An added block needs observed, full and stable support below it.
  ground(name) or name.endsWith("_planks") or
    name in ["netherrack", "blackstone", "basalt", "smooth_basalt", "soul_soil", "end_stone"] or
    (roadTile(name) and name notin ["gravel", "dirt_path"] and
      not name.endsWith("_slab") and not name.endsWith("_stairs"))

proc existingTread(name: string): bool =
  ## Accept intact natural footing and existing surfaces without altering their state.
  stableLandingSupport(name) or roadTile(name) or name in ["sand", "red_sand"]

proc planDoorLanding*(task: BotTask, blocks: Table[BlockPos, string]): DoorLanding =
  ## Plan supported holes bottom-up. Intact treads can sit one step below the threshold.
  for (surface, threshold) in task.landingSurface():
    template at(y: int): string = blocks.getOrDefault((surface.x, y, surface.z))
    let high = surface.y
    let low = high - 1
    let raised = threshold and not keepLandingSurface(at(low)) and not at(high).endsWith("rail")
    let target = if raised or existingTread(at(high)): high else: low
    let current = at(target)
    if not existingTread(current) and not softLandingClutter(current):
      result.issue = &"Existing {current} blocks the entrance landing at {surface.x},{target},{surface.z}."
      return
    var bottom = target
    if not existingTread(current):
      while bottom >= high - LandingSupportDepth and softLandingClutter(at(bottom)): dec bottom
      if bottom < high - LandingSupportDepth or not stableLandingSupport(at(bottom)):
        result.issue = &"No solid support for the entrance landing at {surface.x},{target},{surface.z}."
        return
      for y in bottom + 1..target:
        let fill: BlockPos = (surface.x, y, surface.z)
        if fill notin result.fill: result.fill.add fill
        if at(y) notin ["", "air", "cave_air", "void_air"] and fill notin result.clutter:
          result.clutter.add fill
    for y in target + 1..target + 2:
      let b = at(y)
      if b in ["", "air", "cave_air", "void_air", "torch", "wall_torch"] or
          (y == target + 1 and b.endsWith("rail")): continue
      if not softLandingClutter(b):
        # Existing side fixtures reserve their own cells. The central travel lane must be clear.
        if threshold or bottom != target:
          result.issue = &"Existing {b} blocks the entrance landing at {surface.x},{y},{surface.z}."
          return
        continue
      let clutter: BlockPos = (surface.x, y, surface.z)
      if clutter notin result.clutter: result.clutter.add clutter
    let column = LandingColumn(tread: (surface.x, target, surface.z),
      support: (surface.x, bottom, surface.z), threshold: threshold)
    if column notin result.columns: result.columns.add column

proc landingIssue*(columns: seq[LandingColumn], terrain: Table[BlockPos, string]): string =
  ## Read back every tread and the footing of every added column before the doorway walk.
  for column in columns:
    let p = column.tread
    let bottom = column.support
    if not existingTread(terrain.getOrDefault(p)):
      return &"Missing entrance landing tread at {p.x},{p.y},{p.z}."
    if bottom != p:
      for y in bottom.y..<p.y:
        if not stableLandingSupport(terrain.getOrDefault((p.x,y,p.z))):
          return &"Unsupported entrance landing at {p.x},{y},{p.z}."
    if column.threshold:
      for y in p.y + 1..p.y + 2:
        let b = terrain.getOrDefault((p.x,y,p.z))
        if b in ["", "air", "cave_air", "void_air", "torch", "wall_torch"] or
            (y == p.y + 1 and b.endsWith("rail")): continue
        if isReplaceable(b): continue
        return &"Obstructed entrance landing at {p.x},{y},{p.z}."
