## Off-server reference controller. Its local checkpoint owns the natural goal
## and the exact Lua that was submitted, including across HTTP interruptions.
import std/[httpclient, json, monotimes, os, posix, strutils, sysrand, tempfiles, times, uri]
import boundedjson, decide

const
  Usage = """
wayfolk-remote observe
wayfolk-remote goal STATE "Gather eight spruce logs and put them in Wood storage"
wayfolk-remote message STATE MESSAGE_ID
wayfolk-remote script STATE PLAN.lua
wayfolk-remote resume STATE
wayfolk-remote cancel STATE
"""

type Controller = object
  url, bot: string
  http: HttpClient

proc call(controller: Controller, httpMethod: HttpMethod, id = "", source = ""): JsonNode =
  let path = controller.url & "/v1/bots/" & controller.bot & (if id == "": "" else: "/jobs/" & id)
  let response = controller.http.request(path, httpMethod, source)
  result = parseBoundedJson(response.body, 65_536, 16, 2048)
  if response.code.int notin 200..299 and not (httpMethod == HttpDelete and response.code == Http404):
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

proc flock(fd, op: cint): cint {.importc, header: "<sys/file.h>".}

proc main() =
  let args = commandLineParams()
  if args.len == 0 or args[0] in ["-h", "--help"]:
    echo Usage
    return
  let command = args[0]
  if (command == "observe" and args.len != 1) or
      (command in ["goal", "message", "script"] and args.len != 3) or
      (command in ["resume", "cancel"] and args.len != 2) or
      command notin ["observe", "goal", "message", "script", "resume", "cancel"]:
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
