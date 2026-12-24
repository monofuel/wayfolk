## Interrupt ordinary work only for a demonstrated danger.

import
  std/[json, options, strutils, tables],
  ../bridge,
  ../bot/[runner, safety, threat_watch, types, upkeep],
  ./[actors, logging, world_queries]

proc readCompanions(folk: Folk) =
  ## Add nearby companions and their party membership to the actor's view.
  let liveCount = clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks)
  let leader =
    if folk.task.kind == tkParty: folk.task.partyLeader
    elif folk.hasSuspendedTask and folk.suspendedTask.kind == tkParty: folk.suspendedTask.partyLeader
    else: ""
  for i in 0 ..< liveCount:
    let slot = folkSlot(i)
    let id = world.read[:int32](slot + FolkEntityId)
    if id == folk.entityId: continue
    for other in folkByName.values:
      if other.entityId != id: continue
      let otherLeader =
        if other.task.kind == tkParty: other.task.partyLeader
        elif other.hasSuspendedTask and other.suspendedTask.kind == tkParty: other.suspendedTask.partyLeader
        else: ""
      folk.lastView.companions.add PlayerInfo(id: id, name: other.name,
        x: world.read[:float64](slot + FolkPosX), y: world.read[:float64](slot + FolkPosY),
        z: world.read[:float64](slot + FolkPosZ),
        inSameParty: leader != "" and otherLeader.cmpIgnoreCase(leader) == 0)
      break

proc fillSafetyView*(folk: Folk, playerCount: int) =
  ## Read safety context and discard crop provenance if another player could have edited the field.
  folk.readCompanions()
  if playerCount > 0 or folk.lastView.nonOverworld:
    folk.watchedWheat.setLen(0)
    folk.task.priorWheat.setLen(0)
    folk.suspendedTask.priorWheat.setLen(0)

proc suspendCurrentTask*(folk: Folk, reason: string) =
  ## Save the active task before a safety interruption so it can resume at verified work.
  if folk.task.kind == tkNone or folk.task.finished or folk.hasSuspendedTask: return
  folk.suspendedTask = folk.task
  folk.suspendedTask.waitingQueryId = 0
  folk.suspendedTask.waitingQueryKind = ""
  folk.suspendedTask.nav.waitingPath = false
  folk.hasSuspendedTask = true
  folk.suspendedAtTick = tickNow
  log(folk.name & ": suspending " & $folk.suspendedTask.kind & " " & reason)

proc readThreatReply*(folk: Folk, id: int, encoded: string): bool =
  ## Consume a private survival or route observation before Lua sees it.
  if id == 0 or id != folk.threats.pending: return false
  folk.threats.pending = 0
  let
    v = folk.lastView
    doc = try: parseJson(encoded) except ValueError: newJObject()
    probe = folk.threats.probing
  folk.threats.probing = ThreatSurvey()
  if probe.contact.id != 0:
    if probe.nearby(v):
      if probe.shortThreatRoute(doc):
        folk.threats.reachable = probe
      else:
        folk.threats.blocked[probe.contact.id] = probe
    return true
  let food = doc{"food"}.getInt(-1)
  if food in 0..20:
    folk.survivalFood = food
    folk.survivalFoodUntil = tickNow + 60
  let rows = doc{"hostiles"}
  if rows == nil or rows.kind != JArray: return true
  let previous = folk.threats.reachable
  folk.threats.reachable = ThreatSurvey()
  let (x, y, z) = (doc{"x"}.getFloat(v.x), doc{"y"}.getFloat(v.y), doc{"z"}.getFloat(v.z))
  for row in rows:
    let clearingBed = folk.sleepClearPending and folk.task.kind == tkNone and v.canSleepNow
    let contact = contactFrom(row, v, folk.threats, clearingBed)
    let survey = surveyAt(contact, x, y, z, v.tick + ThreatSurveyTicks)
    if not survey.nearby(v): continue
    let noWalkingNeeded = contact.kind == "creeper" or
      (contact.visible and (contact.attacksAtRange or (contact.inWater and v.inWater)))
    if noWalkingNeeded or (previous.contact.id == contact.id and previous.nearby(v) and
        dist3(previous.contact.x, previous.contact.y, previous.contact.z,
          contact.x, contact.y, contact.z) <= 1.1):
      folk.threats.reachable = if noWalkingNeeded: survey else: previous
      return true
    let payload = $(%*{"x": contact.x, "targetY": contact.y, "z": contact.z, "radius": 0.7})
    folk.threats.pending = enqueueBotQuery(folk.name, "path", payload, forBotTask = false)
    if folk.threats.pending > 0: folk.threats.probing = survey
    return true
  true

proc verifiedThreatDistance*(folk: Folk): float64 =
  ## Report the confirmed threat to Lua without treating proximity through walls as danger.
  let v = folk.lastView
  if v.threatCreeper or v.threatCreeperSwelling: return v.threatDist.float64
  if v.threatPresent and folk.threats.reachable.nearby(v):
    return folk.threats.reachable.contact.distance(v)
  999.0

