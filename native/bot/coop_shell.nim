## Verify the physical enclosure independently of the saved blueprint.

import
  std/[strutils, tables],
  ./[blueprints, types]

proc solidCoopBlock(name: string): bool =
  ## These are full cubes. Thin barriers can leave room for a fox.
  name in ["cobblestone","cobbled_deepslate","stone_bricks","deepslate_bricks","bricks","glass"] or
    name.endsWith("_planks") or name.endsWith("_stained_glass")

proc coopShellIssue*(task: BotTask): string =
  ## Require a sealed floor, perimeter and roof with a usable closed-door route.
  let
    bp = task.blueprint
    door = task.entryDoor
    ed = entranceDir(task.buildFacing)
  if min(bp.width,bp.depth) < 3 or bp.height < 4 or door.dy != 1 or not door.item.endsWith("_door"):
    return "A chicken coop needs a full floor and roof, and one two-block door."
  if door.dx notin 0..<bp.width or door.dz notin 0..<bp.depth or
      (door.dx+ed.dx in 0..<bp.width and door.dz+ed.dz in 0..<bp.depth) or
      door.dx-ed.dx notin 1..<bp.width-1 or door.dz-ed.dz notin 1..<bp.depth-1:
    return "The coop door needs to connect the enclosed interior to the outside."
  template at(dx,dy,dz: int): string =
    task.siteBlocks.getOrDefault((task.origin.x+dx,task.origin.y+dy,task.origin.z+dz))
  template whereAt(dx,dy,dz: int): string =
    $(task.origin.x+dx,task.origin.y+dy,task.origin.z+dz)

  for x in 0..<bp.width:
    for z in 0..<bp.depth:
      if not solidCoopBlock(at(x,0,z)):
        return "Missing solid coop floor at " & whereAt(x,0,z) & "."
      if not solidCoopBlock(at(x,bp.height-1,z)):
        return "Missing fox-proof coop roof at " & whereAt(x,bp.height-1,z) & "."
      if x notin [0,bp.width-1] and z notin [0,bp.depth-1]: continue
      for y in 1..<bp.height-1:
        if x == door.dx and z == door.dz and y in 1..2:
          if at(x,y,z) != door.item: return "Incomplete coop door at " & whereAt(x,y,z) & "."
        elif not solidCoopBlock(at(x,y,z)):
          return "Missing fox-proof coop wall at " & whereAt(x,y,z) & "."
  for y in 1..2:
    if at(door.dx-ed.dx,y,door.dz-ed.dz) notin ["","air","torch","wall_torch"]:
      return "The coop door opens into an obstructed interior."
