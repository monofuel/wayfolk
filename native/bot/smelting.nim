## Survival furnace smelting skill in Nim.
## Scans ordinary loaded chests (no permissions), gathers trees automatically if
## smelting charcoal without enough logs, locates a nearby furnace, loads input
## (slot 0) and fuel (slot 1), and collects finished output (slot 2).

import
  std/[algorithm, json, math, options, strformat, strutils, tables, times],
  ./[job_store, nav, storage_sites, types]

proc normalizeSmeltTarget(raw: string): string =
  ## Normalize a requested smelt output name.
  result = raw.strip().toLowerAscii().replace(' ', '_')
  result.removePrefix("minecraft:")
  case result
  of "iron", "iron_ingots", "raw_iron", "iron_ore", "deepslate_iron_ore": result = "iron_ingot"
  of "gold", "gold_ingots", "raw_gold", "gold_ore", "deepslate_gold_ore": result = "gold_ingot"
  of "copper", "copper_ingots", "raw_copper", "copper_ore", "deepslate_copper_ore": result = "copper_ingot"
  of "sand", "red_sand": result = "glass"
  of "cobblestone", "cobble": result = "stone"
  of "clay_ball", "bricks": result = "brick"
  of "steak", "beef", "raw_beef": result = "cooked_beef"
  of "pork", "porkchop", "raw_porkchop": result = "cooked_porkchop"
  of "chicken", "raw_chicken": result = "cooked_chicken"
  of "mutton", "raw_mutton": result = "cooked_mutton"
  of "cod", "raw_cod": result = "cooked_cod"
  of "salmon", "raw_salmon": result = "cooked_salmon"
  of "kelp": result = "dried_kelp"
  of "cactus": result = "green_dye"
  of "potato", "potatoes": result = "baked_potato"
  of "netherite_scrap", "scrap", "ancient_debris": result = "netherite_scrap"
  else: discard

proc pickStockItem(have: Table[string, int], chests: seq[ChestInfo], candidates: openArray[string]): string =
  ## Return the first candidate item with any carried or chest stock (or first candidate as default).
  for item in candidates:
    var total = have.getOrDefault(item)
    for c in chests:
      total += c.items.getOrDefault(item)
    if total > 0:
      return item
  if candidates.len > 0: candidates[0] else: ""

proc pickBestLogItem(have: Table[string, int], chests: seq[ChestInfo]): string =
  ## Find whichever log species has the highest combined carried + chest stock.
  var totals: Table[string, int]
  for k, v in have:
    if k.endsWith("_log"):
      totals[k] = totals.getOrDefault(k) + v
  for c in chests:
    for k, v in c.items:
      if k.endsWith("_log"):
        totals[k] = totals.getOrDefault(k) + v
  var best = ""
  var bestCount = 0
  for k, v in totals:
    if v > bestCount:
      best = k
      bestCount = v
  best

proc pickBestPlanksItem(have: Table[string, int], chests: seq[ChestInfo]): string =
  ## Find whichever planks species has the highest combined carried + chest stock.
  var totals: Table[string, int]
  for k, v in have:
    if k.endsWith("_planks"):
      totals[k] = totals.getOrDefault(k) + v
  for c in chests:
    for k, v in c.items:
      if k.endsWith("_planks"):
        totals[k] = totals.getOrDefault(k) + v
  var best = ""
  var bestCount = 0
  for k, v in totals:
    if v > bestCount:
      best = k
      bestCount = v
  best

proc inputForSmelt(output: string, have: Table[string, int], chests: seq[ChestInfo]): string =
  ## Map a requested smelted output item to the furnace input item available in stock.
  case output
  of "charcoal":
    let log = pickBestLogItem(have, chests)
    if log != "": log else: "oak_log"
  of "iron_ingot": pickStockItem(have, chests, ["raw_iron", "iron_ore", "deepslate_iron_ore"])
  of "gold_ingot": pickStockItem(have, chests, ["raw_gold", "gold_ore", "deepslate_gold_ore"])
  of "copper_ingot": pickStockItem(have, chests, ["raw_copper", "copper_ore", "deepslate_copper_ore"])
  of "glass": "sand"
  of "stone": "cobblestone"
  of "smooth_stone": "stone"
  of "brick": "clay_ball"
  of "cooked_beef": "beef"
  of "cooked_porkchop": "porkchop"
  of "cooked_mutton": "mutton"
  of "cooked_chicken": "chicken"
  of "cooked_cod": "cod"
  of "cooked_salmon": "salmon"
  of "dried_kelp": "kelp"
  of "baked_potato": "potato"
  of "green_dye": "cactus"
  of "netherite_scrap": "ancient_debris"
  else: ""

