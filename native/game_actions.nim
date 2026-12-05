## Typed arguments for the shared game action tool.

import
  std/[options, strutils, tables],
  jsony,
  structure_skills, wire_fields

export StructureSpec

type
  RequestedItem* = object
    item*: string
    count*: int

  ActionArguments* = object
    items*: seq[RequestedItem]
    malformed*: int
    name*: string
    destination*: Option[string]
    structure*: Option[StructureSpec]

  GameAction* = object
    choice*: string
    arguments*: ActionArguments

  ActionReceipt* = object
    ok*: bool
    policy_reply*, error*: Option[string]
    queued_request_ids*: Option[seq[int]]
    complete*: Option[bool]

  OptionalName = distinct string

  ActionInput = object
    action: string
    name: OptionalName
    destination: OptionalName
    items: seq[RequestedItem]
    structure: Option[StructureSpec]

const MaxRequestedCount* = 64

proc dumpHook*(wire: var string, receipt: ActionReceipt) =
  ## Omit fields the action did not report, including absent queued work.
  wire.dumpPresent(receipt)

proc shortItemId*(item: string, maximum = 64): bool =
  ## Validate the short form of a Minecraft item key before using the game registry.
  item.len in 1..maximum and item.allCharsInSet({'a'..'z', '0'..'9', '_'})

proc parseHook(input: string, offset: var int, name: var OptionalName) =
  ## An explicitly supplied name must be a string; absence means no named destination.
  eatSpace(input, offset)
  if offset >= input.len or input[offset] != '"':
    raise newException(ValueError, "the optional action name must be a string")
  var text: string
  parseHook(input, offset, text)
  name = OptionalName(text)

proc renameHook(value: var ActionInput, key: var string) =
  ## Reject unknown arguments instead of silently ignoring part of the tool call.
  if key notin ["action", "items", "name", "destination", "structure"]:
    raise newException(ValueError, "unknown action argument: " & key)

proc validateAction*(encoded: string, offered: OrderedTable[string, string], itemSlots: int): GameAction =
  ## Decode a tool call and validate its requested quantities and dimensions before any side effect.
  let input = fromJson(encoded, ActionInput)
  if input.action.len == 0 or input.action notin offered:
    raise newException(ValueError, "the selected game action was not offered")
  if string(input.name).len > 64:
    raise newException(ValueError, "the optional action name exceeds 64 characters")
  let destination = string(input.destination).strip()
  if string(input.destination).len > 160 or string(input.destination).find({'\x00'..'\x1f', '\x7f'}) >= 0:
    raise newException(ValueError, "the destination must be a valid chest label")
  if destination != "" and input.action != "mine_ore":
    raise newException(ValueError, "use the action's name field for its requested target")
  if input.items.len > itemSlots:
    raise newException(ValueError, "too many requested items")
  if input.structure.isSome:
    let problem = structureProblem(input.structure.get())
    if problem != "": raise newException(ValueError, problem)
  result = GameAction(choice: input.action,
    arguments: ActionArguments(name: string(input.name).strip(), structure: input.structure))
  if destination != "": result.arguments.destination = some(destination)
  for entry in input.items:
    var item = entry.item.strip()
    if item.startsWith("minecraft:"): item = item[10..^1]
    if not item.shortItemId or entry.count notin 1..MaxRequestedCount:
      raise newException(ValueError, "invalid item or quantity")
    result.arguments.items.add RequestedItem(item: item, count: entry.count)
