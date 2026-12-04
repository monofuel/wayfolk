## Queue Lua's Minecraft observations and guarded interactions for the host.

import
  std/[json, locks, strutils, tables],
  ../[lua53, lua_values],
  ./actors

type
  QueryReq* = object
    id*: int
    folk*, kind*, name*: string
    radius*: int

const
  MaxQueryRadius = 24

var
  worldRequests*: seq[QueryReq]
  nextQueryId* = 1
  eventLock*: Lock
  snapshotSerial*: uint64
  outstanding*: Table[int, string]

proc luaFindBlocks(L: PState): cint {.cdecl.} =
  ## query.findBlocks(name, radius, after=nil) -> request id; on_query reply.
  ## `after` is a previously observed "x,y,z" cursor, not a query centre.
  if L.kind(1) != TSTRING or L.toString(1).len > 256 or worldRequests.len >= 64:
    raise newException(ValueError, "invalid block query or too many queued queries")
  var name=L.toString(1)
  if L.gettop()>=3 and L.kind(3)!=TNIL:
    if L.kind(3)!=TSTRING:raise newException(ValueError,"invalid observed block cursor")
    let after=L.toString(3)
    let parts=after.split(',')
    if parts.len!=3:raise newException(ValueError,"invalid observed block cursor")
    for part in parts:
      let coordinate=parseBiggestInt(part)
      if coordinate<low(int32) or coordinate>high(int32):raise newException(ValueError,"invalid observed block cursor")
    name= $(%*{"pattern":name,"after":after})
    if name.len>256:raise newException(ValueError,"block query exceeds payload limit")
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: "findBlocks",
      name: name, radius: clamp(L.toInt(2, 16).int, 1, MaxQueryRadius))
    outstanding[id] = cur.name
  L.pushinteger(id)
  1

proc luaRegion(L: PState): cint {.cdecl.} =
  ## query.region(x1, y1, z1, x2, y2, z2) -> request id; on_query gets every
  ## non-air block in the box as {x, y, z, block}. At most 16x16x16.
  if worldRequests.len >= 64:
    raise newException(ValueError, "too many queued region queries")
  let id = nextQueryId
  inc nextQueryId
  var box: seq[string]
  for i in 1 .. 6:
    box.add $L.toInt(cint(i))
  for i in 1 .. 3:
    if abs(parseBiggestInt(box[i - 1]) - parseBiggestInt(box[i + 2])) >= 16:
      raise newException(ValueError, "region sides must be at most 16 blocks")
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: "region", name: box.join(","))
    outstanding[id] = cur.name
  L.pushinteger(id)
  1

proc enqueueInteraction(L: PState, kind, payload: string): cint =
  ## Queue a bounded world request without waiting for Java on the game tick.
  if worldRequests.len >= 64 or payload.len > 4096:
    raise newException(ValueError, "world interaction exceeds queue or payload limit")
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: kind, name: payload)
    outstanding[id] = cur.name
  L.pushinteger(id)
  1

proc luaInspect(L: PState): cint {.cdecl.} =
  ## Request block state and container contents at bounded world coordinates.
  let payload = %*{"x": L.toInt(1), "y": L.toInt(2), "z": L.toInt(3)}
  if L.gettop() >= 4 and L.kind(4) != TNIL:
    payload["storageId"] = %L.toString(4)
  L.enqueueInteraction("inspect", $payload)

proc luaInspectInventory(L: PState): cint {.cdecl.} =
  ## Request current carried stack metadata without changing the snapshot ABI.
  L.enqueueInteraction("inventory", "")

proc luaChestDestinations(L: PState): cint {.cdecl.} =
  ## Request loaded chest coordinates and any titles from Minecraft.
  L.enqueueInteraction("chestDestinations", "{}")

proc luaSurvival(L:PState):cint {.cdecl.} =
  ## Observe actual equipment, food, health and nearby hostile mobs.
  L.enqueueInteraction("survival", "")

