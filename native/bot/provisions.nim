## Shared food provisioning and supply trips for base upkeep.
import
  std/[options, strformat, strutils, tables],
  ./[nav, storage_sites, types]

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

proc stockBread*(task: var BotTask, view: ActorView): bool =
  ## Keep up to eight existing loaves. Fresh baking goes to the shared shelf up to one full stack.
  # Stock the actual Food aisle first. A carried stack cannot feed a visitor.
  var
    sharedBread = 0
    wheat = view.countCarried("wheat")
    shelf: Option[BlockPos]
    room = 0
  for c in task.chests:
    if c.aisle.isNone or c.matchRank("bread") == 0: continue
    sharedBread += c.items.getOrDefault("bread")
    if c.pos in task.skippedTrees: continue
    wheat += c.items.getOrDefault("wheat")
    if c.transferSpace("bread") > room:
      room = c.transferSpace("bread")
      shelf = some(c.pos)
  if sharedBread < SharedBreadTarget and shelf.isSome and "bread" notin task.upkeepStashSkipped:
    let
      needed = min(room, SharedBreadTarget - sharedBread)
      keep = if task.upkeepBreadChecked: task.breadBefore else: 8
      spare = view.countCarried("bread") - keep
    if spare > 0:
      let p = shelf.get
      task.targetChest = none(BlockPos)
      task.upkeepSortDest = shelf
      task.upkeepSortItem = "bread"
      task.upkeepSortCount = min(spare, needed)
      task.nav = initNav(p.x.float + 0.5, p.y.float, p.z.float + 0.5, 3.0)
      task.status = "stocking bread for the village"
      task.upkeepPhase = ukWalkSortChest
      return true
    let hasRoomToBake = view.inventory.len < 36 or
      (view.countCarried("wheat") > 0 and view.countCarried("bread") in 1..63)
    if not task.upkeepBreadChecked and wheat >= 15 and hasRoomToBake:
      task.upkeepBreadChecked = true
      task.breadBefore = view.countCarried("bread")
      let loaves = min(min(needed, MaxBreadBatch), (wheat - 12) div 3)
      if loaves <= 0: return false
      var missing = max(0, loaves * 3 - view.countCarried("wheat"))
      task.withdrawQueue.setLen(0)
      for i in 0 ..< task.chests.len:
        if missing == 0: break
        if task.chests[i].aisle.isNone or task.chests[i].matchRank("wheat") == 0 or
            task.chests[i].pos in task.skippedTrees: continue
        let avail = task.chests[i].items.getOrDefault("wheat")
        let take = min(missing, avail)
        if take > 0:
          addCoalescedWithdraw(task.withdrawQueue, task.chests[i].pos, "wheat", take)
          task.chests[i].items["wheat"] = avail - take
          missing -= take
      if missing > 0:
        task.withdrawQueue.setLen(0)
        return false
      task.craftQueue = @[("bread", loaves)]
      task.upkeepCraftPurpose = "bread"
      if task.withdrawQueue.len > 0:
        task.walkToSupply()
      else:
        task.tablePos = none(BlockPos)
        task.status = "finding crafting table to bake bread"
        task.upkeepPhase = ukFindTable
      return true

proc cancelBaking*(task: var BotTask) =
  ## Failed or partial withdrawals must not start a batch against stale stock.
  task.withdrawQueue.setLen(0)
  task.craftQueue.setLen(0)
  task.upkeepPhase = ukRefreshStock
