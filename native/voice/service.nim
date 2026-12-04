## Browser voice for Wayfolk bots: a threaded Mummy HTTP/WebSocket listener,
## single-use pairing codes bound by an authenticated in-game command, and
## worker threads that call the local speech service for STT and TTS.
##
## The listener never talks to Minecraft directly. Recognized turns wait in a
## queue that the server thread drains, and bot replies are pushed back in
## from the server thread. Network calls to the speech service run only on
## this module's worker threads, and session files are written only by its
## writer thread. Calls made from the server thread change memory, enqueue
## WebSocket frames (Mummy sends them on its own thread) and wake workers.

import
  std/[base64, json, locks, monotimes, os, posix, strutils, sysrand, tables, times, unicode],
  crunchy, curly, jsony, mummy, openai_leap,
  ../boundedjson

when not defined(useMalloc):
  {.error: "The voice service hands buffers between threads that can exit; build with useMalloc.".}

type
  Session = object
    id, tokenHash, code: string
    codeExpires, pairedAt, expiresAt: int64
    playerUuid, playerName, bot, botName: string
    ## Store revision that must be durable before a new pairing is active;
    ## zero once confirmed.
    pairRevision: int
    ## Speech epoch: interruption advances it and drops older audio. It never
    ## affects recognized input.
    epoch: int
    turn: string
    turnOpen, speaking: bool
    speech: seq[string]
    ## Timing record ID for each queued speech item, or -1.
    speechTimings: seq[int]
    ## Open per-turn developer timings, oldest first.
    timings: seq[TurnTiming]
    nextTiming: int
    ## Committed audio turns are numbered and delivered in commit order, even
    ## when recognition finishes out of order on different workers.
    nextCommit, nextDelivery: int
    recognized: seq[Recognized]

  TurnTiming = object
    ## Monotonic nanoseconds for one turn's observable stages; zero when a
    ## stage was not reached. `commit` is the audio commit number, -1 for text.
    id, commit: int
    heldMs: int
    commitAt, recognizedAt, queuedAt, takenAt, replyAt: int64

  Recognized = object
    turn: int
    failed: bool
    text: string

  JobKind = enum
    jkTranscribe, jkSpeak, jkStop

  Job = object
    kind: JobKind
    session: string
    turn: int
    audio: string

  SpeechConfig* = object
    baseUrl*, model*, voice*: string
    ## Exact browser origins (scheme://host[:port]) allowed to create, end
    ## or open sessions. Empty allows only loopback same-origin pages.
    origins*: seq[string]

  AudioInput = object
    data, format: string

  AudioPart = object
    `type`: string
    input_audio: AudioInput

  TranscriptionMessage = object
    role, content: string

  TranscriptionAudio = object
    role: string
    content: seq[AudioPart]

  TranscriptionRequest = object
    model: string
    messages: (TranscriptionMessage, TranscriptionAudio)

  TranscriptionChoice = object
    message: TranscriptionMessage

  TranscriptionResponse = object
    choices: seq[TranscriptionChoice]

  SpeechRequest = object
    model, input, voice, response_format: string

const
  PairingSeconds = 300
  SessionSeconds = 30 * 24 * 60 * 60
  MaxSessions = 256
  MaxSessionsPerPlayer = 4
  MaxSockets = 128
  SampleRate = 16_000
  MinTurnBytes = SampleRate * 2 div 4
  MaxTurnBytes = SampleRate * 2 * 30
  MaxTextLen = 500
  MaxQueuedTurns = 64
  MaxQueuedSpeech = 8
  MaxOpenTimings = 8
  MaxTimingRecords = 32
  ## Replies carry no turn ID, so a timing record pairs a turn with the first
  ## private message to that player after the server took the turn.
  ReplyMatching = "approximate: first private message to this player after the server took the turn; " &
    "it may be a progress notice or another turn's reply rather than this turn's answer"
  WorkerCount = 3
  SpeechTimeout = 60
  StoreLimit = 1_048_576
  WriteRetryMs = 2_000
  CodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  CodeLength = 8
  AsrPrompt = staticRead("../prompts/transcription.md")
  IndexHtml = staticRead("web/index.html")
  AppJs = staticRead("web/app.js")

var
  pairingSeconds* = PairingSeconds ## Pairing code lifetime; tests shorten it.
  stateLock, lifecycleLock: Lock
  sessions: OrderedTable[string, Session]
  tokens: Table[string, string]
  sockets: Table[WebSocket, string]
  turns, notices: seq[string]
  ## Session and timing ID of each queued turn, parallel to `turns`.
  turnTimings: seq[tuple[session: string, timing: int]]
  ## Finished timing records kept for developer inspection.
  timingRecords: seq[string]
  directory, listenerError: string
  listenerReady, running: bool
  ## Set under the state lock while stopping; workers then skip queued
  ## recognition and speech instead of calling the speech service.
  stopping: bool
  revision, durableRevision: int
  listener: Server
  listenerThread: Thread[tuple[address: string, port: int]]
  workers: array[WorkerCount, Thread[void]]
  writer: Thread[void]
  jobs: Channel[Job]
  wakeWriter: Channel[bool]
  speech: SpeechConfig
  speechApi: OpenAiApi

initLock(stateLock)
initLock(lifecycleLock)

