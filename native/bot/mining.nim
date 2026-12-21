## Survival surface, staircase-shaft, and branch-mining skill in Nim.
## Checks/fetches/crafts a pickaxe of the required vanilla harvest tier + torches from ordinary chests,
## mines exposed ore if visible, otherwise digs a safe lit 1x3 staircase to target ore depth
## (Y=16 for iron, Y=-54 for diamond), branch-mines veins while avoiding lava/water/void/buildings,
## climbs back up to the surface, and deposits gathered ore into an ordinary nearby chest.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[mine_light, mine_routes, nav, storage_sites, types, yard]

export mine_routes.transitionToSurfaceReturn

proc miningOutput(task: BotTask, view: ActorView): tuple[item:string,count:int] =
  ## Preserve the kit and pre-existing stock when delivering the requested ore.
  let gained = view.countCarried(task.mineDropItem) - task.mineStartCount
  if gained > 0 and task.mineDropItem != "surface":
    return (task.mineDropItem,min(64,gained))

proc resolveMineTarget*(raw: string): tuple[blocks: seq[string], dropItem: string,
    needsPick: bool, minTier: int, targetY: int, underground: bool] =
  ## Map a requested resource name to target block IDs, drop item, harvest tier, and ideal Y depth.
  var clean = raw.strip().toLowerAscii().replace(' ', '_')
  clean.removePrefix("minecraft:")
  case clean
  of "", "stone", "cobble", "cobblestone":
    (@["stone", "deepslate"], "cobblestone", true, 0, 52, true)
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

proc isLavaFluid(name: string): bool =
  ## Lava fluids that must never be exposed or stepped into while mining.
  name in ["lava", "flowing_lava"]

proc isWaterFluid(name: string): bool =
  ## Water fluids that cannot be mined and should be avoided while descending/branching.
  name in ["water", "flowing_water"]

proc isUnsafeFluid(name: string): bool =
  ## Fluids that must never be exposed or stepped into while mining.
  isLavaFluid(name) or isWaterFluid(name)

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

proc estimatedSlotsUsed(view: ActorView): int =
  ## Estimate Minecraft inventory slots occupied (tools take 1 slot each; stackables take ceil(count/64)).
  for e in view.inventory:
    if e.item.endsWith("_pickaxe") or e.item.endsWith("_axe") or e.item.endsWith("_shovel") or
        e.item.endsWith("_sword") or e.item.endsWith("_hoe") or e.item.endsWith("_helmet") or
        e.item.endsWith("_chestplate") or e.item.endsWith("_leggings") or e.item.endsWith("_boots") or
        e.item in ["bucket", "water_bucket", "lava_bucket", "flint_and_steel", "shears", "shield"]:
      result += e.count
    else:
      result += (e.count + 63) div 64

proc pickBridgeItem(view: ActorView): string =
  ## Pick a solid carried filler block to bridge across 1-block cave drops in a mine shaft.
  for item in ["cobblestone", "cobbled_deepslate", "dirt", "andesite", "diorite", "granite", "tuff"]:
    if view.countCarried(item) > 0: return item
  ""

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

proc finishMineDelivery(task: var BotTask, view: ActorView, movedNow = 0) =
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

