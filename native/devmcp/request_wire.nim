## Fixed developer commands sent from the MCP service to the game host.

import
  std/[json, options],
  ../[lua_bundle, wire_fields]

export lua_bundle

type
  RuntimeTarget* = object of RootObj
    worldId*: string
    generation*: Option[int]
    folk*: Option[string]

  WriterTarget* = object of RuntimeTarget
    owner*: string

  InspectCommand* = object of RuntimeTarget
    read_tool*: string
    ## The selected observation tool validates its own input.
    read_arguments*: JsonNode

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

proc dumpHook*(wire: var string, value: InspectCommand) =
  ## Preserve omitted address fields and the selected tool's original input.
  wire.dumpPresent(value)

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
