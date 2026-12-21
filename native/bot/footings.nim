## Detect unsupported masonry over an eroded exterior face in a bounded yard survey.

import
  std/[algorithm, math, strformat, strutils, tables],
  ./[breach_audit, types, visual_capture, yard]

const
  Directions = [(0,1),(0,-1),(1,0),(-1,0)]
  Masonry = ["cobblestone","cobbled_deepslate","stone_bricks","bricks","deepslate_bricks"]

proc accessLane(task: BotTask, top: BlockPos, floor: int): bool =
  ## Preserve access hardware and paths on either side of the cut. A bank
  ## behind an overhang does not exclude a passage parallel to the wall.
  template at(x,y,z: int): string =
    task.tidyBlocks.getOrDefault((x,y,z))
  for x in top.x-1..top.x+1:
    for z in top.z-1..top.z+1:
      for y in floor-1..top.y:
        let b = at(x,y,z)
        if b in ["dirt_path","chest","trapped_chest","barrel"] or
            b.endsWith("_sign") or b.endsWith("_door") or b.endsWith("_gate") or
            b.endsWith("_slab") or b.endsWith("_planks"):
          return true
  for y in floor..top.y-3:
    if not ground(at(top.x,y,top.z)) or at(top.x,y+1,top.z) != "" or
        at(top.x,y+2,top.z) != "": continue
    var exits = 0
    for (dx,dz) in Directions:
      let
        x = top.x+dx
        z = top.z+dz
      for level in y-1..y+1:
        if ground(at(x,level,z)) and at(x,level+1,z) == "" and at(x,level+2,z) == "":
          inc exits
          break
    if exits >= 2 or at(top.x,y,top.z) in Masonry: return true

proc exposedSupport(task: BotTask, top: BlockPos, floor: int): bool =
  ## Require a continuous wall line backed by solid terrain. A bridge or a
  ## through passage has open space behind it and must remain untouched.
  template cell(rx,ry,rz: int): string =
    task.tidyBlocks.getOrDefault((top.x+rx,ry,top.z+rz))
  for (dx,dz) in Directions:
    if floor == top.y-2 and cell(dz,top.y,-dx) in Masonry and cell(-dz,top.y,dx) in Masonry and
        ground(cell(dz,floor+1,-dx)) and ground(cell(-dz,floor+1,dx)) and
        cell(-dx,floor+1,-dz) == "" and
        (cell(dx,floor+1,dz) == "" or ground(cell(dx,floor+1,dz))):
      return true
    var supported = true
    for i in -1..1:
      if cell(i*dz,top.y+1,-i*dx) notin Masonry: supported = false
    if cell(dz,top.y,-dx) notin Masonry and cell(-dz,top.y,dx) notin Masonry: continue
    if not supported: continue
    if cell(-dx,top.y-1,-dz) != "": continue
    for y in floor+1..<top.y:
      if not ground(cell(dx,y,dz)) or
          (cell(-dx,y,-dz) != "" and not ground(cell(-dx,y,-dz))):
        supported = false
    if supported: return true

proc portalApron(task: var BotTask, corner: BlockPos, dx, dz: int) =
  ## Restore one lost edge of the standard lit portal pad. Require the other
  ## three rows, a matching opposite corner and both intact uprights.
  template pos(i,j,h: int): BlockPos =
    (corner.x+i*dx-j*dz,corner.y+h,corner.z+i*dz+j*dx)
  template tile(i,j,h: int): string =
    task.tidyBlocks.getOrDefault(pos(i,j,h))
  if tile(0,0,0) != "" or tile(3,0,0) != "cobblestone": return
  for i in 0..3:
    for h in 1..3:
      let expected = if i in [0,3]: "obsidian" else: "nether_portal"
      if tile(i,0,h) != expected: return
    if i in [1,2] and tile(i,0,0) != "obsidian": return
    if i > 0:
      for j in -1..1:
        if tile(i,j,-1) != "cobblestone": return
  var pending: seq[BlockPos]
  for j in -1..1:
    let p = pos(0,j,0)
    if abs(p.x-task.tidyCenter.x) >= task.tidyRadius or
        abs(p.z-task.tidyCenter.z) >= task.tidyRadius or task.mineAccess(p.x,p.z): return
    if j != 0 and tile(0,j,-1) notin ["","snow","cobblestone"]: return
    for h in -6..0:
      for x in p.x-1..p.x+1:
        for z in p.z-1..p.z+1:
          let name = task.tidyBlocks.getOrDefault((x,p.y+h,z))
          if name in ["ladder","rail","powered_rail","dirt_path","chest","barrel"] or
              name.endsWith("_stairs") or name.endsWith("_sign") or
              name.endsWith("_door") or name.endsWith("_slab"): return
    var h = if j == 0: 0 else: -1
    while h >= -4 and tile(0,j,h) in ["","snow"]:
      let cell = pos(0,j,h)
      if task.tidyLight.getOrDefault(cell,-1) < 8: return
      # The footprint must terminate against a bank, not span a through lane.
      if h <= -2 and j != 0 and not ground(tile(0,2*j,h)) and
          not (h == -2 and ground(tile(0,2*j,h-1))): return
      pending.add cell
      dec h
    for k in h-2..h:
      if not ground(tile(0,j,k)): return
  for cell in pending:
    task.siteBlocks[cell] = "cobblestone"
    task.roadCells.add cell

