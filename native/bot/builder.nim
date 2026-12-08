## Generic survival blueprint builder in Nim.
## Builds house, crafting_building, storage_building, or custom blueprints:
## pulls supplies from ordinary nearby chests, crafts planks/tables/chests/doors,
## automatically harvests nearby trees if short on wood, clears site, places layer by layer.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[blueprints, nav, types]

proc isReplaceable(blockName: string): bool =
  ## Blocks that can be placed into directly without mining.
  blockName in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "large_fern",
    "snow", "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "oxeye_daisy", "dead_bush"]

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
    customBlueprint = none(Blueprint)) =
  ## Start a survival construction task from a named or custom blueprint.
  let wood = view.findAnyWoodPrefix()
  let bp = if customBlueprint.isSome: customBlueprint.get() else: resolveBlueprint(kind, wood)
  let origin = chooseOrigin(view, explicitX, explicitY, explicitZ, bp)
  task = BotTask(
    kind: tkBuild,
    status: &"planning {bp.name} at {origin.x} {origin.y} {origin.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 6000,
    buildPhase: bsCheckChests,
    buildingKind: bp.name,
    blueprint: bp,
    origin: origin,
    woodPrefix: wood,
    replyRecipient: recipient
  )

proc planSupplies(task: var BotTask, view: ActorView) =
  ## Determine withdrawals from ordinary chests and crafting steps needed for the blueprint.
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)
  let needed = materialCounts(task.blueprint)
  var have: Table[string, int]
  for entry in view.inventory:
    have[entry.item] = have.getOrDefault(entry.item) + entry.count

  # Also see if any ordinary chest holds planks of another wood species so we adapt seamlessly.
  if have.getOrDefault(task.woodPrefix & "_planks") == 0:
    for c in task.chests:
      for item, count in c.items:
        if item.endsWith("_planks") and count >= 16:
          let prefix = item[0 ..< item.len - "_planks".len]
          if prefix != task.woodPrefix:
            task.woodPrefix = prefix
            task.blueprint = resolveBlueprint(task.buildingKind, prefix)
            break

  let freshNeeded = materialCounts(task.blueprint)
  var virtualHave = have

  # 1. Queue withdrawals from ordinary nearby chests for directly needed items.
  for item, req in freshNeeded:
    var deficit = req - virtualHave.getOrDefault(item)
    if deficit <= 0: continue
    for c in task.chests:
      if deficit <= 0: break
      let avail = c.items.getOrDefault(item)
      if avail > 0:
        let take = min(deficit, avail)
        task.withdrawQueue.add (c.pos, item, take)
        virtualHave[item] = virtualHave.getOrDefault(item) + take
        deficit -= take

  # 2. Plan crafting for wood items (planks, crafting_table, chest, door) & furnace.
  let planks = task.woodPrefix & "_planks"
  let logItem = task.woodPrefix & "_log"
  var extraPlanksNeeded = 0
  for item, req in freshNeeded:
    let deficit = req - virtualHave.getOrDefault(item)
    if deficit <= 0: continue
    if item == "crafting_table":
      task.craftQueue.add ("crafting_table", deficit)
      extraPlanksNeeded += deficit * 4
    elif item == "chest":
      task.craftQueue.add ("chest", deficit)
      extraPlanksNeeded += deficit * 8
    elif item.endsWith("_door"):
      let batches = (deficit + 2) div 3
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 6
    elif item == "furnace":
      let cobbleHave = virtualHave.getOrDefault("cobblestone")
      var cobbleNeed = deficit * 8 - cobbleHave
      if cobbleNeed > 0:
        for c in task.chests:
          if cobbleNeed <= 0: break
          let avail = c.items.getOrDefault("cobblestone")
          if avail > 0:
            let take = min(cobbleNeed, avail)
            task.withdrawQueue.add (c.pos, "cobblestone", take)
            virtualHave["cobblestone"] = virtualHave.getOrDefault("cobblestone") + take
            cobbleNeed -= take
      if virtualHave.getOrDefault("cobblestone") >= deficit * 8:
        task.craftQueue.add ("furnace", deficit)

  # 3. Account for planks needed directly + for crafted wood items.
  let totalPlanksNeeded = freshNeeded.getOrDefault(planks) + extraPlanksNeeded
  var plankDeficit = totalPlanksNeeded - virtualHave.getOrDefault(planks)
  if plankDeficit > 0:
    # Pull extra planks from chests first.
    for c in task.chests:
      if plankDeficit <= 0: break
      let avail = c.items.getOrDefault(planks)
      if avail > 0:
        let take = min(plankDeficit, avail)
        task.withdrawQueue.add (c.pos, planks, take)
        virtualHave[planks] = virtualHave.getOrDefault(planks) + take
        plankDeficit -= take
  if plankDeficit > 0:
    let logsForPlanks = (plankDeficit + 3) div 4
    var logDeficit = logsForPlanks - virtualHave.getOrDefault(logItem)
    if logDeficit > 0:
      for c in task.chests:
        if logDeficit <= 0: break
        let avail = c.items.getOrDefault(logItem)
        if avail > 0:
          let take = min(logDeficit, avail)
          task.withdrawQueue.add (c.pos, logItem, take)
          virtualHave[logItem] = virtualHave.getOrDefault(logItem) + take
          logDeficit -= take
    if logsForPlanks > 0:
      # Craft planks before crafting chests/tables/doors.
      task.craftQueue.insert((planks, logsForPlanks), 0)

  # Check if we still need logs from trees.
  let totalLogsInQueue = if plankDeficit > 0: (plankDeficit + 3) div 4 else: 0
  let logsAvailable = virtualHave.getOrDefault(logItem)
  if totalLogsInQueue > logsAvailable:
    task.logsWanted = clamp(totalLogsInQueue - logsAvailable, 4, 24)
    task.startLogs = view.countCarried("*_log")
    task.species = ""
    task.forestPhase = fsScan
    task.subHarvest = true
    task.buildPhase = bsGatherWood
    task.status = &"gathering {task.logsWanted} logs for {task.buildingKind}"
  elif task.withdrawQueue.len > 0:
    let nextW = task.withdrawQueue[0]
    task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
    task.buildPhase = bsWalkChest
    task.status = &"fetching {nextW.count} {nextW.item} from chest"
  elif task.craftQueue.len > 0:
    task.buildPhase = bsCraftMissing
    task.status = &"crafting materials for {task.buildingKind}"
  else:
    task.buildPhase = bsSurveySite

