## Survival water navigation and boat travel skill in Nim (#24).
## Pulls a wooden boat from nearby chests if needed, places it on open water
## with `useHeld`, boards via `interactEntity`, steers smoothly across water
## toward the destination using vanilla boat controls (`boat.setInput`), and
## dismounts safely on the far shore via `dismount`.

import
  std/[algorithm, json, math, options, strformat, tables],
  ./[nav, types]

const
  BoatItems = ["oak_boat", "spruce_boat", "birch_boat", "jungle_boat", "acacia_boat", "dark_oak_boat", "mangrove_boat", "cherry_boat"]
  MaxChestRadius = 32.0

proc findCarriedBoat(view: ActorView): tuple[slot: int, item: string] =
  ## Return the slot and item name of a carried wooden boat, or (-1, "").
  for b in BoatItems:
    let s = view.findSlot(b)
    if s >= 0: return (s, b)
  (-1, "")

proc startSailBoat*(task: var BotTask, view: ActorView, destX, destZ: float64, recipient = "") =
  ## Navigate across water by boat toward (destX, destZ) and dismount safely on arrival.
  task = BotTask(
    kind: tkSailBoat,
    status: &"preparing boat travel to ({destX.int}, {destZ.int})",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    goalX: destX,
    goalY: view.y,
    goalZ: destZ,
    boatPhase: btCheckChests,
    boatEntityId: 0,
    boatSailTicks: 0,
    boatStallTicks: 0,
    boatLastX: view.x,
    boatLastZ: view.z,
    replyRecipient: recipient
  )

proc finishBoat(task: var BotTask, ok: bool, msg: string) =
  ## Finish the boat travel task with an honest outcome.
  task.finished = true
  task.ok = ok
  task.message = msg

