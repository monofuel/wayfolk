## Survival hostile mob handling, per-mob combat tactics, gear-aware shelter retreat, and creeper-safe kiting (#14).
## Uses the Java Survival bridge (`survival`, `attackEntity`, `equipArmor`, `equipOffhand`,
## `raiseShield`, `shootBow`, `drinkMilk`, `deflectProjectile`, `findShelter`, `openDoor`, `closeDoor`):
## - Proper vanilla weapon recharge (`attackCharge >= 0.9` + per-weapon cooldown ticks) and hit-and-move spacing.
## - Real A* `stepNav` engagement around walls, fences, pillars, and doorways.
## - Gear-aware retreat: unarmed or low-HP bots seek a nearby roofed shelter and close its door behind them,
##   or sprint-kite away from live pursuers when no shelter is reachable.
## - Ranged mobs (Skeleton/Stray/Pillager/Drowned/Blaze): shield block while closing, drop to land full-charge
##   strikes, re-raise between swings (never holding shield against axe-wielding Vindicators/Piglin Brutes).
## - Creepers: never melee near chests/builds; lure well clear of structures, bow in open ground, and keep
##   handling secondary non-creeper threats without letting the creeper detonate.

import
  std/[json, math, options, strformat, strutils],
  ./[nav, types]

const
  Weapons = [
    "netherite_sword", "diamond_sword", "trident", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"
  ]
  ArmorSuffixes = ["_helmet", "_chestplate", "_leggings", "_boots"]
  GoldArmor = ["golden_boots", "golden_helmet", "golden_leggings", "golden_chestplate"]
  ArrowItems = ["arrow", "spectral_arrow", "tipped_arrow"]
  SafeFoods = [
    "enchanted_golden_apple", "golden_apple", "golden_carrot", "cooked_beef", "cooked_porkchop",
    "cooked_mutton", "cooked_salmon", "cooked_cod", "cooked_chicken", "cooked_rabbit",
    "baked_potato", "bread", "pumpkin_pie", "apple", "carrot", "melon_slice", "sweet_berries",
    "glow_berries", "dried_kelp", "cookie", "beetroot", "beetroot_soup", "mushroom_stew", "rabbit_stew"
  ]
  RetreatHealth = 8.0
  CreeperDangerDist = 9.5
  CreeperSafeDist = 14.0
  EngageRadius = 15.0

proc findBestWeaponSlot(view: ActorView): int =
  ## Return inventory slot of the best carried melee weapon, or -1 if unarmed.
  for w in Weapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc weaponCooldownTicks(view: ActorView): int64 =
  ## Return full vanilla 1.20.1 attack recharge duration (in game ticks) for the best carried/held weapon.
  var held = ""
  for e in view.inventory:
    if e.slot == view.selectedSlot:
      held = e.item
      break
  if held == "":
    let s = findBestWeaponSlot(view)
    if s >= 0:
      for e in view.inventory:
        if e.slot == s:
          held = e.item
          break
  if held.endsWith("_sword"): 13
  elif held in ["wooden_axe", "stone_axe"]: 25
  elif held == "iron_axe": 23
  elif held.endsWith("_axe"): 20
  elif held == "trident": 19
  else: 6

proc hasCarriedArmor(view: ActorView): bool =
  ## Return true when carrying any armor piece in main inventory.
  for entry in view.inventory:
    for suf in ArmorSuffixes:
      if entry.item.endsWith(suf):
        return true
  false

proc hasCarriedGoldArmor(view: ActorView): bool =
  ## Return true when carrying any gold armor piece for Nether Piglin neutrality.
  for g in GoldArmor:
    if view.findSlot(g) >= 0: return true
  false

