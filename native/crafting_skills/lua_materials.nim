## Bind the shared plank preparation decisions to the ordinary stock adapter.

import
  std/options,
  ../[lua53, lua_fields],
  ../storage_skills/lua_supply,
  ./materials

proc failureText(L: PState, index: cint): Option[string] =
  ## Keep the actor's concrete refusal when an observation failed.
  if L.kind(index) == TSTRING: some(L.toString(index)) else: none(string)

proc luaPlankContinuation(L: PState): cint {.cdecl.} =
  ## Present the measured plank withdrawal as either enough stock or an exact recipe request.
  L.pushRecord(plankContinuation(L.textField(1, "planks"), L.textField(1, "ingredient"),
    L.retainedMaterialSupply(2), L.materialCount(3), L.failureText(4)))
  1

proc luaPlankInputNeed(L: PState): cint {.cdecl.} =
  ## Match the observed recipe quantities without rebuilding its raw slots or remainders.
  let request = PlankRecipeRequest(item: L.textField(1, "item"), ingredient: L.textField(1, "ingredient"),
    count: L.intField(1, "count").get(0))
  var recipe: Option[MaterialRecipeWork]
  if L.kind(2) == TTABLE:
    recipe = some(MaterialRecipeWork(item: L.textField(2, "item"), ingredient: L.textField(2, "ingredient"),
      count: L.intField(2, "count").get(0), units: L.intField(2, "units").get(0)))
  L.pushRecord(plankInputNeed(request, recipe, L.failureText(3)))
  1

proc luaPlankInputProblem(L: PState): cint {.cdecl.} =
  ## Require a fully settled withdrawal for the chosen timber.
  L.pushRecord(plankInputProblem(L.toString(1), L.retainedMaterialSupply(2),
    L.materialCount(3), L.failureText(4)))
  1

proc luaPlankHandoff(L: PState): cint {.cdecl.} =
  ## Apply the current ordinary count and commitments to the same saved supply.
  L.pushRecord(plankHandoff(L.retainedMaterialSupply(1), L.toInt(2).int,
    L.materialCount(3), L.materialCount(4), L.materialCount(5)))
  1

proc registerPlankPreparation*(L: PState) =
  ## Use the same preparation decisions for roads, building joinery, and repair.
  L.register("nativePlankContinuation", luaPlankContinuation)
  L.register("nativePlankInputNeed", luaPlankInputNeed)
  L.register("nativePlankInputProblem", luaPlankInputProblem)
  L.register("nativePlankHandoff", luaPlankHandoff)
