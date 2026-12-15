## Beat-the-game progression skills in Nim (Milestones A–D):
## - Nether cliff/lava-safe bridging & fortress scouting (`scout_nether`)
## - Piglin gold-armor bartering for Ender Pearls & Fire Resistance (`barter_piglins`)
## - Blaze & Enderman farming with Fire Resistance & shield/bow tactics (`hunt_blazes`, `hunt_endermen`)
## - Eye of Ender two-point Stronghold triangulation & End Portal activation (`open_end_portal`)

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  BridgeBlocks = [
    "cobblestone", "cobbled_deepslate", "netherrack", "blackstone", "stone",
    "basalt", "andesite", "diorite", "granite", "dirt", "oak_planks", "spruce_planks"
  ]
  MeleeWeapons = [
    "netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "golden_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe"
  ]
  ArrowItems = ["arrow", "spectral_arrow", "tipped_arrow"]
  BarterLootItems = [
    "ender_pearl", "potion", "splash_potion", "obsidian", "crying_obsidian",
    "fire_charge", "gravel", "leather", "nether_brick", "quartz", "soul_sand",
    "spectral_arrow", "string", "iron_nugget", "blackstone", "enchanted_book"
  ]

proc findBridgeItem(view: ActorView): string =
  for b in BridgeBlocks:
    if view.countCarried(b) > 0: return b
  ""

proc findBestMeleeSlot(view: ActorView): int =
  for w in MeleeWeapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc hasBowAndArrows(view: ActorView): bool =
  if view.findSlot("bow") < 0: return false
  for a in ArrowItems:
    if view.findSlot(a) >= 0: return true
  false

proc triangulateRays*(x1, z1, dx1, dz1, x2, z2, dx2, dz2: float64): Option[tuple[x, z: float64]] =
  ## Solve intersection of two 2D Eye-of-Ender heading rays:
  ##   (x1, z1) + t*(dx1, dz1) = (x2, z2) + u*(dx2, dz2) with t > 0, u > 0.
  let cross = dx1 * dz2 - dz1 * dx2
  if abs(cross) < 1e-3:
    return none(tuple[x, z: float64])
  let rx = x2 - x1
  let rz = z2 - z1
  let t = (rx * dz2 - rz * dx2) / cross
  let u = (rx * dz1 - rz * dx1) / cross
  if t <= 0.0 or u <= 0.0 or t > 20_000.0 or u > 20_000.0:
    return none(tuple[x, z: float64])
  some((x1 + t * dx1, z1 + t * dz1))

