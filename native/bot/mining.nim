## Survival surface, staircase-shaft, and branch-mining skill in Nim.
## Checks/fetches/crafts a pickaxe of the required vanilla harvest tier + torches from ordinary chests,
## mines exposed ore if visible, otherwise digs a safe lit 1x3 staircase to target ore depth
## (Y=16 for iron, Y=-54 for diamond), branch-mines veins while avoiding lava/water/void/buildings,
## climbs back up to the surface, and deposits gathered ore into an ordinary nearby chest.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[mine_cargo, mine_entry, mine_execution, mine_light, mine_routes, mine_shaft, nav, storage_sites, types]

export mine_routes.transitionToSurfaceReturn
export mine_execution.stepMiningResource


proc resolveMineTarget*(raw: string): tuple[blocks: seq[string], dropItem: string,
    needsPick: bool, minTier: int, targetY: int, underground: bool] =
  ## Map a requested resource name to target block IDs, drop item, harvest tier, and ideal Y depth.
  var clean = raw.strip().toLowerAscii().replace(' ', '_')
  clean.removePrefix("minecraft:")
  case clean
  of "", "stone", "cobble", "cobblestone":
    (@["stone"], "cobblestone", true, 0, 52, true)
  of "deepslate", "cobbled_deepslate":
    (@["deepslate"], "cobbled_deepslate", true, 0, 0, true)
  of "coal", "coal_ore":
    (@["coal_ore", "deepslate_coal_ore"], "coal", true, 0, 48, true)
  of "iron", "iron_ore", "raw_iron":
    (@["iron_ore", "deepslate_iron_ore"], "raw_iron", true, 1, 16, true)
  of "copper", "copper_ore", "raw_copper":
    (@["copper_ore", "deepslate_copper_ore"], "raw_copper", true, 1, 48, true)
  of "gold", "gold_ore", "raw_gold":
    (@["gold_ore", "deepslate_gold_ore"], "raw_gold", true, 2, -16, true)
  of "diamond", "diamond_ore", "diamonds":
    (@["diamond_ore", "deepslate_diamond_ore"], "diamond", true, 2, -57, true)
  of "lapis", "lapis_lazuli", "lapis_ore":
    (@["lapis_ore", "deepslate_lapis_ore"], "lapis_lazuli", true, 1, 0, true)
  of "redstone", "redstone_ore":
    (@["redstone_ore", "deepslate_redstone_ore"], "redstone", true, 2, -54, true)
  of "obsidian":
    (@["obsidian"], "obsidian", true, 3, -54, true)
  of "ancient_debris", "debris", "netherite":
    (@["ancient_debris"], "ancient_debris", true, 3, 15, true)
  of "bookshelf", "bookshelves", "book", "books":
    (@["bookshelf"], "book", true, 0, -18, true)
  of "string", "cobweb", "cobwebs":
    (@["cobweb"], "string", true, 0, 32, true)
  of "sugar_cane", "sugarcane", "cane":
    (@["sugar_cane"], "sugar_cane", false, 0, 64, false)
  of "sand":
    (@["sand", "red_sand"], "sand", false, 0, 64, false)
  of "dirt":
    (@["dirt", "grass_block"], "dirt", false, 0, 64, false)
  of "gravel":
    (@["gravel"], "gravel", false, 0, 64, false)
  of "flint":
    (@["gravel"], "flint", false, 0, 64, false)
  of "clay":
    (@["clay"], "clay_ball", false, 0, 64, false)
  of "surface", "escape", "climb_out":
    (@["stone"], "surface", true, 0, 72, true)
  else:
    (@[clean], clean, true, 0, 64, false)


proc startMiningResource*(task: var BotTask, view: ActorView, resource: string,
    count = 16, recipient = "") =
  ## Start a safe survival surface or underground staircase/branch-mining job.
  let spec = resolveMineTarget(resource)
  let hasGoodPick = (not spec.needsPick) or (view.findPickaxeOfTier(spec.minTier) >= 0)
  let wantGearCheck = (not hasGoodPick) or spec.underground
  let budget: int64 = if spec.targetY <= -40: 48000 elif spec.underground: 24000 else: 3600
  let ascendingNow = resource.strip().toLowerAscii() in ["surface", "escape", "climb_out"]
  task = BotTask(
    kind: tkMineResource,
    status: (if ascendingNow: "checking the route back to the surface"
      elif not hasGoodPick: &"checking chests for a pickaxe to mine {spec.dropItem}"
      else: &"preparing to mine {spec.dropItem}"),
    startedTick: view.tick,
    deadlineTick: view.tick + budget,
    targetItem: spec.dropItem,
    targetCount: clamp(count, 1, 64),
    minePhase: (if ascendingNow: mnShaftCheck elif wantGearCheck: mnCheckChests else: mnScan),
    mineBlocks: spec.blocks,
    mineDropItem: spec.dropItem,
    mineStartCount: view.countCarried(spec.dropItem),
    mineScanIdx: 0,
    mineMinTier: spec.minTier,
    mineTargetY: spec.targetY,
    mineUnderground: spec.underground,
    mineDirX: (if ascendingNow: -1 else: 1),
    mineDirZ: 0,
    mineAscending: ascendingNow,
    replyRecipient: recipient
  )


