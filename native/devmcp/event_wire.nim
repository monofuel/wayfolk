## Durable developer events and their host payloads.

import
  std/[json, options],
  jsony,
  ../wire_fields,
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

proc dumpHook*[T](wire: var string, event: JournalFrame[T]) =
  ## Keep historical null address fields and omit unset replay metadata.
  wire.dumpPresent(event, ["worldId", "generation", "data"])

proc dumpHook(wire: var string, message: HumanChat) =
  ## Emit present human chat event fields.
  wire.dumpPresent(message)

proc dumpHook(wire: var string, reply: BotReply) =
  ## Emit bot reply text and trace filename.
  wire.dumpPresent(reply)

proc dumpHook(wire: var string, failure: RuntimeFailure) =
  ## Emit host or actor failure details.
  wire.dumpPresent(failure)

proc eventLine[T](input: string, id, time: int64): string =
  ## Stamp host events with the journal's cursor and wall time.
  var event = fromJson(input, JournalFrame[T])
  event.id = id
  event.time = time
  toJson(event)

proc stampEvent*(input, kind: string, id, time: int64): string =
  ## Stamp built-in event kinds and retain arbitrary JSON payloads.
  case kind
  of "human_chat": eventLine[HumanChat](input, id, time)
  of "bot_reply": eventLine[BotReply](input, id, time)
  of "runtime_failure": eventLine[RuntimeFailure](input, id, time)
  of "dev_control": eventLine[ControlChange](input, id, time)
  of "reload_outcome": eventLine[ReloadStatus](input, id, time)
  of "message_replayed": eventLine[ReplayedEvent](input, id, time)
  of "world_opened", "world_closed": eventLine[EmptyEvent](input, id, time)
  else: eventLine[JsonNode](input, id, time)

proc replaySource*(input: string): int64 =
  ## Read a replay receipt's source event ID.
  fromJson(input, JournalFrame[ReplayedEvent]).data.sourceEventId

proc withReplayState*(input: string, replayed: bool): string =
  ## Attach replay state while preserving the event payload.
  var event = fromJson(input, JournalFrame[JsonNode])
  event.replayed = some(replayed)
  toJson(event)
