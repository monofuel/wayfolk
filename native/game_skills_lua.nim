## Adapt Minecraft observations from Lua tables to shared Nim skill decisions.

import
  std/[options, sets, tables],
  craft_outcomes, crafting_skills, food_storage, furnace_skills, lua_fields, lua53, lua_values, placement_skills, request_schedule,
  storage_skills, structure_skills, terrain_skills, tool_skills, tree_skills, wood_goals, work_requests,
  crafting_skills/[chain_planner, lua_wire], farm_skills/[lua_cane, lua_wheat], food_storage/[lua_controls, lua_guards],
  furnace_skills/lua_batch, mining_skills/[lua_approaches, lua_receipts, lua_tools, tools],
  navigation/[passage_lua, recorded_route_lua], pasture_skills/lua_plan, pilot_goal/lua_runtime, structure_skills/lua_building,
  observations/queries, storage_skills/[bulk_transfer, drop_off, lua_chest_places, lua_expansion, lua_supply, physical_chests],
  storage_skills/lua_labels,
  structure_skills/lua_maintenance,
  survival_skills/[lua_supplies, lua_survival],
  terrain_skills/lua_box, trade_skills/lua_funds, tree_skills/[lua_crown, lua_ground, lua_planting, lua_scaffold, lua_search],
  upkeep/[lua_admission, lua_outcome]

proc numericId(L: PState, idx: cint): Option[float64] =
  ## Read the request identity using the Lua memory number representation.
  if L.getfield(idx, "id") == TNUMBER: result = some(L.toNumber(-1))
  L.pop()

proc schedule(L: PState, index: cint): RequestSchedule =
  ## Read only the saved fields that determine a request's readiness.
  result = RequestSchedule(id: L.numericId(index), kind: L.textField(index, "kind"),
    status: L.textField(index, "status"), retryAt: L.numberField(index, "retryAt"))
  if L.getfield(index, "consolidation") == TTABLE:
    result.carriesFoodBatch = L.getfield(-1, "batch") == TTABLE
    L.pop()
  L.pop()

proc foodTransferOwner(L: PState, transfer: cint): Option[float64] =
  ## Find the request owning a pending exact food transfer.
  if L.kind(transfer) != TTABLE or L.textField(transfer, "handler") != "food_consolidation": return
  if L.getfield(transfer, "payload") == TTABLE:
    result = L.numericId(-1)
  L.pop()

proc luaRequestActive(L: PState): cint {.cdecl.} =
  ## Classify saved request states consistently across admission and cancellation.
  L.pushbool(requestActive(L.toString(1)))
  1

proc luaRecoveringFood(L: PState): cint {.cdecl.} =
  ## Identify the parked request that owns food currently in transit.
  L.pushbool(L.schedule(1).recoveringFood(L.foodTransferOwner(2)))
  1

