## JNI exports for the browser voice service. Java loads this library once;
## it stays running across native and Lua hot reloads of the main library.

import
  std/[json, os, strutils],
  genny,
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

proc checkError(): bool = lastError != nil
proc takeError(): string =
  result = lastError.msg
  lastError = nil

proc start(path, address: string, port: int) {.raises: [WayfolkVoiceError].} =
  ## Start the listener. The speech service comes from WAYFOLK_VOICE_BASE_URL,
  ## WAYFOLK_VOICE_MODEL and WAYFOLK_VOICE_TTS_VOICE; WAYFOLK_VOICE_ORIGINS
  ## lists the exact comma-separated browser origins of the HTTPS ingress.
  guard:
    var origins: seq[string]
    for origin in getEnv("WAYFOLK_VOICE_ORIGINS").split(','):
      if origin.strip != "": origins.add origin.strip
    startService(path, address, port, SpeechConfig(
      baseUrl: getEnv("WAYFOLK_VOICE_BASE_URL", DefaultBaseUrl),
      model: getEnv("WAYFOLK_VOICE_MODEL", DefaultModel),
      voice: getEnv("WAYFOLK_VOICE_TTS_VOICE", DefaultVoice),
      origins: origins))

proc stop() {.raises: [WayfolkVoiceError].} =
  ## Stop the listener and speech workers.
  guard: stopService()

proc pair(code, player, playerName, bot, botName: string): string {.raises: [WayfolkVoiceError].} =
  ## Bind a waiting browser to an authenticated player and bot; JSON result.
  guard: result = $pairCode(code, player, playerName, bot, botName)

proc unpair(player: string): int {.raises: [WayfolkVoiceError].} =
  ## End every voice session paired to a player.
  guard: result = unpairPlayer(player)

proc takeTurn(): string {.raises: [WayfolkVoiceError].} =
  ## Next recognized turn as JSON, or an empty string.
  guard: result = nextTurn()

proc reply(bot, player, text: string) {.raises: [WayfolkVoiceError].} =
  ## Show and speak a bot's private reply to a paired player.
  guard: queueReply(bot, player, text)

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

exportProcs:
  checkError
  takeError
  start
  stop
  pair
  unpair
  takeTurn
  reply
  notice
  closeSession
  nextNotice
  endBot

writeFiles("build/genny-voice", "WayfolkVoice")
include "../../build/genny-voice/internal.nim"
