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
  std/[locks, math, monotimes, options, os, strutils, tables, times, unicode],
  curly, jsony, mummy, openai_leap,
  ./[speech, wire],
  service/[browser_http, pairing, session_store, timing]

export speech, wire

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
    ## Optional speaker display override per queued speech item (empty uses session.botName).
    speechSpeakers: seq[string]
    ## Timing record ID for each queued speech item, or -1.
    speechTimings: seq[int]
    ## Open per-turn developer timings, oldest first.
    timing: TimingQueue
    ## Committed audio turns are numbered and delivered in commit order, even
    ## when recognition finishes out of order on different workers.
    nextCommit, nextDelivery: int
    recognized: seq[Recognized]

  Recognized = object
    turn: int
    failed: bool
    text: string
    rms: float64

  JobKind = enum
    jkTranscribe, jkSpeak, jkStop

  Job = object
    kind: JobKind
    session: string
    turn: int
    audio: string

  TtsCacheEntry = object
    format: string
    sampleRate: int
    data: string


const
  PairingSeconds = 300
  SessionSeconds = 30 * 24 * 60 * 60
  MaxSessions = 256
  MaxSessionsPerPlayer = 4
  MaxSockets = 128
  MinTurnBytes = SampleRate * 2 div 4
  MaxTurnBytes = SampleRate * 2 * 30
  MaxQueuedTurns = 64
  MaxQueuedSpeech = 24
  MaxTimingRecords = 32
  MaxTtsCacheEntries = 64
  MaxCachedSpeechLen = 80
  MaxCachedAudioBytes = 256_000
  CachedPcmFrameBytes = StreamChunkBytes * 4
  WorkerCount = 3
  WriteRetryMs = 2_000

var
  pairingSeconds* = PairingSeconds ## Pairing code lifetime; tests shorten it.
  stateLock, lifecycleLock, recordLock: Lock
  sessions: OrderedTable[string, Session]
  tokens: Table[string, string]
  sockets: Table[WebSocket, string]
  ttsCache: OrderedTable[string, TtsCacheEntry]
  turns: seq[tuple[turn: VoiceTurn, timing: int]]
  notices: seq[VoiceNotice]
  ## Finished timing records kept for developer inspection.
  timingRecords: seq[VoiceTiming]
  directory, recordDir, listenerError: string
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
  speechConfig: SpeechConfig
  speechApi: OpenAiApi

initLock(stateLock)
initLock(lifecycleLock)
initLock(recordLock)

proc splitBotSpeaker(spec: string): tuple[bot, speaker: string] =
  ## Allow `sessionBot|SpeakerName` so a paired session can speak as another speaker (e.g. Racha).
  let bar = spec.find('|')
  if bar > 0 and bar < spec.high:
    (spec[0 ..< bar], spec[bar + 1 .. ^1])
  else:
    (spec, "")

proc saveVoiceRecording(sessionId: string, turn: int, playerUuid, playerName, bot, pcm, transcript: string,
    failed: bool, recognitionMs: int64) =
  ## Persist one raw 16 kHz mono PCM16 turn as WAV + manifest.jsonl when WAYFOLK_VOICE_RECORD_DIR is set.
  let dir = recordDir
  if dir.len == 0 or pcm.len == 0: return
  try:
    let nowTime = getTime()
    let tsMs = nowTime.toUnix() * 1000 + (nowTime.nanosecond div 1_000_000)
    let stamp = nowTime.utc().format("yyyyMMdd-HHmmss")
    let shortSid = if sessionId.len >= 6: sessionId[0 ..< 6] else: sessionId
    let fname = stamp & "-" & shortSid & "-t" & $turn & ".wav"
    let wavPath = dir / fname
    let tmpPath = wavPath & ".tmp"
    let manifestPath = dir / "manifest.jsonl"
    let durMs = (pcm.len * 1000) div (SampleRate * 2)
    let meta = VoiceRecordingMeta(
      file: fname,
      ts_ms: tsMs,
      session: shortSid,
      turn: turn,
      player_uuid: playerUuid,
      player_name: playerName,
      bot: bot,
      sample_rate: SampleRate,
      channels: 1,
      bits_per_sample: 16,
      bytes: pcm.len,
      duration_ms: durMs,
      asr_model: speechConfig.model,
      transcript: transcript,
      failed: failed,
      recognition_ms: recognitionMs
    )
    let wavBytes = wav(pcm)
    let line = toJson(meta) & "\n"
    withLock recordLock:
      createDir(dir)
      writeFile(tmpPath, wavBytes)
      moveFile(tmpPath, wavPath)
      let f = open(manifestPath, fmAppend)
      try: f.write(line)
      finally: f.close()
  except CatchableError as e:
    stderr.writeLine("Wayfolk voice recording write failed: " & e.msg)

