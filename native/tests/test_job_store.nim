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
