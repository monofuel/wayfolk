## Efficient autonomous base upkeep skill in Nim (#8).
## Performs a batched base inspection across ordinary loaded chests (zero permissions):
##   1. Empties any chest labeled "Dropoff" by sorting items into matching labeled chests.
##   2. Auto-crafts/withdraws wooden signs and labels unlabeled chests by dominant item category.
##   3. Expands nearly full chests by placing an adjacent chest.
##   4. Replenishes low pickaxe stock when supplies exist.
##   5. Assembles & equips a baseline combat kit (sword, offhand shield, iron armor, food, torches)
##      without downgrading better/enchanted gear or draining chest reserves.
##   6. Closes wooden base doors left open nearby.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, storage_sites, types]

const
  UpkeepCookedFoods = [
    "cooked_beef", "cooked_porkchop", "cooked_mutton", "cooked_salmon", "cooked_cod",
    "cooked_chicken", "cooked_rabbit", "baked_potato", "bread", "golden_carrot", "pumpkin_pie"
  ]
  UpkeepWoodKinds = ["oak", "spruce", "birch", "dark_oak", "jungle", "acacia", "mangrove", "cherry"]
  UpkeepIronArmorReserve = 2
  UpkeepFoodReserve = 4
  UpkeepTorchReserve = 4
  UpkeepArrowReserve = 4
  UpkeepFlintReserve = 2
  UpkeepFeatherReserve = 2

proc upkeepArmorTier(item: string): int =
  ## Material tier for worn/carried armor (0=none, 1=leather, 2=gold/chain, 3=iron/turtle, 4=diamond, 5=netherite).
  if item.startsWith("netherite_"): 5
  elif item.startsWith("diamond_"): 4
  elif item.startsWith("iron_") or item == "turtle_helmet": 3
  elif item.startsWith("chainmail_") or item.startsWith("golden_"): 2
  elif item.startsWith("leather_"): 1
  else: 0

proc upkeepWeaponTier(item: string): int =
  ## Combat weapon tier so baseline kit prep never downgrades existing diamond/netherite/iron weapons.
  case item
  of "netherite_sword": 5
  of "diamond_sword", "netherite_axe": 4
  of "iron_sword", "diamond_axe", "trident": 3
  of "stone_sword", "iron_axe": 2
  of "wooden_sword", "golden_sword", "stone_axe": 1
  else: 0

proc bestCarriedWeaponTier(view: ActorView): int =
  for e in view.inventory:
    let t = upkeepWeaponTier(e.item)
    if t > result: result = t

proc isNearlyBroken(damage, maxDamage: int, enchanted: bool): bool =
  ## True when an unenchanted damageable combat item has <= 15% remaining durability (or <= 2 uses left).
  if enchanted or maxDamage <= 0: return false
  let rem = max(0, maxDamage - damage)
  (rem * 100 <= maxDamage * 15) or rem <= 2

proc findFreshWeaponSlot(view: ActorView, excludeSlot: int): int =
  ## Return the best carried sword slot other than `excludeSlot` (used to swap a freshly crafted/pulled sword to slot 0).
  const swords = ["netherite_sword", "diamond_sword", "iron_sword", "stone_sword"]
  for sName in swords:
    for e in view.inventory:
      if e.item == sName and e.count > 0 and e.slot != excludeSlot:
        return e.slot
  -1

proc countCarriedCookedFood(view: ActorView): int =
  for e in view.inventory:
    if e.item in UpkeepCookedFoods or e.item in ["golden_apple", "enchanted_golden_apple"]:
      result += e.count

proc hasCarriedArmorForSlot(view: ActorView, slotIdx: int): bool =
  let suf = case slotIdx
    of 0: "_helmet"
    of 1: "_chestplate"
    of 2: "_leggings"
    else: "_boots"
  for e in view.inventory:
    if e.item.endsWith(suf) and e.count > 0:
      return true
  false

proc addCoalescedWithdraw(queue: var seq[tuple[pos: BlockPos, item: string, count: int]],
    pos: BlockPos, item: string, count: int) =
  ## Append a chest withdrawal, merging with an existing entry for the same chest and item.
  if count <= 0: return
  for i in 0 ..< queue.len:
    if queue[i].pos == pos and queue[i].item == item:
      queue[i].count += count
      return
  queue.add (pos, item, count)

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
    if c.labels.len > 0 and c.pos == pos:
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

proc estChestUsedSlots(c: ChestInfo): int =
  ## Estimate how many of a chest's slots are occupied (tools/armor/weapons = 1/stack, most items = 64/stack).
  for itName, cnt in c.items:
    if cnt <= 0: continue
    let clean = itName.toLowerAscii()
    let maxStack =
      if clean.endsWith("_pickaxe") or clean.endsWith("_axe") or clean.endsWith("_shovel") or
          clean.endsWith("_sword") or clean.endsWith("_hoe") or clean.endsWith("_helmet") or
          clean.endsWith("_chestplate") or clean.endsWith("_leggings") or clean.endsWith("_boots") or
          clean in ["shield", "bow", "crossbow", "trident", "fishing_rod", "shears", "flint_and_steel",
            "water_bucket", "lava_bucket", "milk_bucket", "saddle", "totem_of_undying", "enchanted_book"]:
        1
      elif clean in ["ender_pearl", "egg", "snowball", "bucket", "honey_bottle"] or clean.endsWith("_sign"):
        16
      else:
        64
    result += (cnt + maxStack - 1) div maxStack

proc findSortDestination*(chests: seq[ChestInfo], srcPos: BlockPos, item: string,
    skipped: seq[BlockPos] = @[]): Option[BlockPos] =
  ## Find the best non-Dropoff destination chest for sorting `item` out of a Dropoff chest.
  let cat = classifyItemCategory(item)
  let valuable = isValuableItem(item)
  var bestScore = -1
  for c in chests:
    if c.pos == srcPos or isDropoffChest(c) or c.pos in skipped: continue
    # Skip partner half of the same Dropoff double chest.
    if c.pos.y == srcPos.y and abs(c.pos.x - srcPos.x) + abs(c.pos.z - srcPos.z) == 1: continue
    let usedSlots = estChestUsedSlots(c)
    if (c.items.len >= 26 or usedSlots >= 26) and c.items.getOrDefault(item) <= 0: continue
    if usedSlots >= 53: continue  # Even a double chest (54 slots) is full.
    var sc = 1
    if valuable and isVaultChest(c): sc = 160
    elif labelMatchesCategory(c.labels, cat): sc = 100
    elif c.labels.len == 0 and c.items.getOrDefault(item) > 0: sc = 70
    elif labelMatchesCategory(c.labels, "Misc"): sc = 40
    elif c.labels.len == 0: sc = 25
    elif c.labels.len > 0: sc = -10  # Never dump items into a chest explicitly labeled for another category!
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