proc handleBoatReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for boat water navigation.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.boatPhase
  of btCheckChests:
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
    if findCarriedBoat(view).slot < 0:
      for i in 0 ..< task.chests.len:
        for b in BoatItems:
          if task.chests[i].items.getOrDefault(b) > 0:
            task.withdrawQueue.add (task.chests[i].pos, b, 1)
            break
        if task.withdrawQueue.len > 0: break
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.item} from chest"
      task.boatPhase = btWalkChest
    else:
      task.boatPhase = btFindWater

  of btWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    task.boatPhase = btFindWater

  of btFindWater:
    var waterCells: seq[BlockPos]
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for b in doc["rows"]:
          waterCells.add (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
    except CatchableError:
      discard
    if waterCells.len == 0:
      # No water nearby—just walk overland to destination.
      task.nav = initNav(task.goalX, task.goalY, task.goalZ, 2.5)
      task.boatPhase = btWalkLand
      return
    # Pick the nearest water cell biased slightly toward the destination.
    let gx = task.goalX
    let gz = task.goalZ
    waterCells.sort(proc(a, b: BlockPos): int =
      let da = dist2(view.x, view.z, a.x.float64 + 0.5, a.z.float64 + 0.5) +
               0.25 * dist2(gx, gz, a.x.float64 + 0.5, a.z.float64 + 0.5)
      let db = dist2(view.x, view.z, b.x.float64 + 0.5, b.z.float64 + 0.5) +
               0.25 * dist2(gx, gz, b.x.float64 + 0.5, b.z.float64 + 0.5)
      cmp(da, db))
    # Keep up to 4 sorted shore cells so an unreachable bank retries the next one (#177).
    task.candidates.setLen(0)
    for i in 0 ..< min(4, waterCells.len):
      task.candidates.add waterCells[i]
    task.candidateIdx = 0
    task.fishWaterPos = task.candidates[0]
    let w = task.fishWaterPos
    task.nav = initNav(w.x.float64 + 0.5, w.y.float64 + 1.0, w.z.float64 + 0.5, 1.3)
    task.status = &"heading to water edge at ({w.x}, {w.y}, {w.z})"
    task.boatPhase = btWalkShore

  of btPlaceBoat:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let res = doc{"result"}.getStr()
    let err = doc{"error"}.getStr()
    task.status = &"placed boat ({res} {err})"
    task.boatPhase = btFindBoat

  of btFindBoat:
    var bestId = 0
    var bestD = 6.0
    try:
      let doc = parseJson(reply)
      if doc{"riding"}.getBool(false):
        task.boatSailTicks = 0
        task.boatStallTicks = 0
        task.boatLastX = view.x
        task.boatLastZ = view.z
        task.status = &"sailing boat toward ({task.goalX.int}, {task.goalZ.int})"
        task.boatPhase = btSail
        return
      if doc{"nearbyBoats"} != nil and doc["nearbyBoats"].kind == JArray:
        for b in doc["nearbyBoats"]:
          if b{"passengers"}.getInt(1) != 0: continue
          let d = b{"distance"}.getFloat(99.0)
          if d < bestD:
            bestD = d
            bestId = b{"id"}.getInt()
    except CatchableError:
      discard
    if bestId > 0:
      task.boatEntityId = bestId
      task.boatPhase = btBoardBoat
    elif task.placeRetries < 4 and findCarriedBoat(view).slot >= 0:
      inc task.placeRetries
      task.chopTicks = 0
      task.boatPhase = btPlaceBoat
    elif dist2(view.x, view.z, task.goalX, task.goalZ) <= 18.0:
      # Boat drifted out of boarding reach (e.g. after a water ambush); finish crossing cleanly to shore.
      task.nav = initNav(task.goalX, view.y, task.goalZ, 2.0)
      task.status = &"finishing crossing toward ({task.goalX.int}, {task.goalZ.int})"
      task.boatPhase = btWalkLand
    else:
      if findCarriedBoat(view).slot < 0 and bestId == 0:
        finishBoat(task, false, "No boat carried, in nearby chests, or waiting on the water — craft a wooden boat (5 planks at a crafting table) before sailing.")
      else:
        finishBoat(task, false, "Could not place or find a boat on the water (" & task.status & ").")

  of btBoardBoat:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and doc{"riding"}.getBool(false):
      task.boatSailTicks = 0
      task.boatStallTicks = 0
      task.boatLastX = view.x
      task.boatLastZ = view.z
      task.netherLastPollTick = view.tick
      task.status = &"sailing boat toward ({task.goalX.int}, {task.goalZ.int})"
      task.boatPhase = btSail
    elif task.placeRetries < 5:
      inc task.placeRetries
      task.boatPhase = btFindBoat
    else:
      finishBoat(task, false, "Could not board the boat.")

  of btSail:
    try:
      let doc = parseJson(reply)
      if not doc{"riding"}.getBool(false):
        # Already out of the boat.
        if dist2(view.x, view.z, task.goalX, task.goalZ) <= 5.0:
          finishBoat(task, true, &"Crossed the water and arrived near ({task.goalX.int}, {task.goalZ.int}).")
        else:
          task.nav = initNav(task.goalX, view.y, task.goalZ, 2.5)
          task.boatPhase = btWalkLand
    except CatchableError:
      discard

  of btDismount:
    let d = dist2(view.x, view.z, task.goalX, task.goalZ)
    if d <= 1.5:
      finishBoat(task, true, &"Sailed across the water and dismounted near ({view.x.int}, {view.z.int}).")
    else:
      task.nav = initNav(task.goalX, view.y, task.goalZ, 1.2)
      task.status = &"walking onto shore toward ({task.goalX.int}, {task.goalZ.int})"
      task.boatPhase = btWalkLand

  else:
    discard

proc stepBoat*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step the boat navigation skill by one game tick.
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    if task.boatPhase == btSail:
      task.boatPhase = btDismount
    else:
      let d = dist2(view.x, view.z, task.goalX, task.goalZ)
      finishBoat(task, d <= 5.0,
        if d <= 5.0: &"Arrived near ({task.goalX.int}, {task.goalZ.int}) by boat."
        else: "Timed out navigating across the water.")
    return

  case task.boatPhase
  of btCheckChests:
    if findCarriedBoat(view).slot >= 0:
      task.boatPhase = btFindWater
    else:
      outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of btWalkChest:
    if task.withdrawQueue.len == 0:
      task.boatPhase = btFindWater
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.boatPhase = btWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      task.boatPhase = btFindWater

  of btWithdraw:
    if task.withdrawQueue.len == 0:
      task.boatPhase = btFindWater
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of btFindWater:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "water", radius: 24))

  of btWalkShore:
    let w = task.fishWaterPos
    let d = dist2(view.x, view.z, w.x.float64 + 0.5, w.z.float64 + 0.5)
    if d <= 1.6 or view.inWater or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      if findCarriedBoat(view).slot >= 0:
        task.boatPhase = btPlaceBoat
      else:
        # Maybe an empty boat is already waiting on the water.
        task.boatPhase = btFindBoat
    elif task.nav.failed:
      # One steep bank is not fatal: try the next reachable water cell before giving up (#177).
      if task.candidateIdx + 1 < task.candidates.len:
        inc task.candidateIdx
        let w = task.candidates[task.candidateIdx]
        task.fishWaterPos = w
        task.nav = initNav(w.x.float64 + 0.5, w.y.float64 + 1.0, w.z.float64 + 0.5, 1.3)
        task.status = &"heading to water edge at ({w.x}, {w.y}, {w.z})"
      else:
        task.boatPhase = btFindBoat

  of btPlaceBoat:
    let carried = findCarriedBoat(view)
    if carried.slot < 0:
      task.boatPhase = btFindBoat
      return
    if carried.slot >= 9:
      input.swapFrom = carried.slot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    if view.selectedSlot != carried.slot:
      input.selectSlot = carried.slot.int8
      return
    # Aim slightly past the shoreline into open water so the POV ray hits water, not shore grass.
    let w = task.fishWaterPos
    let dirX = task.goalX - view.x
    let dirZ = task.goalZ - view.z
    let dirLen = max(1.0, hypot(dirX, dirZ))
    let aimX = w.x.float64 + 0.5 + (dirX / dirLen) * 1.2
    let aimZ = w.z.float64 + 0.5 + (dirZ / dirLen) * 1.2
    aimAt(view, aimX, w.y.float64 + 0.85, aimZ, input)
    inc task.chopTicks
    if task.chopTicks < 3:
      return
    let req = %*{"slot": carried.slot, "item": carried.item}
    outQuery = some(BotQueryReq(kind: "useHeld", payload: $req, radius: 0))

  of btFindBoat:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of btBoardBoat:
    let req = %*{"id": task.boatEntityId}
    outQuery = some(BotQueryReq(kind: "interactEntity", payload: $req, radius: 0))

  of btSail:
    inc task.boatSailTicks
    let dx = task.goalX - view.x
    let dz = task.goalZ - view.z
    let d = hypot(dx, dz)
    let targetYaw = radToDeg(arctan2(-dx, dz)).float32
    input.yaw = targetYaw
    input.pitch = 0'f32
    input.forward = 1.0'f32
    let moved = hypot(view.x - task.boatLastX, view.z - task.boatLastZ)
    if moved < 0.04:
      inc task.boatStallTicks
    else:
      task.boatStallTicks = 0
      task.boatLastX = view.x
      task.boatLastZ = view.z
    if d <= 2.8 or (task.boatSailTicks >= 20 and task.boatStallTicks >= 16):
      input.forward = 0'f32
      task.boatPhase = btDismount
      return
    if view.tick - task.netherLastPollTick >= 10:
      task.netherLastPollTick = view.tick
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of btDismount:
    outQuery = some(BotQueryReq(kind: "dismount", payload: "", radius: 0))

  of btWalkLand:
    if view.inWater: input.jump = true
    let d = dist2(view.x, view.z, task.goalX, task.goalZ)
    if d <= 1.2 or stepNav(view, task.nav, input, outQuery):
      finishBoat(task, true, &"Crossed the water and arrived at ({view.x.int}, {view.z.int}).")
    elif task.nav.failed:
      finishBoat(task, d <= 3.0, &"Dismounted on shore near ({view.x.int}, {view.z.int}).")
