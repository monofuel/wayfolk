## Free carried space for an active build or craft through ordinary storage.

import
  std/[algorithm, json, options, strformat, strutils],
  ../bridge,
  ./[nav, storage_sites, types]

const StashRange = 32.0

proc supplyStackLimit(item: string): int =
  ## Use the carried stack sizes of the builder's ordinary survival supplies.
  if item.endsWith("_boat") or item.endsWith("_bed") or item in
      ["water_bucket", "lava_bucket", "flint_and_steel", "shears", "shield", "bow", "fishing_rod"] or
      item.endsWith("_pickaxe") or item.endsWith("_axe") or item.endsWith("_shovel") or
      item.endsWith("_sword") or item.endsWith("_hoe") or item.endsWith("_helmet") or
      item.endsWith("_chestplate") or item.endsWith("_leggings") or item.endsWith("_boots"): return 1
  if item.endsWith("_sign") or item in ["bucket", "egg", "snowball", "ender_pearl"]: return 16
  64

proc supplyRoom*(view: ActorView, item: string): int =
  ## Count observed free slots and compatible item stacks rather than distinct item names.
  let limit = supplyStackLimit(item)
  result = max(0, InventorySize - view.inventory.len) * limit
  for stack in view.inventory:
    if stack.item == item: result += max(0, limit - stack.count)

proc startSupplyStash*(task: var BotTask, item: string, reserved: seq[string]) =
  ## Start a bounded stash trip only when the next crafting or withdrawal step needs space.
  task.supplyStash = SupplyStash(phase: ssFindStorage, item: item, protected: reserved)
  task.status = &"making inventory room for {item}"

proc supplyStashActive*(task: BotTask): bool =
  ## True while the original build or craft step is waiting for its stash trip.
  task.supplyStash.phase != ssIdle

proc stashable(view: ActorView, stack: InvItem, protected: seq[string]): bool =
  ## Keep equipment, food, lighting and every material reserved by the active job.
  if stack.item in protected or stack.item == "spider_eye" or stack.item.endsWith("torch") or
      stack.count notin 1..64 or stack.slot notin 0..<InventorySize:
    return false
  case stack.item
  of "wheat": return view.countCarried(stack.item) - stack.count >= 64
  of "wheat_seeds": return view.countCarried(stack.item) - stack.count >= 16
  of "bread": return view.countCarried("bread") - stack.count >= 32
  of "stick": return view.countCarried("stick") - stack.count >= 16
  of "paper", "sugar_cane", "rotten_flesh", "brown_mushroom", "red_mushroom": return true
  else: discard
  let category = classifyItemCategory(stack.item)
  category notin ["Tools & Gear", "Food & Crops"] and
    (stack.item.storageClutter() or stack.item == "cobblestone")

proc nextChoice(task: var BotTask) =
  ## Try another labeled inventory or stop with an actionable blocker.
  let stash = addr task.supplyStash
  inc stash.index
  if stash.index < stash.choices.len:
    stash.phase = ssInspect
    return
  task.finished = true
  task.ok = false
  task.message = &"No reachable labeled storage has room for surplus items. My pack is full for {stash.item}."
  task.status = task.message
  stash.phase = ssIdle

proc handleSupplyStashReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Confirm storage labels, capacity and the actual survival transfer.
  let stash = addr task.supplyStash
  if kind == "path":
    applyPathReply(stash.nav, reply, view.tick)
    return
  let doc = try: parseJson(reply) except JsonParsingError: newJObject()
  case stash.phase
  of ssFindStorage:
    let rows = doc{"chests"}
    if not doc{"ok"}.getBool() or rows.isNil or rows.kind != JArray:
      task.nextChoice()
      return
    var seen: seq[BlockPos]
    for row in rows:
      if row{"x"}.isNil or row["x"].kind != JInt or row{"y"}.isNil or row["y"].kind != JInt or
          row{"z"}.isNil or row["z"].kind != JInt: continue
      let pos: BlockPos = (row["x"].getInt(), row["y"].getInt(), row["z"].getInt())
      let distance = dist3(view.x, view.y, view.z, pos.x.float + 0.5, pos.y.float, pos.z.float + 0.5)
      let labels = row{"labels"}
      if distance > StashRange or pos in seen or labels.isNil or labels.kind != JArray or labels.len != 1: continue
      seen.add pos
      let label = labels[0].getStr()
      for stack in view.inventory:
        if not view.stashable(stack, stash.protected) or stack.item == stash.item: continue
        let rank = storageMatch(label, stack.item)
        if rank == 0 and label.toLowerAscii() != "misc": continue
        stash.choices.add SupplyStashChoice(chest: pos, stack: stack, rank: rank, distance: distance)
    stash.choices.sort(proc(a, b: SupplyStashChoice): int =
      cmp((-a.rank, a.distance, a.stack.count, a.chest, a.stack.slot),
          (-b.rank, b.distance, b.stack.count, b.chest, b.stack.slot)))
    stash.index = -1
    task.nextChoice()
  of ssInspect:
    let choice = stash.choices[stash.index]
    let slots = doc{"containerSlots"}.getInt()
    let items = doc{"items"}
    if not doc{"ok"}.getBool() or doc{"block"}.getStr() != "chest" or
        slots notin [27, 54] or items.isNil or items.kind != JArray:
      task.nextChoice()
      return
    var free = max(0, slots - items.len) * supplyStackLimit(choice.stack.item)
    for stack in items:
      if not stack{"custom"}.getBool() and stack{"item"}.getStr() == choice.stack.item:
        free += max(0, stack{"maxCount"}.getInt() - stack{"count"}.getInt())
    if free < choice.stack.count:
      task.nextChoice()
    else:
      let p = choice.chest
      stash.nav = initNav(p.x.float + 0.5, p.y.float, p.z.float + 0.5, 2.1)
      stash.phase = ssWalk
  of ssDeposit:
    if doc{"ok"}.getBool() and doc{"moved"}.getInt() == stash.choices[stash.index].stack.count:
      task.supplyStash = SupplyStash()
    else:
      task.nextChoice()
  else: discard

proc stepSupplyStash*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Inspect a matching chest, walk to it and bank one ordinary carried stack.
  if task.waitingQueryId != 0: return
  let stash = addr task.supplyStash
  case stash.phase
  of ssIdle: discard
  of ssFindStorage:
    query = some(BotQueryReq(kind: "chestDestinations", payload: "{}"))
  of ssInspect, ssWalk, ssDeposit:
    let choice = stash.choices[stash.index]
    let p = choice.chest
    case stash.phase
    of ssInspect:
      query = some(BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z})))
    of ssWalk:
      if view.stepNav(stash.nav, input, query):
        if view.onGround: stash.phase = ssDeposit
      elif stash.nav.failed:
        task.nextChoice()
    of ssDeposit:
      if choice.stack notin view.inventory:
        task.nextChoice()
        return
      aimAt(view, p.x.float + 0.5, p.y.float + 0.5, p.z.float + 0.5, input)
      let payload = %*{"action": "transfer", "direction": "deposit", "x": p.x, "y": p.y, "z": p.z,
        "item": "minecraft:" & choice.stack.item, "count": choice.stack.count,
        "fromSlot": choice.stack.slot, "requirePlain": true}
      query = some(BotQueryReq(kind: "interact", payload: $payload))
    else: discard
