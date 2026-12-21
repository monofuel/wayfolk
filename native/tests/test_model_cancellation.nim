import
  std/[monotimes, net, os, strutils, tempfiles, times],
  folks

var events: Channel[int]

proc acceptTurn(listener: Socket): Socket =
  ## Read one complete Responses request before declaring the provider silent.
  listener.accept(result)
  doAssert result.recvLine(timeout = 3000).startsWith("POST /v1/responses ")
  var length = 0
  while true:
    let line = result.recvLine(timeout = 3000).strip()
    if line == "": break
    if line.toLowerAscii.startsWith("content-length:"):
      length = parseInt(line.split(':')[1].strip())
  doAssert length > 0 and result.recv(length, timeout = 3000).len == length

proc silentServer(replay: bool) {.thread.} =
  ## Send neither headers nor tokens until the first connection is closed.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  events.send(listener.getLocalAddr()[1].int)
  let silent = listener.acceptTurn()
  events.send(1)
  doAssert silent.recv(1, timeout = 3000) == "", "expected the worker to close the silent socket"
  silent.close()
  if replay:
    for responseText in ["First response.", "Second response."]:
      let client = listener.acceptTurn()
      let response = """{"output":[{"type":"message","content":[{"type":"output_text","text":"""" &
        responseText & """"}]}]}"""
      client.send("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: " &
        $response.len & "\r\n\r\n" & response)
      client.close()

proc waitFor(predicate: proc(): bool, milliseconds: int) =
  ## Enforce a monotonic deadline without depending on provider timeouts.
  let deadline = getMonoTime() + initDuration(milliseconds = milliseconds)
  while not predicate():
    doAssert getMonoTime() < deadline, "worker exceeded " & $milliseconds & " ms"
    sleep(2)

proc checkInterruption(quiesce: bool) =
  ## Exercise the worker's reload or stop signal over an active silent socket.
  let scratch = createTempDir("wayfolk-model-cancel-", "")
  defer: removeDir(scratch)
  var fixture: Thread[bool]
  createThread(fixture, silentServer, quiesce)
  waitFor(proc(): bool = events.peek() > 0, 5000)
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $events.recv() & "/v1")
  putEnv("WAYFOLK_LLM_TIMEOUT_SECONDS", "30")
  start(dumpDir = scratch)
  addFolk("Probe")
  reply("Probe", "", "First", includeStatus = false)
  waitFor(proc(): bool = events.peek() > 0, 5000)
  doAssert events.recv() == 1
  if quiesce:
    reply("Probe", "", "Second", includeStatus = false)
    requestQuiescence()
    waitFor(proc(): bool = quiescent(), 1800)
    let saved = checkpoint()
    doAssert saved.jobs.len == 2 and saved.jobs[0].message == "First" and saved.jobs[1].message == "Second"
    doAssert saved.results.len == 0
    requestStop()
    waitFor(proc(): bool = stopped(), 1800)
    shutdown()
    start(dumpDir = scratch)
    requestQuiescence()
    setGeneration(2)
    restore(saved)
    resume()
    for text in ["First response.", "Second response."]:
      waitFor(proc(): bool = pendingReplies() > 0, 5000)
      let answer = takeReply()
      doAssert answer.text == text and not answer.isError and answer.generation == 2
  requestStop()
  waitFor(proc(): bool = stopped(), 1800)
  shutdown()
  joinThread(fixture)

proc main() =
  ## Verify both host lifecycle signals against the production model transport.
  events.open()
  checkInterruption(true)
  checkInterruption(false)
  events.close()

when isMainModule: main()