proc handleBuildReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active construction job.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.buildPhase
  of bsCheckChests:
    task.chests.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          var info = ChestInfo(pos: (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt()))
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"].pairs:
              info.items[k] = v.getInt()
          task.chests.add info
    except CatchableError:
      discard
    planSupplies(task, view)

  of bsWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.buildPhase = bsWalkChest
    elif task.craftQueue.len > 0:
      task.buildPhase = bsCraftMissing
    else:
      task.buildPhase = bsSurveySite

  of bsSurveySite:
    # Identify any solid obstructions inside the blueprint interior (dy >= 1) that need clearing.
    task.clearCells.setLen(0)
    task.clearIdx = 0
    var existing: Table[BlockPos, string]
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4:
          try:
            existing[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    for dy in 1 ..< task.blueprint.height:
      for dx in 0 ..< task.blueprint.width:
        for dz in 0 ..< task.blueprint.depth:
          let p: BlockPos = (task.origin.x + dx, task.origin.y + dy, task.origin.z + dz)
          let b = existing.getOrDefault(p)
          if b != "" and not isReplaceable(b):
            # Don't clear blocks that already match the blueprint cell.
            var matches = false
            for cell in task.blueprint.cells:
              if cell.dx == dx and cell.dy == dy and cell.dz == dz and cell.item == b:
                matches = true
                break
            if not matches:
              task.clearCells.add p
    task.placeIdx = 0
    task.placedCount = 0
    task.placeRetries = 0
    if task.clearCells.len > 0:
      let c = task.clearCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 3.2)
      task.buildPhase = bsClearWalk
      task.status = &"clearing build site for {task.buildingKind}"
    else:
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
      inc task.placedCount
      inc task.placeIdx
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= 3:
        inc task.placeIdx
        task.placeRetries = 0
    task.buildPhase = bsPlaceWalk

  else:
    discard

proc standingSpotFor(origin: BlockPos, bp: Blueprint, cell: BlueprintCell): tuple[x, y, z: float64] =
  ## Pick a safe standing point outside the target block within placement reach.
  let tx = origin.x + cell.dx
  let ty = origin.y + cell.dy
  let tz = origin.z + cell.dz
  # Stand just outside the nearest perimeter edge for wall/roof blocks, or 2 blocks back for interior.
  var sx = tx.float64 + 0.5
  var sz = tz.float64 + 0.5
  if cell.dz == 0: sz -= 2.0
  elif cell.dz == bp.depth - 1: sz += 2.0
  elif cell.dx == 0: sx -= 2.0
  elif cell.dx == bp.width - 1: sx += 2.0
  else: sz -= 2.0
  (sx, float64(origin.y + max(0, cell.dy - 1)), sz)

