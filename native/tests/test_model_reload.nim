import
  std/[json, monotimes, nativesockets, net, os, strutils, times],
  decide

const
  FixtureModel = "fixture-reload"
  HeldPrompt = "held background decision"
  ChatPrompt = "chat classification"
  FailedPrompt = "restored background decision"
  SlowPrompt = "decision over its deadline"

var
  ports: Channel[int]
  held: Channel[bool]
  release: Channel[bool]
  received: seq[Decision]

proc acceptRequest(listener: Socket): tuple[client: Socket, prompt: string] =
  ## Validate the same endpoint and model on both worker connections.
  var ready = @[listener.getFd()]
  doAssert selectRead(ready, 12000) > 0, "fixture did not receive the expected request"
  listener.accept(result.client)
  doAssert result.client.recvLine(timeout = 3000).startsWith("POST /v1/chat/completions ")
  var size = 0
  while true:
    let line = result.client.recvLine(timeout = 3000)
    if line.strip().len == 0: break
    if line.toLowerAscii().startsWith("content-length:"):
      size = parseInt(line.split(':')[1].strip())
  doAssert size > 0
  let request = parseJson(result.client.recv(size, timeout = 3000))
  doAssert request["model"].getStr == FixtureModel, "worker ignored the shared model"
  result.prompt = request["messages"][^1]["content"].getStr

proc sendResponse(client: Socket, fail = false) =
  let response = if fail: "{\"error\":\"fixture failure\"}"
    else: $(%*{"choices": [{"message": {"content": "{\"choice\":\"stay\"}"}}]})
  client.send("HTTP/1.1 " & (if fail: "500 Error" else: "200 OK") &
    "\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
    $response.len & "\r\n\r\n" & response)
  client.close()

proc fakeModel() {.thread.} =
  let listener = newSocket()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)

  let background = listener.acceptRequest()
  doAssert background.prompt == HeldPrompt
  held.send(true)
  # Keep this socket unanswered until the other worker has completed a real
  # request on the same listener and the caller has requested quiescence.
  let chat = listener.acceptRequest()
  doAssert chat.prompt == ChatPrompt
  chat.client.sendResponse()
  discard release.recv()
  background.client.sendResponse()

  # Both restored jobs run independently; either connection can arrive first.
  var sawChat, sawFailure: bool
  for _ in 0 ..< 2:
    let request = listener.acceptRequest()
    case request.prompt
    of ChatPrompt:
      sawChat = true
      request.client.sendResponse()
    of FailedPrompt:
      sawFailure = true
      request.client.sendResponse(fail = true)
    else:
      doAssert false, "unexpected restored request: " & request.prompt
  doAssert sawChat and sawFailure

  let slow = listener.acceptRequest()
  doAssert slow.prompt == SlowPrompt
  sleep(2000)
  slow.client.close()
  listener.close()

proc waitUntil(test: proc(): bool, failure: string, seconds = 12) =
  let deadline = getMonoTime() + initDuration(seconds = seconds)
  while not test():
    doAssert getMonoTime() < deadline, failure
    sleep(1)

proc stopWorker() =
  requestQuiescence()
  waitUntil(quiescent, "decision workers did not quiesce")
  requestStop()
  waitUntil(stopped, "decision workers did not stop")
  shutdown()

proc nextDecision(seconds = 12): Decision =
  waitUntil(proc(): bool =
    received.add poll()
    received.len > 0, "fake model produced no result", seconds)
  result = received[0]
  received.delete(0)

ports.open()
held.open()
release.open()
var fixture: Thread[void]
createThread(fixture, fakeModel)
putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $ports.recv() & "/v1")
putEnv("WAYFOLK_LLM_API_KEY", "none")
putEnv("WAYFOLK_LLM_MODEL", FixtureModel)
putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "10")
start()
let job = DecisionJob(folk: "Probe", key: "homestead_plan:fixture", instructions: "fixture",
  state: HeldPrompt, options: @[("stay", "stay here")])
ask(job)
waitUntil(proc(): bool = held.tryRecv().dataAvailable, "background request did not reach the fixture")
var chatJob = job
chatJob.key = "intent:fixture"
chatJob.state = ChatPrompt
ask(chatJob)
let classified = nextDecision(seconds = 3)
doAssert classified.key == chatJob.key and classified.choice == "stay" and classified.error == "",
  "foreground decision waited behind background planning or failed: " & classified.error

requestQuiescence()
doAssert not quiescent(), "the background request was not held"
var failingJob = job
failingJob.state = FailedPrompt
ask(failingJob)
ask(chatJob)
release.send(true)
let first = nextDecision()
doAssert first.key == job.key and first.choice == "stay" and first.error == ""
waitUntil(quiescent, "released request did not quiesce")
let queued = exportState()
doAssert queued["jobs"].len == 2 and queued["results"].len == 0
doAssert queued["jobs"][0]["key"].getStr == job.key
doAssert queued["jobs"][1]["key"].getStr == chatJob.key
doAssert queued["jobs"][0]["options"][0] == %*{"key":"stay","description":"stay here"},
  "the saved option must retain the existing checkpoint format"
stopWorker()

setGeneration(2)
start()
requestQuiescence()
waitUntil(quiescent, "restarted worker did not quiesce")
importState(queued)
let restored = exportState()
let expected = queued.copy()
for pending in expected["jobs"]: pending["generation"] = %2
doAssert restored == expected
resume()
var sawChat, sawFailure: bool
for _ in 0 ..< 2:
  let second = nextDecision()
  doAssert second.generation == 2
  if second.key == chatJob.key:
    doAssert second.choice == "stay" and second.error == ""
    sawChat = true
  else:
    doAssert second.key == job.key and second.error != ""
    sawFailure = true
doAssert sawChat and sawFailure
requestQuiescence()
waitUntil(quiescent, "restored requests did not quiesce")
let saved = exportState()
doAssert saved["jobs"].len == 0 and saved["results"].len == 0
stopWorker()

putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "1")
start()
var slowJob = job
slowJob.state = SlowPrompt
ask(slowJob)
let timeout = nextDecision()
let message = timeout.error.toLowerAscii
doAssert timeout.key == slowJob.key and ("timeout" in message or "timed out" in message), timeout.error
stopWorker()
joinThread(fixture)
ports.close()
held.close()
release.close()
