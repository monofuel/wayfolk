## Async survival/path/shelter query reply handler for combat tasks.

import
  std/[json, math, options, strformat],
  ./[combat_common, nav, types]

proc handleCombatReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for hostile mob defense.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.combatPhase
  of cbEquipArmor:
    if view.findSlot("shield") >= 0 and not view.hasShieldOffhand:
      task.combatPhase = cbEquipShield
    else:
      task.combatPhase = cbPoll

  of cbEquipShield:
    try:
      if parseJson(reply){"ok"}.getBool(false):
        task.combatHasTotemOffhand = false
    except CatchableError:
      discard
    task.combatPhase = cbPoll

  of cbEquipTotem:
    try:
      if parseJson(reply){"ok"}.getBool(false):
        task.combatHasTotemOffhand = true
    except CatchableError:
      discard
    task.combatPhase = cbPoll

  of cbDismount:
    task.combatRiding = false
    task.combatPhase = cbPoll

  of cbDrinkMilk:
    task.combatPoisoned = false
    task.combatWithered = false
    task.combatPhase = cbPoll

  of cbDrinkPotion:
    try:
      let doc = parseJson(reply)
      if doc.hasKey("health"): task.combatHealth = doc["health"].getFloat(task.combatHealth)
      if doc.hasKey("fireResistant"): task.combatFireResistant = doc["fireResistant"].getBool(task.combatFireResistant)
      if doc.hasKey("regenerating"): task.combatRegenerating = doc["regenerating"].getBool(task.combatRegenerating)
    except CatchableError:
      discard
    task.combatPotionEffect = ""
    task.combatPhase = cbPoll

  of cbEatFood:
    try:
      let doc = parseJson(reply)
      if doc.hasKey("food"): task.combatFood = doc["food"].getInt(task.combatFood)
      if doc.hasKey("health"): task.combatHealth = doc["health"].getFloat(task.combatHealth)
    except CatchableError:
      discard
    task.combatEatPrefer = ""
    task.combatPhase = cbPoll

  of cbRaiseShield:
    try:
      let doc = parseJson(reply)
      task.combatShieldRaised = doc{"usingItem"}.getBool(false) or doc{"blocking"}.getBool(false)
      task.combatShieldCooldown = doc{"cooldown"}.getBool(false)
    except CatchableError:
      discard
    task.combatShieldTick = view.tick
    if task.combatTarget.kind == "creeper" and (task.combatTarget.swelling or task.combatTarget.distance <= CreeperDangerDist):
      task.combatPhase = cbKiteCreeper
    elif task.combatTarget.distance <= 2.9 and task.combatTarget.visible and task.combatTarget.kind != "creeper":
      task.combatPhase = cbAttack
    else:
      task.combatPhase = cbEngage

  of cbLowerShield:
    task.combatShieldRaised = false
    if task.combatTarget.id == 0:
      finishCombat(task, true, if task.combatDefeated > 0: &"Cleared {task.combatDefeated} hostile mob(s)." else: "Area looks clear of hostile mobs.")
    elif task.combatTarget.kind == "creeper" and (view.threatCreeperSwelling or task.combatTarget.swelling):
      task.combatPhase = cbKiteCreeper
    else:
      task.combatPhase = cbPoll

  of cbDeflect:
    task.combatFireballId = 0
    task.combatPhase = cbPoll

  of cbThrowPearl:
    task.combatLastPearlTick = view.tick
    task.combatPhase = cbPoll

  of cbSnipeCrystal:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool(false) and doc{"fired"}.getBool(false):
        inc task.combatCrystalsDestroyed
        inc task.combatHits
        if doc{"weapon"}.getStr("") == "trident":
          task.combatTridentInFlight = true
    except CatchableError:
      discard
    task.combatLastShotTick = view.tick
    task.combatCrystalTicks = 0
    task.combatPhase = cbPoll

  of cbShootBow:
    var blockedByAlly = false
    var firedTrident = false
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool(false) and doc{"fired"}.getBool(false):
        inc task.combatHits
        if doc{"weapon"}.getStr("") == "trident":
          firedTrident = true
      elif doc{"blockedByAlly"}.getBool(false):
        blockedByAlly = true
    except CatchableError:
      discard
    task.combatLastShotTick = view.tick
    if firedTrident:
      task.combatTridentInFlight = true
    if blockedByAlly:
      task.combatTarget.bowBlockedByAlly = true
      task.status = &"repositioning around ally to engage {task.combatTarget.kind}"
      task.combatPhase = cbEngage
    else:
      task.combatPhase = cbPoll

  of cbFindShelter:
    var found = false
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"found"}.getBool():
        let hasDoor = doc{"hasDoor"}.getBool(doc.hasKey("door"))
        let iObj = doc["inside"]
        let ip: BlockPos = (iObj{"x"}.getInt(), iObj{"y"}.getInt(), iObj{"z"}.getInt())
        task.combatShelterInside = some(ip)
        task.combatRetreatTicks = 0
        if hasDoor and doc{"door"} != nil and doc["door"].kind == JObject:
          let dObj = doc["door"]
          let dp: BlockPos = (dObj{"x"}.getInt(), dObj{"y"}.getInt(), dObj{"z"}.getInt())
          task.combatShelterDoor = some(dp)
          task.combatShelterDoorOpen = doc{"open"}.getBool(false)
          if task.combatShelterDoorOpen:
            task.nav = initNav(ip.x.float64 + 0.5, ip.y.float64, ip.z.float64 + 0.5, 0.9)
          else:
            task.nav = initNav(dp.x.float64 + 0.5, dp.y.float64, dp.z.float64 + 0.5, 2.2)
          task.status = "retreating into nearby shelter"
        else:
          task.combatShelterDoor = none(BlockPos)
          task.combatShelterDoorOpen = false
          task.nav = initNav(ip.x.float64 + 0.5, ip.y.float64, ip.z.float64 + 0.5, 0.4)
          task.status = "ducking under overhead roof cover"
        task.combatPhase = cbWalkShelter
        found = true
    except CatchableError:
      discard
    if not found:
      task.combatRetreatTicks = 0
      if task.combatTarget.kind in ["phantom", "enderman"] and not task.combatUnarmed and task.combatHealth > RetreatHealth:
        task.status = &"holding ground against {task.combatTarget.kind}"
        task.combatPhase = cbPoll
      else:
        task.status = if task.combatUnarmed: "retreating (unarmed)" else: &"retreating from {task.combatTarget.kind}"
        task.combatPhase = cbRetreat

  of cbOpenShelterDoor:
    try:
      if parseJson(reply){"ok"}.getBool():
        task.combatShelterDoorOpen = true
    except CatchableError:
      discard
    if task.combatShelterInside.isSome:
      let ip = task.combatShelterInside.get()
      task.nav = initNav(ip.x.float64 + 0.5, ip.y.float64, ip.z.float64 + 0.5, 0.9)
    task.combatPhase = cbWalkShelter

  of cbCloseShelterDoor:
    task.combatShelterDoorOpen = false
    finishCombat(task, true, "Retreated inside a shelter and closed the door behind me.")

  of cbPostEquipArmor:
    finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")

  of cbPoll:
    task.combatHostiles.setLen(0)
    task.combatCrystals.setLen(0)
    task.combatFireballId = 0
    task.combatFireballKind = ""
    task.combatFireballDist = 99.0
    var sawHostilePiglin = false
    var sawNeutralEnderman = false
    var sawWarden = false
    var wardenEntry = HostileEntry()
    try:
      let doc = parseJson(reply)
      task.combatHealth = doc{"health"}.getFloat(view.health.float64)
      task.combatFood = doc{"food"}.getInt(20)
      task.combatDifficulty = doc{"difficulty"}.getStr("normal")
      task.combatRiding = doc{"riding"}.getBool(false)
      task.combatAttackCharge = doc{"attackCharge"}.getFloat(1.0)
      task.combatPoisoned = doc{"poisoned"}.getBool(false)
      task.combatWithered = doc{"withered"}.getBool(false)
      task.combatLevitating = doc{"levitating"}.getBool(false)
      task.combatHungry = doc{"hungry"}.getBool(false)
      task.combatSlowed = doc{"slowed"}.getBool(false)
      task.combatBlinded = doc{"blinded"}.getBool(false)
      task.combatFreezing = doc{"freezing"}.getBool(false)
      task.combatHasTotemOffhand = doc{"hasTotemOffhand"}.getBool(false)
      task.combatHasLoyaltyTrident = doc{"hasLoyaltyTrident"}.getBool(false)
      task.combatTridentInFlight = doc{"tridentInFlight"}.getBool(false)
      task.combatInHarmCloud = doc{"inHarmCloud"}.getBool(false)
      task.combatCloudRadius = doc{"harmCloudRadius"}.getFloat(0.0)
      task.combatCloudX = doc{"harmCloudX"}.getFloat(view.x)
      task.combatCloudZ = doc{"harmCloudZ"}.getFloat(view.z)
      task.combatFireResistant = doc{"fireResistant"}.getBool(false)
      task.combatHasFireResPotion = doc{"hasFireResPotion"}.getBool(false)
      task.combatHasHealingPotion = doc{"hasHealingPotion"}.getBool(false)
      task.combatHasRegenPotion = doc{"hasRegenPotion"}.getBool(false)
      task.combatRegenerating = doc{"regenerating"}.getBool(false)
      task.combatOnFire = doc{"onFire"}.getBool(false)
      task.combatAirSupply = doc{"airSupply"}.getInt(300)
      task.combatMaxAirSupply = doc{"maxAirSupply"}.getInt(300)
      if task.combatAirSupply < 140:
        task.combatNeedAir = true
      elif task.combatAirSupply >= 270 or not view.headInWater:
        task.combatNeedAir = false
      task.combatShieldCooldown = doc{"shieldCooldown"}.getBool(false)
      task.combatWearingGold = doc{"wearingGold"}.getBool(false)
      task.combatUnderRoof = doc{"underRoof"}.getBool(false)
      task.combatShieldRaised = doc{"shieldBlocking"}.getBool(false) or doc{"usingItem"}.getBool(false)
      if doc{"nearbyFireballs"} != nil and doc["nearbyFireballs"].kind == JArray and doc["nearbyFireballs"].len > 0:
        let fb = doc["nearbyFireballs"][0]
        task.combatFireballId = fb{"id"}.getInt()
        task.combatFireballKind = fb{"kind"}.getStr("fireball")
        task.combatFireballDist = fb{"distance"}.getFloat(99.0)
        task.combatFireballX = fb{"x"}.getFloat(view.x)
        task.combatFireballY = fb{"y"}.getFloat(view.y + 1.0)
        task.combatFireballZ = fb{"z"}.getFloat(view.z)
      if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
        for row in doc["hostiles"]:
          let hType = row{"type"}.getStr("hostile")
          let dist = row{"distance"}.getFloat(99.0)
          if hType == "warden" and dist <= 26.0:
            if not sawWarden or dist < wardenEntry.distance:
              sawWarden = true
              wardenEntry = HostileEntry(
                id: row{"id"}.getInt(),
                kind: "warden",
                x: row{"x"}.getFloat(),
                y: row{"y"}.getFloat(),
                z: row{"z"}.getFloat(),
                distance: dist,
                height: row{"height"}.getFloat(2.9),
                width: row{"width"}.getFloat(0.9),
                visible: row{"visible"}.getBool(false)
              )
            continue
          let atk = row{"attackable"}.getBool(false)
          if hType == "piglin" and not task.combatWearingGold and dist <= 16.0:
            sawHostilePiglin = true
          if hType == "enderman" and not atk and dist <= 14.0:
            sawNeutralEnderman = true
          if not atk: continue
          let isCharged = row{"charged"}.getBool(false)
          let maxR = if hType == "ender_dragon": 38.0
            elif hType in ["ghast", "wither"]: 26.0
            elif hType == "creeper" and isCharged: 24.0
            elif hasBowAndArrows(view, task.combatHasLoyaltyTrident) or task.combatTridentInFlight: 19.5
            else: EngageRadius
          if dist > maxR: continue
          let hId = row{"id"}.getInt()
          let hVis = row{"visible"}.getBool(false)
          if not hVis and hId in task.combatUnreachableIds:
            continue
          task.combatHostiles.add HostileEntry(
            id: hId,
            kind: hType,
            x: row{"x"}.getFloat(),
            y: row{"y"}.getFloat(),
            z: row{"z"}.getFloat(),
            distance: dist,
            height: row{"height"}.getFloat(1.8),
            width: row{"width"}.getFloat(0.6),
            visible: hVis,
            baby: row{"baby"}.getBool(false),
            flying: row{"flying"}.getBool(false),
            inWater: row{"inWater"}.getBool(false),
            swelling: row{"swelling"}.getBool(false),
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
          task.combatCrystals.add EndCrystalEntry(
            id: row{"id"}.getInt(),
            x: row{"x"}.getFloat(),
            y: row{"y"}.getFloat(),
            z: row{"z"}.getFloat(),
            distance: row{"distance"}.getFloat(99.0),
            visible: row{"visible"}.getBool(false)
          )
    except CatchableError:
      discard

    # Strict Warden stealth avoidance: NEVER fight, shoot, sprint, or jump near a Warden—crouch and back away silently!
    if sawWarden:
      if wardenEntry.distance >= 24.0:
        task.combatTarget = HostileEntry()
        finishCombat(task, true, "Sneaked silently clear of the Warden.")
        return
      task.combatTarget = wardenEntry
      task.combatRetreatTicks = 0
      task.status = "sneaking silently away from Warden"
      task.combatPhase = cbSneakWarden
      return
    elif task.combatTarget.kind == "warden":
      task.combatTarget = HostileEntry()

    # Totem of Undying offhand priority: swap Totem into offhand when critically endangered (<= 8 HP or cornered
    # by a swelling creeper), and restore offhand shield once safely recovered (>= 14 HP).
    if not task.combatHasTotemOffhand and view.findSlot("totem_of_undying") >= 0 and
        (task.combatHealth <= 8.0 or (view.threatCreeperSwelling and view.threatDist <= 5.5'f32)):
      task.status = "swapping Totem of Undying into offhand"
      task.combatPhase = cbEquipTotem
      return
    if task.combatHasTotemOffhand and task.combatHealth >= 14.0 and not view.threatCreeperSwelling and
        view.findSlot("shield") >= 0:
      task.status = "swapping shield back into offhand"
      task.combatPhase = cbEquipShield
      return

    # If a Piglin is nearby and we carry gold armor, equip it immediately so Piglins become neutral.
    if sawHostilePiglin and not task.combatWearingGold and hasCarriedGoldArmor(view):
      task.combatHasPiglin = true
      task.status = "equipping gold armor for Piglins"
      task.combatPhase = cbEquipArmor
      return

    # Clear poison/wither with a carried milk bucket before continuing.
    if (task.combatPoisoned or task.combatWithered) and view.findSlot("milk_bucket") >= 0:
      task.status = if task.combatWithered: "drinking milk to clear wither" else: "drinking milk to clear poison"
      task.combatPhase = cbDrinkMilk
      return

    # Proactively drink Fire Resistance when engaging Blazes/Ghasts/Magma Cubes or burning in the Nether.
    var hasFireThreat = false
    for h in task.combatHostiles:
      if h.kind in ["blaze", "ghast", "magma_cube"]:
        hasFireThreat = true
        break
    if (hasFireThreat or (task.combatOnFire and view.nonOverworld)) and
        not task.combatFireResistant and task.combatHasFireResPotion:
      task.combatPotionEffect = "fire_resistance"
      task.status = "drinking Fire Resistance potion"
      task.combatPhase = cbDrinkPotion
      return

    # Drink carried Healing or Regeneration potion when injured (<= 11 HP) in tough combat.
    if task.combatHealth <= 11.0:
      if task.combatHasHealingPotion:
        task.combatPotionEffect = "healing"
        task.status = "drinking Potion of Healing"
        task.combatPhase = cbDrinkPotion
        return
      elif task.combatHasRegenPotion and not task.combatRegenerating:
        task.combatPotionEffect = "regeneration"
        task.status = "drinking Potion of Regeneration"
        task.combatPhase = cbDrinkPotion
        return

    # Auto-eat emergency golden apple when critically injured or levitating while hurt, or best safe food when hungry/healing.
    if (task.combatHealth <= 10.0 or (task.combatLevitating and task.combatHealth <= 14.0)) and hasGoldenApple(view):
      task.combatEatPrefer = "golden_apple"
      task.status = if task.combatLevitating: "eating golden apple for levitation fall protection"
        else: "eating golden apple for emergency healing"
      task.combatPhase = cbEatFood
      return
    if (task.combatFood <= 16 or (task.combatHungry and task.combatFood < 19) or
        ((task.combatHealth < 16.0 or task.combatPoisoned or task.combatWithered) and task.combatFood < 20)) and hasCarriedFood(view):
      task.combatEatPrefer = ""
      task.status = if task.combatWithered: "eating food to out-heal wither"
        elif task.combatPoisoned: "eating food to out-heal poison"
        elif task.combatHungry: "eating food to recover from Husk hunger"
        else: "eating food to restore hunger and health"
      task.combatPhase = cbEatFood
      return

    # Deflect incoming Ghast fireballs or break incoming Shulker bullets within reach.
    if task.combatFireballId > 0 and task.combatFireballDist <= 5.2:
      task.status = if task.combatFireballKind == "shulker_bullet": "breaking incoming Shulker bullet"
        else: "deflecting Ghast fireball"
      task.combatPhase = cbDeflect
      return

    # Dismount cleanly from any boat/vehicle during active combat or lingering clouds so movement, shield & melee work freely.
    if task.combatRiding and (task.combatHostiles.len > 0 or task.combatInHarmCloud or task.combatCrystals.len > 0):
      task.status = "dismounting boat to defend against ambush"
      task.combatPhase = cbDismount
      return

    # Immediately step out of harmful lingering AreaEffectCloud puddles (Dragon's Breath, Poison/Harming/Wither).
    if task.combatInHarmCloud and task.combatCloudRadius > 0.1:
      task.combatCloudTicks = 0
      task.status = "stepping clear of harmful lingering cloud"
      task.combatPhase = cbEvadeCloud
      return

    # Prioritize destroying nearby End Crystals safely from >= 8 blocks via ranged fire (NEVER melee-suicide a crystal!).
    var immediateCreeper = false
    for h in task.combatHostiles:
      if h.kind == "creeper" and (h.swelling or h.distance <= 6.5):
        immediateCreeper = true
        break
    if not immediateCreeper and task.combatCrystals.len > 0:
      var bestCrystal = task.combatCrystals[0]
      for c in task.combatCrystals:
        if c.visible and (not bestCrystal.visible or c.distance < bestCrystal.distance):
          bestCrystal = c
      let readyCrystalRanged = hasBowAndArrows(view, task.combatHasLoyaltyTrident)
      task.combatHasBow = readyCrystalRanged or task.combatTridentInFlight
      if bestCrystal.distance < 8.0:
        task.combatTargetCrystal = bestCrystal
        task.combatCrystalTicks = 0
        task.status = "backing clear of End Crystal blast radius"
        task.combatPhase = cbBackoffCrystal
        return
      elif task.combatHasBow:
        task.combatTargetCrystal = bestCrystal
        if readyCrystalRanged and bestCrystal.visible and view.tick - task.combatLastShotTick >= 16:
          task.status = "sniping End Crystal from safe range"
          task.combatPhase = cbSnipeCrystal
          return
        task.combatCrystalTicks = 0
        task.status = if bestCrystal.visible: "holding safe range on End Crystal"
          else: "repositioning for clear End Crystal line of sight"
        task.combatPhase = cbBackoffCrystal
        return

    if task.combatHostiles.len == 0:
      if task.combatTridentInFlight and view.tick - task.combatLastShotTick < 75:
        # Wait briefly on safe footing so our returning Loyalty Trident lands back in inventory before moving on.
        task.combatTarget = HostileEntry()
        task.status = "catching returning Loyalty Trident"
        task.netherLastPollTick = view.tick
        task.combatPhase = cbEngage
        return
      if task.combatShieldRaised or view.shieldBlocking:
        task.combatTarget = HostileEntry()
        task.combatPhase = cbLowerShield
        return
      if task.combatDefeated > 0:
        if hasCarriedArmor(view):
          task.status = "equipping recovered armor"
          task.combatPhase = cbPostEquipArmor
          return
        finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")
      elif task.combatCrystalsDestroyed > 0:
        finishCombat(task, true, &"Destroyed {task.combatCrystalsDestroyed} End Crystal(s) safely from range.")
      elif task.combatHits > 0:
        finishCombat(task, true, "Drove off the nearby hostile mob.")
      elif task.combatCreeperBackoffTicks > 0:
        finishCombat(task, true, "Kept clear of the creeper without letting it detonate.")
      elif task.combatRetreatTicks > 0:
        finishCombat(task, true, "Retreated safely away from hostile mobs.")
      elif sawNeutralEnderman:
        finishCombat(task, true, "Left the neutral Enderman undisturbed.")
      else:
        finishCombat(task, true, "Area looks clear of hostile mobs.")
      return

    let target = pickBestTarget(task.combatHostiles, view)
    task.combatTarget = target
    let readyRangedNow = hasBowAndArrows(view, task.combatHasLoyaltyTrident)
    task.combatHasBow = readyRangedNow or task.combatTridentInFlight
    task.combatUnarmed = (not isArmedForCombat(view, task.combatHasLoyaltyTrident)) and (not task.combatTridentInFlight)
    var closeCount = 0
    for h in task.combatHostiles:
      if h.distance <= 7.5: inc closeCount

    # 0. Safe Ender Pearl emergency escape if stuck in lava or cornered with no safe walkout (only at > 6.5 HP; never in the End).
    if view.findSlot("ender_pearl") >= 0 and task.combatHealth > 6.5 and (view.tick - task.combatLastPearlTick >= 60) and
        (view.inLava or (task.combatHealth <= 9.0 and view.safeDirMask == 0'u8 and closeCount > 0)):
      task.status = "throwing Ender Pearl onto safe ground"
      task.combatPhase = cbThrowPearl
      return

    # 1. Creeper-safe policy: shoot non-swelling creepers cleanly at safe ranged distance (>= 4.6 normal, >= 8.5 Charged)
    #    when carrying a Bow/Crossbow/Loyalty Trident; NEVER walk into a creeper for melee near structures or while swelling!
    #    Charged Creepers have double blast power (6.0 vs 3.0) -> +5 blocks extended danger/safe kite margins!
    if target.kind == "creeper":
      let cDanger = if target.charged: CreeperDangerDist + 5.0 else: CreeperDangerDist
      let cSafe = if target.charged: CreeperSafeDist + 5.0 else: CreeperSafeDist
      let minBow = if target.charged: 8.5 else: 4.8
      let canSafeRanged = task.combatHasBow and target.visible and not target.bowBlockedByAlly and
        not target.swelling and target.distance >= minBow
      if canSafeRanged:
        if readyRangedNow and view.tick - task.combatLastShotTick >= 12:
          task.status = if target.charged: "shooting Charged Creeper from extended safe range"
            else: "shooting creeper from safe distance"
          task.combatPhase = cbShootBow
          return
        task.combatRetreatTicks = 0
        task.status = if task.combatTridentInFlight: "holding range for returning Loyalty Trident"
          elif target.charged: "holding extended range on Charged Creeper"
          else: "holding range to finish creeper"
        task.combatPhase = cbKiteCreeper
        return
      elif not target.visible and not target.swelling:
        # Creeper is behind a solid wall/house: if armed with ranged weapon, route out via A* (opening doors!) to a safe firing angle;
        # otherwise do not run endlessly into the interior back wall.
        if task.combatHasBow and target.distance >= (if target.charged: 7.5 else: 4.5):
          if task.nav.radius == 0 or task.nav.radius > 2.0 or dist2(task.nav.targetX, task.nav.targetZ, target.x, target.z) > 2.0:
            task.nav = initNav(target.x, target.y, target.z, 1.5)
          task.status = "routing to clear line of sight on creeper"
          task.combatPhase = cbEngage
          return
        elif not hasNonCreeperHostile(task.combatHostiles):
          finishCombat(task, true, "Kept clear of the creeper behind solid cover.")
          return
      elif target.swelling or target.distance <= cDanger or view.nearStructure:
        task.combatRetreatTicks = 0
        task.status = if target.charged: "kiting Charged Creeper far clear of structures"
          else: "kiting creeper away from structures"
        task.combatPhase = cbKiteCreeper
        return
      elif target.distance < cSafe:
        # Keep kiting until genuinely clear of creeper aggro/blast range so we don't walk right back into it.
        task.combatRetreatTicks = 0
        task.status = if target.charged: "luring Charged Creeper well clear" else: "luring creeper well clear"
        task.combatPhase = cbKiteCreeper
        return
      elif not hasNonCreeperHostile(task.combatHostiles):
        finishCombat(task, true, if target.charged: "Kept well clear of the Charged Creeper without letting it detonate."
          else: "Kept clear of the creeper without letting it detonate.")
        return

    # 2. Gear-aware retreat: unarmed, low health, or outnumbered -> shelter behind a closed door or sprint clear!
    #    On Hard difficulty, Zombies & Vindicators can break wooden doors—never passively hide behind a wooden door against them!
    let doorBreakerHard = task.combatDifficulty == "hard" and
      target.kind in ["zombie", "husk", "zombie_villager", "vindicator"]
    let totemProtected = task.combatHasTotemOffhand or task.combatRegenerating
    let outnumberedRetreat = closeCount >= 3 and task.combatHealth < 12.0 and not totemProtected and
      not (target.kind in ["evoker", "silverfish", "endermite"] and task.combatHealth > 10.0)
    if task.combatUnarmed or (task.combatHealth <= RetreatHealth and not totemProtected) or outnumberedRetreat:
      if not doorBreakerHard:
        if not task.combatShelterChecked:
          task.combatShelterChecked = true
          task.status = "looking for nearby shelter"
          task.combatPhase = cbFindShelter
          return
        if task.combatShelterDoor.isSome and task.combatShelterInside.isSome:
          let ip = task.combatShelterInside.get()
          if dist2(view.x, view.z, ip.x.float64 + 0.5, ip.z.float64 + 0.5) <= 1.6 and abs(view.y - ip.y.float64) <= 1.5:
            if task.combatShelterDoorOpen:
              task.combatPhase = cbCloseShelterDoor
            else:
              finishCombat(task, true, "")
            return
      task.combatRetreatTicks = 0
      task.status = if doorBreakerHard: &"retreating clear of door-breaking {target.kind} (Hard mode)"
        elif task.combatUnarmed: &"retreating unarmed from {target.kind}"
        else: &"retreating from {target.kind}"
      task.combatPhase = cbRetreat
      return

    # 2b. Phantom overhead-cover preference: duck under a solid roof/shelter if exposed to the sky!
    if target.kind == "phantom":
      if task.combatUnderRoof:
        # Already safe under a roof! Shoot with bow if visible, strike if it swoops inside, else stay covered.
        if task.combatHasBow and target.visible and view.tick - task.combatLastShotTick >= 18:
          task.status = "shooting phantom from under roof cover"
          task.combatPhase = cbShootBow
          return
        if target.distance <= 3.1 and target.visible:
          task.combatPhase = cbAttack
          return
        finishCombat(task, true,
          if task.combatRetreatTicks > 0: "Ducked under overhead roof cover safe from the phantom." else: "")
        return
      elif not task.combatShelterChecked and not task.combatHasBow:
        task.combatShelterChecked = true
        task.status = "looking for overhead roof cover from phantom"
        task.combatPhase = cbFindShelter
        return

    # 2c. Provoked Enderman: prefer fighting from under a nearby 2-block-high roof where the 2.9-tall Enderman cannot enter!
    if target.kind == "enderman" and not task.combatUnderRoof and not task.combatShelterChecked and target.distance > 3.8:
      task.combatShelterChecked = true
      task.status = "checking for 2-block roof cover against Enderman"
      task.combatPhase = cbFindShelter
      return

    # 3. Ghast, Phantom, Ravager, Guardian, Trident Drowned, Hoglin/Zoglin, slowed Stray, or open-range bow shot
    #    (never shoot Endermen — they teleport; only bow Shulkers if elevated/unreachable since closed shells deflect arrows;
    #     never fire when a friendly ally is in the line of fire!).
    let bowRange =
      if target.kind in ["ghast", "phantom"] or abs(target.y - view.y) > 1.6: 3.0
      elif view.onNarrowLedge or view.nearLava: 3.2
      elif target.kind == "blaze": 3.5
      elif target.kind in ["wither", "ender_dragon"]: 4.0
      elif target.kind in ["ravager", "guardian", "elder_guardian"] or (target.kind == "stray" and task.combatSlowed): 4.5
      elif target.kind == "drowned" and target.ranged: 5.0
      elif target.kind in ["hoglin", "zoglin"]: 5.5
      else: 6.5
    let shulkerMeleePrefer = target.kind == "shulker" and abs(target.y - view.y) <= 1.5 and
      not view.blocked and target.distance <= 5.5
    let bowCooldown = if target.kind in ["ghast", "ravager", "wither", "ender_dragon"]: 16 else: 18
    if readyRangedNow and target.visible and not target.bowBlockedByAlly and
        target.kind != "enderman" and not target.projectileImmune and not shulkerMeleePrefer and
        (target.kind == "ghast" or (target.kind in ["wither", "ender_dragon"] and target.flying) or target.distance >= bowRange):
      if view.tick - task.combatLastShotTick >= bowCooldown:
        task.status = &"shooting {target.kind} with bow"
        task.combatPhase = cbShootBow
        return
    if task.combatTridentInFlight and not isArmedForCombat(view, false) and target.distance > 3.5:
      # Hold safe spacing while our only weapon (Loyalty Trident) flies back into inventory.
      task.netherLastPollTick = view.tick
      task.status = "catching returning Loyalty Trident"
      task.combatPhase = cbEngage
      return

    # 4. Axe wielders (Vindicator / Piglin Brute) disable shields; Witch splash potions bypass shields;
    #    Wither Armor Phase 2 requires full-speed sprint melee to out-DPS Wither regen;
    #    drop shield against Shulkers when no bullet is in flight so we sprint cleanly to teleported Shulkers.
    if (target.axeWielder or target.kind == "witch" or not target.visible or
        (target.kind in ["wither", "ender_dragon"] and target.projectileImmune) or
        (target.kind == "shulker" and task.combatFireballId == 0)) and
        (task.combatShieldRaised or view.shieldBlocking):
      task.combatPhase = cbLowerShield
      return

    # 5. Ranged mobs (Skeleton/Stray/Pillager/Trident Drowned/Blaze/Shulker), heavy Ravagers/Zoglins,
    #    or while Blinded/Darkened: raise offhand shield while visible and closing or recharging.
    let shieldUseful = (target.ranged or target.kind in ["ravager", "zoglin"] or task.combatBlinded) and
      not target.axeWielder and target.kind != "witch" and target.kind != "evoker" and
      not (target.kind in ["wither", "ender_dragon"] and target.projectileImmune) and
      not (target.kind in ["guardian", "elder_guardian"] and view.inWater) and
      not (target.kind == "shulker" and task.combatFireballId == 0)
    let cooldownReady = (view.tick - task.combatLastAttackTick >= weaponCooldownTicks(view)) and
      task.combatAttackCharge >= 0.9
    if shieldUseful and target.visible and view.hasShieldOffhand and
        not task.combatShieldCooldown and not view.shieldBlocking and
        (target.distance > 2.9 or not cooldownReady):
      task.status = &"blocking {target.kind} with shield"
      task.combatPhase = cbRaiseShield
      return

    # 6. Melee engagement (only enter cbAttack when within hitbox-edge reach AND with actual line of sight).
    let meleeReach = meleeReachFor(target)
    task.status = &"engaging {target.kind}"
    if target.distance <= meleeReach and target.visible:
      task.combatPhase = cbAttack
    else:
      let navRad = if target.visible: 1.4 else: 0.5
      if task.nav.radius == 0 or abs(task.nav.radius - navRad) > 0.2 or
          dist2(task.nav.targetX, task.nav.targetZ, target.x, target.z) > 1.5:
        task.nav = initNav(target.x, target.y, target.z, navRad)
      task.combatPhase = cbEngage

  of cbAttack:
    var performed = false
    var alive = true
    try:
      let doc = parseJson(reply)
      task.combatAttackCharge = doc{"attackCharge"}.getFloat(0.0)
      if doc{"ok"}.getBool() and doc{"performed"}.getBool(false):
        performed = true
        inc task.combatHits
        task.combatLastAttackTick = view.tick
        alive = doc{"alive"}.getBool(true)
        if not alive:
          inc task.combatDefeated
    except CatchableError:
      discard
    task.netherLastPollTick = view.tick
    # Immediately re-raise shield between swings against shield-blockable ranged threats while weapon recharges!
    if performed and alive and task.combatTarget.ranged and not task.combatTarget.axeWielder and
        task.combatTarget.kind != "witch" and task.combatTarget.kind != "evoker" and
        not (task.combatTarget.kind == "wither" and task.combatTarget.projectileImmune) and
        view.hasShieldOffhand and not task.combatShieldCooldown:
      task.combatPhase = cbRaiseShield
    else:
      task.combatPhase = cbPoll

  else:
    discard

