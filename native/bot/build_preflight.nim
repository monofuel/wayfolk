## Verify terrain and carried materials before committing a survival build.

import
  std/[algorithm, strformat, strutils, tables],
  ./[blueprints, build_checks, build_entry, build_site, demolition, door_landings, nav, types, visual_capture]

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
    let apron = task.blueprint.hasDoorLanding(task.buildingKind, task.buildFacing)
    let floorY = if view.nonOverworld: 0 else: -64
    task.visualBefore = captureBuildVolume(existing, task.origin,
      task.blueprint.width, task.blueprint.height, task.blueprint.depth, task.buildFacing, view.tick,
      apronDepth = (if apron: LandingDepth else: 2),
      supportDepth = min((if apron: LandingSupportDepth else: 1), max(0,task.origin.y-floorY)))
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
        task.stopBuild(&"Keep {b} clear at {p.x},{p.y},{p.z}. Shift origin outside that cell (X<={p.x - task.blueprint.width} or X>={p.x + 1}, Z<={p.z - task.blueprint.depth} or Z>={p.z + 1}) or omit x/y/z for automatic plot selection.")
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
  var planned = task.blueprint
  if task.buildingKind != "fortress_wall" and task.buildPlan.len == 0:
    var baseCols: seq[tuple[dx, dz: int]]
    for cell in planned.cells:
      if cell.dy == 0 and (cell.dx, cell.dz) notin baseCols:
        baseCols.add (cell.dx, cell.dz)
    var anchored, overWater: seq[tuple[dx, dz: int]]
    for (dx, dz) in baseCols:
      let below: BlockPos = (task.origin.x + dx, task.origin.y - 1, task.origin.z + dz)
      let b = existing.getOrDefault(below)
      if task.buildAdditive:
        let lower = existing.getOrDefault((below.x, below.y - 1, below.z))
        let isLava = b in ["lava", "flowing_lava"] or lower in ["lava", "flowing_lava"]
        let isWater = b in ["water", "flowing_water"] or (isReplaceable(b) and lower in ["water", "flowing_water"])
        if isLava or (not isWater and (isHazardFluid(b) or (isReplaceable(b) and (isReplaceable(lower) or isHazardFluid(lower))))):
          task.stopBuild(&"Need dry, solid footing under {below.x},{below.y + 1},{below.z}. Move the footprint or step down to solid ground.")
          return
        if isWater:
          overWater.add (dx, dz)
          continue
        anchored.add (dx, dz)
      if b == "" or isReplaceable(b) or isHazardFluid(b):
        foundations.add BlueprintCell(dx: dx, dy: -1, dz: dz, item: "")
    if task.buildAdditive and overWater.len > 0:
      # Over-water deck cells are allowed only when at least two dry bank columns
      # anchor the span and every water column is BFS-reachable from them, so the
      # deck cantilevers outward with vanilla-legal side faces instead of floating.
      var waterDist = initTable[tuple[dx, dz: int], int]()
      var q = anchored
      for a in anchored: waterDist[a] = 0
      var qi = 0
      while qi < q.len:
        let c = q[qi]
        inc qi
        for (sdx, sdz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
          let n = (c.dx + sdx, c.dz + sdz)
          if n in baseCols and n notin waterDist:
            waterDist[n] = waterDist[c] + 1
            q.add n
      if anchored.len < 2:
        task.stopBuild(&"Need dry, solid footing under {task.origin.x + overWater[0].dx},{task.origin.y},{task.origin.z + overWater[0].dz}. Move the footprint or step down to solid ground.")
        return
      for w in overWater:
        if w notin waterDist:
          task.stopBuild(&"Need dry, solid footing under {task.origin.x + w.dx},{task.origin.y},{task.origin.z + w.dz}. Move the footprint or step down to solid ground.")
          return
      # Order dy=0 deck cells bank-outward so shoreline abutments place first.
      planned.cells.sort(proc(a, b: BlueprintCell): int =
        if a.dy != b.dy: cmp(a.dy, b.dy)
        elif a.dy == 0: cmp(waterDist.getOrDefault((a.dx, a.dz), 0), waterDist.getOrDefault((b.dx, b.dz), 0))
        else: 0)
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
      planned.cells = foundations & planned.cells
  let entrance = if task.buildPlan.len == 0: task.planDoorLanding(existing) else: DoorLanding()
  if entrance.issue != "":
    task.stopBuild(entrance.issue)
    return
  let landing = entrance.fill
  if not task.buildAdditive and task.roadConnector.len > 0 and task.buildPlan.len == 0:
    var pathItem = ""
    if view.countCarried("cobblestone") >= task.roadConnector.len: pathItem = "cobblestone"
    elif view.countCarried(task.woodPrefix & "_planks") > materialCounts(task.blueprint).getOrDefault(task.woodPrefix & "_planks") + task.roadConnector.len:
      pathItem = task.woodPrefix & "_planks"
    if pathItem != "":
      for rp in task.roadConnector:
        if rp in landing: continue
        let b = existing.getOrDefault(rp)
        let belowB = existing.getOrDefault((rp.x, rp.y - 1, rp.z))
        if isReplaceable(b) and not isReplaceable(belowB) and not isHazardFluid(belowB) and
            not isRoadSurface(belowB) and not preserveSite(belowB):
          planned.cells.add BlueprintCell(
            dx: rp.x - task.origin.x,
            dy: rp.y - task.origin.y,
            dz: rp.z - task.origin.z,
            item: pathItem
          )
  # Verify we actually carry required structural and workstation materials BEFORE placing a single block,
  # so we never build a half-finished shell missing a furnace, bookshelf, door, or roof planks.
  let reqMap = materialCounts(planned)
  for item, req in reqMap:
    if item in ["air", "minecraft:air", "cave_air", "void_air"] or
        (not task.buildAdditive and item in ["torch", "wall_torch"]): continue
    var alreadyPlaced = 0
    for cell in planned.cells:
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
  if landing.len > 0:
    let material = if task.landingSupply.count > 0: task.landingSupply.item
                   else: task.landingMaterial(view, reqMap, landing.len)
    if view.countCarried(material) - reqMap.getOrDefault(material) < landing.len:
      if task.landingSupply.count > 0:
        task.stopBuild(&"Need {landing.len} spare {material} for the supported entrance landing.")
        return
      let otherFill = reqMap.getOrDefault(material) - materialCounts(task.blueprint).getOrDefault(material)
      task.landingSupply = (material, landing.len + max(0, otherFill))
      task.buildTriedWood = false
      task.buildPhase = bsCheckChests
      task.status = &"fetching {landing.len} {material} for the entrance landing"
      return
    var apron: seq[BlueprintCell]
    for p in landing:
      apron.add BlueprintCell(dx: p.x - task.origin.x, dy: p.y - task.origin.y,
        dz: p.z - task.origin.z, item: material)
    planned.cells = apron & planned.cells
  for p in entrance.clutter:
    if p notin task.clearCells: task.clearCells.add p
  if task.buildPlan.len == 0: task.buildLanding = entrance.columns
  task.landingSupply = default(typeof(task.landingSupply))
  if task.buildAdditive and task.buildPlan.len == 0:
    var remaining: seq[BlueprintCell]
    for cell in planned.cells:
      let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
      if not (cell.dy == 0 and cell.matchesBuildCell(existing.getOrDefault(p))):
        remaining.add cell
    if remaining.len < planned.cells.len:
      if remaining.len == 0:
        task.stopBuild("Every cell in this design already matches existing blocks here; pick an open plot or omit x/y/z.")
        return
      task.buildPlan = planned.cells
      planned.cells = remaining
  task.blueprint = move(planned)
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

