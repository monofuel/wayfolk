import
  std/[json, locks, monotimes, os, options, tables, strutils, times, sequtils, sets, posix],
  curly, jsony, mummy,
  mcport/mcp_core,
  ../tool_schema,
  event_wire, reply_wire, request_wire, status_wire

when not defined(useMalloc):
  {.error: "Dev MCP retains buffers after worker threads exit; build with useMalloc.".}

type
  Pending = object
    request: string
    deadline: int64
    dispatched: bool
  JournalKind = enum
    journalEvent, journalProgress, journalGap, journalStop

  JournalItem = object
    case kind: JournalKind
    of journalEvent: payload: string
    of journalProgress: work: WorkRecord
    of journalGap: dropped: int
    of journalStop: discard

  EventWait = object
    cursor: int64
    timeout_seconds: Option[int]

const
  MaxPending = 64
  MaxEvents = 4096
  MaxJournalBytes = 67_108_864
  MaxBody = 2_097_152
  DeadlineNs = 10_000_000_000'i64
  Instructions = "Wayfolk dev server. Follow goal.md and AGENTS.md. Chat is for conversation, never logs. Handle player corrections, capability gaps and serious failures as scoped development work. Inspect evidence and chat traces before editing. Claim one writer, use full deploy_lua bundles, verify reload_status and the original requested result before completing work. Never overwrite the running jar. wait_for_events waits at most 45 seconds; repeat only while your existing work session is active. pause stops development, not gameplay. World writes require the current worldId and generation from status. Never retry an uncertain mutation silently."

var
  stateLock, lifecycleLock: Lock
  pending: OrderedTable[string, Pending]
  responses: Table[string, string]
  events: seq[string]
  cache: RuntimeStatus
  progress: WorkStatus
  directory, journalError, listenerError: string
  sequence, eventSequence: int64
  waiters, listenerPort: int
  stopping = true
  listener: Server
  listenerThread: Thread[int]
  journalThread: Thread[void]
  journal: Channel[JournalItem]
  running: bool
  listenerReady: bool
  replayed: HashSet[int64]
  droppedEvents: int

initLock(stateLock)
initLock(lifecycleLock)

proc nowNs(): int64 =
  ## Read a monotonic deadline clock that is independent of wall-clock changes.
  getMonoTime().ticks

proc copyString(value: string): string =
  ## Copy shared text into the calling thread's own allocation.
  result = newString(value.len)
  if value.len > 0: copyMem(addr result[0], unsafeAddr value[0], value.len)

proc recordReplay(kind, input: string) =
  ## Restore replay bookkeeping from the data of this specific event kind.
  if kind == "message_replayed":
    replayed.incl(replaySource(input))

proc atomicFile(path, contents: string) =
  ## Flush a complete work record before replacing its previous durable copy.
  let temporary = path & ".tmp"
  var file = open(temporary, fmWrite)
  try:
    file.write(contents)
    file.flushFile()
    if fsync(file.getFileHandle()) != 0: raiseOSError(osLastError())
  finally: file.close()
  moveFile(temporary, path)

proc writeJournal() =
  ## Persist queued events in order and report gaps before publishing more events.
  while true:
    var lost: int
    withLock stateLock:
      lost = droppedEvents
      droppedEvents = 0
    let item = if lost > 0: JournalItem(kind: journalGap, dropped: lost) else: journal.recv()
    try:
      var id: int64
      withLock stateLock:
        id = eventSequence + 1
      let now = getTime().toUnix
      var kind: string
      let line = case item.kind
        of journalEvent:
          kind = fromJson(item.payload, JournalHeader).kind
          stampEvent(item.payload, kind, id, now)
        of journalProgress:
          atomicFile(directory / "progress.json", toJson(item.work))
          let kind = if item.work.state == "working": "work_started" else: "work_completed"
          toJson(JournalFrame[WorkRecord](id: id, time: now, kind: kind, data: item.work))
        of journalGap:
          let gap = JournalGap(dropped: item.dropped, refresh_required: true)
          toJson(JournalFrame[JournalGap](id: id, time: now, kind: "event_gap", data: gap))
        of journalStop: break
      let path = directory / "events.jsonl"
      if fileExists(path) and getFileSize(path) >= MaxJournalBytes:
        moveFile(path, directory / "events.previous.jsonl")
      var file = open(path, fmAppend)
      try:
        file.writeLine(line)
        file.flushFile()
        if fsync(file.getFileHandle()) != 0: raiseOSError(osLastError())
      finally: file.close()
      withLock stateLock:
        eventSequence = id
        if item.kind == journalEvent: recordReplay(kind, line)
        events.add line
        if events.len > MaxEvents: events.delete(0)
    except CatchableError as e:
      withLock stateLock: journalError = e.msg

