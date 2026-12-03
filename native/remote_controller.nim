## Off-server reference controller. Its local checkpoint owns the natural goal
## and the exact Lua that was submitted, including across HTTP interruptions.
import std/[httpclient, net, json, monotimes, os, posix, strutils, sysrand, tempfiles, times, uri]
import boundedjson, decide, folks, remote_inbox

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

type Controller = object
  url, bot: string
  http: HttpClient

proc call(controller: Controller, httpMethod: HttpMethod, id = "", source = "", query = "",
    event = ""): JsonNode =
  let path = controller.url & "/v1/bots/" & controller.bot & (if id == "": "" else: "/jobs/" & id) & query
  var headers: HttpHeaders = nil
  if event != "":
    headers = newHttpHeaders({"X-Wayfolk-Event": event})
  let response = controller.http.request(path, httpMethod, source, headers)
  result = parseBoundedJson(response.body, 65_536, 16, 2048)
  if response.code.int notin 200..299 and not (id != "" and response.code == Http404) and
      not (event != "" and response.code == Http409 and result{"state"}.getStr in ["event_unavailable", "conflict"]):
    raise newException(IOError, result{"state"}.getStr & " " & result{"reason"}.getStr)
  if result{"version"}.getInt != 1:
    raise newException(IOError, "unsupported Wayfolk remote protocol version")

proc connect(): Controller =
  result.url = getEnv("WAYFOLK_REMOTE_URL", "http://127.0.0.1:8787").strip(trailing=true, leading=false, chars={'/'})
  result.bot = getEnv("WAYFOLK_REMOTE_BOT")
  let url = parseUri(result.url)
  let token = getEnv("WAYFOLK_REMOTE_TOKEN")
  if url.scheme != "https" and (url.scheme != "http" or url.hostname notin ["127.0.0.1", "localhost", "::1"]):
    raise newException(ValueError, "use an HTTPS endpoint or a loopback HTTP tunnel")
  if token == "" or result.bot.len notin 1..16 or not result.bot.allCharsInSet({'A'..'Z','a'..'z','0'..'9','_'}):
    raise newException(ValueError, "set WAYFOLK_REMOTE_BOT and WAYFOLK_REMOTE_TOKEN")
  result.http = newHttpClient(maxRedirects=0, timeout=10_000)
  result.http.headers = newHttpHeaders({"Authorization": "Bearer " & token, "Content-Type": "text/plain; charset=utf-8"})

proc newId(): string =
  for b in urandom(16): result.add toHex(b, 2).toLowerAscii()

proc save(path: string, state: JsonNode) =
  let (file, temp) = createTempFile(".remote-", ".json", path.absolutePath.parentDir)
  try:
    try:
      file.write($state & "\n")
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
    instructions: "Use gather_wood only for a request to collect one specified vanilla type and exact quantity of logs and deliver it to shared Wood storage. " &
      "Use the vanilla log item ID and requested quantity. Do not convert another goal to this task, invent a quantity or substitute an output. " &
      "If a required detail is missing or the outcome needs anything else, use unsupported with items=[].",
    options: @[("gather_wood", "Collect and deliver the specified logs to Wood storage"), ("unsupported", "Missing details or a different outcome")])
  let deadline = getMonoTime() + initDuration(seconds=decide.timeoutSeconds()+10)
  while getMonoTime() < deadline:
    for answer in decide.poll():
      if answer.error != "": raise newException(ValueError, answer.error)
      if answer.choice != "gather_wood":
        raise newException(ValueError, "the reference controller needs a log species, quantity and Wood delivery goal")
      let args = parseJson(answer.details)
      if args["items"].len != 1 or args["malformed"].getInt != 0:
        raise newException(ValueError, "the model did not return one exact item and quantity")
      let item = args["items"][0]["item"].getStr
      if item notin ["oak_log", "spruce_log", "birch_log", "jungle_log", "acacia_log", "dark_oak_log", "mangrove_log", "cherry_log"]:
        raise newException(ValueError, "the requested log is unsupported")
      return "gather_wood(" & $(%item[0..^5]) & ", " & $args["items"][0]["count"] & ", \"wood\")"
    sleep(50)
  raise newException(IOError, "the configured decision service did not return before its deadline")