proc now(): int64 =
  ## Read the wall clock for durable session expiry.
  getTime().toUnix

proc copyString(value: string): string =
  ## Copy a string into the calling thread's allocation.
  result = newString(value.len)
  if value.len > 0: copyMem(addr result[0], unsafeAddr value[0], value.len)

proc paired(session: Session): bool =
  ## True once a pairing is durably saved and may carry turns.
  session.playerUuid != "" and session.pairRevision == 0

proc document(): string =
  ## Paired sessions, including pairings waiting to be saved; pending pairing
  ## codes are deliberately short-lived. The caller holds the state lock.
  var saved: seq[SavedVoiceSession]
  for session in sessions.values:
    if session.playerUuid != "":
      saved.add SavedVoiceSession(id: session.id, tokenHash: session.tokenHash,
        playerUuid: session.playerUuid, playerName: session.playerName, bot: session.bot,
        botName: session.botName, pairedAt: session.pairedAt, expiresAt: session.expiresAt)
  storeDocument(saved)

proc markDirty() =
  ## Schedule the session store for writing; the caller holds the state lock.
  ## Without a directory there is nothing to write and changes are final.
  inc revision
  if directory == "": durableRevision = revision
  elif running: discard wakeWriter.trySend(false)

proc loadSessions() =
  ## Restore paired browser sessions so they can reconnect after a restart.
  for item in readVoiceStore(directory):
    var session = Session(id: item.id, tokenHash: item.tokenHash, playerUuid: item.playerUuid,
      playerName: item.playerName, bot: item.bot, botName: item.botName, pairedAt: item.pairedAt,
      expiresAt: item.expiresAt)
    if session.id.len != 32 or session.tokenHash.len != 64 or session.playerUuid.len != 36 or session.bot == "":
      raise newException(ValueError, "voice session record is unreadable")
    if session.expiresAt > now():
      sessions[session.id] = session
      tokens[session.tokenHash] = session.id
    else: inc revision

proc waitingState(session: Session): BrowserWaiting =
  ## Report the pairing command and remaining lifetime to its own browser.
  let code = displayCode(session.code)
  BrowserWaiting(`type`: "state", state: "waiting", code: code, command: "/wayfolk pair " & code,
    expiresIn: session.codeExpires - now(), epoch: session.epoch)

proc stateJson(session: Session): string =
  ## Encode a session for its own browser.
  if session.paired:
    toJson BrowserPaired(`type`: "state", state: "paired", player: session.playerName,
      bot: session.botName, epoch: session.epoch)
  elif session.playerUuid != "":
    toJson BrowserPairing(`type`: "state", state: "pairing", bot: session.botName, epoch: session.epoch)
  elif session.codeExpires > now():
    toJson session.waitingState()
  else:
    toJson expiredState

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

proc openTiming(id: string, commit: int, heldMs = -1): int =
  ## Start measuring a turn for the locked session.
  sessions[id].timing.beginTiming(id[0 ..< 6], commit, heldMs)

