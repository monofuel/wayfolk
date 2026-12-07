## Runs each folk's Lua policy once per server tick against the shared
## buffers. Lua can read the snapshot and set the folk's inputs, nothing else.

import
  std/[base64, hashes, json, locks, math, monotimes, options, os, sequtils, sets, strutils, tables, times],
  jsony,
  agent_reply, bridge, chattools, game_actions, game_skills_lua, lua53, lua_fields, memories, navigation,
  ownership, policy_state, remote_lua_wire, remote_wire, remoteplan,
  policy/[actor_actions, actors, building_history, conversation_api, game_view, logging, lua_memory, memory_store,
    observation_dispatch, query_answer_lua, world_queries]
from folks import nil

export QueryReq, name, devInspect, devInspectCancel, devInspectResult, devSignals, generation, heard, heardPrivate,
  log, pendingLogs, pendingQueries, queryResult, setNames, takeLog, takeQuery

const
  SaveMemoryEveryTicks = 100
  DefaultFiles: LuaBundle = [
    lfLib: staticRead("lua/lib.lua"),
    lfSkills: staticRead("lua/skills.lua"),
    lfBuild: staticRead("lua/build.lua"),
    lfPolicy: staticRead("lua/policy.lua")
  ]
  StorageModules = [
    ("storage_consolidation.lua", staticRead("lua/storage_consolidation.lua")),
    ("storage_turns.lua", staticRead("lua/storage_turns.lua"))
  ]
  CaneModule = ("cane_planting.lua", staticRead("lua/cane_planting.lua"))
  FarmExpansionModule = ("farm_expansion.lua", staticRead("lua/farm_expansion.lua"))
  PortalModule = ("portal_construction.lua", staticRead("lua/portal_construction.lua"))
  PortalTravelModule = ("portal_travel.lua", staticRead("lua/portal_travel.lua"))
  RequestCraftingModule = ("request_crafting.lua", staticRead("lua/request_crafting.lua"))
  WoodRequestModule = ("wood_request.lua", staticRead("lua/wood_request.lua"))
  PickupModule = ("pickup.lua", staticRead("lua/pickup.lua"))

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
const
  ProfileEveryTicks = 1200
  ProfileNames = ["poll", "reload", "snapshot", "events", "update"]

template timed(phase: int, body: untyped) =
  let t0 = getMonoTime()
  body
  profile[phase] += (getMonoTime() - t0).inNanoseconds

initLock(eventLock)

# --- Lua <-> JSON (memory) --------------------------------------------------

proc loadMemory(folk: Folk) =
  ## Prefer the latest in-session state while its durable write may be in flight.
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
  ## Queue an immutable copy of modified memory for the host writer.
  if luaDir == "" or not folk.memoryDirty: return
  writes.add memoryWrite(luaDir, folk.name, folk.memory)
  folk.memoryDirty = false

proc pendingWrites*(): int =
  ## Count the host writes waiting to be sent.
  writes.len

proc takeWrite*(): string =
  ## Serialize and remove the next queued host write, or return an empty string.
  if writes.len > 0:
    result = memoryWriteWire(writes[0])
    writes.delete(0)
    if writes.len == 0: writes = @[]

# --- Lua API ---------------------------------------------------------------

proc luaLog(L: PState): cint {.cdecl.} =
  ## Queue a bounded Lua diagnostic for the host logger.
  if L.toString(1).len > 4096: raise newException(ValueError, "log message exceeds size limit")
  try:
    log(cur.name & ": " & L.toString(1))
  except CatchableError:
    discard

proc luaStatus(L: PState): cint {.cdecl.} =
  ## Publish the actor's latest activity for conversations and the host.
  if L.toString(1).len > 2048: raise newException(ValueError, "status exceeds size limit")
  ## status(text): what the folk is doing, shown to its chat brain.
  try:
    folks.setStatus(cur.name, L.toString(1))
  except CatchableError:
    discard

proc luaWallClock(L: PState): cint {.cdecl.} =
  ## wallClock() -> Unix seconds. Unlike `tick`, it does not restart with
  ## the server, so persisted ages stay meaningful across restarts.
  L.pushinteger(getTime().toUnix)
  1

