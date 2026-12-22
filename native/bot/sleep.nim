## Overworld bed-sleeping and respawn-point skill.
## Obeys vanilla rules: refuses Nether/End beds (they explode), checks for nearby
## monsters before sleeping, sets respawn in daytime if asked, and waits out the
## 100-tick night transition when sleeping at dusk or during thunderstorms.

import
  std/[algorithm, json, math, options, strformat],
  ./[dusk_shelter, mine_routes, nav, types]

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
      # Only vanilla's check at the actual bed determines whether rest is blocked.
      task.sleepPhase = slFindBed
      task.status = "looking for a nearby bed"
    except CatchableError:
      finishSleep(task, false, "Could not check survival state before sleeping.")

  of slFindBed:
    var beds: seq[tuple[pos: BlockPos, d: float]]
    try:
      let doc = parseJson(reply)
      let arr = if doc{"rows"} != nil and doc["rows"].kind == JArray: doc["rows"]
                elif doc{"blocks"} != nil and doc["blocks"].kind == JArray: doc["blocks"]
                else: nil
      if arr != nil:
        for b in arr:
          let pos: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5)
          beds.add (pos, d)
    except CatchableError:
      discard
    if beds.len == 0:
      # No bed reachable: offer a field hidey-hole when open surface ground and a
      # cap block are available (#148 Part B). Never dig in the Nether/End or deep caves.
      let capItem = shelterCapItem(view)
      if (not view.nonOverworld) and view.y >= ShelterGroundY and capItem != "":
        task.shelterOrigin = some((floor(view.x).int, floor(view.y).int, floor(view.z).int))
        task.shelterDepth = 0
        task.sleepPhase = slShelterSurvey
        task.status = "checking ground for emergency night shelter"
        # A full night of sheltering must not hit the normal 700-tick sleep deadline.
        task.deadlineTick = view.tick + 24000
      else:
        finishSleep(task, false, "I couldn't find a bed nearby.")
      return
    beds.sort(proc(a, b: tuple[pos: BlockPos, d: float]): int = result = cmp(a.d, b.d))
    task.sleepBedCandidates = @[]
    for bed in beds:
      task.sleepBedCandidates.add bed.pos
    let bp = beds[0].pos
    task.sleepBedPos = some(bp)
    let dx = bp.x.float64 + 0.5 - view.x
    let dz = bp.z.float64 + 0.5 - view.z
    let d = hypot(dx, dz)
    if d > 24.0:
      let s = 20.0 / d
      task.nav = initNav(view.x + dx * s, -999.0, view.z + dz * s, 2.5)
    else:
      # Walk within 1.2 blocks of the detected bed half so we are always <= 3.0 blocks from the bed HEAD.
      task.nav = initNav(bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5, 1.2)
    task.sleepPhase = slWalkBed
    task.status = "walking to bed"

  of slCheckDoor:
    task.sleepDoorPos = none(BlockPos)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"found"}.getBool() and doc{"hasDoor"}.getBool() and doc{"open"}.getBool(false):
        let dObj = doc["door"]
        let dp: BlockPos = (dObj{"x"}.getInt(), dObj{"y"}.getInt(), dObj{"z"}.getInt())
        if dist3(view.x, view.y + EyeHeight, view.z, dp.x.float64 + 0.5, dp.y.float64 + 0.5, dp.z.float64 + 0.5) <= 4.5:
          task.sleepDoorPos = some(dp)
          task.sleepPhase = slCloseDoor
          task.status = "closing open door before sleeping"
          return
    except CatchableError:
      discard
    task.sleepPhase = slSleep
    task.status = "getting into bed"

  of slCloseDoor:
    task.sleepDoorPos = none(BlockPos)
    task.sleepPhase = slSleep
    task.status = "getting into bed"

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
      elif doc{"monstersNearby"}.getBool(false):
        task.sleepBlocked = true
        finishSleep(task, false, "Nearby monsters kept the bed unsafe for sleeping.")
      elif doc{"canSleepNow"}.getBool(false):
        # A freshly slain mob still blocks vanilla startSleepInBed during its 20-tick death
        # animation even after isAlive() flips false; wait briefly and retry up to twice.
        if task.sleepWaitTicks < 50:
          inc task.sleepWaitTicks
          task.status = "waiting for bed to clear before retrying sleep"
        else:
          finishSleep(task, false, "The bed could not be used to sleep right now.")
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

  of slShelterSurvey:
    if kind == "region" and task.shelterOrigin.isSome:
      if canDigFieldShelter(parseRegionMap(reply), task.shelterOrigin.get(), task.mineHull):
        task.sleepPhase = slShelterDig
        task.shelterDepth = 0
        task.status = "digging an emergency night shelter"
      else:
        finishSleep(task, false, "I couldn't find a bed or safe shelter ground nearby.")

  of slShelterCap:
    if kind == "interact":
      task.sleepPhase = slShelterWaitDawn
      task.sleepWaitTicks = 0
      task.status = "sheltered in a field hidey-hole until dawn"

  of slShelterWaitDawn:
    if kind == "survival":
      try:
        let doc = parseJson(reply)
        if not doc{"canSleepNow"}.getBool(false):
          task.sleepPhase = slShelterUncap
          task.status = "dawn has arrived—opening the shelter cap"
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
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "*_bed", radius: 48))

  of slWalkBed:
    if task.sleepBedPos.isNone:
      finishSleep(task, false, "Lost track of the bed.")
      return
    let bp = task.sleepBedPos.get()
    let d = dist3(view.x, view.y, view.z, bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5)
    # Vanilla startSleepInBed requires <= 3 blocks from the bed HEAD; bp may be the FOOT (1 block away).
    if d <= 1.6:
      task.sleepPhase = slCheckDoor
      task.status = "checking shelter door before sleeping"
      return
    if stepNav(view, task.nav, input, outQuery):
      let d2 = dist3(view.x, view.y, view.z, bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5)
      if d2 <= 2.2:
        task.sleepPhase = slCheckDoor
      else:
        let dx = bp.x.float64 + 0.5 - view.x
        let dz = bp.z.float64 + 0.5 - view.z
        let hd = hypot(dx, dz)
        if hd > 24.0:
          let s = 20.0 / hd
          task.nav = initNav(view.x + dx * s, -999.0, view.z + dz * s, 2.5)
        else:
          task.nav = initNav(bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5, 1.0)
    elif task.nav.failed:
      if d <= 2.2:
        task.sleepPhase = slCheckDoor
      else:
        # Multi-bed fallback: skip the unreachable bed and try the next candidate (#135).
        var failIdx = -1
        for i, cand in task.sleepBedCandidates:
          if cand == bp:
            failIdx = i
            break
        if failIdx >= 0:
          task.sleepBedCandidates.delete(failIdx)
        if task.sleepBedCandidates.len > 0:
          let nb = task.sleepBedCandidates[0]
          task.sleepBedPos = some(nb)
          task.nav = initNav(nb.x.float64 + 0.5, nb.y.float64, nb.z.float64 + 0.5, 1.2)
          task.status = "trying another bed"
        else:
          finishSleep(task, false, "Could not reach the bed.")

  of slCheckDoor:
    if task.sleepBedPos.isSome:
      let bp = task.sleepBedPos.get()
      if dist3(view.x, view.y, view.z, bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5) > 1.9:
        task.nav = initNav(bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5, 1.2)
        task.sleepPhase = slWalkBed
        task.status = "returning to bed"
        return
    outQuery = some(BotQueryReq(kind: "findShelter", payload: "", radius: 6))

  of slCloseDoor:
    if task.sleepDoorPos.isNone:
      task.sleepPhase = slSleep
      return
    let dp = task.sleepDoorPos.get()
    aimAt(view, dp.x.float64 + 0.5, dp.y.float64 + 0.5, dp.z.float64 + 0.5, input)
    let req = %*{"action": "closeDoor", "x": dp.x, "y": dp.y, "z": dp.z}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of slSleep:
    if task.sleepBedPos.isNone:
      finishSleep(task, false, "Lost track of the bed.")
      return
    if task.sleepWaitTicks > 0 and (task.sleepWaitTicks mod 25) != 0:
      inc task.sleepWaitTicks
      return
    let bp = task.sleepBedPos.get()
    # Combat suspend/resume can pull the bot outside the house; walk back beside the bed before sleeping.
    if dist3(view.x, view.y, view.z, bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5) > 1.9:
      task.nav = initNav(bp.x.float64 + 0.5, bp.y.float64, bp.z.float64 + 0.5, 1.2)
      task.sleepPhase = slWalkBed
      task.status = "returning to bed"
      return
    aimAt(view, bp.x.float64 + 0.5, bp.y.float64 + 0.3, bp.z.float64 + 0.5, input)
    let req = %*{"x": bp.x, "y": bp.y, "z": bp.z}
    outQuery = some(BotQueryReq(kind: "sleepBed", payload: $req, radius: 0))

  of slWaitMorning:
    inc task.sleepWaitTicks
    if task.sleepWaitTicks mod 15 == 0:
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of slShelterSurvey:
    if task.shelterOrigin.isNone:
      finishSleep(task, false, "Lost track of the shelter site.")
      return
    let o = task.shelterOrigin.get()
    let box = &"{o.x - 1},{o.y - 3},{o.z - 1},{o.x + 1},{o.y + 1},{o.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of slShelterDig:
    if task.shelterOrigin.isNone:
      finishSleep(task, false, "Lost track of the shelter site.")
      return
    let o = task.shelterOrigin.get()
    let py = o.y - 1 - task.shelterDepth
    aimAt(view, o.x.float64 + 0.5, py.float64 + 0.5, o.z.float64 + 0.5, input)
    input.mine = true
    if view.hasLook and view.look == (o.x, py, o.z) and isAirLike(view.lookBlock):
      inc task.shelterDepth
      if task.shelterDepth >= 3:
        task.sleepPhase = slShelterCap
        task.status = "capping the shelter hole"
      else:
        task.status = &"digging deeper into the shelter ({task.shelterDepth}/3)"

  of slShelterCap:
    if task.shelterOrigin.isNone:
      finishSleep(task, false, "Lost track of the shelter site.")
      return
    let item = shelterCapItem(view)
    if item == "":
      finishSleep(task, false, "Lost my cap block before sealing the shelter.")
      return
    let o = task.shelterOrigin.get()
    aimAt(view, o.x.float64 + 0.5, (o.y - 1).float64 + 0.5, o.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": o.x, "y": o.y - 1, "z": o.z, "item": item}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of slShelterWaitDawn:
    inc task.sleepWaitTicks
    if task.sleepWaitTicks mod 20 == 0:
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of slShelterUncap:
    if task.shelterOrigin.isNone:
      finishSleep(task, false, "Lost track of the shelter site.")
      return
    let o = task.shelterOrigin.get()
    aimAt(view, o.x.float64 + 0.5, (o.y - 1).float64 + 0.5, o.z.float64 + 0.5, input)
    input.mine = true
    if view.hasLook and view.look == (o.x, o.y - 1, o.z) and isAirLike(view.lookBlock):
      finishSleep(task, true, "Sheltered safely in a field hidey-hole until dawn.")
