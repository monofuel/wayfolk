## Fixed developer commands sent from the MCP service to the game host.

import
  std/options,
  jsony,
  ../[lua_bundle, wire_fields],
  ../observations/arguments

export lua_bundle

type
  RuntimeTarget* = object of RootObj
    worldId*: string
    generation*: Option[int]
    folk*: Option[string]

  WriterTarget* = object of RuntimeTarget
    owner*: string

  ReferenceLookup = object
    query: Option[string]

  InspectionKind = enum
    gameObservation, referenceLookup

  Inspection = object
    case kind: InspectionKind
    of gameObservation: read: ReadCall
    of referenceLookup: reference: ReferenceLookup

  InspectInput = object of RuntimeTarget
    read_tool*: string
    read_arguments: RawJson

  InspectCommand* = object of RuntimeTarget
    read_tool*: string
    read_arguments: Inspection

  EvalCommand* = object of WriterTarget
    code*: string

  ReplayCommand* = object of WriterTarget
    eventId*: int64

  DeployCommand* = object of WriterTarget
    bundle*: LuaBundle

  ReloadCommand* = object of WriterTarget
    kind*: string

  TraceCommand* = object of RuntimeTarget
    trace*: string

  GameRequestWire*[T] = object
    id*, tool*: string
    arguments*: T

proc dumpHook(wire: var string, value: Inspection) =
  ## Keep the existing named argument object for Java.
  case value.kind
  of gameObservation: wire.dumpHook(value.read)
  of referenceLookup: wire.dumpHook(value.reference)

proc dumpHook*(wire: var string, value: InspectCommand) =
  ## Preserve omitted address fields and the selected tool's original input.
  wire.dumpPresent(value)

proc readInspectCommand*(wire: string): InspectCommand =
  ## Resolve the selected known argument type at the incoming developer tool boundary.
  let input = fromJson(wire, InspectInput)
  RuntimeTarget(result) = RuntimeTarget(input)
  result.read_tool = input.read_tool
  let arguments = string(input.read_arguments)
  if input.read_tool == "lookup_minecraft_fact":
    let lookup = fromJson(arguments, ReferenceLookup)
    if lookup.query.isNone: raise newException(ValueError, "reference lookup expects one string query")
    result.read_arguments = Inspection(kind: referenceLookup, reference: lookup)
  else:
    result.read_arguments = Inspection(kind: gameObservation, read: readCall(input.read_tool, arguments))

proc dumpHook*(wire: var string, value: EvalCommand) =
  ## Encode the validated eval command for dispatch by the game host.
  wire.dumpPresent(value)

proc dumpHook*(wire: var string, value: ReplayCommand) =
  ## Encode the original event and current runtime address.
  wire.dumpPresent(value)

proc dumpHook*(wire: var string, value: DeployCommand) =
  ## Keep the full validated bundle and the bound writer address.
  wire.dumpPresent(value)

proc dumpHook*(wire: var string, value: ReloadCommand) =
  ## Encode the selected reload kind without emitting omitted fields.
  wire.dumpPresent(value)
