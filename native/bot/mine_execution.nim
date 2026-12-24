## Execute the survival mining plan, carry its drops home, and verify delivery.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[mine_cargo, mine_entry, mine_light, mine_routes, nav, storage_sites, types]

proc miningOutput*(task: BotTask, view: ActorView): tuple[item:string,count:int] =
  ## Preserve the kit and pre-existing stock when delivering the requested ore.
  let gained = view.countCarried(task.mineDropItem) - task.mineStartCount
  if gained > 0 and task.mineDropItem != "surface":
    return (task.mineDropItem,min(64,gained))

proc isSoftDigBlock(name: string): bool =
  ## Blocks dug faster with a shovel than a pickaxe.
  name in ["dirt", "grass_block", "coarse_dirt", "podzol", "rooted_dirt", "sand",
    "red_sand", "gravel", "clay", "snow_block", "snow", "soul_sand", "soul_soil"]

proc equipDigTool(view: ActorView, blockName: string, minTier: int, input: var ActorInput) =
  ## Select a sword for cobwebs (drops string), best shovel for soft blocks, or conserve iron/diamond
  ## pickaxes by using a carried stone pickaxe on ordinary stone/deepslate/coal/iron while saving iron+ for rare ores.
  let slot = if blockName == "cobweb":
    let sw = view.findBestSword()
    if sw >= 0: sw else: view.findBestPickaxe()
  elif isSoftDigBlock(blockName):
    let sh = view.findBestShovel()
    if sh >= 0: sh else: view.findBestPickaxe()
  else:
    let diaSlot = view.findSlot("diamond_pickaxe")
    let needsHighTier = blockName in ["diamond_ore", "deepslate_diamond_ore", "gold_ore",
      "deepslate_gold_ore", "redstone_ore", "deepslate_redstone_ore", "emerald_ore",
      "deepslate_emerald_ore", "obsidian", "ancient_debris"]
    let stoneSlot = view.findSlot("stone_pickaxe")
    if blockName in ["obsidian", "ancient_debris"] and diaSlot >= 0:
      diaSlot
    elif not needsHighTier and blockName != "" and stoneSlot >= 0:
      stoneSlot
    else:
      let pk = view.findPickaxeOfTier(minTier)
      if pk >= 0: pk
      elif diaSlot >= 0: diaSlot
      else: view.findBestPickaxe()
  if slot >= 0 and slot < 9 and view.selectedSlot != slot:
    input.selectSlot = slot.int8
  elif slot >= 9:
    input.swapFrom = slot.int8
    input.swapTo = 0

proc estimatedSlotsUsed*(view: ActorView): int =
  ## Estimate Minecraft inventory slots occupied (tools take 1 slot each; stackables take ceil(count/64)).
  for e in view.inventory:
    if e.item.endsWith("_pickaxe") or e.item.endsWith("_axe") or e.item.endsWith("_shovel") or
        e.item.endsWith("_sword") or e.item.endsWith("_hoe") or e.item.endsWith("_helmet") or
        e.item.endsWith("_chestplate") or e.item.endsWith("_leggings") or e.item.endsWith("_boots") or
        e.item in ["bucket", "water_bucket", "lava_bucket", "flint_and_steel", "shears", "shield"]:
      result += e.count
    else:
      result += (e.count + 63) div 64

proc pickShaftJunk(view: ActorView, dropItem: string): string =
  ## Pick an expendable excess stone/dirt stack to drop when underground inventory gets tight.
  for stone in ["cobbled_deepslate", "cobblestone"]:
    if stone != dropItem and view.countCarried(stone) > 64:
      return stone
  for candidate in ["diorite", "granite", "andesite", "tuff", "dirt", "gravel"]:
    if candidate != dropItem and view.countCarried(candidate) > 0:
      return candidate
  if estimatedSlotsUsed(view) >= 34:
    for emergency in ["snowball", "rotten_flesh", "wheat_seeds", "flint"]:
      if emergency != dropItem and view.countCarried(emergency) > 0:
        return emergency
  ""

