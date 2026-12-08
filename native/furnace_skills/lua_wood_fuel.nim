## Adapt the actor's observed wood stock and recipe to the shared fuel planner.

import
  std/options,
  ../[lua53, lua_fields],
  ../crafting_skills/lua_wire,
  ../storage_skills/lua_recipe_budget,
  ./wood_fuel

proc luaFieldWoodFuelNames(L: PState): cint {.cdecl.} =
  ## Read actual wood families while keeping named or unknown stacks out of the candidate set.
  L.pushRecord(fieldWoodFuelNames(L.readCarriedStock(1), L.loadedRecipeCounts(2)))
  1

proc luaWoodFuelLog(L: PState): cint {.cdecl.} =
  ## Provide the corresponding log probe for the live plank recipe lookup.
  L.pushstring(woodFuelLog(L.toString(1)))
  1

proc luaWoodFuelFetch(L: PState): cint {.cdecl.} =
  ## Return the next bounded withdrawal deficit after the current actor observation.
  L.pushRecord(woodFuelFetch(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc woodFuelCount(L: PState, index: cint): Option[int] =
  ## Keep missing ordinary stack metadata separate from a proved zero.
  if L.kind(index) == TNUMBER: some(L.toInt(index).int) else: none(int)

proc luaWoodFuelFetchProgress(L: PState): cint {.cdecl.} =
  ## Reconcile positive withdrawal with the actual ordinary and available counts.
  L.pushbool(woodFuelFetchProgress(L.toInt(1).int, L.toInt(2).int, L.woodFuelCount(3), L.woodFuelCount(4)))
  1

proc luaPlanWoodFuelConversion(L: PState): cint {.cdecl.} =
  ## Return either an exact log target or the plan for the observed recipe and refreshed stock.
  let
    registered = L.kind(1) == TTABLE and not L.provenFalse(1, "registered_item")
    problem = if L.kind(7) == TSTRING: some(L.toString(7)) else: none(string)
    decision = woodFuelConversion(L.readRecipeObservation(1), registered, L.toString(2), L.toInt(3).int,
      L.toInt(4).int, L.toInt(5).int, L.toBool(6), problem)
  var sources: cint
  if decision.plan.isSome:
    discard L.getfield(1, "recipes")
    sources = L.gettop()
  L.createtable(0, 4)
  L.pushRecord(decision.logs)
  L.setfield(-2, "logs")
  L.pushinteger(decision.outputCount)
  L.setfield(-2, "outputCount")
  if decision.problem != "":
    L.pushstring(decision.problem)
    L.setfield(-2, "problem")
  if decision.plan.isSome:
    L.pushCraftPlan(decision.plan.get())
    discard L.geti(sources, decision.recipeIndex + 1)
    L.setfield(-2, "source")
    L.setfield(-2, "plan")
  1

proc registerWoodFuel*(L: PState) =
  ## Expose ordinary wood-fuel planning while keeping world actions in the actor adapter.
  L.register("nativeFieldWoodFuelNames", luaFieldWoodFuelNames)
  L.register("nativeWoodFuelLog", luaWoodFuelLog)
  L.register("nativeWoodFuelFetch", luaWoodFuelFetch)
  L.register("nativeWoodFuelFetchProgress", luaWoodFuelFetchProgress)
  L.register("nativePlanWoodFuelConversion", luaPlanWoodFuelConversion)
