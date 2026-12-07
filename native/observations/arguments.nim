## Arguments supported by read-only game tools.

import
  std/options,
  jsony,
  ../wire_fields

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
    readStockTool, readRecipeTool, readFarmTool, readVillagersTool, readLivestockTool, readSelfTool, readSettlementTool

  ReadCall* = object
    case kind*: ReadToolKind
    of readStockTool: stock*: StorageReadArguments
    of readRecipeTool: recipe*: RecipeReadArguments
    of readVillagersTool, readLivestockTool: entities*: EntityReadArguments
    of readFarmTool, readSelfTool, readSettlementTool: discard

const
  ChestReadTool* = "inspect_chests"

proc parseHook*(input: string, offset: var int, item: var OptionalItem) =
  ## Distinguish a missing item from an invalid value without exposing parser internals.
  input.eatSpace(offset)
  if offset >= input.len or input[offset] != '"':
    raise newException(ValueError, "this read requires an exact item string")
  var value: string
  input.parseHook(offset, value)
  item = OptionalItem(some(value))

proc parseHook*(input: string, offset: var int, category: var OptionalCategory) =
  ## A category field can be omitted, or it must contain a string.
  var value: string
  input.parseHook(offset, value)
  category = OptionalCategory(some(value))

proc parseHook*(input: string, offset: var int, layout: var OptionalLayout) =
  ## A layout field can be omitted, or it must contain a boolean.
  var value: bool
  input.parseHook(offset, value)
  layout = OptionalLayout(some(value))

proc renameHook*(args: var StorageReadArguments, key: var string) =
  ## Refuse arguments the storage observation cannot apply.
  if key notin ["item", "category"]:
    raise newException(ValueError, "unsupported read tool argument: " & key)

proc renameHook*(args: var RecipeReadArguments, key: var string) =
  ## Refuse arguments the recipe observation cannot apply.
  if key notin ["item", "include_layout"]:
    raise newException(ValueError, "unsupported read tool argument: " & key)

proc renameHook*(args: var EntityReadArguments, key: var string) =
  ## Scope selects a nearby or a wider discovery read.
  if key notin ["scope", "include_details"]: raise newException(ValueError, "unsupported entity read argument: " & key)

proc renameHook*(args: var NoReadArguments, key: var string) =
  ## This read takes its entire context from the current game state.
  raise newException(ValueError, "unsupported read tool argument: " & key)

proc readCall*(name, wire: string): ReadCall =
  ## Decode the supplied arguments at the external tool boundary.
  case name
  of "inspect_storage", "inspect_shared_storage", ChestReadTool:
    return ReadCall(kind: readStockTool, stock: fromJson(wire, StorageReadArguments))
  of "lookup_recipe":
    return ReadCall(kind: readRecipeTool, recipe: fromJson(wire, RecipeReadArguments))
  of "inspect_villagers", "inspect_livestock":
    let args = fromJson(wire, EntityReadArguments)
    if args.scope.get("visible") notin ["visible", "nearby"]:
      raise newException(ValueError, "entity observation scope must be visible or nearby")
    if name == "inspect_villagers": return ReadCall(kind: readVillagersTool, entities: args)
    return ReadCall(kind: readLivestockTool, entities: args)
  else: discard
  let kind = case name
    of "inspect_farm": readFarmTool
    of "inspect_self": readSelfTool
    of "inspect_settlement": readSettlementTool
    else: raise newException(ValueError, "unknown read tool")
  discard fromJson(wire, NoReadArguments)
  ReadCall(kind: kind)

proc dumpHook*(wire: var string, call: ReadCall) =
  ## Encode just the recorded arguments for the host's established observation protocol.
  case call.kind
  of readStockTool:
    wire.dumpPresent((item: Option[string](call.stock.item), category: Option[string](call.stock.category)))
  of readRecipeTool:
    wire.dumpPresent((item: Option[string](call.recipe.item), include_layout: Option[bool](call.recipe.include_layout)))
  of readVillagersTool, readLivestockTool:
    wire.dumpPresent((scope: call.entities.scope, include_details: Option[bool](call.entities.include_details)))
  of readFarmTool, readSelfTool, readSettlementTool:
    wire.dumpHook(NoReadArguments())
