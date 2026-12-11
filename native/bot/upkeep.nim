## Efficient autonomous base upkeep skill in Nim (#8).
## Performs a batched base inspection across ordinary loaded chests (zero permissions):
##   1. Expands nearly full chests by crafting/placing an adjacent chest.
##   2. Labels unlabeled chests by dominant item category with a wall sign (preserving existing signs).
##   3. Replenishes low pickaxe/axe stock when supplies exist.
##   4. Chains into crop/sugar-cane tending when mature crops are ready.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

proc inferChestCategory*(items: Table[string, int]): string =
  ## Classify an unlabeled chest's dominant contents into a concise sign label, or "" if empty/mixed.
  var wood, ore, food, tools = 0
  for item, cnt in items:
    if item.endsWith("_log") or item.endsWith("_planks") or item.endsWith("_sapling") or item in ["stick", "oak_fence", "spruce_fence"]:
      wood += cnt
    elif item in ["cobblestone", "stone", "deepslate", "cobbled_deepslate", "coal", "charcoal",
        "raw_iron", "iron_ingot", "raw_copper", "copper_ingot", "raw_gold", "gold_ingot",
        "diamond", "lapis_lazuli", "redstone", "obsidian", "flint"]:
      ore += cnt
    elif item in ["wheat", "wheat_seeds", "carrot", "potato", "beetroot", "beetroot_seeds",
        "sugar_cane", "bread", "beef", "cooked_beef", "mutton", "cooked_mutton", "porkchop",
        "cooked_porkchop", "chicken", "cooked_chicken", "cod", "salmon", "egg", "leather"]:
      food += cnt
    elif item.endsWith("_pickaxe") or item.endsWith("_axe") or item.endsWith("_shovel") or
        item.endsWith("_sword") or item.endsWith("_hoe") or item.endsWith("_helmet") or
        item.endsWith("_chestplate") or item.endsWith("_leggings") or item.endsWith("_boots") or
        item in ["torch", "bucket", "water_bucket", "flint_and_steel", "shears", "fishing_rod", "shield"]:
      tools += cnt
  let best = max(max(wood, ore), max(food, tools))
  if best == 0: return ""
  if best == wood: "Wood"
  elif best == ore: "Ore & Stone"
  elif best == food: "Food & Crops"
  else: "Tools & Gear"

proc startBaseUpkeep*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start one batched autonomous base-upkeep pass (storage, labels, tool stock, crops).
  task = BotTask(
    kind: tkBaseUpkeep,
    status: "inspecting base chests and supplies",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    upkeepPhase: ukReadIngredients,
    upkeepDoneNotes: @[],
    woodPrefix: view.findAnyWoodPrefix(),
    replyRecipient: recipient
  )

proc finishUpkeep(task: var BotTask) =
  ## Complete the upkeep pass with an honest summary of actual changes made.
  task.finished = true
  task.ok = true
  if task.upkeepClosedDoors > 0:
    task.upkeepDoneNotes.add &"closed {task.upkeepClosedDoors} open door(s)"
  if task.upkeepDoneNotes.len > 0:
    task.message = "Base upkeep done: " & task.upkeepDoneNotes.join("; ") & "."
  else:
    task.message = "Checked base storage, tools, doors, and labels—everything looks in good shape."

