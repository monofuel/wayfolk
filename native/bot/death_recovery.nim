## Survival post-death equipment recovery skill in Nim (#26).
## Reads the real recorded death location and dropped item summary from
## `Survival.inspect().lastDeath`, respects `keepInventory`, navigates back to
## the death spot in the same dimension, collects dropped gear with NBT intact,
## re-equips armor, clears the death marker, and reports honestly what was recovered.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

proc totalCarriedItems(view: ActorView): int =
  ## Sum total item count across all inventory slots.
  for entry in view.inventory:
    result += entry.count

proc startDeathRecovery*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start checking for a recent death and recovering dropped equipment.
  task = BotTask(
    kind: tkDeathRecovery,
    status: "checking recent death record",
    startedTick: view.tick,
    deadlineTick: view.tick + 1800,
    deathPhase: drInspect,
    deathStartInvCount: totalCarriedItems(view),
    deathDroppedCount: 0,
    deathRetries: 0,
    replyRecipient: recipient
  )

proc finishDeathRecovery(task: var BotTask, ok: bool, msg: string) =
  ## Complete death recovery with an honest outcome.
  task.finished = true
  task.ok = ok
  task.message = msg

proc handleDeathReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for post-death equipment recovery.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.deathPhase
  of drInspect:
    try:
      let doc = parseJson(reply)
      let curDim = doc{"dimension"}.getStr("minecraft:overworld")
      let ld = doc{"lastDeath"}
      if ld == nil or ld.kind != JObject:
        finishDeathRecovery(task, true, "No recent death record to recover from.")
        return
      let keepInv = ld{"keepInventory"}.getBool(false)
      let dropped = ld{"droppedCount"}.getInt(0)
      let deathDim = ld{"dimension"}.getStr(curDim)
      let dx = ld{"x"}.getFloat(view.x)
      let dy = ld{"y"}.getFloat(view.y)
      let dz = ld{"z"}.getFloat(view.z)
      task.deathPos = (floor(dx).int, floor(dy).int, floor(dz).int)
      task.deathDroppedCount = dropped
      task.deathStartInvCount = totalCarriedItems(view)
      if keepInv or dropped <= 0:
        task.deathSummary = "Respawned with inventory intact."
        task.deathPhase = drClear
        return
      if deathDim != curDim:
        task.deathSummary = &"Dropped {dropped} item(s) in {deathDim} at ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}); can't reach that dimension automatically."
        task.deathPhase = drClear
        return
      task.nav = initNav(dx, dy, dz, 1.5)
      task.status = &"returning to death site ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}) to recover {dropped} item(s)"
      task.deathPhase = drWalk
    except CatchableError:
      finishDeathRecovery(task, false, "Could not inspect death recovery state.")

  of drEquipArmor:
    let gained = max(0, totalCarriedItems(view) - task.deathStartInvCount)
    if gained > 0:
      task.deathSummary = &"Returned to ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}) and recovered {gained} dropped item(s)."
    else:
      task.deathSummary = &"Checked the death site at ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z}), but no dropped items remained to pick up."
    task.deathPhase = drClear

  of drClear:
    let msg = if task.deathSummary != "": task.deathSummary else: "Finished post-death recovery."
    finishDeathRecovery(task, true, msg)

  else:
    discard

