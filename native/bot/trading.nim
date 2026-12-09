## Survival villager trading skill in Nim (#25).
## Uses the existing Java Trading bridge (`villagers`, `villagerOffers`,
## `villagerTrade`, `villagerTradeResolve`) with ordinary empty-hand menu
## inspection, exact slot/price verification, and receipt reconciliation.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  MaxChestRadius = 32.0

proc stripNs(name: string): string =
  ## Strip optional "minecraft:" namespace prefix and lowercase.
  result = name.strip().toLowerAscii()
  result.removePrefix("minecraft:")

proc findEmptyHotbarSlot(view: ActorView): int =
  ## Return the first empty hotbar slot (0..8), or -1 if all hotbar slots are occupied.
  var used: array[9, bool]
  for entry in view.inventory:
    if entry.slot >= 0 and entry.slot < 9 and entry.count > 0:
      used[entry.slot] = true
  for i in 0 ..< 9:
    if not used[i]: return i
  -1

proc findEmptyInvSlot(view: ActorView, excludeA = -1, excludeB = -1): int =
  ## Return any empty player inventory slot (0..35) distinct from excluded slots, or -1.
  var used: array[36, bool]
  for entry in view.inventory:
    if entry.slot >= 0 and entry.slot < 36 and entry.count > 0:
      used[entry.slot] = true
  for i in 0 ..< 36:
    if not used[i] and i != excludeA and i != excludeB:
      return i
  -1

proc mainHandEmpty(view: ActorView): bool =
  ## Return true when the currently selected hotbar slot holds no item.
  for entry in view.inventory:
    if entry.slot == view.selectedSlot and entry.count > 0:
      return false
  true

proc ensureEmptyHand(view: ActorView, input: var ActorInput): bool =
  ## Ensure main hand is empty (required by Trading.reached). Returns true if already empty.
  if mainHandEmpty(view):
    return true
  let emptyHot = findEmptyHotbarSlot(view)
  if emptyHot >= 0:
    input.selectSlot = emptyHot.int8
    return false
  let emptyBack = findEmptyInvSlot(view)
  if emptyBack >= 9:
    input.swapFrom = emptyBack.int8
    input.swapTo = 0'i8
    input.selectSlot = 0'i8
    return false
  false

proc findPaymentSlot(view: ActorView, item: string, need: int, exclude = -1): tuple[slot, countBefore: int] =
  ## Find a single inventory slot carrying at least `need` of `item` (excluding `exclude`).
  for entry in view.inventory:
    if entry.slot != exclude and entry.item == item and entry.count >= need:
      return (entry.slot, entry.count)
  (-1, 0)

proc startTrading*(task: var BotTask, view: ActorView, wantItem = "", count = 1, recipient = "") =
  ## Start a survival villager trading task for `wantItem` (or any useful affordable trade).
  let clean = stripNs(wantItem)
  let label = if clean != "": clean else: "supplies"
  task = BotTask(
    kind: tkTradeVillager,
    status: &"looking for a villager to trade for {label}",
    startedTick: view.tick,
    deadlineTick: view.tick + 1800,
    targetItem: clean,
    targetCount: clamp(count, 1, 16),
    tradePhase: trResolvePrev,
    replyRecipient: recipient
  )

proc finishTrading(task: var BotTask, ok: bool, msg: string) =
  ## Complete the trading task with an honest outcome.
  task.finished = true
  task.ok = ok
  task.message = msg

proc pickNextVillager(task: var BotTask, view: ActorView): bool =
  ## Select the nearest unvisited eligible villager, or return false if none remain.
  for v in task.tradeVillagers:
    if v.id in task.tradeVisitedIds: continue
    task.tradeTarget = v
    task.tradeVisitedIds.add v.id
    task.nav = initNav(v.x, v.y, v.z, 2.3)
    task.status = &"walking to {v.profession} villager"
    task.tradePhase = trWalkVillager
    return true
  false

