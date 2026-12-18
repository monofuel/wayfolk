## Runs each folk's Nim task engine and thin Lua reflexive policy once per game tick.

import
  std/[base64, hashes, json, locks, monotimes, options, os, sequtils, strutils, tables, times],
  jsony,
  agent_reply, bridge, chattools, game_actions, lua53, lua_values, memories,
  ownership, policy_state,
  bot/[lua_api, mining, nav, runner, types],
  policy/[actor_actions, actors, conversation_api, game_view, logging, lua_memory, memory_store, mine_memory,
    observation_dispatch, query_answer_lua, world_queries]
from folks import nil

export QueryReq, name, devInspect, devInspectCancel, devInspectResult, devSignals, generation, heard, heardPrivate,
  log, pendingLogs, pendingQueries, queryResult, setNames, takeLog, takeQuery

const
  SaveMemoryEveryTicks = 100
  DefaultFiles: LuaBundle = [
    lfPolicy: staticRead("lua/policy.lua")
  ]
  ProfileEveryTicks = 1200
  ProfileNames = ["poll", "tasks", "snapshot", "events", "lua"]

var
  luaDir: string
  despawnedMemory: Table[string, JsonNode]
  ticksSinceSave: int
  lastPlayerCount: int
  profile: array[5, int64]
  profileTicks: int
  activeBundle, candidateBundle: Option[LuaBundle]
  staged: OrderedTable[string, PState]
  checkpointRequested: bool
  writes: seq[MemoryWrite]
  importQueue: seq[SavedFolk]
  restoredWorld: seq[byte]

template timed(phase: int, body: untyped) =
  let t0 = getMonoTime()
  body
  profile[phase] += (getMonoTime() - t0).inNanoseconds

initLock(eventLock)

# --- Memory persistence ----------------------------------------------------

proc loadMemory(folk: Folk) =
  ## Load saved JSON memory for an actor, preferring in-session despawned state.
  folk.memory = newJObject()
  if luaDir == "": return
  if despawnedMemory.hasKey(folk.name):
    folk.memory = despawnedMemory[folk.name].copy()
    despawnedMemory.del(folk.name)
    folk.memoryDirty = true
    return
  let restored = readFolkMemory(luaDir, folk.name)
  folk.memory = restored.document
  if restored.fromBackup: folk.memoryDirty = true
  for error in restored.invalidRecords: log(folk.name & ": invalid memory record: " & error)

proc saveMemory(folk: Folk) =
  ## Queue an immutable write of dirty memory for the host IO thread.
  if luaDir == "" or not folk.memoryDirty: return
  writes.add memoryWrite(luaDir, folk.name, folk.memory)
  folk.memoryDirty = false

proc syncTaskMemory(folk: Folk) =
  ## Persist or clear the actor's active Nim task in SQLite (via Debby) so jobs survive restarts.
  # Short-lived safety work must not replace a suspended construction in SQLite.
  let saved = if folk.hasSuspendedTask and folk.suspendedTask.kind == tkBuild:
      serializeTask(folk.suspendedTask)
    else: serializeTask(folk.task)
  let sig = if saved == nil: "" else: $saved
  if sig == folk.lastSavedTask: return
  folk.lastSavedTask = sig
  if saved == nil:
    clearActiveTask(folk.name)
    if folk.memory != nil and folk.memory.kind == JObject and folk.memory.hasKey("active_task"):
      folk.memory.delete("active_task")
      folk.memoryDirty = true
  else:
    saveActiveTask(folk.name, $folk.task.kind, sig)

proc pendingWrites*(): int =
  ## Count queued host writes waiting to be sent.
  writes.len

proc takeWrite*(): string =
  ## Pop the next queued host write as JSON, or empty string if none.
  if writes.len > 0:
    result = memoryWriteWire(writes[0])
    writes.delete(0)
    if writes.len == 0: writes = @[]

# --- Core Lua helpers ------------------------------------------------------

proc luaLog(L: PState): cint {.cdecl.} =
  ## Log a bounded Lua diagnostic line.
  if L.toString(1).len > 4096: raise newException(ValueError, "log message exceeds size limit")
  try: log(cur.name & ": " & L.toString(1))
  except CatchableError: discard

proc luaStatus(L: PState): cint {.cdecl.} =
  ## Publish short status text for conversations and monitor views.
  if L.toString(1).len > 2048: raise newException(ValueError, "status exceeds size limit")
  try: folks.setStatus(cur.name, L.toString(1))
  except CatchableError: discard

proc luaWallClock(L: PState): cint {.cdecl.} =
  ## Return current Unix timestamp in seconds.
  L.pushinteger(getTime().toUnix)
  1

proc luaResetBudget(L: PState): cint {.cdecl.} =
  ## Refresh a coroutine's instruction budget before resuming it.
  let co = L.tothread(1)
  if co != nil: co.hookThread()

proc luaOwnershipAuthority(L: PState): cint {.cdecl.} =
  ## Classify authenticated sender authority ("unowned", "owner", "delegate", or "none").
  let actor = if L.kind(1) == TSTRING: L.toString(1) elif cur.inChat: cur.activeChat.actor else: ""
  L.pushstring($ownership.authority(cur.name, actor))
  1

proc luaOwnershipSettled(L: PState): cint {.cdecl.} =
  ## Return true when no ownership save is in flight.
  L.pushbool(ownership.quiescent())
  1

proc luaOwnershipOwner(L: PState): cint {.cdecl.} =
  ## Return owner player name or nil if unowned.
  let record = ownership.record(cur.name)
  if record.ownerUuid == "": L.pushnil() else: L.pushstring(record.ownerName)
  1

proc luaOwnershipChange(L: PState): cint {.cdecl.} =
  ## Grant or revoke delegate authority for an authenticated owner chat turn.
  let action = L.toString(1)
  if action notin ["grant", "revoke"]: raise newException(ValueError, "invalid ownership change")
  var change: ChangeResult
  if not cur.inChat or not ownership.validUuid(cur.activeChat.actor):
    change = ChangeResult(message: "I couldn't confirm who asked for that; please ask me again.")
  else:
    try:
      let route = ReplyRoute(origin: coChat, folk: cur.name, recipient: cur.activeChat.recipient)
      change = if action == "grant": ownership.grant(cur.name, cur.activeChat.actor, L.toString(2), route)
        else: ownership.revoke(cur.name, cur.activeChat.actor, L.toString(2), route)
    except CatchableError as error:
      log(cur.name & ": ownership change failed: " & error.msg)
      change = ChangeResult(message: "I couldn't save that change just now.")
  L.pushbool(change.ok)
  L.pushstring(change.message)
  L.pushstring(change.target)
  L.pushbool(change.pending)
  4

