## Push the fixed recipe planning results into the Lua action adapter.

import
  std/tables,
  ../[crafting_skills, lua53]

proc itemCounts*(L: PState; index: cint): Table[string, int] =
  ## Read the observed item identities and integer quantities in a Lua ledger.
  if L.kind(index) != TTABLE: return
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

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
