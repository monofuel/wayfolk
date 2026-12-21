## Fire extinguishing, lava-flow safety, and base dark-spot lighting reflexes.

import
  std/[json, math, options, strformat, strutils],
  ./[nav, types]

const
  SafetyFoods = [
    "enchanted_golden_apple", "golden_apple", "golden_carrot", "cooked_beef", "cooked_porkchop",
    "cooked_mutton", "cooked_salmon", "cooked_cod", "cooked_chicken", "cooked_rabbit",
    "baked_potato", "bread", "pumpkin_pie"
  ]
  ExtinguishTimeoutTicks = 240
  LightBaseTimeoutTicks = 1200

proc hasSafetyFood*(view: ActorView): bool =
  ## Return true when carrying any safe edible food item.
  for f in SafetyFoods:
    if view.findSlot(f) >= 0: return true
  false

proc startExtinguish*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start the emergency fire-extinguishing and burn-survival reflex.
  let initPhase =
    if (not view.nonOverworld) and view.hasNearWater: exJumpWater
    else: exPoll
  task = BotTask(
    kind: tkExtinguish,
    status: "extinguishing fire",
    startedTick: view.tick,
    deadlineTick: view.tick + ExtinguishTimeoutTicks,
    extPhase: initPhase,
    extWaitTicks: 0,
    extDidEat: false,
    replyRecipient: recipient
  )

proc finishExtinguish(task: var BotTask, ok: bool, msg: string) =
  ## Complete the fire-extinguishing task cleanly.
  task.finished = true
  task.ok = ok
  task.message = msg

proc handleExtinguishReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Handle async host replies for fire extinguishing.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.extPhase
  of exEatFood:
    task.extDidEat = true
    task.extPhase = exPoll

  of exThrowPearl:
    task.extDidPearl = true
    task.extPhase = exPoll

  of exDrinkFireRes:
    finishExtinguish(task, true, "Drank Fire Resistance to survive fire.")

  of exPourBucket:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and doc{"placed"}.getBool():
      task.extWaterPlaced = some((doc{"x"}.getInt(), doc{"y"}.getInt(), doc{"z"}.getInt()))
      task.extWaitTicks = 0
      task.extPhase = exScoopBucket
    else:
      task.extPhase = exFindWater

  of exScoopBucket:
    task.extWaterPlaced = none(BlockPos)
    finishExtinguish(task, true, "Extinguished fire with water bucket and scooped it back up.")

  of exFindWater:
    task.extWaterTarget = none(BlockPos)
    var bestD = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5)
          if d < bestD:
            bestD = d
            task.extWaterTarget = some(p)
    except CatchableError:
      discard
    if task.extWaterTarget.isSome:
      let wp = task.extWaterTarget.get()
      task.nav = initNav(wp.x.float64 + 0.5, wp.y.float64, wp.z.float64 + 0.5, 1.2)
      task.status = "running to water to extinguish fire"
      task.extPhase = exWalkWater
    else:
      # No water within 14 blocks; eat if hurt and wait out the burn safely away from lava.
      if not task.extDidEat and hasSafetyFood(view):
        task.eatPrefer = if view.health <= 12.0'f32: "golden_apple" else: ""
        task.extPhase = exEatFood
      else:
        finishExtinguish(task, true, "Moved clear of fire and waited for flames to die down.")

  of exPoll:
    var onFire = false
    var fireRes = false
    var hasFireRes = false
    var hp = view.health.float64
    var food = 20
    try:
      let doc = parseJson(reply)
      onFire = doc{"onFire"}.getBool(false)
      fireRes = doc{"fireResistant"}.getBool(false)
      hasFireRes = doc{"hasFireResPotion"}.getBool(false)
      hp = doc{"health"}.getFloat(hp)
      food = doc{"food"}.getInt(20)
    except CatchableError:
      discard

    if (not onFire and not view.inFire and not view.inLava) or fireRes:
      if task.extWaterPlaced.isSome:
        task.extPhase = exScoopBucket
      else:
        finishExtinguish(task, true, "Fire extinguished.")
      return

    # Keep health up while burning by eating food or an emergency golden apple.
    if not task.extDidEat and ((hp <= 12.0 and (view.findSlot("golden_apple") >= 0 or view.findSlot("enchanted_golden_apple") >= 0)) or
        ((hp < 18.0 or food <= 16) and hasSafetyFood(view))):
      task.eatPrefer = if hp <= 12.0: "golden_apple" else: ""
      task.status = "eating food to out-heal fire damage"
      task.extPhase = exEatFood
      return

    if view.nonOverworld:
      if hasFireRes:
        task.status = "drinking Fire Resistance potion"
        task.extPhase = exDrinkFireRes
      else:
        finishExtinguish(task, true, "Escaped fire/lava in the Nether.")
      return

    if view.findSlot("water_bucket") >= 0:
      task.status = "pouring water bucket at feet to extinguish fire"
      task.extPhase = exPourBucket
    elif view.hasNearWater:
      task.status = "jumping into nearby water to extinguish fire"
      task.extPhase = exJumpWater
    else:
      task.extPhase = exFindWater

  else:
    discard

