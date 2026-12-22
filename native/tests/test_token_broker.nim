## Verify automatic Softmax token broker lease acquisition, proactive expiry refresh,
## HTTP 409 retry, and seamless HTTP 401 self-healing through the real chat worker (#151).

import
  std/[json, monotimes, net, options, os, strutils, tempfiles, times],
  folks, token_broker

var brokerPortCh, llmPortCh: Channel[int]

proc readHttp(client: Socket): tuple[path, auth, session, body: string] =
  let reqLine = client.recvLine(timeout = 3000).strip()
  let parts = reqLine.splitWhitespace()
  if parts.len >= 2: result.path = parts[1]
  var size = 0
  while true:
    let line = client.recvLine(timeout = 3000).strip()
    if line == "": break
    let low = line.toLowerAscii()
    if low.startsWith("content-length:"):
      size = parseInt(line.split(':', 1)[1].strip())
    elif low.startsWith("authorization:"):
      result.auth = line.split(':', 1)[1].strip()
    elif low.startsWith("x-token-broker-session:"):
      result.session = line.split(':', 1)[1].strip()
  if size > 0:
    result.body = client.recv(size, timeout = 3000)

proc sendHttp(client: Socket, status, body: string, extraHeaders = "") =
  let resp = "HTTP/1.1 " & status & "\r\nContent-Type: application/json\r\n" &
    extraHeaders & "Connection: close\r\nContent-Length: " & $body.len & "\r\n\r\n" & body
  client.send(resp)
  client.close()

proc fakeBrokerThread() {.thread.} =
  ## Serves 4 requests:
  ## 1) 409 Retry-After -> forces retry backoff
  ## 2) 200 OK lease-1 (long TTL)
  ## 3) 200 OK lease-2 (triggered reactively after LLM HTTP 401; short 5s TTL to exercise proactive expiry)
  ## 4) 200 OK lease-3 (triggered proactively by expiry margin)
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  brokerPortCh.send(listener.getLocalAddr()[1].int)

  for step in 1 .. 4:
    var client: Socket
    listener.accept(client)
    let req = readHttp(client)
    doAssert req.path == "/request"
    doAssert req.auth == "Bearer tbk_testclient.secretvalue"
    doAssert req.session.len == 64
    let doc = parseJson(req.body)
    doAssert doc["scope"].getStr() == "openrouter"
    doAssert doc["session_id"].getStr().startsWith("s2-")
    if step == 1:
      sendHttp(client, "409 Conflict", """{"error":"busy"}""", "Retry-After: 1\r\n")
    elif step == 2:
      let exp = (now().utc() + initDuration(hours = 24)).format("yyyy-MM-dd'T'HH:mm:ss'Z'")
      sendHttp(client, "200 OK", $(%*{
        "status": "approved",
        "scope": "openrouter",
        "expires_at": exp,
        "ttl_seconds": 86400,
        "env": {"OPENROUTER_API_KEY": "sk-mock-lease-1"}
      }))
    elif step == 3:
      let exp = (now().utc() + initDuration(seconds = 5)).format("yyyy-MM-dd'T'HH:mm:ss'Z'")
      sendHttp(client, "200 OK", $(%*{
        "status": "approved",
        "scope": "openrouter",
        "expires_at": exp,
        "ttl_seconds": 5,
        "env": {"OPENROUTER_API_KEY": "sk-mock-lease-2"}
      }))
    else:
      let exp = (now().utc() + initDuration(hours = 169)).format("yyyy-MM-dd'T'HH:mm:ss'Z'")
      sendHttp(client, "200 OK", $(%*{
        "status": "approved",
        "scope": "openrouter",
        "expires_at": exp,
        "ttl_seconds": 608400,
        "env": {"OPENROUTER_API_KEY": "sk-mock-lease-3"}
      }))

proc fakeLlmThread() {.thread.} =
  ## Rejects lease-1 with HTTP 401, then accepts lease-2 and lease-3 cleanly.
  let listener = newSocket()
  defer: listener.close()
  listener.bindAddr(Port(0), "127.0.0.1")
  listener.listen()
  llmPortCh.send(listener.getLocalAddr()[1].int)

  # Request 1: arrives with stale lease-1 -> return HTTP 401
  block:
    var c: Socket
    listener.accept(c)
    let r = readHttp(c)
    doAssert r.path == "/v1/responses"
    doAssert r.auth == "Bearer sk-mock-lease-1", "expected lease-1, got: " & r.auth
    sendHttp(c, "401 Unauthorized", """{"error":{"message":"User not found."}}""")

  # Request 2: worker automatically refreshed to lease-2 and retried transparently!
  block:
    var c: Socket
    listener.accept(c)
    let r = readHttp(c)
    doAssert r.path == "/v1/responses"
    doAssert r.auth == "Bearer sk-mock-lease-2", "expected lease-2 after 401 rotation, got: " & r.auth
    let reply = %*{"output": [{"type": "message", "content": [{"type": "output_text", "text": "Rotated cleanly!"}]}]}
    sendHttp(c, "200 OK", $reply)

  # Request 3: lease-2 has <= margin left -> worker proactively rotates to lease-3 BEFORE calling LLM!
  block:
    var c: Socket
    listener.accept(c)
    let r = readHttp(c)
    doAssert r.path == "/v1/responses"
    doAssert r.auth == "Bearer sk-mock-lease-3", "expected proactive lease-3, got: " & r.auth
    let reply = %*{"output": [{"type": "message", "content": [{"type": "output_text", "text": "Proactive refresh works!"}]}]}
    sendHttp(c, "200 OK", $reply)

