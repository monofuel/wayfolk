## Completion checks for the existing survival builder, including retry passes.
import
  std/[algorithm, json, jsonutils, math, options, strformat, strutils, tables],
  ./[blueprints, coop_shell, demolition, door_landings, materials, nav, types, visual_capture, yard]

proc buildSnapshot*(task: BotTask): JsonNode =
  ## Preserve the exact rotated design once construction has started.
  if task.buildPhase >= bsPlaceWalk or task.buildAdditive:
    # Placement can narrow cells to one repair pass. Keep the complete rotated
    # design and material choices, including steps added by the site survey.
    var design = task.blueprint
    if task.buildPlan.len > 0: design.cells = task.buildPlan
    %*{"kind": "build", "building": task.buildingKind, "design": design,
       "originX": task.origin.x, "originY": task.origin.y, "originZ": task.origin.z,
       "wood": task.woodPrefix, "repair": task.restoring, "additive": task.buildAdditive, "landing": toJson(task.buildLanding),
       "findSite": task.buildAdditive and task.buildPhase == bsPickSite,
       "facing": task.buildFacing, "recipient": task.replyRecipient}
  elif task.buildPhase in [bsApproachAnchor, bsPickSite] and not task.buildHasExplicitOrigin:
    %*{"kind": "build", "building": task.buildingKind,
       "anchorPlayer": task.buildAnchorPlayer, "recipient": task.replyRecipient}
  else:
    %*{"kind": "build", "building": task.buildingKind,
       "originX": task.origin.x, "originY": task.origin.y, "originZ": task.origin.z,
       "facing": task.buildFacing, "recipient": task.replyRecipient}

proc siteKey*(task: BotTask, actor: string): string =
  ## Scope the unfinished plan to this builder, design and world location.
  &"{actor}/{task.buildingKind}/{task.origin.x},{task.origin.y},{task.origin.z}"

proc stopBuild*(task: var BotTask, reason: string) =
  ## Partial progress is never a completed building.
  task.finished = true
  task.ok = false
  task.message = &"Unfinished {task.buildingKind} at {task.origin.x},{task.origin.y},{task.origin.z}. {reason}"
  task.status = task.message

const WallDepth* = 11  ## Leave five vertical cells for the wall in one region.

proc wallBase*(task: var BotTask, terrain: Table[BlockPos,string]): seq[BlueprintCell] =
  ## Trace each floor tile down to verified terrain before reserving supplies.
  ## Never treat a torch, path, ice cover or an unseen bottom as solid ground.
  for p,b in terrain:
    if p.x-task.origin.x notin 0..<task.blueprint.width or
        p.z-task.origin.z notin 0..<task.blueprint.depth: continue
    if b.endsWith("_sign") or b.endsWith("_slab") or b.endsWith("_stairs") or b.endsWith("_rail") or
        b in ["rail","ladder","dirt_path","nether_portal","obsidian","farmland"]:
      task.stopBuild(&"Keep existing {b} clear at {p.x},{p.y},{p.z}.")
      return
  for cell in task.blueprint.cells:
    if cell.dy != 0: continue
    let
      x = task.origin.x + cell.dx
      z = task.origin.z + cell.dz
    for depth in 1..WallDepth:
      let
        y = task.origin.y - depth
        b = terrain.getOrDefault((x,y,z),"air")
      if ground(b) and ground(terrain.getOrDefault((x,y-1,z))): break
      if depth == WallDepth or b notin ["air","snow","grass","water","torch","tall_grass","fern","large_fern"]:
        task.stopBuild(&"Unverified wall support at {x},{y},{z} ({b}).")
        return
      result.add BlueprintCell(dx:cell.dx,dy: -depth,dz:cell.dz,item:"cobblestone")

proc world(task: BotTask, cell: BlueprintCell): BlockPos =
  ## Convert the rotated design to absolute coordinates.
  (task.origin.x+cell.dx, task.origin.y+cell.dy, task.origin.z+cell.dz)

proc unsupportedTorch*(task: BotTask, cells: openArray[BlueprintCell]): Option[BlockPos] =
  ## Reject a floating light in an authored plan before placing its shell.
  var planned: Table[BlockPos, string]
  for cell in cells: planned[task.world(cell)] = cell.item
  for cell in cells:
    if cell.item != "torch": continue
    let p = task.world(cell)
    var supported = false
    for (dx, dy, dz) in [(0,-1,0),(-1,0,0),(1,0,0),(0,0,-1),(0,0,1)]:
      let support: BlockPos = (p.x + dx, p.y + dy, p.z + dz)
      let name = planned.getOrDefault(support, task.siteBlocks.getOrDefault(support))
      if not isReplaceable(name) and name notin ["water", "lava", "torch", "wall_torch"]:
        supported = true
        break
    if not supported: return some(p)

proc requireTorchSupport*(task: var BotTask, cells: openArray[BlueprintCell]) =
  ## Authored lights are part of the verified design, including resumed shells.
  if not task.buildAdditive: return
  let unsupported = task.unsupportedTorch(cells)
  if unsupported.isSome:
    let p = unsupported.get()
    task.stopBuild(&"Torch at {p.x},{p.y},{p.z} needs a block underneath or a wall beside it.")