proc handleMineReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active mining job.
  if task.acceptLightReply(view, kind, reply): return
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.minePhase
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

    # 3. Grab emergency logs (8) + torches for deep underground runs so staircases stay lit
    #    and the bot can craft fresh stone pickaxes underground to conserve iron/diamond picks.
    if task.mineUnderground:
      var logsCarried = view.countCarried("*_log")
      if logsCarried < 8:
        for c in chests:
          if logsCarried >= 8: break
          for k, v in c.items:
            if k.endsWith("_log") and v > 0:
              let take = min(8 - logsCarried, v)
              task.withdrawQueue.add (c.pos, k, take)
              logsCarried += take
              break
      var torchHave = view.countCarried("torch")
      if torchHave < 64:
        for c in chests:
          if torchHave >= 64: break
          let avail = c.items.getOrDefault("torch")
          if avail > 0:
            let take = min(64 - torchHave, avail)
            task.withdrawQueue.add (c.pos, "torch", take)
            torchHave += take
      if torchHave < 64:
        let coalAvail = view.countCarried("charcoal") + view.countCarried("coal")
        let sticksAvail = view.countCarried("stick") + (if task.craftQueue.len > 0: 4 else: 0)
        let batches = min((64 - torchHave) div 4, min(coalAvail, sticksAvail))
        if batches > 0:
          task.craftQueue.add ("torch", batches)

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
    if not safe or not exposed or underFeet or task.protectedDig(target, blocks.getOrDefault(target)):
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
    # 1. Reuse an existing carved descending staircase mineshaft nearby BEFORE digging a brand-new hole!
    # When anchored to a Mine sign, center the scan on the sign's own coordinates so approaching from
    # a hilltop/arch 2-3 blocks above the sign never hides the staircase beneath by-2 (#118).
    let
      scanX = if task.mineSign.isSome: task.mineSign.get().x else: bx
      scanY = if task.mineSign.isSome: task.mineSign.get().y else: by
      scanZ = if task.mineSign.isSome: task.mineSign.get().z else: bz
      yUp = if task.mineSign.isSome: 3 else: 2
      yDn = if task.mineSign.isSome: 4 else: 2
    var existingMineFound = false
    var existingMinePos: BlockPos = (bx, by, bz)
    var existingMineDir = (1, 0)
    var existingMineScore = 1e18
    for ox in (scanX - 6) .. (scanX + 6):
      for oz in (scanZ - 6) .. (scanZ + 6):
        var gy = scanY - 1
        var hasSolid = false
        for y in countdown(scanY + yUp, scanY - yDn):
          let b = blocks.getOrDefault((ox, y, oz))
          if not isAirLike(b) and not isUnsafeFluid(b):
            gy = y
            hasSolid = true
            break
        if not hasSolid or abs((gy + 1) - scanY) > yDn or not task.reusableEntrance((ox,gy+1,oz)): continue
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
            var sc = d - carvedSteps.float64 * 12.0 - (if hasTorchOrStone: 10.0 else: 0.0)
            if task.mineSign.isSome:
              # Prefer the supported middle of a broad stair over its broken outer lip.
              if isAirLike(blocks.getOrDefault((ox,gy-1,oz))): continue
              for side in [-1,1]:
                if not isAirLike(blocks.getOrDefault((ox+side*ddz,gy,oz+side*ddx))):
                  sc -= 5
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
      if task.mineSign.isSome: task.nav.radius = 0.18 # Clear the 0.30 trailing edge.
      task.minePhase = mnWalkShaft
      task.status = &"reusing existing mineshaft entrance at {existingMinePos.x}, {existingMinePos.y}, {existingMinePos.z}"
      return

    for ox in (bx - 6) .. (bx + 6):
      for oz in (bz - 6) .. (bz + 6):
        if task.mineSign.isSome or task.inYard((ox, by, oz)): continue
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
      if task.mineSign.isSome:
        task.blockedMine("No walkable staircase by the Mine sign.")
        return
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
    let blocks = parseRegionMap(reply)
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    # Universal anti-drowning reflex (both descending and ascending!): if submerged underwater,
    # immediately switch to ascent and check the column straight above our head for ANY breathable air
    # (including cave_air!). Swim straight up through open water, punch 1-2 thin ceiling blocks while
    # standing on the floor (5x faster than floating), or carve an overhead 1-block dry air-bubble alcove!
    if view.headInWater:
      task.mineAscending = true
      task.mineBypassSteps = 0
      var roofBlocks: seq[BlockPos]
      var foundAirAbove = false
      var blockedByDeepRock = false
      for dy in 2..8:
        let upPos: BlockPos = (bx, by + dy, bz)
        let ub = blocks.getOrDefault(upPos)
        if isAirLike(ub):
          foundAirAbove = true
          break
        elif isWaterFluid(ub):
          continue
        elif task.protectedDig(upPos,ub) or isLavaFluid(ub):
          blockedByDeepRock = true
          break
        else:
          if roofBlocks.len < 2:
            roofBlocks.add upPos
          else:
            blockedByDeepRock = true
            break
      if foundAirAbove and not blockedByDeepRock:
        task.clearCells.setLen(0)
        task.clearIdx = 0
        task.chopTicks = 0
        for selfPos in [(bx, by + 1, bz), (bx, by, bz)]:
          let sb = blocks.getOrDefault(selfPos)
          if not isAirLike(sb) and not isWaterFluid(sb) and not task.protectedDig(selfPos,sb):
            task.clearCells.add selfPos
        for rp in roofBlocks:
          if rp notin task.clearCells:
            task.clearCells.add rp
        if task.clearCells.len == 0:
          let surfY = by + 4
          task.mineNextPos = (bx, surfY, bz)
          task.nav = initNav(bx.float64 + 0.5, surfY.float64, bz.float64 + 0.5, 0.8)
          task.minePhase = mnShaftStep
          task.status = &"swimming straight up to breathe (from Y={by})"
          return
        else:
          task.mineNextPos = (bx, by + 2, bz)
          task.minePhase = mnShaftDig
          task.status = &"punching straight up through ceiling for air (Y={by})"
          return
      else:
        # Deep inside a flooded aquifer with solid ceiling rock: breaking `(bx, by+2, bz)` when its
        # top & cardinal neighbors are solid rock traps an instant dry air bubble (water cannot flow up!).
        let ceilPos: BlockPos = (bx, by + 2, bz)
        let cb = blocks.getOrDefault(ceilPos)
        if not isAirLike(cb) and not isWaterFluid(cb) and cb != "bedrock" and not isLavaFluid(cb):
          var bubbleSafe = not task.protectedDig(ceilPos,cb)
          for (ddx, ddy, ddz) in [(0, 1, 0), (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1)]:
            if isUnsafeFluid(blocks.getOrDefault((ceilPos.x + ddx, ceilPos.y + ddy, ceilPos.z + ddz))):
              bubbleSafe = false
              break
          if bubbleSafe:
            task.clearCells = @[ceilPos]
            task.clearIdx = 0
            task.chopTicks = 0
            task.mineNextPos = ceilPos
            task.minePhase = mnShaftDig
            task.status = &"carving overhead air pocket to breathe (Y={by})"
            return
    if task.mineAscending:
      # Stop ascending once we reach dry surface elevation (by >= 64) OR open surface water (by >= 61,
      # head above water) with open sky (not cave_air) above so we swim to shore instead of digging in a swamp.
      var openSky = ((not view.inWater) and by >= 64) or (view.inWater and (not view.headInWater) and by >= 61)
      if openSky:
        for dy in 1..8:
          let ab = blocks.getOrDefault((bx, by + dy, bz))
          if ab == "cave_air" or not isAirLike(ab):
            openSky = false
            break
      if openSky:
        task.mineAscending = false
        task.mineWaypoints.setLen(0)
        if task.mineDropItem == "surface":
          task.finished = true
          task.ok = true
          task.message = "Made it back up to the surface."
          return
        task.minePhase = mnFindChestOut
        task.status = &"back on surface — finding chest for {task.mineDropItem}"
        return
    let previous = (task.mineLastDirX, task.mineLastDirZ)
    if previous != (0, 0) and previous != (task.mineDirX, task.mineDirZ):
      if previous == (-task.mineDirX, -task.mineDirZ) and not task.mineBranchReturning:
        transitionToSurfaceReturn(task, view, "backtracking instead of undermining the exit")
        return
      if task.mineAscending or by > task.mineTargetY:
        task.mineBypassSteps = max(2, task.mineBypassSteps)
    # #132: Verify return route continuity, headroom, hazards, and supplies before advancing underground.
    if not task.mineAscending and task.mineDropItem != "surface":
      if by >= 56 and task.mineTargetY < 48 and task.mineWaypoints.len <= 1 and task.mineSign.isSome:
        let sup = checkMiningReturnSupplies(view, task.mineMinTier, true)
        if not sup.ok:
          task.blockedMine(sup.reason)
          return
      if task.mineWaypoints.len >= 2:
        let lastWp = task.mineWaypoints[^1]
        if abs(by - lastWp.y) > 2 or abs(bx - lastWp.x) > 4 or abs(bz - lastWp.z) > 4:
          transitionToSurfaceReturn(task, view,
            &"displaced off recorded return route ({lastWp.x},{lastWp.y},{lastWp.z}) to ({bx},{by},{bz})")
          return
        if abs(bx - lastWp.x) + abs(bz - lastWp.z) == 1 and abs(by - lastWp.y) <= 1 and
            (lastWp.x, lastWp.y - 1, lastWp.z) in blocks:
          let chk = verifyReturnStepWalkable(blocks, (bx, by, bz), lastWp)
          if not chk.ok:
            transitionToSurfaceReturn(task, view, chk.reason)
            return
    template mineTread(b: string): bool =
      ground(b) or b in ["gravel", "sand", "red_sand"]
    template rigidRockTread(b: string): bool =
      b in ["stone", "cobblestone", "andesite", "diorite", "granite",
        "deepslate", "cobbled_deepslate", "stone_bricks", "tuff"] or b.endsWith("_stairs")
    template hasOpenStep(dx, dz: int): bool =
      let np: BlockPos = (bx + dx, by - 1, bz + dz)
      let fl = blocks.getOrDefault((bx + dx, by - 2, bz + dz))
      let sf = blocks.getOrDefault((bx + dx, by - 3, bz + dz))
      (np notin task.mineWaypoints) and
        isAirLike(blocks.getOrDefault((bx + dx, by - 1, bz + dz))) and
        isAirLike(blocks.getOrDefault((bx + dx, by, bz + dz))) and
        isAirLike(blocks.getOrDefault((bx + dx, by + 1, bz + dz))) and
        ((mineTread(fl) and mineTread(sf)) or (rigidRockTread(fl) and not isUnsafeFluid(sf)))
    var openStepDown = false
    if (not task.mineAscending) and task.mineSign.isSome and task.mineBypassSteps <= 0 and by > -50:
      if hasOpenStep(task.mineDirX, task.mineDirZ):
        openStepDown = true
      elif not isAirLike(blocks.getOrDefault((bx + task.mineDirX, by, bz + task.mineDirZ))) and
          (by <= task.mineTargetY or not task.canContinueSignedRamp(blocks, (bx, by, bz),
            (bx + task.mineDirX, by - 1, bz + task.mineDirZ))):
        for (tx, tz) in [(task.mineDirZ, -task.mineDirX), (-task.mineDirZ, task.mineDirX)]:
          if hasOpenStep(tx, tz):
            task.mineDirX = tx
            task.mineDirZ = tz
            openStepDown = true
            break
    let descending = (not task.mineAscending) and (by > task.mineTargetY or openStepDown) and task.mineBypassSteps <= 0
    let ascendingStep = task.mineAscending and task.mineBypassSteps <= 0
    let steppingUp = (not task.mineAscending) and task.mineSign.isNone and by < task.mineTargetY - 1 and task.mineBypassSteps <= 0 and task.mineSteps > 4
    let nx = bx + task.mineDirX
    let ny = if ascendingStep or steppingUp: by + 1 elif descending: by - 1 else: by
    let nz = bz + task.mineDirZ

    if descending and task.mineSign.isSome and insideRamp(task.mineSign.get(),(nx,ny,nz)) and
        task.mineRampEndPos.isNone:
      # A sign beside the tread is a hazard for cutting, not for walking.
      # Never turn aside, bridge or clear a cell within the marked flight.
      let floorBlock = blocks.getOrDefault((nx,ny-1,nz))
      let subFloor = blocks.getOrDefault((nx,ny-2,nz))
      let hasSupport = mineTread(subFloor) or (rigidRockTread(floorBlock) and not isUnsafeFluid(subFloor))
      if not (mineTread(floorBlock) or floorBlock.endsWith("_stairs") or floorBlock.endsWith("_planks")) or
          not hasSupport:
        task.transitionToSurfaceReturn(view,"Unsupported marked stair. Returning without digging.")
        return
      var blockedCell = false
      for h in ny..ny+2:
        let cell = blocks.getOrDefault((nx,h,nz))
        if (nx,h,nz) == task.mineSign.get() and cell.endsWith("_sign"): continue
        if not isAirLike(cell):
          blockedCell = true
          break
      if blockedCell:
        if task.canContinueSignedRamp(blocks, (bx, by, bz), (nx, ny, nz)):
          # Player's open signed flight ended cleanly at natural underground rock below base depth (#118):
          # lock all prior steps at/above (bx, by, bz) and continue the structured lit staircase cleanly.
          task.mineRampEndPos = some((bx, by, bz))
          task.mineRampDir = (task.mineDirX, task.mineDirZ)
        else:
          task.transitionToSurfaceReturn(view,"End of open marked stairs. Returning without digging.")
          return
      else:
        task.mineNextPos = (nx,ny,nz)
        task.nav = initNav(nx.float64+0.5,ny.float64,nz.float64+0.5,0.4)
        task.nav.radius = 0.18
        task.minePhase = mnShaftStep
        task.status = &"walking the signed mine stairs to {nx},{ny},{nz}"
        return
    elif (not task.mineAscending) and (not descending) and task.mineSign.isSome and
        insideRamp(task.mineSign.get(), (nx, ny, nz)) and task.mineRampEndPos.isNone:
      # Handle open flat landings (e.g. a 1-block landing between flights or a bottom mine chamber)
      # and clean natural-rock end walls below target depth without digging or aborting on ramp walls (#118).
      let floorBlock = blocks.getOrDefault((nx, ny - 1, nz))
      let subFloor = blocks.getOrDefault((nx, ny - 2, nz))
      let flatOpen = isAirLike(blocks.getOrDefault((nx, ny, nz))) and
        isAirLike(blocks.getOrDefault((nx, ny + 1, nz))) and
        ((mineTread(floorBlock) and mineTread(subFloor)) or
          (rigidRockTread(floorBlock) and not isUnsafeFluid(subFloor)))
      if flatOpen:
        task.mineNextPos = (nx, ny, nz)
        task.nav = initNav(nx.float64 + 0.5, ny.float64, nz.float64 + 0.5, 0.4)
        task.nav.radius = 0.18
        task.minePhase = mnShaftStep
        task.status = &"walking the signed mine landing to {nx},{ny},{nz}"
        return
      elif task.canContinueSignedRamp(blocks, (bx, by, bz), (nx, ny, nz)):
        task.mineRampEndPos = some((bx, by, bz))
        task.mineRampDir = (task.mineDirX, task.mineDirZ)

    # Safety check: require the full 3x5x3 shell around the next step to be completely free of
    # water/lava (prevents flooding from diagonals/ceilings!) and free of player buildings.
    # While ascending, route horizontally around overhead aquifers BEFORE ever carving into wet rock
    # (prevents drowning inside flooded underground caves!). Only ignore water when already submerged
    # or after horizontal aquifer-bypass retries are exhausted.
    # Near the surface (by >= 52), NEVER voluntarily break into an overhead lake/swamp/river unless already
    # submerged — keep routing horizontally to dry land! Deep underground (< 52), allow cutting through
    # non-lava water after horizontal bypass retries are exhausted.
    let escapeFlood = task.mineAscending and (view.inWater or view.headInWater or (by < 52 and task.mineShaftRetries >= 16))
    var hazard = (not task.mineAscending and ny < -58) or
      (descending and task.mineLastDirX == -task.mineDirX and task.mineLastDirZ == -task.mineDirZ)
    for dx in -1..1:
      if hazard: break
      for dz in -1..1:
        for dy in -1..3:
          if not descending and not task.mineAscending and not steppingUp and dy == 3:
            continue
          let p: BlockPos = (nx + dx, ny + dy, nz + dz)
          let b = blocks.getOrDefault(p)
          let fluidDanger =
            if escapeFlood: isLavaFluid(b)
            elif task.mineAscending and dy < 0: isLavaFluid(b)
            else: isUnsafeFluid(b)
          if fluidDanger or (dx == 0 and dz == 0 and dy in 0..2 and b == "bedrock"):
            hazard = true
            break
          if dy >= 0 and p != (bx, by, bz) and isShaftBuildingHazard(b):
            # A retaining wall or step on the player's own protected ramp behind us is never dug
            # (protectedTravel locks it); only treat masonry/structures ahead of the ramp end as hazards.
            let ownRampWall = task.mineRampEndPos.isSome and task.mineSign.isSome and
              insideRamp(task.mineSign.get(), p) and not task.pastRampEnd(p)
            if not ownRampWall:
              hazard = true
              break
    # Near the surface during ascent, also scan 4..7 blocks overhead so we sidestep horizontally
    # BEFORE breaking up through a base building floor, road, farm yard, or swamp/river/ocean lakebed!
    if not hazard and task.mineAscending and by >= 50:
      for dx in -2..2:
        if hazard: break
        for dz in -2..2:
          if hazard: break
          for dy in 4..7:
            let b = blocks.getOrDefault((nx + dx, ny + dy, nz + dz))
            if isShaftBuildingHazard(b) or (not escapeFlood and abs(dx) <= 1 and abs(dz) <= 1 and isUnsafeFluid(b)):
              hazard = true
              break
    if hazard:
      if task.targetPos != (0, 0, 0) and
          dist3(view.x, view.y, view.z, task.targetPos.x.float64 + 0.5, task.targetPos.y.float64 + 0.5, task.targetPos.z.float64 + 0.5) <= 8.0:
        # Don't keep oscillating toward a vein immediately behind lava/water — skip AND clear it!
        if task.targetPos notin task.skippedTrees:
          task.skippedTrees.add task.targetPos
        task.targetPos = (0, 0, 0)
        task.status = &"avoiding fluid hazard — branch-mining at Y={by} ({task.mineGained}/{task.targetCount})"
      let oldX = task.mineDirX
      task.mineDirX = -task.mineDirZ
      task.mineDirZ = oldX
      inc task.mineTurns
      if task.mineTurns >= 4:
        if task.mineAscending:
          if (not view.inWater) and (not view.headInWater) and by < 64 and task.mineShaftRetries < 24:
            # Overhead aquifer blocking ascent: bypass horizontally 8 blocks through dry rock first!
            inc task.mineShaftRetries
            task.mineBypassSteps = 8
            task.mineTurns = 0
            task.status = &"routing horizontally around overhead aquifer at Y={by}"
            return
          if (view.inWater or view.headInWater) and task.mineTurns < 8 and by < 64:
            # Already submerged; keep carving upward out of water while avoiding lava/bedrock.
            return
          task.mineTurns = 0
          task.mineAscending = false
          task.minePhase = mnFindChestOut
        elif by <= -45 and task.mineShaftRetries < 16:
          # Deep underground surrounded by a Y=-55 lava lake: step up 2 blocks over the lava roof and continue!
          inc task.mineShaftRetries
          task.mineTargetY = min(-46, by + 2)
          task.mineBypassSteps = 0
          task.mineTurns = 0
          task.status = &"climbing over deep lava pocket at Y={by}"
        elif by < 55 and task.mineShaftRetries < 20:
          # Already underground: bypass horizontally around an aquifer/lava pocket and retry descent.
          inc task.mineShaftRetries
          task.mineBypassSteps = 8
          task.mineTurns = 0
          task.status = &"routing horizontally around underground fluids at Y={by}"
        elif by >= 55 and task.mineShaftRetries < 6:
          # Still on the surface near buildings/ponds: walk outward in an expanding search for dry ground!
          const offsets = [(20, 0), (0, -22), (20, 18), (-38, 0), (0, 26), (24, -24)]
          let (ox, oz) = offsets[task.mineShaftRetries mod 6]
          inc task.mineShaftRetries
          task.skippedTrees.add (bx, by, bz)
          task.mineWaypoints.setLen(0)
          task.mineTurns = 0
          task.mineBypassSteps = 0
          task.nav = initNav((bx + ox).float64 + 0.5, -999.0, (bz + oz).float64 + 0.5, 2.5)
          task.minePhase = mnWalkShaft
          task.status = &"walking out to a clear dry mine spot ({task.mineShaftRetries}/6)"
        else:
          transitionToSurfaceReturn(task, view, &"hit fluids/hazards underground — climbing back up")
      return

    # Check if the floor we would step onto is air/void (cave drop-off or ascending step).
    let floorPos: BlockPos = (nx, ny - 1, nz)
    let floorBlock = blocks.getOrDefault(floorPos)
    if isAirLike(floorBlock):
      if pickBridgeItem(view) != "":
        task.mineBridgePos = some(floorPos)
        task.minePhase = mnShaftBridge
        return
      else:
        let oldX = task.mineDirX
        task.mineDirX = -task.mineDirZ
        task.mineDirZ = oldX
        inc task.mineTurns
        if task.mineTurns >= 4:
          if task.mineAscending:
            task.mineAscending = false
            task.minePhase = mnFindChestOut
          else:
            transitionToSurfaceReturn(task, view, "hit a cave drop with no bridge blocks — climbing back up")
        return

    # Collect blocks to clear:
    # - Ascending: clear ceiling above current head (bx, by+2, bz) + (nx, ny..ny+2, nz) so stepping UP is smooth.
    # - Descending: open 4 blocks vertically (by+2 down to ny) so climbing back up NEVER head-bonks.
    # - Horizontal branch: 2 high (by+1 down to by).
    task.clearCells.setLen(0)
    task.clearIdx = 0
    # Immediately clear fallen gravel/sand at our own head/feet before anything else so we never suffocate.
    # Never add water to clearCells (water cannot be mined).
    for selfPos in [(bx, by + 1, bz), (bx, by, bz)]:
      let sb = blocks.getOrDefault(selfPos)
      if not isAirLike(sb) and not isWaterFluid(sb):
        task.clearCells.add selfPos
    if ascendingStep or steppingUp:
      let headAbove: BlockPos = (bx, by + 2, bz)
      let hb = blocks.getOrDefault(headAbove)
      if not isAirLike(hb) and not isWaterFluid(hb):
        task.clearCells.add headAbove
      for y in countdown(ny + 2, ny):
        let p: BlockPos = (nx, y, nz)
        let pb = blocks.getOrDefault(p)
        if not isAirLike(pb) and not isWaterFluid(pb) and p notin task.clearCells:
          task.clearCells.add p
    else:
      let topClear = if descending: by + 2 else: by + 1
      for y in countdown(topClear, ny):
        let p: BlockPos = (nx, y, nz)
        let b = blocks.getOrDefault(p)
        if not isAirLike(b) and not isWaterFluid(b) and p notin task.clearCells:
          task.clearCells.add p
    # Mine connected reachable ore clusters adjacent to the carved step (bounded BFS up to 12 blocks),
    # NEVER mining the staircase floor block we just stepped off (bx, by - 1, bz) or ore above our pickaxe tier!
    let hasTier1 = view.findPickaxeOfTier(1) >= 0
    let hasTier2 = view.findPickaxeOfTier(2) >= 0
    template isCollectibleOre(b: string): bool =
      (b in task.mineBlocks and b notin ["stone", "deepslate"]) or
        (b in ["coal_ore", "deepslate_coal_ore"]) or
        (hasTier1 and b in ["iron_ore", "deepslate_iron_ore", "lapis_ore", "deepslate_lapis_ore"]) or
        (hasTier2 and b in ["diamond_ore", "deepslate_diamond_ore", "redstone_ore", "deepslate_redstone_ore"])
    if not task.mineAscending:
      var veinQueue: seq[BlockPos]
      # Seed unoccluded overhead & wall-adjacent ore right beside our current cell (bx,by,bz) first
      # so ceiling veins like (-105,0,36) from (-105,-2,36) aren't skipped behind the ceiling edge (#118).
      for (dx, dy, dz) in [(0,2,0), (1,0,0), (-1,0,0), (0,0,1), (0,0,-1), (1,1,0), (-1,1,0), (0,1,1), (0,1,-1)]:
        let p: BlockPos = (bx + dx, by + dy, bz + dz)
        if p == (bx, by - 1, bz) or p.y < min(by, ny): continue
        let b = blocks.getOrDefault(p)
        if (b in task.mineBlocks or isCollectibleOre(b)) and p notin task.clearCells and p notin veinQueue and
            not task.protectedDig(p, b):
          veinQueue.add p
      for (dx, dy, dz) in [(1,0,0), (-1,0,0), (0,0,1), (0,0,-1), (1,1,0), (-1,1,0), (0,1,1), (0,1,-1), (0,2,0)]:
        let p: BlockPos = (nx + dx, ny + dy, nz + dz)
        if p == (bx, by - 1, bz) or p.y < ny or
            (descending and dx == -task.mineDirX and dz == -task.mineDirZ and dy == 0):
          continue
        let b = blocks.getOrDefault(p)
        if (b in task.mineBlocks or isCollectibleOre(b)) and p notin task.clearCells and p notin veinQueue and
            not task.protectedDig(p, b):
          veinQueue.add p
      var qIdx = 0
      var extraAdded = 0
      while qIdx < veinQueue.len and extraAdded < 12:
        let p = veinQueue[qIdx]
        inc qIdx
        if p in task.clearCells or p == (bx, by - 1, bz) or p.y < ny: continue
        if dist3(view.x, view.y + EyeHeight, view.z,
            p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5) > 4.1:
          continue
        var oreSafe = true
        for ox in -1..1:
          for oy in -1..1:
            for oz in -1..1:
              if isUnsafeFluid(blocks.getOrDefault((p.x + ox, p.y + oy, p.z + oz))):
                oreSafe = false
        if not oreSafe: continue
        task.clearCells.add p
        inc extraAdded
        if isCollectibleOre(blocks.getOrDefault(p)):
          for (ndx, ndy, ndz) in [(1,0,0), (-1,0,0), (0,0,1), (0,0,-1), (0,1,0)]:
            let np: BlockPos = (p.x + ndx, p.y + ndy, p.z + ndz)
            let nb = blocks.getOrDefault(np)
            if np != (bx, by - 1, bz) and np.y >= ny and np notin task.clearCells and np notin veinQueue and
                isCollectibleOre(nb) and not task.protectedDig(np, nb):
              veinQueue.add np

    for p in task.clearCells:
      if task.protectedDig(p,blocks.getOrDefault(p)):
        task.clearCells.setLen(0)
        if not task.mineAscending and task.mineRampEndPos.isSome and not task.inYard(p) and task.mineTurns < 3:
          let (rdx, rdz) = task.mineRampDir
          let cur = (task.mineDirX, task.mineDirZ)
          let rev = (-task.mineLastDirX, -task.mineLastDirZ)
          var turned = false
          for cand in [(rdx, rdz), (-task.mineDirZ, task.mineDirX), (task.mineDirZ, -task.mineDirX)]:
            if cand != (0, 0) and cand != cur and cand != rev:
              task.mineDirX = cand[0]
              task.mineDirZ = cand[1]
              turned = true
              break
          if turned:
            task.targetPos = (0, 0, 0)
            inc task.mineTurns
            task.status = &"turning away from protected ramp at Y={by}"
            return
        task.transitionToSurfaceReturn(view,"protected block in proposed shaft")
        return
    task.mineNextPos = (nx, ny, nz)
    if task.clearCells.len > 0:
      task.mineEmptySteps = 0
      task.chopTicks = 0
      task.minePhase = mnShaftDig
      task.status = if task.mineAscending: &"digging staircase back up to surface (at Y={by})"
        elif descending: &"digging staircase down to Y={task.mineTargetY} (at Y={by}) for {task.mineDropItem}"
        elif task.targetPos != (0, 0, 0): &"tunneling to {task.mineDropItem} at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z} ({task.mineGained}/{task.targetCount})"
        else: &"branch-mining at Y={by} for {task.mineDropItem} ({task.mineGained}/{task.targetCount})"
    else:
      if not task.mineAscending:
        inc task.mineEmptySteps
        if task.mineEmptySteps >= 16:
          # Pacing in circles inside an already-carved lava-rimmed pocket resets `mineTurns` on every
          # open-air step. Break out by stepping up 3 blocks over deep lava (or rotating cleanly)!
          task.mineEmptySteps = 0
          task.targetPos = (0, 0, 0)
          if by <= -45:
            task.mineTargetY = min(-44, by + 3)
            task.mineBypassSteps = 0
            task.status = &"climbing over deep lava pocket at Y={by} into fresh rock"
          else:
            let oldX = task.mineDirX
            task.mineDirX = -task.mineDirZ
            task.mineDirZ = oldX
            task.status = &"re-routing out of open pocket at Y={by}"
          return
      task.nav = initNav(nx.float64 + 0.5, ny.float64, nz.float64 + 0.5, 0.35)
      task.minePhase = mnShaftStep

  of mnShaftBridge:
    task.mineBridgePos = none(BlockPos)
    var ok = false
    try: ok = parseJson(reply){"ok"}.getBool()
    except CatchableError: discard
    if not ok:
      let oldX = task.mineDirX
      task.mineDirX = -task.mineDirZ
      task.mineDirZ = oldX
      inc task.mineTurns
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
    if moved > 0 and remaining > 0 and task.placeRetries < 8:
      inc task.placeRetries
      task.minePhase = mnFindChestOut
      return
    task.finishMineDelivery(view, moved)

  else:
    discard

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
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: task.signPattern(), radius: 48))

  of mnReadMineSign:
    if task.candidateIdx >= task.candidates.len:
      task.minePhase = mnPickShaft
      return
    let sp = task.candidates[task.candidateIdx]
    let req = %*{"x": sp.x, "y": sp.y, "z": sp.z}
    outQuery = some(BotQueryReq(kind: "inspect", payload: $req, radius: 0))

  of mnPickShaft:
    let
      cx = if task.mineSign.isSome: task.mineSign.get().x else: floor(view.x).int
      cy = if task.mineSign.isSome: task.mineSign.get().y else: floor(view.y).int
      cz = if task.mineSign.isSome: task.mineSign.get().z else: floor(view.z).int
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
    if stepNav(view, task.nav, input, outQuery):
      if task.mineSign.isSome and not task.onLanding(view,task.mineNextPos.y.float64):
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
      let oldX = task.mineDirX
      task.mineDirX = -task.mineDirZ
      task.mineDirZ = oldX
      inc task.mineTurns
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
      task.finishMineDelivery(view)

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