proc now(): int64 =
  ## Read the wall clock for durable session expiry.
  getTime().toUnix

proc copyString(value: string): string =
  ## Copy a string into the calling thread's allocation.
  result = newString(value.len)
  if value.len > 0: copyMem(addr result[0], unsafeAddr value[0], value.len)

proc randomBytes(count: int): seq[byte] =
  ## Read cryptographically secure random bytes from the operating system.
  result = newSeq[byte](count)
  if not urandom(result): raise newException(OSError, "secure random source unavailable")

proc hex(bytes: openArray[byte]): string =
  ## Lowercase hexadecimal encoding.
  for b in bytes: result.add b.toHex(2).toLowerAscii

proc newToken(): string =
  ## A 256-bit bearer token encoded for URLs and headers.
  encode(randomBytes(32), safe = true).strip(chars = {'='})

proc newCode(): string =
  ## An eight-character pairing code without ambiguous letters or digits.
  for b in randomBytes(CodeLength): result.add CodeAlphabet[b.int mod CodeAlphabet.len]

proc displayCode(code: string): string = code[0 ..< 4] & "-" & code[4 .. ^1]

proc normalizeCode(code: string): string =
  ## Accept pairing codes with or without the dash, in any letter case.
  for c in code.toUpperAscii:
    if c != '-' and c != ' ': result.add c

proc tokenHash(token: string): string =
  ## Sessions store only a SHA-256 digest of their bearer token.
  hex(sha256(token))

proc paired(session: Session): bool =
  ## True once a pairing is durably saved and may carry turns.
  session.playerUuid != "" and session.pairRevision == 0

proc document(): string =
  ## Paired sessions, including pairings waiting to be saved; pending pairing
  ## codes are deliberately short-lived. The caller holds the state lock.
  var store = %*{"schema": 1, "sessions": []}
  for session in sessions.values:
    if session.playerUuid != "":
      store["sessions"].add %*{"id": session.id, "tokenHash": session.tokenHash,
        "playerUuid": session.playerUuid, "playerName": session.playerName, "bot": session.bot,
        "botName": session.botName, "pairedAt": session.pairedAt, "expiresAt": session.expiresAt}
  $store

proc markDirty() =
  ## Schedule the session store for writing; the caller holds the state lock.
  ## Without a directory there is nothing to write and changes are final.
  inc revision
  if directory == "": durableRevision = revision
  elif running: discard wakeWriter.trySend(false)

proc syncDirectory(path: string) =
  ## Make a rename in `path` durable.
  let handle = posix.open(path.cstring, O_RDONLY)
  if handle < 0: raiseOSError(osLastError())
  defer: discard posix.close(handle)
  if fsync(handle) != 0: raiseOSError(osLastError())

proc writeStore(contents: string) =
  ## Atomically replace the session store and synchronize it to disk.
  createDir(directory)
  let path = directory / "sessions.json"
  var file = open(path & ".tmp", fmWrite)
  try:
    file.write(contents)
    file.flushFile()
    if fsync(file.getFileHandle()) != 0: raiseOSError(osLastError())
  finally: file.close()
  moveFile(path & ".tmp", path)
  syncDirectory(directory)

proc loadSessions() =
  ## Restore paired browser sessions so they reconnect after a restart.
  let path = directory / "sessions.json"
  if directory == "" or not fileExists(path): return
  if getFileSize(path) > StoreLimit: raise newException(ValueError, "voice session store exceeds its size limit")
  let store = parseBoundedJson(readFile(path), StoreLimit, 8, 4096)
  if store{"schema"}.getInt != 1 or store{"sessions"}.isNil or store["sessions"].kind != JArray:
    raise newException(ValueError, "voice session store is unreadable")
  for item in store["sessions"]:
    var session = Session(id: item["id"].getStr, tokenHash: item["tokenHash"].getStr,
      playerUuid: item["playerUuid"].getStr, playerName: item["playerName"].getStr,
      bot: item["bot"].getStr, botName: item["botName"].getStr,
      pairedAt: item["pairedAt"].getBiggestInt, expiresAt: item["expiresAt"].getBiggestInt)
    if session.id.len != 32 or session.tokenHash.len != 64 or session.playerUuid.len != 36 or session.bot == "":
      raise newException(ValueError, "voice session record is unreadable")
    if session.expiresAt > now():
      sessions[session.id] = session
      tokens[session.tokenHash] = session.id
    else: inc revision

proc stateJson(session: Session): JsonNode =
  ## Describe a session for its own browser; never includes the token.
  if session.paired:
    %*{"type": "state", "state": "paired", "player": session.playerName, "bot": session.botName,
      "epoch": session.epoch}
  elif session.playerUuid != "":
    %*{"type": "state", "state": "pairing", "bot": session.botName, "epoch": session.epoch}
  elif session.codeExpires > now():
    %*{"type": "state", "state": "waiting", "code": displayCode(session.code),
      "command": "/wayfolk pair " & displayCode(session.code), "expiresIn": session.codeExpires - now(),
      "epoch": session.epoch}
  else:
    %*{"type": "state", "state": "expired"}