proc stepDeathRecovery*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step post-death equipment recovery by one game tick.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    task.deathSummary = &"Timed out recovering dropped gear from ({task.deathPos.x}, {task.deathPos.y}, {task.deathPos.z})."
    task.deathPhase = drClear

  case task.deathPhase
  of drInspect:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of drWalk:
    let p = task.deathPos
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 1.8 or stepNav(view, task.nav, input, outQuery):
      task.pickupTicks = 0
      task.status = "sweeping dropped equipment"
      task.deathPhase = drSweep
    elif task.nav.failed:
      if task.deathRetries < 2:
        inc task.deathRetries
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 2.0)
      else:
        task.deathSummary = &"Could not reach the death site at ({p.x}, {p.y}, {p.z}) to recover dropped gear."
        task.deathPhase = drClear

  of drSweep:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestD = 12.0
    for d in view.drops:
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      if dist < bestD:
        bestD = dist
        bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 90:
      let d = bestDrop.get()
      aimAt(view, d.x, d.y, d.z, input)
      input.forward = 1.0'f32
      input.sprint = bestD > 2.5
      if view.blocked and view.onGround:
        input.jump = true
      return
    if task.pickupTicks < 10:
      return
    task.deathPhase = drEquipArmor

  of drEquipArmor:
    let req = %*{"action": "equipArmor", "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of drClear:
    outQuery = some(BotQueryReq(kind: "clearLastDeath", payload: "", radius: 0))

const
  SalvagePlaceOffsets = [
    (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1),
    (1, 0, 1), (-1, 0, 1), (1, 0, -1), (-1, 0, -1),
    (2, 0, 0), (-2, 0, 0), (0, 0, 2), (0, 0, -2),
    (1, 1, 0), (-1, 1, 0), (0, 1, 1), (0, 1, -1)
  ]

proc startSalvageDrops*(task: var BotTask, view: ActorView, recipient = "") =
  ## Sweep loose spilled items (e.g. from a creeper-destroyed chest) before 5-minute despawn and store them safely.
  var startInv = initTable[string, int]()
  for e in view.inventory:
    startInv[e.item] = startInv.getOrDefault(e.item) + e.count
  task = BotTask(
    kind: tkSalvageDrops,
    status: "sweeping up spilled items before they despawn",
    startedTick: view.tick,
    deadlineTick: view.tick + 1200,
    salvagePhase: svSweep,
    deathStartInvCount: totalCarriedItems(view),
    barterStartItems: startInv,
    pickupTicks: 0,
    placeRetries: 0,
    replyRecipient: recipient
  )

proc buildSalvageDepositList(task: var BotTask, view: ActorView) =
  ## Identify every item stack gained during the salvage sweep so we stash rescued loot cleanly.
  task.salvageItems.setLen(0)
  for e in view.inventory:
    let gained = view.countCarried(e.item) - task.barterStartItems.getOrDefault(e.item)
    if gained > 0 and e.item notin task.salvageItems:
      task.salvageItems.add e.item
  task.salvageCollected = max(0, totalCarriedItems(view) - task.deathStartInvCount)

proc handleSalvageReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process async query replies for spilled-loot salvage.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.salvagePhase
  of svFindChest:
    var best: Option[BlockPos]
    var bestScore = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let p: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5)
          if d > 36.0: continue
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
    else:
      task.finished = true
      task.ok = task.salvageCollected > 0
      task.message = if task.salvageCollected > 0:
        &"Rescued {task.salvageCollected} spilled item(s) before they could despawn—holding them safely since no chest is nearby."
      else:
        "Checked for spilled items—nothing left on the ground."

  of svPlaceChest:
    var ok = false
    try:
      ok = parseJson(reply){"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      task.targetChest = some(task.targetPos)
      task.placeRetries = 0
      task.salvagePhase = svDeposit
      task.status = &"storing {task.salvageCollected} rescued item(s) in replacement chest"
    else:
      inc task.placeRetries
      if task.placeRetries >= SalvagePlaceOffsets.len:
        task.finished = true
        task.ok = true
        task.message = &"Rescued {task.salvageCollected} spilled item(s)—holding them safely in inventory."

  of svDeposit:
    if task.salvageItems.len > 0:
      let curItem = task.salvageItems[0]
      let rem = view.countCarried(curItem) - task.barterStartItems.getOrDefault(curItem)
      var moved = 0
      try:
        moved = parseJson(reply){"moved"}.getInt(0)
      except CatchableError:
        discard
      if rem <= 0 or moved <= 0:
        task.salvageItems.delete(0)
    if task.salvageItems.len == 0:
      let cp = task.targetChest.get()
      task.finished = true
      task.ok = true
      task.message = &"Rescued {task.salvageCollected} spilled item(s) and stored them safely in the chest at ({cp.x}, {cp.y}, {cp.z})!"

  else:
    discard

proc stepSalvageDrops*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step spilled-item salvage by one game tick.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    buildSalvageDepositList(task, view)
    task.finished = true
    task.ok = task.salvageCollected > 0
    task.message = if task.salvageCollected > 0:
      &"Rescued {task.salvageCollected} spilled item(s) before timing out."
    else:
      "Finished checking for spilled items."
    return

  case task.salvagePhase
  of svSweep:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestD = 15.0
    for d in view.drops:
      if abs(d.y - view.y) > 3.5: continue
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      if dp in task.clearCells: continue
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      let bias = if isSalvageValuable(d.item): 0.0 else: 2.5
      if dist + bias < bestD:
        bestD = dist + bias
        bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 220:
      let d = bestDrop.get()
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      if dist <= 2.4 and abs(d.y - view.y) <= 1.2:
        aimAt(view, d.x, d.y, d.z, input)
        input.forward = 1.0'f32
        if (view.blocked or d.y > view.y + 0.4) and view.onGround:
          input.jump = true
        inc task.chopTicks
        if task.chopTicks > 30:
          task.clearCells.add dp
          task.chopTicks = 0
          task.nav.radius = 0
        return
      if dist2(task.nav.targetX, task.nav.targetZ, d.x, d.z) > 1.2 or task.nav.radius == 0:
        task.nav = initNav(d.x, d.y, d.z, 1.0)
        task.chopTicks = 0
      inc task.chopTicks
      if stepNav(view, task.nav, input, outQuery):
        task.nav.radius = 0
      elif task.nav.failed or task.chopTicks > 50:
        task.clearCells.add dp
        task.chopTicks = 0
        task.nav.radius = 0
      return
    if task.pickupTicks < 8:
      return
    buildSalvageDepositList(task, view)
    if task.salvageCollected <= 0:
      task.finished = true
      task.ok = true
      task.message = ""
      return
    task.salvagePhase = svFindChest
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
      task.salvagePhase = svDeposit
    elif task.nav.failed:
      if view.countCarried("chest") > 0:
        task.placeRetries = 0
        task.salvagePhase = svPlaceChest
      else:
        task.finished = true
        task.ok = true
        task.message = &"Rescued {task.salvageCollected} spilled item(s)—holding them safely in inventory."

  of svPlaceChest:
    if task.placeRetries >= SalvagePlaceOffsets.len:
      task.finished = true
      task.ok = true
      task.message = &"Rescued {task.salvageCollected} spilled item(s)—holding them safely in inventory."
      return
    let off = SalvagePlaceOffsets[task.placeRetries]
    let px = floor(view.x).int + off[0]
    let py = floor(view.y).int + off[1]
    let pz = floor(view.z).int + off[2]
    task.targetPos = (px, py, pz)
    aimAt(view, px.float64 + 0.5, py.float64 + 0.5, pz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": px, "y": py, "z": pz, "item": "chest"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of svDeposit:
    while task.salvageItems.len > 0:
      let item = task.salvageItems[0]
      let toDrop = view.countCarried(item) - task.barterStartItems.getOrDefault(item)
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
    let cp = task.targetChest.get()
    task.finished = true
    task.ok = true
    task.message = &"Rescued {task.salvageCollected} spilled item(s) and stored them safely in the chest at ({cp.x}, {cp.y}, {cp.z})!"
