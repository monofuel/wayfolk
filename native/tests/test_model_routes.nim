import
  std/[json, monotimes, net, options, os, strutils, tables, tempfiles, times],
  folks, modelconfig, modelgate

var ports: Channel[int]

proc fakeModel() {.thread.} =
  ## Accept the actual Responses requests for the default and an explicit alias.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  var suggestion: Socket
  for alias in ["local", "local", "local-max", "local-max"]:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine().startsWith("POST /v1/responses ")
    var size = 0
    while true:
      let line = client.recvLine().strip()
      if line == "": break
      if line.toLowerAscii.startsWith("content-length:"):
        size = parseInt(line.split(':')[1].strip())
    let request = parseJson(client.recv(size, timeout = 3000))
    doAssert request["model"].getStr == alias
    doAssert request["max_output_tokens"].getInt == (if suggestion == nil: 1024 else: RoutedOutputTokens)
    doAssert request["stream"].getBool
    if suggestion == nil:
      doAssert request["tool_choice"].getStr == "required"
      doAssert request["tools"].len == 2 and request["tools"][1]["name"].getStr == "inspect_block_map"
      let fields = request["tools"][0]["parameters"]["properties"]
      doAssert "output item ID" in fields["name"]["description"].getStr
      doAssert "destination" notin fields and "code" notin fields
      doAssert "Probe" notin $request["input"]
      suggestion = client
      ports.send(1)
      continue
    let response = """{"output":[{"type":"message","content":[{"type":"output_text","text":"Hello, Alex."}]}]}"""
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $response.len & "\r\n\r\n" & response)
    client.close()
    let plan = "Build a waypoint shelter.\n" & "Use stored stone. ".repeat(24)
    let arguments = $(%*{"action": "base_upkeep", "project": plan})
    let toolResponse = $(%*{"output": [{"type": "function_call", "call_id": "idle", "name": "game_action",
      "arguments": arguments}]})
    suggestion.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $toolResponse.len & "\r\n\r\n" & toolResponse)
    suggestion.close()
    suggestion = nil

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
  # The server withholds the idle response until chat is answered.
  reply("Probe", "", "Hello", includeStatus = false)
  waitFor(proc(): bool = pendingReplies() > 0)
  let answer = takeReply()
  doAssert not answer.isError and answer.text == "Hello, Alex.", answer.text
  var turns: seq[StorageTurn]
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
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
