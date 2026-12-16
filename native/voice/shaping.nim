## Pure-Nim PCM16 voice shaping DSP (pitch, RBJ warmth EQ, soft-knee limiter),
## WAV PCM parsing, and canonical Racha / Wayfolk voice presets.

import
  std/[math, strformat, strutils]

type
  BiquadCoeffs = object
    b0, b1, b2, a1, a2: float64

  TtsProfile* = object
    voice*: string
    lang*: string
    instructions*: string
    temperature*: float32
    pitch*: float32
    warmth*: float32
    gainDb*: float32

const
  DefaultTtsSampleRate* = 24_000
  WarmShelfFreqHz = 240.0'f64
  WarmShelfMaxGainDb = 4.5'f64
  HarshDipFreqHz = 3200.0'f64
  HarshDipMaxCutDb = -4.0'f64
  HarshDipQ = 1.1'f64
  ActiveSpeechFloor = 0.015'f64
  TargetSpeechRms = 0.25'f64 ## ~ -12 dBFS active speech loudness target
  MaxAutoGainDb = 18.0'f64

proc readLe32(s: string, offset: int): int =
  int(uint8(s[offset])) or
    (int(uint8(s[offset + 1])) shl 8) or
    (int(uint8(s[offset + 2])) shl 16) or
    (int(uint8(s[offset + 3])) shl 24)

proc parseWavPcm*(wav: string): tuple[sampleRate: int, pcm: string] =
  ## Extract sample rate and mono 16-bit PCM payload from a RIFF/WAVE buffer.
  if wav.len < 44 or not wav.startsWith("RIFF") or wav[8 .. 11] != "WAVE":
    raise newException(IOError, "speech synthesis did not return valid WAV audio")
  var sampleRate = DefaultTtsSampleRate
  var pos = 12
  while pos + 8 <= wav.len:
    let chunkId = wav[pos .. pos + 3]
    let chunkSize = readLe32(wav, pos + 4)
    let dataStart = pos + 8
    if chunkId == "fmt " and dataStart + 8 <= wav.len:
      let rate = readLe32(wav, dataStart + 4)
      if rate in 8_000..96_000:
        sampleRate = rate
    elif chunkId == "data":
      let dataEnd = min(wav.len, dataStart + max(0, chunkSize))
      return (sampleRate, wav[dataStart ..< dataEnd])
    pos = dataStart + max(0, chunkSize) + (chunkSize and 1)
  raise newException(IOError, "WAV response missing data chunk")

