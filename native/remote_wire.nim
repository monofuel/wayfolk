## Receipt records exchanged by the remote gameplay API and controller.

import
  std/options,
  jsony,
  remote_inbox, wire_fields

type
  RemoteSkill* = enum
    rsWood = "gather_wood", rsCraft = "craft", rsWalk = "walk_to", rsSay = "say",
    rsObserve = "observe", rsMine = "mine", rsBuild = "build_structure"

  RemotePosition* = object
    x*, y*, z*: float

  RemoteLook* = object
    x*, y*, z*: int
    `block`*: string
    face*: Option[int]

  RemoteStack* = object
    item*: string
    count*, slot*: int
    custom*: Option[bool]

  RemoteResult* = object
    skill*: Option[string]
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

  RemoteHostReply* = object
    id*, state*, reason*, error*: Option[string]
    results*: Option[seq[RemoteResult]]
    version*: int

proc dumpHook*(text: var string, look: RemoteLook) =
  ## Preserve the hit face when Minecraft supplied it with the block.
  text.dumpPresent(look)

proc dumpHook*(text: var string, stack: RemoteStack) =
  ## Encode the inventory stack metadata the game reported.
  text.dumpPresent(stack)

proc dumpHook*(text: var string, action: RemoteResult) =
  ## Encode only fields from the action's actual receipt.
  text.dumpPresent(action)

proc dumpHook*(text: var string, receipt: RemoteReceipt) =
  ## Encode the durable receipt using the original protocol keys.
  text.dumpPresent(receipt)

proc dumpHook*(text: var string, reply: RemoteHostReply) =
  ## Keep error-only responses and empty outcome arrays in their established shape.
  text.dumpPresent(reply)
