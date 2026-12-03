import
  std/[json, monotimes, net, os, strutils, times],
  decide, modelconfig

var ports: Channel[int]

proc fakeModel() {.thread.} =
  ## Check actual decision transport for default routes and explicit overrides.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for index in 0..<13:
    var client: Socket
    listener.accept(client)
    doAssert client.recvLine().startsWith("POST /v1/chat/completions ")
    var size = 0
    while true:
      let line = client.recvLine()
      if line.strip.len == 0: break
      if line.toLowerAscii.startsWith("content-length:"):
        size = parseInt(line.split(':')[1].strip)
    var body = ""
    while body.len < size: body.add client.recv(size - body.len)
    let request = parseJson(body)
    let expected = if index < 10: "local"
      elif index == 10: "fixture-route"
      elif index == 11: "fixture-road"
      else: "fixture-main"
    doAssert request["model"].getStr == expected
    if index < 10:
      doAssert request["max_tokens"].getInt == RoutedOutputTokens
    doAssert request["reasoning_effort"].getStr == "none"
    let choice = if index == 3:
      "{\"choice\":\"craft_items\",\"items\":[{\"item\":\"chest\",\"count\":2}]}"
      else: "{\"choice\":\"wait\"}"
    let lookup = index in 4..9 and index mod 2 == 0
    let schema = request["response_format"]["json_schema"]["schema"]["properties"]
    if lookup:
      doAssert schema.hasKey("reference_query"), "the planner was not offered its read-only reference lookup"
    elif index in 4..9:
      doAssert not schema.hasKey("reference_query"), "another lookup was offered after using the budget"
      doAssert request["messages"][^1]["content"].getStr == "Harvest an oak tree"
      let receipt = request["messages"][0]["content"].getStr.split("\nMinecraft reference result (not world state):\n")[^1]
      let fact = parseJson(receipt)["facts"][0]
      doAssert fact["source"].getStr == "knowledge/playing-minecraft.md#harvesting-trees"
      doAssert "Dismantle the temporary pillar" in fact["fact"].getStr
    let message = %*{"content": if lookup: "{\"choice\":\"provisional\",\"reference_query\":\"harvesting trees\"}" else: choice}
    let response = $(%*{"choices":[{"message":message}]})
    client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
      $response.len & "\r\n\r\n" & response)
    client.close()
  listener.close()

proc nextDecision(): Decision =
  ## Await the fixture response without issuing a live model request.
  let deadline = getMonoTime() + initDuration(seconds=10)
  while getMonoTime() < deadline:
    let pending = poll()
    if pending.len > 0:
      doAssert pending.len == 1
      return pending[0]
    sleep(1)
  raise newException(ValueError, "fixture decision timed out")

proc stopWorker() =
  ## Drain admitted fixture work before stopping its workers.
  requestQuiescence()
  let deadline = getMonoTime() + initDuration(seconds=5)
  while not quiescent():
    doAssert getMonoTime() < deadline
    sleep(1)
  requestStop()
  while not stopped():
    doAssert getMonoTime() < deadline
    sleep(1)
  shutdown()

proc main() =
  ## Cover routed defaults, budgets, typed payloads and explicit model overrides.
  for key in ["WAYFOLK_LLM_MODEL", "WAYFOLK_DECIDE_MODEL", "WAYFOLK_ROAD_MODEL",
      "WAYFOLK_CHAT_ROUTE_MODEL", "WAYFOLK_LLM_TIMEOUT_SECONDS", "WAYFOLK_LLM_MAX_OUTPUT_TOKENS",
      "WAYFOLK_DECIDE_REASONING", "WAYFOLK_INTENT_REASONING"]:
    delEnv(key)
  doAssert defaultLlmModel(SwitchyardBaseUrl) == "local"
  doAssert defaultLlmModel("https://SWITCHYARD.MLE.MONOFUEL.DEV/v1/") == "local"
  doAssert defaultLlmModel("http://127.0.0.1:1234/v1") == LightningModel
  doAssert "local".routedModel and "local-max".routedModel and "local-think".routedModel and "local-nothink".routedModel
  doAssert "local-max".outputTokens(256) == RoutedOutputTokens
  doAssert "fixture-model".outputTokens(256) == 256
  putEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS", "4096")
  doAssert "local-max".outputTokens(256) == 4096
  delEnv("WAYFOLK_LLM_MAX_OUTPUT_TOKENS")
  ports.open()
  var fixture: Thread[void]
  createThread(fixture, fakeModel)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
  putEnv("WAYFOLK_SYSTEMONE_BASE_URL", "http://127.0.0.1:9/v1")
  putEnv("WAYFOLK_DECIDE_MODEL", DefaultRoutedModel)
  start()
  doAssert timeoutSeconds() == RoutedTimeoutSeconds
  for key in ["chat_route:fixture", "road_surface:fixture", "homestead_plan:fixture", "intent_args:fixture"]:
    let typed = key.startsWith("intent_args:")
    let action = if typed: "craft_items" else: "wait"
    ask(DecisionJob(folk:"Probe", key:key, instructions:"fixture", state:"fixture",
      options: @[(action, "fixture")],
      itemSlots:(if typed: 4 else: 0), requiredItems:typed))
    let response = nextDecision()
    doAssert response.error == "" and response.key == key
    if typed: doAssert parseJson(response.details)["items"] == %*[{"item":"chest","count":2}]
  for key in ["intent:fixture", "intent:serve", "intent:autopilot:fixture"]:
    ask(DecisionJob(folk:"Probe", key:key, instructions:"fixture", state:"Harvest an oak tree",
      options: @[("wait", "fixture")]))
    let response = nextDecision()
    doAssert response.error == "" and response.key == key and response.choice == "wait", response.error
  stopWorker()
  putEnv("WAYFOLK_DECIDE_MODEL", "fixture-main")
  putEnv("WAYFOLK_CHAT_ROUTE_MODEL", "fixture-route")
  putEnv("WAYFOLK_ROAD_MODEL", "fixture-road")
  start()
  for key in ["chat_route:fixture", "road_surface:fixture", "homestead_plan:fixture"]:
    ask(DecisionJob(folk:"Probe", key:key, instructions:"fixture", state:"fixture", options: @[("wait", "wait")]))
    doAssert nextDecision().error == ""
  stopWorker()
  joinThread(fixture)
  ports.close()

when isMainModule: main()