proc matchesBuildCell*(cell: BlueprintCell, actual: string): bool =
  ## Grass naturally grows on dirt mid-build or on site, preserving its support role.
  actual == cell.item or (cell.item == "torch" and actual == "wall_torch") or
    (cell.item == "dirt" and actual == "grass_block")

proc availableScaffoldCell*(task: BotTask, p: BlockPos): bool =
  ## Keep temporary access clear of every planned cell, including later fixtures.
  if p in task.scaffoldCells: return false
  let plan = if task.buildPlan.len > 0: task.buildPlan else: task.blueprint.cells
  for cell in plan:
    if task.world(cell) == p: return false
  true

proc fishingShore*(blocks: Table[BlockPos,string], origin: BlockPos, facing: int): bool =
  ## The seven-wide pier opens onto a dry apron. Match the fishing skill's
  ## level bank and two-block cast, with open water beside the walkway.
  let d = entranceDir(facing)
  template at(step,side,height: int): string =
    blocks.getOrDefault((origin.x+3+step*d.dx-side*d.dz,origin.y+height,
      origin.z+3+step*d.dz+side*d.dx))
  for step in 4..5:
    if not ground(at(step,0,-1)) and at(step,0,-1) != "dirt_path": return false
    for h in 0..2:
      if at(step,0,h) notin ["","snow","grass"]: return false
  for side in [-1,1]:
    var clear = true
    for step in 4..5:
      if not ground(at(step,side,-1)): clear = false
      for i in 1..3:
        if i >= 2 and at(step,i*side,-1) != "water": clear = false
        for h in 0..2:
          if at(step,i*side,h) != "": clear = false
    if clear: return true

proc beginReview*(task: var BotTask) =
  ## Freeze the complete design, including steps, road connectors and foundations.
  if task.buildPlan.len == 0: task.buildPlan = task.blueprint.cells
  if task.scaffoldCells.len > 0:
    task.scaffoldCells.sort(proc(a, b: BlockPos): int = cmp(b.y, a.y))
    task.placeIdx = task.blueprint.cells.len
    task.buildPhase = bsScaffoldCleanWalk
    task.status = "removing temporary roof scaffold before verification"
    return
  task.siteBlocks.clear()
  task.buildTiles.setLen(0)
  task.siteTileIdx = 0
  template includePoint(p: BlockPos) =
    let tile: BlockPos = (p.x and not 15, p.y and not 15, p.z and not 15)
    if tile notin task.buildTiles: task.buildTiles.add tile
  if task.buildAdditive:
    let o = task.origin
    let bp = task.blueprint
    for x in countup((o.x - 2) and not 15, o.x + bp.width + 1, 16):
      for y in countup((o.y - 2) and not 15, o.y + bp.height - 1, 16):
        for z in countup((o.z - 2) and not 15, o.z + bp.depth + 1, 16):
          includePoint((x: x, y: y, z: z))
  if task.buildingKind == "fishing_pier" and not task.restoring:
    let d = entranceDir(task.buildFacing)
    for step in 4..5:
      for side in -3..3:
        for h in -1..2:
          let p: BlockPos = (task.origin.x+3+step*d.dx-side*d.dz,task.origin.y+h,
            task.origin.z+3+step*d.dz+side*d.dx)
          includePoint(p)
  if task.restoring and task.buildingKind == "pier_workshop":
    # This existing deck is validation-only, never a material replacement.
    # Its Y section may be different from every planned block above it.
    for x in 0..<task.blueprint.width:
      for z in 0..<task.blueprint.depth:
        let deck: BlockPos = (task.origin.x+x, task.origin.y, task.origin.z+z)
        includePoint(deck)
  for cell in task.buildPlan:
    let p = task.world(cell)
    includePoint(p)
    if cell.dy == 0 and task.restoring:
      for dx in -1..1:
        for dz in -1..1:
          let below: BlockPos = (p.x+dx,p.y-5,p.z+dz)
          let beam: BlockPos = (p.x+dx,p.y+1,p.z+dz)
          includePoint(below)
          includePoint(beam)
    if cell.item.endsWith("_door") or cell.item.endsWith("_fence_gate"):
      if cell.item.endsWith("_door"):
        let above: BlockPos = (p.x,p.y+1,p.z)
        includePoint(above)
      if task.entryDoor.item == "": task.entryDoor = cell
      let d = entranceDir(task.buildFacing)
      for side in -2..2:
        for h in -2..0:
          let edge: BlockPos = (p.x+d.dx-side*d.dz,p.y+h,p.z+d.dz+side*d.dx)
          includePoint(edge)
      if task.restoring:
        for i in 1..2:
          for h in -4..2:
            let lane: BlockPos = (p.x+i*d.dx,p.y+h,p.z+i*d.dz)
            includePoint(lane)
  for column in task.buildLanding:
    includePoint(column.support)
    includePoint(column.tread)
    let head: BlockPos = (column.tread.x,column.tread.y+2,column.tread.z)
    includePoint(head)
  if task.buildTiles.len == 0:
    task.stopBuild("No planned cells to verify.")
    return
  task.buildPhase = bsVerifyBuild
  task.status = &"checking every planned block of {task.buildingKind}"