proc stepExtinguish*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step the emergency fire-extinguishing reflex by one tick.
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    finishExtinguish(task, true, "Fire survival reflex finished.")
    return

  # Always flee out of active lava or fire blocks first (or Ender Pearl to safe solid ground if cornered in lava!).
  if view.inLava and (not task.extDidPearl) and view.health > 6.5'f32 and view.findSlot("ender_pearl") >= 0 and
      (view.safeDirMask == 0'u8 or view.blocked or view.health <= 13.0'f32):
    task.status = "throwing Ender Pearl out of lava onto safe ground"
    task.extPhase = exThrowPearl
    outQuery = some(BotQueryReq(kind: "throwEnderPearl", payload: "{}", radius: 0))
    return
  if view.inLava or view.inFire:
    let fx = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelX else: 1.0
    let fz = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelZ else: 0.0
    input.yaw = radToDeg(arctan2(-fx, fz)).float32
    input.forward = 1.0'f32
    input.sprint = true
    input.jump = true
    return

  case task.extPhase
  of exPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of exThrowPearl:
    outQuery = some(BotQueryReq(kind: "throwEnderPearl", payload: "{}", radius: 0))

  of exEatFood:
    let req = if task.eatPrefer != "": %*{"prefer": task.eatPrefer} else: %*{}
    outQuery = some(BotQueryReq(kind: "eatFood", payload: $req, radius: 0))

  of exDrinkFireRes:
    outQuery = some(BotQueryReq(kind: "drinkPotion", payload: $(%*{"effect": "fire_resistance"}), radius: 0))

  of exJumpWater:
    if view.inWater:
      input.jump = true
      finishExtinguish(task, true, "Jumped into water and extinguished fire.")
      return
    if not view.hasNearWater:
      task.extPhase = exPoll
      return
    let wx = floor(view.x) + view.nearWaterDx + 0.5
    let wz = floor(view.z) + view.nearWaterDz + 0.5
    let dx = wx - view.x
    let dz = wz - view.z
    let d = hypot(dx, dz)
    if d > 0.25:
      input.yaw = radToDeg(arctan2(-dx, dz)).float32
      input.pitch = 0.0'f32
      input.forward = 1.0'f32
      input.sprint = d > 1.2
      if view.blocked and view.onGround:
        input.jump = true

  of exPourBucket:
    input.pitch = 85.0'f32
    outQuery = some(BotQueryReq(kind: "useWaterBucket", payload: $(%*{"mode": "place"}), radius: 0))

  of exScoopBucket:
    inc task.extWaitTicks
    if task.extWaitTicks < 4 or (view.inFire and task.extWaitTicks < 12):
      return
    if task.extWaterPlaced.isNone:
      finishExtinguish(task, true, "Extinguished fire with water bucket.")
      return
    let wp = task.extWaterPlaced.get()
    aimAt(view, wp.x.float64 + 0.5, wp.y.float64 + 0.2, wp.z.float64 + 0.5, input)
    let req = %*{"mode": "scoop", "x": wp.x, "y": wp.y, "z": wp.z}
    outQuery = some(BotQueryReq(kind: "useWaterBucket", payload: $req, radius: 0))

  of exFindWater:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "water", radius: 14))

  of exWalkWater:
    if view.inWater:
      input.jump = true
      finishExtinguish(task, true, "Reached water and extinguished fire.")
      return
    if task.extWaterTarget.isNone:
      finishExtinguish(task, true, "No water reachable.")
      return
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      finishExtinguish(task, view.inWater, if view.inWater: "Extinguished fire in water." else: "Could not reach water.")

