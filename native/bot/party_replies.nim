## Async host query reply handling for active RPG Party Mode (`tkParty`).

import
  std/[json, options, strformat],
  ./[nav, party_common, types]

proc handlePartyReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Handle async host query replies for active Party Mode.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.partyPhase
  of ptEquipArmor:
    if view.findSlot("shield") >= 0 and not view.hasShieldOffhand:
      task.partyPhase = ptEquipShield
    else:
      task.partyPhase = ptPoll

  of ptEquipShield:
    try:
      if parseJson(reply){"ok"}.getBool(false):
        task.partyHasTotemOffhand = false
    except CatchableError:
      discard
    task.partyPhase = ptPoll

  of ptEquipTotem:
    try:
      if parseJson(reply){"ok"}.getBool(false):
        task.partyHasTotemOffhand = true
    except CatchableError:
      discard
    task.partyPhase = ptPoll

  of ptDismount:
    task.partyRiding = false
    task.partyPhase = ptPoll

  of ptDrinkMilk:
    task.partyPoisoned = false
    task.partyPhase = ptPoll

  of ptDrinkPotion:
    try:
      let doc = parseJson(reply)
      if doc.hasKey("health"): task.partyHealth = doc["health"].getFloat(task.partyHealth)
      if doc.hasKey("fireResistant"): task.partyFireResistant = doc["fireResistant"].getBool(task.partyFireResistant)
      if doc.hasKey("regenerating"): task.partyRegenerating = doc["regenerating"].getBool(task.partyRegenerating)
    except CatchableError:
      discard
    task.partyPotionEffect = ""
    task.partyPhase = ptPoll

  of ptEatFood:
    task.partyPhase = ptPoll

  of ptRaiseShield:
    try:
      let doc = parseJson(reply)
      task.partyShieldRaised = doc{"usingItem"}.getBool(false) or doc{"blocking"}.getBool(false)
      task.partyShieldCooldown = doc{"cooldown"}.getBool(false)
    except CatchableError:
      discard
    if task.partyTargetMob.kind == "creeper":
      task.partyPhase = ptKiteCreeper
    elif task.partyTargetMob.id > 0 and task.partyTargetMob.distance <= 2.9 and task.partyTargetMob.visible:
      task.partyPhase = ptAttackMob
    elif task.partyTargetMob.id > 0:
      task.partyPhase = ptEngageMob
    else:
      task.partyPhase = ptPoll

  of ptLowerShield:
    task.partyShieldRaised = false
    if task.partyTargetMob.kind == "creeper" and (view.threatCreeperSwelling or task.partyTargetMob.swelling):
      task.partyPhase = ptKiteCreeper
    else:
      task.partyPhase = ptPoll

  of ptSnipeCrystal:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool(false) and doc{"fired"}.getBool(false):
        inc task.partyHits
    except CatchableError:
      discard
    task.partyLastShotTick = view.tick
    task.partyCrystalTicks = 0
    task.partyPhase = ptPoll

  of ptShootBow:
    var blockedByAlly = false
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool(false) and doc{"fired"}.getBool(false):
        inc task.partyHits
      elif doc{"blockedByAlly"}.getBool(false):
        blockedByAlly = true
    except CatchableError:
      discard
    task.partyLastShotTick = view.tick
    if blockedByAlly and task.partyTargetMob.kind != "creeper":
      task.partyTargetMob.bowBlockedByAlly = true
      task.partyPhase = ptEngageMob
    else:
      task.partyPhase = ptPoll

  of ptPlaceTorch:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.partyTorchesPlaced
      task.partyBlockLight = 14
    task.partyLastTorchTick = view.tick
    task.partyPhase = ptFollowLeader

  of ptScanOre:
    task.partyLastOreScanTick = view.tick
    task.partyOrePos = none(BlockPos)
    let leaderOpt = findLeader(view, task.partyLeader)
    let ax = if leaderOpt.isSome: leaderOpt.get().x else: view.x
    let ay = if leaderOpt.isSome: leaderOpt.get().y else: view.y
    let az = if leaderOpt.isSome: leaderOpt.get().z else: view.z
    var bestD = 1e18
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let p: BlockPos = (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
          let dLeader = dist3(ax, ay, az, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
          if dLeader > PartyLeashDist: continue
          let dBot = dist3(view.x, view.y, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
          if dBot < bestD:
            bestD = dBot
            task.partyOrePos = some(p)
    except CatchableError:
      discard
    if task.partyOrePos.isSome:
      let op = task.partyOrePos.get()
      task.nav = initNav(op.x.float64 + 0.5, op.y.float64, op.z.float64 + 0.5, 3.2)
      task.status = &"mining {task.partyOreTarget} at ({op.x}, {op.y}, {op.z}) for party"
      task.partyPhase = ptWalkOre
    else:
      task.partyPhase = ptFollowLeader

  of ptAttackMob:
    var performed = false
    var alive = true
    try:
      let doc = parseJson(reply)
      task.partyAttackCharge = doc{"attackCharge"}.getFloat(0.0)
      if doc{"ok"}.getBool() and doc{"performed"}.getBool(false):
        performed = true
        inc task.partyHits
        task.partyLastAttackTick = view.tick
        alive = doc{"alive"}.getBool(true)
        if not alive:
          inc task.partyMobsDefeated
          task.partyTargetMob = HostileEntry()
    except CatchableError:
      discard
    task.partyLastPollTick = view.tick
    if performed and alive and isPartyShieldUseful(task.partyTargetMob) and
        view.hasShieldOffhand and not task.partyShieldCooldown:
      task.partyPhase = ptRaiseShield
    else:
      task.partyPhase = ptPoll

  of ptPoll:
    task.partyLastPollTick = view.tick
    var food = 20
    var hp = view.health.float64
    var bestMob = HostileEntry()
    var bestMobScore = 1e18
    var creeperNearLeader = false
    var sawWarden = false
    var wardenEntry = HostileEntry()
    var bestCrystal = EndCrystalEntry()
    let leaderOpt = findLeader(view, task.partyLeader)
    let combatRadius = if task.partyRole == "vanguard": 18.5 else: 10.0
    task.partyHasBow = hasPartyBowAndArrows(view)
    task.partyUnarmed = not isPartyArmed(view)
    try:
      let doc = parseJson(reply)
      hp = doc{"health"}.getFloat(hp)
      food = doc{"food"}.getInt(20)
      task.partyHealth = hp
      task.partyDifficulty = doc{"difficulty"}.getStr("normal")
      task.partyRiding = doc{"riding"}.getBool(false)
      task.partyAttackCharge = doc{"attackCharge"}.getFloat(1.0)
      task.partyPoisoned = doc{"poisoned"}.getBool(false)
      task.partyFireResistant = doc{"fireResistant"}.getBool(false)
      task.partyHasFireResPotion = doc{"hasFireResPotion"}.getBool(false)
      task.partyHasHealingPotion = doc{"hasHealingPotion"}.getBool(false)
      task.partyHasRegenPotion = doc{"hasRegenPotion"}.getBool(false)
      task.partyRegenerating = doc{"regenerating"}.getBool(false)
      task.partyOnFire = doc{"onFire"}.getBool(false)
      task.partyHasTotemOffhand = doc{"hasTotemOffhand"}.getBool(false)
      task.partyHasLoyaltyTrident = doc{"hasLoyaltyTrident"}.getBool(false)
      task.partyTridentInFlight = doc{"tridentInFlight"}.getBool(false)
      task.partyInHarmCloud = doc{"inHarmCloud"}.getBool(false)
      task.partyCloudRadius = doc{"harmCloudRadius"}.getFloat(0.0)
      task.partyCloudX = doc{"harmCloudX"}.getFloat(view.x)
      task.partyCloudZ = doc{"harmCloudZ"}.getFloat(view.z)
      task.partyBlinded = doc{"blinded"}.getBool(false)
      task.partyFreezing = doc{"freezing"}.getBool(false)
      task.partyHasBow = hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident) or task.partyTridentInFlight
      task.partyUnarmed = (not isPartyArmed(view, task.partyHasLoyaltyTrident)) and (not task.partyTridentInFlight)
      task.partyShieldCooldown = doc{"shieldCooldown"}.getBool(false)
      task.partyShieldRaised = doc{"shieldBlocking"}.getBool(false) or doc{"usingItem"}.getBool(false)
      task.partyBlockLight = doc{"blockLight"}.getInt(15)
      task.partySkyLight = doc{"skyLight"}.getInt(15)
      task.partyIsNight = doc{"isNight"}.getBool(false)
      if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
        for row in doc["hostiles"]:
          let kind = row{"type"}.getStr("hostile")
          let hx = row{"x"}.getFloat()
          let hy = row{"y"}.getFloat()
          let hz = row{"z"}.getFloat()
          let dBot = row{"distance"}.getFloat(99.0)
          if kind == "warden" and dBot <= 26.0:
            if not sawWarden or dBot < wardenEntry.distance:
              sawWarden = true
              wardenEntry = HostileEntry(
                id: row{"id"}.getInt(), kind: "warden",
                x: hx, y: hy, z: hz, distance: dBot,
                height: row{"height"}.getFloat(2.9), width: row{"width"}.getFloat(0.9),
                visible: row{"visible"}.getBool(false)
              )
            continue
          if not row{"attackable"}.getBool(false): continue
          let dLeader = if leaderOpt.isSome:
            dist3(leaderOpt.get().x, leaderOpt.get().y, leaderOpt.get().z, hx, hy, hz)
          else: dBot
          let targetingLeader = row{"targetingPlayer"}.getBool(false) or
            (leaderOpt.isSome and row{"target"}.getInt(0) == leaderOpt.get().id.int)
          let visible = row{"visible"}.getBool(false)
          let swelling = row{"swelling"}.getBool(false)
          let isCharged = row{"charged"}.getBool(false)
          let effRadius = if kind == "creeper" and isCharged: combatRadius + 6.0 else: combatRadius
          if dBot > effRadius and dLeader > effRadius and not targetingLeader: continue

          var score = min(dBot, dLeader)
          if kind == "creeper":
            if targetingLeader or dLeader <= (if isCharged: 15.0 else: 10.0) or swelling:
              creeperNearLeader = true
            if swelling or dBot <= (if isCharged: 13.5 else: 8.5) or dLeader <= (if isCharged: 13.5 else: 8.5):
              score -= (if isCharged: 18.0 else: 12.0)
            elif task.partyHasBow and visible and dBot <= (if isCharged: 20.0 else: 14.5):
              score -= (if isCharged: 9.0 else: 5.0)
            elif not targetingLeader and dBot > 9.5 and dLeader > 9.5:
              # Distant creeper with no bow: keep clear rather than walking into it.
              continue
          else:
            if targetingLeader: score -= 8.0
            if row{"targetingVillager"}.getBool(false): score -= 5.0
            if kind == "evoker": score -= 4.0
            elif kind == "witch": score -= 3.0
            elif kind == "vex": score += 3.0
            # Soft multi-bot target de-duplication: if a party teammate is already in melee with this mob, bias slightly toward splitting threats.
            for p in view.companions:
              if p.id == view.entityId or not p.inSameParty: continue
              if leaderOpt.isSome and p.id == leaderOpt.get().id: continue
              let dMate = dist2(p.x, p.z, hx, hz)
              if dMate <= 2.8 and dBot > dMate + 1.0:
                score += 3.5
                break

          let hId = row{"id"}.getInt()
          if not visible and hId in task.combatUnreachableIds:
            continue
          if score < bestMobScore:
            bestMobScore = score
            bestMob = HostileEntry(
              id: hId, kind: kind,
              x: hx, y: hy, z: hz, distance: dBot,
              height: row{"height"}.getFloat(1.8),
              width: row{"width"}.getFloat(0.6),
              visible: visible,
              baby: row{"baby"}.getBool(false),
              flying: row{"flying"}.getBool(false),
              inWater: row{"inWater"}.getBool(false),
              swelling: swelling,
              charged: isCharged,
              ranged: row{"ranged"}.getBool(false),
              axeWielder: row{"axeWielder"}.getBool(false),
              targetingMe: row{"targetingMe"}.getBool(false),
              targetingVillager: row{"targetingVillager"}.getBool(false),
              bowBlockedByAlly: row{"bowBlockedByAlly"}.getBool(false),
              projectileImmune: row{"projectileImmune"}.getBool(false),
              neutral: row{"neutral"}.getBool(false)
            )
      if doc{"endCrystals"} != nil and doc["endCrystals"].kind == JArray:
        for row in doc["endCrystals"]:
          let c = EndCrystalEntry(
            id: row{"id"}.getInt(),
            x: row{"x"}.getFloat(),
            y: row{"y"}.getFloat(),
            z: row{"z"}.getFloat(),
            distance: row{"distance"}.getFloat(99.0),
            visible: row{"visible"}.getBool(false)
          )
          if bestCrystal.id == 0 or (c.visible and (not bestCrystal.visible or c.distance < bestCrystal.distance)):
            bestCrystal = c
    except CatchableError:
      discard

    # 0. Strict Warden stealth avoidance in party mode: NEVER attack or sprint—crouch and back away silently!
    if sawWarden and wardenEntry.distance < 24.0:
      task.partyTargetMob = wardenEntry
      task.partyRetreatTicks = 0
      task.status = "sneaking silently away from Warden"
      task.partyPhase = ptSneakWarden
      return
    elif task.partyTargetMob.kind == "warden":
      task.partyTargetMob = HostileEntry()

    # 0b. Totem of Undying offhand swap when critically injured (<= 8 HP), restoring shield once >= 14 HP.
    if not task.partyHasTotemOffhand and view.findSlot("totem_of_undying") >= 0 and
        (hp <= 8.0 or (view.threatCreeperSwelling and view.threatDist <= 5.5'f32)):
      task.status = "swapping Totem of Undying into offhand"
      task.partyPhase = ptEquipTotem
      return
    if task.partyHasTotemOffhand and hp >= 14.0 and not view.threatCreeperSwelling and view.findSlot("shield") >= 0:
      task.status = "swapping shield back into offhand"
      task.partyPhase = ptEquipShield
      return

    # 1. Clear poison/wither with a carried milk bucket immediately.
    if task.partyPoisoned and view.findSlot("milk_bucket") >= 0:
      task.status = "drinking milk to clear poison"
      task.partyPhase = ptDrinkMilk
      return

    # 1b. Drink Fire Resistance vs Blazes/Ghasts/Magma Cubes or Nether fire, and Healing/Regen when <= 11 HP.
    if ((bestMob.id > 0 and bestMob.kind in ["blaze", "ghast", "magma_cube"]) or
        (task.partyOnFire and view.nonOverworld)) and not task.partyFireResistant and task.partyHasFireResPotion:
      task.partyPotionEffect = "fire_resistance"
      task.status = "drinking Fire Resistance potion"
      task.partyPhase = ptDrinkPotion
      return
    if hp <= 11.0:
      if task.partyHasHealingPotion:
        task.partyPotionEffect = "healing"
        task.status = "drinking Potion of Healing"
        task.partyPhase = ptDrinkPotion
        return
      elif task.partyHasRegenPotion and not task.partyRegenerating:
        task.partyPotionEffect = "regeneration"
        task.status = "drinking Potion of Regeneration"
        task.partyPhase = ptDrinkPotion
        return

    # 2. Auto-eat if hurt, poisoned, or hungry.
    if (hp <= 10.0 and (view.findSlot("golden_apple") >= 0 or view.findSlot("enchanted_golden_apple") >= 0)) or
        ((food <= 16 or ((hp < 16.0 or task.partyPoisoned) and food < 20)) and hasPartyFood(view)):
      task.eatPrefer = if hp <= 10.0: "golden_apple" else: ""
      task.partyPhase = ptEatFood
      return

    # Dismount boat/vehicle immediately when handling party ambush threats or lingering clouds.
    if task.partyRiding and (bestMob.id > 0 or task.partyInHarmCloud):
      task.status = "dismounting boat to defend party"
      task.partyPhase = ptDismount
      return

    # 2b. Step clear of harmful lingering AreaEffectCloud puddles (Dragon's Breath, Poison/Harming/Wither).
    if task.partyInHarmCloud and task.partyCloudRadius > 0.1:
      task.partyCloudTicks = 0
      task.status = "stepping clear of harmful lingering cloud"
      task.partyPhase = ptEvadeCloud
      return

    # 2c. Destroy nearby End Crystals safely from >= 8 blocks via ranged fire (never melee a crystal!).
    let urgentCreeper = bestMob.id > 0 and bestMob.kind == "creeper" and (bestMob.swelling or bestMob.distance <= 6.5)
    if not urgentCreeper and bestCrystal.id > 0:
      if bestCrystal.distance < 8.0:
        task.partyTargetCrystal = bestCrystal
        task.partyCrystalTicks = 0
        task.status = "backing clear of End Crystal blast radius"
        task.partyPhase = ptBackoffCrystal
        return
      elif task.partyHasBow:
        task.partyTargetCrystal = bestCrystal
        if hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident) and bestCrystal.visible and
            view.tick - task.partyLastShotTick >= 16:
          task.status = "sniping End Crystal from safe range"
          task.partyPhase = ptSnipeCrystal
          return
        task.partyCrystalTicks = 0
        task.status = "holding safe range on End Crystal"
        task.partyPhase = ptBackoffCrystal
        return

    # 3. Defend the party leader (or self) from nearby attackable hostiles including creepers.
    if bestMob.id > 0:
      task.partyTargetMob = bestMob
      # 3a. Creeper handling: shoot from safe range (>= 5.0 when not swelling, especially near leader) with bow+arrows,
      #     or kite away from leader & structures when swelling or too close!
      if bestMob.kind == "creeper":
        let warnPrefix = if creeperNearLeader:
          (if bestMob.charged: &"WARNING: CHARGED creeper near {task.partyLeader}! " else: &"WARNING: creeper near {task.partyLeader}! ")
          else: ""
        let readyPartyRanged = hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident)
        let minPartyBow = if bestMob.charged: 8.5 else: 5.0
        let canSafeBow = task.partyHasBow and bestMob.visible and not bestMob.bowBlockedByAlly and
          not bestMob.swelling and bestMob.distance >= minPartyBow
        if canSafeBow and readyPartyRanged and view.tick - task.partyLastShotTick >= 16:
          task.status = warnPrefix & (if bestMob.charged: "shooting Charged Creeper from extended range" else: "shooting creeper from safe distance")
          task.partyPhase = ptShootBow
          return
        elif bestMob.swelling or bestMob.distance < (if task.partyHasBow: minPartyBow else: (if bestMob.charged: 12.0 else: 7.0)):
          task.partyRetreatTicks = 0
          task.status = warnPrefix & &"kiting creeper clear of {task.partyLeader}"
          task.partyPhase = ptKiteCreeper
          return
        elif canSafeBow:
          task.partyRetreatTicks = 0
          task.status = warnPrefix & "holding range to shoot creeper"
          task.partyPhase = ptKiteCreeper
          return
        else:
          task.partyRetreatTicks = 0
          task.status = warnPrefix & &"luring creeper away from {task.partyLeader}"
          task.partyPhase = ptKiteCreeper
          return

      # 3b. Gear-aware tactical retreat when unarmed or critically injured (staying in fight if Totem/Regen-protected).
      let partyTotemProtected = task.partyHasTotemOffhand or task.partyRegenerating
      if task.partyUnarmed or (hp <= PartyRetreatHealth and not partyTotemProtected):
        task.partyRetreatTicks = 0
        task.status = if task.partyUnarmed: &"retreating unarmed from {bestMob.kind}"
          else: &"tactical retreat from {bestMob.kind} (low HP)"
        task.partyPhase = ptRetreat
        return

      # 3c. Bow shot on open-range or flying non-Enderman threats when bow+arrows carried and line of fire is clear.
      let bowRange = if bestMob.kind in ["ghast", "phantom"] or abs(bestMob.y - view.y) > 1.6: 3.0
        elif view.onNarrowLedge or view.nearLava: 3.2
        elif bestMob.kind == "blaze": 3.5
        elif bestMob.kind in ["wither", "ender_dragon"]: 4.0
        elif bestMob.kind == "ravager": 4.5
        elif bestMob.kind == "drowned" and bestMob.ranged: 5.0
        else: 7.0
      if hasPartyBowAndArrows(view, task.partyHasLoyaltyTrident) and bestMob.visible and not bestMob.bowBlockedByAlly and
          bestMob.kind != "enderman" and not bestMob.projectileImmune and
          (bestMob.kind == "ghast" or (bestMob.kind in ["wither", "ender_dragon"] and bestMob.flying) or bestMob.distance >= bowRange) and
          view.tick - task.partyLastShotTick >= 18:
        task.status = &"shooting {bestMob.kind} to protect {task.partyLeader}"
        task.partyPhase = ptShootBow
        return

      # 3d. Lower shield against axe wielders (Vindicators/Piglin Brutes), Witches, projectile-immune bosses, or behind solid cover.
      if (bestMob.axeWielder or bestMob.kind == "witch" or not bestMob.visible or
          (bestMob.kind in ["wither", "ender_dragon"] and bestMob.projectileImmune)) and
          (task.partyShieldRaised or view.shieldBlocking):
        task.partyPhase = ptLowerShield
        return

      # 3e. Raise offhand shield while visible and closing or recharging against ranged mobs (Skeleton/Stray/Pillager/Trident Drowned).
      let cooldownReady = (view.tick - task.partyLastAttackTick >= partyWeaponCooldownTicks(view)) and
        task.partyAttackCharge >= 0.9
      if isPartyShieldUseful(bestMob) and bestMob.visible and view.hasShieldOffhand and
          not task.partyShieldCooldown and not view.shieldBlocking and
          (bestMob.distance > 2.9 or not cooldownReady):
        task.status = &"blocking {bestMob.kind} with shield"
        task.partyPhase = ptRaiseShield
        return

      # 3f. Engage via A* pathfinding or land full-charge melee strikes.
      let reach = max(if bestMob.kind in ["phantom", "vex", "drowned"]: 3.1 else: 2.9, 2.55 + bestMob.width * 0.5)
      task.status = &"defending {task.partyLeader} from {bestMob.kind}"
      if bestMob.distance <= reach and bestMob.visible:
        task.partyPhase = ptAttackMob
      else:
        let navRad = if bestMob.visible: 1.4 else: 0.5
        if task.nav.radius == 0 or abs(task.nav.radius - navRad) > 0.2 or
            dist2(task.nav.targetX, task.nav.targetZ, bestMob.x, bestMob.z) > 1.5:
          task.nav = initNav(bestMob.x, bestMob.y, bestMob.z, navRad)
        task.partyPhase = ptEngageMob
      return

    # Lower shield once threats are clear.
    if task.partyShieldRaised or view.shieldBlocking:
      task.partyTargetMob = HostileEntry()
      task.partyPhase = ptLowerShield
      return

    # 4. Auto-torch dark cave/night spots (blockLight == 0 -> Overworld mob spawn threshold).
    let wantsTorch = task.partyRole in ["scout", "buddy"] or task.partyGoal in ["mine_assist", "explore"]
    let isDarkHere = task.partyBlockLight == 0 and (task.partySkyLight <= 7 or task.partyIsNight)
    if wantsTorch and isDarkHere and view.countCarried("torch") > 0 and view.onGround and
        view.tick - task.partyLastTorchTick >= 40:
      task.status = "lighting dark area with a torch"
      task.partyPhase = ptPlaceTorch
      return

    # 5. Mine exposed target ore within leader leash when in mine_assist mode.
    if task.partyGoal == "mine_assist" and task.partyOreTarget != "" and
        view.tick - task.partyLastOreScanTick >= 50:
      task.partyPhase = ptScanOre
      return

    task.status = &"in {task.partyLeader}'s party ({task.partyRole}/{task.partyGoal})"
    task.partyPhase = ptFollowLeader

  else:
    discard