proc routeCell(L: PState, index: cint): RouteCell =
  ## Read a coordinate triple without retaining Lua handles.
  discard L.geti(index, 1)
  result.x = clamp(L.toInt(-1), -30_000_000'i64, 30_000_000'i64).int
  L.pop()
  discard L.geti(index, 2)
  result.y = clamp(L.toInt(-1), -30_000_000'i64, 30_000_000'i64).int
  L.pop()
  discard L.geti(index, 3)
  result.z = clamp(L.toInt(-1), -30_000_000'i64, 30_000_000'i64).int
  L.pop()

proc luaPlanRoute(L: PState): cint {.cdecl.} =
  ## Plan a bounded surveyed route with optional starting pillar blocks.
  let top = L.gettop()
  try:
    if L.kind(1) != TTABLE or L.kind(2) != TTABLE or L.kind(3) != TTABLE:
      L.pushnil()
      return 1
    var terrain: Terrain
    if L.geti(1, 1) != TTABLE:
      L.pop()
      L.pushnil()
      return 1
    terrain.low = L.routeCell(L.gettop())
    L.pop()
    if L.geti(1, 2) != TTABLE:
      L.pop()
      L.pushnil()
      return 1
    terrain.high = L.routeCell(L.gettop())
    L.pop()
    let size: RouteCell = (terrain.high.x - terrain.low.x + 1,
      terrain.high.y - terrain.low.y + 1, terrain.high.z - terrain.low.z + 1)
    if size.x notin 1 .. 32 or size.y notin 1 .. 16 or size.z notin 1 .. 32:
      L.pushnil()
      return 1
    for i in 1 .. size.x * size.y * size.z:
      if L.geti(2, i) != TTABLE:
        L.pop()
        break
      let index = L.gettop()
      discard L.getfield(index, "x")
      let x = L.toInt(-1).int
      L.pop()
      discard L.getfield(index, "y")
      let y = L.toInt(-1).int
      L.pop()
      discard L.getfield(index, "z")
      let z = L.toInt(-1).int
      L.pop()
      discard L.getfield(index, "block")
      terrain.blocks[(x, y, z)] = L.toString(-1)
      L.pop()
      discard L.getfield(index, "preferred")
      if L.toBool(-1): terrain.preferred[(x,y,z)] = true
      L.pop(2)
    let route = navigation.planRoute(terrain, L.routeCell(3), L.coordinateNumber(4),
      L.coordinateNumber(5), clamp(L.toNumber(6, 1), 0.15, 4), clamp(L.toInt(7).int, 0, 3))
    if route.steps.len == 0:
      L.pushnil()
      return 1
    L.createtable(0, 2)
    L.setInt("climb", route.climb)
    L.createtable(route.steps.len.cint, 0)
    for i, step in route.steps:
      L.createtable(0, 4)
      L.setInt("x", step.cell.x)
      L.setInt("y", step.cell.y)
      L.setInt("z", step.cell.z)
      L.createtable(step.clear.len.cint, 0)
      for j, cell in step.clear:
        L.createtable(3, 0)
        L.pushinteger(cell.x)
        L.seti(-2, 1)
        L.pushinteger(cell.y)
        L.seti(-2, 2)
        L.pushinteger(cell.z)
        L.seti(-2, 3)
        L.seti(-2, j + 1)
      L.setfield(-2, "clear")
      L.seti(-2, i + 1)
    L.setfield(-2, "steps")
  except CatchableError as error:
    log("route planning failed: " & error.msg)
    L.settop(top)
    L.pushnil()
  1

proc luaOwnershipAuthority(L: PState): cint {.cdecl.} =
  ## ownership.authority([actor]) -> "unowned", "owner", "delegate" or "none".
  ## Without an argument it classifies the authenticated sender of the chat
  ## event being handled; outside such an event the sender is unknown.
  let actor=if L.kind(1)==TSTRING: L.toString(1) elif cur.inChat: cur.activeChat.actor else: ""
  L.pushstring($ownership.authority(cur.name,actor))
  1

proc luaOwnershipSettled(L: PState): cint {.cdecl.} =
  ## ownership.settled() -> true when no ownership change is waiting to be saved.
  L.pushbool(ownership.quiescent())
  1