proc guardCallback(fn: CFunction) =
  ## Enforce bootstrap sandbox boundaries on Lua callbacks.
  if cur == nil:
    raise newException(ValueError, "Lua callback has no folk context")
  if cur.staging and not snapshotCallback(fn) and not memoryReadCallback(fn) and
      fn notin [luaResetBudget, luaOwnershipAuthority, luaOwnershipOwner]:
    raise newException(ValueError, "bootstrap may only read the snapshot and memory")

callbackGuard = guardCallback

proc registerApi(L: PState) =
  ## Install the thin `bot.*` API and compatibility primitives in a Lua state.
  L.registerBotApi()
  L.registerActorActions()
  L.registerConversation()
  L.register("log", luaLog)
  L.register("status", luaStatus)
  L.register("wallClock", luaWallClock)
  L.register("resetBudget", luaResetBudget)
  L.registerBlockSnapshot()
  L.registerQueries()
  L.registerMemory()
  L.createtable(0, 4)
  L.setFn("authority", luaOwnershipAuthority)
  L.setFn("owner", luaOwnershipOwner)
  L.setFn("change", luaOwnershipChange)
  L.setFn("settled", luaOwnershipSettled)
  L.setglobal("ownership")

# --- Lua state lifecycle ---------------------------------------------------

proc filePath(name: string): string =
  ## Resolve a Lua file inside the configured luaDir.
  luaDir / name

proc newState(folk: Folk, bundle = none(LuaBundle)): (PState, string) =
  ## Compile and validate a sandboxed Lua state for one actor.
  let L = newstate()
  if L == nil: return (nil, "could not allocate Lua state")
  let previous = cur
  let context = Folk(name: folk.name, entityId: folk.entityId,
    slot: folk.slot, memory: folk.memory.copy(), staging: true)
  cur = context
  defer: cur = previous
  try:
    var code = DefaultFiles[lfPolicy]
    if folk.policyOverride != "":
      code = folk.policyOverride
    elif bundle.isSome:
      code = bundle.get()[lfPolicy]
    elif activeBundle.isSome:
      code = activeBundle.get()[lfPolicy]
    elif luaDir != "":
      try: code = readFile(filePath($lfPolicy))
      except IOError: discard
    L.openSandbox()
    L.registerApi()
    if world != nil and folk.slot > 0:
      pushWorld(L, lastPlayerCount, tickNow)
    else:
      L.createtable(0, 2)
      L.pushstring(folk.name)
      L.setfield(-2, "name")
      L.setglobal("me")
      for name in ["inventory", "drops", "players"]:
        L.createtable(0, 0)
        L.setglobal(name.cstring)
      L.pushinteger(0)
      L.setglobal("tick")
    let compileErr = L.compile(code, $lfPolicy)
    if compileErr != "":
      raise newException(LuaError, $lfPolicy & ": " & compileErr)
    L.budget()
    let runErr = L.call(0)
    if runErr != "":
      raise newException(LuaError, $lfPolicy & ": " & runErr)
    for name in ["update", "on_chat", "on_agent_reply", "on_agent_action", "on_goal", "on_query", "on_task_done", "on_damage"]:
      let kind = L.getglobal(name.cstring)
      L.pop()
      if kind != TFUNCTION and (name == "update" or kind != TNIL):
        raise newException(LuaError, name & " must be a function")
    L.budget(0)
    result = (L, "")
  except CatchableError as e:
    L.close()
    result = (nil, e.msg)

proc rebuild(folk: Folk) =
  ## Swap in a freshly compiled Lua state only if compilation succeeds.
  let (L, err) = newState(folk)
  if err != "":
    folk.fail(err)
    return
  if folk.L != nil: folk.L.close()
  folk.L = L
  folk.lastError = ""

proc start*(dir: string) =
  ## Materialize the default policy.lua into dir without overwriting user edits.
  luaDir = dir
  openLogs()
  let baseDir = if dir == "": "" else: dir.parentDir
  ownership.load(baseDir)
  openJobStore(baseDir)
  if luaDir == "": return
  createDir(luaDir)
  let recordPath = luaDir / ".defaults"
  var record: DefaultLuaHashes
  try: record = fromJson(readFile(recordPath), DefaultLuaHashes)
  except CatchableError: discard
  let path = filePath($lfPolicy)
  let code = DefaultFiles[lfPolicy]
  var shouldWrite = not fileExists(path)
  if not shouldWrite and record.files[lfPolicy].isSome:
    try: shouldWrite = $hash(readFile(path)) == record.files[lfPolicy].get()
    except IOError: discard
  if shouldWrite:
    writeFile(path, code)
    record.files[lfPolicy] = some($hash(code))
  writeFile(recordPath, toJson(record))
  var bundle: LuaBundle
  bundle[lfPolicy] = if fileExists(path): readFile(path) else: code
  activeBundle = some(bundle)

proc shutdown*() =
  ## Persist dirty memory, close all Lua states, and reset engine globals.
  resetObservations()
  for folk in folkByName.values:
    folk.syncTaskMemory()
    folk.saveMemory()
    if folk.L != nil: folk.L.close()
  folkByName = default(OrderedTable[string, Folk])
  despawnedMemory.clear()
  withLock eventLock:
    worldRequests = @[]
    outstanding = default(Table[int, AwaitedQuery])
  for L in staged.values: L.close()
  staged = default(OrderedTable[string, PState])
  candidateBundle = none(LuaBundle)
  activeBundle = none(LuaBundle)
  world = nil
  cur = nil
  checkpointRequested = false
  playerNames = default(Table[int32, string])
  publicRecipients.clear()
  blockNames = @[]
  itemNames = @[]
  blockIds = default(Table[string, int32])
  itemIds = default(Table[string, int32])
  importQueue = @[]
  restoredWorld = @[]
  luaDir = ""
  ownership.reset()
  closeJobStore()
  closeLogs()