proc finishMineDelivery*(task: var BotTask, view: ActorView, movedNow = 0) =
  ## Report exact verified mining delivery vs carried ore; never claim "holding" after deposit (#118/#127).
  let carriedDelta = max(0, view.countCarried(task.mineDropItem) - task.mineStartCount - movedNow)
  let total = max(task.mineGained, task.mineDeposited + carriedDelta)
  task.finished = true
  if task.mineDeposited > 0 and task.mineDepositChest.isSome:
    let cp = task.mineDepositChest.get()
    task.ok = true
    if carriedDelta > 0:
      task.message = (&"Mined {total} {task.mineDropItem}: stored {task.mineDeposited} in chest ({cp.x},{cp.y},{cp.z}), holding {carriedDelta}.") & task.depthSummary(view)
    else:
      task.message = (&"Mined {total} {task.mineDropItem} and stored {task.mineDeposited} in chest ({cp.x},{cp.y},{cp.z}).") & task.depthSummary(view)
  elif carriedDelta > 0:
    task.ok = true
    task.message = (&"Mined {carriedDelta} {task.mineDropItem}—I'm holding it for you.") & task.depthSummary(view)
  elif total > 0:
    task.ok = false
    task.message = (&"Couldn't verify deposit or carried {task.mineDropItem}.") & task.depthSummary(view)
  else:
    task.ok = false
    task.message = (&"Didn't find any {task.mineDropItem} in that shaft.") & task.depthSummary(view)

proc alternateMineChest*(task: var BotTask, view: ActorView): bool =
  ## Continue with a different matching chest in the verified room after a failed or partial delivery.
  if task.targetChest.isSome:
    let rejected = task.targetChest.get()
    for i in countdown(task.chests.high, 0):
      if task.chests[i].pos == rejected: task.chests.delete(i)
  task.targetChest = outputChest(task.chests, task.mineDropItem, view)
  if task.targetChest.isNone: return false
  let p = task.targetChest.get()
  task.nav = initNav(p.x.float + 0.5, p.y.float, p.z.float + 0.5, 2.1)
  task.minePhase = mnWalkChestOut
  true