proc handleMineReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active mining job.
  if task.acceptLightReply(view, kind, reply): return
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.minePhase
  of mnFindCargoRoom, mnWalkToStow, mnStowCargo:
    task.stowCargoReply(view,kind,reply)
  of mnCheckChests:
    task.withdrawQueue.setLen(0)
    task.craftQueue.setLen(0)
    var chests: seq[ChestInfo]
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist3(view.x, view.y, view.z, p.x.float64, p.y.float64, p.z.float64) > 48.0:
            continue
          var info = ChestInfo(pos: p)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"].pairs:
              info.items[k] = v.getInt()
          chests.add info
    except CatchableError:
      discard

    # 1. Ensure we carry enough pickaxes meeting mineMinTier (5 stone or 4 iron for deep ore runs; 1 for stone/cobble).
    # Keep room for drops. A crowded pack needs a working pick, not a
    # second load of spares that upkeep just put away.
    let crowded = max(view.inventory.len, estimatedSlotsUsed(view)) >= 28
    let wantedPicks = if not crowded and task.mineUnderground and task.targetCount > 1 and task.mineDropItem != "cobblestone":
      (if task.mineMinTier >= 2: 4 else: 5)
    else: 1
    var pickCount = 0
    for e in view.inventory:
      if pickaxeTier(e.item) >= task.mineMinTier: inc pickCount
    if pickCount < wantedPicks:
      const pickTiers = ["netherite_pickaxe", "diamond_pickaxe", "iron_pickaxe", "stone_pickaxe", "wooden_pickaxe"]
      for tier in pickTiers:
        if pickaxeTier(tier) < task.mineMinTier or pickCount >= wantedPicks: continue
        for c in chests:
          if pickCount >= wantedPicks: break
          let avail = c.items.getOrDefault(tier)
          if avail > 0:
            let take = min(wantedPicks - pickCount, avail)
            task.withdrawQueue.add (c.pos, tier, take)
            pickCount += take

    # Craft missing pickaxes (1..wantedPicks) from carried/chest cobblestone or iron_ingot + logs/planks/sticks.
    if pickCount < wantedPicks and task.mineMinTier in [0, 1, 2]:
      let craftTier = if task.mineMinTier == 2: 2 else: 1
      let mat = if craftTier == 2: "iron_ingot" else: "cobblestone"
      let pickName = if craftTier == 2: "iron_pickaxe" else: "stone_pickaxe"
      let needCraft = wantedPicks - pickCount
      var matHave = view.countCarried(mat)
      var matPull: seq[tuple[pos: BlockPos, item: string, count: int]]
      for c in chests:
        if matHave >= needCraft * 3: break
        let avail = c.items.getOrDefault(mat)
        if avail > 0:
          let take = min(needCraft * 3 - matHave, avail)
          matPull.add (c.pos, mat, take)
          matHave += take
      let craftableByMat = min(needCraft, matHave div 3)
      if craftableByMat > 0:
        let sticksNeeded = craftableByMat * 2 + (if task.mineUnderground: 4 else: 0)
        var sticksHave = view.countCarried("stick")
        var woodPull: seq[tuple[pos: BlockPos, item: string, count: int]]
        for c in chests:
          if sticksHave >= sticksNeeded: break
          let avail = c.items.getOrDefault("stick")
          if avail > 0:
            let take = min(sticksNeeded - sticksHave, avail)
            woodPull.add (c.pos, "stick", take)
            sticksHave += take
        var plankItem = ""
        var logItem = ""
        var planksHave = 0
        for e in view.inventory:
          if e.item.endsWith("_planks"):
            plankItem = e.item
            planksHave += e.count
        var logsHave = 0
        for e in view.inventory:
          if e.item.endsWith("_log"):
            logItem = e.item
            logsHave += e.count
        let stickDeficit = max(0, sticksNeeded - sticksHave)
        let stickBatches = (stickDeficit + 3) div 4
        let planksNeeded = stickBatches * 2
        if planksHave < planksNeeded:
          for c in chests:
            if planksHave >= planksNeeded: break
            for k, v in c.items:
              if k.endsWith("_planks") and v > 0:
                let take = min(planksNeeded - planksHave, v)
                woodPull.add (c.pos, k, take)
                plankItem = k
                planksHave += take
                if planksHave >= planksNeeded: break
        let logBatches = if planksHave < planksNeeded: (planksNeeded - planksHave + 3) div 4 else: 0
        if logBatches > 0 and logsHave < logBatches:
          for c in chests:
            if logsHave >= logBatches: break
            for k, v in c.items:
              if k.endsWith("_log") and v > 0:
                let take = min(logBatches - logsHave, v)
                woodPull.add (c.pos, k, take)
                logItem = k
                logsHave += take
                if logsHave >= logBatches: break
        let totalPlanksAvail = planksHave + logsHave * 4
        let totalSticksAvail = sticksHave + (totalPlanksAvail div 2) * 4
        let canCraftNow = min(craftableByMat, totalSticksAvail div 2)
        if canCraftNow > 0:
          let actualSticksNeed = canCraftNow * 2
          let actualStickDeficit = max(0, actualSticksNeed - sticksHave)
          let actualStickBatches = (actualStickDeficit + 3) div 4
          let actualPlanksNeed = actualStickBatches * 2
          let actualLogBatches = if planksHave < actualPlanksNeed: (actualPlanksNeed - planksHave + 3) div 4 else: 0
          for w in matPull: task.withdrawQueue.add w
          for w in woodPull: task.withdrawQueue.add w
          if actualLogBatches > 0 and logItem != "":
            let targetPlank = logItem[0 ..< logItem.len - "_log".len] & "_planks"
            task.craftQueue.add (targetPlank, actualLogBatches)
          if actualStickBatches > 0:
            task.craftQueue.add ("stick", actualStickBatches)
          task.craftQueue.add (pickName, canCraftNow)
          pickCount += canCraftNow

    # Early-game fallback: if we still have 0 pickaxes and tier 0 suffices (stone/cobblestone/coal),
    # craft a wooden_pickaxe from carried or chest planks/logs/sticks (plus extra planks for a crafting_table if available).
    if pickCount == 0 and task.mineMinTier == 0:
      var woodPull: seq[tuple[pos: BlockPos, item: string, count: int]]
      var sticksHave = view.countCarried("stick")
      if sticksHave < 2:
        for c in chests:
          if sticksHave >= 2: break
          let avail = c.items.getOrDefault("stick")
          if avail > 0:
            let take = min(2 - sticksHave, avail)
            woodPull.add (c.pos, "stick", take)
            sticksHave += take
      let stickBatches = if sticksHave < 2: 1 else: 0
      let minPlanksNeed = 3 + stickBatches * 2
      let idealPlanksNeed = minPlanksNeed + (if view.countCarried("crafting_table") == 0: 4 else: 0)
      var planksHave = 0
      for e in view.inventory:
        if e.item.endsWith("_planks"):
          planksHave += e.count
      if planksHave < idealPlanksNeed:
        for c in chests:
          if planksHave >= idealPlanksNeed: break
          for k, v in c.items:
            if k.endsWith("_planks") and v > 0:
              let take = min(idealPlanksNeed - planksHave, v)
              woodPull.add (c.pos, k, take)
              planksHave += take
              if planksHave >= idealPlanksNeed: break
      var logItem = ""
      var logsHave = 0
      for e in view.inventory:
        if e.item.endsWith("_log"):
          logItem = e.item
          logsHave += e.count
      let idealLogBatches = if planksHave < idealPlanksNeed: (idealPlanksNeed - planksHave + 3) div 4 else: 0
      if idealLogBatches > 0 and logsHave < idealLogBatches:
        for c in chests:
          if logsHave >= idealLogBatches: break
          for k, v in c.items:
            if k.endsWith("_log") and v > 0:
              let take = min(idealLogBatches - logsHave, v)
              woodPull.add (c.pos, k, take)
              logItem = k
              logsHave += take
              if logsHave >= idealLogBatches: break
      let actualLogBatches = min(idealLogBatches, logsHave)
      if planksHave + actualLogBatches * 4 >= minPlanksNeed:
        for w in woodPull: task.withdrawQueue.add w
        if actualLogBatches > 0 and logItem != "":
          let targetPlank = logItem[0 ..< logItem.len - "_log".len] & "_planks"
          task.craftQueue.add (targetPlank, actualLogBatches)
        if stickBatches > 0:
          task.craftQueue.add ("stick", stickBatches)
        task.craftQueue.add ("wooden_pickaxe", 1)
        inc pickCount

    if pickCount <= 0:
      let needName = case task.mineMinTier
        of 3: "a diamond pickaxe"
        of 2: "an iron or diamond pickaxe (or 3 iron ingots to craft one)"
        of 1: "a stone or better pickaxe"
        else: "a pickaxe (or 2-3 logs/planks to craft a wooden pickaxe)"
      task.finished = true
      task.ok = false
      task.message = &"I need {needName} to mine {task.mineDropItem}, and I didn't find one in the nearby chests."
      return

    # 2. For deep high-tier runs (e.g. diamond), also prepare up to 5 cheap stone pickaxes
    #    so equipDigTool burns stone pickaxes on plain stone/deepslate and saves iron+ for rare ore.
    if not crowded and task.mineUnderground and task.mineMinTier >= 2:
      var stonePicks = view.countCarried("stone_pickaxe")
      if stonePicks < 5:
        for c in chests:
          if stonePicks >= 5: break
          let avail = c.items.getOrDefault("stone_pickaxe")
          if avail > 0:
            let take = min(5 - stonePicks, avail)
            task.withdrawQueue.add (c.pos, "stone_pickaxe", take)
            stonePicks += take
      if stonePicks < 5:
        let wantStone = 5 - stonePicks
        var cobbleHave = view.countCarried("cobblestone")
        var cobblePull: seq[tuple[pos: BlockPos, item: string, count: int]]
        for c in chests:
          if cobbleHave >= wantStone * 3: break
          let avail = c.items.getOrDefault("cobblestone")
          if avail > 0:
            let take = min(wantStone * 3 - cobbleHave, avail)
            cobblePull.add (c.pos, "cobblestone", take)
            cobbleHave += take
        let canStone = min(wantStone, cobbleHave div 3)
        if canStone > 0:
          let extraSticks = canStone * 2
          var sticksAvail = view.countCarried("stick")
          var woodPull: seq[tuple[pos: BlockPos, item: string, count: int]]
          for c in chests:
            if sticksAvail >= extraSticks: break
            let avail = c.items.getOrDefault("stick")
            if avail > 0:
              let take = min(extraSticks - sticksAvail, avail)
              woodPull.add (c.pos, "stick", take)
              sticksAvail += take
          var pNeed = max(0, ((extraSticks - sticksAvail + 3) div 4) * 2)
          var pHave = view.countCarried("*_planks")
          if pHave < pNeed:
            for c in chests:
              if pHave >= pNeed: break
              for k, v in c.items:
                if k.endsWith("_planks") and v > 0:
                  let take = min(pNeed - pHave, v)
                  woodPull.add (c.pos, k, take)
                  pHave += take
                  if pHave >= pNeed: break
          var stoneLogItem = ""
          var stoneLogBatches = 0
          if pHave < pNeed:
            stoneLogBatches = (pNeed - pHave + 3) div 4
            var lHave = 0
            for e in view.inventory:
              if e.item.endsWith("_log"):
                stoneLogItem = e.item
                lHave += e.count
            if lHave < stoneLogBatches:
              for c in chests:
                if lHave >= stoneLogBatches: break
                for k, v in c.items:
                  if k.endsWith("_log") and v > 0:
                    let take = min(stoneLogBatches - lHave, v)
                    woodPull.add (c.pos, k, take)
                    stoneLogItem = k
                    lHave += take
                    if lHave >= stoneLogBatches: break
            if lHave >= stoneLogBatches:
              pHave += stoneLogBatches * 4
          let totalStoneSticks = sticksAvail + (pHave div 2) * 4
          let canStoneNow = min(canStone, totalStoneSticks div 2)
          if canStoneNow > 0:
            let stoneSticksNeed = canStoneNow * 2
            let stoneStickDeficit = max(0, stoneSticksNeed - sticksAvail)
            let stoneStickBatches = (stoneStickDeficit + 3) div 4
            let stonePlanksNeed = stoneStickBatches * 2
            let actualStoneLogBatches = min(stoneLogBatches,
              if pHave - stoneLogBatches * 4 < stonePlanksNeed:
                (stonePlanksNeed - max(0, pHave - stoneLogBatches * 4) + 3) div 4
              else: 0)
            for w in cobblePull: task.withdrawQueue.add w
            for w in woodPull: task.withdrawQueue.add w
            if actualStoneLogBatches > 0 and stoneLogItem != "":
              let targetPlank = stoneLogItem[0 ..< stoneLogItem.len - "_log".len] & "_planks"
              task.craftQueue.add (targetPlank, actualStoneLogBatches)
            if stoneStickBatches > 0:
              task.craftQueue.add ("stick", stoneStickBatches)
            task.craftQueue.add ("stone_pickaxe", canStoneNow)

    # 3. Grab emergency logs (16) + torches for deep underground runs so staircases stay lit
    #    and the bot can craft fresh stone pickaxes underground to conserve iron/diamond picks.
    if task.mineUnderground:
      var logsCarried = view.countCarried("*_log")
      if logsCarried < 16:
        for c in chests:
          if logsCarried >= 16: break
          for k, v in c.items:
            if k.endsWith("_log") and v > 0:
              let take = min(16 - logsCarried, v)
              task.withdrawQueue.add (c.pos, k, take)
              logsCarried += take
              break
      var torchHave = view.countCarried("torch")
      var queuedCoal = 0
      var queuedSticks = 0
      if torchHave < 64:
        for c in chests:
          if torchHave >= 64: break
          let avail = c.items.getOrDefault("torch")
          if avail > 0:
            let take = min(64 - torchHave, avail)
            task.withdrawQueue.add (c.pos, "torch", take)
            torchHave += take
      if torchHave < 8:
        # #118: chests without torches still fuel crafting — pull coal/charcoal
        # and sticks so the torch batch below actually triggers before descending.
        let carriedCoal = view.countCarried("charcoal") + view.countCarried("coal")
        let carriedSticks = view.countCarried("stick")
        if carriedCoal < 1 or carriedSticks < 1:
          var coalPull = if carriedCoal < 1: 2 else: 0
          var stickPull = if carriedSticks < 1: 2 else: 0
          for c in chests:
            if coalPull <= 0 and stickPull <= 0: break
            if coalPull > 0:
              let coalAvail = c.items.getOrDefault("coal")
              let charAvail = c.items.getOrDefault("charcoal")
              if coalAvail > 0:
                let take = min(coalPull, coalAvail)
                task.withdrawQueue.add (c.pos, "coal", take)
                coalPull -= take
              elif charAvail > 0:
                let take = min(coalPull, charAvail)
                task.withdrawQueue.add (c.pos, "charcoal", take)
                coalPull -= take
            if stickPull > 0:
              let avail = c.items.getOrDefault("stick")
              if avail > 0:
                let take = min(stickPull, avail)
                task.withdrawQueue.add (c.pos, "stick", take)
                stickPull -= take
          queuedCoal = 2 - coalPull
          queuedSticks = 2 - stickPull
      if torchHave < 64:
        let coalAvail = view.countCarried("charcoal") + view.countCarried("coal") + queuedCoal
        let sticksAvail = view.countCarried("stick") + queuedSticks +
          (if task.craftQueue.len > 0: 4 else: 0)
        let batches = min((64 - torchHave) div 4, min(coalAvail, sticksAvail))
        if batches > 0:
          task.craftQueue.add ("torch", batches)

    if task.mineUnderground and task.mineTargetY < 48 and view.y >= 56:
      var missing = MiningRecoveryReserve - view.countMiningRecoveryBlocks()
      for step in task.craftQueue:
        if step.item == "stone_pickaxe": missing += step.count * 3
      for entry in task.withdrawQueue:
        if entry.item in MiningRecoveryItems: missing -= entry.count
      for item in MiningRecoveryItems:
        if missing <= 0: break
        for chest in chests:
          var available = chest.items.getOrDefault(item)
          for entry in task.withdrawQueue:
            if entry.pos == chest.pos and entry.item == item: available -= entry.count
          let count = min(missing, available)
          if count > 0:
            task.withdrawQueue.add (chest.pos,item,count)
            missing -= count
          if missing <= 0: break
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.minePhase = mnWalkChest
      task.status = &"grabbing {w.item} from chest"
    elif task.craftQueue.len > 0:
      task.minePhase = mnFindTable
      task.status = &"finding a crafting table to craft {task.craftQueue[^1].item}"
    else:
      task.minePhase = mnScan
      task.status = &"scanning for {task.mineDropItem}"

  of mnWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.minePhase = mnWalkChest
    elif task.craftQueue.len > 0:
      task.minePhase = mnFindTable
      task.status = &"finding a crafting table to craft {task.craftQueue[^1].item}"
    else:
      task.minePhase = mnScan
      task.status = &"scanning for {task.mineDropItem}"

  of mnFindTable:
    var bestPos: Option[BlockPos]
    var bestDist = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5)
          if d < bestDist:
            bestDist = d
            bestPos = some(p)
    except CatchableError:
      discard
    if bestPos.isSome:
      let tp = bestPos.get()
      task.tablePos = some(tp)
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.minePhase = mnWalkTable
      task.status = &"walking to crafting table at {tp.x}, {tp.y}, {tp.z}"
    else:
      task.minePhase = mnCraftPick
      task.status = &"crafting {task.craftQueue[^1].item}"

  of mnCraftPick:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      task.tablePos = some(task.targetPos)
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= 9:
        task.tablePos = some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
        task.placeRetries = 0

  of mnScan:
    task.candidates.setLen(0)
    task.candidateIdx = 0
    let byNow = floor(view.y).int
    var bestDeepDist = 1e18
    var bestDeepPos: BlockPos = (0, 0, 0)
    var hasDeep = false
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          if p in task.skippedTrees: continue
          if task.mineUnderground and abs(p.y - byNow) > 3:
            # Don't waste time pacing on the surface trying to walk through solid rock to deep veins/cobwebs!
            # Record their depth and position so our staircase digs straight toward them.
            if p.y >= -58 and p.y <= 60:
              let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
              if d < bestDeepDist:
                bestDeepDist = d
                bestDeepPos = p
                hasDeep = true
            continue
          task.candidates.add p
    except CatchableError:
      discard
    if task.candidates.len == 0:
      if hasDeep:
        task.mineTargetY = clamp(bestDeepPos.y, -58, 60)
        task.targetPos = bestDeepPos
      inc task.mineScanIdx
      if task.mineScanIdx < task.mineBlocks.len:
        return
      let gained = max(task.mineGained, view.countCarried(task.mineDropItem) - task.mineStartCount)
      if gained >= task.targetCount or (gained > 0 and not task.mineUnderground):
        transitionToSurfaceReturn(task, view)
      elif task.mineUnderground:
        if floor(view.y).int > task.mineTargetY + 4:
          # First look for a player-labeled "Mine" sign nearby before picking/digging a shaft!
          if not task.mineSignChecked:
            task.mineSignChecked = true
            task.minePhase = mnFindMineSign
            task.status = &"checking for a labeled Mine sign for {task.mineDropItem}"
          else:
            task.minePhase = mnPickShaft
            task.status = &"picking a safe mine entrance to dig down to Y={task.mineTargetY} for {task.mineDropItem}"
        else:
          # Already at ore depth — immediately scan for nearest vein/library to steer straight toward it!
          task.mineWaypoints = @[(floor(view.x).int, floor(view.y).int, floor(view.z).int)]
          task.mineScanIdx = 0
          task.minePhase = mnBranchScan
          task.status = &"scanning at Y={floor(view.y).int} for {task.mineDropItem}"
      else:
        task.finished = true
        task.ok = false
        task.message = &"I couldn't find any safe exposed {task.mineDropItem} nearby."
    else:
      task.minePhase = mnInspect

  of mnInspect:
    if task.candidateIdx >= task.candidates.len:
      task.minePhase = mnScan
      return
    let target = task.candidates[task.candidateIdx]
    let blocks = parseRegionMap(reply)
    let miningObsidian = "obsidian" in task.mineBlocks
    let waterOnTop = blocks.getOrDefault((target.x, target.y + 1, target.z)) == "water"
    var safe = true
    var exposed = false
    for dx in -1..1:
      for dy in -1..1:
        for dz in -1..1:
          let p: BlockPos = (target.x + dx, target.y + dy, target.z + dz)
          let b = blocks.getOrDefault(p)
          if miningObsidian:
            # Water-cooled obsidian is safe; lava directly underneath cools immediately when water sits on top.
            if b == "lava" and not (waterOnTop and dx == 0 and dz == 0 and dy == -1):
              safe = false
            elif isBuildingBlock(b):
              safe = false
          elif isUnsafeFluid(b) or (isBuildingBlock(b) and "bookshelf" notin task.mineBlocks and "cobweb" notin task.mineBlocks):
            safe = false
          if abs(dx) + abs(dy) + abs(dz) == 1 and (isAirLike(b) or (miningObsidian and b == "water")):
            exposed = true
    let underFeet = target.x == floor(view.x).int and target.z == floor(view.z).int and target.y == floor(view.y).int - 1
    # Never dig straight up into a block at/above head height in the bot's own column:
    # gravel/sand/lava would drop straight onto the bot (#146).
    let overHead = target.x == floor(view.x).int and target.z == floor(view.z).int and target.y >= floor(view.y).int + 2
    if not safe or not exposed or underFeet or overHead or task.protectedDig(target, blocks.getOrDefault(target)):
      task.skippedTrees.add target
      inc task.candidateIdx
      if task.candidateIdx >= task.candidates.len:
        task.minePhase = mnScan
    else:
      task.targetPos = target
      task.nav = initNav(target.x.float64 + 0.5, target.y.float64, target.z.float64 + 0.5, 3.2)
      task.status = &"mining {task.mineDropItem}"
      task.minePhase = mnWalk

  of mnFindMineSign:
    task.readSignPage(reply)

  of mnReadMineSign:
    task.readMineSign(reply)

  of mnPickShaft:
    let blocks = parseRegionMap(reply)
    if task.mineSign.isSome:
      if not task.findSignedEntrance(view,blocks):
        task.blockedMine("No walkable staircase by the Mine sign.")
      return
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    var bestPos: BlockPos = (bx, by, bz)
    var bestDir = (1, 0)
    var bestScore = 1e18
    var found = false
    var relaxedPos: BlockPos = (bx, by, bz)
    var relaxedDir = (1, 0)
    var relaxedScore = 1e18
    var relaxedFound = false
    const dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    # Reuse an unsigned staircase outside the yard before looking for new ground.
    var existingMineFound = false
    var existingMinePos: BlockPos = (bx, by, bz)
    var existingMineDir = (1, 0)
    var existingMineScore = 1e18
    for ox in (bx - 6) .. (bx + 6):
      for oz in (bz - 6) .. (bz + 6):
        var gy = by - 1
        var hasSolid = false
        for y in countdown(by + 2, by - 2):
          let b = blocks.getOrDefault((ox, y, oz))
          if not isAirLike(b) and not isUnsafeFluid(b):
            gy = y
            hasSolid = true
            break
        if not hasSolid or abs((gy + 1) - by) > 2 or not task.reusableEntrance((ox,gy+1,oz)): continue
        for (ddx, ddz) in dirs:
          # Check if (ox, gy+1, oz) leads straight down >=2 already-carved descending steps
          # (open air at (s, -s) and (s, -s+1) with solid step floor at (s, -s-1) and zero water/lava).
          var carvedSteps = 0
          var hazard = false
          var hasTorchOrStone = false
          for s in 1 .. 3:
            let sx = ox + ddx * s
            let sy = gy + 1 - s
            let sz = oz + ddz * s
            let floorB = blocks.getOrDefault((sx, sy - 1, sz))
            let feetB = blocks.getOrDefault((sx, sy, sz))
            let headB = blocks.getOrDefault((sx, sy + 1, sz))
            if isUnsafeFluid(floorB) or isUnsafeFluid(feetB) or isUnsafeFluid(headB):
              hazard = true
              break
            if (not isAirLike(floorB)) and isAirLike(feetB) and isAirLike(headB):
              inc carvedSteps
              if floorB in ["stone", "cobblestone", "deepslate", "cobbled_deepslate", "andesite", "granite", "diorite"] or
                  floorB.endsWith("_stairs") or feetB in ["torch", "wall_torch"] or headB in ["torch", "wall_torch"]:
                hasTorchOrStone = true
            else:
              break
          if not hazard and carvedSteps >= 2:
            let entryPos: BlockPos = (ox, gy + 1, oz)
            var skipped = false
            for old in task.skippedTrees:
              if dist2(old.x.float64, old.z.float64, entryPos.x.float64, entryPos.z.float64) < 3.0:
                skipped = true
                break
            if skipped: continue
            let d = dist2(view.x, view.z, ox.float64 + 0.5, oz.float64 + 0.5)
            let sc = d - carvedSteps.float64 * 12.0 - (if hasTorchOrStone: 10.0 else: 0.0)
            if sc < existingMineScore:
              existingMineScore = sc
              existingMinePos = entryPos
              existingMineDir = (ddx, ddz)
              existingMineFound = true
    if existingMineFound:
      task.mineDirX = existingMineDir[0]
      task.mineDirZ = existingMineDir[1]
      task.mineSteps = 0
      task.mineTurns = 0
      task.mineBypassSteps = 0
      task.mineWaypoints = @[existingMinePos]
      task.nav = initNav(existingMinePos.x.float64 + 0.5, existingMinePos.y.float64, existingMinePos.z.float64 + 0.5, 1.0)
      task.minePhase = mnWalkShaft
      task.status = &"reusing existing mineshaft entrance at {existingMinePos.x}, {existingMinePos.y}, {existingMinePos.z}"
      return

    for ox in (bx - 6) .. (bx + 6):
      for oz in (bz - 6) .. (bz + 6):
        if task.inYard((ox, by, oz)): continue
        # Find solid ground at (ox, oz).
        var gy = by - 1
        var hasSolid = false
        for y in countdown(by + 2, by - 3):
          let b = blocks.getOrDefault((ox, y, oz))
          if not isAirLike(b):
            gy = y
            hasSolid = true
            break
        if not hasSolid: continue
        if abs((gy + 1) - by) > 2: continue
        let surf = blocks.getOrDefault((ox, gy, oz))
        if isUnsafeFluid(surf) or isBuildingBlock(surf) or
           surf in ["farmland", "wheat", "carrots", "potatoes", "beetroots", "sugar_cane", "dirt_path", "ice", "bedrock"]:
          continue
        # Require 3-block clearance from water/lava and 5-block clearance from buildings (strict),
        # with a swamp-safe fallback requiring 1-block water clearance and 3-block building clearance.
        var bad = false
        for old in task.skippedTrees:
          if dist2(old.x.float64, old.z.float64, ox.float64, oz.float64) < 8.0:
            bad = true
            break
        if bad: continue
        var strictBad = false
        var relaxedBad = false
        for dx in -6..6:
          if strictBad and relaxedBad: break
          for dz in -6..6:
            for dy in -2..3:
              let b = blocks.getOrDefault((ox + dx, gy + dy, oz + dz))
              if abs(dx) <= 3 and abs(dz) <= 3 and isUnsafeFluid(b):
                strictBad = true
              if abs(dx) <= 1 and abs(dz) <= 1 and dy in -1..2 and isUnsafeFluid(b):
                relaxedBad = true
              if isShaftBuildingHazard(b):
                # Never dig a mine shaft right in front of base buildings or crops (keep >=6-block buffer even in swamps).
                strictBad = true
                relaxedBad = true
        if strictBad and relaxedBad: continue
        let d = dist2(view.x, view.z, ox.float64 + 0.5, oz.float64 + 0.5)
        for (ddx, ddz) in dirs:
          var strictDirBad = strictBad
          var relaxedDirBad = relaxedBad
          for s in 1..6:
            for dy in -3..2:
              let b = blocks.getOrDefault((ox + ddx * s, gy + dy, oz + ddz * s))
              if isShaftBuildingHazard(b):
                strictDirBad = true
                relaxedDirBad = true
              elif isUnsafeFluid(b):
                strictDirBad = true
                if s <= 3 and dy in -2..1:
                  relaxedDirBad = true
            if strictDirBad and relaxedDirBad: break
          if strictDirBad and relaxedDirBad: continue
          var score = abs(d - 5.0) + abs(gy - (by - 1)).float64 * 2.0
          if task.targetPos != (0, 0, 0):
            # Prefer a staircase descending toward the known underground vein/cobweb target.
            let projX = (ox + ddx * 10).float64 + 0.5
            let projZ = (oz + ddz * 10).float64 + 0.5
            score += dist2(projX, projZ, task.targetPos.x.float64 + 0.5, task.targetPos.z.float64 + 0.5) * 0.25
          if not strictDirBad and score < bestScore:
            bestScore = score
            bestPos = (ox, gy + 1, oz)
            bestDir = (ddx, ddz)
            found = true
          elif not relaxedDirBad and score < relaxedScore:
            relaxedScore = score
            relaxedPos = (ox, gy + 1, oz)
            relaxedDir = (ddx, ddz)
            relaxedFound = true
    if not found and relaxedFound:
      found = true
      bestPos = relaxedPos
      bestDir = relaxedDir
    if not found:
      if task.mineShaftRetries < 6:
        # Probably standing inside a base building or next to a swamp/river — walk in an expanding
        # outward search (NOT a closed square that loops back to the start!) to find dry highland!
        const offsets = [(18, 0), (0, -22), (18, 18), (-36, 0), (0, 26), (24, -24)]
        let (ox, oz) = offsets[task.mineShaftRetries mod 6]
        inc task.mineShaftRetries
        task.mineWaypoints.setLen(0)
        task.nav = initNav((bx + ox).float64 + 0.5, -999.0, (bz + oz).float64 + 0.5, 2.5)
        task.minePhase = mnWalkShaft
        task.status = &"walking out past buildings/water to find dry ground ({task.mineShaftRetries}/6)"
        return
      task.finished = true
      task.ok = false
      task.message = &"Couldn't find a safe dry spot away from buildings and water to start a mine shaft for {task.mineDropItem}."
      return
    task.mineDirX = bestDir[0]
    task.mineDirZ = bestDir[1]
    task.mineSteps = 0
    task.mineTurns = 0
    task.mineBypassSteps = 0
    task.mineWaypoints = @[bestPos]
    task.nav = initNav(bestPos.x.float64 + 0.5, bestPos.y.float64, bestPos.z.float64 + 0.5, 1.0)
    task.minePhase = mnWalkShaft
    task.status = &"walking to mine entrance at {bestPos.x}, {bestPos.y}, {bestPos.z}"

  of mnShaftCheck:
    task.planMineShaft(view, reply)

  of mnShaftBridge:
    task.mineBridgePos = none(BlockPos)
    var ok = false
    try: ok = parseJson(reply){"ok"}.getBool()
    except CatchableError: discard
    if not ok:
      let desc = (not task.mineAscending) and floor(view.y).int > task.mineTargetY
      task.rotateMineDirSafely(desc or task.mineAscending, desc)
      if task.mineTurns >= 4:
        task.mineTurns = 0
        task.mineBypassSteps = 2
    task.minePhase = mnShaftCheck

  of mnShaftDropJunk:
    task.minePhase = mnShaftCheck

  of mnBranchScan:
    var bestOre: Option[BlockPos]
    var bestDist = 1e18
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        let maxDy = if "cobweb" in task.mineBlocks or "bookshelf" in task.mineBlocks: 24 else: 6
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          if p in task.skippedTrees or p.y < -58 or abs(p.y - by) > maxDy: continue
          if task.protectedDig(p, "stone"): continue
          if task.mineRampEndPos.isSome and not task.pastRampEnd(p): continue
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
          if d < bestDist:
            bestDist = d
            bestOre = some(p)
    except CatchableError:
      discard
    if bestOre.isSome:
      let ore = bestOre.get()
      task.targetPos = ore
      let dx = ore.x - bx
      let dz = ore.z - bz
      var newDx = 0
      var newDz = 0
      if abs(dx) >= abs(dz) and dx != 0:
        newDx = (if dx > 0: 1 else: -1)
      elif dz != 0:
        newDz = (if dz > 0: 1 else: -1)
      # Never reverse 180 degrees directly back into our own descending staircase.
      if (newDx, newDz) == (-task.mineLastDirX, -task.mineLastDirZ) and (newDx != 0 or newDz != 0):
        if newDx != 0:
          newDx = 0
          newDz = (if dz >= 0: 1 else: -1)
        else:
          newDz = 0
          newDx = (if dx >= 0: 1 else: -1)
      if newDx != 0 or newDz != 0:
        task.mineDirX = newDx
        task.mineDirZ = newDz
      task.mineTargetY = clamp(ore.y, -58, 60)
      task.status = &"tunneling toward {task.mineDropItem} vein at {ore.x}, {ore.y}, {ore.z}"
    else:
      inc task.mineScanIdx
      if task.mineScanIdx < task.mineBlocks.len:
        return
      task.mineScanIdx = 0
      task.targetPos = (0, 0, 0)
    task.minePhase = mnShaftCheck

  of mnFindChestOut:
    if not task.deliveryReady(view,kind,reply,task.miningOutput(view).item): return
    if task.targetChest.isSome:
      task.minePhase = mnWalkChestOut
    else:
      if task.mineDropItem == "surface":
        task.finished = true
        task.ok = floor(view.y).int >= 62
        task.message = if task.ok: "Made it back up to the surface." else: "Stopped climbing toward the surface."
        return
      task.finishMineDelivery(view)

  of mnDepositOut:
    let moved = (try: parseJson(reply){"moved"}.getInt except JsonParsingError: 0)
    if moved > 0:
      task.mineDeposited += moved
      task.mineDepositChest = task.targetChest
    # view.inventory on the transfer reply tick can still reflect pre-deposit counts; subtract moved.
    let remaining = max(0, task.miningOutput(view).count - moved)
    if remaining > 0 and task.alternateMineChest(view): return
    task.finishMineDelivery(view, moved)

  else:
    discard
