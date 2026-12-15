## JNI exports for the browser voice service. Java loads this library once;
## it stays running across native and Lua hot reloads of the main library.

import
  std/[base64, os, strutils],
  genny, jsony,
  ./service

type WayfolkVoiceError = object of ValueError

const
  DefaultBaseUrl = "http://10.11.2.16:8001/v1"
  DefaultModel = "lfm3-audio-2b"
  DefaultVoice = "female"

var lastError {.threadvar.}: ref WayfolkVoiceError

template guard(body: untyped) =
  try: body
  except Exception as e: raise newException(WayfolkVoiceError, e.msg)

proc checkError(): bool =
  ## Check whether the previous JNI operation failed.
  lastError != nil

proc takeError(): string =
  ## Return and clear the pending JNI error.
  result = lastError.msg
  lastError = nil

proc envFloat(name: string, fallback: float32): float32 =
  let raw = getEnv(name).strip()
  if raw.len == 0: return fallback
  try: parseFloat(raw).float32
  except ValueError: fallback

proc loadProfile(presetEnv, voiceEnv, langEnv, instrEnv, tempEnv, pitchEnv, warmthEnv, gainEnv: string,
    defaultVoice = ""): tuple[profile: TtsProfile, configured: bool] =
  let presetName = getEnv(presetEnv).strip()
  var p = resolveVoicePreset(presetName)
  var configured = presetName.len > 0 and p.isConfigured()
  let v = getEnv(voiceEnv).strip()
  if v.len > 0:
    p.voice = v
    if defaultVoice.len == 0: configured = true
  elif p.voice.len == 0 and defaultVoice.len > 0:
    p.voice = defaultVoice
  let lang = getEnv(langEnv).strip()
  if lang.len > 0:
    p.lang = lang
    configured = true
  let instr = getEnv(instrEnv).strip()
  if instr.len > 0:
    p.instructions = instr
    configured = true
  if getEnv(tempEnv).strip().len > 0:
    p.temperature = envFloat(tempEnv, p.temperature)
    configured = true
  if getEnv(pitchEnv).strip().len > 0:
    p.pitch = envFloat(pitchEnv, p.pitch)
    configured = true
  if getEnv(warmthEnv).strip().len > 0:
    p.warmth = envFloat(warmthEnv, p.warmth)
    configured = true
  if getEnv(gainEnv).strip().len > 0:
    p.gainDb = envFloat(gainEnv, p.gainDb)
    configured = true
  (p, configured)

proc start(path, address: string, port: int) {.raises: [WayfolkVoiceError].} =
  ## Start the listener. Speech config comes from WAYFOLK_VOICE_BASE_URL,
  ## WAYFOLK_VOICE_MODEL (or separate STT/TTS models), WAYFOLK_VOICE_PRESET /
  ## WAYFOLK_VOICE_TTS_* (bot voice), WAYFOLK_VOICE_RACHA_PRESET /
  ## WAYFOLK_VOICE_RACHA_* (system Racha voice), and optional WAYFOLK_VOICE_API_KEY.
  guard:
    var origins: seq[string]
    for origin in getEnv("WAYFOLK_VOICE_ORIGINS").split(','):
      if origin.strip != "": origins.add origin.strip
    let defaultModel = getEnv("WAYFOLK_VOICE_MODEL", DefaultModel)
    let (botProf, _) = loadProfile(
      "WAYFOLK_VOICE_PRESET", "WAYFOLK_VOICE_TTS_VOICE", "WAYFOLK_VOICE_TTS_LANG",
      "WAYFOLK_VOICE_TTS_INSTRUCTIONS", "WAYFOLK_VOICE_TTS_TEMP", "WAYFOLK_VOICE_TTS_PITCH",
      "WAYFOLK_VOICE_TTS_WARMTH", "WAYFOLK_VOICE_TTS_GAIN_DB", defaultVoice = DefaultVoice)
    let (rachaProf, hasRacha) = loadProfile(
      "WAYFOLK_VOICE_RACHA_PRESET", "WAYFOLK_VOICE_RACHA_VOICE", "WAYFOLK_VOICE_RACHA_LANG",
      "WAYFOLK_VOICE_RACHA_INSTRUCTIONS", "WAYFOLK_VOICE_RACHA_TEMP", "WAYFOLK_VOICE_RACHA_PITCH",
      "WAYFOLK_VOICE_RACHA_WARMTH", "WAYFOLK_VOICE_RACHA_GAIN_DB")
    startService(path, address, port, SpeechConfig(
      baseUrl: getEnv("WAYFOLK_VOICE_BASE_URL", DefaultBaseUrl),
      ttsUrl: getEnv("WAYFOLK_VOICE_TTS_URL", ""),
      model: getEnv("WAYFOLK_VOICE_STT_MODEL", defaultModel),
      ttsModel: getEnv("WAYFOLK_VOICE_TTS_MODEL", defaultModel),
      voice: botProf.voice,
      apiKey: getEnv("WAYFOLK_VOICE_API_KEY", ""),
      botProfile: botProf,
      rachaProfile: rachaProf,
      hasRachaProfile: hasRacha,
      origins: origins))

