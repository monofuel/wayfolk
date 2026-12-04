## Developer event inputs from the actor's checkpoint and observed failures.

import
  std/[json, options, tables],
  jsony,
  ../[wire_fields, work_requests],
  request_wire

type
  SignalRows[T] = object
    rows: seq[T]
    ## Empty Lua tables and older extension records retain their original shape.
    legacy: JsonNode

  CapabilityGap = object
    id, sender, text, item, status, actor, recipient: Option[string]
    tick: Option[int64]
    requestId: Option[int]
    continues: Option[SourceContinuation]

  ChoreBlocker = object
    reason: Option[string]
    nullReason: bool

  ActorSignals* = object
    requests: Option[SignalRows[VisibleRequest]]
    capability_requests: Option[SignalRows[CapabilityGap]]
    request_report: Option[JsonNode]
    cleanup_blocked: Option[bool]
    homestead_blocked: Option[OrderedTable[string, ChoreBlocker]]
    runtime_failure: Option[string]

proc dumpHook[T](wire: var string, signal: SignalRows[T]) =
  ## Preserve either the known records or an older script value.
  if signal.legacy != nil: wire.dumpHook(signal.legacy)
  else: wire.dumpHook(signal.rows)

proc dumpHook(wire: var string, gap: CapabilityGap) =
  ## Report saved capability fields without supplying absent observations.
  wire.dumpPresent(gap)

proc dumpHook(wire: var string, blocker: ChoreBlocker) =
  ## Only the reason was published for each chore.
  var record: OrderedTable[string, Option[string]]
  if blocker.reason.isSome or blocker.nullReason: record["reason"] = blocker.reason
  wire.dumpHook(record)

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
      signal.legacy = requests
    result.requests = some(signal)
  let gaps = memory{"capability_requests"}
  if gaps != nil:
    var signal: SignalRows[CapabilityGap]
    if gaps.kind == JArray:
      try: signal.rows = fromJson($gaps, seq[CapabilityGap])
      except ValueError: signal.legacy = gaps
    else:
      signal.legacy = gaps
    result.capability_requests = some(signal)
  if memory.hasKey("request_report"):
    result.request_report = some(memory["request_report"])
  let cleanup = memory{"cleanup_blocked"}
  if cleanup != nil and cleanup.kind == JBool:
    result.cleanup_blocked = some(cleanup.getBool())
  let chores = memory{"homestead_blocked"}
  if chores != nil and chores.kind == JObject:
    var blockers: OrderedTable[string, ChoreBlocker]
    for choice, saved in chores:
      if saved.kind != JObject: continue
      let reason = saved{"reason"}
      var blocker: ChoreBlocker
      if reason != nil:
        blocker.nullReason = reason.kind == JNull
        if reason.kind == JString: blocker.reason = some(reason.getStr())
      blockers[choice] = blocker
    result.homestead_blocked = some(blockers)
  if runtimeFailure != "":
    result.runtime_failure = some(runtimeFailure)