proc waitEvents(input: EventWait): string =
  ## Wait for the next durable events after the supplied cursor with a bounded deadline.
  let cursor = input.cursor
  let seconds = input.timeout_seconds.get(25)
  if cursor < 0 or seconds notin 0..45: return error("invalid_arguments", "cursor >= 0; timeout_seconds 0..45")
  withLock stateLock:
    if waiters >= 2: return error("busy", "two event waits already active")
    inc waiters
  defer:
    withLock stateLock: dec waiters
  let deadline = nowNs() + seconds.int64 * 1_000_000_000
  while true:
    withLock stateLock:
      let first = if events.len > 0: fromJson(events[0], JournalHeader).id else: eventSequence + 1
      if cursor > eventSequence or cursor < first - 1:
        return toJson(ToolFailure(error: "cursor_gap",
          refresh_required: some(true), cursor: some(eventSequence), first_available: some(first)))
      if stopping or eventSequence > cursor or nowNs() >= deadline:
        var found: seq[RawJson]
        var next = cursor
        for line in events:
          let event = fromJson(line, JournalHeader)
          if event.id > cursor:
            if event.kind == "event_gap":
              return toJson(ToolFailure(error: "cursor_gap",
                refresh_required: some(true), cursor: some(event.id), detail: some("events were lost; inspect fresh state")))
            found.add RawJson(copyString(line))
            next = event.id
            if found.len >= 64: break
        return toJson(EventWindow(ok: true, cursor: next, events: found,
          stopping: stopping, progress: progress, journal_error: copyString(journalError)))
    sleep(10)

proc gameRequest[T](name: string, arguments: T): string =
  ## Enqueue a game-thread call and distinguish an uncertain write from an undispatched call.
  var id: string
  withLock stateLock:
    if stopping: return error("unavailable", "MCP service stopping")
    if pending.len >= MaxPending: return error("queue_full", "64 game requests pending")
    inc sequence
    id = $sequence
    pending[id] = Pending(request: toJson(GameRequestWire[T](id: id, tool: name, arguments: arguments)),
      deadline: nowNs() + DeadlineNs)
  defer:
    withLock stateLock:
      pending.del(id)
      responses.del(id)
  while true:
    withLock stateLock:
      if responses.hasKey(id):
        if name == "inspect": return copyString(responses[id])
        return toJson(fromJson(responses[id], CommandReceipt))
      if stopping: return error("unavailable", "MCP service stopping")
      if nowNs() >= pending[id].deadline:
        let outcome = if pending[id].dispatched: "unknown; inspect before retrying" else: "not dispatched"
        return toJson(ToolFailure(error: "timeout",
          requestId: some(id), outcome: some(outcome)))
    sleep(2)

