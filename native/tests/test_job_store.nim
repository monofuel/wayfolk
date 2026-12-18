## Verify Debby + SQLite persistence for active bot tasks and async background jobs.

import
  std/[options, os, strutils, tempfiles],
  ../bot/[job_store, smelting, types]

proc main() =
  ## Run SQLite/Debby active-task and async-job persistence checks.
  let tmpDir = createTempDir("wayfolk_job_store_", "")
  defer:
    closeJobStore()
    removeDir(tmpDir)

  # 1. Foreground task persistence across reopen (restart simulation).
  openJobStore(tmpDir)
  saveActiveTask("Wayfarer", "tkBuild", """{"kind":"build","building":"house","originX":10,"originY":70,"originZ":-4}""")
  doAssert loadActiveTask("Wayfarer").len > 0

  # 2. Async furnace job scheduling & persistence across reopen.
  let jobId = upsertFurnaceJob("Wayfarer", 12, 71, 5, "spruce_log", "charcoal", "spruce_planks", 64, 64, 2000, "")
  doAssert jobId > 0
  doAssert dueAsyncJob("Wayfarer", 1999).isNone
  doAssert dueAsyncJob("Wayfarer", 2000).isSome

  closeJobStore()
  openJobStore(tmpDir)

  # Confirm both tables survived database close/reopen.
  let restoredTask = loadActiveTask("Wayfarer")
  doAssert "\"building\":\"house\"" in restoredTask, "expected saved build task, got: " & restoredTask
  let active = listActiveAsyncJobs("Wayfarer")
  doAssert active.len == 1 and active[0].outputItem == "charcoal" and active[0].loadedCount == 64

  # 3. Partial collection reschedules; final collection marks done.
  let job = active[0]
  job.collectedCount = 16
  job.nextCheckAt = 2035
  updateAsyncJob(job)
  doAssert dueAsyncJob("Wayfarer", 2020).isNone
  doAssert dueAsyncJob("Wayfarer", 2035).isSome

  finishAsyncJob(job.id, "done", 64)
  doAssert listActiveAsyncJobs("Wayfarer").len == 0
  doAssert dueAsyncJob("Wayfarer", 9999).isNone

  clearActiveTask("Wayfarer")
  doAssert loadActiveTask("Wayfarer") == ""

  # 4. FIFO task queue + crop watch persistence across reopen.
  discard enqueueTask("Wayfarer", "chop 8 logs", """{"action":"harvest_trees","count":8}""")
  discard enqueueTask("Wayfarer", "smelt 16 charcoal", """{"action":"smelt_item","item":"charcoal","count":16}""")
  discard upsertCropWatch("Wayfarer", 4, 70, 2, 5000, "")
  closeJobStore()
  openJobStore(tmpDir)

  let q = listQueuedTasks("Wayfarer")
  doAssert q.len == 2 and q[0].summary == "chop 8 logs" and q[1].summary == "smelt 16 charcoal"
  let first = popQueuedTask("Wayfarer")
  doAssert first.isSome and first.get().summary == "chop 8 logs"
  let second = popQueuedTask("Wayfarer")
  doAssert second.isSome and second.get().summary == "smelt 16 charcoal"
  doAssert popQueuedTask("Wayfarer").isNone
  doAssert dueAsyncJob("Wayfarer", 5000).isSome and dueAsyncJob("Wayfarer", 5000).get().kind == "crop_tend"

  echo "PASS job_store SQLite/Debby persistence, FIFO queue, and async job scheduling"

main()

block occupiedFurnace:
  # An unclaimed result must stay put while we seek an empty furnace.
  var task = BotTask(kind: tkSmelt, smeltPhase: smInspectFurnace,
    furnacePos: some((1,71,2)), targetItem: "charcoal")
  task.handleSmeltReply(ActorView(), "inspect",
    """{"ok":true,"block":"furnace","containerSlots":3,"items":[{"slot":2,"item":"iron_ingot"}]}""")
  doAssert task.smeltPhase == smFindFurnace and task.skippedFurnaces == @[(1,71,2)]
  task.smeltPhase = smInspectFurnace
  task.furnacePos = some((2,71,2))
  task.handleSmeltReply(ActorView(), "inspect",
    """{"ok":true,"block":"furnace","containerSlots":3,"items":[]}""")
  doAssert task.smeltPhase == smLoadInput

