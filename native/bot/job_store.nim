## SQLite-backed persistence for active Nim bot tasks and long-running async jobs
## (such as furnace smelting watches) using Treeform's Debby ORM.

import
  std/[json, options, os, strutils, times],
  debby/sqlite

type
  ActiveTaskRow* = ref object
    id*: int
    folk*: string
    kind*: string
    payload*: string
    updatedAt*: int64

  UnfinishedBuild = ref object
    id: int
    site, payload: string

  AsyncJobRow* = ref object
    id*: int
    folk*: string
    kind*: string
    status*: string
    x*, y*, z*: int
    inputItem*: string
    outputItem*: string
    fuelItem*: string
    targetCount*: int
    loadedCount*: int
    collectedCount*: int
    emptyChecks*: int
    nextCheckAt*: int64
    recipient*: string
    updatedAt*: int64

  QueuedTaskRow* = ref object
    id*: int
    folk*: string
    summary*: string
    payload*: string
    createdAt*: int64

var
  db: Db
  dbOpen = false

proc openJobStore*(baseDir: string) =
  ## Open (or create) the SQLite state database under baseDir (or :memory: if empty).
  if dbOpen:
    try: db.close()
    except CatchableError: discard
    dbOpen = false
  let path = if baseDir == "": ":memory:" else:
    createDir(baseDir)
    baseDir / "state.db"
  db = openDatabase(path)
  dbOpen = true
  if path != ":memory:":
    discard db.query("PRAGMA journal_mode=WAL;")
  discard db.query("PRAGMA busy_timeout=3000;")
  if not db.tableExists(ActiveTaskRow):
    db.createTable(ActiveTaskRow)
  if not db.tableExists(UnfinishedBuild):
    db.createTable(UnfinishedBuild)
  if not db.tableExists(AsyncJobRow):
    db.createTable(AsyncJobRow)
  if not db.tableExists(QueuedTaskRow):
    db.createTable(QueuedTaskRow)

proc closeJobStore*() =
  ## Close the SQLite state database cleanly on shutdown.
  if not dbOpen: return
  try: db.close()
  except CatchableError: discard
  dbOpen = false

proc isJobStoreOpen*(): bool =
  ## Report whether the SQLite job store is currently initialized.
  dbOpen

proc saveActiveTask*(folk, kind, payload: string) =
  ## Upsert the active resumable foreground task for one actor.
  if not dbOpen or folk == "": return
  let now = getTime().toUnix()
  let rows = db.filter(ActiveTaskRow, it.folk == folk)
  if rows.len > 0:
    let row = rows[0]
    row.kind = kind
    row.payload = payload
    row.updatedAt = now
    db.update(row)
  else:
    let row = ActiveTaskRow(folk: folk, kind: kind, payload: payload, updatedAt: now)
    db.insert(row)

proc clearActiveTask*(folk: string) =
  ## Remove any saved foreground task for an actor (called on finish or stop).
  if not dbOpen or folk == "": return
  let rows = db.filter(ActiveTaskRow, it.folk == folk)
  for row in rows:
    db.delete(row)

proc loadActiveTask*(folk: string): string =
  ## Load the saved foreground task JSON payload for one actor, or empty string.
  if not dbOpen or folk == "": return ""
  let rows = db.filter(ActiveTaskRow, it.folk == folk)
  if rows.len > 0: rows[0].payload else: ""

proc unfinishedPlan*(key: string): string =
  ## Look up a placed shell independently of the currently active job.
  if not dbOpen: return
  for row in db.filter(UnfinishedBuild, it.site == key): return row.payload

proc saveUnfinishedPlan*(key, payload: string, additive = false) =
  ## Keep the original plan until the builder verifies this exact site.
  ## Only additive ASCII designs are eligible for autonomous resumption.
  if not dbOpen: return
  if payload.len == 0:
    for row in db.filter(UnfinishedBuild, it.site == key): db.delete(row)
  elif "/ascii:" in key and not additive:
    return
  elif unfinishedPlan(key).len == 0:
    db.insert(UnfinishedBuild(site: key, payload: payload))