proc planPortalEdges(task: var BotTask) =
  ## Look only below an observed post adjoining the bottom layer of portal cells.
  for p,name in task.tidyBlocks:
    if name != "obsidian": continue
    for (dx,dz) in Directions:
      if task.tidyBlocks.getOrDefault((p.x+dx,p.y,p.z+dz)) != "nether_portal": continue
      task.portalApron((p.x,p.y-1,p.z),dx,dz)

proc pathStep(task: BotTask, x,y,z: int): bool =
  ## Raise one lit drop beside a path, retaining the deeper mouth and a step out.
  template at(dx,h,dz: int): string =
    task.tidyBlocks.getOrDefault((x+dx,y+h,z+dz))
  if task.tidyLight.getOrDefault((x,y-1,z),-1) < 8: return
  for h in -4..2:
    if h <= -2:
      if not ground(at(0,h,0)): return
    elif at(0,h,0) != "": return
  # A level turf trench between banks can be raised by one without losing
  # travel along it. Leave each end open at a roof, side opening or descent.
  if at(0,-2,0) == "grass_block":
    var high, low, steps: int
    for (dx,dz) in Directions:
      if at(dx,0,dz) == "grass_block" and at(dx,-1,dz) == "dirt":
        inc high
      elif at(dx,0,dz) == "" and at(dx,1,dz) == "" and at(dx,2,dz) == "":
        if at(dx,-1,dz) == "grass_block": inc steps
        elif at(dx,-1,dz) == "" and at(dx,-2,dz) == "grass_block": inc low
    if high + low + steps == 4 and high in 1..2 and low in 1..2: return true
  # Two-block turf cuts can also end against a bank on three sides.
  # Step up at the blind end only, leaving the low opening reachable.
  var banks = 0
  var mouth = false
  for (dx,dz) in Directions:
    if at(dx,0,dz) == "grass_block" and at(dx,-1,dz) == "dirt": inc banks
    elif at(dx,-2,dz) == "grass_block" and at(dx,-1,dz) == "" and
        at(dx,0,dz) == "" and at(dx,1,dz) == "" and
        at(dx*2,-1,dz*2) == "" and at(dx*2,0,dz*2) == "grass_block": mouth = true
  if banks == 3 and mouth and at(0,-2,0) == "grass_block": return true
  for (dx,dz) in Directions:
    if at(dx,0,dz) != "dirt_path" or not ground(at(dx,-1,dz)) or
        not ground(at(-dx,0,-dz)) or not ground(at(-dx,-1,-dz)): continue
    for side in [-1,1]:
      let
        a = side*dz
        b = side*dx
      if at(a,-1,b) == "grass_block" and at(a,0,b) == "" and at(a,1,b) == "" and
          at(-a,-2,-b) == "grass_block" and at(-a,-1,-b) == "" and at(-a,0,-b) == "" and
          at(a+dx,0,b+dz) == "dirt_path" and at(dx-a,0,dz-b) == "dirt_path":
        return true

proc missingFooter(task: BotTask, p: BlockPos): string =
  ## Require a surveyed empty wall toe and solid support under the entire repair.
  if not task.tidyLight.hasKey(p) or task.tidyBlocks.hasKey(p): return
  for dy in [-1,-2,-3]:
    if not ground(task.tidyBlocks.getOrDefault((p.x,p.y+dy,p.z))): return
  task.tidyBlocks.masonryOpeningMaterial(p)

