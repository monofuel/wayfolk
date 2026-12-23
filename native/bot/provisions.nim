## Shared food provisioning and supply trips for base upkeep.
import
  std/[options, strformat, strutils, tables],
  ./[crop_storage, nav, safety, storage_sites, supply_stash, types, upkeep_gear]

proc addCoalescedWithdraw*(queue: var seq[tuple[pos: BlockPos, item: string, count: int]],
    pos: BlockPos, item: string, count: int) =
  ## Append a chest withdrawal, merging with an existing entry for the same chest and item.
  if count <= 0: return
  for i in 0 ..< queue.len:
    if queue[i].pos == pos and queue[i].item == item:
      queue[i].count += count
      return
  queue.add (pos, item, count)

proc walkToSupply*(task: var BotTask) =
  ## The same queue can fetch gear, food and a spare sapling.
  let w = task.withdrawQueue[0]
  task.nav = initNav(w.pos.x.float + 0.5, w.pos.y.float, w.pos.z.float + 0.5, 3.0)
  task.status =
    if w.item.endsWith("_sapling"): &"fetching {w.item} for replanting"
    elif task.upkeepCraftPurpose == "bread": &"fetching {w.count} wheat to bake bread"
    else: &"fetching {w.item}"
  task.upkeepPhase = ukWalkWithdrawSign

const
  SharedBreadTarget* = 64
  MaxBreadBatch = 16
  MaxBacklogBreadBatch = 64
  EmergencyLoaves = 2

proc stockBread*(task: var BotTask, view: ActorView): bool =
  ## Keep emergency food on hand and bake surplus wheat for the shared shelf.
  let carriedBread = view.countCarried("bread")
  let carriedWheat = view.countCarried("wheat")
  let backlog = carriedWheat >= 64
  let rows = if task.upkeepEmergencyFood or task.cropShelves.len == 0: task.chests else: task.cropShelves
  var
    sharedBread = 0
    wheat = carriedWheat
    shelf: Option[BlockPos]
    room = 0
  for c in rows:
    if c.aisle.isNone and not task.upkeepEmergencyFood and task.cropShelves.len == 0: continue
    if c.pos notin task.skippedTrees and (task.upkeepEmergencyFood or c.matchRank("wheat") > 0):
      wheat += c.items.getOrDefault("wheat")
    if c.matchRank("bread") == 0: continue
    sharedBread += c.items.getOrDefault("bread")
    if c.pos in task.skippedTrees: continue
    if c.transferSpace("bread") > room:
      room = c.transferSpace("bread")
      shelf = some(c.pos)
  let sharedRoom = if not task.upkeepEmergencyFood and shelf.isSome and "bread" notin task.upkeepStashSkipped:
      if backlog or task.upkeepBreadChecked: room
      else: max(0, min(room, SharedBreadTarget - sharedBread))
    else: 0
  if sharedRoom > 0:
    let
      keep = if task.upkeepBreadChecked: task.breadBefore else: 8
      spare = carriedBread - keep
    if spare > 0:
      let p = shelf.get
      task.targetChest = none(BlockPos)
      task.upkeepSortDest = shelf
      task.upkeepSortItem = "bread"
      task.upkeepSortCount = min(spare, sharedRoom)
      task.nav = cropShelfNav(p)
      task.status = "stocking bread for the village"
      task.upkeepPhase = ukWalkSortChest
      return true
  if task.upkeepBreadChecked: return false
  let emergency = (task.upkeepEmergencyFood or sharedBread < EmergencyLoaves) and not view.hasSafetyFood()
  let mealSize = if task.upkeepEmergencyFood: 4 else: EmergencyLoaves
  let keptLoaves = if emergency: min(mealSize, wheat div 3) else: 0
  let usableWheat = if backlog: carriedWheat else: wheat
  let sharedLoaves = min(sharedRoom, max(0, (usableWheat - keptLoaves * 3 - CropWheatReserve) div 3))
  let batchLimit = if backlog: MaxBacklogBreadBatch else: MaxBreadBatch
  var loaves = min(view.supplyRoom("bread"), min(batchLimit, keptLoaves + sharedLoaves))
  # A full pack carrying wheat can still bake into existing bread stacks, freeing slots without a chest (#156).
  let noShelfExpansionLeft = task.cropShelves.len == 0 or (task.upkeepCropExpansion and task.upkeepBayChecked)
  let packFull = view.inventory.len >= 30 and backlog and sharedRoom == 0 and noShelfExpansionLeft and view.supplyRoom("bread") > 0
  let packLoaves = if packFull: min(view.supplyRoom("bread"), min(MaxBacklogBreadBatch, (carriedWheat - CropWheatReserve) div 3)) else: 0
  loaves = max(loaves, packLoaves)
  if loaves <= 0: return false
  var missing = max(0, loaves * 3 - carriedWheat)
  if missing > view.supplyRoom("wheat"): return false
  task.withdrawQueue.setLen(0)
  for c in rows:
    if missing == 0: break
    if c.pos in task.skippedTrees: continue
    if not task.upkeepEmergencyFood and
        ((task.cropShelves.len == 0 and c.aisle.isNone) or c.matchRank("wheat") == 0): continue
    let avail = c.items.getOrDefault("wheat")
    let take = min(missing, avail)
    if take > 0:
      addCoalescedWithdraw(task.withdrawQueue, c.pos, "wheat", take)
      missing -= take
  if missing > 0:
    task.withdrawQueue.setLen(0)
    return false
  task.upkeepBreadChecked = true
  task.breadBefore = carriedBread + min(keptLoaves + packLoaves, loaves)
  task.craftQueue = @[("bread", loaves)]
  task.upkeepCraftPurpose = "bread"
  if task.withdrawQueue.len > 0:
    task.walkToSupply()
  else:
    task.tablePos = none(BlockPos)
    task.status = "finding crafting table to bake bread"
    task.upkeepPhase = ukFindTable
  true

proc provisionRecoveryMeal*(task: var BotTask, view: ActorView) =
  ## Fetch a meal before sorting or gearing up, and retain it for health recovery.
  if view.hasSafetyFood():
    task.status = "eating and recovering health"
    task.upkeepPhase = ukRecoverHealth
    return
  for chest in task.chests:
    if chest.pos in task.skippedTrees: continue
    for food in UpkeepCookedFoods:
      let available = chest.items.getOrDefault(food)
      if available <= 0: continue
      task.withdrawQueue = @[(chest.pos, food, min(6, available))]
      task.walkToSupply()
      return
  if task.stockBread(view): return
  task.finished = true
  task.ok = false
  task.message = "No reachable meal or enough wheat for bread in nearby food storage."

proc cancelBaking*(task: var BotTask) =
  ## Failed or partial withdrawals must not start a batch against stale stock.
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)
  task.upkeepPhase = ukRefreshStock
