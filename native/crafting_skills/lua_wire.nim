## Read observed recipe data and write the typed planning results for actions.

import
  std/[options, sets, tables],
  ../[crafting_skills, lua53, lua_fields, lua_values],
  ./[chain_planner, materials]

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

proc readRecipe*(L: PState, idx: cint): CraftRecipe =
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

proc readRecipeObservation*(L: PState, index: cint): RecipeObservation =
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

proc luaBuildingMaterialStock*(L: PState): cint {.cdecl.} =
  ## Translate a settled ordinary withdrawal into ready, missing or unavailable stock.
  let
    remaining = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
    problem = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  L.pushRecord(materialStockReceipt(L.toString(1), remaining, problem))
  1

proc luaBuildingMaterialTarget*(L: PState): cint {.cdecl.} =
  ## Take the confirmed ordinary output count for the same retained input.
  let current = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  L.pushRecord(materialCraftTarget(L.intField(1, "count").get(0), L.textField(1, "ingredient"),
    L.textField(2, "item"), current))
  1

proc itemCounts*(L: PState; index: cint): Table[string, int] =
  ## Read the observed item identities and integer quantities in a Lua ledger.
  if L.kind(index) != TTABLE: return
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

proc readCraftStep*(L: PState; index: cint): CraftStep =
  ## Read the fields needed by the executor's output and future ingredient budget.
  let row = L.absIndex(index)
  result.item = L.textField(row, "item")
  let gather = L.intField(row, "gather")
  if gather.isSome:
    result.gather = gather.get()
  else:
    discard L.getfield(row, "use")
    result.plan = some(CraftPlan(batches: L.intField(row, "batches").get(0),
      output_count: L.intField(row, "output_count").get(0), table: L.boolField(row, "table"),
      use: L.itemCounts(L.absIndex(-1))))
    L.pop()

proc readCraftSteps*(L: PState; rows: cint; first: int): seq[CraftStep] =
  ## Read the ordered suffix of a searched recipe plan without rewriting its source rows.
  let list = L.absIndex(rows)
  var index = first
  while L.geti(list, index) == TTABLE:
    result.add L.readCraftStep(-1)
    L.pop()
    inc index
  L.pop()

proc luaShellCraftSteps*(L: PState): cint {.cdecl.} =
  ## Admit the full chain before crafting, with output counts and future inputs for each original step.
  L.pushRecord(materialCraftSteps(L.readCraftSteps(1, 1)))
  1

proc luaShellCraftTarget*(L: PState): cint {.cdecl.} =
  ## Use the fresh ordinary count and the admitted step's output quantity.
  let current = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  L.pushRecord(ordinaryMaterialTarget(L.intField(1, "outputCount").get(0), current))
  1

proc pushItemMap*[T: bool | int | string](L: PState, items: Table[string, T]) =
  ## Write observed item identities and their typed values directly.
  L.createtable(0, items.len.cint)
  for name, value in items:
    when T is bool: L.pushbool(value)
    elif T is int: L.pushinteger(value)
    else: L.pushstring(value)
    L.setfield(-2, name.cstring)

proc pushIngredients*(L: PState, ingredients: openArray[Ingredient]) =
  ## Preserve each observed ingredient group and any container remainders.
  L.createtable(ingredients.len.cint, 0)
  for index, part in ingredients:
    L.createtable(0, 5)
    L.pushstring(part.label)
    L.setfield(-2, "label")
    L.pushinteger(part.per)
    L.setfield(-2, "per")
    L.pushItemMap(part.accepted)
    L.setfield(-2, "accepted")
    L.pushItemMap(part.remainders)
    L.setfield(-2, "remainders")
    L.pushbool(part.unknown)
    L.setfield(-2, "unknown")
    L.seti(-2, index + 1)

proc pushCraftPlan*(L: PState, plan: CraftPlan) =
  ## Write a plan with its actual ledgers and missing groups, including empty tables.
  L.createtable(0, 8)
  L.pushstring(plan.recipe)
  L.setfield(-2, "recipe")
  L.pushinteger(plan.batches)
  L.setfield(-2, "batches")
  L.pushinteger(plan.output_count)
  L.setfield(-2, "output_count")
  L.pushItemMap(plan.use)
  L.setfield(-2, "use")
  L.createtable(plan.missing.len.cint, 0)
  for index, shortage in plan.missing:
    L.createtable(0, 3)
    L.pushstring(shortage.label)
    L.setfield(-2, "label")
    L.pushinteger(shortage.count)
    L.setfield(-2, "count")
    L.pushItemMap(shortage.accepted)
    L.setfield(-2, "accepted")
    L.seti(-2, index + 1)
  L.setfield(-2, "missing")
  L.pushItemMap(plan.remainders)
  L.setfield(-2, "remainders")
  L.pushbool(plan.table)
  L.setfield(-2, "table")
  L.pushbool(plan.incomplete)
  L.setfield(-2, "incomplete")

proc luaBuildingMaterialRecipe*(L: PState): cint {.cdecl.} =
  ## Plan the live recipe and preserve its exact ordinary input count and raw source observation.
  let
    observed = L.readRecipeObservation(1)
    registered = L.kind(1) == TTABLE and not L.provenFalse(1, "registered_item")
    decision = materialRecipeWork(observed, L.toString(2), L.toString(3), L.toInt(4).int, registered)
  if decision.work.isNone:
    L.pushnil()
    L.pushstring(decision.problem)
    return 2
  let work = decision.work.get()
  discard L.getfield(1, "recipes")
  let source = L.gettop()
  L.createtable(0, 5)
  L.pushstring(work.item)
  L.setfield(-2, "item")
  L.pushstring(work.ingredient)
  L.setfield(-2, "ingredient")
  L.pushinteger(work.count)
  L.setfield(-2, "count")
  L.pushinteger(work.units)
  L.setfield(-2, "units")
  L.pushCraftPlan(work.plan)
  discard L.geti(source, work.recipeIndex + 1)
  L.setfield(-2, "source")
  L.setfield(-2, "plan")
  1