proc startChestLabel*(task: var BotTask, view: ActorView, p: BlockPos, label, recipient: string): bool =
  ## Limit an explicit label repair to one existing chest and one carried sign.
  if task.kind != tkNone and not task.finished: return false
  if label.len notin 1..28 or label.contains({'\0'..'\31'}): return false
  for entry in view.inventory:
    if entry.count > 0 and entry.item.endsWith("_sign") and not entry.item.endsWith("_hanging_sign"):
      task = BotTask(kind: tkBaseUpkeep, startedTick: view.tick, deadlineTick: view.tick + 400,
        labelOnly: true, targetChest: some(p), upkeepLabel: label, targetItem: entry.item,
        replyRecipient: recipient, upkeepPhase: ukChestFace, status: "checking chest front")
      return true

proc finishUpkeep(task: var BotTask) =
  ## Complete the upkeep pass with an honest summary of actual changes made.
  task.finished = true
  task.ok = true
  if task.upkeepSortedItems > 0:
    task.upkeepDoneNotes.add &"sorted {task.upkeepSortedItems} item(s) from Dropoff"
  if task.upkeepStashedItems > 0:
    task.upkeepDoneNotes.add &"stashed {task.upkeepStashedItems} excess item(s) into base chests"
  if task.upkeepClosedDoors > 0:
    task.upkeepDoneNotes.add &"closed {task.upkeepClosedDoors} open door(s)"
  if task.upkeepDoneNotes.len > 0:
    task.message = "Base upkeep done: " & task.upkeepDoneNotes.join("; ") & "."
  else:
    task.message = "Checked base storage, tools, doors, and labels—everything looks in good shape."