proc pickOfferFromList(task: var BotTask, view: ActorView, offers: JsonNode): bool =
  ## Choose an affordable, in-stock, non-custom offer matching `targetItem` (or useful supply).
  if offers == nil or offers.kind != JArray: return false
  var bestIdx = -1
  var bestScore = -1
  for row in offers:
    if row{"out_of_stock"}.getBool(true): continue
    let resNode = row{"result"}
    let costNode = row{"cost"}
    let costBNode = row{"cost_b"}
    if resNode == nil or costNode == nil or costBNode == nil: continue
    if resNode{"custom"}.getBool(false) or costNode{"custom"}.getBool(false) or costBNode{"custom"}.getBool(false):
      continue
    let resItem = stripNs(resNode{"item"}.getStr())
    if resItem == "" or resItem == "air": continue
    let costItem = stripNs(costNode{"item"}.getStr())
    let costCount = costNode{"count"}.getInt(0)
    let costBItem = stripNs(costBNode{"item"}.getStr())
    let costBCount = costBNode{"count"}.getInt(0)
    if costCount <= 0: continue
    let slotA = findPaymentSlot(view, costItem, costCount)
    if slotA.slot < 0: continue
    if costBCount > 0 and costBItem != "" and costBItem != "air":
      let slotB = findPaymentSlot(view, costBItem, costBCount, slotA.slot)
      if slotB.slot < 0: continue
    var score = 1
    if task.targetItem != "":
      if resItem == task.targetItem: score = 100
      elif task.targetItem in resItem or resItem in task.targetItem: score = 60
      else: continue
    else:
      if resItem in ["emerald", "bread", "iron_ingot", "book", "torch", "coal", "lantern", "apple", "arrow"]:
        score = 50
    if score > bestScore:
      bestScore = score
      bestIdx = row{"index"}.getInt(-1)
      task.tradeOfferJson = $row
  bestIdx >= 0

proc handleTradeReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for villager trading.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.tradePhase
  of trResolvePrev:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool():
        task.tradePrevOp = doc{"operation"}.getStr()
      else:
        finishTrading(task, false, doc{"error"}.getStr("previous trade needs reconciliation"))
        return
    except CatchableError:
      task.tradePrevOp = ""
    task.tradePhase = trCheckChests

  of trCheckChests:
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
    # Pull emeralds if short (for buying from villagers).
    var rem = 16 - view.countCarried("emerald")
    if rem > 0:
      for i in 0 ..< task.chests.len:
        if rem <= 0: break
        let avail = task.chests[i].items.getOrDefault("emerald")
        if avail > 0:
          let take = min(rem, avail)
          task.withdrawQueue.add (task.chests[i].pos, "emerald", take)
          task.chests[i].items["emerald"] = avail - take
          rem -= take
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.count} {w.item} for trading"
      task.tradePhase = trWalkChest
    else:
      task.tradePhase = trScanVillagers

  of trWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.tradePhase = trWalkChest
    else:
      task.tradePhase = trScanVillagers

  of trScanVillagers:
    task.tradeVillagers.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"villagers"} != nil and doc["villagers"].kind == JArray:
        for row in doc["villagers"]:
          if row{"baby"}.getBool(false) or row{"busy"}.getBool(false): continue
          task.tradeVillagers.add VillagerEntry(
            id: row{"id"}.getInt(),
            uuid: row{"uuid"}.getStr(),
            profession: row{"profession"}.getStr("villager"),
            x: row{"x"}.getFloat(),
            y: row{"y"}.getFloat(),
            z: row{"z"}.getFloat()
          )
    except CatchableError:
      discard
    task.tradeVillagers.sort(proc(a, b: VillagerEntry): int =
      cmp(dist2(view.x, view.z, a.x, a.z), dist2(view.x, view.z, b.x, b.z)))
    if not pickNextVillager(task, view):
      finishTrading(task, false, "I don't see an available adult villager nearby to trade with.")

  of trReadOffers:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and pickOfferFromList(task, view, doc{"offers"}):
        task.tradePhase = trExecuteTrade
        return
    except CatchableError:
      discard
    if not pickNextVillager(task, view):
      if task.tradeDone > 0:
        finishTrading(task, true, &"Completed {task.tradeDone} trade(s) ({task.tradeReceivedSummary}).")
      else:
        let want = if task.targetItem != "": task.targetItem.replace('_', ' ') else: "useful items"
        finishTrading(task, false, &"No reachable villager had an affordable in-stock trade for {want}.")

  of trExecuteTrade:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool():
        task.tradePrevOp = doc{"operation"}.getStr(task.tradePrevOp)
        inc task.tradeDone
        let rec = doc{"received"}
        if rec != nil:
          let item = stripNs(rec{"item"}.getStr())
          let cnt = rec{"count"}.getInt(1)
          task.tradeReceivedCount += cnt
          task.tradeReceivedSummary = &"{task.tradeReceivedCount} {item.replace('_', ' ')}"
        if task.tradeDone >= task.targetCount:
          finishTrading(task, true, &"Traded with the villager and received {task.tradeReceivedSummary}.")
        else:
          task.tradePhase = trReadOffers
        return
      else:
        let err = doc{"error"}.getStr("trade failed")
        if task.tradeDone > 0:
          finishTrading(task, true, &"Completed {task.tradeDone} trade(s) ({task.tradeReceivedSummary}) before stopping: {err}.")
        else:
          finishTrading(task, false, &"Villager trade failed: {err}.")
    except CatchableError:
      finishTrading(task, task.tradeDone > 0, "Could not parse villager trade result.")

  else:
    discard