proc parseRegionMap(reply: string): Table[BlockPos, string] =
  result = initTable[BlockPos, string]()
  for entry in reply.split(';'):
    if entry.len == 0: continue
    let parts = entry.split(',')
    if parts.len < 4: continue
    try:
      result[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
    except ValueError:
      discard

# ==============================================================================
# 1. Milestone A: Nether Bridging & Fortress Scouting (`scout_nether`)
# ==============================================================================

proc startNetherScout*(task: var BotTask, view: ActorView, dirX = 1, dirZ = 0,
    maxSteps = 8, recipient = "") =
  ## Scout for Nether Fortresses (`nether_bricks`/`spawner`) while safely sneak-bridging gaps/lava.
  var dx = clamp(dirX, -1, 1)
  var dz = clamp(dirZ, -1, 1)
  if dx == 0 and dz == 0: dx = 1
  if dx != 0 and dz != 0: dz = 0  # Cardinal bridge steps keep 1-wide bridging rock-solid.
  task = BotTask(
    kind: tkNetherScout,
    status: "scanning for Nether fortress and planning safe bridge",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    scoutPhase: nsFindFortress,
    scoutDirX: dx,
    scoutDirZ: dz,
    scoutSteps: 0,
    scoutMaxSteps: clamp(maxSteps, 1, 32),
    scoutBridged: 0,
    scoutFortressPos: none(BlockPos),
    replyRecipient: recipient
  )

proc handleNetherScoutReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  if kind == "findBlocks" and task.scoutPhase == nsFindFortress:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let rows = doc{"rows"}
    if rows != nil and rows.kind == JArray and rows.len > 0:
      var best: BlockPos
      var bestD = 1e18
      for r in rows:
        let p: BlockPos = (r{"x"}.getInt(), r{"y"}.getInt(), r{"z"}.getInt())
        let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
        if d < bestD:
          bestD = d
          best = p
      task.scoutFortressPos = some(best)
      task.finished = true
      task.ok = true
      task.message = &"Found Nether Fortress bricks at ({best.x}, {best.y}, {best.z}) (bridged {task.scoutBridged} blocks)."
      return
    if task.scoutSteps >= task.scoutMaxSteps:
      task.finished = true
      task.ok = true
      task.message = &"Scouted {task.scoutSteps} blocks (bridged {task.scoutBridged}); no fortress bricks within scan range yet."
      return
    task.scoutPhase = nsScanAhead
    return

  if kind == "region" and task.scoutPhase == nsScanAhead:
    let blocks = parseRegionMap(reply)
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    let nx = bx + task.scoutDirX
    let nz = bz + task.scoutDirZ
    let feet = blocks.getOrDefault((nx, by, nz))
    let head = blocks.getOrDefault((nx, by + 1, nz))
    let floorBlk = blocks.getOrDefault((nx, by - 1, nz))
    let passFeet = feet in ["", "air", "cave_air", "void_air", "torch", "wall_torch"]
    let passHead = head in ["", "air", "cave_air", "void_air", "torch", "wall_torch"]
    if feet == "lava" or head == "lava":
      task.finished = true
      task.ok = task.scoutBridged > 0
      task.message = &"Stopped at lava wall ahead after {task.scoutSteps} steps (bridged {task.scoutBridged})."
      return
    if not passFeet or not passHead:
      task.finished = true
      task.ok = task.scoutBridged > 0 or task.scoutSteps > 0
      task.message = &"Reached solid terrain ahead after {task.scoutSteps} steps (bridged {task.scoutBridged})."
      return
    if floorBlk in ["", "air", "cave_air", "void_air", "lava", "water", "fire", "soul_fire"]:
      if findBridgeItem(view) == "":
        task.finished = true
        task.ok = task.scoutBridged > 0
        task.message = &"Out of bridging blocks after bridging {task.scoutBridged} blocks."
        return
      task.scoutNextBlock = (nx, by - 1, nz)
      task.status = &"sneaking to edge to bridge ({nx}, {by - 1}, {nz})"
      task.scoutPhase = nsSneakToEdge
    else:
      task.scoutNextBlock = (nx, by, nz)
      task.status = &"stepping forward to ({nx}, {by}, {nz})"
      task.scoutPhase = nsStepForward
    return

  if kind == "interact" and task.scoutPhase == nsPlaceBridge:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.scoutBridged
      let nx = task.scoutNextBlock.x
      let ny = task.scoutNextBlock.y + 1
      let nz = task.scoutNextBlock.z
      task.scoutNextBlock = (nx, ny, nz)
      task.status = &"stepping onto bridge block ({nx}, {ny}, {nz})"
      task.scoutPhase = nsStepForward
    else:
      task.finished = true
      task.ok = task.scoutBridged > 0
      task.message = &"Could not place bridge block at ({task.scoutNextBlock.x}, {task.scoutNextBlock.y}, {task.scoutNextBlock.z}): " &
        doc{"error"}.getStr("blocked")

proc stepNetherScout*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.scoutBridged > 0 or task.scoutFortressPos.isSome
    task.message = &"Finished Nether scouting ({task.scoutSteps} steps, bridged {task.scoutBridged} blocks)."
    return

  if view.inLava:
    let fx = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelX else: -task.scoutDirX.float64
    let fz = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelZ else: -task.scoutDirZ.float64
    input.yaw = radToDeg(arctan2(-fx, fz)).float32
    input.forward = 1.0'f32
    input.sprint = true
    input.jump = true
    return

  case task.scoutPhase
  of nsFindFortress:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "nether_bricks", radius: 48))

  of nsScanAhead:
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    let nx = bx + task.scoutDirX
    let nz = bz + task.scoutDirZ
    let minX = min(bx, nx)
    let maxX = max(bx, nx)
    let minZ = min(bz, nz)
    let maxZ = max(bz, nz)
    outQuery = some(BotQueryReq(
      kind: "region",
      payload: &"{minX},{by - 1},{minZ},{maxX},{by + 1},{maxZ}",
      radius: 0
    ))

  of nsSneakToEdge:
    let p = task.scoutNextBlock
    let edgeX = p.x.float64 + 0.5 - task.scoutDirX.float64 * 0.72
    let edgeZ = p.z.float64 + 0.5 - task.scoutDirZ.float64 * 0.72
    let dx = edgeX - view.x
    let dz = edgeZ - view.z
    if hypot(dx, dz) <= 0.45:
      task.scoutPhase = nsPlaceBridge
      return
    input.yaw = radToDeg(arctan2(-dx, dz)).float32
    input.pitch = 35.0'f32
    input.forward = 0.6'f32
    input.sneak = true

  of nsPlaceBridge:
    let p = task.scoutNextBlock
    let item = findBridgeItem(view)
    if item == "":
      task.finished = true
      task.ok = task.scoutBridged > 0
      task.message = "Out of bridging blocks."
      return
    input.sneak = true
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": item}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of nsStepForward:
    let p = task.scoutNextBlock
    let tx = p.x.float64 + 0.5
    let tz = p.z.float64 + 0.5
    let dx = tx - view.x
    let dz = tz - view.z
    if hypot(dx, dz) <= 0.35:
      inc task.scoutSteps
      if task.scoutSteps >= task.scoutMaxSteps or (task.scoutSteps mod 4) == 0:
        task.scoutPhase = nsFindFortress
      else:
        task.scoutPhase = nsScanAhead
      return
    input.yaw = radToDeg(arctan2(-dx, dz)).float32
    input.pitch = 15.0'f32
    input.forward = 0.7'f32
    input.sneak = true

