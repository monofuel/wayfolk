## Minecart rail laying and track verification (`tkLayRails`).

import
  std/[json, options, strformat, strutils, tables],
  ./[creative_common, exact_mine, nav, rail_audit, roads, types]

proc advanceRailCell(task: var BotTask, view: ActorView) =
  inc task.railIdx
  if task.railIdx >= task.railCells.len or
      (view.countCarried("rail") <= 0 and view.countCarried("powered_rail") <= 0):
    task.finished = true
    task.ok = task.railIdx == task.railCells.len and task.railPlaced > 0
    if task.ok:
      task.message = &"Laid {task.railPlaced} rails ({task.railPoweredPlaced} powered) along the minecart line."
    else:
      task.message = "Couldn't lay rails—need iron/gold/redstone or rails in chests."
  else:
    let c = task.railCells[task.railIdx]
    task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
    task.railPhase = rlWalkCell

proc reclaimPartial(task: var BotTask, view: ActorView) =
  ## A failed new line may leave only a short, isolated run. Recheck its entire
  ## component against this task's successful placements before taking it up.
  if not task.finished or task.ok or task.buildingKind != "" or
      task.placedRails.len notin 1..5 or view.players.len != 0: return
  let
    placed = move(task.placedRails)
    reason = task.message
    recipient = task.replyRecipient
  startTidyBase(task, view, 6, recipient)
  task.buildingKind = "reclaim"
  task.placedRails = placed
  task.message = reason