proc follow(controller: Controller, path: string, state: JsonNode, cancellation: bool) =
  let id = state["id"].getStr
  if state.hasKey("outcome"):
    echo state["outcome"]
    return
  if not state.hasKey("lua"):
    if cancellation:
      state["outcome"] = %*{"id": id, "state": "cancelled", "reason": "cancelled before submission"}
      save(path, state)
      echo state["outcome"]
      return
    state["lua"] = %interpret(controller.bot, state["goal"].getStr)
    save(path, state)
  var outcome = controller.call(if cancellation: HttpDelete else: HttpPut, id,
    if cancellation: "" else: state["lua"].getStr)
  if cancellation and outcome["state"].getStr == "not_found":
    outcome = %*{"id": id, "state": "cancelled", "reason": "cancelled before submission"}
  let deadline = getMonoTime() + initDuration(minutes=11)
  while outcome["state"].getStr in ["queued", "running"]:
    if getMonoTime() >= deadline:
      raise newException(IOError, "still in progress; resume with the same state file")
    sleep(1000)
    outcome = controller.call(HttpGet, id)
  if outcome["state"].getStr != "persistence_error":
    state["outcome"] = outcome
    save(path, state)
  echo outcome

var stopRequested {.volatile.} = false
proc onTerm(sig: cint) {.noconv.} = stopRequested = true

proc report(state: JsonNode, status: string, retry = 0, detail = "") =
  ## One bounded status line; never includes message text or private history.
  var line = %*{"state": status, "retry": retry, "at": epochTime().int}
  if not state{"job"}.isNil and state["job"].kind == JObject:
    line["job"] = state["job"]["id"]
    line["age"] = %(epochTime().int - state["job"]{"created"}.getInt)
    if state["job"].hasKey("outcome"): line["outcome"] = state["job"]["outcome"]{"state"}
  if detail != "": line["detail"] = %detail[0 ..< min(detail.len, 160)]
  echo line

proc backoff(attempt: int): int = min(60_000, 1000 shl min(attempt, 6))

proc classify(bot: string, m: InboxMessage, state: JsonNode): tuple[lua, scope, reply: string] =
  ## Structured capability selection. Returns empty lua with a scope reason when
  ## nothing safe can be issued; never reinterprets as a different goal.
  decide.ask DecisionJob(folk: bot, key: "intent:serve", state: m.text, itemSlots: MaxCraftOutputs,
    nameField: true, structureField: true,
    instructions: "Choose the capability that matches the player's whole request. chat: conversation or a question with no world action. " &
      "craft_items: craft exact ordinary vanilla item IDs and quantities the player named. gather_wood: collect one vanilla log type and exact quantity for shared Wood storage. " &
      "mine_ore: mine the named fresh drops, such as diamond or raw_iron, in the bot's area and store the actual drops. Use 8 only if no quantity was requested. " &
      "build_structure: build the requested shape with the exact stated dimensions and one material item; a pyramid without dimensions uses a 5 by 5 base and height 3. " &
      "Use structure=null for other actions. Use name only for a separately named site or destination; otherwise name is empty and the server handles the player's observed position or typed coordinates. " &
      "Never invent items or quantities, never substitute an output. If the request needs anything else, use unsupported with items=[].",
    options: @[("chat", "Reply in chat only"), ("craft_items", "Craft the named items"),
      ("gather_wood", "Collect and deliver logs to Wood storage"), ("mine_ore", "Mine fresh drops and store them"),
      ("build_structure", "Build a pyramid, platform or wall at the original site"),
      ("unsupported", "A different or underspecified outcome")])
  let deadline = getMonoTime() + initDuration(seconds=decide.timeoutSeconds()+10)
  while getMonoTime() < deadline and not stopRequested:
    for answer in decide.poll():
      if answer.error != "": raise newException(IOError, "configured decision service did not return a usable decision")
      let details = if answer.details == "": newJObject() else: parseJson(answer.details)
      case answer.choice
      of "chat":
        folks.restoreConversation(bot, m.recipient, state.conversation(m.recipient))
        folks.reply(bot, "", message = m.text, includeStatus = false, recipient = m.recipient,
          actor = m.actor, speaker = m.sender, referenceOnly = true)
        let replyDeadline = getMonoTime() + initDuration(seconds=decide.timeoutSeconds()+10)
        while getMonoTime() < replyDeadline and not stopRequested:
          if folks.pendingReplies() > 0:
            let r = folks.takeReply()
            if r.isError: raise newException(IOError, "chat reply failed")
            return (sayPlan(r.text), "chat", r.text)
          sleep(50)
        raise newException(IOError, "chat reply did not return before its deadline")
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
  raise newException(IOError, "the configured decision service did not return before its deadline")