proc addFolk*(name: string, entityId: int32, displayName = "") =
  ## Attach a live actor, load its memory, and start its policy state.
  let folk = Folk(name: name, entityId: entityId, lastHealth: 20.0'f32)
  folk.loadMemory()
  if displayName != "":
    folk.memory["display_name"] = %displayName
    folk.memoryDirty = true
  let savedSql = loadActiveTask(folk.name)
  if savedSql != "":
    folk.pendingResume = true
    folk.lastSavedTask = savedSql
  elif folk.memory != nil and folk.memory.kind == JObject and
      folk.memory.hasKey("active_task") and folk.memory["active_task"].kind == JObject:
    folk.pendingResume = true
    folk.lastSavedTask = $folk.memory["active_task"]
  folk.rebuild()
  folkByName[name] = folk

proc removeFolk*(name: string) =
  ## Detach a despawned actor and save its memory.
  if name in folkByName:
    let folk = folkByName[name]
    folk.syncTaskMemory()
    folk.saveMemory()
    if luaDir != "": despawnedMemory[name] = folk.memory.copy()
    if folk.L != nil: folk.L.close()
    folkByName.del(name)

proc setPolicy*(name, code: string): string =
  ## Replace one actor's Lua policy live. Returns error text or empty string.
  if name notin folkByName: return "no folk named " & name
  let folk = folkByName[name]
  let previous = folk.policyOverride
  folk.policyOverride = code
  folk.rebuild()
  if folk.lastError != "": folk.policyOverride = previous
  folk.lastError

proc playerJoined*(id: int32, name: string) =
  ## Record a joined player's display name for snapshots.
  withLock eventLock: playerNames[id] = name

proc playerIdentity*(uuid, name: string) =
  ## Record a server-authenticated player UUID for ownership.
  ownership.notePlayer(uuid, name)

proc ownershipWritten*(ack: string, ok: bool, error = ""): seq[Completion] =
  ## Complete durable ownership writes and notify chat/command callers.
  if not ok: log("ownership write failed: " & error)
  for completion in ownership.complete(ack, ok, error):
    if completion.route.origin == coChat:
      folks.say(completion.route.folk, completion.message, completion.route.recipient)
    else: result.add completion

# --- Reload staging & checkpoints ------------------------------------------

proc cancelLua*() =
  ## Discard staged Lua reload candidates.
  for L in staged.values: L.close()
  staged.clear()
  candidateBundle = none(LuaBundle)

proc prepareLua*(bundle: string) =
  ## Validate a candidate Lua bundle before staging actors.
  cancelLua()
  let candidate = fromJson(bundle, LuaBundle)
  if candidate[lfPolicy].len > 262_144:
    raise newException(ValueError, "policy.lua exceeds 256 KiB reload limit")
  candidateBundle = some(candidate)

proc stageLua*(): bool =
  ## Build replacement Lua states one actor per call.
  if candidateBundle.isNone: raise newException(ValueError, "no Lua bundle prepared")
  for folk in folkByName.values:
    if folk.name notin staged:
      let (L, error) = newState(folk, candidateBundle)
      if error != "":
        cancelLua()
        raise newException(ValueError, folk.name & ": " & error)
      staged[folk.name] = L
      return false
  if staged.len != folkByName.len:
    cancelLua()
    raise newException(ValueError, "folk roster changed during reload")
  true

proc requestCheckpoint*() =
  ## Mark that a hot-reload checkpoint has been requested.
  checkpointRequested = true

proc checkpointsReady*(): bool =
  ## Nim tasks are always reload-safe between ticks.
  true

proc resumeReload*() =
  ## Clear pending reload flag after a reload settles or cancels.
  checkpointRequested = false

proc commitLua*() =
  ## Atomically swap staged Lua states into active actors.
  if staged.len != folkByName.len or candidateBundle.isNone:
    raise newException(ValueError, "Lua reload is not staged")
  inc generation
  folks.setGeneration(generation)
  discardChatObservations()
  outstanding.clear()
  worldRequests.setLen(0)
  for name, folk in folkByName.mpairs:
    let previous = folk.L
    folk.L = staged[name]
    if previous != nil: previous.close()
    folk.invHash = 0
    folk.dropsHash = 0
    folk.playersHash = 0
    folk.lastError = ""
    folk.events.keepItIf(it.kind notin [ekQuery, ekAgentReply, ekGoal])
    for event in folk.agentChats.values: folk.events.insert(event, 0)
    folk.agentChats.clear()
    folk.pending.setLen(0)
  activeBundle = candidateBundle
  candidateBundle = none(LuaBundle)
  staged.clear()
  checkpointRequested = false

proc reloadLua*(): string =
  ## Inform direct callers to use ReloadCoordinator.
  "Lua reload requires the reload coordinator"

proc checkpoint*(): PolicySnapshot =
  ## Serialize actor roster, memory, and bundle for native hot reload.
  discardChatObservations()
  result = PolicySnapshot(bundle: activeBundle, blocks: blockNames, items: itemNames,
    nextQueryId: nextQueryId, directory: luaDir, writes: writes, despawnedMemory: despawnedMemory,
    publicRecipients: publicRecipients, ownership: some(ownership.exportState()))
  if world != nil:
    var bytes = newSeq[byte](WorldBufferSize)
    copyMem(bytes[0].addr, world, bytes.len)
    result.world = encode(bytes)
  for folk in folkByName.values:
    folk.syncTaskMemory()
    result.folks.add SavedFolk(name: folk.name, entityId: folk.entityId, memory: folk.memory,
      override: folk.policyOverride, events: folk.events, pending: folk.pending,
      agentChats: folk.agentChats, remoteLease: folk.remoteLease)
  for id, name in playerNames:
    result.players.add SavedPlayer(id: id, name: name)

proc restore*(snapshot: PolicySnapshot) =
  ## Restore engine state from a reload checkpoint.
  openLogs()
  activeBundle = snapshot.bundle
  if activeBundle.isNone: activeBundle = some(DefaultFiles)
  luaDir = snapshot.directory
  despawnedMemory = snapshot.despawnedMemory
  setNames(0, snapshot.blocks.join("\n"))
  setNames(1, snapshot.items.join("\n"))
  for player in snapshot.players: playerNames[player.id] = player.name
  nextQueryId = snapshot.nextQueryId
  writes = snapshot.writes
  publicRecipients.clear()
  for actor, names in snapshot.publicRecipients:
    if ownership.validUuid(actor): publicRecipients[actor] = names
  if snapshot.ownership.isSome: ownership.importState(snapshot.ownership.get)
  else: ownership.load(if luaDir == "": "" else: luaDir.parentDir)
  openJobStore(if luaDir == "": "" else: luaDir.parentDir)
  importQueue = snapshot.folks
  if snapshot.world != "":
    let decoded = decode(snapshot.world)
    if decoded.len != WorldBufferSize: raise newException(ValueError, "invalid world snapshot length")
    restoredWorld = newSeq[byte](WorldBufferSize)
    copyMem(restoredWorld[0].addr, decoded[0].unsafeAddr, WorldBufferSize)
    world = cast[Buffer](restoredWorld[0].addr)
    lastPlayerCount = clamp(world.read[:int32](HeaderPlayerCount).int, 0, MaxPlayers)

proc restoreStep*(): bool =
  ## Restore one actor per call during native hot reload.
  if importQueue.len > 0:
    let value = importQueue[0]
    if value.name == "" or value.memory.isNil or value.memory.kind != JObject:
      raise newException(ValueError, "invalid bot checkpoint")
    let folk = Folk(name: value.name, entityId: value.entityId, memory: value.memory.copy(),
      memoryDirty: true, policyOverride: value.override, lastHealth: 20.0'f32,
      pending: value.pending.filterIt(it.startsWith("agent:")),
      events: value.events.filterIt(it.kind != ekAgentReply or it.key.startsWith("agent:")),
      remoteLease: value.remoteLease)
    if loadActiveTask(folk.name) != "":
      folk.pendingResume = true
      folk.lastSavedTask = loadActiveTask(folk.name)
    elif folk.memory.hasKey("active_task") and folk.memory["active_task"].kind == JObject:
      folk.pendingResume = true
      folk.lastSavedTask = $folk.memory["active_task"]
    for key, event in value.agentChats:
      if key.startsWith("agent:"): folk.agentChats[key] = event
    if world != nil:
      for i in 0 ..< clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks):
        if world.read[:int32](folkSlot(i) + FolkEntityId) == folk.entityId:
          folk.slot = folkSlot(i)
    folk.rebuild()
    if folk.L == nil: raise newException(ValueError, value.name & ": " & folk.lastError)
    folkByName[value.name] = folk
    importQueue.delete(0)
    return false
  true

