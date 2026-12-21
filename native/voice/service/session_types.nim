## Shared voice service session/job types, constants, and stateless encoding helpers.

import
  std/[strutils, tables, times, unicode],
  jsony,
  ../[speech, wire],
  ./[pairing, session_store, timing]

type
  Session* = object
    id*, tokenHash*, code*: string
    codeExpires*, pairedAt*, expiresAt*: int64
    playerUuid*, playerName*, bot*, botName*: string
    ## Store revision that must be durable before a new pairing is active;
    ## zero once confirmed.
    pairRevision*: int
    ## Speech epoch: interruption advances it and drops older audio. It never
    ## affects recognized input.
    epoch*: int
    turn*: string
    turnOpen*, speaking*: bool
    speech*: seq[string]
    ## Optional speaker display override per queued speech item (empty uses session.botName).
    speechSpeakers*: seq[string]
    ## Timing record ID for each queued speech item, or -1.
    speechTimings*: seq[int]
    ## Open per-turn developer timings, oldest first.
    timing*: TimingQueue
    ## Committed audio turns are numbered and delivered in commit order, even
    ## when recognition finishes out of order on different workers.
    nextCommit*, nextDelivery*: int
    recognized*: seq[Recognized]

  Recognized* = object
    turn*: int
    failed*: bool
    text*: string
    rms*: float64

  JobKind* = enum
    jkTranscribe, jkSpeak, jkStop

  Job* = object
    kind*: JobKind
    session*: string
    turn*: int
    audio*: string

const
  PairingSeconds* = 300
  SessionSeconds* = 30 * 24 * 60 * 60
  MaxSessions* = 256
  MaxSessionsPerPlayer* = 4
  MaxSockets* = 128
  MinTurnBytes* = SampleRate * 2 div 4
  MaxTurnBytes* = SampleRate * 2 * 30
  MaxQueuedTurns* = 64
  MaxQueuedSpeech* = 24
  MaxTimingRecords* = 32
  WorkerCount* = 3
  WriteRetryMs* = 2_000

proc splitBotSpeaker*(spec: string): tuple[bot, speaker: string] =
  ## Allow `sessionBot|SpeakerName` so a paired session can speak as another speaker (e.g. Racha).
  let bar = spec.find('|')
  if bar > 0 and bar < spec.high:
    (spec[0 ..< bar], spec[bar + 1 .. ^1])
  else:
    (spec, "")

proc nowUnix*(): int64 =
  ## Read the wall clock for durable session expiry.
  getTime().toUnix

proc copyString*(value: string): string =
  ## Copy a string into the calling thread's allocation.
  result = newString(value.len)
  if value.len > 0: copyMem(addr result[0], unsafeAddr value[0], value.len)

proc paired*(session: Session): bool =
  ## True once a pairing is durably saved and may carry turns.
  session.playerUuid != "" and session.pairRevision == 0

proc encodeSessionsDocument*(sessions: OrderedTable[string, Session]): string =
  ## Paired sessions, including pairings waiting to be saved; pending pairing
  ## codes are deliberately short-lived. The caller holds the state lock.
  var saved: seq[SavedVoiceSession]
  for session in sessions.values:
    if session.playerUuid != "":
      saved.add SavedVoiceSession(id: session.id, tokenHash: session.tokenHash,
        playerUuid: session.playerUuid, playerName: session.playerName, bot: session.bot,
        botName: session.botName, pairedAt: session.pairedAt, expiresAt: session.expiresAt)
  storeDocument(saved)

proc waitingState*(session: Session): BrowserWaiting =
  ## Report the pairing command and remaining lifetime to its own browser.
  let code = displayCode(session.code)
  BrowserWaiting(`type`: "state", state: "waiting", code: code, command: "/wayfolk pair " & code,
    expiresIn: session.codeExpires - nowUnix(), epoch: session.epoch)

proc stateJson*(session: Session): string =
  ## Encode a session for its own browser.
  if session.paired:
    toJson BrowserPaired(`type`: "state", state: "paired", player: session.playerName,
      bot: session.botName, epoch: session.epoch)
  elif session.playerUuid != "":
    toJson BrowserPairing(`type`: "state", state: "pairing", bot: session.botName, epoch: session.epoch)
  elif session.codeExpires > nowUnix():
    toJson session.waitingState()
  else:
    toJson expiredState

proc validText*(text: string): bool =
  ## Typed turns are non-empty UTF-8 of at most MaxTextLen bytes.
  text.len in 1..MaxTextLen and validateUtf8(text) < 0
