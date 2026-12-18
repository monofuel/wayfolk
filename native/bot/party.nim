## RPG Party Mode coordinator (docs/party.md).
## Keeps the companion anchored to a party leader in non-blocking shoulder formation
## while executing role-specific co-op behaviors with full Wave 1-3 combat standards:
## - vanguard: armor/shield/bow ready, intercepts hostiles & creepers threatening leader or self
## - scout: auto-torches dark blockLight==0 areas, flags & assists with ores
## - quartermaster: sweeps nearby drops and carries spare supplies
## - buddy: balanced co-op partner (defend, torch dark caves, mine exposed target ores, sweep drops)

import
  std/[json, math, options, strformat, strutils],
  ./[nav, types]

const
  PartyWeapons = [
    "netherite_sword", "diamond_sword", "trident", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"
  ]
  PartyArrowItems = ["arrow", "spectral_arrow", "tipped_arrow"]
  PartySafeFoods = [
    "enchanted_golden_apple", "golden_apple", "golden_carrot", "cooked_beef", "cooked_porkchop",
    "cooked_mutton", "cooked_salmon", "cooked_cod", "cooked_chicken", "baked_potato", "bread"
  ]
  PartyArmorSuffixes = ["_helmet", "_chestplate", "_leggings", "_boots"]
  PartyLeashDist = 11.0
  PartyFormationMin = 3.2
  PartyFormationMax = 5.2
  PartyRetreatHealth = 6.0

proc normalizePartyRole*(raw: string): string =
  ## Map friendly role names to canonical party roles (vanguard, scout, quartermaster, buddy).
  let s = raw.strip().toLowerAscii().replace(' ', '_')
  if s in ["vanguard", "bodyguard", "guard", "tank", "protector", "escort", "fighter", "combat"]:
    "vanguard"
  elif s in ["scout", "torchbearer", "torch", "torches", "lookout", "explorer", "light"]:
    "scout"
  elif s in ["quartermaster", "mule", "pack_mule", "pack", "support", "hauler", "loot", "supplies"]:
    "quartermaster"
  else:
    "buddy"

proc normalizePartyGoal*(raw: string): string =
  ## Map friendly goal names to canonical party objectives (escort, mine_assist, explore, point_assist).
  let s = raw.strip().toLowerAscii().replace(' ', '_')
  if s in ["mine_assist", "mine", "mining", "diamonds", "diamond", "iron", "ore", "ores", "cave"]:
    "mine_assist"
  elif s in ["explore", "exploring", "adventure", "travel", "village", "fortress"]:
    "explore"
  elif s in ["point_assist", "point", "build", "help"]:
    "point_assist"
  else:
    "escort"

proc normalizeOrePattern(raw: string): string =
  ## Map an ore name like "diamond" or "iron" to a findBlocks pattern.
  var clean = raw.strip().toLowerAscii().replace(' ', '_')
  clean.removePrefix("minecraft:")
  case clean
  of "", "diamond", "diamonds", "diamond_ore": "diamond_ore"
  of "iron", "iron_ore", "raw_iron": "iron_ore"
  of "gold", "gold_ore", "raw_gold": "gold_ore"
  of "coal", "coal_ore": "coal_ore"
  of "copper", "copper_ore": "copper_ore"
  of "lapis", "lapis_ore": "lapis_ore"
  of "redstone", "redstone_ore": "redstone_ore"
  of "ancient_debris", "debris", "netherite": "ancient_debris"
  else: clean

proc findPartyWeapon(view: ActorView): int =
  ## Select the best carried melee weapon slot, or -1.
  for w in PartyWeapons:
    let s = view.findSlot(w)
    if s >= 0: return s
  -1

proc partyWeaponCooldownTicks(view: ActorView): int64 =
  ## Full vanilla 1.20.1 attack recharge duration (in ticks) for the held/best carried weapon.
  var held = ""
  for e in view.inventory:
    if e.slot == view.selectedSlot:
      held = e.item
      break
  if held == "":
    let s = findPartyWeapon(view)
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