proc startLightBase*(task: var BotTask, view: ActorView, radius = 12, recipient = "") =
  ## Scan nearby base tiles with blockLight == 0 and light dark spots with carried torches.
  task = BotTask(
    kind: tkLightBase,
    status: "auditing dark spots around base",
    startedTick: view.tick,
    deadlineTick: view.tick + LightBaseTimeoutTicks,
    lightPhase: lbScan,
    lightRadius: clamp(radius, 4, 20),
    lightIdx: 0,
    lightPlaced: 0,
    lightOpenDoors: 0,
    replyRecipient: recipient
  )

proc finishLightBase(task: var BotTask, ok: bool, msg: string) =
  ## Finish base lighting audit cleanly.
  task.finished = true
  task.ok = ok
  task.message = msg

proc finishLightBaseSummary(task: var BotTask) =
  ## Only confirmed placements and closed leaves count toward the survey.
  let
    dark = task.lightSpots.len
    doors = task.lightDoors.len
    gates = task.lightGates.len
  if task.lightPhase in {lbScan, lbScanGates} and task.lightIdx == 0 and dark == 0 and doors == 0 and gates == 0:
    finishLightBase(task, true, &"No dark tiles or unattended doors found within {task.lightRadius} blocks.")
    return
  let done = task.lightPlaced == dark and task.lightClosedDoors == doors and task.lightClosedGates == gates
  var msg = &"Verified {task.lightPlaced}/{dark} torch placements and {task.lightClosedDoors}/{doors} door closures."
  if gates > 0:
    msg.add &" Secured {task.lightClosedGates}/{gates} fence gate(s)."
  if not done:
    if task.lightPlaced < dark:
      let p = task.lightSpots[min(task.lightIdx,dark-1)]
      msg.add &" Last lighting target {p.x},{p.y},{p.z}."
    msg.add " " & task.status
  finishLightBase(task, done, msg)

proc advanceLightGates(task: var BotTask, view: ActorView) =
  ## Walk to the next nearby fence gate to verify it is shut, or finish the audit cleanly.
  if task.lightGateIdx < task.lightGates.len:
    let gp = task.lightGates[task.lightGateIdx].pos
    task.nav = initNav(gp.x.float64 + 0.5, gp.y.float64, gp.z.float64 + 0.5, 2.2)
    task.chopTicks = 0
    task.status = &"securing fence gate {task.lightGateIdx + 1}/{task.lightGates.len}"
    task.lightPhase = lbWalkGate
  else:
    finishLightBaseSummary(task)

proc advanceLightDoors(task: var BotTask, view: ActorView) =
  ## Walk to the next open wooden base door to close it, then secure nearby fence gates.
  if task.lightDoorIdx < task.lightDoors.len:
    let dp = task.lightDoors[task.lightDoorIdx]
    task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 2.8)
    task.status = &"closing open base door {task.lightDoorIdx + 1}/{task.lightDoors.len}"
    task.lightPhase = lbWalkDoor
  else:
    advanceLightGates(task, view)

