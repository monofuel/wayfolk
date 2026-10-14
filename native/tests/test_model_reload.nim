import
  std/[json, monotimes, net, os, strutils, times],
  decide

var
  ports: Channel[int]
  requests: Channel[int]
  received: seq[Decision]

proc fakeModel() {.thread.} =
  let listener = newSocket()
  listener.setSockOpt(OptReuseAddr, true)
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  ports.send(listener.getLocalAddr()[1].int)
  for i in 0 ..< 3:
    var client: Socket
    listener.accept(client)
    var size = 0
    while true:
      let line = client.recvLine()
      if line.strip().len == 0: break
      if line.toLowerAscii().startsWith("content-length:"):
        size = parseInt(line.split(':')[1].strip())
    var body = ""
    while body.len < size:
      body.add client.recv(size - body.len)
    requests.send(i)
    if i == 0: sleep(6000)
    elif i == 2: sleep(2000)
    let response = if i == 1: "{\"error\":\"fixture failure\"}"
      else: "{\"choices\":[{\"message\":{\"content\":\"{\\\"choice\\\":\\\"stay\\\"}\"}}]}"
    try:
      client.send("HTTP/1.1 " & (if i == 1: "500 Error" else: "200 OK") &
        "\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
        $response.len & "\r\n\r\n" & response)
    except OSError:
      discard
    client.close()
  listener.close()

proc stopWorker() =
  requestQuiescence()
  while not quiescent(): sleep(1)
  requestStop()
  while not stopped(): sleep(1)
  shutdown()

proc nextDecision(): Decision =
  let deadline = getMonoTime() + initDuration(seconds = 12)
  while getMonoTime() < deadline:
    received.add poll()
    if received.len > 0:
      result = received[0]
      received.delete(0)
      return
    sleep(1)
  raise newException(ValueError, "fake model produced no result")

ports.open()
requests.open()
var fixture: Thread[void]
createThread(fixture, fakeModel)
let port = ports.recv()
putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $port & "/v1")
putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "10")
putEnv("WAYFOLK_DECIDE_MODEL", "nvidia/nemotron-3.5-lightning-30b-a3b@q8_0")
start()
let job = DecisionJob(folk: "Probe", key: "intent", instructions: "fixture",
  state: "fixture", options: @[("stay", "stay here")])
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
let second = nextDecision()
doAssert second.error != ""
requestQuiescence()
while not quiescent(): sleep(1)
let saved = exportState()
doAssert saved["jobs"].len == 0
stopWorker()

putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "1")
start()
ask(job)
doAssert requests.recv() == 2
let timeout = nextDecision()
doAssert timeout.error != ""
stopWorker()
joinThread(fixture)
ports.close()
requests.close()
