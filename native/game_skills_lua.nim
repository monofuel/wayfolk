## Adapt Minecraft observations from Lua tables to shared Nim skill decisions.

import
  std/[json, options, sets, tables],
  jsony,
  crafting_skills, lua53, lua_values, tree_skills

proc textField(L: PState, idx: cint, name: cstring): string =
  ## Read a string field from a Lua observation.
  discard L.getfield(idx, name)
  if L.kind(-1) == TSTRING: result = L.toString(-1)
  L.pop()

proc intField(L: PState, idx: cint, name: cstring): Option[int] =
  ## Retain missing numeric observations as unknown.
  discard L.getfield(idx, name)
  if L.kind(-1) == TNUMBER: result = some(L.toInt(-1).int)
  L.pop()

proc numberField(L: PState, idx: cint, name: cstring): float =
  ## Read an actor coordinate, including its fractional position.
  discard L.getfield(idx, name)
  result = L.toNumber(-1)
  L.pop()

proc boolField(L: PState, idx: cint, name: cstring): bool =
  ## Only the actual Lua boolean true confirms a fact.
  discard L.getfield(idx, name)
  result = L.kind(-1) == TBOOLEAN and L.toBool(-1)
  L.pop()

proc provenFalse(L: PState, idx: cint, name: cstring): bool =
  ## Treat only an explicit false as a failed observation.
  discard L.getfield(idx, name)
  result = L.kind(-1) == TBOOLEAN and not L.toBool(-1)
  L.pop()

proc cellAt(L: PState, idx: cint): TreeCell =
  ## Read the coordinates of a game block observation.
  TreeCell(x: L.intField(idx, "x").get, y: L.intField(idx, "y").get, z: L.intField(idx, "z").get)

proc pushCell(L: PState, cell: TreeCell) =
  ## Return a selected block cell to the Lua action adapter.
  L.createtable(0, 3)
  L.pushinteger(cell.x)
  L.setfield(-2, "x")
  L.pushinteger(cell.y)
  L.setfield(-2, "y")
  L.pushinteger(cell.z)
  L.setfield(-2, "z")

proc readCrown(L: PState, idx: cint): TreeCrown =
  ## Restore the selected footprint and top from either actor's tree state.
  let idx = L.absIndex(idx)
  result.base = L.cellAt(idx)
  let height = L.intField(idx, "height").get(L.intField(idx, "logs").get(1))
  result.top = L.intField(idx, "top").get(result.base.y + height - 1)
  if L.getfield(idx, "cells") == TTABLE:
    let columns = L.absIndex(-1)
    L.pushnil()
    while L.next(columns) != 0:
      result.columns.add TrunkColumn(base: L.cellAt(-1), top: L.intField(-1, "top"))
      L.pop()
  L.pop()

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
  L.pushJson(fromJson(toJson(grouped), JsonNode))
  1

proc itemCounts(L: PState, idx: cint): Table[string, int] =
  ## Read observed only item counts from a Lua ledger.
  L.pushnil()
  while L.next(idx) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

proc luaCraftPlan(L: PState): cint {.cdecl.} =
  ## Plan ingredient use against the actor's supplied ordinary-inventory ledger.
  let plan = planCraft(L.readRecipe(1), L.toInt(2).int, L.itemCounts(3), L.toString(5), L.toBool(4))
  if plan.isSome: L.pushJson(fromJson(toJson(plan.get), JsonNode))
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
    L.pushJson(fromJson(toJson(choice.plan.get()), JsonNode))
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

proc registerGameSkills*(L: PState) =
  ## Expose common skill decisions to both engine policies.
  L.register("nativeTreeRoots", luaTreeRoots)
  L.register("nativeTreeNearRoots", luaTreeNearRoots)
  L.register("nativeTreeRay", luaTreeRay)
  L.register("nativeTreeLift", luaTreeLift)
  L.register("nativeCraftIngredients", luaCraftIngredients)
  L.register("nativeCraftPlan", luaCraftPlan)
  L.register("nativeChooseRecipe", luaChooseRecipe)
  L.register("nativeRecipeCandidates", luaRecipeCandidates)
