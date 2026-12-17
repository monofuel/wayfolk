## Monotonic measurements for one browser voice session.

import
  std/[monotimes, options],
  jsony,
  ../wire

type
  TurnTiming* = object
    id*, commit*, heldMs*: int
    workerAt, beforeAsr, afterAsr: int64
    commitAt*, recognizedAt*, queuedAt*, takenAt*, replyAt*: int64

  TimingQueue* = object
    open*: seq[TurnTiming]
    nextId: int

const
  MaxOpenTimings = 8
  ReplyMatching = "approximate: first private message to this player after the server took the turn; " &
    "it may be a progress notice or another turn's reply rather than this turn's answer"

proc recognized*(turn: var TurnTiming, started, beforeAsr, afterAsr: int64) =
  ## The worker may wake before the commit lock is released.
  turn.workerAt = max(turn.commitAt, started)
  turn.beforeAsr = beforeAsr
  turn.afterAsr = afterAsr
  turn.recognizedAt = getMonoTime().ticks

proc elapsedMs(fromNs, toNs: int64): Option[int64] =
  ## Return null if either timestamp was unavailable.
  if fromNs > 0 and toNs >= fromNs: some((toNs - fromNs) div 1_000_000) else: none(int64)

proc beginTiming*(queue: var TimingQueue, session: string, commit, heldMs: int): int =
  ## Start measuring a turn and log any older turn displaced from the queue.
  if queue.open.len >= MaxOpenTimings:
    let oldest = queue.open[0]
    queue.open.delete(0)
    let record = UnansweredTiming(session: session, turn: oldest.id, outcome: "no reply observed")
    stderr.writeLine("Wayfolk voice timing " & toJson(record))
  result = queue.nextId
  inc queue.nextId
  queue.open.add TurnTiming(id: result, commit: commit, heldMs: heldMs,
    commitAt: if commit >= 0: getMonoTime().ticks else: 0)

proc timingIndex*(queue: TimingQueue, timing: int): int =
  ## Find a still-open turn, returning -1 after it has been recorded or discarded.
  for i, entry in queue.open:
    if entry.id == timing: return i
  -1

proc finishTiming*(queue: var TimingQueue, session: string, timing: int, outcome: string,
    audioAt: int64): Option[VoiceTiming] =
  ## Remove a completed turn and return its stage durations without text or audio.
  let index = timingIndex(queue, timing)
  if index < 0: return
  let turn = queue.open[index]
  queue.open.delete(index)
  let started = if turn.commitAt > 0: turn.commitAt else: turn.queuedAt
  some(VoiceTiming(session: session, turn: turn.id, input: (if turn.commit >= 0: "speech" else: "typed"),
    outcome: outcome, browser_silence_hold_ms: (if turn.heldMs >= 0: some(turn.heldMs) else: none(int)),
    stages_ms: TimingStages(recognition: elapsedMs(turn.commitAt, turn.recognizedAt),
      worker_wait: elapsedMs(turn.commitAt, turn.workerAt), input_check: elapsedMs(turn.workerAt, turn.beforeAsr),
      asr_request: elapsedMs(turn.beforeAsr, turn.afterAsr), after_asr: elapsedMs(turn.afterAsr, turn.recognizedAt),
      commit_order_wait: elapsedMs(turn.recognizedAt, turn.queuedAt), server_pickup: elapsedMs(turn.queuedAt, turn.takenAt),
      first_private_message: elapsedMs(turn.takenAt, turn.replyAt), first_message_audio: elapsedMs(turn.replyAt, audioAt)),
    first_message_after_input_ms: elapsedMs(started, turn.replyAt),
    first_message_audio_after_input_ms: elapsedMs(started, audioAt), reply_matching: ReplyMatching,
    monotonic_ns: TimingCounters(taken: turn.takenAt, reply: turn.replyAt)))
