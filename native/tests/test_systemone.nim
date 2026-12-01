import
  std/[json, monotimes, net, os, strutils, times],
  decide

var
  ports: Channel[int]
  requests: Channel[int]

proc fakeModel() {.thread.} =
  ## Serve decision and chat endpoints while checking their request shapes.
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  let chatListener = newSocket()
  chatListener.bindAddr(Port(0), "127.0.0.1")
  chatListener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  ports.send(chatListener.getLocalAddr()[1].int)
  for i in 0 .. 7:
    var client: Socket
    if i == 6: chatListener.accept(client)
    else: listener.accept(client)
    let path = client.recvLine()
    var size = 0
    while true:
      let line = client.recvLine()
      if line.strip.len == 0: break
      if line.toLowerAscii.startsWith("content-length:"):
        size = parseInt(line.split(':')[1].strip)
    var body = ""
    while body.len < size: body.add client.recv(size - body.len)
    let request = parseJson(body)
    if i == 6:
      doAssert path.startsWith("POST /v1/chat/completions ")
      doAssert request["model"].getStr == "local"
      doAssert request["max_tokens"].getInt >= 4096
      doAssert request["reasoning_effort"].getStr == "none"
    else:
      doAssert path.startsWith("POST /v1/systemone ")
      doAssert request["model"].getStr == "kev-4b"
      doAssert request["state"].getStr == "fixture state"
      let question = request["questions"]["decision"]
      doAssert question["type"].getStr == "choice"
      doAssert question["instructions"].getStr.contains("fixture instruction")
      doAssert question["criteria"] == %*{"stay": "wait here", "follow": "walk after the player"}
      doAssert not request.hasKey("messages")
    requests.send(i)
    if i == 0: sleep(6000)
    elif i == 7: sleep(2000)
    var answer = %*{"type": "choice", "choice": "stay", "confidence": 0.8,
      "probabilities": {"stay": 0.8, "follow": 0.2}}
    if i == 1: answer["choice"] = %"unknown"
    elif i == 2: answer = newJNull()
    elif i == 3: answer["confidence"] = %1.5
    elif i == 4: answer["probabilities"]["stay"] = %1.2
    let response = if i == 5: "{\"error\":\"fixture failure\"}"
      elif i == 6: "{\"choices\":[{\"message\":{\"content\":\"{\\\"choice\\\":\\\"follow\\\"}\"}}]}"
      else: $(%*{"model": "kev-4b", "answers": {"decision": answer}})
    try:
      client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
        $response.len & "\r\n\r\n" & response)
    except OSError:
      discard
    client.close()
  listener.close()
  chatListener.close()

proc stopWorker() =
  ## Stop only after the worker has finished its active request.
  requestQuiescence()
  while not quiescent(): sleep(1)
  requestStop()
  while not stopped(): sleep(1)
  shutdown()

proc nextDecision(): Decision =
  ## Await one result with a bounded observation deadline.
  let deadline = getMonoTime() + initDuration(seconds = 12)
  while getMonoTime() < deadline:
    let results = poll()
    if results.len > 0:
      doAssert results.len == 1
      return results[0]
    sleep(1)
  raise newException(ValueError, "fixture model produced no decision")

ports.open()
requests.open()
var fixture: Thread[void]
createThread(fixture, fakeModel)
let systemOnePort = ports.recv()
let chatPort = ports.recv()
putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $chatPort & "/v1")
putEnv("WAYFOLK_SYSTEMONE_BASE_URL", "http://127.0.0.1:" & $systemOnePort & "/v1")
putEnv("WAYFOLK_DECIDE_MODEL", "local")
putEnv("WAYFOLK_ROAD_MODEL", "kev-4b")
putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "10")
start()
let job = DecisionJob(folk: "Probe", key: "road_surface:fixture",
  instructions: "fixture instruction", state: "fixture state",
  options: @[("stay", "wait here"), ("follow", "walk after the player")])
ask(job)
doAssert requests.recv() == 0
ask(job)
requestQuiescence()
let deadline = getMonoTime() + initDuration(seconds = 5)
var ticks = 0
while getMonoTime() < deadline:
  doAssert not quiescent()
  inc ticks
  sleep(5)
doAssert ticks > 500
let first = nextDecision()
doAssert first.choice == "stay" and first.error == ""
doAssert quiescent()
let queued = exportState()
doAssert queued["jobs"].len == 1
resume()
doAssert requests.recv() == 1
doAssert nextDecision().error != ""
for i in 2 .. 6:
  var request = job
  if i == 6: request.key = "homestead_plan:fixture"
  ask(request)
  doAssert requests.recv() == i
  let response = nextDecision()
  if i == 6: doAssert response.choice == "follow" and response.error == ""
  else: doAssert response.choice == "" and response.error != ""
stopWorker()
putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "1")
start()
ask(job)
doAssert requests.recv() == 7
doAssert nextDecision().error != ""
stopWorker()
joinThread(fixture)
ports.close()
requests.close()