proc luaOwnershipOwner(L: PState): cint {.cdecl.} =
  ## ownership.owner() -> the owner's player name, or nil for an unowned bot.
  let record=ownership.record(cur.name)
  if record.ownerUuid=="": L.pushnil() else: L.pushstring(record.ownerName)
  1

proc luaOwnershipChange(L: PState): cint {.cdecl.} =
  ## ownership.change("grant"|"revoke", playerName) -> ok, message, targetUuid, pending.
  ## The actor is the authenticated sender of the chat event being handled,
  ## never a name or UUID supplied by Lua or the model. When `pending` is true
  ## the message is empty: the bot replies on the same route after the change
  ## is durably saved, or explains that it could not be saved.
  let action=L.toString(1)
  if action notin ["grant","revoke"]: raise newException(ValueError,"invalid ownership change")
  var change: ChangeResult
  if not cur.inChat or not ownership.validUuid(cur.activeChat.actor):
    change=ChangeResult(message:"I couldn't confirm who asked for that; please ask me again.")
  else:
    try:
      let route=ReplyRoute(origin:coChat,folk:cur.name,recipient:cur.activeChat.recipient)
      change=if action=="grant": ownership.grant(cur.name,cur.activeChat.actor,L.toString(2),route)
        else: ownership.revoke(cur.name,cur.activeChat.actor,L.toString(2),route)
      if change.ok: log(cur.name & ": ownership " & action & " by " & cur.activeChat.actor & " target=" & change.target &
        (if change.pending: " saving ticket=" & $change.ticket else: ""))
    except CatchableError as error:
      log(cur.name & ": ownership change failed: " & error.msg)
      change=ChangeResult(message:"I couldn't save that change just now.")
  L.pushbool(change.ok)
  L.pushstring(change.message)
  L.pushstring(change.target)
  L.pushbool(change.pending)
  4

proc luaResetBudget(L: PState): cint {.cdecl.} =
  ## resetBudget(co): a fresh instruction budget for a coroutine about to be
  ## resumed. Coroutines keep the hook they were created with, and its count
  ## would otherwise run down across every tick of a long task.
  let co = L.tothread(1)
  if co != nil:
    co.hookThread()

proc guardCallback(fn: CFunction) =
  ## Isolated script bindings require their own active VM; live bindings require a folk.
  if remoteSkillCallback(fn): return
  if cur == nil:
    raise newException(ValueError, "Lua callback has no folk context")
  if cur.staging and not snapshotCallback(fn) and not memoryReadCallback(fn) and fn notin [luaResetBudget, luaOwnershipAuthority, luaOwnershipOwner]:
    raise newException(ValueError, "bootstrap may only read the snapshot and memory")

callbackGuard = guardCallback

proc registerApi(L: PState) =
  ## Install the actor's Lua environment before loading its policy.
  L.registerGameSkills()
  L.registerActorActions()
  L.registerConversation()
  L.register("log", luaLog)
  L.register("status", luaStatus)
  L.register("wallClock", luaWallClock)
  L.register("resetBudget", luaResetBudget)
  L.register("planRoute", luaPlanRoute)
  L.registerBlockSnapshot()
  L.registerQueries()
  L.registerMemory()
  L.createtable(0, 4)
  L.setFn("authority", luaOwnershipAuthority)
  L.setFn("owner", luaOwnershipOwner)
  L.setFn("change", luaOwnershipChange)
  L.setFn("settled", luaOwnershipSettled)
  L.setglobal("ownership")

# --- States and files ------------------------------------------------------

proc filePath(name: string): string =
  ## Resolve a policy source filename inside the configured Lua directory.
  luaDir / name

