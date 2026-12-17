## Fixed browser and JNI voice messages.

import
  std/options,
  jsony

type
  BrowserMessage* = object
    `type`*, token*, text*: string
    held_ms*: Option[int]

  BrowserState* = object
    `type`*: string
    state*: string

  BrowserPairing* = object
    `type`*, state*, bot*: string
    epoch*: int

  BrowserPaired* = object
    `type`*, state*, player*, bot*: string
    epoch*: int

  BrowserWaiting* = object
    `type`*, state*, code*, command*: string
    expiresIn*: int64
    epoch*: int

  BrowserSessionCreated* = object
    `type`*, state*, code*, command*, token*: string
    expiresIn*: int64
    epoch*: int

  BrowserError* = object
    `type`*, error*: string

  HttpError* = object
    error*: string

  BrowserText* = object
    `type`*, text*: string

  BrowserStatus* = object
    `type`*, status*: string

  BrowserAudio* = object
    `type`*: string
    epoch*: int
    format*: string
    sampleRate*: Option[int]
    speaker*: Option[string]

  VoiceRecordingMeta* = object
    file*: string
    ts_ms*: int64
    session*: string
    turn*: int
    player_uuid*, player_name*, bot*: string
    sample_rate*, channels*, bits_per_sample*, bytes*, duration_ms*: int
    asr_model*, transcript*: string
    failed*: bool
    recognition_ms*: int64

  BrowserReply* = object
    `type`*, bot*, text*: string

  PairingResult* = object
    ok*: bool
    message*: string
    pending*: Option[bool]

  PairingAccepted = object
    ok, pending: bool
    message: string

  PairingRefused = object
    ok: bool
    message: string

  VoiceTurn* = object
    session*, player*, name*, bot*, text*: string

  VoiceNotice* = object
    player*, message*: string

  TimingStages* = object
    worker_wait*, input_check*, asr_request*, after_asr*: Option[int64]
    recognition*, commit_order_wait*, server_pickup*, first_private_message*, first_message_audio*: Option[int64]

  TimingCounters* = object
    taken*, reply*: int64

  VoiceTiming* = object
    session*: string
    turn*: int
    input*, outcome*: string
    browser_silence_hold_ms*: Option[int]
    stages_ms*: TimingStages
    first_message_after_input_ms*, first_message_audio_after_input_ms*: Option[int64]
    reply_matching*: string
    monotonic_ns*: TimingCounters

  UnansweredTiming* = object
    session*: string
    turn*: int
    outcome*: string

const
  expiredState* = BrowserState(`type`: "state", state: "expired")

proc errorFrame*(message: string): string =
  ## Encode a short service error for the active browser connection.
  toJson(BrowserError(`type`: "error", error: message))

proc heardFrame*(text: string): string =
  ## Encode the recognized or typed text acknowledged to the browser.
  toJson(BrowserText(`type`: "heard", text: text))

proc dumpHook*(text: var string, pairing: PairingResult) =
  ## Preserve the existing distinction between pending and refused pairings.
  if pairing.pending.isSome:
    text.dumpHook PairingAccepted(ok: pairing.ok, pending: pairing.pending.get(), message: pairing.message)
  else:
    text.dumpHook PairingRefused(ok: pairing.ok, message: pairing.message)