proc listUnfinishedPlans*(actor: string): seq[tuple[site, kind: string, x, y, z: int]] =
  ## List saved unfinished build shells owned by `actor`, newest first.
  if not dbOpen or actor.len == 0: return
  let prefix = actor & "/"
  let rows = db.filter(UnfinishedBuild, true)
  for i in countdown(rows.high, 0):
    let s = rows[i].site
    if not s.startsWith(prefix): continue
    let parts = s.split('/')
    if parts.len != 3: continue
    if parts[1].startsWith("ascii:"):
      try:
        if not parseJson(rows[i].payload){"additive"}.getBool(): continue
      except ValueError: continue
    let coords = parts[2].split(',')
    if coords.len != 3: continue
    try:
      result.add (s, parts[1], parseInt(coords[0]), parseInt(coords[1]), parseInt(coords[2]))
    except ValueError:
      discard

proc upsertFurnaceJob*(folk: string, x, y, z: int, inputItem, outputItem, fuelItem: string,
    targetCount, loadedCount: int, nextCheckAt: int64, recipient: string): int =
  ## Create or update an active background furnace smelting job at (x, y, z).
  if not dbOpen or folk == "": return 0
  let now = getTime().toUnix()
  let existing = db.filter(AsyncJobRow,
    it.folk == folk and it.status == "active" and it.kind == "furnace_smelt" and
    it.x == x and it.y == y and it.z == z)
  if existing.len > 0:
    let row = existing[0]
    row.inputItem = inputItem
    row.outputItem = outputItem
    row.fuelItem = fuelItem
    row.targetCount += targetCount
    row.loadedCount += loadedCount
    row.emptyChecks = 0
    row.nextCheckAt = min(row.nextCheckAt, nextCheckAt)
    row.recipient = recipient
    row.updatedAt = now
    db.update(row)
    return row.id
  let row = AsyncJobRow(
    folk: folk,
    kind: "furnace_smelt",
    status: "active",
    x: x, y: y, z: z,
    inputItem: inputItem,
    outputItem: outputItem,
    fuelItem: fuelItem,
    targetCount: targetCount,
    loadedCount: loadedCount,
    collectedCount: 0,
    emptyChecks: 0,
    nextCheckAt: nextCheckAt,
    recipient: recipient,
    updatedAt: now
  )
  db.insert(row)
  row.id

proc listActiveAsyncJobs*(folk: string): seq[AsyncJobRow] =
  ## Return all active background jobs owned by one actor.
  if not dbOpen or folk == "": return @[]
  db.filter(AsyncJobRow, it.folk == folk and it.status == "active")

proc dueAsyncJob*(folk: string, nowSec: int64): Option[AsyncJobRow] =
  ## Return the earliest active background job whose nextCheckAt <= nowSec.
  if not dbOpen or folk == "": return none(AsyncJobRow)
  let rows = db.filter(AsyncJobRow, it.folk == folk and it.status == "active")
  var best: AsyncJobRow = nil
  for row in rows:
    if row.nextCheckAt <= nowSec:
      if best.isNil or row.nextCheckAt < best.nextCheckAt:
        best = row
  if best.isNil: none(AsyncJobRow) else: some(best)

proc getAsyncJob*(id: int): Option[AsyncJobRow] =
  ## Fetch one async job row by primary key.
  if not dbOpen or id <= 0: return none(AsyncJobRow)
  let row = db.get(AsyncJobRow, id)
  if row.isNil: none(AsyncJobRow) else: some(row)

proc updateAsyncJob*(row: AsyncJobRow) =
  ## Persist updates to an async job row.
  if not dbOpen or row.isNil or row.id <= 0: return
  row.updatedAt = getTime().toUnix()
  db.update(row)

