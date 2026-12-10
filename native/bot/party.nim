## RPG Party Mode coordinator (docs/party.md).
## Keeps the companion anchored to a party leader in non-blocking shoulder formation
## while executing role-specific co-op behaviors:
## - vanguard: armor/shield ready, intercepts hostiles threatening leader or self
## - scout: auto-torches dark blockLight==0 areas, flags & assists with ores
## - quartermaster: sweeps nearby drops and carries spare supplies
## - buddy: balanced co-op partner (defend, torch dark caves, mine exposed target ores, sweep drops)

import
  std/[json, math, options, strformat, strutils],
  ./[nav, types]

const
  PartyWeapons = [
    "netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"
  ]
  PartySafeFoods = [
    "enchanted_golden_apple", "golden_apple", "golden_carrot", "cooked_beef", "cooked_porkchop",
    "cooked_mutton", "cooked_salmon", "cooked_cod", "cooked_chicken", "baked_potato", "bread"
  ]
  PartyArmorSuffixes = ["_helmet", "_chestplate", "_leggings", "_boots"]
  PartyLeashDist = 11.0
  PartyFormationMin = 3.2
  PartyFormationMax = 5.2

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

proc findLeader(view: ActorView, leaderName: string): Option[PlayerInfo] =
  ## Locate the party leader among nearby players (or fall back to the first player if unspecified).
  for p in view.players:
    if leaderName == "" or p.name.cmpIgnoreCase(leaderName) == 0:
      return some(p)
  none(PlayerInfo)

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
    partyBlockLight: 15,
    partySkyLight: 15,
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

  of ptEquipShield, ptEatFood:
    task.partyPhase = ptFollowLeader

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
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"performed"}.getBool(false) and not doc{"alive"}.getBool(true):
        inc task.partyMobsDefeated
        task.partyTargetMob = HostileEntry()
    except CatchableError:
      discard
    task.partyLastPollTick = view.tick
    task.partyPhase = ptPoll

  of ptPoll:
    task.partyLastPollTick = view.tick
    var food = 20
    var hp = view.health.float64
    var bestMob = HostileEntry()
    var bestMobScore = 1e18
    let leaderOpt = findLeader(view, task.partyLeader)
    let combatRadius = if task.partyRole == "vanguard": 12.0 else: 9.0
    try:
      let doc = parseJson(reply)
      hp = doc{"health"}.getFloat(hp)
      food = doc{"food"}.getInt(20)
      task.partyBlockLight = doc{"blockLight"}.getInt(15)
      task.partySkyLight = doc{"skyLight"}.getInt(15)
      task.partyIsNight = doc{"isNight"}.getBool(false)
      if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
        for row in doc["hostiles"]:
          if not row{"attackable"}.getBool(false): continue
          let kind = row{"type"}.getStr("hostile")
          let hx = row{"x"}.getFloat()
          let hy = row{"y"}.getFloat()
          let hz = row{"z"}.getFloat()
          let dBot = row{"distance"}.getFloat(99.0)
          let dLeader = if leaderOpt.isSome:
            dist3(leaderOpt.get().x, leaderOpt.get().y, leaderOpt.get().z, hx, hy, hz)
          else: dBot
          let targetingLeader = row{"targetingPlayer"}.getBool(false) or
            (leaderOpt.isSome and row{"target"}.getInt(0) == leaderOpt.get().id.int)
          if dBot > combatRadius and dLeader > combatRadius and not targetingLeader: continue
          # Never walk directly into a creeper to melee it—keep safe distance.
          if kind == "creeper": continue
          var score = min(dBot, dLeader)
          if targetingLeader: score -= 6.0
          if score < bestMobScore:
            bestMobScore = score
            bestMob = HostileEntry(
              id: row{"id"}.getInt(), kind: kind,
              x: hx, y: hy, z: hz, distance: dBot,
              visible: row{"visible"}.getBool(false),
              swelling: row{"swelling"}.getBool(false),
              ranged: row{"ranged"}.getBool(false),
              axeWielder: row{"axeWielder"}.getBool(false),
              targetingMe: row{"targetingMe"}.getBool(false)
            )
    except CatchableError:
      discard

    # 1. Auto-eat if hurt or hungry.
    if (hp <= 10.0 and (view.findSlot("golden_apple") >= 0 or view.findSlot("enchanted_golden_apple") >= 0)) or
        ((food <= 16 or (hp < 16.0 and food < 20)) and hasPartyFood(view)):
      task.eatPrefer = if hp <= 10.0: "golden_apple" else: ""
      task.partyPhase = ptEatFood
      return

    # 2. Defend the party leader (or self) from nearby attackable hostiles.
    if bestMob.id > 0:
      task.partyTargetMob = bestMob
      task.status = &"defending {task.partyLeader} from {bestMob.kind}"
      if bestMob.distance <= 2.9 and bestMob.visible:
        task.partyPhase = ptAttackMob
      else:
        task.nav = initNav(bestMob.x, bestMob.y, bestMob.z, 2.2)
        task.partyPhase = ptEngageMob
      return

    # 3. Auto-torch dark cave/night spots (blockLight == 0 -> Overworld mob spawn threshold).
    let wantsTorch = task.partyRole in ["scout", "buddy"] or task.partyGoal in ["mine_assist", "explore"]
    let isDarkHere = task.partyBlockLight == 0 and (task.partySkyLight <= 7 or task.partyIsNight)
    if wantsTorch and isDarkHere and view.countCarried("torch") > 0 and view.onGround and
        view.tick - task.partyLastTorchTick >= 40:
      task.status = "lighting dark area with a torch"
      task.partyPhase = ptPlaceTorch
      return

    # 4. Mine exposed target ore within leader leash when in mine_assist mode.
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
  if task.waitingQueryId != 0: return
  if view.headInWater or view.inWater:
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
  # Emergency creeper backoff so we don't trigger a blast next to our leader.
  if view.threatCreeperSwelling and view.threatDist <= 6.5'f32:
    input.yaw = radToDeg(arctan2(view.threatDx.float64, -view.threatDz.float64)).float32
    input.forward = 1.0'f32
    input.sprint = true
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

  of ptPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of ptEatFood:
    let req = if task.eatPrefer != "": %*{"prefer": task.eatPrefer} else: %*{}
    outQuery = some(BotQueryReq(kind: "eatFood", payload: $req, radius: 0))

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
    let wep = findPartyWeapon(view)
    if wep >= 0 and wep <= 8 and view.selectedSlot != wep:
      input.selectSlot = wep.int8
    elif wep >= 9:
      input.swapFrom = wep.int8
      input.swapTo = 0
      return
    aimAt(view, m.x, m.y + 0.9, m.z, input)
    let d = dist3(view.x, view.y, view.z, m.x, m.y, m.z)
    if d <= 2.9:
      task.partyPhase = ptAttackMob
    else:
      input.forward = 1.0'f32
      input.sprint = d > 4.0
      if view.blocked and view.onGround:
        input.jump = true
      if view.tick - task.partyLastPollTick >= 8:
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
    aimAt(view, m.x, m.y + 0.9, m.z, input)
    let d = dist3(view.x, view.y, view.z, m.x, m.y, m.z)
    if d > 3.1:
      task.partyPhase = ptEngageMob
      return
    if view.tick - task.partyLastPollTick < 5:
      return
    outQuery = some(BotQueryReq(kind: "attackEntity", payload: $(%*{"id": m.id}), radius: 0))

  of ptFollowLeader:
    # Periodic poll for leader threats, blockLight==0 torching, food, and mine_assist ore scans.
    let pollInterval = if task.partyRole == "vanguard" or view.threatPresent: 12 else: 24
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
    if d2 > PartyFormationMax or dy > 2.5:
      # Approach a trailing shoulder spot ~3.5 blocks from the leader so we never block their crosshair.
      let vx = view.x - p.x
      let vz = view.z - p.z
      let norm = max(0.01, hypot(vx, vz))
      let goalX = p.x + (vx / norm) * PartyFormationMin
      let goalZ = p.z + (vz / norm) * PartyFormationMin
      let goalY = if task.partySkyLight > 0 and dy <= 4.0: -999.0 else: p.y
      task.nav.targetX = goalX
      task.nav.targetY = goalY
      task.nav.targetZ = goalZ
      task.nav.radius = 2.0
      discard stepNav(view, task.nav, input, outQuery)
    else:
      aimAt(view, p.x, p.y + EyeHeight, p.z, input)
