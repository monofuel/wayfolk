## Survival fishing skill in Nim (#23).
## Uses normal vanilla fishing mechanics: obtains or crafts a fishing rod,
## finds open water with a safe shore block, casts with `useHeld`, watches
## real `FishingHook` bite state via `survival`, reels in on nibble/bite,
## picks up drops, and stores caught fish in an ordinary nearby chest.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  FishItems = ["cod", "salmon", "tropical_fish", "pufferfish"]
  FishingLoot = ["cod", "salmon", "tropical_fish", "pufferfish", "lily_pad", "bowl", "leather", "saddle", "name_tag", "nautilus_shell", "enchanted_book"]
  MaxChestRadius = 48.0

proc countFish(view: ActorView): int =
  ## Count total carried fish items.
  for f in FishItems:
    result += view.countCarried(f)

proc startFishing*(task: var BotTask, view: ActorView, count = 3, recipient = "") =
  ## Start a survival fishing task to catch `count` fish and store them in an ordinary chest.
  task = BotTask(
    kind: tkFishing,
    status: "checking supplies for a fishing rod",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    targetCount: clamp(count, 1, 16),
    fishPhase: fiCheckChests,
    fishStartCount: countFish(view),
    replyRecipient: recipient
  )

proc finishFishing(task: var BotTask, view: ActorView, deposited = false) =
  ## Complete fishing with an honest summary of fish caught and stored.
  let caught = max(task.fishCaught, max(0, countFish(view) - task.fishStartCount))
  task.finished = true
  if caught > 0:
    task.ok = true
    if deposited and task.targetChest.isSome:
      let cp = task.targetChest.get()
      task.message = &"Caught {caught} fish and stored them in the chest at ({cp.x}, {cp.y}, {cp.z})."
    else:
      task.message = &"Caught {caught} fish."
  elif task.fishCasts > 0:
    task.ok = true
    task.message = "Fished at the water's edge and reeled in cleanly, though no fish bit before time ran out."
  else:
    task.ok = false
    task.message = "Couldn't fish—need a fishing rod (or sticks and string) and accessible open water."

