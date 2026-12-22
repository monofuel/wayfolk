## Replay blocked and open zombie approaches through the companion's actual reflex.

import
  std/[json, locks, options, strutils, tables],
  bot/[combat_steps, nav, sleep, types],
  policy/[actor_safety, actors, world_queries]

const
  Hostile = """{"x":0.5,"y":70,"z":0.5,"hostiles":[{"id":23,"type":"zombie","attackable":true,"visible":true,"x":4.5,"y":70,"z":0.5}]}"""
  OpenRoute = """{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":70,"z":0.5},{"x":4.5,"y":70,"z":0.5}]}"""
  BehindWall = """{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":70,"z":0.5},{"x":0.5,"y":70,"z":4.5},{"x":4.5,"y":70,"z":0.5}]}"""

initLock(eventLock)

proc actor(): Folk =
  ## Start with a raw nearby hostile during an active crop task.
  Folk(name: "Wayfarer", memory: newJObject(), lastHealth: 20,
    task: BotTask(kind: tkTendCrops),
    lastView: ActorView(x: 0.5, y: 70.0, z: 0.5, health: 20, threatId: 23,
      threatPresent: true, threatDist: 4, canSleepNow: true))

proc walkCheck(f: Folk, sample, path: string) =
  ## Deliver the two observation replies through their native scheduling path.
  f.stepSafety()
  doAssert f.task.kind == tkTendCrops and f.threats.pending != 0
  doAssert f.readThreatReply(f.threats.pending, sample)
  if path == "":
    doAssert f.threats.pending == 0
  else:
    doAssert f.threats.pending != 0
    doAssert f.readThreatReply(f.threats.pending, path)
  inc tickNow
  f.lastView.tick = tickNow
  f.stepSafety()

tickNow = 100
let walled = actor()
walled.lastView.tick = tickNow
walled.walkCheck(Hostile, BehindWall)
doAssert walled.task.kind == tkTendCrops and walled.verifiedThreatDistance() == 999

tickNow = 150
let hiddenBelow = actor()
hiddenBelow.lastView.tick = tickNow
hiddenBelow.walkCheck(
  """{"hostiles":[{"id":23,"type":"zombie","attackable":true,"visible":false,"x":1.5,"y":65.0,"z":0.5}]}""", "")
doAssert hiddenBelow.task.kind == tkTendCrops

tickNow = 200
let accessible = actor()
accessible.lastView.tick = tickNow
accessible.walkCheck(Hostile, OpenRoute)
doAssert accessible.task.kind == tkCombat
doAssert accessible.hasSuspendedTask and accessible.suspendedTask.kind == tkTendCrops
discard accessible.combatEnded()
doAssert accessible.threats.blocked.hasKey(23)

tickNow = 250
let injured = actor()
injured.lastView.health = 17
injured.stepSafety()
doAssert injured.task.kind == tkCombat

tickNow = 275
let underFire = actor()
underFire.lastView.tick = tickNow
underFire.lastView.threatDist = 14
underFire.walkCheck("""{"hostiles":[{"id":25,"type":"skeleton","attackable":true,"visible":false,
  "ranged":true,"targetingMe":true,"x":14.5,"y":70,"z":0.5}]}""",
  """{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":70,"z":0.5},{"x":14.5,"y":70,"z":0.5}]}""")
doAssert underFire.task.kind == tkCombat

let sleeper = actor()
startSleep(sleeper.task, sleeper.lastView)
sleeper.task.handleSleepReply(sleeper.lastView, "survival", Hostile)
doAssert sleeper.task.sleepPhase == slFindBed and not sleeper.task.finished
sleeper.task.sleepPhase = slSleep
sleeper.task.handleSleepReply(sleeper.lastView, "sleepBed",
  """{"ok":true,"canSleepNow":true,"sleeping":false,"monstersNearby":true}""")
doAssert sleeper.task.finished and sleeper.task.sleepBlocked
sleeper.sleepEnded()
doAssert sleeper.sleepRetryAt == tickNow + 1200
sleeper.task = BotTask()
sleeper.lastView.tick = tickNow
sleeper.stepSafety()
doAssert sleeper.readThreatReply(sleeper.threats.pending,
  """{"x":0.5,"y":70,"z":0.5,"hostiles":[{"id":23,"type":"zombie","attackable":true,"visible":false,"x":4.5,"y":70,"z":0.5}]}""")
doAssert sleeper.readThreatReply(sleeper.threats.pending, OpenRoute)
sleeper.stepSafety()
doAssert sleeper.task.kind == tkCombat and sleeper.sleepClearing and not sleeper.sleepClearPending
sleeper.task.combatDefeated = 1
doAssert sleeper.combatEnded()
sleeper.task = BotTask(kind: tkSleep, sleepBlocked: true)
sleeper.sleepEnded()
doAssert sleeper.sleepRetryAt == tickNow + 2400
sleeper.task = BotTask()
sleeper.lastView.canSleepNow = false
sleeper.stepSafety()
doAssert sleeper.sleepRetryAt == 0