# ==============================================================================
# 2. Milestone B: Piglin Bartering (`barter_piglins`)
# ==============================================================================

proc startBarterPiglins*(task: var BotTask, view: ActorView, count = 4, recipient = "") =
  ## Equip gold armor, approach a neutral adult Piglin, toss gold_ingot, and collect barter drops.
  var startCounts = initTable[string, int]()
  for item in BarterLootItems:
    startCounts[item] = view.countCarried(item)
  task = BotTask(
    kind: tkBarterPiglins,
    status: "equipping gold armor before approaching Piglins",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    barterPhase: bpEquipGold,
    barterTarget: clamp(count, 1, 64),
    barterStartItems: startCounts,
    replyRecipient: recipient
  )

proc countBarterGain(task: BotTask, view: ActorView): int =
  for item in BarterLootItems:
    let diff = view.countCarried(item) - task.barterStartItems.getOrDefault(item, 0)
    if diff > 0: result += diff

proc handleBarterPiglinsReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  if kind == "interact" and task.barterPhase == bpEquipGold:
    task.status = "scanning for a neutral Piglin to barter with"
    task.barterPhase = bpPoll
    return

  if kind == "survival" and task.barterPhase == bpPoll:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if not doc{"ok"}.getBool():
      task.finished = true
      task.ok = false
      task.message = "Could not inspect nearby Piglins."
      return
    if not doc{"wearingGold"}.getBool():
      task.finished = true
      task.ok = false
      task.message = "Refusing to approach Piglins without gold armor equipped — craft golden boots or a golden helmet first."
      return
    if view.countCarried("gold_ingot") <= 0:
      task.finished = true
      task.ok = task.barterTossed > 0
      task.message = if task.barterTossed > 0:
        &"Finished Piglin bartering ({task.barterTossed} gold ingots tossed, {countBarterGain(task, view)} items gained)."
      else:
        "I don't have any gold ingots to barter with Piglins."
      return
    var bestId = 0
    var bestDist = 1e9
    var bx, by, bz = 0.0
    if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
      for h in doc["hostiles"]:
        let htype = h{"type"}.getStr()
        let d = h{"distance"}.getFloat(99.0)
        if htype == "piglin_brute" and d <= 10.0:
          task.finished = true
          task.ok = false
          task.message = "Piglin Brute spotted nearby — backing off instead of bartering."
          return
        if htype == "piglin" and h{"neutral"}.getBool(false) and d < bestDist:
          bestDist = d
          bestId = h{"id"}.getInt()
          bx = h{"x"}.getFloat()
          by = h{"y"}.getFloat()
          bz = h{"z"}.getFloat()
    if bestId <= 0:
      task.finished = true
      task.ok = task.barterTossed > 0
      task.message = if task.barterTossed > 0:
        &"Finished Piglin bartering ({task.barterTossed} gold ingots tossed, {countBarterGain(task, view)} items gained)."
      else:
        "No neutral adult Piglin nearby to barter with."
      return
    task.barterPiglinId = bestId
    task.barterPiglinX = bx
    task.barterPiglinY = by
    task.barterPiglinZ = bz
    if bestDist <= 4.5:
      task.status = "tossing a gold ingot to the Piglin"
      task.barterPhase = bpToss
    else:
      task.nav = initNav(bx, by, bz, 3.8)
      task.status = "walking over to the neutral Piglin"
      task.barterPhase = bpApproach
    return

  if kind == "tossAtEntity" and task.barterPhase == bpToss:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.barterTossed
      task.barterWaitTicks = 0
      task.status = &"waiting for Piglin barter drop ({task.barterTossed}/{task.barterTarget})"
      task.barterPhase = bpWaitDrop
    else:
      task.barterPhase = bpPoll

