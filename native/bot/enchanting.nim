## Multi-step survival enchanting skill in Nim.
## Locates or crafts an enchanting table (paper -> book -> enchanting_table),
## places optional bookshelves, gathers lapis lazuli and unenchanted gear from
## ordinary chests (or crafts gear), enchants at the table using real vanilla
## lapis + XP levels, equips enchanted armor, or tosses enchanted gear to the player.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  BookshelfRing: array[15, tuple[dx, dy, dz: int]] = [
    (-2, 0, -2), (-1, 0, -2), (0, 0, -2), (1, 0, -2), (2, 0, -2),
    (-2, 0, -1), (2, 0, -1),
    (-2, 0,  0), (2, 0,  0),
    (-2, 0,  1), (2, 0,  1),
    (-2, 0,  2), (-1, 0,  2), (1, 0,  2), (2, 0,  2)
  ]

proc normalizeEnchantRequest(raw: string): string =
  ## Normalize a requested gear target name.
  result = raw.strip().toLowerAscii().replace(' ', '_')
  result.removePrefix("minecraft:")
  case result
  of "", "gear", "set", "kit", "enchanted_gear": result = "gear"
  of "armor", "armour", "enchanted_armor": result = "armor"
  of "tools", "enchanted_tools": result = "tools"
  of "pick", "pickaxes": result = "pickaxe"
  of "swords": result = "sword"
  of "axes": result = "axe"
  of "shovels": result = "shovel"
  of "helmets": result = "helmet"
  of "chestplates": result = "chestplate"
  of "leggings": result = "leggings"
  of "boots": result = "boots"
  else: discard

proc countAvail(have: Table[string, int], chests: seq[ChestInfo], item: string): int =
  ## Sum carried + ordinary loaded chest stock for one item.
  result = have.getOrDefault(item)
  for c in chests:
    result += c.items.getOrDefault(item)

proc pullEnchantItem(task: var BotTask, virtualHave: var Table[string, int],
    item: string, need: int): int =
  ## Queue withdrawals from nearest ordinary chests; returns remaining shortfall.
  var deficit = need - virtualHave.getOrDefault(item)
  if deficit <= 0: return 0
  for i in 0 ..< task.chests.len:
    if deficit <= 0: break
    let avail = task.chests[i].items.getOrDefault(item)
    if avail > 0:
      let take = min(deficit, avail)
      task.withdrawQueue.add (task.chests[i].pos, item, take)
      task.chests[i].items[item] = avail - take
      virtualHave[item] = virtualHave.getOrDefault(item) + take
      deficit -= take
  deficit

proc pickWoodForEnchant(have: Table[string, int], chests: seq[ChestInfo], fallback: string): string =
  ## Pick whichever wood species has available planks or logs.
  var best = fallback
  var bestScore = have.getOrDefault(fallback & "_planks") + have.getOrDefault(fallback & "_log") * 4
  for k, v in have:
    if k.endsWith("_planks") and v > bestScore:
      best = k[0 ..< k.len - "_planks".len]; bestScore = v
    elif k.endsWith("_log") and v * 4 > bestScore:
      best = k[0 ..< k.len - "_log".len]; bestScore = v * 4
  for c in chests:
    for k, v in c.items:
      if k.endsWith("_planks") and v > bestScore:
        best = k[0 ..< k.len - "_planks".len]; bestScore = v
      elif k.endsWith("_log") and v * 4 > bestScore:
        best = k[0 ..< k.len - "_log".len]; bestScore = v * 4
  best

