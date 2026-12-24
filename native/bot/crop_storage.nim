## Plan capacity-limited crop transfers among verified settlement shelves.

import
  std/[options, strformat, tables],
  ../bridge,
  ./[nav, storage_sites, supply_stash, types]

const
  CropSeedReserve* = 16
  CropWheatReserve* = 12
  CropPackHighWater* = 35
  HayBatchesPerPass* = 12

proc isCropDeposit*(item: string): bool =
  ## Identify deposits whose alternatives are tracked in the crop shelf census.
  item in ["wheat", "wheat_seeds", "bread", "hay_block"]

proc cropShelfNav*(p: BlockPos): NavState =
  ## Reach the shelf's floor instead of accepting a nearby upper or lower level.
  result = initNav(p.x.float+0.5,p.y.float,p.z.float+0.5,2.1)
  result.arrivalY = 1.25

proc cropDestination*(rows: openArray[ChestInfo], view: ActorView, item: string,
    skipped: openArray[BlockPos], excess: int): Option[tuple[pos: BlockPos, count: int]] =
  ## Choose the closest matching physical inventory with space for this crop.
  if excess <= 0: return
  var nearest = float.high
  for c in rows:
    if c.pos in skipped or not c.labels.cropLabel or c.slots notin [27, 54] or
        c.matchRank(item) == 0: continue
    let count = min(c.transferSpace(item), excess)
    let d = dist3(view.x, view.y, view.z, c.pos.x.float + 0.5, c.pos.y.float, c.pos.z.float + 0.5)
    if count > 0 and d < nearest:
      nearest = d
      result = some((c.pos, count))

proc recordCropDeposit*(rows: var seq[ChestInfo], pos: BlockPos, item: string, moved: int) =
  ## Retain the unused space when a partial deposit opens a new crop stack.
  for c in rows.mitems:
    if c.pos != pos: continue
    let partial = c.space.getOrDefault(item)
    c.recordDeposit(item, moved)
    if moved > partial:
      let limit = if item == "egg": 16 else: 64
      let added = moved - partial
      c.occupied += (added-1) div limit
      c.space[item] = (limit - added mod limit) mod limit
    return

proc bankCrop*(task: var BotTask, view: ActorView, item: string, keep: int): bool =
  ## Walk to the nearest crop shelf that can take the next batch.
  let target = cropDestination(task.cropShelves, view, item, task.skippedTrees,
    view.countCarried(item) - keep)
  if target.isNone: return false
  let (p, count) = target.get()
  task.targetChest = none(BlockPos)
  task.upkeepSortDest = some(p)
  task.upkeepSortItem = item
  task.upkeepSortCount = count
  task.nav = cropShelfNav(p)
  task.status = &"storing {count} surplus {item}"
  task.upkeepPhase = ukWalkSortChest
  true

proc expandCropShelves*(task: var BotTask, view: ActorView): bool =
  ## Use the existing indoor bay survey only when every verified shelf lacks room for the backlog.
  let seedBacklog = view.countCarried("wheat_seeds") > CropSeedReserve
  let wheatBacklog = view.countCarried("wheat") > CropWheatReserve
  if not (seedBacklog or wheatBacklog) or task.cropShelves.len == 0: return false
  for c in task.cropShelves:
    if (seedBacklog and c.transferSpace("wheat_seeds") > 0) or
        (wheatBacklog and c.transferSpace("wheat") > 0): return false
  if task.upkeepCropExpansion and task.upkeepBayChecked: return false
  for c in task.chests:
    if c.aisle.isNone or not c.labels.cropLabel or c.pos in task.skippedTrees: continue
    if not task.upkeepCropExpansion:
      task.upkeepCropExpansion = true
      task.upkeepBayChecked = false
      task.upkeepExpandChecked = false
      task.upkeepSignChecked = false
    task.targetChest = some(c.pos)
    task.upkeepPhase = ukScanExpand
    task.status = "checking indoor space for another crop chest"
    return true

