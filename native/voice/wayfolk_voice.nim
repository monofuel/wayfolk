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

proc start(path, address: string, port: int) {.raises: [WayfolkVoiceError].} =
  ## Start the listener. The speech service comes from WAYFOLK_VOICE_BASE_URL,
  ## WAYFOLK_VOICE_MODEL (or separate WAYFOLK_VOICE_STT_MODEL / WAYFOLK_VOICE_TTS_MODEL),
  ## WAYFOLK_VOICE_TTS_VOICE and optional WAYFOLK_VOICE_API_KEY; WAYFOLK_VOICE_ORIGINS
  ## lists the exact comma-separated browser origins of the HTTPS ingress.
  guard:
    var origins: seq[string]
    for origin in getEnv("WAYFOLK_VOICE_ORIGINS").split(','):
      if origin.strip != "": origins.add origin.strip
    let defaultModel = getEnv("WAYFOLK_VOICE_MODEL", DefaultModel)
    startService(path, address, port, SpeechConfig(
      baseUrl: getEnv("WAYFOLK_VOICE_BASE_URL", DefaultBaseUrl),
      model: getEnv("WAYFOLK_VOICE_STT_MODEL", defaultModel),
      ttsModel: getEnv("WAYFOLK_VOICE_TTS_MODEL", defaultModel),
      voice: getEnv("WAYFOLK_VOICE_TTS_VOICE", DefaultVoice),
      apiKey: getEnv("WAYFOLK_VOICE_API_KEY", ""),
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