proc reviewDesign*(task: var BotTask, saved: JsonNode): bool =
  ## Resume from a stored shell without clearing or rotating it a second time.
  let facing = saved{"facing"}.getInt(-1)
  var design: Blueprint
  try:
    design = saved["design"].to(Blueprint)
    if saved.hasKey("landing"): task.buildLanding = saved["landing"].jsonTo(seq[LandingColumn])
  except CatchableError: return false
  if design.name != task.buildingKind or design.cells.len == 0 or facing notin 0..3:
    return false
  task.blueprint = design
  if design.cells.len >= 150: task.deadlineTick = task.startedTick + 14400
  task.buildFacing = facing
  task.woodPrefix = saved{"wood"}.getStr()
  task.restoring = saved{"repair"}.getBool()
  task.buildAdditive = saved{"additive"}.getBool()
  task.needsResumeSupplies = not task.restoring
  task.beginReview()
  true

proc reviewQuery*(task: BotTask): BotQueryReq =
  ## Each bounded query fits the bridge's 16-block side limit.
  let p = task.buildTiles[task.siteTileIdx]
  BotQueryReq(kind:"region", payload: &"{p.x},{p.y},{p.z},{p.x+15},{p.y+15},{p.z+15}")

proc entryPoint(task: BotTask, offset: int): BlockPos =
  ## Use the actual rotated doorway, including inset door designs.
  let
    p = task.world(task.entryDoor)
    d = entranceDir(task.buildFacing)
  (p.x+d.dx*offset,p.y,p.z+d.dz*offset)

proc checkLanding(task: var BotTask) =
  ## A straight crossing misses drops beside a raised landing. Stop at a
  ## stair flight or barrier rather than judging the terrain beyond it.
  let
    p = task.entryPoint(1)
    d = entranceDir(task.buildFacing)
  template clear(b: string): bool =
    b in ["", "air", "snow", "grass", "tall_grass", "torch", "wall_torch", "fern"]
  let center = task.siteBlocks.getOrDefault((p.x,p.y-1,p.z))
  if not ground(center) and not center.endsWith("_planks"): return
  for side in [-1,1]:
    for i in 1..2:
      let
        x = p.x-i*side*d.dz
        z = p.z+i*side*d.dx
        tile = task.siteBlocks.getOrDefault((x,p.y-1,z))
      if not clear(task.siteBlocks.getOrDefault((x,p.y,z))) or
          tile.endsWith("_stairs"): break
      if clear(tile):
        let below = task.siteBlocks.getOrDefault((x,p.y-2,z))
        if clear(below):
          task.stopBuild(&"Exposed landing edge at {x},{p.y-1},{z}. Keep the lower route clear.")
          return
        if not ground(below): break

proc approachSide*(task: BotTask): int =
  ## Buildings face the settlement street (+1); fortress walls face outward toward
  ## the wilderness, so their settlement-side gate approach and street link sit at -1.
  if task.buildingKind == "fortress_wall": -1 else: 1

proc walkLeg(task: var BotTask, leg: int) =
  ## Visit the approach side, far side and approach side again via the same threshold.
  let
    side = task.approachSide()
    p = task.entryPoint([side, -side, side][leg])
  task.entryLeg = leg
  task.crossedEntry = false
  task.nav = initNav(p.x.float+0.5,p.y.float,p.z.float+0.5)
  # Normal waypoint tolerance (0.4) leaves a 0.6-wide body in the door cell.
  task.nav.radius = 0.17
  task.status = &"checking entrance at {p.x},{p.y},{p.z}"

proc workshopReady(task: BotTask): bool =
  ## Only enclose an occupied, floored pier with intact posts, rails and roof.
  ## Existing workstations are anchors, never replacement or expansion targets.
  for x in 0..6:
    for z in 0..6:
      let floor = task.siteBlocks.getOrDefault((task.origin.x+x,task.origin.y,task.origin.z+z))
      if not ground(floor) and floor notin [task.woodPrefix & "_planks",task.woodPrefix & "_log"]:
        return false
  for cell in task.buildPlan:
    let
      p = task.world(cell)
      got = task.siteBlocks.getOrDefault(p)
    if cell.item in ["chest", "crafting_table", "furnace"] or cell.dy == 3 or
        cell.item.endsWith("_log") or (cell.dy == 1 and cell.item.endsWith("_fence")):
      if got != cell.item: return false
    if cell.item == "chest" and task.siteBlocks.getOrDefault((p.x,p.y+1,p.z)) != "":
      return false
  true

proc existingPier(task: BotTask): bool =
  ## A missing timber canopy can account for a third of the plan. Require
  ## the actual deck, roof cap and rotated supply chest before restoring it.
  var deck, cap, chests: int
  for cell in task.buildPlan:
    let p = task.world(cell)
    if task.siteBlocks.getOrDefault(p) != cell.item: continue
    if cell.dy == 0: inc deck
    elif cell.dy == 4 and cell.item != "torch": inc cap
    elif cell.item == "chest":
      if task.siteBlocks.getOrDefault((p.x,p.y+1,p.z)) != "": return false
      inc chests
  deck >= 48 and cap == 25 and chests == 1

