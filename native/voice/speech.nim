## Use the configured speech API for browser and client voice turns.

import
  std/[base64, strutils],
  jsony, openai_leap, openai_leap/tokenstreams

type
  SpeechConfig* = object
    baseUrl*, model*, ttsModel*, voice*, apiKey*: string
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

proc resolvedApiKey(config: SpeechConfig): string =
  if config.apiKey.len > 0: config.apiKey else: "unused"

proc resolvedTtsModel(config: SpeechConfig): string =
  if config.ttsModel.len > 0: config.ttsModel else: config.model

proc openSpeechApi*(config: SpeechConfig, capacity = 1): OpenAiApi =
  ## Reuse the configured speech service, using an explicit API key only when set.
  newOpenAiApi(baseUrl = config.baseUrl, apiKey = resolvedApiKey(config), maxInFlight = capacity,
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
    api: OpenAiApi = nil) =
  ## Stream spoken audio chunks from `/audio/speech` as raw 16-bit PCM (falling
  ## back to WAV if the endpoint returns WAV). Stops early when `onChunk` returns false.
  let spoken = speakableText(text)
  if spoken.len == 0: return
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
  , voice = config.voice, responseFormat = "pcm", idleSeconds = SpeechTimeout)

  if aborted: return
  if isWav:
    if not pending.startsWith("RIFF"):
      raise newException(IOError, "speech synthesis did not return WAV audio")
    discard onChunk("wav", 0, pending)
  else:
    let rem = pending.len and (not 1)
    if rem > 0:
      discard onChunk("pcm", sampleRate, pending[0 ..< rem])