proc stepBarterPiglins*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  if view.tick >= task.deadlineTick:
    let gained = countBarterGain(task, view)
    task.finished = true
    task.ok = task.barterTossed > 0 or gained > 0
    task.message = &"Finished Piglin bartering ({task.barterTossed} ingots tossed, {gained} items gained)."
    return

  case task.barterPhase
  of bpEquipGold:
    let req = %*{
      "action": "equipArmor",
      "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int,
      "preferGold": true
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bpPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of bpApproach:
    if stepNav(view, task.nav, input, outQuery):
      task.barterPhase = bpToss
    elif task.nav.failed:
      task.barterPhase = bpPoll

  of bpToss:
    aimAt(view, task.barterPiglinX, task.barterPiglinY + 1.0, task.barterPiglinZ, input)
    let req = %*{"id": task.barterPiglinId, "item": "gold_ingot", "count": 1}
    outQuery = some(BotQueryReq(kind: "tossAtEntity", payload: $req, radius: 0))

  of bpWaitDrop:
    inc task.barterWaitTicks
    aimAt(view, task.barterPiglinX, task.barterPiglinY + 1.0, task.barterPiglinZ, input)
    # Wait at least 30 ticks so we don't immediately re-pick up our own tossed gold ingot.
    if task.barterWaitTicks >= 30:
      for drop in view.drops:
        if drop.item != "gold_ingot" and dist2(view.x, view.z, drop.x, drop.z) <= 10.0:
          task.nav = initNav(drop.x, drop.y, drop.z, 0.8)
          task.status = &"collecting Piglin barter drop ({drop.item})"
          task.barterPhase = bpPickup
          return
    let gainedNow = countBarterGain(task, view)
    if gainedNow > task.barterCollected:
      task.barterCollected = gainedNow
      if task.barterTossed >= task.barterTarget or view.countCarried("gold_ingot") <= 0:
        task.finished = true
        task.ok = true
        task.message = &"Bartered {task.barterTossed} gold ingot(s) with Piglins and collected {gainedNow} item(s)."
      else:
        task.barterPhase = bpPoll
      return
    if task.barterWaitTicks >= 165:
      if task.barterTossed >= task.barterTarget or view.countCarried("gold_ingot") <= 0:
        task.finished = true
        task.ok = task.barterTossed > 0
        task.message = &"Bartered {task.barterTossed} gold ingot(s) with Piglins ({gainedNow} items gained)."
      else:
        task.barterPhase = bpPoll

  of bpPickup:
    var foundLoot = false
    for drop in view.drops:
      if drop.item != "gold_ingot" and dist2(view.x, view.z, drop.x, drop.z) <= 10.0:
        foundLoot = true
        let dx = drop.x - view.x
        let dz = drop.z - view.z
        input.yaw = radToDeg(arctan2(-dx, dz)).float32
        input.forward = 1.0'f32
        break
    if not foundLoot:
      let gainedNow = countBarterGain(task, view)
      task.barterCollected = gainedNow
      if task.barterTossed >= task.barterTarget or view.countCarried("gold_ingot") <= 0:
        task.finished = true
        task.ok = true
        task.message = &"Bartered {task.barterTossed} gold ingot(s) with Piglins and collected {gainedNow} item(s)."
      else:
        task.barterPhase = bpPoll

# ==============================================================================
# 3. Milestone C: Blaze & Enderman Farming (`hunt_blazes`, `hunt_endermen`)
# ==============================================================================

proc startHuntMobs*(task: var BotTask, view: ActorView, mobKind: string,
    wanted = 2, recipient = "") =
  ## Farm Blazes (for blaze_rod, using Fire Resistance + shield/bow) or Endermen (for ender_pearl).
  let normKind = mobKind.strip().toLowerAscii()
  let targetMob = if normKind in ["enderman", "endermen", "ender", "ender_pearl"]: "enderman" else: "blaze"
  let dropItem = if targetMob == "enderman": "ender_pearl" else: "blaze_rod"
  task = BotTask(
    kind: tkHuntMobs,
    status: &"preparing to hunt {targetMob} for {dropItem}",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    huntPhase: hmEquipArmor,
    huntKind: targetMob,
    huntDropItem: dropItem,
    huntStartDrops: view.countCarried(dropItem),
    huntWanted: clamp(wanted, 1, 64),
    huntLastShotTick: -100,
    replyRecipient: recipient
  )

proc handleHuntMobsReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.huntPhase
  of hmEquipArmor:
    if view.findSlot("shield") >= 0 and not view.hasShieldOffhand:
      task.huntPhase = hmEquipShield
    else:
      task.huntPhase = hmPoll

  of hmEquipShield, hmDrinkFireRes, hmDrinkMilk:
    task.huntPhase = hmPoll

  of hmPoll:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if not doc{"ok"}.getBool():
      task.finished = true
      task.ok = false
      task.message = "Could not inspect nearby mobs."
      return
    task.huntFireResistant = doc{"fireResistant"}.getBool(false)
    task.huntHasFireRes = doc{"hasFireResPotion"}.getBool(false)
    task.huntPoisoned = doc{"poisoned"}.getBool(false)
    let onFire = doc{"onFire"}.getBool(false)

    if task.huntPoisoned and view.findSlot("milk_bucket") >= 0:
      task.status = "drinking milk to cure Wither/Poison"
      task.huntPhase = hmDrinkMilk
      return
    if (task.huntKind == "blaze" or onFire) and task.huntHasFireRes and not task.huntFireResistant:
      task.status = "drinking Fire Resistance potion before Blaze combat"
      task.huntPhase = hmDrinkFireRes
      return

    let gained = view.countCarried(task.huntDropItem) - task.huntStartDrops
    if gained >= task.huntWanted:
      task.finished = true
      task.ok = true
      task.message = &"Collected {gained} {task.huntDropItem} (defeated {task.huntDefeated})."
      return

    # Sweep any dropped blaze_rod / ender_pearl on the ground right away.
    for drop in view.drops:
      if drop.item == task.huntDropItem and dist2(view.x, view.z, drop.x, drop.z) <= 14.0:
        task.nav = initNav(drop.x, drop.y, drop.z, 0.8)
        task.status = &"collecting dropped {task.huntDropItem}"
        task.huntPhase = hmSweepDrops
        return

    var best: HostileEntry
    var found = false
    var bestScore = 1e9
    if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
      for h in doc["hostiles"]:
        let htype = h{"type"}.getStr()
        let d = h{"distance"}.getFloat(99.0)
        let isGoal = htype == task.huntKind
        let isDanger = h{"attackable"}.getBool(false) and d <= 6.0 and htype in ["wither_skeleton", "blaze", "skeleton"]
        if not isGoal and not isDanger: continue
        let score = (if isGoal: d else: d + 3.0)
        if score < bestScore:
          bestScore = score
          found = true
          best = HostileEntry(
            id: h{"id"}.getInt(),
            kind: htype,
            x: h{"x"}.getFloat(), y: h{"y"}.getFloat(), z: h{"z"}.getFloat(),
            distance: d,
            visible: h{"visible"}.getBool(),
            ranged: h{"ranged"}.getBool(),
            neutral: h{"neutral"}.getBool()
          )
    if not found:
      if task.huntKind == "enderman" and task.placeRetries < 4:
        inc task.placeRetries
        return
      task.finished = true
      task.ok = gained > 0 or task.huntDefeated > 0
      task.message = if gained > 0 or task.huntDefeated > 0:
        &"Cleared nearby {task.huntKind}s (defeated {task.huntDefeated}, collected {gained} {task.huntDropItem})."
      else:
        &"No {task.huntKind} nearby to hunt."
      return
    task.placeRetries = 0

    task.combatTarget = best
    if best.kind == "blaze" and hasBowAndArrows(view) and best.visible and best.distance >= 3.5 and best.distance <= 15.0:
      task.status = &"shooting {best.kind} with bow"
      task.huntPhase = hmShootBow
    elif best.distance <= 3.0 and best.visible:
      task.status = &"attacking {best.kind}"
      task.huntPhase = hmAttack
    else:
      task.nav = initNav(best.x, best.y, best.z, 2.4)
      task.status = &"approaching {best.kind}"
      task.huntPhase = hmEngage

  of hmAttack:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and doc{"performed"}.getBool() and not doc{"alive"}.getBool(true):
      inc task.huntDefeated
    task.huntPhase = hmPoll

  of hmShootBow:
    task.huntLastShotTick = view.tick
    task.huntPhase = hmPoll

  else:
    discard

proc stepHuntMobs*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  if view.tick >= task.deadlineTick:
    let gained = view.countCarried(task.huntDropItem) - task.huntStartDrops
    task.finished = true
    task.ok = gained > 0 or task.huntDefeated > 0
    task.message = &"Finished hunting {task.huntKind}s (defeated {task.huntDefeated}, collected {gained} {task.huntDropItem})."
    return

  if task.huntPhase in [hmEngage, hmAttack]:
    let wep = findBestMeleeSlot(view)
    if wep >= 0 and wep <= 8: input.selectSlot = wep.int8

  case task.huntPhase
  of hmEquipArmor:
    let req = %*{
      "action": "equipArmor",
      "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int,
      "preferGold": view.nonOverworld
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of hmEquipShield:
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $(%*{"item": "shield"}), radius: 0))

  of hmDrinkFireRes:
    outQuery = some(BotQueryReq(kind: "drinkPotion", payload: $(%*{"effect": "fire_resistance"}), radius: 0))

  of hmDrinkMilk:
    outQuery = some(BotQueryReq(kind: "drinkMilk", payload: "", radius: 0))

  of hmPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of hmEngage:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 1.1, t.z, input)
    let arrived = stepNav(view, task.nav, input, outQuery)
    if arrived or (view.tick - task.startedTick) mod 10 == 0:
      task.huntPhase = hmPoll

  of hmAttack:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 1.1, t.z, input)
    let req = %*{"id": t.id, "provoke": (t.kind == "enderman")}
    outQuery = some(BotQueryReq(kind: "attackEntity", payload: $req, radius: 0))

  of hmShootBow:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 1.0, t.z, input)
    let bowSlot = view.findSlot("bow")
    if bowSlot >= 0 and bowSlot <= 8: input.selectSlot = bowSlot.int8
    if view.tick - task.huntLastShotTick < 12:
      return
    let req = %*{"id": t.id, "charge": 20}
    outQuery = some(BotQueryReq(kind: "shootBow", payload: $req, radius: 0))

  of hmSweepDrops:
    var found = false
    for drop in view.drops:
      if drop.item == task.huntDropItem and dist2(view.x, view.z, drop.x, drop.z) <= 14.0:
        found = true
        let dx = drop.x - view.x
        let dz = drop.z - view.z
        input.yaw = radToDeg(arctan2(-dx, dz)).float32
        input.forward = 1.0'f32
        break
    if not found:
      task.huntPhase = hmPoll