# --- Unified Remote Control (100% parity with local companions) ------------

proc remoteControl*(name, lease, op, id, payload: string): string =
  ## Handle authenticated RemoteBots HTTP operations directly on the unified Nim bot engine.
  let folk = folkByName.getOrDefault(name)
  if op == "suspend":
    if folk != nil and folk.remoteLease == lease: folk.remoteLease = ""
    return """{"ok":true}"""
  if folk == nil:
    return """{"ok":false,"error":"bot offline"}"""
  case op
  of "enable":
    folk.memory["__remote"] = %true
    folk.memoryDirty = true
    folk.saveMemory()
    folk.remoteLease = lease
    return """{"ok":true}"""
  of "status":
    var queuedArr = newJArray()
    for row in listQueuedTasks(name):
      queuedArr.add %*{"id": row.id, "summary": row.summary, "payload": row.payload}
    var jobsArr = newJArray()
    for job in listActiveAsyncJobs(name):
      jobsArr.add %*{
        "id": job.id, "kind": job.kind, "output": job.outputItem,
        "loaded": job.loadedCount, "collected": job.collectedCount,
        "x": job.x, "y": job.y, "z": job.z
      }
    var playersArr = newJArray()
    for p in folk.lastView.players:
      playersArr.add %*{"id": p.id, "name": p.name, "x": p.x, "y": p.y, "z": p.z}
    return $(%*{
      "ok": true,
      "task": $folk.task.kind,
      "active": folk.task.kind != tkNone and not folk.task.finished,
      "status": folk.task.status,
      "message": folk.task.message,
      "error": folk.lastError,
      "queued": queuedArr,
      "jobs": jobsArr,
      "players": playersArr
    })
  of "action":
    let (ok, msg) = dispatchActionJson(folk.task, folk.lastView, payload, id)
    return $(%*{"ok": ok, "message": msg, "task": $folk.task.kind, "status": folk.task.status})
  of "queue":
    var summary = payload
    try:
      let doc = parseJson(payload)
      if doc{"summary"} != nil and doc["summary"].kind == JString and doc["summary"].getStr() != "":
        summary = doc["summary"].getStr()
      elif doc{"action"} != nil and doc["action"].kind == JString:
        summary = doc["action"].getStr()
    except CatchableError:
      return """{"ok":false,"error":"queue payload must be valid JSON"}"""
    let qid = enqueueTask(name, summary, payload)
    return $(%*{"ok": qid > 0, "id": qid, "summary": summary, "queued": listQueuedTasks(name).len})
  of "cancel":
    clearTask(folk.task)
    folk.hasSuspendedTask = false
    clearActiveTask(name)
    clearQueuedTasks(name)
    cancelAsyncJobs(name)
    folks.setStatus(name, "idle")
    return """{"ok":true,"message":"Stopped active task and cleared queue."}"""
  of "say":
    if ownership.owned(name):
      return """{"ok":false,"error":"cannot send remote speech for a player-owned bot"}"""
    var text = payload
    var recipient = id
    if payload.strip().startsWith("{"):
      try:
        let doc = parseJson(payload)
        text = doc{"text"}.getStr()
        if doc{"recipient"} != nil and doc["recipient"].kind == JString:
          recipient = doc["recipient"].getStr()
      except CatchableError:
        return """{"ok":false,"error":"invalid say payload"}"""
    text = text.strip()
    if text == "" or text.len > 4096:
      return """{"ok":false,"error":"message text must be 1..4096 bytes"}"""
    if recipient != "" and not ownership.validUuid(recipient):
      return """{"ok":false,"error":"recipient must be a valid player UUID or empty"}"""
    folks.say(name, text, recipient)
    return $(%*{"ok": true, "recipient": recipient})
  of "memory":
    if payload.strip() == "":
      return $(%*{"ok": true, "memory": folk.memory})
    try:
      let doc = parseJson(payload)
      if doc.hasKey("delete") and doc["delete"].kind == JString:
        let k = doc["delete"].getStr()
        if not k.startsWith("__"):
          folk.memory.delete(k)
          folk.memoryDirty = true
          folk.saveMemory()
      elif doc.hasKey("key") and doc["key"].kind == JString:
        let k = doc["key"].getStr()
        if k == "" or k.startsWith("__"):
          return """{"ok":false,"error":"reserved or empty memory key"}"""
        folk.memory[k] = if doc.hasKey("value"): doc["value"] else: newJNull()
        folk.memoryDirty = true
        folk.saveMemory()
      else:
        return """{"ok":false,"error":"memory update requires 'key' or 'delete'"}"""
      return $(%*{"ok": true, "memory": folk.memory})
    except CatchableError as e:
      return $(%*{"ok": false, "error": e.msg})
  else:
    return $(%*{"ok": false, "error": "unknown remote op: " & op})

# --- Per-tick execution ----------------------------------------------------

