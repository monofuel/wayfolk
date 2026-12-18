## Survival livestock herding, care, breeding, and shearing skill in Nim.
## Covers both establishing a stocked pasture (#28) and sustainable animal care (#22)
## using real Minecraft food items (wheat, wheat_seeds), vanilla TemptGoal luring,
## real breeding/shearing interactions, population bounds, and chest storage.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  MaxAnimalsPerSpecies = 10
  PastureInsideRadius = 3.6
  LivestockScanRadius = 40

proc feedItemFor*(species: string): string =
  ## Return the vanilla Minecraft breeding and luring food for a livestock species.
  case species.toLowerAscii()
  of "cow", "sheep": "wheat"
  of "chicken": "wheat_seeds"
  of "pig": "carrot"
  else: ""

proc parseLivestockJson(raw: string): seq[LivestockEntry] =
  ## Parse the Java Livestock.inspect JSON payload into typed Nim records.
  try:
    let doc = parseJson(raw)
    if doc{"ok"}.getBool() and doc{"animals"} != nil and doc["animals"].kind == JArray:
      for a in doc["animals"]:
        result.add LivestockEntry(
          id: a{"id"}.getInt(),
          kind: a{"type"}.getStr(),
          x: a{"x"}.getFloat(),
          y: a{"y"}.getFloat(),
          z: a{"z"}.getFloat(),
          named: a{"named"}.getBool(),
          leashed: a{"leashed"}.getBool(),
          baby: a{"baby"}.getBool(),
          inLove: a{"inLove"}.getBool()
        )
  except CatchableError:
    discard

proc startLivestockCare*(task: var BotTask, view: ActorView, species = "",
    herdTarget = none(BlockPos), recipient = "") =
  ## Start a survival livestock care/breeding pass (or herd animals into a pasture at herdTarget).
  let clean = species.strip().toLowerAscii()
  let isHerd = herdTarget.isSome
  task = BotTask(
    kind: tkTendLivestock,
    status: if isHerd: "preparing feed to herd animals into pasture" else: "checking livestock supplies",
    startedTick: view.tick,
    deadlineTick: view.tick + 3200,
    livestockPhase: lvScan,
    livestockHerd: isHerd,
    livestockSpecies: clean,
    livestockPasturePos: herdTarget.get((floor(view.x).int, floor(view.y).int, floor(view.z).int)),
    replyRecipient: recipient
  )

proc finishLivestock(task: var BotTask, deposited = false) =
  ## Complete the livestock task with an honest summary of real breeding/herding/shearing results.
  task.finished = true
  task.ok = task.livestockBred > 0 or task.livestockHerded > 0 or task.livestockSheared > 0
  if task.livestockHerd:
    if task.livestockHerded > 0:
      task.message = &"Guided {task.livestockHerded} animal(s) into the pasture."
    else:
      task.ok = false
      task.message = "Couldn't find reachable cows, sheep, or chickens outside the pasture with matching feed."
  else:
    var parts: seq[string]
    if task.livestockBred > 0: parts.add &"fed {task.livestockBred} animal(s) for breeding"
    if task.livestockSheared > 0: parts.add &"sheared {task.livestockSheared} sheep"
    if parts.len > 0:
      let tail = if deposited: " and stored the supplies in a chest." else: "."
      task.message = "Tended the livestock: " & parts.join(", ") & tail
    else:
      task.ok = true
      task.message = "Checked the livestock—none needed breeding or shearing right now (either at the population cap or short on wheat/seeds)."