# ==============================================================================
# 4. Milestone D: Stronghold Triangulation & End Portal Activation (`open_end_portal`)
# ==============================================================================

proc startOpenEndPortal*(task: var BotTask, view: ActorView, recipient = "") =
  ## Activate a nearby End Portal (breaking Silverfish spawner + filling empty frames),
  ## or triangulate the Stronghold via two Eye-of-Ender throws if no portal frames are nearby.
  task = BotTask(
    kind: tkEndPortal,
    status: "scanning for End Portal frames and Silverfish spawners",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    endPhase: epInspect,
    endStrongholdPos: none(tuple[x, z: float64]),
    replyRecipient: recipient
  )

proc handleOpenEndPortalReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  if kind == "endPortalState" and task.endPhase == epInspect:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if not doc{"ok"}.getBool():
      task.finished = true
      task.ok = false
      task.message = "Could not inspect End Portal state."
      return
    if doc{"active"}.getBool():
      task.finished = true
      task.ok = true
      task.message = &"End Portal is open and active ({task.endFilled} frame(s) filled)!"
      return

    task.endSpawners.setLen(0)
    if doc{"spawners"} != nil and doc["spawners"].kind == JArray:
      for s in doc["spawners"]:
        task.endSpawners.add (s{"x"}.getInt(), s{"y"}.getInt(), s{"z"}.getInt())
    if task.endSpawners.len > 0:
      let sp = task.endSpawners[0]
      task.endTargetPos = sp
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 2.8)
      task.status = &"breaking Silverfish spawner at ({sp.x}, {sp.y}, {sp.z})"
      task.endPhase = epWalkSpawner
      return

    task.endFrames.setLen(0)
    if doc{"frames"} != nil and doc["frames"].kind == JArray:
      for f in doc["frames"]:
        if not f{"eye"}.getBool():
          task.endFrames.add (f{"x"}.getInt(), f{"y"}.getInt(), f{"z"}.getInt())
    if task.endFrames.len > 0:
      if view.countCarried("ender_eye") <= 0:
        task.finished = true
        task.ok = false
        task.message = &"Found {task.endFrames.len} empty End Portal frame(s), but I need more Eyes of Ender."
        return
      # Pick nearest empty frame.
      var best = task.endFrames[0]
      var bestD = 1e18
      for f in task.endFrames:
        let d = dist2(view.x, view.z, f.x.float64 + 0.5, f.z.float64 + 0.5)
        if d < bestD:
          bestD = d
          best = f
      task.endTargetPos = best
      task.nav = initNav(best.x.float64 + 0.5, best.y.float64, best.z.float64 + 0.5, 3.0)
      task.status = &"filling End Portal frame at ({best.x}, {best.y}, {best.z}) ({task.endFrames.len} left)"
      task.endPhase = epWalkFrame
      return

    # No portal frames nearby: throw Eyes of Ender to triangulate the Stronghold!
    if view.countCarried("ender_eye") <= 0:
      task.finished = true
      task.ok = false
      task.message = "No End Portal frames nearby and I have no Eyes of Ender to triangulate the Stronghold."
      return
    task.status = "throwing first Eye of Ender to triangulate the Stronghold"
    task.endPhase = epThrowEye1
    return

  if kind == "fillEndFrame" and task.endPhase == epFillFrame:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and doc{"hasEye"}.getBool():
      inc task.endFilled
    task.endPhase = epInspect
    return

  if kind == "throwEnderEye":
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if not doc{"ok"}.getBool() or not doc.hasKey("entityId"):
      task.finished = true
      task.ok = false
      task.message = "Could not throw Eye of Ender: " & doc{"error"}.getStr("no stronghold in this dimension")
      return
    task.endEyeId = doc["entityId"].getInt()
    task.endEyeTick = view.tick
    if task.endPhase == epThrowEye1:
      task.endRay1X = doc{"x"}.getFloat(view.x)
      task.endRay1Z = doc{"z"}.getFloat(view.z)
      task.status = "tracking first Eye of Ender heading"
      task.endPhase = epTrackEye1
    else:
      task.endRay2X = doc{"x"}.getFloat(view.x)
      task.endRay2Z = doc{"z"}.getFloat(view.z)
      task.status = "tracking second Eye of Ender heading"
      task.endPhase = epTrackEye2
    return

  if kind == "trackEnderEye":
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    let ex = doc{"x"}.getFloat(view.x)
    let ez = doc{"z"}.getFloat(view.z)
    if task.endPhase == epTrackEye1:
      let dx = ex - task.endRay1X
      let dz = ez - task.endRay1Z
      let n = hypot(dx, dz)
      if n < 0.25:
        task.finished = true
        task.ok = false
        task.message = "First Eye of Ender did not fly far enough to measure heading."
        return
      task.endRay1Dx = dx / n
      task.endRay1Dz = dz / n
      # Walk 48 blocks perpendicular to ray #1 for a clean triangulation baseline.
      let offX = view.x - task.endRay1Dz * 48.0
      let offZ = view.z + task.endRay1Dx * 48.0
      task.nav = initNav(offX, -999.0, offZ, 3.0)
      task.status = &"walking perpendicular baseline to ({offX.int}, {offZ.int}) for second Eye throw"
      task.endPhase = epWalkOffset
    elif task.endPhase == epTrackEye2:
      let dx = ex - task.endRay2X
      let dz = ez - task.endRay2Z
      let n = hypot(dx, dz)
      if n < 0.25:
        task.finished = true
        task.ok = false
        task.message = "Second Eye of Ender did not fly far enough to measure heading."
        return
      task.endRay2Dx = dx / n
      task.endRay2Dz = dz / n
      let tri = triangulateRays(
        task.endRay1X, task.endRay1Z, task.endRay1Dx, task.endRay1Dz,
        task.endRay2X, task.endRay2Z, task.endRay2Dx, task.endRay2Dz
      )
      if tri.isNone:
        task.finished = true
        task.ok = true
        task.message = &"Eye of Ender heads along ({task.endRay2Dx:.2f}, {task.endRay2Dz:.2f}); walk farther perpendicular before re-triangulating."
        return
      let (sx, sz) = tri.get()
      task.endStrongholdPos = some((sx, sz))
      task.finished = true
      task.ok = true
      task.message = &"Triangulated Stronghold near ({sx.int}, {sz.int}) from two Eye of Ender throws."

