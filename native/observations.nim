## Dispatch typed read-only observations to Minecraft and encode their replies.

import
  std/[json, options, strutils],
  jsony,
  chattools,
  observations/[actor_status, arguments, entities, loaded_chests, outcomes, queries, recipes]

export actor_status, queries

type
  ObservationKind = enum
    obStock, obRecipe, obLivestock, obSelf

  Observation* = ref object
    request*: ToolRequest
    queries*: seq[ObservationQuery]
    cursor*, waiting*: int
    case kind: ObservationKind
    of obStock:
      itemValidation*: bool
      stock: LoadedChestRead
    of obRecipe:
      includeLayout: bool
      recipe: RecipeRead
    of obLivestock: livestock: LivestockRead
    of obSelf: self: ActorStatus

proc selectItem(name: string): ObservationQuery =
  ## Build an item-targeted observation query.
  ObservationQuery(kind: oqItem, item: InspectItem(item: name))

proc storageItem(arguments: StorageReadArguments): string =
  ## Normalize ordinary spellings while validating Minecraft item IDs.
  let item = Option[string](arguments.item)
  if item.isNone:
    return ""
  result = item.get().strip().toLowerAscii().replace(" ", "_")
  result.removePrefix("minecraft:")
  case result
  of "sugarcane": result = "sugar_cane"
  of "pickaxe": result = "pickaxes"
  of "seed": result = "seeds"
  of "log": result = "logs"
  of "plank": result = "planks"
  of "axe": result = "axes"
  of "shovel": result = "shovels"
  of "sword": result = "swords"
  of "sticks": result = "stick"
  of "torches": result = "torch"
  of "iron_ingots": result = "iron_ingot"
  of "gold_ingots": result = "gold_ingot"
  of "diamonds": result = "diamond"
  of "lapis": result = "lapis_lazuli"
  of "books": result = "book"
  of "bookshelves": result = "bookshelf"
  of "sugar_canes": result = "sugar_cane"
  else: discard
  if result.len > 128 or (result.len > 0 and not result.allCharsInSet({'a'..'z', '0'..'9', '_'})):
    raise newException(ValueError, "item must be an exact Minecraft item identifier")

proc beginObservation*(request: ToolRequest, memory: JsonNode, snapshot: ActorSnapshot, tick: int64): Observation =
  ## Plan a read using the current snapshot and ordinary Minecraft queries.
  case request.read.kind
  of readStockTool:
    let item = storageItem(request.read.stock)
    let validate = item notin ["", "pickaxes", "seeds", "logs", "planks", "wood", "fuel", "axes", "shovels", "swords"]
    result = Observation(kind: obStock, request: request, stock: LoadedChestRead(item: item),
      itemValidation: validate, queries: @[selectItem(item)])
    if validate: result.queries.add selectItem(item)
  of readRecipeTool:
    let arguments = request.read.recipe
    let named = Option[string](arguments.item)
    if named.isNone: raise newException(ValueError, "recipe lookup requires an exact item string")
    var item = named.get()
    item.removePrefix("minecraft:")
    if item.len notin 1..128 or not item.allCharsInSet({'a'..'z', '0'..'9', '_'}):
      raise newException(ValueError, "item must be an exact vanilla Minecraft item identifier")
    result = Observation(kind: obRecipe, request: request, queries: @[selectItem(item)],
      includeLayout: Option[bool](arguments.include_layout).get(true))
  of readLivestockTool:
    let query = ObservationQuery(kind: oqLivestock, nearby: request.read.entities.scope.get("") == "nearby")
    result = Observation(kind: obLivestock, request: request, queries: @[query])
  of readSelfTool:
    result = Observation(kind: obSelf, request: request,
      self: actorStatus(memory, snapshot, request.folk, request.recipient, tick))

proc queryKind*(observation: Observation): string =
  ## Name the server query kind for this read.
  case observation.kind
  of obStock: "inspectLoadedChests"
  of obRecipe: "recipe"
  of obLivestock: "visibleLivestock"
  of obSelf: ""

proc queryKind*(observation: Observation, index: int): string =
  ## Validate exact item IDs via the recipe registry after counting loaded chests.
  if observation.kind == obStock and index > 0: "recipe"
  else: observation.queryKind()

proc recordAnswer*(observation: Observation, index: int, encoded: string) =
  ## Decode the Minecraft reply into its typed observation slot.
  case observation.kind
  of obStock:
    if index == 0: observation.stock.inventories = fromJson(encoded, LoadedChestSnapshot)
    else: observation.stock.registry = fromJson(encoded, ItemRegistrySnapshot)
  of obRecipe: observation.recipe = decodeRecipeRead(encoded)
  of obLivestock: observation.livestock = fromJson(encoded, LivestockRead)
  of obSelf: discard

proc recordInvalidAnswer*(observation: Observation, index: int) =
  ## Record an unavailable reply without fabricating empty stock.
  case observation.kind
  of obStock:
    if index == 0: observation.stock.inventories = LoadedChestSnapshot()
    else: observation.stock.registry = ItemRegistrySnapshot()
  of obRecipe: observation.recipe = RecipeRead()
  of obLivestock: observation.livestock = LivestockRead()
  of obSelf: discard

proc observationFailureWire*(detail: string): string =
  ## Serialize a failed observation consistently.
  toJson(failedRead(detail))

proc completeObservation*(observation: Observation, tick: int64): ReadOutcome =
  ## Produce the final typed observation outcome.
  case observation.kind
  of obStock:
    ReadOutcome(kind: readStock, stock: loadedStockAnswer(observation.stock, observation.itemValidation, tick))
  of obRecipe:
    ReadOutcome(kind: readRecipe, recipe: recipeAnswer(observation.recipe, observation.includeLayout, tick))
  of obLivestock:
    let livestock = livestockAnswer(observation.livestock, tick)
    let args = observation.request.read.entities
    if observation.request.id > 0 and not Option[bool](args.include_details).get(false):
      ReadOutcome(kind: readEntitySight, sight: sightAnswer(livestock, not observation.queries[0].nearby))
    else: ReadOutcome(kind: readLivestock, livestock: livestock)
  of obSelf:
    ReadOutcome(kind: readSelf, self: actorStatusAnswer(observation.self, tick))

proc finishObservation*(observation: Observation, tick: int64): string =
  ## Serialize the completed observation at the developer boundary.
  toJson(completeObservation(observation, tick))