proc newState(folk: Folk, bundle = none(LuaBundle)): (PState, string) =
  ## Prepare and compile source in the empty VM before starting the unchanged
  ## Lua execution budget.
  let L = newstate()
  if L == nil:
    return (nil, "could not allocate Lua state")
  let previous = cur
  let context = Folk(name: folk.name, entityId: folk.entityId,
    slot: folk.slot, memory: folk.memory.copy(), staging: true)
  cur = context
  defer: cur = previous
  try:
    var sources: seq[(string,string)]
    for file, fallback in DefaultFiles:
      let name = $file
      var code = fallback
      if file == lfPolicy and folk.policyOverride != "":
        code = folk.policyOverride
      elif bundle.isSome:
        code = bundle.get()[file]
      elif activeBundle.isSome:
        code = activeBundle.get()[file]
      elif luaDir != "":
        try:
          code = readFile(filePath(name))
        except IOError:
          discard
      sources.add (name,code)
      if file == lfSkills:
        # These bounded built-in chunks add capabilities without changing the
        # four-file live bundle or its existing per-chunk sandbox limits.
        sources.add StorageModules
        sources.add PortalModule
        sources.add PortalTravelModule
        sources.add RequestCraftingModule
        sources.add WoodRequestModule
        sources.add PickupModule
        sources.add FarmExpansionModule
      elif file == lfBuild:
        sources.add CaneModule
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
    # Compile in reverse so the first file's chunk ends up on top and runs first.
    for i in countdown(sources.high, 0):
      let err = L.compile(sources[i][1], sources[i][0])
      if err != "":
        raise newException(LuaError, sources[i][0] & ": " & err)
    L.budget()
    for (name,_) in sources:
      let err = L.call(0)
      if err != "":
        raise newException(LuaError, name & ": " & err)
    for name in ["update", "on_chat", "on_agent_reply", "on_goal", "on_query", "on_task_done"]:
      let kind = L.getglobal(name.cstring)
      L.pop()
      if kind != TFUNCTION and (name == "update" or kind != TNIL):
        raise newException(LuaError, name & " must be a function")
    if folk.memory{"__remote"}.getBool():
      for name in ["remoteControl", "remoteUpdate"]:
        let kind = L.getglobal(name.cstring)
        L.pop()
        if kind != TFUNCTION: raise newException(LuaError, "the remote bot needs " & name)
    if bundle.isSome and folk.memory.hasKey("__transfer"):
      if L.eval("reload_validate()")!="true":
        raise newException(LuaError,"pending container transfer validation failed")
      if folk.memory{"__transfer"}{"payload"}{"exactStack"} != nil and
          L.eval("type(jobs.exactStackTransfer)") != "function":
        raise newException(LuaError, "pending exact food transfer requires receipt-aware Lua")
    L.budget(0)
    result = (L, "")
  except CatchableError as e:
    L.close()
    result = (nil, e.msg)

proc rebuild(folk: Folk) =
  ## Replace the actor's Lua state only after the new state loads successfully.
  let (L, err) = newState(folk)
  if err != "":
    folk.fail(err)
    return
  if folk.L != nil:
    folk.L.close()
  folk.L = L
  folk.lastError = ""

proc start*(dir: string) =
  ## Writes the default Lua files into `dir`. A file is only replaced when it
  ## still matches the default written last time (recorded in `.defaults`),
  ## so edited files are never touched.
  luaDir = dir
  openLogs()
  ownership.load(if dir == "": "" else: dir.parentDir)
  if luaDir == "":
    return
  createDir(luaDir)
  let recordPath = luaDir / ".defaults"
  var record: DefaultLuaHashes
  try:
    record = fromJson(readFile(recordPath), DefaultLuaHashes)
  except CatchableError:
    discard
  for file, code in DefaultFiles:
    let name = $file
    let path = filePath(name)
    var write = not fileExists(path)
    if not write and record.files[file].isSome:
      try:
        write = $hash(readFile(path)) == record.files[file].get()
      except IOError:
        discard
    if write:
      writeFile(path, code)
      record.files[file] = some($hash(code))
  writeFile(recordPath, toJson(record))
  var bundle: LuaBundle
  for file, fallback in DefaultFiles:
    let path = filePath($file)
    bundle[file] = if fileExists(path): readFile(path) else: fallback
  activeBundle = some(bundle)

proc shutdown*() =
  ## Save dirty actor memory, dispose Lua states, and clear in-process queues.
  resetObservations()
  for folk in folkByName.values:
    folk.saveMemory()
    if folk.L != nil:
      folk.L.close()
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
  closeLogs()

proc addFolk*(name: string, entityId: int32, displayName="") =
  ## Load state under a stable key and accept the server's authoritative name view.
  let folk = Folk(name: name, entityId: entityId)
  folk.loadMemory()
  if displayName!="":
    folk.memory["display_name"]= %displayName
    folk.memoryDirty=true
  folk.rebuild()
  folkByName[name] = folk

