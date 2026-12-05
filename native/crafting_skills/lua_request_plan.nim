## Read the saved prerequisite state through the crafting policy boundary.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ./[lua_wire, request_plan]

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

proc registerRequestPlanning*(L: PState) =
  ## Share recipe decisions while the actor runs observation, travel and crafting.
  L.register("nativeRecipePreparation", luaRecipePreparation)
  L.register("nativeRequestRecipeStep", luaRequestRecipeStep)
  L.register("nativeRetainedRecipeIngredients", luaRetainedRecipeIngredients)