proc hasPartyBowAndArrows(view: ActorView, hasLoyaltyTrident = false): bool =
  ## True when carrying a Bow or Crossbow with arrows, or a Loyalty-enchanted Trident.
  if view.findSlot("bow") >= 0 or view.findSlot("crossbow") >= 0:
    for a in PartyArrowItems:
      if view.findSlot(a) >= 0: return true
  if hasLoyaltyTrident and view.findSlot("trident") >= 0:
    return true
  false

proc isPartyArmed(view: ActorView, hasLoyaltyTrident = false): bool =
  ## True when carrying a melee weapon or ranged weapon (bow/crossbow+arrows or Loyalty trident).
  findPartyWeapon(view) >= 0 or hasPartyBowAndArrows(view, hasLoyaltyTrident)

proc hasPartyArmor(view: ActorView): bool =
  ## True when carrying unequipped armor in main inventory.
  for e in view.inventory:
    for suf in PartyArmorSuffixes:
      if e.item.endsWith(suf): return true
  false

proc hasPartyFood(view: ActorView): bool =
  ## True when carrying any safe edible food item.
  for f in PartySafeFoods:
    if view.findSlot(f) >= 0: return true
  false

proc partyAimY(t: HostileEntry): float64 =
  ## Aim cleanly at torso/center-mass: never stare at Enderman eyes, and aim low for Silverfish/Endermites/Slimes/Cave Spiders/Babies.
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

proc isPartyShieldUseful(t: HostileEntry): bool =
  ## True when offhand shield blocks this hostile's attacks (never against axe wielders, Witches, Evokers, or armored bosses).
  (t.ranged or t.kind in ["ravager", "zoglin"]) and not t.axeWielder and t.kind != "witch" and t.kind != "evoker" and
    not (t.kind in ["wither", "ender_dragon"] and t.projectileImmune)

iterator partyMembers(view: ActorView): PlayerInfo =
  ## Yield human players and other live Wayfolk companions so multi-bot parties can form up
  ## without polluting human-only `view.players` safety checks.
  for p in view.players: yield p
  for c in view.companions: yield c

proc partyCompanionRank*(view: ActorView, leaderName: string, leaderX, leaderZ: float64): tuple[rank, count: int] =
  ## Deterministic formation rank among nearby fellow companions escorting the same leader (0 = left, 1 = right, ...).
  ## Sort by current bearing around the leader first so flanking bots fan out to their nearest shoulder
  ## instead of crossing head-on through each other based on name order.
  ## Unrelated bystander players or non-party bots never perturb escort formation rank.
  let myAngle = arctan2(view.z - leaderZ, view.x - leaderX)
  var rank = 0
  var count = 1
  for p in view.companions:
    if p.id == view.entityId or not p.inSameParty: continue
    if leaderName != "" and p.name.cmpIgnoreCase(leaderName) == 0: continue
    if dist2(p.x, p.z, leaderX, leaderZ) <= 14.0:
      inc count
      let pa = arctan2(p.z - leaderZ, p.x - leaderX)
      if pa < myAngle - 0.05 or
          (abs(pa - myAngle) <= 0.05 and (p.name.cmpIgnoreCase(view.name) < 0 or
            (p.name.cmpIgnoreCase(view.name) == 0 and p.id < view.entityId))):
        inc rank
  (rank, count)

proc findLeader*(view: ActorView, leaderName: string): Option[PlayerInfo] =
  ## Locate the party leader among nearby players or fellow Wayfolk bots.
  for p in partyMembers(view):
    if leaderName == "" or p.name.cmpIgnoreCase(leaderName) == 0:
      return some(p)
  none(PlayerInfo)

proc choosePartyRetreatYaw(view: ActorView, wantX, wantZ: float64): float32 =
  ## Pick the safest retreat yaw aligned with (wantX, wantZ), strictly staying inside safeDirMask on bridges/ledges.
  chooseSafeDirectionYaw(view, wantX, wantZ)

