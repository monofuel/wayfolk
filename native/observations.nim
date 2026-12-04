## Dispatch typed read-only observations to Minecraft and encode their replies.

import
  std/[json, options, strutils],
  jsony,
  chattools,
  observations/[actor_status, arguments, farms, loaded_chests, outcomes, queries, recipes, settlement, villagers]

export actor_status, queries

type
  ObservationKind = enum
    obStock, obFarm, obRecipe, obVillagers, obSelf, obSettlement

  Observation* = ref object
    request*: ToolRequest
    queries*: seq[ObservationQuery]
    cursor*, waiting*: int
    case kind: ObservationKind
    of obStock:
      itemValidation*: bool
      stock: LoadedChestRead
    of obFarm: farm: FarmRead
    of obRecipe:
      includeLayout: bool
      recipe: RecipeRead
    of obVillagers: villagers: VillagerRead
    of obSelf: self: ActorStatus
    of obSettlement: settlement: SettlementRead

proc selectItem(name: string): ObservationQuery =
  ## Use the same item field in the inventory and recipe adapters.
  ObservationQuery(kind: oqItem, item: InspectItem(item: name))

proc storageItem(arguments: StorageReadArguments): string =
  ## Normalize ordinary spellings while checking Minecraft item IDs exactly.
  let item = Option[string](arguments.item)
  if item.isNone:
    raise newException(ValueError, "storage requires an exact item string")
  result = item.get().strip().toLowerAscii().replace(" ", "_")
  result.removePrefix("minecraft:")
  case result
  of "sugarcane": result = "sugar_cane"
  of "pickaxe": result = "pickaxes"
  of "seed": result = "seeds"
  else: discard
  if result.len > 128 or not result.allCharsInSet({'a'..'z','0'..'9','_'}):
    raise newException(ValueError, "item must be an exact Minecraft item identifier")

proc beginObservation*(request: ToolRequest, memory: JsonNode, snapshot: ActorSnapshot, tick: int64): Observation =
  ## Plan a read using the current snapshot and, where relevant, remembered sites.
  case request.name
  of "inspect_storage", "inspect_shared_storage", ChestReadTool:
    let item = storageItem(fromJson(request.arguments, StorageReadArguments))
    let validate = item notin ["", "pickaxes", "seeds"]
    result = Observation(kind: obStock, request: request, stock: LoadedChestRead(item: item),
      itemValidation: validate, queries: @[selectItem(item)])
    if validate: result.queries.add selectItem(item)
  of "lookup_recipe":
    let arguments = fromJson(request.arguments, RecipeReadArguments)
    let named = Option[string](arguments.item)
    if named.isNone: raise newException(ValueError, "recipe lookup requires an exact item string")
    var item = named.get()
    item.removePrefix("minecraft:")
    if item.len notin 1..128 or not item.allCharsInSet({'a'..'z','0'..'9','_'}):
      raise newException(ValueError, "item must be an exact vanilla Minecraft item identifier")
    result = Observation(kind: obRecipe, request: request, queries: @[selectItem(item)],
      includeLayout: Option[bool](arguments.include_layout).get(true))
  of "inspect_farm":
    discard fromJson(request.arguments, NoReadArguments)
    let farm = farmRead(fromJson($memory, FarmMemory))
    result = Observation(kind: obFarm, request: request, farm: farm)
    for p in farm.positions:
      result.queries.add ObservationQuery(kind: oqBlock, cell: p)
  of "inspect_villagers":
    discard fromJson(request.arguments, NoReadArguments)
    result = Observation(kind: obVillagers, request: request, queries: @[ObservationQuery(kind: oqVillagers)])
  of "inspect_self":
    discard fromJson(request.arguments, NoReadArguments)
    result = Observation(kind: obSelf, request: request,
      self: actorStatus(memory, snapshot, request.folk, request.recipient, tick))
  of "inspect_settlement":
    discard fromJson(request.arguments, NoReadArguments)
    result = Observation(kind: obSettlement, request: request, settlement: settlementRead(memory, request.recipient))
  else:
    raise newException(ValueError, "unknown read tool")

proc queryKind*(observation: Observation): string =
  ## Name the server adapter for this read.
  case observation.kind
  of obStock: "inspectLoadedChests"
  of obFarm: "inspect"
  of obRecipe: "recipe"
  of obVillagers: "villagers"
  of obSelf, obSettlement: ""

proc queryKind*(observation: Observation, index: int): string =
  ## Use the game registry to validate the exact item, after counting loaded stock.
  if observation.kind == obStock and index > 0: "recipe"
  else: observation.queryKind()

proc recordAnswer*(observation: Observation, index: int, encoded: string) =
  ## Decode the reply directly into its read type at the Minecraft boundary.
  case observation.kind
  of obStock:
    if index == 0: observation.stock.inventories = fromJson(encoded, LoadedChestSnapshot)
    else: observation.stock.registry = fromJson(encoded, ItemRegistrySnapshot)
  of obFarm: observation.farm.answers[index] = fromJson(encoded, CropBlock)
  of obRecipe: observation.recipe = decodeRecipeRead(encoded)
  of obVillagers: observation.villagers = fromJson(encoded, VillagerRead)
  of obSelf, obSettlement: discard

proc recordInvalidAnswer*(observation: Observation, index: int) =
  ## Keep a malformed host reply unavailable instead of treating it as observed empty data.
  case observation.kind
  of obStock:
    if index == 0: observation.stock.inventories = LoadedChestSnapshot()
    else: observation.stock.registry = ItemRegistrySnapshot()
  of obFarm: observation.farm.answers[index] = CropBlock()
  of obRecipe: observation.recipe = RecipeRead()
  of obVillagers: observation.villagers = VillagerRead()
  of obSelf, obSettlement: discard

proc observationFailureWire*(detail: string): string =
  ## Encode a failed observation consistently for conversations and developer tools.
  toJson(failedRead(detail))

proc completeObservation*(observation: Observation, tick: int64): ReadOutcome =
  ## Capture the completed game answer as the type selected by the original tool.
  case observation.kind
  of obStock:
    ReadOutcome(kind: readStock, stock: loadedStockAnswer(observation.stock, observation.itemValidation, tick))
  of obFarm: ReadOutcome(kind: readFarm, farm: farmAnswer(observation.farm, tick))
  of obRecipe:
    ReadOutcome(kind: readRecipe, recipe: recipeAnswer(observation.recipe, observation.includeLayout, tick))
  of obVillagers: ReadOutcome(kind: readVillagers, villagers: villagerAnswer(observation.villagers, tick))
  of obSelf: ReadOutcome(kind: readSelf, self: actorStatusAnswer(observation.self, tick))
  of obSettlement: ReadOutcome(kind: readSettlement, settlement: settlementAnswer(observation.settlement, tick))

proc finishObservation*(observation: Observation, tick: int64): string =
  ## Serialize the completed observation at the developer boundary.
  toJson(completeObservation(observation, tick))