proc prune(changed: var bool) =
  ## Remove expired sessions; the caller holds the state lock.
  let at = now()
  var dead: seq[string]
  for id, session in sessions:
    if (session.playerUuid == "" and session.codeExpires + 60 < at) or
        (session.playerUuid != "" and session.expiresAt <= at):
      dead.add id
      if session.playerUuid != "": changed = true
  for id in dead:
    tokens.del(sessions[id].tokenHash)
    sessions.del(id)
  if changed: markDirty()

proc sendSession(id: string, message: string, kind = TextMessage) =
  ## Send to every browser socket authenticated as one session.
  for socket, owner in sockets:
    if owner == id: socket.send(copyString(message), kind)

proc elapsedMs(fromNs, toNs: int64): JsonNode =
  ## Milliseconds between two observed stages, or null if either is missing.
  if fromNs > 0 and toNs >= fromNs: %((toNs - fromNs) div 1_000_000) else: newJNull()

proc openTiming(id: string, commit: int, heldMs = -1): int =
  ## Start timing one turn; the caller holds the lock. The oldest open record
  ## is closed when a session has too many turns without a reply.
  if sessions[id].timings.len >= MaxOpenTimings:
    let oldest = sessions[id].timings[0]
    sessions[id].timings.delete(0)
    let record = %*{"session": id[0 ..< 6], "turn": oldest.id, "outcome": "no reply observed"}
    stderr.writeLine("Wayfolk voice timing " & $record)
  result = sessions[id].nextTiming
  inc sessions[id].nextTiming
  sessions[id].timings.add TurnTiming(id: result, commit: commit, heldMs: heldMs,
    commitAt: if commit >= 0: getMonoTime().ticks else: 0)

proc timingIndex(id: string, timing: int): int =
  ## Position of an open timing record, or -1; the caller holds the lock.
  result = -1
  for i, open in sessions[id].timings:
    if open.id == timing: return i

proc closeTiming(id: string, timing: int, outcome: string, audioAt: int64 = 0) =
  ## Finish one turn's timing record and log its stage durations as one
  ## developer line. Speech text is never included; the caller holds the lock.
  let index = timingIndex(id, timing)
  if index < 0: return
  let t = sessions[id].timings[index]
  sessions[id].timings.delete(index)
  let start = if t.commitAt > 0: t.commitAt else: t.queuedAt
  let record = %*{"session": id[0 ..< 6], "turn": t.id, "input": (if t.commit >= 0: "speech" else: "typed"),
    "outcome": outcome,
    "browser_silence_hold_ms": (if t.heldMs >= 0: %t.heldMs else: newJNull()),
    "stages_ms": {"recognition": elapsedMs(t.commitAt, t.recognizedAt),
      "commit_order_wait": elapsedMs(t.recognizedAt, t.queuedAt),
      "server_pickup": elapsedMs(t.queuedAt, t.takenAt),
      "first_private_message": elapsedMs(t.takenAt, t.replyAt),
      "first_message_audio": elapsedMs(t.replyAt, audioAt)},
    "first_message_after_input_ms": elapsedMs(start, t.replyAt),
    "first_message_audio_after_input_ms": elapsedMs(start, audioAt),
    "reply_matching": ReplyMatching,
    "monotonic_ns": {"taken": t.takenAt, "reply": t.replyAt}}
  stderr.writeLine("Wayfolk voice timing " & $record)
  timingRecords.add $record
  if timingRecords.len > MaxTimingRecords: timingRecords.delete(0)

proc dropSpeech(id: string, outcome: string) =
  ## Discard queued speech, closing the timing of replies never spoken; the
  ## caller holds the lock.
  for timing in sessions[id].speechTimings:
    if timing >= 0: closeTiming(id, timing, outcome)
  sessions[id].speech.setLen(0)
  sessions[id].speechTimings.setLen(0)

proc sessionFor(token: string): string =
  ## Resolve a bearer token to a live session ID; the caller holds the lock.
  var changed = false
  prune(changed)
  tokens.getOrDefault(tokenHash(token))

proc createSession(): JsonNode =
  ## Start a browser session that waits for an in-game pairing command.
  let token = newToken()
  var session = Session(id: hex(randomBytes(16)), tokenHash: tokenHash(token),
    code: newCode(), codeExpires: now() + pairingSeconds)
  withLock stateLock:
    var changed = false
    prune(changed)
    if sessions.len >= MaxSessions:
      var oldest = ""
      for id, existing in sessions:
        if existing.playerUuid == "" and oldest == "": oldest = id
      if oldest != "":
        tokens.del(sessions[oldest].tokenHash)
        sessions.del(oldest)
    if sessions.len >= MaxSessions: raise newException(ValueError, "too many voice sessions")
    sessions[session.id] = session
    tokens[session.tokenHash] = session.id
    result = session.stateJson()
  result["token"] = %token

proc bearer(request: Request): string =
  ## Extract a bearer token from the Authorization header.
  for (key, value) in request.headers:
    if key.toLowerAscii == "authorization" and value.startsWith("Bearer "):
      return value[7 .. ^1].strip

proc header(request: Request, name: string): tuple[found: bool, value: string] =
  ## The single value of a request header; repeated headers count as absent.
  for (key, value) in request.headers:
    if key.cmpIgnoreCase(name) == 0:
      if result.found: return (false, "")
      result = (true, value)