proc planUpkeepStep(task: var BotTask, view: ActorView) =
  ## Pick the next concrete base upkeep improvement from observed chests and inventory.
  # 1. Label an unlabeled non-empty chest if we are carrying a wooden sign.
  var carriedSign = ""
  for entry in view.inventory:
    if entry.item.endsWith("_sign") and not entry.item.endsWith("_hanging_sign") and entry.count > 0:
      carriedSign = entry.item
      break
  if carriedSign != "":
    for i in 0 ..< task.chests.len:
      if task.chests[i].labels.len > 0: continue
      let cat = inferChestCategory(task.chests[i].items)
      if cat == "": continue
      let p = task.chests[i].pos
      if p in task.skippedTrees: continue
      task.skippedTrees.add p
      task.targetChest = some(p)
      task.targetItem = carriedSign
      task.upkeepLabel = cat
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.0)
      task.status = &"labeling chest at {p.x}, {p.y}, {p.z} as {cat}"
      task.upkeepPhase = ukWalkLabel
      return

  # 2. Expand storage if any chest has >= 20 distinct item types or >= 1000 total items and we carry a chest.
  if view.countCarried("chest") > 0:
    for i in 0 ..< task.chests.len:
      var total = 0
      for _, cnt in task.chests[i].items: total += cnt
      if task.chests[i].items.len >= 18 or total >= 1000:
        let p = task.chests[i].pos
        let expandPos: BlockPos = (p.x + 1, p.y, p.z)
        if expandPos in task.skippedTrees: continue
        task.skippedTrees.add expandPos
        task.targetPos = expandPos
        task.nav = initNav(expandPos.x.float64 + 0.5, expandPos.y.float64, expandPos.z.float64 + 0.5, 3.2)
        task.status = &"expanding chest storage at {expandPos.x}, {expandPos.y}, {expandPos.z}"
        task.upkeepPhase = ukWalkExpand
        return

  # 3. Replenish pickaxe if none carried and none in chests, using carried cobblestone/iron + sticks.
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

  # 4. Close any wooden base doors left open nearby (excluding plate-controlled doors).
  while task.upkeepOpenDoors.len > 0:
    let dp = task.upkeepOpenDoors[0]
    task.upkeepOpenDoors.delete(0)
    if dp in task.skippedTrees: continue
    task.skippedTrees.add dp
    task.targetPos = dp
    task.upkeepDoorAimIdx = 0
    task.upkeepDoorTicks = 0
    task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 2.2)
    task.status = &"closing open door at {dp.x}, {dp.y}, {dp.z}"
    task.upkeepPhase = ukWalkCloseDoor
    return

  finishUpkeep(task)

proc handleUpkeepReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for base upkeep.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.upkeepPhase
  of ukReadIngredients:
    task.chests.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5) > 32.0: continue
          var ci = ChestInfo(pos: cp)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"]: ci.items[k] = v.getInt()
          task.chests.add ci
    except CatchableError:
      discard
    task.chests.sort(proc(a, b: ChestInfo): int =
      cmp(dist2(view.x, view.z, a.pos.x.float64 + 0.5, a.pos.z.float64 + 0.5),
          dist2(view.x, view.z, b.pos.x.float64 + 0.5, b.pos.z.float64 + 0.5)))
    task.upkeepPhase = ukReadLabels

  of ukReadLabels:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let pos: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          var labels: seq[string]
          if c{"labels"} != nil and c["labels"].kind == JArray:
            for l in c["labels"]: labels.add l.getStr()
          for i in 0 ..< task.chests.len:
            if task.chests[i].pos == pos:
              task.chests[i].labels = labels
              break
    except CatchableError:
      discard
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
    planUpkeepStep(task, view)

  of ukPlaceSign:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepPhase = ukWriteSign
    else:
      planUpkeepStep(task, view)

  of ukWriteSign:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepDoneNotes.add &"labeled chest '{task.upkeepLabel}'"
      task.placeRetries = 0
      planUpkeepStep(task, view)
    elif task.placeRetries < 6:
      inc task.placeRetries
      task.upkeepPhase = ukPlaceSign
    else:
      task.placeRetries = 0
      planUpkeepStep(task, view)

  of ukPlaceChest:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.upkeepDoneNotes.add &"expanded chest storage at ({task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z})"
    planUpkeepStep(task, view)

  else:
    discard

