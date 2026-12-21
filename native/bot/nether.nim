## Survival Nether portal round-trip skill in Nim.
## Locates a lit Nether portal, steps inside until Minecraft transitions the
## actor into minecraft:the_nether, steps clear onto safe non-lava ground so
## portal cooldown resets, then re-enters the portal and returns to departure.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  PollIntervalTicks = 20
  NetherClearWaitTicks = 35

proc isWalkableSurface(name: string): bool =
  ## Return true when a block is a solid, safe standing surface in the Overworld or Nether.
  name notin [
    "", "air", "cave_air", "void_air", "water", "lava", "fire", "soul_fire",
    "nether_portal", "magma_block", "campfire", "soul_campfire", "cactus", "sweet_berry_bush"
  ]

proc isPassableAir(name: string): bool =
  ## Return true when a block is open headroom for standing outside a portal.
  name in ["", "air", "cave_air", "void_air", "snow", "torch", "wall_torch"]

proc startVisitNether*(task: var BotTask, view: ActorView, recipient = "",
    departPos = none(BlockPos), alreadyVisited = false) =
  ## Start a survival Nether portal round trip (or resume returning home after a reload).
  let dep = if departPos.isSome: departPos.get()
    else: (floor(view.x).int, floor(view.y).int, floor(view.z).int)
  task = BotTask(
    kind: tkVisitNether,
    status: "checking dimension for Nether trip",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    netherPhase: ntCheckDim,
    netherVisited: alreadyVisited,
    netherDepartPos: dep,
    netherLastPollTick: -100,
    replyRecipient: recipient
  )

proc pickLowestNearestPortal(rows: JsonNode, view: ActorView): Option[BlockPos] =
  ## Pick the lowest-Y lit nether_portal block closest to the actor so the bot can walk into it.
  if rows == nil or rows.kind != JArray or rows.len == 0:
    return none(BlockPos)
  var best: BlockPos
  var bestScore = 1e18
  for r in rows:
    let p: BlockPos = (r{"x"}.getInt(), r{"y"}.getInt(), r{"z"}.getInt())
    let sc = p.y.float64 * 100.0 + dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if sc < bestScore:
      bestScore = sc
      best = p
  some(best)

proc pickSafeNetherStepOut(blocks: Table[BlockPos, string], portal: BlockPos): Option[BlockPos] =
  ## Choose a safe non-lava, non-portal standing spot 1..3 blocks outside the Nether portal
  ## (including d=1.0 on a freshly generated 3x3 obsidian Nether platform so portalCooldown clears).
  var best: Option[BlockPos]
  var bestScore = 1e9
  var fallback: Option[BlockPos]
  var fallbackScore = 1e9
  for dx in -3 .. 3:
    for dz in -3 .. 3:
      if dx == 0 and dz == 0: continue
      let d = sqrt((dx * dx + dz * dz).float64)
      if d < 0.9 or d > 3.2: continue
      for dy in -1 .. 1:
        let x = portal.x + dx
        let y = portal.y + dy
        let z = portal.z + dz
        let feet = blocks.getOrDefault((x, y, z))
        let head = blocks.getOrDefault((x, y + 1, z))
        let floorBlk = blocks.getOrDefault((x, y - 1, z))
        if not isPassableAir(feet) or not isPassableAir(head) or not isWalkableSurface(floorBlk):
          continue
        var hazard = false
        for hx in -1 .. 1:
          for hz in -1 .. 1:
            let nb = blocks.getOrDefault((x + hx, y, z + hz))
            let nbLow = blocks.getOrDefault((x + hx, y - 1, z + hz))
            if nb in ["lava", "fire", "soul_fire"] or (hx == 0 and hz == 0 and nbLow in ["lava", "fire", "soul_fire"]):
              hazard = true
        let score = abs(d - 1.5) + abs(dy).float64 * 4.0
        if not hazard:
          if score < bestScore:
            bestScore = score
            best = some((x, y, z))
        elif score < fallbackScore:
          # Floating Nether obsidian portal sill over lava: still safe to sneak-step onto to clear portalCooldown.
          fallbackScore = score
          fallback = some((x, y, z))
  if best.isSome: best else: fallback

