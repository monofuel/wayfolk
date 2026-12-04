## Live check against the real local speech service (not part of `check`):
## one known sentence is synthesized, its WAV fields are validated, the audio
## is resampled to the browser's 16 kHz PCM16 wire format and sent through a
## paired WebSocket turn for real recognition, then a reply is synthesized
## back to the browser. Set WAYFOLK_VOICE_BASE_URL to override the endpoint
## and WAYFOLK_VOICE_RECEIPT to record timings and audio fields as JSON.

import
  std/[json, net, os, strutils, times],
  curly,
  voice/service, test_voice

const
  DefaultBaseUrl = "http://10.11.2.16:8001/v1"
  Model = "lfm3-audio-2b"
  Prompt = "Please bring me the oak logs from the storage chest."
  Reply = "I am bringing the oak logs to you now."
  Player = "42608fe9-04b1-4a05-a918-dcf0f792ae1a"
  ChunkBytes = 4096

type
  WavInfo = object
    format, channels, rate, bits, dataBytes: int
    pcm: string

proc le(data: string, offset, size: int): int =
  ## Read a little-endian unsigned integer.
  for i in countdown(size - 1, 0): result = (result shl 8) or data[offset + i].uint8.int

proc parseWav(data: string): WavInfo =
  ## Validate a RIFF/WAVE file and return its PCM fields and samples.
  doAssert data.len >= 44 and data[0 .. 3] == "RIFF" and data[8 .. 11] == "WAVE", "not a WAV file"
  doAssert le(data, 4, 4) + 8 == data.len, "RIFF size must match the body"
  var offset = 12
  while offset + 8 <= data.len:
    let id = data[offset .. offset + 3]
    let size = le(data, offset + 4, 4)
    if id == "fmt ":
      result.format = le(data, offset + 8, 2)
      result.channels = le(data, offset + 10, 2)
      result.rate = le(data, offset + 12, 4)
      result.bits = le(data, offset + 22, 2)
      doAssert le(data, offset + 16, 4) == result.rate * result.channels * result.bits div 8, "byte rate"
    elif id == "data":
      result.dataBytes = size
      doAssert offset + 8 + size <= data.len, "data chunk exceeds the file"
      result.pcm = data[offset + 8 ..< offset + 8 + size]
    offset += 8 + size + (size and 1)
  doAssert result.format == 1 and result.channels == 1 and result.bits == 16, "expected mono PCM16"
  doAssert result.rate in 8_000..48_000 and result.dataBytes > result.rate, "expected at least half a second"

proc to16k(info: WavInfo): string =
  ## Linearly resample mono PCM16 to 16 kHz, as the browser page does.
  proc sample(i: int): float =
    ## Read one signed PCM sample from the captured bytes.
    float(cast[int16](uint16(info.pcm[2 * i].uint8) or (uint16(info.pcm[2 * i + 1].uint8) shl 8)))
  let count = info.pcm.len div 2
  let ratio = info.rate / 16_000
  var position = 0.0
  while position.int + 1 < count:
    let index = position.int
    let fraction = position - index.float
    let value = int16(clamp(sample(index) * (1 - fraction) + sample(index + 1) * fraction, -32768.0, 32767.0))
    result.add char(uint16(value) and 0xff)
    result.add char(uint16(value) shr 8)
    position += ratio

proc words(text: string): seq[string] =
  ## Lowercase words without punctuation.
  for word in text.toLowerAscii.split({' ', '.', ',', '!', '?'}):
    if word != "": result.add word

proc main() =
  ## Run one real synthesis and recognition round trip through the service.
  let config = SpeechConfig(baseUrl: getEnv("WAYFOLK_VOICE_BASE_URL", DefaultBaseUrl), model: Model, voice: "female")
  let port = freePort()
  curl = newCurly()
  defer: curl.close()
  startService("", "127.0.0.1", port, config)
  defer: stopService()

  var started = epochTime()
  let spoken = synthesize(config, Prompt)
  let ttsSeconds = epochTime() - started
  let info = parseWav(spoken)
  let pcm = to16k(info)

  let session = createSession(port)
  let ws = connectWs(port)
  defer: ws.socket.close()
  discard ws.auth(session["token"].getStr)
  doAssert pairCode(session.codeOf, Player, "monofuel", "Wayfarer", "Wayfarer").ok
  doAssert ws.expectType("state")["state"].getStr == "paired"
  ws.sendJson(%*{"type": "start"})
  var offset = 0
  while offset < pcm.len:
    ws.sendFrame(2, pcm[offset ..< min(pcm.len, offset + ChunkBytes)])
    offset += ChunkBytes
  started = epochTime()
  ws.sendJson(%*{"type": "commit"})
  doAssert ws.expectType("status")["status"].getStr == "transcribing"
  let heard = ws.expectType("heard", 60_000)["text"].getStr
  let sttSeconds = epochTime() - started
  doAssert heard.words == Prompt.words, "recognized " & heard.escape
  let turn = parseJson(nextTurn())
  doAssert turn["player"].getStr == Player and turn["text"].getStr == heard

  started = epochTime()
  queueReply("Wayfarer", Player, Reply)
  doAssert ws.expectType("reply")["text"].getStr == Reply
  doAssert ws.expectType("audio", 60_000)["format"].getStr == "wav"
  let replyFrame = ws.readFrame(10_000)
  let replySeconds = epochTime() - started
  doAssert replyFrame.opcode == 2
  let replyInfo = parseWav(replyFrame.data)

  let receipt = getEnv("WAYFOLK_VOICE_RECEIPT")
  if receipt != "":
    writeFile(receipt, pretty(%*{"endpoint": config.baseUrl, "model": Model, "prompt": Prompt, "heard": heard,
      "tts": {"seconds": ttsSeconds, "bytes": spoken.len, "format": info.format, "channels": info.channels,
        "rate": info.rate, "bits": info.bits, "dataBytes": info.dataBytes},
      "stt": {"seconds": sttSeconds, "pcm16kBytes": pcm.len},
      "reply": {"seconds": replySeconds, "text": Reply, "rate": replyInfo.rate, "dataBytes": replyInfo.dataBytes}}))

when isMainModule: main()
