## Survival crafting skill in Nim.
## Scans ordinary loaded chests (no permissions), resolves generic tool requests
## (e.g. "pickaxe" -> best available iron/stone/wooden pickaxe), withdraws missing
## ingredients, crafts intermediate planks/sticks/crafting table as needed, crafts
## the target item, and tosses it to the requesting player if nearby.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, storage_sites, supply_stash, types, upkeep]

type
  RecipeSpec = object
    ingredients: seq[tuple[item: string, count: int]]
    outputCount: int
    needsTable: bool

proc normalizeCraftName(raw: string): string =
  ## Normalize a requested item name (strip namespace, spaces, simple plurals).
  result = raw.strip().toLowerAscii().replace(' ', '_')
  result.removePrefix("minecraft:")
  case result
  of "pickaxes", "pick": result = "pickaxe"
  of "axes": result = "axe"
  of "shovels": result = "shovel"
  of "swords": result = "sword"
  of "hoes": result = "hoe"
  of "chests": result = "chest"
  of "furnaces": result = "furnace"
  of "torches": result = "torch"
  of "sticks": result = "stick"
  of "buckets": result = "bucket"
  of "ladders": result = "ladder"
  of "shields": result = "shield"
  of "bows": result = "bow"
  of "beds": result = "bed"
  of "crafting_tables", "workbench": result = "crafting_table"
  of "lanterns": result = "lantern"
  of "chains": result = "chain"
  of "iron_nuggets": result = "iron_nugget"
  of "gold_nuggets": result = "gold_nugget"
  of "hay_blocks", "hay_bales", "hay_bale": result = "hay_block"
  of "glass_panes": result = "glass_pane"
  of "campfires": result = "campfire"
  else: discard

const WoodPrefixes = ["oak", "spruce", "birch", "dark_oak", "jungle", "acacia", "mangrove", "cherry", "bamboo"]

proc blockRecipeBase(pfx: string): string =
  ## Map a wood or stone/brick prefix to its exact vanilla base block name.
  if pfx in WoodPrefixes: return pfx & "_planks"
  case pfx
  of "stone_brick": "stone_bricks"
  of "brick": "bricks"
  of "cobblestone", "stone", "cobbled_deepslate", "andesite", "diorite", "granite", "sandstone": pfx
  of "deepslate_brick": "deepslate_bricks"
  of "deepslate_tile": "deepslate_tiles"
  else: ""

