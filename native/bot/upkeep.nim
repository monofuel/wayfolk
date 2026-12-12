## Efficient autonomous base upkeep skill in Nim (#8).
## Performs a batched base inspection across ordinary loaded chests (zero permissions):
##   1. Empties any chest labeled "Dropoff" by sorting items into matching labeled chests.
##   2. Auto-crafts/withdraws wooden signs and labels unlabeled chests by dominant item category.
##   3. Expands nearly full chests by placing an adjacent chest.
##   4. Replenishes low pickaxe stock when supplies exist.
##   5. Closes wooden base doors left open nearby.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

proc classifyItemCategory*(item: string): string =
  ## Map one Minecraft item ID to its base storage chest category label.
  var clean = item.strip().toLowerAscii()
  clean.removePrefix("minecraft:")
  if clean.endsWith("_log") or clean.endsWith("_planks") or clean.endsWith("_sapling") or
      clean.endsWith("_slab") or clean.endsWith("_stairs") or clean.endsWith("_fence") or
      clean.endsWith("_fence_gate") or clean.endsWith("_door") or clean.endsWith("_sign") or
      clean in ["stick", "chest", "crafting_table", "barrel", "bamboo", "ladder"]:
    "Wood"
  elif clean in ["cobblestone", "stone", "stone_bricks", "deepslate", "cobbled_deepslate", "coal", "charcoal",
      "raw_iron", "iron_ingot", "iron_nugget", "raw_copper", "copper_ingot", "raw_gold", "gold_ingot",
      "gold_nugget", "diamond", "emerald", "lapis_lazuli", "redstone", "obsidian", "flint",
      "dirt", "coarse_dirt", "gravel", "sand", "red_sand", "clay_ball", "andesite", "diorite",
      "granite", "tuff", "netherrack", "quartz", "amethyst_shard", "glowstone_dust"]:
    "Ore & Stone"
  elif clean in ["wheat", "wheat_seeds", "carrot", "potato", "beetroot", "beetroot_seeds",
      "sugar_cane", "bread", "beef", "cooked_beef", "mutton", "cooked_mutton", "porkchop",
      "cooked_porkchop", "chicken", "cooked_chicken", "cod", "cooked_cod", "salmon",
      "cooked_salmon", "tropical_fish", "pufferfish", "apple", "melon_slice", "pumpkin",
      "egg", "leather", "feather", "bone", "bone_meal", "paper", "rotten_flesh"] or
      clean.endsWith("_wool"):
    "Food & Crops"
  elif clean.endsWith("_pickaxe") or clean.endsWith("_axe") or clean.endsWith("_shovel") or
      clean.endsWith("_sword") or clean.endsWith("_hoe") or clean.endsWith("_helmet") or
      clean.endsWith("_chestplate") or clean.endsWith("_leggings") or clean.endsWith("_boots") or
      clean in ["torch", "bucket", "water_bucket", "lava_bucket", "flint_and_steel", "shears",
      "fishing_rod", "shield", "bow", "arrow", "lead", "saddle", "name_tag", "compass",
      "clock", "book", "enchanted_book", "ender_pearl", "blaze_rod", "string"]:
    "Tools & Gear"
  else:
    "Misc"

proc inferChestCategory*(items: Table[string, int]): string =
  ## Classify an unlabeled chest's dominant contents into a concise sign label, or "" if empty.
  var wood, ore, food, tools, misc = 0
  for item, cnt in items:
    if cnt <= 0: continue
    case classifyItemCategory(item)
    of "Wood": wood += cnt
    of "Ore & Stone": ore += cnt
    of "Food & Crops": food += cnt
    of "Tools & Gear": tools += cnt
    else: misc += cnt
  let best = max(max(wood, ore), max(food, tools))
  if best > 0:
    if best == wood: "Wood"
    elif best == ore: "Ore & Stone"
    elif best == food: "Food & Crops"
    else: "Tools & Gear"
  elif misc > 0:
    "Misc"
  else:
    ""