const MemoryHint = "Only memory tools exist in this conversation; you cannot observe the world, positions or inventories. " &
  "This controller has no server-authenticated speaker coordinates, so a place-relative memory (here, this spot) is unsupported; " &
  "say so instead of guessing. Use only the memory tool results to state what changed."

proc memoryReply(bot: string, m: InboxMessage, state: JsonNode, intent: string): string =
  ## One bounded memory-only turn through the shared chat loop. Mutation is
  ## confirmed only by a tool result inside folks; text alone changes nothing.
  folks.restoreConversation(bot, m.recipient, state.conversation(m.recipient))
  folks.reply(bot, MemoryHint, message = m.text, includeStatus = false, requireObservation = true,
    recipient = m.recipient, actor = m.actor, memoryAccess = memoryAccess(intent), speaker = m.sender,
    memoryOnly = true)
  let deadline = getMonoTime() + initDuration(seconds=decide.timeoutSeconds()+10)
  while getMonoTime() < deadline and not stopRequested:
    if folks.pendingReplies() > 0:
      let r = folks.takeReply()
      if r.isError: raise newException(IOError, "memory reply failed")
      return r.text
    sleep(50)
  raise newException(IOError, "memory reply did not return before its deadline")

proc settle(state: JsonNode, outcome: JsonNode) =
  let job = state["job"]
  job["outcome"] = outcome
  job["settled"] = %true
  let reply = job{"reply"}.getStr
  if reply != "" and outcome{"state"}.getStr == "done":
    state.remember(job["message"]{"recipient"}.getStr, "<" & state["bot"].getStr & "> " & reply)

proc settled(outcome: JsonNode): bool =
  outcome{"state"}.getStr notin ["queued", "running", "persistence_error"]

proc restoreOrRead(controller: Controller, path: string, state, job: JsonNode, session: string): JsonNode =
  let id = job["id"].getStr
  if job.hasKey("cancel"):
    result = controller.call(HttpDelete, id)
    if result["state"].getStr == "not_found":
      return %*{"id": id, "state": "cancelled", "reason": "no matching admission"}
    return
  let originalSession = job["session"].getStr
  if job{"submitted"}.getBool:
    result = controller.call(HttpGet, id)
    if result["state"].getStr != "not_found": return
  if originalSession != session:
    return %*{"id": id, "state": "unknown", "reason": "the server restarted without an outcome for the original job"}
  job["submitted"] = %true
  save(path, state)
  result = controller.call(HttpPut, id, job["lua"].getStr,
    event = eventHeader(originalSession, $job["message"]["id"].getBiggestInt))

