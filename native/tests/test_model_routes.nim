import
  std/[json, monotimes, net, options, os, strutils, tables, tempfiles, times],
  folks, folks/exchange, modelconfig, modelgate

var ports: Channel[int]

const
  FixtureActor = "00000000-0000-4000-8000-000000000001"
  FixtureReply = """{"output":[{"type":"message","content":[{"type":"output_text","text":"Hello, Alex."}]}]}"""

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

proc sendSseDrop(client: Socket, eventName: string) =
  ## Simulate an OpenRouter/provider transient stream drop (response.incomplete / response.failed).
  let body = "event: " & eventName & "\n" &
    "data: {\"type\":\"" & eventName & "\",\"response\":{\"status\":\"incomplete\"}}\n\n"
  client.send("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\nContent-Length: " &
    $body.len & "\r\n\r\n" & body)
  client.close()

proc sendCall(client: Socket, name: string, arguments: JsonNode) =
  ## Send one tool call through the normal provider response decoder.
  let response = %*{"output": [{"type": "function_call", "call_id": "fixture",
    "name": name, "arguments": $arguments}]}
  client.sendResponse($response)

proc checkPrefix(expected, request: JsonNode) =
  ## Compare the serialized tool list and the leading system message separately from live context.
  doAssert $request["tools"] == $expected["tools"]
  doAssert $request["input"][0] == $expected["input"][0]