proc stepOpenEndPortal*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.endFilled > 0
    task.message = &"End Portal task timed out after filling {task.endFilled} frame(s)."
    return

  case task.endPhase
  of epInspect:
    outQuery = some(BotQueryReq(kind: "endPortalState", payload: "", radius: 20))

  of epWalkSpawner:
    let sp = task.endTargetPos
    if dist3(view.x, view.y + EyeHeight, view.z, sp.x.float64 + 0.5, sp.y.float64 + 0.5, sp.z.float64 + 0.5) <= 4.0:
      task.endPhase = epBreakSpawner
      return
    if stepNav(view, task.nav, input, outQuery):
      task.endPhase = epBreakSpawner

  of epBreakSpawner:
    let sp = task.endTargetPos
    let pick = view.findBestPickaxe()
    if pick >= 0 and pick <= 8 and view.selectedSlot != pick:
      input.selectSlot = pick.int8
    elif pick >= 9:
      input.swapFrom = pick.int8
      input.swapTo = 0
    aimAt(view, sp.x.float64 + 0.5, sp.y.float64 + 0.5, sp.z.float64 + 0.5, input)
    inc task.chopTicks
    if task.chopTicks >= 5 and (not view.hasLook or view.look != sp or view.lookBlock != "spawner"):
      if task.chopTicks >= 35 or (view.hasLook and view.look == sp and view.lookBlock != "spawner"):
        task.chopTicks = 0
        task.endPhase = epInspect
        return
    input.mine = true
    if task.chopTicks >= 45:
      task.chopTicks = 0
      task.endPhase = epInspect

  of epWalkFrame:
    let f = task.endTargetPos
    if dist3(view.x, view.y + EyeHeight, view.z, f.x.float64 + 0.5, f.y.float64 + 0.5, f.z.float64 + 0.5) <= 4.2:
      task.endPhase = epFillFrame
      return
    if stepNav(view, task.nav, input, outQuery):
      task.endPhase = epFillFrame

  of epFillFrame:
    let f = task.endTargetPos
    aimAt(view, f.x.float64 + 0.5, f.y.float64 + 0.8, f.z.float64 + 0.5, input)
    let req = %*{"x": f.x, "y": f.y, "z": f.z}
    outQuery = some(BotQueryReq(kind: "fillEndFrame", payload: $req, radius: 0))

  of epThrowEye1, epThrowEye2:
    outQuery = some(BotQueryReq(kind: "throwEnderEye", payload: "", radius: 0))

  of epTrackEye1, epTrackEye2:
    if view.tick - task.endEyeTick < 10:
      return
    outQuery = some(BotQueryReq(kind: "trackEnderEye", payload: $(%*{"id": task.endEyeId}), radius: 0))

  of epWalkOffset:
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.endPhase = epThrowEye2

  of epWalkStronghold:
    if stepNav(view, task.nav, input, outQuery):
      task.endPhase = epInspect

