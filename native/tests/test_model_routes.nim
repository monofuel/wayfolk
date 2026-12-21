import
  std/[json, monotimes, net, options, os, strutils, tables, tempfiles, times],
  folks, modelconfig, modelgate

var ports: Channel[int]

proc acceptRequest(listener: Socket): tuple[client: Socket, request: JsonNode] =
  ## Read one complete local Responses request and keep the socket open.
  listener.accept(result.client)
  doAssert result.client.recvLine(timeout = 3000).startsWith("POST /v1/responses ")
  var size = 0
  while true:
    let line = result.client.recvLine(timeout = 3000).strip()
    if line == "": break
    if line.toLowerAscii.startsWith("content-length:"):
      size = parseInt(line.split(':')[1].strip())
  result.request = parseJson(result.client.recv(size, timeout = 3000))

proc sendResponse(client: Socket, response: string) =
  ## Deliver one complete model response over the local fixture socket.
  client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
    $response.len & "\r\n\r\n" & response)
  client.close()

proc fakeModel() {.thread.} =
  ## Check alias routing before and after chat preempts an idle suggestion.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for alias in ["local", "local-max"]:
    let (suggestion, request) = listener.acceptRequest()
    doAssert request["model"].getStr == alias
    doAssert request["max_output_tokens"].getInt == 1024
    doAssert request["stream"].getBool
    doAssert request["tool_choice"].getStr == "required"
    doAssert request["tools"].len == 2 and request["tools"][1]["name"].getStr == "inspect_block_map"
    let fields = request["tools"][0]["parameters"]["properties"]
    doAssert "output item ID" in fields["name"]["description"].getStr
    doAssert "destination" notin fields and "code" notin fields
    doAssert "Probe" notin $request["input"]
    ports.send(1)
    let (client, chat) = listener.acceptRequest()
    doAssert chat["model"].getStr == alias and chat["stream"].getBool
    doAssert chat["max_output_tokens"].getInt == RoutedOutputTokens
    let response = """{"output":[{"type":"message","content":[{"type":"output_text","text":"Hello, Alex."}]}]}"""
    client.sendResponse(response)
    doAssert suggestion.recv(1, timeout = 3000) == "", "chat must close the silent idle request"
    suggestion.close()
    let (next, followup) = listener.acceptRequest()
    doAssert followup["model"].getStr == alias
    let plan = "Build a waypoint shelter.\n" & "Use stored stone. ".repeat(24)
    let arguments = $(%*{"action": "base_upkeep", "project": plan})
    let toolResponse = $(%*{"output": [{"type": "function_call", "call_id": "idle", "name": "game_action",
      "arguments": arguments}]})
    next.sendResponse(toolResponse)

proc waitFor(predicate: proc(): bool) =
  ## Cap fixture and disposal waits without contacting an external service.
  let deadline = getMonoTime() + initDuration(seconds = 8)
  while not predicate():
    doAssert getMonoTime() < deadline, "configured-route fixture timed out"
    sleep(2)

proc replyThroughWorker() =
  ## Use the real chat entry point and check the returned text.
  let scratch = createTempDir("wayfolk-model-routes-", "")
  defer: removeDir(scratch)
  start(dumpDir = scratch)
  addFolk("Probe")
  var actions = OfferedActions(available: true)
  actions.descriptions["base_upkeep"] = "sort shared supplies"
  reply("Probe", "", "Choose", includeStatus = false, storageKey = "agent:idle:1",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool = ports.peek() > 0)
  doAssert ports.recv() == 1
  # The server sends zero bytes on the first idle connection.
  reply("Probe", "", "Hello", includeStatus = false)
  waitFor(proc(): bool = pendingReplies() > 0)
  let answer = takeReply()
  doAssert not answer.isError and answer.text == "Hello, Alex.", answer.text
  var turns: seq[StorageTurn]
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:1"
  doAssert turns[0].failed and turns[0].selectedAction.isNone
  reply("Probe", "", "Choose again", includeStatus = false, storageKey = "agent:idle:2",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:2"
  let selected = turns[0].selectedAction.get()
  doAssert selected.choice == "base_upkeep"
  doAssert selected.arguments.project.get().len == 320
  doAssert '\n' notin selected.arguments.project.get()
  requestQuiescence()
  waitFor(proc(): bool = quiescent())
  requestStop()
  waitFor(proc(): bool = stopped())
  shutdown()

proc main() =
  ## Retain alias, timeout and token overrides while testing the live request shape locally.
  for key in ["WAYFOLK_LLM_MODEL", "WAYFOLK_LLM_TIMEOUT_SECONDS", "WAYFOLK_LLM_MAX_OUTPUT_TOKENS"]:
    delEnv(key)
  doAssert llmModel() == "local"
  doAssert "local".routedModel and "local-max".routedModel and "local-think".routedModel and "local-nothink".routedModel
  doAssert "fixture-model".outputTokens(256) == 256
  putEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS", "4096")
  doAssert "local-max".outputTokens(256) == 4096
  delEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS")
  ports.open()
  var fixture: Thread[void]
  createThread(fixture, fakeModel)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  doAssert llmModel() == "local"
  doAssert requestTimeout(RoutedTimeoutSeconds) == RoutedTimeoutSeconds
  replyThroughWorker()
  putEnv("WAYFOLK_LLM_MODEL", "local-max")
  replyThroughWorker()
  joinThread(fixture)
  ports.close()

when isMainModule: main()