proc handleLayRailsReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  defer: task.reclaimPartial(view)
  case task.railPhase
  of rlCheckChests:
    task.chests = parseChestsReply(reply, view)
    task.withdrawQueue.setLen(0)
    task.craftQueue.setLen(0)
    let wantTotal = task.railCells.len
    let wantPowered = max(1, wantTotal div 8)
    let wantNormal = max(1, wantTotal - wantPowered)

    var virtualHave = initTable[string, int]()
    for e in view.inventory:
      virtualHave[e.item] = virtualHave.getOrDefault(e.item) + e.count

    template pullChest(itemName: string, want: int) =
      var rem = want - virtualHave.getOrDefault(itemName)
      if rem > 0:
        for i in 0 ..< task.chests.len:
          if rem <= 0: break
          let avail = task.chests[i].items.getOrDefault(itemName)
          if avail > 0:
            let take = min(rem, avail)
            task.withdrawQueue.add (task.chests[i].pos, itemName, take)
            task.chests[i].items[itemName] = avail - take
            virtualHave[itemName] = virtualHave.getOrDefault(itemName) + take
            rem -= take

    pullChest("rail", wantNormal)
    pullChest("powered_rail", wantPowered)
    pullChest("redstone_torch", wantPowered)

    var sticksNeed = 0
    let normDef = wantNormal - virtualHave.getOrDefault("rail")
    if normDef > 0:
      let batches = (normDef + 15) div 16
      pullChest("iron_ingot", batches * 6)
      let craftable = min(batches, virtualHave.getOrDefault("iron_ingot") div 6)
      if craftable > 0:
        task.craftQueue.add ("rail", craftable)
        sticksNeed += craftable

    let powDef = wantPowered - virtualHave.getOrDefault("powered_rail")
    if powDef > 0:
      let batches = (powDef + 5) div 6
      pullChest("gold_ingot", batches * 6)
      pullChest("redstone", batches)
      let craftable = min(batches, min(virtualHave.getOrDefault("gold_ingot") div 6, virtualHave.getOrDefault("redstone")))
      if craftable > 0:
        task.craftQueue.add ("powered_rail", craftable)
        virtualHave["redstone"] = virtualHave.getOrDefault("redstone") - craftable
        sticksNeed += craftable

    let rtDef = wantPowered - virtualHave.getOrDefault("redstone_torch")
    if rtDef > 0:
      pullChest("redstone", rtDef)
      let craftable = min(rtDef, virtualHave.getOrDefault("redstone"))
      if craftable > 0:
        task.craftQueue.add ("redstone_torch", craftable)
        sticksNeed += craftable

    if sticksNeed > 0:
      pullChest("stick", sticksNeed)
      let stickDef = sticksNeed - virtualHave.getOrDefault("stick")
      if stickDef > 0:
        let wood = view.findAnyWoodPrefix()
        let planks = wood & "_planks"
        let sBatches = (stickDef + 3) div 4
        pullChest(planks, sBatches * 2)
        if virtualHave.getOrDefault(planks) < sBatches * 2:
          for sp in ["spruce", "oak", "birch"]:
            pullChest(sp & "_planks", sBatches * 2)
            if virtualHave.getOrDefault(sp & "_planks") >= sBatches * 2: break
        task.craftQueue.insert(("stick", sBatches), 0)

    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.railPhase = rlWalkChest
      task.status = &"fetching {w.item} for minecart track"
    elif task.craftQueue.len > 0:
      task.railPhase = rlFindTable
    elif view.countCarried("rail") > 0 or view.countCarried("powered_rail") > 0:
      let c = task.railCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.railPhase = rlWalkCell
    else:
      task.finished = true
      task.ok = false
      task.message = "Couldn't find or craft rails in nearby chests."

  of rlWithdraw:
    if task.withdrawQueue.len > 0: task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.railPhase = rlWalkChest
    elif task.craftQueue.len > 0:
      task.railPhase = rlFindTable
    else:
      let c = task.railCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.railPhase = rlWalkCell

  of rlFindTable:
    let cands = findSortedBlockPositions(reply, view)
    if cands.len > 0:
      task.candidates = cands
      task.candidateIdx = 0
      task.tablePos = some(cands[0])
      let tp = cands[0]
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.railPhase = rlWalkTable
    else:
      task.finished = true
      task.ok = false
      task.message = "Couldn't find a crafting table to craft rails."

  of rlRemoveCorner, rlVerifyCorner: task.inspectCorner(kind, reply)

  of rlInspectCol:
    if kind != "region" or reply.len == 0 or reply.startsWith("error:"):
      task.finished = true
      task.message = "Track incomplete. Missing terrain survey."
      return
    var blocks = initTable[BlockPos, string]()
    for entry in reply.split(';'):
      let parts = entry.split(',')
      if parts.len == 4:
        try:
          blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          continue
        except ValueError: discard
      task.finished = true
      task.message = "Track incomplete. Invalid terrain survey."
      return
    let c = task.railCells[task.railIdx]
    # Do not climb walls or skip onto a roof behind an obstruction.
    var foundY = none(int)
    var needBridgeY = none(int)
    for dy in [0, -1, 1]:
      if task.railPlaced > 0 and abs(c.y+dy-task.railSurfaceY) > 1: continue
      let gy = c.y + dy
      let ground = blocks.getOrDefault((c.x, gy - 1, c.z))
      let at = blocks.getOrDefault((c.x, gy, c.z))
      let head = blocks.getOrDefault((c.x, gy + 1, c.z))
      if (isSolidRailBase(ground) or at in ["rail", "powered_rail"]) and
          isReplaceableSurface(at) and isReplaceableSurface(head):
        foundY = some(gy)
        break
    if foundY.isNone:
      # Check if we can bridge a gap (air/water below c.y with replaceable air at c.y and c.y+1).
      let atTarget = blocks.getOrDefault((c.x, c.y, c.z))
      let headTarget = blocks.getOrDefault((c.x, c.y + 1, c.z))
      let belowTarget = blocks.getOrDefault((c.x, c.y - 1, c.z))
      if atTarget notin ["rail", "powered_rail"] and isReplaceableSurface(atTarget) and isReplaceableSurface(headTarget) and
          belowTarget in ["", "air", "cave_air", "water", "flowing_water", "snow", "grass"] and
          view.findRailSupportBlock() != "":
        needBridgeY = some(c.y)
      else:
        task.finished = true
        task.message = "Track incomplete. Stopped before an obstruction."
        return
    let ry = if foundY.isSome: foundY.get() else: needBridgeY.get()
    task.railSurfaceY = ry
    let curBlock = blocks.getOrDefault((c.x, ry, c.z))
    if curBlock in ["rail", "powered_rail"]:
      if curBlock == "powered_rail" and isRailTurn(task.railCells, task.railIdx):
        task.finished = true
        task.message = "Track incomplete. Existing powered rail cannot turn."
        return
      advanceRailCell(task, view)
      return
    # Determine optional side spot for redstone torch when placing powered_rail every 8th straight cell.
    # Powered rails CANNOT curve on turns (only regular rail bends), and unpowered powered rails act as brakes!
    task.railPowerPos = none(BlockPos)
    let onTurn = isRailTurn(task.railCells, task.railIdx)
    let wantPoweredSlot = (not onTurn) and (task.railIdx mod 8 == 2 or task.railIdx == task.railCells.len - 1) and
      view.countCarried("powered_rail") > 0 and view.countCarried("redstone_torch") > 0
    if wantPoweredSlot:
      for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
        let tx = c.x + dx
        let tz = c.z + dz
        var onTrack = false
        for rc in task.railCells:
          if rc.x == tx and rc.z == tz:
            onTrack = true
            break
        if onTrack: continue
        let sideGround = blocks.getOrDefault((tx, ry - 1, tz))
        let sideAt = blocks.getOrDefault((tx, ry, tz))
        if isSolidRailBase(sideGround) and
            sideAt in ["", "air", "cave_air", "snow", "grass"]:
          task.railPowerPos = some((tx, ry, tz))
          break
    let canPlacePowered = wantPoweredSlot and task.railPowerPos.isSome
    task.targetItem = if canPlacePowered: "powered_rail" else: "rail"
    if view.countCarried(task.targetItem) <= 0:
      if onTurn:
        # Never place a powered_rail on a turn when out of regular rails—stop cleanly instead!
        task.finished = true
        task.ok = false
        task.message = &"Laid {task.railPlaced} rails—stopped at a turn because I'm out of regular rails (powered rails cannot curve)."
        return
      elif view.countCarried("rail") > 0:
        task.targetItem = "rail"
      elif task.railPowerPos.isSome and view.countCarried("redstone_torch") > 0:
        task.targetItem = "powered_rail"
      else:
        task.finished = true
        task.ok = false
        task.message = &"Laid {task.railPlaced} rails—ran out of regular rails (avoiding unpowered powered rails)."
        return
    task.railPhase = if needBridgeY.isSome: rlPlaceBase
      elif canPlacePowered: rlPlacePower
      else: rlPlaceRail

  of rlPlaceBase, rlPlacePower:
    let doc = try: parseJson(reply) except JsonParsingError: newJObject()
    if kind != "interact" or not doc{"ok"}.getBool():
      task.finished = true
      task.message = "Track incomplete. Could not place the support or redstone torch."
      return
    task.railPhase = if task.railPhase == rlPlaceBase and task.targetItem == "powered_rail":
        rlPlacePower
      else: rlPlaceRail

  of rlPlaceRail:
    if task.buildingKind == "rails":
      task.railPhase = rlVerifyCorner
      return
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if kind == "interact" and doc{"ok"}.getBool():
      let c = task.railCells[task.railIdx]
      task.placedRails[(c.x, task.railSurfaceY, c.z)] = task.targetItem
      inc task.railPlaced
      if task.targetItem == "powered_rail":
        inc task.railPoweredPlaced
      advanceRailCell(task, view)
    else:
      task.finished = true
      task.message = "Track incomplete. Unable to place the next rail."

  else:
    discard