proc planFootings*(task: var BotTask) =
  ## Work from confirmed full footing to the wall. Defer dark cavities deeper
  ## than one block along with marked access and unverified subfloor.
  let
    c = task.tidyCenter
    r = task.tidyRadius-1
  task.roadCells.setLen(0)
  task.siteBlocks.clear()
  task.roadIdx = 0
  task.planPortalEdges()
  for x in c.x-r..c.x+r:
    for z in c.z-r..c.z+r:
      if task.mineAccess(x,z) or task.tidyBlocks.protected(x,c.y,z): continue
      if task.pathStep(x,c.y-1,z):
        let step: BlockPos = (x,c.y-2,z)
        task.siteBlocks[step] = "dirt"
        task.roadCells.add step
        continue
      var fixedToe = false
      for y in c.y-1..c.y+1:
        let p: BlockPos = (x,y,z)
        let masonry = task.missingFooter(p)
        if masonry.len == 0: continue
        task.siteBlocks[p] = masonry
        task.roadCells.add p
        fixedToe = true
        break
      if fixedToe: continue
      for y in c.y-1..c.y+2:
        let
          p: BlockPos = (x,y,z)
          wall = task.tidyBlocks.getOrDefault(p)
        let gap: BlockPos = (x,y-1,z)
        if task.tidyBlocks.hasKey(gap): continue
        if wall in ["dirt","grass_block","dirt_path"]:
          # A capped shoulder can hide an exposed one-cell notch beside a cut.
          # Only pack its blind end. Never extend into the adjacent passage.
          if task.tidyLight.getOrDefault(gap,-1) < 8: continue
          var banks = 0
          for (dx,dz) in Directions:
            let side = task.tidyBlocks.getOrDefault((x+dx,y-1,z+dz))
            if ground(side): inc banks
            elif side != "": banks = -4
          if banks != 3: continue
          var supported = true
          for h in y-4..y-2:
            if not ground(task.tidyBlocks.getOrDefault((x,h,z))): supported = false
          if supported and not task.accessLane(p,y-2):
            task.siteBlocks[gap] = "dirt"
            task.roadCells.add gap
          continue
        if wall notin Masonry: continue
        var
          bottom = y-1
          dark = false
          depth = 0
        # Continue past a floating dirt cap. Do not infer support from one tile.
        while bottom >= c.y-ScanBelow:
          let blockName = task.tidyBlocks.getOrDefault((x,bottom,z))
          if ground(blockName):
            inc depth
            if depth == 3:
              bottom += 2
              break
          elif blockName == "":
            depth = 0
            if task.tidyLight.getOrDefault((x,bottom,z),-1) < 8: dark = true
          else: break
          dec bottom
        if depth < 3 or task.accessLane(p,bottom) or
            not task.exposedSupport(p,bottom):
          inc task.tidyUnresolved
          break
        if dark and (bottom != y-2 or not task.tidyLight.hasKey(gap)):
          inc task.tidyDark
          break
        for level in bottom+1..<y:
          let target: BlockPos = (x,level,z)
          if task.tidyBlocks.hasKey(target): continue
          task.siteBlocks[target] = if level == y-1: wall else: "dirt"
          task.roadCells.add target
        break
  task.roadCells.sort(proc(a,b: BlockPos): int =
    ## Recheck every individual support after preceding lower placements.
    cmp((a.y,a.x,a.z),(b.y,b.x,b.z)))
  if task.roadCells.len > 0 or task.tidyDark + task.tidyUnresolved > 0:
    task.visualBefore = captureYardVolume(task.tidyBlocks, task.tidyLight, task.tidyCenter, task.roadCells, task.startedTick)
    task.visualLabel = "foundations"
  task.tidyBlocks.clear()
  task.tidyLight.clear()

proc workOccupied*(view: ActorView, p: BlockPos): bool =
  ## Avoid placing near or below a player using the work area.
  for player in view.players:
    if abs(player.x-(p.x.float+0.5)) < 2 and abs(player.z-(p.z.float+0.5)) < 2: return true
  floor(view.x).int == p.x and floor(view.z).int == p.z and p.y <= floor(view.y).int+1

proc checkFill*(task: BotTask): BotQueryReq =
  ## Read the planned target and its exact floor again at placement range.
  let
    p = task.targetPos
    low = if task.buildingKind in ["foundations","surface"]: p.y-3 else: p.y-1
  BotQueryReq(kind: "region",payload: &"{p.x},{low},{p.z},{p.x},{p.y},{p.z}")

proc verifyFill*(task: BotTask): BotQueryReq =
  ## Confirm the observed material after a survival placement.
  let p = task.targetPos
  BotQueryReq(kind: "inspect",payload: &"{{\"x\":{p.x},\"y\":{p.y},\"z\":{p.z}}}")

proc reportSurvey*(task: var BotTask) =
  ## Report only directly checked blocks and distinguish skipped or dark work.
  let remaining = task.roadCells.len - task.tidyFilled
  task.ok = task.tidyTileIdx >= 8 and task.roadPhase notin {rdYardSigns, rdYardLabel} and remaining == 0 and task.tidyDark + task.tidyUnresolved == 0
  task.message = if task.tidyTileIdx < 8: "The yard survey was interrupted."
    elif task.buildingKind == "surface":
      &"Verified {task.tidyFilled} bank fills within reach. {remaining} pending."
    elif task.tidyDark + task.tidyUnresolved > 0:
      &"Verified {task.tidyFilled} fills. {remaining} pending, {task.tidyDark} dark and {task.tidyUnresolved} open or protected depressions deferred."
    elif task.buildingKind == "foundations":
      &"Verified {task.tidyFilled} support blocks. {remaining} still pending. Other structures not assessed."
    elif task.roadCells.len == 0: "No enclosed pits identified in the surveyed yard."
    else: &"Verified {task.tidyFilled} fill blocks. {remaining} planned blocks remain."