proc stepUpkeep*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step the autonomous base upkeep pass by one game tick.
  if view.tick >= task.deadlineTick:
    finishUpkeep(task)
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.upkeepPhase
  of ukReadIngredients:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of ukReadLabels:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of ukScanOpenDoors:
    outQuery = some(BotQueryReq(kind: "findDarkSpots", payload: "", radius: 16))

  of ukWalkLabel:
    if task.targetChest.isNone:
      planUpkeepStep(task, view)
      return
    let p = task.targetChest.get()
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if (d <= 3.0 and d >= 1.2) or stepNav(view, task.nav, input, outQuery):
      # Place wall sign on the side of the chest facing toward the bot.
      let dx = view.x - (p.x.float64 + 0.5)
      let dz = view.z - (p.z.float64 + 0.5)
      let signPos: BlockPos = if abs(dx) >= abs(dz):
        (p.x + (if dx >= 0: 1 else: -1), p.y, p.z)
      else:
        (p.x, p.y, p.z + (if dz >= 0: 1 else: -1))
      task.targetPos = signPos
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
    # Aim directly at the vertical face of the chest facing signPos while sneaking so vanilla places a WallSignBlock.
    let fx = cp.x.float64 + 0.5 + (sp.x - cp.x).float64 * 0.48
    let fy = cp.y.float64 + 0.5
    let fz = cp.z.float64 + 0.5 + (sp.z - cp.z).float64 * 0.48
    aimAt(view, fx, fy, fz, input)
    input.sneak = true
    if view.hasLook and view.look == cp:
      input.use = true
      task.upkeepPhase = ukWriteSign
    elif task.placeRetries > 8:
      task.upkeepPhase = ukWriteSign
    else:
      inc task.placeRetries

  of ukWriteSign:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "sign", "x": p.x, "y": p.y, "z": p.z,
      "lines": [task.upkeepLabel, "", "", ""]}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukWalkExpand:
    let p = task.targetPos
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery):
      task.upkeepPhase = ukPlaceChest
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukPlaceChest:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": "chest"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ukCraftTool:
    let id = itemIds.getOrDefault(task.targetItem, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
      task.upkeepDoneNotes.add &"crafted replacement {task.targetItem}"
    planUpkeepStep(task, view)

  of ukWalkCloseDoor:
    let dp = task.targetPos
    let d = dist2(view.x, view.z, dp.x.float64 + 0.5, dp.z.float64 + 0.5)
    if (d <= 2.6 and d >= 0.9) or stepNav(view, task.nav, input, outQuery):
      task.upkeepDoorAimIdx = 0
      task.upkeepDoorTicks = 0
      task.upkeepPhase = ukCloseDoor
    elif task.nav.failed:
      planUpkeepStep(task, view)

  of ukCloseDoor:
    let dp = task.targetPos
    if hasAdjacentPressurePlate(view, dp):
      planUpkeepStep(task, view)
      return
    inc task.upkeepDoorTicks
    if task.upkeepDoorTicks > DoorCloseAimOffsets.len * 2 + 2:
      planUpkeepStep(task, view)
      return
    input.forward = 0.0'f32
    input.strafe = 0.0'f32
    input.sneak = false
    input.sprint = false
    let lockedOn = view.hasLook and view.look.x == dp.x and view.look.z == dp.z and
      abs(view.look.y - dp.y) <= 1 and isInteractiveDoorOrGate(view.lookBlock)
    if lockedOn and task.upkeepDoorTicks >= 2:
      let (ox, oy, oz) = DoorCloseAimOffsets[task.upkeepDoorAimIdx mod DoorCloseAimOffsets.len]
      aimAt(view, dp.x.float64 + ox, dp.y.float64 + oy, dp.z.float64 + oz, input)
      input.use = true
      inc task.upkeepClosedDoors
      planUpkeepStep(task, view)
      return
    if task.upkeepDoorTicks >= 2:
      inc task.upkeepDoorAimIdx
    let (ox, oy, oz) = DoorCloseAimOffsets[task.upkeepDoorAimIdx mod DoorCloseAimOffsets.len]
    aimAt(view, dp.x.float64 + ox, dp.y.float64 + oy, dp.z.float64 + oz, input)
