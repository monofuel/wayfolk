## Apply asynchronous host replies to the base-upkeep state machine.

import
  std/[json, options, sequtils, strformat, strutils, tables],
  ./[crop_storage, nav, provisions, safety, storage_sites, types, upkeep_gear, upkeep_plan]

proc handleUpkeepReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for base upkeep.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.upkeepPhase
  of ukRecoverHealth:
    let doc = try: parseJson(reply) except JsonParsingError: newJObject()
    let food = doc{"food"}.getInt(-1)
    let health = doc{"health"}.getFloat(view.health.float)
    if food >= 18 and health >= 20:
      task.finished = true
      task.ok = true
      task.message = "Restocked food and recovered to full health."
    elif food in 0..17 and not view.hasSafetyFood():
      task.upkeepPhase = ukRefreshStock

  of ukReadIngredients:
    task.readStorageStock(view, reply)
    task.upkeepPhase = ukReadLabels

  of ukReadLabels: task.readRoomLabels(view,kind,reply)

  of ukStorageRoom:
    let markedRows = task.chests
    if kind != "region" or not task.sharedRows(reply):
      if task.buildingKind != "craftedChest":
        # The covered aisle is required for expanding storage. Transfers can still
        # use the unique labelled Dropoff and verified ordinary category chests.
        task.chests = @[]
        for row in markedRows:
          if row.labels.len == 1 and row.pos notin task.skippedTrees:
            task.chests.add row
        task.upkeepBayChecked = true
        task.upkeepPhase = ukRefreshStock
        return
      task.finished = true
      task.message = "Could not verify the shared storage room. I left storage alone."
      return
    if task.buildingKind == "craftedChest":
      task.targetChest = some(task.targetPos)
      task.upkeepPhase = ukScanExpand
    else:
      for row in markedRows:
        if row.labels.len == 1 and not row.isDropoffChest and not row.isVaultChest and
            row.pos notin task.skippedTrees and not task.chests.anyIt(it.pos == row.pos):
          task.upkeepDropoffShelves.add row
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
    task.upkeepHasHealthyPick = false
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
          if nm.endsWith("_pickaxe") and not isLowDurability(dmg, maxDmg, 25):
            task.upkeepHasHealthyPick = true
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
        task.cropShelves.recordCropDeposit(dp, task.upkeepSortItem, moved)
        for c in task.chests.mitems:
          if c.pos == dp:
            c.recordDeposit(task.upkeepSortItem, moved)
            break
        for c in task.upkeepDropoffShelves.mitems:
          if c.pos == dp:
            c.recordDeposit(task.upkeepSortItem, moved)
            break
    else:
      if task.upkeepSortDest.isSome and task.upkeepSortDest.get() notin task.skippedTrees:
        task.skippedTrees.add task.upkeepSortDest.get()
      if task.targetChest.isNone and task.upkeepSortItem != "" and not task.upkeepSortItem.isCropDeposit:
        # Only skip this item if no alternate non-full destination chest remains; otherwise immediately retry into it!
        let altDest = findSortDestination(task.chests, (low(int) div 2, low(int) div 2, low(int) div 2),
          task.upkeepSortItem, task.skippedTrees)
        if altDest.isNone:
          task.upkeepStashSkipped.add task.upkeepSortItem
    # The reply precedes the next actor inventory snapshot. Planning here
    # would deposit the same surplus twice and consume the seed reserve.
    task.upkeepPhase = ukRefreshStock

  of ukWithdrawSign:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let moved = doc{"moved"}.getInt(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      if task.upkeepEmergencyFood and moved == 0 and w.pos notin task.skippedTrees:
        task.skippedTrees.add w.pos
      if task.upkeepCraftPurpose == "hay_block" and (not doc{"ok"}.getBool or moved == 0) and
          w.pos notin task.skippedTrees:
        task.skippedTrees.add w.pos
      if moved > 0:
        if task.upkeepCraftPurpose == "combat kit":
          task.upkeepDoneNotes.add &"withdrew {moved} {w.item}"
        template accountWithdrawal(rows: var seq[ChestInfo]) =
          for row in rows.mitems:
            if row.pos != w.pos: continue
            let prev = row.items.getOrDefault(w.item)
            let left = max(0, prev - moved)
            if prev > 0 and row.occupied > 0:
              let stackMax = if w.item in ["egg", "ender_pearl", "snowball", "bucket"]: 16 else: 64
              let freed = (prev + stackMax - 1) div stackMax - (left + stackMax - 1) div stackMax
              if freed > 0: row.occupied = max(0, row.occupied - freed)
            if left > 0: row.items[w.item] = left
            else: row.items.del(w.item)
            break
        accountWithdrawal(task.chests)
        accountWithdrawal(task.cropShelves)
      if task.upkeepCraftPurpose == "bread" and (not doc{"ok"}.getBool or moved != w.count):
        task.cancelBaking()
        return
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      task.walkToSupply()
    elif task.craftQueue.len > 0:
      task.upkeepPhase = ukFindTable
    elif task.upkeepNeedEquip:
      task.upkeepPhase = ukEquipGear
    else:
      task.upkeepPhase = ukRefreshStock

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

  of ukCraftSign:
    if kind != "craft" or task.craftQueue.len == 0: return
    let item = task.craftQueue[0].item
    let doc = try: parseJson(reply) except JsonParsingError: newJObject()
    if doc{"ok"}.getBool and doc{"item"}.getStr == "minecraft:" & item and doc{"crafted"}.getInt > 0:
      dec task.craftQueue[0].count
      if task.craftQueue[0].count <= 0:
        task.craftQueue.delete(0)
        if item == "bread": task.upkeepDoneNotes.add "baked bread from surplus wheat"
        elif item == "hay_block" and "compressed surplus wheat into hay bales" notin task.upkeepDoneNotes:
          task.upkeepDoneNotes.add "compressed surplus wheat into hay bales"
    else:
      if item != "bread": task.upkeepBayChecked = true
      if item == "hay_block": task.upkeepHayBatches = 99
      task.cancelBaking()

  of ukEquipGear:
    let doc = (try: parseJson(reply) except JsonParsingError: newJObject())
    let equipped = doc{"equipped"}.getInt()
    if equipped > 0: task.upkeepDoneNotes.add &"equipped {equipped} armor pieces"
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
      task.upkeepDoneNotes.add "equipped shield"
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
      let stand = labelStand(cp,task.labelFacing)
      if stand == cp:
        planUpkeepStep(task,view)
        return
      task.targetPos = ((cp.x+stand.x) div 2, cp.y, (cp.z+stand.z) div 2)
      task.nav = initNav(stand.x.float+0.5,stand.y.float,stand.z.float+0.5,0.55)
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
        if chest.pos == cp:
          chest.labels.add task.upkeepLabel
          if task.upkeepCropExpansion and chest.labels.cropLabel:
            chest.aisle = some(labelStand(cp, task.labelFacing))
            let skipped = task.skippedTrees.find(cp)
            if skipped >= 0: task.skippedTrees.delete(skipped)
            task.cropShelves.add chest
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
    let bestCand = task.storageSite(fp,reply)
    if bestCand.isSome and view.countCarried("chest") == 0:
      if task.buildingKind == "craftedChest": planUpkeepStep(task,view); return
      if not task.upkeepExpandChecked and task.prepareExpansion(view): return
      task.upkeepBayChecked = true
      planUpkeepStep(task,view)
      return
    # Secure the label before creating an otherwise unidentifiable inventory.
    if bestCand.isSome and task.buildingKind != "craftedChest" and view.carriedSign() == "":
      if task.prepareExpansion(view, label = true): return
      task.upkeepBayChecked = true
      planUpkeepStep(task,view)
      return
    task.upkeepBayChecked = true
    if bestCand.isSome:
      let (ep, facing) = bestCand.get()
      let stand = labelStand(ep, facing)
      task.labelFacing = facing
      task.skippedTrees.add ep
      task.targetPos = ep
      task.nav = initNav(stand.x.float + 0.5, stand.y.float, stand.z.float + 0.5, 0.5)
      task.status = &"expanding chest storage at {ep.x}, {ep.y}, {ep.z}"
      task.upkeepPhase = ukWalkExpand
    else:
      planUpkeepStep(task, view)

  of ukPlaceChest:
    if kind == "region":
      let idx = task.skippedTrees.find(task.targetPos)
      if idx >= 0: task.skippedTrees.delete(idx)
      let valid = task.storageSite(task.targetPos, reply) == some((task.targetPos,task.labelFacing))
      task.skippedTrees.add task.targetPos
      if not valid: planUpkeepStep(task, view)
      return
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and doc{"block"}.getStr() == "chest" and doc{"facing"}.getStr() == task.labelFacing:
      if task.buildingKind == "craftedChest":
        inc task.placedCount
        if task.placedCount < task.targetCount:
          task.upkeepPhase = ukScanExpand
          return
        planUpkeepStep(task,view)
        return
      task.upkeepDoneNotes.add &"expanded chest storage at ({task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z})"
      let sIdx = task.skippedTrees.find(task.targetPos)
      if sIdx >= 0:
        task.skippedTrees.delete(sIdx)
      for c in task.chests:
        if some(c.pos) == task.targetChest: task.upkeepLabel = inferChestCategory(c.items)
      if task.upkeepCropExpansion: task.upkeepLabel = "Food & Crops"
      task.chests.add ChestInfo(pos: task.targetPos, slots: 27)
      task.upkeepStashSkipped.setLen(0)
    planUpkeepStep(task, view)

  of ukCloseDoor:
    if kind == "interact" and verifiedClosed(reply):
      inc task.upkeepClosedDoors
    planUpkeepStep(task, view)

  else:
    discard