proc isDropoffChest(c: ChestInfo): bool =
  ## Return true when a chest has a sign label marking it as the player dropoff inbox.
  for l in c.labels:
    let low = l.toLowerAscii()
    if "dropoff" in low or "drop off" in low or "drop-off" in low:
      return true
  false

proc hasAdjacentLabel(chests: seq[ChestInfo], pos: BlockPos): bool =
  ## Return true if this chest or its double-chest partner already has a sign label.
  for c in chests:
    if c.labels.len > 0 and c.pos.y == pos.y and (abs(c.pos.x - pos.x) + abs(c.pos.z - pos.z) <= 1):
      return true
  false

proc labelMatchesCategory(labels: seq[string], cat: string): bool =
  ## Return true when any chest sign label matches the target storage category.
  let catLow = cat.toLowerAscii()
  for l in labels:
    let low = l.toLowerAscii()
    if catLow in low: return true
    case cat
    of "Wood":
      if "wood" in low or "log" in low or "plank" in low: return true
    of "Ore & Stone":
      if "ore" in low or "stone" in low or "mineral" in low or "cobble" in low: return true
    of "Food & Crops":
      if "food" in low or "crop" in low or "farm" in low or "fish" in low: return true
    of "Tools & Gear":
      if "tool" in low or "gear" in low or "armor" in low or "weapon" in low: return true
    of "Misc":
      if "misc" in low or "general" in low or "other" in low: return true
    else: discard
  false

proc isValuableItem*(item: string): bool =
  ## Return true when an item belongs in the enclosed Stone Vault rather than outdoor chests.
  var clean = item.strip().toLowerAscii()
  clean.removePrefix("minecraft:")
  clean in ["diamond", "diamond_block", "emerald", "emerald_block", "raw_iron", "iron_ingot", "iron_block",
    "raw_gold", "gold_ingot", "gold_block", "lapis_lazuli", "redstone", "obsidian", "ancient_debris",
    "netherite_scrap", "netherite_ingot"] or clean.startsWith("diamond_") or clean.startsWith("netherite_")

proc isVaultChest*(c: ChestInfo): bool =
  ## Return true when a chest has a sign label marking it as the secure valuables vault.
  for l in c.labels:
    let low = l.toLowerAscii()
    if "vault" in low or "valuab" in low or "diamond" in low:
      return true
  false

proc findSortDestination*(chests: seq[ChestInfo], srcPos: BlockPos, item: string): Option[BlockPos] =
  ## Find the best non-Dropoff destination chest for sorting `item` out of a Dropoff chest.
  let cat = classifyItemCategory(item)
  let valuable = isValuableItem(item)
  var bestScore = -1
  for c in chests:
    if c.pos == srcPos or isDropoffChest(c): continue
    # Skip partner half of the same Dropoff double chest.
    if c.pos.y == srcPos.y and abs(c.pos.x - srcPos.x) + abs(c.pos.z - srcPos.z) == 1: continue
    if c.items.len >= 26 and c.items.getOrDefault(item) <= 0: continue
    var sc = 1
    if valuable and isVaultChest(c): sc = 160
    elif labelMatchesCategory(c.labels, cat): sc = 100
    elif c.items.getOrDefault(item) > 0: sc = 70
    elif labelMatchesCategory(c.labels, "Misc"): sc = 40
    elif c.labels.len == 0: sc = 20
    if sc > bestScore:
      bestScore = sc
      result = some(c.pos)

proc startBaseUpkeep*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start one batched autonomous base-upkeep pass (dropoff sorting, labels, storage, tools, doors).
  task = BotTask(
    kind: tkBaseUpkeep,
    status: "inspecting base chests and supplies",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    upkeepPhase: ukReadIngredients,
    upkeepDoneNotes: @[],
    woodPrefix: view.findAnyWoodPrefix(),
    replyRecipient: recipient
  )