proc loopbackHost(host: string): bool =
  ## True for a Host header naming this machine's loopback interface.
  var name = host
  if name.startsWith("["):
    let close = name.find(']')
    if close < 0: return false
    name = name[1 ..< close]
  else:
    let colon = name.rfind(':')
    if colon >= 0: name = name[0 ..< colon]
  name.toLowerAscii in ["127.0.0.1", "localhost", "::1"]

proc originAllowed(request: Request): bool =
  ## Browsers attach Origin to every request that can change session state.
  ## Accept only an exact configured origin, or a loopback page served by this
  ## listener when none is configured. Missing, repeated and "null" origins
  ## are refused.
  let origin = request.header("Origin")
  if not origin.found or origin.value == "" or origin.value == "null": return false
  if speech.origins.len > 0: return origin.value in speech.origins
  let host = request.header("Host")
  host.found and host.value.loopbackHost and origin.value == "http://" & host.value

proc respondJson(request: Request, code: int, body: JsonNode) =
  var headers: HttpHeaders
  headers["Content-Type"] = "application/json"
  headers["Cache-Control"] = "no-store"
  request.respond(code, headers, $body)

proc respondAsset(request: Request, contentType, body: string) =
  var headers: HttpHeaders
  headers["Content-Type"] = contentType
  headers["Cache-Control"] = "no-store"
  headers["X-Content-Type-Options"] = "nosniff"
  headers["Referrer-Policy"] = "no-referrer"
  headers["Content-Security-Policy"] = "default-src 'self'; connect-src 'self'; media-src 'self' blob:; " &
    "style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'"
  request.respond(200, headers, body)

proc handleHttp(request: Request) {.gcsafe.} =
  {.cast(gcsafe).}:
    withLock stateLock: listenerReady = true
    try:
      let path = request.path
      if path == "/" and request.httpMethod == "GET": request.respondAsset("text/html; charset=utf-8", IndexHtml)
      elif path == "/app.js" and request.httpMethod == "GET": request.respondAsset("text/javascript; charset=utf-8", AppJs)
      elif path == "/healthz": request.respond(200, emptyHttpHeaders(), "ok")
      elif (path == "/ws" and request.httpMethod == "GET") or
          (path == "/api/sessions" and request.httpMethod == "POST") or
          (path == "/api/session" and request.httpMethod == "DELETE"):
        if not request.originAllowed:
          request.respondJson(403, %*{"error": "origin not allowed"})
          return
        if path == "/ws":
          var accepted: bool
          withLock stateLock: accepted = sockets.len < MaxSockets
          if accepted: discard request.upgradeToWebSocket()
          else: request.respond(503)
        elif path == "/api/sessions": request.respondJson(200, createSession())
        else:
          withLock stateLock:
            let id = sessionFor(request.bearer)
            if id != "":
              let saved = sessions[id].playerUuid != ""
              tokens.del(sessions[id].tokenHash)
              sessions.del(id)
              if saved: markDirty()
          request.respondJson(200, %*{"type": "state", "state": "expired"})
      elif path == "/api/session" and request.httpMethod == "GET":
        var body: JsonNode
        withLock stateLock:
          let id = sessionFor(request.bearer)
          body = if id == "": %*{"type": "state", "state": "expired"} else: sessions[id].stateJson()
        request.respondJson(200, body)
      else: request.respond(404)
    except CatchableError as error:
      stderr.writeLine("Wayfolk voice HTTP failure: " & error.msg)
      request.respondJson(500, %*{"error": "voice service error"})

proc commitTiming(id: string, commit: int): int =
  ## Open timing ID of a committed audio turn, or -1; the caller holds the lock.
  result = -1
  for open in sessions[id].timings:
    if open.commit == commit: return open.id

proc queueTurn(id, text: string, timing: int) =
  ## Hand a recognized or typed turn to the server thread; caller holds the lock.
  let session = sessions[id]
  if turns.len >= MaxQueuedTurns:
    closeTiming(id, timing, "server busy")
    sendSession(id, $(%*{"type": "error", "error": "The server is busy; try again in a moment."}))
    return
  turns.add $(%*{"session": id, "player": session.playerUuid, "name": session.playerName,
    "bot": session.bot, "text": text})
  turnTimings.add (session: id, timing: timing)
  let index = timingIndex(id, timing)
  if index >= 0: sessions[id].timings[index].queuedAt = getMonoTime().ticks
  sendSession(id, $(%*{"type": "heard", "text": text}))

proc interrupt(id: string) =
  ## Stop pending speech and discard audio not yet spoken; caller holds the lock.
  ## Recognized and committed input is unaffected.
  inc sessions[id].epoch
  dropSpeech(id, "speech interrupted")

proc deliverRecognized(id: string, result: Recognized) =
  ## Record one finished recognition and hand every turn that is next in
  ## commit order to the server thread; caller holds the lock.
  let recognizedTiming = commitTiming(id, result.turn)
  let recognizedIndex = timingIndex(id, recognizedTiming)
  if recognizedIndex >= 0: sessions[id].timings[recognizedIndex].recognizedAt = getMonoTime().ticks
  sessions[id].recognized.add result
  var found = true
  while found:
    found = false
    for i, waiting in sessions[id].recognized:
      if waiting.turn == sessions[id].nextDelivery:
        sessions[id].recognized.delete(i)
        inc sessions[id].nextDelivery
        let timing = commitTiming(id, waiting.turn)
        if waiting.failed:
          closeTiming(id, timing, "recognition failed")
          sendSession(id, $(%*{"type": "error", "error": "I couldn't hear that clearly; please try again."}))
        elif waiting.text == "":
          closeTiming(id, timing, "nothing recognized")
          sendSession(id, $(%*{"type": "heard", "text": ""}))
        else: queueTurn(id, waiting.text, timing)
        found = true
        break