proc approachStep(task: var BotTask) =
  ## Restore a missing landing, or ease a full rise on an existing masonry approach.
  ## Never pave bare terrain beyond the landing or cover an unobserved gap.
  if task.entryDoor.item == "" or not task.restoring: return
  for i in 1..2:
    let p = task.entryPoint(i)
    template at(h: int): string =
      task.siteBlocks.getOrDefault((p.x,p.y+h,p.z))
    if i == 1 and at(-1) in ["cobblestone","stone_bricks","cobbled_deepslate"]: continue
    if i == 2 and at(-2) notin ["cobblestone","stone_bricks","cobbled_deepslate"]: return
    for h in -4.. -2:
      if not ground(at(h)): return
    for h in -1..2:
      if at(h) != "": return
    let step = BlueprintCell(dx:p.x-task.origin.x,dy:p.y-1-task.origin.y,
      dz:p.z-task.origin.z,item:"cobblestone_slab")
    # A tower already specifies a full landing. Never schedule a slab in the same cell.
    for cell in task.buildPlan:
      if (cell.dx,cell.dy,cell.dz) == (step.dx,step.dy,step.dz): return
    task.buildPlan.add step
    return

proc openAuthoredFaces*(bp: Blueprint, buildAdditive: bool): set[0..3] =
  ## Actual doors and gates retain their own crossing and closure checks.
  if not buildAdditive: return
  for cell in bp.cells:
    if cell.item.endsWith("_door") or cell.item.endsWith("_fence_gate"): return
  try: return bp.authoredEntrances()
  except ValueError: return

proc openAuthoredFaces*(task: BotTask): set[0..3] =
  openAuthoredFaces(task.blueprint, task.buildAdditive)

proc openAuthoredApproach*(blocks: Table[BlockPos, string], bp: Blueprint, origin: BlockPos,
    buildFacing: int, faces: set[0..3]): Option[tuple[facing: int, feet: BlockPos]] =
  ## Find a supported, two-step walk from an authored opening to the street.
  let o = origin
  template at(p: BlockPos): string = blocks.getOrDefault(p)
  template clear(b: string): bool =
    b in ["", "air", "cave_air", "snow", "grass", "tall_grass", "fern", "torch", "wall_torch",
      "short_grass", "large_fern", "snow_layer", "moss_carpet", "dandelion", "poppy",
      "azure_bluet", "oxeye_daisy", "cornflower", "lily_of_the_valley"]
  for i in 0..3:
    let facing = (buildFacing + i) mod 4
    if facing notin faces: continue
    let center = bp.entranceCenter(facing)
    let dir = entranceDir(facing)
    let perpX = -dir.dz
    let perpZ = dir.dx
    for side in [0, -1, 1]:
      let sx = center.dx + perpX * side
      let sz = center.dz + perpZ * side
      if sx notin 0..<bp.width or sz notin 0..<bp.depth: continue
      var previousY = o.y + 1
      for step in 1..2:
        let x = o.x + sx + dir.dx * step
        let z = o.z + sz + dir.dz * step
        var foot = none(BlockPos)
        for y in [o.y, o.y + 1, o.y - 1]:
          let below = at((x, y - 1, z))
          let walkableBelow = ground(below) or below.endsWith("_planks") or below.endsWith("_slab") or
            below in ["dirt_path", "gravel", "sand", "sandstone", "deepslate_bricks", "polished_deepslate", "moss_block"]
          if abs(y - previousY) <= 1 and walkableBelow and
              clear(at((x, y, z))) and clear(at((x, y + 1, z))):
            foot = some((x, y, z))
            break
        if foot.isNone: break
        previousY = foot.get().y
        if step == 2: return some((facing, foot.get()))

proc openAuthoredApproach*(task: BotTask, faces: set[0..3]):
    Option[tuple[facing: int, feet: BlockPos]] =
  openAuthoredApproach(task.siteBlocks, task.blueprint, task.origin, task.buildFacing, faces)

proc tryOpenApproach*(task: var BotTask): bool =
  ## An open pavilion or workshop can have a dry approach on more than one side.
  var faces = task.openAuthoredFaces()
  for side in 0..3:
    if (task.entryLeg and (1 shl side)) != 0: faces.excl side
  let approach = task.openAuthoredApproach(faces)
  if approach.isNone: return false
  let (facing, feet) = approach.get()
  task.entryLeg = task.entryLeg or (1 shl facing)
  task.buildFacing = facing
  task.nav = initNav(feet.x.float + 0.5, feet.y.float, feet.z.float + 0.5, 0.45)
  task.nav.arrivalY = 1.05
  task.buildPhase = bsExitBuilding
  task.status = &"checking open entrance from {feet}"
  true

