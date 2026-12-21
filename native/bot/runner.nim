## Unified per-tick task runner and action dispatcher.
## Invoked identically by Server Companions, Remote Bots, Autopilot, and Lua bot.* calls.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[blueprints, boating, build_checks, builder, cavity_light, combat, crafting, creative, death_recovery, enchanting, endgame, exact_mine, farm_terrace, farming, fishing, forestry, job_store, livestock, mining, nav, nether, party, placement, roads, safety, slab_join, sleep, smelting, trading, types, underground_escape, upkeep]

export types, blueprints, job_store, startCollectFurnace, startEnchanting, startFarming,
  startMiningResource, startBuildNear, startRemodelBuilding, startDemolish, startVisitNether, startLivestockCare,
  startBuildRoad, startVillageRoad, startTidyBase, startBuildFarm, startBaseUpkeep, startTrading,
  startFishing, startSailBoat, startCombat, startDeathRecovery, startSalvageDrops, startSleep, startNetherScout,
  startBarterPiglins, startHuntMobs, startOpenEndPortal, startUpgradeNetherite, startParty,
  startExtinguish, startLightBase, startEscapePit, startUndergroundEscape, startPlaceSign, startLayRails, startDwarvenHall,
  triangulateRays

proc clearTask*(task: var BotTask) =
  ## Reset the actor's active task to idle.
  task = BotTask(kind: tkNone, status: "idle")

proc startGoto*(task: var BotTask, view: ActorView, x, y, z: float64, radius = 1.5, recipient = "") =
  ## Walk to a world coordinate within radius (pass y <= -900 for overland surface XZ hikes).
  let dist = dist2(view.x, view.z, x, z)
  let budget = max(1200'i64, int64(dist * 18.0))
  task = BotTask(
    kind: tkGoto,
    status: &"walking to {x.int}, {y.int}, {z.int}",
    startedTick: view.tick,
    deadlineTick: view.tick + budget,
    nav: initNav(x, y, z, radius),
    goalX: x, goalY: y, goalZ: z, goalRadius: radius,
    replyRecipient: recipient
  )

proc startFollow*(task: var BotTask, view: ActorView, playerName: string, recipient = "") =
  ## Continuously follow the named player until stopped.
  task = BotTask(
    kind: tkFollow,
    status: &"following {playerName}",
    startedTick: view.tick,
    deadlineTick: int64.high,
    targetPlayer: playerName,
    replyRecipient: recipient
  )

proc startMineBlock*(task: var BotTask, view: ActorView, pos: BlockPos, recipient = "") =
  ## Walk to and break a specific block.
  task = BotTask(
    kind: tkMine,
    status: &"mining block at {pos.x}, {pos.y}, {pos.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 600,
    targetPos: pos,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 3.2),
    replyRecipient: recipient
  )

proc startPlaceBlock*(task: var BotTask, view: ActorView, pos: BlockPos, item: string, recipient = "") =
  ## Walk near and place a carried block at pos.
  task = BotTask(
    kind: tkPlace,
    status: &"placing {item} at {pos.x}, {pos.y}, {pos.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 400,
    targetPos: pos,
    targetItem: item,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 3.2),
    replyRecipient: recipient
  )

proc startUseHeld*(task: var BotTask, view: ActorView, pos: BlockPos, item: string, recipient = "") =
  ## Walk within reach, aim at a target block, and trigger Survival.useHeld (or vanilla right-click for flint_and_steel).
  task = BotTask(
    kind: tkUseHeld,
    status: &"using {item} at {pos.x}, {pos.y}, {pos.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 600,
    targetPos: pos,
    targetItem: item,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 3.2),
    replyRecipient: recipient
  )

proc startLightPortal*(task: var BotTask, view: ActorView, pos: BlockPos = (0, -999, 0), recipient = "") =
  ## Locate the nearest obsidian Nether portal frame (or use explicit coordinates) and ignite it with flint_and_steel.
  task = BotTask(
    kind: tkUseHeld,
    status: "finding the Nether portal to light",
    startedTick: view.tick,
    deadlineTick: view.tick + 800,
    targetPos: pos,
    targetItem: "flint_and_steel",
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 0.8),
    replyRecipient: recipient
  )

proc startDropItem*(task: var BotTask, view: ActorView, item: string, count = 64, recipient = "") =
  ## Toss carried junk items away cleanly to free inventory space.
  task = BotTask(
    kind: tkDropItem,
    status: &"dropping {count} {item}",
    startedTick: view.tick,
    deadlineTick: view.tick + 120,
    targetItem: item,
    targetCount: clamp(count, 1, 64),
    replyRecipient: recipient
  )

proc startEatFood*(task: var BotTask, view: ActorView, prefer = "", recipient = "") =
  ## Eat the best carried safe food item (or optional preferred item such as golden_apple).
  task = BotTask(
    kind: tkEatFood,
    status: if prefer != "": &"eating {prefer}" else: "eating carried food",
    startedTick: view.tick,
    deadlineTick: view.tick + 120,
    eatPrefer: prefer.strip().toLowerAscii(),
    replyRecipient: recipient
  )

proc startCraft*(task: var BotTask, view: ActorView, item: string, count = 1,
    deliverPlayer = "", recipient = "") =
  ## Craft an item (pulling missing ingredients from ordinary chests and delivering if requested).
  startCrafting(task, view, item, count, deliverPlayer, recipient)

proc startSmelt*(task: var BotTask, view: ActorView, item: string, count = 8, recipient = "") =
  ## Smelt an item in a nearby furnace (harvesting trees automatically for charcoal if needed).
  startSmelting(task, view, item, count, recipient)

proc startChestTransfer*(task: var BotTask, view: ActorView, pos: BlockPos,
    item: string, count: int, deposit: bool, recipient = "") =
  ## Walk to an ordinary chest and deposit or withdraw items.
  var clean = item.strip().toLowerAscii()
  clean.removePrefix("minecraft:")
  let verb = if deposit: "depositing" else: "withdrawing"
  task = BotTask(
    kind: tkChestTransfer,
    status: &"{verb} {count} {clean}",
    startedTick: view.tick,
    deadlineTick: view.tick + 600,
    targetPos: pos,
    targetItem: clean,
    targetCount: clamp(count, 1, 64),
    transferDeposit: deposit,
    nav: initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 2.0),
    replyRecipient: recipient
  )

