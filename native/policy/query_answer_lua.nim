## Present decoded host observations to the Lua skill that requested them.

import
  std/[json, strutils],
  jsony,
  ../[lua53, lua_fields],
  ../observations/recipe_lua,
  ./[game_view, query_answers]

proc pushLegacy(L: PState, results: string) =
  ## Keep open query payloads and older coordinate lists at their original boundary.
  if results.startsWith("{"):
    L.pushJson(fromJson(results, JsonNode))
    return
  if results.startsWith("error:"):
    L.pushbool(false)
    return
  L.createtable(0, 0)
  var n = 1
  for part in results.split(';'):
    let c = part.split(',')
    if c.len notin 3..4: continue
    try:
      L.createtable(0, 4)
      L.setInt("x", parseInt(c[0]))
      L.setInt("y", parseInt(c[1]))
      L.setInt("z", parseInt(c[2]))
      if c.len == 4:
        L.pushstring(c[3])
        L.setfield(-2, "block")
      L.seti(-2, n)
      inc n
    except ValueError:
      L.pop()

proc pushWorldReply*(L: PState, reply: WorldReply) =
  ## Avoid serializing a known observation again before using its fields.
  case reply.kind
  of wrLegacy: L.pushLegacy(reply.legacy)
  of wrPath: L.pushRecord(reply.path)
  of wrInventory: L.pushRecord(reply.inventory)
  of wrIngredients: L.pushRecord(reply.ingredients)
  of wrDestinations: L.pushRecord(reply.destinations)
  of wrBlock: L.pushRecord(reply.blockAnswer)
  of wrCraft: L.pushRecord(reply.craft)
  of wrRecipe: L.pushRecipeRead(reply.recipe)
  of wrSurvival: L.pushRecord(reply.survival)
  of wrLivestock: L.pushRecord(reply.livestock)
  of wrVillagers: L.pushRecord(reply.villagers)
  of wrOffers: L.pushRecord(reply.offers)
  of wrTrade: L.pushRecord(reply.trade)
  of wrHeldUse: L.pushRecord(reply.heldUse)
  of wrAttack: L.pushRecord(reply.attack)
  of wrName: L.pushRecord(reply.name)
