## Use the configured speech API for browser and client voice turns.

import
  std/[base64, strutils],
  jsony, openai_leap

type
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
  SampleRate* = 16_000
  MaxTextLen* = 500
  SpeechTimeout = 60
  AsrPrompt = staticRead("../prompts/transcription.md")

proc wav(pcm: string): string =
  ## Wrap mono 16-bit PCM in a minimal RIFF/WAVE header.
  proc le32(v: int): string =
    ## Encode a WAVE header value in little-endian byte order.
    result = newString(4)
    for i in 0..3: result[i] = char((v shr (8 * i)) and 0xff)
  proc le16(v: int): string =
    ## Use the two low bytes for a 16-bit WAVE field.
    le32(v)[0..1]
  "RIFF" & le32(36 + pcm.len) & "WAVEfmt " & le32(16) & le16(1) & le16(1) & le32(SampleRate) &
    le32(SampleRate * 2) & le16(2) & le16(16) & "data" & le32(pcm.len) & pcm

proc openSpeechApi*(config: SpeechConfig, capacity = 1): OpenAiApi =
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