proc startCrouch*(task: var BotTask, view: ActorView, ticks = 100, recipient = "") =
  ## Actually hold sneak/crouch in-game for `ticks` ticks (0 stands up immediately) (#62).
  if ticks <= 0:
    task = BotTask(
      kind: tkNone,
      status: "idle",
      startedTick: view.tick,
      finished: true,
      ok: true,
      message: "Stood up.",
      replyRecipient: recipient
    )
    return
  let dur = clamp(ticks, 20, 600)
  task = BotTask(
    kind: tkCrouch,
    status: "crouching",
    startedTick: view.tick,
    deadlineTick: view.tick + dur.int64,
    replyRecipient: recipient
  )

proc startHarvest*(task: var BotTask, view: ActorView, count = 8, species = "", chestHint = "", recipient = "") =
  ## Start the survival tree-harvesting skill.
  startForestry(task, view, count, species, chestHint, recipient)

proc startBuilding*(task: var BotTask, view: ActorView, kind: string,
    x = none(int), y = none(int), z = none(int), recipient = "",
    custom = none(Blueprint), anchorPlayer = "") =
  ## Start the survival blueprint builder skill.
  startBuild(task, view, kind, x, y, z, recipient, custom, anchorPlayer)

proc handleTaskReply*(task: var BotTask, view: ActorView, queryId: int, reply: string) =
  ## Deliver a host query answer to the active Nim task.
  if task.waitingQueryId != queryId: return
  let kind = task.waitingQueryKind
  task.waitingQueryId = 0
  task.waitingQueryKind = ""
  if kind in ["navClose", "navRead", "navGateScan"]:
    task.nav.acceptDoorReply(kind, reply)
    return

  case task.kind
  of tkNone, tkCrouch: discard
  of tkGoto, tkFollow, tkMine:
    if kind == "path": applyPathReply(task.nav, reply, view.tick)
    elif kind == "region" and task.kind == tkGoto: task.acceptAscent(reply)
    elif task.kind == tkMine and kind == "inspect": task.acceptTarget(reply, view)
  of tkPlace:
    if task.joinSlab and kind == "inspect":
      task.acceptSlab(view, reply)
    elif kind == "path":
      applyPathReply(task.nav, reply, view.tick)
    elif kind == "interact":
      let ok = (try: parseJson(reply){"ok"}.getBool() except CatchableError: false)
      task.finished = true
      task.ok = ok
      task.message = if ok: &"Placed {task.targetItem} at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z}."
        else: &"Could not place {task.targetItem} at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z}."
  of tkUseHeld:
    if kind == "path":
      applyPathReply(task.nav, reply, view.tick)
    elif kind == "findBlocks":
      # Locate the lowest obsidian block of the nearest Nether portal frame and pick a standing pad beside it.
      var pts: seq[BlockPos]
      try:
        let doc = parseJson(reply)
        if doc{"rows"} != nil and doc["rows"].kind == JArray:
          for b in doc["rows"]:
            pts.add (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
      except CatchableError:
        discard
      if pts.len == 0:
        task.finished = true
        task.ok = false
        task.message = "I don't see a Nether portal nearby."
        return
      var best = pts[0]
      var bestScore = best.y.float64 * 100.0 + dist2(view.x, view.z, best.x.float64 + 0.5, best.z.float64 + 0.5)
      for p in pts:
        # Prefer the bottom bar of a portal (an obsidian block with another obsidian directly beside it at the same Y, and air above).
        var hasAboveObs = false
        var sameYNeighbors = 0
        for q in pts:
          if q.x == p.x and q.z == p.z and q.y == p.y + 1:
            hasAboveObs = true
          if q.y == p.y and abs(q.x - p.x) + abs(q.z - p.z) == 1:
            inc sameYNeighbors
        let penalty = (if hasAboveObs: 500.0 else: 0.0) + (if sameYNeighbors == 0: 200.0 else: 0.0)
        let sc = p.y.float64 * 100.0 + penalty + dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
        if sc < bestScore:
          bestScore = sc
          best = p
      # Detect portal orientation so we stand on the open face at Y = best.y (eyes above top face!).
      var eastWest = false
      for q in pts:
        if q.y == best.y and q.z == best.z and q.x != best.x:
          eastWest = true
          break
      let sx = if eastWest: best.x.float64 + 0.5
        elif view.x < best.x.float64 + 0.5: best.x.float64 - 0.5
        else: best.x.float64 + 1.5
      let sz = if not eastWest: best.z.float64 + 0.5
        elif view.z < best.z.float64 + 0.5: best.z.float64 - 0.5
        else: best.z.float64 + 1.5
      task.targetPos = best
      task.nav = initNav(sx, best.y.float64, sz, 0.8)
      task.status = &"lighting the Nether portal at {best.x}, {best.y}, {best.z}"
    elif kind == "useHeld":
      let doc = (try: parseJson(reply) except CatchableError: newJObject())
      let ok = doc{"ok"}.getBool()
      let res = doc{"result"}.getStr()
      let err = doc{"error"}.getStr()
      task.finished = true
      task.ok = ok
      task.message = if ok: &"Used {task.targetItem} at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z} ({res})."
        else: &"Could not use {task.targetItem}: {err}."
  of tkDropItem:
    if kind == "interact":
      task.finished = true
      task.ok = true
      task.message = ""
  of tkChestTransfer:
    if kind == "path":
      applyPathReply(task.nav, reply, view.tick)
    elif kind == "interact":
      let doc = (try: parseJson(reply) except CatchableError: newJObject())
      let moved = doc{"moved"}.getInt(0)
      task.finished = true
      task.ok = doc{"ok"}.getBool() and moved > 0
      let pastVerb = if task.transferDeposit: "Deposited" else: "Withdrew"
      task.message = if task.ok:
        &"{pastVerb} {moved} {task.targetItem}."
      else:
        doc{"error"}.getStr("could not transfer items")
  of tkCraft:
    handleCraftReply(task, view, kind, reply)
  of tkSmelt:
    if task.subHarvest:
      handleForestryReply(task, view, kind, reply)
      if task.finished and task.treeSteps == 0:
        task.finished = false
        task.subHarvest = false
        task.logsGained = max(1, task.logsGained)
        task.smeltPhase = smCheckChests
    else:
      handleSmeltReply(task, view, kind, reply)
  of tkCollectFurnace:
    handleSmeltReply(task, view, kind, reply)
  of tkMineResource:
    handleMineReply(task, view, kind, reply)
  of tkTendCrops:
    handleFarmReply(task, view, kind, reply)
  of tkEnchantGear:
    handleEnchantReply(task, view, kind, reply)
  of tkHarvestTrees:
    handleForestryReply(task, view, kind, reply)
  of tkBuild:
    if task.subHarvest:
      handleForestryReply(task, view, kind, reply)
      if task.finished and task.treeSteps == 0:
        # Sub-harvest completed or found no trees; avoid infinite bsGatherWood loop on failure.
        let subOk = task.ok and (task.logsGained > 0 or view.countCarried("*_log") > task.startLogs)
        task.finished = false
        task.subHarvest = false
        if subOk:
          task.buildPhase = bsCheckChests
        elif task.withdrawQueue.len > 0:
          let nextW = task.withdrawQueue[0]
          task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
          task.buildPhase = bsWalkChest
        elif task.craftQueue.len > 0:
          task.buildPhase = bsCraftMissing
        else:
          task.buildPhase = bsSurveySite
    else:
      handleBuildReply(task, view, kind, reply)
  of tkDemolish:
    handleDemolishReply(task, view, kind, reply)
  of tkVisitNether:
    handleNetherReply(task, view, kind, reply)
  of tkTendLivestock:
    handleLivestockReply(task, view, kind, reply)
  of tkBuildRoad:
    handleRoadReply(task, view, kind, reply)
  of tkBaseUpkeep:
    handleUpkeepReply(task, view, kind, reply)
  of tkTradeVillager:
    handleTradeReply(task, view, kind, reply)
  of tkFishing:
    handleFishReply(task, view, kind, reply)
  of tkSailBoat:
    handleBoatReply(task, view, kind, reply)
  of tkCombat:
    handleCombatReply(task, view, kind, reply)
  of tkDeathRecovery:
    handleDeathReply(task, view, kind, reply)
  of tkSleep:
    handleSleepReply(task, view, kind, reply)
  of tkNetherScout:
    handleNetherScoutReply(task, view, kind, reply)
  of tkBarterPiglins:
    handleBarterPiglinsReply(task, view, kind, reply)
  of tkHuntMobs:
    handleHuntMobsReply(task, view, kind, reply)
  of tkEndPortal:
    handleOpenEndPortalReply(task, view, kind, reply)
  of tkEatFood:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    task.finished = true
    if doc{"ok"}.getBool():
      if doc{"eaten"}.getBool():
        let it = doc{"item"}.getStr("food")
        let fd = doc{"food"}.getInt(20)
        task.ok = true
        task.message = &"Ate {it} (hunger now {fd}/20)."
      else:
        task.ok = true
        task.message = "Already full—no need to eat right now."
    else:
      task.ok = false
      task.message = "Couldn't eat: " & doc{"error"}.getStr("no safe food in inventory")
  of tkTidyBase:
    handleRoadReply(task, view, kind, reply)
  of tkUpgradeNetherite:
    handleUpgradeNetheriteReply(task, view, kind, reply)
  of tkParty:
    handlePartyReply(task, view, kind, reply)
  of tkExtinguish:
    handleExtinguishReply(task, view, kind, reply)
  of tkLightBase:
    handleLightBaseReply(task, view, kind, reply)
  of tkEscapePit:
    discard
  of tkUndergroundEscape:
    if kind == "path": applyPathReply(task.nav, reply, view.tick)
    else: handleUndergroundEscapeReply(task, view, kind, reply)
  of tkPlaceSign:
    handlePlaceSignReply(task, view, kind, reply)
  of tkLayRails:
    handleLayRailsReply(task, view, kind, reply)
  of tkDwarvenHall:
    handleDwarvenHallReply(task, view, kind, reply)
  of tkSalvageDrops:
    handleSalvageReply(task, view, kind, reply)

proc stepTask*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step the active Nim task by one game tick.
  if task.kind == tkNone or task.finished:
    view.idleSurvival(input)
    return

  if task.waitingQueryKind in ["navClose", "navRead", "navGateScan"]:
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = false
      task.message = "Timed out verifying door closure."
    return
  case task.kind
  of tkNone: discard

  of tkGoto:
    if task.buildingKind == "ascent": task.stepAscent(view, input, outQuery)
    else: task.stepGoto(view, input, outQuery)

  of tkFollow:
    var target: Option[PlayerInfo]
    for p in view.players:
      if p.name.cmpIgnoreCase(task.targetPlayer) == 0:
        target = some(p)
        break
    if target.isNone:
      task.status = &"waiting for {task.targetPlayer}"
      return
    let p = target.get()
    if dist2(view.x, view.z, p.x, p.z) > 2.8:
      task.nav.targetX = p.x
      task.nav.targetY = p.y
      task.nav.targetZ = p.z
      task.nav.radius = 2.4
      discard stepNav(view, task.nav, input, outQuery)
    else:
      aimAt(view, p.x, p.y + EyeHeight, p.z, input)

  of tkMine:
    if task.waitingQueryId != 0: return
    if task.mineCollecting:
      task.collectTarget(view, input, outQuery)
      return
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = false
      task.message = "Timed out mining block."
      return
    if view.headInWater:
      input.jump = true
    let p = task.targetPos
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d > 4.2:
      if stepNav(view, task.nav, input, outQuery):
        if task.nav.radius > 0.9:
          task.nav.radius = max(0.8, task.nav.radius - 0.6)
        else:
          task.finished = true
          task.ok = false
          task.message = "Could not get close enough to mine that block."
      elif task.nav.failed:
        task.finished = true
        task.ok = false
        task.message = "Could not reach that block."
      return
    if task.targetItem.len == 0:
      outQuery = some(task.inspectTarget())
      return
    let lookName = if view.hasLook: view.lookBlock else: task.targetItem
    let isCobweb = lookName == "cobweb"
    let softBlock = lookName in ["dirt", "grass_block", "gravel", "sand", "red_sand", "clay", "snow_block", "snow"]
    let woodBlock = lookName in ["ladder", "chest", "trapped_chest", "barrel", "crafting_table", "bookshelf"] or
      (lookName.endsWith("_trapdoor") and lookName != "iron_trapdoor") or
      (lookName.endsWith("_door") and lookName != "iron_door") or
      lookName.endsWith("_fence") or lookName.endsWith("_fence_gate") or
      lookName.endsWith("_planks") or lookName.endsWith("_log") or lookName.endsWith("_wood") or lookName.endsWith("_sign")
    var toolSlot = -1
    if isCobweb:
      toolSlot = view.findBestSword()
    elif softBlock:
      toolSlot = view.findBestShovel()
    elif woodBlock:
      toolSlot = view.findBestAxe()
    if toolSlot < 0:
      toolSlot = view.findBestPickaxe()
    if toolSlot >= 0 and toolSlot < 9 and view.selectedSlot != toolSlot:
      input.selectSlot = toolSlot.int8
    elif toolSlot >= 9:
      input.swapFrom = toolSlot.int8
      input.swapTo = 0
    task.alignTarget(view, input, outQuery)

  of tkPlace:
    task.stepPlacement(view,input,outQuery)

  of tkUseHeld:
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = false
      task.message = &"Timed out using {task.targetItem}."
      return
    if task.waitingQueryId != 0: return
    if view.headInWater:
      input.jump = true
    if task.targetPos.y <= -900:
      outQuery = some(BotQueryReq(kind: "findBlocks", payload: "obsidian", radius: 32))
      return
    let p = task.targetPos
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    let isPortalIgnite = task.targetItem == "flint_and_steel"
    let offStand = isPortalIgnite and (dist2(view.x, view.z, task.nav.targetX, task.nav.targetZ) > 0.65 or
      view.y + EyeHeight < p.y.float64 + 1.33)
    if d > 4.1 or offStand:
      discard stepNav(view, task.nav, input, outQuery)
      if task.nav.failed:
        task.finished = true
        task.ok = false
        task.message = &"Could not walk within reach of {p.x}, {p.y}, {p.z}."
      return
    if task.targetItem == "bone_meal" and task.targetCount > 0:
      task.finished = true
      task.ok = view.countCarried("bone_meal") == task.targetCount-1
      task.message = if task.ok: "Used one bone meal on the wheat." else: "The wheat did not take the bone meal."
      return
    let slot = view.findSlot(task.targetItem)
    if slot < 0:
      task.finished = true
      task.ok = false
      task.message = &"I'm not carrying {task.targetItem} right now."
      return
    if slot >= 9:
      input.swapFrom = slot.int8
      input.swapTo = 0
      return
    if view.selectedSlot != slot:
      input.selectSlot = slot.int8
    if isPortalIgnite:
      aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.98, p.z.float64 + 0.5, input)
      inc task.chopTicks
      if view.hasLook and view.lookBlock == "nether_portal":
        task.finished = true
        task.ok = true
        task.message = "Lit the Nether portal!"
        return
      if view.hasLook and view.look == p and view.lookFace == 1 and task.chopTicks in [4, 10, 16]:
        input.use = true
      elif task.chopTicks >= 24:
        task.finished = true
        task.ok = false
        task.message = "I aimed at the portal frame, but it didn't ignite."
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    inc task.chopTicks
    if task.chopTicks < 4:
      return
    if task.targetItem == "bone_meal":
      if view.selectedSlot == slot and view.aligned(input,p) and
          view.lookBlock == "wheat" and not view.occupiedCrop(p):
        task.targetCount = view.countCarried("bone_meal")
        input.use = true
      elif task.chopTicks >= 10:
        task.finished = true
        task.message = "No clear view of the wheat."
      return
    let req = %*{"slot": slot, "item": task.targetItem}
    outQuery = some(BotQueryReq(kind: "useHeld", payload: $req, radius: 0))

  of tkDropItem:
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = false
      task.message = ""
      return
    if task.waitingQueryId != 0: return
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    let req = %*{"action": "dropItem", "x": bx, "y": by, "z": bz, "item": task.targetItem, "count": task.targetCount}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of tkCraft:
    stepCrafting(task, view, input, outQuery, itemIds)

  of tkSmelt:
    if task.subHarvest:
      # Reaching the fuel count mid-climb must not skip descent or replanting.
      stepForestry(task, view, input, outQuery)
      if task.finished and task.treeSteps == 0:
        task.finished = false
        task.subHarvest = false
        task.logsGained = max(1, task.logsGained)
        task.smeltPhase = smCheckChests
    else:
      stepSmelting(task, view, input, outQuery)

  of tkCollectFurnace:
    stepSmelting(task, view, input, outQuery)

  of tkMineResource:
    stepMiningResource(task, view, input, outQuery, itemIds)

  of tkTendCrops:
    stepFarming(task, view, input, outQuery)

  of tkEnchantGear:
    stepEnchanting(task, view, input, outQuery, itemIds)

  of tkChestTransfer:
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = false
      task.message = "Couldn't reach the chest in time."
      return
    if task.waitingQueryId != 0: return
    if view.headInWater:
      input.jump = true
    let p = task.targetPos
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d > 4.2:
      if stepNav(view, task.nav, input, outQuery):
        # Arrived within horizontal nav radius while still vertically out of 3D interact reach —
        # tighten nav radius so we walk/step closer instead of deadlocking forever.
        if task.nav.radius > 0.9:
          task.nav.radius = max(0.8, task.nav.radius - 0.6)
        else:
          task.finished = true
          task.ok = false
          task.message = "Couldn't get close enough to the chest."
      elif task.nav.failed:
        task.finished = true
        task.ok = false
        task.message = "Couldn't reach the chest."
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer",
      "direction": if task.transferDeposit: "deposit" else: "withdraw",
      "x": p.x, "y": p.y, "z": p.z,
      "item": "minecraft:" & task.targetItem,
      "count": task.targetCount
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of tkHarvestTrees:
    stepForestry(task, view, input, outQuery)

  of tkBuild:
    if task.subHarvest:
      stepForestry(task, view, input, outQuery)
      if task.finished and task.treeSteps == 0:
        let subOk = task.ok and (task.logsGained > 0 or view.countCarried("*_log") > task.startLogs)
        task.finished = false
        task.subHarvest = false
        if subOk:
          task.buildPhase = bsCheckChests
        elif task.withdrawQueue.len > 0:
          let nextW = task.withdrawQueue[0]
          task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
          task.buildPhase = bsWalkChest
        elif task.craftQueue.len > 0:
          task.buildPhase = bsCraftMissing
        else:
          task.buildPhase = bsSurveySite
    else:
      stepBuild(task, view, input, outQuery, itemIds)

  of tkDemolish:
    stepDemolish(task, view, input, outQuery)
  of tkVisitNether:
    stepNether(task, view, input, outQuery)
  of tkTendLivestock:
    stepLivestock(task, view, input, outQuery)
  of tkBuildRoad:
    stepRoadOrFarm(task, view, input, outQuery)
  of tkBaseUpkeep:
    stepUpkeep(task, view, input, outQuery, itemIds)
  of tkTradeVillager:
    stepTrading(task, view, input, outQuery)
  of tkFishing:
    stepFishing(task, view, input, outQuery, itemIds)
  of tkSailBoat:
    stepBoat(task, view, input, outQuery)
  of tkCombat:
    stepCombat(task, view, input, outQuery)
  of tkDeathRecovery:
    stepDeathRecovery(task, view, input, outQuery)
  of tkSleep:
    stepSleep(task, view, input, outQuery)
  of tkNetherScout:
    stepNetherScout(task, view, input, outQuery)
  of tkBarterPiglins:
    stepBarterPiglins(task, view, input, outQuery)
  of tkHuntMobs:
    stepHuntMobs(task, view, input, outQuery)
  of tkEndPortal:
    stepOpenEndPortal(task, view, input, outQuery)
  of tkEatFood:
    if task.waitingQueryId != 0: return
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = false
      task.message = "Timed out trying to eat."
      return
    let req = if task.eatPrefer != "": %*{"prefer": task.eatPrefer} else: %*{}
    outQuery = some(BotQueryReq(kind: "eatFood", payload: $req, radius: 0))
  of tkTidyBase:
    stepRoadOrFarm(task, view, input, outQuery)
  of tkUpgradeNetherite:
    stepUpgradeNetherite(task, view, input, outQuery)
  of tkParty:
    stepParty(task, view, input, outQuery)
  of tkExtinguish:
    stepExtinguish(task, view, input, outQuery)
  of tkLightBase:
    stepLightBase(task, view, input, outQuery)
  of tkEscapePit:
    stepEscapePit(task, view, input)
  of tkUndergroundEscape:
    stepUndergroundEscape(task, view, input, outQuery)
  of tkPlaceSign:
    stepPlaceSign(task, view, input, outQuery, itemIds)
  of tkLayRails:
    stepLayRails(task, view, input, outQuery, itemIds)
  of tkDwarvenHall:
    stepDwarvenHall(task, view, input, outQuery)
  of tkSalvageDrops:
    stepSalvageDrops(task, view, input, outQuery, itemIds)
  of tkCrouch:
    input.sneak = true
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = true
      task.message = "Finished crouching."

