## Developer tool responses before they cross the MCP library boundary.

import
  std/options,
  jsony,
  ../wire_fields,
  ./status_wire

type
  ToolFailure* = object
    ok: bool
    error*: string
    detail*, requestId*, outcome*: Option[string]
    refresh_required*: Option[bool]
    cursor*, first_available*: Option[int64]

  MalformedRequest* = object
    error*: string

  EventWindow* = object
    ok*: bool
    cursor*: int64
    events*: seq[RawJson]
    stopping*: bool
    progress*: WorkStatus
    journal_error*: string

  CommandReceipt* = object
    ok*: bool
    result*, request*, error*, detail*: Option[string]

  ChatTrace* = object
    ok*: bool
    markdown*: string

proc dumpHook*(wire: var string, failure: ToolFailure) =
  ## Omit details and cursor metadata that this failure does not supply.
  wire.dumpPresent(failure)

proc dumpHook*(wire: var string, receipt: CommandReceipt) =
  ## Encode the returned result, requested reload or host failure in its wire shape.
  wire.dumpPresent(receipt)

proc error*(code, detail: string): string =
  ## Encode a failure with its existing human-readable detail field.
  toJson(ToolFailure(error: code, detail: some(detail)))
