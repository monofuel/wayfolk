## Survival hostile mob handling, per-mob combat tactics, and creeper-safe retreat (#14).
## Uses the Java Survival bridge (`survival`, `attackEntity`, `equipArmor`, `equipOffhand`,
## `raiseShield`, `shootBow`, `drinkMilk`, `deflectProjectile`) with wiki-sourced tactics:
## - Creepers: never melee near chests/builds; kite away >10-16 blocks, bow in open ground,
##   or emergency shield if cornered.
## - Ranged mobs (Skeleton/Stray/Pillager/Blaze): raise offhand shield while advancing or shoot bow.
## - Axe mobs (Vindicator/Piglin Brute): avoid holding shield (axes disable it for 5s).
## - Neutral mobs (Enderman/Zombified Piglin/daytime Spider/gold-armored Piglin): strict respect.
## - Nether Piglins: auto-equip carried gold armor so they stay neutral.
## - Ghasts: deflect nearby fireballs or shoot back with bow.
## - Witches/Cave Spiders: prioritize Witch; drink carried milk bucket if poisoned/withered.

import
  std/[json, math, options, strformat, strutils],
  ./[nav, types]

const
  Weapons = [
    "netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "wooden_sword",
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
  CreeperSafeDist = 11.5
  EngageRadius = 14.0

proc findBestWeaponSlot(view: ActorView): int =
  ## Return inventory slot of the best carried melee weapon, or -1 if unarmed.
  for w in Weapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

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

proc hasBowAndArrows(view: ActorView): bool =
  ## Return true when carrying a bow and at least one arrow.
  if view.findSlot("bow") < 0: return false
  for a in ArrowItems:
    if view.findSlot(a) >= 0: return true
  false

proc hasGoldenApple(view: ActorView): bool =
  ## Return true when carrying a golden apple or enchanted golden apple for emergencies.
  view.findSlot("golden_apple") >= 0 or view.findSlot("enchanted_golden_apple") >= 0

proc hasCarriedFood(view: ActorView): bool =
  ## Return true when carrying any safe edible food item.
  for f in SafeFoods:
    if view.findSlot(f) >= 0: return true
  false

proc chooseSafeRetreatYaw(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick the safest retreat yaw aligned with (wantX, wantZ) using the local terrain grid.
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
    var bestDot = 0.15  # Only take grid-safe directions that genuinely move away from the threat.
    var bestX = dx
    var bestZ = dz
    for i, d in compassDirs:
      if (view.safeDirMask and (1'u8 shl i)) == 0'u8: continue
      let score = d[0] * dx + d[1] * dz
      if score > bestDot:
        bestDot = score
        bestX = d[0]
        bestZ = d[1]
    if bestDot > 0.15:
      return radToDeg(arctan2(-bestX, bestZ)).float32
  radToDeg(arctan2(-dx, dz)).float32

proc startCombat*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start active hostile defense / creeper-safe kiting / tactical retreat.
  let urgentCreeper = view.threatCreeperSwelling or (view.threatCreeper and view.threatDist <= 7.5'f32)
  let initialPhase =
    if urgentCreeper: cbKiteCreeper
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
    replyRecipient: recipient
  )

proc finishCombat(task: var BotTask, ok: bool, msg: string) =
  ## Finish hostile defense with an honest summary.
  task.finished = true
  task.ok = ok
  task.message = msg

proc pickBestTarget(hostiles: seq[HostileEntry], view: ActorView): HostileEntry =
  ## Prioritize swelling creepers, close creepers, witches, then nearest attackable hostile.
  for h in hostiles:
    if h.kind == "creeper" and (h.swelling or h.distance <= CreeperDangerDist):
      return h
  for h in hostiles:
    if h.kind == "witch" and h.distance <= 12.0:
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
    task.combatPhase = cbPoll

  of cbDrinkMilk:
    task.combatPoisoned = false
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
    else:
      task.combatPhase = cbPoll

  of cbDeflect:
    task.combatFireballId = 0
    task.combatPhase = cbPoll

  of cbShootBow:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool(false) and doc{"fired"}.getBool(false):
        inc task.combatHits
    except CatchableError:
      discard
    task.combatLastShotTick = view.tick
    task.combatPhase = cbPoll

  of cbPoll:
    task.combatHostiles.setLen(0)
    task.combatFireballId = 0
    task.combatFireballDist = 99.0
    var sawHostilePiglin = false
    var sawNeutralEnderman = false
    try:
      let doc = parseJson(reply)
      task.combatHealth = doc{"health"}.getFloat(view.health.float64)
      task.combatFood = doc{"food"}.getInt(20)
      task.combatAttackCharge = doc{"attackCharge"}.getFloat(1.0)
      task.combatPoisoned = doc{"poisoned"}.getBool(false)
      task.combatShieldCooldown = doc{"shieldCooldown"}.getBool(false)
      task.combatWearingGold = doc{"wearingGold"}.getBool(false)
      task.combatShieldRaised = doc{"shieldBlocking"}.getBool(false) or doc{"usingItem"}.getBool(false)
      if doc{"nearbyFireballs"} != nil and doc["nearbyFireballs"].kind == JArray and doc["nearbyFireballs"].len > 0:
        let fb = doc["nearbyFireballs"][0]
        task.combatFireballId = fb{"id"}.getInt()
        task.combatFireballDist = fb{"distance"}.getFloat(99.0)
      if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
        for row in doc["hostiles"]:
          let hType = row{"type"}.getStr("hostile")
          let dist = row{"distance"}.getFloat(99.0)
          let atk = row{"attackable"}.getBool(false)
          if hType == "piglin" and not task.combatWearingGold and dist <= 16.0:
            sawHostilePiglin = true
          if hType == "enderman" and not atk and dist <= 14.0:
            sawNeutralEnderman = true
          if not atk: continue
          if dist > EngageRadius: continue
          task.combatHostiles.add HostileEntry(
            id: row{"id"}.getInt(),
            kind: hType,
            x: row{"x"}.getFloat(),
            y: row{"y"}.getFloat(),
            z: row{"z"}.getFloat(),
            distance: dist,
            visible: row{"visible"}.getBool(false),
            swelling: row{"swelling"}.getBool(false),
            ranged: row{"ranged"}.getBool(false),
            axeWielder: row{"axeWielder"}.getBool(false),
            targetingMe: row{"targetingMe"}.getBool(false),
            neutral: row{"neutral"}.getBool(false)
          )
    except CatchableError:
      discard

    # If a Piglin is nearby and we carry gold armor, equip it immediately so Piglins become neutral.
    if sawHostilePiglin and not task.combatWearingGold and hasCarriedGoldArmor(view):
      task.combatHasPiglin = true
      task.status = "equipping gold armor for Piglins"
      task.combatPhase = cbEquipArmor
      return

    # Clear poison/wither with a carried milk bucket before continuing.
    if task.combatPoisoned and view.findSlot("milk_bucket") >= 0:
      task.status = "drinking milk to clear poison"
      task.combatPhase = cbDrinkMilk
      return

    # Auto-eat emergency golden apple when critically injured, or best safe food when hungry/healing.
    if task.combatHealth <= 10.0 and hasGoldenApple(view):
      task.combatEatPrefer = "golden_apple"
      task.status = "eating golden apple for emergency healing"
      task.combatPhase = cbEatFood
      return
    if (task.combatFood <= 16 or (task.combatHealth < 16.0 and task.combatFood < 20)) and hasCarriedFood(view):
      task.combatEatPrefer = ""
      task.status = "eating food to restore hunger and health"
      task.combatPhase = cbEatFood
      return

    # Deflect incoming Ghast fireballs within reach.
    if task.combatFireballId > 0 and task.combatFireballDist <= 4.8:
      task.status = "deflecting Ghast fireball"
      task.combatPhase = cbDeflect
      return

    if task.combatHostiles.len == 0:
      if task.combatShieldRaised or view.shieldBlocking:
        task.combatTarget = HostileEntry()
        task.combatPhase = cbLowerShield
        return
      if task.combatDefeated > 0:
        finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")
      elif task.combatHits > 0:
        finishCombat(task, true, "Drove off the nearby hostile mob.")
      elif task.combatCreeperBackoffTicks > 0:
        finishCombat(task, true, "Kept clear of the creeper without letting it detonate.")
      elif sawNeutralEnderman:
        finishCombat(task, true, "Left the neutral Enderman undisturbed.")
      else:
        finishCombat(task, true, "Area looks clear of hostile mobs.")
      return

    let target = pickBestTarget(task.combatHostiles, view)
    task.combatTarget = target
    task.combatHasBow = hasBowAndArrows(view)
    var closeCount = 0
    for h in task.combatHostiles:
      if h.distance <= 7.5: inc closeCount

    # 1. Creeper-safe policy: NEVER walk into a creeper for melee!
    if target.kind == "creeper":
      if target.swelling or target.distance <= CreeperDangerDist or view.nearStructure:
        task.combatRetreatTicks = 0
        task.status = "kiting creeper away from structures"
        task.combatPhase = cbKiteCreeper
        return
      elif task.combatHasBow and target.visible and target.distance >= 7.5:
        task.status = "shooting creeper from safe distance"
        task.combatPhase = cbShootBow
        return
      else:
        # Unarmed/melee-only against a distant creeper: stay clear rather than walking into its fuse.
        task.combatRetreatTicks = 0
        task.status = "keeping distance from creeper"
        task.combatPhase = cbKiteCreeper
        return

    # 2. Low health or outnumbered: tactical terrain-aware retreat.
    if task.combatHealth <= RetreatHealth or closeCount >= 3:
      task.combatRetreatTicks = 0
      task.status = &"retreating from {target.kind}"
      task.combatPhase = cbRetreat
      return

    # 3. Ghast or open-range bow shot (never shoot Endermen — they teleport away from projectiles).
    if task.combatHasBow and target.visible and target.kind != "enderman" and
        (target.kind == "ghast" or target.distance >= 6.5):
      if view.tick - task.combatLastShotTick >= 18:
        task.status = &"shooting {target.kind} with bow"
        task.combatPhase = cbShootBow
        return

    # 4. Axe wielders (Vindicator / Piglin Brute) disable shields — lower shield and strike/kite instead.
    if target.axeWielder and (task.combatShieldRaised or view.shieldBlocking):
      task.combatPhase = cbLowerShield
      return

    # 5. Ranged mobs (Skeleton/Stray/Pillager/Blaze/Witch): raise offhand shield while closing in!
    if target.ranged and not target.axeWielder and view.hasShieldOffhand and
        not task.combatShieldCooldown and not view.shieldBlocking and target.distance > 2.9:
      task.status = &"blocking {target.kind} with shield"
      task.combatPhase = cbRaiseShield
      return

    # 6. Melee engagement.
    task.status = &"engaging {target.kind}"
    if target.distance <= 2.9 and target.visible:
      task.combatPhase = cbAttack
    else:
      task.nav = initNav(target.x, target.y, target.z, 2.2)
      task.combatPhase = cbEngage

  of cbAttack:
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"performed"}.getBool(false):
        inc task.combatHits
        if not doc{"alive"}.getBool(true):
          inc task.combatDefeated
    except CatchableError:
      discard
    task.netherLastPollTick = view.tick
    task.combatPhase = cbPoll

  else:
    discard

proc stepCombat*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step hostile combat, shield defense, creeper kiting, or tactical retreat by one tick.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    if task.combatDefeated > 0:
      finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")
    elif task.combatRetreatTicks > 0 or task.combatCreeperBackoffTicks > 0:
      finishCombat(task, true, "Retreated to safety away from hostile mobs.")
    else:
      finishCombat(task, true, "Finished defending the area.")
    return

  # Emergency 20 Hz reflex: if a creeper begins swelling at any point during combat, immediately kite away!
  if view.threatCreeperSwelling and task.combatPhase notin [cbKiteCreeper, cbRaiseShield]:
    task.combatTarget = HostileEntry(
      id: view.threatId.int, kind: "creeper",
      x: view.x + view.threatDx.float64, y: view.y, z: view.z + view.threatDz.float64,
      distance: view.threatDist.float64, swelling: true
    )
    task.combatRetreatTicks = 0
    task.combatPhase = cbKiteCreeper

  # Keep best melee weapon selected when not firing a bow.
  if task.combatPhase != cbShootBow:
    let wepSlot = findBestWeaponSlot(view)
    if wepSlot >= 9:
      input.swapFrom = wepSlot.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    elif wepSlot >= 0 and view.selectedSlot != wepSlot:
      input.selectSlot = wepSlot.int8

  case task.combatPhase
  of cbEquipArmor:
    let req = %*{
      "action": "equipArmor",
      "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int,
      "preferGold": view.nonOverworld or task.combatHasPiglin
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cbEquipShield:
    let req = %*{"item": "shield"}
    outQuery = some(BotQueryReq(kind: "equipOffhand", payload: $req, radius: 0))

  of cbDrinkMilk:
    outQuery = some(BotQueryReq(kind: "drinkMilk", payload: "{}", radius: 0))

  of cbEatFood:
    let req = if task.combatEatPrefer != "": %*{"prefer": task.combatEatPrefer} else: %*{}
    outQuery = some(BotQueryReq(kind: "eatFood", payload: $req, radius: 0))

  of cbRaiseShield:
    aimAt(view, task.combatTarget.x, task.combatTarget.y + 1.0, task.combatTarget.z, input)
    let req = %*{"raise": true}
    outQuery = some(BotQueryReq(kind: "raiseShield", payload: $req, radius: 0))

  of cbLowerShield:
    let req = %*{"raise": false}
    outQuery = some(BotQueryReq(kind: "raiseShield", payload: $req, radius: 0))

  of cbDeflect:
    let req = %*{"id": task.combatFireballId}
    outQuery = some(BotQueryReq(kind: "deflectProjectile", payload: $req, radius: 0))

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
          # Bot is between a structure and the creeper: peel off perpendicularly so we escape BOTH!
          let px = -awayZ
          let pz = awayX
          awayX = awayX * 0.45 + px * 0.9
          awayZ = awayZ * 0.45 + pz * 0.9
        else:
          awayX = awayX * 1.4 + sx * 0.9
          awayZ = awayZ * 1.4 + sz * 0.9

    # If cornered very close to a swelling creeper and holding a shield, face it and raise shield to survive!
    let liveDist = if view.threatCreeper: view.threatDist.float64 else: dist2(view.x, view.z, task.combatTarget.x, task.combatTarget.z)
    if view.threatCreeperSwelling and liveDist <= 3.2 and view.blocked and view.hasShieldOffhand and
        not task.combatShieldCooldown and not view.shieldBlocking:
      task.combatPhase = cbRaiseShield
      return

    input.yaw = chooseSafeRetreatYaw(view, awayX, awayZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true

    if task.combatRetreatTicks >= 24:
      if liveDist >= CreeperSafeDist and not view.threatCreeperSwelling:
        if hasBowAndArrows(view) and not view.nearStructure:
          task.combatPhase = cbPoll
        elif liveDist >= 13.5 or task.combatCreeperBackoffTicks >= 55:
          finishCombat(task, true, "Kept clear of the creeper without letting it detonate.")
        else:
          task.combatRetreatTicks = 0
          task.combatPhase = cbPoll
      elif task.combatRetreatTicks >= 40:
        task.combatRetreatTicks = 0
        task.combatPhase = cbPoll

  of cbRetreat:
    inc task.combatRetreatTicks
    var sumX = 0.0
    var sumZ = 0.0
    var closeN = 0
    for h in task.combatHostiles:
      if h.distance <= 8.5:
        sumX += h.x
        sumZ += h.z
        inc closeN
    let awayX = if closeN > 0: view.x - (sumX / closeN.float64) else: view.x - task.combatTarget.x
    let awayZ = if closeN > 0: view.z - (sumZ / closeN.float64) else: view.z - task.combatTarget.z
    input.yaw = chooseSafeRetreatYaw(view, awayX, awayZ)
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true
    if task.combatRetreatTicks >= 35:
      let d = dist2(view.x, view.z, task.combatTarget.x, task.combatTarget.z)
      if d >= 8.5 and task.combatHealth <= RetreatHealth:
        finishCombat(task, true, "Retreated safely away from nearby hostiles while low on health.")
      else:
        task.combatPhase = cbPoll

  of cbEngage:
    let t = task.combatTarget
    # Never stare directly at an Enderman's eyes unless already provoked; aim at torso.
    aimAt(view, t.x, t.y + 0.9, t.z, input)
    let d = dist3(view.x, view.y, view.z, t.x, t.y, t.z)
    if t.kind == "creeper":
      task.combatPhase = cbKiteCreeper
      return
    if d <= 2.8:
      task.combatPhase = cbAttack
    else:
      input.forward = 1.0'f32
      input.sprint = d > 4.0 and not view.shieldBlocking
      if view.blocked and view.onGround:
        input.jump = true
      if view.tick - task.netherLastPollTick >= 6:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll

  of cbAttack:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 0.9, t.z, input)
    let d = dist3(view.x, view.y, view.z, t.x, t.y, t.z)
    if d > 2.9:
      task.combatPhase = cbEngage
      return
    if view.tick - task.netherLastPollTick < 4:
      return
    let req = %*{"id": t.id}
    outQuery = some(BotQueryReq(kind: "attackEntity", payload: $req, radius: 0))

  of cbShootBow:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 1.1, t.z, input)
    let req = %*{"id": t.id, "charge": 20}
    outQuery = some(BotQueryReq(kind: "shootBow", payload: $req, radius: 0))