proc callGlobal(folk: Folk, fn: string, nargs: int): bool =
  ## Invoke a Lua global function on top of the stack and record any error.
  let err = folk.L.call(nargs)
  if err != "":
    folk.fail(fn & ": " & err)
    return false
  true

proc prepare(L: PState, fn: string): bool =
  ## Push global Lua function `fn` if present.
  if L.getglobal(fn.cstring) != TFUNCTION:
    L.pop()
    return false
  true

proc suspendCurrentTask(folk: Folk, reason: string) =
  ## Save the active non-combat task cleanly so combat, fire escape, or salvage can interrupt and resume it.
  if folk.task.kind == tkNone or folk.task.finished or folk.hasSuspendedTask:
    return
  folk.suspendedTask = folk.task
  folk.suspendedTask.waitingQueryId = 0
  folk.suspendedTask.waitingQueryKind = ""
  folk.suspendedTask.nav.waitingPath = false
  folk.hasSuspendedTask = true
  folk.suspendedAtTick = tickNow
  log(folk.name & ": suspending " & $folk.suspendedTask.kind & " " & reason)

proc prepareResumedTask(task: var BotTask, elapsedTicks: int64) =
  ## Restore a suspended task cleanly after combat, fire escape, or loot salvage:
  ## extend deadlineTick by the true elapsed interruption plus return buffer, clear stale nav/async flags,
  ## and snap any in-place interaction phase back to walking/re-checking its target without losing progress.
  task.waitingQueryId = 0
  task.waitingQueryKind = ""
  let ext = max(0'i64, elapsedTicks) + 240'i64
  if task.deadlineTick < int64.high - ext:
    task.deadlineTick += ext
  task.nav.waitingPath = false
  task.nav.waypoints.setLen(0)
  task.nav.waypointIdx = 0
  task.nav.stuckTicks = 0
  task.nav.repathAt = 0
  task.nav.failed = false
  task.chopTicks = 0

  case task.kind
  of tkSalvageDrops:
    task.pickupTicks = min(task.pickupTicks, 20)
    task.nav = NavState()
    task.clearCells.setLen(0)

  of tkMineResource, tkDwarvenHall:
    task.nav = NavState()
    if task.kind == tkMineResource:
      task.skippedTrees.setLen(0)
      if task.minePhase in [mnWalk, mnMine, mnInspect, mnPickup]:
        task.minePhase = mnScan
      elif task.minePhase == mnShaftDig:
        task.minePhase = mnShaftCheck

  of tkBuild:
    task.pickupTicks = 0
    if task.buildPhase == bsPlaceBlock:
      task.buildPhase = bsPlaceWalk
      if task.placeIdx >= 0 and task.placeIdx < task.blueprint.cells.len:
        let c = task.blueprint.cells[task.placeIdx]
        task.nav = initNav((task.origin.x + c.dx).float64 + 0.5, (task.origin.y + c.dy).float64,
          (task.origin.z + c.dz).float64 + 0.5, 3.6)
    elif task.buildPhase == bsClearMine:
      task.buildPhase = bsClearWalk
      if task.clearIdx >= 0 and task.clearIdx < task.clearCells.len:
        let p = task.clearCells[task.clearIdx]
        task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.6)
    elif task.buildPhase == bsWithdraw:
      task.buildPhase = bsWalkChest
    elif task.buildPhase == bsCraftMissing and task.tablePos.isSome:
      task.buildPhase = bsWalkTable

  of tkBuildRoad, tkTidyBase:
    task.pickupTicks = 0
    if task.roadPhase in [rdWalkCell, rdInspectCol, rdPlaceDirt, rdTillGround, rdPlantSeed, rdFlattenPath, rdPlaceCobble, rdPlaceTorch]:
      task.roadPhase = rdWalkCell
      if task.roadIdx >= 0 and task.roadIdx < task.roadCells.len:
        let p = task.roadCells[task.roadIdx]
        let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
        task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.4)
    elif task.roadPhase in [rdWalkCenter, rdDigCenter, rdCutBasin, rdBedSupport, rdPourWater]:
      let c = task.roadCenter
      task.roadPhase = rdWalkCenter
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
    elif task.roadPhase in [rdWalkWater, rdScoopWater]:
      task.roadPhase = rdFindWater
    elif task.roadPhase in [rdWalkGrass, rdBreakGrass]:
      task.roadPhase = rdScanGrass
    elif task.roadPhase in [rdFarmTorchWalk, rdFarmTorchPlace]:
      if task.farmTorchIdx >= 0 and task.farmTorchIdx < task.farmTorchCells.len:
        let tp = task.farmTorchCells[task.farmTorchIdx]
        task.roadPhase = rdFarmTorchWalk
        task.nav = initNav(tp.x.float64 + 0.5, (tp.y + 1).float64, tp.z.float64 + 0.5, 3.2)
    elif task.roadPhase == rdWithdraw:
      task.roadPhase = rdWalkChest
    elif task.roadPhase == rdTidyFill:
      task.roadPhase = rdTidySupport

  of tkFishing:
    # Swapping to sword/shield in combat retracts vanilla FishingHook; walk back to shore and recast cleanly.
    task.fishCastActive = false
    task.pickupTicks = 0
    if task.fishPhase in [fiCast, fiWaitBite, fiReel, fiSweepDrops]:
      if task.fishShorePos != (0, 0, 0):
        task.fishPhase = fiWalkShore
        task.nav = initNav(task.fishShorePos.x.float64 + 0.5, task.fishShorePos.y.float64,
          task.fishShorePos.z.float64 + 0.5, 1.2)
      else:
        task.fishPhase = fiFindWater

  of tkSailBoat:
    # After dismounting a boat to fight a water/shoreline ambush, find & re-board the waiting boat or finish walking to shore.
    task.boatStallTicks = 0
    task.boatSailTicks = 0
    task.placeRetries = 0
    if task.boatPhase in [btSail, btDismount, btBoardBoat]:
      task.boatPhase = btFindBoat
    elif task.boatPhase == btWithdraw:
      task.boatPhase = btWalkChest
    elif task.fishPhase == fiWithdraw:
      task.fishPhase = fiWalkChest
    elif task.fishPhase == fiCraftRod and task.tablePos.isSome:
      task.fishPhase = fiWalkTable
    elif task.fishPhase == fiDepositOut:
      task.fishPhase = fiWalkChestOut

  of tkHarvestTrees:
    task.pickupTicks = 0
    task.skippedTrees.setLen(0)
    if task.forestPhase in [fsWalk, fsChop, fsPickup, fsReplant]:
      task.forestPhase = fsScan
    elif task.forestPhase == fsDeposit:
      task.forestPhase = fsWalkChest

  of tkTendCrops:
    task.pickupTicks = 0
    if task.farmPhase in [fmWalk, fmInspect, fmHarvest, fmPickup, fmReplant]:
      task.farmPhase = fmScan
    elif task.farmPhase == fmDepositOut:
      task.farmPhase = fmWalkChestOut

  of tkSmelt:
    if task.smeltPhase in [smInspectFurnace, smClearOutput, smLoadInput, smLoadFuel, smCollect]:
      if task.furnacePos.isSome:
        let fp = task.furnacePos.get()
        task.smeltPhase = smWalkFurnace
        task.nav = initNav(fp.x.float64 + 0.5, fp.y.float64, fp.z.float64 + 0.5, 3.2)
      else:
        task.smeltPhase = smFindFurnace
    elif task.smeltPhase == smWithdraw:
      task.smeltPhase = smWalkChest
    elif task.smeltPhase == smDepositOut:
      task.smeltPhase = smWalkChestOut

  of tkCraft:
    if task.craftPhase == cfWithdraw:
      task.craftPhase = cfWalkChest
    elif task.craftPhase == cfCraft and task.tablePos.isSome:
      task.craftPhase = cfWalkTable
    elif task.craftPhase == cfDepositOut:
      task.craftPhase = cfWalkChestOut
    elif task.craftPhase == cfDrop:
      task.craftPhase = cfWalkPlayer

  of tkTendLivestock:
    task.pickupTicks = 0
    if task.livestockPhase in [lvWalkAnimal, lvInteractAnimal, lvPickupDrops]:
      task.livestockPhase = lvScan
    elif task.livestockPhase == lvWithdraw:
      task.livestockPhase = lvWalkChest
    elif task.livestockPhase == lvDepositOut:
      task.livestockPhase = lvWalkChestOut

  of tkBaseUpkeep:
    if task.upkeepPhase == ukTakeDropoff:
      task.upkeepPhase = ukWalkDropoff
    elif task.upkeepPhase == ukDepositSort:
      task.upkeepPhase = ukWalkSortChest
    elif task.upkeepPhase == ukWithdrawSign:
      task.upkeepPhase = ukWalkWithdrawSign
    elif task.upkeepPhase in [ukPlaceSign, ukWriteSign]:
      task.upkeepPhase = ukWalkLabel
    elif task.upkeepPhase == ukCraftSign:
      task.upkeepPhase = ukWalkTable

  else:
    task.pickupTicks = 0