proc recipeFor(item, woodPrefix: string, torchFuel = "coal"): Option[RecipeSpec] =
  ## Return known survival crafting ingredients for common tools and blocks.
  let planks = woodPrefix & "_planks"
  let log = woodPrefix & "_log"
  if item.endsWith("_planks"):
    let pfx = item[0 ..< item.len - "_planks".len]
    return some(RecipeSpec(ingredients: @[(pfx & "_log", 1)], outputCount: 4, needsTable: false))
  if item.endsWith("_door"):
    let pfx = item[0 ..< item.len - "_door".len]
    let mat = if pfx == "iron": "iron_ingot" else: pfx & "_planks"
    return some(RecipeSpec(ingredients: @[(mat, 6)], outputCount: 3, needsTable: true))
  if item.endsWith("_fence_gate"):
    let pfx = item[0 ..< item.len - "_fence_gate".len]
    return some(RecipeSpec(ingredients: @[(pfx & "_planks", 2), ("stick", 4)], outputCount: 1, needsTable: true))
  if item.endsWith("_fence"):
    let pfx = item[0 ..< item.len - "_fence".len]
    return some(RecipeSpec(ingredients: @[(pfx & "_planks", 4), ("stick", 2)], outputCount: 3, needsTable: true))
  if item.endsWith("_sign"):
    let pfx = item[0 ..< item.len - "_sign".len]
    return some(RecipeSpec(ingredients: @[(pfx & "_planks", 6), ("stick", 1)], outputCount: 3, needsTable: true))
  if item.endsWith("_boat"):
    let pfx = item[0 ..< item.len - "_boat".len]
    return some(RecipeSpec(ingredients: @[(pfx & "_planks", 5)], outputCount: 1, needsTable: true))
  if item.endsWith("_trapdoor"):
    let pfx = item[0 ..< item.len - "_trapdoor".len]
    if pfx == "iron":
      return some(RecipeSpec(ingredients: @[("iron_ingot", 4)], outputCount: 1, needsTable: false))
    if pfx in WoodPrefixes:
      return some(RecipeSpec(ingredients: @[(pfx & "_planks", 6)], outputCount: 2, needsTable: true))
  if item.endsWith("_slab") or item.endsWith("_stairs") or item.endsWith("_wall"):
    let suffix = if item.endsWith("_slab"): "_slab" elif item.endsWith("_stairs"): "_stairs" else: "_wall"
    let pfx = item[0 ..< item.len - suffix.len]
    let base = blockRecipeBase(pfx)
    if base != "":
      let isWood = pfx in WoodPrefixes
      if item.endsWith("_slab"):
        return some(RecipeSpec(ingredients: @[(base, 3)], outputCount: 6, needsTable: true))
      if item.endsWith("_stairs"):
        return some(RecipeSpec(ingredients: @[(base, 6)], outputCount: 4, needsTable: true))
      if not isWood:
        return some(RecipeSpec(ingredients: @[(base, 6)], outputCount: 6, needsTable: true))

  case item
  of "stick":
    some(RecipeSpec(ingredients: @[(planks, 2)], outputCount: 4, needsTable: false))
  of "crafting_table":
    some(RecipeSpec(ingredients: @[(planks, 4)], outputCount: 1, needsTable: false))
  of "chest":
    some(RecipeSpec(ingredients: @[(planks, 8)], outputCount: 1, needsTable: true))
  of "furnace":
    some(RecipeSpec(ingredients: @[("cobblestone", 8)], outputCount: 1, needsTable: true))
  of "torch":
    some(RecipeSpec(ingredients: @[(torchFuel, 1), ("stick", 1)], outputCount: 4, needsTable: false))
  of "iron_nugget":
    some(RecipeSpec(ingredients: @[("iron_ingot", 1)], outputCount: 9, needsTable: false))
  of "gold_nugget":
    some(RecipeSpec(ingredients: @[("gold_ingot", 1)], outputCount: 9, needsTable: false))
  of "lantern":
    some(RecipeSpec(ingredients: @[("iron_nugget", 8), ("torch", 1)], outputCount: 1, needsTable: true))
  of "chain":
    some(RecipeSpec(ingredients: @[("iron_nugget", 2), ("iron_ingot", 1)], outputCount: 1, needsTable: true))
  of "hay_block":
    some(RecipeSpec(ingredients: @[("wheat", 9)], outputCount: 1, needsTable: true))
  of "glass_pane":
    some(RecipeSpec(ingredients: @[("glass", 6)], outputCount: 16, needsTable: true))
  of "campfire":
    some(RecipeSpec(ingredients: @[(log, 3), ("stick", 3), (torchFuel, 1)], outputCount: 1, needsTable: true))
  of "bucket":
    some(RecipeSpec(ingredients: @[("iron_ingot", 3)], outputCount: 1, needsTable: true))
  of "flint_and_steel":
    some(RecipeSpec(ingredients: @[("iron_ingot", 1), ("flint", 1)], outputCount: 1, needsTable: false))
  of "shears":
    some(RecipeSpec(ingredients: @[("iron_ingot", 2)], outputCount: 1, needsTable: false))
  of "shield":
    some(RecipeSpec(ingredients: @[(planks, 6), ("iron_ingot", 1)], outputCount: 1, needsTable: true))
  of "ladder":
    some(RecipeSpec(ingredients: @[("stick", 7)], outputCount: 3, needsTable: true))
  of "wooden_pickaxe":
    some(RecipeSpec(ingredients: @[(planks, 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "stone_pickaxe":
    some(RecipeSpec(ingredients: @[("cobblestone", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "iron_pickaxe":
    some(RecipeSpec(ingredients: @[("iron_ingot", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "golden_pickaxe":
    some(RecipeSpec(ingredients: @[("gold_ingot", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "diamond_pickaxe":
    some(RecipeSpec(ingredients: @[("diamond", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "wooden_axe":
    some(RecipeSpec(ingredients: @[(planks, 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "stone_axe":
    some(RecipeSpec(ingredients: @[("cobblestone", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "iron_axe":
    some(RecipeSpec(ingredients: @[("iron_ingot", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "diamond_axe":
    some(RecipeSpec(ingredients: @[("diamond", 3), ("stick", 2)], outputCount: 1, needsTable: true))
  of "wooden_shovel":
    some(RecipeSpec(ingredients: @[(planks, 1), ("stick", 2)], outputCount: 1, needsTable: true))
  of "stone_shovel":
    some(RecipeSpec(ingredients: @[("cobblestone", 1), ("stick", 2)], outputCount: 1, needsTable: true))
  of "iron_shovel":
    some(RecipeSpec(ingredients: @[("iron_ingot", 1), ("stick", 2)], outputCount: 1, needsTable: true))
  of "diamond_shovel":
    some(RecipeSpec(ingredients: @[("diamond", 1), ("stick", 2)], outputCount: 1, needsTable: true))
  of "wooden_sword":
    some(RecipeSpec(ingredients: @[(planks, 2), ("stick", 1)], outputCount: 1, needsTable: true))
  of "stone_sword":
    some(RecipeSpec(ingredients: @[("cobblestone", 2), ("stick", 1)], outputCount: 1, needsTable: true))
  of "iron_sword":
    some(RecipeSpec(ingredients: @[("iron_ingot", 2), ("stick", 1)], outputCount: 1, needsTable: true))
  of "diamond_sword":
    some(RecipeSpec(ingredients: @[("diamond", 2), ("stick", 1)], outputCount: 1, needsTable: true))
  of "wooden_hoe":
    some(RecipeSpec(ingredients: @[(planks, 2), ("stick", 2)], outputCount: 1, needsTable: true))
  of "stone_hoe":
    some(RecipeSpec(ingredients: @[("cobblestone", 2), ("stick", 2)], outputCount: 1, needsTable: true))
  of "iron_hoe":
    some(RecipeSpec(ingredients: @[("iron_ingot", 2), ("stick", 2)], outputCount: 1, needsTable: true))
  of "diamond_hoe":
    some(RecipeSpec(ingredients: @[("diamond", 2), ("stick", 2)], outputCount: 1, needsTable: true))
  of "bow":
    some(RecipeSpec(ingredients: @[("stick", 3), ("string", 3)], outputCount: 1, needsTable: true))
  of "fishing_rod":
    some(RecipeSpec(ingredients: @[("stick", 3), ("string", 2)], outputCount: 1, needsTable: true))
  of "paper":
    some(RecipeSpec(ingredients: @[("sugar_cane", 3)], outputCount: 3, needsTable: true))
  of "book":
    some(RecipeSpec(ingredients: @[("paper", 3), ("leather", 1)], outputCount: 1, needsTable: false))
  of "bookshelf":
    some(RecipeSpec(ingredients: @[(planks, 6), ("book", 3)], outputCount: 1, needsTable: true))
  of "enchanting_table":
    some(RecipeSpec(ingredients: @[("obsidian", 4), ("diamond", 2), ("book", 1)], outputCount: 1, needsTable: true))
  of "iron_helmet":
    some(RecipeSpec(ingredients: @[("iron_ingot", 5)], outputCount: 1, needsTable: true))
  of "iron_chestplate":
    some(RecipeSpec(ingredients: @[("iron_ingot", 8)], outputCount: 1, needsTable: true))
  of "iron_leggings":
    some(RecipeSpec(ingredients: @[("iron_ingot", 7)], outputCount: 1, needsTable: true))
  of "iron_boots":
    some(RecipeSpec(ingredients: @[("iron_ingot", 4)], outputCount: 1, needsTable: true))
  of "diamond_helmet":
    some(RecipeSpec(ingredients: @[("diamond", 5)], outputCount: 1, needsTable: true))
  of "diamond_chestplate":
    some(RecipeSpec(ingredients: @[("diamond", 8)], outputCount: 1, needsTable: true))
  of "diamond_leggings":
    some(RecipeSpec(ingredients: @[("diamond", 7)], outputCount: 1, needsTable: true))
  of "diamond_boots":
    some(RecipeSpec(ingredients: @[("diamond", 4)], outputCount: 1, needsTable: true))
  of "golden_helmet":
    some(RecipeSpec(ingredients: @[("gold_ingot", 5)], outputCount: 1, needsTable: true))
  of "golden_chestplate":
    some(RecipeSpec(ingredients: @[("gold_ingot", 8)], outputCount: 1, needsTable: true))
  of "golden_leggings":
    some(RecipeSpec(ingredients: @[("gold_ingot", 7)], outputCount: 1, needsTable: true))
  of "golden_boots":
    some(RecipeSpec(ingredients: @[("gold_ingot", 4)], outputCount: 1, needsTable: true))
  of "stone_bricks":
    some(RecipeSpec(ingredients: @[("stone", 4)], outputCount: 4, needsTable: false))
  of "copper_block":
    some(RecipeSpec(ingredients: @[("copper_ingot", 9)], outputCount: 1, needsTable: true))
  of "iron_block":
    some(RecipeSpec(ingredients: @[("iron_ingot", 9)], outputCount: 1, needsTable: true))
  of "gold_block":
    some(RecipeSpec(ingredients: @[("gold_ingot", 9)], outputCount: 1, needsTable: true))
  of "coal_block":
    some(RecipeSpec(ingredients: @[("coal", 9)], outputCount: 1, needsTable: true))
  of "diamond_block":
    some(RecipeSpec(ingredients: @[("diamond", 9)], outputCount: 1, needsTable: true))
  of "redstone_block":
    some(RecipeSpec(ingredients: @[("redstone", 9)], outputCount: 1, needsTable: true))
  of "emerald_block":
    some(RecipeSpec(ingredients: @[("emerald", 9)], outputCount: 1, needsTable: true))
  of "lapis_block":
    some(RecipeSpec(ingredients: @[("lapis_lazuli", 9)], outputCount: 1, needsTable: true))
  of "bread":
    some(RecipeSpec(ingredients: @[("wheat", 3)], outputCount: 1, needsTable: true))
  of "arrow":
    some(RecipeSpec(ingredients: @[("flint", 1), ("stick", 1), ("feather", 1)], outputCount: 4, needsTable: true))
  of "blaze_powder":
    some(RecipeSpec(ingredients: @[("blaze_rod", 1)], outputCount: 2, needsTable: false))
  of "ender_eye":
    some(RecipeSpec(ingredients: @[("blaze_powder", 1), ("ender_pearl", 1)], outputCount: 1, needsTable: false))
  of "golden_apple":
    some(RecipeSpec(ingredients: @[("gold_ingot", 8), ("apple", 1)], outputCount: 1, needsTable: true))
  of "netherite_ingot":
    some(RecipeSpec(ingredients: @[("netherite_scrap", 4), ("gold_ingot", 4)], outputCount: 1, needsTable: true))
  of "smithing_table":
    some(RecipeSpec(ingredients: @[(planks, 4), ("iron_ingot", 2)], outputCount: 1, needsTable: true))
  else:
    if item == log: none(RecipeSpec) else: none(RecipeSpec)

proc startCrafting*(task: var BotTask, view: ActorView, item: string, count = 1,
    deliverPlayer = "", recipient = "") =
  ## Start a survival crafting task that can withdraw ingredients from ordinary chests.
  let clean = normalizeCraftName(item)
  task = BotTask(
    kind: tkCraft,
    status: &"checking supplies for {count} {clean}",
    startedTick: view.tick,
    deadlineTick: view.tick + 1800,
    targetItem: clean,
    targetCount: clamp(count, 1, 64),
    craftPhase: cfCheckChests,
    craftStartCount: view.countCarried(clean),
    deliverPlayer: deliverPlayer.strip(),
    woodPrefix: view.findAnyWoodPrefix(),
    replyRecipient: recipient
  )

proc countAvailable(have: Table[string, int], chests: seq[ChestInfo], item: string): int =
  ## Sum carried + chest stock for one item ID.
  result = have.getOrDefault(item)
  for c in chests:
    result += c.items.getOrDefault(item)

proc pickBestWoodPrefix(have: Table[string, int], chests: seq[ChestInfo], fallback: string): string =
  ## Choose a wood species that actually has planks or logs carried or in nearby chests.
  var best = fallback
  var bestScore = have.getOrDefault(fallback & "_planks") + have.getOrDefault(fallback & "_log") * 4
  for item, count in have:
    if item.endsWith("_planks") and count > bestScore:
      best = item[0 ..< item.len - "_planks".len]
      bestScore = count
    elif item.endsWith("_log") and count * 4 > bestScore:
      best = item[0 ..< item.len - "_log".len]
      bestScore = count * 4
  for c in chests:
    for item, count in c.items:
      if item.endsWith("_planks") and count > bestScore:
        best = item[0 ..< item.len - "_planks".len]
        bestScore = count
      elif item.endsWith("_log") and count * 4 > bestScore:
        best = item[0 ..< item.len - "_log".len]
        bestScore = count * 4
  best

proc resolveGenericItem(task: var BotTask, have: Table[string, int]) =
  ## Resolve generic tool requests ("pickaxe", "axe", etc.) to the best craftable tier.
  let item = task.targetItem
  if item in ["pickaxe", "axe", "shovel", "sword", "hoe"]:
    let headNeed = case item
      of "shovel": 1
      of "sword", "hoe": 2
      else: 3
    if countAvailable(have, task.chests, "iron_ingot") >= headNeed * task.targetCount:
      task.targetItem = "iron_" & item
    elif countAvailable(have, task.chests, "cobblestone") >= headNeed * task.targetCount:
      task.targetItem = "stone_" & item
    else:
      task.targetItem = "wooden_" & item
  elif item == "planks":
    task.targetItem = task.woodPrefix & "_planks"
  elif item == "door":
    task.targetItem = task.woodPrefix & "_door"

proc pullFromChests(task: var BotTask, virtualHave: var Table[string, int],
    item: string, need: int): int =
  ## Queue withdrawals from nearest ordinary chests; returns remaining shortfall.
  var deficit = need - virtualHave.getOrDefault(item)
  if deficit <= 0: return 0
  for c in task.chests:
    if deficit <= 0: break
    var avail = c.items.getOrDefault(item)
    while avail > 0 and deficit > 0:
      # Java transfer() enforces 1..64 per call; chunk larger ingredient pulls cleanly.
      let take = min(64, min(deficit, avail))
      task.withdrawQueue.add (c.pos, item, take)
      virtualHave[item] = virtualHave.getOrDefault(item) + take
      deficit -= take
      avail -= take
  deficit

proc planCraft(task: var BotTask, view: ActorView) =
  ## Compute withdrawals and intermediate crafting steps for targetItem.
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)

  var have: Table[string, int]
  for entry in view.inventory:
    have[entry.item] = have.getOrDefault(entry.item) + entry.count

  task.woodPrefix = pickBestWoodPrefix(have, task.chests, task.woodPrefix)
  resolveGenericItem(task, have)
  task.craftStartCount = view.countCarried(task.targetItem)

  var virtualHave = have
  var missing: seq[string]

  let planks = task.woodPrefix & "_planks"
  let logItem = task.woodPrefix & "_log"
  var totalPlanksNeeded = 0

  let coalAvail = countAvailable(have, task.chests, "coal")
  let charcoalAvail = countAvailable(have, task.chests, "charcoal")
  let torchFuel = if charcoalAvail > coalAvail: "charcoal" else: "coal"

  let specOpt = recipeFor(task.targetItem, task.woodPrefix, torchFuel)
  if specOpt.isSome:
    let spec = specOpt.get()
    task.craftNeedsTable = spec.needsTable
    let batches = (task.targetCount + spec.outputCount - 1) div spec.outputCount
    for ing in spec.ingredients:
      let needTotal = ing.count * batches
      if ing.item == "stick":
        let stickShort = pullFromChests(task, virtualHave, "stick", needTotal)
        if stickShort > 0:
          let stickBatches = (stickShort + 3) div 4
          task.craftQueue.add ("stick", stickBatches)
          totalPlanksNeeded += stickBatches * 2
      elif ing.item == planks:
        totalPlanksNeeded += needTotal
      elif ing.item == "iron_nugget":
        let nuggetShort = pullFromChests(task, virtualHave, "iron_nugget", needTotal)
        if nuggetShort > 0:
          let nuggetBatches = (nuggetShort + 8) div 9
          let ingotShort = pullFromChests(task, virtualHave, "iron_ingot", nuggetBatches)
          if ingotShort > 0:
            missing.add &"{ingotShort} iron_ingot (or {nuggetShort} iron_nugget)"
          else:
            task.craftQueue.add ("iron_nugget", nuggetBatches)
      elif ing.item == "torch":
        let torchShort = pullFromChests(task, virtualHave, "torch", needTotal)
        if torchShort > 0:
          let torchBatches = (torchShort + 3) div 4
          let primary = torchFuel
          let secondary = if primary == "coal": "charcoal" else: "coal"
          let fuelShort = pullFromChests(task, virtualHave, primary, torchBatches)
          if fuelShort > 0:
            let fuelShort2 = pullFromChests(task, virtualHave, secondary,
              virtualHave.getOrDefault(secondary) + fuelShort)
            if fuelShort2 > 0:
              missing.add &"{fuelShort2} coal or charcoal"
          let stickShort = pullFromChests(task, virtualHave, "stick", torchBatches)
          if stickShort > 0:
            let stickBatches = (stickShort + 3) div 4
            task.craftQueue.add ("stick", stickBatches)
            totalPlanksNeeded += stickBatches * 2
          task.craftQueue.add ("torch", torchBatches)
      elif task.targetItem in ["torch", "campfire"] and ing.item in ["coal", "charcoal"]:
        let primary = ing.item
        let secondary = if primary == "coal": "charcoal" else: "coal"
        let short1 = pullFromChests(task, virtualHave, primary, needTotal)
        if short1 > 0:
          let short2 = pullFromChests(task, virtualHave, secondary, virtualHave.getOrDefault(secondary) + short1)
          if short2 > 0:
            missing.add &"{short2} coal or charcoal"
      else:
        let short = pullFromChests(task, virtualHave, ing.item, needTotal)
        if short > 0:
          missing.add &"{short} {ing.item}"

    if task.craftNeedsTable and task.tablePos.isNone and virtualHave.getOrDefault("crafting_table") == 0:
      if pullFromChests(task, virtualHave, "crafting_table", 1) > 0:
        task.craftQueue.add ("crafting_table", 1)
        totalPlanksNeeded += 4

    if totalPlanksNeeded > 0:
      let plankShort = pullFromChests(task, virtualHave, planks, totalPlanksNeeded)
      if plankShort > 0:
        let logsNeed = (plankShort + 3) div 4
        let logShort = pullFromChests(task, virtualHave, logItem, logsNeed)
        if logShort > 0:
          missing.add &"{logShort} {logItem} (or {plankShort} {planks})"
        else:
          task.craftQueue.insert((planks, logsNeed), 0)
          virtualHave[planks] = virtualHave.getOrDefault(planks) + logsNeed * 4

    task.craftQueue.add (task.targetItem, batches)
  else:
    task.craftNeedsTable = true
    task.craftQueue.add (task.targetItem, task.targetCount)

  if missing.len > 0:
    task.finished = true
    task.ok = false
    task.message = &"Missing materials to craft {task.targetItem}: " & missing.join(", ") & "."
    return

  task.craftBatchesDone = 0
  if task.withdrawQueue.len > 0:
    let nextW = task.withdrawQueue[0]
    task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
    task.craftPhase = cfWalkChest
    task.status = &"fetching {nextW.count} {nextW.item} for {task.targetItem}"
  elif task.craftNeedsTable and task.tablePos.isSome:
    let tp = task.tablePos.get()
    task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
    task.craftPhase = cfWalkTable
    task.status = &"walking to crafting table for {task.targetItem}"
  else:
    task.craftPhase = cfCraft
    task.status = &"crafting {task.targetItem}"

const
  CraftPlaceOffsets = [
    (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1),
    (1, 0, 1), (-1, 0, 1), (1, 0, -1), (-1, 0, -1),
    (2, 0, 0), (-2, 0, 0), (0, 0, 2), (0, 0, -2),
    (1, 1, 0), (-1, 1, 0), (0, 1, 1), (0, 1, -1)
  ]

proc isCraftTool*(item: string): bool =
  ## True when a crafted item is a handheld tool or weapon the bot can equip directly.
  item.endsWith("_pickaxe") or item.endsWith("_axe") or item.endsWith("_shovel") or
    item.endsWith("_sword") or item.endsWith("_hoe") or item in ["fishing_rod", "shears", "flint_and_steel", "shield", "bow"]

proc placeCraftTarget(task: var BotTask, view: ActorView, item: string,
    input: var ActorInput, outQuery: var Option[BotQueryReq]): bool =
  ## Try placing one block from CraftPlaceOffsets[task.placeRetries]. Returns false when offsets are exhausted.
  if task.placeRetries >= CraftPlaceOffsets.len:
    return false
  let off = CraftPlaceOffsets[task.placeRetries]
  let px = floor(view.x).int + off[0]
  let py = floor(view.y).int + off[1]
  let pz = floor(view.z).int + off[2]
  task.targetPos = (px, py, pz)
  aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
  let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": item}
  outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
  true

proc craftSupplyReady(task: var BotTask, view: ActorView, item: string, count: int): bool =
  ## Keep ingredients for every remaining recipe, including intermediate crafts.
  if view.supplyRoom(item) >= count: return true
  var reserved = @[task.targetItem, "coal", "charcoal", "crafting_table"]
  for w in task.withdrawQueue: reserved.add w.item
  for step in task.craftQueue:
    reserved.add step.item
    let recipe = recipeFor(step.item, task.woodPrefix)
    if recipe.isNone:
      task.finished = true
      task.ok = false
      task.message = &"My pack is full and I can't identify which ingredients to keep for {step.item}."
      return false
    for ingredient in recipe.get().ingredients: reserved.add ingredient.item
  task.startSupplyStash(item, reserved)

proc handleCraftReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active crafting job.
  if task.supplyStashActive():
    task.handleSupplyStashReply(view, kind, reply)
    return
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.craftPhase
  of cfCheckChests:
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
    task.craftPhase = cfFindTable

  of cfFindTable:
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray and doc["rows"].len > 0:
        let row = doc["rows"][0]
        task.tablePos = some((row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt()))
    except CatchableError:
      discard
    planCraft(task, view)

  of cfWithdraw:
    if task.withdrawQueue.len > 0:
      let doc = try: parseJson(reply) except JsonParsingError: newJObject()
      let moved = doc{"moved"}.getInt()
      let offered = task.supplyOffered
      task.supplyOffered = 0
      if offered > 0 and moved == offered and task.withdrawQueue[0].count > moved:
        task.withdrawQueue[0].count -= moved
        return
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.craftPhase = cfWalkChest
      task.status = &"fetching {nextW.count} {nextW.item} for {task.targetItem}"
    elif task.craftNeedsTable and task.tablePos.isSome:
      let tp = task.tablePos.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.craftPhase = cfWalkTable
      task.status = &"walking to crafting table for {task.targetItem}"
    else:
      task.craftPhase = cfCraft
      task.status = &"crafting {task.targetItem}"

  of cfCraft:
    # Response to placing a temporary crafting_table if we didn't find one.
    var placed = false
    try:
      placed = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if placed:
      task.tablePos = some(task.targetPos)
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= CraftPlaceOffsets.len:
        task.tablePos = some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
        task.placeRetries = 0

  of cfPlace:
    var placed = false
    try:
      placed = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    inc task.placeRetries
    if placed:
      inc task.placedCount
      let remaining = task.targetCount - task.placedCount
      if remaining <= 0 or view.countCarried(task.targetItem) <= 0:
        task.finished = true
        task.ok = true
        task.message = &"Crafted and placed {task.placedCount} {task.targetItem}!"
    elif task.placeRetries >= CraftPlaceOffsets.len:
      task.finished = true
      task.ok = true
      task.message = if task.placedCount > 0:
        &"Crafted and placed {task.placedCount} {task.targetItem} (keeping the rest)."
      else:
        &"Crafted {task.targetItem}, but couldn't find an open spot nearby to place it—holding onto it."

  of cfFindChestOut:
    if not task.deliveryReady(view,kind,reply,task.targetItem): return
    if task.targetChest.isNone:
      task.finished = true
      task.ok = false
      task.message = &"Kept the {task.targetItem}. No matching shared row was reachable."
    else:
      task.craftPhase = cfWalkChestOut

  of cfDepositOut:
    var moved = 0
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool(): moved = doc{"moved"}.getInt(0)
    except CatchableError:
      discard
    task.finished = true
    task.ok = moved == task.targetCount
    task.message = if moved > 0:
      &"Crafted {task.targetItem} and put {moved} in the chest!"
    else:
      &"Crafted {task.targetItem}, couldn't fit it in the chest—I'm holding onto it."

  of cfDrop:
    var dropped = 0
    try:
      dropped = parseJson(reply){"dropped"}.getInt(0)
    except CatchableError:
      discard
    task.finished = true
    task.ok = true
    task.message = if dropped > 0:
      &"Crafted {task.targetItem} and tossed it to you!"
    else:
      &"Crafted {task.targetItem}—I'm holding it for you."

  else:
    discard

proc findDeliveryPlayer(view: ActorView, name: string): Option[PlayerInfo] =
  ## Look up the delivery target player if nearby.
  if name == "": return none(PlayerInfo)
  for p in view.players:
    if p.name.cmpIgnoreCase(name) == 0:
      return some(p)
  none(PlayerInfo)

proc stepCrafting*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Advance the survival crafting task by one game tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = &"Timed out trying to craft {task.targetItem}."
    return
  if task.waitingQueryId != 0: return
  if task.supplyStashActive():
    task.stepSupplyStash(view, input, outQuery)
    return

  case task.craftPhase
  of cfCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of cfFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 32))

  of cfWalkChest:
    if task.withdrawQueue.len == 0:
      task.craftPhase = cfCraft
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.craftPhase = cfWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len > 0:
        let nextW = task.withdrawQueue[0]
        task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      else:
        task.craftPhase = cfCraft

  of cfWithdraw:
    if task.withdrawQueue.len == 0:
      task.craftPhase = cfCraft
      return
    let w = task.withdrawQueue[0]
    if not task.craftSupplyReady(view, w.item, 1):
      task.craftPhase = cfWalkChest
      task.nav = initNav(w.pos.x.float + 0.5, w.pos.y.float, w.pos.z.float + 0.5, 3.0)
      return
    task.supplyOffered = min(min(64, w.count), view.supplyRoom(w.item))
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": task.supplyOffered
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cfWalkTable:
    if task.tablePos.isNone:
      task.craftPhase = cfCraft
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.craftPhase = cfCraft
    elif task.nav.failed:
      task.tablePos = none(BlockPos)
      task.craftPhase = cfCraft

  of cfCraft:
    if task.craftQueue.len == 0:
      let gained = view.countCarried(task.targetItem) - task.craftStartCount
      if gained <= 0:
        task.finished = true
        task.ok = false
        task.message = &"Couldn't craft {task.targetItem} (missing ingredients or crafting table)."
        return
      if task.deliverPlayer == "@place":
        task.placedCount = 0
        task.placeRetries = 0
        task.craftPhase = cfPlace
        task.status = &"placing {task.targetItem}"
      elif task.deliverPlayer == "@chest" or task.deliverPlayer.startsWith("@chest:"):
        task.targetCount = min(gained,task.targetCount)
        task.craftPhase = cfFindChestOut
        task.status = &"checking the shared row for {task.targetItem}"
      elif task.deliverPlayer == "":
        if isCraftTool(task.targetItem):
          let slot = view.findSlot(task.targetItem)
          if slot in 0..8 and view.selectedSlot != slot:
            input.selectSlot = slot.int8
          elif slot >= 9:
            input.swapFrom = slot.int8
            input.swapTo = 0
        task.finished = true
        task.ok = true
        task.message = &"Crafted {gained} {task.targetItem} and kept it."
      else:
        let playerOpt = findDeliveryPlayer(view, task.deliverPlayer)
        if playerOpt.isSome and dist3(view.x, view.y, view.z, playerOpt.get().x, playerOpt.get().y, playerOpt.get().z) <= 48.0:
          let p = playerOpt.get()
          task.nav = initNav(p.x, p.y, p.z, 2.5)
          task.craftPhase = cfWalkPlayer
          task.status = &"bringing {task.targetItem} to {p.name}"
        else:
          task.finished = true
          task.ok = true
          task.message = &"Crafted {gained} {task.targetItem}—I'm holding it for you."
      return

    let (item, batches) = task.craftQueue[0]
    let needs3x3 = not (item.endsWith("_planks") or item in ["stick", "crafting_table", "torch", "shears"])
    if needs3x3:
      if task.tablePos.isNone and view.countCarried("crafting_table") > 0:
        if placeCraftTarget(task, view, "crafting_table", input, outQuery):
          return
        task.tablePos = some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
        task.placeRetries = 0
      if task.tablePos.isSome:
        let tp = task.tablePos.get()
        if dist3(view.x, view.y + EyeHeight, view.z,
            tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5) > 4.2:
          task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
          task.craftPhase = cfWalkTable
          return

    let id = itemIds.getOrDefault(item, 0)
    if id <= 0:
      task.craftQueue.delete(0)
      task.craftBatchesDone = 0
      return

    let recipe = recipeFor(item, task.woodPrefix)
    if not task.craftSupplyReady(view, item, recipe.get(RecipeSpec(outputCount: 1)).outputCount):
      return
    input.craft = true
    input.craftItem = id
    inc task.craftBatchesDone
    if task.craftBatchesDone >= batches:
      task.craftQueue.delete(0)
      task.craftBatchesDone = 0

  of cfPlace:
    if task.targetItem == "chest":
      # Never try actor-relative offsets on the farm or road. Use the same
      # room and arrival checks as upkeep without starting unrelated chores.
      let
        requested = min(task.targetCount, view.countCarried("chest") - task.craftStartCount)
        recipient = task.replyRecipient
      if requested <= 0:
        task.finished = true
        task.ok = false
        task.message = "No new chest left to place."
        return
      task.startBaseUpkeep(view, recipient)
      task.buildingKind = "craftedChest"
      task.targetCount = requested
      return
    if task.placedCount >= task.targetCount or view.countCarried(task.targetItem) <= 0:
      task.finished = true
      task.ok = true
      task.message = &"Crafted and placed {task.placedCount} {task.targetItem}!"
      return
    if not placeCraftTarget(task, view, task.targetItem, input, outQuery):
      task.finished = true
      task.ok = true
      task.message = if task.placedCount > 0:
        &"Crafted and placed {task.placedCount} {task.targetItem} (keeping the rest)."
      else:
        &"Crafted {task.targetItem}, but couldn't find an open spot nearby to place it—holding onto it."

  of cfFindChestOut:
    outQuery = some(task.deliveryQuery())

  of cfWalkChestOut:
    if task.targetChest.isSome and task.stepToChest(task.targetChest.get,view,input,outQuery):
      task.craftPhase = cfDepositOut
    elif task.nav.failed or task.targetChest.isNone:
      task.finished = true
      task.ok = false
      task.message = &"Kept the {task.targetItem}. I couldn't reach the shared aisle."

  of cfDepositOut:
    let cp = task.targetChest.get()
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    let count = min(task.targetCount, view.countCarried(task.targetItem) - task.craftStartCount)
    if count <= 0:
      task.finished = true
      task.ok = false
      task.message = "No new output left to deliver."
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": cp.x, "y": cp.y, "z": cp.z,
      "item": "minecraft:" & task.targetItem, "count": count
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cfWalkPlayer:
    let playerOpt = findDeliveryPlayer(view, task.deliverPlayer)
    if playerOpt.isNone:
      task.finished = true
      task.ok = true
      task.message = &"Crafted {task.targetItem}—I'm holding it for you."
      return
    let p = playerOpt.get()
    let d = dist3(view.x, view.y, view.z, p.x, p.y, p.z)
    if d <= 3.0:
      aimAt(view, p.x, p.y + 1.1, p.z, input)
      task.craftPhase = cfDrop
      return
    task.nav.targetX = p.x
    task.nav.targetY = p.y
    task.nav.targetZ = p.z
    task.nav.radius = 2.5
    if stepNav(view, task.nav, input, outQuery):
      task.craftPhase = cfDrop
    elif task.nav.failed:
      task.finished = true
      task.ok = true
      task.message = &"Crafted {task.targetItem}, but I couldn't reach you—I'm holding it."

  of cfDrop:
    let playerOpt = findDeliveryPlayer(view, task.deliverPlayer)
    if playerOpt.isSome:
      let p = playerOpt.get()
      aimAt(view, p.x, p.y + 1.1, p.z, input)
    let px = floor(view.x).int
    let py = floor(view.y).int
    let pz = floor(view.z).int
    let req = %*{
      "action": "dropItem",
      "x": px, "y": py, "z": pz,
      "item": task.targetItem,
      "count": task.targetCount
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