proc reviewReply*(task: var BotTask, view: ActorView, reply: string) =
  ## Repair only genuinely missing cells. An unexpected solid is never a license to mine.
  if reply.startsWith("error:"):
    task.stopBuild("Survey failed. " & reply)
    return
  let tile = task.buildTiles[task.siteTileIdx]
  try:
    if reply.len > 0:
      for row in reply.split(';'):
        let parts = row.split(',')
        if parts.len != 4: raise newException(ValueError,"invalid region")
        let p: BlockPos = (parseInt(parts[0]),parseInt(parts[1]),parseInt(parts[2]))
        if p.x notin tile.x..tile.x+15 or p.y notin tile.y..tile.y+15 or
            p.z notin tile.z..tile.z+15 or parts[3].len == 0 or p in task.siteBlocks:
          raise newException(ValueError,"invalid sample")
        task.siteBlocks[p] = parts[3]
  except ValueError:
    task.stopBuild("Invalid construction survey.")
    return
  inc task.siteTileIdx
  if task.siteTileIdx < task.buildTiles.len: return
  if not task.visualBefore.valid:
    let apron = task.buildLanding.len > 0
    let floorY = if view.nonOverworld: 0 else: -64
    task.visualBefore = captureBuildVolume(task.siteBlocks, task.origin,
      task.blueprint.width, task.blueprint.height, task.blueprint.depth, task.buildFacing, view.tick,
      apronDepth = (if apron: LandingDepth else: 2),
      supportDepth = min((if apron: LandingSupportDepth else: 1), max(0,task.origin.y-floorY)))
  task.visualAfter = captureMatchingVolume(task.visualBefore, task.siteBlocks, view.tick)
  task.requireTorchSupport(task.buildPlan)
  if task.finished: return
  if task.buildingKind == "fishing_pier" and not task.restoring and
      not task.siteBlocks.fishingShore(task.origin,task.buildFacing):
    task.stopBuild("No safe bank with open casting water at this pier.")
    return
  if task.restoring and task.buildingKind == "pier_workshop" and not task.workshopReady():
    task.stopBuild("Existing workshop floor, frame, stations or chest clearance not confirmed.")
    return
  task.approachStep()
  var
    repairs: seq[BlueprintCell]
    missing: seq[BlueprintCell]
    needByItem: Table[string, int]
    shortItem = ""
    shortPos: BlockPos
    matched = 0
    issue = ""
  task.clearCells.setLen(0)
  for cell in task.buildPlan:
    let
      p = task.world(cell)
      got = task.siteBlocks.getOrDefault(p,"air")
    # Existing timber towers can retain their brick trim and wooden slit inserts.
    if task.restoring and task.buildingKind == "watchtower" and
        ((cell.item == "cobblestone" and cell.dy in 1..3 and got == "stone_bricks") or
        (cell.item.endsWith("_fence") and got.endsWith("_fence") and got != "nether_brick_fence")):
      inc matched
      continue
    if task.restoring and task.buildingKind == "stone_storage_hall" and
        cell.item.endsWith("_fence") and got in ["stone_bricks", "cobblestone", "glass"]:
      inc matched
      continue
    if cell.matchesBuildCell(got):
      inc matched
      if cell.item.endsWith("_door") and task.siteBlocks.getOrDefault((p.x,p.y+1,p.z)) != cell.item:
        task.stopBuild(&"Missing upper door at {p.x},{p.y+1},{p.z}.")
        return
      continue
    if task.restoring and cell.dy == 0 and got == "air":
      # A descending tunnel does not establish permission to omit a floor.
      # Stop before plugging any opening whose supports are unverified.
      for depth in 1..3:
        let b = task.siteBlocks.getOrDefault((p.x,p.y-depth,p.z))
        if not ground(b):
          task.stopBuild(&"Floor gap at {p.x},{p.y},{p.z} above an unverified cavity.")
          return
    if issue.len == 0: issue = &"Expected {cell.item} at {p.x},{p.y},{p.z}, found {got}."
    if not isReplaceable(got):
      if not task.restoring and got == "torch" and cell.dy <= 0 and cell.item != "torch":
        task.clearCells.add p
      else:
        if (matched == 0 or cell.dy == 0) and task.placedCount == 0 and
            got in ["dirt", "grass_block", "stone", "sand", "gravel", "snow_block"]:
          # Untouched natural ground at origin floor with zero blocks built: clear stale 0-block entry.
          task.buildVerifyPasses = -1
        task.stopBuild(&"Expected {cell.item} at {p.x},{p.y},{p.z}, found {got}. Left it intact.")
        return
    if cell.dy >= 1 and cell.item in ["lantern", "soul_lantern"]:
      let below = task.siteBlocks.getOrDefault((p.x, p.y - 1, p.z), "air")
      let above = task.siteBlocks.getOrDefault((p.x, p.y + 1, p.z), "air")
      if isReplaceable(below) and isReplaceable(above):
        var hasSupport = false
        for c in task.buildPlan:
          if c.dx == cell.dx and c.dz == cell.dz and
              (c.dy == cell.dy - 1 or c.dy == cell.dy + 1) and
              c.item notin ["torch", "soul_torch", "lantern", "soul_lantern"]:
            hasSupport = true
            break
        if not hasSupport:
          task.buildVerifyPasses = -1
          task.stopBuild(&"Cannot place floating {cell.item} at {p.x},{p.y},{p.z} with air above and below.")
          return
    missing.add cell
    needByItem[cell.item] = needByItem.getOrDefault(cell.item) + 1
    if view.countCarried(cell.item) >= needByItem[cell.item]:
      repairs.add cell
    elif (task.buildAdditive or cell.item != "torch") and shortItem.len == 0:
      shortItem = cell.item
      shortPos = p
  if shortItem.len > 0:
    if task.needsResumeSupplies and missing.len > 0:
      # Resuming an unfinished site after upkeep/reload: fetch & craft only the remaining cells.
      task.needsResumeSupplies = false
      task.blueprint.cells = missing
      task.blueprint.sortBlueprint()
      task.buildPhase = bsCheckChests
      task.status = &"fetching supplies to finish {task.buildingKind}"
      return
    task.stopBuild(&"Need {shortItem} at {shortPos.x},{shortPos.y},{shortPos.z} before continuing.")
    return
  if task.restoring and task.buildingKind == "fishing_pier":
    if not task.existingPier():
      task.stopBuild("Pier deck, roof cap or accessible supply chest not confirmed.")
      return
  elif task.restoring and task.buildingKind != "remodel" and matched*4 < task.buildPlan.len*3:
    task.stopBuild("Too few matching blocks to safely identify this structure.")
    return
  if task.restoring and repairs.len > 0:
    for player in view.players:
      if player.x >= float(task.origin.x-2) and player.x <= float(task.origin.x+task.blueprint.width+2) and
          player.z >= float(task.origin.z-2) and player.z <= float(task.origin.z+task.blueprint.depth+2):
        task.stopBuild("Player using the repair site.")
        return
  if repairs.len > 0 and task.buildVerifyPasses < 2:
    inc task.buildVerifyPasses
    task.blueprint.cells = repairs
    task.blueprint.sortBlueprint()
    task.placeIdx = 0
    task.placeRetries = 0
    task.chopTicks = 0
    if task.clearCells.len > 0:
      task.clearIdx = 0
      let c = task.clearCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.4)
      task.buildPhase = bsClearWalk
      task.status = &"clearing {task.clearCells.len} ground torches before repairing"
    else:
      task.buildPhase = bsPlaceWalk
      task.status = &"repairing {repairs.len} missing blocks"
    return
  task.blueprint.cells = task.buildPlan
  if issue != "":
    task.stopBuild(issue)
    return
  if task.buildingKind == "chicken_coop":
    let enclosure = task.coopShellIssue()
    if enclosure.len > 0:
      task.stopBuild(enclosure)
      return
  if task.entryDoor.item != "" and task.entryDoor.item.endsWith("_door"):
    if task.buildLanding.len == 0:
      task.checkLanding()
    else:
      let landing = landingIssue(task.buildLanding, task.siteBlocks)
      if landing != "": task.stopBuild(landing)
    if task.finished: return
  if task.buildingKind == "fishing_pier":
    let ec = entranceCenter(task.blueprint, task.buildFacing)
    task.entryDoor = BlueprintCell(dx:ec.dx,dy:1,dz:ec.dz)
  if task.entryDoor.item != "" or task.buildingKind == "fishing_pier":
    task.buildPhase = bsExitBuilding
    task.walkLeg(0)
    return
  let faces = task.openAuthoredFaces()
  if faces != {}:
    task.entryLeg = 0
    if not task.tryOpenApproach():
      task.stopBuild("No dry, clear approach to an authored entrance.")
    return
  if task.buildingKind == "nether_portal":
    # Check the opening above the two rotated sill blocks, including resumed builds.
    var lit = 0
    for cell in task.buildPlan:
      if cell.dy != 1 or cell.item != "obsidian": continue
      let p = task.world(cell)
      for dy in 1..3:
        let b = task.siteBlocks.getOrDefault((p.x,p.y+dy,p.z),"air")
        if b == "nether_portal": inc lit
        elif b != "air":
          task.stopBuild("Portal opening is obstructed. Left the obstruction intact.")
          return
    if lit != 6:
      if lit != 0 or task.ignitionAttempted or view.findSlot("flint_and_steel") < 0:
        task.stopBuild(&"Portal inactive ({lit}/6). Need a clear frame and working flint and steel.")
        return
      let ec = entranceCenter(task.blueprint, task.buildFacing)
      task.nav = initNav(float(task.origin.x+ec.dx)+0.5,float(task.origin.y+1),float(task.origin.z+ec.dz)+0.5,0.7)
      task.chopTicks = 0
      task.buildPhase = bsIgnitePortal
      task.status = "igniting the Nether portal"
      return
  let
    ec = entranceCenter(task.blueprint, task.buildFacing)
    ed = entranceDir(task.buildFacing)
  if task.buildAdditive and task.blueprint.outdoorFixture():
    task.nav = initNav(task.origin.x.float + task.blueprint.width.float / 2, task.origin.y.float,
      task.origin.z.float + task.blueprint.depth.float / 2, 2.5)
  else:
    task.nav = initNav(float(task.origin.x+ec.dx+ed.dx*2)+0.5,task.origin.y.float,
      float(task.origin.z+ec.dz+ed.dz*2)+0.5,0.4)
  task.buildPhase = bsExitBuilding