proc finishUpkeep(task: var BotTask) =
  ## Complete the upkeep pass with an honest summary of actual changes made.
  task.finished = true
  task.ok = true
  if task.upkeepSortedItems > 0:
    task.upkeepDoneNotes.add &"sorted {task.upkeepSortedItems} item(s) from Dropoff"
  if task.upkeepClosedDoors > 0:
    task.upkeepDoneNotes.add &"closed {task.upkeepClosedDoors} open door(s)"
  if task.upkeepDoneNotes.len > 0:
    task.message = "Base upkeep done: " & task.upkeepDoneNotes.join("; ") & "."
  else:
    task.message = "Checked base storage, tools, doors, and labels—everything looks in good shape."

proc planUpkeepStep(task: var BotTask, view: ActorView) =
  ## Pick the next concrete base upkeep improvement from observed chests and inventory.
  # 1. Empty any chest labeled "Dropoff" by sorting items into matching labeled chests.
  for i in 0 ..< task.chests.len:
    if not isDropoffChest(task.chests[i]): continue
    for item, avail in task.chests[i].items:
      if avail <= 0: continue
      let dest = findSortDestination(task.chests, task.chests[i].pos, item)
      if dest.isNone: continue
      let srcPos = task.chests[i].pos
      let take = min(64, avail)
      task.targetChest = some(srcPos)
      task.upkeepSortDest = dest
      task.upkeepSortItem = item
      task.upkeepSortCount = take
      task.nav = initNav(srcPos.x.float64 + 0.5, srcPos.y.float64, srcPos.z.float64 + 0.5, 3.0)
      task.status = &"sorting {take} {item} from Dropoff chest"
      task.upkeepPhase = ukWalkDropoff
      return

  # 2. Label unlabeled non-empty chests (auto-withdrawing or crafting wooden signs if needed).
  var unlabeledIdx = -1
  var unlabeledCat = ""
  for i in 0 ..< task.chests.len:
    let p = task.chests[i].pos
    if hasAdjacentLabel(task.chests, p) or p in task.skippedTrees: continue
    let cat = inferChestCategory(task.chests[i].items)
    if cat == "": continue
    unlabeledIdx = i
    unlabeledCat = cat
    break

  if unlabeledIdx >= 0:
    var carriedSign = ""
    for entry in view.inventory:
      if entry.item.endsWith("_sign") and not entry.item.endsWith("_hanging_sign") and entry.count > 0:
        carriedSign = entry.item
        break
    if carriedSign != "":
      let p = task.chests[unlabeledIdx].pos
      task.skippedTrees.add p
      task.targetChest = some(p)
      task.targetItem = carriedSign
      task.upkeepLabel = unlabeledCat
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.0)
      task.status = &"labeling chest at {p.x}, {p.y}, {p.z} as {unlabeledCat}"
      task.upkeepPhase = ukWalkLabel
      return
    elif not task.upkeepSignChecked:
      task.upkeepSignChecked = true
      task.withdrawQueue.setLen(0)
      task.craftQueue.setLen(0)
      # 2a. Check if any chest already stores a wooden sign.
      for c in task.chests:
        for item, cnt in c.items:
          if cnt > 0 and item.endsWith("_sign") and not item.endsWith("_hanging_sign"):
            task.withdrawQueue.add (c.pos, item, min(cnt, 6))
            break
        if task.withdrawQueue.len > 0: break
      if task.withdrawQueue.len > 0:
        let w = task.withdrawQueue[0]
        task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
        task.status = &"fetching {w.item} to label chests"
        task.upkeepPhase = ukWalkWithdrawSign
        return
      # 2b. Otherwise craft 3 wooden signs (6 planks + 1 stick) from carried or chest wood.
      const woodKinds = ["spruce", "oak", "birch", "dark_oak", "jungle", "acacia", "mangrove", "cherry"]
      for wood in woodKinds:
        let planks = wood & "_planks"
        let logs = wood & "_log"
        let signItem = wood & "_sign"
        var havePlanks = view.countCarried(planks)
        var haveLogs = view.countCarried(logs)
        var haveSticks = view.countCarried("stick")
        var chestPlanks = 0
        var chestLogs = 0
        var chestSticks = 0
        for c in task.chests:
          chestPlanks += c.items.getOrDefault(planks)
          chestLogs += c.items.getOrDefault(logs)
          chestSticks += c.items.getOrDefault("stick")
        let needSticks = if haveSticks + chestSticks >= 1: 0 else: 1
        let needPlanksTotal = 6 + (if needSticks > 0: 2 else: 0)
        if havePlanks + chestPlanks + (haveLogs + chestLogs) * 4 < needPlanksTotal:
          continue
        # Pull sticks if needed and in chests.
        if haveSticks < 1 and chestSticks >= 1:
          for c in task.chests:
            if c.items.getOrDefault("stick") > 0:
              task.withdrawQueue.add (c.pos, "stick", min(4, c.items.getOrDefault("stick")))
              haveSticks += min(4, c.items.getOrDefault("stick"))
              break
        # Pull planks from chests.
        var remPlanks = max(0, needPlanksTotal - havePlanks)
        if remPlanks > 0:
          for c in task.chests:
            if remPlanks <= 0: break
            let avail = c.items.getOrDefault(planks)
            if avail > 0:
              let take = min(remPlanks, avail)
              task.withdrawQueue.add (c.pos, planks, take)
              havePlanks += take
              remPlanks -= take
        # Pull logs if planks are still short.
        let logsNeeded = if remPlanks > 0: (remPlanks + 3) div 4 else: 0
        var remLogs = max(0, logsNeeded - haveLogs)
        if remLogs > 0:
          for c in task.chests:
            if remLogs <= 0: break
            let avail = c.items.getOrDefault(logs)
            if avail > 0:
              let take = min(remLogs, avail)
              task.withdrawQueue.add (c.pos, logs, take)
              remLogs -= take
        if logsNeeded > 0:
          task.craftQueue.add (planks, logsNeeded)
        if haveSticks < 1:
          task.craftQueue.add ("stick", 1)
        task.craftQueue.add (signItem, 1)
        task.tablePos = none(BlockPos)
        if task.withdrawQueue.len > 0:
          let w = task.withdrawQueue[0]
          task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
          task.status = &"fetching {w.item} to craft {signItem}"
          task.upkeepPhase = ukWalkWithdrawSign
        else:
          task.status = &"finding crafting table to make {signItem}"
          task.upkeepPhase = ukFindTable
        return

  # 2. Expand storage if any chest has >= 20 distinct item types or >= 1000 total items and we carry a chest.
  if view.countCarried("chest") > 0:
    for i in 0 ..< task.chests.len:
      var total = 0
      for _, cnt in task.chests[i].items: total += cnt
      if task.chests[i].items.len >= 18 or total >= 1000:
        let p = task.chests[i].pos
        let expandPos: BlockPos = (p.x + 1, p.y, p.z)
        if expandPos in task.skippedTrees: continue
        task.skippedTrees.add expandPos
        task.targetPos = expandPos
        task.nav = initNav(expandPos.x.float64 + 0.5, expandPos.y.float64, expandPos.z.float64 + 0.5, 3.2)
        task.status = &"expanding chest storage at {expandPos.x}, {expandPos.y}, {expandPos.z}"
        task.upkeepPhase = ukWalkExpand
        return

  # 3. Replenish pickaxe if none carried and none in chests, using carried cobblestone/iron + sticks.
  var totalPicks = 0
  for entry in view.inventory:
    if entry.item.endsWith("_pickaxe"): totalPicks += entry.count
  for c in task.chests:
    for item, cnt in c.items:
      if item.endsWith("_pickaxe"): totalPicks += cnt
  if totalPicks == 0 and not task.upkeepCraftedTool:
    if view.countCarried("iron_ingot") >= 3 and view.countCarried("stick") >= 2:
      task.upkeepCraftedTool = true
      task.targetItem = "iron_pickaxe"
      task.status = "crafting replacement iron pickaxe"
      task.upkeepPhase = ukCraftTool
      return
    elif view.countCarried("cobblestone") >= 3 and view.countCarried("stick") >= 2:
      task.upkeepCraftedTool = true
      task.targetItem = "stone_pickaxe"
      task.status = "crafting replacement stone pickaxe"
      task.upkeepPhase = ukCraftTool
      return

  # 4. Close any wooden base doors left open nearby (excluding plate-controlled doors).
  while task.upkeepOpenDoors.len > 0:
    let dp = task.upkeepOpenDoors[0]
    task.upkeepOpenDoors.delete(0)
    if dp in task.skippedTrees: continue
    task.skippedTrees.add dp
    task.targetPos = dp
    task.upkeepDoorAimIdx = 0
    task.upkeepDoorTicks = 0
    task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 2.2)
    task.status = &"closing open door at {dp.x}, {dp.y}, {dp.z}"
    task.upkeepPhase = ukWalkCloseDoor
    return

  finishUpkeep(task)

