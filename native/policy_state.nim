## Checkpoint and event formats shared by the policy engine and its JNI adapter.

import
  std/[json, options, strutils, tables],
  jsony,
  modelwire, ownership,
  policy/memory_store

export memory_store
export modelwire.dumpHook, modelwire.parseHook

type
  EventKind* = enum
    ekChat, ekAgentReply, ekQuery, ekGoal

  Event* = object
    kind*: EventKind
    senderId*: int32
    sender*, text*, key*, choice*, recipient*, actor*: string
    queryId*: int
    results*: string
    agentEvidence*: ToolExchangeMessages
    agentQueuedAt*: int64

  LuaBundle* = OrderedTable[string, string]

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

proc renameHook*(folk: var SavedFolk, key: var string) =
  ## Read the previous field for pending player conversation context.
  if key == "decisionChats": key = "agentChats"
