## Plan capacity-limited crop transfers among verified settlement shelves.

import
  std/[options, strformat, tables],
  ./[nav, storage_sites, types]

const
  CropSeedReserve* = 16
  CropWheatReserve* = 12
  CropPackHighWater* = 35

proc isCropDeposit*(item: string): bool =
  ## Identify deposits whose alternatives are tracked in the crop shelf census.
  item in ["wheat", "wheat_seeds", "bread"]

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