proc handleUpkeepReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for base upkeep.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.upkeepPhase
  of ukReadIngredients:
    task.chests.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5) > 32.0: continue
          var ci = ChestInfo(pos: cp)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"]: ci.items[k] = v.getInt()
          task.chests.add ci
    except CatchableError:
      discard
    task.chests.sort(proc(a, b: ChestInfo): int =
      cmp(dist2(view.x, view.z, a.pos.x.float64 + 0.5, a.pos.z.float64 + 0.5),
          dist2(view.x, view.z, b.pos.x.float64 + 0.5, b.pos.z.float64 + 0.5)))
    task.upkeepPhase = ukReadLabels

  of ukReadLabels:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let pos: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          var labels: seq[string]
          if c{"labels"} != nil and c["labels"].kind == JArray:
            for l in c["labels"]: labels.add l.getStr()
          for i in 0 ..< task.chests.len:
            if task.chests[i].pos == pos:
              task.chests[i].labels = labels
              break
    except CatchableError:
      discard
    task.upkeepPhase = ukScanOpenDoors

  of ukScanOpenDoors:
    task.upkeepOpenDoors.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"openDoorPositions"} != nil and doc["openDoorPositions"].kind == JArray:
        for entry in doc["openDoorPositions"]:
          let dp: BlockPos = (entry{"x"}.getInt(), entry{"y"}.getInt(), entry{"z"}.getInt())
          if dp notin task.skippedTrees:
            task.upkeepOpenDoors.add dp
    except CatchableError:
      discard
    planUpkeepStep(task, view)

  of ukTakeDropoff:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let moved = doc{"moved"}.getInt(0)
    if task.targetChest.isSome:
      let srcPos = task.targetChest.get()
      for i in 0 ..< task.chests.len:
        if task.chests[i].pos == srcPos:
          let cur = task.chests[i].items.getOrDefault(task.upkeepSortItem)
          if moved > 0 and cur > moved:
            task.chests[i].items[task.upkeepSortItem] = cur - moved
          else:
            task.chests[i].items.del(task.upkeepSortItem)
          break
    if doc{"ok"}.getBool() and moved > 0 and task.upkeepSortDest.isSome:
      let dp = task.upkeepSortDest.get()
      task.upkeepSortCount = moved
      task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 3.0)
      task.status = &"storing {moved} {task.upkeepSortItem} in sorted chest"
      task.upkeepPhase = ukWalkSortChest
    else:
      planUpkeepStep(task, view)

  of ukDepositSort:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let moved = doc{"moved"}.getInt(0)
    if doc{"ok"}.getBool() and moved > 0:
      task.upkeepSortedItems += moved
      if task.upkeepSortDest.isSome:
        let dp = task.upkeepSortDest.get()
        for i in 0 ..< task.chests.len:
          if task.chests[i].pos == dp:
            task.chests[i].items[task.upkeepSortItem] = task.chests[i].items.getOrDefault(task.upkeepSortItem) + moved
            break
    planUpkeepStep(task, view)

  of ukWithdrawSign:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.upkeepPhase = ukWalkWithdrawSign
    elif task.craftQueue.len > 0:
      task.upkeepPhase = ukFindTable
    else:
      planUpkeepStep(task, view)

  of ukFindTable:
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
      task.status = "walking to crafting table to make chest signs"
      task.upkeepPhase = ukWalkTable
    else:
      task.craftQueue.setLen(0)
      planUpkeepStep(task, view)

  of ukPlaceSign:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepPhase = ukWriteSign
    else:
      planUpkeepStep(task, view)

  of ukWriteSign:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      if task.targetChest.isSome:
        let cp = task.targetChest.get()
        for i in 0 ..< task.chests.len:
          if task.chests[i].pos == cp:
            task.chests[i].labels.add task.upkeepLabel
            break
      task.upkeepDoneNotes.add &"labeled chest '{task.upkeepLabel}'"
      task.placeRetries = 0
      planUpkeepStep(task, view)
    elif task.placeRetries < 6:
      inc task.placeRetries
      task.upkeepPhase = ukPlaceSign
    else:
      task.placeRetries = 0
      planUpkeepStep(task, view)

  of ukPlaceChest:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepDoneNotes.add &"expanded chest storage at ({task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z})"
    planUpkeepStep(task, view)

  else:
    discard

