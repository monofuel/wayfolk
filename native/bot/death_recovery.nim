## Survival post-death equipment recovery skill in Nim (#26).
## Reads the real recorded death location and dropped item summary from
## `Survival.inspect().lastDeath`, respects `keepInventory`, navigates back to
## the death spot in the same dimension, collects dropped gear with NBT intact,
## re-equips armor, clears the death marker, and reports honestly what was recovered.

import
  std/[json, math, options, strformat, tables],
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
    var bestD = 8.0
    for d in view.drops:
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      if dist < bestD:
        bestD = dist
        bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 45:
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