proc validText(text: string): bool =
  ## Typed turns are non-empty UTF-8 of at most MaxTextLen bytes.
  text.len in 1..MaxTextLen and validateUtf8(text) < 0

proc handleMessage(socket: WebSocket, message: mummy.Message) =
  ## Apply one browser message under the state lock.
  var id = sockets.getOrDefault(socket)
  if id != "" and not sessions.hasKey(id):
    id = ""
    sockets[socket] = ""
  if message.kind == BinaryMessage:
    if id == "" or not sessions[id].paired or not sessions[id].turnOpen: return
    if sessions[id].turn.len + message.data.len <= MaxTurnBytes: sessions[id].turn.add message.data
    return
  if message.kind != TextMessage: return
  let node = parseBoundedJson(message.data, 4096, 4, 16)
  let kind = node{"type"}.getStr
  if kind == "auth":
    id = sessionFor(node{"token"}.getStr)
    if id == "":
      socket.send($(%*{"type": "state", "state": "expired"}))
      socket.close()
      return
    sockets[socket] = id
    socket.send($sessions[id].stateJson())
    return
  if id == "" or not sessions[id].paired:
    socket.send($(%*{"type": "error", "error": "This browser is not paired yet."}))
    return
  # The browser advances its speech epoch before sending start, cancel and
  # text, so the server does the same for every one of them, valid or not.
  case kind
  of "start":
    interrupt(id)
    sessions[id].turn.setLen(0)
    sessions[id].turnOpen = true
  of "cancel":
    # Cancel discards only the open, uncommitted turn; committed turns that
    # are still being recognized are delivered.
    interrupt(id)
    sessions[id].turn.setLen(0)
    sessions[id].turnOpen = false
  of "commit":
    var audio = ""
    swap(audio, sessions[id].turn)
    sessions[id].turnOpen = false
    if audio.len < MinTurnBytes:
      socket.send($(%*{"type": "heard", "text": ""}))
    elif stopping or not jobs.trySend(Job(kind: jkTranscribe, session: id, turn: sessions[id].nextCommit, audio: audio)):
      socket.send($(%*{"type": "error", "error": "Speech recognition is busy; try again in a moment."}))
    else:
      # Optional browser-reported pause before the commit, for timing only.
      let held = node{"held_ms"}
      discard openTiming(id, sessions[id].nextCommit,
        if held != nil and held.kind == JInt and held.getInt in 0..60_000: held.getInt else: -1)
      inc sessions[id].nextCommit
      socket.send($(%*{"type": "status", "status": "transcribing"}))
  of "text":
    let text = node{"text"}.getStr.strip
    interrupt(id)
    if text.validText: queueTurn(id, text, openTiming(id, -1))
    else:
      socket.send($(%*{"type": "error", "error": "That message wasn't sent: typed messages must be 1 to " &
        $MaxTextLen & " bytes of text."}))
      socket.send($sessions[id].stateJson())
  else:
    socket.send($(%*{"type": "error", "error": "unknown message"}))

proc handleSocket(socket: WebSocket, event: WebSocketEvent, message: mummy.Message) {.gcsafe.} =
  {.cast(gcsafe).}:
    try:
      withLock stateLock:
        case event
        of OpenEvent: sockets[socket] = ""
        of MessageEvent: handleMessage(socket, message)
        of ErrorEvent, CloseEvent: sockets.del(socket)
    except CatchableError as error:
      stderr.writeLine("Wayfolk voice socket failure: " & error.msg)
      socket.close()

proc wav(pcm: string): string =
  ## Wrap mono 16-bit PCM in a minimal RIFF/WAVE header.
  proc le32(v: int): string =
    result = newString(4)
    for i in 0..3: result[i] = char((v shr (8 * i)) and 0xff)
  proc le16(v: int): string = le32(v)[0..1]
  "RIFF" & le32(36 + pcm.len) & "WAVEfmt " & le32(16) & le16(1) & le16(1) & le32(SampleRate) &
    le32(SampleRate * 2) & le16(2) & le16(16) & "data" & le32(pcm.len) & pcm

proc openSpeechApi(config: SpeechConfig, capacity = 1): OpenAiApi =
  ## Reuse the configured local service without inheriting cloud credentials.
  newOpenAiApi(baseUrl = config.baseUrl, apiKey = "unused", maxInFlight = capacity,
    curlTimeout = SpeechTimeout)

