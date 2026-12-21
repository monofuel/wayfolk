## Per-tick RPG Party Mode state stepping: escort formation, defense, torching, ore assist, and drop sweeping.

import
  std/[json, math, options, strformat],
  ./[nav, party_common, types]

proc stepParty*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step RPG Party Mode by one tick (formation, leader defense, auto-torching, ore assist, drop sweeping).
  let wardenStealth = task.partyPhase == ptSneakWarden or task.partyTargetMob.kind == "warden"
  if wardenStealth:
    input.sneak = true
    input.sprint = false
    input.jump = false
  if task.waitingQueryId != 0: return
  if (view.headInWater or view.inWater) and (not wardenStealth or view.headInWater):
    input.jump = true

  # Emergency lava flee always wins.
  if view.inLava:
    let fx = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelX else: 1.0
    let fz = if abs(view.lavaRepelX) + abs(view.lavaRepelZ) > 0.01: view.lavaRepelZ else: 0.0
    input.yaw = radToDeg(arctan2(-fx, fz)).float32
    input.forward = 1.0'f32
    input.sprint = true
    input.jump = true
    return

  # Emergency 20 Hz swelling-creeper reflex: steer clear of creeper, party leader, and structures!
  if view.threatCreeperSwelling and view.threatDist <= 6.5'f32:
    let cx = view.x + view.threatDx.float64
    let cz = view.z + view.threatDz.float64
    if view.shieldBlocking and view.threatDist <= 5.0'f32:
      aimAt(view, cx, view.y + 1.0, cz, input)
      input.forward = -0.5'f32
      input.sprint = false
      return
    if view.threatDist <= 4.2'f32 and view.blocked and view.hasShieldOffhand and not task.partyShieldCooldown:
      task.partyTargetMob = HostileEntry(
        id: view.threatId.int, kind: "creeper", x: cx, y: view.y, z: cz,
        distance: view.threatDist.float64, height: 1.7, swelling: true
      )
      aimAt(view, cx, view.y + 1.0, cz, input)
      task.partyPhase = ptRaiseShield
      return
    let esc = partyCreeperEscapeVec(view, cx, cz, findLeader(view, task.partyLeader))
    input.yaw = choosePartyRetreatYaw(view, esc.x, esc.z)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true
    applyLedgeGuard(view, input)
    return

  # 20 Hz Totem swap & Cobweb/Powder-Snow escape in party mode.
  if not wardenStealth and not task.partyHasTotemOffhand and view.health <= 8.0'f32 and
      view.findSlot("totem_of_undying") >= 0 and task.partyPhase != ptEquipTotem:
    task.partyPhase = ptEquipTotem
  if not wardenStealth and view.inCobweb and view.cobwebPos.isSome and task.partyPhase != ptEquipTotem:
    let sliceSlot =
      block:
        let sw = view.findBestSword()
        if sw >= 0: sw else: view.findSlot("shears")
    if sliceSlot >= 9:
      input.swapFrom = sliceSlot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    elif sliceSlot >= 0 and view.selectedSlot != sliceSlot:
      input.selectSlot = sliceSlot.int8
    let cp = view.cobwebPos.get()
    aimAt(view, cp.x.float64 + 0.5, cp.y.float64 + 0.5, cp.z.float64 + 0.5, input)
    input.mine = true
    input.forward = 0.0'f32
    return
  if not wardenStealth and view.inPowderSnow and view.powderSnowPos.isSome and task.partyPhase != ptEquipTotem:
    let pp = view.powderSnowPos.get()
    aimAt(view, pp.x.float64 + 0.5, pp.y.float64 + 0.5, pp.z.float64 + 0.5, input)
    input.mine = true
    input.jump = true
    return

  case task.partyPhase
  of ptEquipArmor:
    let req = %*{
      "action": "equipArmor",
      "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int,
      "preferGold": view.nonOverworld
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ptEquipShield:
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $(%*{"item": "shield"}), radius: 0))

  of ptEquipTotem:
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $(%*{"item": "totem_of_undying"}), radius: 0))

  of ptDismount:
    outQuery = some(BotQueryReq(kind: "dismount", payload: "", radius: 0))

  of ptPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of ptDrinkMilk:
    outQuery = some(BotQueryReq(kind: "drinkMilk", payload: "{}", radius: 0))

  of ptDrinkPotion:
    let req = %*{"effect": task.partyPotionEffect}
    outQuery = some(BotQueryReq(kind: "drinkPotion", payload: $req, radius: 0))

  of ptEatFood:
    let req = if task.eatPrefer != "": %*{"prefer": task.eatPrefer} else: %*{}
    outQuery = some(BotQueryReq(kind: "eatFood", payload: $req, radius: 0))

  of ptRaiseShield:
    if view.threatCreeper and task.partyTargetMob.kind == "creeper":
      aimAt(view, view.x + view.threatDx.float64, view.y + 1.0, view.z + view.threatDz.float64, input)
    elif task.partyTargetMob.id > 0:
      aimAt(view, task.partyTargetMob.x, partyAimY(task.partyTargetMob), task.partyTargetMob.z, input)
    outQuery = some(BotQueryReq(kind: "raiseShield", payload: $(%*{"raise": true}), radius: 0))

  of ptLowerShield:
    outQuery = some(BotQueryReq(kind: "raiseShield", payload: $(%*{"raise": false}), radius: 0))

  of ptShootBow:
    if not hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident) or task.partyTargetMob.bowBlockedByAlly or task.partyTargetMob.projectileImmune:
      task.partyHasBow = hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident)
      task.partyPhase = if (task.partyTargetMob.bowBlockedByAlly or task.partyTargetMob.projectileImmune) and task.partyTargetMob.kind != "creeper": ptEngageMob else: ptPoll
      return
    let m = task.partyTargetMob
    aimAt(view, m.x, partyAimY(m), m.z, input)
    outQuery = some(BotQueryReq(kind: "shootBow", payload: $(%*{"id": m.id, "charge": 20}), radius: 0))

  of ptBackoffCrystal:
    inc task.partyCrystalTicks
    let c = task.partyTargetCrystal
    let d = dist3(view.x, view.y, view.z, c.x, c.y, c.z)
    if d < 8.6:
      input.yaw = choosePartyRetreatYaw(view, view.x - c.x, view.z - c.z)
      input.pitch = 0'f32
      input.forward = 1.0'f32
      input.sprint = not view.shieldBlocking
      if view.blocked and view.onGround:
        input.jump = true
    else:
      aimAt(view, c.x, c.y + 1.0, c.z, input)
      input.forward = 0.0'f32
    applyLedgeGuard(view, input)
    if (d >= 8.5 and c.visible and hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident) and
        view.tick - task.partyLastShotTick >= 16 and task.partyCrystalTicks >= 4) or task.partyCrystalTicks >= 14:
      task.partyCrystalTicks = 0
      task.partyPhase = ptPoll

  of ptSnipeCrystal:
    let c = task.partyTargetCrystal
    let d = dist3(view.x, view.y, view.z, c.x, c.y, c.z)
    if d < 7.5 or not hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident):
      task.partyCrystalTicks = 0
      task.partyPhase = if d < 7.5: ptBackoffCrystal else: ptPoll
      return
    aimAt(view, c.x, c.y + 1.0, c.z, input)
    outQuery = some(BotQueryReq(kind: "shootBow", payload: $(%*{"id": c.id, "charge": 20}), radius: 0))

  of ptEvadeCloud:
    inc task.partyCloudTicks
    let ax = view.x - task.partyCloudX
    let az = view.z - task.partyCloudZ
    let dCloud = hypot(ax, az)
    input.yaw = chooseSafeDirectionYaw(view, ax, az)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = not view.shieldBlocking
    if view.blocked and view.onGround:
      input.jump = true
    applyLedgeGuard(view, input)
    if dCloud >= task.partyCloudRadius + 1.85 or task.partyCloudTicks >= 16:
      task.partyInHarmCloud = false
      task.partyPhase = ptPoll

  of ptKiteCreeper:
    inc task.partyRetreatTicks
    let cx = if view.threatCreeper: view.x + view.threatDx.float64 else: task.partyTargetMob.x
    let cy = (if view.threatCreeper: view.y else: task.partyTargetMob.y) + 1.0
    let cz = if view.threatCreeper: view.z + view.threatDz.float64 else: task.partyTargetMob.z
    let liveDist = if view.threatCreeper: view.threatDist.float64 else: dist2(view.x, view.z, cx, cz)
    let esc = partyCreeperEscapeVec(view, cx, cz, findLeader(view, task.partyLeader))
    let openEscape =
      block:
        var ok = false
        let en = hypot(esc.x, esc.z)
        if en < 0.05:
          ok = view.safeDirMask != 0'u8
        else:
          const compassDirs = [
            (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
            (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
          ]
          let dx = esc.x / en
          let dz = esc.z / en
          for i, d in compassDirs:
            if (view.safeDirMask and (1'u8 shl i)) != 0'u8 and d[0] * dx + d[1] * dz >= -0.25:
              ok = true
              break
        ok
    let trulyCornered = (not openEscape) or
      (view.blocked and not view.nearStructure and task.partyRetreatTicks >= 5) or
      (task.partyRetreatTicks >= 16 and liveDist <= 4.2 and not view.nearStructure)

    if view.shieldBlocking:
      if view.threatCreeperSwelling and liveDist <= 5.5 and trulyCornered:
        aimAt(view, cx, cy, cz, input)
        input.forward = -0.5'f32
        input.sprint = false
        return
      task.partyPhase = ptLowerShield
      return
    if view.threatCreeperSwelling and liveDist <= 5.2 and trulyCornered and
        view.hasShieldOffhand and not task.partyShieldCooldown:
      aimAt(view, cx, cy, cz, input)
      task.partyPhase = ptRaiseShield
      return

    input.yaw = choosePartyRetreatYaw(view, esc.x, esc.z)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true
    applyLedgeGuard(view, input)

    # Re-poll promptly once bow shot cooldown is ready at safe range, if another mob is closer, or after ~14 ticks.
    let minKiteBow = if task.partyTargetMob.charged: 8.5 else: 5.0
    let bowReady = task.partyHasBow and not view.threatCreeperSwelling and liveDist >= minKiteBow and (view.tick - task.partyLastShotTick >= 16)
    let staleCreeperPoll = (not view.threatCreeper) and (not view.threatCreeperSwelling) and task.partyRetreatTicks >= 10
    if (bowReady and task.partyRetreatTicks >= 4) or staleCreeperPoll or task.partyRetreatTicks >= 16:
      task.partyRetreatTicks = 0
      task.partyPhase = ptPoll

  of ptSneakWarden:
    inc task.partyRetreatTicks
    let awayX = view.x - task.partyTargetMob.x
    let awayZ = view.z - task.partyTargetMob.z
    let liveDist = dist2(view.x, view.z, task.partyTargetMob.x, task.partyTargetMob.z)
    input.yaw = choosePartyRetreatYaw(view, awayX, awayZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sneak = true
    input.sprint = false
    input.jump = false
    if liveDist >= 24.0 or task.partyRetreatTicks >= 20:
      task.partyRetreatTicks = 0
      task.partyPhase = ptPoll

  of ptRetreat:
    inc task.partyRetreatTicks
    let tx = if view.threatPresent: view.x + view.threatDx.float64 else: task.partyTargetMob.x
    let tz = if view.threatPresent: view.z + view.threatDz.float64 else: task.partyTargetMob.z
    let esc = partyCreeperEscapeVec(view, tx, tz, findLeader(view, task.partyLeader))
    input.yaw = choosePartyRetreatYaw(view, esc.x, esc.z)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true
    applyLedgeGuard(view, input)
    if task.partyRetreatTicks >= 24:
      task.partyRetreatTicks = 0
      task.partyPhase = ptPoll

  of ptPlaceTorch:
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    aimAt(view, bx.float64 + 0.5, by.float64, bz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": bx, "y": by, "z": bz, "item": "torch"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of ptScanOre:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: task.partyOreTarget, radius: 10))

  of ptWalkOre:
    if task.partyOrePos.isNone:
      task.partyPhase = ptFollowLeader
      return
    let op = task.partyOrePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, op.x.float64 + 0.5, op.y.float64 + 0.5, op.z.float64 + 0.5)
    if d <= 4.1 or stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.partyPhase = ptMineOre
    elif task.nav.failed:
      task.partyOrePos = none(BlockPos)
      task.partyPhase = ptFollowLeader

  of ptMineOre:
    if task.partyOrePos.isNone:
      task.partyPhase = ptFollowLeader
      return
    let op = task.partyOrePos.get()
    let pick = view.findBestPickaxe()
    if pick >= 0 and pick <= 8 and view.selectedSlot != pick:
      input.selectSlot = pick.int8
    elif pick >= 9:
      input.swapFrom = pick.int8
      input.swapTo = 0
      return
    aimAt(view, op.x.float64 + 0.5, op.y.float64 + 0.5, op.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == op and view.lookBlock != "air":
      input.mine = true
      if task.chopTicks > 120:
        task.partyOrePos = none(BlockPos)
        task.partyPhase = ptFollowLeader
    elif task.chopTicks >= 6:
      inc task.partyOresMined
      task.partyOrePos = none(BlockPos)
      task.pickupTicks = 0
      task.partyPhase = ptSweepDrop

  of ptSweepDrop:
    inc task.pickupTicks
    let leaderOpt = findLeader(view, task.partyLeader)
    let ax = if leaderOpt.isSome: leaderOpt.get().x else: view.x
    let az = if leaderOpt.isSome: leaderOpt.get().z else: view.z
    var bestD = 1e18
    var chosen = none(DropInfo)
    for d in view.drops:
      if dist2(ax, az, d.x, d.z) <= 8.5:
        let dd = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
        if dd < bestD:
          bestD = dd
          chosen = some(d)
    if chosen.isNone or task.pickupTicks > 60:
      task.partyPhase = ptFollowLeader
      return
    let drop = chosen.get()
    if dist2(task.nav.targetX, task.nav.targetZ, drop.x, drop.z) > 0.8 or task.nav.radius == 0:
      task.nav = initNav(drop.x, drop.y, drop.z, 0.7)
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.partyPhase = ptFollowLeader

  of ptEngageMob:
    let m = task.partyTargetMob
    if m.kind == "creeper":
      task.partyPhase = ptKiteCreeper
      return
    let wep = findPartyWeapon(view)
    if wep >= 0 and wep <= 8 and view.selectedSlot != wep:
      input.selectSlot = wep.int8
    elif wep >= 9:
      input.swapFrom = wep.int8
      input.swapTo = 0
      return
    let d = dist3(view.x, view.y, view.z, m.x, m.y, m.z)
    let reach = if m.kind in ["phantom", "vex", "drowned"]: 3.05 else: 2.85
    if m.visible:
      task.combatNavFails = 0
    if d <= reach and m.visible:
      task.partyPhase = ptAttackMob
      return

    # Route cleanly around cave walls, cobble pillars, and doorways with real A* stepNav;
    # weave laterally when closing shieldless on a visible ranged threat across open ground.
    let shieldlessRangedDodge = m.ranged and m.kind in ["skeleton", "stray", "pillager", "drowned"] and
      not view.shieldBlocking and m.visible and not view.blocked and d > 3.0 and not view.inWater
    let needNav = (not m.flying) and (not shieldlessRangedDodge) and ((not m.visible) or view.blocked or d > 5.5)
    var directApproach = not needNav
    if needNav:
      let navRad = if m.visible: 1.4 else: 0.5
      if task.nav.radius == 0 or abs(task.nav.radius - navRad) > 0.2 or
          dist2(task.nav.targetX, task.nav.targetZ, m.x, m.z) > 1.5:
        task.nav = initNav(m.x, m.y, m.z, navRad)
      if stepNav(view, task.nav, input, outQuery):
        directApproach = true
      elif task.nav.failed:
        if not m.visible:
          inc task.combatNavFails
          task.nav.radius = 0
          if task.combatNavFails >= 2:
            if m.id notin task.combatUnreachableIds:
              task.combatUnreachableIds.add m.id
            task.combatNavFails = 0
            task.partyTargetMob = HostileEntry()
          task.partyPhase = ptPoll
          return
        directApproach = true
      else:
        if view.shieldBlocking:
          input.sprint = false
        if m.visible and not view.blocked:
          let navYaw = input.yaw
          var aimIn = input
          aimAt(view, m.x, partyAimY(m), m.z, aimIn)
          var diff = abs(aimIn.yaw - navYaw)
          if diff > 180.0'f32: diff = 360.0'f32 - diff
          if d <= 3.5 or (view.shieldBlocking and diff <= 55.0'f32):
            input.yaw = aimIn.yaw
            input.pitch = aimIn.pitch
    if directApproach:
      aimAt(view, m.x, partyAimY(m), m.z, input)
      input.forward = 1.0'f32
      input.sprint = (d > 3.5 or shieldlessRangedDodge) and not view.shieldBlocking and not task.partyBlinded
      if shieldlessRangedDodge:
        let pref = if ((view.tick div 10) mod 2) == 0: 1.0 else: -1.0
        if isStrafeDirSafe(view, input.yaw, pref):
          input.strafe = (0.7 * pref).float32
        elif isStrafeDirSafe(view, input.yaw, -pref):
          input.strafe = (-0.7 * pref).float32
      elif m.kind == "evoker" and d > 4.5:
        let pref = if ((view.tick div 10) mod 2) == 0: 1.0 else: -1.0
        if isStrafeDirSafe(view, input.yaw, pref):
          input.strafe = (0.4 * pref).float32
      elif m.bowBlockedByAlly:
        let pref = if ((view.tick div 14) mod 2) == 0: 1.0 else: -1.0
        if isStrafeDirSafe(view, input.yaw, pref):
          input.strafe = (0.7 * pref).float32
        elif isStrafeDirSafe(view, input.yaw, -pref):
          input.strafe = (-0.7 * pref).float32
      if (view.blocked and view.onGround) or view.inWater:
        input.jump = true
    applyLedgeGuard(view, input)

    let pollInterval = if m.flying: 4 else: 8
    if not task.nav.waitingPath and view.tick - task.partyLastPollTick >= pollInterval:
      task.partyPhase = ptPoll

  of ptAttackMob:
    let m = task.partyTargetMob
    let wep = findPartyWeapon(view)
    if wep >= 0 and wep <= 8 and view.selectedSlot != wep:
      input.selectSlot = wep.int8
    elif wep >= 9:
      input.swapFrom = wep.int8
      input.swapTo = 0
      return
    aimAt(view, m.x, partyAimY(m), m.z, input)
    let d = dist3(view.x, view.y, view.z, m.x, m.y, m.z)
    let maxAttackDist = if m.kind in ["phantom", "vex", "drowned"]: 3.15 else: 2.95
    if d > maxAttackDist or not m.visible:
      task.partyPhase = ptEngageMob
      return

    let ticksSince = view.tick - task.partyLastAttackTick
    let needTicks = partyWeaponCooldownTicks(view)
    if ticksSince < needTicks or task.partyAttackCharge < 0.9:
      # Full-charge melee cadence: raise shield against ranged threats or space cleanly against melee/cave spiders.
      if isPartyShieldUseful(m) and view.hasShieldOffhand and
          not task.partyShieldCooldown and not view.shieldBlocking:
        task.partyPhase = ptRaiseShield
        return
      if not view.inWater:
        let idealMin =
          if m.kind in ["witch", "evoker"]: 1.65
          elif m.baby or m.kind == "cave_spider": 2.45
          else: 2.15
        if d < idealMin:
          let strafePref = if (task.partyHits mod 2) == 0: 1.0 else: -1.0
          if isBackpedalDirSafe(view, input.yaw):
            input.forward = -0.85'f32
            if isStrafeDirSafe(view, input.yaw, strafePref):
              input.strafe = (0.45 * strafePref).float32
            elif isStrafeDirSafe(view, input.yaw, -strafePref):
              input.strafe = (-0.45 * strafePref).float32
          else:
            input.forward = 0.0'f32
            if isStrafeDirSafe(view, input.yaw, strafePref):
              input.strafe = (0.7 * strafePref).float32
            elif isStrafeDirSafe(view, input.yaw, -strafePref):
              input.strafe = (-0.7 * strafePref).float32
        elif d > 2.65:
          input.forward = 0.65'f32
        applyLedgeGuard(view, input)
      if view.tick - task.partyLastPollTick >= 5 or (ticksSince >= needTicks and view.tick - task.partyLastPollTick >= 2):
        task.partyPhase = ptPoll
      return

    outQuery = some(BotQueryReq(kind: "attackEntity", payload: $(%*{"id": m.id}), radius: 0))

  of ptFollowLeader:
    # Periodic poll for leader threats, blockLight==0 torching, food, and mine_assist ore scans.
    let pollInterval = if task.partyRole == "vanguard" or view.threatPresent: 10 else: 20
    if view.tick - task.partyLastPollTick >= pollInterval:
      task.partyPhase = ptPoll
      return

    # Quartermaster / buddy sweeps nearby stray drops while in formation.
    if task.partyRole in ["quartermaster", "buddy"] and view.drops.len > 0:
      let leaderOpt = findLeader(view, task.partyLeader)
      let ax = if leaderOpt.isSome: leaderOpt.get().x else: view.x
      let az = if leaderOpt.isSome: leaderOpt.get().z else: view.z
      for d in view.drops:
        if dist2(ax, az, d.x, d.z) <= 6.5 and dist2(view.x, view.z, d.x, d.z) <= 7.0:
          task.pickupTicks = 0
          task.nav.radius = 0
          task.partyPhase = ptSweepDrop
          return

    let leaderOpt = findLeader(view, task.partyLeader)
    if leaderOpt.isNone:
      task.status = &"waiting for party leader {task.partyLeader}"
      return
    let p = leaderOpt.get()
    let d2 = dist2(view.x, view.z, p.x, p.z)
    let dy = abs(view.y - p.y)
    # Deterministic left/right shoulder formation offset when multiple Wayfolk bots escort the same leader,
    # keeping companions cleanly separated (~3.0+ blocks apart) so they never crowd or block bow sightlines.
    let formSlot = partyCompanionRank(view, task.partyLeader, p.x, p.z)
    let baseAngle =
      if formSlot.count >= 2:
        # Distinct flanking shoulders around leader: rank 0 -> left (-60 deg), rank 1 -> right (+60 deg), etc.
        let side = if (formSlot.rank mod 2) == 0: -1.0 else: 1.0
        let ring = (formSlot.rank div 2).float64
        side * (1.05 + ring * 0.65)
      else:
        arctan2(view.z - p.z, view.x - p.x)
    let slotRadius = if formSlot.count >= 2: 3.4 + (formSlot.rank div 2).float64 * 0.9 else: PartyFormationMin
    var goalX =
      if formSlot.count >= 2: p.x + cos(baseAngle) * slotRadius
      else:
        let vx = view.x - p.x
        let vz = view.z - p.z
        let norm = max(0.01, hypot(vx, vz))
        p.x + (vx / norm) * PartyFormationMin
    var goalZ =
      if formSlot.count >= 2: p.z + sin(baseAngle) * slotRadius
      else:
        let vx = view.x - p.x
        let vz = view.z - p.z
        let norm = max(0.01, hypot(vx, vz))
        p.z + (vz / norm) * PartyFormationMin
    # Soft teammate separation push if another party companion is standing right on top of us.
    var mateTooClose = false
    for mate in view.companions:
      if mate.id == view.entityId or not mate.inSameParty or mate.id == p.id: continue
      let md = dist2(view.x, view.z, mate.x, mate.z)
      if md < 2.2:
        mateTooClose = true
        let mx = view.x - mate.x
        let mz = view.z - mate.z
        let mn = max(0.05, hypot(mx, mz))
        goalX += (mx / mn) * 1.4
        goalZ += (mz / mn) * 1.4
    let dGoal = dist2(view.x, view.z, goalX, goalZ)
    if d2 > PartyFormationMax or dy > 2.5 or (formSlot.count >= 2 and dGoal > 1.8) or mateTooClose:
      let goalY = if task.partySkyLight > 0 and dy <= 4.0: -999.0 else: p.y
      task.nav.targetX = goalX
      task.nav.targetY = goalY
      task.nav.targetZ = goalZ
      task.nav.radius = if formSlot.count >= 2: 1.2 else: 2.0
      discard stepNav(view, task.nav, input, outQuery)
    else:
      aimAt(view, p.x, p.y + EyeHeight, p.z, input)