proc toolCall(name: string, arguments: JsonNode): string =
  ## Dispatch a developer tool using the current runtime identity and work lease.
  if arguments.kind != JObject: return error("invalid_arguments", "expected an object")
  case name
  of "status", "reload_status":
    withLock stateLock:
      var status = cache
      status.listener_error = some(copyString(listenerError))
      status.journal_error = some(copyString(journalError))
      status.cursor = some(eventSequence)
      status.pending = some(pending.len)
      status.progress = some(progress)
      status.cacheAgeMs = some(max(0'i64, (getTime().toUnixFloat * 1000).int64 - status.sampledAt.get(0)))
      result = toJson(status)
  of "wait_for_events": result = waitEvents(fromJson($arguments, EventWait))
  of "claim_work", "finish_work":
    var work = fromJson($arguments, WorkRecord)
    withLock stateLock:
      if stopping: return error("unavailable", "MCP service stopping")
      let owner = work.owner
      if owner.len notin 1..128: return error("invalid_arguments", "owner required")
      if name == "claim_work" and work.issue.get("").len notin 1..4096:
        return error("invalid_arguments", "issue must contain 1..4096 characters")
      let previous = progress.record.get(WorkRecord())
      if name == "claim_work" and cache.devPaused.get(false):
        return error("paused", "player paused development")
      if previous.owner != "" and previous.owner != owner and previous.expires > getTime().toUnix:
        return error("writer_busy", previous.owner)
      if name == "finish_work":
        if previous.owner != owner or not work.verified.get(false):
          return error("verification_required", "claim and verify the original requested result before finishing")
        if work.evidence.get("").len notin 1..4096 or work.cursor.get(-1) notin 0..eventSequence:
          return error("invalid_arguments", "completion requires bounded evidence and a valid consumer cursor")
        work.issue = previous.issue
      work.worldId = cache.worldId.get("")
      work.generation = cache.generation.get(0)
      work.owner = if name == "claim_work": owner else: ""
      work.expires = getTime().toUnix + 300
      work.state = if name == "claim_work": "working" else: "complete"
      if not journal.trySend(JournalItem(kind: journalProgress, work: work)):
        return error("journal_busy", "work record queue full")
      progress.record = some(work)
      result = toJson(WorkAccepted(ok: true, progress: work))
  else:
    let encoded = $arguments
    let target = fromJson(encoded, RuntimeTarget)
    withLock stateLock:
      if cache.worldId.get("") == "": return error("unavailable", "no active world")
      if cache.worldId.get("") != target.worldId or cache.generation != target.generation:
        return error("stale_runtime", "refresh status")
      if name in ["eval_lua", "replay_message", "deploy_lua", "request_reload"]:
        let writer = fromJson(encoded, WriterTarget)
        let lease = progress.record.get(WorkRecord())
        if cache.devPaused.get(false): return error("paused", "player paused development")
        if lease.owner == "" or lease.owner != writer.owner or lease.expires <= getTime().toUnix:
          return error("writer_required", "claim or renew work before changing the world/runtime")
    if name == "read_chat_trace":
      let trace = fromJson(encoded, TraceCommand).trace
      if not trace.startsWith("chat-") or not trace.endsWith(".md") or trace.anyIt(it notin {'a'..'z','A'..'Z','0'..'9','_','-','.'}):
        return error("invalid_trace", "use a trace filename from bot_reply")
      let path = getEnv("WAYFOLK_CHAT_DUMP_DIR", directory.parentDir / "chat-dumps") / trace
      var file = open(path, fmRead)
      defer: file.close()
      var text = newString(1_048_577)
      let size = file.readBuffer(addr text[0], text.len)
      if size > 1_048_576: return error("trace_too_large", "read local dump directly")
      text.setLen(size)
      return toJson(ChatTrace(ok: true, markdown: text))
    case name
    of "inspect":
      result = gameRequest(name, readInspectCommand(encoded))
    of "eval_lua":
      let command = fromJson(encoded, EvalCommand)
      if command.code.len > 16_384: return error("invalid_arguments", "Lua eval exceeds 16 KiB")
      result = gameRequest(name, command)
    of "replay_message":
      result = gameRequest(name, fromJson(encoded, ReplayCommand))
    of "deploy_lua":
      var command: DeployCommand
      try: command = fromJson(encoded, DeployCommand)
      except ValueError as failure: return error("request_failed", failure.msg)
      result = gameRequest(name, command)
    of "request_reload":
      result = gameRequest(name, fromJson(encoded, ReloadCommand))
    else:
      result = error("unknown_tool", name)

proc makeHandler(name: string, inputSchema: ArgumentSchema): RichToolHandler =
  ## Validate tool arguments against the published schema before dispatch.
  result = proc(arguments: JsonNode): ToolResult {.gcsafe.} =
    {.cast(gcsafe).}:
      var wire: string
      try:
        if arguments.kind != JObject: raise newException(ValueError, "expected object")
        for key in inputSchema.required.get():
          if not arguments.hasKey(key): raise newException(ValueError, "missing " & key)
        let properties = inputSchema.properties.get()
        for key, node in arguments:
          if not properties.hasKey(key): raise newException(ValueError, "unknown argument " & key)
          let definition = properties[key]
          let expected = definition.`type`
          if not ((expected == "string" and node.kind == JString) or (expected == "integer" and node.kind == JInt) or
            (expected == "object" and node.kind == JObject) or (expected == "boolean" and node.kind == JBool)):
            raise newException(ValueError, "wrong type for " & key)
          if definition.`enum`.isSome and node.getStr notin definition.`enum`.get():
            raise newException(ValueError, "unsupported " & key)
        wire = toolCall(name, arguments)
      except CatchableError as e: wire = error("invalid_arguments", e.msg)
      let value = fromJson(wire, JsonNode)
      result = ToolResult(content: @[ToolContent(kind:tctText, textContent:TextContent(`type`:"text", text: wire))],
        structuredContent:some(value), isError:value.hasKey("ok") and value["ok"].kind == JBool and not value["ok"].getBool)

proc mcpServer(): McpServer =
  ## Register the developer tools and their schemas for one MCP exchange.
  result = newMcpServer("Wayfolk dev", "1.0.0")
  result.toolsOnly = true
  let
    text = ArgumentSchema(`type`: "string")
    integer = ArgumentSchema(`type`: "integer")
    flag = ArgumentSchema(`type`: "boolean")
    objectValue = ArgumentSchema(`type`: "object")
    reloadKind = ArgumentSchema(`type`: "string", `enum`: some(@["native", "lua"]))
    world = [("worldId", text), ("generation", integer), ("folk", text)]
    emptyProperties = newSeq[(string, ArgumentSchema)]()
  for (name, description, extra, required) in [
    ("status", "Read cached world/runtime/dev status, cursor and work lease.", emptyProperties, newSeq[string]()),
    ("reload_status", "Read cached reload outcome without touching native handles.", emptyProperties, newSeq[string]()),
    ("wait_for_events", "Wait for durable events; save cursor. Refresh status after cursor_gap. Existing worker only.",
      @[("cursor", integer), ("timeout_seconds", integerArgument(0, 45))], @["cursor"]),
    ("claim_work", "Acquire or renew the single development writer for five minutes.",
      @[("owner", text), ("eventId", integer), ("issue", text)], @["owner", "issue"]),
    ("finish_work", "Persist verified completion and consumer cursor; never finish on reload success alone.",
      @[("owner", text), ("cursor", integer), ("verified", flag), ("evidence", text)], @["owner", "cursor", "verified", "evidence"]),
    ("inspect", "Focused observation: inspect_storage/farm/self/settlement, lookup_recipe or lookup_minecraft_fact.",
      @[("read_tool", text), ("read_arguments", objectValue)], @["worldId", "generation", "folk", "read_tool", "read_arguments"]),
    ("eval_lua", "Run existing protected Lua eval sandbox. Requires the current world, generation and writer lease.",
      @[("owner", text), ("code", text)], @["worldId", "generation", "folk", "owner", "code"]),
    ("read_chat_trace", "Read an exact recorded Markdown exchange by trace filename; no arbitrary paths.",
      @[("trace", text)], @["worldId", "generation", "trace"]),
    ("replay_message", "Replay the original human_chat event after fixing its capability/interpretation.",
      @[("owner", text), ("eventId", integer)], @["worldId", "generation", "owner", "eventId"]),
    ("deploy_lua", "Stage one complete four-file bundle transactionally through reload coordination. Requires writer lease.",
      @[("owner", text), ("bundle", objectValue)], @["worldId", "generation", "owner", "bundle"]),
    ("request_reload", "Request coordinated native or Lua reload; poll reload_status. Requires writer lease.",
      @[("owner", text), ("kind", reloadKind)], @["worldId", "generation", "owner", "kind"])
  ]:
    var properties = extra
    if name in ["inspect","eval_lua","read_chat_trace","replay_message","deploy_lua","request_reload"]:
      properties.add world
    let inputSchema = objectArgument(properties, required)
    result.registerRichTool(McpTool(name: name, description: description,
      inputSchema: fromJson(toJson(inputSchema), JsonNode)), makeHandler(name, inputSchema))

proc httpHandler(request: Request) {.gcsafe.} =
  ## Serve loopback MCP requests without accepting foreign browser origins.
  {.cast(gcsafe).}:
    withLock stateLock: listenerReady = true
    var headers: HttpHeaders
    headers["Content-Type"] = "application/json"
    if request.uri != "/mcp": request.respond(404); return
    if request.httpMethod != "POST": request.respond(405); return
    for (key, value) in request.headers:
      if key.toLowerAscii == "origin" or (key.toLowerAscii == "host" and value notin ["127.0.0.1:" & $listenerPort, "localhost:" & $listenerPort]):
        request.respond(403); return
    try:
      let parsed = fromJson(request.body, RpcRequest)
      let server = mcpServer()
      let response = server.handleRequest(request.body)
      if response.isError: request.respond(200, headers, $(%response.error))
      elif parsed.id.isNil: request.respond(204)
      else:
        var node = %response.response
        if parsed.`method` == "initialize": node["result"]["instructions"] = %Instructions
        request.respond(200, headers, $node)
    except CatchableError:
      request.respond(400, headers, toJson(MalformedRequest(error: "invalid request")))

proc serveListener(port: int) =
  ## Serve the loopback development endpoint and report bind failures.
  stdout.writeLine("Starting Wayfolk development MCP at http://127.0.0.1:" & $port & "/mcp")
  stdout.flushFile()
  try: listener.serve(Port(port), "127.0.0.1")
  except CatchableError as e:
    withLock stateLock: listenerError = e.msg

proc listen(port: int) {.thread.} =
  ## Run the listener on its owned service thread.
  {.cast(gcsafe).}: serveListener(port)

proc journalWorker() {.thread.} =
  ## Keep journal writes off the listener and Minecraft game threads.
  {.cast(gcsafe).}: writeJournal()

proc stopService*()

proc initializeService(path: string, port: int) =
  ## Restore the work journal and wait for the loopback listener to accept requests.
  withLock lifecycleLock:
    if running: return
    if port notin 1..65535: raise newException(ValueError, "invalid MCP port")
    directory = path
    listenerPort = port
    listenerReady = false
    listenerError = ""
    journalError = ""
    eventSequence = 0
    events.setLen(0)
    replayed.clear()
    droppedEvents = 0
    progress = WorkStatus()
    cache = RuntimeStatus()
    pending.clear()
    responses.clear()
    createDir(directory)
    if fileExists(directory / "progress.json"):
      progress = readWorkStatus(readFile(directory / "progress.json"))
    for name in ["events.previous.jsonl", "events.jsonl"]:
      let path = directory / name
      if fileExists(path):
        if getFileSize(path) > MaxJournalBytes + 65_536:
          raise newException(ValueError, "event journal exceeds size limit")
        var file = open(path, fmReadWriteExisting)
        try:
          while not file.endOfFile:
            let offset = file.getFilePos()
            let line = file.readLine()
            try:
              let event = fromJson(line, JournalHeader)
              if event.id <= 0 or event.kind == "":
                raise newException(ValueError, "invalid journal event")
              eventSequence = max(eventSequence, event.id)
              recordReplay(event.kind, line)
              events.add line
              if events.len > MaxEvents: events.delete(0)
            except CatchableError:
              journalError = "damaged journal entry recovered; refresh status"
              inc droppedEvents
              if file.endOfFile:
                if ftruncate(file.getFileHandle(), offset.Off) != 0: raiseOSError(osLastError())
        finally: file.close()
    stopping = false
    listener = newServer(httpHandler, workerThreads = 8, maxBodyLen = MaxBody)
    journal.open(256)
    createThread(journalThread, journalWorker)
    createThread(listenerThread, listen, port)
    running = true
    let curl = newCurly()
    defer: curl.close()
    let deadline = nowNs() + 3_000_000_000
    while nowNs() < deadline:
      withLock stateLock:
        if listenerError != "": raise newException(ValueError, listenerError)
        if listenerReady: return
      try: discard curl.post("http://127.0.0.1:" & $port & "/mcp", body = "{}", timeout = 1)
      except CatchableError: sleep(10)
    raise newException(ValueError, "MCP listener startup deadline exceeded")

proc startService*(path: string, port: int) =
  ## Start the MCP listener and close partial state if initialization fails.
  try: initializeService(path, port)
  except CatchableError:
    stopService()
    raise

proc stopService*() =
  ## Stop the listener and join the owned journal thread.
  withLock lifecycleLock:
    if not running: return
    withLock stateLock: stopping = true
    withLock stateLock:
      if listenerError == "": listener.close()
    joinThread(listenerThread)
    journal.send(JournalItem(kind: journalStop))
    joinThread(journalThread)
    journal.close()
    journal = default(Channel[JournalItem])
    running = false

proc updateCache*(text: string) =
  ## Decode the game status once when the host publishes a new snapshot.
  let status = fromJson(text, RuntimeStatus)
  withLock stateLock: cache = status

proc publishEvent*(text: string) =
  ## Queue a framed game event with a kind-specific payload.
  if fromJson(text, JournalHeader).kind == "":
    raise newException(ValueError, "event kind is required")
  withLock stateLock:
    if stopping: return
    if not journal.trySend(JournalItem(kind: journalEvent, payload: text)):
      inc droppedEvents
      journalError = "event journal queue full; refresh status"

proc takeRequest*(): string =
  ## Deliver the next unexpired game request exactly once to the host.
  withLock stateLock:
    for id, value in pending.mpairs:
      if not value.dispatched and nowNs() < value.deadline:
        value.dispatched = true
        return copyString(value.request)
  ""

proc answerRequest*(id, text: string) =
  ## Accept a host reply only while its matching request can still consume it.
  discard fromJson(text, JsonNode)
  withLock stateLock:
    if pending.hasKey(id) and nowNs() < pending[id].deadline: responses[id] = text

proc eventById*(id: int): string =
  ## Read an extant journal event with its replay state.
  withLock stateLock:
    for line in events:
      if fromJson(line, JournalHeader).id == id:
        return withReplayState(line, id.int64 in replayed)
  ""

proc workRecord*(): string =
  ## Return a snapshot of the current work record without changing its lease.
  withLock stateLock: result = toJson(progress)
