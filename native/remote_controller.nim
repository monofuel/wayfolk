## Off-server reference controller. Its local checkpoint owns the natural goal
## and the exact Lua that was submitted, including across HTTP interruptions.
import
  std/[httpclient, monotimes, net, options, os, posix, strutils, sysrand, tables, tempfiles, times, uri],
  jsony,
  decide, folks, remote_inbox

type
  Controller = object
    url, bot: string
    http: HttpClient

  RemoteReply = object
    version, inbox: int
    state, reason, session: string
    messages: seq[RawJson]
    wire: RawJson

  LocalReceipt = object
    id, state, reason: string

  StopRequest = object
    by, word: string

  RemoteJob = ref object
    id, session, lua, reply, scope: string
    memory: Option[string]
    message: InboxMessage
    cancel: Option[StopRequest]
    created: int64
    submitted, settled: bool
    outcome: Option[RawJson]

  ControllerState = object
    url, bot, id: string
    goal, lua: Option[string]
    outcome: Option[RawJson]
    serve: Option[int]
    job: RemoteJob
    history: seq[ConversationLine]
    inbox: Option[InboxCursor]
    pending: seq[InboxMessage]

  ControllerStatus = object
    state: string
    retry: int
    at: int64
    job, outcome, detail: Option[string]
    age: Option[int64]

const
  Usage = """
wayfolk-remote observe
wayfolk-remote goal STATE "Gather eight spruce logs and put them in Wood storage"
wayfolk-remote message STATE MESSAGE_ID
wayfolk-remote script STATE PLAN.lua
wayfolk-remote resume STATE
wayfolk-remote cancel STATE
wayfolk-remote serve STATE
"""

proc dumpPresent(text: var string, fields: auto) =
  ## Omit optional keys because existing checkpoints use their presence.
  var encoded: OrderedTable[string, RawJson]
  for name, value in fields.fieldPairs:
    when value is Option:
      if value.isSome: encoded[name] = RawJson(toJson(value.get))
    elif value is RemoteJob:
      if value != nil: encoded[name] = RawJson(toJson(value))
    else:
      encoded[name] = RawJson(toJson(value))
  text.dumpHook(encoded)

proc dumpHook(text: var string, job: RemoteJob) =
  ## Keep absent outcome, memory and cancel keys absent on disk.
  if job == nil: text.add "null"
  else: dumpPresent(text, job[])

proc dumpHook(text: var string, state: ControllerState) =
  ## Preserve optional fields in one-shot and persistent checkpoints.
  dumpPresent(text, state)

proc dumpHook(text: var string, status: ControllerStatus) =
  ## Print only the status metadata that is available.
  dumpPresent(text, status)

proc localReceipt(id, state, reason: string): RemoteReply =
  ## Represent a reconciled outcome when there is no server receipt.
  RemoteReply(state: state, wire: RawJson(toJson(LocalReceipt(id: id, state: state, reason: reason))))

proc call(controller: Controller, httpMethod: HttpMethod, id = "", source = "", query = "",
    event = ""): RemoteReply =
  ## Send a request to the configured actor and validate the protocol response.
  let path = controller.url & "/v1/bots/" & controller.bot & (if id == "": "" else: "/jobs/" & id) & query
  var headers: HttpHeaders = nil
  if event != "":
    headers = newHttpHeaders({"X-Wayfolk-Event": event})
  let response = controller.http.request(path, httpMethod, source, headers)
  result = fromJson(response.body, RemoteReply)
  result.wire = RawJson(response.body)
  if response.code.int notin 200..299 and not (id != "" and response.code == Http404) and
      not (event != "" and response.code == Http409 and result.state in ["event_unavailable", "conflict"]):
    raise newException(IOError, result.state & " " & result.reason)
  if result.version != 1:
    raise newException(IOError, "unsupported Wayfolk remote protocol version")

