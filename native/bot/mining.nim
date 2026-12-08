## Survival surface & ore mining skill in Nim.
## Automatically fetches a pickaxe from ordinary chests if needed, avoids lava/water
## and player buildings (isBuildingBlock), mines safely, picks up drops, and stores
## gathered stone/ore in an ordinary nearby chest.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

proc resolveMineTarget(raw: string): tuple[blocks: seq[string], dropItem: string, needsPick: bool] =
  ## Map a requested resource name to target block IDs, expected drop item, and tool class.
  var clean = raw.strip().toLowerAscii().replace(' ', '_')
  clean.removePrefix("minecraft:")
  case clean
  of "", "stone", "cobble", "cobblestone":
    (@["stone", "deepslate"], "cobblestone", true)
  of "coal", "coal_ore":
    (@["coal_ore", "deepslate_coal_ore"], "coal", true)
  of "iron", "iron_ore", "raw_iron":
    (@["iron_ore", "deepslate_iron_ore"], "raw_iron", true)
  of "copper", "copper_ore", "raw_copper":
    (@["copper_ore", "deepslate_copper_ore"], "raw_copper", true)
  of "gold", "gold_ore", "raw_gold":
    (@["gold_ore", "deepslate_gold_ore"], "raw_gold", true)
  of "diamond", "diamond_ore", "diamonds":
    (@["diamond_ore", "deepslate_diamond_ore"], "diamond", true)
  of "lapis", "lapis_lazuli", "lapis_ore":
    (@["lapis_ore", "deepslate_lapis_ore"], "lapis_lazuli", true)
  of "redstone", "redstone_ore":
    (@["redstone_ore", "deepslate_redstone_ore"], "redstone", true)
  of "obsidian":
    (@["obsidian"], "obsidian", true)
  of "sand":
    (@["sand", "red_sand"], "sand", false)
  of "dirt":
    (@["dirt", "grass_block"], "dirt", false)
  of "gravel":
    (@["gravel"], "gravel", false)
  of "clay":
    (@["clay"], "clay_ball", false)
  else:
    (@[clean], clean, true)

proc isUnsafeFluid(name: string): bool =
  ## Fluids that must never be exposed by mining.
  name in ["lava", "flowing_lava", "water", "flowing_water"]

proc startMiningResource*(task: var BotTask, view: ActorView, resource: string,
    count = 16, recipient = "") =
  ## Start a safe survival resource-mining job.
  let spec = resolveMineTarget(resource)
  let needsPick = spec.needsPick and view.findBestPickaxe() < 0
  task = BotTask(
    kind: tkMineResource,
    status: (if needsPick: "looking for a pickaxe in chests" else: &"looking for {spec.dropItem}"),
    startedTick: view.tick,
    deadlineTick: view.tick + 3000,
    targetItem: spec.dropItem,
    targetCount: clamp(count, 1, 64),
    minePhase: (if needsPick: mnCheckChests else: mnScan),
    mineBlocks: spec.blocks,
    mineDropItem: spec.dropItem,
    mineStartCount: view.countCarried(spec.dropItem),
    mineScanIdx: 0,
    replyRecipient: recipient
  )

proc handleMineReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active mining job.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.minePhase
  of mnCheckChests:
    var bestPos: Option[BlockPos]
    var bestPick = ""
    var bestDist = 1e18
    const pickTiers = ["diamond_pickaxe", "iron_pickaxe", "stone_pickaxe", "golden_pickaxe", "wooden_pickaxe"]
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for tier in pickTiers:
          if bestPick != "": break
          for c in doc["chests"]:
            if c{"items"} != nil and c["items"].kind == JObject:
              if c["items"].getOrDefault(tier).getInt(0) > 0:
                let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
                let d = dist3(view.x, view.y, view.z, p.x.float64, p.y.float64, p.z.float64)
                if d < bestDist:
                  bestDist = d
                  bestPos = some(p)
                  bestPick = tier
    except CatchableError:
      discard
    if bestPos.isSome:
      let cp = bestPos.get()
      task.withdrawQueue = @[(cp, bestPick, 1)]
      task.nav = initNav(cp.x.float64 + 0.5, cp.y.float64, cp.z.float64 + 0.5, 3.0)
      task.minePhase = mnWalkChest
      task.status = &"grabbing a {bestPick} from chest"
    else:
      task.finished = true
      task.ok = false
      task.message = &"I need a pickaxe to mine {task.mineDropItem}, and I didn't see one in the chests."

  of mnWithdraw:
    task.withdrawQueue.setLen(0)
    task.minePhase = mnScan
    task.status = &"scanning for {task.mineDropItem}"

  of mnScan:
    task.candidates.setLen(0)
    task.candidateIdx = 0
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          if p notin task.skippedTrees:
            task.candidates.add p
    except CatchableError:
      discard
    if task.candidates.len == 0:
      inc task.mineScanIdx
      if task.mineScanIdx < task.mineBlocks.len:
        return
      let gained = max(task.mineGained, view.countCarried(task.mineDropItem) - task.mineStartCount)
      if gained > 0:
        task.minePhase = mnFindChestOut
      else:
        task.finished = true
        task.ok = false
        task.message = &"I couldn't find any safe exposed {task.mineDropItem} nearby."
    else:
      task.minePhase = mnInspect

  of mnInspect:
    if task.candidateIdx >= task.candidates.len:
      task.minePhase = mnScan
      return
    let target = task.candidates[task.candidateIdx]
    var blocks: Table[BlockPos, string]
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4:
          try:
            blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    var safe = true
    var exposed = false
    for dx in -1..1:
      for dy in -1..1:
        for dz in -1..1:
          let p: BlockPos = (target.x + dx, target.y + dy, target.z + dz)
          let b = blocks.getOrDefault(p)
          if isUnsafeFluid(b) or isBuildingBlock(b):
            safe = false
          if abs(dx) + abs(dy) + abs(dz) == 1 and b in ["", "air", "cave_air", "snow", "grass"]:
            exposed = true
    # Never mine straight under our own feet or inside a player build.
    let underFeet = target.x == floor(view.x).int and target.z == floor(view.z).int and target.y == floor(view.y).int - 1
    if not safe or not exposed or underFeet:
      task.skippedTrees.add target
      inc task.candidateIdx
      if task.candidateIdx >= task.candidates.len:
        task.minePhase = mnScan
    else:
      task.targetPos = target
      task.nav = initNav(target.x.float64 + 0.5, target.y.float64, target.z.float64 + 0.5, 3.2)
      task.status = &"mining {task.mineDropItem}"
      task.minePhase = mnWalk

  of mnFindChestOut:
    var best: Option[BlockPos]
    var bestDist = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5)
          if d <= 40.0 and d < bestDist:
            bestDist = d
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      let cp = best.get()
      task.targetChest = best
      task.nav = initNav(cp.x.float64 + 0.5, cp.y.float64, cp.z.float64 + 0.5, 3.0)
      task.minePhase = mnWalkChestOut
    else:
      let gained = max(task.mineGained, view.countCarried(task.mineDropItem) - task.mineStartCount)
      task.finished = true
      task.ok = gained > 0
      task.message = &"Mined {gained} {task.mineDropItem}—I'm holding it for you."

  of mnDepositOut:
    let gained = max(task.mineGained, view.countCarried(task.mineDropItem) - task.mineStartCount)
    task.finished = true
    task.ok = true
    task.message = &"Mined {gained} {task.mineDropItem} and put it in the chest!"

  else:
    discard

