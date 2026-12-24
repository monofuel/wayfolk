## Reproduce near-respawn recovery and the injured bot's food-first supply trip.

import
  std/[json, options, strutils, tables],
  bot/[death_recovery, types, upkeep],
  policy/[actor_safety, actors, logging]

const
  Death = """{"dimension":"minecraft:overworld","lastDeath":{
    "x":-15.7,"y":64.0,"z":4.7,"droppedCount":18}}"""
  SafeSite = "-17,63,3,stone;-16,64,4,stone;-15,65,5,stone"
  Camper = ActorView(x: -15.7, y: 64, z: 4.7, onGround: true, tick: 900, health: 20,
    threatPresent: true, threatDist: 5, threatDx: 5, safeDirMask: 255)

block respawnOnDropsWithNearbyZombie:
  var v = Camper
  v.drops = @[DropInfo(x: -15.62, y: 64, z: 4.58, item: "iron_sword")]
  var task: BotTask
  var input: ActorInput
  var query: Option[BotQueryReq]
  task.startDeathRecovery(v)
  task.handleDeathReply(v, "survival", Death)
  doAssert task.deathPos == (-16, 64, 4)
  doAssert task.deathPhase == drSiteCheck
  task.stepDeathRecovery(v, input, query)
  doAssert query.isSome and query.get().kind == "region"
  task.handleDeathReply(v, "region", SafeSite)
  doAssert task.deathPhase == drWalk
  query.reset()
  task.stepDeathRecovery(v, input, query)
  doAssert task.deathPhase == drSweep and task.deathSiteSeen and query.isNone
  task.stepDeathRecovery(v, input, query)
  doAssert input.forward > 0 and not task.finished
  v.drops.setLen(0)
  v.inventory = @[InvItem(slot: 0, item: "iron_sword", count: 1)]
  for i in 1..10:
    inc v.tick
    task.stepDeathRecovery(v, input, query)
    if task.deathPhase == drEquipArmor: break
  doAssert task.deathPhase == drEquipArmor
  task.handleDeathReply(v, "interact", """{"ok":true,"equipped":0}""")
  task.stepDeathRecovery(v, input, query)
  doAssert query.get().kind == "clearLastDeath"
  task.handleDeathReply(v, "clearLastDeath", """{"ok":true}""")
  doAssert task.finished and task.ok and "recovered 1 dropped item" in task.message

block avoidImmediateCampersAndWrongLevel:
  var view = Camper
  var input: ActorInput
  var query: Option[BotQueryReq]
  var task: BotTask
  task.startDeathRecovery(view)
  task.handleDeathReply(view, "survival", Death)
  doAssert task.deathPhase == drSiteCheck
  view.threatDist = 2
  view.threatDx = 2
  task.stepDeathRecovery(view, input, query)
  doAssert query.isSome and query.get().kind == "region"
  task.handleDeathReply(view, "region", SafeSite)
  doAssert task.deathPhase == drWalk
  task.stepDeathRecovery(view, input, query)
  doAssert task.deathPhase == drLureCamper and not task.deathSiteSeen
  task.startDeathRecovery(view)
  view.threatPresent = false
  view.y = 69
  task.handleDeathReply(view, "survival", Death)
  doAssert task.deathPhase == drSiteCheck
  task.handleDeathReply(view, "region", SafeSite)
  doAssert task.deathPhase == drWalk and not task.deathSiteSeen

block lavaDeathSiteWritesOffInsteadOfWalking:
  # #149: a lava region reply at the death site must write off the dropped gear
  # instead of walking the bot into lava; drClear then emits clearLastDeath.
  var view = ActorView(x: -15.7, y: 64, z: 4.7, onGround: true, tick: 900, health: 20)
  var input: ActorInput
  var query: Option[BotQueryReq]
  var task: BotTask
  task.startDeathRecovery(view)
  task.handleDeathReply(view, "survival", Death)
  doAssert task.deathPhase == drSiteCheck
  task.stepDeathRecovery(view, input, query)
  doAssert query.isSome and query.get().kind == "region"
  doAssert query.get().payload == "-17,63,3,-15,65,5"
  task.handleDeathReply(view, "region", "-16,64,4,lava;-16,63,4,flowing_lava")
  doAssert task.deathPhase == drClear
  doAssert "in lava" in task.deathSummary
  task.stepDeathRecovery(view, input, query)
  doAssert query.isSome and query.get().kind == "clearLastDeath"
  task.handleDeathReply(view, "clearLastDeath", """{"ok":true}""")
  doAssert task.finished and task.ok

