## Supply planning and chest/crafting accounting for the survival blueprint builder.

import
  std/[json, strformat, strutils, tables],
  ./[blueprints, build_checks, nav, supply_stash, types]

const BurnableLogs* = ["oak_log", "spruce_log", "birch_log", "dark_oak_log",
  "acacia_log", "jungle_log", "mangrove_log", "cherry_log"]

proc buildFittingCraft*(view: ActorView, item: string): BotQueryReq =
  ## Ask the survival adapter to craft a fence or table only if the output fits.
  var ingredients = newJObject()
  if item == "crafting_table":
    for stack in view.inventory:
      if stack.item.endsWith("_planks"):
        ingredients["minecraft:" & stack.item] = %4
  else:
    let wood = item[0 ..< item.len - "_fence".len]
    ingredients["minecraft:" & wood & "_planks"] = %4
    ingredients["minecraft:stick"] = %2
  let recipe = "minecraft:" & item
  let payload = %*{"recipe": recipe, "output": recipe, "use": ingredients}
  BotQueryReq(kind: "craft", payload: $payload)

proc buildSupplyReady*(task: var BotTask, view: ActorView, item: string, count: int): bool =
  ## Make room without banking plan blocks, queued parts or construction reserves.
  if view.supplyRoom(item) >= count: return true
  var protected = @["stick", "crafting_table", "coal", "charcoal"]
  if task.buildingKind != "remodel":
    protected.add ["cobblestone", "dirt"] # Foundation and landing filler.
  for cell in task.blueprint.cells: protected.add cell.item
  for cell in task.buildPlan: protected.add cell.item
  for w in task.withdrawQueue: protected.add w.item
  for craft in task.craftQueue:
    protected.add craft.item
    if craft.item == "furnace": protected.add "cobblestone"
    if craft.item == "stone_bricks": protected.add "stone"
    if craft.item in ["bookshelf", "book", "paper", "enchanting_table"]:
      protected.add ["leather", "sugar_cane", "paper", "book", "obsidian", "diamond"]
    if craft.item in ["lantern", "chain", "iron_nugget"]:
      protected.add ["iron_ingot", "iron_nugget", "torch"]
    if craft.item in ["polished_deepslate", "deepslate_bricks"]:
      protected.add ["cobbled_deepslate", "polished_deepslate"]
    if craft.item == "glass_pane": protected.add "glass"
    if craft.item == "hay_block": protected.add "wheat"
    if craft.item == "barrel": protected.add task.woodPrefix & "_slab"
    if craft.item == "campfire": protected.add BurnableLogs
    if craft.item.endsWith("_wall"):
      let base = if craft.item == "cobblestone_wall": "cobblestone"
        elif craft.item == "stone_brick_wall": "stone_bricks"
        elif craft.item == "cobbled_deepslate_wall": "cobbled_deepslate"
        elif craft.item == "deepslate_brick_wall": "deepslate_bricks"
        elif craft.item == "brick_wall": "bricks"
        elif craft.item == "mossy_cobblestone_wall": "mossy_cobblestone"
        else: ""
      if base != "": protected.add base
  task.startSupplyStash(item, protected)

proc buildBatchSize*(item: string): int =
  ## Size the next ordinary builder recipe's output stack.
  if item.endsWith("_slab"): 6
  elif item.endsWith("_planks") or item.endsWith("_stairs") or
      item in ["stick", "torch", "stone_bricks"]: 4
  elif item.endsWith("_door") or item.endsWith("_fence") or item.endsWith("_sign") or
      item in ["ladder", "paper"]: 3
  elif item == "rail": 16
  elif item == "powered_rail": 6
  elif item == "iron_nugget": 9
  elif item == "glass_pane": 16
  elif item.endsWith("_wall"): 6
  elif item.endsWith("_trapdoor"): 2
  elif item in ["polished_deepslate", "deepslate_bricks", "polished_andesite", "polished_diorite", "polished_granite"]: 4
  else: 1