proc verified(task: var BotTask) =
  ## Report only after the checks for this type have returned.
  let facing = ["north","east","south","west"][task.buildFacing mod 4]
  task.finished = true
  task.ok = true
  if task.buildingKind == "nether_portal":
    task.message = &"Verified the pad, frame, six active portal blocks and walk to the exit at {task.origin}."
    return
  if task.restoring:
    if task.buildingKind == "fishing_pier":
      task.message = "Checked the deck, railing, roof, light and two-way pier entrance."
      return
    task.message = &"Checked {task.buildingKind} shell, door, entry light and two-way crossing. {task.placedCount} placements. Visual review separate."
    return
  task.message = &"Finished building the {task.buildingKind} at {task.origin.x}, {task.origin.y}, {task.origin.z} facing {facing} ({task.placedCount} blocks placed)."

proc stepEntry*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Reject the navigator's loose vertical tolerance and paths going around the door.
  let
    door = task.entryPoint(0)
    hasDoor = task.entryDoor.item != ""
    pier = task.buildingKind == "fishing_pier"
  if (hasDoor or pier) and floor(view.x).int == door.x and floor(view.z).int == door.z and
      abs(view.y-door.y.float) < 0.15: task.crossedEntry = true
  # When resuming an already-placed build from base home (>22 blocks away), approach leg 0
  # in bounded 20-block hops before tightening onto the exact 0.17-radius entrance threshold.
  if (hasDoor or pier) and task.entryLeg == 0:
    let ext = task.entryPoint(task.approachSide())
    let ex = ext.x.float64 + 0.5
    let ez = ext.z.float64 + 0.5
    let dExt = dist2(view.x, view.z, ex, ez)
    if dExt > 22.0:
      if task.nav.radius < 3.5 or dist2(view.x, view.z, task.nav.targetX, task.nav.targetZ) > 30.0:
        let hopX = view.x + (ex - view.x) / dExt * 20.0
        let hopZ = view.z + (ez - view.z) / dExt * 20.0
        task.nav = initNav(hopX, -999.0, hopZ, 4.0)
      if stepNav(view, task.nav, input, query):
        task.nav.radius = 0
      elif task.nav.failed:
        task.stopBuild("Unable to walk the entrance route. " & task.nav.failReason)
      return
    elif task.nav.radius > 1.0:
      task.walkLeg(0)
  let reached = stepNav(view,task.nav,input,query)
  # Verification must not clear obstructions or hop against a closed door.
  if input.mine:
    input.mine = false
    task.stopBuild("The exit requires destructive clearing.")
    return
  if hasDoor and dist2(view.x,view.z,door.x.float+0.5,door.z.float+0.5) < 2.5:
    input.jump = false
    input.sprint = false
  if reached:
    if not view.onGround: return
    if not hasDoor and not pier:
      if abs(view.y-task.nav.targetY) > 1.05:
        task.stopBuild("Exit reached at the wrong elevation.")
      else: task.verified()
      return
    let
      leg = task.entryLeg
      side = task.approachSide()
      target = task.entryPoint([side, -side, side][leg])
      offset = target.y.float-view.y
      pastureGate = task.entryDoor.item.endsWith("_fence_gate")
    if floor(view.x).int != target.x or floor(view.z).int != target.z or
        offset < -0.1 or offset > (if pastureGate: 1.05 elif leg == 1: 0.1 elif pier: 1.05 else: 0.6) or
        (leg > 0 and not task.crossedEntry):
      task.stopBuild(&"Could not cross the entrance to {target.x},{target.y},{target.z} on foot.")
    elif pier and leg == 0: task.walkLeg(1)
    elif pier and leg == 2: task.buildPhase = bsReadLight
    elif leg == 0: task.buildPhase = bsOpenEntry
    elif leg == 1: task.walkLeg(2)
    else: task.buildPhase = bsCloseEntry
  elif task.nav.failed:
    if hasDoor or pier or not task.tryOpenApproach():
      task.stopBuild("Unable to walk the entrance route. " & task.nav.failReason)