proc dispatchActionJson*(task: var BotTask, view: ActorView, rawJson: string, recipient = ""): tuple[ok: bool, message: string] =
  ## Start any unified Nim bot action from a JSON command (shared by Remote HTTP, LLM tools, and Lua).
  try:
    let doc = parseJson(rawJson)
    let action = doc{"action"}.getStr().strip().toLowerAscii()
    case action
    of "stop", "stay", "cancel":
      clearTask(task)
      return (true, "Stopped.")
    of "goto", "goto_pos", "walk":
      let x = doc{"x"}.getFloat(view.x)
      let y = doc{"y"}.getFloat(view.y)
      let z = doc{"z"}.getFloat(view.z)
      let r = doc{"radius"}.getFloat(1.5)
      startGoto(task, view, x, y, z, r, recipient)
      return (true, task.status)
    of "come":
      let who = doc{"player"}.getStr(doc{"name"}.getStr())
      for p in view.players:
        if who == "" or p.name.cmpIgnoreCase(who) == 0:
          startGoto(task, view, p.x, p.y, p.z, 2.0, recipient)
          return (true, &"Heading over to {p.name}.")
      return (false, "I can't see you nearby.")
    of "follow":
      let who = doc{"player"}.getStr(doc{"name"}.getStr())
      if who == "": return (false, "Specify which player to follow.")
      startFollow(task, view, who, recipient)
      return (true, &"Following {who}.")
    of "harvest_trees", "gather_wood", "chop_trees":
      let count = doc{"count"}.getInt(8)
      let species = doc{"species"}.getStr()
      let chest = doc{"chest"}.getStr(doc{"destination"}.getStr())
      startHarvest(task, view, count, species, chest, recipient)
      return (true, &"On it — harvesting {task.logsWanted} logs.")
    of "build", "build_building", "build_house", "build_crafting", "build_storage":
      var kind = doc{"building"}.getStr(doc{"kind"}.getStr(action))
      if action == "build_house": kind = "house"
      elif action == "build_crafting": kind = "crafting_building"
      elif action == "build_storage": kind = "storage_building"
      let ox = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let oy = if doc.hasKey("y"): some(doc["y"].getInt()) else: none(int)
      let oz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      let anchor = doc{"anchor_player"}.getStr(doc{"player"}.getStr())
      startBuilding(task, view, kind, ox, oy, oz, recipient, anchorPlayer = anchor)
      return (true, &"Starting a {task.buildingKind}.")
    of "build_near":
      let kind = doc{"building"}.getStr(doc{"kind"}.getStr("house"))
      startBuildNear(task, view, kind, doc{"x"}.getInt(floor(view.x).int),
        doc{"y"}.getInt(floor(view.y).int), doc{"z"}.getInt(floor(view.z).int), recipient)
      return (true, &"Heading to build {task.buildingKind}.")
    of "build_ascii":
      let name = doc{"name"}.getStr("custom_ascii")
      var palette = initTable[char, string]()
      if doc{"palette"} != nil and doc["palette"].kind == JObject:
        for k, v in doc["palette"].pairs:
          if k.len == 1 and v.kind == JString:
            palette[k[0]] = v.getStr()
      var layers: seq[string]
      if doc{"layers"} != nil and doc["layers"].kind == JArray:
        for layer in doc["layers"]:
          if layer.kind == JString: layers.add layer.getStr()
      let parsed = parseAsciiBlueprint(name, palette, layers)
      if not parsed.ok:
        return (false, "Invalid ASCII blueprint: " & parsed.err)
      let ox = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let oy = if doc.hasKey("y"): some(doc["y"].getInt()) else: none(int)
      let oz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      let anchor = doc{"anchor_player"}.getStr(doc{"player"}.getStr())
      startBuilding(task, view, parsed.bp.name, ox, oy, oz, recipient, some(parsed.bp), anchor)
      return (true, &"Starting custom build {parsed.bp.name} ({parsed.bp.cells.len} blocks).")
    of "place_sign", "place_plaque":
      let pos: BlockPos = (doc{"x"}.getInt(floor(view.x).int),
        doc{"y"}.getInt(floor(view.y).int), doc{"z"}.getInt(floor(view.z).int))
      var lines: array[4, string]
      if doc{"lines"} != nil and doc["lines"].kind == JArray:
        for i in 0 ..< min(4, doc["lines"].len):
          lines[i] = doc["lines"][i].getStr()
      else:
        lines[0] = doc{"line1"}.getStr(doc{"text"}.getStr())
        lines[1] = doc{"line2"}.getStr()
        lines[2] = doc{"line3"}.getStr()
        lines[3] = doc{"line4"}.getStr()
      startPlaceSign(task, view, pos, lines, recipient)
      return (true, task.status)
    of "lay_rails", "build_rails", "minecart_track":
      let x1 = doc{"x1"}.getInt(floor(view.x).int)
      let y1 = doc{"y1"}.getInt(floor(view.y).int)
      let z1 = doc{"z1"}.getInt(floor(view.z).int)
      let x2 = doc{"x2"}.getInt(doc{"x"}.getInt(x1 + 12))
      let y2 = doc{"y2"}.getInt(doc{"y"}.getInt(y1))
      let z2 = doc{"z2"}.getInt(doc{"z"}.getInt(z1))
      startLayRails(task, view, x1, y1, z1, x2, y2, z2, recipient)
      return (true, task.status)
    of "dwarven_hall", "build_dwarven_hall":
      let length = doc{"length"}.getInt(doc{"count"}.getInt(12))
      let dir = doc{"dir"}.getStr(doc{"direction"}.getStr("east"))
      let sp = if doc.hasKey("x") and doc.hasKey("y") and doc.hasKey("z"):
        some((doc["x"].getInt(), doc["y"].getInt(), doc["z"].getInt()))
      else:
        none(BlockPos)
      startDwarvenHall(task, view, length, sp, dir, recipient)
      return (true, task.status)
    of "demolish":
      let lo: BlockPos = (doc{"x1"}.getInt(), doc{"y1"}.getInt(), doc{"z1"}.getInt())
      let hi: BlockPos = (doc{"x2"}.getInt(), doc{"y2"}.getInt(), doc{"z2"}.getInt())
      startDemolish(task, view, lo, hi, recipient)
      return (true, task.status)
    of "craft", "craft_item":
      let item = doc{"item"}.getStr()
      let count = doc{"count"}.getInt(1)
      let deliver = doc{"deliver_to"}.getStr(doc{"player"}.getStr())
      if item == "": return (false, "Specify an item to craft.")
      startCraft(task, view, item, count, deliver, recipient)
      return (true, &"Crafting {count} {item}.")
    of "smelt", "smelt_item":
      let item = doc{"item"}.getStr("charcoal")
      let count = doc{"count"}.getInt(8)
      startSmelt(task, view, item, count, recipient)
      return (true, &"Smelting {count} {item}.")
    of "mine_resource", "gather_stone", "mine_ore":
      let resource = doc{"item"}.getStr(doc{"resource"}.getStr("cobblestone"))
      let count = doc{"count"}.getInt(16)
      startMiningResource(task, view, resource, count, recipient)
      return (true, &"Mining {count} {resource}.")
    of "tend_crops", "farm", "harvest_crops":
      startFarming(task, view, recipient)
      return (true, "Checking nearby crops.")
    of "enchant_gear", "enchant":
      let target = doc{"item"}.getStr(doc{"target"}.getStr("gear"))
      let deliver = doc{"deliver_to"}.getStr(doc{"player"}.getStr())
      startEnchanting(task, view, target, deliver, recipient)
      return (true, &"Preparing enchanted {target}.")
    of "light_portal", "ignite_portal":
      let pos: BlockPos =
        if doc.hasKey("x") and doc.hasKey("y") and doc.hasKey("z"):
          (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
        else:
          (0, -999, 0)
      startLightPortal(task, view, pos, recipient)
      return (true, "Locating the Nether portal frame to ignite it.")
    of "visit_nether", "nether_trip":
      startVisitNether(task, view, recipient)
      return (true, "Heading through the Nether portal and back.")
    of "breed_animals", "tend_livestock", "care_animals":
      startLivestockCare(task, view, doc{"species"}.getStr(doc{"name"}.getStr()), none(BlockPos), recipient)
      return (true, "Checking and caring for nearby livestock.")
    of "herd_animals":
      let target = if doc.hasKey("x") and doc.hasKey("z"):
        some((doc{"x"}.getInt(), doc{"y"}.getInt(floor(view.y).int), doc{"z"}.getInt()))
      else:
        some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
      startLivestockCare(task, view, doc{"species"}.getStr(doc{"name"}.getStr()), target, recipient)
      return (true, "Heading out to guide animals into the pasture.")
    of "build_road", "road":
      let x1 = doc{"x1"}.getInt(floor(view.x).int)
      let z1 = doc{"z1"}.getInt(floor(view.z).int)
      let x2 = doc{"x2"}.getInt(doc{"x"}.getInt(x1 + 10))
      let z2 = doc{"z2"}.getInt(doc{"z"}.getInt(z1))
      startBuildRoad(task, view, x1, z1, x2, z2, recipient)
      return (true, &"Building a connecting road to ({x2}, {z2}).")
    of "build_farm", "farm_plot":
      let cx = doc{"x"}.getInt(floor(view.x).int)
      let cy = doc{"y"}.getInt(floor(view.y).int)
      let cz = doc{"z"}.getInt(floor(view.z).int)
      startBuildFarm(task, view, cx, cy, cz, recipient)
      return (true, &"Building a 5x5 farm plot at ({cx}, {cy}, {cz}).")
    of "base_upkeep", "upkeep":
      startBaseUpkeep(task, view, recipient)
      return (true, "Checking base chests, labels, and tools.")
    of "trade_villager", "trade":
      let item = doc{"item"}.getStr(doc{"name"}.getStr())
      let count = doc{"count"}.getInt(1)
      startTrading(task, view, item, count, recipient)
      return (true, "Heading over to trade with a villager.")
    of "go_fishing", "fish":
      let count = doc{"count"}.getInt(3)
      startFishing(task, view, count, recipient)
      return (true, &"Heading to the water to catch {count} fish.")
    of "sail_boat", "boat":
      let dx = doc{"x"}.getFloat(view.x + 12.0)
      let dz = doc{"z"}.getFloat(view.z)
      startSailBoat(task, view, dx, dz, recipient)
      return (true, &"Taking a boat across the water toward ({dx.int}, {dz.int}).")
    of "defend", "fight_hostiles", "combat":
      startCombat(task, view, recipient)
      return (true, "Handling nearby hostile mobs.")
    of "recover_death", "recover_gear":
      startDeathRecovery(task, view, recipient)
      return (true, "Checking recent death location to recover dropped gear.")
    of "salvage_drops", "pickup_drops", "rescue_loot":
      startSalvageDrops(task, view, recipient)
      return (true, "Sweeping up spilled items before they despawn.")
    of "sleep_bed", "sleep":
      startSleep(task, view, recipient)
      return (true, "Heading to a nearby bed to rest.")
    of "scout_nether", "bridge_nether", "find_fortress":
      let dx = doc{"dx"}.getInt(doc{"x"}.getInt(1))
      let dz = doc{"dz"}.getInt(doc{"z"}.getInt(0))
      let steps = doc{"count"}.getInt(doc{"steps"}.getInt(8))
      startNetherScout(task, view, dx, dz, steps, recipient)
      return (true, "Scouting the Nether for fortress bricks and bridging safely.")
    of "barter_piglins", "barter":
      let count = doc{"count"}.getInt(4)
      startBarterPiglins(task, view, count, recipient)
      return (true, "Equipping gold armor and heading to barter with Piglins.")
    of "hunt_blazes", "farm_blazes":
      let count = doc{"count"}.getInt(6)
      startHuntMobs(task, view, "blaze", count, recipient)
      return (true, &"Preparing to hunt Blazes for {count} blaze rods.")
    of "hunt_endermen", "farm_endermen":
      let count = doc{"count"}.getInt(12)
      startHuntMobs(task, view, "enderman", count, recipient)
      return (true, &"Preparing to hunt Endermen for {count} ender pearls.")
    of "open_end_portal", "find_stronghold", "end_portal":
      startOpenEndPortal(task, view, recipient)
      return (true, "Checking for End Portal frames or triangulating the Stronghold.")
    of "eat_food", "eat":
      let pref = doc{"prefer"}.getStr(doc{"item"}.getStr(doc{"name"}.getStr()))
      startEatFood(task, view, pref, recipient)
      return (true, task.status)
    of "tidy_base", "fill_holes":
      let r = doc{"radius"}.getInt(doc{"count"}.getInt(12))
      startTidyBase(task, view, r, recipient)
      return (true, task.status)
    of "remodel_building", "remodel_house", "mob_proof_house":
      let ox = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let oy = if doc.hasKey("y"): some(doc["y"].getInt()) else: none(int)
      let oz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      let anchor = doc{"anchor_player"}.getStr()
      let feature = doc{"feature"}.getStr(doc{"name"}.getStr())
      startRemodelBuilding(task, view, ox, oy, oz, recipient, anchorPlayer = anchor, feature = feature)
      return (true, task.status)
    of "place_block":
      let px = doc{"x"}.getInt()
      let py = doc{"y"}.getInt()
      let pz = doc{"z"}.getInt()
      let item = doc{"item"}.getStr(doc{"name"}.getStr("cobblestone"))
      startPlaceBlock(task, view, (px, py, pz), item, recipient)
      return (true, task.status)
    of "escape_underground":
      startUndergroundEscape(task, view, recipient)
      return (true, task.status)
    of "village_road", "connect_village":
      let vx = if doc.hasKey("x"): some(doc["x"].getInt()) else: none(int)
      let vz = if doc.hasKey("z"): some(doc["z"].getInt()) else: none(int)
      startVillageRoad(task, view, vx, vz, recipient)
      return (true, task.status)
    of "upgrade_netherite", "smith_netherite":
      let item = doc{"item"}.getStr(doc{"name"}.getStr())
      startUpgradeNetherite(task, view, item, recipient)
      return (true, task.status)
    of "join_party", "party":
      let leader = doc{"leader"}.getStr(doc{"player"}.getStr(doc{"name"}.getStr()))
      let role = doc{"role"}.getStr("buddy")
      let goal = doc{"goal"}.getStr(doc{"destination"}.getStr("escort"))
      let ore = doc{"ore"}.getStr(doc{"item"}.getStr())
      startParty(task, view, leader, role, goal, ore, recipient)
      return (true, task.status)
    of "leave_party", "disband_party":
      clearTask(task)
      return (true, "Left the party.")
    of "extinguish", "put_out_fire":
      startExtinguish(task, view, recipient)
      return (true, task.status)
    of "light_base", "torch_base", "audit_base_lighting":
      let r = doc{"radius"}.getInt(doc{"count"}.getInt(12))
      startLightBase(task, view, r, recipient)
      return (true, task.status)
    of "escape_pit":
      startEscapePit(task, view, recipient)
      return (true, task.status)
    of "crouch", "sneak":
      let secs = doc{"count"}.getInt(5)
      let ticks = if secs <= 0: 0 else: secs * 20
      startCrouch(task, view, ticks, recipient)
      return (true, if task.finished: task.message else: task.status)
    of "party_point":
      let leader = doc{"leader"}.getStr(doc{"player"}.getStr())
      let verb = doc{"verb"}.getStr(doc{"name"}.getStr("dig")).strip().toLowerAscii()
      let item = doc{"item"}.getStr("cobblestone")
      for p in view.players:
        if leader == "" or p.name.cmpIgnoreCase(leader) == 0:
          if not p.hasLook:
            return (false, "I can't see what block you're pointing at.")
          if verb in ["torch", "light"]:
            startPlaceBlock(task, view, (p.look.x, p.look.y + 1, p.look.z), "torch", recipient)
            return (true, task.status)
          elif verb in ["place", "fill", "put"]:
            startPlaceBlock(task, view, (p.look.x, p.look.y + 1, p.look.z), item, recipient)
            return (true, task.status)
          else:
            startMineBlock(task, view, p.look, recipient)
            return (true, task.status)
      return (false, "I can't see you nearby right now.")
    of "mine":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      startMineBlock(task, view, pos, recipient)
      return (true, task.status)
    of "place":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      let item = doc{"item"}.getStr()
      startPlaceBlock(task, view, pos, item, recipient)
      return (true, task.status)
    of "chest_put", "deposit":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      startChestTransfer(task, view, pos, doc{"item"}.getStr(), doc{"count"}.getInt(64), true, recipient)
      return (true, task.status)
    of "chest_take", "withdraw":
      let pos: BlockPos = (doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt())
      startChestTransfer(task, view, pos, doc{"item"}.getStr(), doc{"count"}.getInt(64), false, recipient)
      return (true, task.status)
    else:
      return (false, "unknown action: " & action)
  except CatchableError as e:
    return (false, e.msg)

proc serializeTask*(task: BotTask): JsonNode =
  ## Serialize an active, resumable Nim task into compact JSON for restart persistence.
  if task.kind == tkNone or task.finished:
    return nil
  case task.kind
  of tkHarvestTrees:
    let remaining = max(1, task.logsWanted - task.logsGained)
    %*{"kind": "harvest_trees", "count": remaining, "species": task.species,
       "chestHint": task.chestHint, "recipient": task.replyRecipient}
  of tkBuild:
    task.buildSnapshot()
  of tkCraft:
    %*{"kind": "craft", "item": task.targetItem, "count": task.targetCount,
       "deliverPlayer": task.deliverPlayer, "recipient": task.replyRecipient}
  of tkSmelt:
    let remaining = max(1, task.targetCount - task.smeltCollected)
    %*{"kind": "smelt", "item": task.targetItem, "count": remaining,
       "recipient": task.replyRecipient}
  of tkMineResource:
    let remaining = max(1, task.targetCount - task.mineGained)
    %*{"kind": "mine_resource", "item": task.mineDropItem, "count": remaining,
       "recipient": task.replyRecipient}
  of tkTendCrops:
    %*{"kind": "tend_crops", "recipient": task.replyRecipient}
  of tkEnchantGear:
    %*{"kind": "enchant_gear", "item": task.targetItem, "deliverPlayer": task.deliverPlayer,
       "recipient": task.replyRecipient}
  of tkVisitNether:
    %*{"kind": "visit_nether", "departX": task.netherDepartPos.x, "departY": task.netherDepartPos.y,
       "departZ": task.netherDepartPos.z, "visited": task.netherVisited, "recipient": task.replyRecipient}
  of tkTendLivestock:
    %*{"kind": "tend_livestock", "species": task.livestockSpecies, "herd": task.livestockHerd,
       "x": task.livestockPasturePos.x, "y": task.livestockPasturePos.y, "z": task.livestockPasturePos.z,
       "recipient": task.replyRecipient}
  of tkFollow:
    %*{"kind": "follow", "player": task.targetPlayer, "recipient": task.replyRecipient}
  of tkParty:
    %*{"kind": "party", "leader": task.partyLeader, "role": task.partyRole,
       "goal": task.partyGoal, "ore": task.partyOreTarget, "recipient": task.replyRecipient}
  of tkGoto:
    %*{"kind": "goto", "x": task.nav.targetX, "y": task.nav.targetY, "z": task.nav.targetZ,
       "radius": task.nav.radius, "recipient": task.replyRecipient}
  else:
    nil

proc resumeTask*(task: var BotTask, view: ActorView, saved: JsonNode): bool =
  ## Restart a persisted Nim task cleanly on the first live tick after a server restart.
  if saved == nil or saved.kind != JObject: return false
  let kind = saved{"kind"}.getStr()
  let recip = saved{"recipient"}.getStr()
  case kind
  of "harvest_trees":
    startHarvest(task, view, saved{"count"}.getInt(8), saved{"species"}.getStr(),
      saved{"chestHint"}.getStr(), recip)
    true
  of "build":
    let ox = if saved.hasKey("originX"): some(saved["originX"].getInt()) else: none(int)
    let oy = if saved.hasKey("originY"): some(saved["originY"].getInt()) else: none(int)
    let oz = if saved.hasKey("originZ"): some(saved["originZ"].getInt()) else: none(int)
    let anchor = saved{"anchorPlayer"}.getStr()
    if saved.hasKey("design"):
      if ox.isNone or oy.isNone or oz.isNone: return false
      let name = saved{"building"}.getStr()
      var candidate: BotTask
      if saved{"findSite"}.getBool():
        let design = saved["design"].to(Blueprint)
        if not saved{"additive"}.getBool() or design.name != name or design.cells.len == 0: return false
        startBuilding(task, view, name, recipient = recip, custom = some(design))
        task.buildAdditive = true
        return true
      startBuilding(candidate, view, name, ox, oy, oz, recip, some(Blueprint(name: name)))
      if not candidate.reviewDesign(saved): return false
      task = move(candidate)
      return true
    if saved{"building"}.getStr() == "pier_workshop":
      # A legacy record lacks the repair palette. Never expand it to a new shop.
      return false
    startBuilding(task, view, saved{"building"}.getStr("house"), ox, oy, oz, recip, none(Blueprint), anchor)
    let f = saved{"facing"}.getInt(0)
    if f != 0 and ox.isSome and task.buildPhase != bsVerifyBuild:
      task.buildFacing = f
      task.blueprint = rotateBlueprint(task.blueprint, f)
    true
  of "craft":
    let item = saved{"item"}.getStr()
    if item == "": return false
    startCraft(task, view, item, saved{"count"}.getInt(1), saved{"deliverPlayer"}.getStr(), recip)
    true
  of "smelt":
    let item = saved{"item"}.getStr("charcoal")
    startSmelt(task, view, item, saved{"count"}.getInt(8), recip)
    true
  of "mine_resource":
    startMiningResource(task, view, saved{"item"}.getStr("cobblestone"), saved{"count"}.getInt(16), recip)
    true
  of "tend_crops":
    startFarming(task, view, recip)
    true
  of "enchant_gear":
    startEnchanting(task, view, saved{"item"}.getStr("gear"), saved{"deliverPlayer"}.getStr(), recip)
    true
  of "visit_nether":
    let dep = some((saved{"departX"}.getInt(floor(view.x).int),
      saved{"departY"}.getInt(floor(view.y).int), saved{"departZ"}.getInt(floor(view.z).int)))
    startVisitNether(task, view, recip, dep, saved{"visited"}.getBool())
    true
  of "tend_livestock":
    let herdOpt = if saved{"herd"}.getBool():
      some((saved{"x"}.getInt(floor(view.x).int), saved{"y"}.getInt(floor(view.y).int), saved{"z"}.getInt(floor(view.z).int)))
    else: none(BlockPos)
    startLivestockCare(task, view, saved{"species"}.getStr(), herdOpt, recip)
    true
  of "follow":
    let player = saved{"player"}.getStr()
    if player == "": return false
    startFollow(task, view, player, recip)
    true
  of "party":
    let leader = saved{"leader"}.getStr()
    if leader == "": return false
    startParty(task, view, leader, saved{"role"}.getStr("buddy"),
      saved{"goal"}.getStr("escort"), saved{"ore"}.getStr(), recip)
    true
  of "goto":
    startGoto(task, view, saved{"x"}.getFloat(view.x), saved{"y"}.getFloat(view.y),
      saved{"z"}.getFloat(view.z), saved{"radius"}.getFloat(1.5), recip)
    true
  else:
    false
