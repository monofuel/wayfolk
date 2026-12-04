## Durable developer events and their host payloads.

import
  std/[json, options],
  jsony,
  ../wire_fields,
  ../observations/[developer_signals, request_wire],
  status_wire

type
  JournalHeader* = object
    id*, time*: int64
    kind*: string
    worldId*: Option[string]
    generation*: Option[int]

  JournalFrame*[T] = object
    id*, time*: int64
    kind*: string
    worldId*: Option[string]
    generation*: Option[int]
    data*: T
    replayed*: Option[bool]

  HumanChat = object
    player, text: Option[string]
    entityId: Option[int]

  BotReply = object
    folk, text, trace: Option[string]

  RuntimeFailure = object
    source, detail, folk, value: Option[string]

  ControlChange = object
    paused: bool

  EmptyEvent = object

  JournalGap* = object
    dropped*: int
    refresh_required*: bool

  ReplayedEvent = object
    sourceEventId: int64

  SignalSource = object
    signal: string

proc dumpHook*[T](wire: var string, event: JournalFrame[T]) =
  ## Keep historical null address fields and omit unset replay metadata.
  wire.dumpPresent(event, ["worldId", "generation", "data"])

proc dumpHook(wire: var string, message: HumanChat) =
  ## Older human chat events may lack the observed player or entity ID.
  wire.dumpPresent(message)

proc dumpHook(wire: var string, reply: BotReply) =
  ## Preserve the actual reply and its recorded trace filename.
  wire.dumpPresent(reply)

proc dumpHook(wire: var string, failure: RuntimeFailure) =
  ## Keep either the host error or the observed per-actor blocker.
  wire.dumpPresent(failure)

proc eventLine[T](input: string, id, time: int64): string =
  ## Stamp host events with the journal's own cursor and wall time.
  var event = fromJson(input, JournalFrame[T])
  event.id = id
  event.time = time
  toJson(event)

proc stampEvent*(input, kind: string, id, time: int64): string =
  ## Use typed built-in payloads and retain extension event bodies.
  case kind
  of "human_chat": eventLine[HumanChat](input, id, time)
  of "bot_reply": eventLine[BotReply](input, id, time)
  of "runtime_failure": eventLine[RuntimeFailure](input, id, time)
  of "dev_control": eventLine[ControlChange](input, id, time)
  of "reload_outcome": eventLine[ReloadStatus](input, id, time)
  of "message_replayed": eventLine[ReplayedEvent](input, id, time)
  of "request_transition":
    # Untagged legacy events and reports from Lua keep their original payload.
    if fromJson(input, JournalFrame[SignalSource]).data.signal == "requests":
      eventLine[SignalNotice[SignalRows[VisibleRequest]]](input, id, time)
    else: eventLine[JsonNode](input, id, time)
  of "capability_gap": eventLine[SignalNotice[SignalRows[CapabilityGap]]](input, id, time)
  of "significant_blocker":
    case fromJson(input, JournalFrame[SignalSource]).data.signal
    of "homestead_blocked": eventLine[SignalNotice[ChoreBlockers]](input, id, time)
    of "cleanup_blocked": eventLine[SignalNotice[bool]](input, id, time)
    else: eventLine[JsonNode](input, id, time)
  of "world_opened", "world_closed": eventLine[EmptyEvent](input, id, time)
  else: eventLine[JsonNode](input, id, time)

proc replaySource*(input: string): int64 =
  ## Read an existing replay receipt by its preserved source event ID.
  fromJson(input, JournalFrame[ReplayedEvent]).data.sourceEventId

proc withReplayState*(input: string, replayed: bool): string =
  ## Attach replay state while preserving any historical event payload.
  var event = fromJson(input, JournalFrame[JsonNode])
  event.replayed = some(replayed)
  toJson(event)
