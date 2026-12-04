## Typed arguments for the shared game action tool.

import
  std/[options, strutils, tables],
  jsony

type
  RequestedItem* = object
    item*: string
    count*: int

  StructureSpec* = object
    shape*: string
    width*, height*, depth*: int

  ActionArguments* = object
    items*: seq[RequestedItem]
    malformed*: int
    name*: string
    structure*: Option[StructureSpec]

  GameAction* = object
    choice*: string
    arguments*: ActionArguments

  OptionalName = distinct string

  ActionInput = object
    action: string
    name: OptionalName
    items: seq[RequestedItem]
    structure: Option[StructureSpec]

const MaxRequestedCount* = 64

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
  if key notin ["action", "items", "name", "structure"]:
    raise newException(ValueError, "unknown action argument: " & key)

proc validateAction*(encoded: string, offered: OrderedTable[string, string], itemSlots: int): GameAction =
  ## Decode a tool call and validate its requested quantities and dimensions before any side effect.
  let input = fromJson(encoded, ActionInput)
  if input.action.len == 0 or input.action notin offered:
    raise newException(ValueError, "the selected game action was not offered")
  if string(input.name).len > 64:
    raise newException(ValueError, "the optional action name exceeds 64 characters")
  if input.items.len > itemSlots:
    raise newException(ValueError, "too many requested items")
  if input.structure.isSome:
    let spec = input.structure.get()
    if spec.shape notin ["pyramid", "platform", "wall"] or
        spec.width notin 1..9 or spec.height notin 1..5 or spec.depth notin 1..9:
      raise newException(ValueError, "unsupported structure shape or dimensions")
  result = GameAction(choice: input.action,
    arguments: ActionArguments(name: string(input.name).strip(), structure: input.structure))
  for entry in input.items:
    var item = entry.item.strip()
    if item.startsWith("minecraft:"): item = item[10..^1]
    if item.len notin 1..64 or not item.allCharsInSet({'a'..'z', '0'..'9', '_'}) or entry.count notin 1..MaxRequestedCount:
      raise newException(ValueError, "invalid item or quantity")
    result.arguments.items.add RequestedItem(item: item, count: entry.count)
