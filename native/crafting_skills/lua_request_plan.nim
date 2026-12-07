## Read the saved prerequisite state through the crafting policy boundary.

import
  std/[options, tables],
  ../[crafting_skills, lua53, lua_fields, lua_values],
  ./[execution, lua_routines, lua_wire, request_plan]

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

proc luaRecipeTimberProjection(L: PState): cint {.cdecl.} =
  L.pushItemMap(recipeTimberProjection(L.itemCounts(1), L.toString(2), L.toInt(3).int))
  1

proc luaRecipeTimberNeed(L: PState): cint {.cdecl.} =
  let log = L.toString(4)
  L.pushRecord(recipeTimberNeed(L.itemCounts(1).getOrDefault(log), L.itemCounts(2).getOrDefault(log),
    L.itemCounts(3).getOrDefault(log)))
  1

proc luaRecipePrerequisite(L: PState): cint {.cdecl.} =
  if L.kind(2) != TTABLE:
    L.pushnil()
    return 1
  let row = L.gettop()
  var missing = MissingIngredient(label: L.textField(2, "label"), count: L.intField(2, "count").get(0))
  if L.getfield(2, "accepted") == TTABLE:
    let names = L.gettop()
    L.pushnil()
    while L.next(names) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TBOOLEAN and L.toBool(-1):
        missing.accepted[L.toString(-2)] = true
      L.pop()
  L.settop(row)
  L.pushRecord(recipePrerequisite(missing, L.itemCounts(1)))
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
  L.pushItemMap(debitedCraftBatch(L.itemCounts(1), L.readBatchStock(2), L.itemCounts(3)))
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
  L.register("nativeRecipeTimberProjection", luaRecipeTimberProjection)
  L.register("nativeRecipeTimberNeed", luaRecipeTimberNeed)
  L.register("nativeRecipePrerequisite", luaRecipePrerequisite)
  L.register("nativeCraftBatchInputProblem", luaCraftBatchInputProblem)
  L.register("nativeDebitedCraftBatch", luaDebitedCraftBatch)
  L.register("nativePrefetchCraftSlots", luaPrefetchCraftSlots)
