## Present decoded host observations to Lua callbacks.

import
  std/[json, options, strutils],
  jsony,
  ../[lua53, lua_fields],
  query_answers

proc pushLegacy(L: PState, results: string) =
  ## Push JSON or legacy block-scan strings onto the Lua stack.
  if results.startsWith("{"):
    L.pushJson(fromJson(results, JsonNode))
    return
  let scan = readBlockScan(results)
  if scan.error.isSome: L.pushbool(false)
  else: L.pushRecord(scan.rows)

proc pushWorldReply*(L: PState, reply: WorldReply) =
  ## Push a typed host observation onto the Lua stack.
  case reply.kind
  of wrLegacy: L.pushLegacy(reply.legacy)
  of wrPath: L.pushRecord(reply.path)
  of wrInventory: L.pushRecord(reply.inventory)
  of wrIngredients: L.pushRecord(reply.ingredients)
  of wrDestinations: L.pushRecord(reply.destinations)
  of wrBlock: L.pushRecord(reply.blockAnswer)
  of wrCraft: L.pushRecord(reply.craft)
  of wrRecipe: L.pushJson(fromJson(toJson(reply.recipe), JsonNode))
  of wrSurvival: L.pushRecord(reply.survival)
  of wrLivestock: L.pushRecord(reply.livestock)
  of wrHeldUse: L.pushRecord(reply.heldUse)
  of wrAttack: L.pushRecord(reply.attack)
  of wrName: L.pushRecord(reply.name)
  of wrBlockScan:
    if reply.scan.error.isSome: L.pushbool(false)
    else:
      L.pushRecord(reply.scan.rows)
      if reply.scan.complete.isSome:
        L.pushbool(reply.scan.complete.get()); L.setfield(-2, "complete")
      if reply.scan.truncated.isSome:
        L.pushbool(reply.scan.truncated.get()); L.setfield(-2, "truncated")
      if reply.scan.scope.isSome:
        L.pushstring(reply.scan.scope.get()); L.setfield(-2, "scope")