proc gearIngredients(item: string): seq[tuple[item: string, count: int]] =
  ## Return crafting ingredients for iron/diamond tools and armor.
  case item
  of "iron_pickaxe": @[("iron_ingot", 3), ("stick", 2)]
  of "iron_sword": @[("iron_ingot", 2), ("stick", 1)]
  of "iron_axe": @[("iron_ingot", 3), ("stick", 2)]
  of "iron_shovel": @[("iron_ingot", 1), ("stick", 2)]
  of "iron_helmet": @[("iron_ingot", 5)]
  of "iron_chestplate": @[("iron_ingot", 8)]
  of "iron_leggings": @[("iron_ingot", 7)]
  of "iron_boots": @[("iron_ingot", 4)]
  of "diamond_pickaxe": @[("diamond", 3), ("stick", 2)]
  of "diamond_sword": @[("diamond", 2), ("stick", 1)]
  of "diamond_axe": @[("diamond", 3), ("stick", 2)]
  of "diamond_shovel": @[("diamond", 1), ("stick", 2)]
  of "diamond_helmet": @[("diamond", 5)]
  of "diamond_chestplate": @[("diamond", 8)]
  of "diamond_leggings": @[("diamond", 7)]
  of "diamond_boots": @[("diamond", 4)]
  else: @[]

proc startEnchanting*(task: var BotTask, view: ActorView, target = "gear",
    deliverPlayer = "", recipient = "") =
  ## Start the multi-step survival enchanted-gear workflow.
  let clean = normalizeEnchantRequest(target)
  task = BotTask(
    kind: tkEnchantGear,
    status: &"checking XP and enchanting supplies for {clean}",
    startedTick: view.tick,
    deadlineTick: view.tick + 4800,
    targetItem: clean,
    enchantPhase: enCheckSurvival,
    deliverPlayer: deliverPlayer.strip(),
    woodPrefix: view.findAnyWoodPrefix(),
    replyRecipient: recipient
  )