proc runFolk(folk: Folk, playerCount: int) =
  ## Step the actor's Nim task engine and thin Lua reflexive policy for one tick.
  let L = folk.L
  folk.lastView = readActorView(world, folk.slot, playerCount, tickNow, folk.name, folk.entityId, blockNames, itemNames, playerNames)
  let liveFolkCount = clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks)
  let myPartyLeader =
    if folk.task.kind == tkParty: folk.task.partyLeader
    elif folk.hasSuspendedTask and folk.suspendedTask.kind == tkParty: folk.suspendedTask.partyLeader
    else: ""
  for fi in 0 ..< liveFolkCount:
    let fSlot = folkSlot(fi)
    let fId = world.read[:int32](fSlot + FolkEntityId)
    if fId == folk.entityId: continue
    for other in folkByName.values:
      if other.entityId == fId:
        let otherPartyLeader =
          if other.task.kind == tkParty: other.task.partyLeader
          elif other.hasSuspendedTask and other.suspendedTask.kind == tkParty: other.suspendedTask.partyLeader
          else: ""
        let sameParty = myPartyLeader != "" and otherPartyLeader.cmpIgnoreCase(myPartyLeader) == 0
        folk.lastView.companions.add PlayerInfo(
          id: fId,
          name: other.name,
          x: world.read[:float64](fSlot + FolkPosX),
          y: world.read[:float64](fSlot + FolkPosY),
          z: world.read[:float64](fSlot + FolkPosZ),
          inSameParty: sameParty
        )
        break
  folk.observeBase()
  # Never use old plant positions after another player could have edited them.
  if playerCount > 0 or folk.lastView.nonOverworld:
    folk.watchedWheat.setLen(0)
    folk.task.priorWheat.setLen(0)
    folk.suspendedTask.priorWheat.setLen(0)
  let tookDamageNow = folk.lastView.health < folk.lastHealth and folk.lastHealth > 0
  # Fast 20 Hz fire/lava reflex: suspend current task cleanly to flee lava/fire and extinguish.
  if folk.task.kind notin [tkExtinguish, tkCombat, tkDeathRecovery, tkNetherScout, tkVisitNether] and
      not folk.memory{"__remote"}.getBool():
    let v = folk.lastView
    if v.inLava or v.inFire:
      suspendCurrentTask(folk, "to escape fire/lava")
      startExtinguish(folk.task, v)
  # Fast 20 Hz hostile-mob reflex: interrupt any active task cleanly (saving it to resume after combat)
  # when a creeper approaches/swells or any attackable hostile closes in.
  if folk.task.kind notin [tkCombat, tkDeathRecovery, tkHuntMobs, tkExtinguish] and not folk.memory{"__remote"}.getBool():
    let v = folk.lastView
    let cooled = tickNow - folk.lastCombatEndTick >= 20
    let creeperUrgent =
      (v.threatCreeperSwelling and v.threatDist <= 12.0'f32) or
      (v.threatCreeper and v.threatDist <= 10.0'f32 and cooled)
    let urgentThreat =
      if folk.task.kind == tkParty: creeperUrgent
      else:
        creeperUrgent or
        (v.threatPresent and v.threatDist <= (if folk.task.kind == tkSailBoat: 10.0'f32 else: 6.5'f32) and cooled) or
        (tookDamageNow and v.threatPresent and v.threatDist <= 14.0'f32)
    if urgentThreat:
      suspendCurrentTask(folk, "to handle hostile threat")
      startCombat(folk.task, v)
  if folk.pendingResume:
    folk.pendingResume = false
    if folk.task.kind == tkNone:
      var savedNode: JsonNode = nil
      let rawSql = loadActiveTask(folk.name)
      if rawSql != "":
        try: savedNode = parseJson(rawSql)
        except CatchableError: discard
      elif folk.memory != nil and folk.memory.kind == JObject and folk.memory.hasKey("active_task"):
        savedNode = folk.memory["active_task"]
      if savedNode != nil and resumeTask(folk.task, folk.lastView, savedNode):
        log(folk.name & ": resumed task " & $folk.task.kind & " (" & folk.task.status & ") after restart")
      else:
        clearActiveTask(folk.name)
        if folk.memory != nil and folk.memory.kind == JObject and folk.memory.hasKey("active_task"):
          folk.memory.delete("active_task")
          folk.memoryDirty = true
        folk.lastSavedTask = ""
  # Pop the next FIFO queued task from SQLite when idle, before checking background watches.
  if folk.task.kind == tkNone and not folk.memory{"__remote"}.getBool():
    let nextQ = popQueuedTask(folk.name)
    if nextQ.isSome:
      let q = nextQ.get()
      let (ok, msg) = dispatchActionJson(folk.task, folk.lastView, q.payload, "")
      if ok:
        log(folk.name & ": starting queued task (" & q.summary & "): " & msg)
  # Poll due background async jobs (burning furnaces, crop watches) when idle.
  if folk.task.kind == tkNone and tickNow mod 20 == 0 and not folk.memory{"__remote"}.getBool():
    let dueOpt = dueAsyncJob(folk.name, getTime().toUnix())
    if dueOpt.isSome:
      let job = dueOpt.get()
      if job.kind == "furnace_smelt":
        startCollectFurnace(folk.task, folk.lastView, job)
      elif job.kind == "crop_tend":
        # Reserve the next window even when no marked plot is visible or
        # a safety check stops the pass before normal completion.
        job.nextCheckAt = getTime().toUnix() + 300
        updateAsyncJob(job)
        startFarming(folk.task, folk.lastView, job.recipient, silent = true)
  folk.action = Action(
    yaw: folk.lastView.yaw,
    pitch: folk.lastView.pitch,
    selectSlot: -1, swapFrom: -1)

  # 1. Step active Nim survival task directly (fast, zero Lua marshalling).
  var taskQuery: Option[BotQueryReq]
  var taskDoneNow = false
  if folk.task.kind != tkNone and not folk.task.finished:
    var input = neutralInput(folk.lastView.yaw, folk.lastView.pitch)
    timed(1):
      folk.loadMinePlan()
      if folk.task.kind == tkTendCrops and folk.task.farmPhase == fmScan and
          folk.task.farmBed == some(folk.watchedCenter) and folk.watchedWheat.len > 0:
        folk.task.priorWheat = move(folk.watchedWheat)
      stepTask(folk.task, folk.lastView, input, taskQuery, itemIds)
      folk.saveMinePlan()
    applyActorInput(folk.action, input)
    if taskQuery.isSome:
      let q = taskQuery.get()
      let qid = enqueueBotQuery(folk.name, q.kind, q.payload, q.radius)
      if qid > 0:
        folk.task.waitingQueryId = qid
        folk.task.waitingQueryKind = q.kind
    folks.setStatus(folk.name, folk.task.status)
  if folk.task.kind != tkNone and folk.task.finished:
    taskDoneNow = true
    if folk.task.kind in {tkTendCrops, tkBuildRoad} and folk.task.farmBed.isSome and
        not folk.lastView.nonOverworld:
      folk.watchedCenter = folk.task.farmBed.get
      folk.hasWatchedCenter = true
      folk.saveFarmBed(folk.watchedCenter)
      if folk.task.kind == tkTendCrops and playerCount == 0:
        folk.watchedWheat = move(folk.task.priorWheat)
        let c = folk.watchedCenter
        for x in c.x-4..c.x+4:
          for z in c.z-4..c.z+4:
            let p: BlockPos = (x,c.y,z)
            if folk.task.farmSurveyBlocks.getOrDefault(p) == "wheat" and
                folk.task.farmSurveyBlocks.getOrDefault((x,c.y-1,z)) == "farmland" and
                p notin folk.watchedWheat:
              folk.watchedWheat.add p

  if L == nil:
    if taskDoneNow and folk.task.message != "" and not folk.memory{"__remote"}.getBool():
      folks.say(folk.name, folk.task.message, folk.task.replyRecipient)
      clearTask(folk.task)
    folk.syncTaskMemory()
    return

  cur = folk
  L.budget()
  defer:
    L.budget(0)
    L.settop(0)
    cur = nil
    folk.inChat = false

  timed(2):
    pushWorld(L, playerCount, tickNow)

  # 2. Fire Lua event callbacks (chat, replies, queries, damage, task completion).
  var events: seq[Event]
  withLock eventLock: swap(events, folk.events)
  let t0 = getMonoTime()
  if folk.lastView.health < folk.lastHealth and folk.lastHealth > 0 and L.prepare("on_damage"):
    L.pushnumber(folk.lastHealth - folk.lastView.health)
    discard folk.callGlobal("on_damage", 1)
  folk.lastHealth = folk.lastView.health

  if taskDoneNow:
    let doneMsg = folk.task.message
    let doneOk = folk.task.ok
    let doneKind = $folk.task.kind
    let doneRecip = folk.task.replyRecipient
    if folk.task.kind == tkCombat:
      folk.lastCombatEndTick = tickNow
    if folk.task.kind in [tkCombat, tkExtinguish, tkSalvageDrops] and folk.hasSuspendedTask:
      let wasExtinguish = folk.task.kind == tkExtinguish
      let elapsed = max(0'i64, tickNow - folk.suspendedAtTick)
      folk.task = folk.suspendedTask
      folk.hasSuspendedTask = false
      prepareResumedTask(folk.task, elapsed)
      if wasExtinguish and folk.task.kind == tkMineResource:
        transitionToSurfaceReturn(folk.task, folk.lastView, "retreating along the mine after lava")
      folks.setStatus(folk.name, folk.task.status)
      log(folk.name & ": resumed " & $folk.task.kind & " after " & $elapsed & " ticks (" & doneMsg & ")")
    else:
      clearTask(folk.task)
      folks.setStatus(folk.name, "idle")
      if L.prepare("on_task_done"):
        L.pushstring(doneKind)
        L.pushbool(doneOk)
        L.pushstring(doneMsg)
        discard folk.callGlobal("on_task_done", 3)
      elif doneMsg != "" and not folk.memory{"__remote"}.getBool():
        folks.say(folk.name, doneMsg, doneRecip)

  for e in events:
    case e.kind
    of ekChat:
      if L.prepare("on_chat"):
        folk.activeChat = e
        folk.inChat = true
        L.pushinteger(e.senderId)
        L.pushstring(e.sender)
        L.pushstring(e.text)
        L.pushstring(e.key)
        L.pushstring(e.recipient)
        L.pushstring(e.actor)
        discard folk.callGlobal("on_chat", 6)
        folk.inChat = false
    of ekAgentReply:
      if folk.agentChats.hasKey(e.key):
        folk.activeChat = folk.agentChats[e.key]
        folk.inChat = true
        folk.agentEvidence = e.agentEvidence
        folk.agentQueuedAt = e.agentQueuedAt
      if L.prepare("on_agent_reply"):
        L.pushstring(e.key)
        let reply = e.reply.replyValue()
        if reply.isSome:
          let value = reply.get()
          L.createtable(0, 2)
          if value.action.isSome:
            L.pushstring(value.action.get())
            L.setfield(-2, "action")
          if value.text.isSome:
            L.pushstring(value.text.get())
            L.setfield(-2, "text")
        else:
          L.pushnil()
        discard folk.callGlobal("on_agent_reply", 2)
      folk.inChat = false
      folk.agentEvidence.entries.setLen(0)
      folk.agentChats.del(e.key)
    of ekQuery:
      if L.prepare("on_query"):
        L.pushinteger(e.queryId)
        L.pushWorldReply(e.queryResult)
        discard folk.callGlobal("on_query", 2)
    of ekGoal:
      if L.prepare("on_goal"):
        L.pushstring(e.key)
        L.pushstring(e.choice)
        if e.arguments.isSome: L.pushActionArguments(e.arguments.get())
        else: L.pushnil()
        discard folk.callGlobal("on_goal", 3)

  for request in move(folk.actionCalls):
    if request.generation != generation or getMonoTime().ticks >= request.deadline: continue
    let action = request.action.get()
    if request.turnKey notin folk.pending or not folk.agentChats.hasKey(request.turnKey):
      chattools.respond(request, ActionReceipt(error: some("the original request is no longer pending")))
      continue
    folk.activeChat = folk.agentChats[request.turnKey]
    folk.inChat = true
    folk.handlingAction = true
    folk.actionMessages.setLen(0)
    var ok = false
    if action.choice == "set_lua_policy" and action.arguments.code.isSome:
      let err = setPolicy(folk.name, action.arguments.code.get())
      ok = err == ""
      if ok: folk.actionMessages.add "Updated my Lua policy."
      else: folk.actionMessages.add "Could not load that Lua policy: " & err
    elif action.choice == "run_lua" and action.arguments.code.isSome:
      let res = folk.L.eval(action.arguments.code.get())
      ok = not res.startsWith("error:")
      if ok:
        if res.len > 0: folk.actionMessages.add res
      else:
        log(folk.name & ": run_lua failed: " & res)
    elif L.prepare("on_agent_action"):
      L.pushstring(request.turnKey)
      L.pushstring(action.choice)
      L.pushActionArguments(action.arguments)
      ok = folk.callGlobal("on_agent_action", 3)
    folk.handlingAction = false
    folk.inChat = false
    var receipt = ActionReceipt(ok: ok, policy_reply: some(folk.actionMessages.join(" ")))
    if not ok and folk.actionMessages.len == 0:
      receipt.error = some("could not run that action; check available actions or bot.* helpers")
    chattools.respond(request, receipt)
    folk.actionMessages.setLen(0)
  profile[3] += (getMonoTime() - t0).inNanoseconds

  # 3. Run thin Lua reflexive update() hook (may read or override controls).
  let t1 = getMonoTime()
  if L.prepare("update"):
    let ok = folk.callGlobal("update", 0)
    if not ok:
      folk.action = Action(yaw: folk.action.yaw, pitch: folk.action.pitch, selectSlot: -1, swapFrom: -1)
  profile[4] += (getMonoTime() - t1).inNanoseconds
  if L.gettop() != 0:
    folk.fail("Lua stack left unbalanced (" & $L.gettop() & ")")
    L.settop(0)
  folk.syncTaskMemory()
  cur = nil

proc memorySnapshot*(folkName: string): JsonNode =
  ## Copy an actor's memory document for Autopilot UI display.
  if folkName in folkByName: folkByName[folkName].memory.copy()
  else: newJObject()

proc flushMemory*(folkName: string) =
  ## Queue dirty actor memory for host persistence.
  if folkName in folkByName: folkByName[folkName].saveMemory()

proc evalLua*(folkName, code: string): string =
  ## Evaluate a Lua snippet against an actor's live snapshot.
  if folkName notin folkByName: return "error: no folk named " & folkName
  let folk = folkByName[folkName]
  if folk.L == nil: return "error: " & folk.name & " has no working Lua state: " & folk.lastError
  if world == nil or folk.slot == 0: return "error: no snapshot yet"
  cur = folk
  folk.L.budget()
  try:
    pushWorld(folk.L, lastPlayerCount, tickNow)
    result = folk.L.eval(code, toEvalJsonString)
  except CatchableError as e:
    result = "error: " & e.msg
  finally:
    folk.L.budget(0)
    folk.L.settop(0)
    cur = nil

proc tick*(worldBuf, actions: Buffer) =
  ## Advance every active actor once per server/client tick and write its action frame.
  world = worldBuf
  tickNow = world.read[:int64](HeaderTick)
  inc snapshotSerial
  timed(0):
    for turn in folks.pollStorageTurns(): deliverAgentTurn(turn)
  memories.poll()
  inc profileTicks
  if profileTicks >= ProfileEveryTicks:
    var line = "profile per tick:"
    for i, name in ProfileNames:
      line.add " " & name & " " & formatFloat(profile[i].float / profileTicks.float / 1000, ffDecimal, 1) & "us"
      profile[i] = 0
    log(line)
    profileTicks = 0
  inc ticksSinceSave
  if ticksSinceSave >= SaveMemoryEveryTicks:
    ticksSinceSave = 0
    for folk in folkByName.values: folk.saveMemory()

  let
    folkCount = clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks)
    playerCount = clamp(world.read[:int32](HeaderPlayerCount).int, 0, MaxPlayers)
  lastPlayerCount = playerCount
  for i in 0 ..< folkCount:
    let
      slot = folkSlot(i)
      id = world.read[:int32](slot + FolkEntityId)
    var action = Action(
      yaw: world.read[:float32](slot + FolkYaw),
      pitch: world.read[:float32](slot + FolkPitch),
      selectSlot: -1, swapFrom: -1)
    for folk in folkByName.values:
      if folk.entityId == id:
        folk.slot = slot
        folk.snapshotAt = snapshotSerial
        try:
          folk.runFolk(playerCount)
        except CatchableError as e:
          folk.fail(e.msg)
          folk.action = action
        folk.guardExcavation()
        action = folk.action
        break
    writeAction(actions, i, action)
  processChatTools()
