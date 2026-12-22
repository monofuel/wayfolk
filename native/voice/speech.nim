## Use the configured speech API for browser and client voice turns.

import
  std/[base64, json, math, strformat, strutils],
  curly, jsony, openai_leap, openai_leap/tokenstreams,
  ../token_broker,
  ./shaping

export TtsProfile, resolveVoicePreset, shapeVoicePcm16, parseWavPcm, deriveLlamaTtsUrl, isConfigured, cacheTag

type
  SpeechConfig* = object
    baseUrl*, ttsUrl*, model*, ttsModel*, voice*, apiKey*: string
    botProfile*: TtsProfile
    rachaProfile*: TtsProfile
    hasRachaProfile*: bool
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
    stream: bool

const
  SampleRate* = 16_000
  SpeechSampleRate* = 24_000
  StreamChunkBytes* = 4_800
  MaxTextLen* = 500
  SpeechTimeout = 60
  AsrPrompt = staticRead("../prompts/transcription.md")
  OmniAsrPrompt = "You are a strict verbatim speech-to-text transcriber for English Minecraft gameplay. Expect Minecraft terms (wheat farms, enchantment tables, Nether portals, redstone) only with acoustic evidence. Output ONLY the exact spoken words as plain text; never reply, explain, or use markdown/quotes. Empty string if unintelligible."
  OmniAsrUserInstruction = "Transcribe the spoken English audio verbatim as plain text only; never reply."
  OnesWords = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
    "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
    "eighteen", "nineteen"]
  TensWords = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

proc wav*(pcm: string): string =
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

proc resolvedApiKeyWithGen(config: SpeechConfig): tuple[key: string, generation: int] =
  if tokenBrokerEnabled():
    let (k, g) = currentBrokerApiKey(config.apiKey)
    return ((if k.len > 0: k else: "unused"), g)
  ((if config.apiKey.len > 0: config.apiKey else: "unused"), 0)

proc resolvedApiKey(config: SpeechConfig): string =
  resolvedApiKeyWithGen(config).key

proc resolvedTtsModel(config: SpeechConfig): string =
  if config.ttsModel.len > 0: config.ttsModel else: config.model