proc stepLayRails*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  if task.waitingQueryId != 0: return
  defer: task.reclaimPartial(view)
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = &"Laid {task.railPlaced} rails before hitting the time limit."
    return

  case task.railPhase
  of rlCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of rlWalkChest:
    if task.withdrawQueue.len == 0:
      task.railPhase = if task.craftQueue.len > 0: rlFindTable else: rlWalkCell
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.railPhase = rlWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of rlWithdraw:
    if task.withdrawQueue.len == 0:
      task.railPhase = if task.craftQueue.len > 0: rlFindTable else: rlWalkCell
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": min(64, w.count)}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rlFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 36))

  of rlWalkTable:
    if task.tablePos.isNone:
      task.railPhase = rlFindTable
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.railPhase = rlCraft
    elif task.nav.failed:
      # #262: one unreachable table is not fatal; try the next candidate before giving up.
      if task.candidateIdx + 1 < task.candidates.len:
        inc task.candidateIdx
        let nt = task.candidates[task.candidateIdx]
        task.tablePos = some(nt)
        task.nav = initNav(nt.x.float64 + 0.5, nt.y.float64, nt.z.float64 + 0.5, 3.0)
      else:
        task.finished = true
        task.ok = false
        task.message = "Couldn't reach crafting table to craft rails."

  of rlCraft:
    if task.craftQueue.len == 0:
      if view.countCarried("rail") <= 0 and view.countCarried("powered_rail") <= 0:
        task.finished = true
        task.ok = false
        task.message = "Couldn't craft any rails from available materials."
        return
      let c = task.railCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.railPhase = rlWalkCell
      return
    let step = task.craftQueue[0]
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of rlWalkCell:
    if task.railIdx >= task.railCells.len:
      advanceRailCell(task, view)
      return
    let c = task.railCells[task.railIdx]
    let d = dist2(view.x, view.z, c.x.float64 + 0.5, c.z.float64 + 0.5)
    if d <= 3.2 or stepNav(view, task.nav, input, outQuery):
      task.railPhase = rlInspectCol
      task.status = &"laying minecart rails ({task.railPlaced}/{task.railCells.len})"
    elif task.nav.failed:
      task.finished = true
      task.message = "Track incomplete. Cannot reach the next cell."

  of rlRemoveCorner: task.aimAtCorner(view, input, outQuery)
  of rlVerifyCorner: outQuery = some(task.inspectTarget())
  of rlInspectCol:
    let c = task.railCells[task.railIdx]
    let box = &"{c.x - 1},{c.y - 4},{c.z - 1},{c.x + 1},{c.y + 3},{c.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of rlPlaceBase:
    let c = task.railCells[task.railIdx]
    let by = task.railSurfaceY - 1
    let sup = view.findRailSupportBlock()
    if sup == "":
      task.finished = true
      task.message = "Track incomplete. Missing support."
      return
    aimAt(view, c.x.float64 + 0.5, by.float64 + 0.5, c.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": c.x, "y": by, "z": c.z, "item": sup}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rlClearSnow:
    task.railPhase = rlPlaceRail

  of rlPlaceRail:
    let c = task.railCells[task.railIdx]
    let ry = task.railSurfaceY
    aimAt(view, c.x.float64 + 0.5, ry.float64 + 0.1, c.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": c.x, "y": ry, "z": c.z, "item": task.targetItem}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rlPlacePower:
    if task.railPowerPos.isNone:
      task.finished = true
      task.message = "Track incomplete. Missing torch position."
      return
    let pp = task.railPowerPos.get()
    aimAt(view, pp.x.float64 + 0.5, pp.y.float64 + 0.4, pp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": pp.x, "y": pp.y, "z": pp.z, "item": "redstone_torch"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