proc planEnchanting(task: var BotTask, view: ActorView) =
  ## Plan enchanting table crafting/placement, bookshelf setup, lapis, and gear crafting.
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)
  task.enchantTargets.setLen(0)
  task.enchantIdx = 0
  task.enchantApplied.setLen(0)

  var have: Table[string, int]
  for entry in view.inventory:
    have[entry.item] = have.getOrDefault(entry.item) + entry.count

  task.woodPrefix = pickWoodForEnchant(have, task.chests, task.woodPrefix)
  let planks = task.woodPrefix & "_planks"
  let logItem = task.woodPrefix & "_log"
  var virtualHave = have
  var missing: seq[string]
  var totalPlanksNeed = 0

  # 1. Resolve target item(s) to enchant.
  let spareDiamonds = countAvail(have, task.chests, "diamond") - (if task.enchantTablePos.isNone: 2 else: 0)
  let tier = if spareDiamonds >= 10: "diamond" else: "iron"
  case task.targetItem
  of "gear":
    task.enchantTargets = @[tier & "_pickaxe", tier & "_sword", tier & "_chestplate",
      tier & "_helmet", tier & "_leggings", tier & "_boots"]
  of "armor":
    task.enchantTargets = @[tier & "_chestplate", tier & "_helmet", tier & "_leggings", tier & "_boots"]
  of "tools":
    task.enchantTargets = @[tier & "_pickaxe", tier & "_sword", tier & "_axe"]
  of "pickaxe", "sword", "axe", "shovel", "helmet", "chestplate", "leggings", "boots":
    let singleTier = if spareDiamonds >= 8: "diamond" else: "iron"
    task.enchantTargets = @[singleTier & "_" & task.targetItem]
  else:
    task.enchantTargets = @[task.targetItem]

  # 2. Ensure an enchanting table exists (find existing, withdraw from chest, or craft paper -> book -> table).
  if task.enchantTablePos.isNone and virtualHave.getOrDefault("enchanting_table") == 0:
    if pullEnchantItem(task, virtualHave, "enchanting_table", 1) > 0:
      let obsShort = pullEnchantItem(task, virtualHave, "obsidian", 4)
      if obsShort > 0: missing.add &"{obsShort} obsidian"
      let diaShort = pullEnchantItem(task, virtualHave, "diamond", 2)
      if diaShort > 0: missing.add &"{diaShort} diamond"
      if pullEnchantItem(task, virtualHave, "book", 1) > 0:
        let leatherShort = pullEnchantItem(task, virtualHave, "leather", 1)
        if leatherShort > 0: missing.add &"{leatherShort} leather"
        if pullEnchantItem(task, virtualHave, "paper", 3) > 0:
          let caneShort = pullEnchantItem(task, virtualHave, "sugar_cane", 3)
          if caneShort > 0: missing.add &"{caneShort} sugar_cane (or 3 paper)"
          else: task.craftQueue.add ("paper", 1)
        task.craftQueue.add ("book", 1)
      if missing.len == 0:
        task.craftQueue.add ("enchanting_table", 1)

  if missing.len > 0:
    task.finished = true
    task.ok = false
    task.message = "I don't see an enchanting table nearby yet—to craft one we still need " & missing.join(", ") & "."
    return

  # 3. Pull any available bookshelves from ordinary chests (up to 15) to boost enchantment power.
  let shelfAvail = countAvail(have, task.chests, "bookshelf")
  if shelfAvail > 0 and virtualHave.getOrDefault("bookshelf") < 15:
    discard pullEnchantItem(task, virtualHave, "bookshelf", min(15, shelfAvail))

  # 4. Pull lapis lazuli (up to 3 per item, at least 1 required).
  let lapisWant = clamp(task.enchantTargets.len * 3, 3, 64)
  let lapisAvail = countAvail(have, task.chests, "lapis_lazuli")
  if lapisAvail <= 0:
    task.finished = true
    task.ok = false
    task.message = "I need lapis lazuli to enchant gear, and there isn't any in my inventory or chests yet."
    return
  discard pullEnchantItem(task, virtualHave, "lapis_lazuli", min(lapisWant, lapisAvail))

  # 5. Prepare each target item (filter to items we actually have or can craft).
  var readyTargets: seq[string]
  var gearMissing: seq[string]
  for item in task.enchantTargets:
    if virtualHave.getOrDefault(item) > 0:
      readyTargets.add item
      continue
    if pullEnchantItem(task, virtualHave, item, 1) == 0:
      readyTargets.add item
      continue
    let ings = gearIngredients(item)
    if ings.len == 0:
      gearMissing.add item
      continue
    var canCraft = true
    for ing in ings:
      if ing.item == "stick":
        let stickHave = countAvail(virtualHave, task.chests, "stick")
        let plankHave = countAvail(virtualHave, task.chests, planks) + countAvail(virtualHave, task.chests, logItem) * 4
        if stickHave < ing.count and plankHave < 2:
          canCraft = false
      elif countAvail(virtualHave, task.chests, ing.item) < ing.count:
        canCraft = false
    if not canCraft:
      gearMissing.add item
      continue
    for ing in ings:
      if ing.item == "stick":
        let stickShort = pullEnchantItem(task, virtualHave, "stick", ing.count)
        if stickShort > 0:
          let batches = (stickShort + 3) div 4
          task.craftQueue.add ("stick", batches)
          virtualHave["stick"] = virtualHave.getOrDefault("stick") + batches * 4
          totalPlanksNeed += batches * 2
        virtualHave["stick"] = max(0, virtualHave.getOrDefault("stick") - ing.count)
      else:
        discard pullEnchantItem(task, virtualHave, ing.item, ing.count)
        virtualHave[ing.item] = max(0, virtualHave.getOrDefault(ing.item) - ing.count)
    task.craftQueue.add (item, 1)
    readyTargets.add item

  if readyTargets.len == 0:
    task.finished = true
    task.ok = false
    task.message = "Missing gear or ingots to craft and enchant: " & gearMissing.join(", ") & "."
    return
  task.enchantTargets = readyTargets

  # 6. Ensure planks/crafting_table for any queued crafts.
  if task.craftQueue.len > 0 and task.tablePos.isNone and virtualHave.getOrDefault("crafting_table") == 0:
    if pullEnchantItem(task, virtualHave, "crafting_table", 1) > 0:
      task.craftQueue.insert(("crafting_table", 1), 0)
      totalPlanksNeed += 4
  if totalPlanksNeed > 0:
    let pShort = pullEnchantItem(task, virtualHave, planks, totalPlanksNeed)
    if pShort > 0:
      let logNeed = (pShort + 3) div 4
      discard pullEnchantItem(task, virtualHave, logItem, logNeed)
      task.craftQueue.insert((planks, logNeed), 0)

  task.craftBatchesDone = 0
  if task.withdrawQueue.len > 0:
    let w = task.withdrawQueue[0]
    task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
    task.enchantPhase = enWalkChest
    task.status = &"gathering {w.item} for enchanting"
  elif task.craftQueue.len > 0:
    task.enchantPhase = enCraft
    task.status = "crafting enchanting gear"
  elif task.enchantTablePos.isNone:
    task.enchantPhase = enPlaceTable
    task.status = "placing enchanting table"
  elif view.countCarried("bookshelf") > 0:
    task.bookshelfIdx = 0
    task.enchantPhase = enPlaceBookshelves
    task.status = "placing bookshelves around enchanting table"
  else:
    let tp = task.enchantTablePos.get()
    task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
    task.enchantPhase = enWalkEnchantTable
    task.status = "walking to enchanting table"

