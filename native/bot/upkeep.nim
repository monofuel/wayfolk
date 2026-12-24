## Efficient autonomous base upkeep skill in Nim (#8).
## Performs a batched base inspection across ordinary loaded chests (zero permissions):
##   1. Empties any chest labeled "Dropoff" by sorting items into matching labeled chests.
##   2. Labels its own new expansion from the full chest’s category.
##   3. Expands nearly full chests by placing an adjacent chest.
##   4. Replenishes low pickaxe stock when supplies exist.
##   5. Assembles & equips a baseline combat kit (sword, offhand shield, iron armor, food, torches)
##      without downgrading better/enchanted gear or draining chest reserves.
##   6. Closes wooden base doors left open nearby.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[crop_storage, nav, provisions, storage_sites, types, upkeep_gear, upkeep_plan, upkeep_replies]

export storage_sites.classifyItemCategory, storage_sites.findSortDestination,
  storage_sites.inferChestCategory, storage_sites.isValuableItem, storage_sites.isVaultChest
export upkeep_replies.handleUpkeepReply

proc startBaseUpkeep*(task: var BotTask, view: ActorView, recipient = "", expand = false) =
  ## Start one batched autonomous base-upkeep pass (dropoff sorting, labels, storage, tools, doors).
  task = BotTask(
    kind: tkBaseUpkeep,
    status: "inspecting base chests and supplies",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    upkeepPhase: ukReadIngredients,
    upkeepBayChecked: not expand, # Routine passes only use existing storage.
    upkeepDoneNotes: @[],
    woodPrefix: view.findAnyWoodPrefix(),
    replyRecipient: recipient
  )


proc startChestLabel*(task: var BotTask, view: ActorView, p: BlockPos, label, recipient: string): bool =
  ## Limit an explicit label repair to one existing chest and one carried sign.
  if task.kind != tkNone and not task.finished: return false
  if label.len notin 1..28 or label.contains({'\0'..'\31'}): return false
  let sign = view.carriedSign()
  if sign == "": return false
  task = BotTask(kind: tkBaseUpkeep, startedTick: view.tick, deadlineTick: view.tick + 400,
    labelOnly: true, targetChest: some(p), upkeepLabel: label, targetItem: sign,
    replyRecipient: recipient, upkeepPhase: ukChestFace, status: "checking chest front")
  return true

proc startRecoveryMeal*(task: var BotTask, view: ActorView) =
  ## Start a focused survival supply trip, skipping ordinary upkeep chores.
  task.startBaseUpkeep(view)
  task.upkeepEmergencyFood = true
  task.deadlineTick = view.tick + 1600
  task.status = "looking for food to recover from injury"

proc pantryRecipe(task: BotTask, item: string): BotQueryReq =
  ## Craft a food or crop-storage item only if the vanilla result fits.
  let wood = "minecraft:" & task.woodPrefix
  var use = newJObject()
  if item == "bread": use["minecraft:wheat"] = %3
  elif item == "hay_block": use["minecraft:wheat"] = %9
  elif item == "stick": use[wood & "_planks"] = %2
  elif item == "chest": use[wood & "_planks"] = %8
  elif item.endsWith("_sign"):
    use[wood & "_planks"] = %6
    use["minecraft:stick"] = %1
  else: use[wood & "_log"] = %1
  let recipe = "minecraft:" & item
  BotQueryReq(kind: "craft", payload: $(%*{"recipe": recipe, "output": recipe, "use": use}))

proc stepUpkeep*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step the autonomous base upkeep pass by one game tick.
  if view.tick >= task.deadlineTick:
    if task.labelOnly:
      planUpkeepStep(task, view)
      return
    task.finished = true
    task.ok = false
    task.message = if task.status.len > 0: &"Upkeep timed out before I could verify the room (during: {task.status})." else: "Upkeep timed out before I could verify the room."
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.upkeepPhase
  of ukRecoverHealth:
    if view.tick >= task.upkeepNextMealCheck:
      task.upkeepNextMealCheck = view.tick + 20
      outQuery = some(BotQueryReq(kind: "survival", payload: ""))

  of ukRefreshStock:
    planUpkeepStep(task,view)
  of ukReadIngredients:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of ukReadLabels:
    if task.candidateIdx < task.candidates.len:
      let p = task.candidates[task.candidateIdx]
      outQuery = some(BotQueryReq(kind: "inspect", payload: $(%*{"x":p.x,"y":p.y,"z":p.z})))
    else:
      outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}"))

  of ukStorageRoom:
    outQuery = some(storageScan(task.targetPos))

  of ukScanOpenDoors:
    outQuery = some(BotQueryReq(kind: "findDarkSpots", payload: "", radius: 16))

  of ukCheckGear:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of ukWalkDropoff:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.targetChest.get()
    if task.stepToChest(p,view,input,outQuery):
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
    for c in task.chests:
      if some(c.pos) == task.upkeepSortDest:
        task.upkeepSortCount = min(task.upkeepSortCount,c.transferSpace(task.upkeepSortItem))
    for c in task.upkeepDropoffShelves:
      if some(c.pos) == task.upkeepSortDest:
        task.upkeepSortCount = min(task.upkeepSortCount,c.transferSpace(task.upkeepSortItem))
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": p.x, "y": p.y, "z": p.z,
      "item": "minecraft:" & task.upkeepSortItem, "count": task.upkeepSortCount}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukWalkSortChest:
    if task.upkeepSortDest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.upkeepSortDest.get()
    if task.stepToChest(p,view,input,outQuery):
      task.upkeepPhase = ukDepositSort
    elif task.nav.failed:
      if p notin task.skippedTrees:
        task.skippedTrees.add p
      if task.targetChest.isNone and task.upkeepSortItem != "" and not task.upkeepSortItem.isCropDeposit:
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
    let keep = if task.targetChest.isSome: 0 else:
      case task.upkeepSortItem
      of "wheat_seeds": CropSeedReserve
      of "wheat": CropWheatReserve
      of "bread": (if task.upkeepBreadChecked: task.breadBefore else: 8)
      else: 0
    let cnt = min(task.upkeepSortCount, view.countCarried(task.upkeepSortItem) - keep)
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
    if task.stepToChest(w.pos,view,input,outQuery):
      task.upkeepPhase = ukWithdrawSign
    elif task.nav.failed:
      if task.upkeepEmergencyFood and w.pos notin task.skippedTrees: task.skippedTrees.add w.pos
      if task.upkeepCraftPurpose == "bread":
        task.cancelBaking()
        return
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len > 0:
        task.walkToSupply()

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
    if step.item in ["bread", "hay_block"] or (task.upkeepCropExpansion and
        task.upkeepCraftPurpose in ["storage chest", "storage sign"]):
      outQuery = some(task.pantryRecipe(step.item))
      return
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
    outQuery = some(storageScan(task.roomCenter(fp)))

  of ukWalkExpand:
    if stepNav(view, task.nav, input, outQuery):
      if abs(view.y - task.targetPos.y.float) > 0.5:
        planUpkeepStep(task,view)
        return
      task.upkeepPhase = ukPlaceChest
      outQuery = some(storageScan(task.roomCenter(task.targetPos)))
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukPlaceChest:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": "chest", "facing":task.labelFacing}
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
      task.upkeepPhase = ukCloseDoor
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukCloseDoor:
    if not view.requestCloseDoor(task.targetPos, input, outQuery):
      planUpkeepStep(task, view)