proc fakeModel() {.thread.} =
  ## Exercise stable schemas and execution checks through the real worker.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for alias in ["local", "local-max"]:
    let (suggestion, request) = listener.acceptRequest()
    doAssert request["model"].getStr == alias
    doAssert request["max_output_tokens"].getInt == 2048
    doAssert request["stream"].getBool
    doAssert request["tool_choice"].getStr == "required"
    doAssert request["tools"].len == 3
    doAssert request["tools"][0]["name"].getStr == "inspect_block_map"
    doAssert request["tools"][1]["name"].getStr == "build_design"
    let designProps = request["tools"][1]["parameters"]["properties"]["design"]["properties"]
    doAssert designProps["palette"]["maxItems"].getInt == 12
    doAssert designProps["layers"]["maxItems"].getInt == 10
    let sysText = $request["input"][0]
    doAssert "Raw copper smelts into copper_ingot" in sysText
    doAssert "transition to a distinct next project" in sysText
    doAssert "upkeep stocks bread in shared Food" in sysText
    doAssert "place_sign" in sysText
    doAssert "build_road" in sysText
    doAssert request["tools"][2]["name"].getStr == "game_action"
    let fields = request["tools"][2]["parameters"]["properties"]
    doAssert "output item ID" in fields["name"]["description"].getStr
    doAssert fields["count"]["maximum"].getInt == 64,
      "idle drop_item count must allow up to MaxRequestedCount (64)"
    doAssert "destination" notin fields and "code" notin fields
    doAssert "Probe" notin $request["input"]
    doAssert "- base_upkeep: sort shared supplies" in $request["input"]
    doAssert "Previous stock: unknown" notin $request["input"]
    doAssert "plan (data only): none" notin $request["input"]
    doAssert "Available clear plot: (4,70,18). Blocked build site: (5,70,20)." in $request["input"]
    doAssert "Current local block map and exact walk targets:" in $request["input"]
    ports.send(1)
    let (client, chat) = listener.acceptRequest()
    doAssert chat["model"].getStr == alias and chat["stream"].getBool
    doAssert chat["max_output_tokens"].getInt == RoutedOutputTokens
    doAssert "Available memory tools this turn: recall_memory, remember_fact, forget_fact." in $chat["input"]
    client.sendResponse(FixtureReply)
    doAssert suggestion.recv(1, timeout = 3000) == "", "chat must close the silent idle request"
    suggestion.close()
    let (next, followup) = listener.acceptRequest()
    doAssert followup["model"].getStr == alias
    checkPrefix(request, followup)
    doAssert "- walk_to: survey a supported foot cell" in $followup["input"]
    doAssert "- base_upkeep:" notin $followup["input"]
    next.sendCall("game_action", %*{"action": "base_upkeep"})
    let (retry, rejected) = listener.acceptRequest()
    checkPrefix(request, rejected)
    doAssert "the selected game action was not offered" in $rejected["input"]
    retry.sendCall("game_action", %*{"action": "walk_to", "x": -12, "z": 24})
    let (walk, badWalk) = listener.acceptRequest()
    checkPrefix(request, badWalk)
    doAssert "Walk_to needs all three coordinates" in $badWalk["input"]
    let plan = "Build a waypoint shelter.\n" & "Use stored stone. ".repeat(24)
    walk.sendCall("game_action", %*{"action": "walk_to", "project": plan, "x": -12, "y": 70, "z": 24})

    let (build, blueprint) = listener.acceptRequest()
    checkPrefix(request, blueprint)
    doAssert blueprint["max_output_tokens"].getInt == 4096
    doAssert "- build_design: build an original shelter" in $blueprint["input"]
    let design = %*{"palette": [{"symbol": "S", "item": "stone"}], "layers": [["SS", "SS"]]}
    build.sendCall("build_design", %*{"name": "shelter", "design": design, "x": -12})
    let (sail, badBuild) = listener.acceptRequest()
    checkPrefix(request, badBuild)
    doAssert "Supply all three build coordinates" in $badBuild["input"]
    sail.sendCall("game_action", %*{"action": "sail_boat", "x": -12})
    let (complete, badSail) = listener.acceptRequest()
    checkPrefix(request, badSail)
    doAssert "Sail_boat needs destination X and Z" in $badSail["input"]
    complete.sendCall("build_design", %*{"name": "shelter", "design": design})

    # Phase 2 transient stream-drop retry: response.incomplete retries cleanly to success,
    # while exhausting all retries (3x response.failed) fails honestly without looping.
    let (drop1, dropReq1) = listener.acceptRequest()
    checkPrefix(request, dropReq1)
    drop1.sendSseDrop("response.incomplete")
    let (dropRecover, dropReq2) = listener.acceptRequest()
    checkPrefix(request, dropReq2)
    dropRecover.sendCall("build_design", %*{"name": "shelter", "design": design})

    for _ in 0 .. 2:
      let (failConn, failReq) = listener.acceptRequest()
      checkPrefix(request, failReq)
      failConn.sendSseDrop("response.failed")

    # Phase 3: stringified JSON build_design and free-form place_block keep static KV-cache prefix byte-identical!
    let (strConn, strReq) = listener.acceptRequest()
    checkPrefix(request, strReq)
    strConn.sendCall("build_design", %*{
      "name": "snow_arch",
      "design": """{"palette":{"S":"minecraft:stone_bricks"},"layers":[["SS","SS"]]}"""
    })

    let (placeConn, placeReq) = listener.acceptRequest()
    checkPrefix(request, placeReq)
    doAssert "- place_block: place one carried block" in $placeReq["input"]
    placeConn.sendCall("game_action", %*{"action": "place_block", "name": "minecraft:lantern", "x": 4, "y": 71, "z": -6})

    # Phase 4: break_block and drop_item keep static KV-cache prefix byte-identical!
    let (breakConn, breakReq) = listener.acceptRequest()
    checkPrefix(request, breakReq)
    doAssert "- break_block: break one natural block" in $breakReq["input"]
    breakConn.sendCall("game_action", %*{"action": "break_block", "x": 2, "y": 71, "z": -5})

    let (dropConn, dropReq) = listener.acceptRequest()
    checkPrefix(request, dropReq)
    doAssert "- drop_item: toss a carried item" in $dropReq["input"]
    dropConn.sendCall("game_action", %*{"action": "drop_item", "name": "minecraft:LANTERN", "count": 0})

    # Phase 5: creative IdleSystemPrompt + safe use_held keep static KV-cache prefix byte-identical!
    let (useConn, useReq) = listener.acceptRequest()
    checkPrefix(request, useReq)
    doAssert "- use_held: interact safely with a block" in $useReq["input"]
    useConn.sendCall("game_action", %*{"action": "use_held", "name": "minecraft:bone_meal", "x": 3, "y": 71, "z": -5})

    let (chatAgain, changedChat) = listener.acceptRequest()
    checkPrefix(chat, changedChat)
    doAssert "- build_design: build an original shelter" in $changedChat["input"]
    doAssert "Available memory tools this turn: recall_memory." in $changedChat["input"]
    chatAgain.sendCall("remember_fact", %*{"key": "fixture", "value": "test", "scope": "shared"})
    let (chatRetry, deniedMemory) = listener.acceptRequest()
    checkPrefix(chat, deniedMemory)
    doAssert "this memory tool is unavailable for this turn" in $deniedMemory["input"]
    chatRetry.sendResponse(FixtureReply)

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
  start(dumpDir = scratch, memoryDir = scratch / "memory")
  addFolk("Probe")
  var actions = OfferedActions(available: true)
  actions.descriptions["base_upkeep"] = "sort shared supplies"
  let idleContext = "Previous stock is summarized below. Previous stock: unknown." &
    " Your previous plan (data only): none. Last plan result: unverified." &
    " Available clear plot: (4,70,18). Blocked build site: (5,70,20)." &
    "\nCurrent local block map and exact walk targets:\n{}"
  reply("Probe", idleContext, "Choose", includeStatus = false, storageKey = "agent:idle:1",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool = ports.peek() > 0)
  doAssert ports.recv() == 1
  # The server sends zero bytes on the first idle connection.
  reply("Probe", "", "Hello", includeStatus = false, agentActions = actions,
    actor = FixtureActor, canEditMemory = true)
  waitFor(proc(): bool = pendingReplies() > 0)
  let answer = takeReply()
  doAssert not answer.isError and answer.text == "Hello, Alex.", answer.text
  var turns: seq[StorageTurn]
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:1"
  doAssert turns[0].failed and turns[0].selectedAction.isNone
  actions.descriptions.del("base_upkeep")
  actions.descriptions["walk_to"] = "survey a supported foot cell"
  reply("Probe", "", "Choose again", includeStatus = false, storageKey = "agent:idle:2",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:2"
  let selected = turns[0].selectedAction.get()
  doAssert selected.choice == "walk_to"
  doAssert selected.arguments.x.get() == -12 and selected.arguments.y.get() == 70 and selected.arguments.z.get() == 24
  doAssert selected.arguments.project.get().len == 320
  doAssert '\n' notin selected.arguments.project.get()
  actions.descriptions.del("walk_to")
  actions.descriptions["build_design"] = "build an original shelter"
  actions.descriptions["sail_boat"] = "follow the shore"
  reply("Probe", "", "Choose a structure", includeStatus = false, storageKey = "agent:idle:3",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:3"
  let blueprint = turns[0].selectedAction.get()
  doAssert blueprint.choice == "build_design"
  doAssert blueprint.arguments.design.get().layers == @["SS/SS"]

  # Transient response.incomplete recovers cleanly on bounded retry.
  reply("Probe", "", "Choose after drop", includeStatus = false, storageKey = "agent:idle:4",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:4" and not turns[0].failed
  doAssert turns[0].selectedAction.isSome and turns[0].selectedAction.get().choice == "build_design"

  # Exhausted transient response.failed retries return an honest failed turn without looping.
  reply("Probe", "", "Choose persistent drop", includeStatus = false, storageKey = "agent:idle:5",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:5" and turns[0].failed and turns[0].selectedAction.isNone

  # Phase 3: stringified JSON design executes cleanly and place_block normalizes item ID with byte-identical static prefix.
  reply("Probe", "", "Choose stringified design", includeStatus = false, storageKey = "agent:idle:6",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:6" and not turns[0].failed
  doAssert turns[0].selectedAction.isSome and turns[0].selectedAction.get().choice == "build_design"
  doAssert turns[0].selectedAction.get().arguments.design.get().layers == @["SS/SS"]

  actions.descriptions["place_block"] = "place one carried block"
  reply("Probe", "", "Place decorative lantern", includeStatus = false, storageKey = "agent:idle:7",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:7" and not turns[0].failed
  let placed = turns[0].selectedAction.get()
  doAssert placed.choice == "place_block" and placed.arguments.name == "lantern" and placed.arguments.y.get() == 71
  actions.descriptions.del("place_block")

  # Phase 4: break_block and drop_item execute through the real worker with byte-identical static prefix.
  actions.descriptions["break_block"] = "break one natural block"
  reply("Probe", "", "Break clutter block", includeStatus = false, storageKey = "agent:idle:8",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:8" and not turns[0].failed
  let broke = turns[0].selectedAction.get()
  doAssert broke.choice == "break_block" and broke.arguments.x.get() == 2 and broke.arguments.z.get() == -5
  actions.descriptions.del("break_block")

  actions.descriptions["drop_item"] = "toss a carried item"
  reply("Probe", "", "Share lantern", includeStatus = false, storageKey = "agent:idle:9",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:9" and not turns[0].failed
  let dropped = turns[0].selectedAction.get()
  doAssert dropped.choice == "drop_item" and dropped.arguments.name == "lantern" and dropped.arguments.count.get() == 1
  actions.descriptions.del("drop_item")

  actions.descriptions["use_held"] = "interact safely with a block"
  reply("Probe", "", "Bonemeal garden", includeStatus = false, storageKey = "agent:idle:10",
    captureAction = true, agentActions = actions)
  waitFor(proc(): bool =
    turns = pollStorageTurns()
    turns.len > 0)
  doAssert turns.len == 1 and turns[0].key == "agent:idle:10" and not turns[0].failed
  let used = turns[0].selectedAction.get()
  doAssert used.choice == "use_held" and used.arguments.name == "bone_meal" and used.arguments.z.get() == -5
  actions.descriptions.del("use_held")

  reply("Probe", "", "Hello again", includeStatus = false, agentActions = actions, actor = FixtureActor)
  waitFor(proc(): bool = pendingReplies() > 0)
  doAssert takeReply().text == "Hello, Alex."
  doAssert not dirExists(scratch / "memory")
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

# #144: the idle system prompt must carry the P0-P3 survival interrupt stack.
doAssert IdleSystemPrompt.contains("P0") and IdleSystemPrompt.contains("P1")
doAssert IdleSystemPrompt.contains("P2") and IdleSystemPrompt.contains("P3")
doAssert IdleSystemPrompt.contains("Creeper") and IdleSystemPrompt.contains("hunger")

# #275: actionOffers warns when build_design is on cooldown in idle turns.
let noBuild = {"walk_to": "Walk", "place_block": "Place"}.toOrderedTable
let withBuild = {"walk_to": "Walk", "build_design": "Build"}.toOrderedTable
doAssert "build_design tool is on cooldown" in actionOffers(noBuild, idle = true)
doAssert "build_design tool is on cooldown" notin actionOffers(withBuild, idle = true)
doAssert "build_design tool is on cooldown" notin actionOffers(noBuild, idle = false)

when isMainModule: main()
