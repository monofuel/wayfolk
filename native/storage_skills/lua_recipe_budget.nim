## Adapt the current carried stack metadata and loaded recipe supply observations.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ./recipe_budget

proc luaCarriedStock(L: PState): cint {.cdecl.} =
  ## Keep missing custom metadata distinct from an observed named stack.
  var entries: seq[CarriedStockEntry]
  var i = 1
  while L.geti(1, i) == TTABLE:
    let row = L.absIndex(-1)
    var entry = CarriedStockEntry(item: L.textField(row, "item"), count: L.intField(row, "count").get(0))
    if L.getfield(row, "metadata") == TTABLE:
      if L.getfield(-1, "custom") == TBOOLEAN: entry.ordinary = some(not L.toBool(-1))
      L.pop()
    L.pop()
    if entry.item != "": entries.add entry
    L.pop()
    inc i
  L.pop()
  L.pushRecord(carriedStock(entries))
  1

proc luaRecipeReserveMode(L: PState): cint {.cdecl.} =
  ## Decide which observed holdings the caller must include.
  L.pushRecord(recipeReserveMode(L.toString(1), L.toBool(2)))
  1

proc luaWorkingStockFloor(L: PState): cint {.cdecl.} =
  L.pushinteger(workingStockFloor(L.toString(1)))
  1

proc luaRecipeStockBudget(L: PState): cint {.cdecl.} =
  ## Read already observed amounts and apply the recipe's reserve mode.
  var stocks: Table[string, RecipeStock]
  L.pushnil()
  while L.next(1) != 0:
    let row = L.absIndex(-1)
    stocks[L.toString(-2)] = RecipeStock(carried: L.intField(row, "carried").get(0),
      stored: L.intField(row, "stored").get(0), retained: L.intField(row, "retained").get(0))
    L.pop()
  let mode = if L.toString(2) == "reserveCarried": reserveCarried else: reserveCombined
  L.pushRecord(recipeStockBudget(stocks, mode))
  1

proc registerRecipeBudget*(L: PState) =
  ## Share exact recipe inventory decisions with the actor's bindings.
  L.register("nativeCarriedStock", luaCarriedStock)
  L.register("nativeRecipeReserveMode", luaRecipeReserveMode)
  L.register("nativeWorkingStockFloor", luaWorkingStockFloor)
  L.register("nativeRecipeStockBudget", luaRecipeStockBudget)