proc handleFishReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for survival fishing.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.fishPhase
  of fiCheckChests:
    task.chests.setLen(0)
    task.withdrawQueue.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5) > MaxChestRadius: continue
          var ci = ChestInfo(pos: cp)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"]: ci.items[k] = v.getInt()
          task.chests.add ci
    except CatchableError:
      discard
    if view.findSlot("fishing_rod") < 0:
      for i in 0 ..< task.chests.len:
        if task.chests[i].items.getOrDefault("fishing_rod") > 0:
          task.withdrawQueue.add (task.chests[i].pos, "fishing_rod", 1)
          break
      if task.withdrawQueue.len == 0:
        for (ing, need) in [("stick", 3), ("string", 2)]:
          var rem = need - view.countCarried(ing)
          for i in 0 ..< task.chests.len:
            if rem <= 0: break
            let avail = task.chests[i].items.getOrDefault(ing)
            if avail > 0:
              let take = min(rem, avail)
              task.withdrawQueue.add (task.chests[i].pos, ing, take)
              rem -= take
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.item} for fishing"
      task.fishPhase = fiWalkChest
    elif view.findSlot("fishing_rod") >= 0:
      task.fishPhase = fiFindWater
    elif view.countCarried("stick") >= 3 and view.countCarried("string") >= 2:
      task.fishPhase = fiFindTable
    else:
      finishFishing(task, view)

  of fiWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.fishPhase = fiWalkChest
    elif view.findSlot("fishing_rod") >= 0:
      task.fishPhase = fiFindWater
    elif view.countCarried("stick") >= 3 and view.countCarried("string") >= 2:
      task.fishPhase = fiFindTable
    else:
      finishFishing(task, view)

  of fiFindTable:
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
      task.tablePos = best
      let tp = best.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.fishPhase = fiWalkTable
    else:
      finishFishing(task, view)

  of fiFindWater:
    task.candidates.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for b in doc["rows"]:
          task.candidates.add (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
    except CatchableError:
      discard
    if task.candidates.len == 0:
      finishFishing(task, view)
      return
    task.candidates.sort(proc(a, b: BlockPos): int =
      # Strongly prefer surface water (y >= 60) over deep underground cave aquifers.
      let aUnder = if a.y < 60: 200.0 else: 0.0
      let bUnder = if b.y < 60: 200.0 else: 0.0
      let sa = aUnder + dist3(view.x, view.y, view.z, a.x.float64 + 0.5, a.y.float64 + 0.5, a.z.float64 + 0.5) +
        abs(a.y.float64 - view.y) * 4.0
      let sb = bUnder + dist3(view.x, view.y, view.z, b.x.float64 + 0.5, b.y.float64 + 0.5, b.z.float64 + 0.5) +
        abs(b.y.float64 - view.y) * 4.0
      cmp(sa, sb))
    task.candidateIdx = 0
    task.fishWaterPos = task.candidates[0]
    task.fishPhase = fiSurveyShore

  of fiSurveyShore:
    var blocks = initTable[BlockPos, string]()
    if not reply.startsWith("error:"):
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len >= 4:
          try:
            blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    let w = task.fishWaterPos
    let maxCandidates = min(96, task.candidates.len)
    # Require open air directly above the water surface (skip frozen ice-roofed or underground aquifer water).
    let aboveW = blocks.getOrDefault((w.x, w.y + 1, w.z))
    if aboveW notin ["", "air", "cave_air"]:
      inc task.candidateIdx
      if task.candidateIdx < maxCandidates:
        task.fishWaterPos = task.candidates[task.candidateIdx]
      else:
        finishFishing(task, view)
      return
    # Skip 1x1 farm irrigation holes when larger open water candidates are available.
    var waterCells = 0
    var nearFarmland = false
    for _, bName in blocks:
      if bName == "water": inc waterCells
      elif bName in ["farmland", "wheat", "carrots", "potatoes", "beetroots"]: nearFarmland = true
    if nearFarmland and waterCells < 3 and task.candidateIdx + 1 < maxCandidates:
      inc task.candidateIdx
      task.fishWaterPos = task.candidates[task.candidateIdx]
      return
    var bestShore: Option[BlockPos]
    var bestScore = 1e9
    for dx in -2 .. 2:
      for dz in -2 .. 2:
        if dx == 0 and dz == 0: continue
        # Keep shore at water level (ground.y <= w.y, standing at w.y..w.y+1) so reeled fish fly
        # cleanly into the player instead of bonking into a 2-block bank wall and falling back in.
        for dy in -1 .. 0:
          let ground: BlockPos = (w.x + dx, w.y + dy, w.z + dz)
          let gb = blocks.getOrDefault(ground)
          if gb == "" or gb in ["air", "cave_air", "water", "lava", "kelp", "seagrass"]: continue
          let above1 = blocks.getOrDefault((ground.x, ground.y + 1, ground.z))
          let above2 = blocks.getOrDefault((ground.x, ground.y + 2, ground.z))
          if above1 notin ["", "air", "cave_air", "grass", "tall_grass", "snow"]: continue
          if above2 notin ["", "air", "cave_air"]: continue
          let d = dist2(view.x, view.z, ground.x.float64 + 0.5, ground.z.float64 + 0.5)
          let wDist = dist2(w.x.float64, w.z.float64, ground.x.float64, ground.z.float64)
          let sc = d + wDist * 2.0
          if sc < bestScore:
            bestScore = sc
            bestShore = some((ground.x, ground.y + 1, ground.z))
    if bestShore.isSome:
      let sp = bestShore.get()
      task.fishShorePos = sp
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 1.0)
      task.status = &"walking to shore at ({sp.x}, {sp.y}, {sp.z}) to fish"
      task.fishPhase = fiWalkShore
    else:
      inc task.candidateIdx
      if task.candidateIdx < maxCandidates:
        task.fishWaterPos = task.candidates[task.candidateIdx]
      else:
        finishFishing(task, view)

  of fiCast:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.fishCasts
      task.fishCastActive = true
      task.fishCastTick = view.tick
      task.netherLastPollTick = view.tick
      task.status = "waiting for a fish to bite"
      task.fishPhase = fiWaitBite
    else:
      finishFishing(task, view)

  of fiWaitBite:
    try:
      let doc = parseJson(reply)
      let f = doc{"fishing"}
      if f != nil:
        let isCast = f{"cast"}.getBool(false)
        let isBiting = f{"biting"}.getBool(false)
        if isBiting and view.tick - task.fishCastTick >= 35:
          task.status = "reeling in a bite"
          task.fishPhase = fiReel
          return
        if isCast and view.tick - task.fishCastTick >= 900:
          task.status = "recasting fishing line"
          task.fishPhase = fiReel
          return
        if not isCast and view.tick - task.fishCastTick > 10:
          task.fishCastActive = false
          task.chopTicks = 0
          task.fishPhase = fiCast
          return
    except CatchableError:
      discard

  of fiReel:
    task.fishCastActive = false
    task.pickupTicks = 0
    task.fishPhase = fiSweepDrops

  of fiFindChestOut:
    var best: Option[BlockPos]
    var bestScore = 1e9
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          let d = dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5)
          if d > MaxChestRadius: continue
          var bonus = 0.0
          if c{"labels"} != nil and c["labels"].kind == JArray:
            for l in c["labels"]:
              let low = l.getStr().toLowerAscii()
              if "food" in low or "fish" in low: bonus = -10.0
          if d + bonus < bestScore:
            bestScore = d + bonus
            best = some(cp)
    except CatchableError:
      discard
    if best.isSome:
      task.targetChest = best
      let cp = best.get()
      task.nav = initNav(cp.x.float64 + 0.5, cp.y.float64, cp.z.float64 + 0.5, 3.0)
      task.fishPhase = fiWalkChestOut
    else:
      finishFishing(task, view, deposited = false)

  of fiDepositOut:
    # Keep depositing any remaining fish species.
    var more = false
    for f in FishItems:
      if view.countCarried(f) > 0:
        more = true
        break
    if not more:
      finishFishing(task, view, deposited = true)

  else:
    discard