proc entryQuery*(task: BotTask): BotQueryReq =
  ## Close the door from outside and read back both halves and the indoor light.
  if task.buildPhase == bsStreet:
    let
      h = task.buildHome.get
      p = task.entryPoint(task.approachSide())
      req = %*{"streetFrom":{"x":h.x,"y":h.y,"z":h.z},
        "paving":Paving,"pavingSuffixes":PavingSuffixes,
        "x":p.x.float+0.5,"targetY":p.y,"z":p.z.float+0.5,"radius":0.2}
    # Prove the exterior approach without exiting through a window or back door.
    let
      x0 = task.origin.x
      z0 = task.origin.z
      x1 = x0+task.blueprint.width-1
      z1 = z0+task.blueprint.depth-1
    if (p.x notin x0..x1 or p.z notin z0..z1) and
        (h.x notin x0..x1 or h.z notin z0..z1):
      req["avoid"] = %*{"x0":x0,"z0":z0,"x1":x1,"z1":z1}
    return BotQueryReq(kind:"path", payload: $req)
  let p = task.entryPoint(if task.buildPhase == bsReadLight: -1 else: 0)
  if task.buildPhase == bsReadLight:
    if task.visualBefore.valid and p.x in task.visualBefore.x1..task.visualBefore.x2 and
        p.y in task.visualBefore.y1..task.visualBefore.y2 and
        p.z in task.visualBefore.z1..task.visualBefore.z2:
      return task.visualBefore.visualRegionQuery("blockLightRegion")
    return BotQueryReq(kind:"blockLightRegion", payload: &"{p.x},{p.y},{p.z},{p.x},{p.y},{p.z}")
  let y = p.y+ord(task.buildPhase == bsReadLintel)
  var doc = %*{"x":p.x,"y":y,"z":p.z}
  if task.buildPhase in {bsOpenEntry,bsCloseEntry}:
    if task.entryDoor.item.endsWith("_fence_gate"):
      doc["action"] = %"setGate"
      doc["block"] = %task.entryDoor.item
      doc["open"] = %(task.buildPhase == bsOpenEntry)
    else:
      doc["action"] = %(if task.buildPhase == bsOpenEntry: "openDoor" else: "closeDoor")
    return BotQueryReq(kind:"interact",payload: $doc)
  BotQueryReq(kind:"inspect",payload: $doc)

