## Survival hostile mob handling, combat, and tactical retreat in Nim (#14).
## Uses the existing Java Survival bridge (`survival`, `attackEntity`, `equipArmor`)
## while respecting neutral/named mob protection, melee cooldowns, creeper blast
## spacing, and low-health/outnumbered retreat.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  Weapons = [
    "netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "wooden_sword",
    "netherite_axe", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"
  ]
  ArmorSuffixes = ["_helmet", "_chestplate", "_leggings", "_boots"]
  RetreatHealth = 8.0
  CreeperKeepout = 4.2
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

proc startCombat*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start active hostile defense / tactical retreat around the bot.
  task = BotTask(
    kind: tkCombat,
    status: "scanning for hostile mobs",
    startedTick: view.tick,
    deadlineTick: view.tick + 1200,
    combatPhase: if hasCarriedArmor(view): cbEquipArmor else: cbPoll,
    combatHealth: view.health.float64,
    combatAttackCharge: 1.0,
    combatRetreatTicks: 0,
    combatDefeated: 0,
    combatHits: 0,
    replyRecipient: recipient
  )

proc finishCombat(task: var BotTask, ok: bool, msg: string) =
  ## Finish hostile defense with an honest summary.
  task.finished = true
  task.ok = ok
  task.message = msg

proc handleCombatReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for hostile mob defense.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.combatPhase
  of cbEquipArmor:
    task.combatPhase = cbPoll

  of cbPoll:
    task.combatHostiles.setLen(0)
    try:
      let doc = parseJson(reply)
      task.combatHealth = doc{"health"}.getFloat(view.health.float64)
      task.combatAttackCharge = doc{"attackCharge"}.getFloat(1.0)
      if doc{"hostiles"} != nil and doc["hostiles"].kind == JArray:
        for row in doc["hostiles"]:
          if not row{"attackable"}.getBool(false): continue
          let dist = row{"distance"}.getFloat(99.0)
          if dist > EngageRadius: continue
          task.combatHostiles.add HostileEntry(
            id: row{"id"}.getInt(),
            kind: row{"type"}.getStr("hostile"),
            x: row{"x"}.getFloat(),
            y: row{"y"}.getFloat(),
            z: row{"z"}.getFloat(),
            distance: dist,
            visible: row{"visible"}.getBool(false)
          )
    except CatchableError:
      discard
    if task.combatHostiles.len == 0:
      if task.combatDefeated > 0:
        finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")
      elif task.combatHits > 0:
        finishCombat(task, true, "Drove off the nearby hostile mob.")
      else:
        finishCombat(task, true, "Area looks clear of hostile mobs.")
      return
    let nearest = task.combatHostiles[0]
    var closeCount = 0
    for h in task.combatHostiles:
      if h.distance <= 7.5: inc closeCount
    # Retreat when low on health, outnumbered at close range, or next to a creeper.
    if task.combatHealth <= RetreatHealth or closeCount >= 3 or
        (nearest.kind == "creeper" and nearest.distance <= CreeperKeepout):
      task.combatTarget = nearest
      task.combatRetreatTicks = 0
      task.status = &"retreating from {nearest.kind}"
      task.combatPhase = cbRetreat
    else:
      task.combatTarget = nearest
      task.status = &"engaging {nearest.kind}"
      if nearest.distance <= 2.9 and nearest.visible:
        task.combatPhase = cbAttack
      else:
        task.nav = initNav(nearest.x, nearest.y, nearest.z, 2.2)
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
  ## Step hostile combat or tactical retreat by one game tick.
  if task.waitingQueryId != 0: return
  if view.inWater: input.jump = true
  if view.tick >= task.deadlineTick:
    if task.combatDefeated > 0:
      finishCombat(task, true, &"Cleared {task.combatDefeated} hostile mob(s).")
    elif task.combatRetreatTicks > 0:
      finishCombat(task, true, "Retreated to safety away from hostile mobs.")
    else:
      finishCombat(task, true, "Finished defending the area.")
    return

  # Always keep our best weapon selected during combat.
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
    let req = %*{"action": "equipArmor", "x": floor(view.x).int, "y": floor(view.y).int, "z": floor(view.z).int}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of cbPoll:
    outQuery = some(BotQueryReq(kind: "survival", payload: "", radius: 0))

  of cbRetreat:
    inc task.combatRetreatTicks
    # Sprint directly away from the nearest threat centroid.
    var sumX = 0.0
    var sumZ = 0.0
    for h in task.combatHostiles:
      sumX += h.x
      sumZ += h.z
    let n = max(1, task.combatHostiles.len).float64
    let awayX = view.x - (sumX / n)
    let awayZ = view.z - (sumZ / n)
    let dirX = if abs(awayX) + abs(awayZ) > 0.05: awayX else: 1.0
    let dirZ = if abs(awayX) + abs(awayZ) > 0.05: awayZ else: 0.0
    input.yaw = radToDeg(arctan2(-dirX, dirZ)).float32
    input.pitch = 0'f32
    input.forward = 1.0'f32
    input.sprint = true
    if view.blocked and view.onGround:
      input.jump = true
    if task.combatRetreatTicks >= 35:
      # Re-evaluate threat distance once we've put distance between us and the mob(s).
      let d = dist2(view.x, view.z, task.combatTarget.x, task.combatTarget.z)
      if d >= 8.5 and task.combatHealth <= RetreatHealth:
        finishCombat(task, true, "Retreated safely away from nearby hostiles while low on health.")
      else:
        task.combatPhase = cbPoll

  of cbEngage:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 1.1, t.z, input)
    let d = dist3(view.x, view.y, view.z, t.x, t.y, t.z)
    if d <= 2.7:
      task.combatPhase = cbAttack
    else:
      input.forward = 1.0'f32
      input.sprint = d > 4.0
      if view.blocked and view.onGround:
        input.jump = true
      if view.tick - task.netherLastPollTick >= 5:
        task.netherLastPollTick = view.tick
        task.combatPhase = cbPoll

  of cbAttack:
    let t = task.combatTarget
    aimAt(view, t.x, t.y + 1.1, t.z, input)
    let d = dist3(view.x, view.y, view.z, t.x, t.y, t.z)
    if d > 2.9:
      task.combatPhase = cbEngage
      return
    # Wait briefly between swings so vanilla attack cooldown reaches >= 0.9.
    if view.tick - task.netherLastPollTick < 4:
      return
    let req = %*{"id": t.id}
    outQuery = some(BotQueryReq(kind: "attackEntity", payload: $req, radius: 0))