proc transcribe*(config: SpeechConfig, pcm: string, api: OpenAiApi = nil): string =
  ## Recognize English speech from 16 kHz mono PCM16 using the chat-completions
  ## audio input of the configured speech service.
  let client = if api == nil: openSpeechApi(config) else: api
  defer:
    if api == nil: client.close()
  let
    instructions = TranscriptionMessage(role: "system", content: AsrPrompt)
    audio = TranscriptionAudio(role: "user", content: @[
      AudioPart(`type`: "input_audio", input_audio: AudioInput(data: encode(wav(pcm)), format: "wav"))])
    request = TranscriptionRequest(model: config.model, messages: (instructions, audio))
    reply = client.post("/chat/completions", toJson(request))
    transcript = fromJson(reply.body, TranscriptionResponse)
  if transcript.choices.len == 0:
    raise newException(ValueError, "speech recognition returned no choice")
  result = transcript.choices[0].message.content.strip
  if result.len > MaxTextLen:
    # Cut at a UTF-8 character boundary.
    var cut = MaxTextLen
    while cut > 0 and (result[cut].uint8 and 0xC0) == 0x80: dec cut
    result.setLen(cut)

proc synthesize*(config: SpeechConfig, text: string, api: OpenAiApi = nil): string =
  ## Speak text as a WAV file using the configured speech service.
  let client = if api == nil: openSpeechApi(config) else: api
  defer:
    if api == nil: client.close()
  let request = SpeechRequest(model: config.model, input: text, voice: config.voice, response_format: "wav")
  let response = client.post("/audio/speech", toJson(request))
  if not response.body.startsWith("RIFF"): raise newException(IOError, "speech synthesis did not return WAV audio")
  response.body

proc sentences*(text: string): seq[string] =
  ## Split a reply into sentences so playback can start before all audio exists.
  var current = ""
  for i, c in text:
    current.add c
    if c in {'.', '!', '?'} and (i == text.high or text[i + 1] == ' ') and current.strip.len >= 12:
      result.add current.strip
      current = ""
  if current.strip.len > 0: result.add current.strip

proc speakSession(id: string) =
  ## Synthesize this session's queued replies in order until it is empty or interrupted.
  while true:
    var text: string
    var epoch: int
    # Timing record closed by this reply's first audio, or -1.
    var timing = -1
    withLock stateLock:
      if not sessions.hasKey(id) or sessions[id].speech.len == 0 or stopping:
        if sessions.hasKey(id): sessions[id].speaking = false
        return
      text = sessions[id].speech[0]
      sessions[id].speech.delete(0)
      timing = sessions[id].speechTimings[0]
      sessions[id].speechTimings.delete(0)
      epoch = sessions[id].epoch
    for sentence in sentences(text):
      # Check before every call so an interruption or shutdown waits for at
      # most the call already in flight.
      var live: bool
      withLock stateLock: live = not stopping and sessions.hasKey(id) and sessions[id].epoch == epoch
      if not live: break
      var audio: string
      try: audio = synthesize(speech, sentence, speechApi)
      except CatchableError as error:
        stderr.writeLine("Wayfolk voice synthesis failed: " & error.msg)
        withLock stateLock:
          if sessions.hasKey(id):
            if timing >= 0: closeTiming(id, timing, "speech failed")
            sendSession(id, $(%*{"type": "error", "error": "I couldn't speak that reply."}))
        timing = -1
        break
      withLock stateLock:
        if not sessions.hasKey(id) or sessions[id].epoch != epoch: break
        sendSession(id, $(%*{"type": "audio", "epoch": epoch, "format": "wav"}))
        sendSession(id, audio, BinaryMessage)
        if timing >= 0: closeTiming(id, timing, "spoken", getMonoTime().ticks)
        timing = -1
    if timing >= 0:
      withLock stateLock:
        if sessions.hasKey(id): closeTiming(id, timing, "speech interrupted")

proc workerLoop() {.thread.} =
  {.cast(gcsafe).}:
    while true:
      let job = jobs.recv()
      case job.kind
      of jkStop: break
      of jkSpeak: speakSession(job.session)
      of jkTranscribe:
        var skip: bool
        withLock stateLock: skip = stopping or not sessions.hasKey(job.session)
        if skip: continue
        var text: string
        var failed = false
        try: text = transcribe(speech, job.audio, speechApi)
        except CatchableError as error:
          stderr.writeLine("Wayfolk voice recognition failed: " & error.msg)
          failed = true
        # Speech interruptions do not discard committed input; only a session
        # that ended (unpair, lost authority, shutdown) drops it.
        withLock stateLock:
          if not stopping and sessions.hasKey(job.session):
            deliverRecognized(job.session, Recognized(turn: job.turn, failed: failed, text: text))

proc confirmWrite(written: int, error: string) =
  ## Settle pairings covered by a write; the caller holds the state lock. A
  ## failed write cancels those pairings so nothing claims an unsaved pairing.
  var settled: seq[string]
  for id, session in sessions:
    if session.pairRevision != 0 and session.pairRevision <= written: settled.add id
  for id in settled:
    let session = sessions[id]
    if error == "":
      sessions[id].pairRevision = 0
      sendSession(id, $sessions[id].stateJson())
      notices.add $(%*{"player": session.playerUuid, "message": "Voice paired with " & session.botName & "."})
    else:
      sendSession(id, $(%*{"type": "error", "error": "The server couldn't save this pairing. Get a new code and try again."}))
      sendSession(id, $(%*{"type": "state", "state": "expired"}))
      notices.add $(%*{"player": session.playerUuid,
        "message": "Voice pairing with " & session.botName & " couldn't be saved. Get a new code and try again."})
      tokens.del(session.tokenHash)
      sessions.del(id)
  if error == "": durableRevision = max(durableRevision, written)
  elif settled.len > 0: inc revision