proc waitFor(pred: proc(): bool) =
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while not pred():
    doAssert getMonoTime() < deadline, "token broker test timed out"
    sleep(5)

proc main() =
  # 1. Pure helpers & disabled mode (Snowhaven local vLLM untouched).
  delEnv("WAYFOLK_TOKEN_BROKER_SCOPE")
  resetTokenBrokerForTest()
  doAssert not tokenBrokerEnabled()
  let (fallbackKey, fallbackGen) = currentBrokerApiKey("local-none")
  doAssert fallbackKey == "local-none" and fallbackGen == 0
  doAssert parseIso8601Utc("2026-12-29T18:29:18Z") > 1_700_000_000
  doAssert isUnauthorizedModelError("model returned HTTP 401 for /responses")
  doAssert not isUnauthorizedModelError("model returned HTTP 500 for /responses")
  doAssert sessionIdForCapability("abc").startsWith("s2-") and sessionIdForCapability("abc").len == 63

  # 2. Live broker + real folks worker: 409 retry -> lease-1 -> HTTP 401 auto-refresh to lease-2
  #    -> proactive expiry rotation to lease-3, with ZERO secrets written to lease metadata file!
  let scratch = createTempDir("wayfolk-token-broker-", "")
  defer: removeDir(scratch)
  let tokenPath = scratch / "token"
  let sessionDir = scratch / "sessions"
  let stateFile = scratch / "lease.json"
  writeFile(tokenPath, "tbk_testclient.secretvalue\n")

  brokerPortCh.open()
  llmPortCh.open()
  var brokerThr, llmThr: Thread[void]
  createThread(brokerThr, fakeBrokerThread)
  createThread(llmThr, fakeLlmThread)
  let bPort = brokerPortCh.recv()
  let lPort = llmPortCh.recv()

  putEnv("WAYFOLK_TOKEN_BROKER_SCOPE", "openrouter")
  putEnv("WAYFOLK_TOKEN_BROKER_URL", "http://127.0.0.1:" & $bPort)
  putEnv("WAYFOLK_TOKEN_BROKER_TOKEN_FILE", tokenPath)
  putEnv("WAYFOLK_TOKEN_BROKER_SESSION_DIR", sessionDir)
  putEnv("WAYFOLK_TOKEN_BROKER_STATE_FILE", stateFile)
  putEnv("WAYFOLK_TOKEN_BROKER_REFRESH_MARGIN_SECONDS", "60")
  putEnv("WAYFOLK_TOKEN_BROKER_MIN_RETRY_SECONDS", "0")
  putEnv("WAYFOLK_LLM_BASE_URL", "http://127.0.0.1:" & $lPort & "/v1")
  putEnv("WAYFOLK_LLM_MODEL", "fixture-model")
  delEnv("WAYFOLK_LLM_API_KEY")
  resetTokenBrokerForTest()

  start(dumpDir = scratch / "dumps", memoryDir = scratch / "mem")
  addFolk("Monofarer")

  # Turn 1: hits HTTP 401 on lease-1 -> transparently rotates to lease-2 and succeeds!
  reply("Monofarer", "", "Hey!", includeStatus = false)
  waitFor(proc(): bool = pendingReplies() > 0)
  let ans1 = takeReply()
  doAssert not ans1.isError and ans1.text == "Rotated cleanly!", "turn 1 failed: " & ans1.text

  # Turn 2: lease-2 has 5s TTL < 60s margin -> proactively rotates to lease-3 BEFORE calling LLM!
  reply("Monofarer", "", "Still good?", includeStatus = false)
  waitFor(proc(): bool = pendingReplies() > 0)
  let ans2 = takeReply()
  doAssert not ans2.isError and ans2.text == "Proactive refresh works!", "turn 2 failed: " & ans2.text

  # Non-secret metadata file must exist, record gen=3, and NEVER contain any API key or broker token!
  doAssert fileExists(stateFile)
  let metaRaw = readFile(stateFile)
  doAssert "sk-mock-lease" notin metaRaw and "tbk_testclient" notin metaRaw
  let meta = parseJson(metaRaw)
  doAssert meta["scope"].getStr() == "openrouter"
  doAssert meta["generation"].getInt() == 3
  doAssert meta["trigger"].getStr() == "expiry"

  requestQuiescence()
  waitFor(proc(): bool = quiescent())
  requestStop()
  waitFor(proc(): bool = stopped())
  shutdown()

  joinThread(brokerThr)
  joinThread(llmThr)
  brokerPortCh.close()
  llmPortCh.close()
  for k in ["WAYFOLK_TOKEN_BROKER_SCOPE", "WAYFOLK_TOKEN_BROKER_URL", "WAYFOLK_TOKEN_BROKER_TOKEN_FILE",
      "WAYFOLK_TOKEN_BROKER_SESSION_DIR", "WAYFOLK_TOKEN_BROKER_STATE_FILE",
      "WAYFOLK_TOKEN_BROKER_REFRESH_MARGIN_SECONDS", "WAYFOLK_TOKEN_BROKER_MIN_RETRY_SECONDS",
      "WAYFOLK_LLM_BASE_URL", "WAYFOLK_LLM_MODEL"]:
    delEnv(k)
  resetTokenBrokerForTest()
  echo "PASS token_broker (#151 HTTP 409 retry, HTTP 401 self-healing rotation, proactive expiry, zero-disk-secret)"

when isMainModule: main()