proc stepMiningResource*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Advance resource and underground staircase/branch mining by one game tick.
  if view.inWater:
    input.jump = true
  let carriedNow = view.countCarried(task.mineDropItem)
  if carriedNow > task.mineStartCount:
    task.mineGained = max(task.mineGained, carriedNow - task.mineStartCount)
  if task.minePhase in {mnShaftCheck, mnShaftDig, mnShaftStep, mnBranchScan, mnMine, mnReturnSurface}:
    task.recordMineDepth(view)

  if view.tick >= task.deadlineTick:
    if task.minePhase in [mnShaftCheck, mnShaftDig, mnShaftStep, mnBranchScan] and task.mineWaypoints.len > 0:
      task.deadlineTick = view.tick + 2400
      transitionToSurfaceReturn(task, view, &"heading back up with {task.mineGained} {task.mineDropItem}")
      return
    task.finished = true
    task.ok = task.mineGained > 0
    task.message = if task.mineGained > 0:
      &"Mined {task.mineGained} {task.mineDropItem} before stopping."
    else:
      &"Couldn't find enough {task.mineDropItem} before stopping."
    return
  if task.waitingQueryId != 0: return
  if task.retreatFloodedFlight(view): return
  if task.prepareMineCargo(view): return
  # Tool callers can still request "surface" directly, bypassing the idle
  # policy. Missing home must never enable blind ascent.
  if task.mineDropItem == "surface":
    if view.headInWater: input.jump = true
    var landing = task.mineHome
    if landing.isNone and task.mineRoute.len > 0: landing = some(task.mineRoute[0])
    if landing.isNone: landing = task.mineSign
    if landing.isNone:
      task.blockedMine("No home or marked return route. No shaft was dug.")
      return
    let home = landing.get()
    if task.minePhase != mnReturnSurface:
      task.mineWaypoints = @[home]
      var nearest = -1
      var best = 6.0
      for i, p in task.mineRoute:
        let d = dist3(view.x,view.y,view.z,p.x.float+0.5,p.y.float,p.z.float+0.5)
        if d < best:
          best = d
          nearest = i
      if nearest > 0:
        task.mineWaypoints.add task.mineRoute[ord(task.mineRoute[0] == home)..<nearest]
      elif nearest < 0 and task.mineSign.isSome and task.mineSign.get() != home and view.y < home.y.float-2:
        task.mineWaypoints.add task.mineSign.get()
      task.transitionToSurfaceReturn(view,"Walking back along the existing route.")
    if task.mineWaypoints.len == 0:
      task.finished = true
      task.ok = view.onGround and abs(view.y-home.y.float) <= 1.0 and
        dist2(view.x,view.z,home.x.float+0.5,home.z.float+0.5) <= 1.8
      task.message = if task.ok and task.mineHome.isNone: "Reached the marked route. Surface unconfirmed."
        elif task.ok: "Walked back to the surface." else: "Could not confirm the surface landing."
      return
  if task.needsLight(view, input, outQuery, itemIds): return

  case task.minePhase
  of mnFindCargoRoom, mnWalkToStow, mnStowCargo:
    task.stepMineCargo(view,input,outQuery)
  of mnCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of mnWalkChest:
    if task.withdrawQueue.len == 0:
      task.minePhase = if task.craftQueue.len > 0: mnCraftPick else: mnScan
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.minePhase = mnWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len > 0:
        let nw = task.withdrawQueue[0]
        task.nav = initNav(nw.pos.x.float64 + 0.5, nw.pos.y.float64, nw.pos.z.float64 + 0.5, 3.0)
      else:
        task.minePhase = if task.craftQueue.len > 0: mnCraftPick else: mnScan

  of mnWithdraw:
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": w.count
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of mnFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 32))

  of mnWalkTable:
    if task.tablePos.isNone:
      task.minePhase = mnCraftPick
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.minePhase = mnCraftPick
      task.status = &"crafting {task.craftQueue[^1].item}"

  of mnCraftPick:
    if task.craftQueue.len == 0:
      let needTier = if task.mineAscending: 0 else: task.mineMinTier
      if view.findPickaxeOfTier(needTier) < 0:
        task.finished = true
        task.ok = false
        task.message = &"Couldn't craft a strong enough pickaxe to mine {task.mineDropItem}."
      else:
        task.minePhase = if task.mineAscending or task.mineSteps > 0: mnShaftCheck else: mnScan
        task.status = if task.mineAscending: &"digging staircase back up to surface (at Y={floor(view.y).int})"
          else: &"mining {task.mineDropItem}"
      return
    let step = task.craftQueue[0]
    if step.item.endsWith("_pickaxe") and task.tablePos.isNone:
      if view.countCarried("crafting_table") > 0:
        const tableOffsets = [
          (0, 1, -1), (0, 1, 1), (-1, 1, 0), (1, 1, 0),
          (0, 0, -1), (0, 0, 1), (-1, 0, 0), (1, 0, 0),
          (0, 2, 0)
        ]
        let off = tableOffsets[task.placeRetries mod tableOffsets.len]
        let tp: BlockPos = (floor(view.x).int + off[0], floor(view.y).int + off[1], floor(view.z).int + off[2])
        task.targetPos = tp
        aimAt(view, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5, input)
        let req = %*{"action": "placeBlock", "x": tp.x, "y": tp.y, "z": tp.z, "item": "crafting_table"}
        outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
        return
      elif view.countCarried("*_planks") >= 4:
        let id = itemIds.getOrDefault("crafting_table", 0)
        if id > 0:
          input.craft = true
          input.craftItem = id
          return
      # No crafting table carried (and < 4 planks to craft one): mark tablePos checked so
      # ActionCraft can still use an already-placed nearby crafting table without looping forever.
      task.tablePos = some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of mnScan:
    if task.mineGained >= task.targetCount:
      transitionToSurfaceReturn(task, view)
      return
    if task.mineUnderground and not task.mineSignChecked and not view.nonOverworld and
        floor(view.y).int > task.mineTargetY + 4:
      task.mineSignChecked = true
      task.candidates.setLen(0)
      task.minePhase = mnFindMineSign
      return
    let blockId = task.mineBlocks[min(task.mineScanIdx, task.mineBlocks.len - 1)]
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: blockId, radius: 32))

  of mnInspect:
    if task.candidateIdx >= task.candidates.len:
      task.minePhase = mnScan
      return
    let c = task.candidates[task.candidateIdx]
    let box = &"{c.x - 1},{c.y - 1},{c.z - 1},{c.x + 1},{c.y + 1},{c.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of mnWalk:
    let p = task.targetPos
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.minePhase = mnMine
    elif task.nav.failed:
      if task.mineUnderground and p.y >= -58 and p.y <= 60 and floor(view.y).int <= 64:
        # Target vein/cobweb is behind solid rock underground: tunnel straight toward it!
        let bx = floor(view.x).int
        let by = floor(view.y).int
        let bz = floor(view.z).int
        let dx = p.x - bx
        let dz = p.z - bz
        if abs(dx) >= abs(dz) and dx != 0:
          task.mineDirX = (if dx > 0: 1 else: -1)
          task.mineDirZ = 0
        elif dz != 0:
          task.mineDirX = 0
          task.mineDirZ = (if dz > 0: 1 else: -1)
        task.mineTargetY = clamp(p.y, -58, 60)
        if task.mineWaypoints.len == 0:
          task.mineWaypoints = @[(bx, by, bz)]
        task.mineTurns = 0
        task.mineBypassSteps = 0
        task.minePhase = mnShaftCheck
        task.status = &"tunneling toward {task.mineDropItem} at {p.x}, {p.y}, {p.z}"
      else:
        task.skippedTrees.add p
        inc task.candidateIdx
        task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan

  of mnMine:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let lookName = if view.hasLook: view.lookBlock else: task.mineDropItem
    equipDigTool(view, lookName, task.mineMinTier, input)
    inc task.chopTicks
    let distP = dist3(view.x, view.y + EyeHeight, view.z,
      p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    let lookDist = if view.hasLook: dist3(view.x, view.y + EyeHeight, view.z,
      view.look.x.float64 + 0.5, view.look.y.float64 + 0.5, view.look.z.float64 + 0.5) else: 99.0
    if view.hasLook and task.protectedDig(view.look, view.lookBlock):
      task.skippedTrees.add p
      inc task.candidateIdx
      task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan
      return
    if view.hasLook and view.look == p and not isAirLike(view.lookBlock):
      input.mine = true
    elif view.hasLook and not isAirLike(view.lookBlock) and lookDist < distP and
        (not isBuildingBlock(view.lookBlock) or "bookshelf" in task.mineBlocks or "cobweb" in task.mineBlocks) and
        not isUnsafeFluid(view.lookBlock) and view.lookBlock != "bedrock":
      # Break through a 1-block rock skin occluding our line of sight to the target ore!
      input.mine = true
    elif task.chopTicks > 6:
      if view.hasLook and lookDist < distP:
        task.skippedTrees.add p
      task.pickupTicks = 0
      task.minePhase = mnPickup
    let maxMineTicks = if "obsidian" in task.mineBlocks: 360 else: 200
    if task.chopTicks > maxMineTicks:
      task.skippedTrees.add p
      inc task.candidateIdx
      task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan

  of mnPickup:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestDist = 7.0
    for d in view.drops:
      if d.item == task.mineDropItem:
        let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
        if dist < bestDist:
          bestDist = dist
          bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 45:
      let d = bestDrop.get()
      task.nav = initNav(d.x, d.y, d.z, 0.8)
      discard stepNav(view, task.nav, input, outQuery)
      return
    if task.mineGained >= task.targetCount:
      transitionToSurfaceReturn(task, view)
    else:
      inc task.candidateIdx
      task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan

  of mnFindMineSign:
    if task.mineSign.isSome:
      let sp = task.mineSign.get()
      if dist2(view.x, view.z, sp.x.float64 + 0.5, sp.z.float64 + 0.5) > 36.0:
        if abs(task.nav.targetX - (sp.x.float64 + 0.5)) > 0.1 or abs(task.nav.targetZ - (sp.z.float64 + 0.5)) > 0.1:
          task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 16.0)
          task.status = &"walking closer to remembered mine entrance ({sp.x}, {sp.y}, {sp.z})"
        if not stepNav(view, task.nav, input, outQuery):
          if task.nav.failed:
            task.blockedMine("Couldn't reach the remembered mine entrance.")
          return
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: task.signPattern(), radius: 48))

  of mnReadMineSign:
    if task.candidateIdx >= task.candidates.len:
      task.minePhase = mnPickShaft
      return
    let sp = task.candidates[task.candidateIdx]
    let req = %*{"x": sp.x, "y": sp.y, "z": sp.z}
    outQuery = some(BotQueryReq(kind: "inspect", payload: $req, radius: 0))

  of mnPickShaft:
    if task.mineSign.isSome:
      outQuery = some(signedEntranceSurvey(task.mineSign.get(),view.nonOverworld))
      return
    let
      cx = floor(view.x).int
      cy = floor(view.y).int
      cz = floor(view.z).int
    # 15x10x15 box (span <= 14 < MAX_REGION_SIDE = 16).
    let box = &"{cx - 7},{cy - 5},{cz - 7},{cx + 7},{cy + 4},{cz + 7}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of mnWalkShaft:
    task.walkToShaft(view,input,outQuery)

  of mnShaftCheck:
    if task.mineSign.isSome and not view.onGround and not view.inWater and not view.headInWater and
        task.mineLandingTicks < 8:
      inc task.mineLandingTicks
      return
    if view.onGround:
      task.mineLandingTicks = 0
    let needTier = if task.mineAscending: 0 else: task.mineMinTier
    # Keep cheap stone pickaxes stocked while descending (or down to last iron pickaxe) so iron picks last!
    let wantUndergroundStone = (not task.mineAscending) and task.mineMinTier >= 2 and
      (floor(view.y).int > -40 or view.countCarried("iron_pickaxe") <= 1) and
      view.countCarried("stone_pickaxe") == 0 and view.countCarried("cobblestone") >= 9 and
      (view.countCarried("*_planks") + view.countCarried("*_log") * 4) >= 8 and
      estimatedSlotsUsed(view) <= 32
    if view.findPickaxeOfTier(needTier) < 0 or wantUndergroundStone:
      # Craft a fresh replacement pickaxe on the spot from carried logs/planks/sticks + cobble/iron!
      let wood = view.findAnyWoodPrefix()
      let planks = wood & "_planks"
      let logs = wood & "_log"
      let havePlanks = view.countCarried(planks) + view.countCarried(logs) * 4
      let haveSticks = view.countCarried("stick")
      let tableNear = task.tablePos.isSome and dist3(view.x, view.y, view.z,
        task.tablePos.get().x.float64 + 0.5, task.tablePos.get().y.float64 + 0.5,
        task.tablePos.get().z.float64 + 0.5) <= 4.2
      let haveTable = view.countCarried("crafting_table") > 0 or tableNear
      let needTable = not haveTable
      let craftStoneCount = if wantUndergroundStone: 3 else: 1
      let needStickBatches = if haveSticks >= craftStoneCount * 2: 0 else: ((craftStoneCount * 2 - haveSticks) + 3) div 4
      let totalPlanksNeeded = (if needTable: 4 else: 0) + needStickBatches * 2
      if (needTier <= 1 or wantUndergroundStone) and view.countCarried("cobblestone") >= craftStoneCount * 3 and havePlanks >= totalPlanksNeeded:
        task.craftQueue.setLen(0)
        let extraPlanks = max(0, totalPlanksNeeded - view.countCarried(planks))
        if extraPlanks > 0:
          task.craftQueue.add (planks, (extraPlanks + 3) div 4)
        if needTable:
          task.craftQueue.add ("crafting_table", 1)
        if needStickBatches > 0:
          task.craftQueue.add ("stick", needStickBatches)
        task.craftQueue.add ("stone_pickaxe", craftStoneCount)
        task.tablePos = none(BlockPos)
        task.minePhase = mnCraftPick
        task.status = &"crafting {craftStoneCount} stone pickaxe underground"
        return
      elif needTier == 2 and view.countCarried("iron_ingot") >= 3 and havePlanks >= totalPlanksNeeded:
        task.craftQueue.setLen(0)
        let extraPlanks = max(0, totalPlanksNeeded - view.countCarried(planks))
        if extraPlanks > 0:
          task.craftQueue.add (planks, (extraPlanks + 3) div 4)
        if needTable:
          task.craftQueue.add ("crafting_table", 1)
        if needStickBatches > 0:
          task.craftQueue.add ("stick", needStickBatches)
        task.craftQueue.add ("iron_pickaxe", 1)
        task.tablePos = none(BlockPos)
        task.minePhase = mnCraftPick
        task.status = "crafting a fresh iron pickaxe underground"
        return
      if task.mineAscending:
        if floor(view.y).int >= 60:
          task.mineAscending = false
          task.minePhase = mnFindChestOut
          return
        # Emergency bare-hand ascent: never strand the bot underground with 0 pickaxes!
        task.status = &"punching emergency staircase to surface (at Y={floor(view.y).int})"
        task.deadlineTick = max(task.deadlineTick, view.tick + 1200)
      else:
        transitionToSurfaceReturn(task, view, "pickaxe wore out — climbing back up to surface")
        return
    let maxSteps = if task.mineTargetY <= -40: 950 else: 450
    if not task.mineAscending and (task.mineGained >= task.targetCount or task.mineSteps >= maxSteps):
      transitionToSurfaceReturn(task, view)
      return
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    let descending = (not task.mineAscending) and by > task.mineTargetY and task.mineBypassSteps <= 0
    let ascendingStep = task.mineAscending and task.mineBypassSteps <= 0
    let steppingUp = (not task.mineAscending) and task.mineSign.isNone and by < task.mineTargetY - 1 and task.mineBypassSteps <= 0 and task.mineSteps > 4
    let nx = bx + task.mineDirX
    let ny = if ascendingStep or steppingUp: by + 1 elif descending: by - 1 else: by
    let nz = bz + task.mineDirZ
    let topY = if task.mineAscending: ny + 8 else: ny + 3
    let botY = if (not task.mineAscending) and task.mineSign.isSome: min(ny - 2, by - 4) else: ny - 2
    let box = &"{nx - 2},{botY},{nz - 2},{nx + 2},{topY},{nz + 2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of mnShaftBridge:
    # Always sneak while bridging over a cave drop so vanilla edge-clamping prevents falling.
    input.sneak = true
    if task.mineBridgePos.isNone:
      task.minePhase = mnShaftCheck
      return
    let bp = task.mineBridgePos.get()
    if not task.bridgeAllowed(bp):
      task.mineBridgePos = none(BlockPos)
      task.transitionToSurfaceReturn(view, "Leaving the mine access open. The next step needs repair.")
      return
    let item = pickBridgeItem(view)
    if item == "":
      task.mineBridgePos = none(BlockPos)
      task.minePhase = mnShaftCheck
      return
    aimAt(view, bp.x.float64 + 0.5, bp.y.float64 + 0.5, bp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": bp.x, "y": bp.y, "z": bp.z, "item": item}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of mnShaftDig:
    # Immediate lava-flee reflex: back out and retreat if lava appears in front or we take non-water underground damage.
    # Never abort mineAscending on drowning damage—keep digging/swimming upward out of water!
    let lavaHazard = (view.hasLook and view.lookBlock in ["lava", "flowing_lava"]) or
      view.inLava or
      (view.health < 18.0 and floor(view.y).int < 50 and not (view.inWater or view.headInWater))
    if lavaHazard:
      input.mine = false
      input.forward = -1.0'f32
      input.jump = not view.onGround
      if task.targetPos != (0, 0, 0) and task.targetPos notin task.skippedTrees:
        task.skippedTrees.add task.targetPos
      let oldX = task.mineDirX
      task.mineDirX = -task.mineDirZ
      task.mineDirZ = oldX
      if view.health < 16.0 and not task.mineAscending:
        transitionToSurfaceReturn(task, view, "fleeing lava — retreating to surface")
      else:
        task.minePhase = mnShaftCheck
      return
    if task.clearIdx >= task.clearCells.len:
      let np = task.mineNextPos
      task.nav = initNav(np.x.float64 + 0.5, np.y.float64, np.z.float64 + 0.5, 0.35)
      # Clear the 0.30 player hitbox trailing edge so onLanding drops cleanly onto the new tread.
      if task.mineSign.isSome: task.nav.radius = 0.18
      task.minePhase = mnShaftStep
      return
    let c = task.clearCells[task.clearIdx]
    aimAt(view, c.x.float64 + 0.5, c.y.float64 + 0.5, c.z.float64 + 0.5, input)
    let lookName = if view.hasLook: view.lookBlock else: ""
    equipDigTool(view, lookName, task.mineMinTier, input)
    inc task.chopTicks
    let selfHead: BlockPos = (floor(view.x).int, floor(view.y).int + 1, floor(view.z).int)
    let selfFeet: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
    let hitTarget = view.hasLook and
      (view.look == c or view.look in task.clearCells or view.look == selfHead or view.look == selfFeet) and
      not isAirLike(view.lookBlock) and not isWaterFluid(view.lookBlock)
    if hitTarget and task.protectedDig(view.look, view.lookBlock):
      transitionToSurfaceReturn(task, view, "protected block in excavation path")
      return
    if hitTarget:
      input.mine = true
      # NEVER hold jump while mining underwater: floating off the floor triggers Minecraft's 5x mid-air
      # mining penalty ON TOP of the 5x underwater penalty (25x slower -> guaranteed drowning!).
      let bareHandEscape = task.mineAscending and view.findPickaxeOfTier(0) < 0
      let maxDigTicks = if view.headInWater or view.inWater: 450
        elif bareHandEscape: 260
        else: 150
      if task.chopTicks > maxDigTicks:
        inc task.clearIdx
        task.chopTicks = 0
    elif task.chopTicks > 10:
      inc task.clearIdx
      task.chopTicks = 0

  of mnShaftStep:
    if view.headInWater and task.mineAscending and
        task.mineNextPos.x == floor(view.x).int and task.mineNextPos.z == floor(view.z).int and
        task.mineNextPos.y > floor(view.y).int:
      # Emergency vertical swim-up to open water surface for air — don't try to walk sideways underwater!
      input.jump = true
      input.forward = 0'f32
      if floor(view.y).int >= task.mineNextPos.y:
        task.minePhase = mnShaftCheck
      return
    if view.inWater and task.mineNextPos.y > floor(view.y).int:
      input.jump = true
    # Scoop any ore drops right next to us while stepping forward.
    for d in view.drops:
      if d.item == task.mineDropItem and dist3(view.x, view.y, view.z, d.x, d.y, d.z) <= 3.5:
        aimAt(view, d.x, d.y, d.z, input)
    if view.health < 18.0 and floor(view.y).int < 50 and not task.mineAscending and not (view.inWater or view.headInWater):
      # Taking underground environmental damage (e.g. flowing lava): back away immediately!
      input.forward = -1.0'f32
      input.jump = not view.onGround
      transitionToSurfaceReturn(task, view, "fleeing underground hazard — retreating to surface")
      return
    let tread = task.mineNextPos
    let signed = task.mineSign.isSome
    let atTread = signed and view.onSignedTread(tread)
    let arrived = atTread or stepNav(view, task.nav, input, outQuery)
    if signed and floor(view.x).int == tread.x and floor(view.z).int == tread.z and view.y >= tread.y.float64:
      input.jump = false
      input.sprint = false
    if arrived:
      if signed and not task.onLanding(view,tread.y.float64):
        # Keep nudging forward off the upper tread lip while waiting to drop onto mineNextPos.y.
        if abs(view.y - task.mineNextPos.y.float64) > 0.5:
          aimAt(view, task.mineNextPos.x.float64 + 0.5, task.mineNextPos.y.float64,
            task.mineNextPos.z.float64 + 0.5, input)
          input.forward = 0.65'f32
        return
      inc task.mineSteps
      task.mineTurns = 0
      task.mineLastDirX = task.mineDirX
      task.mineLastDirZ = task.mineDirZ
      if task.mineBypassSteps > 0: dec task.mineBypassSteps
      let curPos: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
      if not task.mineAscending and (task.mineWaypoints.len == 0 or task.mineWaypoints[^1] != curPos):
        task.mineWaypoints.add curPos
      # While descending/ascending, turn 90 degrees every 16 steps on a two-step flat landing.
      # While branch-mining at ore depth, use an expanding spiral (30, 38, 46, 54, 62...) so
      # tunnels NEVER loop back into already-mined corridors and always sweep fresh rock!
      var shouldTurn = false
      var branchTurned = false
      if task.mineAscending or curPos.y > task.mineTargetY:
        shouldTurn = (task.mineSteps mod 16 == 0)
      elif task.targetPos == (0, 0, 0) and not task.markedFlight(curPos):
        branchTurned = task.structuredBranchStep(curPos)
      elif not task.mineAscending:
        # Turn immediately onto the perpendicular axis once aligned with targetPos so we never overshoot and oscillate.
        if curPos.x == task.targetPos.x and task.mineDirX != 0 and curPos.z != task.targetPos.z:
          task.mineDirX = 0
          task.mineDirZ = (if task.targetPos.z > curPos.z: 1 else: -1)
        elif curPos.z == task.targetPos.z and task.mineDirZ != 0 and curPos.x != task.targetPos.x:
          task.mineDirX = (if task.targetPos.x > curPos.x: 1 else: -1)
          task.mineDirZ = 0
      if shouldTurn and not branchTurned and not task.markedFlight(curPos):
        let oldX = task.mineDirX
        task.mineDirX = -task.mineDirZ
        task.mineDirZ = oldX
        if not task.mineAscending and curPos.y > task.mineTargetY:
          task.mineBypassSteps = max(task.mineBypassSteps, 2)
      if task.mineAscending:
        task.minePhase = mnShaftCheck
      elif task.mineGained >= task.targetCount or task.mineSteps >= (if task.mineTargetY <= -40: 950 else: 450):
        transitionToSurfaceReturn(task, view)
      elif task.mineSign.isNone and estimatedSlotsUsed(view) >= 28 and pickShaftJunk(view, task.mineDropItem) != "":
        # Keep >= 8 free inventory slots underground so diamonds/ores never get left on the floor!
        task.minePhase = mnShaftDropJunk
      elif not task.markedFlight(curPos) and (curPos.y <= task.mineTargetY + 6 or "cobweb" in task.mineBlocks) and task.mineSteps mod 3 == 0:
        task.mineScanIdx = 0
        task.minePhase = mnBranchScan
      else:
        task.minePhase = mnShaftCheck
    elif task.nav.failed:
      if task.mineSign.isSome and insideRamp(task.mineSign.get(),task.mineNextPos) and
          not task.pastRampEnd(task.mineNextPos):
        task.transitionToSurfaceReturn(view,"Marked stair obstructed. Returning without digging.")
        return
      # Rotate direction if we couldn't step forward cleanly.
      let desc = (not task.mineAscending) and floor(view.y).int > task.mineTargetY
      task.rotateMineDirSafely(desc or task.mineAscending, desc)
      let byNow = floor(view.y).int
      if task.mineTurns >= 4 and task.mineAscending and byNow < 64:
        # Unable to step UP in all 4 directions (e.g. trapped in a 1x1 water pit or tight ledge):
        # carve 3 level horizontal bypass steps at ny = by to break free before resuming ascent!
        task.mineTurns = 0
        task.mineBypassSteps = max(task.mineBypassSteps, 3)
        task.minePhase = mnShaftCheck
      elif task.mineTurns >= 4 and not task.mineAscending and byNow <= -40 and task.mineTargetY != byNow:
        # Flatten vertical steering instead of aborting an entire deep run!
        task.mineTargetY = clamp(byNow, -56, -52)
        task.mineTurns = 0
        task.minePhase = mnShaftCheck
      elif task.mineTurns >= 4:
        transitionToSurfaceReturn(task, view, "tunnel blocked — climbing back up")
      else:
        task.minePhase = mnShaftCheck

  of mnShaftDropJunk:
    let junk = pickShaftJunk(view, task.mineDropItem)
    if junk == "":
      task.minePhase = mnShaftCheck
      return
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    # Aim backward up the staircase for 3 ticks so yaw settles before tossing stone behind us.
    aimAt(view, view.x - task.mineDirX.float64 * 3.0, view.y + 2.0, view.z - task.mineDirZ.float64 * 3.0, input)
    inc task.chopTicks
    if task.chopTicks < 3:
      return
    task.chopTicks = 0
    let req = %*{"action": "dropItem", "x": bx, "y": by, "z": bz, "item": junk, "count": 64}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of mnBranchScan:
    let blockId = task.mineBlocks[min(task.mineScanIdx, task.mineBlocks.len - 1)]
    let scanRadius = if blockId in ["cobweb", "bookshelf"]: 32 else: 24
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: blockId, radius: scanRadius))

  of mnReturnSurface:
    task.walkBack(view,input,outQuery)

  of mnFindChestOut:
    if task.mineGained == 0 and task.mineDropItem != "surface":
      task.blockedMine(&"Returned without {task.mineDropItem}. {task.status}" & task.depthSummary(view))
      return
    if task.mineCargo.retain:
      task.finishMineDelivery(view)
      return
    outQuery = some(task.deliveryQuery())

  of mnWalkChestOut:
    if task.targetChest.isNone:
      if task.mineDropItem == "surface":
        task.finished = true
        task.ok = floor(view.y).int >= 62
        task.message = if task.ok: "Made it back up to the surface." else: "Stopped climbing toward the surface."
        return
      task.finishMineDelivery(view)
      return
    let cp = task.targetChest.get()
    if task.stepToChest(cp,view,input,outQuery):
      task.minePhase = mnDepositOut
    elif task.nav.failed:
      if task.mineDropItem == "surface":
        task.finished = true
        task.ok = floor(view.y).int >= 62
        task.message = if task.ok: "Made it back up to the surface." else: "Stopped climbing toward the surface."
        return
      if not task.alternateMineChest(view): task.finishMineDelivery(view)

  of mnDepositOut:
    let cp = task.targetChest.get()
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    let (dropItem,dropCount) = task.miningOutput(view)
    if dropItem == "":
      task.finishMineDelivery(view)
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": cp.x, "y": cp.y, "z": cp.z,
      "item": "minecraft:" & dropItem, "count": dropCount
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