proc startSmelting*(task: var BotTask, view: ActorView, item: string, count = 8, recipient = "") =
  ## Start a survival smelting task using ordinary chests and a nearby furnace.
  let clean = normalizeSmeltTarget(item)
  task = BotTask(
    kind: tkSmelt,
    status: &"checking supplies to smelt {count} {clean}",
    startedTick: view.tick,
    deadlineTick: view.tick + 4800,
    targetItem: clean,
    targetCount: clamp(count, 1, 64),
    smeltPhase: smCheckChests,
    replyRecipient: recipient
  )

proc countStock(have: Table[string, int], chests: seq[ChestInfo], item: string): int =
  ## Count total carried + chest stock for one item.
  result = have.getOrDefault(item)
  for c in chests:
    result += c.items.getOrDefault(item)

proc pullSmeltItem(task: var BotTask, virtualHave: var Table[string, int],
    item: string, need: int): int =
  ## Queue chest withdrawals for an item; returns remaining shortfall.
  var deficit = need - virtualHave.getOrDefault(item)
  if deficit <= 0: return 0
  for c in task.chests:
    if deficit <= 0: break
    let avail = c.items.getOrDefault(item)
    if avail > 0:
      let take = min(deficit, avail)
      task.withdrawQueue.add (c.pos, item, take)
      virtualHave[item] = virtualHave.getOrDefault(item) + take
      deficit -= take
  deficit

const
  SmeltPlaceOffsets = [
    (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1),
    (1, 0, 1), (-1, 0, 1), (1, 0, -1), (-1, 0, -1),
    (2, 0, 0), (-2, 0, 0), (0, 0, 2), (0, 0, -2),
    (1, 1, 0), (-1, 1, 0), (0, 1, 1), (0, 1, -1)
  ]