proc finishAsyncJob*(id: int, status: string, collected: int) =
  ## Mark an async job finished/cancelled with its final collected count.
  if not dbOpen or id <= 0: return
  let row = db.get(AsyncJobRow, id)
  if not row.isNil:
    row.status = status
    row.collectedCount = collected
    row.updatedAt = getTime().toUnix()
    db.update(row)

proc findUnfinishedBotFurnaceJob*(folk: string, x, y, z: int): Option[AsyncJobRow] =
  ## Return the latest bot-owned furnace job at (x, y, z) whose collected count is below loaded count.
  if not dbOpen or folk == "": return none(AsyncJobRow)
  let rows = db.filter(AsyncJobRow,
    it.folk == folk and it.kind == "furnace_smelt" and it.x == x and it.y == y and it.z == z)
  var latest: AsyncJobRow = nil
  for row in rows:
    if latest.isNil or row.id > latest.id:
      latest = row
  if not latest.isNil and latest.collectedCount < latest.loadedCount:
    return some(latest)
  none(AsyncJobRow)

proc cancelAsyncJobs*(folk: string) =
  ## Cancel all active background jobs for one actor.
  if not dbOpen or folk == "": return
  let now = getTime().toUnix()
  for row in db.filter(AsyncJobRow, it.folk == folk and it.status == "active"):
    row.status = "cancelled"
    row.updatedAt = now
    db.update(row)

proc upsertCropWatch*(folk: string, x, y, z: int, nextCheckAt: int64, recipient: string): int =
  ## Schedule or refresh a periodic background crop-tending watch near (x, y, z).
  if not dbOpen or folk == "": return 0
  let now = getTime().toUnix()
  let existing = db.filter(AsyncJobRow,
    it.folk == folk and it.status == "active" and it.kind == "crop_tend")
  if existing.len > 0:
    let row = existing[0]
    row.x = x; row.y = y; row.z = z
    row.nextCheckAt = nextCheckAt
    row.recipient = recipient
    row.updatedAt = now
    db.update(row)
    return row.id
  let row = AsyncJobRow(
    folk: folk, kind: "crop_tend", status: "active",
    x: x, y: y, z: z, outputItem: "crops",
    nextCheckAt: nextCheckAt, recipient: recipient, updatedAt: now
  )
  db.insert(row)
  row.id

proc cancelCropWatch*(folk: string) =
  ## Stop recurring background crop-tending watch when no marked crop bed exists.
  if not dbOpen or folk == "": return
  let now = getTime().toUnix()
  for row in db.filter(AsyncJobRow, it.folk == folk and it.status == "active" and it.kind == "crop_tend"):
    row.status = "cancelled"
    row.updatedAt = now
    db.update(row)

proc enqueueTask*(folk, summary, payload: string): int =
  ## Append a task JSON command to the actor's persistent SQLite FIFO queue.
  if not dbOpen or folk == "" or payload == "": return 0
  let row = QueuedTaskRow(
    folk: folk,
    summary: summary,
    payload: payload,
    createdAt: getTime().toUnix()
  )
  db.insert(row)
  row.id

proc listQueuedTasks*(folk: string): seq[QueuedTaskRow] =
  ## Return all queued tasks for one actor in FIFO order (by ascending id).
  if not dbOpen or folk == "": return @[]
  result = db.filter(QueuedTaskRow, it.folk == folk)
  # Ensure strict ascending id order.
  for i in 1 ..< result.len:
    var j = i
    while j > 0 and result[j - 1].id > result[j].id:
      swap(result[j - 1], result[j])
      dec j

proc popQueuedTask*(folk: string): Option[QueuedTaskRow] =
  ## Pop and delete the oldest queued task for one actor, if any.
  let rows = listQueuedTasks(folk)
  if rows.len == 0: return none(QueuedTaskRow)
  let first = rows[0]
  db.delete(first)
  some(first)

proc clearQueuedTasks*(folk: string) =
  ## Remove all pending queued tasks for one actor.
  if not dbOpen or folk == "": return
  for row in db.filter(QueuedTaskRow, it.folk == folk):
    db.delete(row)