proc connect(): Controller =
  ## Read the actor's existing endpoint and credential configuration.
  result.url = getEnv("WAYFOLK_REMOTE_URL", "http://127.0.0.1:8787").strip(trailing=true, leading=false, chars={'/'})
  result.bot = getEnv("WAYFOLK_REMOTE_BOT")
  let url = parseUri(result.url)
  let token = getEnv("WAYFOLK_REMOTE_TOKEN")
  if url.scheme != "https" and (url.scheme != "http" or url.hostname notin ["127.0.0.1", "localhost", "::1"]):
    raise newException(ValueError, "use an HTTPS endpoint or a loopback HTTP tunnel")
  if token == "" or result.bot.len notin 1..16 or not result.bot.allCharsInSet({'A'..'Z','a'..'z','0'..'9','_'}):
    raise newException(ValueError, "set WAYFOLK_REMOTE_BOT and WAYFOLK_REMOTE_TOKEN")
  # Pinned Curly follows redirects and cannot disable them per request.
  # The bearer credential must stay on the configured actor endpoint.
  result.http = newHttpClient(maxRedirects=0, timeout=10_000)
  result.http.headers = newHttpHeaders({"Authorization": "Bearer " & token, "Content-Type": "text/plain; charset=utf-8"})

proc newId(): string =
  for b in urandom(16): result.add toHex(b, 2).toLowerAscii()

proc save(path: string, state: ControllerState) =
  ## Persist the checkpoint atomically before submitting external work.
  let (file, temp) = createTempFile(".remote-", ".json", path.absolutePath.parentDir)
  try:
    try:
      file.write(toJson(state) & "\n")
      file.flushFile()
      if fsync(file.getFileHandle()) != 0: raiseOSError(osLastError())
    finally: file.close()
    moveFile(temp, path)
    let parent = posix.open(path.absolutePath.parentDir.cstring, O_RDONLY)
    if parent < 0: raiseOSError(osLastError())
    defer: discard posix.close(parent)
    if fsync(parent) != 0: raiseOSError(osLastError())
  finally:
    if fileExists(temp): removeFile(temp)

proc interpret(bot, goal: string): string =
  decide.start()
  defer:
    decide.requestStop()
    while not decide.stopped(): sleep(5)
    decide.shutdown()
  decide.ask DecisionJob(folk: bot, key: "intent:remote", state: goal, itemSlots: 1,
    options: @[("gather_wood", "Collect one requested vanilla log species and exact quantity for Wood storage. Use the vanilla log item ID."), ("unsupported", "A different outcome or missing species, quantity or Wood destination. Return an empty items list.")])
  while true:
    if decide.workerFault() != "": raise newException(IOError, "the decision worker stopped")
    for answer in decide.poll():
      if answer.error != "": raise newException(ValueError, answer.error)
      if answer.choice != "gather_wood":
        raise newException(ValueError, "the reference controller needs a log species, quantity and Wood delivery goal")
      let plan = woodPlan(fromJson(answer.details, DecisionArguments))
      if plan == "": raise newException(ValueError, "the model did not return one exact log species and quantity")
      return plan
    sleep(50)

proc follow(controller: Controller, path: string, state: var ControllerState, cancellation: bool) =
  ## Resume or cancel the original job using its prior ID and exact Lua.
  let id = state.id
  if state.outcome.isSome:
    echo string(state.outcome.get)
    return
  if state.lua.isNone:
    if cancellation:
      let outcome = localReceipt(id, "cancelled", "cancelled before submission")
      state.outcome = some(outcome.wire)
      save(path, state)
      echo string(outcome.wire)
      return
    state.lua = some(interpret(controller.bot, state.goal.get))
    save(path, state)
  var outcome = controller.call(if cancellation: HttpDelete else: HttpPut, id,
    if cancellation: "" else: state.lua.get)
  if cancellation and outcome.state == "not_found":
    outcome = localReceipt(id, "cancelled", "cancelled before submission")
  let deadline = getMonoTime() + initDuration(minutes=11)
  while outcome.state in ["queued", "running"]:
    if getMonoTime() >= deadline:
      raise newException(IOError, "still in progress; resume with the same state file")
    sleep(1000)
    outcome = controller.call(HttpGet, id)
  if outcome.state != "persistence_error":
    state.outcome = some(outcome.wire)
    save(path, state)
  echo string(outcome.wire)

var stopRequested {.volatile.} = false
proc onTerm(sig: cint) {.noconv.} = stopRequested = true