proc chooseNextLivestockAction(task: var BotTask, view: ActorView): bool =
  ## Pick the next eligible animal to breed, shear, or herd. Returns true if an action is queued.
  task.targetCount = 1
  var counts = initTable[string, int]()
  var eligibleBySpecies = initTable[string, seq[LivestockEntry]]()
  for a in task.livestockSeen:
    counts[a.kind] = counts.getOrDefault(a.kind) + 1
    if a.named or a.leashed: continue
    if task.livestockSpecies != "" and task.livestockSpecies != "all" and a.kind != task.livestockSpecies:
      continue
    if a.id in task.livestockHandledIds: continue
    eligibleBySpecies.mgetOrPut(a.kind, @[]).add a

  if task.livestockHerd:
    let pc = task.livestockPasturePos
    var best: Option[LivestockEntry]
    var bestDist = 1e9
    for kind, list in eligibleBySpecies:
      let feed = feedItemFor(kind)
      if feed == "" or (task.livestockSupplyChecked and view.countCarried(feed) <= 0): continue
      for a in list:
        let dPasture = dist2(a.x, a.z, pc.x.float64 + 0.5, pc.z.float64 + 0.5)
        if dPasture <= PastureInsideRadius: continue
        let dBot = dist2(view.x, view.z, a.x, a.z)
        if dBot < bestDist:
          bestDist = dBot
          best = some(a)
    if best.isSome:
      let a = best.get()
      task.livestockTarget = a
      task.targetItem = feedItemFor(a.kind)
      task.nav = initNav(a.x, a.y, a.z, 2.4)
      task.status = &"luring {a.kind} with {task.targetItem}"
      task.livestockPhase = lvWalkAnimal
      return true
    return false

  # Breeding: only feed species with >= 2 eligible non-baby non-inLove adults and below population cap.
  for kind, list in eligibleBySpecies:
    if counts.getOrDefault(kind) >= MaxAnimalsPerSpecies: continue
    let feed = feedItemFor(kind)
    if feed == "": continue
    var readyAdults: seq[LivestockEntry]
    for a in list:
      if not a.baby and not a.inLove:
        readyAdults.add a
    # Allow feeding 1st of a pair if >= 2 adults exist (or 2nd if another of this species is already inLove).
    var anyInLove = false
    for a in task.livestockSeen:
      if a.kind == kind and a.inLove:
        anyInLove = true
        break
    if readyAdults.len >= 2 or (readyAdults.len >= 1 and anyInLove):
      task.targetCount = if anyInLove: 1 else: 2
      if task.livestockSupplyChecked and view.countCarried(feed) < task.targetCount: continue
      let a = readyAdults[0]
      task.livestockTarget = a
      task.targetItem = feed
      task.nav = initNav(a.x, a.y, a.z, 2.8)
      task.status = &"feeding {a.kind} {feed}"
      task.livestockPhase = lvWalkAnimal
      return true

  # Shearing: shear adult sheep if carrying shears.
  if (not task.livestockSupplyChecked or view.countCarried("shears") > 0) and eligibleBySpecies.hasKey("sheep"):
    for a in eligibleBySpecies["sheep"]:
      if a.baby: continue
      task.livestockTarget = a
      task.targetItem = "shears"
      task.targetCount = 1
      task.nav = initNav(a.x, a.y, a.z, 2.8)
      task.status = "shearing sheep"
      task.livestockPhase = lvWalkAnimal
      return true

  false

proc handleLivestockReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for livestock herding/breeding/shearing.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.livestockPhase
  of lvCheckChests:
    task.chests.setLen(0)
    task.withdrawQueue.setLen(0)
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
    if task.targetItem != "":
      let wantItem = task.targetItem
      let wantCount = task.targetCount
      var rem = wantCount - view.countCarried(wantItem)
      for i in 0 ..< task.chests.len:
        if rem <= 0: break
        let avail = task.chests[i].items.getOrDefault(wantItem)
        if avail > 0:
          let take = min(rem, avail)
          task.withdrawQueue.add (task.chests[i].pos, wantItem, take)
          task.chests[i].items[wantItem] = avail - take
          rem -= take
      if rem > 0: task.withdrawQueue.setLen(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.count} {w.item} for livestock"
      task.livestockPhase = lvWalkChest
    else:
      task.livestockPhase = lvScan

  of lvWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.livestockPhase = lvWalkChest
    else:
      task.livestockPhase = lvScan

  of lvScan:
    task.livestockSeen = parseLivestockJson(reply)
    if chooseNextLivestockAction(task, view):
      # Confirm actual demand before borrowing. Re-scan after the trip, even
      # when a transfer failed, without repeatedly draining a shared stack.
      let needed = task.targetCount
      if not task.livestockSupplyChecked and view.countCarried(task.targetItem) < needed:
        task.livestockSupplyChecked = true
        task.livestockPhase = lvCheckChests
      return
    if not task.livestockHerd and (task.livestockBred > 0 or task.livestockSheared > 0):
      task.pickupTicks = 0
      task.livestockPhase = lvPickupDrops
    else:
      finishLivestock(task)

  of lvInteractAnimal:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    task.livestockHandledIds.add task.livestockTarget.id
    if doc{"ok"}.getBool():
      if task.targetItem == "shears":
        inc task.livestockSheared
      else:
        inc task.livestockBred
    task.livestockPhase = lvScan

  of lvLurePasture:
    # Periodic livestock poll during herding to confirm the animal entered the pasture.
    task.livestockSeen = parseLivestockJson(reply)
    let pc = task.livestockPasturePos
    for a in task.livestockSeen:
      if a.id == task.livestockTarget.id:
        task.livestockTarget = a
        if dist2(a.x, a.z, pc.x.float64 + 0.5, pc.z.float64 + 0.5) <= PastureInsideRadius:
          inc task.livestockHerded
          task.livestockHandledIds.add a.id
          task.livestockPhase = lvScan
          return
    # Keep luring if still outside and under lure timeout.
    inc task.chopTicks
    if task.chopTicks > 18:
      task.livestockHandledIds.add task.livestockTarget.id
      task.livestockPhase = lvScan

  of lvFindChestOut:
    var best: Option[BlockPos]
    var bestDist = 1e9
    try:
      let doc = parseJson(reply)
      if doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
          if d < bestDist:
            bestDist = d
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      let p = best.get()
      task.targetChest = some(p)
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.0)
      task.livestockPhase = lvWalkChestOut
    else:
      finishLivestock(task, false)

  of lvDepositOut:
    finishLivestock(task, true)

  else:
    discard