proc activeProfile*(config: SpeechConfig, speaker = ""): TtsProfile =
  ## Select the TTS voice/DSP profile for this speaker ("Racha" system messages vs bot).
  if speaker.strip().toLowerAscii() == "racha" and config.hasRachaProfile:
    result = config.rachaProfile
  elif config.botProfile.isConfigured():
    result = config.botProfile
  else:
    result = TtsProfile(voice: config.voice, pitch: 1.0'f32)
  if result.voice.len == 0:
    result.voice = if config.voice.len > 0: config.voice else: "female"
  if result.pitch <= 0.0'f32:
    result.pitch = 1.0'f32

proc emitPcmChunks(sampleRate: int, pcm: string,
    onChunk: proc(format: string, sampleRate: int, data: string): bool {.closure, gcsafe.}) =
  var pos = 0
  while pos < pcm.len:
    let stop = min(pcm.len, pos + StreamChunkBytes)
    if not onChunk("pcm", sampleRate, pcm[pos ..< stop]):
      return
    pos = stop

proc synthesizeViaCurlyWav(url: string, headers: HttpHeaders, payload: string,
    profile: TtsProfile,
    onChunk: proc(format: string, sampleRate: int, data: string): bool {.closure, gcsafe.}) =
  let curl = newCurly()
  defer: curl.close()
  let resp = curl.post(url, headers, payload, timeout = SpeechTimeout)
  if resp.code != 200:
    raise newException(IOError, fmt"speech synthesis HTTP {resp.code}: {resp.body.strip()}")
  let (sampleRate, rawPcm) = parseWavPcm(resp.body)
  let shaped = shapeVoicePcm16(rawPcm, sampleRate, profile.pitch, profile.warmth, profile.gainDb)
  emitPcmChunks(sampleRate, shaped, onChunk)

proc openSpeechApi*(config: SpeechConfig, capacity = 1): OpenAiApi =
  ## Reuse the configured speech service, using an explicit API key only when set.
  newOpenAiApi(baseUrl = config.baseUrl, apiKey = resolvedApiKey(config), maxInFlight = capacity,
    curlTimeout = SpeechTimeout)

proc isLfmAudioModel*(model: string): bool =
  ## Local LFM3-Audio uses its trained short ASR trigger ("Perform ASR in English.").
  let low = model.strip().toLowerAscii()
  low.len == 0 or "lfm" in low

proc buildTranscriptionPayload*(config: SpeechConfig, pcm: string): string =
  ## Build the `/chat/completions` JSON payload for either LFM-Audio or a general omni model.
  let audioData = encode(wav(pcm))
  if isLfmAudioModel(config.model):
    let
      instructions = TranscriptionMessage(role: "system", content: AsrPrompt)
      audio = TranscriptionAudio(role: "user", content: @[
        AudioPart(`type`: "input_audio", input_audio: AudioInput(data: audioData, format: "wav"))])
      request = TranscriptionRequest(model: config.model, messages: (instructions, audio))
    return toJson(request)
  var doc = %*{
    "model": config.model,
    "temperature": 0.0,
    "max_tokens": 160,
    "messages": [
      {"role": "system", "content": OmniAsrPrompt},
      {"role": "user", "content": [
        {"type": "input_audio", "input_audio": {"data": audioData, "format": "wav"}},
        {"type": "text", "text": OmniAsrUserInstruction}
      ]}
    ]
  }
  if "openrouter.ai" in config.baseUrl.toLowerAscii():
    doc["reasoning"] = %*{"effort": "none", "exclude": true}
  $doc

proc transcribe*(config: SpeechConfig, pcm: string, api: OpenAiApi = nil): string =
  ## Recognize English speech from 16 kHz mono PCM16 using the chat-completions
  ## audio input of the configured speech service.
  let client = if api == nil: openSpeechApi(config) else: api
  defer:
    if api == nil: client.close()
  let
    payload = buildTranscriptionPayload(config, pcm)
    reply = client.post("/chat/completions", payload)
    transcript = fromJson(reply.body, TranscriptionResponse)
  if transcript.choices.len == 0:
    raise newException(ValueError, "speech recognition returned no choice")
  result = transcript.choices[0].message.content.strip
  # Drop hallucinated non-ASCII noise transcripts (e.g. a single CJK character on mic silence/breath)
  # when performing English ASR.
  var hasAsciiAlnum = false
  for ch in result:
    if ch in {'a'..'z', 'A'..'Z', '0'..'9'}:
      hasAsciiAlnum = true
      break
  if not hasAsciiAlnum:
    return ""
  if result.len > MaxTextLen:
    # Cut at a UTF-8 character boundary.
    var cut = MaxTextLen
    while cut > 0 and (result[cut].uint8 and 0xC0) == 0x80: dec cut
    result.setLen(cut)

proc underThousandWords(n: int64): string =
  ## Spell a non-negative integer below 1000 as natural English words.
  if n < 20: return OnesWords[n]
  if n < 100:
    let tens = TensWords[n div 10]
    let rem = n mod 10
    return if rem == 0: tens else: tens & " " & OnesWords[rem]
  let hundreds = OnesWords[n div 100] & " hundred"
  let rem = n mod 100
  if rem == 0: hundreds else: hundreds & " " & underThousandWords(rem)

proc intToWords(n: int64): string =
  ## Spell a non-negative integer up to 999,999,999 in spoken English words.
  if n < 0: return "minus " & intToWords(-n)
  if n < 1000: return underThousandWords(n)
  var parts: seq[string]
  var rem = n
  if rem >= 1_000_000:
    parts.add underThousandWords(rem div 1_000_000) & " million"
    rem = rem mod 1_000_000
  if rem >= 1_000:
    parts.add underThousandWords(rem div 1_000) & " thousand"
    rem = rem mod 1_000
  if rem > 0:
    parts.add underThousandWords(rem)
  parts.join(" ")

proc numberToWords(num: string, neg: bool): string =
  ## Spell an integer or decimal token (with optional sign) for speech synthesis.
  let dot = num.find('.')
  let intPart = if dot >= 0: num[0 ..< dot] else: num
  let fracPart = if dot >= 0: num[dot + 1 .. ^1] else: ""
  var val: int64
  try:
    val = parseBiggestInt(intPart)
  except ValueError:
    return (if neg: "minus " else: "") & num
  if val > 999_999_999:
    return (if neg: "minus " else: "") & num
  result = if neg: "minus " & intToWords(val) else: intToWords(val)
  if fracPart.len > 0:
    result.add " point"
    for c in fracPart:
      if c in {'0'..'9'}:
        result.add " " & OnesWords[ord(c) - ord('0')]

proc readNumberToken(s: string, start: int): tuple[num: string, nextIdx: int] =
  ## Scan digits and an optional decimal part when followed by another digit.
  var j = start
  var num = ""
  while j < s.len and s[j] in {'0'..'9'}:
    num.add s[j]
    inc j
  if j + 1 < s.len and s[j] == '.' and s[j + 1] in {'0'..'9'}:
    num.add '.'
    inc j
    while j < s.len and s[j] in {'0'..'9'}:
      num.add s[j]
      inc j
  (num, j)

proc speakableText*(text: string): string =
  ## Normalize technical Minecraft notation, units, and numbers into plain spoken
  ## English words so LFM3 avoids vocal tics on symbols and digits.
  var s = text.replace("**", "").replace("`", "").strip()
  if s.len == 0: return s

  s = s.replace("blockLight==", "light level ").replace("blockLight=", "light level ")

  var i = 0
  var out1 = newStringOfCap(s.len + 32)
  while i < s.len:
    # Handle y=55 / Y=-12 / x=10 / z=-4 style coordinate tokens cleanly.
    if (s[i] in {'x', 'X', 'y', 'Y', 'z', 'Z'}) and i + 1 < s.len and s[i + 1] == '=' and
        (i == 0 or s[i - 1] notin {'a'..'z', 'A'..'Z', '0'..'9', '_'}):
      let axis = s[i].toUpperAscii()
      var j = i + 2
      var neg = false
      if j < s.len and s[j] == '-':
        neg = true
        inc j
      let (num, nextIdx) = readNumberToken(s, j)
      if num.len > 0:
        if axis == 'Y': out1.add "Y level "
        else: out1.add axis & " "
        out1.add numberToWords(num, neg)
        i = nextIdx
        continue

    # Replace standalone "HP" with "health".
    if s[i] == 'H' and i + 1 < s.len and s[i + 1] == 'P' and
        (i == 0 or s[i - 1] notin {'a'..'z', 'A'..'Z', '0'..'9', '_'}) and
        (i + 2 >= s.len or s[i + 2] notin {'a'..'z', 'A'..'Z', '0'..'9', '_'}):
      out1.add "health"
      i += 2
      continue

    # Convert standalone signed/unsigned integers, decimals, fractions, and units.
    let negNum = s[i] == '-' and i + 1 < s.len and s[i + 1] in {'0'..'9'} and
      (i == 0 or s[i - 1] in {' ', '(', ',', ':', '='})
    let posNum = s[i] in {'0'..'9'} and
      (i == 0 or s[i - 1] notin {'a'..'z', 'A'..'Z', '0'..'9', '_'})
    if negNum or posNum:
      let numStart = if negNum: i + 1 else: i
      let (num, afterNum) = readNumberToken(s, numStart)
      let gluedLetter = afterNum < s.len and s[afterNum] in {'a'..'z', 'A'..'Z', '_'}
      if num.len > 0 and not gluedLetter:
        out1.add numberToWords(num, negNum)
        var j = afterNum
        # Handle fraction like 20/20 or 18.5/20.
        if j + 1 < s.len and s[j] == '/' and s[j + 1] in {'0'..'9'}:
          let (den, afterDen) = readNumberToken(s, j + 1)
          let denGlued = afterDen < s.len and s[afterDen] in {'a'..'z', 'A'..'Z', '_'}
          if den.len > 0 and not denGlued:
            out1.add " out of " & numberToWords(den, false)
            j = afterDen
        # Handle temperature and percent symbols directly attached to the number.
        if j < s.len and s[j..^1].startsWith("℉"):
          out1.add " degrees fahrenheit"
          j += "℉".len
        elif j < s.len and s[j..^1].startsWith("℃"):
          out1.add " degrees celsius"
          j += "℃".len
        elif j < s.len and s[j..^1].startsWith("°F"):
          out1.add " degrees fahrenheit"
          j += "°F".len
        elif j < s.len and s[j..^1].startsWith("°C"):
          out1.add " degrees celsius"
          j += "°C".len
        elif j < s.len and s[j] == '%':
          out1.add " percent"
          inc j
        i = j
        continue

    # Replace underscores between word letters (e.g. stone_bricks -> stone bricks).
    if s[i] == '_' and i > 0 and i + 1 < s.len and
        s[i - 1] in {'a'..'z', 'A'..'Z'} and s[i + 1] in {'a'..'z', 'A'..'Z'}:
      out1.add ' '
      inc i
      continue

    if s[i] in {'(', ')'}:
      inc i
      continue

    out1.add s[i]
    inc i

  result = out1.strip()
  while "  " in result:
    result = result.replace("  ", " ")

proc parsePcmRate(contentType: string): int =
  ## Extract the sample rate from an `audio/pcm;rate=NNNN` content type header.
  result = SpeechSampleRate
  for part in contentType.split(';'):
    let kv = part.strip().toLowerAscii()
    if kv.startsWith("rate="):
      try:
        let rate = parseInt(kv[5..^1].strip())
        if rate in 8_000..96_000: return rate
      except ValueError:
        discard

proc synthesize*(config: SpeechConfig, text: string, api: OpenAiApi = nil): string =
  ## Speak text as a WAV file using the configured speech service.
  let client = if api == nil: openSpeechApi(config) else: api
  defer:
    if api == nil: client.close()
  let spoken = speakableText(text)
  let request = SpeechRequest(model: resolvedTtsModel(config), input: spoken, voice: config.voice,
    response_format: "wav", stream: false)
  let response = client.post("/audio/speech", toJson(request))
  if not response.body.startsWith("RIFF"): raise newException(IOError, "speech synthesis did not return WAV audio")
  response.body

proc synthesizeStream*(config: SpeechConfig, text: string,
    onChunk: proc(format: string, sampleRate: int, data: string): bool {.closure, gcsafe.},
    api: OpenAiApi = nil, speaker = "") =
  ## Stream spoken audio chunks as raw 16-bit PCM. Uses native LFM3 `/tts` when
  ## `lang` is set, OpenRouter `/audio/speech` with `instructions` when set, or
  ## standard streaming `/audio/speech` otherwise. Stops early when `onChunk` returns false.
  let spoken = speakableText(text)
  if spoken.len == 0: return
  let profile = activeProfile(config, speaker)

  if profile.lang.len > 0:
    let ttsUrl = if config.ttsUrl.strip().len > 0: config.ttsUrl.strip() else: deriveLlamaTtsUrl(config.baseUrl)
    let temp = if profile.temperature > 0.0'f32: profile.temperature else: 0.60'f32
    let payload = $(%*{
      "input": spoken,
      "voice": profile.voice,
      "lang": profile.lang,
      "temperature": round(clamp(temp, 0.05'f32, 1.5'f32).float64, 2)
    })
    var headers: HttpHeaders
    headers["Content-Type"] = "application/json"
    synthesizeViaCurlyWav(ttsUrl, headers, payload, profile, onChunk)
    return

  if profile.instructions.len > 0:
    let url = config.baseUrl.strip(leading = false, chars = {'/'}) & "/audio/speech"
    let payload = $(%*{
      "model": resolvedTtsModel(config),
      "voice": profile.voice,
      "response_format": "wav",
      "instructions": profile.instructions,
      "input": spoken
    })
    let (key, keyGen) = resolvedApiKeyWithGen(config)
    var headers: HttpHeaders
    headers["Content-Type"] = "application/json"
    if key.len > 0 and key != "unused":
      headers["Authorization"] = "Bearer " & key
    try:
      synthesizeViaCurlyWav(url, headers, payload, profile, onChunk)
    except CatchableError as err:
      if tokenBrokerEnabled() and isUnauthorizedModelError(err.msg):
        let (refreshed, nextKey, _) = refreshBrokerApiKeyOnUnauthorized(keyGen)
        if refreshed and nextKey.len > 0:
          headers["Authorization"] = "Bearer " & nextKey
          synthesizeViaCurlyWav(url, headers, payload, profile, onChunk)
          return
      raise
    return

  let conn = openModelConnection(config.baseUrl, resolvedApiKey(config))
  defer: conn.close()
  var isWav = false
  var decided = false
  var sampleRate = SpeechSampleRate
  var pending = ""
  var aborted = false

  conn.streamAudioSpeech(resolvedTtsModel(config), spoken,
    proc(contentType, buf: string): bool {.closure, gcsafe.} =
      if not decided:
        decided = true
        let ct = contentType.toLowerAscii()
        if "wav" in ct:
          isWav = true
        else:
          sampleRate = parsePcmRate(ct)
      if isWav:
        pending.add buf
        return true
      pending.add buf
      while pending.len >= StreamChunkBytes:
        let piece = pending[0 ..< StreamChunkBytes]
        if StreamChunkBytes < pending.len: pending = pending[StreamChunkBytes .. ^1]
        else: pending.setLen(0)
        if not onChunk("pcm", sampleRate, piece):
          aborted = true
          return false
      true
  , voice = profile.voice, responseFormat = "pcm", idleSeconds = SpeechTimeout)

  if aborted: return
  if isWav:
    if not pending.startsWith("RIFF"):
      raise newException(IOError, "speech synthesis did not return WAV audio")
    discard onChunk("wav", 0, pending)
  else:
    let rem = pending.len and (not 1)
    if rem > 0:
      discard onChunk("pcm", sampleRate, pending[0 ..< rem])