proc planUpkeepStep(task: var BotTask, view: ActorView) =
  ## Pick the next concrete base upkeep improvement from observed chests and inventory.
  if task.labelOnly:
    task.finished = true
    task.ok = task.upkeepDoneNotes.len == 1
    task.message = if task.ok: task.upkeepDoneNotes[0] else: "Couldn't verify the label on the chest front."
    return
  # 1. Empty any chest labeled "Dropoff" by sorting items into matching labeled chests.
  for i in 0 ..< task.chests.len:
    if not isDropoffChest(task.chests[i]) or task.chests[i].pos in task.skippedTrees: continue
    for item, avail in task.chests[i].items:
      if avail <= 0: continue
      let dest = findSortDestination(task.chests, task.chests[i].pos, item, task.skippedTrees)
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

  # 1b. Also migrate obviously misplaced items out of mismatched labeled chests (e.g. cobble/ores/wheat
  #     stuck in a "Wood" chest, or copper/coal stuck in "Food & Crops") into matching category/Vault chests.
  if task.upkeepSortedItems < 256:
    for i in 0 ..< task.chests.len:
      let src = task.chests[i]
      if src.labels.len == 0 or isDropoffChest(src) or isVaultChest(src) or src.pos in task.skippedTrees: continue
      for item, avail in src.items:
        if avail <= 0: continue
        let cat = classifyItemCategory(item)
        if labelMatchesCategory(src.labels, cat) or labelMatchesCategory(src.labels, "Misc"): continue
        let dest = findSortDestination(task.chests, src.pos, item, task.skippedTrees)
        if dest.isNone: continue
        # Only migrate when the destination is genuinely better (matching label, Vault, or unlabeled).
        var destMatches = false
        for dc in task.chests:
          if dc.pos == dest.get():
            destMatches = (isValuableItem(item) and isVaultChest(dc)) or labelMatchesCategory(dc.labels, cat) or dc.labels.len == 0
            break
        if not destMatches: continue
        let take = min(64, avail)
        task.targetChest = some(src.pos)
        task.upkeepSortDest = dest
        task.upkeepSortItem = item
        task.upkeepSortCount = take
        task.nav = initNav(src.pos.x.float64 + 0.5, src.pos.y.float64, src.pos.z.float64 + 0.5, 3.0)
        task.status = &"moving misplaced {take} {item} out of labeled chest"
        task.upkeepPhase = ukWalkDropoff
        return

  # 2. Label unlabeled chests (designating a "Dropoff" inbox first when >=3 chests exist and none is Dropoff).
  var hasAnyDropoff = false
  for c in task.chests:
    if isDropoffChest(c):
      hasAnyDropoff = true
      break
  var unlabeledIdx = -1
  var unlabeledCat = ""
  if not hasAnyDropoff and task.chests.len >= 3 and task.skippedTrees.len == 0:
    for i in 0 ..< task.chests.len:
      let p = task.chests[i].pos
      if hasAdjacentLabel(task.chests, p) or p in task.skippedTrees: continue
      if task.chests[i].items.len == 0:
        unlabeledIdx = i
        unlabeledCat = "Dropoff"
        break
  if unlabeledIdx < 0:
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
      task.upkeepPhase = ukChestFace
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

  # 3. Expand storage if any chest is getting full (>= 18 distinct types, >= 22 slots, or >= 1000 items) and
  #    no mostly-empty unlabeled/spare chest exists yet. Auto-withdraws or crafts a chest from base wood,
  #    then scans real air floor cells via ukScanExpand so we never place onto an existing double-chest half!
  var hasSpareChest = false
  for c in task.chests:
    if (c.items.len == 0 or c.labels.len == 0 or c.isDropoffChest) and c.items.len <= 8 and estChestUsedSlots(c) <= 12:
      hasSpareChest = true
      break
  if not hasSpareChest:
    var fullChestPos = none(BlockPos)
    for i in 0 ..< task.chests.len:
      var total = 0
      for _, cnt in task.chests[i].items: total += cnt
      if (task.chests[i].items.len >= 18 or estChestUsedSlots(task.chests[i]) >= 22 or total >= 1000) and
          task.chests[i].pos notin task.skippedTrees:
        fullChestPos = some(task.chests[i].pos)
        break
    if fullChestPos.isSome:
      let fp = fullChestPos.get()
      if view.countCarried("chest") > 0:
        task.targetChest = some(fp)
        task.status = "scanning for an open floor spot to place expansion chest"
        task.upkeepPhase = ukScanExpand
        return
      elif not task.upkeepExpandChecked:
        task.upkeepExpandChecked = true
        task.withdrawQueue.setLen(0)
        task.craftQueue.setLen(0)
        for c in task.chests:
          if c.items.getOrDefault("chest") > 0:
            task.withdrawQueue.add (c.pos, "chest", 1)
            break
        if task.withdrawQueue.len > 0:
          let w = task.withdrawQueue[0]
          task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
          task.status = "fetching a spare chest to expand base storage"
          task.upkeepPhase = ukWalkWithdrawSign
          return
        # Otherwise craft 1 chest (8 planks) from carried or chest wood.
        const expandWoods = ["spruce", "oak", "birch", "dark_oak", "jungle", "acacia", "mangrove", "cherry"]
        for wood in expandWoods:
          let planks = wood & "_planks"
          let logs = wood & "_log"
          var havePlanks = view.countCarried(planks)
          var haveLogs = view.countCarried(logs)
          var chestPlanks = 0
          var chestLogs = 0
          for c in task.chests:
            chestPlanks += c.items.getOrDefault(planks)
            chestLogs += c.items.getOrDefault(logs)
          if havePlanks + chestPlanks + (haveLogs + chestLogs) * 4 < 8:
            continue
          var remPlanks = max(0, 8 - havePlanks)
          if remPlanks > 0:
            for c in task.chests:
              if remPlanks <= 0: break
              let avail = c.items.getOrDefault(planks)
              if avail > 0:
                let take = min(remPlanks, avail)
                task.withdrawQueue.add (c.pos, planks, take)
                havePlanks += take
                remPlanks -= take
          let planksNeededFromLogs = max(0, 8 - havePlanks)
          let logsNeeded = (planksNeededFromLogs + 3) div 4
          var remLogs = max(0, logsNeeded - haveLogs)
          if remLogs > 0:
            for c in task.chests:
              if remLogs <= 0: break
              let avail = c.items.getOrDefault(logs)
              if avail > 0:
                let take = min(remLogs, avail)
                task.withdrawQueue.add (c.pos, logs, take)
                haveLogs += take
                remLogs -= take
          for _ in 0 ..< logsNeeded:
            task.craftQueue.add (planks, 4)
          task.craftQueue.add ("chest", 1)
          task.tablePos = none(BlockPos)
          if task.withdrawQueue.len > 0:
            let w = task.withdrawQueue[0]
            task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
            task.status = &"fetching {w.item} to craft an expansion chest"
            task.upkeepPhase = ukWalkWithdrawSign
          else:
            task.status = "finding crafting table to craft an expansion chest"
            task.upkeepPhase = ukFindTable
          return

  # 4. Replenish pickaxe if none carried and none in chests, using carried cobblestone/iron + sticks.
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

  # 5. Proactive combat readiness: assemble & equip a baseline kit from base chests when supplies exist
  #    (sword, offhand shield, iron armor for empty/weak slots, cooked food, torches) without downgrading
  #    existing diamond/netherite/enchanted gear or draining chest reserves.
  if not task.upkeepKitChecked:
    task.upkeepKitChecked = true
    task.withdrawQueue.setLen(0)
    task.craftQueue.setLen(0)
    task.upkeepNeedEquip = false

    # Snapshot chest inventory counts locally so virtual deductions respect reserves accurately.
    var stock = newSeq[Table[string, int]](task.chests.len)
    for i, c in task.chests:
      stock[i] = c.items

    template totalInChests(itemName: string): int =
      block:
        var tot = 0
        for s in stock:
          tot += s.getOrDefault(itemName)
        tot

    template pullWithReserve(itemName: string, wantAmt, reserveAmt: int): int =
      block:
        var pulled = 0
        if wantAmt > 0:
          let avail = max(0, totalInChests(itemName) - reserveAmt)
          var rem = min(wantAmt, avail)
          for ci in 0 ..< task.chests.len:
            if rem <= 0: break
            let cur = stock[ci].getOrDefault(itemName)
            if cur > 0:
              let take = min(rem, cur)
              stock[ci][itemName] = cur - take
              addCoalescedWithdraw(task.withdrawQueue, task.chests[ci].pos, itemName, take)
              rem -= take
              pulled += take
        pulled

    # Pick wood species with most available planks + logs for shield/stick crafting.
    var bestWood = "oak"
    var bestWoodUnits = -1
    for w in UpkeepWoodKinds:
      let pItem = w & "_planks"
      let lItem = w & "_log"
      let units = view.countCarried(pItem) + totalInChests(pItem) + (view.countCarried(lItem) + totalInChests(lItem)) * 4
      if units > bestWoodUnits:
        bestWoodUnits = units
        bestWood = w
    let plankItem = bestWood & "_planks"
    let logItem = bestWood & "_log"

    var carryIron = view.countCarried("iron_ingot")
    var carryCobble = view.countCarried("cobblestone")
    var carrySticks = view.countCarried("stick")
    var carryPlanks = view.countCarried(plankItem)
    var carryLogs = view.countCarried(logItem)

    template ensurePlanks(needAmt: int): bool =
      block:
        if carryPlanks < needAmt:
          let availTotal = carryPlanks + totalInChests(plankItem) + (carryLogs + totalInChests(logItem)) * 4
          if availTotal >= needAmt:
            if carryPlanks < needAmt:
              carryPlanks += pullWithReserve(plankItem, needAmt - carryPlanks, 0)
            if carryPlanks < needAmt:
              let logsNeeded = (needAmt - carryPlanks + 3) div 4
              if carryLogs < logsNeeded:
                carryLogs += pullWithReserve(logItem, logsNeeded - carryLogs, 0)
              if carryLogs >= logsNeeded:
                carryLogs -= logsNeeded
                task.craftQueue.add (plankItem, logsNeeded)
                carryPlanks += logsNeeded * 4
        carryPlanks >= needAmt

    template ensureSticks(needAmt: int): bool =
      block:
        if carrySticks < needAmt:
          carrySticks += pullWithReserve("stick", needAmt - carrySticks, 0)
        if carrySticks < needAmt and ensurePlanks(2):
          carryPlanks -= 2
          task.craftQueue.add ("stick", 1)
          carrySticks += 4
        carrySticks >= needAmt

    var kitItemsAdded = 0
    var carryDiamond = view.countCarried("diamond")

    # 5a. Diamond pickaxe progression FIRST when >= 3 diamonds are stocked (unlocks obsidian + fast deep mining).
    var willHaveDiamondPick = view.countCarried("diamond_pickaxe") > 0 or view.countCarried("netherite_pickaxe") > 0
    if not willHaveDiamondPick:
      if pullWithReserve("diamond_pickaxe", 1, 0) > 0:
        willHaveDiamondPick = true
        inc kitItemsAdded
      elif carryDiamond + totalInChests("diamond") >= 3 and ensureSticks(2):
        if carryDiamond < 3:
          carryDiamond += pullWithReserve("diamond", 3 - carryDiamond, 0)
        if carryDiamond >= 3:
          carryDiamond -= 3
          carrySticks -= 2
          task.craftQueue.add ("diamond_pickaxe", 1)
          willHaveDiamondPick = true
          inc kitItemsAdded

    # 5a2. Melee weapon progression: upgrade stone -> iron -> diamond as materials become available
    # (never downgrading existing enchanted or superior gear).
    let curHealthyWepTier = if task.upkeepHasGearAudit: task.upkeepHealthyWeaponTier else: bestCarriedWeaponTier(view)
    if curHealthyWepTier < 4:
      var gotWeapon = false
      if curHealthyWepTier < 4 and pullWithReserve("netherite_sword", 1, 0) > 0:
        gotWeapon = true
        inc kitItemsAdded
      elif curHealthyWepTier < 4 and pullWithReserve("diamond_sword", 1, 0) > 0:
        gotWeapon = true
        inc kitItemsAdded
      elif curHealthyWepTier < 4 and carryDiamond + totalInChests("diamond") >= 2 and
          (willHaveDiamondPick or carryDiamond + totalInChests("diamond") >= 5) and ensureSticks(1):
        if carryDiamond < 2:
          carryDiamond += pullWithReserve("diamond", 2 - carryDiamond, 0)
        if carryDiamond >= 2:
          carryDiamond -= 2
          carrySticks -= 1
          task.craftQueue.add ("diamond_sword", 1)
          gotWeapon = true
          inc kitItemsAdded
      elif curHealthyWepTier < 3 and pullWithReserve("iron_sword", 1, 0) > 0:
        gotWeapon = true
        inc kitItemsAdded
      elif curHealthyWepTier < 3 and carryIron + totalInChests("iron_ingot") >= 2 and ensureSticks(1):
        if carryIron < 2:
          carryIron += pullWithReserve("iron_ingot", 2 - carryIron, 0)
        if carryIron >= 2:
          carryIron -= 2
          carrySticks -= 1
          task.craftQueue.add ("iron_sword", 1)
          gotWeapon = true
          inc kitItemsAdded
      elif curHealthyWepTier < 2:
        if pullWithReserve("stone_sword", 1, 0) > 0:
          gotWeapon = true
          inc kitItemsAdded
        elif carryCobble + max(0, totalInChests("cobblestone") - 4) >= 2 and ensureSticks(1):
          if carryCobble < 2:
            carryCobble += pullWithReserve("cobblestone", 2 - carryCobble, 4)
          if carryCobble >= 2:
            carryCobble -= 2
            carrySticks -= 1
            task.craftQueue.add ("stone_sword", 1)
            gotWeapon = true
            inc kitItemsAdded
      if gotWeapon and task.upkeepWornWeaponSlot >= 0:
        task.upkeepNeedSwapFreshWeapon = true
        task.upkeepNeedEquip = true

    # 5b. Offhand shield (equip if missing, or replace a nearly-broken unenchanted shield).
    let needShield = (task.upkeepOffhandItem != "shield" and not view.hasShieldOffhand) or
      (task.upkeepOffhandWorn and not task.upkeepOffhandEnchanted)
    let hasReadyShield = if task.upkeepHasGearAudit: task.upkeepHasHealthyShield else: view.countCarried("shield") > 0
    if needShield:
      if hasReadyShield:
        task.upkeepNeedEquip = true
        inc kitItemsAdded
      elif pullWithReserve("shield", 1, 0) > 0:
        task.upkeepNeedEquip = true
        inc kitItemsAdded
      elif carryIron + totalInChests("iron_ingot") >= 1 and ensurePlanks(6):
        if carryIron < 1:
          carryIron += pullWithReserve("iron_ingot", 1 - carryIron, 0)
        if carryIron >= 1:
          carryIron -= 1
          carryPlanks -= 6
          task.craftQueue.add ("shield", 1)
          task.upkeepNeedEquip = true
          inc kitItemsAdded

    # 5c. Armor progression: iron armor first, upgrading to diamond when surplus diamonds exist
    # (strictly preserving ALL enchanted gear!).
    const armorOrder = [
      (1, "chestplate", 8),
      (2, "leggings", 7),
      (0, "helmet", 5),
      (3, "boots", 4)
    ]
    for (slotIdx, piece, cost) in armorOrder:
      if task.upkeepArmorEnchanted[slotIdx]:
        continue
      let curTier = task.upkeepArmorTier[slotIdx]
      let worn = task.upkeepArmorWorn[slotIdx]
      if curTier >= 4 and not worn:
        continue
      let hasReadyArmor = if task.upkeepHasGearAudit: task.upkeepHasHealthyArmor[slotIdx]
        else: hasCarriedArmorForSlot(view, slotIdx)
      if curTier < 3 and hasReadyArmor:
        task.upkeepNeedEquip = true
        inc kitItemsAdded
        continue
      var pulledReady = false
      for mat in ["netherite_", "diamond_"]:
        if pullWithReserve(mat & piece, 1, 0) > 0:
          task.upkeepNeedEquip = true
          inc kitItemsAdded
          pulledReady = true
          break
      if pulledReady: continue
      let diamReserve = if willHaveDiamondPick and (curHealthyWepTier >= 4 or
          view.countCarried("diamond_sword") > 0 or view.countCarried("netherite_sword") > 0): 2 else: 3
      if (curTier < 4 or worn) and carryDiamond + totalInChests("diamond") >= cost + diamReserve:
        if carryDiamond < cost:
          carryDiamond += pullWithReserve("diamond", cost - carryDiamond, diamReserve)
        if carryDiamond >= cost:
          carryDiamond -= cost
          task.craftQueue.add ("diamond_" & piece, 1)
          task.upkeepNeedEquip = true
          inc kitItemsAdded
          continue
      if curTier >= 3 and not worn:
        continue
      if pullWithReserve("iron_" & piece, 1, 0) > 0:
        task.upkeepNeedEquip = true
        inc kitItemsAdded
        continue
      if carryIron + max(0, totalInChests("iron_ingot") - UpkeepIronArmorReserve) >= cost:
        if carryIron < cost:
          carryIron += pullWithReserve("iron_ingot", cost - carryIron, UpkeepIronArmorReserve)
        if carryIron >= cost:
          carryIron -= cost
          task.craftQueue.add ("iron_" & piece, 1)
          task.upkeepNeedEquip = true
          inc kitItemsAdded

    # 5d. Carried cooked food (top up to 16 if below 8, leaving >= 4 reserve in chests).
    let curFood = countCarriedCookedFood(view)
    if curFood < 8:
      var wantFood = 16 - curFood
      for foodItem in UpkeepCookedFoods:
        if wantFood <= 0: break
        let got = pullWithReserve(foodItem, wantFood, UpkeepFoodReserve)
        if got > 0:
          wantFood -= got
          inc kitItemsAdded

    # 5e. Carried torches (top up to 16 if below 8, leaving >= 4 reserve in chests).
    let curTorches = view.countCarried("torch")
    if curTorches < 8:
      if pullWithReserve("torch", 16 - curTorches, UpkeepTorchReserve) > 0:
        inc kitItemsAdded

    # 5f. Ranged combat kit: withdraw or craft a healthy bow (replacing worn unenchanted bows) and stock arrows.
    var haveBow = if task.upkeepHasGearAudit: task.upkeepHasHealthyBow else: view.countCarried("bow") > 0
    if not haveBow:
      if pullWithReserve("bow", 1, 0) > 0:
        haveBow = true
        inc kitItemsAdded
      else:
        var carryString = view.countCarried("string")
        if carryString + totalInChests("string") >= 3 and ensureSticks(3):
          if carryString < 3:
            carryString += pullWithReserve("string", 3 - carryString, 0)
          if carryString >= 3:
            carryString -= 3
            carrySticks -= 3
            task.craftQueue.add ("bow", 1)
            haveBow = true
            inc kitItemsAdded
    if haveBow:
      var curArrows = view.countCarried("arrow")
      if curArrows < 16:
        let pulledArrows = pullWithReserve("arrow", 32 - curArrows, UpkeepArrowReserve)
        if pulledArrows > 0:
          curArrows += pulledArrows
          inc kitItemsAdded
      if curArrows < 16:
        var carryFlint = view.countCarried("flint")
        var carryFeather = view.countCarried("feather")
        let flintRes = if totalInChests("flint") > 4: UpkeepFlintReserve else: 0
        let featherRes = if totalInChests("feather") > 4: UpkeepFeatherReserve else: 0
        let maxFlint = carryFlint + max(0, totalInChests("flint") - flintRes)
        let maxFeather = carryFeather + max(0, totalInChests("feather") - featherRes)
        let wantBatches = min(4, (16 - curArrows + 3) div 4)
        let craftBatches = min(wantBatches, min(maxFlint, maxFeather))
        if craftBatches > 0 and ensureSticks(craftBatches):
          if carryFlint < craftBatches:
            carryFlint += pullWithReserve("flint", craftBatches - carryFlint, flintRes)
          if carryFeather < craftBatches:
            carryFeather += pullWithReserve("feather", craftBatches - carryFeather, featherRes)
          let actualBatches = min(craftBatches, min(carryFlint, min(carryFeather, carrySticks)))
          if actualBatches > 0:
            carryFlint -= actualBatches
            carryFeather -= actualBatches
            carrySticks -= actualBatches
            task.craftQueue.add ("arrow", actualBatches)
            inc kitItemsAdded

    if kitItemsAdded > 0:
      task.upkeepCraftPurpose = "combat kit"
      task.upkeepDoneNotes.add "equipped baseline combat kit"
      if task.withdrawQueue.len > 0:
        let w = task.withdrawQueue[0]
        task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
        task.status = &"fetching {w.item} for combat readiness"
        task.upkeepPhase = ukWalkWithdrawSign
        return
      elif task.craftQueue.len > 0:
        task.tablePos = none(BlockPos)
        task.status = "finding crafting table to craft combat kit"
        task.upkeepPhase = ukFindTable
        return
      elif task.upkeepNeedEquip:
        task.status = "equipping combat gear"
        task.upkeepPhase = ukEquipGear
        return

  # 5g. Bank loose mined/smelted valuables safely into base chests (Vault / Ore & Stone) after kit crafting,
  #     and when carrying >= 16 slots, also declutter non-kit mining/building blocks so inventory stays open.
  if task.chests.len > 0:
    const clutterAll = [
      "calcite", "amethyst_block", "amethyst_shard", "smooth_basalt", "tuff", "diorite", "granite", "andesite",
      "clay_ball", "gravel", "sand", "red_sand", "dirt", "coarse_dirt", "cobbled_deepslate", "deepslate",
      "netherrack", "rotten_flesh", "bone", "spider_eye", "gunpowder", "rail", "redstone_torch",
      "raw_iron_block", "raw_copper", "copper_ingot", "lapis_lazuli", "redstone", "sugar_cane",
      "wheat", "flint", "feather", "leather", "egg", "ink_sac", "glow_ink_sac", "rotten_flesh", "kelp",
      "moss_block", "lily_pad", "vine", "clay", "snowball", "stone"
    ]
    const looseValuables = [
      "diamond", "emerald", "raw_iron", "iron_ingot", "raw_gold", "gold_ingot",
      "ancient_debris", "netherite_scrap", "netherite_ingot"
    ]
    let declutterMode = view.inventory.len >= 16
    var counts = initTable[string, int]()
    for e in view.inventory:
      if e.count > 0:
        counts[e.item] = counts.getOrDefault(e.item) + e.count
    let bestSwordTier = bestCarriedWeaponTier(view)
    let hasIronPlusPick = view.countCarried("iron_pickaxe") > 0 or view.countCarried("diamond_pickaxe") > 0 or
      view.countCarried("netherite_pickaxe") > 0
    var stashItem = ""
    var stashAmt = 0
    for item, total in counts:
      if item in task.upkeepStashSkipped or total <= 0: continue
      var excess = 0
      if item in looseValuables:
        excess = total
      elif not declutterMode:
        continue
      elif item in clutterAll or item.endsWith("_sapling") or item.endsWith("_fence") or
          item.endsWith("_slab") or item.endsWith("_stairs") or item.endsWith("_door") or
          item.endsWith("_sign"):
        excess = total
      elif item == "wooden_pickaxe" and hasIronPlusPick:
        excess = total
      elif item == "iron_pickaxe":
        let hasDiamondPick = view.countCarried("diamond_pickaxe") > 0 or view.countCarried("netherite_pickaxe") > 0
        if hasDiamondPick:
          excess = total
        elif total > 1:
          excess = total - 1
      elif item in ["wooden_sword", "golden_sword", "stone_sword"] and bestSwordTier >= 3:
        excess = total
      elif item == "iron_sword" and bestSwordTier >= 4:
        excess = total
      elif (item.endsWith("_helmet") or item.endsWith("_chestplate") or item.endsWith("_leggings") or item.endsWith("_boots")) and
          upkeepArmorTier(item) > 0 and upkeepArmorTier(item) <= 3:
        let slotIdx = if item.endsWith("_helmet"): 0
          elif item.endsWith("_chestplate"): 1
          elif item.endsWith("_leggings"): 2
          else: 3
        if task.upkeepArmorTier[slotIdx] >= upkeepArmorTier(item) and not task.upkeepArmorWorn[slotIdx]:
          excess = total
      elif item == "cobblestone" and total > 64:
        excess = total - 64
      elif item == "wheat_seeds" and total > 16:
        excess = total - 16
      elif item.endsWith("_planks") and total > 32:
        excess = total - 32
      elif item.endsWith("_log") and total > 16:
        excess = total - 16
      if excess > 0:
        let dest = findSortDestination(task.chests, (low(int) div 2, low(int) div 2, low(int) div 2), item, task.skippedTrees)
        if dest.isSome:
          stashItem = item
          stashAmt = min(64, excess)
          task.targetChest = none(BlockPos)
          task.upkeepSortDest = dest
          task.upkeepSortItem = stashItem
          task.upkeepSortCount = stashAmt
          let dp = dest.get()
          task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 3.0)
          task.status = &"stashing {stashAmt} {stashItem} into base chest"
          task.upkeepPhase = ukWalkSortChest
          return

  # 5h. Auto-bake bread from surplus wheat (keep >=12 wheat reserve in chests for breeding livestock).
  if not task.upkeepBreadChecked and task.chests.len > 0:
    task.upkeepBreadChecked = true
    var totalWheat = view.countCarried("wheat")
    var totalBread = view.countCarried("bread")
    for c in task.chests:
      totalWheat += c.items.getOrDefault("wheat")
      totalBread += c.items.getOrDefault("bread")
    if totalWheat >= 24 and totalBread < 16:
      let loaves = min(8, min((totalWheat - 12) div 3, 16 - totalBread))
      let needWheat = max(0, loaves * 3 - view.countCarried("wheat"))
      if loaves > 0:
        task.withdrawQueue.setLen(0)
        task.craftQueue.setLen(0)
        var remW = needWheat
        for i in 0 ..< task.chests.len:
          if remW <= 0: break
          let avail = task.chests[i].items.getOrDefault("wheat")
          if avail > 0:
            let take = min(remW, avail)
            addCoalescedWithdraw(task.withdrawQueue, task.chests[i].pos, "wheat", take)
            task.chests[i].items["wheat"] = avail - take
            remW -= take
        if remW == 0:
          task.craftQueue.add ("bread", loaves)
          task.upkeepCraftPurpose = "bread"
          task.upkeepDoneNotes.add &"baked {loaves} bread from surplus wheat"
          if task.withdrawQueue.len > 0:
            let w = task.withdrawQueue[0]
            task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
            task.status = &"fetching {w.count} wheat to bake bread"
            task.upkeepPhase = ukWalkWithdrawSign
            return
          else:
            task.tablePos = none(BlockPos)
            task.status = "finding crafting table to bake bread"
            task.upkeepPhase = ukFindTable
            return

  # 6. Close any wooden base doors left open nearby (excluding plate-controlled doors).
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
    let ok = if kind == "inspect": task.inheritPeerLabel(reply)
      else: kind == "chestDestinations" and task.mergeStorage(view, reply)
    if not ok:
      task.finished = true
      task.ok = false
      task.message = "Storage survey incomplete. I left the chests alone."
      return
    if kind == "inspect": inc task.candidateIdx
    if task.candidateIdx >= task.candidates.len:
      # Never plan against an
      # inaccessible chest, unrolled loot, or unobserved contents.
      for i in countdown(task.chests.high,0):
        if task.chests[i].pos in task.skippedTrees:
          task.chests.delete(i)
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
    task.upkeepPhase = ukCheckGear

  of ukCheckGear:
    task.upkeepArmorWorn = [false, false, false, false]
    task.upkeepHasHealthyArmor = [false, false, false, false]
    task.upkeepOffhandEnchanted = false
    task.upkeepOffhandWorn = false
    task.upkeepHasHealthyShield = false
    task.upkeepHealthyWeaponTier = 0
    task.upkeepWornWeaponSlot = -1
    task.upkeepHasHealthyBow = false
    task.upkeepHasGearAudit = false
    try:
      let doc = parseJson(reply)
      if doc{"equipment"} != nil and doc["equipment"].kind == JObject:
        let eq = doc["equipment"]
        const slotNames = ["head", "chest", "legs", "feet"]
        for i, sn in slotNames:
          if eq.hasKey(sn) and eq[sn].kind == JObject:
            let nm = eq[sn]{"item"}.getStr("")
            let ench = eq[sn]{"enchanted"}.getBool(false)
            let dmg = eq[sn]{"damage"}.getInt(0)
            let maxDmg = eq[sn]{"maxDamage"}.getInt(0)
            task.upkeepArmorTier[i] = upkeepArmorTier(nm)
            task.upkeepArmorEnchanted[i] = ench
            task.upkeepArmorWorn[i] = nm != "" and nm != "air" and isNearlyBroken(dmg, maxDmg, ench)
        if eq.hasKey("offhand") and eq["offhand"].kind == JObject:
          task.upkeepOffhandItem = eq["offhand"]{"item"}.getStr("")
          task.upkeepOffhandEnchanted = eq["offhand"]{"enchanted"}.getBool(false)
          task.upkeepOffhandWorn = task.upkeepOffhandItem == "shield" and
            isNearlyBroken(eq["offhand"]{"damage"}.getInt(0), eq["offhand"]{"maxDamage"}.getInt(0),
              task.upkeepOffhandEnchanted)
      if doc{"inventoryGear"} != nil and doc["inventoryGear"].kind == JArray:
        task.upkeepHasGearAudit = true
        for g in doc["inventoryGear"]:
          let nm = g{"item"}.getStr("")
          let sl = g{"slot"}.getInt(-1)
          let ench = g{"enchanted"}.getBool(false)
          let dmg = g{"damage"}.getInt(0)
          let maxDmg = g{"maxDamage"}.getInt(0)
          let worn = isNearlyBroken(dmg, maxDmg, ench)
          let wt = upkeepWeaponTier(nm)
          if wt > 0:
            if not worn and wt > task.upkeepHealthyWeaponTier:
              task.upkeepHealthyWeaponTier = wt
            elif worn and task.upkeepWornWeaponSlot < 0:
              task.upkeepWornWeaponSlot = sl
          if nm == "bow" and not worn:
            task.upkeepHasHealthyBow = true
          if nm == "shield" and not worn:
            task.upkeepHasHealthyShield = true
          if not worn and upkeepArmorTier(nm) >= 3:
            if nm.endsWith("_helmet"): task.upkeepHasHealthyArmor[0] = true
            elif nm.endsWith("_chestplate"): task.upkeepHasHealthyArmor[1] = true
            elif nm.endsWith("_leggings"): task.upkeepHasHealthyArmor[2] = true
            elif nm.endsWith("_boots"): task.upkeepHasHealthyArmor[3] = true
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
      # Could not withdraw (inventory full or chest blocked/empty) — skip this chest for this upkeep pass so
      # sorting never loops forever and starves combat-kit / diamond-armor crafting!
      if task.targetChest.isSome and task.targetChest.get() notin task.skippedTrees:
        task.skippedTrees.add task.targetChest.get()
      planUpkeepStep(task, view)

  of ukDepositSort:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let moved = doc{"moved"}.getInt(0)
    if doc{"ok"}.getBool() and moved > 0:
      if task.targetChest.isSome:
        task.upkeepSortedItems += moved
      else:
        task.upkeepStashedItems += moved
      if task.upkeepSortDest.isSome:
        let dp = task.upkeepSortDest.get()
        for i in 0 ..< task.chests.len:
          if task.chests[i].pos == dp:
            task.chests[i].items[task.upkeepSortItem] = task.chests[i].items.getOrDefault(task.upkeepSortItem) + moved
            break
    else:
      if task.upkeepSortDest.isSome and task.upkeepSortDest.get() notin task.skippedTrees:
        task.skippedTrees.add task.upkeepSortDest.get()
      if task.targetChest.isNone and task.upkeepSortItem != "":
        # Only skip this item if no alternate non-full destination chest remains; otherwise immediately retry into it!
        let altDest = findSortDestination(task.chests, (low(int) div 2, low(int) div 2, low(int) div 2),
          task.upkeepSortItem, task.skippedTrees)
        if altDest.isNone:
          task.upkeepStashSkipped.add task.upkeepSortItem
    planUpkeepStep(task, view)

  of ukWithdrawSign:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let moved = doc{"moved"}.getInt(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      if moved > 0:
        for i in 0 ..< task.chests.len:
          if task.chests[i].pos == w.pos:
            let cur = task.chests[i].items.getOrDefault(w.item)
            if cur > moved: task.chests[i].items[w.item] = cur - moved
            else: task.chests[i].items.del(w.item)
            break
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.upkeepPhase = ukWalkWithdrawSign
    elif task.craftQueue.len > 0:
      task.upkeepPhase = ukFindTable
    elif task.upkeepNeedEquip:
      task.upkeepPhase = ukEquipGear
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
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 2.8)
      let purpose = if task.upkeepCraftPurpose != "": task.upkeepCraftPurpose else: "chest signs"
      task.status = &"walking to crafting table to make {purpose}"
      task.upkeepPhase = ukWalkTable
    else:
      task.craftQueue.setLen(0)
      if task.upkeepNeedEquip:
        task.upkeepPhase = ukEquipGear
      else:
        planUpkeepStep(task, view)

  of ukEquipGear:
    let needShieldEquip = (task.upkeepOffhandItem != "shield" and not view.hasShieldOffhand) or
      (task.upkeepOffhandWorn and not task.upkeepOffhandEnchanted)
    if view.findSlot("shield") >= 0 and needShieldEquip:
      task.upkeepPhase = ukEquipShieldGear
    else:
      task.upkeepNeedEquip = false
      planUpkeepStep(task, view)

  of ukEquipShieldGear:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepOffhandItem = "shield"
      task.upkeepOffhandWorn = false
    task.upkeepNeedEquip = false
    planUpkeepStep(task, view)

  of ukChestFace, ukLabelSpace, ukCheckMount, ukReadBack:
    let doc = (try: parseJson(reply) except JsonParsingError: newJObject())
    if kind != "inspect" or not doc{"ok"}.getBool() or task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let cp = task.targetChest.get()
    if task.upkeepPhase == ukChestFace:
      if doc{"block"}.getStr() != "chest" or doc{"containerSlots"}.getInt() notin [27,54]:
        planUpkeepStep(task, view)
        return
      task.labelFacing = doc{"facing"}.getStr()
      var p = cp
      case task.labelFacing
      of "north": dec p.z
      of "south": inc p.z
      of "west": dec p.x
      of "east": inc p.x
      else:
        planUpkeepStep(task, view)
        return
      task.targetPos = p
      task.nav = initNav(float(p.x + p.x - cp.x) + 0.5, float(p.y),
        float(p.z + p.z - cp.z) + 0.5, 0.55)
      task.upkeepPhase = ukLabelSpace
    elif task.upkeepPhase == ukLabelSpace:
      if doc{"block"}.getStr() == "air":
        task.upkeepPhase = ukWalkLabel
      else:
        planUpkeepStep(task, view)
    elif doc{"block"}.getStr() != task.targetItem.replace("_sign", "_wall_sign") or
        doc{"facing"}.getStr() != task.labelFacing:
      planUpkeepStep(task, view)
    elif task.upkeepPhase == ukCheckMount:
      if doc{"front"} == %["", "", "", ""]:
        task.upkeepPhase = ukWriteSign
      else:
        planUpkeepStep(task, view)
    elif doc{"front"} == %[task.upkeepLabel, "", "", ""]:
      for chest in task.chests.mitems:
        if chest.pos == cp: chest.labels.add task.upkeepLabel
      task.upkeepDoneNotes.add &"labeled chest '{task.upkeepLabel}'"
      task.placeRetries = 0
      planUpkeepStep(task, view)
    else:
      planUpkeepStep(task, view)

  of ukWriteSign:
    task.upkeepPhase = ukReadBack

  of ukScanExpand:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let fp = task.targetChest.get()
    if fp notin task.skippedTrees:
      task.skippedTrees.add fp
    let bestCand = task.storageSite(fp,reply)
    if bestCand.isSome:
      let ep = bestCand.get()
      task.skippedTrees.add ep
      task.targetPos = ep
      task.nav = initNav(ep.x.float64 + 0.5, ep.y.float64, ep.z.float64 + 0.5, 3.2)
      task.status = &"expanding chest storage at {ep.x}, {ep.y}, {ep.z}"
      task.upkeepPhase = ukWalkExpand
    else:
      planUpkeepStep(task, view)

  of ukPlaceChest:
    if kind == "region":
      let idx = task.skippedTrees.find(task.targetPos)
      if idx >= 0: task.skippedTrees.delete(idx)
      let valid = task.storageSite(task.targetPos, reply) == some(task.targetPos)
      task.skippedTrees.add task.targetPos
      if not valid: planUpkeepStep(task, view)
      return
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepDoneNotes.add &"expanded chest storage at ({task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z})"
      let sIdx = task.skippedTrees.find(task.targetPos)
      if sIdx >= 0:
        task.skippedTrees.delete(sIdx)
      task.chests.add ChestInfo(pos: task.targetPos, items: initTable[string, int](), labels: @[])
      task.upkeepStashSkipped.setLen(0)
    planUpkeepStep(task, view)

  else:
    discard