proc stepFishing*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Step the survival fishing skill by one game tick.
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  if view.tick >= task.deadlineTick:
    if task.fishCastActive and view.findSlot("fishing_rod") >= 0:
      let slot = view.findSlot("fishing_rod")
      if slot >= 0 and slot < 9:
        task.fishCastActive = false
        let req = %*{"slot": slot, "item": "fishing_rod"}
        outQuery = some(BotQueryReq(kind: "useHeld", payload: $req, radius: 0))
        return
    if countFish(view) > task.fishStartCount:
      task.fishCaught = max(task.fishCaught, countFish(view) - task.fishStartCount)
      task.deadlineTick = view.tick + 400
      task.fishPhase = fiFindChestOut
    else:
      finishFishing(task, view)
    return

  case task.fishPhase
  of fiCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of fiWalkChest:
    if task.withdrawQueue.len == 0:
      task.fishPhase = fiFindWater
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.fishPhase = fiWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of fiWithdraw:
    if task.withdrawQueue.len == 0:
      task.fishPhase = fiFindWater
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of fiFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 32))

  of fiWalkTable:
    if task.tablePos.isNone:
      finishFishing(task, view)
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.fishPhase = fiCraftRod
    elif task.nav.failed:
      finishFishing(task, view)

  of fiCraftRod:
    if view.findSlot("fishing_rod") >= 0:
      task.fishPhase = fiFindWater
      return
    let id = itemIds.getOrDefault("fishing_rod", 0)
    if id > 0 and view.countCarried("stick") >= 3 and view.countCarried("string") >= 2:
      input.craft = true
      input.craftItem = id
    else:
      finishFishing(task, view)

  of fiFindWater:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "water", radius: 48))

  of fiSurveyShore:
    let w = task.fishWaterPos
    let box = &"{w.x - 2},{w.y - 1},{w.z - 2},{w.x + 2},{w.y + 2},{w.z + 2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of fiWalkShore:
    let sp = task.fishShorePos
    let d = dist2(view.x, view.z, sp.x.float64 + 0.5, sp.z.float64 + 0.5)
    let dy = abs(view.y - sp.y.float64)
    if (d <= 1.2 and dy <= 1.2) or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.fishPhase = fiCast
    elif task.nav.failed:
      inc task.candidateIdx
      if task.candidateIdx < min(32, task.candidates.len):
        task.fishWaterPos = task.candidates[task.candidateIdx]
        task.fishPhase = fiSurveyShore
      else:
        finishFishing(task, view)

  of fiCast:
    let slot = view.findSlot("fishing_rod")
    if slot < 0:
      finishFishing(task, view)
      return
    if slot >= 9:
      input.swapFrom = slot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    if view.selectedSlot != slot:
      input.selectSlot = slot.int8
      return
    let w = task.fishWaterPos
    aimAt(view, w.x.float64 + 0.5, w.y.float64 + 0.6, w.z.float64 + 0.5, input)
    inc task.chopTicks
    if task.chopTicks < 2:
      return
    let req = %*{"slot": slot, "item": "fishing_rod"}
    outQuery = some(BotQueryReq(kind: "useHeld", payload: $req, radius: 0))

  of fiWaitBite:
    let w = task.fishWaterPos
    aimAt(view, w.x.float64 + 0.5, w.y.float64 + 0.6, w.z.float64 + 0.5, input)
    if view.tick - task.netherLastPollTick >= 4:
      task.netherLastPollTick = view.tick
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of fiReel:
    let slot = view.findSlot("fishing_rod")
    if slot < 0 or slot >= 9:
      task.fishPhase = fiSweepDrops
      return
    let w = task.fishWaterPos
    aimAt(view, w.x.float64 + 0.5, w.y.float64 + 0.6, w.z.float64 + 0.5, input)
    let req = %*{"slot": slot, "item": "fishing_rod"}
    outQuery = some(BotQueryReq(kind: "useHeld", payload: $req, radius: 0))

  of fiSweepDrops:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestD = 5.0
    for d in view.drops:
      if d.item in FishingLoot:
        let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
        if dist < bestD:
          bestD = dist
          bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 20:
      let d = bestDrop.get()
      task.nav = initNav(d.x, d.y, d.z, 0.8)
      discard stepNav(view, task.nav, input, outQuery)
      return
    task.fishCaught = max(task.fishCaught, countFish(view) - task.fishStartCount)
    if task.fishCaught >= task.targetCount:
      task.fishPhase = fiFindChestOut
    else:
      let sp = task.fishShorePos
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 1.2)
      task.chopTicks = 0
      task.fishPhase = fiWalkShore

  of fiFindChestOut:
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of fiWalkChestOut:
    if task.targetChest.isNone:
      finishFishing(task, view, deposited = false)
      return
    let cp = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.fishPhase = fiDepositOut
    elif task.nav.failed:
      finishFishing(task, view, deposited = false)

  of fiDepositOut:
    if task.targetChest.isNone:
      finishFishing(task, view, deposited = false)
      return
    let cp = task.targetChest.get()
    var depItem = ""
    var depCount = 0
    for f in FishItems:
      let c = view.countCarried(f)
      if c > 0:
        depItem = f
        depCount = clamp(c, 1, 64)
        break
    if depCount <= 0:
      finishFishing(task, view, deposited = true)
      return
    let req = %*{"action": "transfer", "direction": "deposit",
      "x": cp.x, "y": cp.y, "z": cp.z, "item": "minecraft:" & depItem, "count": depCount}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