proc handleNetherReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for the Nether portal round-trip skill.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  if kind == "survival":
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let dim = doc{"dimension"}.getStr()
    case task.netherPhase
    of ntCheckDim:
      if "the_nether" in dim:
        task.netherVisited = true
        task.netherArrivalPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
        task.status = "in the Nether — finding return portal"
        task.netherPhase = ntNetherFindPortal
      elif task.netherVisited:
        task.status = "back in the overworld — walking to departure"
        let dep = task.netherDepartPos
        task.nav = initNav(dep.x.float64 + 0.5, dep.y.float64, dep.z.float64 + 0.5, 3.5)
        task.netherPhase = ntReturnHome
      else:
        task.status = "finding a lit Nether portal"
        task.netherPhase = ntFindPortal
    of ntEnterPortal:
      if "the_nether" in dim:
        task.netherVisited = true
        task.netherArrivalPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
        task.netherWaitTicks = 0
        task.status = "arrived in the Nether — locating portal exit"
        task.netherPhase = ntNetherFindPortal
    of ntReturnPortal:
      if "overworld" in dim:
        let dep = task.netherDepartPos
        task.nav = initNav(dep.x.float64 + 0.5, dep.y.float64, dep.z.float64 + 0.5, 3.5)
        task.status = "returned to the overworld — heading back"
        task.netherPhase = ntReturnHome
    else:
      discard
    return

  if kind == "findBlocks":
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let bestOpt = pickLowestNearestPortal(doc{"rows"}, view)
    case task.netherPhase
    of ntFindPortal:
      if bestOpt.isNone:
        task.finished = true
        task.ok = false
        task.message = "I don't see a lit Nether portal nearby — build or light one first."
        return
      let p = bestOpt.get()
      task.netherPortalPos = p
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.45)
      task.status = &"entering Nether portal at {p.x}, {p.y}, {p.z}"
      task.netherPhase = ntEnterPortal
    of ntNetherFindPortal:
      if bestOpt.isNone:
        task.finished = true
        task.ok = false
        task.message = "I'm in the Nether, but I couldn't spot a lit return portal nearby."
        return
      task.netherPortalPos = bestOpt.get()
      task.status = "checking safe ground outside the Nether portal"
      task.netherPhase = ntNetherRegion
    else:
      discard
    return

  if kind == "region" and task.netherPhase == ntNetherRegion:
    var blocks = initTable[BlockPos, string]()
    if not reply.startsWith("error:"):
      for entry in reply.split(';'):
        if entry.len == 0: continue
        let parts = entry.split(',')
        if parts.len >= 4:
          try:
            blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    let safeOpt = pickSafeNetherStepOut(blocks, task.netherPortalPos)
    if safeOpt.isSome:
      let sp = safeOpt.get()
      task.netherSafePos = sp
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 0.6)
      task.netherWaitTicks = 0
      task.netherLastPollTick = view.tick
      task.status = &"stepping out into the Nether at {sp.x}, {sp.y}, {sp.z}"
      task.netherPhase = ntNetherStepOut
    else:
      # No safe ground outside portal — stay safe and step back through immediately.
      let p = task.netherPortalPos
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.45)
      task.status = "Nether exit is hazardous — returning through portal"
      task.netherPhase = ntReturnPortal

proc walkIntoPortalBlock(view: ActorView, p: BlockPos, nav: var NavState,
    input: var ActorInput, outQuery: var Option[BotQueryReq]) =
  ## Move into a lit nether_portal cell (using direct stepping near the obsidian sill).
  let tx = p.x.float64 + 0.5
  let ty = p.y.float64
  let tz = p.z.float64 + 0.5
  let d = dist2(view.x, view.z, tx, tz)
  if d > 1.5 and not nav.failed:
    discard stepNav(view, nav, input, outQuery)
    return
  if d > 0.28:
    let dx = tx - view.x
    let dz = tz - view.z
    input.yaw = radToDeg(arctan2(-dx, dz)).float32
    input.pitch = 0.0'f32
    input.forward = if d > 0.7: 0.9'f32 else: 0.5'f32
    if view.blocked:
      # Sidestep cleanly around an obsidian portal pillar if approaching at a corner angle.
      input.strafe = if ((view.tick div 15) mod 2) == 0: 0.75'f32 else: -0.75'f32
    if (ty > view.y + 0.3 or view.blocked) and view.onGround:
      input.jump = true
  else:
    input.forward = 0.0'f32

