## Arguments supported by read-only game tools.

import
  std/options,
  jsony,
  ../wire_fields,
  ./block_map

export block_map

type
  OptionalItem* = distinct Option[string]
  OptionalCategory* = distinct Option[string]
  OptionalLayout* = distinct Option[bool]

  StorageReadArguments* = object
    item*: OptionalItem
    category*: OptionalCategory

  RecipeReadArguments* = object
    item*: OptionalItem
    include_layout*: OptionalLayout

  EntityReadArguments* = object
    scope*: Option[string]
    include_details*: OptionalLayout

  NoReadArguments* = object

  ReadToolKind* = enum
    readStockTool, readRecipeTool, readLivestockTool, readFarmTool, readSelfTool, readBlockMapTool

  ReadCall* = object
    case kind*: ReadToolKind
    of readStockTool: stock*: StorageReadArguments
    of readRecipeTool: recipe*: RecipeReadArguments
    of readLivestockTool: entities*: EntityReadArguments
    of readBlockMapTool: blocks*: BlockMapArguments
    of readSelfTool, readFarmTool: discard

const
  ChestReadTool* = "inspect_chests"

proc parseHook*(input: string, offset: var int, item: var OptionalItem) =
  ## Decode an exact item string argument.
  input.eatSpace(offset)
  if offset >= input.len or input[offset] != '"':
    raise newException(ValueError, "this read requires an exact item string")
  var value: string
  input.parseHook(offset, value)
  item = OptionalItem(some(value))

proc parseHook*(input: string, offset: var int, category: var OptionalCategory) =
  ## Decode an optional category string.
  var value: string
  input.parseHook(offset, value)
  category = OptionalCategory(some(value))

proc parseHook*(input: string, offset: var int, layout: var OptionalLayout) =
  ## Decode an optional boolean flag.
  var value: bool
  input.parseHook(offset, value)
  layout = OptionalLayout(some(value))

proc renameHook*(args: var StorageReadArguments, key: var string) =
  ## Reject unknown storage read arguments.
  if key notin ["item", "category"]:
    raise newException(ValueError, "unsupported read tool argument: " & key)

proc renameHook*(args: var RecipeReadArguments, key: var string) =
  ## Reject unknown recipe read arguments.
  if key notin ["item", "include_layout"]:
    raise newException(ValueError, "unsupported read tool argument: " & key)

proc renameHook*(args: var EntityReadArguments, key: var string) =
  ## Reject unknown entity read arguments.
  if key notin ["scope", "include_details"]:
    raise newException(ValueError, "unsupported entity read argument: " & key)

proc renameHook*(args: var NoReadArguments, key: var string) =
  ## Reject unexpected arguments on zero-argument reads.
  raise newException(ValueError, "unsupported read tool argument: " & key)

proc readCall*(name, wire: string): ReadCall =
  ## Decode supplied tool arguments at the external tool boundary.
  case name
  of "inspect_storage", ChestReadTool:
    return ReadCall(kind: readStockTool, stock: fromJson(wire, StorageReadArguments))
  of "lookup_recipe":
    return ReadCall(kind: readRecipeTool, recipe: fromJson(wire, RecipeReadArguments))
  of "inspect_livestock":
    let args = fromJson(wire, EntityReadArguments)
    if args.scope.get("visible") notin ["visible", "nearby"]:
      raise newException(ValueError, "entity observation scope must be visible or nearby")
    return ReadCall(kind: readLivestockTool, entities: args)
  of "inspect_farm":
    discard fromJson(wire, NoReadArguments)
    return ReadCall(kind: readFarmTool)
  of "inspect_self":
    discard fromJson(wire, NoReadArguments)
    return ReadCall(kind: readSelfTool)
  of BlockMapTool:
    return ReadCall(kind: readBlockMapTool, blocks: fromJson(wire, BlockMapArguments))
  else:
    raise newException(ValueError, "unknown read tool: " & name)

proc dumpHook*(wire: var string, call: ReadCall) =
  ## Encode recorded tool arguments for the observation protocol.
  case call.kind
  of readStockTool:
    wire.dumpPresent((item: Option[string](call.stock.item), category: Option[string](call.stock.category)))
  of readRecipeTool:
    wire.dumpPresent((item: Option[string](call.recipe.item), include_layout: Option[bool](call.recipe.include_layout)))
  of readLivestockTool:
    wire.dumpPresent((scope: call.entities.scope, include_details: Option[bool](call.entities.include_details)))
  of readSelfTool, readFarmTool:
    wire.dumpHook(NoReadArguments())
  of readBlockMapTool:
    wire.dumpPresent(call.blocks)