proc stepMiningResource*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance resource mining by one game tick.
  let carriedNow = view.countCarried(task.mineDropItem)
  if carriedNow > task.mineStartCount:
    task.mineGained = max(task.mineGained, carriedNow - task.mineStartCount)

  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.mineGained > 0
    task.message = if task.mineGained > 0:
      &"Mined {task.mineGained} {task.mineDropItem} before stopping."
    else:
      &"Couldn't reach any {task.mineDropItem} in time."
    return
  if task.waitingQueryId != 0: return

  case task.minePhase
  of mnCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of mnWalkChest:
    if task.withdrawQueue.len == 0:
      task.minePhase = mnScan
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.minePhase = mnWithdraw
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = "Couldn't reach the chest with the pickaxe."

  of mnWithdraw:
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": 1
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of mnScan:
    if task.mineGained >= task.targetCount:
      task.minePhase = mnFindChestOut
      return
    let blockId = task.mineBlocks[min(task.mineScanIdx, task.mineBlocks.len - 1)]
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: blockId, radius: 32))

  of mnInspect:
    if task.candidateIdx >= task.candidates.len:
      task.minePhase = mnScan
      return
    let c = task.candidates[task.candidateIdx]
    let box = &"{c.x - 1},{c.y - 1},{c.z - 1},{c.x + 1},{c.y + 1},{c.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of mnWalk:
    let p = task.targetPos
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.minePhase = mnMine
    elif task.nav.failed:
      task.skippedTrees.add p
      inc task.candidateIdx
      task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan

  of mnMine:
    # Equip best pickaxe (or shovel for soft blocks).
    let toolSlot = if task.mineDropItem in ["dirt", "sand", "gravel", "clay_ball"]:
      view.findBestShovel()
    else:
      view.findBestPickaxe()
    if toolSlot >= 0 and toolSlot < 9 and view.selectedSlot != toolSlot:
      input.selectSlot = toolSlot.int8
    elif toolSlot >= 9:
      input.swapFrom = toolSlot.int8
      input.swapTo = 0

    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == p and view.lookBlock != "air":
      input.mine = true
    elif task.chopTicks > 6:
      task.pickupTicks = 0
      task.minePhase = mnPickup
    if task.chopTicks > 120:
      task.skippedTrees.add p
      inc task.candidateIdx
      task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan

  of mnPickup:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestDist = 7.0
    for d in view.drops:
      if d.item == task.mineDropItem or d.item == "cobbled_deepslate":
        let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
        if dist < bestDist:
          bestDist = dist
          bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 45:
      let d = bestDrop.get()
      task.nav = initNav(d.x, d.y, d.z, 0.8)
      discard stepNav(view, task.nav, input, outQuery)
      return
    if task.mineGained >= task.targetCount:
      task.minePhase = mnFindChestOut
    else:
      inc task.candidateIdx
      task.minePhase = if task.candidateIdx < task.candidates.len: mnInspect else: mnScan

  of mnFindChestOut:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of mnWalkChestOut:
    if task.targetChest.isNone:
      task.finished = true
      task.ok = true
      return
    let cp = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.minePhase = mnDepositOut
    elif task.nav.failed:
      task.finished = true
      task.ok = true
      task.message = &"Mined {task.mineGained} {task.mineDropItem}—I'm holding it for you."

  of mnDepositOut:
    let cp = task.targetChest.get()
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    let count = clamp(view.countCarried(task.mineDropItem), 1, 64)
    if count <= 0:
      task.finished = true
      task.ok = true
      task.message = &"Finished mining {task.mineDropItem}."
      return
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": cp.x, "y": cp.y, "z": cp.z,
      "item": "minecraft:" & task.mineDropItem, "count": count
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
