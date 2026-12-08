## Adapt the current carried stack metadata and loaded recipe supply observations.

import
  std/[options, sets, strutils, tables],
  ../[lua53, lua_fields, lua_values],
  ./recipe_budget

proc readCarriedStock*(L: PState; rows: cint): seq[CarriedStockEntry] =
  ## Read physical slots in their observed order without inventing missing item metadata.
  var i = 1
  while L.geti(rows, i) == TTABLE:
    let row = L.absIndex(-1)
    var entry = CarriedStockEntry(item: L.textField(row, "item"), count: L.intField(row, "count").get(0))
    if L.getfield(row, "metadata") == TTABLE:
      if L.getfield(-1, "custom") == TBOOLEAN: entry.ordinary = some(not L.toBool(-1))
      L.pop()
    L.pop()
    if entry.item != "": result.add entry
    L.pop()
    inc i
  L.pop()

proc luaCarriedStock(L: PState): cint {.cdecl.} =
  ## Keep missing custom metadata distinct from an observed named stack.
  L.pushRecord(carriedStock(L.readCarriedStock(1)))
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

proc recipeAmount(L: PState, observer: cint, item: string): Option[int] =
  ## Call a synchronous actor observation without holding a snapshot across world IO.
  L.pushvalue(observer)
  L.pushstring(item)
  let issue = L.call(1, 1)
  if issue != "": raise newException(LuaError, issue)
  if L.kind(-1) == TNUMBER: result = some(L.toInt(-1).int)
  L.pop()

proc loadedRecipeCounts*(L: PState, index: cint): Table[string, int] =
  ## Take the observed census counts while retaining item names with zero available stock.
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
      result[L.toString(-2)] = L.intField(-1, "count").get(0)
    L.pop()

proc luaRequestRecipeBudget(L: PState): cint {.cdecl.} =
  ## Use the request's existing commitment observer over this actual inventory and loaded census.
  let
    kind = L.toString(4)
    hasToolFloor = L.getfield(5, "reserveTool") == TFUNCTION
    mode = recipeReserveMode(kind, hasToolFloor)
    source = if kind == "craft" and mode != reserveTool: "craft" else: $mode
  L.pop()
  discard L.getfield(5, source.cstring)
  let observer = L.absIndex(-1)

  proc retained(item: string): int =
    ## Read the current caller-owned commitment without starting any game action.
    L.recipeAmount(observer, item).get(0)

  let budget = requestRecipeBudget(carriedStock(L.readCarriedStock(1)), L.loadedRecipeCounts(2),
    L.toString(3), mode, retained)
  if budget.isNone: return 0
  let observed = budget.get()
  L.pushRecord(observed.available)
  L.pushRecord(observed.names)
  2

proc luaFieldFurnaceMaterialBudget(L: PState): cint {.cdecl.} =
  ## Transfer the confirmed ordinary slot and loaded census observations to the furnace budget.
  proc retained(item: string): int =
    ## Read the caller's current reserve while using this exact observation.
    L.recipeAmount(3, item).get()

  L.pushRecord(fieldFurnaceMaterialBudget(L.readCarriedStock(1), L.loadedRecipeCounts(2), retained))
  1

proc luaShellRecipeBudget(L: PState): cint {.cdecl.} =
  ## Budget the observed ordinary ingredients and leave the target shell material for placement.
  proc retained(item: string): int =
    ## Read the shell's current reserve without yielding inside a native binding.
    L.recipeAmount(4, item).get()

  let budget = requestRecipeBudget(carriedStock(L.readCarriedStock(1)), L.loadedRecipeCounts(2),
    L.toString(3), reserveCombined, retained)
  if budget.isNone: return 0
  L.pushRecord(budget.get().available)
  1

proc luaWorkshopStockBalance(L: PState): cint {.cdecl.} =
  ## Split known ordinary stock between usable carried items and holds still left in storage.
  L.pushRecord(workshopStockBalance(L.toWholeNumber(1).int, L.toWholeNumber(2).int))
  1

proc luaCharcoalCarriedLogs(L: PState): cint {.cdecl.} =
  ## Select from the latest slot observations and the synchronous workshop reserve reader.
  proc reserve(item: string): Option[int] =
    ## Read the existing material commitment for this family in the current actor snapshot.
    L.recipeAmount(3, item)

  let choice = charcoalCarriedLogs(L.readCarriedStock(1), L.toInt(2).int, reserve)
  if choice.item == "":
    L.pushnil()
    L.pushnil()
    if choice.issue.len > 0: L.pushstring(choice.issue)
    else: L.pushnil()
    return 3
  L.pushstring(choice.item)
  L.pushinteger(choice.count)
  2

proc luaObservedRecipeBudget(L: PState): cint {.cdecl.} =
  ## Combine live ordinary counts, observed loaded supplies and the caller's existing reserve floor.
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE or L.kind(3) != TFUNCTION or L.kind(4) != TFUNCTION:
    return 0
  var items: HashSet[string]
  var index = 1
  while L.geti(1, index) == TTABLE:
    let item = L.textField(L.gettop(), "item")
    if item != "": items.incl item
    L.pop()
    inc index
  L.pop()
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-2) == TSTRING: items.incl L.toString(-2)
    L.pop()
  let woodOutput = L.toString(5)
  var stocks: Table[string, RecipeStock]
  for item in items:
    if woodOutput != "" and
        (item == woodOutput or not (item == "stick" or item.endsWith("_planks") or item.endsWith("_log"))):
      continue
    let carried = L.recipeAmount(3, item)
    if carried.isNone: return 0
    let retained = L.recipeAmount(4, item)
    if retained.isNone: return 0
    let stored = if L.getfield(2, item.cstring) == TTABLE: L.intField(-1, "count").get(0) else: 0
    L.pop()
    stocks[item] = RecipeStock(carried: carried.get(), stored: stored, retained: retained.get())
  L.pushRecord(recipeStockBudget(stocks, reserveCombined))
  1

proc registerRecipeBudget*(L: PState) =
  ## Share exact recipe inventory decisions with the actor's bindings.
  L.register("nativeCarriedStock", luaCarriedStock)
  L.register("nativeRecipeReserveMode", luaRecipeReserveMode)
  L.register("nativeWorkingStockFloor", luaWorkingStockFloor)
  L.register("nativeRecipeStockBudget", luaRecipeStockBudget)
  L.register("nativeRequestRecipeBudget", luaRequestRecipeBudget)
  L.register("nativeFieldFurnaceMaterialBudget", luaFieldFurnaceMaterialBudget)
  L.register("nativeShellRecipeBudget", luaShellRecipeBudget)
  L.register("nativeObservedRecipeBudget", luaObservedRecipeBudget)
  L.register("nativeWorkshopStockBalance", luaWorkshopStockBalance)
  L.register("nativeCharcoalCarriedLogs", luaCharcoalCarriedLogs)
