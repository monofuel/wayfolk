## Generic survival blueprint builder in Nim.
## Builds house, crafting_building, storage_building, or custom blueprints:
## pulls supplies from ordinary nearby chests, crafts planks/tables/chests/doors,
## automatically harvests nearby trees if short on wood, clears site, places layer by layer.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[blueprints, build_checks, build_site, build_supplies, demolition, job_store, nav, perimeter_wall, remodel, types, visual_capture]

export demolition, remodel

proc chooseOrigin(view: ActorView, explicitX, explicitY, explicitZ: Option[int],
    bp: Blueprint): BlockPos =
  ## Pick a grounded build origin at explicit coordinates or 3 blocks ahead of the actor.
  if explicitX.isSome and explicitY.isSome and explicitZ.isSome:
    return (explicitX.get(), explicitY.get(), explicitZ.get())
  let rad = degToRad(view.yaw.float64)
  let fx = -sin(rad)
  let fz = cos(rad)
  let cx = floor(view.x + fx * 4.5).int - bp.width div 2
  let cz = floor(view.z + fz * 4.5).int - bp.depth div 2
  let cy = floor(view.y).int
  (cx, cy, cz)

proc startBuild*(task: var BotTask, view: ActorView, kind: string,
    explicitX, explicitY, explicitZ: Option[int], recipient: string,
    customBlueprint = none(Blueprint), anchorPlayer = "") =
  ## Start a survival construction task from a named or custom blueprint.
  let wood = view.findAnyWoodPrefix()
  let bp = if customBlueprint.isSome: customBlueprint.get() else: resolveBlueprint(kind, wood)
  let hasExplicit = explicitX.isSome and explicitY.isSome and explicitZ.isSome
  let origin = chooseOrigin(view, explicitX, explicitY, explicitZ, bp)
  let anchorName = anchorPlayer.strip()
  var anchorPos = none(BlockPos)
  if not hasExplicit and anchorName != "":
    for p in view.players:
      if p.name.cmpIgnoreCase(anchorName) == 0:
        anchorPos = some((floor(p.x).int, floor(p.y).int, floor(p.z).int))
        break
  var startPhase = if hasExplicit: bsCheckChests else: bsPickSite
  var startNav: NavState
  var startStatus = if hasExplicit:
    &"planning {bp.name} at {origin.x} {origin.y} {origin.z}"
  else:
    &"picking a flat clear spot for {bp.name}"
  if anchorPos.isSome:
    let ap = anchorPos.get()
    if dist2(view.x, view.z, ap.x.float64 + 0.5, ap.z.float64 + 0.5) > 10.0:
      startPhase = bsApproachAnchor
      startNav = initNav(ap.x.float64 + 0.5, ap.y.float64, ap.z.float64 + 0.5, 5.0)
      startStatus = &"walking over to {anchorName} to pick a build site"
  let buildBudget = if bp.cells.len >= 150: 14400'i64 else: 7200'i64
  task = BotTask(
    kind: tkBuild,
    status: startStatus,
    startedTick: view.tick,
    deadlineTick: view.tick + buildBudget,
    nav: startNav,
    buildPhase: startPhase,
    buildHasExplicitOrigin: hasExplicit,
    buildAnchorPlayer: anchorName,
    buildAnchorPos: anchorPos,
    buildFacing: 0,
    siteTileIdx: 0,
    buildingKind: bp.name,
    blueprint: bp,
    origin: origin,
    woodPrefix: wood,
    replyRecipient: recipient
  )

  # A later request for this same site must not clear the partial shell.
  if hasExplicit and customBlueprint.isNone and not view.nonOverworld:
    let raw = unfinishedPlan(task.siteKey(view.name))
    if raw.len > 0:
      try:
        if not task.reviewDesign(parseJson(raw)):
          task.stopBuild("Unrecognized unfinished design.")
      except ValueError:
        task.stopBuild("Cannot read the unfinished design.")

proc startBuildNear*(task: var BotTask, view: ActorView, kind: string,
    ax, ay, az: int, recipient: string) =
  ## Start a survival build anchored near a target world coordinate (using smart site picking).
  startBuild(task, view, kind, none(int), none(int), none(int), recipient)
  task.buildAnchorPos = some((ax, ay, az))
  if dist2(view.x, view.z, ax.float64 + 0.5, az.float64 + 0.5) > 10.0:
    task.buildPhase = bsApproachAnchor
    task.nav = initNav(ax.float64 + 0.5, ay.float64, az.float64 + 0.5, 5.0)
    task.status = &"walking to {ax}, {ay}, {az} to pick a build site"

proc siteSurvey(task: BotTask, view: ActorView): BotQueryReq =
  ## Use identical bounds for the initial masonry budget and pre-placement check.
  let
    o = task.origin
    bp = task.blueprint
    ed = entranceDir(task.buildFacing)
    minX = o.x + min(0, ed.dx * 2)
    maxX = o.x + bp.width - 1 + max(0, ed.dx * 2)
    minZ = o.z + min(0, ed.dz * 2)
    maxZ = o.z + bp.depth - 1 + max(0, ed.dz * 2)
    floorY = if view.nonOverworld: 0 else: -64
    depth = if task.buildingKind == "fortress_wall": min(WallDepth,o.y-floorY) else: 2
  BotQueryReq(kind:"region", payload: &"{minX},{o.y-depth},{minZ},{maxX},{o.y+bp.height-1},{maxZ}")

proc readSite(reply: string, terrain: var Table[BlockPos,string]): bool =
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

