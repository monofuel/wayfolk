## Known host observations carried to the Lua action adapter.

import
  std/[options, strutils, tables],
  jsony,
  ../wire_fields,
  ../observations/recipes,
  block_answers

type
  WorldReplyKind* = enum
    wrLegacy, wrPath, wrInventory, wrIngredients, wrDestinations, wrBlock, wrCraft, wrRecipe

  PathNode = object
    x, y, z: Option[float64]
    water: Option[bool]
    gateY: Option[int]

  PathAnswer = object
    ok, reached: Option[bool]
    source, error: Option[string]
    nodes: Option[seq[PathNode]]

  InventoryAnswer = object
    ok, complete: Option[bool]
    error: Option[string]
    items: Option[seq[WorldStack]]

  IngredientInventory = object
    x, y, z: Option[int]
    items: Option[OrderedTable[string, int]]

  IngredientAnswer = object
    ok: Option[bool]
    error: Option[string]
    chests: Option[seq[IngredientInventory]]

  ChestDestination = object
    x, y, z: Option[int]
    labels: Option[seq[string]]

  DestinationAnswer = object
    ok: Option[bool]
    error: Option[string]
    chests: Option[seq[ChestDestination]]

  WorldReply* = object
    case kind*: WorldReplyKind
    of wrLegacy: legacy*: string
    of wrPath: path*: PathAnswer
    of wrInventory: inventory*: InventoryAnswer
    of wrIngredients: ingredients*: IngredientAnswer
    of wrDestinations: destinations*: DestinationAnswer
    of wrBlock: blockAnswer*: BlockAnswer
    of wrCraft: craft*: CraftAnswer
    of wrRecipe: recipe*: RecipeRead

proc answerKind*(query: string): WorldReplyKind =
  ## Identify observations with fixed server and client reply fields.
  case query
  of "path": wrPath
  of "inventory": wrInventory
  of "craftIngredients": wrIngredients
  of "chestDestinations": wrDestinations
  of "inspect", "interact": wrBlock
  of "craft": wrCraft
  of "recipe": wrRecipe
  else: wrLegacy

proc decodeWorldReply*(encoded: string, expected = wrLegacy): WorldReply =
  ## Decode an observed reply by its original query, preserving legacy sentinels.
  if not encoded.startsWith("{"): return WorldReply(kind: wrLegacy, legacy: encoded)
  case expected
  of wrLegacy: WorldReply(kind: wrLegacy, legacy: encoded)
  of wrPath: WorldReply(kind: wrPath, path: fromJson(encoded, PathAnswer))
  of wrInventory: WorldReply(kind: wrInventory, inventory: fromJson(encoded, InventoryAnswer))
  of wrIngredients: WorldReply(kind: wrIngredients, ingredients: fromJson(encoded, IngredientAnswer))
  of wrDestinations: WorldReply(kind: wrDestinations, destinations: fromJson(encoded, DestinationAnswer))
  of wrBlock: WorldReply(kind: wrBlock, blockAnswer: fromJson(encoded, BlockAnswer))
  of wrCraft: WorldReply(kind: wrCraft, craft: fromJson(encoded, CraftAnswer))
  of wrRecipe: WorldReply(kind: wrRecipe, recipe: decodeRecipeRead(encoded))

proc dumpHook(wire: var string, node: PathNode) =
  ## Only include support and surface metadata when the host observed it.
  wire.dumpPresent(node)

proc dumpHook(wire: var string, answer: PathAnswer) =
  ## Preserve failed and partial routes with their actual nodes and explanation.
  wire.dumpPresent(answer)

proc dumpHook(wire: var string, answer: InventoryAnswer) =
  ## Preserve the typed slot list or unavailable inventory outcome.
  wire.dumpPresent(answer)

proc dumpHook(wire: var string, chest: IngredientInventory) =
  ## Persist a loaded ingredient observation at its real cell.
  wire.dumpPresent(chest)

proc dumpHook(wire: var string, answer: IngredientAnswer) =
  ## Preserve the chest census or its specific failure.
  wire.dumpPresent(answer)

proc dumpHook(wire: var string, chest: ChestDestination) =
  ## Chest titles describe the actual adjacent signs.
  wire.dumpPresent(chest)

proc dumpHook(wire: var string, answer: DestinationAnswer) =
  ## Preserve the observed destinations and their original field omissions.
  wire.dumpPresent(answer)

proc worldReplyWire*(reply: WorldReply): string =
  ## Keep older checkpoint readers compatible with the established results field.
  case reply.kind
  of wrLegacy: reply.legacy
  of wrPath: toJson(reply.path)
  of wrInventory: toJson(reply.inventory)
  of wrIngredients: toJson(reply.ingredients)
  of wrDestinations: toJson(reply.destinations)
  of wrBlock: toJson(reply.blockAnswer)
  of wrCraft: toJson(reply.craft)
  of wrRecipe: toJson(reply.recipe)