proc luaLivestock(L:PState):cint {.cdecl.} =
  ## Observe bounded loaded cows, sheep and chickens without claiming ownership.
  L.enqueueInteraction("livestock", "")

proc luaVillagers(L:PState):cint {.cdecl.} =
  ## Observe visible loaded villagers without opening or generating trades.
  L.enqueueInteraction("villagers", "")

proc luaVillagerOffers(L:PState):cint {.cdecl.} =
  ## Explicit ordinary menu interaction, not a passive or remote observation.
  let id=L.toNumber(1)
  let uuid=L.toString(2)
  if id<1 or id>float64(int32.high) or float64(int64(id))!=id or uuid.len!=36:
    raise newException(ValueError,"a reached trader's observed integer id and UUID are required")
  L.enqueueInteraction("villagerOffers",$(%*{"id":int64(id),"uuid":uuid}))

proc luaVillagerTrade(L:PState):cint {.cdecl.} =
  ## One owned slot-specific purchase; Java revalidates the actual vanilla menu.
  let payload=L.toJson(1)
  if payload.kind!=JObject: raise newException(ValueError,"trade plan must be an object")
  L.enqueueInteraction("villagerTrade",$payload)

proc luaVillagerTradeResolve(L:PState):cint {.cdecl.} =
  ## Ordered receipt recovery/cancellation; never opens or buys from a shop.
  let plan=L.toJson(1)
  if plan.kind!=JObject: raise newException(ValueError,"retained trade plan must be an object")
  L.enqueueInteraction("villagerTradeResolve",$(%*{"plan":plan,"cancel":L.toBool(2)}))

proc luaVillagerTradeLatest(L:PState):cint {.cdecl.} =
  ## Read the own player's terminal predecessor; unknown outcomes refuse.
  L.enqueueInteraction("villagerTradeResolve","{\"latest\":true}")

proc luaUseHeld(L:PState):cint {.cdecl.} =
  ## Use a selected held armor or food item through normal Minecraft mechanics.
  let payload=L.toJson(1)
  if payload.kind!=JObject: raise newException(ValueError,"held item use must be an object")
  L.enqueueInteraction("useHeld",$payload)

proc luaAttackEntity(L:PState):cint {.cdecl.} =
  ## Request a normal charged melee swing against a visible nearby hostile.
  let number=L.toNumber(1)
  if number<1 or number>float64(int32.high): raise newException(ValueError,"invalid hostile entity id")
  let id=int64(number)
  if float64(id)!=number: raise newException(ValueError,"hostile entity id must be an integer")
  L.enqueueInteraction("attackEntity",$(%*{"id":id}))

proc luaMinecraftPath(L: PState): cint {.cdecl.} =
  ## Ask Minecraft's server-thread pathfinder for collision-aware walking nodes.
  let payload=L.toJson(1)
  if payload.kind!=JObject: raise newException(ValueError,"path query requires an object")
  L.enqueueInteraction("path",$payload)

proc luaRecipe(L: PState): cint {.cdecl.} =
  ## Request fixed recipes for an exact item from the server's active recipe manager.
  let payload = L.toJson(1)
  if payload.kind != JObject or payload{"item"}.isNil or payload["item"].kind != JString:
    raise newException(ValueError, "recipe query needs an exact item")
  L.enqueueInteraction("recipe", $payload)

proc luaCraftRecipe(L: PState): cint {.cdecl.} =
  ## Request one batch of an exact crafting recipe using only listed carried items.
  let payload = L.toJson(1)
  if payload.kind != JObject or payload{"recipe"}.isNil or payload{"output"}.isNil or
      payload{"use"}.isNil or payload["use"].kind != JObject:
    raise newException(ValueError, "craft request needs a recipe, output and ingredient allowance")
  L.enqueueInteraction("craft", $payload)