proc planSmelt(task: var BotTask, view: ActorView) =
  ## Plan withdrawals (or wood harvesting for charcoal) and furnace loading.
  task.withdrawQueue.setLen(0)
  var have: Table[string, int]
  for entry in view.inventory:
    have[entry.item] = have.getOrDefault(entry.item) + entry.count

  task.smeltInput = inputForSmelt(task.targetItem, have, task.chests)
  if task.smeltInput.len == 0:
    task.finished = true
    task.ok = false
    task.message = &"I don't know a furnace recipe for {task.targetItem}. Check the crafting recipe instead."
    return

  if task.furnacePos.isNone:
    if have.getOrDefault("furnace") > 0:
      task.placeRetries = 0
      task.smeltPhase = smPlaceFurnace
      task.status = &"placing a furnace to smelt {task.targetItem}"
      return
    for c in task.chests:
      if c.items.getOrDefault("furnace") > 0:
        task.withdrawQueue.add (c.pos, "furnace", 1)
        task.nav = initNav(c.pos.x.float64 + 0.5, c.pos.y.float64, c.pos.z.float64 + 0.5, 3.0)
        task.smeltPhase = smWalkChest
        task.status = &"fetching a furnace to smelt {task.targetItem}"
        return
    let cobbleStock = countStock(have, task.chests, "cobblestone")
    task.finished = true
    task.ok = false
    task.message = if cobbleStock >= 8:
      &"I couldn't find a furnace within 32 blocks to smelt {task.targetItem} (have cobblestone to craft and place a furnace)."
    else:
      &"I couldn't find a furnace within 32 blocks to smelt {task.targetItem} (need 8 cobblestone to craft and place a furnace first)."
    return

  let totalInputAvail = countStock(have, task.chests, task.smeltInput)

  # Choose best available fuel (never burn coal to smelt charcoal: for charcoal prefer charcoal -> planks -> logs).
  var fuelItem = ""
  var fuelPerItem = 8
  if task.targetItem != "charcoal" and countStock(have, task.chests, "coal") > 0:
    fuelItem = "coal"
    fuelPerItem = 8
  elif countStock(have, task.chests, "charcoal") > 0:
    fuelItem = "charcoal"
    fuelPerItem = 8
  else:
    let planks = pickBestPlanksItem(have, task.chests)
    if planks != "":
      fuelItem = planks
      fuelPerItem = 1 # conservative 1.5 items/plank -> 1 fuel/item
    else:
      let log = pickBestLogItem(have, task.chests)
      if log != "":
        fuelItem = log
        fuelPerItem = 1

  # If smelting charcoal and short on logs (input + fuel), auto-harvest trees first.
  if task.targetItem == "charcoal":
    let extraFuelLogs = if fuelItem == "" or fuelItem == task.smeltInput:
      (task.targetCount * 2 + 2) div 3
    else: 0
    let totalLogsNeed = task.targetCount + extraFuelLogs
    if totalInputAvail < totalLogsNeed and task.logsGained == 0:
      let want = clamp(totalLogsNeed - totalInputAvail, 4, 24)
      task.logsWanted = want
      task.startLogs = view.countCarried("*_log")
      task.logsGained = 0
      task.forestScoutIdx = 0
      task.candidates.setLen(0)
      task.candidateIdx = 0
      task.skippedTrees.setLen(0)
      task.species = ""
      task.forestPhase = fsScan
      task.subHarvest = true
      task.smeltPhase = smGatherWood
      task.status = &"gathering {want} logs to smelt charcoal"
      return

  let actualCount = min(task.targetCount, totalInputAvail)
  if actualCount <= 0:
    task.finished = true
    task.ok = false
    task.message = &"No {task.smeltInput} carried or in nearby chests to smelt {task.targetItem}."
    return

  # Re-check fuel after any wood harvest.
  if fuelItem == "":
    fuelItem = task.smeltInput
    fuelPerItem = 1

  var virtualHave = have
  let inputNeed = if fuelItem == task.smeltInput:
    # Reserve enough logs for both input and fuel (1.5 items per log -> ~3 input per 2 fuel).
    min(actualCount, max(1, (totalInputAvail * 3) div 5))
  else:
    actualCount
  let fuelNeed = if fuelPerItem >= 8:
    clamp((inputNeed + 7) div 8, 1, 64)
  else:
    clamp((inputNeed * 2 + 2) div 3, 1, 64)

  task.smeltFuel = fuelItem
  task.smeltFuelCount = min(fuelNeed, countStock(have, task.chests, fuelItem))
  task.smeltLoaded = 0
  task.smeltCollected = 0

  if task.smeltFuelCount <= 0:
    task.finished = true
    task.ok = false
    task.message = &"No furnace fuel (coal, charcoal, planks, or logs) found to smelt {task.targetItem}."
    return

  if fuelItem == task.smeltInput:
    discard pullSmeltItem(task, virtualHave, task.smeltInput, inputNeed + task.smeltFuelCount)
  else:
    discard pullSmeltItem(task, virtualHave, task.smeltInput, inputNeed)
    discard pullSmeltItem(task, virtualHave, task.smeltFuel, task.smeltFuelCount)

  task.targetCount = inputNeed
  if task.withdrawQueue.len > 0:
    let nextW = task.withdrawQueue[0]
    task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
    task.smeltPhase = smWalkChest
    task.status = &"fetching {nextW.count} {nextW.item} for smelting"
  else:
    let fp = task.furnacePos.get()
    task.nav = initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.0)
    task.smeltPhase = smWalkFurnace
    task.status = &"walking to furnace to smelt {task.targetItem}"

const FurnaceTripTicks = 800

