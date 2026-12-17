## Optional private recordings. Never copy audio or transcripts to timing records.
import
  std/[locks, os, times],
  jsony,
  ../[speech, wire]

var recordLock: Lock
initLock(recordLock)

proc saveVoiceRecording*(dir, model, sessionId: string, turn: int, playerUuid, playerName, bot, pcm, transcript: string,
    failed: bool, recognitionMs: int64) =
  ## Persist one raw 16 kHz mono PCM16 turn as WAV + manifest.jsonl when WAYFOLK_VOICE_RECORD_DIR is set.
  if dir.len == 0 or pcm.len == 0: return
  try:
    let nowTime = getTime()
    let tsMs = nowTime.toUnix() * 1000 + (nowTime.nanosecond div 1_000_000)
    let stamp = nowTime.utc().format("yyyyMMdd-HHmmss")
    let shortSid = if sessionId.len >= 6: sessionId[0 ..< 6] else: sessionId
    let fname = stamp & "-" & shortSid & "-t" & $turn & ".wav"
    let wavPath = dir / fname
    let tmpPath = wavPath & ".tmp"
    let manifestPath = dir / "manifest.jsonl"
    let durMs = (pcm.len * 1000) div (SampleRate * 2)
    let meta = VoiceRecordingMeta(
      file: fname,
      ts_ms: tsMs,
      session: shortSid,
      turn: turn,
      player_uuid: playerUuid,
      player_name: playerName,
      bot: bot,
      sample_rate: SampleRate,
      channels: 1,
      bits_per_sample: 16,
      bytes: pcm.len,
      duration_ms: durMs,
      asr_model: model,
      transcript: transcript,
      failed: failed,
      recognition_ms: recognitionMs
    )
    let wavBytes = wav(pcm)
    let line = toJson(meta) & "\n"
    withLock recordLock:
      createDir(dir)
      writeFile(tmpPath, wavBytes)
      moveFile(tmpPath, wavPath)
      let f = open(manifestPath, fmAppend)
      try: f.write(line)
      finally: f.close()
  except CatchableError as e:
    stderr.writeLine("Wayfolk voice recording write failed: " & e.msg)