proc handleBuildReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active construction job.
  if kind == "path" and task.buildPhase notin {bsStreet, bsCheckSiteReach}:
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.buildPhase
  of bsCheckSiteReach:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and doc{"reached"}.getBool():
      task.buildPhase = bsCheckChests
      task.status = &"planning {task.blueprint.name} at {task.origin.x} {task.origin.y} {task.origin.z}"
    else:
      let anchor = anchorCoords(task, view)
      task.stopBuild(&"Couldn't reach build site for {task.buildingKind} around {anchor.x},{anchor.y},{anchor.z}.")
    return
  of bsPickSite:
    # A valid loaded tile entirely above a lake/valley returns "" (all air),
    # whereas unloaded chunks return "error: chunk unavailable".
    if kind != "region" or reply.startsWith("error:") or (reply.len > 0 and not readSite(reply, task.siteBlocks)):
      task.stopBuild("Missing footprint survey.")
      return
    inc task.siteTileIdx
    if task.siteTileIdx >= 4:
      pickFlatClearSite(task, view)

  of bsRemodelScan:
    var surveyed: Table[BlockPos, string]
    if kind != "region" or reply.startsWith("error:") or (reply.len > 0 and not readSite(reply, surveyed)):
      task.stopBuild("Couldn't survey the existing building to remodel.")
      return
    let anchor = anchorCoords(task, view)
    let planOpt = planRemodel(surveyed, anchor, task.woodPrefix, task.remodelFeature)
    if planOpt.isNone:
      let kindLabel = if task.remodelFeature.len > 0: task.remodelFeature else: "remodel"
      task.stopBuild(&"Couldn't safely plan in-place {kindLabel} near {anchor.x},{anchor.y},{anchor.z}.")
      return
    let plan = planOpt.get()
    task.origin = plan.origin
    task.buildFacing = plan.facing
    task.woodPrefix = plan.wood
    task.blueprint = plan.blueprint
    task.entryDoor = plan.mainDoorCell
    task.remodelClearCells = plan.clearCells
    task.siteBlocks.clear()
    task.restoring = true
    task.buildPhase = bsCheckChests
    let modeLabel = if plan.feature.len > 0: plan.feature else: "remodel"
    task.status = &"planning in-place {modeLabel} at {plan.origin.x} {plan.origin.y} {plan.origin.z}"

  of bsCheckChests:
    if task.buildingKind in ["fortress_wall", "perimeter_wall"] and task.siteBlocks.len == 0:
      if kind != "region" or not readSite(reply,task.siteBlocks):
        task.stopBuild("Missing wall terrain survey.")
      elif task.buildingKind == "perimeter_wall":
        # Generate terrain-conforming column-by-column wall from real ground/riverbed survey (#113).
        let segLen = max(task.blueprint.width, task.blueprint.depth)
        task.blueprint = buildPerimeterWallSegment(task.origin, segLen, task.buildFacing,
          task.siteBlocks, @[segLen div 2], task.woodPrefix)
      return
    task.chests.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let pos: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          var minD = dist3(view.x, view.y, view.z, pos.x.float64, pos.y.float64, pos.z.float64)
          minD = min(minD, dist3(task.origin.x.float64, task.origin.y.float64, task.origin.z.float64,
            pos.x.float64, pos.y.float64, pos.z.float64))
          if task.buildHome.isSome:
            let h = task.buildHome.get()
            minD = min(minD, dist3(h.x.float64, h.y.float64, h.z.float64, pos.x.float64, pos.y.float64, pos.z.float64))
          if minD > 96.0:
            continue
          var info = ChestInfo(pos: pos)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"].pairs:
              info.items[k] = v.getInt()
          task.chests.add info
    except CatchableError:
      discard
    planSupplies(task, view)

  of bsWithdraw:
    if task.withdrawQueue.len > 0:
      if task.withdrawQueue[0].count > 64:
        task.withdrawQueue[0].count -= 64
        return
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.buildPhase = bsWalkChest
    elif task.craftQueue.len > 0:
      task.buildPhase = bsFindTable
    else:
      task.buildPhase = bsSurveySite

  of bsFindTable:
    var best: Option[BlockPos]
    var bestD = 1e9
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for b in doc["rows"]:
          let p: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
          let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
          if d < bestD:
            bestD = d
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      task.tablePos = best
      let tp = best.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.buildPhase = bsWalkTable
    else:
      task.placeRetries = 0
      task.buildPhase = bsCraftMissing

  of bsCraftMissing:
    let ok = (try: parseJson(reply){"ok"}.getBool() except CatchableError: false)
    if not ok:
      task.tablePos = none(BlockPos)
      inc task.placeRetries
    else:
      task.placeRetries = 0

  of bsSurveySite:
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
    if task.buildingKind != "remodel":
      for cell in planCells:
        if cell.dy <= 0 and cell.item != "torch":
          let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
          if existing.getOrDefault(p) == "torch":
            task.clearCells.add p
      for dy in 1 ..< task.blueprint.height:
        for dx in 0 ..< task.blueprint.width:
          for dz in 0 ..< task.blueprint.depth:
            let p: BlockPos = (task.origin.x + dx, task.origin.y + dy, task.origin.z + dz)
            let b = existing.getOrDefault(p)
            if b != "" and not isReplaceable(b):
              # Don't clear blocks that already match the blueprint cell.
              var matches = false
              for cell in planCells:
                if cell.dx == dx and cell.dz == dz and
                    (cell.dy == dy or (cell.item.endsWith("_door") and cell.dy+1 == dy)) and
                    (cell.item == b or (cell.item == "torch" and b == "wall_torch")):
                  matches = true
                  break
              if not matches:
                if preserveSite(b):
                  task.stopBuild(&"Existing {b} at {p.x},{p.y},{p.z} conflicts with the plan.")
                  return
                task.clearCells.add p
    if task.buildingKind == "remodel":
      # Only clear explicitly approved remodel doorway/archway/floor-prep cutout cells (never stations/chests/doors).
      for p in task.remodelClearCells:
        let b = existing.getOrDefault(p)
        let isStation = b in ["chest", "trapped_chest", "barrel", "furnace", "blast_furnace",
          "smoker", "crafting_table", "enchanting_table", "bookshelf", "anvil", "brewing_stand",
          "smithing_table", "lectern", "grindstone", "loom", "cartography_table", "stonecutter"] or
          b.endsWith("_bed") or b.endsWith("_door") or b.endsWith("_sign")
        if b != "" and not isReplaceable(b) and not isStation and not isHazardFluid(b):
          task.clearCells.add p
    else:
      # Also clear the 2-block entrance apron (dy = 1..3) so nothing blocks the doorway.
      for (adx, adz) in entranceApron(task.blueprint, task.buildFacing):
        for dy in 1 .. 3:
          let p: BlockPos = (task.origin.x + adx, task.origin.y + dy, task.origin.z + adz)
          let b = existing.getOrDefault(p)
          if b != "" and not isReplaceable(b) and not preserveSite(b) and not isHazardFluid(b):
            task.clearCells.add p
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
    if task.roadConnector.len > 0 and task.buildPlan.len == 0:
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
      if item in ["torch", "wall_torch"]: continue
      var alreadyPlaced = 0
      for cell in task.blueprint.cells:
        if cell.item == item:
          let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
          if existing.getOrDefault(p) == item: inc alreadyPlaced
      let needNow = req - alreadyPlaced
      let haveNow = view.countCarried(item)
      if needNow > 0 and haveNow < needNow:
        task.finished = true
        task.ok = false
        task.message = &"I need {needNow} {item} to finish the {task.buildingKind} (only carrying {haveNow})—not starting a partial build."
        return
    # #95: Access-first entry landing & stepped ramp outside the doorway BEFORE walls when
    # the building floor (dy=0) sits 1..2 blocks above outside ground.
    if task.buildPlan.len == 0 and task.buildingKind != "nether_portal" and task.buildingKind != "pasture":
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

  of bsPlaceBlock:
    var ok = false
    try:
      let doc = parseJson(reply)
      ok = doc{"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      if task.placedCount == 0 and not view.nonOverworld:
        saveUnfinishedPlan(task.siteKey(view.name), $task.buildSnapshot())
      inc task.placedCount
      inc task.placeIdx
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= 3:
        if task.scaffoldCells.len > 0:
          task.scaffoldCells.sort(proc(a, b: BlockPos): int = cmp(b.y, a.y))
          task.buildPhase = bsScaffoldCleanWalk
          task.status = &"removing temporary roof scaffold for {task.buildingKind}"
          return
        task.beginReview()
        return
      else:
        # Force a closer reposition instead of retrying from an out-of-reach spot.
        task.nav.radius = 0
    task.buildPhase = bsPlaceWalk

  of bsScaffoldPlace:
    var ok = false
    try:
      let doc = parseJson(reply)
      ok = doc{"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      if task.scaffoldTarget notin task.scaffoldCells:
        task.scaffoldCells.add task.scaffoldTarget
      task.placeRetries = 0
      task.nav.radius = 0
    else:
      inc task.placeRetries
    task.buildPhase = bsPlaceWalk

  of bsVerifyBuild:
    task.reviewReply(view,reply)
    if task.buildVerifyPasses < 0 and not view.nonOverworld:
      saveUnfinishedPlan(task.siteKey(view.name), "")
  of bsOpenEntry, bsCloseEntry, bsReadEntry, bsReadLintel, bsReadLight, bsStreet:
    task.entryReply(reply)
    if task.finished and task.ok and not view.nonOverworld:
      saveUnfinishedPlan(task.siteKey(view.name), "")
  else: discard

proc standingSpotFor(origin: BlockPos, bp: Blueprint, cell: BlueprintCell, facing: int): tuple[x, y, z: float64] =
  ## Pick a close, reachable standing point so every wall, chest, roof, and portal cell stays inside 4.2-block reach.
  let tx = origin.x + cell.dx
  let tz = origin.z + cell.dz
  var sx = tx.float64 + 0.5
  var sz = tz.float64 + 0.5
  if bp.name == "nether_portal":
    # Stand clearly in front of the frame (never on the dz=1 frame row itself) while keeping dy=5 inside 4.1 reach.
    let ec = entranceCenter(bp, facing)
    let ed = entranceDir(facing)
    sx = (origin.x + ec.dx).float64 + 0.5 + ed.dx.float64 * 1.1
    sz = (origin.z + ec.dz).float64 + 0.5 + ed.dz.float64 * 1.1
    return (sx, float64(origin.y + 1), sz)
  if cell.item.endsWith("_door") or cell.item.endsWith("_fence_gate"):
    let ed = entranceDir(facing)
    sx = tx.float64 + 0.5 + ed.dx.float64 * 1.8
    sz = tz.float64 + 0.5 + ed.dz.float64 * 1.8
  elif cell.dy >= 4 and bp.width >= 5 and bp.depth >= 5:
    # High roof / battlement / pyramid apex / monument crown cells: stand inside or on the plinth/floor
    # (feet at origin.y + 1, eyes at origin.y + 2.62) so dy=4..5 stays within ~3.5-block reach!
    if cell.dy >= 1 and bp.width <= 5 and bp.depth <= 5:
      # On 5x5 buildings, the center aisle (2.5, 1, 2.5) stays clear of wall-mounted chests/furnaces
      # and reaches every dy=4..5 roof cell (max 3.40 blocks from eyes).
      return (origin.x.float64 + 2.5, float64(origin.y + 1), origin.z.float64 + 2.5)
    sx = clamp(tx.float64 + 0.5, origin.x.float64 + 1.5, (origin.x + bp.width).float64 - 1.5)
    sz = clamp(tz.float64 + 0.5, origin.z.float64 + 1.5, (origin.z + bp.depth).float64 - 1.5)
    return (sx, float64(origin.y + 1), sz)
  elif cell.dz <= 0: sz = origin.z.float64 - 1.1
  elif cell.dz >= bp.depth - 1: sz = (origin.z + bp.depth).float64 + 1.1
  elif cell.dx <= 0: sx = origin.x.float64 - 1.1
  elif cell.dx >= bp.width - 1: sx = (origin.x + bp.width).float64 + 1.1
  else:
    # Interior cell (floor, furniture, interior roof): stand cleanly inside the room near the cell
    # without stepping on top of dy=0..1 cells we are about to place.
    sx = clamp(tx.float64 + 0.5, origin.x.float64 + 1.5, (origin.x + bp.width).float64 - 1.5)
    sz = clamp(tz.float64 + 0.5, origin.z.float64 + 1.5, (origin.z + bp.depth).float64 - 1.5)
    if cell.dy <= 1 and abs(sx - (tx.float64 + 0.5)) < 1.0 and abs(sz - (tz.float64 + 0.5)) < 1.0:
      if cell.dx <= bp.width div 2:
        sx = min((origin.x + bp.width).float64 - 1.5, tx.float64 + 2.0)
      else:
        sx = max(origin.x.float64 + 1.5, tx.float64 - 1.0)
    if cell.dy >= 1 and bp.width <= 5 and bp.depth <= 5:
      let ec = entranceCenter(bp, facing)
      let ed = entranceDir(facing)
      sx = (origin.x + ec.dx).float64 + 0.5 - ed.dx.float64 * 1.0
      sz = (origin.z + ec.dz).float64 + 0.5 - ed.dz.float64 * 1.0
  (sx, float64(origin.y + (if cell.dy >= 2: 1 else: 0)), sz)

proc stepBuild*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Advance blueprint construction by one game tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.stopBuild(&"Time limit reached after {task.placedCount} placements.")
    return
  if task.waitingQueryId != 0: return

  case task.buildPhase
  of bsApproachAnchor:
    if stepNav(view, task.nav, input, outQuery):
      task.siteTileIdx = 0
      task.siteBlocks.clear()
      if task.buildingKind == "remodel":
        task.buildPhase = bsRemodelScan
        task.status = "inspecting existing building to remodel in place"
      else:
        task.buildPhase = bsPickSite
        task.status = &"picking a flat clear spot for {task.buildingKind}"
    elif task.nav.failed:
      let anchor = anchorCoords(task, view)
      if dist2(view.x, view.z, anchor.x.float64 + 0.5, anchor.z.float64 + 0.5) > 10.0:
        task.stopBuild(&"Couldn't reach build site for {task.buildingKind} around {anchor.x},{anchor.y},{anchor.z}.")
      else:
        task.siteTileIdx = 0
        task.siteBlocks.clear()
        if task.buildingKind == "remodel":
          task.buildPhase = bsRemodelScan
          task.status = "inspecting existing building to remodel in place"
        else:
          task.buildPhase = bsPickSite
          task.status = &"picking a flat clear spot for {task.buildingKind}"

  of bsRemodelScan:
    let (ax, ay, az) = anchorCoords(task, view)
    let box = &"{ax - 7},{ay - 2},{az - 7},{ax + 7},{ay + 7},{az + 7}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of bsCheckSiteReach:
    let
      ec = entranceCenter(task.blueprint, task.buildFacing)
      ed = entranceDir(task.buildFacing)
      tx = float64(task.origin.x + ec.dx + ed.dx) + 0.5
      ty = task.origin.y
      tz = float64(task.origin.z + ec.dz + ed.dz) + 0.5
    outQuery = some(BotQueryReq(kind: "path", payload: $(%*{"x": tx, "targetY": ty, "z": tz, "radius": 2.5})))

  of bsPickSite:
    let (ax, ay, az) = anchorCoords(task, view)
    # Query 4 tiles (each <= 15 per side, safely under Queries.MAX_REGION_SIDE = 16)
    # to inspect the full 31x11x31 neighborhood around the player/anchor.
    var x1, x2, z1, z2: int
    case task.siteTileIdx
    of 0:
      x1 = ax - 15; x2 = ax; z1 = az - 15; z2 = az
    of 1:
      x1 = ax + 1; x2 = ax + 15; z1 = az - 15; z2 = az
    of 2:
      x1 = ax - 15; x2 = ax; z1 = az + 1; z2 = az + 15
    else:
      x1 = ax + 1; x2 = ax + 15; z1 = az + 1; z2 = az + 15
    let box = &"{x1},{ay - 4},{z1},{x2},{ay + 6},{z2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of bsCheckChests:
    if task.buildingKind in ["fortress_wall", "perimeter_wall"] and task.siteBlocks.len == 0:
      outQuery = some(task.siteSurvey(view))
    else:
      outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of bsGatherWood:
    # Sub-phase: chop trees until we have enough logs, then re-plan supplies.
    let gained = max(0, view.countCarried("*_log") - task.startLogs)
    if gained >= task.logsWanted:
      task.subHarvest = false
      let wood = view.findAnyWoodPrefix()
      let isCustomBp = task.buildingKind == "custom" or task.buildingKind.startsWith("ascii:")
      if not isCustomBp and wood != task.woodPrefix:
        task.woodPrefix = wood
        task.blueprint = rotateBlueprint(resolveBlueprint(task.buildingKind, wood), task.buildFacing)
      task.buildPhase = bsCheckChests
      return
    # Handled by runner delegating to forestry when subHarvest == true.
    discard

  of bsWalkChest:
    if task.withdrawQueue.len == 0:
      task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite
      return
    let cw = task.withdrawQueue[0]
    let cx = cw.pos.x.float64 + 0.5
    let cz = cw.pos.z.float64 + 0.5
    let farChest = dist2(view.x, view.z, cx, cz)
    if farChest > 24.0:
      if task.nav.radius < 3.5 or dist2(view.x, view.z, task.nav.targetX, task.nav.targetZ) > 30.0:
        let hopX = view.x + (cx - view.x) / farChest * 22.0
        let hopZ = view.z + (cz - view.z) / farChest * 22.0
        task.nav = initNav(hopX, -999.0, hopZ, 4.0)
      if stepNav(view, task.nav, input, outQuery):
        task.nav.radius = 0
      elif task.nav.failed:
        task.withdrawQueue.delete(0)
        if task.withdrawQueue.len > 0:
          let nextW = task.withdrawQueue[0]
          task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
        else:
          task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite
      return
    if dist2(task.nav.targetX, task.nav.targetZ, cx, cz) > 1.0 or task.nav.radius > 3.5:
      task.nav = initNav(cx, cw.pos.y.float64, cz, 3.0)
    if stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len > 0:
        let nextW = task.withdrawQueue[0]
        task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      else:
        task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite

  of bsWithdraw:
    if task.withdrawQueue.len == 0:
      task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite
      return
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": min(64, w.count)
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bsFindTable:
    if task.craftQueue.len == 0:
      task.buildPhase = bsSurveySite
      return
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 14))

  of bsWalkTable:
    if task.tablePos.isNone:
      task.buildPhase = bsCraftMissing
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsCraftMissing
    elif task.nav.failed:
      task.tablePos = none(BlockPos)
      task.buildPhase = bsCraftMissing

  of bsCraftMissing:
    if task.craftQueue.len == 0:
      task.buildPhase = bsSurveySite
      return
    let step = task.craftQueue[0]
    # Ensure a crafting table is placed nearby if this item needs 3x3 crafting.
    let needsTable = step.item in ["chest", "furnace", "paper", "bookshelf", "enchanting_table",
        "copper_block", "rail", "powered_rail"] or
      step.item.endsWith("_door") or step.item.endsWith("_fence") or
      step.item.endsWith("_fence_gate") or step.item.endsWith("_sign") or step.item.endsWith("_boat") or
      step.item.endsWith("_slab") or step.item.endsWith("_stairs")
    if needsTable and task.tablePos.isNone:
      let reservedTables = materialCounts(task.blueprint).getOrDefault("crafting_table")
      if view.countCarried("crafting_table") <= reservedTables:
        let id = itemIds.getOrDefault("crafting_table", 0)
        if id > 0 and view.countCarried("*_planks") >= 4:
          input.craft = true
          input.craftItem = id
          return
        # No crafting table reachable and no planks to craft one — skip this 3x3 craft item instead of spinning.
        task.craftQueue.delete(0)
        return
      # Place a temporary crafting table next to the bot (keeping any table needed for the blueprint).
      const TableOffsets = [(1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1), (1, 0, 1), (-1, 0, 1)]
      if task.placeRetries >= TableOffsets.len:
        task.craftQueue.delete(0)
        task.placeRetries = 0
        return
      let off = TableOffsets[task.placeRetries]
      let tp: BlockPos = (floor(view.x).int + off[0], floor(view.y).int + off[1], floor(view.z).int + off[2])
      task.tablePos = some(tp)
      let req = %*{"action": "placeBlock", "x": tp.x, "y": tp.y, "z": tp.z, "item": "crafting_table"}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      return
    # Craft one batch per tick using FolkPlayer's direct ActionCraft (handles 2x2 and nearby 3x3).
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of bsSurveySite:
    outQuery = some(task.siteSurvey(view))

  of bsClearWalk:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsPlaceWalk
      task.status = &"building {task.buildingKind}"
      return
    if stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsClearMine
    elif task.nav.failed:
      inc task.clearIdx
      task.chopTicks = 0
      if task.clearIdx < task.clearCells.len:
        let c = task.clearCells[task.clearIdx]
        let navY = if c.y <= task.origin.y: (c.y + 1).float64 else: c.y.float64
        let navR = if c.y <= task.origin.y: 1.6 else: 2.4
        task.nav = initNav(c.x.float64 + 0.5, navY, c.z.float64 + 0.5, navR)

  of bsClearMine:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsPlaceWalk
      task.status = &"building {task.buildingKind}"
      return
    let c = task.clearCells[task.clearIdx]
    let clearHeight =
      if task.siteBlocks.getOrDefault(c) == "torch": 0.25
      elif c.y <= task.origin.y: 0.95
      elif task.chopTicks >= 5: 0.25
      else: 0.5
    aimAt(view, c.x.float64 + 0.5, c.y.float64 + clearHeight, c.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == c and not isReplaceable(view.lookBlock):
      let isStation = view.lookBlock in ["chest", "trapped_chest", "barrel", "furnace", "blast_furnace",
        "smoker", "crafting_table", "enchanting_table", "bookshelf", "anvil", "brewing_stand",
        "smithing_table", "lectern", "grindstone", "loom", "cartography_table", "stonecutter"] or
        view.lookBlock.endsWith("_bed") or view.lookBlock.endsWith("_door") or view.lookBlock.endsWith("_sign")
      let approvedRemodelCut = task.buildingKind == "remodel" and (c in task.remodelClearCells) and (not isStation)
      if preserveSite(view.lookBlock) and not approvedRemodelCut and not (view.lookBlock == "torch" and c.y <= task.origin.y):
        task.stopBuild(&"Protected {view.lookBlock} at {c.x},{c.y},{c.z}.")
        return
      input.mine = true
    if task.chopTicks > 80 or (task.chopTicks > 35 and (not view.hasLook or view.look != c)):
      inc task.clearIdx
      task.chopTicks = 0
      if task.clearIdx < task.clearCells.len:
        let nextC = task.clearCells[task.clearIdx]
        let navY = if nextC.y <= task.origin.y: (nextC.y + 1).float64 else: nextC.y.float64
        let navR = if nextC.y <= task.origin.y: 1.6 else: 2.4
        task.nav = initNav(nextC.x.float64 + 0.5, navY, nextC.z.float64 + 0.5, navR)
        task.buildPhase = bsClearWalk
      else:
        task.buildPhase = bsPlaceWalk
        task.status = &"building {task.buildingKind}"
    elif task.chopTicks == 15 and (not view.hasLook or view.look != c):
      # Step once closer/clear of block corners if initial raycast was occluded (without resetting chopTicks).
      let navY = if c.y <= task.origin.y: (c.y + 1).float64 else: c.y.float64
      task.nav = initNav(c.x.float64 + 0.5, navY, c.z.float64 + 0.5, 1.1)
      task.buildPhase = bsClearWalk

  of bsPickupDrops:
    task.chopTicks = 0
    task.buildPhase = bsPlaceWalk

  of bsPlaceWalk:
    # Check the actual lower layer before continuing past a failed placement.
    if task.placeIdx >= task.blueprint.cells.len or
        view.countCarried(task.blueprint.cells[task.placeIdx].item) == 0:
      if task.scaffoldCells.len > 0:
        task.scaffoldCells.sort(proc(a, b: BlockPos): int = cmp(b.y, a.y))
        task.buildPhase = bsScaffoldCleanWalk
        task.status = &"removing temporary roof scaffold for {task.buildingKind}"
        return
      task.beginReview()
      return
    let cell = task.blueprint.cells[task.placeIdx]
    let wx = (task.origin.x + cell.dx).float64 + 0.5
    let wy = (task.origin.y + cell.dy).float64 + 0.5
    let wz = (task.origin.z + cell.dz).float64 + 0.5
    let dist = dist3(view.x, view.y + EyeHeight, view.z, wx, wy, wz)
    let feetInside = abs(view.x - wx) < 0.75 and abs(view.z - wz) < 0.75 and
      view.y <= wy + 0.5 and view.y + 1.8 >= wy - 0.5
    # Step outside before placing doors, fence gates, or pasture perimeter blocks so the bot
    # never seals itself behind a closed door or inside a closed fenced pen.
    let insideFootprint =
      view.x >= task.origin.x.float64 - 0.1 and view.x <= (task.origin.x + task.blueprint.width).float64 + 0.1 and
      view.z >= task.origin.z.float64 - 0.1 and view.z <= (task.origin.z + task.blueprint.depth).float64 + 0.1
    let mustStepOut = insideFootprint and
      (cell.item.endsWith("_door") or cell.item.endsWith("_fence_gate")) and
      task.blueprint.depth >= 5
    # Before installing the door (leaving the interior), always clean up any temporary interior scaffold first!
    if (cell.item.endsWith("_door") or cell.item.endsWith("_fence_gate")) and task.scaffoldCells.len > 0:
      task.scaffoldCells.sort(proc(a, b: BlockPos): int = cmp(b.y, a.y))
      task.buildPhase = bsScaffoldCleanWalk
      task.status = &"removing temporary roof scaffold before placing door"
      return
    if dist <= 4.1 and not feetInside and not mustStepOut:
      task.chopTicks = 0
      task.buildPhase = bsPlaceBlock
      return
    var stand = standingSpotFor(task.origin, task.blueprint, cell, task.buildFacing)
    # #95: If a high roof/peak cell (dy >= 4) exceeds ground-floor arm reach from stand,
    # build a 1-to-2-block temporary dirt scaffold inside the room (step-up + pillar) so the bot
    # climbs up, places every elevated roof cell cleanly, and removes all scaffold blocks afterward.
    let floorEyeDist = dist3(stand.x, float64(task.origin.y + 1) + EyeHeight, stand.z, wx, wy, wz)
    let needsElevation = cell.dy >= 4 and (floorEyeDist > 4.0 or wy - (float64(task.origin.y + 1) + EyeHeight) > 3.55)
    if needsElevation and task.blueprint.width >= 3 and task.blueprint.depth >= 3:
      var bestScTop = none(BlockPos)
      for sc in task.scaffoldCells:
        let dFromTop = dist3(sc.x.float64 + 0.5, float64(sc.y + 1) + EyeHeight, sc.z.float64 + 0.5, wx, wy, wz)
        if dFromTop <= 4.05:
          if bestScTop.isNone or sc.y > bestScTop.get().y:
            bestScTop = some(sc)
      if bestScTop.isSome:
        let topSc = bestScTop.get()
        stand = (topSc.x.float64 + 0.5, float64(topSc.y + 1), topSc.z.float64 + 0.5)
      elif view.countCarried("dirt") > 0:
        # Pick an open interior column near the target cell (never colliding with dy=1..2 blueprint cells).
        let scX = clamp(task.origin.x + cell.dx, task.origin.x + 1, task.origin.x + task.blueprint.width - 2)
        let scZ = clamp(task.origin.z + cell.dz, task.origin.z + 1, task.origin.z + task.blueprint.depth - 2)
        var nextSc = none(BlockPos)
        let p1: BlockPos = (scX, task.origin.y + 1, scZ)
        let p2: BlockPos = (scX, task.origin.y + 2, scZ)
        let needY2 = wy - (float64(task.origin.y + 2) + EyeHeight) > 3.55
        if p1 notin task.scaffoldCells:
          nextSc = some(p1)
        elif needY2:
          # Place an adjacent 1-high step-up block before stacking y+2 so the bot walks straight up!
          var stepUp = (scX, task.origin.y + 1, scZ)
          for (sdx, sdz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
            let cx = scX + sdx
            let cz = scZ + sdz
            if cx in (task.origin.x + 1)..(task.origin.x + task.blueprint.width - 2) and
                cz in (task.origin.z + 1)..(task.origin.z + task.blueprint.depth - 2):
              stepUp = (cx, task.origin.y + 1, cz)
              break
          if stepUp != p1 and stepUp notin task.scaffoldCells:
            nextSc = some(stepUp)
          elif p2 notin task.scaffoldCells:
            nextSc = some(p2)
        if nextSc.isSome:
          let sp = nextSc.get()
          let sdist = dist3(view.x, view.y + EyeHeight, view.z, sp.x.float64 + 0.5, sp.y.float64 + 0.5, sp.z.float64 + 0.5)
          let onSp = abs(view.x - (sp.x.float64 + 0.5)) < 0.75 and abs(view.z - (sp.z.float64 + 0.5)) < 0.75 and
            view.y <= sp.y.float64 + 0.9 and view.y + 1.8 >= sp.y.float64 - 0.1
          if sdist <= 4.1 and not onSp:
            task.scaffoldTarget = sp
            task.buildPhase = bsScaffoldPlace
            return
          # Step slightly aside from sp so we can place the scaffold cleanly.
          var sideX = sp.x.float64 + 0.5
          var sideZ = sp.z.float64 + 0.5
          if sp.x > task.origin.x + 1: sideX -= 1.5 else: sideX += 1.5
          stand = (sideX, float64(task.origin.y + 1), sideZ)
    if feetInside and dist2(stand.x, stand.z, wx, wz) < 1.25:
      # Never clamp back onto a corner block's own center; step inward toward the building center.
      let cx = task.origin.x.float64 + task.blueprint.width.float64 * 0.5
      let cz = task.origin.z.float64 + task.blueprint.depth.float64 * 0.5
      let offX = if wx >= cx: wx - 1.8 else: wx + 1.8
      let offZ = if wz >= cz: wz - 1.8 else: wz + 1.8
      stand = (offX, stand.y, offZ)
    let goalX = if task.placeRetries > 0 and not mustStepOut and not feetInside: wx else: stand.x
    let goalZ = if task.placeRetries > 0 and not mustStepOut and not feetInside: wz else: stand.z
    let goalR = if mustStepOut or feetInside: 0.6 elif task.placeRetries > 0: 1.5 else: 1.0
    let farD = dist2(view.x, view.z, goalX, goalZ)
    if farD > 24.0:
      # Returning from a distant bsGatherWood forest run or base chest supply fetch can exceed
      # bounded A* reach; step back toward the build site in bounded 20-block hops.
      if task.nav.radius < 3.5 or dist2(view.x, view.z, task.nav.targetX, task.nav.targetZ) > 30.0:
        let hopX = view.x + (goalX - view.x) / farD * 22.0
        let hopZ = view.z + (goalZ - view.z) / farD * 22.0
        task.nav = initNav(hopX, -999.0, hopZ, 4.0)
      if stepNav(view, task.nav, input, outQuery):
        task.nav.radius = 0
      elif task.nav.failed:
        inc task.chopTicks
        task.nav.radius = 0
        if task.chopTicks >= 5:
          let anchor = anchorCoords(task, view)
          task.stopBuild(&"Couldn't reach build site for {task.buildingKind} around {anchor.x},{anchor.y},{anchor.z}.")
      return
    if dist2(task.nav.targetX, task.nav.targetZ, goalX, goalZ) > 0.5 or task.nav.radius == 0 or task.nav.radius > 3.0:
      task.nav = initNav(goalX, stand.y, goalZ, goalR)
    if stepNav(view, task.nav, input, outQuery):
      if dist <= 4.35 and not feetInside and not mustStepOut:
        task.buildPhase = bsPlaceBlock
      elif mustStepOut or feetInside:
        inc task.placeRetries
        if task.placeRetries >= 4:
          task.beginReview()
          return
        else:
          task.nav = initNav(stand.x, stand.y, stand.z, 0.5)
      else:
        # Still out of reach from stand — increment placeRetries so goalX/goalZ switches cleanly to (wx, wz)
        # without ping-ponging back to stand, and review after 3 attempts if permanently out of vertical reach.
        inc task.placeRetries
        if task.placeRetries >= 3:
          task.beginReview()
          return
        else:
          task.nav = initNav(wx, stand.y, wz, 1.5)
    elif task.nav.failed:
      if dist <= 4.45 and not feetInside:
        task.chopTicks = 0
        task.buildPhase = bsPlaceBlock
      else:
        if dist > 12.0:
          inc task.chopTicks
          if task.chopTicks >= 5:
            # Don't waste 12 minutes failing A* on all 200+ blueprint cells when the build site is unreachable!
            task.finished = true
            task.ok = false
            let anchor = anchorCoords(task, view)
            task.message = if task.placedCount > 0:
              &"Stopped building {task.buildingKind} after placing {task.placedCount} block(s)—couldn't reach the site around {anchor.x},{anchor.y},{anchor.z}."
            else:
              &"Couldn't reach build site for {task.buildingKind} around {anchor.x},{anchor.y},{anchor.z}."
            return
          task.nav.radius = 0
          return
        task.beginReview()

  of bsPlaceBlock:
    if task.placeIdx >= task.blueprint.cells.len:
      task.buildPhase = bsPlaceWalk
      return
    let cell = task.blueprint.cells[task.placeIdx]
    let tx = task.origin.x + cell.dx
    let ty = task.origin.y + cell.dy
    let tz = task.origin.z + cell.dz
    aimAt(view, tx.float64 + 0.5, ty.float64 + 0.5, tz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": tx, "y": ty, "z": tz, "item": cell.item, "facing": cell.facing}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bsScaffoldPlace:
    let sp = task.scaffoldTarget
    aimAt(view, sp.x.float64 + 0.5, sp.y.float64 + 0.5, sp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": sp.x, "y": sp.y, "z": sp.z, "item": "dirt"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bsScaffoldCleanWalk:
    if task.scaffoldCells.len == 0:
      if task.placeIdx < task.blueprint.cells.len:
        task.buildPhase = bsPlaceWalk
      else:
        task.beginReview()
      return
    let sc = task.scaffoldCells[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, sc.x.float64 + 0.5, sc.y.float64 + 0.5, sc.z.float64 + 0.5)
    let standingOnTop = abs(view.x - (sc.x.float64 + 0.5)) < 0.7 and abs(view.z - (sc.z.float64 + 0.5)) < 0.7 and
      view.y >= sc.y.float64 + 0.8
    if d <= 4.1 and not standingOnTop:
      task.chopTicks = 0
      task.buildPhase = bsScaffoldCleanMine
      return
    var gx = sc.x.float64 + 0.5
    var gz = sc.z.float64 + 0.5
    if standingOnTop:
      if sc.x > task.origin.x + 1: gx -= 1.5 else: gx += 1.5
    if dist2(task.nav.targetX, task.nav.targetZ, gx, gz) > 0.5 or task.nav.radius == 0:
      task.nav = initNav(gx, float64(task.origin.y + 1), gz, 1.4)
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.chopTicks = 0
      task.buildPhase = bsScaffoldCleanMine

  of bsScaffoldCleanMine:
    if task.scaffoldCells.len == 0:
      task.buildPhase = bsScaffoldCleanWalk
      return
    let sc = task.scaffoldCells[0]
    let shovel = view.findBestShovel()
    if shovel >= 0 and shovel < 9 and view.selectedSlot != shovel:
      input.selectSlot = shovel.int8
    aimAt(view, sc.x.float64 + 0.5, sc.y.float64 + 0.5, sc.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == sc and not isReplaceable(view.lookBlock):
      input.mine = true
    if task.chopTicks > 45 or (task.chopTicks > 6 and (not view.hasLook or view.look != sc or isReplaceable(view.lookBlock))):
      task.scaffoldCells.delete(0)
      task.nav.radius = 0
      task.buildPhase = bsScaffoldCleanWalk

  of bsVerifyBuild: outQuery = some(task.reviewQuery())
  of bsOpenEntry, bsCloseEntry:
    if task.entryDoor.item.endsWith("_fence_gate"):
      let gp: BlockPos = (task.origin.x + task.entryDoor.dx, task.origin.y + task.entryDoor.dy,
        task.origin.z + task.entryDoor.dz)
      aimAt(view, gp.x.float64 + 0.5, gp.y.float64 + 0.5, gp.z.float64 + 0.5, input)
      if not (view.hasLook and view.look == gp and view.lookBlock == task.entryDoor.item):
        inc task.chopTicks
        if task.chopTicks <= 20: return
        task.stopBuild("Unable to aim at the pasture gate.")
        return
      task.chopTicks = 0
    outQuery = some(task.entryQuery())
  of bsReadEntry, bsReadLintel, bsReadLight, bsStreet: outQuery = some(task.entryQuery())

  of bsIgnitePortal:
    let flintSlot = view.findSlot("flint_and_steel")
    if flintSlot < 0:
      task.ignitionAttempted = true
      task.beginReview()
      return
    if flintSlot < 9 and view.selectedSlot != flintSlot:
      input.selectSlot = flintSlot.int8
    elif flintSlot >= 9:
      input.swapFrom = flintSlot.int8
      input.swapTo = 0
      return
    # Aim at the top face of the lower inner obsidian block (rotated from (1, 1, 1)).
    var obsCell = (1, 1, 1)
    for c in task.blueprint.cells:
      if c.item == "obsidian" and c.dy == 1:
        obsCell = (c.dx, c.dy, c.dz)
        break
    let ox = (task.origin.x + obsCell[0]).float64 + 0.5
    let oy = (task.origin.y + obsCell[1]).float64 + 0.98
    let oz = (task.origin.z + obsCell[2]).float64 + 0.5
    let d = dist3(view.x, view.y + EyeHeight, view.z, ox, oy, oz)
    # Must stand at least at origin.y + 1 (on the pad) so eyes look DOWN onto the top face of the bottom obsidian bar.
    if d > 3.2 or view.y + EyeHeight < oy + 0.35:
      discard stepNav(view, task.nav, input, outQuery)
      return
    aimAt(view, ox, oy, oz, input)
    inc task.chopTicks
    if task.chopTicks == 4:
      input.use = true
    if task.chopTicks >= 16:
      task.ignitionAttempted = true
      task.beginReview()

  of bsExitBuilding:
    task.stepEntry(view,input,outQuery)
    if task.finished and task.ok and not view.nonOverworld:
      saveUnfinishedPlan(task.siteKey(view.name), "")