block furnaceFuelOnlyAndBotOwnedRecovery:
  # Re-open in-memory job store to test bot-owned recovery vs player-furnace protection.
  openJobStore("")
  defer: closeJobStore()

  # 1. Idle furnace holding only leftover compatible fuel in slot 1 is reusable without adding duplicate fuel.
  var reuse = BotTask(kind: tkSmelt, smeltPhase: smInspectFurnace,
    furnacePos: some((10, 71, 16)), targetItem: "copper_ingot", targetCount: 8,
    smeltInput: "raw_copper", smeltFuel: "charcoal", smeltFuelCount: 1)
  reuse.handleSmeltReply(ActorView(name: "Wayfarer"), "inspect",
    """{"ok":true,"block":"furnace","containerSlots":3,"burnTicks":0,"cookTicks":0,"storedFuelTicks":1600,"items":[{"slot":1,"item":"charcoal","count":1}]}""")
  doAssert reuse.smeltPhase == smLoadInput and reuse.smeltFuelCount == 0

  # 2. Never dump input into a furnace when required carried fuel is 0.
  var noFuel = BotTask(kind: tkSmelt, smeltPhase: smLoadInput, deadlineTick: 1000,
    furnacePos: some((10, 71, 16)), targetItem: "charcoal", targetCount: 8,
    smeltInput: "spruce_log", smeltFuel: "charcoal", smeltFuelCount: 1)
  var inp: ActorInput
  var q: Option[BotQueryReq]
  noFuel.stepSmelting(ActorView(name: "Wayfarer", inventory: @[InvItem(item: "spruce_log", count: 8)]), inp, q)
  doAssert noFuel.finished and not noFuel.ok and "Missing charcoal fuel" in noFuel.message

  # 3. Bot-owned abandoned output in slot 2 is recovered; unowned player furnace stays untouched.
  let jobId = upsertFurnaceJob("Wayfarer", 18, 71, -11, "raw_copper", "copper_ingot", "charcoal", 9, 9, 100, "")
  finishAsyncJob(jobId, "done", 0)
  var rec = BotTask(kind: tkSmelt, smeltPhase: smInspectFurnace,
    furnacePos: some((18, 71, -11)), targetItem: "copper_ingot", targetCount: 8,
    smeltInput: "raw_copper", smeltFuel: "charcoal", smeltFuelCount: 1)
  rec.handleSmeltReply(ActorView(name: "Wayfarer"), "inspect",
    """{"ok":true,"block":"furnace","containerSlots":3,"burnTicks":0,"cookTicks":0,"storedFuelTicks":0,"items":[{"slot":2,"item":"copper_ingot","count":9}]}""")
  doAssert rec.kind == tkCollectFurnace and rec.smeltPhase == smCollect and rec.asyncJobId == jobId

  # Unowned furnace with raw_copper in slot 0 must stay untouched.
  var playerF = BotTask(kind: tkSmelt, smeltPhase: smInspectFurnace,
    furnacePos: some((10, 71, 15)), targetItem: "copper_ingot", targetCount: 8,
    smeltInput: "raw_copper", smeltFuel: "charcoal", smeltFuelCount: 1)
  playerF.handleSmeltReply(ActorView(name: "Wayfarer", inventory: @[InvItem(item: "charcoal", count: 2)]), "inspect",
    """{"ok":true,"block":"furnace","containerSlots":3,"burnTicks":0,"cookTicks":0,"storedFuelTicks":0,"items":[{"slot":0,"item":"raw_copper","count":7}]}""")
  doAssert playerF.smeltPhase == smFindFurnace and (10, 71, 15) in playerF.skippedFurnaces

  # 4. Active cooking furnace in tkCollectFurnace reschedules without burning emptyChecks.
  let activeId = upsertFurnaceJob("Wayfarer", 18, 71, -11, "raw_copper", "copper_ingot", "charcoal", 8, 8, 100, "")
  var col = BotTask(kind: tkCollectFurnace, smeltPhase: smInspectFurnace, asyncJobId: activeId,
    furnacePos: some((18, 71, -11)), targetItem: "copper_ingot", smeltLoaded: 8)
  col.handleSmeltReply(ActorView(name: "Wayfarer"), "inspect",
    """{"ok":true,"block":"furnace","containerSlots":3,"burnTicks":400,"cookTicks":80,"items":[{"slot":0,"item":"raw_copper","count":8}]}""")
  doAssert col.finished and col.ok and getAsyncJob(activeId).get().emptyChecks == 0
  doAssert getAsyncJob(activeId).get().status == "active"

  # 5. listUnfinishedPlans returns saved sites for the matching actor, newest first.
  saveUnfinishedPlan("Wayfarer/pasture/-28,71,45", """{"kind":"build"}""")
  saveUnfinishedPlan("Other/house/0,70,0", """{"kind":"build"}""")
  saveUnfinishedPlan("Wayfarer/large_house/2,70,40", """{"kind":"build"}""")
  let listed = listUnfinishedPlans("Wayfarer")
  doAssert listed.len == 2
  doAssert listed[0].kind == "large_house" and (listed[0].x, listed[0].y, listed[0].z) == (2, 70, 40)
  doAssert listed[1].kind == "pasture" and (listed[1].x, listed[1].y, listed[1].z) == (-28, 71, 45)