proc partyCreeperEscapeVec(view: ActorView, cx, cz: float64, leaderOpt: Option[PlayerInfo]): tuple[x, z: float64] =
  ## Compute an escape direction away from a creeper AND away from both the party leader and structures.
  var awayX = view.x - cx
  var awayZ = view.z - cz
  if abs(awayX) + abs(awayZ) < 0.05:
    awayX = 1.0
    awayZ = 0.0
  else:
    let n = hypot(awayX, awayZ)
    awayX /= n
    awayZ /= n

  # Never drag a creeper into the party leader!
  if leaderOpt.isSome:
    let lp = leaderOpt.get()
    let lx = view.x - lp.x
    let lz = view.z - lp.z
    let ln = hypot(lx, lz)
    if ln > 0.05 and ln <= 14.0:
      let ux = lx / ln
      let uz = lz / ln
      let align = awayX * ux + awayZ * uz
      if align < -0.25:
        # Bot is between creeper and leader: peel perpendicularly so the creeper is lured away from both!
        let px = -awayZ
        let pz = awayX
        let side = if (px * ux + pz * uz) >= 0.0: 1.0 else: -1.0
        awayX = awayX * 0.4 + px * side * 1.1
        awayZ = awayZ * 0.4 + pz * side * 1.1
      else:
        awayX = awayX * 1.3 + ux * 0.85
        awayZ = awayZ * 1.3 + uz * 0.85

  # Also steer clear of base structures/chests and nearby party teammates.
  if view.nearStructure:
    let sn = hypot(view.structDx, view.structDz)
    if sn > 0.05:
      let sx = -view.structDx / sn
      let sz = -view.structDz / sn
      let align = awayX * sx + awayZ * sz
      if align < -0.35:
        let p1x = -awayZ
        let p1z = awayX
        let p2x = awayZ
        let p2z = -awayX
        let s1 = p1x * sx + p1z * sz
        let s2 = p2x * sx + p2z * sz
        let px = if s2 > s1: p2x else: p1x
        let pz = if s2 > s1: p2z else: p1z
        awayX = sx * 0.25 + px * 1.0
        awayZ = sz * 0.25 + pz * 1.0
      else:
        awayX = awayX * 1.3 + sx * 0.8
        awayZ = awayZ * 1.3 + sz * 0.8

  for p in partyMembers(view):
    if p.id == view.entityId: continue
    if leaderOpt.isSome and p.id == leaderOpt.get().id: continue
    let tx = view.x - p.x
    let tz = view.z - p.z
    let tn = hypot(tx, tz)
    if tn > 0.05 and tn <= 5.5:
      awayX += (tx / tn) * 0.45
      awayZ += (tz / tn) * 0.45

  (awayX, awayZ)

proc startParty*(task: var BotTask, view: ActorView, leader: string, role = "buddy",
    goal = "escort", oreTarget = "", recipient = "") =
  ## Join the leader's RPG party with the requested role, shared objective, and optional ore focus.
  let normRole = normalizePartyRole(role)
  let normGoal = normalizePartyGoal(goal)
  let normOre = if oreTarget.strip() != "": normalizeOrePattern(oreTarget)
    elif normGoal == "mine_assist": "diamond_ore"
    else: ""
  let initPhase =
    if hasPartyArmor(view): ptEquipArmor
    elif view.findSlot("shield") >= 0 and not view.hasShieldOffhand: ptEquipShield
    else: ptPoll
  task = BotTask(
    kind: tkParty,
    status: &"in {leader}'s party ({normRole}/{normGoal})",
    startedTick: view.tick,
    deadlineTick: int64.high,
    partyPhase: initPhase,
    partyLeader: leader.strip(),
    partyRole: normRole,
    partyGoal: normGoal,
    partyOreTarget: normOre,
    partyLastPollTick: view.tick - 100,
    partyLastTorchTick: view.tick - 100,
    partyLastOreScanTick: view.tick - 100,
    partyLastAttackTick: view.tick - 30,
    partyLastShotTick: view.tick - 30,
    partyCreeperWarnTick: view.tick - 300,
    partyBlockLight: 15,
    partySkyLight: 15,
    partyAttackCharge: 1.0,
    partyHealth: view.health.float64,
    partyHasBow: hasPartyBowAndArrows(view),
    partyUnarmed: not isPartyArmed(view),
    replyRecipient: recipient
  )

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