proc hasBowAndArrows(view: ActorView, hasLoyaltyTrident = false): bool =
  ## Return true when carrying a Bow or Crossbow with arrows, or a Loyalty-enchanted Trident.
  if view.findSlot("bow") >= 0 or view.findSlot("crossbow") >= 0:
    for a in ArrowItems:
      if view.findSlot(a) >= 0: return true
  if hasLoyaltyTrident and view.findSlot("trident") >= 0:
    return true
  false

proc isArmedForCombat(view: ActorView, hasLoyaltyTrident = false): bool =
  ## Return true when carrying a melee weapon or a ranged weapon (bow/crossbow+arrows or Loyalty trident).
  findBestWeaponSlot(view) >= 0 or hasBowAndArrows(view, hasLoyaltyTrident)

proc hasGoldenApple(view: ActorView): bool =
  ## Return true when carrying a golden apple or enchanted golden apple for emergencies.
  view.findSlot("golden_apple") >= 0 or view.findSlot("enchanted_golden_apple") >= 0

proc hasCarriedFood(view: ActorView): bool =
  ## Return true when carrying any safe edible food item.
  for f in SafeFoods:
    if view.findSlot(f) >= 0: return true
  false

proc targetAimY(t: HostileEntry): float64 =
  ## Aim cleanly at torso/center-mass: never stare at Enderman eyes (y+2.55), and aim low for Silverfish/Endermites/Slimes/Cave Spiders/Babies.
  if t.kind == "enderman":
    return t.y + 1.0
  if t.kind == "wither":
    return t.y + 1.4
  if t.kind == "ender_dragon":
    return t.y + 2.0
  if t.kind in ["silverfish", "endermite"] or (t.height > 0.05 and t.height <= 0.45):
    let h = if t.height > 0.1: t.height else: 0.3
    return t.y + max(0.12, h * 0.5)
  if t.kind in ["slime", "magma_cube"]:
    let h = if t.height > 0.1: t.height else: 1.0
    return t.y + max(0.22, h * 0.45)
  let h = if t.height > 0.1: t.height else: (if t.baby: 0.98 else: 1.8)
  t.y + max(0.28, h * 0.55)

proc meleeReachFor(t: HostileEntry): float64 =
  ## Vanilla-accurate center-to-center melee reach accounting for wide/tiny hitboxes (Large Slimes, Hoglins, Zoglins, Shulkers, Silverfish).
  if t.kind == "shulker":
    return 3.2
  if t.kind == "wither":
    return 3.95
  if t.kind == "ender_dragon":
    return 2.7 + min(8.5, max(1.5, t.width * 0.5))
  if t.kind in ["silverfish", "endermite"]:
    return 3.15
  if t.kind in ["phantom", "vex", "drowned"]:
    return 3.1
  let halfW = if t.width > 0.6: t.width * 0.5 else: 0.3
  min(3.95, 2.7 + halfW)

proc hasNonCreeperHostile(hostiles: seq[HostileEntry]): bool =
  for h in hostiles:
    if h.kind != "creeper": return true
  false