proc report(state: ControllerState, status: string, retry = 0, detail = "") =
  ## Print bounded status without message text or private history.
  var line = ControllerStatus(state: status, retry: retry, at: epochTime().int64)
  if state.job != nil:
    line.job = some(state.job.id)
    line.age = some(epochTime().int64 - state.job.created)
    if state.job.outcome.isSome:
      line.outcome = some(fromJson(string(state.job.outcome.get), RemoteReply).state)
  if detail != "": line.detail = some(detail[0 ..< min(detail.len, 160)])
  echo toJson(line)

proc backoff(attempt: int): int = min(60_000, 1000 shl min(attempt, 6))

proc classify(bot: string, m: InboxMessage, state: ControllerState): tuple[lua, scope, reply: string] =
  ## Structured capability selection. Returns empty lua with a scope reason when
  ## nothing safe can be issued; never reinterprets as a different goal.
  decide.ask DecisionJob(folk: bot, key: "intent:serve", state: m.text, itemSlots: MaxCraftOutputs,
    nameField: true, structureField: true,
    options: @[("chat", "Reply in chat only"), ("craft_items", "Craft the exact Minecraft item IDs and quantities requested. Set name to the exact chest label if specified, otherwise leave name empty."),
      ("gather_wood", "Collect one requested vanilla log species and exact quantity for Wood storage."), ("mine_ore", "Mine fresh requested drops, such as diamond or raw_iron, and store them. Default to 8 only when the player gave no count."),
      ("build_structure", "Build at the original site with the named shape, dimensions and one material. An unspecified pyramid has a 5 by 5 base and height 3."),
      ("unsupported", "A different or underspecified outcome")])
  while not stopRequested:
    if decide.workerFault() != "": raise newException(IOError, "the decision worker stopped")
    for answer in decide.poll():
      if answer.error != "": raise newException(IOError, "configured decision service did not return a usable decision")
      let details = if answer.details == "": DecisionArguments() else: fromJson(answer.details, DecisionArguments)
      case answer.choice
      of "chat":
        folks.restoreConversation(bot, m.recipient, state.history.conversation(m.recipient))
        folks.reply(bot, "", message = m.text, includeStatus = false, recipient = m.recipient,
          actor = m.actor, speaker = m.sender, referenceOnly = true)
        while not stopRequested:
          if folks.workerFault() != "": raise newException(IOError, "the chat worker stopped")
          if folks.pendingReplies() > 0:
            let r = folks.takeReply()
            if r.isError: raise newException(IOError, "chat reply failed")
            return (sayPlan(r.text), "chat", r.text)
          sleep(50)
        raise newException(IOError, "the controller stopped while waiting for chat")
      of "craft_items":
        let plan = craftPlan(details)
        if plan.lua == "": return ("", "could not confirm all requested craft outputs", "")
        return (plan.lua, "craft", "")
      of "gather_wood":
        let lua = woodPlan(details)
        return (lua, if lua == "": "wood request needs one log type and quantity" else: "gather_wood", "")
      of "mine_ore":
        let lua = minePlan(details)
        return (lua, if lua == "": "could not confirm the requested resource, quantity and mining site" else: "mine_ore", "")
      of "build_structure":
        let lua = structurePlan(details)
        return (lua, if lua == "": "could not confirm the original building dimensions, material and site" else: "build_structure", "")
      else: return ("", "this request needs a capability the controller does not yet offer", "")
    sleep(50)
  raise newException(IOError, "the controller stopped while waiting for a decision")

proc memoryReply(bot: string, m: InboxMessage, state: ControllerState, intent: string): string =
  ## One bounded memory-only turn through the shared chat loop. Mutation is
  ## confirmed only by a tool result inside folks; text alone changes nothing.
  folks.restoreConversation(bot, m.recipient, state.history.conversation(m.recipient))
  folks.reply(bot, "", message = m.text, includeStatus = false, requireObservation = true,
    recipient = m.recipient, actor = m.actor, memoryAccess = memoryAccess(intent), speaker = m.sender,
    memoryOnly = true)
  while not stopRequested:
    if folks.workerFault() != "": raise newException(IOError, "the chat worker stopped")
    if folks.pendingReplies() > 0:
      let r = folks.takeReply()
      if r.isError: raise newException(IOError, "memory reply failed")
      return r.text
    sleep(50)
  raise newException(IOError, "the controller stopped while waiting for memory")

