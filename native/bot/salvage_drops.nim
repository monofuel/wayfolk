## Spilled-item salvage, replacement chest crafting, and explosion crater repair (`tkSalvageDrops`).

import
  std/[json, math, options, strformat, strutils, tables],
  ./[crater, nav, salvage_items, types]

const
  SalvagePlaceOffsets = [
    (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1),
    (1, 0, 1), (-1, 0, 1), (1, 0, -1), (-1, 0, -1),
    (2, 0, 0), (-2, 0, 0), (0, 0, 2), (0, 0, -2),
    (1, 1, 0), (-1, 1, 0), (0, 1, 1), (0, 1, -1),
    (1, -1, 0), (-1, -1, 0), (0, -1, 1), (0, -1, -1)
  ]

proc totalCarriedItems*(view: ActorView): int =
  ## Sum total item count across all inventory slots.
  for entry in view.inventory:
    result += entry.count

proc hasCarriedArmor*(view: ActorView): bool =
  ## Return true when carrying any unequipped armor piece in main inventory.
  for entry in view.inventory:
    if entry.item.endsWith("_helmet") or entry.item.endsWith("_chestplate") or
       entry.item.endsWith("_leggings") or entry.item.endsWith("_boots"):
      return true
  false

proc startSalvageDrops*(task: var BotTask, view: ActorView, recipient = "", repairCrater = false) =
  ## Sweep loose spilled items (e.g. from a creeper-destroyed chest) before 5-minute despawn,
  ## store them in a surviving or newly crafted chest, and optionally patch the blast crater floor.
  var startInv = initTable[string, int]()
  for e in view.inventory:
    startInv[e.item] = startInv.getOrDefault(e.item) + e.count
  task = BotTask(
    kind: tkSalvageDrops,
    status: "sweeping up spilled items before they despawn",
    startedTick: view.tick,
    deadlineTick: view.tick + 1800,
    salvagePhase: svSweep,
    deathStartInvCount: totalCarriedItems(view),
    barterStartItems: startInv,
    salvageSurfaceY: floor(view.y).int,
    salvageCollected: 0,
    salvageFilled: 0,
    salvageCraftedChest: false,
    salvageRepairCrater: repairCrater,
    salvageCenter: none(BlockPos),
    salvageCraterIdx: 0,
    pickupTicks: 0,
    placeRetries: 0,
    replyRecipient: recipient
  )

proc finishSalvageSummary(task: var BotTask, msgOverride = "") =
  ## Complete spilled-loot salvage with an honest summary of rescued items, chest storage, and crater repairs.
  task.finished = true
  task.ok = task.salvageCollected > 0 or task.salvageFilled > 0 or msgOverride == ""
  if msgOverride != "":
    task.message = msgOverride
    return
  if task.targetChest.isSome:
    let cp = task.targetChest.get()
    let chestWord = if task.salvageCraftedChest: "a newly crafted replacement chest" else: "the chest"
    if task.salvageFilled > 0:
      task.message = &"Rescued {task.salvageCollected} spilled item(s), stored them safely in {chestWord} at ({cp.x}, {cp.y}, {cp.z}), and patched {task.salvageFilled} blast crater/wall block(s)!"
    else:
      task.message = &"Rescued {task.salvageCollected} spilled item(s) and stored them safely in {chestWord} at ({cp.x}, {cp.y}, {cp.z})!"
  elif task.salvageCollected > 0:
    task.message = &"Rescued {task.salvageCollected} spilled item(s) before they could despawn—holding them safely in inventory."
  else:
    task.message = ""