proc removeFolk*(name: string) =
  ## Retire a controller without racing an immediate respawn against file IO.
  if name in folkByName:
    let folk = folkByName[name]
    if folk.exactQuery != 0:
      withLock eventLock:
        # A queued request is addressed by name; don't let it hit a successor.
        worldRequests.keepItIf(it.id != folk.exactQuery)
        outstanding.del(folk.exactQuery)
    folk.saveMemory()
    if luaDir!="": despawnedMemory[name]=folk.memory.copy()
    if folk.L != nil:
      folk.L.close()
    folkByName.del(name)

proc setPolicy*(name, code: string): string =
  ## Replaces a folk's policy.lua with `code` (tests). Returns the error.
  if name notin folkByName:
    return "no folk named " & name
  let folk = folkByName[name]
  let previous = folk.policyOverride
  folk.policyOverride = code
  folk.rebuild()
  if folk.lastError != "": folk.policyOverride = previous
  folk.lastError

proc playerJoined*(id: int32, name: string) =
  ## Update the name used for a player in snapshots and addressing.
  withLock eventLock:
    playerNames[id] = name

proc playerIdentity*(uuid, name: string) =
  ## Record a server-authenticated player name for ownership delegation.
  ownership.notePlayer(uuid, name)

proc ownershipWritten*(ack: string, ok: bool, error = ""): seq[Completion] =
  ## Apply a durable ownership write result on the server thread. Chat
  ## changes are answered on their original route now; command completions
  ## are returned for the host to deliver to the command source.
  if not ok: log("ownership write failed: " & error)
  for completion in ownership.complete(ack, ok, error):
    log("ownership change " & $completion.ticket & (if completion.ok: " saved" else: " not saved"))
    if completion.route.origin == coChat:
      folks.say(completion.route.folk, completion.message, completion.route.recipient)
    else: result.add completion

proc recordBuildingEdit*(folkName, actor: string, x, y, z: int32, action: string) =
  ## Record an authenticated human edit for the actor that maintains this site.
  building_history.recordBuildingEdit(folkName, actor, x, y, z, action, luaDir, despawnedMemory, writes)

proc cancelLua*() =
  ## Discard a staged candidate and close its uncommitted Lua states.
  for L in staged.values: L.close()
  staged.clear()
  candidateBundle = none(LuaBundle)

proc prepareLua*(bundle: string) =
  ## Decode a replacement bundle into the owned staging state.
  cancelLua()
  let candidate = fromJson(bundle, LuaBundle)
  for file, source in candidate:
    if source.len > 262_144:
      raise newException(ValueError, "invalid or oversized Lua bundle: " & $file)
  candidateBundle = some(candidate)

proc stageLua*(): bool =
  ## Prepare the replacement state for each actor without running gameplay.
  if candidateBundle.isNone:
    raise newException(ValueError, "no Lua bundle prepared")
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
  ## Ask running policies to reach a resumable action boundary.
  checkpointRequested = true
  for folk in folkByName.values:
    if folk.L != nil:
      folk.L.pushbool(true)
      folk.L.setglobal("reloadRequested")

proc checkpointsReady*(): bool =
  ## Confirm all current policies reached a safe reload checkpoint.
  result = true
  for folk in folkByName.values:
    if folk.waitingExact(): return false
    if folk.L != nil:
      cur = folk
      folk.L.budget()
      try:
        if folk.L.eval("reload_ready()") != "true": result = false
      finally:
        folk.L.budget(0)
        cur = nil

proc resumeReload*() =
  ## Let paused policies continue after the coordinator settles a reload.
  checkpointRequested = false
  for folk in folkByName.values:
    if folk.L != nil:
      cur = folk
      folk.L.budget()
      try:
        discard folk.L.eval("reload_abort()")
      finally:
        folk.L.budget(0)
        cur = nil