proc stepBuild*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Advance blueprint construction by one game tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.placedCount > 0
    task.message = &"Built {task.placedCount}/{task.blueprint.cells.len} blocks of {task.buildingKind} before hitting the time limit."
    return
  if task.waitingQueryId != 0: return

  case task.buildPhase
  of bsCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of bsGatherWood:
    # Sub-phase: chop trees until we have enough logs, then re-plan supplies.
    let gained = max(0, view.countCarried("*_log") - task.startLogs)
    if gained >= task.logsWanted:
      task.subHarvest = false
      let wood = view.findAnyWoodPrefix()
      if wood != task.woodPrefix:
        task.woodPrefix = wood
        task.blueprint = resolveBlueprint(task.buildingKind, wood)
      task.buildPhase = bsCheckChests
      return
    # Handled by runner delegating to forestry when subHarvest == true.
    discard

  of bsWalkChest:
    if task.withdrawQueue.len == 0:
      task.buildPhase = if task.craftQueue.len > 0: bsCraftMissing else: bsSurveySite
      return
    if stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len > 0:
        let nextW = task.withdrawQueue[0]
        task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      else:
        task.buildPhase = if task.craftQueue.len > 0: bsCraftMissing else: bsSurveySite

  of bsWithdraw:
    if task.withdrawQueue.len == 0:
      task.buildPhase = if task.craftQueue.len > 0: bsCraftMissing else: bsSurveySite
      return
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": min(64, w.count)
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bsCraftMissing:
    if task.craftQueue.len == 0:
      task.buildPhase = bsSurveySite
      return
    let step = task.craftQueue[0]
    # Ensure a crafting table is placed nearby if this item needs 3x3 crafting.
    let needsTable = step.item in ["chest", "furnace"] or step.item.endsWith("_door")
    if needsTable and task.tablePos.isNone:
      let reservedTables = materialCounts(task.blueprint).getOrDefault("crafting_table")
      if view.countCarried("crafting_table") <= reservedTables:
        let id = itemIds.getOrDefault("crafting_table", 0)
        if id > 0:
          input.craft = true
          input.craftItem = id
          return
      # Place a temporary crafting table next to the bot (keeping any table needed for the blueprint).
      let tp: BlockPos = (floor(view.x).int + 1, floor(view.y).int, floor(view.z).int)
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
    let o = task.origin
    let bp = task.blueprint
    let box = &"{o.x},{o.y},{o.z},{o.x + bp.width - 1},{o.y + bp.height - 1},{o.z + bp.depth - 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of bsClearWalk:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsPlaceWalk
      return
    if stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.buildPhase = bsClearMine
    elif task.nav.failed:
      inc task.clearIdx
      if task.clearIdx < task.clearCells.len:
        let c = task.clearCells[task.clearIdx]
        task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 3.2)

  of bsClearMine:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsPlaceWalk
      return
    let c = task.clearCells[task.clearIdx]
    aimAt(view, c.x.float64 + 0.5, c.y.float64 + 0.5, c.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == c and not isReplaceable(view.lookBlock):
      input.mine = true
    if task.chopTicks > 80 or (task.chopTicks > 5 and (not view.hasLook or view.look != c)):
      inc task.clearIdx
      if task.clearIdx < task.clearCells.len:
        let nextC = task.clearCells[task.clearIdx]
        task.nav = initNav(nextC.x.float64 + 0.5, nextC.y.float64, nextC.z.float64 + 0.5, 3.2)
        task.buildPhase = bsClearWalk
      else:
        task.buildPhase = bsPlaceWalk

  of bsPlaceWalk:
    # Skip any blueprint cell for which we don't carry the material (e.g. optional furnace if no cobble).
    while task.placeIdx < task.blueprint.cells.len:
      let cell = task.blueprint.cells[task.placeIdx]
      if view.countCarried(cell.item) > 0: break
      inc task.placeIdx
    if task.placeIdx >= task.blueprint.cells.len:
      task.finished = true
      task.ok = task.placedCount > 0
      task.message = if task.placedCount > 0:
        &"Finished building the {task.buildingKind} at {task.origin.x}, {task.origin.y}, {task.origin.z} ({task.placedCount} blocks placed)."
      else:
        &"Couldn't build the {task.buildingKind}: missing building materials ({task.woodPrefix}_planks)."
      return
    let cell = task.blueprint.cells[task.placeIdx]
    let wx = (task.origin.x + cell.dx).float64 + 0.5
    let wy = (task.origin.y + cell.dy).float64 + 0.5
    let wz = (task.origin.z + cell.dz).float64 + 0.5
    let dist = dist3(view.x, view.y + EyeHeight, view.z, wx, wy, wz)
    let feetInside = abs(view.x - wx) < 0.75 and abs(view.z - wz) < 0.75 and
      view.y <= wy + 0.5 and view.y + 1.8 >= wy - 0.5
    if dist <= 4.3 and not feetInside:
      task.buildPhase = bsPlaceBlock
      return
    let stand = standingSpotFor(task.origin, task.blueprint, cell)
    if dist2(task.nav.targetX, task.nav.targetZ, stand.x, stand.z) > 0.5 or task.nav.radius == 0:
      task.nav = initNav(stand.x, stand.y, stand.z, 2.2)
    if stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsPlaceBlock
    elif task.nav.failed:
      # Try placing directly if within reach anyway; otherwise skip cell.
      if dist <= 4.5 and not feetInside:
        task.buildPhase = bsPlaceBlock
      else:
        inc task.placeIdx
        task.placeRetries = 0

  of bsPlaceBlock:
    if task.placeIdx >= task.blueprint.cells.len:
      task.buildPhase = bsPlaceWalk
      return
    let cell = task.blueprint.cells[task.placeIdx]
    let tx = task.origin.x + cell.dx
    let ty = task.origin.y + cell.dy
    let tz = task.origin.z + cell.dz
    aimAt(view, tx.float64 + 0.5, ty.float64 + 0.5, tz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": tx, "y": ty, "z": tz, "item": cell.item}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