proc makeLowShelf(sampleRate: float64, freqHz, gainDb: float64): BiquadCoeffs =
  let a = pow(10.0'f64, gainDb / 40.0'f64)
  let w0 = 2.0'f64 * PI * freqHz / sampleRate
  let cw = cos(w0)
  let sw = sin(w0)
  let alpha = sw / sqrt(2.0'f64)
  let twoSqrtAAlpha = 2.0'f64 * sqrt(a) * alpha
  let b0 = a * ((a + 1.0'f64) - (a - 1.0'f64) * cw + twoSqrtAAlpha)
  let b1 = 2.0'f64 * a * ((a - 1.0'f64) - (a + 1.0'f64) * cw)
  let b2 = a * ((a + 1.0'f64) - (a - 1.0'f64) * cw - twoSqrtAAlpha)
  let a0 = (a + 1.0'f64) + (a - 1.0'f64) * cw + twoSqrtAAlpha
  let a1 = -2.0'f64 * ((a - 1.0'f64) + (a + 1.0'f64) * cw)
  let a2 = (a + 1.0'f64) + (a - 1.0'f64) * cw - twoSqrtAAlpha
  BiquadCoeffs(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)

proc makePeakingEq(sampleRate: float64, freqHz, gainDb, q: float64): BiquadCoeffs =
  let a = pow(10.0'f64, gainDb / 40.0'f64)
  let w0 = 2.0'f64 * PI * freqHz / sampleRate
  let cw = cos(w0)
  let alpha = sin(w0) / (2.0'f64 * q)
  let b0 = 1.0'f64 + alpha * a
  let b1 = -2.0'f64 * cw
  let b2 = 1.0'f64 - alpha * a
  let a0 = 1.0'f64 + alpha / a
  let a1 = -2.0'f64 * cw
  let a2 = 1.0'f64 - alpha / a
  BiquadCoeffs(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)

proc applyBiquad(samples: var seq[float64], c: BiquadCoeffs) =
  var z1 = 0.0'f64
  var z2 = 0.0'f64
  for i in 0 ..< samples.len:
    let x = samples[i]
    let y = c.b0 * x + z1
    z1 = c.b1 * x - c.a1 * y + z2
    z2 = c.b2 * x - c.a2 * y
    samples[i] = y

proc softLimitSample(x: float64): float64 {.inline.} =
  ## Linear below 0.70, then C1-smooth tanh soft knee asymptotically capped at 0.98.
  const
    Knee = 0.70'f64
    Ceiling = 0.98'f64
    Headroom = Ceiling - Knee
  let a = abs(x)
  if a <= Knee:
    return x
  let limited = Knee + Headroom * tanh((a - Knee) / Headroom)
  if x < 0.0'f64: -limited else: limited

proc shapeVoicePcm16*(pcm: string, sampleRate: int, pitch, warmth: float32, gainDb: float32 = 0.0'f32): string =
  ## Apply zero-latency pitch resampling, warm RBJ EQ, active-speech RMS loudness normalization,
  ## and soft-limited loudness gain to 16-bit mono PCM.
  let inCount = pcm.len div 2
  if inCount < 2:
    return pcm
  let safePitch = clamp(if pitch > 0.0'f32: pitch else: 1.0'f32, 0.85'f32, 1.20'f32)
  let safeWarmth = clamp(warmth, 0.0'f32, 1.0'f32)
  let safeGainDb = clamp(gainDb, -6.0'f32, 20.0'f32)
  if abs(safePitch - 1.0'f32) < 0.002'f32 and safeWarmth < 0.01'f32 and abs(safeGainDb) < 0.05'f32:
    return pcm

  var samples = newSeq[float64](inCount)
  for i in 0 ..< inCount:
    let lo = uint16(uint8(pcm[i * 2]))
    let hi = uint16(uint8(pcm[i * 2 + 1]))
    samples[i] = float64(cast[int16](lo or (hi shl 8))) / 32768.0'f64

  if safeWarmth >= 0.01'f32:
    let sr = float64(max(sampleRate, 8000))
    let shelf = makeLowShelf(sr, WarmShelfFreqHz, WarmShelfMaxGainDb * float64(safeWarmth))
    let dip = makePeakingEq(sr, HarshDipFreqHz, HarshDipMaxCutDb * float64(safeWarmth), HarshDipQ)
    applyBiquad(samples, shelf)
    applyBiquad(samples, dip)
    let trim = 1.0'f64 - 0.10'f64 * float64(safeWarmth)
    for i in 0 ..< samples.len:
      samples[i] *= trim

  var outSamples: seq[float64]
  if abs(safePitch - 1.0'f32) >= 0.002'f32:
    let outCount = max(2, int(float64(samples.len) / float64(safePitch)))
    outSamples = newSeq[float64](outCount)
    let step = float64(safePitch)
    for i in 0 ..< outCount:
      let srcPos = float64(i) * step
      let idx = int(srcPos)
      let frac = srcPos - float64(idx)
      if idx + 1 < samples.len:
        outSamples[i] = samples[idx] * (1.0'f64 - frac) + samples[idx + 1] * frac
      elif idx < samples.len:
        outSamples[i] = samples[idx]
  else:
    outSamples = move(samples)

  var linearGain = pow(10.0'f64, float64(safeGainDb) / 20.0'f64)
  if safeGainDb > 0.0'f32:
    # Auto-normalize active speech up to TargetSpeechRms (~-12 dBFS) so quiet TTS lines stay audible over game audio.
    var activeSq = 0.0'f64
    var activeCount = 0
    for i in 0 ..< outSamples.len:
      let s = outSamples[i]
      if abs(s) >= ActiveSpeechFloor:
        activeSq += s * s
        inc activeCount
    if activeCount >= 64:
      let activeRms = sqrt(activeSq / float64(activeCount))
      if activeRms > 0.004'f64:
        let maxAutoGain = pow(10.0'f64, max(MaxAutoGainDb, float64(safeGainDb)) / 20.0'f64)
        let normGain = TargetSpeechRms / activeRms
        if normGain > linearGain:
          linearGain = min(normGain, maxAutoGain)
  result = newString(outSamples.len * 2)
  for i in 0 ..< outSamples.len:
    let s = softLimitSample(outSamples[i] * linearGain)
    let q = cast[uint16](int16(clamp(s * 32767.0'f64, -32767.0'f64, 32767.0'f64)))
    result[i * 2] = char(q and 0xFF'u16)
    result[i * 2 + 1] = char((q shr 8) and 0xFF'u16)

proc deriveLlamaTtsUrl*(baseUrl: string): string =
  ## Convert an OpenAI-style local base URL (e.g. http://10.11.2.16:8001/v1) into /tts.
  var clean = baseUrl.strip(leading = false, chars = {'/'})
  if clean.endsWith("/v1"):
    clean = clean[0 ..< clean.len - 3]
  clean.strip(leading = false, chars = {'/'}) & "/tts"

proc resolveVoicePreset*(presetName: string): TtsProfile =
  ## Return a canonical Racha / Wayfolk TTS preset by slug, or an empty profile if unset.
  case presetName.strip().toLowerAscii().replace("_", "-").replace(" ", "-")
  of "playful-tw-en":
    TtsProfile(
      voice: "female",
      lang: "playful, witty Taiwanese-accented American English",
      temperature: 0.60'f32,
      pitch: 1.02'f32,
      warmth: 0.40'f32,
      gainDb: 12.0'f32,
    )
  of "tw-jp-blend", "tw+jp-blend", "tw+jp":
    TtsProfile(
      voice: "female",
      lang: "warm, relaxed English with a light Taiwanese and Japanese accent",
      temperature: 0.50'f32,
      pitch: 1.00'f32,
      warmth: 0.45'f32,
      gainDb: 12.0'f32,
    )
  of "soft-jp-ko", "soft-jp+ko":
    TtsProfile(
      voice: "female",
      lang: "warm, natural American English with a subtle Japanese and Korean accent",
      temperature: 0.50'f32,
      pitch: 1.00'f32,
      warmth: 0.45'f32,
      gainDb: 12.0'f32,
    )
  of "sulafat-tw-en":
    TtsProfile(
      voice: "Sulafat",
      instructions: "Young Taiwanese-American woman with a light Taiwanese and Japanese accent. " &
        "Down-to-earth, relaxed delivery matching the line's real mood without customer-service cheerfulness.",
      pitch: 1.01'f32,
      warmth: 0.10'f32,
      gainDb: 4.0'f32,
    )
  else:
    TtsProfile()

proc isConfigured*(p: TtsProfile): bool =
  p.voice.len > 0 or p.lang.len > 0 or p.instructions.len > 0 or
    (p.pitch > 0.0'f32 and abs(p.pitch - 1.0'f32) >= 0.002'f32) or
    p.warmth >= 0.01'f32 or abs(p.gainDb) >= 0.05'f32

proc cacheTag*(p: TtsProfile): string =
  fmt"{p.voice}|{p.lang}|{p.instructions}|{p.temperature:.2f}|{p.pitch:.3f}|{p.warmth:.2f}|{p.gainDb:.1f}"
