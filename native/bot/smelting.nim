## Survival furnace smelting skill in Nim.
## Scans ordinary loaded chests (no permissions), gathers trees automatically if
## smelting charcoal without enough logs, locates a nearby furnace, loads input
## (slot 0) and fuel (slot 1), and collects finished output (slot 2).

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

proc normalizeSmeltTarget(raw: string): string =
  ## Normalize a requested smelt output name.
  result = raw.strip().toLowerAscii().replace(' ', '_')
  result.removePrefix("minecraft:")
  case result
  of "iron", "iron_ingots": result = "iron_ingot"
  of "gold", "gold_ingots": result = "gold_ingot"
  of "copper", "copper_ingots": result = "copper_ingot"
  of "steak", "beef": result = "cooked_beef"
  of "pork", "porkchop": result = "cooked_porkchop"
  of "chicken": result = "cooked_chicken"
  of "mutton": result = "cooked_mutton"
  of "potato", "potatoes": result = "baked_potato"
  of "bricks": result = "brick"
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
  of "baked_potato": "potato"
  of "green_dye": "cactus"
  else: output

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

proc planSmelt(task: var BotTask, view: ActorView) =
  ## Plan withdrawals (or wood harvesting for charcoal) and furnace loading.
  task.withdrawQueue.setLen(0)
  if task.furnacePos.isNone:
    task.finished = true
    task.ok = false
    task.message = &"I couldn't find a furnace within 32 blocks to smelt {task.targetItem}."
    return

  var have: Table[string, int]
  for entry in view.inventory:
    have[entry.item] = have.getOrDefault(entry.item) + entry.count

  task.smeltInput = inputForSmelt(task.targetItem, have, task.chests)
  let totalInputAvail = countStock(have, task.chests, task.smeltInput)

  # Choose best available fuel (coal -> charcoal -> planks -> extra logs).
  var fuelItem = ""
  var fuelPerItem = 8
  if countStock(have, task.chests, "coal") > 0:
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
    max(1, (actualCount * 3) div 5)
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

proc handleSmeltReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active smelting job.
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
          var info = ChestInfo(pos: (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt()))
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
        let row = doc["rows"][0]
        task.furnacePos = some((row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt()))
    except CatchableError:
      discard
    planSmelt(task, view)

  of smWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.smeltPhase = smWalkChest
    else:
      let fp = task.furnacePos.get()
      task.nav = initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.0)
      task.smeltPhase = smWalkFurnace
      task.status = &"walking to furnace to smelt {task.targetItem}"

  of smLoadInput:
    try:
      task.smeltLoaded = parseJson(reply){"moved"}.getInt(0)
    except CatchableError:
      task.smeltLoaded = 0
    if task.smeltLoaded <= 0:
      task.finished = true
      task.ok = false
      task.message = &"Couldn't load {task.smeltInput} into the furnace (slot may be full or occupied)."
    else:
      task.smeltPhase = smLoadFuel
      task.status = &"loading {task.smeltFuel} into furnace"

  of smLoadFuel:
    var fuelMoved = 0
    try:
      fuelMoved = parseJson(reply){"moved"}.getInt(0)
    except CatchableError:
      discard
    task.smeltFuelCount = fuelMoved
    # Wait up to 60s for small batches to complete, or verify smelting started for large stacks.
    let waitTicks = min(task.smeltLoaded.int64 * 220 + 120, 1200'i64)
    task.smeltWaitUntil = view.tick + 210
    task.smeltEndWait = view.tick + waitTicks
    task.smeltPhase = smWait
    task.status = &"smelting {task.smeltLoaded} {task.targetItem}"

  of smCollect:
    var moved = 0
    try:
      moved = parseJson(reply){"moved"}.getInt(0)
    except CatchableError:
      discard
    task.smeltCollected += moved
    let fp = task.furnacePos.get()
    if task.smeltCollected >= task.smeltLoaded:
      task.finished = true
      task.ok = true
      task.message = &"Smelted {task.smeltCollected} {task.targetItem}!"
    elif view.tick >= task.smeltEndWait:
      task.finished = true
      task.ok = true
      task.message = &"Loaded {task.smeltLoaded} {task.smeltInput} into the furnace at {fp.x}, {fp.y}, {fp.z} ({task.smeltCollected} {task.targetItem} collected so far; the rest is smelting)."
    else:
      task.smeltWaitUntil = view.tick + 120
      task.smeltPhase = smWait

  else:
    discard

proc stepSmelting*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance furnace smelting by one game tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.smeltLoaded > 0
    task.message = if task.smeltLoaded > 0:
      &"Loaded {task.smeltLoaded} {task.smeltInput} into the furnace ({task.smeltCollected} {task.targetItem} collected so far)."
    else:
      &"Timed out trying to smelt {task.targetItem}."
    return
  if task.waitingQueryId != 0: return

  case task.smeltPhase
  of smCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of smFindFurnace:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "furnace", radius: 32))

  of smGatherWood:
    # Handled by runner delegating to forestry while subHarvest == true.
    discard

  of smWalkChest:
    if task.withdrawQueue.len == 0:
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
      task.message = "Lost track of the furnace."
      return
    let fp = task.furnacePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.smeltPhase = smLoadInput
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = &"Couldn't reach the furnace at {fp.x}, {fp.y}, {fp.z}."

  of smLoadInput:
    let fp = task.furnacePos.get()
    aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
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
    let haveFuel = view.countCarried(task.smeltFuel)
    let toLoad = min(max(1, task.smeltFuelCount), haveFuel)
    if toLoad <= 0:
      # Furnace might already have fuel inside; wait and check output.
      task.smeltWaitUntil = view.tick + 210
      task.smeltEndWait = view.tick + 600
      task.smeltPhase = smWait
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": fp.x, "y": fp.y, "z": fp.z, "slot": 1,
      "item": "minecraft:" & task.smeltFuel, "count": toLoad
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of smWait:
    if task.furnacePos.isSome:
      let fp = task.furnacePos.get()
      aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
    if view.tick >= task.smeltWaitUntil:
      task.smeltPhase = smCollect

  of smCollect:
    let fp = task.furnacePos.get()
    aimAt(view, fp.x.float64 + 0.5, fp.y.float64 + 0.5, fp.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": fp.x, "y": fp.y, "z": fp.z, "slot": 2,
      "item": "minecraft:" & task.targetItem, "count": 64
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