proc flushStore(): bool =
  ## Write the current store if it changed. Returns false after a failed write.
  var contents: string
  var wanted: int
  withLock stateLock:
    if revision == durableRevision: return true
    contents = document()
    wanted = revision
  var error = ""
  try: writeStore(contents)
  except CatchableError as failure:
    error = failure.msg
    stderr.writeLine("Wayfolk voice session store write failed: " & error)
  withLock stateLock: confirmWrite(wanted, error)
  error == ""

proc writerLoop() {.thread.} =
  ## Persist session changes in order, retrying failed writes until they
  ## succeed; a stop request makes one final attempt.
  {.cast(gcsafe).}:
    while true:
      var stopping = wakeWriter.recv()
      while true:
        if flushStore():
          var current: bool
          withLock stateLock: current = revision == durableRevision
          if current: break
        elif stopping: break
        else:
          sleep(WriteRetryMs)
          let next = wakeWriter.tryRecv()
          if next.dataAvailable: stopping = stopping or next.msg
      if stopping: break

proc serveListener(address: string, port: int) =
  ## Run the browser listener and report bind failures to its owner.
  let host = case address
    of "", "0.0.0.0": "127.0.0.1"
    of "::": "[::1]"
    else: (if ':' in address: "[" & address & "]" else: address)
  if port > 0:
    stdout.writeLine("Starting Wayfolk voice at http://" & host & ":" & $port & "/")
    stdout.flushFile()
  try: listener.serve(Port(port), address)
  except CatchableError as e:
    withLock stateLock: listenerError = e.msg

proc listen(endpoint: tuple[address: string, port: int]) {.thread.} =
  {.cast(gcsafe).}: serveListener(endpoint.address, endpoint.port)

proc stopService*() =
  ## Stop the listener and workers; safe to call repeatedly. Queued speech and
  ## recognition are dropped first, so stopping waits only for speech-service
  ## calls already in flight (one per worker, each bounded by SpeechTimeout).
  withLock lifecycleLock:
    if not running: return
    var failed: bool
    withLock stateLock:
      failed = listenerError != ""
      stopping = true
      for session in sessions.mvalues:
        inc session.epoch
        session.speech.setLen(0)
        session.speechTimings.setLen(0)
        session.timings.setLen(0)
        session.turn.setLen(0)
        session.turnOpen = false
    if not failed: listener.close()
    joinThread(listenerThread)
    for _ in 0 ..< WorkerCount: jobs.send(Job(kind: jkStop))
    joinThreads(workers)
    jobs.close()
    jobs = default(Channel[Job])
    if directory != "":
      wakeWriter.send(true)
      joinThread(writer)
      while wakeWriter.tryRecv().dataAvailable: discard
      wakeWriter.close()
      wakeWriter = default(Channel[bool])
    speechApi.close()
    speechApi = nil
    withLock stateLock:
      sessions.clear()
      tokens.clear()
      sockets.clear()
      turns.setLen(0)
      turnTimings.setLen(0)
      timingRecords.setLen(0)
      notices.setLen(0)
    running = false

proc startService*(path, address: string, port: int, config: SpeechConfig) =
  ## Start serving `address:port`, restoring paired sessions from `path`.
  ## Returns after the listener answers its health check.
  withLock lifecycleLock:
    if running: raise newException(ValueError, "voice service already running")
    if port notin 0..65535: raise newException(ValueError, "invalid voice port")
    directory = path
    speech = config
    listenerReady = false
    listenerError = ""
    withLock stateLock:
      stopping = false
      revision = 0
      durableRevision = 0
      loadSessions()
    if directory != "":
      wakeWriter.open(1)
      createThread(writer, writerLoop)
      withLock stateLock:
        if revision != durableRevision: discard wakeWriter.trySend(false)
    listener = newServer(handleHttp, handleSocket, workerThreads = 4, maxBodyLen = 4096,
      maxMessageLen = 65_536)
    speechApi = openSpeechApi(config, WorkerCount * 2)
    jobs.open(64)
    for i in 0 ..< WorkerCount: createThread(workers[i], workerLoop)
    createThread(listenerThread, listen, (address, port))
    running = true
  let probe = newCurly()
  defer: probe.close()
  let deadline = getMonoTime().ticks + 3_000_000_000
  while getMonoTime().ticks < deadline:
    var error: string
    var ready: bool
    withLock stateLock:
      error = listenerError
      ready = listenerReady
    if error != "":
      stopService()
      raise newException(IOError, error)
    if ready: return
    try: discard probe.get("http://" & address & ":" & $port & "/healthz", timeout = 1)
    except CatchableError: sleep(10)
  stopService()
  raise newException(IOError, "voice listener startup deadline exceeded")

