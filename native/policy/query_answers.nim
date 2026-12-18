## Decoded host observations returned to Lua policies.

import
  std/[options, strutils, tables],
  jsony,
  ../wire_fields,
  ../observations/[entities, recipes],
  ./[block_answers, spatial_wire]

export spatial_wire

type
  WorldReplyKind* = enum
    wrLegacy, wrPath, wrInventory, wrIngredients, wrDestinations, wrBlock, wrCraft, wrRecipe,
    wrSurvival, wrLivestock, wrHeldUse, wrAttack, wrName, wrBlockScan

  PathNode = object
    surface: Option[string]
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
    of wrSurvival: survival*: SurvivalRead
    of wrLivestock: livestock*: LivestockRead
    of wrHeldUse: heldUse*: HeldUse
    of wrAttack: attack*: AttackRead
    of wrName: name*: NameRead
    of wrBlockScan: scan*: BlockScan

proc answerKind*(query: string): WorldReplyKind =
  ## Map host query kind names to typed world reply variants.
  case query
  of "path": wrPath
  of "inventory": wrInventory
  of "craftIngredients": wrIngredients
  of "chestDestinations": wrDestinations
  of "inspect", "interact": wrBlock
  of "craft": wrCraft
  of "recipe": wrRecipe
  of "survival": wrSurvival
  of "livestock": wrLivestock
  of "useHeld": wrHeldUse
  of "attackEntity": wrAttack
  of "chooseName": wrName
  of "findBlocks", "region", "blockLightRegion": wrBlockScan
  else: wrLegacy

proc decodeWorldReply*(encoded: string, expected = wrLegacy): WorldReply =
  ## Decode a host reply according to its originating query kind.
  if expected == wrBlockScan:
    return WorldReply(kind: wrBlockScan, scan: readBlockScan(encoded))
  if not encoded.startsWith("{"): return WorldReply(kind: wrLegacy, legacy: encoded)
  case expected
  of wrLegacy: WorldReply(kind: wrLegacy, legacy: encoded)
  of wrBlockScan: raiseAssert "block scans are decoded above"
  of wrPath: WorldReply(kind: wrPath, path: fromJson(encoded, PathAnswer))
  of wrInventory: WorldReply(kind: wrInventory, inventory: fromJson(encoded, InventoryAnswer))
  of wrIngredients: WorldReply(kind: wrIngredients, ingredients: fromJson(encoded, IngredientAnswer))
  of wrDestinations: WorldReply(kind: wrDestinations, destinations: fromJson(encoded, DestinationAnswer))
  of wrBlock: WorldReply(kind: wrBlock, blockAnswer: fromJson(encoded, BlockAnswer))
  of wrCraft: WorldReply(kind: wrCraft, craft: fromJson(encoded, CraftAnswer))
  of wrRecipe: WorldReply(kind: wrRecipe, recipe: decodeRecipeRead(encoded))
  of wrSurvival: WorldReply(kind: wrSurvival, survival: fromJson(encoded, SurvivalRead))
  of wrLivestock: WorldReply(kind: wrLivestock, livestock: fromJson(encoded, LivestockRead))
  of wrHeldUse: WorldReply(kind: wrHeldUse, heldUse: fromJson(encoded, HeldUse))
  of wrAttack: WorldReply(kind: wrAttack, attack: fromJson(encoded, AttackRead))
  of wrName: WorldReply(kind: wrName, name: fromJson(encoded, NameRead))

proc dumpHook(wire: var string, node: PathNode) =
  ## Omit absent path node metadata.
  wire.dumpPresent(node)

proc dumpHook(wire: var string, answer: PathAnswer) =
  ## Emit path answer fields cleanly.
  wire.dumpPresent(answer)

proc dumpHook(wire: var string, answer: InventoryAnswer) =
  ## Emit inventory query fields cleanly.
  wire.dumpPresent(answer)

proc dumpHook(wire: var string, chest: IngredientInventory) =
  ## Emit chest ingredient snapshot.
  wire.dumpPresent(chest)

proc dumpHook(wire: var string, answer: IngredientAnswer) =
  ## Emit chest ingredient list.
  wire.dumpPresent(answer)

proc dumpHook(wire: var string, chest: ChestDestination) =
  ## Emit chest destination entry.
  wire.dumpPresent(chest)

proc dumpHook(wire: var string, answer: DestinationAnswer) =
  ## Emit chest destination list.
  wire.dumpPresent(answer)

proc worldReplyWire*(reply: WorldReply): string =
  ## Re-serialize a world reply for checkpoint persistence.
  case reply.kind
  of wrLegacy: reply.legacy
  of wrPath: toJson(reply.path)
  of wrInventory: toJson(reply.inventory)
  of wrIngredients: toJson(reply.ingredients)
  of wrDestinations: toJson(reply.destinations)
  of wrBlock: toJson(reply.blockAnswer)
  of wrCraft: toJson(reply.craft)
  of wrRecipe: toJson(reply.recipe)
  of wrSurvival: toJson(reply.survival)
  of wrLivestock: toJson(reply.livestock)
  of wrHeldUse: toJson(reply.heldUse)
  of wrAttack: toJson(reply.attack)
  of wrName: toJson(reply.name)
  of wrBlockScan: blockScanWire(reply.scan)
