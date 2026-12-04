## Present the same typed recipe contract to the survival skill adapter.

import
  std/json,
  jsony,
  ../[lua53, lua_fields],
  recipes

proc pushLuaValue(L: PState, constraint: Constraint) =
  ## Preserve actual shaped gaps and allow Forge's open-ended ingredient serializers.
  if constraint == nil:
    L.pushnil()
    return
  case constraint.kind
  of ckItem, ckTag:
    L.createtable(0, 1)
    L.pushstring(constraint.identifier)
    let field = if constraint.kind == ckItem: cstring"item" else: cstring"tag"
    L.setfield(-2, field)
  of ckAlternatives:
    L.createtable(constraint.alternatives.len.cint, 0)
    for index, entry in constraint.alternatives:
      L.pushLuaValue(entry)
      L.seti(-2, index + 1)
  of ckSerializer:
    L.pushJson(fromJson(string(constraint.data), JsonNode))

proc pushRecipeRead*(L: PState, answer: RecipeRead) =
  ## Transfer known ingredients, observed fuel and recipe facts without a JSON tree.
  L.pushRecord(answer)