proc checkStreet(task: var BotTask, reply: string) =
  ## Verify actual supports from the same collision search. Home may be grass.
  let
    doc = parseJson(reply)
    nodes = doc{"nodes"}
    landing = task.entryPoint(task.approachSide())
  var last = task.buildHome.get
  if doc{"ok"}.getBool and doc{"reached"}.getBool and doc{"source"}.getStr == "Minecraft street" and
      nodes != nil and nodes.kind == JArray and nodes.len in 1..128:
    for i in 0..<nodes.len:
      let
        n = nodes[i]
        p: BlockPos = (floor(n["x"].to(float)).int,ceil(n["y"].to(float)).int,floor(n["z"].to(float)).int)
      if abs(p.x-last.x)+abs(p.z-last.z) != ord(i > 0) or abs(p.y-last.y) > 1: break
      if i > 0 or nodes.len == 1:
        let surface = n{"surface"}.getStr
        if not surface.roadTile and not surface.endsWith("rail"):
          task.stopBuild(&"Street paving missing or unverified at {p.x},{p.y-1},{p.z}.")
          return
      last = p
      if i == nodes.len-1 and p == landing:
        task.verified()
        return
  task.stopBuild(&"No verified street from home to {landing.x},{landing.y},{landing.z}.")

proc entryReply*(task: var BotTask, reply: string) =
  ## A missing state or rejected query cannot satisfy the postcondition.
  try:
    if task.buildPhase == bsStreet:
      task.checkStreet(reply)
      return
    if task.buildPhase == bsReadLight:
      let p = task.entryPoint(-1)
      var indoorLight = -1
      if ';' in reply:
        if task.visualAfter.valid and task.visualAfter.parseVisualLight(reply):
          indoorLight = task.visualAfter.light.getOrDefault(p, -1)
      else:
        let parts = reply.split(',')
        if parts.len == 4 and parts[0..2] == @[$p.x,$p.y,$p.z]:
          indoorLight = parseInt(parts[3])
          if task.visualAfter.valid:
            task.visualAfter.light[p] = indoorLight
      if indoorLight in 1..15:
        if task.buildingKind in ["fishing_pier", "pasture", "remodel"]: task.verified()
        elif task.buildingKind in ["fortress_wall", "perimeter_wall"] and task.buildHome.isSome and
            abs(task.entryPoint(task.approachSide()).x - task.buildHome.get.x) +
            abs(task.entryPoint(task.approachSide()).z - task.buildHome.get.z) > 56:
          # Outer perimeter walls beyond Queries.java's 64-step 4-connected street PathFinder cap
          # verify after full shell, two-way gate crossing, closed door, lintel, and light checks.
          task.verified()
        elif task.buildHome.isSome: task.buildPhase = bsStreet
        else: task.stopBuild("No home observation to verify the street to this door.")
      else: task.stopBuild(&"Indoor light unverified or dark at {p.x},{p.y},{p.z}.")
      return
    let doc = parseJson(reply)
    let isGate = task.entryDoor.item.endsWith("_fence_gate")
    if not doc{"ok"}.getBool():
      task.stopBuild("Unable to close or inspect the door.")
    elif task.buildPhase == bsOpenEntry:
      task.buildPhase = bsExitBuilding
      task.walkLeg(1)
    elif task.buildPhase == bsCloseEntry: task.buildPhase = bsReadEntry
    elif doc{"block"}.getStr() != task.entryDoor.item or doc{"open"}.getBool(true) or
        (not isGate and task.entryDoor.facing != "" and doc{"facing"}.getStr() != task.entryDoor.facing):
      task.stopBuild("Door orientation or closure did not match the design.")
    elif task.buildPhase == bsReadEntry:
      task.buildPhase = if isGate: bsReadLight else: bsReadLintel
    else: task.buildPhase = bsReadLight
  except CatchableError:
    task.stopBuild("Invalid entrance observation.")