proc closeTiming(id: string, timing: int, outcome: string, audioAt: int64 = 0) =
  ## Record a finished turn without storing speech content. The caller holds the lock.
  let completed = sessions[id].timing.finishTiming(id[0 ..< 6], timing, outcome, audioAt)
  if completed.isNone: return
  let record = completed.get()
  stderr.writeLine("Wayfolk voice timing " & toJson(record))
  timingRecords.add record
  if timingRecords.len > MaxTimingRecords: timingRecords.delete(0)

proc dropSpeech(id: string, outcome: string) =
  ## Discard queued speech, closing the timing of replies never spoken; the
  ## caller holds the lock.
  for timing in sessions[id].speechTimings:
    if timing >= 0: closeTiming(id, timing, outcome)
  sessions[id].speech.setLen(0)
  sessions[id].speechSpeakers.setLen(0)
  sessions[id].speechTimings.setLen(0)

proc sessionFor(token: string): string =
  ## Resolve a bearer token to a live session ID; the caller holds the lock.
  var changed = false
  prune(changed)
  tokens.getOrDefault(tokenHash(token))

proc createSession(): BrowserSessionCreated =
  ## Start a browser session that waits for an in-game pairing command.
  let token = newToken()
  var session = Session(id: newSessionId(), tokenHash: tokenHash(token),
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
    let waiting = session.waitingState()
    result = BrowserSessionCreated(`type`: waiting.`type`, state: waiting.state, code: waiting.code,
      command: waiting.command, expiresIn: waiting.expiresIn, epoch: waiting.epoch, token: token)

proc handleHttp(request: Request) {.gcsafe.} =
  ## Route browser messages while keeping session mutations under the state lock.
  {.cast(gcsafe).}:
    withLock stateLock: listenerReady = true
    try:
      let path = request.path
      if request.respondPublicVoiceAsset(): return
      if (path == "/ws" and request.httpMethod == "GET") or
          (path == "/api/sessions" and request.httpMethod == "POST") or
          (path == "/api/session" and request.httpMethod == "DELETE"):
        if not request.originAllowed(speechConfig.origins):
          request.respondJson(403, toJson(HttpError(error: "origin not allowed")))
          return
        if path == "/ws":
          var accepted: bool
          withLock stateLock: accepted = sockets.len < MaxSockets
          if accepted: discard request.upgradeToWebSocket()
          else: request.respond(503)
        elif path == "/api/sessions": request.respondJson(200, toJson(createSession()))
        else:
          withLock stateLock:
            let id = sessionFor(request.bearer)
            if id != "":
              let saved = sessions[id].playerUuid != ""
              tokens.del(sessions[id].tokenHash)
              sessions.del(id)
              if saved: markDirty()
          request.respondJson(200, toJson(expiredState))
      elif path == "/api/session" and request.httpMethod == "GET":
        var body: string
        withLock stateLock:
          let id = sessionFor(request.bearer)
          body = if id == "": toJson(expiredState) else: sessions[id].stateJson()
        request.respondJson(200, body)
      else: request.respond(404)
    except CatchableError as error:
      stderr.writeLine("Wayfolk voice HTTP failure: " & error.msg)
      request.respondJson(500, toJson(HttpError(error: "voice service error")))

proc commitTiming(id: string, commit: int): int =
  ## Open timing ID of a committed audio turn, or -1; the caller holds the lock.
  result = -1
  for open in sessions[id].timing.open:
    if open.commit == commit: return open.id

proc queueTurn(id, text: string, timing: int) =
  ## Hand a recognized or typed turn to the server thread; caller holds the lock.
  let session = sessions[id]
  if turns.len >= MaxQueuedTurns:
    closeTiming(id, timing, "server busy")
    sendSession(id, errorFrame("The server is busy; try again in a moment."))
    return
  turns.add (VoiceTurn(session: id, player: session.playerUuid, name: session.playerName,
    bot: session.bot, text: text), timing)
  let index = sessions[id].timing.timingIndex(timing)
  if index >= 0: sessions[id].timing.open[index].queuedAt = getMonoTime().ticks
  sendSession(id, heardFrame(text))

proc interrupt(id: string) =
  ## Stop pending speech and discard audio not yet spoken; caller holds the lock.
  ## Recognized and committed input is unaffected.
  inc sessions[id].epoch
  dropSpeech(id, "speech interrupted")

proc pcmSpeechStats*(pcm: string): tuple[rms: float64, peak: int, activePct: float64] =
  ## Measure 16-bit little-endian mono PCM RMS, peak sample, and % of active (>400) samples.
  let n = pcm.len div 2
  if n <= 0:
    return (0.0, 0, 0.0)
  var sumSq = 0.0
  var peak = 0
  var active = 0
  var i = 0
  while i + 1 < pcm.len:
    let lo = uint16(ord(pcm[i]))
    let hi = uint16(ord(pcm[i + 1]))
    let s = int(cast[int16](lo or (hi shl 8)))
    let a = abs(s)
    if a > peak: peak = a
    if a > 400: inc active
    sumSq += float64(s) * float64(s)
    i += 2
  (sqrt(sumSq / float64(n)), peak, float64(active) * 100.0 / float64(n))

proc isTooQuietForSpeech*(pcm: string): bool =
  ## Reject muted/room-hiss/click clips before invoking ASR so the model never hallucinates on silence.
  let s = pcmSpeechStats(pcm)
  s.rms < 400.0 or s.peak < 3000 or s.activePct < 5.0

proc isWeakSignalHallucination*(text: string, rms: float64): bool =
  ## Drop classic 1-3 word ASR silence/bump hallucinations ("Thank you.", "Alright.") when clip energy is weak.
  if rms >= 1800.0: return false
  var cleaned = ""
  for ch in text.toLowerAscii:
    if ch in {'a'..'z', '0'..'9', ' '}:
      cleaned.add ch
    elif ch in {'-', '_', '\'', '.', ',', '!', '?', '[', ']', '(', ')'}:
      cleaned.add ' '
  let phrase = strutils.splitWhitespace(cleaned).join(" ")
  if phrase.len == 0: return true
  const phantoms = [
    "thank you", "thanks", "thank you very much", "thanks for watching",
    "alright", "all right", "okay", "ok", "bye", "goodbye", "you",
    "yeah", "yep", "yes", "no", "oh", "mm hmm", "uh huh", "mhm",
    "you re welcome", "subtitles", "music", "applause", "silence"
  ]
  phrase in phantoms

proc isCoughOrFiller*(text: string): bool =
  ## Drop pure cough/throat-clear/laughter interjections from ASR without touching VAD/pause detection.
  var cleaned = ""
  for ch in text.toLowerAscii:
    if ch in {'a'..'z', '0'..'9', ' '}:
      cleaned.add ch
    elif ch in {'-', '_', '\'', '.', ',', '!', '?', '[', ']', '(', ')'}:
      cleaned.add ' '
  let words = strutils.splitWhitespace(cleaned)
  if words.len == 0 or words.len > 3: return false
  const fillers = ["heh", "he", "ha", "hah", "haha", "huh", "hm", "hmm", "hmmm",
    "uh", "um", "umm", "eh", "ah", "ahem", "cough", "coughs", "coughing", "sniff", "sigh", "throat"]
  for w in words:
    if w notin fillers: return false
  true

proc deliverRecognized(id: string, result: Recognized) =
  ## Record one finished recognition and hand every turn that is next in
  ## commit order to the server thread; caller holds the lock.
  let recognizedTiming = commitTiming(id, result.turn)
  let recognizedIndex = sessions[id].timing.timingIndex(recognizedTiming)
  if recognizedIndex >= 0: sessions[id].timing.open[recognizedIndex].recognizedAt = getMonoTime().ticks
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
          sendSession(id, errorFrame("I couldn't hear that clearly; please try again."))
        elif waiting.text == "" or isCoughOrFiller(waiting.text) or isWeakSignalHallucination(waiting.text, waiting.rms):
          closeTiming(id, timing, "nothing recognized")
          sendSession(id, heardFrame(""))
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
  let input = fromJson(message.data, BrowserMessage)
  let kind = input.`type`
  if kind == "auth":
    id = sessionFor(input.token)
    if id == "":
      socket.send(toJson(expiredState))
      socket.close()
      return
    sockets[socket] = id
    socket.send(sessions[id].stateJson())
    return
  if id == "" or not sessions[id].paired:
    socket.send(errorFrame("This browser is not paired yet."))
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
      socket.send(heardFrame(""))
    elif stopping or not jobs.trySend(Job(kind: jkTranscribe, session: id, turn: sessions[id].nextCommit, audio: audio)):
      socket.send(errorFrame("Speech recognition is busy; try again in a moment."))
    else:
      # Optional browser-reported pause before the commit, for timing only.
      let held = input.held_ms.get(-1)
      discard openTiming(id, sessions[id].nextCommit,
        if held in 0..60_000: held else: -1)
      inc sessions[id].nextCommit
      socket.send(toJson(BrowserStatus(`type`: "status", status: "transcribing")))
  of "text":
    let text = input.text.strip
    interrupt(id)
    if text.validText: queueTurn(id, text, openTiming(id, -1))
    else:
      socket.send(errorFrame("That message wasn't sent: typed messages must be 1 to " & $MaxTextLen & " bytes of text."))
      socket.send(sessions[id].stateJson())
  else:
    socket.send(errorFrame("unknown message"))

proc handleSocket(socket: WebSocket, event: WebSocketEvent, message: mummy.Message) {.gcsafe.} =
  ## Handle one websocket event and discard closed sockets from the session map.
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

proc sentences*(text: string): seq[string] =
  ## Split a reply into sentences so playback can start before all audio exists.
  var current = ""
  for i, c in text:
    current.add c
    if c in {'.', '!', '?'} and (i == text.high or text[i + 1] == ' ') and current.strip.len >= 12:
      result.add current.strip
      current = ""
  if current.strip.len > 0: result.add current.strip

proc lookupTtsCache(key: string): Option[TtsCacheEntry] =
  ## Fetch a cached short TTS clip and refresh its LRU position; caller holds stateLock.
  if not ttsCache.hasKey(key): return none(TtsCacheEntry)
  let entry = ttsCache[key]
  ttsCache.del(key)
  ttsCache[key] = entry
  some(entry)

proc storeTtsCache(key: string, entry: TtsCacheEntry) =
  ## Save a short TTS clip in the bounded LRU cache; caller holds stateLock.
  if ttsCache.hasKey(key): ttsCache.del(key)
  elif ttsCache.len >= MaxTtsCacheEntries:
    var oldest = ""
    for k in ttsCache.keys:
      oldest = k
      break
    if oldest != "": ttsCache.del(oldest)
  ttsCache[key] = entry

proc sendAudioChunk(id: string, epoch: int, format: string, sampleRate: int,
    data: string, timing: var int, speaker = ""): bool =
  ## Send one audio frame if the session is still live on the same speech epoch.
  withLock stateLock:
    if stopping or not sessions.hasKey(id) or sessions[id].epoch != epoch:
      return false
    let sr = if sampleRate > 0: some(sampleRate) else: none(int)
    let sp = if speaker.len > 0: some(speaker) else: none(string)
    sendSession(id, toJson(BrowserAudio(`type`: "audio", epoch: epoch, format: format, sampleRate: sr, speaker: sp)))
    sendSession(id, data, BinaryMessage)
    if timing >= 0:
      closeTiming(id, timing, "spoken", getMonoTime().ticks)
      timing = -1
    return true

proc speakSession(id: string) =
  ## Synthesize this session's queued replies in order until it is empty or interrupted.
  while true:
    var text: string
    var speaker: string
    var epoch: int
    # Timing record closed by this reply's first audio, or -1.
    var timing = -1
    withLock stateLock:
      if not sessions.hasKey(id) or sessions[id].speech.len == 0 or stopping:
        if sessions.hasKey(id): sessions[id].speaking = false
        return
      text = sessions[id].speech[0]
      sessions[id].speech.delete(0)
      speaker = if sessions[id].speechSpeakers.len > 0: sessions[id].speechSpeakers[0] else: ""
      if sessions[id].speechSpeakers.len > 0: sessions[id].speechSpeakers.delete(0)
      timing = sessions[id].speechTimings[0]
      sessions[id].speechTimings.delete(0)
      epoch = sessions[id].epoch
    for sentence in sentences(text):
      # Check before every call so an interruption or shutdown waits for at
      # most the chunk already in flight.
      var live: bool
      withLock stateLock: live = not stopping and sessions.hasKey(id) and sessions[id].epoch == epoch
      if not live: break
      let spoken = speakableText(sentence)
      if spoken.len == 0: continue
      let cacheKey = activeProfile(speechConfig, speaker).cacheTag() & "\x00" & spoken
      var cached: Option[TtsCacheEntry]
      withLock stateLock: cached = lookupTtsCache(cacheKey)
      if cached.isSome:
        let entry = cached.get()
        if entry.format == "pcm":
          var offset = 0
          var ok = true
          while offset < entry.data.len:
            let stop = min(entry.data.len, offset + CachedPcmFrameBytes)
            if not sendAudioChunk(id, epoch, entry.format, entry.sampleRate,
                entry.data[offset ..< stop], timing, speaker):
              ok = false
              break
            offset = stop
          if not ok: break
        else:
          if not sendAudioChunk(id, epoch, entry.format, entry.sampleRate, entry.data, timing, speaker):
            break
        continue

      let wantCache = spoken.len <= MaxCachedSpeechLen
      var cacheFmt = ""
      var cacheRate = 0
      var cacheBuf = ""
      var completed = true
      try:
        synthesizeStream(speechConfig, spoken, proc(format: string, sampleRate: int, chunk: string): bool {.closure, gcsafe.} =
          {.cast(gcsafe).}:
            if not sendAudioChunk(id, epoch, format, sampleRate, chunk, timing, speaker):
              completed = false
              return false
          if wantCache and cacheBuf.len + chunk.len <= MaxCachedAudioBytes:
            cacheFmt = format
            cacheRate = sampleRate
            cacheBuf.add chunk
          true
        , speechApi, speaker = speaker)
      except CatchableError as error:
        stderr.writeLine("Wayfolk voice synthesis failed: " & error.msg)
        withLock stateLock:
          if sessions.hasKey(id):
            if timing >= 0: closeTiming(id, timing, "speech failed")
            sendSession(id, errorFrame("I couldn't speak that reply."))
        timing = -1
        break
      if not completed: break
      if wantCache and cacheBuf.len > 0 and cacheFmt != "":
        withLock stateLock:
          if not stopping:
            storeTtsCache(cacheKey, TtsCacheEntry(format: cacheFmt, sampleRate: cacheRate, data: cacheBuf))
    if timing >= 0:
      withLock stateLock:
        if sessions.hasKey(id): closeTiming(id, timing, "speech interrupted")

proc workerLoop() {.thread.} =
  ## Process speech jobs without blocking browser or Minecraft requests.
  {.cast(gcsafe).}:
    while true:
      let job = jobs.recv()
      case job.kind
      of jkStop: break
      of jkSpeak: speakSession(job.session)
      of jkTranscribe:
        var skip: bool
        var recPlayerUuid, recPlayerName, recBot: string
        withLock stateLock:
          skip = stopping or not sessions.hasKey(job.session)
          if not skip:
            recPlayerUuid = copyString(sessions[job.session].playerUuid)
            recPlayerName = copyString(sessions[job.session].playerName)
            recBot = copyString(sessions[job.session].bot)
        if skip: continue
        var text: string
        var failed = false
        let stats = pcmSpeechStats(job.audio)
        let t0 = getMonoTime().ticks
        if not isTooQuietForSpeech(job.audio):
          try: text = transcribe(speechConfig, job.audio, speechApi)
          except CatchableError as error:
            stderr.writeLine("Wayfolk voice recognition failed: " & error.msg)
            failed = true
        let recMs = (getMonoTime().ticks - t0) div 1_000_000
        saveVoiceRecording(job.session, job.turn, recPlayerUuid, recPlayerName, recBot,
          job.audio, text, failed, recMs)
        # Speech interruptions do not discard committed input; only a session
        # that ended (unpair, lost authority, shutdown) drops it.
        withLock stateLock:
          if not stopping and sessions.hasKey(job.session):
            deliverRecognized(job.session, Recognized(turn: job.turn, failed: failed, text: text, rms: stats.rms))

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
      sendSession(id, sessions[id].stateJson())
      notices.add VoiceNotice(player: session.playerUuid,
        message: "Voice paired with " & session.botName & ".")
    else:
      sendSession(id, errorFrame("The server couldn't save this pairing. Get a new code and try again."))
      sendSession(id, toJson(expiredState))
      notices.add VoiceNotice(player: session.playerUuid,
        message: "Voice pairing with " & session.botName & " couldn't be saved. Get a new code and try again.")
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
  try: writeVoiceStore(directory, contents)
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
  ## Run the browser listener on its owned thread.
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
        session.speechSpeakers.setLen(0)
        session.speechTimings.setLen(0)
        session.timing.open.setLen(0)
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
      ttsCache.clear()
      turns.setLen(0)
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
    recordDir = getEnv("WAYFOLK_VOICE_RECORD_DIR").strip()
    speechConfig = config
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

proc pairCode*(code, playerUuid, playerName, bot, botName: string): PairingResult =
  ## Bind the waiting browser session holding `code` to an authenticated player
  ## and bot. Codes are single use and expire after five minutes. The pairing
  ## becomes active, and the browser and player are told, only after the
  ## session store is durably written; `takeNotice` carries the outcome.
  let wanted = normalizeCode(code)
  if playerUuid.len != 36 or bot.len notin 1..64:
    return PairingResult(message: "That player or bot identity is invalid.")
  withLock stateLock:
    var changed = false
    prune(changed)
    var found = ""
    for id, session in sessions:
      if session.playerUuid == "" and session.code == wanted and wanted.len == CodeLength: found = id
    if found == "" or sessions[found].codeExpires <= now():
      return PairingResult(message: "That code isn't valid. Codes work once and expire after five minutes.")
    var owned: seq[string]
    for id, session in sessions:
      if session.playerUuid == playerUuid: owned.add id
    while owned.len >= MaxSessionsPerPlayer:
      tokens.del(sessions[owned[0]].tokenHash)
      sendSession(owned[0], toJson(expiredState))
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
    else: sendSession(found, sessions[found].stateJson())
  PairingResult(ok: true, pending: some(directory != ""),
    message: "Code accepted; saving the voice pairing with " & botName & ".")

proc unpairPlayer*(playerUuid: string): int =
  ## Remove every voice session paired to a player. Returns how many ended.
  withLock stateLock:
    var dead: seq[string]
    for id, session in sessions:
      if session.playerUuid == playerUuid: dead.add id
    for id in dead:
      sendSession(id, toJson(expiredState))
      tokens.del(sessions[id].tokenHash)
      sessions.del(id)
    if dead.len > 0: markDirty()
    result = dead.len

proc endSession*(sessionId, text: string) =
  ## End one session, for example after its player lost authority over the
  ## paired bot, showing `text` in its browser first.
  withLock stateLock:
    if not sessions.hasKey(sessionId): return
    sendSession(sessionId, errorFrame(text))
    sendSession(sessionId, toJson(expiredState))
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
      sendSession(id, errorFrame(text))
      sendSession(id, toJson(expiredState))
      tokens.del(sessions[id].tokenHash)
      sessions.del(id)
    if dead.len > 0: markDirty()
    result = dead.len

proc takeNotice*(): string =
  ## Next in-game message for a player as `{"player","message"}`, or empty.
  withLock stateLock:
    if notices.len > 0:
      result = toJson(notices[0])
      notices.delete(0)

proc nextTurn*(): string =
  ## Next recognized player turn as JSON, or an empty string.
  withLock stateLock:
    if turns.len > 0:
      let (turn, timing) = turns[0]
      turns.delete(0)
      result = toJson(turn)
      let id = turn.session
      if sessions.hasKey(id):
        let index = sessions[id].timing.timingIndex(timing)
        if index >= 0: sessions[id].timing.open[index].takenAt = getMonoTime().ticks

proc takeTimings*(): seq[string] =
  ## Finished per-turn timing records as JSON, oldest first, for developers.
  withLock stateLock:
    for record in timingRecords: result.add toJson(record)
    timingRecords.setLen(0)

proc queueSpeechChunk*(bot, playerUuid, text: string) =
  ## Queue an incremental spoken clause for TTS while the bot's reply is still streaming.
  if text.strip.len == 0: return
  let (targetBot, speakerOverride) = splitBotSpeaker(bot)
  withLock stateLock:
    if stopping: return
    for id, session in sessions.mpairs:
      if session.bot != targetBot or session.playerUuid != playerUuid or not session.paired: continue
      var timing = -1
      for open in session.timing.open.mitems:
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
      session.speechSpeakers.add copyString(speakerOverride)
      session.speechTimings.add timing
      if not session.speaking and jobs.trySend(Job(kind: jkSpeak, session: id)):
        session.speaking = true

proc displayReply*(bot, playerUuid, text: string) =
  ## Show a bot's completed reply text in paired browsers without re-speaking
  ## audio that was already streamed incrementally.
  if text.strip.len == 0: return
  let (targetBot, speakerOverride) = splitBotSpeaker(bot)
  withLock stateLock:
    if stopping: return
    for id, session in sessions.mpairs:
      if session.bot != targetBot or session.playerUuid != playerUuid or not session.paired: continue
      let displayBot = if speakerOverride.len > 0: speakerOverride else: session.botName
      sendSession(id, toJson(BrowserReply(`type`: "reply", bot: displayBot, text: text)))

proc queueReply*(bot, playerUuid, text: string) =
  ## Show and speak a bot's private reply in that player's paired sessions.
  if text.strip.len == 0: return
  let (targetBot, speakerOverride) = splitBotSpeaker(bot)
  withLock stateLock:
    if stopping: return
    for id, session in sessions.mpairs:
      if session.bot != targetBot or session.playerUuid != playerUuid or not session.paired: continue
      let displayBot = if speakerOverride.len > 0: speakerOverride else: session.botName
      sendSession(id, toJson(BrowserReply(`type`: "reply", bot: displayBot, text: text)))
      # Replies carry no turn ID: the first private message after the server
      # took a turn closes that turn's text stage, whatever the message is.
      var timing = -1
      for open in session.timing.open.mitems:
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
      session.speechSpeakers.add copyString(speakerOverride)
      session.speechTimings.add timing
      if not session.speaking and jobs.trySend(Job(kind: jkSpeak, session: id)):
        session.speaking = true

proc showNotice*(sessionId, text: string) =
  ## Show a short service notice (or `status:<label>` HUD update) in one session's browser/client.
  withLock stateLock:
    if sessions.hasKey(sessionId):
      if text.startsWith("status:"):
        sendSession(sessionId, toJson(BrowserStatus(`type`: "status", status: text[7 .. ^1])))
      else:
        sendSession(sessionId, errorFrame(text))
