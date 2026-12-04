## Checkpoint and event formats shared by the policy engine and its JNI adapter.

import
  std/[json, options, strutils, tables],
  jsony,
  agent_reply, game_actions, lua_bundle, modelwire, ownership, wire_fields,
  policy/[memory_store, query_answers]

export lua_bundle, memory_store
export modelwire.dumpHook, modelwire.parseHook

type
  EventKind* = enum
    ekChat, ekAgentReply, ekQuery, ekGoal

  EventFields = object of RootObj
    kind*: EventKind
    senderId*: int32
    sender*, text*, key*, choice*, recipient*, actor*: string
    queryId*: int
    agentEvidence*: ToolExchangeMessages
    agentQueuedAt*: int64

  Event* = object of EventFields
    queryResult*: WorldReply
    reply*: SavedAgentReply
    arguments*: Option[ActionArguments]

  SavedEvent = object of EventFields
    results: string
    queryKind: Option[WorldReplyKind]

  SavedFolk* = object
    name*: string
    entityId*: int32
    memory*: JsonNode
    override*: string
    events*: seq[Event]
    pending*: seq[string]
    agentChats*: Table[string, Event]
    remoteLease*: string

  SavedPlayer* = object
    id*: int32
    name*: string

  PolicySnapshot* = object
    bundle*: Option[LuaBundle]
    folks*: seq[SavedFolk]
    players*: seq[SavedPlayer]
    blocks*, items*: seq[string]
    writes*: seq[MemoryWrite]
    nextQueryId*: int
    directory*: string
    despawnedMemory*: Table[string, JsonNode]
    world*: string
    publicRecipients*: Table[string, seq[string]]
    ownership*: Option[OwnershipSnapshot]

  RemotePlayerPosition* = object
    x*, y*, z*: int

  RemotePlayerEvent* = object
    id*: int64
    actor*, recipient*, sender*, authority*, text*: string
    position*: Option[RemotePlayerPosition]

  RemoteSubmission* = object
    id*: int64
    actor*, recipient*, sender*, authority*, text*, lua*: string
    position*: Option[RemotePlayerPosition]

proc parseHook*(input: string, offset: var int, value: var EventKind) =
  ## Read the older tag shared by completed conversation replies and retired planner outputs.
  var key: string
  parseHook(input, offset, key)
  value = if key == "ekDecision": ekAgentReply else: parseEnum[EventKind](key)

proc parseHook*(input: string, offset: var int, value: var Event) =
  ## Decode the old result field according to the event that owns it.
  var saved: SavedEvent
  input.parseHook(offset, saved)
  EventFields(value) = EventFields(saved)
  case value.kind
  of ekChat: discard
  of ekAgentReply:
    if value.key.startsWith("agent:"):
      value.reply = readAgentReply(saved.results)
  of ekQuery: value.queryResult = decodeWorldReply(saved.results, saved.queryKind.get(wrLegacy))
  of ekGoal:
    if saved.results != "":
      value.arguments = some(fromJson(saved.results, ActionArguments))

proc dumpHook*(output: var string, value: Event) =
  ## Keep checkpoint exchange compatible with the current and previous runtimes.
  var saved: SavedEvent
  EventFields(saved) = EventFields(value)
  if value.kind == ekQuery and value.queryResult.kind != wrLegacy:
    saved.queryKind = some(value.queryResult.kind)
  saved.results = case value.kind
    of ekChat: ""
    of ekAgentReply: value.reply.replyWire()
    of ekQuery: worldReplyWire(value.queryResult)
    of ekGoal:
      if value.arguments.isSome: toJson(value.arguments.get()) else: ""
  output.dumpPresent(saved)

proc renameHook*(folk: var SavedFolk, key: var string) =
  ## Read the previous field for pending player conversation context.
  if key == "decisionChats": key = "agentChats"
