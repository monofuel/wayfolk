## Unified per-tick task runner and reply router.
## Invoked identically by Server Companions, Remote Bots, Autopilot, and Lua bot.* calls.
## Splits basic starters into `runner_core` and JSON/persistence dispatch into `runner_dispatch`.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[boating, builder, cavity_light, combat, crafting, creative, death_recovery, enchanting, endgame, exact_mine, farm_terrace, farming, fishing, forestry, livestock, mining, nav, nether, party, placement, roads, runner_core, runner_dispatch, safety, sleep, smelting, trading, underground_escape, upkeep]

export runner_core, runner_dispatch

proc handleTaskReply*(task: var BotTask, view: ActorView, queryId: int, reply: string) =
  ## Deliver a host query answer to the active Nim task.
  if task.waitingQueryId != queryId: return
  let kind = task.waitingQueryKind
  task.waitingQueryId = 0
  task.waitingQueryKind = ""
  if kind in ["navClose", "navRead", "navGateScan"]:
    if task.supplyStash.phase == ssIdle: task.nav.acceptDoorReply(kind, reply)
    else: task.supplyStash.nav.acceptDoorReply(kind, reply)
    return

  case task.kind
  of tkNone, tkCrouch: discard
  of tkGoto, tkFollow, tkMine:
    if kind == "path": applyPathReply(task.nav, reply, view.tick)
    elif kind == "region" and task.kind == tkGoto: task.acceptAscent(reply)
    elif task.kind == tkMine and kind == "inspect": task.acceptTarget(reply, view)
  of tkPlace:
    task.handlePlacementReply(view, kind, reply)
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
      let doc = (try: parseJson(reply) except CatchableError: newJObject())
      let ok = doc{"ok"}.getBool()
      let dropped = doc{"dropped"}.getInt(0)
      if not ok or dropped <= 0:
        task.finished = true
        task.ok = false
        task.message = doc{"error"}.getStr(&"Could not drop {task.targetItem}.")
      else:
        task.placedCount = dropped
        task.placeRetries = 0
        task.status = &"stepping back after dropping {dropped} {task.targetItem}"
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
        let subOk = task.ok and (task.logsGained > 0 or view.countCarried(if task.species == "": "*_log" else: task.species) > task.startLogs)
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
    if not task.stepBlockApproach(view,4.2,input,outQuery): return
    if task.targetItem.len == 0:
      outQuery = some(task.inspectTarget())
      return
    let lookName = if view.hasLook and view.look == p: view.lookBlock else: task.targetItem
    if task.mineProtectedOnly and (isProtectedBreakTarget(task.targetItem) or isProtectedBreakTarget(lookName)):
      let blockedName = if isProtectedBreakTarget(task.targetItem): task.targetItem else: lookName
      task.finished = true
      task.ok = false
      task.message = &"Refused to break protected block {blockedName} at {p.x}, {p.y}, {p.z}."
      return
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
    task.stepPlacement(view, input, outQuery)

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
      task.ok = view.countCarried("bone_meal") == task.targetCount - 1
      let tgt = if task.minePickup.len > 0: task.minePickup else: "wheat"
      task.message = if task.ok: &"Used one bone meal on the {tgt}." else: &"The {tgt} did not take the bone meal."
      return
    let bareHand = task.targetItem in ["", "hand"]
    if bareHand:
      aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
      inc task.chopTicks
      if task.chopTicks == 4:
        if view.hasLook and view.look == p and isSafeInteractBlock(view.lookBlock):
          task.minePickup = view.lookBlock
          input.use = true
        else:
          task.finished = true
          task.ok = false
          let seen = if view.hasLook: view.lookBlock else: "unobserved"
          task.message = &"Block at {p.x}, {p.y}, {p.z} ({seen}) is not a safe interactive block."
      elif task.chopTicks >= 6:
        task.finished = true
        task.ok = true
        task.message = &"Interacted with {task.minePickup} at {p.x}, {p.y}, {p.z}."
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
      let bonemealTarget = view.lookBlock in ["wheat", "carrots", "potatoes", "beetroots",
        "grass_block", "moss_block", "azalea", "flowering_azalea", "sweet_berry_bush"] or
        view.lookBlock.endsWith("_sapling")
      if view.selectedSlot == slot and view.aligned(input, p) and
          bonemealTarget and not view.occupiedCrop(p):
        task.minePickup = view.lookBlock
        task.targetCount = view.countCarried("bone_meal")
        input.use = true
      elif task.chopTicks >= 10:
        task.finished = true
        task.message = "No clear view of the target plant for bone meal."
      return
    let req = %*{"slot": slot, "item": task.targetItem}
    outQuery = some(BotQueryReq(kind: "useHeld", payload: $req, radius: 0))

  of tkDropItem:
    if view.tick >= task.deadlineTick:
      task.finished = true
      task.ok = task.placedCount > 0
      task.message = ""
      return
    if task.waitingQueryId != 0: return
    if task.placedCount == 0:
      if view.tick - task.startedTick < 2:
        input.yaw = view.yaw
        input.pitch = -8.0'f32
        input.forward = 0
        input.strafe = 0
        return
      input.yaw = view.yaw
      input.pitch = -8.0'f32
      let bx = floor(view.x).int
      let by = floor(view.y).int
      let bz = floor(view.z).int
      let req = %*{"action": "dropItem", "x": bx, "y": by, "z": bz, "item": task.targetItem, "count": task.targetCount}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
    else:
      if task.placeRetries >= 14 or view.inWater or view.nearLava or not isBackpedalDirSafe(view, view.yaw):
        task.finished = true
        task.ok = true
        task.message = ""
        return
      inc task.placeRetries
      input.yaw = view.yaw
      input.pitch = 0.0'f32
      input.forward = -0.65'f32
      input.strafe = 0.0'f32
      input.sneak = true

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
        let subOk = task.ok and (task.logsGained > 0 or view.countCarried(if task.species == "": "*_log" else: task.species) > task.startLogs)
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