proc nextPhaseAfterCraft(task: var BotTask, view: ActorView) =
  ## Transition cleanly from crafting to table placement, bookshelves, or enchanting.
  if task.enchantTablePos.isNone:
    task.enchantPhase = enPlaceTable
    task.status = "placing enchanting table"
  elif view.countCarried("bookshelf") > 0:
    task.bookshelfIdx = 0
    task.enchantPhase = enPlaceBookshelves
    task.status = "placing bookshelves"
  else:
    let tp = task.enchantTablePos.get()
    task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
    task.enchantPhase = enWalkEnchantTable
    task.status = "walking to enchanting table"

proc finishEnchanting(task: var BotTask, view: ActorView, tossed = false) =
  ## Report the actual enchanted items & enchantments applied.
  task.finished = true
  task.ok = task.enchantApplied.len > 0
  if task.enchantApplied.len > 0:
    let list = task.enchantApplied.join("; ")
    task.message = if tossed:
      &"Enchanted {list} and tossed it to you!"
    elif task.deliverPlayer != "":
      &"Enchanted {list}—I'm holding it for you."
    else:
      &"Got enchanted gear ready: {list}."
  else:
    task.message = &"I have the enchanting table and supplies ready, but need more XP levels (currently level {task.xpLevel})."

proc handleEnchantReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the enchanting workflow.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.enchantPhase
  of enCheckSurvival:
    try:
      let doc = parseJson(reply)
      task.xpLevel = doc{"experienceLevel"}.getInt(0)
    except CatchableError:
      task.xpLevel = 0
    task.enchantPhase = enCheckChests

  of enCheckChests:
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
    task.enchantPhase = enFindTable

  of enFindTable:
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray and doc["rows"].len > 0:
        let row = doc["rows"][0]
        task.enchantTablePos = some((row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt()))
    except CatchableError:
      discard
    task.enchantPhase = enFindCraftTable

  of enFindCraftTable:
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray and doc["rows"].len > 0:
        let row = doc["rows"][0]
        task.tablePos = some((row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt()))
    except CatchableError:
      discard
    planEnchanting(task, view)

  of enWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.enchantPhase = enWalkChest
      task.status = &"gathering {nextW.item} for enchanting"
    elif task.craftQueue.len > 0:
      task.enchantPhase = enCraft
      task.status = "crafting enchanting gear"
    else:
      nextPhaseAfterCraft(task, view)

  of enCraft:
    # Response to placing a temporary crafting table.
    try:
      if parseJson(reply){"ok"}.getBool():
        task.tablePos = some(task.targetPos)
    except CatchableError:
      discard

  of enPlaceTable:
    var ok = false
    try: ok = parseJson(reply){"ok"}.getBool()
    except CatchableError: discard
    if ok:
      task.enchantTablePos = some(task.targetPos)
      task.placeRetries = 0
      nextPhaseAfterCraft(task, view)
    else:
      inc task.placeRetries
      if task.placeRetries >= 4:
        task.finished = true
        task.ok = false
        task.message = "Couldn't find an open spot right here to place the enchanting table."

  of enPlaceBookshelves:
    inc task.bookshelfIdx
    if task.bookshelfIdx >= BookshelfRing.len or view.countCarried("bookshelf") <= 0:
      let tp = task.enchantTablePos.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.enchantPhase = enWalkEnchantTable
      task.status = "walking to enchanting table"

  of enEnchant:
    var ok = false
    var err = ""
    var enchants: seq[string]
    try:
      let doc = parseJson(reply)
      ok = doc{"ok"}.getBool()
      err = doc{"error"}.getStr()
      if doc{"experienceLevel"} != nil:
        task.xpLevel = doc["experienceLevel"].getInt(task.xpLevel)
      if doc{"enchantments"} != nil and doc["enchantments"].kind == JArray:
        for e in doc["enchantments"]:
          enchants.add e.getStr().replace('_', ' ')
    except CatchableError:
      discard
    if ok:
      let label = task.enchantTargets[task.enchantIdx].replace('_', ' ')
      if enchants.len > 0:
        task.enchantApplied.add &"{label} ({enchants.join(\", \")})"
      else:
        task.enchantApplied.add label
      inc task.enchantIdx
      if task.enchantIdx < task.enchantTargets.len and view.countCarried("lapis_lazuli") > 0:
        return
      # Finished enchanting all affordable targets.
      if task.deliverPlayer != "":
        task.enchantPhase = enWalkPlayer
      else:
        task.enchantPhase = enEquipArmor
    elif "no unenchanted" in err.toLowerAscii():
      # Piece is already enchanted (e.g. from an earlier run) — move on to the next target!
      inc task.enchantIdx
      if task.enchantIdx < task.enchantTargets.len and view.countCarried("lapis_lazuli") > 0:
        return
      if task.deliverPlayer != "": task.enchantPhase = enWalkPlayer
      else: task.enchantPhase = enEquipArmor
    else:
      # Out of XP or lapis—wrap up cleanly with whatever was enchanted so far.
      if task.enchantApplied.len > 0:
        if task.deliverPlayer != "": task.enchantPhase = enWalkPlayer
        else: task.enchantPhase = enEquipArmor
      else:
        task.finished = true
        task.ok = false
        task.message = if err != "": &"Couldn't enchant yet: {err}."
          else: &"Need more XP levels (currently level {task.xpLevel}) or lapis lazuli to enchant."

  of enEquipArmor:
    finishEnchanting(task, view)

  of enDrop:
    finishEnchanting(task, view, tossed = true)

  else:
    discard

