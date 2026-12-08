## Read the saved prerequisite state through the crafting policy boundary.

import
  std/[options, tables],
  ../[crafting_skills, lua53, lua_fields, lua_values],
  ../storage_skills/recipe_budget,
  ./[execution, lua_routines, lua_wire, materials, request_plan]

proc pendingQuarry(L: PState): Option[QuarryPreparation] =
  if L.getfield(1, "recipeQuarry") == TTABLE:
    let field = L.absIndex(-1)
    var work = QuarryPreparation(returned: L.boolField(field, "returned"))
    if L.getfield(field, "trip") == TTABLE:
      work.exhaustedTrip = L.boolField(-1, "exhausted")
      work.returnedTrip = L.boolField(-1, "returned")
    L.pop()
    if L.getfield(field, "step") == TTABLE:
      discard L.getfield(-1, "cut")
      work.pendingCut = L.toBool(-1)
      L.pop()
    L.pop()
    result = some(work)
  L.pop()

proc luaRecipePreparation(L: PState): cint {.cdecl.} =
  let fieldSmelting = L.getfield(1, "metalPreparation") == TTABLE and L.boolField(-1, "field")
  L.pop()
  L.pushRecord(recipePreparation(fieldSmelting, L.pendingQuarry()))
  1

proc planFacts(L: PState): Option[RecipePlanFacts] =
  if L.kind(2) != TTABLE: return
  var plan = RecipePlanFacts(incomplete: L.boolField(2, "incomplete"), table: L.boolField(2, "table"))
  if L.getfield(2, "missing") == TTABLE:
    plan.missing = L.geti(-1, 1) != TNIL
    L.pop()
  else:
    plan.incomplete = true
  L.pop()
  some(plan)

proc luaRequestRecipeStep(L: PState): cint {.cdecl.} =
  let acquiring = L.getfield(1, "metalAcquisition") == TTABLE and not L.boolField(-1, "returned")
  L.pop()
  var unfinishedStation = false
  if L.getfield(1, "fieldStation") == TTABLE:
    discard L.getfield(-1, "position")
    unfinishedStation = not L.toBool(-1)
    L.pop()
  L.pop()
  let tableFound = if L.kind(3) == TBOOLEAN: some(L.toBool(3)) else: none(bool)
  L.pushRecord(requestRecipeStep(L.planFacts(), acquiring, unfinishedStation, tableFound))
  1

proc luaRetainedRecipeIngredients(L: PState): cint {.cdecl.} =
  L.pushItemMap(retainedRecipeIngredients(L.itemCounts(1), L.itemCounts(2)))
  1

proc luaStationMaterialBudget(L: PState): cint {.cdecl.} =
  ## Project only what the station may spend without consuming original recipe holds.
  L.pushItemMap(stationMaterialBudget(L.itemCounts(1), L.itemCounts(2)))
  1

proc luaRestoreStationMaterials(L: PState): cint {.cdecl.} =
  ## Restore the observed amounts previously withheld from the construction budget.
  L.pushItemMap(restoreStationMaterials(L.itemCounts(1), L.itemCounts(2), L.itemCounts(3)))
  1

proc luaFieldStationTimberStep(L: PState): cint {.cdecl.} =
  ## Read the retained timber receipt and whether a refreshed source view needs a timber fallback.
  let recipe = if L.kind(2) == TBOOLEAN: some(L.toBool(2)) else: none(bool)
  var rejected = false
  if L.kind(3) == TTABLE:
    L.pushnil()
    rejected = L.next(3) != 0
    if rejected: L.pop(2)
  let pending = L.getfield(1, "timber") == TTABLE and not L.boolField(-1, "returned")
  L.pop()
  L.pushRecord(fieldStationTimberStep(pending, recipe, rejected))
  1

proc luaFieldStationRecipeProblem(L: PState): cint {.cdecl.} =
  ## Check the two real recipe searches and the observed station prerequisite steps.
  let issue = fieldStationRecipeProblem(L.readCraftSteps(1, 1), L.toBool(2), L.toBool(3))
  if issue == "": L.pushnil() else: L.pushstring(issue)
  1

proc luaFieldStationCraftReceipt(L: PState): cint {.cdecl.} =
  ## Interpret the actual craft and changed-source result from the transfer adapter.
  L.pushRecord(fieldStationCraftReceipt(L.toBool(1), L.toBool(2)))
  1

proc luaRecipeTimberProjection(L: PState): cint {.cdecl.} =
  L.pushItemMap(recipeTimberProjection(L.itemCounts(1), L.toString(2), L.toInt(3).int))
  1

proc luaRecipeTimberNeed(L: PState): cint {.cdecl.} =
  let log = L.toString(4)
  L.pushRecord(recipeTimberNeed(L.itemCounts(1).getOrDefault(log), L.itemCounts(2).getOrDefault(log),
    L.itemCounts(3).getOrDefault(log)))
  1

