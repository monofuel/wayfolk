## Verify terrain and carried materials before committing a survival build.

import
  std/[strformat, strutils, tables],
  ./[blueprints, build_checks, build_site, demolition, nav, types, visual_capture]

proc readSite*(reply: string, terrain: var Table[BlockPos,string]): bool =
  ## A malformed survey cannot be interpreted as empty space.
  if reply.len == 0 or reply.startsWith("error:"): return false
  try:
    for entry in reply.split(';'):
      let parts = entry.split(',')
      if parts.len != 4 or parts[3].len == 0: return false
      let p: BlockPos = (parseInt(parts[0]),parseInt(parts[1]),parseInt(parts[2]))
      if p in terrain: return false
      terrain[p] = parts[3]
    return true
  except ValueError: return false

proc prepareBuildSite*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Recheck the proposed footprint, foundations, stock and entrance before placing blocks.
  task.protectCompletedPlot()
  if task.finished: return
  var existing: Table[BlockPos, string]
  if kind != "region" or not readSite(reply,existing):
    task.stopBuild("Site and support survey unavailable.")
    return
  task.siteBlocks = existing
  if not task.visualBefore.valid:
    task.visualBefore = captureBuildVolume(existing, task.origin,
      task.blueprint.width, task.blueprint.height, task.blueprint.depth, task.buildFacing, view.tick)
  if task.buildingKind == "fishing_pier" and not task.restoring and
      not existing.fishingShore(task.origin,task.buildFacing):
    task.stopBuild("No safe bank with open casting water at this pier.")
    return
  let planCells = if task.buildPlan.len > 0: task.buildPlan else: task.blueprint.cells
  task.requireTorchSupport(planCells)
  if task.finished: return
  if task.buildingKind != "remodel":
    for p,b in existing:
      if p.x-task.origin.x in 0..<task.blueprint.width and
          p.z-task.origin.z in 0..<task.blueprint.depth and p.y in task.origin.y-1..task.origin.y and
          (b in ["rail","dirt_path","farmland"] or b.endsWith("_rail") or
           b.endsWith("_slab") or b.endsWith("_stairs")):
        var matches = false
        for cell in planCells:
          if cell.item == b and (cell.dx,cell.dy,cell.dz) ==
              (p.x-task.origin.x,p.y-task.origin.y,p.z-task.origin.z): matches = true
        if matches: continue
        task.stopBuild(&"Keep {b} clear at {p.x},{p.y},{p.z}.")
        return
  task.clearCells.setLen(0)
  task.clearIdx = 0
  if task.buildingKind == "fortress_wall":
    let current = task.wallBase(existing)
    if task.finished: return
    var planned: seq[BlueprintCell]
    for cell in task.blueprint.cells:
      if cell.dy < 0: planned.add cell
    if planned.len != current.len:
      task.stopBuild("Wall foundation depth changed.")
      return
    for cell in current:
      var matched = false
      for p in planned:
        if p.dx == cell.dx and p.dy == cell.dy and p.dz == cell.dz:
          matched = true
          break
      if not matched:
        task.stopBuild("Wall support moved during gathering.")
        return
  task.planClearance(existing, planCells)
  if task.finished: return
  # Fill 1-block slope gaps directly underneath cells that actually have a dy=0 base block
  # (preserving natural grass inside open-floor pastures while grounding every fence/wall/floor).
  var foundations: seq[BlueprintCell]
  if task.buildingKind != "fortress_wall" and task.buildPlan.len == 0:
    var baseCols: seq[tuple[dx, dz: int]]
    for cell in task.blueprint.cells:
      if cell.dy == 0 and (cell.dx, cell.dz) notin baseCols:
        baseCols.add (cell.dx, cell.dz)
    for (dx, dz) in baseCols:
      let below: BlockPos = (task.origin.x + dx, task.origin.y - 1, task.origin.z + dz)
      let b = existing.getOrDefault(below)
      if task.buildAdditive:
        let lower = existing.getOrDefault((below.x, below.y - 1, below.z))
        if isHazardFluid(b) or (isReplaceable(b) and (isReplaceable(lower) or isHazardFluid(lower))):
          task.stopBuild(&"Need dry, solid footing under {below.x},{below.y + 1},{below.z}. Move the footprint or step down to solid ground.")
          return
      if b == "" or isReplaceable(b) or isHazardFluid(b):
        foundations.add BlueprintCell(dx: dx, dy: -1, dz: dz, item: "")
  if foundations.len > 0:
    let planks = task.woodPrefix & "_planks"
    let bpPlanks = materialCounts(task.blueprint).getOrDefault(planks)
    var fillerItem = ""
    if view.countCarried("dirt") >= foundations.len: fillerItem = "dirt"
    elif view.countCarried("cobblestone") >= foundations.len: fillerItem = "cobblestone"
    elif view.countCarried(planks) >= bpPlanks + foundations.len: fillerItem = planks
    else:
      # Pull missing foundation filler from already-scanned shared chests (at most once)
      # instead of aborting a valid sloped build when storage has dirt or cobblestone.
      if task.placeRetries == 0 and task.chests.len > 0:
        for cand in ["dirt", "cobblestone"]:
          let carried = view.countCarried(cand)
          var inChests = 0
          for c in task.chests: inChests += c.items.getOrDefault(cand)
          if carried + inChests >= foundations.len:
            var need = foundations.len - carried
            task.withdrawQueue.setLen(0)
            for i in 0 ..< task.chests.len:
              if need <= 0: break
              let avail = task.chests[i].items.getOrDefault(cand)
              if avail > 0:
                let take = min(need, avail)
                task.withdrawQueue.add (task.chests[i].pos, cand, take)
                task.chests[i].items[cand] = avail - take
                need -= take
            if task.withdrawQueue.len > 0:
              task.placeRetries = 1
              let nextW = task.withdrawQueue[0]
              task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
              task.buildPhase = bsWalkChest
              task.status = &"fetching {cand} for {task.buildingKind} foundation"
              return
      if view.countCarried("dirt") > 0: fillerItem = "dirt"
      elif view.countCarried("cobblestone") > 0: fillerItem = "cobblestone"
    if fillerItem != "":
      for i in 0 ..< foundations.len:
        foundations[i].item = fillerItem
      task.blueprint.cells = foundations & task.blueprint.cells
  if not task.buildAdditive and task.roadConnector.len > 0 and task.buildPlan.len == 0:
    var pathItem = ""
    if view.countCarried("cobblestone") >= task.roadConnector.len: pathItem = "cobblestone"
    elif view.countCarried(task.woodPrefix & "_planks") > materialCounts(task.blueprint).getOrDefault(task.woodPrefix & "_planks") + task.roadConnector.len:
      pathItem = task.woodPrefix & "_planks"
    if pathItem != "":
      for rp in task.roadConnector:
        let b = existing.getOrDefault(rp)
        let belowB = existing.getOrDefault((rp.x, rp.y - 1, rp.z))
        # Never place floating connector blocks on top of half-height slabs or over air!
        if not isRoadSurface(b) and not b.endsWith("_slab") and not belowB.endsWith("_slab") and
            belowB != "" and not isReplaceable(belowB):
          task.blueprint.cells.add BlueprintCell(
            dx: rp.x - task.origin.x,
            dy: rp.y - task.origin.y,
            dz: rp.z - task.origin.z,
            item: pathItem
          )
  # Verify we actually carry required structural and workstation materials BEFORE placing a single block,
  # so we never build a half-finished shell missing a furnace, bookshelf, door, or roof planks.
  let reqMap = materialCounts(task.blueprint)
  for item, req in reqMap:
    if item in ["air", "minecraft:air", "cave_air", "void_air"] or
        (not task.buildAdditive and item in ["torch", "wall_torch"]): continue
    var alreadyPlaced = 0
    for cell in task.blueprint.cells:
      if cell.item == item:
        let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
        if cell.matchesBuildCell(existing.getOrDefault(p)): inc alreadyPlaced
    let needNow = req - alreadyPlaced
    let haveNow = view.countCarried(item)
    if needNow > 0 and haveNow < needNow:
      if task.buildFailedSources.len > 0 and not task.buildRecheckedSupplies:
        task.buildRecheckedSupplies = true
        task.buildPhase = bsCheckChests
        task.status = &"checking other supplies for {task.buildingKind}"
        return
      task.finished = true
      task.ok = false
      task.message = &"I need {needNow} {item} to finish the {task.buildingKind} (only carrying {haveNow})—not starting a partial build."
      return
  # #95: Access-first entry landing & stepped ramp outside the doorway BEFORE walls when
  # the building floor (dy=0) sits 1..2 blocks above outside ground.
  if task.buildPlan.len == 0 and task.buildingKind notin ["nether_portal", "pasture"] and
      not (task.buildAdditive and task.blueprint.outdoorFixture()):
    var ec = entranceCenter(task.blueprint, task.buildFacing)
    if task.buildingKind == "remodel":
      for cell in task.blueprint.cells:
        if cell.item.endsWith("_door"):
          ec = (cell.dx, cell.dz)
          break
    let ed = entranceDir(task.buildFacing)
    let stepPos: BlockPos = (task.origin.x + ec.dx + ed.dx, task.origin.y, task.origin.z + ec.dz + ed.dz)
    let belowStep = existing.getOrDefault((stepPos.x, stepPos.y - 1, stepPos.z))
    let belowStep2 = existing.getOrDefault((stepPos.x, stepPos.y - 2, stepPos.z))
    let atStep = existing.getOrDefault(stepPos)
    let step2Pos: BlockPos = (stepPos.x + ed.dx, task.origin.y - 1, stepPos.z + ed.dz)
    let atStep2 = existing.getOrDefault(step2Pos)
    let belowStep2Out = existing.getOrDefault((step2Pos.x, step2Pos.y - 1, step2Pos.z))
    var stepMat = ""
    let extraCobble = view.countCarried("cobblestone") - reqMap.getOrDefault("cobblestone")
    let extraPlanks = view.countCarried(task.woodPrefix & "_planks") - reqMap.getOrDefault(task.woodPrefix & "_planks")
    let extraDirt = view.countCarried("dirt") - reqMap.getOrDefault("dirt")
    if isReplaceable(atStep) and belowStep != "" and not isReplaceable(belowStep) and
        not belowStep.endsWith("_slab") and not isHazardFluid(belowStep):
      if extraCobble > 0: stepMat = "cobblestone"
      elif extraPlanks > 0: stepMat = task.woodPrefix & "_planks"
      elif extraDirt > 0: stepMat = "dirt"
      if stepMat == "":
        for cell in task.blueprint.cells:
          if cell.item.endsWith("_door"):
            task.stopBuild("Need one more cobblestone or plank for the entrance landing.")
            return
      if stepMat != "":
        task.blueprint.cells.insert(BlueprintCell(
          dx: stepPos.x - task.origin.x, dy: 0, dz: stepPos.z - task.origin.z, item: stepMat
        ), 0)
    elif isReplaceable(atStep) and isReplaceable(belowStep) and
        belowStep2 != "" and not isReplaceable(belowStep2) and not isHazardFluid(belowStep2) and
        isReplaceable(atStep2) and belowStep2Out != "" and not isReplaceable(belowStep2Out) and not isHazardFluid(belowStep2Out):
      # Floor sits 2 blocks above outside ground: place bottom-up 2-step entry ramp BEFORE walls.
      if extraCobble >= 3: stepMat = "cobblestone"
      elif extraDirt >= 3: stepMat = "dirt"
      elif extraPlanks >= 3: stepMat = task.woodPrefix & "_planks"
      if stepMat != "":
        # Insert in bottom-up order (dy = -1 steps first, then dy = 0 top landing).
        task.blueprint.cells.insert(BlueprintCell(
          dx: stepPos.x - task.origin.x, dy: 0, dz: stepPos.z - task.origin.z, item: stepMat
        ), 0)
        task.blueprint.cells.insert(BlueprintCell(
          dx: step2Pos.x - task.origin.x, dy: -1, dz: step2Pos.z - task.origin.z, item: stepMat
        ), 0)
        task.blueprint.cells.insert(BlueprintCell(
          dx: stepPos.x - task.origin.x, dy: -1, dz: stepPos.z - task.origin.z, item: stepMat
        ), 0)
  task.placeIdx = 0
  task.placedCount = 0
  task.placeRetries = 0
  if task.clearCells.len > 0:
    let c = task.clearCells[0]
    let navY = if c.y <= task.origin.y: (c.y + 1).float64 else: c.y.float64
    let navR = if c.y <= task.origin.y: 1.6 else: 2.4
    task.chopTicks = 0
    task.nav = initNav(c.x.float64 + 0.5, navY, c.z.float64 + 0.5, navR)
    task.buildPhase = bsClearWalk
    task.status = &"clearing build site for {task.buildingKind}"
  else:
    task.chopTicks = 0
    task.buildPhase = bsPlaceWalk
    task.status = &"building {task.buildingKind}"