proc startCollectFurnace*(task: var BotTask, view: ActorView, job: AsyncJobRow) =
  ## Start a brief background check-in to collect finished items from a tracked furnace.
  let fp: BlockPos = (job.x, job.y, job.z)
  task = BotTask(
    kind: tkCollectFurnace,
    status: &"checking furnace for {job.outputItem}",
    startedTick: view.tick,
    deadlineTick: view.tick + FurnaceTripTicks,
    targetItem: job.outputItem,
    targetCount: job.loadedCount,
    smeltPhase: smWalkFurnace,
    smeltInput: job.inputItem,
    smeltFuel: job.fuelItem,
    smeltLoaded: job.loadedCount,
    smeltCollected: job.collectedCount,
    asyncJobId: job.id,
    furnacePos: some(fp),
    nav: initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.0),
    replyRecipient: job.recipient
  )

proc nextFurnace(task: var BotTask) =
  ## Keep the carried batch. Bound the search and never expand on rejection.
  if task.furnacePos.isSome: task.skippedFurnaces.add task.furnacePos.get
  task.furnacePos = none(BlockPos)
  task.smeltPhase = smFindFurnace
  task.status = "looking for an empty, reachable furnace"

proc handleSmeltReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for loading or collecting from a furnace.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.smeltPhase
  of smCheckChests:
    task.chests.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let pos: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist3(view.x, view.y, view.z, pos.x.float64, pos.y.float64, pos.z.float64) > 48.0:
            continue
          var info = ChestInfo(pos: pos)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"].pairs:
              info.items[k] = v.getInt()
          task.chests.add info
    except CatchableError:
      discard
    task.chests.sort(proc(a, b: ChestInfo): int =
      cmp(dist3(view.x, view.y, view.z, a.pos.x.float64, a.pos.y.float64, a.pos.z.float64),
          dist3(view.x, view.y, view.z, b.pos.x.float64, b.pos.y.float64, b.pos.z.float64)))
    task.smeltPhase = smFindFurnace

  of smFindFurnace:
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray and doc["rows"].len > 0:
        var busySet: seq[BlockPos]
        for j in listActiveAsyncJobs(view.name):
          if j.kind == "furnace_smelt":
            busySet.add (j.x, j.y, j.z)
        var chosen = none(BlockPos)
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          if p in task.skippedFurnaces: continue
          if p notin busySet:
            chosen = some(p)
            break
        task.furnacePos = chosen
        if chosen.isNone or task.skippedFurnaces.len >= 12:
          task.finished = true
          task.ok = false
          task.message = "No empty reachable furnace available. Existing batches left in place."
          return
    except CatchableError:
      discard
    if task.skippedFurnaces.len == 0:
      planSmelt(task, view)
    elif task.furnacePos.isSome:
      let fp = task.furnacePos.get
      task.nav = initNav(fp.x.float + 0.5, fp.y.float, fp.z.float + 0.5, 3.0)
      task.smeltPhase = smWalkFurnace
    else:
      task.finished = true
      task.ok = false
      task.message = "No other furnace in reach."

  of smPlaceFurnace:
    var placed = false
    try:
      placed = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if placed:
      task.furnacePos = some(task.targetPos)
      task.placeRetries = 0
      planSmelt(task, view)
    else:
      inc task.placeRetries
      if task.placeRetries >= SmeltPlaceOffsets.len:
        task.finished = true
        task.ok = false
        task.message = &"Couldn't find an open spot nearby to place a furnace for {task.targetItem}."

  of smWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.smeltPhase = smWalkChest
    elif task.furnacePos.isNone:
      if view.countCarried("furnace") > 0:
        task.placeRetries = 0
        task.smeltPhase = smPlaceFurnace
        task.status = &"placing a furnace to smelt {task.targetItem}"
      else:
        planSmelt(task, view)
    else:
      let fp = task.furnacePos.get()
      task.nav = initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.0)
      task.smeltPhase = smWalkFurnace
      task.status = &"walking to furnace to smelt {task.targetItem}"

  of smInspectFurnace, smClearOutput:
    # A furnace outside our job can belong to a player. Never clear its
    # output to make room or compete with a batch already cooking.
    let doc = try: parseJson(reply) except ValueError: newJObject()
    let
      burnTicks = doc{"burnTicks"}.getInt(0)
      cookTicks = doc{"cookTicks"}.getInt(0)
      storedFuelTicks = doc{"storedFuelTicks"}.getInt(0)
    var
      slot0Item, slot1Item, slot2Item = ""
      slot0Count, slot1Count, slot2Count = 0
    if doc{"items"} != nil and doc["items"].kind == JArray:
      for entry in doc["items"]:
        let
          sl = entry{"slot"}.getInt(-1)
          it = entry{"item"}.getStr("")
          cnt = max(1, entry{"count"}.getInt(1))
        case sl
        of 0: slot0Item = it; slot0Count = cnt
        of 1: slot1Item = it; slot1Count = cnt
        of 2: slot2Item = it; slot2Count = cnt
        else: discard
    if task.kind == tkCollectFurnace:
      if slot2Count == 0 and (burnTicks > 0 or cookTicks > 0):
        let jobOpt = getAsyncJob(task.asyncJobId)
        if jobOpt.isSome:
          let job = jobOpt.get()
          job.nextCheckAt = getTime().toUnix() + 25
          updateAsyncJob(job)
        task.finished = true
        task.ok = true
        task.message = ""
        return
      task.smeltPhase = smCollect
      return
    if not (doc{"ok"}.getBool and doc{"block"}.getStr == "furnace" and
        doc{"containerSlots"}.getInt == 3 and doc{"items"} != nil and
        doc["items"].kind == JArray):
      task.nextFurnace()
      return
    if burnTicks == 0 and cookTicks == 0 and slot0Count == 0 and slot2Count == 0:
      # Empty furnace, or idle furnace holding only leftover fuel in slot 1.
      if slot1Count == 0:
        task.smeltPhase = smLoadInput
        return
      if slot1Item == task.smeltFuel:
        if storedFuelTicks >= 200 * task.targetCount:
          task.smeltFuelCount = 0
        else:
          task.smeltFuelCount = max(0, task.smeltFuelCount - slot1Count)
        task.smeltPhase = smLoadInput
        return
      if storedFuelTicks >= 200 * task.targetCount:
        task.smeltFuelCount = 0
        task.smeltPhase = smLoadInput
        return
    if burnTicks == 0 and cookTicks == 0 and task.furnacePos.isSome:
      let fp = task.furnacePos.get()
      let owned = findUnfinishedBotFurnaceJob(view.name, fp.x, fp.y, fp.z)
      if owned.isSome:
        let job = owned.get()
        if slot0Count == 0 and slot2Count > 0 and slot2Item == job.outputItem:
          # Reclaim bot's own finished output abandoned by an earlier full-inventory check.
          task.kind = tkCollectFurnace
          task.asyncJobId = job.id
          task.targetItem = job.outputItem
          task.smeltInput = job.inputItem
          task.smeltFuel = job.fuelItem
          task.smeltLoaded = max(job.loadedCount, job.collectedCount + slot2Count)
          task.smeltCollected = job.collectedCount
          task.smeltPhase = smCollect
          task.status = &"collecting finished {slot2Count} {job.outputItem} from furnace"
          return
        if slot0Count > 0 and slot2Count == 0 and slot1Count == 0 and
            slot0Item == job.inputItem and slot0Item == task.smeltInput and
            view.countCarried(task.smeltFuel) > 0:
          # Resume bot's own unburned input batch with carried fuel.
          task.smeltLoaded = slot0Count
          task.smeltFuelCount = if task.smeltFuel in ["coal", "charcoal"]:
            clamp((slot0Count + 7) div 8, 1, 64)
          else:
            clamp((slot0Count * 2 + 2) div 3, 1, 64)
          task.smeltPhase = smLoadFuel
          task.status = &"adding {task.smeltFuel} to finish {slot0Count} {slot0Item} in furnace"
          return
    task.nextFurnace()

  of smLoadInput:
    try:
      task.smeltLoaded = parseJson(reply){"moved"}.getInt(0)
    except CatchableError:
      task.smeltLoaded = 0
    if task.smeltLoaded <= 0:
      task.nextFurnace()
    else:
      task.smeltPhase = smLoadFuel
      task.status = &"loading {task.smeltFuel} into furnace"

  of smLoadFuel:
    var fuelMoved = 0
    try:
      fuelMoved = parseJson(reply){"moved"}.getInt(0)
    except CatchableError:
      discard
    let fp = task.furnacePos.get()
    if fuelMoved <= 0 and task.smeltFuelCount > 0:
      task.finished = true
      task.ok = false
      task.message = &"Could not load {task.smeltFuel} fuel into furnace at {fp.x}, {fp.y}, {fp.z}."
      return
    let firstCheck = getTime().toUnix() + (if task.smeltLoaded <= 2: 22 else: 30)
    discard upsertFurnaceJob(view.name, fp.x, fp.y, fp.z, task.smeltInput, task.targetItem,
      task.smeltFuel, task.smeltLoaded, task.smeltLoaded, firstCheck, task.replyRecipient)
    task.finished = true
    task.ok = true
    task.message = &"Loaded {task.smeltLoaded} {task.smeltInput} + {fuelMoved} {task.smeltFuel} into the furnace at {fp.x}, {fp.y}, {fp.z} — smelting {task.targetItem} in the background. I'll swing by to collect it as it finishes!"

  of smCollect:
    var moved = 0
    try:
      moved = parseJson(reply){"moved"}.getInt(0)
    except CatchableError:
      discard
    if moved == 0 and view.inventory.len >= 36:
      let jobOpt = getAsyncJob(task.asyncJobId)
      if jobOpt.isSome:
        let job = jobOpt.get()
        job.nextCheckAt = getTime().toUnix() + 60
        updateAsyncJob(job)
      task.finished = true
      task.ok = false
      task.message = &"Inventory full; left finished {task.targetItem} safe in furnace."
      return
    let jobOpt = getAsyncJob(task.asyncJobId)
    if jobOpt.isSome:
      let job = jobOpt.get()
      job.collectedCount += moved
      if moved > 0:
        job.emptyChecks = 0
      else:
        inc job.emptyChecks
      task.smeltCollected = job.collectedCount
      let done = job.collectedCount >= job.loadedCount or job.emptyChecks >= 3
      task.smeltJobDone = done
      if done:
        finishAsyncJob(job.id, "done", job.collectedCount)
      else:
        job.nextCheckAt = getTime().toUnix() + 35
        updateAsyncJob(job)
    else:
      task.smeltCollected += moved
      task.smeltJobDone = true

    task.smeltBatch = moved
    task.smeltDeposited = 0
    if moved > 0:
      task.deadlineTick = max(task.deadlineTick, view.tick + FurnaceTripTicks)
      task.smeltPhase = smFindChestOut
      task.status = &"storing {task.targetItem} in chest"
    else:
      task.finished = true
      task.ok = true
      task.message = if task.smeltJobDone and task.smeltCollected > 0:
        &"Furnace clear after {task.smeltCollected} {task.targetItem} picked up."
      else:
        ""

  of smFindChestOut:
    if not task.deliveryReady(view,kind,reply,task.targetItem): return
    if task.targetChest.isSome:
      task.smeltPhase = smWalkChestOut
    else:
      task.finished = true
      task.ok = false
      task.message = &"Picked up {task.smeltBatch} {task.targetItem} from furnace; carrying {task.smeltBatch} (no verified storage chest)."

  of smDepositOut:
    let moved = try: max(0, parseJson(reply){"moved"}.getInt) except JsonParsingError: 0
    let actualMoved = min(moved, task.smeltBatch)
    task.smeltDeposited += actualMoved
    task.smeltBatch -= actualMoved
    if task.smeltBatch > 0:
      # Current chest is full or only accepted a partial stack: try another verified matching chest.
      if task.targetChest.isSome:
        let fullPos = task.targetChest.get
        for i in countdown(task.chests.high, 0):
          if task.chests[i].pos == fullPos: task.chests.delete(i)
      task.targetChest = outputChest(task.chests, task.targetItem, view)
      if task.targetChest.isSome:
        let np = task.targetChest.get
        task.nav = initNav(np.x.float64 + 0.5, np.y.float64, np.z.float64 + 0.5, 3.0)
        task.smeltPhase = smWalkChestOut
        return
      task.finished = true
      task.ok = false
      let picked = task.smeltDeposited + task.smeltBatch
      task.message = if task.smeltDeposited > 0:
        &"Picked up {picked} {task.targetItem} from furnace; stored {task.smeltDeposited} and carrying {task.smeltBatch} (shared chests full)."
      else:
        &"Picked up {picked} {task.targetItem} from furnace; carrying {task.smeltBatch} (shared chests full)."
      return
    task.finished = true
    task.ok = task.smeltDeposited > 0
    if not task.ok: task.message = "Couldn't verify the full furnace delivery."
    else: task.message = &"Picked up and stored {task.smeltDeposited} {task.targetItem} from the furnace."

  else:
    discard