proc stepUpkeep*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step the autonomous base upkeep pass by one game tick.
  if view.tick >= task.deadlineTick:
    if task.labelOnly:
      planUpkeepStep(task, view)
      return
    finishUpkeep(task)
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.upkeepPhase
  of ukReadIngredients:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of ukReadLabels:
    if task.candidateIdx < task.candidates.len:
      let p = task.candidates[task.candidateIdx]
      outQuery = some(BotQueryReq(kind: "inspect", payload: $(%*{"x":p.x,"y":p.y,"z":p.z})))
    else:
      outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}"))

  of ukScanOpenDoors:
    outQuery = some(BotQueryReq(kind: "findDarkSpots", payload: "", radius: 16))

  of ukCheckGear:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of ukWalkDropoff:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukTakeDropoff
    elif task.nav.failed:
      if p notin task.skippedTrees:
        task.skippedTrees.add p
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
      if p notin task.skippedTrees:
        task.skippedTrees.add p
      if task.targetChest.isNone and task.upkeepSortItem != "":
        let altDest = findSortDestination(task.chests, (low(int) div 2, low(int) div 2, low(int) div 2),
          task.upkeepSortItem, task.skippedTrees)
        if altDest.isNone:
          task.upkeepStashSkipped.add task.upkeepSortItem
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
      elif task.upkeepNeedEquip: task.upkeepPhase = ukEquipGear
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
      elif task.upkeepNeedEquip: task.upkeepPhase = ukEquipGear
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
      if task.upkeepNeedEquip: task.upkeepPhase = ukEquipGear
      else: planUpkeepStep(task, view)
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukCraftSign
    elif task.nav.failed:
      task.craftQueue.setLen(0)
      if task.upkeepNeedEquip: task.upkeepPhase = ukEquipGear
      else: planUpkeepStep(task, view)

  of ukCraftSign:
    if task.craftQueue.len == 0:
      if task.upkeepNeedEquip:
        task.upkeepPhase = ukEquipGear
      else:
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

  of ukChestFace, ukLabelSpace, ukCheckMount, ukReadBack:
    let p = if task.upkeepPhase == ukChestFace: task.targetChest.get() else: task.targetPos
    outQuery = some(BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z})))

  of ukWalkLabel:
    if stepNav(view, task.nav, input, outQuery):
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
    # Step clear if our own hitbox overlaps the target wall-sign cell so placement isn't blocked.
    if dist2(view.x, view.z, sp.x.float64 + 0.5, sp.z.float64 + 0.5) < 0.85:
      aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.44, cp.z.float64 + 0.5, input)
      input.forward = -0.6'f32
      input.sneak = true
      inc task.placeRetries
      if task.placeRetries > 16:
        planUpkeepStep(task, view)
      return
    # Aim directly at the vertical face of the chest (chest hitbox extends 0.4375 from center, height 0.875)
    # while sneaking for at least 2 ticks so vanilla attaches a WallSignBlock cleanly to the chest face
    # instead of missing onto the floor as a backwards StandingSignBlock.
    let fx = cp.x.float64 + 0.5 + (sp.x - cp.x).float64 * 0.4375
    let fy = cp.y.float64 + 0.44
    let fz = cp.z.float64 + 0.5 + (sp.z - cp.z).float64 * 0.4375
    aimAt(view, fx, fy, fz, input)
    input.sneak = true
    inc task.placeRetries
    let face = if sp.x > cp.x: 5 elif sp.x < cp.x: 4 elif sp.z > cp.z: 3 else: 2
    if task.placeRetries >= 2 and view.hasLook and view.look == cp and
        view.lookBlock == "chest" and view.lookFace.int == face:
      input.use = true
      task.upkeepPhase = ukCheckMount
    elif task.placeRetries > 14:
      planUpkeepStep(task, view)

  of ukWriteSign:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "sign", "x": p.x, "y": p.y, "z": p.z,
      "lines": [task.upkeepLabel, "", "", ""]}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukScanExpand:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let fp = task.targetChest.get()
    outQuery = some(storageScan(fp))

  of ukWalkExpand:
    let p = task.targetPos
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukPlaceChest
      outQuery = some(storageScan(p))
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

  of ukEquipGear:
    if task.upkeepNeedSwapFreshWeapon:
      task.upkeepNeedSwapFreshWeapon = false
      let freshSlot = findFreshWeaponSlot(view, task.upkeepWornWeaponSlot)
      if freshSlot > 0:
        input.swapFrom = freshSlot.int8
        input.swapTo = 0'i8
        input.selectSlot = 0'i8
        return
      elif freshSlot == 0:
        input.selectSlot = 0'i8
    let req = %*{
      "action": "equipArmor",
      "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int,
      "preferGold": view.nonOverworld
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukEquipShieldGear:
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $(%*{"item": "shield"}), radius: 0))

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