proc commitLua*() =
  ## Swap staged Lua states only when their checkpoints are ready.
  if staged.len != folkByName.len or candidateBundle.isNone or not checkpointsReady():
    raise newException(ValueError, "Lua reload has not reached a safe checkpoint")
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
    for event in folk.agentChats.values:
      folk.events.insert(event, 0)
    folk.agentChats.clear()
    folk.pending.setLen(0)
  activeBundle = candidateBundle
  candidateBundle = none(LuaBundle)
  staged.clear()
  checkpointRequested = false

proc reloadLua*(): string =
  ## Rebuilds every folk's Lua state now. Returns the errors, if any.
  result = "Lua reload requires the reload coordinator"

proc checkpoint*(): PolicySnapshot =
  ## Capture game and Lua policy state after all bots reach their checkpoints.
  if not checkpointsReady():
    raise newException(ValueError, "bots have not reached checkpoints")
  discardChatObservations()
  result = PolicySnapshot(bundle: activeBundle, blocks: blockNames, items: itemNames,
    nextQueryId: nextQueryId, directory: luaDir, writes: writes, despawnedMemory: despawnedMemory,
    publicRecipients: publicRecipients, ownership: some(ownership.exportState()))
  if world != nil:
    var bytes = newSeq[byte](WorldBufferSize)
    copyMem(bytes[0].addr, world, bytes.len)
    result.world = encode(bytes)
  for folk in folkByName.values:
    result.folks.add SavedFolk(name: folk.name, entityId: folk.entityId, memory: folk.memory,
      override: folk.policyOverride, events: folk.events, pending: folk.pending,
      agentChats: folk.agentChats, remoteLease: folk.remoteLease)
  for id, name in playerNames:
    result.players.add SavedPlayer(id: id, name: name)

when defined(wayfolkFixtures):
  proc exportState*(): JsonNode =
    ## Inspect a fixture actor's Lua memory with the existing JSON assertions.
    fromJson(toJson(checkpoint()), JsonNode)

proc restore*(snapshot: PolicySnapshot) =
  ## Restore typed world and roster state; Lua memory remains script-defined.
  openLogs()
  activeBundle = snapshot.bundle
  if activeBundle.isNone:
    activeBundle = some(DefaultFiles)
  luaDir = snapshot.directory
  despawnedMemory = snapshot.despawnedMemory
  setNames(0, snapshot.blocks.join("\n"))
  setNames(1, snapshot.items.join("\n"))
  for player in snapshot.players:
    playerNames[player.id] = player.name
  nextQueryId = snapshot.nextQueryId
  writes = snapshot.writes
  publicRecipients.clear()
  for actor, names in snapshot.publicRecipients:
    if ownership.validUuid(actor):
      publicRecipients[actor] = names
  if snapshot.ownership.isSome: ownership.importState(snapshot.ownership.get)
  else: ownership.load(if luaDir == "": "" else: luaDir.parentDir)
  importQueue = snapshot.folks
  if snapshot.world != "":
    let decoded = decode(snapshot.world)
    if decoded.len != WorldBufferSize:
      raise newException(ValueError, "invalid world snapshot length")
    restoredWorld = newSeq[byte](WorldBufferSize)
    copyMem(restoredWorld[0].addr, decoded[0].unsafeAddr, WorldBufferSize)
    world = cast[Buffer](restoredWorld[0].addr)
    lastPlayerCount = clamp(world.read[:int32](HeaderPlayerCount).int, 0, MaxPlayers)

when defined(wayfolkFixtures):
  proc importState*(node: JsonNode) =
    ## Restore a fixture checkpoint submitted as its legacy JSON wire.
    restore(fromJson($node, PolicySnapshot))

proc restoreStep*(): bool =
  ## Restore one checkpointed actor per call before declaring readiness.
  if importQueue.len > 0:
    let value = importQueue[0]
    let name = value.name
    if name == "" or value.memory.isNil or value.memory.kind != JObject:
      raise newException(ValueError, "invalid bot checkpoint")
    let folk = Folk(name: name, entityId: value.entityId, memory: value.memory.copy(),
      memoryDirty: true, policyOverride: value.override,
      pending: value.pending.filterIt(it.startsWith("agent:")),
      events: value.events.filterIt(it.kind != ekAgentReply or it.key.startsWith("agent:")),
      remoteLease: value.remoteLease)
    for key, event in value.agentChats:
      if key.startsWith("agent:"): folk.agentChats[key] = event
    if world != nil:
      for i in 0 ..< clamp(world.read[:int32](HeaderFolkCount).int, 0, MaxFolks):
        if world.read[:int32](folkSlot(i) + FolkEntityId) == folk.entityId:
          folk.slot = folkSlot(i)
    folk.rebuild()
    if folk.L == nil:
      raise newException(ValueError, name & ": " & folk.lastError)
    folkByName[name] = folk
    importQueue.delete(0)
    return false
  true