proc stepTrading*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step the villager trading skill by one game tick.
  if view.tick >= task.deadlineTick:
    if task.tradeDone > 0:
      finishTrading(task, true, &"Completed {task.tradeDone} trade(s) ({task.tradeReceivedSummary}).")
    else:
      finishTrading(task, false, "Timed out trying to complete the villager trade.")
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.tradePhase
  of trResolvePrev:
    outQuery = some(BotQueryReq(kind: "villagerTradeResolve", payload: """{"latest":true}""", radius: 0))

  of trCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of trWalkChest:
    if task.withdrawQueue.len == 0:
      task.tradePhase = trScanVillagers
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.tradePhase = trWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len == 0: task.tradePhase = trScanVillagers

  of trWithdraw:
    if task.withdrawQueue.len == 0:
      task.tradePhase = trScanVillagers
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of trScanVillagers:
    outQuery = some(BotQueryReq(kind: "villagers", payload: "", radius: 32))

  of trWalkVillager:
    let v = task.tradeTarget
    let d = dist3(view.x, view.y, view.z, v.x, v.y, v.z)
    if d <= 2.6 or stepNav(view, task.nav, input, outQuery):
      task.tradePhase = trReadOffers
    elif task.nav.failed:
      if not pickNextVillager(task, view):
        finishTrading(task, false, "Could not reach a villager to trade with.")

  of trReadOffers:
    let v = task.tradeTarget
    aimAt(view, v.x, v.y + 1.4, v.z, input)
    if not ensureEmptyHand(view, input):
      return
    let req = %*{"id": v.id, "uuid": v.uuid}
    outQuery = some(BotQueryReq(kind: "villagerOffers", payload: $req, radius: 0))

  of trExecuteTrade:
    let v = task.tradeTarget
    aimAt(view, v.x, v.y + 1.4, v.z, input)
    if not ensureEmptyHand(view, input):
      return
    var offer: JsonNode
    try:
      offer = parseJson(task.tradeOfferJson)
    except CatchableError:
      task.tradePhase = trReadOffers
      return
    let cost = offer["cost"]
    let costB = offer["cost_b"]
    let res = offer["result"]
    let costAItem = stripNs(cost["item"].getStr())
    let costACount = cost["count"].getInt()
    let slotA = findPaymentSlot(view, costAItem, costACount)
    if slotA.slot < 0:
      finishTrading(task, task.tradeDone > 0, "Not enough payment items left for another trade.")
      return
    var sources = newJArray()
    sources.add %*{"slot": slotA.slot, "count_before": slotA.countBefore}
    var slotBIdx = -1
    let costBItem = stripNs(costB["item"].getStr())
    let costBCount = costB["count"].getInt(0)
    if costBCount > 0 and costBItem != "" and costBItem != "air":
      let slotB = findPaymentSlot(view, costBItem, costBCount, slotA.slot)
      if slotB.slot < 0:
        finishTrading(task, task.tradeDone > 0, "Missing second payment item for villager trade.")
        return
      slotBIdx = slotB.slot
      sources.add %*{"slot": slotB.slot, "count_before": slotB.countBefore}
    let outSlot = findEmptyInvSlot(view, slotA.slot, slotBIdx)
    if outSlot < 0:
      finishTrading(task, task.tradeDone > 0, "Inventory is full; need an empty slot to receive traded items.")
      return
    let op = &"trade-{view.tick}-{v.id}-{offer[\"index\"].getInt()}-{task.tradeDone}"
    let req = %*{
      "operation": op,
      "previous_operation": task.tradePrevOp,
      "id": v.id,
      "uuid": v.uuid,
      "offer": offer["index"].getInt(),
      "cost": cost,
      "cost_b": costB,
      "result": res,
      "output_slot": outSlot,
      "sources": sources
    }
    outQuery = some(BotQueryReq(kind: "villagerTrade", payload: $req, radius: 0))