proc chooseSafeRetreatYaw(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick the safest retreat yaw aligned with (wantX, wantZ), strictly staying inside safeDirMask on bridges/ledges.
  chooseSafeDirectionYaw(view, wantX, wantZ)

proc hasOpenEscapeDir(view: ActorView, wantX, wantZ: float64): bool =
  ## True when at least one grid-safe direction moves away from or perpendicular to a threat (not dead-ended).
  if view.safeDirMask == 0'u8: return false
  let norm = hypot(wantX, wantZ)
  if norm < 0.05: return true
  let dx = wantX / norm
  let dz = wantZ / norm
  const compassDirs = [
    (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
    (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
  ]
  for i, d in compassDirs:
    if (view.safeDirMask and (1'u8 shl i)) == 0'u8: continue
    if d[0] * dx + d[1] * dz >= -0.25:
      return true
  false

proc startCombat*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start active hostile defense, creeper-safe kiting, or gear-aware shelter/tactical retreat.
  let urgentCreeper = view.threatCreeperSwelling or (view.threatCreeper and view.threatDist <= 7.5'f32)
  let urgentTotem = view.health <= 8.0'f32 and view.findSlot("totem_of_undying") >= 0
  let initialPhase =
    if urgentTotem: cbEquipTotem
    elif urgentCreeper: cbKiteCreeper
    elif hasCarriedArmor(view) or (view.findSlot("shield") >= 0 and not view.hasShieldOffhand): cbEquipArmor
    else: cbPoll
  var initTarget = HostileEntry()
  if urgentCreeper:
    initTarget = HostileEntry(
      id: view.threatId.int,
      kind: "creeper",
      x: view.x + view.threatDx.float64,
      y: view.y,
      z: view.z + view.threatDz.float64,
      distance: view.threatDist.float64,
      height: 1.7,
      swelling: view.threatCreeperSwelling
    )
  task = BotTask(
    kind: tkCombat,
    status: if urgentCreeper: "kiting creeper away" else: "scanning for hostile mobs",
    startedTick: view.tick,
    deadlineTick: view.tick + 1200,
    combatPhase: initialPhase,
    combatTarget: initTarget,
    combatHealth: view.health.float64,
    combatFood: 20,
    combatAttackCharge: 1.0,
    combatRetreatTicks: 0,
    combatDefeated: 0,
    combatHits: 0,
    combatHasBow: hasBowAndArrows(view),
    combatHasPiglin: view.nonOverworld,
    combatUnarmed: not isArmedForCombat(view),
    combatAirSupply: 300,
    combatMaxAirSupply: 300,
    combatLastAttackTick: view.tick - 30,
    combatShelterChecked: false,
    replyRecipient: recipient
  )

proc finishCombat(task: var BotTask, ok: bool, msg: string) =
  ## Finish hostile defense with an honest summary.
  task.finished = true
  task.ok = ok
  task.message = msg

proc pickBestTarget(hostiles: seq[HostileEntry], view: ActorView): HostileEntry =
  ## Prioritize swelling/close/charged creepers, creepers near structures, hostiles attacking Villagers,
  ## Evokers (before Vexes), Witches (burst priority), then nearest non-creeper non-vex hostile.
  for h in hostiles:
    if h.kind == "creeper" and (h.swelling or h.distance <= CreeperDangerDist or (h.charged and h.distance <= 20.0)):
      return h
  if view.nearStructure or hasBowAndArrows(view):
    for h in hostiles:
      if h.kind == "creeper" and (h.visible or h.distance <= 8.5 or (view.nearStructure and hasBowAndArrows(view))) and h.distance <= 18.0:
        return h
  for h in hostiles:
    if h.targetingVillager and h.kind != "creeper" and h.distance <= 16.0:
      return h
  for h in hostiles:
    if h.kind == "evoker" and h.distance <= 15.0:
      return h
  for h in hostiles:
    if h.kind == "witch" and h.distance <= 14.0:
      return h
  # Prefer engaging non-creeper, non-vex hostiles first when available.
  for h in hostiles:
    if h.kind != "creeper" and h.kind != "vex":
      return h
  for h in hostiles:
    if h.kind != "creeper":
      return h
  hostiles[0]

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
          task.nav = initNav(ip.x.float64 + 0.5, ip.y.float64, ip.z.float64 + 0.5, 0.9)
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
    let stopDist = if task.combatShelterDoor.isSome: 1.6 else: 0.8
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
      if insideDist <= 1.8:
        if task.combatTarget.kind == "enderman" and not task.combatUnarmed:
          task.combatUnderRoof = true
          task.combatPhase = cbPoll
        elif task.combatShelterDoor.isSome:
          task.combatPhase = cbCloseShelterDoor
        else:
          finishCombat(task, true, "Ducked under overhead roof cover safe from the phantom.")
      else:
        task.nav = initNav(ip.x.float64 + 0.5, ip.y.float64, ip.z.float64 + 0.5, 0.8)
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