block recoverFoodBeforeUpkeepAndWaitForHealing:
  var view = ActorView(x: 0.5, y: 71, z: 0.5, onGround: true, tick: 100, health: 10)
  var task: BotTask
  var input: ActorInput
  var query: Option[BotQueryReq]
  let ids = initTable[string, int32]()
  task.startRecoveryMeal(view)
  # Two nearby labeled chests. Only the food chest is a recovery source.
  task.handleUpkeepReply(view, "craftIngredients", """{"ok":true,"chests":[
    {"x":0,"y":71,"z":1,"items":{"bread":16}},{"x":0,"y":71,"z":2,"items":{"bread":6}}]}""")
  task.handleUpkeepReply(view, "chestDestinations", """{"ok":true,"chests":[
    {"x":0,"y":71,"z":1,"labels":["Wood"]},{"x":0,"y":71,"z":2,"labels":["Food & Crops"]}]}""")
  for count in [16, 6]:
    task.handleUpkeepReply(view, "inspect", $(%*{"ok": true, "block": "chest", "containerSlots": 27,
      "items": [{"item": "bread", "count": count, "maxCount": 64}]}))
  doAssert task.upkeepPhase == ukRefreshStock
  task.stepUpkeep(view, input, query, ids)
  doAssert task.withdrawQueue == @[((0, 71, 2), "bread", 6)]
  task.stepUpkeep(view, input, query, ids)
  doAssert task.upkeepPhase == ukWithdrawSign
  task.stepUpkeep(view, input, query, ids)
  doAssert parseJson(query.get().payload){"item"}.getStr() == "minecraft:bread"
  view.inventory = @[InvItem(slot: 0, item: "bread", count: 6)]
  task.handleUpkeepReply(view, "interact", """{"ok":true,"moved":6}""")
  task.stepUpkeep(view, input, query, ids)
  doAssert task.upkeepPhase == ukRecoverHealth
  task.handleUpkeepReply(view, "survival", """{"food":18,"health":10}""")
  doAssert not task.finished
  task.handleUpkeepReply(view, "survival", """{"food":18,"health":20}""")
  doAssert task.finished and task.ok

block onlyObservedHungerInterruptsInjuredWorkers:
  tickNow = 100
  let folk = Folk(name: "meal-test", memory: newJObject(),
    lastView: ActorView(health: 10, onGround: true, tick: tickNow),
    task: BotTask(kind: tkTendCrops), survivalFood: 20, survivalFoodUntil: 120)
  folk.stepSafety()
  doAssert folk.task.kind == tkTendCrops and not folk.hasSuspendedTask
  folk.survivalFood = 0
  folk.stepSafety()
  doAssert folk.task.upkeepEmergencyFood and folk.suspendedTask.kind == tkTendCrops
  folk.task = BotTask(kind: tkSalvageDrops)
  folk.hasSuspendedTask = false
  folk.nextRecoveryMealTick = 0
  folk.stepSafety()
  doAssert folk.task.kind == tkSalvageDrops

block failedRecoveryMealBacksOffWithoutBlockingSuccess:
  # #244: a failed recovery-meal interruption backs off for 1200 ticks instead of
  # re-interrupting every tick, while a successful meal adds no backoff.
  tickNow = 1000
  let failed = Folk(name: "meal-fail", memory: newJObject(),
    lastView: ActorView(health: 10, onGround: true, tick: tickNow),
    task: BotTask(kind: tkTendCrops, upkeepEmergencyFood: true, ok: false),
    survivalFood: 0, survivalFoodUntil: tickNow + 10_000)
  failed.recoveryMealEnded()
  doAssert failed.nextRecoveryMealTick >= tickNow + 1200
  failed.task = BotTask(kind: tkTendCrops)
  tickNow += 200
  failed.lastView.tick = tickNow
  failed.stepSafety()
  doAssert failed.task.kind == tkTendCrops and not failed.task.upkeepEmergencyFood
  let successful = Folk(name: "meal-ok", memory: newJObject(),
    lastView: ActorView(health: 10, onGround: true, tick: tickNow),
    task: BotTask(kind: tkTendCrops, upkeepEmergencyFood: true, ok: true))
  successful.recoveryMealEnded()
  doAssert successful.nextRecoveryMealTick < tickNow + 1200
  closeLogs()
