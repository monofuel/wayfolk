## Verify Debby + SQLite persistence for active bot tasks and async background jobs.

import
  std/[options, os, strutils, tempfiles],
  ../bot/job_store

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

  echo "PASS job_store SQLite/Debby persistence and async job scheduling"

main()
