## Dispatch typed read-only observations to Minecraft and encode their replies.

import
  std/[json, options, strutils],
  jsony,
  chattools,
  observations/[actor_status, arguments, entities, farms, loaded_chests, outcomes, queries, recipes, settlement, villagers]

export actor_status, queries

type
  ObservationKind = enum
    obStock, obFarm, obRecipe, obVillagers, obLivestock, obSelf, obSettlement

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
    of obLivestock: livestock: LivestockRead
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
  case request.read.kind
  of readStockTool:
    let item = storageItem(request.read.stock)
    let validate = item notin ["", "pickaxes", "seeds"]
    result = Observation(kind: obStock, request: request, stock: LoadedChestRead(item: item),
      itemValidation: validate, queries: @[selectItem(item)])
    if validate: result.queries.add selectItem(item)
  of readRecipeTool:
    let arguments = request.read.recipe
    let named = Option[string](arguments.item)
    if named.isNone: raise newException(ValueError, "recipe lookup requires an exact item string")
    var item = named.get()
    item.removePrefix("minecraft:")
    if item.len notin 1..128 or not item.allCharsInSet({'a'..'z','0'..'9','_'}):
      raise newException(ValueError, "item must be an exact vanilla Minecraft item identifier")
    result = Observation(kind: obRecipe, request: request, queries: @[selectItem(item)],
      includeLayout: Option[bool](arguments.include_layout).get(true))
  of readFarmTool:
    let farm = farmRead(fromJson($memory, FarmMemory))
    result = Observation(kind: obFarm, request: request, farm: farm)
    for p in farm.positions:
      result.queries.add ObservationQuery(kind: oqBlock, cell: p)
  of readVillagersTool:
    let query = ObservationQuery(kind: oqVillagers, nearby: request.read.entities.scope.get("") == "nearby")
    result = Observation(kind: obVillagers, request: request, queries: @[query])
  of readLivestockTool:
    let query = ObservationQuery(kind: oqLivestock, nearby: request.read.entities.scope.get("") == "nearby")
    result = Observation(kind: obLivestock, request: request, queries: @[query])
  of readSelfTool:
    result = Observation(kind: obSelf, request: request,
      self: actorStatus(memory, snapshot, request.folk, request.recipient, tick))
  of readSettlementTool:
    result = Observation(kind: obSettlement, request: request, settlement: settlementRead(memory, request.recipient))

proc queryKind*(observation: Observation): string =
  ## Name the server adapter for this read.
  case observation.kind
  of obStock: "inspectLoadedChests"
  of obFarm: "inspect"
  of obRecipe: "recipe"
  of obVillagers: "villagers"
  of obLivestock: "visibleLivestock"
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
  of obLivestock: observation.livestock = fromJson(encoded, LivestockRead)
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
  of obLivestock: observation.livestock = LivestockRead()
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
  of obVillagers:
    let villagers = villagerAnswer(observation.villagers, tick)
    let args = observation.request.read.entities
    if observation.request.id > 0 and not Option[bool](args.include_details).get(false):
      ReadOutcome(kind: readEntitySight, sight: sightAnswer(villagers, not observation.queries[0].nearby))
    else: ReadOutcome(kind: readVillagers, villagers: villagers)
  of obLivestock:
    let livestock = livestockAnswer(observation.livestock, tick)
    let args = observation.request.read.entities
    if observation.request.id > 0 and not Option[bool](args.include_details).get(false):
      ReadOutcome(kind: readEntitySight, sight: sightAnswer(livestock, not observation.queries[0].nearby))
    else: ReadOutcome(kind: readLivestock, livestock: livestock)
  of obSelf: ReadOutcome(kind: readSelf, self: actorStatusAnswer(observation.self, tick))
  of obSettlement: ReadOutcome(kind: readSettlement, settlement: settlementAnswer(observation.settlement, tick))

proc finishObservation*(observation: Observation, tick: int64): string =
  ## Serialize the completed observation at the developer boundary.
  toJson(completeObservation(observation, tick))