proc serve(controller: Controller, path: string, state: JsonNode) =
  ## Persistent loop: poll inbox, stop/cancel authority, one job at a time,
  ## durable submit-before-PUT and GET reconciliation before any reissue.
  signal(SIGTERM, onTerm)
  signal(SIGINT, onTerm)
  if not state.hasKey("history"): state["history"] = newJArray()
  if not state.hasKey("pending"): state["pending"] = newJArray()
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
      if view{"state"}.getStr != "online":
        raise newException(IOError, "dedicated bot is offline")
      if view{"inbox"}.getInt != 1:
        raise newException(IOError, "server lacks the addressed inbox protocol")
      let absorbed = absorb(state, view)
      let session = view{"session"}.getStr
      if absorbed.overflow: report(state, "inbox_overflow", 0, "messages were dropped before this controller read them")
      for m in absorbed.fresh:
        let line = "<" & m.sender & "> " & m.text
        remember(state, m.recipient, line)
        let word = control(m.text)
        let job = state{"job"}
        if word != "":
          if not job.isNil and job.kind == JObject and not job{"settled"}.getBool and mayStop(job, m):
            job["cancel"] = %*{"by": m.actor, "word": word}
          if m.mayCommand:
            var retained = newJArray()
            for queued in state["pending"]:
              if m.actor != queued{"actor"}.getStr and m.authority != "owner": retained.add queued
            state["pending"] = retained
          continue
        if m.mayCommand:
          if state["pending"].len < 8: state["pending"].add %m
          else: report(state, "inbox_full", 0, "an addressed message exceeded the eight-item pending limit")
      if absorbed.established or absorbed.fresh.len > 0: save(path, state)
      if not connected:
        connected = true
        report(state, "connected")
      let job = state{"job"}
      if not job.isNil and job.kind == JObject and not job{"settled"}.getBool and
          job.hasKey("memory") and job["lua"].getStr == "":
        # A crash after the durable marker never re-runs the mutation.
        settle(state, %*{"state": "unknown", "reason": "memory turn was interrupted; recall to check it"})
        save(path, state)
        report(state, "settled")
      elif not job.isNil and job.kind == JObject and not job{"settled"}.getBool:
        let outcome = controller.restoreOrRead(path, state, job, session)
        if outcome.settled:
          settle(state, outcome)
          save(path, state)
          report(state, "settled")
        elif outcome{"state"}.getStr == "persistence_error":
          raise newException(IOError, "receipt persistence failed; this job requires reconciliation")
      elif state["pending"].len > 0:
        let m = state["pending"][0].toMessage
        let intent = if m.session == session: memoryIntent(m) else: ""
        if intent != "":
          state["pending"].elems.delete(0)
          state["job"] = %*{"id": newId(), "session": m.session, "message": %m, "lua": "", "reply": "",
            "scope": "memory", "memory": intent, "created": epochTime().int, "submitted": false}
          save(path, state)
          let reply = memoryReply(controller.bot, m, state, intent)
          let job = state["job"]
          job["reply"] = %reply
          job["lua"] = %sayPlan(reply)
          if job["lua"].getStr == "":
            settle(state, %*{"state": "not_admitted", "reason": "memory reply could not be spoken"})
          save(path, state)
          report(state, "accepted")
          attempt = 0
          sleep(1000)
          continue
        let (lua, scope, reply) =
          if m.session == session: classify(controller.bot, m, state)
          else: ("", "the original player message belongs to a previous server session", "")
        state["pending"].elems.delete(0)
        state["job"] = %*{"id": newId(), "session": m.session, "message": %m, "lua": lua, "reply": reply,
          "scope": scope, "created": epochTime().int, "submitted": false}
        if lua == "":
          settle(state, %*{"state": "not_admitted", "reason": scope})
        save(path, state)
        report(state, "accepted")
      attempt = 0
      sleep(1000)
    except IOError, OSError, ValueError, JsonParsingError, KeyError, HttpRequestError, TimeoutError:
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
    echo controller.call(HttpGet)
    return
  let path = args[1]
  let lock = posix.open((path & ".lock").cstring, O_CREAT or O_RDWR, Mode(0o600))
  if lock < 0: raiseOSError(osLastError())
  defer: discard posix.close(lock)
  if flock(lock, 2 or 4) != 0: raise newException(IOError, "the controller state is in use")
  var state: JsonNode
  if command == "serve":
    if fileExists(path):
      if getFileSize(path) > 65_536: raise newException(ValueError, "controller state is too large")
      state = parseBoundedJson(readFile(path), 65_536, 16, 2048)
      if state["url"].getStr != controller.url or state["bot"].getStr != controller.bot:
        raise newException(ValueError, "this state belongs to another server or bot")
    else:
      state = %*{"url": controller.url, "bot": controller.bot, "serve": 1}
      save(path, state)
    controller.serve(path, state)
    return
  if command in ["resume", "cancel"]:
    if getFileSize(path) > 65_536: raise newException(ValueError, "controller state is too large")
    state = parseBoundedJson(readFile(path), 65_536, 16, 2048)
    if state["url"].getStr != controller.url or state["bot"].getStr != controller.bot:
      raise newException(ValueError, "this state belongs to another server or bot")
  else:
    if fileExists(path): raise newException(ValueError, "state already exists; use resume or choose a new file")
    state = %*{"id": newId(), "url": controller.url, "bot": controller.bot}
    case command
    of "goal": state["goal"] = %args[2]
    of "script":
      if getFileSize(args[2]) notin 1..8192: raise newException(ValueError, "Lua source must be 1 to 8192 bytes")
      state["lua"] = %readFile(args[2])
    of "message":
      let view = controller.call(HttpGet)
      for message in view["messages"]:
        if $message["id"] == args[2]:
          state["goal"] = message["text"]
          break
      if not state.hasKey("goal"): raise newException(ValueError, "the addressed message is no longer in the server's short event buffer")
    else: discard
    save(path, state)
  controller.follow(path, state, command == "cancel")

when isMainModule:
  try: main()
  except CatchableError as error:
    stderr.writeLine(error.msg)
    quit(1)
