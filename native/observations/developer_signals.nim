## Developer event inputs from the actor's checkpoint and observed failures.

import
  std/[json, options, tables],
  jsony,
  ../[wire_fields, work_requests],
  request_wire

type
  SignalRows*[T] = object
    rows: seq[T]
    ## Empty Lua tables and older extension records retain their original shape.
    legacy: RawJson

  CapabilityGap* = object
    id, sender, text, item, status, actor, recipient: Option[string]
    tick: Option[int64]
    requestId: Option[int]
    continues: Option[SourceContinuation]

  BlockerReason = object
    text: Option[string]
    explicitNull: bool

  ChoreBlocker = object
    reason: BlockerReason

  ChoreBlockers* = OrderedTable[string, ChoreBlocker]

  SignalNotice*[T] = object
    folk*: Option[string]
    value*: T

  ActorSignals* = object
    requests: Option[SignalRows[VisibleRequest]]
    capability_requests: Option[SignalRows[CapabilityGap]]
    ## The legacy report key is open to Lua and has no fixed current producer.
    request_report: Option[RawJson]
    cleanup_blocked: Option[bool]
    homestead_blocked: Option[ChoreBlockers]
    runtime_failure: Option[string]

proc dumpHook*[T](wire: var string, signal: SignalRows[T]) =
  ## Preserve either the known records or an older script value.
  if string(signal.legacy) != "": wire.dumpHook(signal.legacy)
  else: wire.dumpHook(signal.rows)

proc parseHook*[T](input: string, offset: var int, signal: var SignalRows[T]) =
  ## Decode fixed rows directly and retain old empty tables or script reports.
  input.eatSpace(offset)
  let start = offset
  if offset < input.len and input[offset] == '[':
    try:
      input.parseHook(offset, signal.rows)
      return
    except ValueError:
      offset = start
  input.parseHook(offset, signal.legacy)

proc dumpHook*[T](wire: var string, notice: SignalNotice[T]) =
  ## Keep the observed value under the original folk's event envelope.
  wire.dumpPresent(notice)

proc dumpHook*(wire: var string, gap: CapabilityGap) =
  ## Report saved capability fields without supplying absent observations.
  wire.dumpPresent(gap)

proc parseHook(input: string, offset: var int, reason: var BlockerReason) =
  ## Distinguish omitted, null and string reasons from unrelated stored values.
  input.eatSpace(offset)
  if offset >= input.len: raise newException(ValueError, "missing blocker reason")
  if input[offset] == '"':
    var text: string
    input.parseHook(offset, text)
    reason.text = some(text)
  else:
    reason.explicitNull = input[offset] == 'n'
    input.skipValue(offset)

proc dumpHook*(wire: var string, blocker: ChoreBlocker) =
  ## Preserve the single published reason and its exact null/absence distinction.
  type Reason = object
    reason: Option[string]
  let observation = Reason(reason: blocker.reason.text)
  if blocker.reason.explicitNull: wire.dumpPresent(observation, ["reason"])
  else: wire.dumpPresent(observation)

proc dumpHook*(wire: var string, signals: ActorSignals) =
  ## Match the established actor-to-journal signal keys.
  wire.dumpPresent(signals)

proc snapshotSignals*(memory: JsonNode, runtimeFailure: string): ActorSignals =
  ## Read the local developer view from actor state without mutating the checkpoint.
  let requests = memory{"requests"}
  if requests != nil:
    var signal: SignalRows[VisibleRequest]
    if requests.kind == JArray:
      for row in requests:
        signal.rows.add developerRequest(row)
    else:
      signal.legacy = RawJson($requests)
    result.requests = some(signal)
  let gaps = memory{"capability_requests"}
  if gaps != nil:
    result.capability_requests = some(fromJson($gaps, SignalRows[CapabilityGap]))
  if memory.hasKey("request_report"):
    result.request_report = some(RawJson($memory["request_report"]))
  let cleanup = memory{"cleanup_blocked"}
  if cleanup != nil and cleanup.kind == JBool:
    result.cleanup_blocked = some(cleanup.getBool())
  let chores = memory{"homestead_blocked"}
  if chores != nil and chores.kind == JObject:
    var blockers: ChoreBlockers
    for choice, saved in chores:
      if saved.kind != JObject: continue
      blockers[choice] = fromJson($saved, ChoreBlocker)
    result.homestead_blocked = some(blockers)
  if runtimeFailure != "":
    result.runtime_failure = some(runtimeFailure)