proc waitingExact*(folk: Folk): bool =
  ## Java drains after the current world snapshot. Neither dequeuing nor
  ## answering a transfer makes that snapshot safe for reconciliation.
  folk.exactQuery != 0 and (folk.exactQuery in outstanding or folk.snapshotAt <= folk.exactAnsweredAt or
    folk.snapshotAt != snapshotSerial)

proc luaExactReady(L: PState): cint {.cdecl.} =
  ## Poll only this folk's guarded write without retaining abandoned Lua events.
  let ready = not cur.waitingExact()
  if L.gettop() == 0: L.pushbool(ready)
  elif ready and L.toInt(1).int == cur.exactQuery and cur.exactReply != nil: L.pushJson(cur.exactReply)
  else: L.pushnil()
  1

proc luaInteract(L: PState): cint {.cdecl.} =
  ## Request a survival interaction; Java checks reach and the current block.
  let payload = L.toJson(1)
  if payload.kind != JObject:
    raise newException(ValueError, "world interaction must be an object")
  if payload.hasKey("exactStack"):
    let receipt = cur.memory{"__transfer"}
    if not L.toBool(2) or cur.memory{"__remote"}.getBool() or cur.waitingExact() or
        payload{"action"}.getStr() != "transfer" or receipt{"handler"}.getStr() != "food_consolidation" or
        receipt{"schema"}.getInt() != 1 or receipt{"exactMoved"} != %false or
        payload{"exactStack"} != receipt{"payload"}{"exactStack"}:
      raise newException(ValueError, "exact food transfers require a compatible pending custody receipt")
    for field in ["item", "direction", "count", "slot", "fromSlot", "requirePlain"]:
      if payload{field} != receipt{field}:
        raise newException(ValueError, "exact food transfer disagrees with its custody receipt")
    for axis in ["x", "y", "z"]:
      if payload{axis} != receipt{"target"}{axis}:
        raise newException(ValueError, "exact food transfer disagrees with its custody target")
    result = L.enqueueInteraction("interact", $payload)
    cur.exactQuery = L.toInt(-1).int
    cur.exactReply = nil
    return
  L.enqueueInteraction("interact", $payload)

proc luaChooseName(L: PState): cint {.cdecl.} =
  ## Ask the server to apply a name, retaining the bot's stable UUID and identity.
  let name=L.toString(1)
  if name.len notin 1..16 or not name.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_'}):
    raise newException(ValueError,"name must be 1-16 letters, numbers or underscores")
  L.enqueueInteraction("chooseName",name)

proc pendingQueries*(): int =
  ## Count server reads and actions still waiting for the host to take them.
  withLock eventLock:
    result = worldRequests.len

proc takeQuery*(): QueryReq =
  ## Remove the next request under the shared event lock.
  withLock eventLock:
    if worldRequests.len > 0:
      result = worldRequests[0]
      worldRequests.delete(0)

proc registerQueries*(L: PState) =
  ## Expose the host's observed world and interaction callbacks to an actor.
  L.createtable(0, 4)
  L.setFn("findBlocks", luaFindBlocks)
  L.setFn("region", luaRegion)
  L.setFn("inspect", luaInspect)
  L.setFn("chestDestinations", luaChestDestinations)
  L.setFn("interact", luaInteract)
  L.setFn("exactReady", luaExactReady)
  L.setFn("recipe", luaRecipe)
  L.setFn("craft", luaCraftRecipe)
  L.setFn("chooseName",luaChooseName)
  L.setFn("inventory",luaInspectInventory)
  L.setFn("survival",luaSurvival)
  L.setFn("livestock",luaLivestock)
  L.setFn("villagers",luaVillagers)
  L.setFn("villagerOffers",luaVillagerOffers)
  L.setFn("villagerTrade",luaVillagerTrade)
  L.setFn("villagerTradeResolve",luaVillagerTradeResolve)
  L.setFn("villagerTradeLatest",luaVillagerTradeLatest)
  L.setFn("useHeld",luaUseHeld)
  L.setFn("attackEntity",luaAttackEntity)
  L.setFn("path",luaMinecraftPath)
  L.setglobal("query")
