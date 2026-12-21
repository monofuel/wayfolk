## Stateless PCM energy/trimming filters, ASR hallucination/filler rejection, and TTS sentence splitting.

import
  std/[math, strutils],
  ../speech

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

proc trimQuietEdgesForAsr*(pcm: string, leadPadMs = 160, tailPadMs = 240,
    frameMs = 20, rmsThresh = 320.0): string =
  ## Trim leading pre-roll and trailing VR silence-hold padding (e.g. 1520 ms) before
  ## uploading to ASR while preserving generous speech padding and untouched short/quiet clips.
  let frameSamples = (SampleRate * frameMs) div 1000
  let frameBytes = frameSamples * 2
  if frameBytes <= 0 or pcm.len <= SampleRate: # <= 500 ms: keep intact
    return pcm
  let totalFrames = pcm.len div frameBytes
  var firstActive = -1
  var lastActive = -1
  for f in 0 ..< totalFrames:
    let off = f * frameBytes
    var sumSq = 0.0
    for j in 0 ..< frameSamples:
      let lo = uint16(ord(pcm[off + j * 2]))
      let hi = uint16(ord(pcm[off + j * 2 + 1]))
      let s = float64(cast[int16](lo or (hi shl 8)))
      sumSq += s * s
    if sqrt(sumSq / float64(frameSamples)) >= rmsThresh:
      if firstActive < 0: firstActive = f
      lastActive = f
  if firstActive < 0:
    return pcm
  let startFrame = max(0, firstActive - (leadPadMs div frameMs))
  let endFrame = min(totalFrames - 1, lastActive + (tailPadMs div frameMs))
  if startFrame == 0 and endFrame == totalFrames - 1:
    return pcm
  pcm[startFrame * frameBytes ..< (endFrame + 1) * frameBytes]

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

proc sentences*(text: string): seq[string] =
  ## Split a reply into sentences so playback can start before all audio exists.
  var current = ""
  for i, c in text:
    current.add c
    if c in {'.', '!', '?'} and (i == text.high or text[i + 1] == ' ') and current.strip.len >= 12:
      result.add current.strip
      current = ""
  if current.strip.len > 0: result.add current.strip