proc missingIngredient(L: PState, index: cint): MissingIngredient =
  let row = L.gettop()
  result = MissingIngredient(label: L.textField(index, "label"), count: L.intField(index, "count").get(0))
  if L.getfield(index, "accepted") == TTABLE:
    let names = L.gettop()
    L.pushnil()
    while L.next(names) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TBOOLEAN and L.toBool(-1):
        result.accepted[L.toString(-2)] = true
      L.pop()
  L.settop(row)

proc luaFieldFurnacePreparation(L: PState): cint {.cdecl.} =
  ## Resolve the current furnace plan and a single observed recipe shortfall.
  let
    top = L.gettop()
    quarry = L.toBool(3)
    steps = if L.kind(1) == TTABLE: L.readCraftSteps(1, 1) else: @[]
  var
    gap: Option[MissingIngredient]
    plannedStone = 0
  if L.kind(2) == TTABLE and not L.boolField(2, "incomplete"):
    if L.getfield(2, "missing") == TTABLE and L.rawLen(-1) == 1 and L.geti(-1, 1) == TTABLE:
      gap = some(L.missingIngredient(L.absIndex(-1)))
    discard L.getfield(2, "use")
    if L.kind(-1) == TTABLE: plannedStone = L.intField(-1, "cobblestone").get(0)
    L.settop(top)
  L.pushRecord(fieldFurnacePreparation(steps, gap, plannedStone, quarry))
  1

proc luaReplanFieldFurnaceSources(L: PState): cint {.cdecl.} =
  ## Replan displaced ordinary sources only before a placement, transfer or quarry is in flight.
  var sourcesChanged = false
  if L.kind(1) == TTABLE:
    L.pushnil()
    sourcesChanged = L.next(1) != 0
    if sourcesChanged: L.pop(2)
  discard L.getfield(2, "pending")
  let placement = L.toBool(-1)
  L.pop()
  discard L.getfield(3, "furnace")
  let furnace = L.toBool(-1)
  L.pop()
  let quarry = L.getfield(3, "stationStone") == TTABLE and not L.boolField(-1, "returned")
  L.pop()
  L.pushbool(replanFieldFurnaceSources(sourcesChanged, placement, furnace, L.toBool(4), quarry))
  1

proc luaRecipePrerequisite(L: PState): cint {.cdecl.} =
  if L.kind(2) != TTABLE: L.pushnil()
  else: L.pushRecord(recipePrerequisite(L.missingIngredient(2), L.itemCounts(1)))
  1

proc luaMaterialProbes(L: PState): cint {.cdecl.} =
  var observed: seq[string]
  var index = 1
  while L.geti(2, index) == TSTRING:
    observed.add L.toString(-1)
    L.pop()
    inc index
  L.pop()
  L.pushRecord(materialProbes(L.itemCounts(1), observed, L.toBool(3)))
  1

proc luaRecipeMetalInputs(L: PState): cint {.cdecl.} =
  L.pushRecord(recipeMetalInputs(L.missingIngredient(1)))
  1

proc luaRecipeMaterialWork(L: PState): cint {.cdecl.} =
  let pending = if L.kind(3) == TSTRING: L.toString(3) else: ""
  L.pushRecord(recipeMaterialWork(L.missingIngredient(1), L.itemCounts(2), pending))
  1

proc luaRecipeMineralInput(L: PState): cint {.cdecl.} =
  let item = recipeMineralInput(L.missingIngredient(1), L.toBool(2))
  if item == "": L.pushnil() else: L.pushstring(item)
  1

proc luaToolMetalBatch(L: PState): cint {.cdecl.} =
  L.pushRecord(toolMetalBatch(L.missingIngredient(1), L.itemCounts(2)))
  1

proc readBatchStock(L: PState, index: cint): Table[string, CraftBatchStock] =
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
      result[L.toString(-2)] = CraftBatchStock(ordinary: L.intField(-1, "ordinary"),
        carried: L.intField(-1, "carried").get(0), retained: L.intField(-1, "retained").get(0))
    L.pop()

proc luaCraftBatchInputProblem(L: PState): cint {.cdecl.} =
  let problem = craftBatchInputProblem(L.itemCounts(1), L.readBatchStock(2))
  if problem.len > 0: L.pushstring(problem) else: L.pushnil()
  1

proc luaDebitedCraftBatch(L: PState): cint {.cdecl.} =
  ## Expose the standalone allowance calculation for the preceding Lua bundle during native reload.
  L.pushItemMap(debitedCraftBatch(L.itemCounts(1), L.readBatchStock(2), L.itemCounts(3)))
  1

