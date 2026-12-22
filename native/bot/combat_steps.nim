## Per-tick hostile combat execution, kiting, ranged tactics, and shelter retreat.

import
  std/[json, math, options, strformat],
  ./[combat_common, combat_wall_off, nav, types]

proc stepCombat*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step hostile combat, shield defense, creeper kiting, Warden stealth, or gear-aware shelter retreat by one tick.
  let wardenStealth = task.combatPhase == cbSneakWarden or task.combatTarget.kind == "warden"
  if wardenStealth:
    input.sneak = true
    input.sprint = false
    input.jump = false
  if task.waitingQueryId != 0: return
  let divingUnderwaterTarget = view.inWater and not task.combatNeedAir and task.combatAirSupply >= 150 and
    task.combatPhase in [cbEngage, cbAttack, cbPoll] and
    task.combatTarget.kind in ["guardian", "elder_guardian", "drowned"] and
    task.combatTarget.y < view.y - 0.6
  if view.inWater and (not wardenStealth or view.headInWater) and not divingUnderwaterTarget:
    input.jump = true
  if view.tick >= task.deadlineTick:
    if task.combatDefeated > 0:
      finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")
    elif task.combatRetreatTicks > 0 or task.combatCreeperBackoffTicks > 0:
      finishCombat(task, true, "Retreated to safety away from hostile mobs.")
    else:
      finishCombat(task, true, "Finished defending the area.")
    return

  # Emergency 20 Hz reflex: if a creeper begins swelling (or closes in open view near base structures), immediately kite away!
  let routingAroundWallForBow = task.combatPhase == cbEngage and task.combatTarget.kind == "creeper" and
    not task.combatTarget.visible and task.combatHasBow
  let urgentCreeperNow = view.threatCreeperSwelling or
    (not wardenStealth and not routingAroundWallForBow and view.threatCreeper and view.nearStructure and
      ((not task.combatHasBow and view.threatDist <= 6.5'f32) or view.threatDist <= 4.6'f32))
  if urgentCreeperNow and task.combatPhase notin [cbKiteCreeper, cbRaiseShield]:
    task.combatTarget = HostileEntry(
      id: view.threatId.int, kind: "creeper",
      x: view.x + view.threatDx.float64, y: view.y, z: view.z + view.threatDz.float64,
      distance: view.threatDist.float64, height: 1.7, swelling: view.threatCreeperSwelling
    )
    task.combatRetreatTicks = 0
    task.combatPhase = cbKiteCreeper

  # 20 Hz Totem of Undying emergency swap: if HP drops <= 8 while carrying a Totem, arm it into offhand immediately!
  if not wardenStealth and not task.combatHasTotemOffhand and view.health <= 8.0'f32 and
      view.findSlot("totem_of_undying") >= 0 and task.combatPhase != cbEquipTotem:
    task.combatPhase = cbEquipTotem

  # 20 Hz Cobweb slicing & Powder-Snow escape: immediately slice entangling cobwebs with sword/shears instead of stalling!
  if not wardenStealth and view.inCobweb and view.cobwebPos.isSome and task.combatPhase != cbEquipTotem:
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
  if not wardenStealth and view.inPowderSnow and view.powderSnowPos.isSome and task.combatPhase != cbEquipTotem:
    let pp = view.powderSnowPos.get()
    aimAt(view, pp.x.float64 + 0.5, pp.y.float64 + 0.5, pp.z.float64 + 0.5, input)
    input.mine = true
    input.jump = true
    return

  # Keep best melee weapon selected when not firing a bow/sniping crystals or sneaking silently away from a Warden.
  if task.combatPhase notin [cbShootBow, cbSnipeCrystal, cbSneakWarden] and not wardenStealth:
    let wepSlot = findBestWeaponSlot(view)
    if wepSlot >= 9:
      input.swapFrom = wepSlot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    elif wepSlot >= 0 and view.selectedSlot != wepSlot:
      input.selectSlot = wepSlot.int8

  # P1 cave wall-off reflex (#147): seal a confined tunnel when overwhelmed by a swarm.
  if task.combatPhase notin [cbWallOff, cbRetreat] and wallOffTriggered(view, task):
    task.combatPhase = cbWallOff
    task.combatWallOffPlaced = 0

  case task.combatPhase
  of cbEquipArmor, cbPostEquipArmor:
    let req = %*{
      "action": "equipArmor",
      "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int,
      "preferGold": view.nonOverworld or task.combatHasPiglin
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cbEquipShield:
    let req = %*{"item": "shield"}
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $req, radius: 0))

  of cbEquipTotem:
    let req = %*{"item": "totem_of_undying"}
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $req, radius: 0))

  of cbDismount:
    outQuery = some(BotQueryReq(kind: "dismount", payload: "", radius: 0))

  of cbThrowPearl:
    outQuery = some(BotQueryReq(kind: "throwEnderPearl", payload: "{}", radius: 0))

  of cbDrinkMilk:
    outQuery = some(BotQueryReq(kind: "drinkMilk", payload: "{}", radius: 0))

  of cbDrinkPotion:
    let req = %*{"effect": task.combatPotionEffect}
    outQuery = some(BotQueryReq(kind: "drinkPotion", payload: $req, radius: 0))

  of cbEatFood:
    let req = if task.combatEatPrefer != "": %*{"prefer": task.combatEatPrefer} else: %*{}
    outQuery = some(BotQueryReq(kind: "eatFood", payload: $req, radius: 0))

  of cbRaiseShield:
    if view.threatCreeper and task.combatTarget.kind == "creeper":
      aimAt(view, view.x + view.threatDx.float64, view.y + 1.0, view.z + view.threatDz.float64, input)
    else:
      aimAt(view, task.combatTarget.x, targetAimY(task.combatTarget), task.combatTarget.z, input)
    let req = %*{"raise": true}
    outQuery = some(BotQueryReq(kind: "raiseShield", payload: $req, radius: 0))

  of cbLowerShield:
    let req = %*{"raise": false}
    outQuery = some(BotQueryReq(kind: "raiseShield", payload: $req, radius: 0))

  of cbDeflect:
    aimAt(view, task.combatFireballX, task.combatFireballY, task.combatFireballZ, input)
    let req = %*{"id": task.combatFireballId}
    outQuery = some(BotQueryReq(kind: "deflectProjectile", payload: $req, radius: 0))

  of cbEvadeCloud:
    inc task.combatCloudTicks
    let ax = view.x - task.combatCloudX
    let az = view.z - task.combatCloudZ
    let dCloud = hypot(ax, az)
    input.yaw = chooseSafeDirectionYaw(view, ax, az)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = not view.shieldBlocking
    if view.blocked and view.onGround:
      input.jump = true
    applyLedgeGuard(view, input)
    if dCloud >= task.combatCloudRadius + 1.85 or task.combatCloudTicks >= 16:
      task.combatInHarmCloud = false
      task.combatPhase = cbPoll

  of cbBackoffCrystal:
    inc task.combatCrystalTicks
    let c = task.combatTargetCrystal
    let d = dist3(view.x, view.y, view.z, c.x, c.y, c.z)
    var awayX = view.x - c.x
    var awayZ = view.z - c.z
    if abs(awayX) + abs(awayZ) < 0.05:
      awayX = 1.0
      awayZ = 0.0
    if task.combatCloudRadius > 0.1:
      let cx = view.x - task.combatCloudX
      let cz = view.z - task.combatCloudZ
      let dc = hypot(cx, cz)
      if dc < task.combatCloudRadius + 2.5 and dc > 0.05:
        let an = max(0.05, hypot(awayX, awayZ))
        let ax = awayX / an
        let az = awayZ / an
        let ux = cx / dc
        let uz = cz / dc
        if ax * ux + az * uz < -0.2:
          # Crystal and lingering cloud are on opposite sides: peel perpendicularly around the cloud!
          let p1x = -az
          let p1z = ax
          let p2x = az
          let p2z = -ax
          let b1 = 1'u8 shl nearestCompassIdx(p1x, p1z)
          let b2 = 1'u8 shl nearestCompassIdx(p2x, p2z)
          let use2 = (view.safeDirMask and b1) == 0'u8 and (view.safeDirMask and b2) != 0'u8
          awayX = if use2: p2x else: p1x
          awayZ = if use2: p2z else: p1z
        else:
          awayX = ax + ux * 1.2
          awayZ = az + uz * 1.2
    if d < 8.6:
      input.yaw = chooseSafeRetreatYaw(view, awayX, awayZ)
      input.pitch = 0'f32
      input.forward = 1.0'f32
      input.sprint = not view.shieldBlocking
      if view.blocked and view.onGround:
        input.jump = true
    elif not c.visible:
      # Strafe sideways around an obsidian pillar to open a clean bow sightline while keeping >= 8.5 blocks away.
      let pref = if ((view.tick div 18) mod 2) == 0: 1.0 else: -1.0
      let sx = -awayZ * pref
      let sz = awayX * pref
      input.yaw = chooseSafeRetreatYaw(view, sx, sz)
      input.pitch = 0'f32
      input.forward = 1.0'f32
      input.sprint = false
      if view.blocked and view.onGround:
        input.jump = true
    else:
      aimAt(view, c.x, c.y + 1.0, c.z, input)
      input.forward = 0.0'f32
    applyLedgeGuard(view, input)
    let readyShot = d >= 8.5 and c.visible and hasBowAndArrows(view, task.combatHasLoyaltyTrident) and
      (view.tick - task.combatLastShotTick >= 16)
    if (readyShot and task.combatCrystalTicks >= 4) or task.combatCrystalTicks >= 14:
      task.combatCrystalTicks = 0
      task.combatPhase = cbPoll

  of cbSnipeCrystal:
    let c = task.combatTargetCrystal
    let d = dist3(view.x, view.y, view.z, c.x, c.y, c.z)
    if d < 7.5 or not hasBowAndArrows(view, task.combatHasLoyaltyTrident):
      task.combatCrystalTicks = 0
      task.combatPhase = if d < 7.5: cbBackoffCrystal else: cbPoll
      return
    aimAt(view, c.x, c.y + 1.0, c.z, input)
    let req = %*{"id": c.id, "charge": 20}
    outQuery = some(BotQueryReq(kind: "shootBow", payload: $req, radius: 0))

  of cbFindShelter:
    let req =
      if task.combatTarget.kind == "enderman": $(%*{"allowOpenRoof": true, "maxRoofHeight": 2})
      elif task.combatTarget.kind == "phantom": $(%*{"allowOpenRoof": true})
      else: ""
    let rad = if task.combatTarget.kind == "enderman": 10 else: 16
    outQuery = some(BotQueryReq(kind: "findShelter", payload: req, radius: rad))

  of cbWalkShelter:
    inc task.combatRetreatTicks
    if task.combatShelterInside.isNone:
      task.combatPhase = cbRetreat
      return
    let ip = task.combatShelterInside.get()
    let insideDist = dist2(view.x, view.z, ip.x.float64 + 0.5, ip.z.float64 + 0.5)
    let stopDist = if task.combatShelterDoor.isSome: 1.6 else: 0.45
    if insideDist <= stopDist and abs(view.y - ip.y.float64) <= 1.5:
      if task.combatTarget.kind == "enderman" and not task.combatUnarmed:
        task.combatUnderRoof = true
        task.status = "fighting Enderman from under 2-block roof"
        task.combatPhase = cbPoll
      elif task.combatShelterDoor.isSome:
        task.combatPhase = cbCloseShelterDoor
      else:
        finishCombat(task, true, "Ducked under overhead roof cover safe from the phantom.")
      return
    if task.combatShelterDoor.isSome:
      let dp = task.combatShelterDoor.get()
      let doorDist = dist3(view.x, view.y + EyeHeight, view.z, dp.x.float64 + 0.5, dp.y.float64 + 0.5, dp.z.float64 + 0.5)
      if not task.combatShelterDoorOpen and doorDist <= 3.6:
        task.combatPhase = cbOpenShelterDoor
        return
    if stepNav(view, task.nav, input, outQuery):
      if insideDist <= stopDist:
        if task.combatTarget.kind == "enderman" and not task.combatUnarmed:
          task.combatUnderRoof = true
          task.combatPhase = cbPoll
        elif task.combatShelterDoor.isSome:
          task.combatPhase = cbCloseShelterDoor
        else:
          finishCombat(task, true, "Ducked under overhead roof cover safe from the phantom.")
      else:
        task.nav = initNav(ip.x.float64 + 0.5, ip.y.float64, ip.z.float64 + 0.5, if task.combatShelterDoor.isSome: 0.8 else: 0.4)
    elif task.nav.failed or task.combatRetreatTicks > 110:
      task.combatShelterDoor = none(BlockPos)
      task.combatShelterInside = none(BlockPos)
      task.combatRetreatTicks = 0
      if task.combatTarget.kind in ["phantom", "enderman"] and not task.combatUnarmed:
        task.combatPhase = cbPoll
      else:
        task.combatPhase = cbRetreat

  of cbOpenShelterDoor:
    if task.combatShelterDoor.isNone:
      task.combatPhase = cbRetreat
      return
    let dp = task.combatShelterDoor.get()
    aimAt(view, dp.x.float64 + 0.5, dp.y.float64 + 0.5, dp.z.float64 + 0.5, input)
    let req = %*{"action": "openDoor", "x": dp.x, "y": dp.y, "z": dp.z}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cbCloseShelterDoor:
    if task.combatShelterDoor.isNone:
      finishCombat(task, true, "Retreated inside a shelter.")
      return
    let dp = task.combatShelterDoor.get()
    aimAt(view, dp.x.float64 + 0.5, dp.y.float64 + 0.5, dp.z.float64 + 0.5, input)
    let req = %*{"action": "closeDoor", "x": dp.x, "y": dp.y, "z": dp.z}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cbPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of cbKiteCreeper:
    inc task.combatRetreatTicks
    inc task.combatCreeperBackoffTicks
    # Sprint away from the creeper AND away from nearby chests/buildings so nothing gets cratered!
    var awayX =
      if view.threatCreeper: -view.threatDx.float64
      else: view.x - task.combatTarget.x
    var awayZ =
      if view.threatCreeper: -view.threatDz.float64
      else: view.z - task.combatTarget.z
    if abs(awayX) + abs(awayZ) < 0.05:
      awayX = 1.0
      awayZ = 0.0
    else:
      let n = hypot(awayX, awayZ)
      awayX /= n
      awayZ /= n
    if view.nearStructure:
      let sn = hypot(view.structDx, view.structDz)
      if sn > 0.05:
        let sx = -view.structDx / sn
        let sz = -view.structDz / sn
        let align = awayX * sx + awayZ * sz
        if align < -0.35:
          # Bot is between a structure and the creeper: peel perpendicularly away from the wall onto an open flank!
          let p1x = -awayZ
          let p1z = awayX
          let p2x = awayZ
          let p2z = -awayX
          let b1 = 1'u8 shl nearestCompassIdx(p1x, p1z)
          let b2 = 1'u8 shl nearestCompassIdx(p2x, p2z)
          let ok1 = (view.safeDirMask and b1) != 0'u8
          let ok2 = (view.safeDirMask and b2) != 0'u8
          let s1 = p1x * sx + p1z * sz
          let s2 = p2x * sx + p2z * sz
          let use2 = ok2 and ((not ok1) or (s2 > s1))
          let px = if use2: p2x else: p1x
          let pz = if use2: p2z else: p1z
          awayX = sx * 0.25 + px * 1.0
          awayZ = sz * 0.25 + pz * 1.0
        else:
          awayX = awayX * 1.4 + sx * 0.9
          awayZ = awayZ * 1.4 + sz * 0.9

    # Only hold/raise shield against a swelling creeper when truly cornered (no open escape dir or pinned away from structures);
    # whenever an open escape route exists (especially near structures!), immediately lower any raised shield and sprint clear to cancel the fuse!
    let liveDist = if view.threatCreeper: view.threatDist.float64 else: dist2(view.x, view.z, task.combatTarget.x, task.combatTarget.z)
    let cx = if view.threatCreeper: view.x + view.threatDx.float64 else: task.combatTarget.x
    let cy = (if view.threatCreeper: view.y else: task.combatTarget.y) + 1.0
    let cz = if view.threatCreeper: view.z + view.threatDz.float64 else: task.combatTarget.z
    let openEscape = hasOpenEscapeDir(view, awayX, awayZ)
    let trulyCornered = (not openEscape) or
      (view.blocked and not view.nearStructure and task.combatRetreatTicks >= 5) or
      (task.combatRetreatTicks >= 16 and liveDist <= 4.2 and not view.nearStructure)
    if view.shieldBlocking:
      if view.threatCreeperSwelling and liveDist <= 5.5 and trulyCornered:
        aimAt(view, cx, cy, cz, input)
        input.forward = -0.5'f32
        input.sprint = false
        return
      task.combatPhase = cbLowerShield
      return
    if view.threatCreeperSwelling and liveDist <= 5.2 and trulyCornered and
        view.hasShieldOffhand and not task.combatShieldCooldown:
      aimAt(view, cx, cy, cz, input)
      task.combatPhase = cbRaiseShield
      return

    let minKiteBow = if task.combatTarget.charged: 8.5 else: 4.8
    let holdAimDist = if task.combatTarget.charged: 10.5 elif view.nearStructure: 8.5 else: 6.2
    let holdForNextShot = hasBowAndArrows(view, task.combatHasLoyaltyTrident) and
      not view.threatCreeperSwelling and task.combatTarget.visible and liveDist >= holdAimDist
    if holdForNextShot:
      # Hold steady line-of-sight at safe ranged distance during bow cooldown instead of backing into a house doorway/wall!
      aimAt(view, cx, cy, cz, input)
      input.forward = 0.0'f32
      input.sprint = false
    else:
      input.yaw = chooseSafeRetreatYaw(view, awayX, awayZ)
      input.pitch = 0'f32
      input.forward = 1.0'f32
      input.sprint = true
      if view.blocked and view.onGround:
        input.jump = true
    applyLedgeGuard(view, input)

    let kiteSafeDist = if task.combatTarget.charged: CreeperSafeDist + 5.0 else: CreeperSafeDist
    let kiteExitDist = if task.combatTarget.charged: 20.0 else: 15.0
    let rangedReady = hasBowAndArrows(view, task.combatHasLoyaltyTrident) and
      not view.threatCreeperSwelling and liveDist >= minKiteBow and view.tick - task.combatLastShotTick >= 12
    let tridentWaitPoll = task.combatTridentInFlight and task.combatRetreatTicks >= 8 and not view.threatCreeperSwelling
    let freshStalePoll = (not view.threatCreeper) and (not view.threatCreeperSwelling) and task.combatRetreatTicks >= 10
    if (rangedReady and (holdForNextShot or task.combatRetreatTicks >= 4)) or tridentWaitPoll or freshStalePoll:
      task.combatRetreatTicks = 0
      task.combatPhase = cbPoll
    elif task.combatRetreatTicks >= 18:
      if liveDist >= kiteSafeDist and not view.threatCreeperSwelling and not view.nearStructure:
        if hasBowAndArrows(view, task.combatHasLoyaltyTrident) or task.combatTridentInFlight or hasNonCreeperHostile(task.combatHostiles):
          task.combatRetreatTicks = 0
          task.combatPhase = cbPoll
        elif liveDist >= kiteExitDist or task.combatCreeperBackoffTicks >= 70:
          finishCombat(task, true, if task.combatTarget.charged: "Kept well clear of the Charged Creeper without letting it detonate."
            else: "Kept clear of the creeper without letting it detonate.")
        else:
          task.combatRetreatTicks = 0
          task.combatPhase = cbPoll
      elif task.combatRetreatTicks >= 32:
        task.combatRetreatTicks = 0
        task.combatPhase = cbPoll

  of cbSneakWarden:
    inc task.combatRetreatTicks
    let awayX = view.x - task.combatTarget.x
    let awayZ = view.z - task.combatTarget.z
    let liveDist = dist2(view.x, view.z, task.combatTarget.x, task.combatTarget.z)
    input.yaw = chooseSafeRetreatYaw(view, awayX, awayZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sneak = true
    input.sprint = false
    input.jump = false
    if liveDist >= 24.0 and task.combatRetreatTicks >= 12:
      finishCombat(task, true, "Sneaked silently away from the Warden.")
      return
    if task.combatRetreatTicks >= 20:
      task.combatRetreatTicks = 0
      task.combatPhase = cbPoll

  of cbWallOff:
    # Seal the tunnel with up to two vertical barrier blocks between bot and swarm (#147).
    let cell = wallOffCell(view, task)
    if cell.isNone:
      task.combatPhase = cbRetreat
      task.combatWallOffPlaced = 0
    else:
      let (wx, by, wz) = cell.get()
      let item = wallOffBarrierItem(view)
      let py = by + task.combatWallOffPlaced  # bottom block first, then top
      aimAt(view, wx.float64 + 0.5, py.float64 + 0.5, wz.float64 + 0.5, input)
      let req = %*{"action": "placeBlock", "x": wx, "y": py, "z": wz, "item": item}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      inc task.combatWallOffPlaced
      if task.combatWallOffPlaced >= 2:
        task.combatPhase = cbRetreat  # wall built; disengage behind it
        task.combatWallOffPlaced = 0

  of cbRetreat:
    inc task.combatRetreatTicks
    var sumX = 0.0
    var sumZ = 0.0
    var closeN = 0
    for h in task.combatHostiles:
      if h.distance <= 10.0:
        sumX += h.x
        sumZ += h.z
        inc closeN
    var awayX = if closeN > 0: view.x - (sumX / closeN.float64) else: view.x - task.combatTarget.x
    var awayZ = if closeN > 0: view.z - (sumZ / closeN.float64) else: view.z - task.combatTarget.z
    # Blend in the 20 Hz live nearest threat vector so we always steer away from live moving pursuers.
    if view.threatPresent:
      let tn = hypot(view.threatDx.float64, view.threatDz.float64)
      if tn > 0.05:
        awayX = awayX * 0.4 + (-view.threatDx.float64 / tn) * 1.4
        awayZ = awayZ * 0.4 + (-view.threatDz.float64 / tn) * 1.4
    input.yaw = chooseSafeRetreatYaw(view, awayX, awayZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true
    applyLedgeGuard(view, input)
    let liveDist = if view.threatPresent: view.threatDist.float64
      else: dist2(view.x, view.z, task.combatTarget.x, task.combatTarget.z)
    if task.combatRetreatTicks >= 30:
      if liveDist >= 11.0 and (task.combatUnarmed or task.combatHealth <= RetreatHealth):
        finishCombat(task, true,
          if task.combatUnarmed: "Retreated safely from hostiles while unarmed."
          else: "Retreated safely away from nearby hostiles while low on health.")
      elif task.combatRetreatTicks >= 45:
        task.combatRetreatTicks = 0
        task.combatPhase = cbPoll

  of cbEngage:
    let t = task.combatTarget
    if t.id == 0:
      # Holding safely while catching a returning Loyalty Trident after the last hostile died.
      if view.tick - task.netherLastPollTick >= 5:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      applyLedgeGuard(view, input)
      return
    let d = dist3(view.x, view.y, view.z, t.x, t.y, t.z)
    if t.kind == "creeper":
      let minRouteDist = if t.charged: 7.5 else: 4.5
      if t.visible or t.swelling or d < minRouteDist or not task.combatHasBow:
        task.combatPhase = cbKiteCreeper
        return
      # Safely routing via A* (opening wooden doors) to gain ranged line-of-sight on a wall-occluded creeper;
      # uses tight nav radius (1.5) so stepNav actually crosses the doorway, while cbEngage/cbPoll stops as soon as visible or d < 5.5.
      if task.nav.radius == 0 or task.nav.radius > 2.0 or dist2(task.nav.targetX, task.nav.targetZ, t.x, t.z) > 2.0:
        task.nav = initNav(t.x, t.y, t.z, 1.5)
      if stepNav(view, task.nav, input, outQuery):
        task.combatPhase = cbPoll
      elif task.nav.failed:
        inc task.combatNavFails
        task.nav.radius = 0
        if task.combatNavFails >= 2 and not t.swelling:
          if t.id notin task.combatUnreachableIds:
            task.combatUnreachableIds.add t.id
          task.combatNavFails = 0
        task.combatPhase = cbPoll
      elif not task.nav.waitingPath and view.tick - task.netherLastPollTick >= 3:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      applyLedgeGuard(view, input)
      return
    if task.combatTridentInFlight and not isArmedForCombat(view, false):
      aimAt(view, t.x, targetAimY(t), t.z, input)
      if d < 5.0 and isBackpedalDirSafe(view, input.yaw):
        input.forward = -0.65'f32
      applyLedgeGuard(view, input)
      if view.tick - task.netherLastPollTick >= 5:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      return
    let reach = meleeReachFor(t)
    if t.visible:
      task.combatNavFails = 0
    if d <= reach and t.visible:
      task.combatPhase = cbAttack
      return

    # Hovering Ghast: hold ground on safe footing, watch incoming fireballs for deflection, and counter-fire bow!
    if t.kind == "ghast" and d > 4.0:
      aimAt(view, t.x, targetAimY(t), t.z, input)
      if view.tick - task.netherLastPollTick >= 3:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      return

    # Flying Phantom circling high overhead: hold ground, track it, raise shield if carried, and strike on swoop!
    if t.kind == "phantom" and t.y > view.y + 2.4:
      aimAt(view, t.x, targetAimY(t), t.z, input)
      if view.hasShieldOffhand and not task.combatShieldCooldown and not view.shieldBlocking:
        task.combatPhase = cbRaiseShield
        return
      if view.tick - task.netherLastPollTick >= 4:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      return

    let underwater3d = view.inWater and t.inWater and not task.combatNeedAir
    let shieldlessRangedDodge = t.ranged and t.kind in ["skeleton", "stray", "pillager", "drowned"] and
      not view.shieldBlocking and t.visible and not view.blocked and d > 3.0 and not view.inWater
    let directChaseBoss = t.kind in ["wither", "shulker", "ender_dragon"] and t.visible and not view.blocked
    let needNav = (not t.flying) and (not underwater3d) and (not shieldlessRangedDodge) and (not directChaseBoss) and
      ((not t.visible) or view.blocked or d > 6.5)
    var directApproach = not needNav
    if needNav:
      let navY = if t.kind == "wither" and t.y > view.y + 1.0: view.y else: t.y
      let navRad = if t.visible: 1.4 else: 0.5
      if task.nav.radius == 0 or abs(task.nav.radius - navRad) > 0.2 or
          dist2(task.nav.targetX, task.nav.targetZ, t.x, t.z) > 1.5:
        task.nav = initNav(t.x, navY, t.z, navRad)
      if stepNav(view, task.nav, input, outQuery):
        directApproach = true
      elif task.nav.failed:
        if not t.visible:
          inc task.combatNavFails
          task.nav.radius = 0
          if task.combatNavFails >= 2:
            # Target is sealed behind solid walls or in an unreachable underground cave; skip until visible!
            if t.id notin task.combatUnreachableIds:
              task.combatUnreachableIds.add t.id
            task.combatNavFails = 0
          task.netherLastPollTick = view.tick
          task.combatPhase = cbPoll
          return
        directApproach = true
      else:
        if view.shieldBlocking:
          input.sprint = false
        # When target is clearly visible and our A* heading isn't turning sharply around a wall corner,
        # face the threat so offhand shield blocks incoming arrows while advancing.
        if t.visible and not view.blocked:
          let navYaw = input.yaw
          var aimIn = input
          aimAt(view, t.x, targetAimY(t), t.z, aimIn)
          var diff = abs(aimIn.yaw - navYaw)
          if diff > 180.0'f32: diff = 360.0'f32 - diff
          if d <= 3.5 or (view.shieldBlocking and diff <= 55.0'f32):
            input.yaw = aimIn.yaw
            input.pitch = aimIn.pitch
    if directApproach:
      aimAt(view, t.x, targetAimY(t), t.z, input)
      input.forward = 1.0'f32
      input.sprint = (d > 3.5 or underwater3d or shieldlessRangedDodge) and not view.shieldBlocking and not task.combatBlinded
      if shieldlessRangedDodge:
        # Weave laterally on safe ground while closing on Skeleton/Stray/Pillager/Drowned without an active shield.
        let pref = if ((view.tick div 10) mod 2) == 0: 1.0 else: -1.0
        if isStrafeDirSafe(view, input.yaw, pref):
          input.strafe = (0.75 * pref).float32
        elif isStrafeDirSafe(view, input.yaw, -pref):
          input.strafe = (-0.75 * pref).float32
      elif t.kind == "evoker" and d > 4.5:
        # Light lateral weave while approaching an Evoker from fang range (only on safe footing!).
        let pref = if ((view.tick div 10) mod 2) == 0: 1.0 else: -1.0
        if isStrafeDirSafe(view, input.yaw, pref):
          input.strafe = (0.4 * pref).float32
      elif t.bowBlockedByAlly:
        # Flank laterally around the friendly Villager/Golem/ally only onto safe ground.
        let pref = if ((view.tick div 14) mod 2) == 0: 1.0 else: -1.0
        if isStrafeDirSafe(view, input.yaw, pref):
          input.strafe = (0.7 * pref).float32
        elif isStrafeDirSafe(view, input.yaw, -pref):
          input.strafe = (-0.7 * pref).float32
      if (view.blocked and view.onGround) or (view.inWater and not divingUnderwaterTarget) or
          (t.kind == "wither" and t.y > view.y + 0.8 and d <= 4.5 and view.onGround):
        input.jump = true
    applyLedgeGuard(view, input)

    # Underwater breath safety (Guardian / Elder Guardian / Drowned): resurface before drowning!
    if view.inWater and (task.combatNeedAir or task.combatAirSupply < 140):
      input.jump = true
      input.pitch = -45'f32
      input.forward = 0.25'f32
      if view.tick - task.netherLastPollTick >= 5:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      return

    var hasAnyCreeper = false
    for h in task.combatHostiles:
      if h.kind == "creeper":
        hasAnyCreeper = true
        break
    let pollInterval = if t.flying or hasAnyCreeper or t.kind in ["evoker", "shulker"]: 3 elif view.inWater: 5 else: 8
    if not task.nav.waitingPath and view.tick - task.netherLastPollTick >= pollInterval:
      task.netherLastPollTick = view.tick
      task.combatPhase = cbPoll

  of cbAttack:
    let t = task.combatTarget
    if view.inWater and (task.combatNeedAir or task.combatAirSupply < 130):
      input.jump = true
      input.pitch = -45'f32
      input.forward = 0.25'f32
      if view.tick - task.netherLastPollTick >= 5:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      return
    aimAt(view, t.x, targetAimY(t), t.z, input)
    let d = dist3(view.x, view.y, view.z, t.x, t.y, t.z)
    let maxAttackDist = meleeReachFor(t) + 0.15
    if d > maxAttackDist or not t.visible:
      task.combatPhase = cbEngage
      return

    let ticksSince = view.tick - task.combatLastAttackTick
    let needTicks = weaponCooldownTicks(view)
    if ticksSince < needTicks or task.combatAttackCharge < 0.9:
      # Wait for full weapon charge instead of spam-clicking weak swings!
      # Keep shield raised against blockable ranged mobs, or use cliff-safe hit-and-move spacing against melee/slimes/hoglins.
      if (t.ranged or t.kind in ["ravager", "zoglin"]) and not t.axeWielder and t.kind != "witch" and t.kind != "evoker" and
          not (t.kind == "wither" and t.projectileImmune) and
          not (t.kind in ["guardian", "elder_guardian"] and view.inWater) and
          not (t.kind == "shulker" and task.combatFireballId == 0) and
          view.hasShieldOffhand and not task.combatShieldCooldown and not view.shieldBlocking:
        task.combatPhase = cbRaiseShield
        return
      if not view.inWater:
        let idealMin =
          if t.kind in ["evoker", "shulker", "wither", "ender_dragon"]: 0.0
          elif t.kind == "witch": 1.2
          elif t.kind == "ravager": 2.95
          elif t.kind in ["slime", "magma_cube"]: (if t.height >= 1.5: 2.85 else: 2.25)
          elif t.kind in ["hoglin", "zoglin"]: 2.65
          elif t.baby or t.kind in ["cave_spider", "silverfish", "endermite"]: 2.35
          else: 2.15
        if d < idealMin:
          let strafePref = if (task.combatHits mod 2) == 0: 1.0 else: -1.0
          if isBackpedalDirSafe(view, input.yaw):
            input.forward = -0.85'f32
            if isStrafeDirSafe(view, input.yaw, strafePref):
              input.strafe = (0.45 * strafePref).float32
            elif isStrafeDirSafe(view, input.yaw, -strafePref):
              input.strafe = (-0.45 * strafePref).float32
          else:
            # Never backpedal off a cliff or into lava: only strafe laterally if 2-block drop/lava clearance exists!
            input.forward = 0.0'f32
            if isStrafeDirSafe(view, input.yaw, strafePref):
              input.strafe = (0.7 * strafePref).float32
            elif isStrafeDirSafe(view, input.yaw, -strafePref):
              input.strafe = (-0.7 * strafePref).float32
        elif d > maxAttackDist - 0.35:
          input.forward = 0.65'f32
        applyLedgeGuard(view, input)
      # Refresh live attackCharge and moving target coordinates (crucial against Shulker bullets, fast Baby Zombies, Cave Spiders, & Slime splits).
      let waitPoll = if t.kind == "shulker": 3 else: 5
      if view.tick - task.netherLastPollTick >= waitPoll or (ticksSince >= needTicks and view.tick - task.netherLastPollTick >= 2):
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll
      return

    let req = %*{"id": t.id}
    outQuery = some(BotQueryReq(kind: "attackEntity", payload: $req, radius: 0))

  of cbShootBow:
    if not hasBowAndArrows(view, task.combatHasLoyaltyTrident) or task.combatTarget.bowBlockedByAlly or task.combatTarget.projectileImmune:
      if not hasBowAndArrows(view, task.combatHasLoyaltyTrident):
        task.combatHasBow = false
      task.combatPhase = if task.combatTarget.bowBlockedByAlly or task.combatTarget.projectileImmune: cbEngage else: cbPoll
      return
    let t = task.combatTarget
    if t.kind == "creeper" and (view.threatCreeperSwelling or
        (view.threatCreeper and view.threatDist < (if t.charged: 8.0'f32 else: 4.2'f32))):
      task.combatPhase = cbKiteCreeper
      return
    aimAt(view, t.x, targetAimY(t), t.z, input)
    let req = %*{"id": t.id, "charge": 20}
    outQuery = some(BotQueryReq(kind: "shootBow", payload: $req, radius: 0))