proc stepLivestock*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step the survival livestock care/herding skill by one game tick.
  if view.tick >= task.deadlineTick:
    finishLivestock(task)
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.livestockPhase
  of lvCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of lvWalkChest:
    if task.withdrawQueue.len == 0:
      task.livestockPhase = lvScan
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.livestockPhase = lvWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len == 0: task.livestockPhase = lvScan

  of lvWithdraw:
    if task.withdrawQueue.len == 0:
      task.livestockPhase = lvScan
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of lvScan:
    outQuery = some(BotQueryReq(kind: "livestock", payload: "", radius: LivestockScanRadius))

  of lvWalkAnimal:
    let a = task.livestockTarget
    # Hold the luring/breeding food in main hand so vanilla TemptGoal attracts the animal.
    let slot = view.findSlot(task.targetItem)
    if slot >= 9:
      input.swapFrom = slot.int8
      input.swapTo = 0
      return
    if slot >= 0 and view.selectedSlot != slot:
      input.selectSlot = slot.int8
    let d = dist2(view.x, view.z, a.x, a.z)
    if d <= 2.9:
      if task.livestockHerd:
        let pc = task.livestockPasturePos
        task.nav = initNav(pc.x.float64 + 0.5, pc.y.float64, pc.z.float64 + 0.5, 1.5)
        task.chopTicks = 0
        task.status = &"guiding {a.kind} into pasture at {pc.x}, {pc.y}, {pc.z}"
        task.livestockPhase = lvLurePasture
      else:
        task.livestockPhase = lvInteractAnimal
    elif stepNav(view, task.nav, input, outQuery):
      task.livestockPhase = if task.livestockHerd: lvLurePasture else: lvInteractAnimal
    elif task.nav.failed:
      task.livestockHandledIds.add a.id
      task.livestockPhase = lvScan

  of lvInteractAnimal:
    let a = task.livestockTarget
    let slot = view.findSlot(task.targetItem)
    if slot < 0:
      task.livestockHandledIds.add a.id
      task.livestockPhase = lvScan
      return
    if slot >= 9:
      input.swapFrom = slot.int8
      input.swapTo = 0
      return
    aimAt(view, a.x, a.y + 0.7, a.z, input)
    let req = %*{"id": a.id, "slot": slot, "item": task.targetItem}
    outQuery = some(BotQueryReq(kind: "interactEntity", payload: $req, radius: 0))

  of lvLurePasture:
    # Keep tempting food selected in hand and walk slowly toward pasture center so the animal follows.
    let slot = view.findSlot(task.targetItem)
    if slot >= 0 and slot < 9 and view.selectedSlot != slot:
      input.selectSlot = slot.int8
    discard stepNav(view, task.nav, input, outQuery)
    input.sprint = false
    if input.forward > 0.65'f32: input.forward = 0.65'f32
    if outQuery.isNone and view.tick mod 25 == 0:
      outQuery = some(BotQueryReq(kind: "livestock", payload: "", radius: LivestockScanRadius))

  of lvPickupDrops:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestDist = 7.5
    for d in view.drops:
      if d.item.endsWith("_wool") or d.item in ["egg", "leather", "feather", "beef", "mutton", "chicken"]:
        let dist = dist2(view.x, view.z, d.x, d.z)
        if dist < bestDist:
          bestDist = dist
          bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 60:
      let d = bestDrop.get()
      aimAt(view, d.x, d.y, d.z, input)
      input.forward = 1.0'f32
      if view.blocked and view.onGround: input.jump = true
      return
    task.livestockPhase = lvFindChestOut

  of lvFindChestOut:
    var hasProduct = false
    for entry in view.inventory:
      if entry.item.endsWith("_wool") or entry.item in ["egg", "leather", "feather"]:
        hasProduct = true
        break
    if not hasProduct:
      finishLivestock(task, false)
      return
    outQuery = some(BotQueryReq(kind: "chestDestinations", payload: "{}", radius: 0))

  of lvWalkChestOut:
    if task.targetChest.isNone:
      finishLivestock(task, false)
      return
    let p = task.targetChest.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.livestockPhase = lvDepositOut
    elif task.nav.failed:
      finishLivestock(task, false)

  of lvDepositOut:
    if task.targetChest.isNone:
      finishLivestock(task, false)
      return
    let p = task.targetChest.get()
    for entry in view.inventory:
      if entry.item.endsWith("_wool") or entry.item in ["egg", "leather", "feather"]:
        let req = %*{"action": "transfer", "direction": "deposit",
          "x": p.x, "y": p.y, "z": p.z, "item": "minecraft:" & entry.item, "count": min(64, entry.count)}
        outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
        return
    finishLivestock(task, true)