proc settle(state: var ControllerState, outcome: RemoteReply) =
  ## Save the result and only record a spoken reply after its actual receipt.
  let job = state.job
  job.outcome = some(outcome.wire)
  job.settled = true
  if job.reply != "" and outcome.state == "done":
    state.history.remember(job.message.recipient, "<" & state.bot & "> " & job.reply)

proc settled(outcome: RemoteReply): bool =
  ## Identify receipts that do not need further polling.
  outcome.state notin ["queued", "running", "persistence_error"]

proc restoreOrRead(controller: Controller, path: string, state: ControllerState,
    job: RemoteJob, session: string): RemoteReply =
  ## Reconcile admission before touching the remote actor again.
  let id = job.id
  if job.cancel.isSome:
    result = controller.call(HttpDelete, id)
    if result.state == "not_found":
      return localReceipt(id, "cancelled", "no matching admission")
    return
  if job.submitted:
    result = controller.call(HttpGet, id)
    if result.state != "not_found": return
  if job.session != session:
    return localReceipt(id, "unknown", "the server restarted without an outcome for the original job")
  job.submitted = true
  save(path, state)
  result = controller.call(HttpPut, id, job.lua, event = eventHeader(job.session, $job.message.id))

proc serve(controller: Controller, path: string, state: var ControllerState) =
  ## Persistent loop: poll inbox, stop/cancel authority, one job at a time,
  ## durable submit-before-PUT and GET reconciliation before any reissue.
  signal(SIGTERM, onTerm)
  signal(SIGINT, onTerm)
  decide.start()
  let memoryDir = path.absolutePath.parentDir / "remote-memory"
  createDir(memoryDir)
  setFilePermissions(memoryDir, {fpUserRead, fpUserWrite, fpUserExec})
  folks.start(dumpDir = path.absolutePath.parentDir / "remote-chat", memoryDir = memoryDir)
  folks.addFolk(controller.bot)
  defer:
    decide.requestStop()
    folks.requestStop()
    while not decide.stopped() or not folks.stopped(): sleep(5)
    decide.shutdown()
    folks.shutdown()
  var attempt = 0
  var connected = false
  while not stopRequested:
    try:
      let view = controller.call(HttpGet, query = "?inbox=1")
      if view.state != "online":
        raise newException(IOError, "dedicated bot is offline")
      if view.inbox != 1:
        raise newException(IOError, "server lacks the addressed inbox protocol")
      let session = view.session
      var inbox = state.inbox.get(InboxCursor())
      let absorbed = absorb(inbox, session, view.messages)
      state.inbox = some(inbox)
      if absorbed.overflow: report(state, "inbox_overflow", 0, "messages were dropped before this controller read them")
      for m in absorbed.fresh:
        let line = "<" & m.sender & "> " & m.text
        state.history.remember(m.recipient, line)
        let word = control(m.text)
        let job = state.job
        if word != "":
          if job != nil and not job.settled and mayStop(job.message.actor, m):
            job.cancel = some(StopRequest(by: m.actor, word: word))
          if m.mayCommand:
            var retained: seq[InboxMessage]
            for queued in state.pending:
              if m.actor != queued.actor and m.authority != "owner": retained.add queued
            state.pending = retained
          continue
        if m.mayCommand:
          if state.pending.len < 8: state.pending.add m
          else: report(state, "inbox_full", 0, "an addressed message exceeded the eight-item pending limit")
      if absorbed.established or absorbed.fresh.len > 0: save(path, state)
      if not connected:
        connected = true
        report(state, "connected")
      let job = state.job
      if job != nil and not job.settled and job.memory.isSome and job.lua == "":
        # A crash after the durable marker never re-runs the mutation.
        settle(state, localReceipt(job.id, "unknown", "memory turn was interrupted; recall to check it"))
        save(path, state)
        report(state, "settled")
      elif job != nil and not job.settled:
        let outcome = controller.restoreOrRead(path, state, job, session)
        if outcome.settled:
          settle(state, outcome)
          save(path, state)
          report(state, "settled")
        elif outcome.state == "persistence_error":
          raise newException(IOError, "receipt persistence failed; this job requires reconciliation")
      elif state.pending.len > 0:
        let m = state.pending[0]
        let intent = if m.session == session: memoryIntent(m) else: ""
        if intent != "":
          state.pending.delete(0)
          state.job = RemoteJob(id: newId(), session: m.session, message: m, scope: "memory",
            memory: some(intent), created: epochTime().int64)
          save(path, state)
          let reply = memoryReply(controller.bot, m, state, intent)
          let job = state.job
          job.reply = reply
          job.lua = sayPlan(reply)
          if job.lua == "":
            settle(state, localReceipt(job.id, "not_admitted", "memory reply could not be spoken"))
          save(path, state)
          report(state, "accepted")
          attempt = 0
          sleep(1000)
          continue
        let (lua, scope, reply) =
          if m.session == session: classify(controller.bot, m, state)
          else: ("", "the original player message belongs to a previous server session", "")
        state.pending.delete(0)
        state.job = RemoteJob(id: newId(), session: m.session, message: m, lua: lua, reply: reply,
          scope: scope, created: epochTime().int64)
        if lua == "":
          settle(state, localReceipt(state.job.id, "not_admitted", scope))
        save(path, state)
        report(state, "accepted")
      attempt = 0
      sleep(1000)
    except IOError, OSError, ValueError, KeyError, HttpRequestError, TimeoutError:
      inc attempt
      connected = false
      report(state, "retry", attempt, getCurrentExceptionMsg())
      let wait = backoff(attempt)
      var slept = 0
      while slept < wait and not stopRequested:
        sleep(250)
        slept += 250
  save(path, state)
  report(state, "stopped")