proc readCraftBatchRun(L: PState, index: cint): CraftBatchRun =
  ## Decode the transient batch run kept by the actor coroutine between observations.
  CraftBatchRun(ordinary: L.boolField(index, "ordinary"), target: L.intField(index, "target").get(),
    remaining: L.intField(index, "remaining").get())

proc luaStartCraftBatches(L: PState): cint {.cdecl.} =
  ## Retain the existing ordinary and total target forms and copy the original ingredient allowance.
  var run = CraftBatchRun(remaining: L.toInt(2).int)
  if L.kind(1) == TTABLE:
    run.ordinary = true
    run.target = L.intField(1, "ordinary").get()
  else:
    run.target = L.toInt(1).int
  L.pushRecord(run)
  L.pushinteger(craftConfirmationTicks(run))
  L.setfield(-2, "confirmationTicks")
  L.pushItemMap(L.itemCounts(3))
  L.setfield(-2, "allowance")
  1

proc observedCraftOutput(L: PState, index: cint): Option[int] =
  ## Keep an unavailable output read distinct from an observed empty inventory.
  if L.kind(index) == TNUMBER: some(L.toInt(index).int) else: none(int)

proc luaCraftBatchPhase(L: PState): cint {.cdecl.} =
  ## Identify the next batch or exact terminal state from the current output observation.
  L.pushRecord(craftBatchPhase(L.readCraftBatchRun(1), L.observedCraftOutput(2)))
  1

proc luaCraftOutputIncreased(L: PState): cint {.cdecl.} =
  ## Check an actual output observation during the actor's confirmation window.
  L.pushbool(craftOutputIncreased(L.toInt(1).int, L.observedCraftOutput(2)))
  1

proc luaSettleCraftBatch(L: PState): cint {.cdecl.} =
  ## Apply the confirmed inventory receipt and expose the next allowance for checkpointing.
  var run = L.readCraftBatchRun(1)
  discard L.getfield(1, "allowance")
  var allowance = L.itemCounts(L.absIndex(-1))
  L.pop()
  let applied = settleCraftBatch(run, L.toInt(2).int, L.observedCraftOutput(3), allowance,
    L.readBatchStock(4), L.itemCounts(5))
  if applied:
    L.pushinteger(run.remaining)
    L.setfield(1, "remaining")
    L.pushItemMap(allowance)
    L.setfield(1, "allowance")
  L.pushbool(applied)
  1

proc luaPrefetchCraftSlots(L: PState): cint {.cdecl.} =
  L.pushinteger(prefetchCraftSlots(L.toInt(1).int, L.itemCounts(2), L.readBatchStock(3), L.itemCounts(4)))
  1

proc registerRequestPlanning*(L: PState) =
  ## Share recipe decisions while the actor runs observation, travel and crafting.
  L.registerCraftRoutines()
  L.register("nativeRecipePreparation", luaRecipePreparation)
  L.register("nativeRequestRecipeStep", luaRequestRecipeStep)
  L.register("nativeRetainedRecipeIngredients", luaRetainedRecipeIngredients)
  L.register("nativeStationMaterialBudget", luaStationMaterialBudget)
  L.register("nativeRestoreStationMaterials", luaRestoreStationMaterials)
  L.register("nativeFieldStationTimberStep", luaFieldStationTimberStep)
  L.register("nativeFieldStationRecipeProblem", luaFieldStationRecipeProblem)
  L.register("nativeFieldStationCraftReceipt", luaFieldStationCraftReceipt)
  L.register("nativeFieldFurnacePreparation", luaFieldFurnacePreparation)
  L.register("nativeReplanFieldFurnaceSources", luaReplanFieldFurnaceSources)
  L.register("nativeRecipeTimberProjection", luaRecipeTimberProjection)
  L.register("nativeRecipeTimberNeed", luaRecipeTimberNeed)
  L.register("nativeRecipePrerequisite", luaRecipePrerequisite)
  L.register("nativeMaterialProbes", luaMaterialProbes)
  L.register("nativeRecipeMetalInputs", luaRecipeMetalInputs)
  L.register("nativeRecipeMaterialWork", luaRecipeMaterialWork)
  L.register("nativeRecipeMineralInput", luaRecipeMineralInput)
  L.register("nativeToolMetalBatch", luaToolMetalBatch)
  L.register("nativeCraftBatchInputProblem", luaCraftBatchInputProblem)
  L.register("nativeDebitedCraftBatch", luaDebitedCraftBatch)
  L.register("nativeStartCraftBatches", luaStartCraftBatches)
  L.register("nativeCraftBatchPhase", luaCraftBatchPhase)
  L.register("nativeCraftOutputIncreased", luaCraftOutputIncreased)
  L.register("nativeSettleCraftBatch", luaSettleCraftBatch)
  L.register("nativePrefetchCraftSlots", luaPrefetchCraftSlots)
