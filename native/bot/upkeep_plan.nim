## Choose the next base-upkeep action from the current observations and inventory.

import
  std/[json, options, sequtils, strformat, strutils, tables],
  ./[crop_storage, nav, provisions, storage_sites, types, upkeep_gear]

const
  UpkeepWoodKinds = ["oak", "spruce", "birch", "dark_oak", "jungle", "acacia", "mangrove", "cherry"]
  UpkeepIronArmorReserve = 2
  UpkeepFoodReserve = 4
  UpkeepTorchReserve = 4
  UpkeepArrowReserve = 4
  UpkeepFlintReserve = 2
  UpkeepFeatherReserve = 2

proc finishUpkeep(task: var BotTask, view: ActorView) =
  ## Complete the upkeep pass with an honest summary of actual changes made.
  task.finished = true
  task.ok = true
  if task.upkeepSortedItems > 0:
    task.upkeepDoneNotes.add &"sorted {task.upkeepSortedItems} item(s) in shared storage"
  if task.upkeepStashedItems > 0:
    task.upkeepDoneNotes.add &"stashed {task.upkeepStashedItems} excess item(s) into base chests"
  if task.upkeepClosedDoors > 0:
    task.upkeepDoneNotes.add &"closed {task.upkeepClosedDoors} open door(s)"
  if task.upkeepDoneNotes.len > 0:
    task.message = "Base upkeep done: " & task.upkeepDoneNotes.join("; ") & "."
    if view.inventory.len >= 34 and task.chests.len > 0:
      task.message &= " Shared storage is full with no open indoor bay — build more storage or clear chest space."
  elif task.upkeepSortedItems == 0 and task.upkeepStashedItems == 0 and task.upkeepClosedDoors == 0 and
      view.inventory.len >= 34 and task.chests.len > 0:
    task.ok = false
    task.message = "Shared storage is full with no open indoor bay — build more storage or clear chest space."
  else:
    task.message = "Checked the shared room. No changes made."