proc flock(fd, op: cint): cint {.importc, header: "<sys/file.h>".}

proc main() =
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["-h", "--help"]:
    echo Usage
    return
  let command = args[0]
  if (command == "observe" and args.len != 1) or
      (command in ["goal", "message", "script"] and args.len != 3) or
      (command in ["resume", "cancel", "serve"] and args.len != 2) or
      command notin ["observe", "goal", "message", "script", "resume", "cancel", "serve"]:
    raise newException(ValueError, Usage)
  let controller = connect()
  defer: controller.http.close()
  if command == "observe":
    echo string(controller.call(HttpGet).wire)
    return
  let path = args[1]
  let lock = posix.open((path & ".lock").cstring, O_CREAT or O_RDWR, Mode(0o600))
  if lock < 0: raiseOSError(osLastError())
  defer: discard posix.close(lock)
  if flock(lock, 2 or 4) != 0: raise newException(IOError, "the controller state is in use")
  var state: ControllerState
  if command == "serve":
    if fileExists(path):
      if getFileSize(path) > 65_536: raise newException(ValueError, "controller state is too large")
      state = fromJson(readFile(path), ControllerState)
      if state.url != controller.url or state.bot != controller.bot:
        raise newException(ValueError, "this state belongs to another server or bot")
    else:
      state = ControllerState(url: controller.url, bot: controller.bot, serve: some(1))
      save(path, state)
    controller.serve(path, state)
    return
  if command in ["resume", "cancel"]:
    if getFileSize(path) > 65_536: raise newException(ValueError, "controller state is too large")
    state = fromJson(readFile(path), ControllerState)
    if state.url != controller.url or state.bot != controller.bot:
      raise newException(ValueError, "this state belongs to another server or bot")
  else:
    if fileExists(path): raise newException(ValueError, "state already exists; use resume or choose a new file")
    state = ControllerState(id: newId(), url: controller.url, bot: controller.bot)
    case command
    of "goal": state.goal = some(args[2])
    of "script":
      if getFileSize(args[2]) notin 1..8192: raise newException(ValueError, "Lua source must be 1 to 8192 bytes")
      state.lua = some(readFile(args[2]))
    of "message":
      let view = controller.call(HttpGet)
      for raw in view.messages:
        let message = fromJson(string(raw), InboxWireEntry)
        if $message.id == args[2] and message.text.isSome:
          state.goal = message.text
          break
      if state.goal.isNone: raise newException(ValueError, "the addressed message is no longer in the server's short event buffer")
    else: discard
    save(path, state)
  controller.follow(path, state, command == "cancel")

when isMainModule:
  try: main()
  except CatchableError as error:
    stderr.writeLine(error.msg)
    quit(1)