proc stop() {.raises: [WayfolkVoiceError].} =
  ## Stop the listener and speech workers.
  guard: stopService()

proc pair(code, player, playerName, bot, botName: string): string {.raises: [WayfolkVoiceError].} =
  ## Bind a waiting browser to an authenticated player and bot; JSON result.
  guard: result = toJson(pairCode(code, player, playerName, bot, botName))

proc unpair(player: string): int {.raises: [WayfolkVoiceError].} =
  ## End every voice session paired to a player.
  guard: result = unpairPlayer(player)

proc takeTurn(): string {.raises: [WayfolkVoiceError].} =
  ## Next recognized turn as JSON, or an empty string.
  guard: result = nextTurn()

proc reply(bot, player, text: string) {.raises: [WayfolkVoiceError].} =
  ## Show and speak a bot's private reply to a paired player.
  guard: queueReply(bot, player, text)

proc speakChunk(bot, player, text: string) {.raises: [WayfolkVoiceError].} =
  ## Queue an incremental spoken clause while a bot's reply is still streaming.
  guard: queueSpeechChunk(bot, player, text)

proc showReply(bot, player, text: string) {.raises: [WayfolkVoiceError].} =
  ## Show a bot's finished reply text without re-speaking already streamed audio.
  guard: service.displayReply(bot, player, text)

proc notice(session, text: string) {.raises: [WayfolkVoiceError].} =
  ## Show a short notice in one browser session.
  guard: showNotice(session, text)

proc closeSession(session, text: string) {.raises: [WayfolkVoiceError].} =
  ## End one browser session after showing `text`.
  guard: service.endSession(session, text)

proc nextNotice(): string {.raises: [WayfolkVoiceError].} =
  ## Next in-game message for a player as JSON, or an empty string.
  guard: result = service.takeNotice()

proc endBot(bot, text: string): int {.raises: [WayfolkVoiceError].} =
  ## End every browser session paired with a bot after showing `text`.
  guard: result = service.endBotSessions(bot, text)

proc transcribeAudio(pcmBase64: string): string {.raises: [WayfolkVoiceError].} =
  ## Recognize an explicitly recorded client turn on its caller's IO thread.
  ## This transport never starts or changes the paired browser voice service.
  guard:
    if pcmBase64.len > 1_280_000: raise newException(ValueError,"voice turn exceeds 30 seconds")
    let pcm=decode(pcmBase64)
    if pcm.len<8000 or pcm.len>960000 or pcm.len mod 2!=0:
      raise newException(ValueError,"voice needs 0.25–30 seconds of mono PCM16 at 16 kHz")
    let defaultModel = getEnv("WAYFOLK_VOICE_MODEL", DefaultModel)
    result=transcribe(SpeechConfig(baseUrl:getEnv("WAYFOLK_VOICE_BASE_URL",DefaultBaseUrl),
      model:getEnv("WAYFOLK_VOICE_STT_MODEL",defaultModel),
      apiKey:getEnv("WAYFOLK_VOICE_API_KEY","")),pcm)

exportProcs:
  checkError
  takeError
  start
  stop
  pair
  unpair
  takeTurn
  reply
  speakChunk
  showReply
  notice
  closeSession
  nextNotice
  endBot
  transcribeAudio

writeFiles("build/genny-voice", "WayfolkVoice")
include "../../build/genny-voice/internal.nim"
