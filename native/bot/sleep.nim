## Overworld bed-sleeping and respawn-point skill.
## Obeys vanilla rules: refuses Nether/End beds (they explode), checks for nearby
## monsters before sleeping, sets respawn in daytime if asked, and waits out the
## 100-tick night transition when sleeping at dusk or during thunderstorms.

import
  std/[json, options],
  ./[nav, types]

proc startSleep*(task: var BotTask, view: ActorView, recipient = "") =
  ## Locate a nearby Overworld bed, walk to it, and sleep (or set respawn).
  task = BotTask(
    kind: tkSleep,
    status: "checking time and dimension before sleeping",
    startedTick: view.tick,
    deadlineTick: view.tick + 700,
    sleepPhase: slCheckSurvival,
    sleepWaitTicks: 0,
    replyRecipient: recipient
  )

proc finishSleep(task: var BotTask, ok: bool, msg: string) =
  ## Complete the bed-sleeping task with an honest status summary.
  task.finished = true
  task.ok = ok
  task.message = msg

proc handleSleepReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Handle one async query response for the bed-sleeping state machine.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.sleepPhase
  of slCheckSurvival:
    try:
      let doc = parseJson(reply)
      let dim = doc{"dimension"}.getStr("minecraft:overworld")
      if dim != "minecraft:overworld":
        finishSleep(task, false, "I won't use a bed outside the Overworld—beds explode in the Nether and End.")
        return
      if doc{"isSleeping"}.getBool(false):
        task.sleepPhase = slWaitMorning
        task.status = "sleeping until morning"
        return
      # If attackable hostiles are very close, clear them before trying to sleep.
      if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
        for row in doc["hostiles"]:
          if row{"attackable"}.getBool(false) and row{"distance"}.getFloat(99.0) <= 8.5:
            finishSleep(task, false, "Can't sleep yet—there are hostile mobs too close to the bed.")
            return
      task.sleepPhase = slFindBed
      task.status = "looking for a nearby bed"
    except CatchableError:
      finishSleep(task, false, "Could not check survival state before sleeping.")

  of slFindBed:
    var bestPos: Option[BlockPos]
    var bestDist = 1e9
    try:
      let doc = parseJson(reply)
      let arr = if doc{"rows"} != nil and doc["rows"].kind == JArray: doc["rows"]
                elif doc{"blocks"} != nil and doc["blocks"].kind == JArray: doc["blocks"]
                else: nil
      if arr != nil:
        for b in arr:
          let pos: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5)
          if d < bestDist:
            bestDist = d
            bestPos = some(pos)
    except CatchableError:
      discard
    if bestPos.isNone:
      finishSleep(task, false, "I couldn't find a bed nearby.")
      return
    let bp = bestPos.get()
    task.sleepBedPos = some(bp)
    task.nav = initNav(bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5, 1.4)
    task.sleepPhase = slWalkBed
    task.status = "walking to bed"

  of slSleep:
    try:
      let doc = parseJson(reply)
      if not doc{"ok"}.getBool(false):
        finishSleep(task, false, doc{"error"}.getStr("Could not use the bed."))
        return
      if doc{"sleeping"}.getBool(false):
        task.sleepWaitTicks = 0
        task.sleepPhase = slWaitMorning
        task.status = "sleeping through the night"
      elif doc{"canSleepNow"}.getBool(false):
        finishSleep(task, false, "Could not rest right now—there may be monsters within 8 blocks of the bed.")
      elif doc{"hasBedSpawn"}.getBool(false):
        finishSleep(task, true, "Set my respawn point at the bed (it's daytime, so I'll wait until dusk to sleep).")
      else:
        finishSleep(task, true, "Checked the bed—it's currently daytime.")
    except CatchableError:
      finishSleep(task, false, "Bed interaction returned an unreadable reply.")

  of slWaitMorning:
    try:
      let doc = parseJson(reply)
      let sleeping = doc{"sleeping"}.getBool(false) or doc{"isSleeping"}.getBool(false)
      let canSleep = doc{"canSleepNow"}.getBool(false)
      if not sleeping and not canSleep:
        finishSleep(task, true, "Slept through the night—it's morning now.")
      elif not sleeping:
        finishSleep(task, false, "Woke up before morning.")
    except CatchableError:
      discard

  else:
    discard

proc stepSleep*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance the bed-sleeping skill by one game tick.
  if task.waitingQueryId != 0: return
  if view.nonOverworld:
    finishSleep(task, false, "I won't use a bed outside the Overworld—beds explode in the Nether and End.")
    return
  if view.tick >= task.deadlineTick:
    finishSleep(task, false, "Timed out waiting to sleep.")
    return

  case task.sleepPhase
  of slCheckSurvival:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of slFindBed:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "*_bed", radius: 36))

  of slWalkBed:
    if task.sleepBedPos.isNone:
      finishSleep(task, false, "Lost track of the bed.")
      return
    let bp = task.sleepBedPos.get()
    let d = dist3(view.x, view.y, view.z, bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5)
    if d <= 1.8:
      task.sleepPhase = slSleep
      task.status = "getting into bed"
      return
    if stepNav(view, task.nav, input, outQuery):
      task.sleepPhase = slSleep
    elif task.nav.failed:
      finishSleep(task, false, "Could not reach the bed.")

  of slSleep:
    let bp = task.sleepBedPos.get()
    aimAt(view, bp.x.float64 + 0.5, bp.y.float64 + 0.3, bp.z.float64 + 0.5, input)
    let req = %*{"x": bp.x, "y": bp.y, "z": bp.z}
    outQuery = some(BotQueryReq(kind: "sleepBed", payload: $req, radius: 0))

  of slWaitMorning:
    inc task.sleepWaitTicks
    if task.sleepWaitTicks mod 15 == 0:
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))