proc compressWheatToHay*(task: var BotTask, view: ActorView): bool =
  ## Compress surplus wheat into hay bales when every Food & Crops shelf is full.
  # Mid-compression: bale freshly withdrawn wheat before depositing carried hay.
  if task.upkeepHayBatches > 0 and not task.upkeepEmergencyFood and
      task.upkeepHayBatches < HayBatchesPerPass:
    let carriedWheat = view.countCarried("wheat")
    if carriedWheat >= 9 and view.supplyRoom("hay_block") > 0:
      let
        carriedHay = view.countCarried("hay_block")
        freeSlots = max(0, InventorySize - view.inventory.len)
        usableWheat = if carriedHay == 0 and freeSlots == 1 and carriedWheat >= 10: carriedWheat - 1 else: carriedWheat
        batches = min(view.supplyRoom("hay_block"), usableWheat div 9)
      if batches > 0:
        task.withdrawQueue.setLen(0)
        task.craftQueue = @[("hay_block", batches)]
        task.upkeepCraftPurpose = "hay_block"
        inc task.upkeepHayBatches
        task.tablePos = none(BlockPos)
        task.status = "finding crafting table to bale surplus wheat"
        task.upkeepPhase = ukFindTable
        return true
  # Step A: deposit any carried hay_block into a matching shelf first.
  if view.countCarried("hay_block") > 0:
    let target = cropDestination(task.cropShelves, view, "hay_block", task.skippedTrees,
      view.countCarried("hay_block"))
    if target.isSome:
      let (p, count) = target.get()
      task.targetChest = none(BlockPos)
      task.upkeepSortDest = some(p)
      task.upkeepSortItem = "hay_block"
      task.upkeepSortCount = count
      task.nav = cropShelfNav(p)
      task.status = &"storing {count} hay bales"
      task.upkeepPhase = ukWalkSortChest
      return true
  # Step B: only compress when every verified shelf is full and expansion was checked.
  if task.upkeepEmergencyFood or task.cropShelves.len == 0 or not task.upkeepBayChecked or
      task.upkeepHayBatches >= HayBatchesPerPass:
    return false
  for c in task.cropShelves:
    if c.pos in task.skippedTrees: continue
    if c.slots == 0 or c.occupied < c.slots: return false
  var
    bestPos: BlockPos
    bestWheat = 0
    bestHaySpace = false
  for c in task.cropShelves:
    if c.pos in task.skippedTrees: continue
    let wheat = c.items.getOrDefault("wheat")
    if wheat < 64: continue
    let hasHaySpace = c.space.getOrDefault("hay_block") > 0
    if bestWheat == 0 or (hasHaySpace and not bestHaySpace) or
        (hasHaySpace == bestHaySpace and wheat > bestWheat):
      bestPos = c.pos
      bestWheat = wheat
      bestHaySpace = hasHaySpace
  if bestWheat < 64: return false
  # Step C: craft hay_block from carried wheat when a bale fits.
  let
    carriedWheat = view.countCarried("wheat")
    carriedHay = view.countCarried("hay_block")
    hayRoom = view.supplyRoom("hay_block")
  if carriedWheat >= 9 and hayRoom > 0:
    let
      freeSlots = max(0, InventorySize - view.inventory.len)
      usableWheat = if carriedHay == 0 and freeSlots == 1 and carriedWheat >= 10: carriedWheat - 1 else: carriedWheat
      batches = min(hayRoom, usableWheat div 9)
    if batches > 0:
      task.withdrawQueue.setLen(0)
      task.craftQueue = @[("hay_block", batches)]
      task.upkeepCraftPurpose = "hay_block"
      inc task.upkeepHayBatches
      task.tablePos = none(BlockPos)
      task.status = "finding crafting table to bale surplus wheat"
      task.upkeepPhase = ukFindTable
      return true
  # Step D: withdraw wheat from the fullest shelf so the next batch can be baled.
  let
    freeSlots = max(0, InventorySize - view.inventory.len)
    wheatRoom = view.supplyRoom("wheat")
  var take = 0
  if carriedHay > 0 and hayRoom > 0 and wheatRoom > 0:
    let want = min(min(64, wheatRoom), bestWheat)
    if carriedWheat + want >= 9: take = want
  elif carriedHay == 0 and freeSlots >= 2:
    take = min(64, bestWheat)
  elif carriedHay == 0 and freeSlots == 1 and carriedWheat in 1..8:
    take = min(18 - carriedWheat, bestWheat)
  if take <= 0: return false
  task.withdrawQueue = @[(bestPos, "wheat", take)]
  task.craftQueue.setLen(0)
  task.upkeepCraftPurpose = "hay_block"
  inc task.upkeepHayBatches
  task.nav = cropShelfNav(bestPos)
  task.status = &"fetching {take} wheat to bale surplus wheat"
  task.upkeepPhase = ukWalkWithdrawSign
  true