proc stepSafety*(folk: Folk) =
  ## Keep damage and creeper reflexes immediate while checking routes for ordinary melee threats.
  let v = folk.lastView
  if not v.canSleepNow:
    folk.sleepRetryAt = 0
    folk.sleepBlockedCount = 0
    folk.sleepClearPending = false
  if folk.memory{"__remote"}.getBool: return
  if folk.task.kind notin [tkExtinguish, tkCombat, tkDeathRecovery, tkNetherScout, tkVisitNether] and
      (v.inLava or v.inFire):
    suspendCurrentTask(folk, "to escape fire/lava")
    startExtinguish(folk.task, v)
  if folk.task.kind in [tkCombat, tkDeathRecovery, tkHuntMobs, tkExtinguish]: return
  let cooled = tickNow - folk.lastCombatEndTick >= 20
  let creeperUrgent = (v.threatCreeperSwelling and v.threatDist <= 12) or
    (v.threatCreeper and v.threatDist <= 10 and cooled)
  if folk.task.kind == tkParty and not creeperUrgent: return
  let mealCandidate = v.onGround and not v.nonOverworld and not folk.hasSuspendedTask and
    not folk.task.upkeepEmergencyFood and folk.task.kind notin [tkUndergroundEscape, tkEscapePit,
      tkSleep, tkSalvageDrops] and tickNow >= folk.nextRecoveryMealTick and
    v.health > 0 and v.health <= 16 and not v.hasSafetyFood()
  let hungerObserved = tickNow < folk.survivalFoodUntil
  if ((v.threatPresent and v.threatDist <= 15) or (mealCandidate and not hungerObserved)) and
      folk.threats.pending == 0 and
      tickNow >= folk.threats.nextPoll:
    folk.threats.nextPoll = tickNow + ThreatPollTicks
    var expired: seq[int]
    for id, survey in folk.threats.blocked:
      if not survey.nearby(v): expired.add id
    for id in expired: folk.threats.blocked.del(id)
    folk.threats.pending = enqueueBotQuery(folk.name, "survival", "", forBotTask = false)
  let contact = folk.threats.reachable.contact
  let reach = if contact.pursuingAtRange: 15.0
    elif contact.attacksAtRange or contact.defendingOthers or contact.kind == "creeper": 12.5
    elif folk.task.kind == tkSailBoat: 10.0
    elif folk.task.kind == tkNone: 7.5
    else: 6.5
  let tookDamage = folk.lastHealth > 0 and v.health < folk.lastHealth
  let clearingBed = folk.sleepClearPending and folk.task.kind == tkNone and v.canSleepNow
  let confirmed = folk.verifiedThreatDistance() <=
    (if contact.restObstruction and clearingBed: 8.0 else: reach) and
    (not contact.restObstruction or clearingBed)
  if creeperUrgent or (tookDamage and v.threatPresent and v.threatDist <= 14) or
      (cooled and confirmed):
    if clearingBed:
      folk.sleepClearPending = false
      folk.sleepClearing = true
    folk.threats.engaged = contact.id
    suspendCurrentTask(folk, "to handle hostile threat")
    startCombat(folk.task, v)
    return
  if mealCandidate and hungerObserved and folk.survivalFood < 18:
    folk.nextRecoveryMealTick = tickNow + 120
    folk.suspendCurrentTask("to find food after injury")
    folk.task.startRecoveryMeal(v)
    log(folk.name & ": prioritizing a recovery meal before ordinary work")

proc combatEnded*(folk: Folk): bool =
  ## Cool down a failed engagement, or allow one bed retry after a confirmed kill.
  folk.lastCombatEndTick = tickNow
  let view = folk.lastView
  let survey = folk.threats.reachable
  if folk.threats.engaged != 0 and folk.threats.engaged == survey.contact.id and
      folk.task.combatHits == 0 and folk.task.combatDefeated == 0 and not survey.contact.attacksAtRange:
    folk.threats.blocked[survey.contact.id] = surveyAt(survey.contact, view.x, view.y,
      view.z, tickNow + FailedEngagementTicks)
  folk.threats.engaged = 0
  folk.threats.reachable = ThreatSurvey()
  result = folk.sleepClearing and not folk.hasSuspendedTask and view.canSleepNow and
    folk.task.combatDefeated > 0
  folk.sleepClearing = false

proc sleepEnded*(folk: Folk) =
  ## Defer repeated rest attempts that vanilla refused because of nearby monsters.
  if folk.task.ok:
    folk.sleepRetryAt = 0
    folk.sleepBlockedCount = 0
    folk.sleepClearPending = false
  elif folk.task.sleepBlocked:
    folk.sleepClearPending = folk.sleepBlockedCount == 0
    folk.sleepBlockedCount = min(3, folk.sleepBlockedCount + 1)
    folk.sleepRetryAt = tickNow + 1200 * folk.sleepBlockedCount

proc recoveryMealEnded*(folk: Folk) =
  ## Back off failed recovery-meal interruptions when no food storage is reachable nearby (#244).
  if not folk.task.ok:
    folk.nextRecoveryMealTick = max(folk.nextRecoveryMealTick, tickNow + 1200)