# --- Per tick ---------------------------------------------------------------

proc callGlobal(folk: Folk, fn: string, nargs: int): bool =
  ## Calls a global Lua function with `nargs` values already pushed on top of
  ## it. Skips quietly if the policy doesn't define it. False on error.
  let L = folk.L
  let err = L.call(nargs)
  if err != "":
    folk.fail(fn & ": " & err)
    return false
  true

proc prepare(L: PState, fn: string): bool =
  ## Leave the specified Lua callback on the stack when it exists.
  if L.getglobal(fn.cstring) != TFUNCTION:
    L.pop()
    return false
  true

type
  RemoteControlAck = object
    ok: bool

  RemoteControlRequest = object
    id: string
    event: Option[RemotePlayerEvent]
    pending: Option[RemoteRound]
    code: Option[string]

proc pushRemoteControl(L: PState, request: RemoteControlRequest) =
  ## Deliver only the fields belonging to this remote lifecycle operation.
  L.createtable(0, 4)
  L.pushstring(request.id)
  L.setfield(-2, "id")
  if request.event.isSome:
    L.pushRecord(request.event.get())
    L.setfield(-2, "event")
  if request.pending.isSome:
    L.pushRemoteRound(request.pending.get())
    L.setfield(-2, "pending")
  if request.code.isSome:
    L.pushstring(request.code.get())
    L.setfield(-2, "code")

proc remoteControl*(name, lease, op, id, code: string): string =
  ## The host calls this on the server thread after checking the controller.
  ## User Lua executes only in the disconnected program sandbox.
  let folk = folkByName.getOrDefault(name)
  if op == "suspend":
    if folk != nil and folk.remoteLease == lease: folk.remoteLease = ""
    return toJson(RemoteControlAck(ok: true))
  if folk == nil or folk.L == nil or ownership.owned(name):
    raise newException(ValueError, "remote bot is offline or has a local owner")
  let L = folk.L
  cur = folk
  defer:
    L.budget(0)
    L.settop(0)
    cur = nil
  if not L.prepare("remoteControl"):
    raise newException(ValueError, "the loaded policy does not support remote jobs")
  if op == "enable":
    if not folk.memory{"__remote"}.getBool():
      for key in ["__job", "__transfer", "background_job", "job", "requests", "pending_chats"]:
        let value = folk.memory{key}
        if value != nil and value.kind != JNull and (value.kind != JArray or value.len > 0):
          raise newException(ValueError, "remote mode requires a dedicated bot without local work")
      folk.memory["__remote"] = %true
      folk.memoryDirty = true
      folk.saveMemory()
    folk.remoteLease = lease
    return toJson(RemoteControlAck(ok: true))
  if lease == "" or folk.remoteLease != lease or op notin ["submit", "submit_event", "status", "cancel"]:
    raise newException(ValueError, "remote controller is unavailable")
  var payload = RemoteControlRequest(id: id)
  if op in ["submit", "submit_event"]:
    var program = code
    if op == "submit_event":
      let event = fromJson(code, RemoteSubmission)
      if not ownership.validUuid(event.actor) or event.recipient notin ["", event.actor]:
        raise newException(ValueError, "remote player context is unavailable")
      let context = RemotePlayerEvent(id: event.id, actor: event.actor, recipient: event.recipient,
        sender: event.sender, authority: event.authority, text: event.text, position: event.position)
      payload.event = some(context)
      program = event.lua
    payload.pending = some(nextRemote(program))
    payload.code = some(program)
  L.budget(20_000, 5)
  L.pushstring(if op == "submit_event": "submit" else: op)
  L.pushstring(lease)
  L.pushRemoteControl(payload)
  let error = L.call(3, 1)
  if error != "": raise newException(ValueError, error)
  toJson(L.readHostReply(-1))