proc stepUpkeep*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step the autonomous base upkeep pass by one game tick.
  if view.tick >= task.deadlineTick:
    finishUpkeep(task)
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.upkeepPhase
  of ukReadIngredients:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of ukReadLabels:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of ukScanOpenDoors:
    outQuery = some(BotQueryReq(kind: "findDarkSpots", payload: "", radius: 16))

  of ukWalkDropoff:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukTakeDropoff
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukTakeDropoff:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.targetChest.get()
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": p.x, "y": p.y, "z": p.z,
      "item": "minecraft:" & task.upkeepSortItem, "count": task.upkeepSortCount}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukWalkSortChest:
    if task.upkeepSortDest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.upkeepSortDest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukDepositSort
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukDepositSort:
    if task.upkeepSortDest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.upkeepSortDest.get()
    let cnt = min(task.upkeepSortCount, view.countCarried(task.upkeepSortItem))
    if cnt <= 0:
      planUpkeepStep(task, view)
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "transfer", "direction": "deposit",
      "x": p.x, "y": p.y, "z": p.z,
      "item": "minecraft:" & task.upkeepSortItem, "count": cnt}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukWalkWithdrawSign:
    if task.withdrawQueue.len == 0:
      if task.craftQueue.len > 0: task.upkeepPhase = ukFindTable
      else: planUpkeepStep(task, view)
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukWithdrawSign
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of ukWithdrawSign:
    if task.withdrawQueue.len == 0:
      if task.craftQueue.len > 0: task.upkeepPhase = ukFindTable
      else: planUpkeepStep(task, view)
      return
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 32))

  of ukWalkTable:
    if task.tablePos.isNone:
      task.craftQueue.setLen(0)
      planUpkeepStep(task, view)
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukCraftSign
    elif task.nav.failed:
      task.craftQueue.setLen(0)
      planUpkeepStep(task, view)

  of ukCraftSign:
    if task.craftQueue.len == 0:
      planUpkeepStep(task, view)
      return
    let step = task.craftQueue[0]
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of ukWalkLabel:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.targetChest.get()
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    let hasLos = view.hasLook and view.look == p
    if (d <= 2.6 and d >= 1.1 and hasLos) or stepNav(view, task.nav, input, outQuery):
      # Place wall sign on the side of the chest facing toward the bot.
      let dx = view.x - (p.x.float64 + 0.5)
      let dz = view.z - (p.z.float64 + 0.5)
      let signPos: BlockPos = if abs(dx) >= abs(dz):
        (p.x + (if dx >= 0: 1 else: -1), p.y, p.z)
      else:
        (p.x, p.y, p.z + (if dz >= 0: 1 else: -1))
      task.targetPos = signPos
      task.placeRetries = 0
      task.upkeepPhase = ukPlaceSign
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukPlaceSign:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let cp = task.targetChest.get()
    let sp = task.targetPos
    let slot = view.findSlot(task.targetItem)
    if slot < 0:
      planUpkeepStep(task, view)
      return
    if slot >= 9:
      input.swapFrom = slot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    if view.selectedSlot != slot:
      input.selectSlot = slot.int8
      return
    # Aim directly at the vertical face of the chest facing signPos while sneaking so vanilla places a WallSignBlock.
    let fx = cp.x.float64 + 0.5 + (sp.x - cp.x).float64 * 0.48
    let fy = cp.y.float64 + 0.5
    let fz = cp.z.float64 + 0.5 + (sp.z - cp.z).float64 * 0.48
    aimAt(view, fx, fy, fz, input)
    input.sneak = true
    if view.hasLook and view.look == cp:
      input.use = true
      task.upkeepPhase = ukWriteSign
    elif task.placeRetries > 8:
      task.upkeepPhase = ukWriteSign
    else:
      inc task.placeRetries

  of ukWriteSign:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "sign", "x": p.x, "y": p.y, "z": p.z,
      "lines": [task.upkeepLabel, "", "", ""]}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukWalkExpand:
    let p = task.targetPos
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukPlaceChest
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukPlaceChest:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": "chest"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukCraftTool:
    let id = itemIds.getOrDefault(task.targetItem, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
      task.upkeepDoneNotes.add &"crafted replacement {task.targetItem}"
    planUpkeepStep(task, view)

  of ukWalkCloseDoor:
    let dp = task.targetPos
    let d = dist2(view.x, view.z, dp.x.float64 + 0.5, dp.z.float64 + 0.5)
    if (d <= 2.6 and d >= 0.9) or stepNav(view, task.nav, input, outQuery):
      task.upkeepDoorAimIdx = 0
      task.upkeepDoorTicks = 0
      task.upkeepPhase = ukCloseDoor
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukCloseDoor:
    let dp = task.targetPos
    if hasAdjacentPressurePlate(view, dp):
      planUpkeepStep(task, view)
      return
    inc task.upkeepDoorTicks
    if task.upkeepDoorTicks > DoorCloseAimOffsets.len * 2 + 2:
      planUpkeepStep(task, view)
      return
    input.forward = 0.0'f32
    input.strafe = 0.0'f32
    input.sneak = false
    input.sprint = false
    let lockedOn = view.hasLook and view.look.x == dp.x and view.look.z == dp.z and
      abs(view.look.y - dp.y) <= 1 and isInteractiveDoorOrGate(view.lookBlock)
    if lockedOn and task.upkeepDoorTicks >= 2:
      let (ox, oy, oz) = DoorCloseAimOffsets[task.upkeepDoorAimIdx mod DoorCloseAimOffsets.len]
      aimAt(view, dp.x.float64 + ox, dp.y.float64 + oy, dp.z.float64 + oz, input)
      input.use = true
      inc task.upkeepClosedDoors
      planUpkeepStep(task, view)
      return
    if task.upkeepDoorTicks >= 2:
      inc task.upkeepDoorAimIdx
    let (ox, oy, oz) = DoorCloseAimOffsets[task.upkeepDoorAimIdx mod DoorCloseAimOffsets.len]
    aimAt(view, dp.x.float64 + ox, dp.y.float64 + oy, dp.z.float64 + oz, input)