proc stepSmelting*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance furnace loading or background output collection by one game tick.
  if view.tick >= task.deadlineTick:
    if task.kind == tkCollectFurnace and task.smeltBatch > 0:
      task.finished = true
      task.ok = false
      task.message = &"Furnace delivery timed out. Stored {task.smeltDeposited} {task.targetItem} and carrying {task.smeltBatch}."
      return
    if task.kind == tkCollectFurnace and task.asyncJobId > 0:
      let jobOpt = getAsyncJob(task.asyncJobId)
      if jobOpt.isSome:
        let job = jobOpt.get()
        job.nextCheckAt = getTime().toUnix() + 45
        updateAsyncJob(job)
    task.finished = true
    task.ok = task.smeltLoaded > 0
    task.message = if task.kind == tkCollectFurnace: ""
      else: &"Timed out trying to smelt {task.targetItem}."
    return
  if task.waitingQueryId != 0: return

  case task.smeltPhase
  of smCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of smFindFurnace:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "furnace", radius: 32))

  of smPlaceFurnace:
    if task.placeRetries >= SmeltPlaceOffsets.len:
      task.finished = true
      task.ok = false
      task.message = &"Couldn't find an open spot nearby to place a furnace for {task.targetItem}."
      return
    let off = SmeltPlaceOffsets[task.placeRetries]
    let px = floor(view.x).int + off[0]
    let py = floor(view.y).int + off[1]
    let pz = floor(view.z).int + off[2]
    task.targetPos = (px, py, pz)
    aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "furnace"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of smGatherWood:
    # Handled by runner delegating to forestry while subHarvest == true.
    discard

  of smWalkChest:
    if task.withdrawQueue.len == 0:
      if task.furnacePos.isNone:
        if view.countCarried("furnace") > 0:
          task.placeRetries = 0
          task.smeltPhase = smPlaceFurnace
        else:
          planSmelt(task, view)
        return
      let fp = task.furnacePos.get()
      task.nav = initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.0)
      task.smeltPhase = smWalkFurnace
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.smeltPhase = smWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of smWithdraw:
    if task.withdrawQueue.len == 0:
      task.smeltPhase = smWalkFurnace
      return
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": w.count
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of smWalkFurnace:
    if task.furnacePos.isNone:
      task.finished = true
      task.ok = false
      task.message = if task.kind == tkCollectFurnace: "" else: "Lost track of the furnace."
      return
    let fp = task.furnacePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.smeltPhase = smInspectFurnace
    elif task.nav.failed:
      if task.kind == tkSmelt:
        task.nextFurnace()
        return
      if task.kind == tkCollectFurnace and task.asyncJobId > 0:
        let jobOpt = getAsyncJob(task.asyncJobId)
        if jobOpt.isSome:
          let job = jobOpt.get()
          job.nextCheckAt = getTime().toUnix() + 60
          updateAsyncJob(job)
      task.finished = true
      task.ok = false
      task.message = if task.kind == tkCollectFurnace: ""
        else: &"Couldn't reach the furnace at {fp.x}, {fp.y}, {fp.z}."

  of smInspectFurnace, smClearOutput:
    let fp = task.furnacePos.get()
    aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
    let req = %*{"x": fp.x, "y": fp.y, "z": fp.z}
    outQuery = some(BotQueryReq(kind: "inspect", payload: $req, radius: 0))
  of smLoadInput:
    let fp = task.furnacePos.get()
    aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
    if task.smeltFuelCount > 0 and view.countCarried(task.smeltFuel) <= 0:
      task.finished = true
      task.ok = false
      task.message = &"Missing {task.smeltFuel} fuel to run the furnace."
      return
    let haveIn = view.countCarried(task.smeltInput)
    let toLoad = min(task.targetCount, haveIn)
    if toLoad <= 0:
      task.finished = true
      task.ok = false
      task.message = &"Missing {task.smeltInput} to load into the furnace."
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": fp.x, "y": fp.y, "z": fp.z, "slot": 0,
      "item": "minecraft:" & task.smeltInput, "count": toLoad
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of smLoadFuel:
    let fp = task.furnacePos.get()
    aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
    if task.smeltFuelCount == 0:
      let firstCheck = getTime().toUnix() + (if task.smeltLoaded <= 2: 22 else: 30)
      discard upsertFurnaceJob(view.name, fp.x, fp.y, fp.z, task.smeltInput, task.targetItem,
        task.smeltFuel, task.smeltLoaded, task.smeltLoaded, firstCheck, task.replyRecipient)
      task.finished = true
      task.ok = true
      task.message = &"Loaded {task.smeltLoaded} {task.smeltInput} into the pre-fueled furnace at {fp.x}, {fp.y}, {fp.z} — smelting {task.targetItem} in the background."
      return
    let haveFuel = view.countCarried(task.smeltFuel)
    let toLoad = min(max(1, task.smeltFuelCount), haveFuel)
    if toLoad <= 0:
      task.finished = true
      task.ok = false
      task.message = &"Missing {task.smeltFuel} fuel to start the furnace at {fp.x}, {fp.y}, {fp.z}."
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": fp.x, "y": fp.y, "z": fp.z, "slot": 1,
      "item": "minecraft:" & task.smeltFuel, "count": toLoad
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of smCollect:
    let fp = task.furnacePos.get()
    aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": fp.x, "y": fp.y, "z": fp.z, "slot": 2,
      "item": "minecraft:" & task.targetItem, "requirePlain": true,
      "count": clamp(task.smeltLoaded - task.smeltCollected, 1, 64)
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of smFindChestOut:
    outQuery = some(task.deliveryQuery())

  of smWalkChestOut:
    if task.targetChest.isNone:
      task.finished = true
      task.ok = true
      return
    let cp = task.targetChest.get()
    if task.stepToChest(cp,view,input,outQuery):
      task.smeltPhase = smDepositOut
    elif task.nav.failed:
      for i in countdown(task.chests.high, 0):
        if task.chests[i].pos == cp: task.chests.delete(i)
      task.targetChest = outputChest(task.chests, task.targetItem, view)
      if task.targetChest.isSome:
        let np = task.targetChest.get
        task.nav = initNav(np.x.float64 + 0.5, np.y.float64, np.z.float64 + 0.5, 3.0)
        return
      task.finished = true
      task.ok = false
      let picked = task.smeltDeposited + task.smeltBatch
      task.message = if task.smeltDeposited > 0:
        &"Picked up {picked} {task.targetItem} from furnace; stored {task.smeltDeposited} and carrying {task.smeltBatch} (couldn't reach next chest)."
      else:
        &"Picked up {picked} {task.targetItem} from furnace; carrying {task.smeltBatch} (couldn't reach shared storage)."

  of smDepositOut:
    let cp = task.targetChest.get()
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    let count = min(view.countCarried(task.targetItem), task.smeltBatch)
    if count <= 0:
      task.finished = true
      task.message = "No collected output left to deliver."
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": cp.x, "y": cp.y, "z": cp.z,
      "item": "minecraft:" & task.targetItem, "count": count
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