proc planSupplies*(task: var BotTask, view: ActorView) =
  ## Determine withdrawals from ordinary chests and crafting steps needed for the blueprint.
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)
  var have: Table[string, int]
  for entry in view.inventory:
    have[entry.item] = have.getOrDefault(entry.item) + entry.count

  # Pick the most abundant wood species across carried inventory + ordinary chests so we never chop 120 logs
  # of oak/birch while stuck trying to fulfill a blueprint with a 2-plank scrap of another species!
  # Never swap species or rewrite blueprint materials when resuming an already-started buildPlan.
  let isCustomBp = task.buildingKind in ["custom", "remodel"] or task.buildingKind.startsWith("ascii:") or task.buildPlan.len > 0
  if isCustomBp and not task.restoring:
    for cell in task.blueprint.cells:
      if cell.item.endsWith("_planks"):
        task.woodPrefix = cell.item[0 ..< cell.item.len - "_planks".len]
        break
    for cell in task.blueprint.cells:
      if cell.item.endsWith("_log"):
        task.woodPrefix = cell.item[0 ..< cell.item.len - "_log".len]
        break
  elif not isCustomBp and task.landingSupply.count == 0:
    var woodEquiv = initTable[string, int]()
    for item, count in have:
      if count <= 0: continue
      if item.endsWith("_planks"):
        let p = item[0 ..< item.len - "_planks".len]
        woodEquiv[p] = woodEquiv.getOrDefault(p) + count
      elif item.endsWith("_log"):
        let p = item[0 ..< item.len - "_log".len]
        woodEquiv[p] = woodEquiv.getOrDefault(p) + count * 4
    for c in task.chests:
      for item, count in c.items:
        if count <= 0: continue
        if item.endsWith("_planks"):
          let p = item[0 ..< item.len - "_planks".len]
          woodEquiv[p] = woodEquiv.getOrDefault(p) + count
        elif item.endsWith("_log"):
          let p = item[0 ..< item.len - "_log".len]
          woodEquiv[p] = woodEquiv.getOrDefault(p) + count * 4
    var bestWood = task.woodPrefix
    var bestEquiv = woodEquiv.getOrDefault(task.woodPrefix)
    for p, qty in woodEquiv:
      if qty > bestEquiv:
        bestEquiv = qty
        bestWood = p
    # A stocked door and window bars should not trigger a different lumber order.
    let fittingsReady = task.buildingKind == "chicken_coop" and
      have.getOrDefault(task.woodPrefix & "_door") >= 1
    if not fittingsReady and bestWood != task.woodPrefix and bestEquiv >= 8:
      task.woodPrefix = bestWood
      task.blueprint = rotateBlueprint(resolveBlueprint(task.buildingKind, bestWood), task.buildFacing)

  if task.buildingKind == "fortress_wall" and task.buildPlan.len == 0:
    # A wood-gathering pass may have changed the rotated door design.
    task.blueprint = rotateBlueprint(fortressWallBlueprint(task.woodPrefix),task.buildFacing)
    let footers = task.wallBase(task.siteBlocks)
    task.siteBlocks.clear()
    if task.finished: return
    task.blueprint.cells.add footers
    task.blueprint.sortBlueprint()

  # Adapt stone_bricks -> cobblestone when chests/inventory hold plenty of raw cobblestone
  # but lack smelted stone_bricks, so survival stone halls/walls/towers build solid instead of skeletal.
  if not isCustomBp:
    var wantStoneBricks = 0
    var wantCobble = 0
    for cell in task.blueprint.cells:
      if cell.item == "stone_bricks": inc wantStoneBricks
      elif cell.item == "cobblestone": inc wantCobble
    if wantStoneBricks > 0:
      var availSB = have.getOrDefault("stone_bricks") + (have.getOrDefault("stone") div 4) * 4
      var availCobble = have.getOrDefault("cobblestone")
      for c in task.chests:
        availSB += c.items.getOrDefault("stone_bricks") + (c.items.getOrDefault("stone") div 4) * 4
        availCobble += c.items.getOrDefault("cobblestone")
      if availSB < wantStoneBricks and (availCobble >= wantStoneBricks + wantCobble or availCobble > availSB):
        for i in 0 ..< task.blueprint.cells.len:
          if task.blueprint.cells[i].item == "stone_bricks":
            task.blueprint.cells[i].item = "cobblestone"
    # Adapt cobblestone -> cobbled_deepslate for defensive/stone builds when base storage has abundant
    # cobbled_deepslate (e.g. from deep mines) but lacks raw cobblestone, avoiding blocked survival walls (#113).
    if task.buildingKind in ["fortress_wall", "perimeter_wall", "watchtower", "stone_storage_hall", "chicken_coop"]:
      var needCobble = 0
      for cell in task.blueprint.cells:
        if cell.item == "cobblestone": inc needCobble
      if needCobble > 0:
        var availCobble = have.getOrDefault("cobblestone")
        var availDeepslate = have.getOrDefault("cobbled_deepslate")
        for c in task.chests:
          availCobble += c.items.getOrDefault("cobblestone")
          availDeepslate += c.items.getOrDefault("cobbled_deepslate")
        if availCobble < needCobble and availDeepslate >= needCobble:
          for i in 0 ..< task.blueprint.cells.len:
            if task.blueprint.cells[i].item == "cobblestone":
              task.blueprint.cells[i].item = "cobbled_deepslate"

  var freshNeeded = materialCounts(task.blueprint)
  if task.buildingKind == "remodel":
    for cell in task.blueprint.cells:
      let pos: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
      if cell.matchesBuildCell(task.siteBlocks.getOrDefault(pos)):
        freshNeeded[cell.item] = freshNeeded.getOrDefault(cell.item) - 1
  if task.landingSupply.count > 0:
    freshNeeded[task.landingSupply.item] = freshNeeded.getOrDefault(task.landingSupply.item) + task.landingSupply.count
  var virtualHave = have

  template withdrawFromChests(itemName: string, wantCount: int) =
    var rem = wantCount - virtualHave.getOrDefault(itemName)
    if rem > 0:
      for i in 0 ..< task.chests.len:
        if rem <= 0: break
        let avail = task.chests[i].items.getOrDefault(itemName)
        if avail > 0:
          let take = min(rem, avail)
          task.withdrawQueue.add (task.chests[i].pos, itemName, take)
          task.chests[i].items[itemName] = avail - take
          virtualHave[itemName] = virtualHave.getOrDefault(itemName) + take
          rem -= take

  let planks = task.woodPrefix & "_planks"
  let logItem = task.woodPrefix & "_log"
  for item, req in freshNeeded:
    if item == planks: continue
    withdrawFromChests(item, req)

  var extraPlanksNeeded = 0
  var extraSticksNeeded = 0
  var extraLogsNeeded = 0

  # Prioritize enchanting_table BEFORE bookshelves so the table always reserves its 1 book first.
  if freshNeeded.getOrDefault("enchanting_table") > virtualHave.getOrDefault("enchanting_table"):
    for (ing, cnt) in [("obsidian", 4), ("diamond", 2), ("book", 1)]:
      withdrawFromChests(ing, cnt)
    if virtualHave.getOrDefault("book") < 1:
      for (ing, cnt) in [("paper", 3), ("leather", 1), ("sugar_cane", 3)]:
        withdrawFromChests(ing, cnt)
      if virtualHave.getOrDefault("paper") < 3 and virtualHave.getOrDefault("sugar_cane") >= 3:
        task.craftQueue.add ("paper", 1)
        virtualHave["sugar_cane"] = virtualHave.getOrDefault("sugar_cane") - 3
        virtualHave["paper"] = virtualHave.getOrDefault("paper") + 3
      if virtualHave.getOrDefault("paper") >= 3 and virtualHave.getOrDefault("leather") >= 1:
        task.craftQueue.add ("book", 1)
        virtualHave["paper"] = virtualHave.getOrDefault("paper") - 3
        virtualHave["leather"] = virtualHave.getOrDefault("leather") - 1
        virtualHave["book"] = virtualHave.getOrDefault("book") + 1
    if virtualHave.getOrDefault("obsidian") >= 4 and virtualHave.getOrDefault("diamond") >= 2 and
        virtualHave.getOrDefault("book") >= 1:
      task.craftQueue.add ("enchanting_table", 1)
      virtualHave["obsidian"] = virtualHave.getOrDefault("obsidian") - 4
      virtualHave["diamond"] = virtualHave.getOrDefault("diamond") - 2
      virtualHave["book"] = virtualHave.getOrDefault("book") - 1

  # Plan crafting for wood items (planks, crafting_table, chest, door, fence, fence_gate), furnace, and bookshelves.
  for item, req in freshNeeded:
    if item == "enchanting_table": continue
    let deficit = req - virtualHave.getOrDefault(item)
    if deficit <= 0: continue
    if item == "crafting_table":
      task.craftQueue.add ("crafting_table", deficit)
      extraPlanksNeeded += deficit * 4
    elif item == "chest":
      task.craftQueue.add ("chest", deficit)
      extraPlanksNeeded += deficit * 8
    elif item.endsWith("_door"):
      let batches = (deficit + 2) div 3
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 6
    elif item.endsWith("_fence_gate"):
      task.craftQueue.add (item, deficit)
      extraPlanksNeeded += deficit * 2
      extraSticksNeeded += deficit * 4
    elif item.endsWith("_fence"):
      let batches = (deficit + 2) div 3
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 4
      extraSticksNeeded += batches * 2
    elif item == "ladder":
      let batches = (deficit + 2) div 3
      task.craftQueue.add (item, batches)
      extraSticksNeeded += batches * 7
    elif item == "furnace":
      let reserved = freshNeeded.getOrDefault("cobblestone")
      withdrawFromChests("cobblestone", reserved + deficit * 8)
      let availForFurnace = virtualHave.getOrDefault("cobblestone") - reserved
      let craftable = min(deficit, availForFurnace div 8)
      if craftable > 0:
        task.craftQueue.add ("furnace", craftable)
        virtualHave["cobblestone"] = virtualHave.getOrDefault("cobblestone") - craftable * 8
    elif item == "stone_bricks":
      let batches = (deficit + 3) div 4
      withdrawFromChests("stone", batches * 4)
      let craftable = min(batches, virtualHave.getOrDefault("stone") div 4)
      if craftable > 0:
        task.craftQueue.add ("stone_bricks", craftable)
        virtualHave["stone"] = virtualHave.getOrDefault("stone") - craftable * 4
    elif item == "copper_block":
      withdrawFromChests("copper_ingot", deficit * 9)
      let craftable = min(deficit, virtualHave.getOrDefault("copper_ingot") div 9)
      if craftable > 0:
        task.craftQueue.add ("copper_block", craftable)
        virtualHave["copper_ingot"] = virtualHave.getOrDefault("copper_ingot") - craftable * 9
    elif item in ["polished_andesite", "polished_diorite", "polished_granite"]:
      let baseStone = item["polished_".len .. ^1]
      let batches = (deficit + 3) div 4
      withdrawFromChests(baseStone, batches * 4)
      let craftable = min(batches, virtualHave.getOrDefault(baseStone) div 4)
      if craftable > 0:
        task.craftQueue.add (item, craftable)
        virtualHave[baseStone] = virtualHave.getOrDefault(baseStone) - craftable * 4
    elif item == "torch":
      let batches = (deficit + 3) div 4
      withdrawFromChests("coal", batches)
      var fuel = virtualHave.getOrDefault("coal")
      if fuel < batches:
        withdrawFromChests("charcoal", batches - fuel)
        fuel += virtualHave.getOrDefault("charcoal")
      let craftable = min(batches, fuel)
      if craftable > 0:
        task.craftQueue.add ("torch", craftable)
        extraSticksNeeded += craftable
    elif item.endsWith("_sign"):
      let batches = (deficit + 2) div 3
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 6
      extraSticksNeeded += batches
    elif item == "stone_brick_slab" or item == "cobblestone_slab":
      let base = if item == "stone_brick_slab": "stone_bricks" else: "cobblestone"
      let batches = (deficit + 5) div 6
      withdrawFromChests(base, batches * 3)
      let craftable = min(batches, virtualHave.getOrDefault(base) div 3)
      if craftable > 0:
        task.craftQueue.add (item, craftable)
        virtualHave[base] = virtualHave.getOrDefault(base) - craftable * 3
    elif item == "stone_brick_stairs" or item == "cobblestone_stairs":
      let base = if item == "stone_brick_stairs": "stone_bricks" else: "cobblestone"
      let batches = (deficit + 3) div 4
      withdrawFromChests(base, batches * 6)
      let craftable = min(batches, virtualHave.getOrDefault(base) div 6)
      if craftable > 0:
        task.craftQueue.add (item, craftable)
        virtualHave[base] = virtualHave.getOrDefault(base) - craftable * 6
    elif item.endsWith("_slab") and item.startsWith(task.woodPrefix & "_"):
      let batches = (deficit + 5) div 6
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 3
    elif item.endsWith("_stairs") and item.startsWith(task.woodPrefix & "_"):
      let batches = (deficit + 3) div 4
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 6
    elif item == "rail":
      let batches = (deficit + 15) div 16
      withdrawFromChests("iron_ingot", batches * 6)
      let craftable = min(batches, virtualHave.getOrDefault("iron_ingot") div 6)
      if craftable > 0:
        task.craftQueue.add ("rail", craftable)
        virtualHave["iron_ingot"] = virtualHave.getOrDefault("iron_ingot") - craftable * 6
        extraSticksNeeded += craftable
    elif item == "powered_rail":
      let batches = (deficit + 5) div 6
      withdrawFromChests("gold_ingot", batches * 6)
      withdrawFromChests("redstone", batches)
      let craftable = min(batches, min(virtualHave.getOrDefault("gold_ingot") div 6, virtualHave.getOrDefault("redstone")))
      if craftable > 0:
        task.craftQueue.add ("powered_rail", craftable)
        virtualHave["gold_ingot"] = virtualHave.getOrDefault("gold_ingot") - craftable * 6
        virtualHave["redstone"] = virtualHave.getOrDefault("redstone") - craftable
        extraSticksNeeded += craftable
    elif item == "redstone_torch":
      withdrawFromChests("redstone", deficit)
      let craftable = min(deficit, virtualHave.getOrDefault("redstone"))
      if craftable > 0:
        task.craftQueue.add ("redstone_torch", craftable)
        virtualHave["redstone"] = virtualHave.getOrDefault("redstone") - craftable
        extraSticksNeeded += craftable
    elif item == "bookshelf":
      withdrawFromChests("book", deficit * 3)
      var booksNeed = deficit * 3 - virtualHave.getOrDefault("book")
      if booksNeed > 0:
        for (ing, mult) in [("leather", 1), ("paper", 3), ("sugar_cane", 3)]:
          withdrawFromChests(ing, booksNeed * mult)
        let paperFromCane = (virtualHave.getOrDefault("sugar_cane") div 3) * 3
        if paperFromCane > 0:
          task.craftQueue.add ("paper", paperFromCane div 3)
          virtualHave["sugar_cane"] = virtualHave.getOrDefault("sugar_cane") - paperFromCane
          virtualHave["paper"] = virtualHave.getOrDefault("paper") + paperFromCane
        let craftBooks = min(booksNeed, min(virtualHave.getOrDefault("leather"), virtualHave.getOrDefault("paper") div 3))
        if craftBooks > 0:
          task.craftQueue.add ("book", craftBooks)
          virtualHave["leather"] = virtualHave.getOrDefault("leather") - craftBooks
          virtualHave["paper"] = virtualHave.getOrDefault("paper") - craftBooks * 3
          virtualHave["book"] = virtualHave.getOrDefault("book") + craftBooks
      let craftShelves = min(deficit, virtualHave.getOrDefault("book") div 3)
      if craftShelves > 0:
        task.craftQueue.add ("bookshelf", craftShelves)
        extraPlanksNeeded += craftShelves * 6
    elif item == "lantern":
      withdrawFromChests("iron_nugget", deficit * 8)
      var nuggets = virtualHave.getOrDefault("iron_nugget")
      if nuggets < deficit * 8:
        let ingotsNeeded = (deficit * 8 - nuggets + 8) div 9
        withdrawFromChests("iron_ingot", ingotsNeeded)
        let craftNuggets = min(ingotsNeeded, virtualHave.getOrDefault("iron_ingot"))
        if craftNuggets > 0:
          task.craftQueue.add ("iron_nugget", craftNuggets)
          virtualHave["iron_ingot"] = virtualHave.getOrDefault("iron_ingot") - craftNuggets
          virtualHave["iron_nugget"] = virtualHave.getOrDefault("iron_nugget") + craftNuggets * 9
      withdrawFromChests("torch", deficit)
      var torches = virtualHave.getOrDefault("torch")
      if torches < deficit:
        let torchBatches = (deficit - torches + 3) div 4
        withdrawFromChests("coal", torchBatches)
        var fuel = virtualHave.getOrDefault("coal")
        if fuel < torchBatches:
          withdrawFromChests("charcoal", torchBatches - fuel)
          fuel += virtualHave.getOrDefault("charcoal")
        let craftTorch = min(torchBatches, fuel)
        if craftTorch > 0:
          task.craftQueue.add ("torch", craftTorch)
          extraSticksNeeded += craftTorch
          virtualHave["torch"] = torches + craftTorch * 4
          virtualHave["coal"] = virtualHave.getOrDefault("coal") - craftTorch
      let craftLanterns = min(deficit, min(virtualHave.getOrDefault("iron_nugget") div 8, virtualHave.getOrDefault("torch")))
      if craftLanterns > 0:
        task.craftQueue.add ("lantern", craftLanterns)
        virtualHave["iron_nugget"] = virtualHave.getOrDefault("iron_nugget") - craftLanterns * 8
        virtualHave["torch"] = virtualHave.getOrDefault("torch") - craftLanterns
    elif item == "chain":
      withdrawFromChests("iron_nugget", deficit * 2)
      let nuggets = virtualHave.getOrDefault("iron_nugget")
      let ingotsForNuggets = if nuggets < deficit * 2: (deficit * 2 - nuggets + 8) div 9 else: 0
      withdrawFromChests("iron_ingot", deficit + ingotsForNuggets)
      let availIngots = virtualHave.getOrDefault("iron_ingot")
      let maxChains = min(deficit, (availIngots * 9 + nuggets) div 11)
      let needNuggets = max(0, maxChains * 2 - nuggets)
      let craftNuggets = if needNuggets > 0: (needNuggets + 8) div 9 else: 0
      if craftNuggets > 0:
        task.craftQueue.add ("iron_nugget", craftNuggets)
        virtualHave["iron_ingot"] = virtualHave.getOrDefault("iron_ingot") - craftNuggets
        virtualHave["iron_nugget"] = virtualHave.getOrDefault("iron_nugget") + craftNuggets * 9
      if maxChains > 0:
        task.craftQueue.add ("chain", maxChains)
        virtualHave["iron_nugget"] = virtualHave.getOrDefault("iron_nugget") - maxChains * 2
        virtualHave["iron_ingot"] = virtualHave.getOrDefault("iron_ingot") - maxChains
    elif item == "polished_deepslate":
      let batches = (deficit + 3) div 4
      withdrawFromChests("cobbled_deepslate", batches * 4)
      let craftable = min(batches, virtualHave.getOrDefault("cobbled_deepslate") div 4)
      if craftable > 0:
        task.craftQueue.add ("polished_deepslate", craftable)
        virtualHave["cobbled_deepslate"] = virtualHave.getOrDefault("cobbled_deepslate") - craftable * 4
    elif item == "deepslate_bricks":
      let batches = (deficit + 3) div 4
      withdrawFromChests("polished_deepslate", batches * 4)
      var pd = virtualHave.getOrDefault("polished_deepslate")
      if pd < batches * 4:
        let pdBatches = (batches * 4 - pd + 3) div 4
        withdrawFromChests("cobbled_deepslate", pdBatches * 4)
        let craftPd = min(pdBatches, virtualHave.getOrDefault("cobbled_deepslate") div 4)
        if craftPd > 0:
          task.craftQueue.add ("polished_deepslate", craftPd)
          virtualHave["cobbled_deepslate"] = virtualHave.getOrDefault("cobbled_deepslate") - craftPd * 4
          virtualHave["polished_deepslate"] = virtualHave.getOrDefault("polished_deepslate") + craftPd * 4
      let craftBricks = min(batches, virtualHave.getOrDefault("polished_deepslate") div 4)
      if craftBricks > 0:
        task.craftQueue.add ("deepslate_bricks", craftBricks)
        virtualHave["polished_deepslate"] = virtualHave.getOrDefault("polished_deepslate") - craftBricks * 4
    elif item.endsWith("_wall"):
      let wallBase = if item == "cobblestone_wall": "cobblestone"
        elif item == "stone_brick_wall": "stone_bricks"
        elif item == "cobbled_deepslate_wall": "cobbled_deepslate"
        elif item == "deepslate_brick_wall": "deepslate_bricks"
        elif item == "brick_wall": "bricks"
        elif item == "mossy_cobblestone_wall": "mossy_cobblestone"
        else: ""
      if wallBase != "":
        let batches = (deficit + 5) div 6
        withdrawFromChests(wallBase, batches * 6)
        let craftable = min(batches, virtualHave.getOrDefault(wallBase) div 6)
        if craftable > 0:
          task.craftQueue.add (item, craftable)
          virtualHave[wallBase] = virtualHave.getOrDefault(wallBase) - craftable * 6
    elif item == "glass_pane":
      let batches = (deficit + 15) div 16
      withdrawFromChests("glass", batches * 6)
      let craftable = min(batches, virtualHave.getOrDefault("glass") div 6)
      if craftable > 0:
        task.craftQueue.add ("glass_pane", craftable)
        virtualHave["glass"] = virtualHave.getOrDefault("glass") - craftable * 6
    elif item == "hay_block":
      withdrawFromChests("wheat", deficit * 9)
      let craftable = min(deficit, virtualHave.getOrDefault("wheat") div 9)
      if craftable > 0:
        task.craftQueue.add ("hay_block", craftable)
        virtualHave["wheat"] = virtualHave.getOrDefault("wheat") - craftable * 9
    elif item == "barrel":
      let slabItem = task.woodPrefix & "_slab"
      let slabsNeed = deficit * 2
      withdrawFromChests(slabItem, freshNeeded.getOrDefault(slabItem) + slabsNeed)
      let availSlabs = max(0, virtualHave.getOrDefault(slabItem) - freshNeeded.getOrDefault(slabItem))
      if availSlabs < slabsNeed:
        let sb = (slabsNeed - availSlabs + 5) div 6
        task.craftQueue.add (slabItem, sb)
        extraPlanksNeeded += sb * 3
      task.craftQueue.add ("barrel", deficit)
      extraPlanksNeeded += deficit * 6
    elif item == "campfire":
      withdrawFromChests("coal", deficit)
      var fuel = virtualHave.getOrDefault("coal")
      if fuel < deficit:
        withdrawFromChests("charcoal", deficit - fuel)
        fuel += virtualHave.getOrDefault("charcoal")
      let craftable = min(deficit, fuel)
      if craftable > 0:
        task.craftQueue.add ("campfire", craftable)
        extraSticksNeeded += craftable * 3
        let useCoal = min(craftable, virtualHave.getOrDefault("coal"))
        virtualHave["coal"] = virtualHave.getOrDefault("coal") - useCoal
        virtualHave["charcoal"] = virtualHave.getOrDefault("charcoal") - (craftable - useCoal)
        # Campfires burn any burnable log, so spend spare logs of every species
        # before asking for more of the blueprint's own wood.
        var needLogs = craftable * 3
        let reservedOwn = freshNeeded.getOrDefault(logItem) + extraLogsNeeded
        withdrawFromChests(logItem, reservedOwn + needLogs)
        let ownTake = min(needLogs, max(0, virtualHave.getOrDefault(logItem) - reservedOwn))
        if ownTake > 0:
          extraLogsNeeded += ownTake
          needLogs -= ownTake
        for lg in BurnableLogs:
          if needLogs <= 0: break
          if lg == logItem: continue
          let reserved = freshNeeded.getOrDefault(lg)
          withdrawFromChests(lg, reserved + needLogs)
          let take = min(needLogs, max(0, virtualHave.getOrDefault(lg) - reserved))
          if take > 0:
            virtualHave[lg] = virtualHave.getOrDefault(lg) - take
            needLogs -= take
        if needLogs > 0: extraLogsNeeded += needLogs
    elif item.endsWith("_trapdoor") and item.startsWith(task.woodPrefix & "_"):
      let batches = (deficit + 1) div 2
      task.craftQueue.add (item, batches)
      extraPlanksNeeded += batches * 6

  # Craft sticks before fences/gates if needed.
  if extraSticksNeeded > 0:
    withdrawFromChests("stick", extraSticksNeeded)
    let stickDeficit = extraSticksNeeded - virtualHave.getOrDefault("stick")
    if stickDeficit > 0:
      let stickBatches = (stickDeficit + 3) div 4
      task.craftQueue.insert(("stick", stickBatches), 0)
      extraPlanksNeeded += stickBatches * 2

  # For nether_portal, also pull or craft a flint_and_steel to ignite the frame.
  if task.buildingKind == "nether_portal" and virtualHave.getOrDefault("flint_and_steel") <= 0:
    withdrawFromChests("flint_and_steel", 1)
    if virtualHave.getOrDefault("flint_and_steel") <= 0:
      withdrawFromChests("iron_ingot", 1)
      withdrawFromChests("flint", 1)
      if virtualHave.getOrDefault("iron_ingot") >= 1 and virtualHave.getOrDefault("flint") >= 1:
        task.craftQueue.add ("flint_and_steel", 1)

  # Verify all mandatory non-harvestable rare and structural masonry materials exist
  # (inventory + chests + planned crafts) before placing a single block—prevents broken partial
  # builds like a 2-obsidian Nether portal or a watchtower/wall missing entire stone layers!
  const mandatoryMaterials = [
    "obsidian", "enchanting_table", "anvil", "brewing_stand", "beacon", "furnace",
    "crying_obsidian", "respawn_anchor", "iron_block", "gold_block", "diamond_block",
    "cobblestone", "stone_bricks", "cobbled_deepslate", "bricks", "copper_block"
  ]
  for item in mandatoryMaterials:
    let req = freshNeeded.getOrDefault(item)
    if req > 0:
      var planned = virtualHave.getOrDefault(item)
      let batchYield = if item == "stone_bricks": 4 else: 1
      for step in task.craftQueue:
        if step.item == item: planned += step.count * batchYield
      if planned < req:
        task.finished = true
        task.ok = false
        task.message = &"I need {req} {item} to build a {task.buildingKind} (only have {planned})—not starting a partial build."
        return

  # Reserve 4 extra planks for a temporary crafting_table only when the blueprint itself already needs wood
  # (stone/copper builds use existing base crafting tables via bsFindTable instead of chopping trees!).
  let needsWood = freshNeeded.getOrDefault(planks) > 0 or freshNeeded.getOrDefault(logItem) > 0 or
    extraPlanksNeeded > 0 or extraLogsNeeded > 0
  if needsWood and task.craftQueue.len > 0 and virtualHave.getOrDefault("crafting_table") <= freshNeeded.getOrDefault("crafting_table"):
    extraPlanksNeeded += 4

  # Account for planks needed directly + for crafted wood items, reserving logs placed directly (e.g. corner pillars).
  let directLogsNeeded = freshNeeded.getOrDefault(logItem) + extraLogsNeeded
  let totalPlanksNeeded = freshNeeded.getOrDefault(planks) + extraPlanksNeeded
  var plankDeficit = totalPlanksNeeded - virtualHave.getOrDefault(planks)
  let spareLogs = max(0, virtualHave.getOrDefault(logItem) - directLogsNeeded)
  if plankDeficit > 0 and spareLogs * 4 < plankDeficit:
    withdrawFromChests(planks, totalPlanksNeeded - spareLogs * 4)
    plankDeficit = totalPlanksNeeded - virtualHave.getOrDefault(planks)
  let logsForPlanks = if plankDeficit > 0: (plankDeficit + 3) div 4 else: 0
  let totalLogsNeeded = directLogsNeeded + logsForPlanks
  if totalLogsNeeded > virtualHave.getOrDefault(logItem):
    withdrawFromChests(logItem, totalLogsNeeded)
  if logsForPlanks > 0:
    task.craftQueue.insert((planks, logsForPlanks), 0)

  let logsAvailable = virtualHave.getOrDefault(logItem)
  if totalLogsNeeded > logsAvailable and not task.buildTriedWood and task.withdrawQueue.len == 0:
    task.buildTriedWood = true
    task.logsWanted = clamp(totalLogsNeeded - logsAvailable, 4, 64)
    let needsSpeciesWood = freshNeeded.getOrDefault(logItem) > 0 or freshNeeded.getOrDefault(planks) > 0
    task.species = if (isCustomBp and needsSpeciesWood) or task.landingSupply.count > 0: logItem else: ""
    task.startLogs = view.countCarried(if task.species == "": "*_log" else: task.species)
    task.logsGained = 0
    task.forestScoutIdx = 0
    task.candidates.setLen(0)
    task.candidateIdx = 0
    task.skippedTrees.setLen(0)
    task.forestPhase = fsScan
    task.subHarvest = true
    task.buildPhase = bsGatherWood
    task.status = &"gathering {task.logsWanted} logs for {task.buildingKind}"
  elif task.withdrawQueue.len > 0:
    task.buildFetchedBeforeGather = totalLogsNeeded > logsAvailable and not task.buildTriedWood
    let nextW = task.withdrawQueue[0]
    task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
    task.buildPhase = bsWalkChest
    task.status = &"fetching {nextW.count} {nextW.item} from chest"
  elif task.craftQueue.len > 0:
    task.buildPhase = bsFindTable
    task.status = &"crafting materials for {task.buildingKind}"
  else:
    task.buildPhase = bsSurveySite
