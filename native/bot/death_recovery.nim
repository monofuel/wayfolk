## Survival post-death equipment recovery (#26) in Nim; re-exports `salvage_drops` for explosion salvage.
## - Death recovery reads `Survival.inspect().lastDeath`, respects `keepInventory`, detects hostiles
##   camping the dropped items, lures/kites campers clear (especially creepers or when unarmed) before
##   looping back with A* `stepNav` to snatch & re-equip gear, and preserves `lastDeath` until safe.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[mine_routes, nav, salvage_drops, types]

export salvage_drops.startSalvageDrops, salvage_drops.handleSalvageReply, salvage_drops.stepSalvageDrops

const
  DeathWeapons = [
    "netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe", "trident"
  ]

proc findCarriedWeaponSlot(view: ActorView): int =
  ## Return inventory slot of the best carried melee weapon, or -1 if unarmed.
  for w in DeathWeapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc chooseSafeLureYaw(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick a walkable lure/kite heading using `safeDirMask` so we never sprint into lava or cliffs.
  var dx = wantX
  var dz = wantZ
  if view.nearLava:
    dx += view.lavaRepelX * 2.5
    dz += view.lavaRepelZ * 2.5
  if abs(dx) + abs(dz) < 0.05:
    dx = 1.0
    dz = 0.0
  let norm = hypot(dx, dz)
  dx /= norm
  dz /= norm

  const compassDirs = [
    (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
    (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
  ]
  if view.safeDirMask != 0'u8:
    var bestDot = 0.1
    var bestX = dx
    var bestZ = dz
    for i, d in compassDirs:
      if (view.safeDirMask and (1'u8 shl i)) == 0'u8: continue
      let score = d[0] * dx + d[1] * dz
      if score > bestDot:
        bestDot = score
        bestX = d[0]
        bestZ = d[1]
    if bestDot > 0.1:
      return radToDeg(arctan2(-bestX, bestZ)).float32
  radToDeg(arctan2(-dx, dz)).float32

proc startDeathRecovery*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start checking for a recent death and recovering dropped equipment safely.
  task = BotTask(
    kind: tkDeathRecovery,
    status: "checking recent death record",
    startedTick: view.tick,
    deadlineTick: view.tick + 2200,
    deathPhase: drInspect,
    deathStartInvCount: totalCarriedItems(view),
    deathDroppedCount: 0,
    deathRetries: 0,
    deathLureTicks: 0,
    deathLureAttempts: 0,
    deathSnatchGrace: 0,
    deathLureSide: 1,
    replyRecipient: recipient
  )

proc finishDeathRecovery(task: var BotTask, ok: bool, msg: string) =
  ## Complete death recovery with an honest outcome.
  task.finished = true
  task.ok = ok
  task.message = msg

proc hasRemainingDeathDrops(task: BotTask, view: ActorView): bool =
  ## True when any unskipped dropped item remains near `deathPos`.
  let p = task.deathPos
  for d in view.drops:
    if abs(d.y - view.y) > 7.5: continue
    if dist2(d.x, d.z, p.x.float64 + 0.5, p.z.float64 + 0.5) > 9.5: continue
    let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
    if dp notin task.clearCells:
      return true
  false

proc beginCamperLure(task: var BotTask, view: ActorView, reason: string) =
  ## Switch into tactical lure-away mode to pull a camping hostile clear of `deathPos`.
  inc task.deathLureAttempts
  task.deathLureTicks = 0
  task.deathLureSide = if (task.deathLureAttempts mod 2) == 1: 1 else: -1
  task.nav.radius = 0
  task.status = reason
  task.deathPhase = drLureCamper

proc nearDeathSite(task: BotTask, view: ActorView): bool =
  ## A nearby respawn counts only on the same level as the dropped gear.
  let p = task.deathPos
  (view.onGround or view.inWater) and abs(view.y - p.y.float) <= 1.25 and
    dist2(view.x, view.z, p.x.float + 0.5, p.z.float + 0.5) <= 2.2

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
      task.status = "checking death site for lava hazard"
      task.deathPhase = drSiteCheck
    except CatchableError:
      finishDeathRecovery(task, false, "Could not inspect death recovery state.")

  of drSiteCheck:
    let p = task.deathPos
    var lavaSeen = false
    let cells = parseRegionMap(reply)
    for dx in -1..1:
      for dy in -1..0:
        for dz in -1..1:
          let b = cells.getOrDefault((p.x + dx, p.y + dy, p.z + dz))
          if b == "lava" or b == "flowing_lava": lavaSeen = true
    if lavaSeen:
      task.deathSummary = &"Death site ({p.x}, {p.y}, {p.z}) is in lava; writing off dropped gear instead of running back."
      task.deathPhase = drClear
    else:
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 1.8)
      task.status = &"returning to death site ({p.x}, {p.y}, {p.z}) to recover {task.deathDroppedCount} item(s)"
      task.deathPhase = drWalk

  of drEquipArmor:
    var equippedNow = 0
    try:
      equippedNow = parseJson(reply){"equipped"}.getInt(0)
    except CatchableError:
      discard
    task.deathArmorEquipped += equippedNow
    task.deathLastArmorTick = view.tick
    if hasRemainingDeathDrops(task, view) and task.pickupTicks < 220 and view.tick < task.deadlineTick:
      task.status = "sweeping remaining dropped equipment"
      task.deathPhase = drSweep
      return
    let gained = max(0, totalCarriedItems(view) + task.deathArmorEquipped - task.deathStartInvCount)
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
  ## Step post-death equipment recovery by one game tick, handling corpse-camping hostiles safely.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    task.finishDeathRecovery(false, &"Timed out recovering dropped gear from {task.deathPos}; keeping the death marker.")
    return

  # Select any recovered weapon as soon as we pick it up!
  let wepSlot = findCarriedWeaponSlot(view)
  if wepSlot >= 0 and wepSlot < 9 and view.selectedSlot != wepSlot:
    input.selectSlot = wepSlot.int8

  # Emergency 20 Hz creeper protection: never let a swelling creeper detonate on top of our dropped gear!
  if view.threatCreeperSwelling and task.deathPhase in [drWalk, drSweep]:
    beginCamperLure(task, view, "luring swelling creeper away from dropped gear")
    return

  case task.deathPhase
  of drInspect:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of drSiteCheck:
    let p = task.deathPos
    outQuery = some(BotQueryReq(kind: "region",
      payload: &"{p.x-1},{p.y-1},{p.z-1},{p.x+1},{p.y+1},{p.z+1}", radius: 0))

  of drWalk:
    let p = task.deathPos
    let alreadyThere = task.nearDeathSite(view)

    # Check if a live hostile is camping the death spot before we walk unarmed into its melee reach!
    if view.threatPresent and task.deathLureAttempts < 3 and task.deathSnatchGrace <= 0:
      let tx = view.x + view.threatDx.float64
      let tz = view.z + view.threatDz.float64
      let threatFromDeath = dist2(tx, tz, p.x.float64 + 0.5, p.z.float64 + 0.5)
      let unarmed = findCarriedWeaponSlot(view) < 0
      let meleeLimit = if alreadyThere and view.health > 8: 3.5'f32 else: 6.5'f32
      let camperClose =
        (view.threatCreeper and threatFromDeath <= 8.5 and view.threatDist <= 10.0'f32) or
        (unarmed and threatFromDeath <= 6.5 and view.threatDist <= meleeLimit)
      if camperClose:
        beginCamperLure(task, view,
          if view.threatCreeper: "luring camping creeper away from dropped gear"
          else: "luring corpse-camping hostile away from dropped gear")
        return

    if task.deathSnatchGrace > 0:
      dec task.deathSnatchGrace

    if alreadyThere or stepNav(view, task.nav, input, outQuery):
      task.deathSiteSeen = alreadyThere
      task.pickupTicks = 0
      task.chopTicks = 0
      task.clearCells.setLen(0)
      task.nav.radius = 0
      task.status = "sweeping dropped equipment"
      task.deathPhase = drSweep
    elif task.nav.failed:
      if task.deathRetries == 0:
        # Retry targeting the surface / water surface above `(p.x, p.z)` (items dropped underwater float up!).
        inc task.deathRetries
        task.nav = initNav(p.x.float64 + 0.5, -999.0, p.z.float64 + 0.5, 3.0)
      elif task.deathRetries == 1:
        inc task.deathRetries
        task.nav = initNav(p.x.float64 + 0.5, -999.0, p.z.float64 + 0.5, 5.0)
      else:
        task.finishDeathRecovery(false, &"Could not reach the death site at ({p.x}, {p.y}, {p.z}); keeping the death marker.")

  of drLureCamper:
    inc task.deathLureTicks
    let p = task.deathPos
    let deathCx = p.x.float64 + 0.5
    let deathCz = p.z.float64 + 0.5
    let tx = if view.threatPresent: view.x + view.threatDx.float64 else: deathCx
    let tz = if view.threatPresent: view.z + view.threatDz.float64 else: deathCz
    let threatFromDeath = dist2(tx, tz, deathCx, deathCz)
    let threatDist = if view.threatPresent: view.threatDist.float64 else: 16.0

    # Phase 1: draw the camper diagonally away from both itself and the loot pile so it chases us clear of deathPos.
    let drawnClear =
      (not view.threatCreeperSwelling) and
      ((not view.threatPresent and task.deathLureTicks >= 14) or
       (threatFromDeath >= 4.5 and threatDist >= 3.0 and task.deathLureTicks >= 18))

    if drawnClear:
      # Arc around the opposite flank back to deathPos and sprint-snatch the dropped gear!
      let vx = deathCx - tx
      let vz = deathCz - tz
      let vn = max(0.05, hypot(vx, vz))
      let side = float64(-task.deathLureSide)
      let flankX = deathCx + (-vz / vn) * 2.2 * side
      let flankZ = deathCz + (vx / vn) * 2.2 * side
      task.deathSnatchGrace = 75
      task.pickupTicks = 0
      task.chopTicks = 0
      task.clearCells.setLen(0)
      task.nav = initNav(
        if dist2(view.x, view.z, deathCx, deathCz) > 4.5: flankX else: deathCx,
        p.y.float64,
        if dist2(view.x, view.z, deathCx, deathCz) > 4.5: flankZ else: deathCz,
        1.5
      )
      task.status = "looping back around camper to snatch dropped gear"
      task.deathPhase = drSweep
      return
    if task.deathLureTicks >= 100:
      task.finishDeathRecovery(false, "A hostile stayed on the dropped gear; keeping the death marker.")
      return

    var awayX = view.x - tx
    var awayZ = view.z - tz
    let n = hypot(awayX, awayZ)
    if n > 0.05:
      awayX /= n
      awayZ /= n
    else:
      awayX = 1.0
      awayZ = 0.0
    # Blend a lateral component so we peel off the line to deathPos and stay inside finite arenas/paths.
    if view.blocked and (task.deathLureTicks mod 6 == 0):
      task.deathLureSide = -task.deathLureSide
    let side = float64(task.deathLureSide)
    let wantX = awayX * 0.78 + (-awayZ * side) * 0.62
    let wantZ = awayZ * 0.78 + (awayX * side) * 0.62
    input.yaw = chooseSafeLureYaw(view, wantX, wantZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true

  of drSweep:
    inc task.pickupTicks
    if task.nearDeathSite(view): task.deathSiteSeen = true
    if task.deathSnatchGrace > 0:
      dec task.deathSnatchGrace

    # Equip any recovered armor immediately during the sweep so corpse-campers hit armored defense!
    if hasCarriedArmor(view) and (view.tick - task.deathLastArmorTick >= 15):
      task.deathLastArmorTick = view.tick
      task.status = "equipping recovered armor"
      task.deathPhase = drEquipArmor
      return

    # If critically low HP and still unarmed with a hostile in melee reach, pull away instead of dying in a loop!
    let unarmed = findCarriedWeaponSlot(view) < 0
    if unarmed and view.health <= 8.0'f32 and view.threatPresent and view.threatDist <= 3.5'f32 and
        task.deathLureAttempts < 3:
      beginCamperLure(task, view, "backing off from camper before finishing gear pickup")
      return

    var bestDrop: Option[DropInfo]
    var bestScore = 15.0
    let p = task.deathPos
    for d in view.drops:
      if abs(d.y - view.y) > 7.5: continue
      if dist2(d.x, d.z, p.x.float64 + 0.5, p.z.float64 + 0.5) > 9.5: continue
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      if dp in task.clearCells: continue
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      let bias =
        if unarmed and (d.item.endsWith("_sword") or d.item.endsWith("_axe") or d.item == "trident"): -3.5
        elif isSalvageValuable(d.item): 0.0
        else: 2.5
      if dist + bias < bestScore:
        bestScore = dist + bias
        bestDrop = some(d)

    if bestDrop.isSome and task.pickupTicks < 220:
      let d = bestDrop.get()
      let dp: BlockPos = (floor(d.x).int, floor(d.y).int, floor(d.z).int)
      if dp != task.targetPos:
        task.targetPos = dp
        task.chopTicks = 0
      let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
      if dist <= 2.4 and abs(d.y - view.y) <= 1.2:
        aimAt(view, d.x, d.y, d.z, input)
        input.forward = 1.0'f32
        input.sprint = true
        if (view.blocked or d.y > view.y + 0.4) and view.onGround:
          input.jump = true
        inc task.chopTicks
        if task.chopTicks > 95:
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
      elif task.nav.failed:
        task.nav.radius = 0
        if task.chopTicks > 105:
          task.clearCells.add dp
          task.chopTicks = 0
      elif task.chopTicks > 105:
        task.clearCells.add dp
        task.chopTicks = 0
        task.nav.radius = 0
      return

    # If we arrived after a flank lure and haven't actually reached deathPos yet, walk directly onto deathPos first!
    if not task.deathSiteSeen and task.pickupTicks < 180:
      if dist2(task.nav.targetX, task.nav.targetZ, p.x.float64 + 0.5, p.z.float64 + 0.5) > 1.5 or task.nav.radius == 0:
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 1.5)
      discard stepNav(view, task.nav, input, outQuery)
      return
    if not task.deathSiteSeen and totalCarriedItems(view) <= task.deathStartInvCount:
      finishDeathRecovery(task, false, "Could not reach death site yet; keeping death marker to retry.")
      return

    if task.pickupTicks < 10:
      return
    task.deathPhase = drEquipArmor

  of drEquipArmor:
    let req = %*{"action": "equipArmor", "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of drClear:
    outQuery = some(BotQueryReq(kind: "clearLastDeath", payload: "", radius: 0))
