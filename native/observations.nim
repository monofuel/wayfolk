## Dispatch typed read-only observations to Minecraft and encode their replies.

import
  std/[json, math, options, strutils, tables],
  jsony,
  chattools,
  bot/types,
  observations/[actor_status, arguments, block_map, entities, loaded_chests, outcomes, queries, recipes]

export actor_status, queries

type
  ObservationKind = enum
    obStock, obRecipe, obLivestock, obFarm, obSelf, obBlockMap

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
    of obFarm: farm: CropRead
    of obSelf: self: ActorStatus
    of obBlockMap:
      mapArgs: BlockMapArguments
      mapBot: BlockPos
      mapRegionOk: bool
      mapRegionError: string
      mapBlocks: Table[BlockPos, string]
      mapPlots: seq[BaseHull]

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

proc beginObservation*(request: ToolRequest, memory: JsonNode, snapshot: ActorSnapshot, tick: int64,
    plots: seq[BaseHull] = @[]): Observation =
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
  of readFarmTool:
    result = Observation(kind: obFarm, request: request)
    if snapshot.bed.isSome:
      let c = snapshot.bed.get
      for x in c.x-4..c.x+4:
        for z in c.z-4..c.z+4:
          if x != c.x or z != c.z:
            result.queries.add ObservationQuery(kind: oqBlock, cell: BlockPosition(x:x,y:c.y,z:z))
  of readSelfTool:
    result = Observation(kind: obSelf, request: request,
      self: actorStatus(memory, snapshot, request.folk, request.recipient, tick))
  of readBlockMapTool:
    if snapshot.position.isNone or snapshot.position.get().x.isNone or
        snapshot.position.get().y.isNone or snapshot.position.get().z.isNone:
      raise newException(ValueError, "block maps require the actor's current position")
    let p = snapshot.position.get()
    let bot: BlockPos = (floor(p.x.get()).int, floor(p.y.get()).int, floor(p.z.get()).int)
    let bounds = resolveBlockMapBounds(request.read.blocks, bot)
    result = Observation(
      kind: obBlockMap,
      request: request,
      queries: @[ObservationQuery(kind: oqRegion, region: RegionBounds(
        x1: bounds.xMin, y1: bounds.yMin, z1: bounds.zMin,
        x2: bounds.xMax, y2: bounds.yMax, z2: bounds.zMax
      ))],
      mapArgs: request.read.blocks,
      mapBot: bot,
      mapPlots: plots
    )

proc queryKind*(observation: Observation): string =
  ## Name the server query kind for this read.
  case observation.kind
  of obStock: "inspectLoadedChests"
  of obRecipe: "recipe"
  of obLivestock: "visibleLivestock"
  of obFarm: "inspect"
  of obSelf: ""
  of obBlockMap: "region"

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
  of obFarm:
    let cell = parseJson(encoded)
    if not cell{"ok"}.getBool: return
    case cell{"block"}.getStr
    of "wheat", "carrots", "potatoes", "beetroots":
      let age = cell{"age"}.getInt(-1)
      let limit = cell{"maxAge"}.getInt
      if limit <= 0 or age notin 0..limit: return
      if age == limit: inc observation.farm.mature
      else: inc observation.farm.growing
    of "": return
    else: inc observation.farm.other
  of obSelf: discard
  of obBlockMap:
    let parsed = parseRegionBlocks(encoded)
    observation.mapRegionOk = parsed.ok
    observation.mapRegionError = parsed.error
    observation.mapBlocks = parsed.blocks

proc recordInvalidAnswer*(observation: Observation, index: int) =
  ## Record an unavailable reply without fabricating empty stock.
  case observation.kind
  of obStock:
    if index == 0: observation.stock.inventories = LoadedChestSnapshot()
    else: observation.stock.registry = ItemRegistrySnapshot()
  of obRecipe: observation.recipe = RecipeRead()
  of obLivestock: observation.livestock = LivestockRead()
  of obFarm: discard
  of obSelf: discard
  of obBlockMap:
    observation.mapRegionOk = false
    observation.mapRegionError = "region observation unavailable"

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
  of obFarm:
    var bed = observation.farm
    if bed.mature + bed.growing + bed.other != 80 or bed.other == 80:
      return failedRead("No verified current crop count for the surveyed bed.")
    bed.ok = true
    bed.observed_at_tick = tick
    ReadOutcome(kind: readFarm, farm: bed)
  of obSelf:
    ReadOutcome(kind: readSelf, self: actorStatusAnswer(observation.self, tick))
  of obBlockMap:
    if not observation.mapRegionOk:
      let detail = if observation.mapRegionError.len > 0: observation.mapRegionError
        else: "requested block cube is unavailable or extends into unloaded chunks"
      return failedRead(detail)
    let blocks = observation.mapBlocks
    let plots = observation.mapPlots
    ReadOutcome(kind: readBlockMap, blocks: renderBlockMap(
      observation.mapArgs, observation.mapBot, tick,
      proc(pos: BlockPos): string = blocks.getOrDefault(pos, "air"), plots
    ))

proc finishObservation*(observation: Observation, tick: int64): string =
  ## Serialize the completed observation at the developer boundary.
  toJson(completeObservation(observation, tick))