proc handleLightBaseReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Handle async host replies for base dark-spot lighting and open-door closing.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.lightPhase
  of lbScan:
    task.lightSpots.setLen(0)
    task.lightDoors.setLen(0)
    task.lightGates.setLen(0)
    task.lightIdx = 0
    task.lightDoorIdx = 0
    task.lightGateIdx = 0
    task.lightClosedGates = 0
    try:
      let doc = parseJson(reply)
      if not doc{"ok"}.getBool() or doc{"spots"}.isNil or doc["spots"].kind != JArray or
          doc{"openDoorPositions"}.isNil or doc["openDoorPositions"].kind != JArray:
        finishLightBase(task, false, "Base light survey unavailable.")
        return
      task.lightOpenDoors = doc{"openDoors"}.getInt(0)
      for row in doc["spots"]:
        task.lightSpots.add (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
      for row in doc["openDoorPositions"]:
        task.lightDoors.add (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
    except CatchableError:
      finishLightBase(task, false, "Invalid base light survey.")
      return
    task.lightPhase = lbScanGates

  of lbScanGates:
    if kind == "region" and reply.len > 0 and not reply.startsWith("error:"):
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4 and parts[3].endsWith("_fence_gate"):
          try:
            task.lightGates.add ((parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2])), parts[3])
          except ValueError:
            discard
    if task.lightSpots.len > 0 and view.countCarried("torch") > 0:
      let sp = task.lightSpots[0]
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 3.2)
      task.status = &"lighting dark spot 1/{task.lightSpots.len}"
      task.lightPhase = lbWalk
      return
    if task.lightSpots.len > 0: task.status = "No torches carried."
    if task.lightDoors.len > 0 or task.lightGates.len > 0:
      advanceLightDoors(task, view)
      return
    finishLightBaseSummary(task)

  of lbPlace, lbReadLight:
    if task.lightPhase == lbPlace:
      let doc = (try: parseJson(reply) except CatchableError: newJObject())
      if doc{"ok"}.getBool() and doc{"block"}.getStr() in ["torch","wall_torch"]:
        task.lightPhase = lbReadLight
        return
      task.status = "Torch placement failed."
    else:
      let p = task.lightSpots[task.lightIdx]
      if reply == &"{p.x},{p.y},{p.z},14": inc task.lightPlaced
      else: task.status = "Could not verify block light."
    inc task.lightIdx
    if task.lightIdx >= task.lightSpots.len or view.countCarried("torch") <= 0:
      advanceLightDoors(task, view)
      return
    let sp = task.lightSpots[task.lightIdx]
    task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 3.2)
    task.status = &"lighting dark spot {task.lightIdx + 1}/{task.lightSpots.len}"
    task.lightPhase = lbWalk

  of lbCloseDoor:
    if verifiedClosed(reply):
      inc task.lightClosedDoors
    inc task.lightDoorIdx
    advanceLightDoors(task, view)

  of lbCloseGate:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.lightClosedGates
    inc task.lightGateIdx
    advanceLightGates(task, view)

  else:
    discard

