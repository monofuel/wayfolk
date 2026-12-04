## Typed inputs and replies for the player's memory tools.

import
  std/[options, strutils],
  jsony,
  wire_fields

type
  Position* = object
    x*, y*, z*: float64

  Location* = object
    x*, y*, z*: float64
    source*: string
    observedTick*: Option[int64]

  PlaceLookupFailure* = enum
    plUnknown = "unknown"
    plUnlocated = "no coordinates"
    plAmbiguous = "ambiguous"
    plPending = "pending"
    plUnavailable = "unavailable"

  PlaceLookup* = object
    case ok*: bool
    of true:
      position*: Position
      key*, scope*: string
    of false:
      reason*: PlaceLookupFailure

  HereInput = distinct Option[bool]

  RecallInput = object
    query: Option[string]

  RememberInput = object
    key, value, scope: Option[string]
    here: HereInput

  ForgetInput = object
    key, scope: Option[string]

  MemoryOperation* = enum
    recallMemory, rememberFact, forgetFact

  MemoryRequest* = object
    case operation*: MemoryOperation
    of recallMemory:
      query*: Option[string]
    of rememberFact, forgetFact:
      key*, value*, scope*: Option[string]
      here*: Option[bool]

  RecalledFact* = object
    key*, value*, scope*, source*: string
    location*: Option[Position]

  RecalledFacts* = object
    ok*, complete*: bool
    facts*: seq[RecalledFact]
    source*: string

  SavedFact* = object
    ok*, saved*, durable*: bool
    key*, value*, scope*: string
    note*: Option[string]
    location*: Option[Location]

  ForgottenFact* = object
    ok*, deleted*: bool
    key*, scope*: string
    durable*: Option[bool]

  MemoryReply* = object
    case operation*: MemoryOperation
    of recallMemory: recalled*: RecalledFacts
    of rememberFact: saved*: SavedFact
    of forgetFact: forgotten*: ForgottenFact

proc parseHook(wire: string, offset: var int, here: var HereInput) =
  ## An omitted location hint is allowed. An explicitly supplied hint is boolean.
  wire.eatSpace(offset)
  if offset >= wire.len or wire[offset] notin {'t', 'f'}:
    raise newException(ValueError, "invalid memory field: here")
  var supplied: bool
  wire.parseHook(offset, supplied)
  here = HereInput(some(supplied))

proc renameHook(input: var RecallInput, key: var string) =
  ## Only the query applies to recall.
  if key != "query": raise newException(ValueError, "unsupported memory argument")

proc renameHook(input: var RememberInput, key: var string) =
  ## The game captures the speaker observation independently of the model inputs.
  if key notin ["key", "value", "scope", "here"]:
    raise newException(ValueError, "unsupported memory argument")

proc renameHook(input: var ForgetInput, key: var string) =
  ## A deletion selects the recorded key and its conversation scope.
  if key notin ["key", "scope"]: raise newException(ValueError, "unsupported memory argument")

proc decodeMemoryRequest*(name, wire: string): MemoryRequest =
  ## Select one fixed argument shape before loading or changing facts.
  if name notin ["recall_memory", "remember_fact", "forget_fact"]:
    raise newException(ValueError, "unknown memory tool")
  if not wire.strip().startsWith("{"):
    raise newException(ValueError, "memory arguments must be an object")
  case name
  of "recall_memory":
    let input = fromJson(wire, RecallInput)
    MemoryRequest(operation: recallMemory, query: input.query)
  of "remember_fact":
    let input = fromJson(wire, RememberInput)
    MemoryRequest(operation: rememberFact, key: input.key, value: input.value,
      scope: input.scope, here: Option[bool](input.here))
  else:
    let input = fromJson(wire, ForgetInput)
    MemoryRequest(operation: forgetFact, key: input.key, scope: input.scope)

proc dumpHook(wire: var string, fact: RecalledFact) =
  ## Only attach coordinates to facts with a known position.
  wire.dumpPresent(fact)

proc dumpHook(wire: var string, reply: SavedFact) =
  ## Keep the scope explanation and location absent when they do not apply.
  wire.dumpPresent(reply)

proc dumpHook(wire: var string, reply: ForgottenFact) =
  ## A missing matching fact produces no durable write receipt.
  wire.dumpPresent(reply)

proc dumpHook*(wire: var string, reply: MemoryReply) =
  ## The wire reports just the chosen memory tool's actual result.
  case reply.operation
  of recallMemory: wire.dumpHook(reply.recalled)
  of rememberFact: wire.dumpHook(reply.saved)
  of forgetFact: wire.dumpHook(reply.forgotten)