# ==============================================================================
# 5. Netherite Smithing Upgrade (`upgrade_netherite`, #59)
# ==============================================================================

proc startUpgradeNetherite*(task: var BotTask, view: ActorView, item = "", recipient = "") =
  ## Locate a nearby Smithing Table and upgrade diamond armor or a tool to Netherite (preserving enchants/NBT).
  var clean = item.strip().toLowerAscii().replace(' ', '_')
  clean.removePrefix("minecraft:")
  task = BotTask(
    kind: tkUpgradeNetherite,
    status: "finding a nearby Smithing Table for Netherite upgrade",
    startedTick: view.tick,
    deadlineTick: view.tick + 800,
    netheriteTarget: clean,
    netheriteTablePos: none(BlockPos),
    replyRecipient: recipient
  )

proc handleUpgradeNetheriteReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process path, findBlocks, or smithingUpgrade replies for Netherite smithing.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return
  if kind == "findBlocks":
    var best: Option[BlockPos]
    var bestDist = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          let d = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
          if d < bestDist:
            bestDist = d
            best = some(p)
    except CatchableError:
      discard
    if best.isNone:
      task.finished = true
      task.ok = false
      task.message = "No Smithing Table found within 24 blocks—craft and place a smithing_table first."
      return
    let tp = best.get()
    task.netheriteTablePos = best
    task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.2)
    task.status = &"walking to Smithing Table at ({tp.x}, {tp.y}, {tp.z})"
  elif kind == "smithingUpgrade":
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    task.finished = true
    if doc{"ok"}.getBool():
      let fromItem = doc{"from"}.getStr("diamond_gear")
      let toItem = doc{"to"}.getStr("netherite_gear")
      let keptEnch = doc{"enchanted"}.getBool(false)
      let note = if keptEnch: " (all enchantments preserved)" else: ""
      task.ok = true
      task.message = &"Upgraded {fromItem} to {toItem} at the Smithing Table{note}."
    else:
      task.ok = false
      task.message = "Could not upgrade to Netherite: " & doc{"error"}.getStr("missing template, ingot, or diamond gear")

proc stepUpgradeNetherite*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance Netherite smithing upgrade by one tick.
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = "Timed out upgrading gear to Netherite."
    return
  if task.netheriteTablePos.isNone:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "smithing_table", radius: 24))
    return
  let tp = task.netheriteTablePos.get()
  let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
  if d > 4.5:
    if stepNav(view, task.nav, input, outQuery):
      if task.nav.radius > 0.9:
        task.nav.radius = max(0.8, task.nav.radius - 0.6)
      else:
        task.finished = true
        task.ok = false
        task.message = "Could not get close enough to the Smithing Table."
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = "Could not walk within reach of the Smithing Table."
    return
  aimAt(view, tp.x.float64 + 0.5, tp.y.float64 + 0.8, tp.z.float64 + 0.5, input)
  var req = %*{"x": tp.x, "y": tp.y, "z": tp.z}
  if task.netheriteTarget != "":
    req["item"] = %task.netheriteTarget
  outQuery = some(BotQueryReq(kind: "smithingUpgrade", payload: $req, radius: 0))