proc planUpkeepStep*(task: var BotTask, view: ActorView) =
  ## Pick the next concrete base upkeep improvement from observed chests and inventory.
  if task.upkeepEmergencyFood:
    task.provisionRecoveryMeal(view)
    return
  if task.buildingKind == "craftedChest":
    task.finished = true
    task.ok = task.placedCount == task.targetCount
    task.message = if task.ok: &"Placed {task.placedCount} in the shared storage room."
      else: &"Placed {task.placedCount} of {task.targetCount} chests. No more verified indoor bays."
    return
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
      let srcPos = task.chests[i].pos
      var dest = findSortDestination(task.chests, srcPos, item, task.skippedTrees)
      if dest.isNone and not item.isValuableItem:
        let matching = task.upkeepDropoffShelves.filterIt(it.matchRank(item) > 0)
        dest = findSortDestination(matching, srcPos, item, task.skippedTrees)
      if dest.isNone: continue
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
        if src.matchRank(item) > 0 or "Misc" in src.labels: continue
        let dest = findSortDestination(task.chests, src.pos, item, task.skippedTrees)
        if dest.isNone: continue
        # Only migrate when the destination is genuinely better (matching label or Vault).
        var destMatches = false
        for dc in task.chests:
          if dc.pos == dest.get():
            destMatches = (isValuableItem(item) and isVaultChest(dc)) or dc.matchRank(item) > 0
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

  # Only an expansion placed during this pass can enter the room list unlabelled.
  let unlabeledCat = task.upkeepLabel
  var unlabeledIdx = -1
  if unlabeledCat != "":
    for i,c in task.chests:
      if c.labels.len == 0 and c.pos notin task.skippedTrees:
        unlabeledIdx = i
        break
  if unlabeledIdx >= 0:
    let carriedSign = view.carriedSign()
    if carriedSign != "":
      let p = task.chests[unlabeledIdx].pos
      task.skippedTrees.add p
      task.targetChest = some(p)
      task.targetItem = carriedSign
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.0)
      task.status = &"labeling chest at {p.x}, {p.y}, {p.z} as {unlabeledCat}"
      task.upkeepPhase = ukChestFace
      return

  if task.cropShelves.len > 0:
    if task.upkeepHayBatches > 0 and task.compressWheatToHay(view): return
    if task.bankCrop(view, "wheat_seeds", CropSeedReserve): return
    if task.stockBread(view): return
    if task.bankCrop(view, "wheat", CropWheatReserve): return
    if task.expandCropShelves(view): return
    if task.compressWheatToHay(view): return

  # 3. Only expand a full category without usable room in another shared row.
  if not task.upkeepCropExpansion and (view.countCarried("chest") > 0 or not task.upkeepExpandChecked):
    let fullChestPos = task.expansionSource()
    if fullChestPos.isSome:
      task.targetChest = fullChestPos
      task.status = "scanning for an open floor spot to place expansion chest"
      task.upkeepPhase = ukScanExpand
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
    var hasHealthyPick = task.upkeepHasHealthyPick
    var willHaveDiamondPick = view.countCarried("diamond_pickaxe") > 0 or view.countCarried("netherite_pickaxe") > 0
    if not willHaveDiamondPick:
      if pullWithReserve("diamond_pickaxe", 1, 0) > 0:
        willHaveDiamondPick = true
        hasHealthyPick = true
        inc kitItemsAdded
      elif carryDiamond + totalInChests("diamond") >= 3 and ensureSticks(2):
        if carryDiamond < 3:
          carryDiamond += pullWithReserve("diamond", 3 - carryDiamond, 0)
        if carryDiamond >= 3:
          carryDiamond -= 3
          carrySticks -= 2
          task.craftQueue.add ("diamond_pickaxe", 1)
          willHaveDiamondPick = true
          hasHealthyPick = true
          inc kitItemsAdded

    # 5a1. Spare pickaxe for underground runs (#149): when the gear audit shows no
    # healthy pickaxe (missing or all < 25% remaining durability), pull a spare from
    # chests or craft one — never downgrade or drop the worn/enchanted original.
    if task.upkeepHasGearAudit and not hasHealthyPick:
      if pullWithReserve("diamond_pickaxe", 1, 0) == 0 and
          pullWithReserve("iron_pickaxe", 1, 0) == 0 and
          pullWithReserve("stone_pickaxe", 1, 0) == 0:
        if carryIron + totalInChests("iron_ingot") >= 3 and ensureSticks(2):
          if carryIron < 3:
            carryIron += pullWithReserve("iron_ingot", 3 - carryIron, 0)
          if carryIron >= 3:
            carryIron -= 3
            carrySticks -= 2
            task.craftQueue.add ("iron_pickaxe", 1)
            inc kitItemsAdded
        elif carryCobble + max(0, totalInChests("cobblestone") - 4) >= 3 and ensureSticks(2):
          if carryCobble < 3:
            carryCobble += pullWithReserve("cobblestone", 3 - carryCobble, 4)
          if carryCobble >= 3:
            carryCobble -= 3
            carrySticks -= 2
            task.craftQueue.add ("stone_pickaxe", 1)
            inc kitItemsAdded
      else:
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
        let got = pullWithReserve(foodItem, wantFood, if foodItem == "bread": 16 else: UpkeepFoodReserve)
        if got > 0:
          wantFood -= got
          inc kitItemsAdded

    # 5e. Carried torches (top up to 16 if below 8, leaving >= 4 reserve in chests).
    let curTorches = view.countCarried("torch")
    if curTorches < 8:
      if pullWithReserve("torch", 16 - curTorches, UpkeepTorchReserve) > 0:
        inc kitItemsAdded

    # 5f. Keep one water_bucket carried for P0 fire/lava/fall saves (pull from a
    #     base chest when missing; reserve 0 so it stays with the bot, not storage).
    if view.countCarried("water_bucket") == 0:
      if pullWithReserve("water_bucket", 1, 0) > 0:
        inc kitItemsAdded

    # Keep one small repair stack from the verified shared aisle.
    if view.countCarried("dirt") < 4 and task.chests.len > 0 and task.chests[0].aisle.isSome:
      if pullWithReserve("dirt", YardReserve - view.countCarried("dirt"), 16) > 0:
        inc kitItemsAdded

    # Leaves may not drop a sapling before pickup ends. Carry a spare from
    # the shared aisle for the local wood species and leave one in stock.
    let sapling = bestWood & "_sapling"
    # One slot for the spare and one for new drops.
    if view.inventory.len <= 34 and view.countCarried(sapling) == 0:
      for c in task.chests:
        if c.aisle.isSome and c.labels == @["Wood"] and c.items.getOrDefault(sapling) >= 2:
          addCoalescedWithdraw(task.withdrawQueue,c.pos,sapling,1)
          inc kitItemsAdded
          break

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
      if task.withdrawQueue.len > 0:
        task.walkToSupply()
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
  #     and when carrying >= 16 slots, also declutter non-kit mining/building blocks so inventory stays open
  #     before withdrawing wheat for shared bread baking.
  if task.chests.len > 0:
    const looseValuables = [
      "diamond", "diamond_block", "emerald", "emerald_block", "raw_iron", "iron_ingot", "iron_block",
      "raw_gold", "gold_ingot", "gold_block", "copper_block", "obsidian",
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
      # Never stash a carried water_bucket: P0 fire/lava/fall saves need it on hand.
      if item in task.upkeepStashSkipped or total <= 0 or item in ["wheat", "wheat_seeds", "water_bucket", "hay_block"]: continue
      var excess = 0
      if item in looseValuables:
        excess = total
      elif not declutterMode:
        continue
      elif item == "dirt":
        excess = total - YardReserve
      elif item.endsWith("_sapling"):
        excess = total - 1
      elif item.storageClutter:
        excess = total
      elif item in ["wooden_pickaxe", "stone_pickaxe"] and hasIronPlusPick:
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
      elif item.endsWith("_planks") and total > 32:
        excess = total - 32
      elif item.endsWith("_log") and total > 16:
        excess = total - 16
      elif item == "stick" and total > 16:
        excess = total - 16
      elif item == "bread" and total > 32:
        excess = total - 32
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

  if task.cropShelves.len == 0 and task.stockBread(view): return

  # 6. Close any wooden base doors left open nearby (excluding plate-controlled doors).
  while task.upkeepOpenDoors.len > 0:
    let dp = task.upkeepOpenDoors[0]
    task.upkeepOpenDoors.delete(0)
    if dp in task.skippedTrees: continue
    task.skippedTrees.add dp
    task.targetPos = dp
    task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 2.2)
    task.status = &"closing open door at {dp.x}, {dp.y}, {dp.z}"
    task.upkeepPhase = ukWalkCloseDoor
    return

  finishUpkeep(task, view)