# Phase 10: multi-bed fallback - when bed #1's nav fails, try bed #2 instead of failing.
tickNow = 300
var bedTask = BotTask(kind: tkSleep, sleepPhase: slWalkBed,
  sleepBedPos: some((10, 70, 10)),
  sleepBedCandidates: @[(10, 70, 10), (15, 70, 10)],
  deadlineTick: tickNow + 700)
bedTask.nav.failed = true
var bedView = ActorView(x: 0.5, y: 70.0, z: 0.5, health: 20)
bedView.tick = tickNow
var bedInput = neutralInput(0'f32, 0'f32)
var bedQuery: Option[BotQueryReq] = none(BotQueryReq)
stepSleep(bedTask, bedView, bedInput, bedQuery)
doAssert not bedTask.finished, "multi-bed fallback must not immediately fail"
doAssert bedTask.sleepBedPos.isSome and bedTask.sleepBedPos.get() == (15, 70, 10),
  "must fall back to the second bed candidate"
# Open-roof phantom shelter: insideDist 1.4 must NOT finish; within 0.45 must duck under roof.
tickNow = 350
var pv = ActorView(x: 6.9, y: 70.0, z: 7.5, health: 20)
pv.tick = tickNow
var pt = BotTask(kind: tkCombat, combatPhase: cbWalkShelter,
  combatTarget: HostileEntry(id: 31, kind: "phantom", distance: 3.0),
  combatShelterInside: some((5, 70, 7)), deadlineTick: tickNow + 600)
pt.nav = initNav(5.5, 70.0, 7.5, 1.5)
var pInput = neutralInput(0'f32, 0'f32)
var pQuery: Option[BotQueryReq] = none(BotQueryReq)
stepCombat(pt, pv, pInput, pQuery)
doAssert not pt.finished, "open-roof cover at 1.4 blocks must not finish combat"
pv.x = 5.9
stepCombat(pt, pv, pInput, pQuery)
doAssert pt.finished and pt.message.contains("overhead roof"),
  "within 0.45 blocks of the roofed tile must duck under roof"

# Phase 11: cave 2-block tunnel wall-off (#147) — overwhelmed underground while carrying
# cobblestone must seal the tunnel with two vertical barrier blocks before disengaging.
tickNow = 400
var woView = ActorView(x: 0.5, y: 50.0, z: 0.5, health: 8, threatId: 41,
  threatPresent: true, threatCount: 3, threatDist: 3, threatDx: 3.0, threatDz: 0.0,
  inventory: @[InvItem(item: "cobblestone", count: 16, slot: 0)])
woView.tick = tickNow
var woTask = BotTask(kind: tkCombat, combatPhase: cbEngage, deadlineTick: tickNow + 600)
var woInput = neutralInput(0'f32, 0'f32)
var woQuery: Option[BotQueryReq] = none(BotQueryReq)
stepCombat(woTask, woView, woInput, woQuery)
doAssert woTask.combatPhase == cbWallOff, "overwhelmed underground with cobblestone must trigger wall-off"
doAssert woQuery.isSome and woQuery.get().kind == "interact", "wall-off must issue a placeBlock query"
doAssert woQuery.get().payload.contains("placeBlock"), "wall-off query must place a barrier block"
stepCombat(woTask, woView, woInput, woQuery)
doAssert woTask.combatPhase == cbRetreat, "after two barrier blocks the bot disengages behind the wall"
doAssert woQuery.isSome and woQuery.get().payload.contains("placeBlock"),
  "second barrier block must also be placed"

# Phase 11b: creeper >= 7-block fuse-cancel (#147) — a swelling creeper must immediately
# trigger the kite retreat (sprint away) instead of tanking the blast.
tickNow = 450
var crView = ActorView(x: 0.5, y: 70.0, z: 0.5, health: 20, threatId: 51,
  threatPresent: true, threatCreeper: true, threatCreeperSwelling: true,
  threatDist: 3, threatDx: 3.0, threatDz: 0.0)
crView.tick = tickNow
var crTask = BotTask(kind: tkCombat, combatPhase: cbEngage, deadlineTick: tickNow + 600)
var crInput = neutralInput(0'f32, 0'f32)
var crQuery: Option[BotQueryReq] = none(BotQueryReq)
stepCombat(crTask, crView, crInput, crQuery)
doAssert crTask.combatPhase == cbKiteCreeper, "swelling creeper must trigger fuse-cancel kite retreat"
deinitLock(eventLock)
