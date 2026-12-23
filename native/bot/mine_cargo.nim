## Prepare room for survival mining drops through normal storage transfers.

import
  std/[json, options, strformat],
  ./[mine_routes, nav, storage_sites, types]

const QuarrySpareSlots = 4

proc mineRoom*(view: ActorView, item: string): tuple[free, capacity: int] =
  ## Count actual occupied main-inventory cells and room in existing drop stacks.
  var occupied: set[0..35]
  for stack in view.inventory:
    if stack.count <= 0 or stack.slot notin 0..35: continue
    occupied.incl stack.slot
    if stack.item == item: result.capacity += max(0,64-stack.count)
  result.free = 36 - card(occupied)
  result.capacity += 64 * result.free

proc selectCargo(task: var BotTask, view: ActorView) =
  ## Verify room after each transfer and pick a whole ordinary surplus stack if needed.
  let room = view.mineRoom(task.mineDropItem)
  if room.free >= QuarrySpareSlots and room.capacity >= task.targetCount:
    task.targetPos = (0,0,0)
    task.deliveryPending = false
    task.minePhase = task.mineCargo.resume
    task.status = &"preparing to mine {task.mineDropItem} with room for the drops"
    return
  for (item, reserve) in [("shears",1),("stone_shovel",1),("stone_hoe",1),
      ("wheat_seeds",16),("wheat",16),("beetroot_seeds",16),
      ("sugar_cane",4),("rotten_flesh",0),("granite",0),("diorite",0),("andesite",0),("tuff",0),("flint",0),
      ("paper",0),("bread",32),("stick",16),("brown_mushroom",0),("red_mushroom",0),
      ("dirt",0),("gravel",0),("sand",0),("clay_ball",0),("bone",0),("feather",0),("leather",0),("egg",0)]:
    if item == task.mineDropItem: continue
    let total = view.countCarried(item)
    for stack in view.inventory:
      if stack.item != item or stack.slot notin 0..35 or stack.slot in task.mineCargo.tried or
          stack.count notin 1..64 or total - stack.count < reserve: continue
      task.mineCargo.item = item
      task.mineCargo.slot = stack.slot
      task.mineCargo.count = stack.count
      task.mineCargo.tried.incl stack.slot
      task.deliveryPending = false
      task.minePhase = mnFindCargoRoom
      task.status = &"making room for {task.mineDropItem} by storing surplus {item}"
      return
  task.blockedMine(&"No safe storage space for a mining load of {task.mineDropItem}.")

proc prepareMineCargo*(task: var BotTask, view: ActorView): bool =
  ## Free pack space before signing onto the flight or taking a full load underground.
  if not task.mineUnderground or task.mineAscending or task.mineDropItem == "surface": return false
  let room = view.mineRoom(task.mineDropItem)
  if task.minePhase in {mnCheckChests,mnFindMineSign} and task.mineWaypoints.len == 0 and
      (room.free < QuarrySpareSlots or room.capacity < task.targetCount):
    task.mineCargo.resume = task.minePhase
    task.selectCargo(view)
    return true
  if task.minePhase == mnShaftCheck and task.mineWaypoints.len > 1 and room.capacity == 0:
    task.transitionToSurfaceReturn(view,"The pack is full. Returning before cutting another face.")
    return true

proc stowCargoReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Resolve a verified storage aisle, or move on when a transfer is rejected.
  if task.minePhase == mnStowCargo:
    task.selectCargo(view)
    return
  if task.minePhase != mnFindCargoRoom: return
  let item = task.mineCargo.item
  if not task.deliveryReady(view,kind,reply,item): return
  var destinations: seq[ChestInfo]
  for c in task.chests:
    if c.aisle.isSome and c.transferSpace(item) >= task.mineCargo.count: destinations.add c
  task.targetChest = outputChest(destinations,item,view)
  if task.targetChest.isNone:
    task.selectCargo(view)
    return
  let p = task.targetChest.get()
  task.nav = initNav(p.x.float+0.5,p.y.float,p.z.float+0.5,1.0)
  task.minePhase = mnWalkToStow

proc stepMineCargo*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Walk into the proper storage aisle and transfer exactly the observed plain stack.
  case task.minePhase
  of mnFindCargoRoom: query = some(task.deliveryQuery())
  of mnWalkToStow:
    if task.stepToChest(task.targetChest.get(),view,input,query):
      task.minePhase = mnStowCargo
    elif task.nav.failed: task.selectCargo(view)
  of mnStowCargo:
    let p = task.targetChest.get()
    let cargo = task.mineCargo
    query = some(BotQueryReq(kind: "interact", payload: $(%*{
      "action":"transfer","direction":"deposit","x":p.x,"y":p.y,"z":p.z,
      "item":cargo.item,"count":cargo.count,"fromSlot":cargo.slot,"requirePlain":true})))
  else: discard