proc pairCode*(code, playerUuid, playerName, bot, botName: string): JsonNode =
  ## Bind the waiting browser session holding `code` to an authenticated player
  ## and bot. Codes are single use and expire after five minutes. The pairing
  ## becomes active, and the browser and player are told, only after the
  ## session store is durably written; `takeNotice` carries the outcome.
  let wanted = normalizeCode(code)
  if playerUuid.len != 36 or bot.len notin 1..64:
    return %*{"ok": false, "message": "That player or bot identity is invalid."}
  withLock stateLock:
    var changed = false
    prune(changed)
    var found = ""
    for id, session in sessions:
      if session.playerUuid == "" and session.code == wanted and wanted.len == CodeLength: found = id
    if found == "" or sessions[found].codeExpires <= now():
      return %*{"ok": false, "message": "That code isn't valid. Codes work once and expire after five minutes."}
    var owned: seq[string]
    for id, session in sessions:
      if session.playerUuid == playerUuid: owned.add id
    while owned.len >= MaxSessionsPerPlayer:
      tokens.del(sessions[owned[0]].tokenHash)
      sendSession(owned[0], $(%*{"type": "state", "state": "expired"}))
      sessions.del(owned[0])
      owned.delete(0)
    sessions[found].code = ""
    sessions[found].codeExpires = 0
    sessions[found].playerUuid = playerUuid
    sessions[found].playerName = playerName
    sessions[found].bot = bot
    sessions[found].botName = botName
    sessions[found].pairedAt = now()
    sessions[found].expiresAt = now() + SessionSeconds
    markDirty()
    sessions[found].pairRevision = revision
    if directory == "": confirmWrite(revision, "")
    else: sendSession(found, $sessions[found].stateJson())
  %*{"ok": true, "pending": directory != "", "message": "Code accepted; saving the voice pairing with " & botName & "."}

proc unpairPlayer*(playerUuid: string): int =
  ## Remove every voice session paired to a player. Returns how many ended.
  withLock stateLock:
    var dead: seq[string]
    for id, session in sessions:
      if session.playerUuid == playerUuid: dead.add id
    for id in dead:
      sendSession(id, $(%*{"type": "state", "state": "expired"}))
      tokens.del(sessions[id].tokenHash)
      sessions.del(id)
    if dead.len > 0: markDirty()
    result = dead.len

proc endSession*(sessionId, text: string) =
  ## End one session, for example after its player lost authority over the
  ## paired bot, showing `text` in its browser first.
  withLock stateLock:
    if not sessions.hasKey(sessionId): return
    sendSession(sessionId, $(%*{"type": "error", "error": text}))
    sendSession(sessionId, $(%*{"type": "state", "state": "expired"}))
    tokens.del(sessions[sessionId].tokenHash)
    sessions.del(sessionId)
    markDirty()

proc endBotSessions*(bot, text: string): int =
  ## End every session paired with `bot`, for example when an operator clears
  ## its owner, showing `text` first. Returns how many ended.
  withLock stateLock:
    var dead: seq[string]
    for id, session in sessions:
      if session.bot == bot and session.playerUuid != "": dead.add id
    for id in dead:
      sendSession(id, $(%*{"type": "error", "error": text}))
      sendSession(id, $(%*{"type": "state", "state": "expired"}))
      tokens.del(sessions[id].tokenHash)
      sessions.del(id)
    if dead.len > 0: markDirty()
    result = dead.len

proc takeNotice*(): string =
  ## Next in-game message for a player as `{"player","message"}`, or empty.
  withLock stateLock:
    if notices.len > 0:
      result = copyString(notices[0])
      notices.delete(0)

proc nextTurn*(): string =
  ## Next recognized player turn as JSON, or an empty string.
  withLock stateLock:
    if turns.len > 0:
      result = copyString(turns[0])
      turns.delete(0)
      let (id, timing) = turnTimings[0]
      turnTimings.delete(0)
      if sessions.hasKey(id):
        let index = timingIndex(id, timing)
        if index >= 0: sessions[id].timings[index].takenAt = getMonoTime().ticks

proc takeTimings*(): seq[string] =
  ## Finished per-turn timing records as JSON, oldest first, for developers.
  withLock stateLock:
    for record in timingRecords: result.add copyString(record)
    timingRecords.setLen(0)

proc queueReply*(bot, playerUuid, text: string) =
  ## Show and speak a bot's private reply in that player's paired sessions.
  if text.strip.len == 0: return
  withLock stateLock:
    if stopping: return
    for id, session in sessions.mpairs:
      if session.bot != bot or session.playerUuid != playerUuid or not session.paired: continue
      sendSession(id, $(%*{"type": "reply", "bot": session.botName, "text": text}))
      # Replies carry no turn ID: the first private message after the server
      # took a turn closes that turn's text stage, whatever the message is.
      var timing = -1
      for open in session.timings.mitems:
        if open.takenAt > 0 and open.replyAt == 0:
          open.replyAt = getMonoTime().ticks
          timing = open.id
          break
      var connected = false
      for owner in sockets.values:
        if owner == id: connected = true
      if not connected or session.speech.len >= MaxQueuedSpeech:
        if timing >= 0: closeTiming(id, timing, if connected: "text only: speech queue full" else: "text only: browser disconnected")
        continue
      session.speech.add copyString(text)
      session.speechTimings.add timing
      if not session.speaking and jobs.trySend(Job(kind: jkSpeak, session: id)):
        session.speaking = true

proc showNotice*(sessionId, text: string) =
  ## Show a short service notice in one session's browser.
  withLock stateLock:
    if sessions.hasKey(sessionId): sendSession(sessionId, $(%*{"type": "error", "error": text}))
