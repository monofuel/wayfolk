## Checks the browser voice service over real loopback HTTP and WebSocket
## connections: origin checks, pairing codes confirmed only after a durable
## write, bearer sessions, STT turns, private TTS replies, interruption,
## two-player isolation and restart persistence. A local fake speech endpoint
## stands in for the LFM speech service.

import
  std/[base64, json, locks, nativesockets, net, options, os, strutils, tables, times],
  curly, mummy,
  voice/service,
  voice/service/[session_types, tts_cache]

const
  Owner = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  Friend = "b295befa-6919-4161-a29f-f3baf7b7cb77"
  Heard = "come here please"
  FakeWav = "RIFF\x24\x00\x00\x00WAVEfmt fake"
  SlowSpeechMs = 400
  SlowAsrMs = 600
  StopDelayMs = 1500
  QuietMs = 1200

type
  WsClient* = object
    socket*: Socket

  Frame* = object
    opcode*: int
    data*: string

var
  fakeLock: Lock
  asrBodies: seq[string]
  ttsInputs: seq[string]
  speechDelayMs, asrDelayMs: int
  servePcmMode: bool
  fake: Server
  fakeThread: Thread[int]
  curl*: Curly

initLock(fakeLock)

proc speechPcm(bytes: int, amp: int16 = 4096'i16): string =
  ## Build a deterministic 16-bit LE mono PCM buffer with controlled amplitude.
  result = newString(bytes)
  let lo = chr(int(cast[uint16](amp) and 0xFF'u16))
  let hi = chr(int((cast[uint16](amp) shr 8) and 0xFF'u16))
  var i = 0
  while i + 1 < bytes:
    result[i] = lo
    result[i + 1] = hi
    i += 2

proc freePort*(): int =
  ## Ask the kernel for an unused loopback port.
  let socket = newSocket()
  defer: socket.close()
  socket.bindAddr(Port(0), "127.0.0.1")
  socket.getLocalAddr()[1].int

proc fakeSpeech(request: Request) {.gcsafe.} =
  ## Answer the two speech-service routes the voice service uses.
  {.cast(gcsafe).}:
    var headers: HttpHeaders
    if request.path == "/v1/chat/completions":
      var delay: int
      withLock fakeLock:
        asrBodies.add request.body
        delay = asrDelayMs
      var text = Heard
      if delay > 0:
        # Delayed recognition names each turn by its PCM length; longer turns
        # take longer, so later commits can finish first.
        let wav = decode(parseJson(request.body)["messages"][1]["content"][0]["input_audio"]["data"].getStr)
        text = "turn " & $(wav.len - 44)
        sleep(if wav.len - 44 > 20_000: delay else: delay div 4)
      headers["Content-Type"] = "application/json"
      request.respond(200, headers, $(%*{"choices": [{"message": {"content": " " & text & " "}}]}))
    elif request.path == "/v1/audio/speech":
      var delay: int
      var pcmMode: bool
      withLock fakeLock:
        ttsInputs.add parseJson(request.body)["input"].getStr
        delay = speechDelayMs
        pcmMode = servePcmMode
      if delay > 0: sleep(delay)
      if pcmMode:
        headers["Content-Type"] = "audio/pcm;rate=24000;encoding=signed-int;bits=16"
        request.respond(200, headers, "\x01\x02".repeat(4800))
      else:
        headers["Content-Type"] = "audio/wav"
        request.respond(200, headers, FakeWav)
    else: request.respond(404)

proc serveFake(port: int) {.thread.} =
  ## Run the fake speech endpoint until the test closes it.
  {.cast(gcsafe).}: fake.serve(Port(port), "127.0.0.1")

proc upgrade*(port: int, origin: string): tuple[socket: Socket, status: string] =
  ## Send a WebSocket upgrade with an optional Origin header.
  result.socket = newSocket()
  result.socket.connect("127.0.0.1", Port(port))
  let originHeader = if origin == "": "" else: "Origin: " & origin & "\r\n"
  result.socket.send("GET /ws HTTP/1.1\r\nHost: 127.0.0.1:" & $port & "\r\nUpgrade: websocket\r\n" &
    originHeader & "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n")
  var response = ""
  while not response.endsWith("\r\n\r\n"): response.add result.socket.recv(1, 5000)
  result.status = response

proc connectWs*(port: int, origin = ""): WsClient =
  ## Open a WebSocket to the voice service with a minimal blocking client.
  let (socket, status) = upgrade(port, if origin == "": "http://127.0.0.1:" & $port else: origin)
  doAssert status.startsWith("HTTP/1.1 101"), status
  result.socket = socket

proc sendFrame*(ws: WsClient, opcode: int, payload: string) =
  ## Send one masked client frame.
  var frame = newString(2)
  frame[0] = char(0x80 or opcode)
  if payload.len < 126: frame[1] = char(0x80 or payload.len)
  else:
    frame[1] = char(0x80 or 126)
    frame.add char((payload.len shr 8) and 0xff)
    frame.add char(payload.len and 0xff)
  let mask = "\x11\x22\x33\x44"
  frame.add mask
  for i, c in payload: frame.add char(c.uint8 xor mask[i mod 4].uint8)
  ws.socket.send(frame)

proc sendJson*(ws: WsClient, node: JsonNode) =
  ## Send a JSON message as a text frame on the fixture's websocket connection.
  ws.sendFrame(1, $node)

proc readFrame*(ws: WsClient, timeoutMs: int): Frame =
  ## Read one server frame, raising TimeoutError when none arrives in time.
  let header = ws.socket.recv(2, timeoutMs)
  doAssert header.len == 2, "voice socket closed"
  result.opcode = header[0].int and 0x0f
  var length = header[1].int and 0x7f
  if length == 126:
    let ext = ws.socket.recv(2, 5000)
    length = (ext[0].int shl 8) or ext[1].int
  elif length == 127:
    let ext = ws.socket.recv(8, 5000)
    length = 0
    for c in ext: length = (length shl 8) or c.int
  if length > 0: result.data = ws.socket.recv(length, 5000)

proc readJson*(ws: WsClient, timeoutMs = 15000): JsonNode =
  ## Read the next text message as JSON.
  let frame = ws.readFrame(timeoutMs)
  doAssert frame.opcode == 1, "expected a text message, got opcode " & $frame.opcode
  parseJson(frame.data)

proc expectType*(ws: WsClient, kind: string, timeoutMs = 15000): JsonNode =
  ## Read messages until one of `kind` arrives; other types are not allowed.
  result = ws.readJson(timeoutMs)
  doAssert result["type"].getStr == kind, "expected " & kind & ", got " & $result

proc quiet*(ws: WsClient, ms = QuietMs): seq[Frame] =
  ## Collect every frame that arrives within `ms`.
  let deadline = epochTime() + ms / 1000
  while epochTime() < deadline:
    try: result.add ws.readFrame(max(1, int((deadline - epochTime()) * 1000)))
    except TimeoutError: break

proc originHeaders*(origin: string, token = ""): HttpHeaders =
  ## Headers a browser page would send.
  if origin != "": result["Origin"] = origin
  if token != "": result["Authorization"] = "Bearer " & token

proc createSession*(port: int, origin = ""): JsonNode =
  ## Start a waiting browser session over HTTP from a same-origin page.
  let response = curl.post("http://127.0.0.1:" & $port & "/api/sessions",
    originHeaders(if origin == "": "http://127.0.0.1:" & $port else: origin), "", 10)
  doAssert response.code == 200, $response.code
  parseJson(response.body)

proc expectPaired*(ws: WsClient): JsonNode =
  ## A pairing is reported as saving first, then paired once durable.
  doAssert ws.expectType("state")["state"].getStr == "pairing"
  result = ws.expectType("state")
  doAssert result["state"].getStr == "paired", $result

proc auth*(ws: WsClient, token: string): JsonNode =
  ## Authenticate a socket and return its session state.
  ws.sendJson(%*{"type": "auth", "token": token})
  ws.expectType("state")

proc codeOf*(session: JsonNode): string =
  ## Read the displayed pairing code from a new fixture session.
  session["code"].getStr

proc main() =
  ## Run the voice service through pairing, turns, replies and restart.
  let dir = getTempDir() / ("wayfolk-voice-" & $getCurrentProcessId())
  removeDir(dir)
  defer: removeDir(dir)
  curl = newCurly()
  defer: curl.close()
  let fakePort = freePort()
  fake = newServer(fakeSpeech, workerThreads = 4)
  createThread(fakeThread, serveFake, fakePort)
  fake.waitUntilReady()
  defer:
    fake.close()
    joinThread(fakeThread)
  let port = freePort()
  let config = SpeechConfig(baseUrl: "http://127.0.0.1:" & $fakePort & "/v1", model: "lfm3-audio-2b", voice: "female")
  # An explicit client capture reuses ASR without starting a paired listener.
  doAssert transcribe(config, repeat('\0', 8000)) == Heard
  startService(dir, "127.0.0.1", port, config)

  # The page is served with a restrictive content security policy.
  let page = curl.get("http://127.0.0.1:" & $port & "/", timeout = 10)
  doAssert page.code == 200 and "app.js" in page.body
  doAssert "default-src 'self'" in page.headers["Content-Security-Policy"]

  # State-changing requests need this listener's own page as their origin.
  let base = "http://127.0.0.1:" & $port
  doAssert curl.get(base & "/healthz", timeout = 10).code == 200, "health checks need no origin"
  for origin in ["", "null", "https://evil.example", "http://127.0.0.1:1", "http://localhost:" & $port & "x"]:
    doAssert curl.post(base & "/api/sessions", originHeaders(origin), "", 10).code == 403, "origin " & origin
    let (socket, status) = upgrade(port, origin)
    socket.close()
    doAssert status.startsWith("HTTP/1.1 403"), "socket origin " & origin & ": " & status

  # A waiting session offers a single-use code and the in-game command.
  let first = createSession(port)
  doAssert first["state"].getStr == "waiting" and first["token"].getStr.len >= 40
  doAssert first["command"].getStr == "/wayfolk pair " & first.codeOf
  let ws1 = connectWs(port)
  doAssert ws1.auth(first["token"].getStr)["state"].getStr == "waiting"
  ws1.sendJson(%*{"type": "text", "text": "hello"})
  doAssert "not paired" in ws1.expectType("error")["error"].getStr
  doAssert nextTurn() == "", "an unpaired browser must not reach any bot"

  # Wrong, malformed and reused codes are refused.
  doAssert not pairCode("ABCD-EFGH", Owner, "monofuel", "Wayfarer", "Wayfarer").ok
  doAssert not pairCode(first.codeOf, "monofuel", "monofuel", "Wayfarer", "Wayfarer").ok,
    "a name is not an authenticated UUID"
  let accepted = pairCode(first.codeOf.toLowerAscii, Owner, "monofuel", "Wayfarer", "Wayfarer")
  doAssert accepted.ok and accepted.pending.get(false) and "saving" in accepted.message
  let paired = ws1.expectPaired()
  doAssert paired["bot"].getStr == "Wayfarer" and "token" notin paired
  doAssert parseJson(takeNotice()) == %*{"player": Owner, "message": "Voice paired with Wayfarer."}
  doAssert takeNotice() == ""
  doAssert parseJson(readFile(dir / "sessions.json"))["sessions"].len == 1, "the pairing is durable before it is reported"
  doAssert not pairCode(first.codeOf, Friend, "treeform", "Treebot", "Treebot").ok, "codes are single use"

  # Expired codes are refused.
  pairingSeconds = 1
  let stale = createSession(port)
  pairingSeconds = 300
  sleep(2100)
  doAssert not pairCode(stale.codeOf, Friend, "treeform", "Treebot", "Treebot").ok, "expired codes fail"

  # A pairing whose durable write fails is cancelled and reported, never paired.
  let unsaved = createSession(port)
  let wsUnsaved = connectWs(port)
  discard wsUnsaved.auth(unsaved["token"].getStr)
  createDir(dir / "sessions.json.tmp")
  doAssert pairCode(unsaved.codeOf, Friend, "treeform", "Treebot", "Treebot").ok
  doAssert wsUnsaved.expectType("state")["state"].getStr == "pairing"
  doAssert "couldn't save" in wsUnsaved.expectType("error")["error"].getStr
  doAssert wsUnsaved.expectType("state")["state"].getStr == "expired"
  doAssert "couldn't be saved" in parseJson(takeNotice())["message"].getStr
  removeDir(dir / "sessions.json.tmp")
  wsUnsaved.sendJson(%*{"type": "text", "text": "hello"})
  doAssert "not paired" in wsUnsaved.expectType("error")["error"].getStr
  doAssert nextTurn() == "", "a cancelled pairing carries no turns"
  wsUnsaved.socket.close()

  # A second player pairs their own bot independently.
  let second = createSession(port)
  let ws2 = connectWs(port)
  discard ws2.auth(second["token"].getStr)
  doAssert pairCode(second.codeOf, Friend, "treeform", "Treebot", "Treebot").ok
  discard ws2.expectPaired()
  discard takeNotice()

  # The same player can also pair a bot whose owner allows them; the native
  # ownership check runs before pairCode and again before every turn.
  let delegated = createSession(port)
  let wsDelegated = connectWs(port)
  discard wsDelegated.auth(delegated["token"].getStr)
  doAssert pairCode(delegated.codeOf, Friend, "treeform", "Wayfarer", "Wayfarer").ok
  doAssert wsDelegated.expectPaired()["bot"].getStr == "Wayfarer"
  discard takeNotice()
  wsDelegated.sendJson(%*{"type": "text", "text": "fetch logs"})
  doAssert wsDelegated.expectType("heard")["text"].getStr == "fetch logs"
  let delegatedTurn = parseJson(nextTurn())
  doAssert delegatedTurn["player"].getStr == Friend and delegatedTurn["bot"].getStr == "Wayfarer"
  doAssert ws1.quiet(200).len == 0, "the owner's browser does not see the delegate's turn"
  queueReply("Wayfarer", Owner, "Only the owner hears this.")
  doAssert ws1.expectType("reply")["text"].getStr == "Only the owner hears this."
  doAssert wsDelegated.quiet(300).len == 0, "the delegate's browser does not see the owner's private reply"
  discard ws1.quiet(500)

  # Losing authority ends that session at dispatch.
  endSession(delegatedTurn["session"].getStr, "Wayfarer no longer takes requests from you.")
  doAssert "no longer" in wsDelegated.expectType("error")["error"].getStr
  doAssert wsDelegated.expectType("state")["state"].getStr == "expired"
  doAssert parseJson(curl.get(base & "/api/session", originHeaders("", delegated["token"].getStr), 10).body)["state"].getStr == "expired"
  wsDelegated.socket.close()

  # A spoken turn is transcribed and queued with the paired identities.
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, speechPcm(16_000))
  ws1.sendJson(%*{"type": "commit"})
  doAssert ws1.expectType("status")["status"].getStr == "transcribing"
  doAssert ws1.expectType("heard", 10_000)["text"].getStr == Heard
  let turn = parseJson(nextTurn())
  doAssert turn["player"].getStr == Owner and turn["bot"].getStr == "Wayfarer" and turn["text"].getStr == Heard
  doAssert nextTurn() == ""
  withLock fakeLock:
    let asr = parseJson(asrBodies[^1])
    const TranscriptionPrompt = staticRead("../prompts/transcription.md")
    doAssert asr["messages"][0]["content"].getStr == TranscriptionPrompt
    doAssert asr["model"].getStr == "lfm3-audio-2b"
    doAssert decode(asr["messages"][1]["content"][0]["input_audio"]["data"].getStr).startsWith("RIFF")
  doAssert ws2.quiet(300).len == 0, "another player's browser must not see this turn"

  # Quiet room-noise / muted-mic clips are dropped before ASR so the model never hallucinates.
  var asrBeforeQuiet: int
  withLock fakeLock: asrBeforeQuiet = asrBodies.len
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, speechPcm(16_000, 150'i16))
  ws1.sendJson(%*{"type": "commit"})
  doAssert ws1.expectType("status")["status"].getStr == "transcribing"
  doAssert ws1.expectType("heard", 10_000)["text"].getStr == ""
  doAssert nextTurn() == ""
  withLock fakeLock:
    doAssert asrBodies.len == asrBeforeQuiet, "quiet clip must be dropped before hitting ASR"
  doAssert isWeakSignalHallucination("Thank you.", 1400.0)
  doAssert isWeakSignalHallucination("Alright.", 1427.0)
  doAssert not isWeakSignalHallucination("Alright.", 3500.0)
  doAssert not isWeakSignalHallucination("How are you doing?", 1400.0)

  # Too-short audio is discarded rather than sent for recognition.
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, newString(100))
  ws1.sendJson(%*{"type": "commit"})
  doAssert ws1.expectType("heard")["text"].getStr == ""

  # Replies reach only the paired player and bot, as text then WAV audio.
  queueReply("Wayfarer", Owner, "On my way to you now.")
  let reply = ws1.expectType("reply")
  doAssert reply["text"].getStr == "On my way to you now." and reply["bot"].getStr == "Wayfarer"
  let header = ws1.expectType("audio", 10_000)
  let audio = ws1.readFrame(5000)
  doAssert audio.opcode == 2 and audio.data == FakeWav and header["epoch"].getInt == paired["epoch"].getInt + 3
  # The spoken turn's timing record covers each observable stage, shows text
  # before audio, and carries no speech text.
  var spokenTiming: JsonNode
  for _ in 0 ..< 100:
    for record in takeTimings():
      let node = parseJson(record)
      if node["input"].getStr == "speech" and node["outcome"].getStr == "spoken": spokenTiming = node
    if spokenTiming != nil: break
    sleep(10)
  doAssert spokenTiming != nil, "a spoken turn must leave one timing record"
  for stage in ["worker_wait", "input_check", "asr_request", "after_asr", "recognition", "commit_order_wait", "server_pickup", "first_private_message", "first_message_audio"]:
    doAssert spokenTiming["stages_ms"][stage].kind == JInt, stage
  doAssert spokenTiming["first_message_after_input_ms"].getInt <= spokenTiming["first_message_audio_after_input_ms"].getInt
  doAssert spokenTiming["reply_matching"].getStr.startsWith("approximate")
  doAssert spokenTiming["browser_silence_hold_ms"].kind == JNull
  doAssert Heard notin $spokenTiming and "On my way" notin $spokenTiming
  queueReply("Wayfarer", Friend, "This private reply has no matching browser.")
  queueReply("Treebot", Owner, "This private reply has no matching browser either.")
  doAssert ws1.quiet(500).len == 0 and ws2.quiet(100).len == 0, "replies must not cross players or bots"

  # Repeated short replies hit the bounded in-memory TTS cache without calling /audio/speech again.
  var ttsCallsBeforeCache: int
  withLock fakeLock: ttsCallsBeforeCache = ttsInputs.len
  queueReply("Wayfarer", Owner, "On my way to you now.")
  doAssert ws1.expectType("reply")["text"].getStr == "On my way to you now."
  let cachedHdr = ws1.expectType("audio", 5000)
  let cachedAudio = ws1.readFrame(5000)
  doAssert cachedAudio.opcode == 2 and cachedAudio.data == FakeWav and cachedHdr["format"].getStr == "wav"
  withLock fakeLock:
    doAssert ttsInputs.len == ttsCallsBeforeCache, "cached short reply should skip TTS request"

  # Streaming PCM mode delivers 24 kHz PCM chunks immediately, and queueSpeechChunk + showReply avoids double speech.
  withLock fakeLock: servePcmMode = true
  var pcmCallsBefore: int
  withLock fakeLock: pcmCallsBefore = ttsInputs.len
  queueSpeechChunk("Wayfarer", Owner, "Heading over now.")
  var pcmBytes = 0
  var pcmChunks = 0
  while pcmBytes < 9600:
    let ph = ws1.expectType("audio", 5000)
    doAssert ph["format"].getStr == "pcm" and ph["sampleRate"].getInt == 24000
    let pf = ws1.readFrame(5000)
    doAssert pf.opcode == 2 and pf.data.len > 0 and pf.data.len mod 2 == 0
    pcmBytes += pf.data.len
    inc pcmChunks
  doAssert pcmBytes == 9600 and pcmChunks >= 2, "PCM stream should flush in aligned chunks"
  displayReply("Wayfarer", Owner, "Heading over now.")
  doAssert ws1.expectType("reply")["text"].getStr == "Heading over now."
  doAssert ws1.quiet(250).len == 0, "showReply must not re-speak already streamed audio"
  withLock fakeLock:
    doAssert ttsInputs.len == pcmCallsBefore + 1
    servePcmMode = false

  # Speaking interrupts pending speech without queuing another turn.
  withLock fakeLock: speechDelayMs = SlowSpeechMs
  queueReply("Treebot", Friend, "First I will fetch the logs. Then I will build the wall.")
  doAssert ws2.expectType("reply")["bot"].getStr == "Treebot"
  ws2.sendJson(%*{"type": "start"})
  for frame in ws2.quiet(SlowSpeechMs * 3):
    doAssert frame.opcode != 2, "audio after an interruption must be dropped"
  ws2.sendJson(%*{"type": "cancel"})
  doAssert nextTurn() == "", "interruption must not create or replay a request"
  withLock fakeLock: speechDelayMs = 0

  # Typed text uses the same paired route.
  ws2.sendJson(%*{"type": "text", "text": "what are you doing?"})
  doAssert ws2.expectType("heard")["text"].getStr == "what are you doing?"
  let typed = parseJson(nextTurn())
  doAssert typed["player"].getStr == Friend and typed["bot"].getStr == "Treebot"

  # Talking again while an earlier turn is still being recognized interrupts
  # only speech. Every committed turn is delivered exactly once, in commit
  # order, even though the shorter second turn is recognized first; a turn
  # abandoned before its commit is not.
  withLock fakeLock:
    asrDelayMs = SlowAsrMs
    speechDelayMs = SlowSpeechMs
  queueReply("Wayfarer", Owner, "I am going to explain something rather long now.")
  doAssert ws1.expectType("reply")["bot"].getStr == "Wayfarer"
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, speechPcm(40_000))
  ws1.sendJson(%*{"type": "commit"})
  doAssert ws1.expectType("status")["status"].getStr == "transcribing"
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, speechPcm(16_000))
  ws1.sendJson(%*{"type": "commit"})
  doAssert ws1.expectType("status")["status"].getStr == "transcribing"
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, speechPcm(16_000))
  ws1.sendJson(%*{"type": "cancel"})
  var heardOrder: seq[string]
  for frame in ws1.quiet(SlowAsrMs * 3):
    if frame.opcode == 1:
      let message = parseJson(frame.data)
      doAssert message["type"].getStr == "heard", "only recognized turns follow a barge-in: " & $message
      heardOrder.add message["text"].getStr
    else: doAssert frame.opcode != 2, "speech interrupted by barge-in must not play"
  doAssert heardOrder == @["turn 40000", "turn 16000"], $heardOrder
  for expected in ["turn 40000", "turn 16000"]:
    let delivered = parseJson(nextTurn())
    doAssert delivered["text"].getStr == expected and delivered["player"].getStr == Owner and delivered["bot"].getStr == "Wayfarer"
  doAssert nextTurn() == "", "each committed turn is delivered once"
  withLock fakeLock:
    asrDelayMs = 0
    speechDelayMs = 0

  # Oversized typed text gets an explicit error and the current speech epoch,
  # so the browser stays in step; earlier accepted turns are untouched and
  # later text and audio still work.
  ws2.sendJson(%*{"type": "text", "text": "fetch the logs"})
  doAssert ws2.expectType("heard")["text"].getStr == "fetch the logs"
  ws2.sendJson(%*{"type": "text", "text": "é".repeat(300)})
  doAssert "wasn't sent" in ws2.expectType("error")["error"].getStr
  let synced = ws2.expectType("state")
  doAssert synced["state"].getStr == "paired"
  doAssert parseJson(nextTurn())["text"].getStr == "fetch the logs", "an invalid message must not drop accepted work"
  doAssert nextTurn() == "", "an oversized message is never queued"
  ws2.sendJson(%*{"type": "text", "text": "are you still there?"})
  doAssert ws2.expectType("heard")["text"].getStr == "are you still there?"
  doAssert parseJson(nextTurn())["player"].getStr == Friend
  queueReply("Treebot", Friend, "Still here and listening.")
  doAssert ws2.expectType("reply")["text"].getStr == "Still here and listening."
  doAssert ws2.expectType("audio", 10_000)["epoch"].getInt == synced["epoch"].getInt + 1,
    "audio follows the epoch the browser counts after the error"
  doAssert ws2.readFrame(5000).opcode == 2

  # Overlapping simultaneous spoken turns and private replies from two owners
  # (Owner -> Wayfarer and Friend -> Treebot) stay strictly isolated.
  withLock fakeLock:
    asrDelayMs = SlowAsrMs
    speechDelayMs = SlowSpeechMs div 2
  ws1.sendJson(%*{"type": "start"})
  ws1.sendFrame(2, speechPcm(24_000))
  ws1.sendJson(%*{"type": "commit"})
  ws2.sendJson(%*{"type": "start"})
  ws2.sendFrame(2, speechPcm(14_000))
  ws2.sendJson(%*{"type": "commit"})
  doAssert ws1.expectType("status")["status"].getStr == "transcribing"
  doAssert ws2.expectType("status")["status"].getStr == "transcribing"
  doAssert ws1.expectType("heard", 10_000)["text"].getStr == "turn 24000"
  doAssert ws2.expectType("heard", 10_000)["text"].getStr == "turn 14000"
  var overlapTurns: seq[JsonNode]
  for _ in 0 ..< 2:
    let raw = nextTurn()
    doAssert raw != "", "both overlapping owner turns must be queued"
    overlapTurns.add parseJson(raw)
  doAssert nextTurn() == ""
  var sawOwnerTurn, sawFriendTurn = false
  for t in overlapTurns:
    if t["player"].getStr == Owner and t["bot"].getStr == "Wayfarer" and t["text"].getStr == "turn 24000":
      sawOwnerTurn = true
    elif t["player"].getStr == Friend and t["bot"].getStr == "Treebot" and t["text"].getStr == "turn 14000":
      sawFriendTurn = true
  doAssert sawOwnerTurn and sawFriendTurn, "overlapping turns crossed owners or bots: " & $overlapTurns
  queueReply("Wayfarer", Owner, "Private reply for monofuel.")
  queueReply("Treebot", Friend, "Private reply for treeform.")
  doAssert ws1.expectType("reply")["text"].getStr == "Private reply for monofuel."
  doAssert ws2.expectType("reply")["text"].getStr == "Private reply for treeform."
  doAssert ws1.expectType("audio", 10_000)["type"].getStr == "audio"
  doAssert ws1.readFrame(5000).opcode == 2
  doAssert ws2.expectType("audio", 10_000)["type"].getStr == "audio"
  doAssert ws2.readFrame(5000).opcode == 2
  withLock fakeLock:
    asrDelayMs = 0
    speechDelayMs = 0

  # Stopping drops queued speech and recognition first, so it waits only for
  # speech-service calls already in flight.
  let waiting = createSession(port)
  var callsBefore: int
  withLock fakeLock:
    speechDelayMs = StopDelayMs
    asrDelayMs = StopDelayMs
    callsBefore = ttsInputs.len + asrBodies.len
  for i in 0..<8:
    queueReply("Wayfarer", Owner, "Reply " & $i & " starts with this sentence. It continues with another one. Then it ends here.")
  for _ in 0..<4:
    ws2.sendJson(%*{"type": "start"})
    ws2.sendFrame(2, speechPcm(40_000))
    ws2.sendJson(%*{"type": "commit"})
  for _ in 0..<4: doAssert ws2.expectType("status")["status"].getStr == "transcribing"
  sleep(200)
  ws1.socket.close()
  ws2.socket.close()
  let stopStarted = epochTime()
  stopService()
  let stopSeconds = epochTime() - stopStarted
  doAssert stopSeconds < StopDelayMs * 2 / 1000, "stopping waited for queued work: " & $stopSeconds & " s"
  withLock fakeLock:
    doAssert ttsInputs.len + asrBodies.len - callsBefore <= 3, "queued speech or recognition reached the speech service"
    speechDelayMs = 0
    asrDelayMs = 0

  # Paired sessions survive a restart; waiting and unknown tokens do not.
  doAssert parseJson(readFile(dir / "sessions.json"))["sessions"].len == 2, "stopping flushes the final state"
  var ingress = config
  ingress.origins = @["https://voice.example"]
  startService(dir, "127.0.0.1", port, ingress)
  # Behind the HTTPS ingress only the configured origin is accepted.
  doAssert curl.post(base & "/api/sessions", originHeaders(base), "", 10).code == 403
  doAssert curl.post(base & "/api/sessions", originHeaders("https://voice.example"), "", 10).code == 200
  doAssert upgrade(port, base).status.startsWith("HTTP/1.1 403")
  stopService()
  startService(dir, "127.0.0.1", port, config)
  let ws3 = connectWs(port)
  let restored = ws3.auth(first["token"].getStr)
  doAssert restored["state"].getStr == "paired" and restored["player"].getStr == "monofuel"
  let ws4 = connectWs(port)
  doAssert ws4.auth(waiting["token"].getStr)["state"].getStr == "expired"
  let ws5 = connectWs(port)
  doAssert ws5.auth("not-a-token")["state"].getStr == "expired"
  doAssert not pairCode(waiting.codeOf, Owner, "monofuel", "Wayfarer", "Wayfarer").ok

  # Unpairing from the game ends the player's sessions.
  doAssert unpairPlayer(Owner) == 1
  doAssert ws3.expectType("state")["state"].getStr == "expired"
  doAssert parseJson(curl.get(base & "/api/session", originHeaders("", first["token"].getStr), 10).body)["state"].getStr == "expired"

  # The browser can end its own session, but only from its own page.
  doAssert parseJson(curl.get(base & "/api/session", originHeaders("", second["token"].getStr), 10).body)["state"].getStr == "paired"
  doAssert curl.delete(base & "/api/session", originHeaders("https://evil.example", second["token"].getStr), 10).code == 403
  doAssert parseJson(curl.get(base & "/api/session", originHeaders("", second["token"].getStr), 10).body)["state"].getStr == "paired"
  doAssert parseJson(curl.delete(base & "/api/session", originHeaders(base, second["token"].getStr), 10).body)["state"].getStr == "expired"
  doAssert unpairPlayer(Friend) == 0
  for ws in [ws3, ws4, ws5]: ws.socket.close()
  stopService()
  doAssert parseJson(readFile(dir / "sessions.json"))["sessions"].len == 0, "no paired sessions remain"
  doAssert speakableText("I am at y=55 near (-14, 83, 8) with 20/20 HP and stone_bricks") ==
    "I am at Y level fifty five near minus fourteen, eighty three, eight with twenty out of twenty health and stone bricks"
  doAssert speakableText("Fixed blockLight==0 at x=-2, z=10") ==
    "Fixed light level zero at X minus two, Z ten"
  doAssert speakableText("It's 66.9℉ outside, 100% clear, 20.5°C inside.") ==
    "It's sixty six point nine degrees fahrenheit outside, one hundred percent clear, twenty point five degrees celsius inside."
  doAssert speakableText("Found 1200 blocks at y=-64 and 18.5/20 HP.") ==
    "Found one thousand two hundred blocks at Y level minus sixty four and eighteen point five out of twenty health."
  doAssert isCoughOrFiller("heh heh")
  doAssert isCoughOrFiller("Heh.")
  doAssert isCoughOrFiller("uh")
  doAssert isCoughOrFiller("[cough]")
  doAssert not isCoughOrFiller("hello")
  doAssert not isCoughOrFiller("do we have torches")
  # Verify quiet TTS PCM is auto-normalized cleanly up toward target loudness without hard clipping.
  let quietTts = speechPcm(4800, 1200'i16) # ~ -29 dBFS peak
  let shapedTts = shapeVoicePcm16(quietTts, 24000, 1.0'f32, 0.4'f32, 12.0'f32)
  let shapedStats = pcmSpeechStats(shapedTts)
  doAssert shapedStats.rms >= 6000.0 and shapedStats.peak <= 32500,
    "expected loud, soft-limited TTS output, got " & $shapedStats
  # Verify VR trailing-silence trimming (1520 ms hold) shrinks ASR payload without cutting speech
  # or falsely dropping short spoken commands, while pure room-hiss clips stay rejected.
  let quietLead = speechPcm((SampleRate * 2 * 240) div 1000, 20'i16)
  let shortSpeech = speechPcm((SampleRate * 2 * 300) div 1000, 3600'i16)
  let vrTail = speechPcm((SampleRate * 2 * 1520) div 1000, 20'i16)
  let vrClip = quietLead & shortSpeech & vrTail
  let trimmedClip = trimQuietEdgesForAsr(vrClip)
  doAssert trimmedClip.len < vrClip.len div 2,
    "expected >50% reduction of trailing VR silence, got " & $trimmedClip.len & " vs " & $vrClip.len
  doAssert trimmedClip.len >= shortSpeech.len + ((SampleRate * 2 * 360) div 1000),
    "expected lead+tail speech padding preserved, got " & $trimmedClip.len
  doAssert not isTooQuietForSpeech(trimmedClip),
    "short VR command must not be falsely rejected after trimming trailing silence"
  let pureQuiet = speechPcm(SampleRate * 2 * 2, 40'i16)
  doAssert isTooQuietForSpeech(trimQuietEdgesForAsr(pureQuiet)),
    "pure silence/room-hiss must stay rejected"
  # Verify extracted voice/service/{session_types,tts_cache} helpers directly.
  doAssert splitBotSpeaker("Wayfarer|Racha") == ("Wayfarer", "Racha")
  doAssert splitBotSpeaker("Wayfarer") == ("Wayfarer", "")
  doAssert validText("Hello VR!") and not validText("")
  var lru = initOrderedTable[string, TtsCacheEntry]()
  for i in 0 .. MaxTtsCacheEntries:
    storeTtsCache(lru, "k" & $i, TtsCacheEntry(format: "pcm", sampleRate: 24000, data: "ab"))
  doAssert lru.len == MaxTtsCacheEntries and lookupTtsCache(lru, "k0").isNone and lookupTtsCache(lru, "k1").isSome

when isMainModule:
  main()