proc runFolk(folk: Folk, playerCount: int) =
  ## Run the actor's pending events and policy against the current snapshot.
  let L = folk.L
  folk.action = Action(
    yaw: world.read[:float32](folk.slot + FolkYaw),
    pitch: world.read[:float32](folk.slot + FolkPitch),
    selectSlot: -1, swapFrom: -1)
  if L == nil:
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
  var events: seq[Event]
  withLock eventLock:
    swap(events, folk.events)
  let t0 = getMonoTime()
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
        folk.activeChat=folk.agentChats[e.key]
        folk.inChat=true
        folk.agentEvidence=e.agentEvidence
        folk.agentQueuedAt=e.agentQueuedAt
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
      folk.inChat=false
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
    if request.generation!=generation or getMonoTime().ticks>=request.deadline: continue
    let action = request.action.get()
    if request.turnKey notin folk.pending or not folk.agentChats.hasKey(request.turnKey) or
        not L.prepare("on_agent_action"):
      chattools.respond(request, ActionReceipt(error: some("the original request is no longer pending")))
      continue
    folk.activeChat=folk.agentChats[request.turnKey]
    folk.inChat=true
    folk.handlingAction=true
    folk.actionMessages.setLen(0)
    let before=folk.memory{"request_sequence"}.getInt
    L.pushstring(request.turnKey)
    L.pushstring(action.choice)
    L.pushActionArguments(action.arguments)
    let ok=folk.callGlobal("on_agent_action",3)
    folk.handlingAction=false
    folk.inChat=false
    let after=folk.memory{"request_sequence"}.getInt
    var receipt = ActionReceipt(ok: ok, policy_reply: some(folk.actionMessages.join(" ")))
    if after > before: receipt.queued_request_ids = some(toSeq(before+1..after))
    if not ok: receipt.error = some("the game could not finish handling the action")
    chattools.respond(request,receipt)
    folk.actionMessages.setLen(0)
  profile[3] += (getMonoTime() - t0).inNanoseconds
  let t1 = getMonoTime()
  var ok = true
  if folk.memory{"__remote"}.getBool():
    if folk.remoteLease != "" and not ownership.owned(folk.name) and L.prepare("remoteUpdate"):
      L.pushstring(folk.remoteLease)
      ok = folk.callGlobal("remoteUpdate", 1)
  elif L.prepare("update"):
    ok = folk.callGlobal("update", 0)
  if not ok:
    folk.action = Action(yaw: folk.action.yaw, pitch: folk.action.pitch, selectSlot: -1, swapFrom: -1)
  profile[4] += (getMonoTime() - t1).inNanoseconds
  if L.gettop() != 0:
    folk.fail("Lua stack left unbalanced (" & $L.gettop() & ")")
    L.settop(0)
  cur = nil

proc memorySnapshot*(folkName: string): JsonNode =
  ## Copy an actor's remembered state for its host-side monitor.
  if folkName in folkByName: folkByName[folkName].memory.copy()
  else: newJObject()

proc flushMemory*(folkName: string) =
  ## Queue the actor's dirty checkpoint for its host's existing IO worker.
  if folkName in folkByName: folkByName[folkName].saveMemory()

proc evalLua*(folkName, code: string): string =
  ## Runs a snippet in a folk's Lua state against the latest snapshot.
  if folkName notin folkByName:
    return "error: no folk named " & folkName
  let folk = folkByName[folkName]
  if folk.L == nil:
    return "error: " & folk.name & " has no working Lua state: " & folk.lastError
  if world == nil or folk.slot == 0:
    return "error: no snapshot yet"
  cur = folk
  folk.L.budget()
  try:
    pushWorld(folk.L, lastPlayerCount, tickNow)
    result = folk.L.eval(code)
  except CatchableError as e:
    result = "error: " & e.msg
  finally:
    folk.L.budget(0)
    folk.L.settop(0)
    cur = nil

proc tick*(worldBuf, actions: Buffer) =
  ## Read the host snapshot, advance each actor, and write its next input frame.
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
    for folk in folkByName.values:
      folk.saveMemory()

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
        action = folk.action
        break
    writeAction(actions, i, action)
  processChatTools()