proc finishOrEquipSalvage(task: var BotTask, view: ActorView, msgOverride = "") =
  ## Equip salvaged armor before finishing when items are kept in inventory (e.g. rescued from a gear-stealing mob).
  if msgOverride == "" and task.salvageRepairCrater and task.targetChest.isSome and
      task.salvagePhase in {svScanCrater, svWalkCrater, svFillCrater}:
    # Crater patching walks over the blast floor and can pick up remaining spilled valuables;
    # run one final deposit pass into the chest before finishing.
    task.salvageRepairCrater = false
    buildSalvageDepositList(task, view)
    if task.salvageItems.len > 0:
      let cp = task.targetChest.get()
      task.nav = initNav(cp.x.float64 + 0.5, cp.y.float64, cp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkChest
      task.status = "depositing remaining rescued items"
      return
  if msgOverride == "" and task.targetChest.isNone and hasCarriedArmor(view) and task.salvagePhase != svEquipArmor:
    task.salvagePhase = svEquipArmor
    task.status = "equipping rescued armor"
    return
  finishSalvageSummary(task, msgOverride)

proc maybeBeginCraterRepair(task: var BotTask, view: ActorView) =
  ## Transition into crater repair if enabled and we have a recorded blast center and carried filler blocks.
  if task.salvageRepairCrater and task.salvageCenter.isSome and findCarriedCraterFiller(view) != "":
    task.salvageCraterCells.setLen(0)
    task.salvageCraterIdx = 0
    task.placeRetries = 0
    task.status = "scanning blast crater to repair floor"
    task.salvagePhase = svScanCrater
  else:
    finishOrEquipSalvage(task, view)

proc handleSalvageReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process async query replies for spilled-loot salvage, replacement chest crafting, and crater repair.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.salvagePhase
  of svSweep:
    # Lua can still have its startup difficulty when the first spill arrives.
    let level = try: parseJson(reply){"difficulty"}.getStr except JsonParsingError: ""
    if kind == "survival" and level in ["easy", "normal", "hard"]:
      task.salvagePhase = svFindChest
    else:
      task.salvageRepairCrater = false
      finishOrEquipSalvage(task, view)
  of svFindChest:
    var best: Option[BlockPos]
    var bestScore = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if abs(p.y.float64 - view.y) > 8.0: continue
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5)
          if d > 28.0: continue
          var bonus = 0.0
          if c{"labels"} != nil and c["labels"].kind == JArray:
            for l in c["labels"]:
              let low = l.getStr().toLowerAscii()
              if "vault" in low or "valuab" in low or "salvage" in low:
                bonus = min(bonus, -40.0)
          if d + bonus < bestScore:
            bestScore = d + bonus
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      let cp = best.get()
      task.targetChest = best
      task.nav = initNav(cp.x.float64 + 0.5, cp.y.float64, cp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkChest
      task.status = &"storing {task.salvageCollected} rescued item(s) in chest"
    elif view.countCarried("chest") > 0:
      task.placeRetries = 0
      task.salvagePhase = svPlaceChest
      task.status = "placing a replacement chest for rescued items"
    elif canCraftReplacementChest(view):
      task.tablePos = none(BlockPos)
      task.placeRetries = 0
      task.chopTicks = 0
      task.salvagePhase = svFindTable
      task.status = "finding a crafting table to craft a replacement chest"
    else:
      maybeBeginCraterRepair(task, view)

  of svFindTable:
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
      let tp = best.get()
      task.tablePos = best
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkTable
    else:
      task.tablePos = none(BlockPos)
      task.placeRetries = 0
      task.chopTicks = 0
      task.salvagePhase = svCraftChest
      task.status = "crafting a replacement chest from salvaged wood"

  of svCraftChest:
    # Handle reply from placing a temporary crafting table when none existed nearby.
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      task.tablePos = some(task.targetPos)
      task.salvagePlacedTable = true
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= SalvagePlaceOffsets.len:
        maybeBeginCraterRepair(task, view)

  of svPlaceChest:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      task.targetChest = some(task.targetPos)
      task.salvagePlacedChest = true
      task.placeRetries = 0
      buildSalvageDepositList(task, view)
      task.salvagePhase = svDeposit
      task.status = &"storing {task.salvageCollected} rescued item(s) in replacement chest"
    else:
      inc task.placeRetries
      if task.placeRetries >= SalvagePlaceOffsets.len:
        maybeBeginCraterRepair(task, view)

  of svDeposit:
    if task.salvageItems.len > 0:
      let curItem = task.salvageItems[0]
      let reserve =
        if not task.salvageRepairCrater or task.salvageCenter.isNone: 0
        elif curItem in ["dirt", "cobblestone"]: 40
        elif curItem.endsWith("_planks"): 24
        else: 0
      let rem = view.countCarried(curItem) - max(reserve, task.barterStartItems.getOrDefault(curItem))
      var moved = 0
      try:
        moved = parseJson(reply){"moved"}.getInt(0)
      except CatchableError:
        discard
      if rem <= 0 or moved <= 0:
        task.salvageItems.delete(0)
    if task.salvageItems.len == 0:
      maybeBeginCraterRepair(task, view)

  of svScanCrater:
    task.planCrater(view, reply)
    if task.salvageCraterCells.len > 0:
      let first = task.salvageCraterCells[0]
      let navY = if first.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: first.y.float64 + 1.0
      task.nav = initNav(first.x.float64 + 0.5, navY, first.z.float64 + 0.5, 3.0)
      task.placeRetries = 0
      task.status = &"patching blast crater/wall ({task.salvageCraterCells.len} block(s))"
      task.salvagePhase = svWalkCrater
    else:
      finishOrEquipSalvage(task, view)

  of svFillCrater:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      inc task.salvageFilled
      inc task.salvageCraterIdx
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= 3:
        inc task.salvageCraterIdx
        task.placeRetries = 0
    if task.salvageCraterIdx >= task.salvageCraterCells.len or findCarriedCraterFiller(view) == "":
      finishOrEquipSalvage(task, view)
    else:
      let nxt = task.salvageCraterCells[task.salvageCraterIdx]
      let navY = if nxt.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: nxt.y.float64 + 1.0
      task.nav = initNav(nxt.x.float64 + 0.5, navY, nxt.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkCrater

  of svEquipArmor:
    finishSalvageSummary(task)

  else:
    discard

proc stepSalvageDrops*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step spilled-item salvage, replacement chest crafting, and crater floor repair by one game tick.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    buildSalvageDepositList(task, view)
    finishSalvageSummary(task)
    return

  case task.salvagePhase
  of svSweep:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestD = 18.0
    var hasValuableLeft = false
    var ignoredValuable, foundFill: bool
    # Once a blast has spilled cargo, recover the materials for its replacement
    # even if reaching the last valuable stack took longer than the debris sweep.
    let needWood = task.salvageRepairCrater and task.salvageCenter.isSome and
      view.countCarried("chest") == 0 and view.countCarried("*_planks") +
        4 * view.countCarried("*_log") < (if view.countCarried("crafting_table") > 0: 8 else: 12)
    let needFill = task.salvageRepairCrater and task.salvageCenter.isSome and
      task.pickupTicks < 95 and findCarriedCraterFiller(view) == ""
    for d in view.drops:
      if abs(d.y - view.y) > 3.5: continue
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      # Salvage the cargo before chasing bounced containers or loose masonry.
      let
        nearby = (needWood or needFill) and dist2(d.x, d.z, task.salvageCenter.get.x.float64 + 0.5, task.salvageCenter.get.z.float64 + 0.5) <= 6
        wood = nearby and needWood and (d.item.endsWith("_planks") or d.item.endsWith("_log"))
        filler = nearby and needFill and d.item in SurfaceFill
        valuable = wood or (isSalvageValuable(d.item) and d.item notin ["chest", "barrel", "trapped_chest"])
      if dp in task.clearCells:
        if valuable: ignoredValuable = true
        continue
      if valuable:
        hasValuableLeft = true
        if task.salvageCenter.isNone:
          task.salvageCenter = some(dp)
      if filler: foundFill = true
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      let bias =
        if filler: -2.0
        elif wood: -9.0
        elif valuable: -18.0
        elif d.item in ["chest", "barrel"] or d.item.endsWith("_planks") or d.item.endsWith("_log"): -4.0
        else: 2.0
      if dist <= 18 and dist + bias < bestD:
        bestD = dist + bias
        bestDrop = some(d)
    # Revisit a blocked stack from a new angle before leaving the site.
    if ignoredValuable and not hasValuableLeft and task.pickupTicks < 205:
      task.clearCells.setLen(0)
      task.nav.radius = 0
      task.chopTicks = 0
      input.strafe = if (task.pickupTicks div 20) mod 2 == 0: 0.8 else: -0.8
      return
    # Allow one short extra sweep for missing repair material after the cargo is safe.
    let keepSweeping = bestDrop.isSome and task.pickupTicks < 240 and
      (hasValuableLeft or foundFill or task.pickupTicks < 55)
    if keepSweeping:
      let d = bestDrop.get()
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      let maxDropTicks = if isSalvageValuable(d.item): 45 else: 25
      if dp != task.targetPos:
        task.targetPos = dp
        task.chopTicks = 0
      if task.salvageCenter.isNone:
        task.salvageCenter = some(dp)
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      # A stack on the lip of a crater can be within the navigation radius
      # horizontally but above pickup reach. Approach the real stack and jump
      # instead of repeatedly "arriving" underneath it and resetting the timeout.
      let overhead = d.y > view.y + 1.2 and d.y <= view.y + 2.2 and
        dist2(view.x, view.z, d.x, d.z) <= 1.2
      if (dist <= 2.8 and abs(d.y - view.y) <= 2.2) or overhead:
        aimAt(view, d.x, d.y, d.z, input)
        input.forward = 1.0'f32
        input.sprint = true
        if view.blocked and task.chopTicks >= 8:
          input.strafe = if (task.chopTicks div 12) mod 2 == 0: 0.8 else: -0.8
        if (view.blocked or d.y > view.y + 0.4) and view.onGround:
          input.jump = true
        inc task.chopTicks
        if task.chopTicks > maxDropTicks:
          task.clearCells.add dp
          task.chopTicks = 0
          task.nav.radius = 0
        return
      if dist2(task.nav.targetX, task.nav.targetZ, d.x, d.z) > 1.2 or task.nav.radius == 0:
        task.nav = initNav(d.x, d.y, d.z, 1.0)
      inc task.chopTicks
      if stepNav(view, task.nav, input, outQuery):
        # Arrived within horizontal radius while drop is still uncollected (e.g. crater lip/floor delta):
        # actively step onto the stack instead of idling until maxDropTicks expires.
        aimAt(view, d.x, d.y, d.z, input)
        input.forward = 1.0'f32
        if (view.blocked or d.y > view.y + 0.4) and view.onGround:
          input.jump = true
        if task.chopTicks > maxDropTicks:
          task.clearCells.add dp
          task.chopTicks = 0
        task.nav.radius = 0
      elif task.nav.failed:
        # Don't abandon valuable crater drops on a single A* failure—step directly into the crater toward the drop!
        if dist <= 7.0 and abs(d.y - view.y) <= 3.5 and task.chopTicks <= maxDropTicks:
          aimAt(view, d.x, d.y, d.z, input)
          input.forward = 1.0'f32
          if (view.blocked or d.y > view.y + 0.4) and view.onGround:
            input.jump = true
        else:
          task.clearCells.add dp
          task.chopTicks = 0
          task.nav.radius = 0
      elif task.chopTicks > maxDropTicks:
        task.clearCells.add dp
        task.chopTicks = 0
        task.nav.radius = 0
      return
    # If combat kiting pulled us away from the blast site, walk back to salvageCenter to catch remaining drops.
    if task.salvageCenter.isSome and task.pickupTicks < 200 and
        (hasValuableLeft or totalCarriedItems(view) <= task.deathStartInvCount):
      let sc = task.salvageCenter.get()
      let dCenter = dist2(view.x, view.z, sc.x.float64 + 0.5, sc.z.float64 + 0.5)
      if dCenter > 5.0:
        if dist2(task.nav.targetX, task.nav.targetZ, sc.x.float64 + 0.5, sc.z.float64 + 0.5) > 2.0 or task.nav.radius == 0:
          task.nav = initNav(sc.x.float64 + 0.5, sc.y.float64, sc.z.float64 + 0.5, 3.0)
        if not stepNav(view, task.nav, input, outQuery) and not task.nav.failed:
          return
    if task.pickupTicks < 8:
      return
    buildSalvageDepositList(task, view)
    if task.salvageCollected <= 0:
      finishSalvageSummary(task, "")
      return
    if not task.salvageRepairCrater:
      # A pickup request is not evidence that a storage chest was lost.
      # Keep custody on the actor until ordinary indoor storage can sort it.
      finishOrEquipSalvage(task, view)
      return
    outQuery = some(BotQueryReq(kind: "survival"))
    task.status = &"finding a safe chest for {task.salvageCollected} rescued item(s)"

  of svFindChest:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of svWalkChest:
    if task.targetChest.isNone:
      task.salvagePhase = svFindChest
      return
    let cp = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      buildSalvageDepositList(task, view)
      task.salvagePhase = svDeposit
    elif task.nav.failed:
      if view.countCarried("chest") > 0:
        task.placeRetries = 0
        task.salvagePhase = svPlaceChest
      elif canCraftReplacementChest(view):
        task.tablePos = none(BlockPos)
        task.placeRetries = 0
        task.chopTicks = 0
        task.salvagePhase = svFindTable
      else:
        maybeBeginCraterRepair(task, view)

  of svFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 14))

  of svWalkTable:
    if task.tablePos.isNone:
      task.salvagePhase = svCraftChest
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.salvagePhase = svCraftChest
    elif task.nav.failed:
      task.tablePos = none(BlockPos)
      task.placeRetries = 0
      task.chopTicks = 0
      task.salvagePhase = svCraftChest

  of svCraftChest:
    inc task.chopTicks
    if view.countCarried("chest") > 0:
      task.salvageCraftedChest = true
      task.placeRetries = 0
      task.salvagePhase = svPlaceChest
      task.status = "placing newly crafted replacement chest"
      return
    if task.chopTicks > 45:
      maybeBeginCraterRepair(task, view)
      return

    let haveTable = task.tablePos.isSome or view.countCarried("crafting_table") > 0
    let needPlanks = if haveTable: 8 else: 12
    if view.countCarried("*_planks") < needPlanks:
      let (_, plankItem) = findCarriedLogPlankPair(view)
      if plankItem != "":
        let pid = itemIds.getOrDefault(plankItem, 0)
        if pid > 0:
          input.craft = true
          input.craftItem = pid
          return
      if view.countCarried("*_planks") < 8 or (not haveTable and view.countCarried("*_planks") < 12):
        maybeBeginCraterRepair(task, view)
        return

    if task.tablePos.isNone:
      if view.countCarried("crafting_table") <= 0:
        let tid = itemIds.getOrDefault("crafting_table", 0)
        if tid > 0 and view.countCarried("*_planks") >= 12:
          input.craft = true
          input.craftItem = tid
          return
        maybeBeginCraterRepair(task, view)
        return
      if task.placeRetries >= SalvagePlaceOffsets.len:
        maybeBeginCraterRepair(task, view)
        return
      let off = SalvagePlaceOffsets[task.placeRetries]
      let px = floor(view.x).int + off[0]
      let py = task.salvageSurfaceY + off[1]
      let pz = floor(view.z).int + off[2]
      task.targetPos = (px, py, pz)
      aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
      let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "crafting_table"}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      return

    # Table is placed and within reach; craft the replacement chest!
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d > 4.0:
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.salvagePhase = svWalkTable
      return
    let cid = itemIds.getOrDefault("chest", 0)
    if cid > 0 and view.countCarried("*_planks") >= 8:
      input.craft = true
      input.craftItem = cid
      return
    maybeBeginCraterRepair(task, view)

  of svPlaceChest:
    if task.placeRetries >= SalvagePlaceOffsets.len:
      maybeBeginCraterRepair(task, view)
      return
    let off = SalvagePlaceOffsets[task.placeRetries]
    let px = floor(view.x).int + off[0]
    let py = task.salvageSurfaceY + off[1]
    let pz = floor(view.z).int + off[2]
    task.targetPos = (px, py, pz)
    aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "chest"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of svDeposit:
    while task.salvageItems.len > 0:
      let item = task.salvageItems[0]
      let reserve =
        if not task.salvageRepairCrater or task.salvageCenter.isNone: 0
        elif item in ["dirt", "cobblestone"]: 40
        elif item.endsWith("_planks"): 24
        else: 0
      let baseKeep = task.salvageReserve(item)
      let toDrop = view.countCarried(item) - max(reserve, baseKeep)
      if toDrop <= 0:
        task.salvageItems.delete(0)
        continue
      let cp = task.targetChest.get()
      aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
      let req = %*{
        "action": "transfer", "direction": "deposit",
        "x": cp.x, "y": cp.y, "z": cp.z,
        "item": "minecraft:" & item, "count": min(64, toDrop)
      }
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      return
    maybeBeginCraterRepair(task, view)

  of svScanCrater:
    if task.salvageCenter.isNone:
      finishOrEquipSalvage(task, view)
      return
    let c = task.salvageCenter.get()
    let sy = task.salvageSurfaceY
    let box = &"{c.x - 7},{sy - 3},{c.z - 7},{c.x + 7},{sy + 3},{c.z + 7}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of svWalkCrater:
    if task.salvageCraterIdx >= task.salvageCraterCells.len or findCarriedCraterFiller(view) == "":
      finishOrEquipSalvage(task, view)
      return
    let cell = task.salvageCraterCells[task.salvageCraterIdx]
    let wx = cell.x.float64 + 0.5
    let wy = cell.y.float64 + 0.5
    let wz = cell.z.float64 + 0.5
    let d = dist3(view.x, view.y + EyeHeight, view.z, wx, wy, wz)
    let feetInside = abs(view.x - wx) < 0.72 and abs(view.z - wz) < 0.72 and
      view.y <= wy + 0.5 and view.y + 1.8 >= wy - 0.5
    if d <= 4.1 and not feetInside:
      task.salvagePhase = svFillCrater
      return
    if feetInside:
      # Step out of the crater/wall tile onto an adjacent tile before placing into it.
      let sx = if view.x >= wx: wx + 1.4 else: wx - 1.4
      let sz = if view.z >= wz: wz + 1.4 else: wz - 1.4
      aimAt(view, sx, view.y + EyeHeight, sz, input)
      input.forward = 1.0'f32
      if view.onGround: input.jump = true
      return
    if stepNav(view, task.nav, input, outQuery):
      if d <= 4.35:
        task.salvagePhase = svFillCrater
      else:
        let navY = if cell.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: cell.y.float64 + 1.0
        task.nav = initNav(wx, navY, wz, 2.0)
    elif task.nav.failed:
      if d <= 4.45:
        task.salvagePhase = svFillCrater
      else:
        inc task.salvageCraterIdx
        if task.salvageCraterIdx >= task.salvageCraterCells.len:
          finishOrEquipSalvage(task, view)
        else:
          let nxt = task.salvageCraterCells[task.salvageCraterIdx]
          let navY = if nxt.y >= task.salvageSurfaceY: task.salvageSurfaceY.float64 else: nxt.y.float64 + 1.0
          task.nav = initNav(nxt.x.float64 + 0.5, navY, nxt.z.float64 + 0.5, 3.0)

  of svFillCrater:
    if task.salvageCraterIdx >= task.salvageCraterCells.len:
      finishOrEquipSalvage(task, view)
      return
    let cell = task.salvageCraterCells[task.salvageCraterIdx]
    let filler = if cell.y >= task.salvageSurfaceY: findCarriedWallFiller(view) else: findCarriedCraterFiller(view)
    if filler == "":
      finishOrEquipSalvage(task, view)
      return
    aimAt(view, cell.x.float64 + 0.5, cell.y.float64 + 0.5, cell.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": cell.x, "y": cell.y, "z": cell.z, "item": filler}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of svEquipArmor:
    let req = %*{"action": "equipArmor", "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