proc stepEnchanting*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Advance the survival enchanting workflow by one game tick.
  if view.tick >= task.deadlineTick:
    finishEnchanting(task, view)
    return
  if task.waitingQueryId != 0: return

  case task.enchantPhase
  of enCheckSurvival:
    outQuery = some(BotQueryReq(kind: "survival", payload: "{}", radius: 0))

  of enCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of enFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "enchanting_table", radius: 32))

  of enFindCraftTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 32))

  of enWalkChest:
    if task.withdrawQueue.len == 0:
      if task.craftQueue.len > 0: task.enchantPhase = enCraft
      else: nextPhaseAfterCraft(task, view)
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.enchantPhase = enWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of enWithdraw:
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": w.count
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of enWalkCraftTable:
    if task.tablePos.isNone:
      task.enchantPhase = enCraft
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.enchantPhase = enCraft
    elif task.nav.failed:
      task.tablePos = none(BlockPos)
      task.enchantPhase = enCraft

  of enCraft:
    if task.craftQueue.len == 0:
      nextPhaseAfterCraft(task, view)
      return
    let (item, batches) = task.craftQueue[0]
    let needs3x3 = not (item.endsWith("_planks") or item in ["stick", "crafting_table", "book"])
    if needs3x3:
      if task.tablePos.isNone and view.countCarried("crafting_table") > 0:
        let px = floor(view.x).int + 1
        let py = floor(view.y).int
        let pz = floor(view.z).int
        task.targetPos = (px, py, pz)
        aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
        let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "crafting_table"}
        outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
        return
      if task.tablePos.isSome:
        let tp = task.tablePos.get()
        if dist3(view.x, view.y + EyeHeight, view.z,
            tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5) > 4.2:
          task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
          task.enchantPhase = enWalkCraftTable
          return
    let id = itemIds.getOrDefault(item, 0)
    if id <= 0:
      task.craftQueue.delete(0)
      task.craftBatchesDone = 0
      return
    input.craft = true
    input.craftItem = id
    inc task.craftBatchesDone
    if task.craftBatchesDone >= batches:
      task.craftQueue.delete(0)
      task.craftBatchesDone = 0

  of enPlaceTable:
    if view.countCarried("enchanting_table") <= 0:
      task.finished = true
      task.ok = false
      task.message = "Couldn't craft the enchanting table (check crafting table or ingredients)."
      return
    const tableOffsets = [(2, 0), (-2, 0), (0, 2), (0, -2)]
    let (dx, dz) = tableOffsets[task.placeRetries mod 4]
    let px = floor(view.x).int + dx
    let py = floor(view.y).int
    let pz = floor(view.z).int + dz
    task.targetPos = (px, py, pz)
    aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "enchanting_table"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of enPlaceBookshelves:
    if task.enchantTablePos.isNone or task.bookshelfIdx >= BookshelfRing.len or view.countCarried("bookshelf") <= 0:
      let tp = task.enchantTablePos.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.enchantPhase = enWalkEnchantTable
      return
    let tp = task.enchantTablePos.get()
    let off = BookshelfRing[task.bookshelfIdx]
    let bp: BlockPos = (tp.x + off.dx, tp.y + off.dy, tp.z + off.dz)
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      bp.x.float64 + 0.5, bp.y.float64 + 0.5, bp.z.float64 + 0.5)
    if d > 4.2:
      task.nav = initNav(bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5, 3.2)
      discard stepNav(view, task.nav, input, outQuery)
      return
    aimAt(view, bp.x.float64 + 0.5, bp.y.float64 + 0.5, bp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": bp.x, "y": bp.y, "z": bp.z, "item": "bookshelf"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of enWalkEnchantTable:
    if task.enchantTablePos.isNone:
      finishEnchanting(task, view)
      return
    let tp = task.enchantTablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.enchantPhase = enEnchant
      task.status = "enchanting gear"
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = "Couldn't reach the enchanting table."

  of enEnchant:
    if task.enchantIdx >= task.enchantTargets.len or task.enchantTablePos.isNone:
      if task.deliverPlayer != "": task.enchantPhase = enWalkPlayer
      else: task.enchantPhase = enEquipArmor
      return
    let tp = task.enchantTablePos.get()
    aimAt(view, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5, input)
    let req = %*{
      "action": "enchant",
      "x": tp.x, "y": tp.y, "z": tp.z,
      "item": task.enchantTargets[task.enchantIdx]
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of enEquipArmor:
    let px = floor(view.x).int
    let py = floor(view.y).int
    let pz = floor(view.z).int
    let req = %*{"action": "equipArmor", "x": px, "y": py, "z": pz}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of enWalkPlayer:
    var target: Option[PlayerInfo]
    for p in view.players:
      if p.name.cmpIgnoreCase(task.deliverPlayer) == 0:
        target = some(p)
        break
    if target.isNone or dist3(view.x, view.y, view.z, target.get().x, target.get().y, target.get().z) > 48.0:
      finishEnchanting(task, view)
      return
    let p = target.get()
    if dist3(view.x, view.y, view.z, p.x, p.y, p.z) <= 3.0:
      aimAt(view, p.x, p.y + 1.1, p.z, input)
      task.enchantPhase = enDrop
      return
    task.nav = initNav(p.x, p.y, p.z, 2.5)
    if stepNav(view, task.nav, input, outQuery):
      task.enchantPhase = enDrop
    elif task.nav.failed:
      finishEnchanting(task, view)

  of enDrop:
    let px = floor(view.x).int
    let py = floor(view.y).int
    let pz = floor(view.z).int
    let item = if task.enchantTargets.len > 0: task.enchantTargets[0] else: task.targetItem
    let req = %*{"action": "dropItem", "x": px, "y": py, "z": pz, "item": item, "count": 1}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