proc stepNether*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step the Nether portal round-trip skill by one game tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = if task.netherVisited:
      "Timed out returning from the Nether."
    else:
      "Timed out waiting to cross the Nether portal."
    return
  if task.waitingQueryId != 0: return

  case task.netherPhase
  of ntCheckDim:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of ntFindPortal:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "nether_portal", radius: 48))

  of ntEnterPortal:
    let dPortal = dist3(view.x, view.y, view.z, task.netherPortalPos.x.float64 + 0.5,
      task.netherPortalPos.y.float64, task.netherPortalPos.z.float64 + 0.5)
    if view.tick - task.netherLastPollTick >= PollIntervalTicks or dPortal > 32.0:
      task.netherLastPollTick = view.tick
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))
      return
    walkIntoPortalBlock(view, task.netherPortalPos, task.nav, input, outQuery)

  of ntNetherFindPortal:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "nether_portal", radius: 16))

  of ntNetherRegion:
    let p = task.netherPortalPos
    let box = &"{p.x - 4},{p.y - 2},{p.z - 4},{p.x + 4},{p.y + 3},{p.z + 4}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of ntNetherStepOut:
    # Immediate safety abort back through portal if taking lava/low health in the Nether.
    if view.inLava or view.health < 12.0'f32:
      let p = task.netherPortalPos
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.45)
      task.status = "retreating back through the Nether portal"
      task.netherPhase = ntReturnPortal
      return
    let sp = task.netherSafePos
    let p = task.netherPortalPos
    let d = dist2(view.x, view.z, sp.x.float64 + 0.5, sp.z.float64 + 0.5)
    let clearOfPortal = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5) >= 1.15
    let stepElapsed = view.tick - task.netherLastPollTick
    if d > 0.65 and not clearOfPortal:
      if stepElapsed >= 160:
        # Nether exit terrain is tight or obstructed — abort step-out safely and return through the portal.
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.45)
        task.netherWaitTicks = 0
        task.netherLastPollTick = view.tick
        task.status = &"Nether landing tight — returning through portal at {p.x}, {p.y}, {p.z}"
        task.netherPhase = ntReturnPortal
      elif not task.nav.failed and stepElapsed < 90:
        if stepNav(view, task.nav, input, outQuery):
          inc task.netherWaitTicks
      elif d <= 2.8:
        # Narrow obsidian portal sill over lava: sneak-step directly onto the verified safe tile so portalCooldown clears!
        let dx = (sp.x.float64 + 0.5) - view.x
        let dz = (sp.z.float64 + 0.5) - view.z
        input.yaw = radToDeg(arctan2(-dx, dz)).float32
        input.pitch = 0.0'f32
        input.forward = 0.7'f32
        input.sneak = true
        if (sp.y.float64 > view.y + 0.1 or view.blocked) and view.onGround:
          input.jump = true
      else:
        inc task.netherWaitTicks
    else:
      inc task.netherWaitTicks
      if task.netherWaitTicks >= NetherClearWaitTicks:
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.45)
        task.netherWaitTicks = 0
        task.netherLastPollTick = view.tick
        task.status = &"returning through Nether portal at {p.x}, {p.y}, {p.z}"
        task.netherPhase = ntReturnPortal

  of ntReturnPortal:
    let dPortal = dist3(view.x, view.y, view.z, task.netherPortalPos.x.float64 + 0.5,
      task.netherPortalPos.y.float64, task.netherPortalPos.z.float64 + 0.5)
    if dPortal <= 0.65:
      inc task.netherWaitTicks
      if task.netherWaitTicks >= 130:
        # Still inside portal after 6.5s -> portalCooldown did not reset; step back out onto safe ground and retry!
        task.netherWaitTicks = 0
        task.status = "stepping clear of Nether portal to reset cooldown"
        task.netherPhase = ntNetherFindPortal
        return
    if view.tick - task.netherLastPollTick >= PollIntervalTicks or dPortal > 32.0:
      task.netherLastPollTick = view.tick
      outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))
      return
    walkIntoPortalBlock(view, task.netherPortalPos, task.nav, input, outQuery)

  of ntReturnHome:
    let dep = task.netherDepartPos
    let d = dist2(view.x, view.z, dep.x.float64 + 0.5, dep.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      let a = task.netherArrivalPos
      task.finished = true
      task.ok = true
      task.message = &"Visited the Nether near ({a.x}, {a.y}, {a.z}) and made it safely back to the overworld."
