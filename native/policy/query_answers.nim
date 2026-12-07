## Known host observations carried to the Lua action adapter.

import
  std/[options, strutils, tables],
  jsony,
  ../wire_fields,
  ../observations/[entities, recipes, villagers, wheat_read],
  ../terrain_skills/pickup,
  ./[block_answers, spatial_wire]

export spatial_wire

type
  WorldReplyKind* = enum
    wrLegacy, wrPath, wrInventory, wrIngredients, wrDestinations, wrBlock, wrCraft, wrRecipe,
    wrSurvival, wrLivestock, wrVillagers, wrOffers, wrTrade, wrHeldUse, wrAttack, wrName, wrBlockScan, wrWheatPlot,
    wrPickupDrops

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
    of wrSurvival: survival*: SurvivalRead
    of wrLivestock: livestock*: LivestockRead
    of wrVillagers: villagers*: VillagerRead
    of wrOffers: offers*: MerchantOffers
    of wrTrade: trade*: TradeReceipt
    of wrHeldUse: heldUse*: HeldUse
    of wrAttack: attack*: AttackRead
    of wrName: name*: NameRead
    of wrBlockScan: scan*: BlockScan
    of wrWheatPlot: wheat*: WheatPlotRead
    of wrPickupDrops: pickup*: PickupAnswer

proc answerKind*(query: string): WorldReplyKind =
  ## Identify observations with fixed server and client reply fields.
  case query
  of "path": wrPath
  of "inventory": wrInventory
  of "pickupDrops": wrPickupDrops
  of "craftIngredients": wrIngredients
  of "chestDestinations": wrDestinations
  of "wheatPlot": wrWheatPlot
  of "inspect", "interact": wrBlock
  of "craft": wrCraft
  of "recipe": wrRecipe
  of "survival": wrSurvival
  of "livestock": wrLivestock
  of "villagers": wrVillagers
  of "villagerOffers": wrOffers
  of "villagerTrade", "villagerTradeResolve": wrTrade
  of "useHeld": wrHeldUse
  of "attackEntity": wrAttack
  of "chooseName": wrName
  of "findBlocks", "region": wrBlockScan
  else: wrLegacy

proc decodeWorldReply*(encoded: string, expected = wrLegacy): WorldReply =
  ## Decode an observed reply by its original query, preserving legacy sentinels.
  if expected == wrBlockScan:
    return WorldReply(kind: wrBlockScan, scan: readBlockScan(encoded))
  if not encoded.startsWith("{"): return WorldReply(kind: wrLegacy, legacy: encoded)
  case expected
  of wrLegacy: WorldReply(kind: wrLegacy, legacy: encoded)
  of wrBlockScan: raiseAssert "block scans are decoded above"
  of wrPath: WorldReply(kind: wrPath, path: fromJson(encoded, PathAnswer))
  of wrInventory: WorldReply(kind: wrInventory, inventory: fromJson(encoded, InventoryAnswer))
  of wrPickupDrops: WorldReply(kind: wrPickupDrops, pickup: fromJson(encoded, PickupAnswer))
  of wrIngredients: WorldReply(kind: wrIngredients, ingredients: fromJson(encoded, IngredientAnswer))
  of wrDestinations: WorldReply(kind: wrDestinations, destinations: fromJson(encoded, DestinationAnswer))
  of wrWheatPlot: WorldReply(kind: wrWheatPlot, wheat: fromJson(encoded, WheatPlotRead))
  of wrBlock: WorldReply(kind: wrBlock, blockAnswer: fromJson(encoded, BlockAnswer))
  of wrCraft: WorldReply(kind: wrCraft, craft: fromJson(encoded, CraftAnswer))
  of wrRecipe: WorldReply(kind: wrRecipe, recipe: decodeRecipeRead(encoded))
  of wrSurvival: WorldReply(kind: wrSurvival, survival: fromJson(encoded, SurvivalRead))
  of wrLivestock: WorldReply(kind: wrLivestock, livestock: fromJson(encoded, LivestockRead))
  of wrVillagers: WorldReply(kind: wrVillagers, villagers: fromJson(encoded, VillagerRead))
  of wrOffers: WorldReply(kind: wrOffers, offers: fromJson(encoded, MerchantOffers))
  of wrTrade: WorldReply(kind: wrTrade, trade: fromJson(encoded, TradeReceipt))
  of wrHeldUse: WorldReply(kind: wrHeldUse, heldUse: fromJson(encoded, HeldUse))
  of wrAttack: WorldReply(kind: wrAttack, attack: fromJson(encoded, AttackRead))
  of wrName: WorldReply(kind: wrName, name: fromJson(encoded, NameRead))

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
  of wrPickupDrops: toJson(reply.pickup)
  of wrIngredients: toJson(reply.ingredients)
  of wrDestinations: toJson(reply.destinations)
  of wrWheatPlot: toJson(reply.wheat)
  of wrBlock: toJson(reply.blockAnswer)
  of wrCraft: toJson(reply.craft)
  of wrRecipe: toJson(reply.recipe)
  of wrSurvival: toJson(reply.survival)
  of wrLivestock: toJson(reply.livestock)
  of wrVillagers: villagerQueryWire(reply.villagers)
  of wrOffers: toJson(reply.offers)
  of wrTrade: toJson(reply.trade)
  of wrHeldUse: toJson(reply.heldUse)
  of wrAttack: toJson(reply.attack)
  of wrName: toJson(reply.name)
  of wrBlockScan: blockScanWire(reply.scan)
