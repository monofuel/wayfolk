## Checkpoint and event formats shared by the policy engine and its JNI adapter.

import
  std/[json, options, tables]

type
  EventKind* = enum
    ekChat, ekDecision, ekQuery, ekGoal

  Event* = object
    kind*: EventKind
    senderId*: int32
    sender*, text*, key*, choice*, recipient*, actor*: string
    queryId*: int
    results*, agentEvidence*: string
    agentQueuedAt*: int64

  LuaBundle* = OrderedTable[string, string]

  SavedFolk* = object
    name*: string
    entityId*: int32
    memory*: JsonNode
    override*: string
    events*: seq[Event]
    pending*: seq[string]
    decisionChats*: Table[string, Event]
    remoteLease*: string

  SavedPlayer* = object
    id*: int32
    name*: string

  PolicySnapshot* = object
    bundle*: Option[LuaBundle]
    folks*: seq[SavedFolk]
    players*: seq[SavedPlayer]
    blocks*, items*, writes*: seq[string]
    nextQueryId*: int
    directory*: string
    despawnedMemory*: Table[string, JsonNode]
    world*: string
    publicRecipients*: Table[string, seq[string]]
    ownership*: Option[JsonNode]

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
