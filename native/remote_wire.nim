## Receipt records exchanged by the remote gameplay API and controller.

import
  std/options,
  jsony,
  remote_inbox

type
  RemotePosition* = object
    x*, y*, z*: float

  RemoteLook* = object
    x*, y*, z*: int
    `block`*: string

  RemoteStack* = object
    item*: string
    count*, slot*: int
    custom*: Option[bool]

  RemoteResult* = object
    skill*: string
    ok*: bool
    reason*, item*, destination*, shape*, material*: Option[string]
    count*, placed*, needed*: Option[int]
    onGround*, inventoryKnown*: Option[bool]
    health*: Option[float]
    position*: Option[RemotePosition]
    look*: Option[RemoteLook]
    inventory*: Option[seq[RemoteStack]]

  RemoteReceipt* = object of RootObj
    id*, state*: string
    reason*: Option[string]
    version*: Option[int]
    results*: Option[seq[RemoteResult]]
    outcome*: Option[ref RemoteReceipt]

  RemoteReply* = object of RemoteReceipt
    inbox*: int
    session*: string
    messages*: seq[InboxWireEntry]

proc dumpPresent*(text: var string, fields: auto) =
  ## Preserve the established omission of absent protocol fields.
  mixin dumpHook
  var comma = false
  text.add '{'
  template field(key, value: untyped) =
    if comma: text.add ','
    comma = true
    text.dumpHook(key)
    text.add ':'
    text.dumpHook(value)
  for key, value in fields.fieldPairs:
    when value is Option:
      if value.isSome: field(key, value.get())
    elif value is ref:
      if value != nil: field(key, value)
    else:
      field(key, value)
  text.add '}'

proc dumpHook*(text: var string, stack: RemoteStack) =
  ## Encode the inventory stack metadata the game reported.
  text.dumpPresent(stack)

proc dumpHook*(text: var string, action: RemoteResult) =
  ## Encode only fields from the action's actual receipt.
  text.dumpPresent(action)

proc dumpHook*(text: var string, receipt: RemoteReceipt) =
  ## Encode the durable receipt using the original protocol keys.
  text.dumpPresent(receipt)