proc stepLightBase*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance the base dark-spot lighting and open-door security audit by one tick.
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    finishLightBase(task, false, "Base audit timed out. " & task.status)
    return

  case task.lightPhase
  of lbScan:
    outQuery = some(BotQueryReq(kind: "findDarkSpots", payload: "", radius: task.lightRadius.int32))

  of lbScanGates:
    let
      bx = floor(view.x).int
      by = floor(view.y).int
      bz = floor(view.z).int
      r = min(task.lightRadius, 7)
    outQuery = some(BotQueryReq(kind: "region",
      payload: &"{bx - r},{by - 2},{bz - r},{bx + r},{by + 2},{bz + r}"))

  of lbWalk:
    if task.lightIdx >= task.lightSpots.len or view.countCarried("torch") <= 0:
      advanceLightDoors(task, view)
      return
    let sp = task.lightSpots[task.lightIdx]
    let d = dist3(view.x, view.y + EyeHeight, view.z, sp.x.float64 + 0.5, sp.y.float64 + 0.5, sp.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.lightPhase = lbPlace
    elif task.nav.failed:
      task.status = "Could not reach the dark tile."
      inc task.lightIdx
      if task.lightIdx >= task.lightSpots.len:
        advanceLightDoors(task, view)
      else:
        let nextSp = task.lightSpots[task.lightIdx]
        task.nav = initNav(nextSp.x.float64 + 0.5, nextSp.y.float64, nextSp.z.float64 + 0.5, 3.2)

  of lbPlace:
    if task.lightIdx >= task.lightSpots.len or view.countCarried("torch") <= 0:
      advanceLightDoors(task, view)
      return
    let sp = task.lightSpots[task.lightIdx]
    aimAt(view, sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": sp.x, "y": sp.y, "z": sp.z, "item": "torch"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of lbReadLight:
    let p = task.lightSpots[task.lightIdx]
    outQuery = some(BotQueryReq(kind:"blockLightRegion", payload: &"{p.x},{p.y},{p.z},{p.x},{p.y},{p.z}"))

  of lbWalkDoor:
    if task.lightDoorIdx >= task.lightDoors.len:
      finishLightBaseSummary(task)
      return
    let dp = task.lightDoors[task.lightDoorIdx]
    let d = dist3(view.x, view.y + EyeHeight, view.z, dp.x.float64 + 0.5, dp.y.float64 + 0.5, dp.z.float64 + 0.5)
    if d <= 3.6 or stepNav(view, task.nav, input, outQuery):
      task.lightPhase = lbCloseDoor
    elif task.nav.failed:
      inc task.lightDoorIdx
      advanceLightDoors(task, view)

  of lbCloseDoor:
    if task.lightDoorIdx >= task.lightDoors.len:
      advanceLightGates(task, view)
      return
    if not view.requestCloseDoor(task.lightDoors[task.lightDoorIdx], input, outQuery):
      inc task.lightDoorIdx
      advanceLightDoors(task, view)

  of lbWalkGate:
    if task.lightGateIdx >= task.lightGates.len:
      finishLightBaseSummary(task)
      return
    let gp = task.lightGates[task.lightGateIdx].pos
    let d = dist3(view.x, view.y + EyeHeight, view.z, gp.x.float64 + 0.5, gp.y.float64 + 0.5, gp.z.float64 + 0.5)
    if d <= 2.6 or stepNav(view, task.nav, input, outQuery):
      aimAt(view, gp.x.float64 + 0.5, gp.y.float64 + 0.5, gp.z.float64 + 0.5, input)
      task.chopTicks = 0
      task.lightPhase = lbCloseGate
    elif task.nav.failed:
      inc task.lightGateIdx
      advanceLightGates(task, view)

  of lbCloseGate:
    if task.lightGateIdx >= task.lightGates.len:
      finishLightBaseSummary(task)
      return
    let g = task.lightGates[task.lightGateIdx]
    aimAt(view, g.pos.x.float64 + 0.5, g.pos.y.float64 + 0.5, g.pos.z.float64 + 0.5, input)
    # Wait for the host look ray to lock onto this exact gate panel before sending setGate,
    # preventing 1-tick stale raycasts from toggling adjacent panels on 3-wide road gates (#88).
    if (not view.hasLook or view.look != g.pos) and task.chopTicks < 5:
      inc task.chopTicks
      return
    let req = %*{"action": "setGate", "x": g.pos.x, "y": g.pos.y, "z": g.pos.z,
      "open": false, "block": g.name}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

proc isNaturalPitBlock(name: string): bool =
  ## Natural terrain blocks safe to carve when escaping a pit or ravine (never player buildings).
  name in [
    "dirt", "grass_block", "coarse_dirt", "rooted_dirt", "podzol", "mycelium",
    "gravel", "sand", "red_sand", "clay", "snow_block", "snow", "mud",
    "stone", "andesite", "diorite", "granite", "deepslate", "tuff", "calcite",
    "sandstone", "red_sandstone", "netherrack"
  ]

proc startEscapePit*(task: var BotTask, view: ActorView, recipient = "") =
  ## Choose a single fixed tread from the grounded pit observation.
  let
    fx = floor(view.x).int
    fy = floor(view.y).int
    fz = floor(view.z).int
    escDx = view.pitEscapeDx
    escDz = view.pitEscapeDz
  task = BotTask(
    kind: tkEscapePit,
    status: "climbing out of a pit",
    startedTick: view.tick,
    deadlineTick: view.tick + (if view.inPit: 260 else: 420),
    targetPos: (fx + escDx, fy + 1, fz + escDz),
    origin: (escDx, fy, escDz),
    mineSteps: (if view.inPit: 1 else: 0),
    chopTicks: 0,
    replyRecipient: recipient
  )

proc stepEscapePit*(task: var BotTask, view: ActorView, input: var ActorInput) =
  ## Hold aim until the checked ray can carve one step. Never retarget mid-jump.
  let
    p = task.targetPos
    dx = task.origin.x
    dz = task.origin.z
    escaped = view.onGround and view.y >= float(task.origin.y + 2) and not view.inPit
  if escaped or view.tick >= task.deadlineTick or task.mineSteps != 1 or abs(dx)+abs(dz) != 1:
    task.finished = true
    task.ok = escaped
    task.message = if escaped: "Climbed out of the pit." else: "Could not confirm a safe way out."
    return
  if not view.inPit or not view.onGround or floor(view.y).int != task.origin.y:
    # The opening is passable. Walk over the tread and up to the rim.
    aimAt(view, float(p.x+dx)+0.5, float(p.y+2), float(p.z+dz)+0.5, input)
    input.forward = 1
    input.jump = view.onGround or view.headInWater
    return
  if view.nearStructure or floor(view.x).int != p.x-dx or floor(view.z).int != p.z-dz:
    task.finished = true
    task.ok = false
    task.message = "Stopped before cutting outside the observed natural pit."
    return
  aimAt(view, float(p.x)+0.5, float(p.y)+0.5, float(p.z)+0.5, input)
  let softBlock = view.hasLook and view.lookBlock in ["dirt", "grass_block", "coarse_dirt", "podzol", "gravel", "sand", "red_sand", "clay", "snow_block", "snow"]
  var toolSlot = -1
  if softBlock:
    for sh in ["netherite_shovel", "diamond_shovel", "iron_shovel", "stone_shovel", "golden_shovel", "wooden_shovel"]:
      toolSlot = view.findSlot(sh)
      if toolSlot >= 0: break
  if toolSlot < 0:
    toolSlot = view.findBestPickaxe()
  if toolSlot >= 0 and toolSlot <= 8 and view.selectedSlot != toolSlot:
    input.selectSlot = toolSlot.int8
  elif toolSlot >= 9:
    input.swapFrom = toolSlot.int8
    input.swapTo = 0
  input.mine = view.hasLook and view.look == p and isNaturalPitBlock(view.lookBlock)

proc idleSurvival*(view: ActorView, input: var ActorInput) =
  ## Keep breathing in water and flee lava even while idle between tasks.
  if view.inLava:
    let fx = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelX else: 1.0
    let fz = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelZ else: 0.0
    input.yaw = radToDeg(arctan2(-fx, fz)).float32
    input.forward = 1.0'f32
    input.sprint = true
    input.jump = true
  elif view.iceOverhead:
    input.pitch = -88.0'f32
    input.mine = true
    input.jump = true
  elif view.inWater:
    input.jump = true
    if view.hasClimbableShore:
      let sx = floor(view.x) + view.shoreDx + 0.5 - view.x
      let sz = floor(view.z) + view.shoreDz + 0.5 - view.z
      input.yaw = radToDeg(arctan2(-sx, sz)).float32
      input.forward = 1.0'f32