proc luaReadyRequest(L: PState): cint {.cdecl.} =
  ## Return the original request row selected by the native scheduler.
  var requests: seq[RequestSchedule]
  var index = 1
  while L.geti(1, index) == TTABLE:
    requests.add L.schedule(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  let selected = readyRequestIndex(requests, L.foodTransferOwner(2), L.toNumber(3))
  if selected.isSome: discard L.geti(1, selected.get() + 1)
  else: L.pushnil()
  1

proc luaRestoreRequestRetry(L: PState): cint {.cdecl.} =
  ## Read the retry-only fields without rewriting the accepted request payload.
  proc optionalNumber(field: cstring): Option[float64] =
    if L.getfield(1, field) == TNUMBER: result = some(L.toNumber(-1))
    L.pop()
  let saved = RetryCheckpoint(retryAt: L.numberField(1, "retryAt"),
    blockedAt: optionalNumber("blockedAt"), retryClock: optionalNumber("retryClock"),
    retryClockTick: optionalNumber("retryClockTick"))
  let wallTime = if L.kind(3) == TNUMBER: some(L.toNumber(3)) else: none(float64)
  L.pushRecord(restoreRetry(saved, L.toNumber(2), wallTime))
  1

proc luaTreeRoots(L: PState): cint {.cdecl.} =
  ## Identify the tree footprint using the adjacent blocks supplied by the actor.
  let base = TreeCell(x: L.toInt(1).int, y: L.toInt(2).int, z: L.toInt(3).int)
  var neighbours: array[8, string]
  for i in 0..<neighbours.len:
    if L.geti(5, i + 1) == TSTRING: neighbours[i] = L.toString(-1)
    L.pop()
  let tree = trunkFootprint(base, L.toString(4), neighbours)
  if tree.cells.len == 0:
    L.pushnil()
    L.pushstring(tree.reason)
    return 2
  L.createtable(tree.cells.len.cint, 0)
  for i, cell in tree.cells:
    L.pushCell(cell)
    L.seti(-2, i + 1)
  1

proc luaTreeNearRoots(L: PState): cint {.cdecl.} =
  ## Test whether coordinates are near the selected tree.
  L.pushbool(nearRoots(L.readCrown(1), L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc luaTreeRay(L: PState): cint {.cdecl.} =
  ## Classify the actual ray hit before Lua starts an action.
  let hit = TreeHit(cell: L.cellAt(3), blockName: L.textField(3, "block"))
  L.pushinteger(classifyTreeRay(L.readCrown(1), L.toString(2), hit).ord)
  1

proc luaTreeLift(L: PState): cint {.cdecl.} =
  ## Calculate the minimum lift that lets the actor reach its selected log.
  let
    x = L.intField(1, "x").get
    z = L.intField(1, "z").get
    lift = treeLift(x, L.toInt(3).int, z, L.numberField(2, "x"), L.numberField(2, "y"),
      L.numberField(2, "z"), L.toNumber(5), L.toNumber(6), L.toInt(4).int)
  if lift.isSome: L.pushinteger(lift.get) else: L.pushnil()
  1

proc pushStand(L: PState, stand: TreeStand) =
  ## Return a compatible standing cell, preserving Minecraft's integral Y coordinate.
  L.createtable(0, 4)
  L.pushnumber(stand.x)
  L.setfield(-2, "x")
  L.pushinteger(stand.y)
  L.setfield(-2, "y")
  L.pushnumber(stand.z)
  L.setfield(-2, "z")
  L.pushnumber(stand.score)
  L.setfield(-2, "score")

proc luaTreeStands(L: PState): cint {.cdecl.} =
  ## Return safe standing positions from the visible block survey.
  let feet = Feet(x: L.numberField(2, "x"), y: L.numberField(2, "y"), z: L.numberField(2, "z"))
  let candidates = treeStands(L.readBox(3, 4), L.readCrown(1), feet)
  L.createtable(candidates.len.cint, 0)
  for index, candidate in candidates:
    L.pushStand(candidate)
    L.seti(-2, index + 1)
  1

proc luaPassableBody(L: PState): cint {.cdecl.} =
  ## Test the observed block name for ordinary movement.
  L.pushbool(passableBody(L.toString(1)))
  1

proc luaHazardous(L: PState): cint {.cdecl.} =
  ## Test whether the observed block is a survival hazard.
  L.pushbool(hazardous(L.toString(1)))
  1

proc luaClearBody(L: PState): cint {.cdecl.} =
  ## Test if a cell from a successful scan can contain a standing actor.
  L.pushbool(clearBody(L.toString(1)))
  1

proc luaClearSupport(L: PState): cint {.cdecl.} =
  ## Test whether a cell offers dry, stable support.
  L.pushbool(clearSupport(L.toString(1)))
  1

proc readConstraint(L: PState, idx: cint, visiting: var HashSet[pointer]): IngredientConstraint =
  ## Decode an observed fixed item, tag or set of alternative ingredients.
  let idx = L.absIndex(idx)
  if L.kind(idx) != TTABLE: return nil
  result = IngredientConstraint(item: L.textField(idx, "item"), tag: L.textField(idx, "tag"))
  if result.item != "" or result.tag != "": return
  let identity = L.toPointer(idx)
  if identity in visiting: raise newException(ValueError, "recipe constraints cannot contain cycles")
  visiting.incl identity
  defer: visiting.excl identity
  L.pushnil()
  while L.next(idx) != 0:
    result.alternatives.add L.readConstraint(-1, visiting)
    L.pop()

proc readSlot(L: PState, idx: cint): RecipeSlot =
  ## Decode one occupied recipe slot and its confirmed ingredient candidates.
  let idx = L.absIndex(idx)
  var visiting: HashSet[pointer]
  discard L.getfield(idx, "constraint")
  result.constraint = L.readConstraint(-1, visiting)
  L.pop()
  if L.getfield(idx, "candidates") == TTABLE:
    var names: seq[string]
    let list = L.absIndex(-1)
    L.pushnil()
    while L.next(list) != 0:
      if L.kind(-2) == TNUMBER and L.kind(-1) == TSTRING: names.add L.toString(-1)
      L.pop()
    result.candidates = some(names)
  L.pop()
  if L.getfield(idx, "remainders") == TTABLE:
    let remaining = L.absIndex(-1)
    L.pushnil()
    while L.next(remaining) != 0:
      result.remainders[L.toString(-2)] = L.toString(-1)
      L.pop()
  L.pop()

proc readRecipe(L: PState, idx: cint): CraftRecipe =
  ## Read the game recipe shape, allowing holes in its grid without losing occupied cells.
  result = CraftRecipe(id: L.textField(idx, "id"), kind: L.textField(idx, "type"),
    outputCount: L.intField(idx, "output_count").get(0),
    cookingTicks: L.intField(idx, "cooking_ticks").get(0),
    ingredientsComplete: L.boolField(idx, "ingredients_complete"),
    requiresTable: L.boolField(idx, "requires_crafting_table"))
  if L.getfield(idx, "slots") == TTABLE:
    let slots = L.absIndex(-1)
    L.pushnil()
    while L.next(slots) != 0:
      if L.kind(-1) == TTABLE: result.slots.add L.readSlot(-1)
      L.pop()
  L.pop()

proc luaCraftIngredients(L: PState): cint {.cdecl.} =
  ## Return a grouped read-only ingredient description for the current recipe.
  let grouped = ingredients(L.readRecipe(1), L.toBool(2))
  L.pushIngredients(grouped)
  1

proc luaTorchBatches(L: PState): cint {.cdecl.} =
  L.pushinteger(torchBatches(L.toInt(1).int, L.toInt(2).int))
  1

proc luaTorchFuelPlan(L: PState): cint {.cdecl.} =
  L.pushRecord(torchFuelPlan(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaItemLabel(L: PState): cint {.cdecl.} =
  ## Display a short Minecraft item ID in player chat.
  L.pushstring(itemLabel(L.toString(1)))
  1

proc luaQuantityLabel(L: PState): cint {.cdecl.} =
  ## Display the requested number of items without changing their IDs.
  L.pushstring(quantityLabel(L.toString(1), L.toInt(2).int))
  1

proc craftOutputProgress(L: PState, index: cint): CraftOutputProgress =
  ## Read confirmed transfers and blockers from the Lua request.
  result = CraftOutputProgress(item: L.textField(index, "item"),
    count: L.intField(index, "count").get(0), delivered: L.intField(index, "delivered").get(0),
    blocked: L.optionalTextField(index, "blocked"), unsupported: L.optionalTextField(index, "unsupported"),
    preparationBlocker: L.optionalTextField(index, "preparationBlocker"), notice: L.optionalTextField(index, "notice"))
  if L.getfield(index, "destination") == TTABLE:
    let point = L.absIndex(-1)
    result.destination = some(RequestTarget(x: RequestCoordinate(L.numberField(point, "x")),
      y: RequestCoordinate(L.numberField(point, "y")), z: RequestCoordinate(L.numberField(point, "z"))))
  L.pop()
  if L.getfield(index, "missing") == TTABLE:
    let list = L.absIndex(-1)
    var missing: seq[MissingIngredient]
    var slot = 1
    while L.geti(list, slot) == TTABLE:
      missing.add MissingIngredient(label: L.textField(-1, "label"), count: L.intField(-1, "count").get(0))
      L.pop()
      inc slot
    L.pop()
    result.missing = some(missing)
  L.pop()

proc luaCraftOutcome(L: PState): cint {.cdecl.} =
  ## Return the state and notice from the same observed output records.
  var outputs: seq[CraftOutputProgress]
  var index = 1
  while L.geti(1, index) == TTABLE:
    outputs.add L.craftOutputProgress(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  let outcome = craftOutcome(outputs, L.toString(2))
  L.pushstring(outcome.status)
  if outcome.blocker == "": L.pushnil() else: L.pushstring(outcome.blocker)
  L.pushstring(outcome.notice)
  3

proc luaSavedPickaxeOutput(L: PState): cint {.cdecl.} =
  ## Decode only the known fields of an already accepted legacy craft job.
  L.pushRecord(savedPickaxeOutput(L.intField(1, "count").get(0), L.intField(1, "delivered").get(0),
    L.intField(1, "craftTarget")))
  1

proc itemCounts(L: PState, idx: cint): Table[string, int] =
  ## Read observed only item counts from a Lua ledger.
  if L.kind(idx) != TTABLE: return
  L.pushnil()
  while L.next(idx) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

proc luaChooseSmelting(L: PState): cint {.cdecl.} =
  ## Return the original observed recipe, keeping adapter metadata intact.
  var recipes: seq[CraftRecipe]
  if L.getfield(1, "recipes") != TTABLE:
    L.pop()
    return 0
  let rows = L.absIndex(-1)
  var index = 1
  while L.geti(rows, index) == TTABLE:
    recipes.add L.readRecipe(-1)
    L.pop()
    inc index
  L.pop()
  let selected = chooseSmelting(recipes, L.itemCounts(2))
  if selected.isNone: return 0
  let choice = selected.get()
  discard L.geti(rows, choice.index + 1)
  L.pushstring(choice.input)
  2

proc luaFutureInputs(L: PState): cint {.cdecl.} =
  ## Plan only the entries after the current yielding action.
  var
    steps: seq[CraftStep]
    index = L.toInt(2).int + 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    var step = CraftStep(item: L.textField(row, "item"))
    let gather = L.intField(row, "gather")
    if gather.isSome:
      step.gather = gather.get()
    else:
      discard L.getfield(row, "use")
      step.plan = some(CraftPlan(batches: L.intField(row, "batches").get(0),
        output_count: L.intField(row, "output_count").get(0), use: L.itemCounts(L.absIndex(-1))))
      L.pop()
    steps.add step
    L.pop()
    inc index
  L.pop()
  L.pushItemMap(futureInputs(steps))
  1

proc luaHarvestDelivery(L: PState): cint {.cdecl.} =
  ## Calculate the ordinary logs still attributable to this harvest.
  let goal = if L.kind(4) == TTABLE:
    HarvestGoal(item: L.textField(4, "item"), count: L.intField(4, "count").get(0))
  else:
    HarvestGoal()
  let delivery = harvestDelivery(L.itemCounts(1), L.itemCounts(2), L.itemCounts(3), goal)
  L.pushItemMap(delivery)
  1

proc luaCraftPlan(L: PState): cint {.cdecl.} =
  ## Plan ingredient use against the actor's supplied ordinary-inventory ledger.
  let plan = planCraft(L.readRecipe(1), L.toInt(2).int, L.itemCounts(3), L.toString(5), L.toBool(4))
  if plan.isSome: L.pushCraftPlan(plan.get())
  else: L.pushnil()
  1

proc luaChooseRecipe(L: PState): cint {.cdecl.} =
  ## Keep the chosen Minecraft recipe observation alongside its material plan.
  var recipes: seq[CraftRecipe]
  if L.getfield(1, "recipes") == TTABLE:
    let list = L.absIndex(-1)
    var index = 1
    while L.geti(list, index) == TTABLE:
      recipes.add L.readRecipe(-1)
      L.pop()
      inc index
    L.pop()
  let choice = chooseRecipe(recipes, L.toInt(2).int, L.itemCounts(3), L.toString(4), L.toString(6), L.toBool(5),
    not L.provenFalse(1, "complete"), not L.provenFalse(1, "registered_item"))
  if choice.plan.isSome:
    let list = L.absIndex(-1)
    L.pushCraftPlan(choice.plan.get())
    discard L.geti(list, choice.index + 1)
    L.setfield(-2, "source")
    return 1
  L.pushnil()
  L.pushstring(choice.reason)
  L.pushbool(choice.permanent)
  3

proc luaRecipeCandidates(L: PState): cint {.cdecl.} =
  ## Include craftable intermediate probes without claiming inventory ownership.
  let candidates = recipeCandidates(L.itemCounts(1), L.toBool(2))
  L.createtable(candidates.len.cint, 0)
  for index, item in candidates:
    L.pushstring(item)
    L.seti(-2, index + 1)
  1

proc readProbeItems(L: PState, index: cint): seq[string] =
  ## Keep the supplied sequence of recipe candidates.
  let list = L.absIndex(index)
  if L.kind(list) != TTABLE: return
  var slot = 1
  while L.geti(list, slot) == TSTRING:
    result.add L.toString(-1)
    L.pop()
    inc slot
  L.pop()

proc luaChooseFurnaceFuel(L: PState): cint {.cdecl.} =
  ## Size the complete fuel stack using the observed registry burn times.
  L.pushRecord(chooseFuel(L.readProbeItems(1), L.itemCounts(2), L.itemCounts(3),
    L.toInt(4).int, L.toInt(5).int))
  1

proc readRecipeObservation(L: PState, index: cint): RecipeObservation =
  ## Treat a failed or incomplete recipe lookup as unusable.
  let row = L.absIndex(index)
  if L.kind(row) != TTABLE or L.provenFalse(row, "complete") or
      not L.boolField(row, "remainders_reported"): return
  result.usable = true
  if L.getfield(row, "recipes") == TTABLE:
    let recipes = L.absIndex(-1)
    var slot = 1
    while L.geti(recipes, slot) == TTABLE:
      result.recipes.add L.readRecipe(-1)
      L.pop()
      inc slot
    L.pop()
  L.pop()

proc luaCraftChain(L: PState): cint {.cdecl.} =
  ## Run the typed planner with observations collected by the yielding adapter.
  var
    catalog: Table[RecipeProbe, RecipeObservation]
    ordinals: Table[RecipeProbe, int]
    visiting: HashSet[string]
    index = 1
  while L.geti(7, index) == TTABLE:
    let row = L.absIndex(-1)
    let item = L.textField(row, "item")
    discard L.getfield(row, "candidates")
    let key: RecipeProbe = (item, L.readProbeItems(-1))
    L.pop()
    discard L.getfield(row, "observed")
    catalog[key] = L.readRecipeObservation(-1)
    ordinals[key] = index
    L.pop(2)
    inc index
  L.pop()
  if L.kind(9) == TTABLE:
    L.pushnil()
    while L.next(9) != 0:
      if L.kind(-2) == TSTRING and L.toBool(-1): visiting.incl L.toString(-2)
      L.pop()
  discard L.getfield(1, "source")
  let recipe = L.readRecipe(-1)
  L.pop()
  let budget = L.toInt(10).int
  let decision = if L.boolField(1, "incomplete"):
    ChainPass(remaining: max(0, budget - 1))
  else:
    let needed = L.intField(1, "batches").get(0) * L.intField(1, "output_count").get(0)
    planChain(recipe, needed, L.toString(4), L.readProbeItems(3), L.itemCounts(2), catalog,
      L.toBool(5), L.toInt(6).int, budget, L.toInt(8).int, visiting)
  if decision.chain.isSome:
    let chain = decision.chain.get()
    L.createtable(chain.steps.len.cint, 0)
    for stepIndex, step in chain.steps:
      if step.plan.isSome:
        L.pushCraftPlan(step.plan.get())
        if step.source.item == "":
          discard L.getfield(1, "source")
          L.setfield(-2, "source")
        else:
          discard L.geti(7, ordinals[step.source])
          discard L.getfield(-1, "observed")
          discard L.getfield(-1, "recipes")
          discard L.geti(-1, step.recipeIndex + 1)
          L.setfield(-5, "source")
          L.pop(3)
      else:
        L.createtable(0, 2)
        L.pushinteger(step.gather)
        L.setfield(-2, "gather")
      L.pushstring(step.item)
      L.setfield(-2, "item")
      L.seti(-2, stepIndex + 1)
    L.pushItemMap(chain.inventory)
  else:
    L.pushnil()
    L.pushnil()
  L.pushinteger(decision.remaining)
  if decision.nextObservation.isSome:
    let probe = decision.nextObservation.get()
    L.pushstring(probe.item)
    L.createtable(probe.candidates.len.cint, 0)
    for index, item in probe.candidates:
      L.pushstring(item)
      L.seti(-2, index + 1)
  else:
    L.pushnil()
    L.pushnil()
  5

proc luaStructureGeometry(L: PState): cint {.cdecl.} =
  ## Return the canonical block order or a concrete geometry error to Lua.
  if L.kind(1) != TTABLE:
    L.pushnil()
    L.pushstring("missing structure dimensions")
    return 2
  let top = L.gettop()
  try:
    let spec = L.readStructureSpec(1)
    let cells = structureCells(spec)
    L.createtable(cells.len.cint, 0)
    for i, cell in cells:
      L.pushCell(TreeCell(x: cell.x, y: cell.y, z: cell.z))
      L.seti(-2, i + 1)
    return 1
  except CatchableError as error:
    L.settop(top)
    L.pushnil()
    L.pushstring(error.msg)
    return 2

proc luaStructureSupply(L: PState): cint {.cdecl.} =
  ## Combine the live ordinary count with the saved building material ledger.
  let
    baseline = L.intField(1, "baseline")
    fetched = L.intField(1, "fetched")
    used = L.intField(1, "used")
  if baseline.isNone or fetched.isNone or used.isNone:
    raise newException(ValueError, "building material ledger is unavailable")
  let remaining = confirmedStructureSupply(L.toInt(2).int, baseline.get(), fetched.get(),
    L.intField(1, "mined").get(0), used.get())
  L.pushinteger(remaining)
  1

proc readObservedChests(L: PState): seq[ObservedChest] =
  ## Decode loaded chest cells and the labels actually attached to them.
  L.pushnil()
  while L.next(1) != 0:
    let chest = L.absIndex(-1)
    let cell = L.cellAt(chest)
    var entry = ObservedChest(cell: BlockPosition(x: cell.x, y: cell.y, z: cell.z))
    if L.getfield(chest, "labels") == TTABLE:
      let labels = L.absIndex(-1)
      L.pushnil()
      while L.next(labels) != 0:
        if L.kind(-1) == TSTRING: entry.labels.add L.toString(-1)
        L.pop()
    L.pop(2)
    result.add entry

proc pushChestOrder(L: PState, ordered: openArray[BlockPosition]) =
  L.createtable(ordered.len.cint, 0)
  for i, cell in ordered:
    L.pushCell(TreeCell(x: cell.x, y: cell.y, z: cell.z))
    L.seti(-2, i + 1)

proc luaChestDestinationOrder(L: PState): cint {.cdecl.} =
  ## Rank loaded chests, honoring an explicit title when the player supplied one.
  let x = L.numberField(2, "x")
  let y = L.numberField(2, "y")
  let z = L.numberField(2, "z")
  var retained = none(BlockPosition)
  if L.kind(5) == TTABLE:
    let cell = L.cellAt(5)
    retained = some(BlockPosition(x: cell.x, y: cell.y, z: cell.z))
  L.pushChestOrder(chestDestinations(L.readObservedChests(), x, y, z, L.toString(3), L.toString(4), retained))
  1

proc luaStorageAddress(L: PState): cint {.cdecl.} =
  ## Describe the saved delivery coordinate, with its label when requested.
  let cell = L.cellAt(1)
  L.pushstring(storageAddress(L.toString(2), $cell.x & ", " & $cell.y & ", " & $cell.z))
  1

proc luaDropOffChests(L: PState): cint {.cdecl.} =
  ## Observe ordinary storage marked with a drop-off description.
  L.pushChestOrder(dropOffChests(L.readObservedChests(), L.numberField(2, "x"),
    L.numberField(2, "y"), L.numberField(2, "z")))
  1

proc luaStorageLabelCategory(L: PState): cint {.cdecl.} =
  let category = storageLabelCategory(L.toString(1))
  if category == "": L.pushnil()
  else: L.pushstring(category)
  1

proc luaIngredientCensus(L: PState): cint {.cdecl.} =
  ## Build the recipe planner's stock from the host's loaded physical chest counts.
  var chests: seq[IngredientChest]
  L.pushnil()
  while L.next(1) != 0:
    let row = L.absIndex(-1)
    let cell = L.cellAt(row)
    var chest = IngredientChest(cell: BlockPosition(x: cell.x, y: cell.y, z: cell.z))
    if L.getfield(row, "items") == TTABLE:
      let items = L.absIndex(-1)
      L.pushnil()
      while L.next(items) != 0:
        if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
          chest.items[L.toString(-2)] = L.toInt(-1).int
        L.pop()
    L.pop(2)
    chests.add chest
  let stock = ingredientCensus(chests, L.numberField(2, "x"), L.numberField(2, "y"), L.numberField(2, "z"))
  L.createtable(0, stock.len.cint)
  for item, supply in stock:
    L.createtable(0, 2)
    L.pushinteger(supply.count)
    L.setfield(-2, "count")
    L.createtable(supply.sources.len.cint, 0)
    for index, source in supply.sources:
      L.pushCell(TreeCell(x: source.cell.x, y: source.cell.y, z: source.cell.z))
      L.pushinteger(source.count)
      L.setfield(-2, "count")
      L.seti(-2, index + 1)
    L.setfield(-2, "chests")
    L.setfield(-2, item.cstring)
  1

proc readOrdinaryStock(L: PState): seq[OrdinaryStockSlot] =
  ## Decode only freshly observed, explicitly ordinary slots.
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    let slot = L.intField(row, "slot")
    let count = L.intField(row, "count")
    if slot.isSome and count.isSome and L.provenFalse(row, "custom"):
      result.add OrdinaryStockSlot(item: L.textField(row, "item"), slot: slot.get(), count: count.get())
    L.pop()
    inc index
  L.pop()

proc luaBulkBatches(L: PState): cint {.cdecl.} =
  ## Rank ordinary stone stocks before testing the current reserve and route.
  L.pushRecord(bulkBatches(L.readOrdinaryStock()))
  1

proc luaOrdinaryWithdrawals(L: PState): cint {.cdecl.} =
  ## Plan exact withdrawals from the observed slots.
  let reserve = max(0, L.toInt(4).int)
  let (choices, keep) = plannedWithdrawals(L.readOrdinaryStock(), L.toString(2), L.toInt(3).int, reserve)
  L.createtable(choices.len.cint, 0)
  for i, choice in choices:
    L.createtable(0, 2)
    L.pushinteger(choice.slot)
    L.setfield(-2, "slot")
    L.pushinteger(choice.count)
    L.setfield(-2, "count")
    if choice.held > 0:
      L.pushinteger(choice.held)
      L.setfield(-2, "held")
    L.seti(-2, i + 1)
  L.pushinteger(keep)
  2

proc luaFinishFoodTurn(L: PState): cint {.cdecl.} =
  ## Return the final observed food status, notice and any retry times.
  let outcome = finishFoodTurn(L.toBool(1), L.toBool(2), L.toBool(3), L.toString(4),
    L.toInt(5).int, L.toInt(6).int, L.toInt(7))
  L.pushstring($outcome.status)
  L.pushstring(outcome.notice)
  if outcome.blockedAt.isSome: L.pushinteger(outcome.blockedAt.get()) else: L.pushnil()
  if outcome.retryAt.isSome: L.pushinteger(outcome.retryAt.get()) else: L.pushnil()
  4

proc luaRequiredFuel(L: PState): cint {.cdecl.} =
  ## Size fuel from reported game ticks rather than an item-name estimate.
  let need = requiredFuel(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  if need.isSome: L.pushinteger(need.get()) else: L.pushnil()
  1

proc luaRemainingHeat(L: PState): cint {.cdecl.} =
  ## Return heat still needed after observed progress and actual stored fuel.
  L.pushinteger(remainingHeat(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int,
    L.toInt(4).int, L.toInt(5).int))
  1

proc durabilityAt(L: PState, table: cint): Durability =
  ## Keep missing durability and custom flags distinct from ordinary stack metadata.
  if L.kind(table) != TTABLE: return
  let index = L.absIndex(table)
  if L.getfield(index, "damage") == TNUMBER: result.damage = some(L.toNumber(-1))
  L.pop()
  if L.getfield(index, "maxDamage") == TNUMBER: result.maximum = some(L.toNumber(-1))
  L.pop()
  if L.getfield(index, "custom") == TBOOLEAN: result.custom = some(L.toBool(-1))
  L.pop()

proc observedTools(L: PState, nestedMetadata: bool): Option[seq[ObservedTool]] =
  ## Decode the actual inventory slots, returning unknown for an incomplete slot list.
  if L.kind(1) != TTABLE: return
  let top = L.gettop()
  defer: L.settop(top)
  var inventory: seq[ObservedTool]
  var offset = 1
  while L.geti(1, offset) != TNIL:
    if L.kind(-1) != TTABLE: return
    let index = L.absIndex(-1)
    let slot = L.intField(index, "slot")
    if slot.isNone: return
    var metadata: Durability
    if nestedMetadata:
      discard L.getfield(index, "metadata")
      metadata = L.durabilityAt(-1)
      L.pop()
    else:
      metadata = L.durabilityAt(index)
    inventory.add ObservedTool(item: L.textField(index, "item"), slot: slot.get(), durability: metadata)
    L.pop()
    inc offset
  some(inventory)

proc pushSlot(L: PState, slot: Option[int]): cint =
  ## Return the observed slot number or nil if there is no supported selection.
  if slot.isSome: L.pushinteger(slot.get()) else: L.pushnil()
  1

proc luaToolCondition(L: PState): cint {.cdecl.} =
  ## Classify the supplied stack using the policy's configured wear thresholds.
  L.pushstring($L.durabilityAt(1).condition(L.toNumber(2), L.toNumber(3)))
  1

proc luaToolTier(L: PState): cint {.cdecl.} =
  ## Return the vanilla material tier and tool name.
  let (tier, kind) = toolTier(L.toString(1))
  if tier.len == 0:
    L.pushnil()
    return 1
  L.pushstring(tier)
  L.pushstring(kind)
  2

proc luaBestCarriedTool(L: PState): cint {.cdecl.} =
  ## Rank actual inventory entries, using metadata tied to their present slot and count.
  let inventory = L.observedTools(true)
  if inventory.isNone: return L.pushSlot(none(int))
  L.pushSlot(bestCarriedTool(inventory.get(), L.toString(2), L.toNumber(3), L.toNumber(4)))

proc luaBestMiningTool(L: PState): cint {.cdecl.} =
  ## Choose from actually allowed, unreserved items using the observed slots.
  let inventory = L.observedTools(true)
  if inventory.isNone: return L.pushSlot(none(int))
  var allowed: Table[string, bool]
  for stack in inventory.get(): allowed[stack.item] = L.boolField(2, stack.item.cstring)
  L.pushSlot(bestMiningTool(inventory.get(), allowed, L.toNumber(3), L.toNumber(4)))

proc luaBestStoredTool(L: PState): cint {.cdecl.} =
  ## Choose from exact chest slots whose item IDs the calling skill can use.
  var stock: seq[ObservedTool]
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    let item = L.textField(row, "item")
    let slot = L.intField(row, "slot")
    if item != "" and slot.isSome and L.boolField(2, item.cstring):
      stock.add ObservedTool(item: item, slot: slot.get(), durability: L.durabilityAt(row))
    L.pop()
    inc index
  L.pop()
  let chosen = bestStoredTool(stock, L.toNumber(3), L.toNumber(4))
  if chosen.isNone:
    L.pushnil()
    return 1
  let tool = chosen.get()
  L.pushstring(tool.item)
  L.pushinteger(tool.slot)
  2

proc luaStoredSpares(L: PState): cint {.cdecl.} =
  ## Reuse ordinary-tool metadata and the standard upkeep kinds and tiers.
  var
    stock: seq[StoredSpare]
    index = 1
  while L.geti(1, index) == TTABLE:
    let
      row = L.absIndex(-1)
      (tier, kind) = toolTier(L.textField(row, "item"))
    let upkeepKind = L.getfield(2, kind.cstring) == TNUMBER
    L.pop()
    if tier != "" and upkeepKind and L.boolField(3, tier.cstring):
      stock.add StoredSpare(kind: kind, count: L.intField(row, "count").get(1),
        durability: L.durabilityAt(row))
    L.pop()
    inc index
  L.pop()
  let observed = countStoredSpares(stock, L.toNumber(4), L.toNumber(5))
  if observed.complete: L.pushRecord(observed.counts)
  else: L.pushnil()
  1

proc luaEmptyHotbarSlot(L: PState): cint {.cdecl.} =
  ## Return a physically unoccupied hotbar slot.
  let inventory = L.observedTools(false)
  if inventory.isNone: return L.pushSlot(none(int))
  L.pushSlot(emptyHotbarSlot(inventory.get()))

proc luaHarvestSlot(L: PState): cint {.cdecl.} =
  ## Choose a usable tool or ordinary hand for a harvest without touching a custom slot.
  let inventory = L.observedTools(false)
  if inventory.isNone: return L.pushSlot(none(int))
  L.pushSlot(harvestSlot(inventory.get(), L.toString(2)))

proc pushCategory(L: PState, category: string): cint =
  ## Return nil for a stack without a suggested category.
  if category == "": L.pushnil() else: L.pushstring(category)
  1

proc luaStockCategory(L: PState): cint {.cdecl.} =
  ## Suggest a storage label for an observed registry item ID.
  L.pushCategory(stockCategory(L.toString(1)))

proc luaDropOffCategory(L: PState): cint {.cdecl.} =
  ## Offer an item for automatic sorting only when the observed stack is ordinary.
  let category = if L.kind(1) == TTABLE and L.provenFalse(1, "custom") and L.intField(1, "slot").isSome:
      stockCategory(L.textField(1, "item"))
    else: ""
  L.pushCategory(category)

proc luaPreparedMeals(L: PState): cint {.cdecl.} =
  ## Share the ordinary prepared-meal list with the companion survival checks.
  L.createtable(PreparedMeals.len.cint, 0)
  for index, item in PreparedMeals:
    L.pushstring(item)
    L.seti(-2, index + 1)
  1

proc luaStorageGroups(L: PState): cint {.cdecl.} =
  ## Sort distinct inventory item IDs into the usual storage categories.
  var items: seq[string]
  if L.kind(1) == TTABLE:
    var index = 1
    while L.geti(1, index) != TNIL:
      if L.kind(-1) == TTABLE:
        items.add L.textField(L.absIndex(-1), "item")
      L.pop()
      inc index
    L.pop()
  let groups = storageGroups(items)
  L.createtable(0, groups.len.cint)
  for category, names in groups:
    L.createtable(names.len.cint, 0)
    for index, item in names:
      L.pushstring(item)
      L.seti(-2, index + 1)
    L.setfield(-2, category.cstring)
  1

proc luaClosestStorageGroup(L: PState): cint {.cdecl.} =
  ## Compare the current route hints so movement between categories can update the choice.
  var distances: seq[tuple[category: string, distance: float64]]
  if L.kind(1) == TTABLE:
    L.pushnil()
    while L.next(1) != 0:
      if L.kind(-2) == TSTRING:
        let category = L.toString(-2)
        let distance = if L.kind(-1) == TNUMBER: L.toNumber(-1) else: Inf
        distances.add (category, distance)
      L.pop()
  L.pushCategory(closestGroup(distances))

proc feetAt(L: PState, index: cint): Feet =
  ## Read the actual observed feet position from the actor or a candidate stance.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaWholeTrunkReach(L: PState): cint {.cdecl.} =
  ## Test ground reach before the hand-cut executor commits to this tree.
  L.pushbool(wholeTrunkReach(L.readCrown(1), L.feetAt(2), L.toNumber(3), L.toNumber(4)))
  1

proc luaScaffoldStands(L: PState): cint {.cdecl.} =
  ## Rank only the previously observed standing positions for this tree.
  var stands: seq[TreeStand]
  var index = 1
  while L.geti(2, index) != TNIL:
    let table = L.absIndex(-1)
    let feet = L.feetAt(table)
    stands.add TreeStand(x: feet.x, y: feet.y.int, z: feet.z, score: L.numberField(table, "score"))
    L.pop()
    inc index
  L.pop()
  let choices = scaffoldStands(L.readCrown(1), stands, L.toNumber(3), L.toNumber(4), L.toInt(5).int)
  L.createtable(choices.len.cint, 0)
  for index, choice in choices:
    L.createtable(0, 2)
    L.pushStand(choice.stand)
    L.setfield(-2, "stand")
    L.pushinteger(choice.lift)
    L.setfield(-2, "lift")
    L.seti(-2, index + 1)
  1

proc luaScaffoldSoil(L: PState): cint {.cdecl.} =
  ## Recognize soil from the exact observed block registry ID.
  L.pushbool(scaffoldSoil(L.toString(1)))
  1

proc luaClearScaffoldShaft(L: PState): cint {.cdecl.} =
  ## Check the whole successful region observation before scheduling a pillar edit.
  let site = L.readBox(5, 6)
  let origin = TreeCell(x: L.toInt(1).int, y: L.toInt(2).int, z: L.toInt(3).int)
  L.pushbool(clearScaffoldShaft(site, origin, L.toInt(4).int, L.toString(7)))
  1

proc placementPoint(L: PState, start: cint): PlacementPoint =
  ## Read the three numeric axes of an eye, aim or feet position.
  [L.toNumber(start), L.toNumber(start + 1), L.toNumber(start + 2)]

proc placementCell(L: PState, start: cint): TerrainCell =
  ## Read the integral axes of an observed block.
  (L.toInt(start).int, L.toInt(start + 1).int, L.toInt(start + 2).int)

proc observedSolidCells(L: PState): SolidCell =
  ## Look up one relevant cell in the existing sparse site without copying the survey.
  result = proc(cell: TerrainCell): bool =
    let key = $cell.x & "," & $cell.y & "," & $cell.z
    if L.getfield(1, key.cstring) == TSTRING:
      result = not L.toString(-1).passableBody()
    L.pop()

proc luaPlacementFrom(L: PState): cint {.cdecl.} =
  ## Return a supported face and aim point from either actor's survey.
  let chosen = placementFace(L.observedSolidCells(), L.placementPoint(2), L.placementCell(5),
    L.toNumber(8), L.toInt(9).int, L.toBool(10), L.toBool(11))
  if chosen.isNone: return 0
  let face = chosen.get()
  for axis in [face.cell.x, face.cell.y, face.cell.z, face.face]: L.pushinteger(axis)
  for axis in face.aim: L.pushnumber(axis)
  L.pushinteger(face.order)
  8

proc luaPlacementRayClear(L: PState): cint {.cdecl.} =
  ## Check a fine aim adjustment before asking Minecraft to confirm its hit.
  L.pushbool(rayClear(L.observedSolidCells(), L.placementPoint(2), L.placementPoint(5),
    L.placementCell(8), L.toNumber(11)))
  1

proc luaBodyOverlaps(L: PState): cint {.cdecl.} =
  ## Keep an attempted block placement out of the standing actor's body.
  L.pushbool(bodyOverlaps(L.placementPoint(1), L.placementCell(4)))
  1

proc luaWorkstationPlacement(L: PState): cint {.cdecl.} =
  ## Distinguish a confirmed edit, an unchanged site, and an uncertain receipt.
  case workstationPlacement(L.toString(1), L.toString(2), L.toInt(3, -1), L.toInt(4, -1))
  of wpUnknown: L.pushnil()
  of wpConfirmed: L.pushbool(true)
  of wpUnchanged: L.pushbool(false)
  1

proc luaNaturalFieldGround(L: PState): cint {.cdecl.} =
  ## Check the natural support material without changing any block.
  L.pushbool(naturalFieldGround(L.toString(1)))
  1

proc luaFieldStationFloor(L: PState): cint {.cdecl.} =
  ## Resolve the dry, clear workstation floor from the observed block names.
  let floor = fieldStationFloor(L.toString(1), L.toString(2), L.toString(3), L.toString(4),
    L.toBool(5), L.toBool(6), L.kind(7) != TBOOLEAN or L.toBool(7))
  if floor == "": L.pushnil() else: L.pushstring(floor)
  1

proc registerGameSkills*(L: PState) =
  ## Expose common skill decisions to both engine policies.
  L.registerRecordedRoutes()
  L.registerPassages()
  L.registerMiningSkills()
  L.registerMiningReceipts()
  L.registerMiningTools()
  L.registerPhysicalChests()
  L.registerFoodGuards()
  L.register("nativeTreeRoots", luaTreeRoots)
  L.registerCrown()
  L.registerTreeGround()
  L.registerScaffold()
  L.registerPlanting()
  L.registerWoodSearch()
  L.registerFoodControls()
  L.registerBuilding()
  L.registerBuildingMaintenance()
  L.registerCane()
  L.registerPasturePlan()
  L.registerWheat()
  L.registerFurnaceBatch()
  L.registerTradeFunds()
  L.registerPilotRuntime()
  L.registerSupply()
  L.registerSurvival()
  L.registerSurvivalSupplies()
  L.registerChestPlaces()
  L.registerChestExpansion()
  L.registerChestLabels()
  L.register("nativeTreeNearRoots", luaTreeNearRoots)
  L.register("nativeTreeRay", luaTreeRay)
  L.register("nativeTorchBatches", luaTorchBatches)
  L.register("nativeTorchFuelPlan", luaTorchFuelPlan)
  L.register("nativeTreeLift", luaTreeLift)
  L.register("nativeTreeStands", luaTreeStands)
  L.register("nativeWholeTrunkReach", luaWholeTrunkReach)
  L.register("nativeScaffoldStands", luaScaffoldStands)
  L.register("nativeScaffoldSoil", luaScaffoldSoil)
  L.register("nativeClearScaffoldShaft", luaClearScaffoldShaft)
  L.register("nativePassableBody", luaPassableBody)
  L.register("nativeTerrainHazard", luaHazardous)
  L.register("nativeClearBody", luaClearBody)
  L.register("nativeClearSupport", luaClearSupport)
  L.register("nativeCraftIngredients", luaCraftIngredients)
  L.register("nativeChooseSmelting", luaChooseSmelting)
  L.register("nativeChooseFurnaceFuel", luaChooseFurnaceFuel)
  L.register("nativeFutureInputs", luaFutureInputs)
  L.register("nativeItemLabel", luaItemLabel)
  L.register("nativeQuantityLabel", luaQuantityLabel)
  L.register("nativeCraftOutcome", luaCraftOutcome)
  L.register("nativeSavedPickaxeOutput", luaSavedPickaxeOutput)
  L.register("nativeCraftPlan", luaCraftPlan)
  L.register("nativeRequiredFuel", luaRequiredFuel)
  L.register("nativeRemainingHeat", luaRemainingHeat)
  L.register("nativeChooseRecipe", luaChooseRecipe)
  L.register("nativeRecipeCandidates", luaRecipeCandidates)
  L.register("nativeCraftChain", luaCraftChain)
  L.register("nativeStructureGeometry", luaStructureGeometry)
  L.register("nativeStructureSupply", luaStructureSupply)
  L.register("nativeChestDestinationOrder", luaChestDestinationOrder)
  L.register("nativeStorageAddress", luaStorageAddress)
  L.register("nativeDropOffChests", luaDropOffChests)
  L.register("nativeIngredientCensus", luaIngredientCensus)
  L.register("nativeOrdinaryWithdrawals", luaOrdinaryWithdrawals)
  L.register("nativeBulkBatches", luaBulkBatches)
  L.register("nativeFinishFoodTurn", luaFinishFoodTurn)
  L.register("nativeRequestActive", luaRequestActive)
  L.register("nativeRestoreRequestRetry", luaRestoreRequestRetry)
  L.register("nativeRecoveringFood", luaRecoveringFood)
  L.register("nativeReadyRequest", luaReadyRequest)
  L.register("nativeToolCondition", luaToolCondition)
  L.register("nativeToolTier", luaToolTier)
  L.register("nativeBestCarriedTool", luaBestCarriedTool)
  L.register("nativeBestMiningTool", luaBestMiningTool)
  L.register("nativeBestStoredTool", luaBestStoredTool)
  L.register("nativeStoredSpares", luaStoredSpares)
  L.register("nativeEmptyHotbarSlot", luaEmptyHotbarSlot)
  L.register("nativeHarvestSlot", luaHarvestSlot)
  L.register("nativeHarvestDelivery", luaHarvestDelivery)
  L.register("nativeStockCategory", luaStockCategory)
  L.register("nativeStorageLabelCategory", luaStorageLabelCategory)
  L.register("nativeDropOffCategory", luaDropOffCategory)
  L.register("nativePreparedMeals", luaPreparedMeals)
  L.register("nativeStorageGroups", luaStorageGroups)
  L.register("nativeClosestStorageGroup", luaClosestStorageGroup)
  L.register("nativeWorkstationPlacement", luaWorkstationPlacement)
  L.register("nativePlacementFrom", luaPlacementFrom)
  L.register("nativePlacementRayClear", luaPlacementRayClear)
  L.register("bodyOverlaps", luaBodyOverlaps)
  L.register("nativeNaturalFieldGround", luaNaturalFieldGround)
  L.register("nativeFieldStationFloor", luaFieldStationFloor)
  L.registerUpkeepAdmission()
  L.registerUpkeepOutcomes()
