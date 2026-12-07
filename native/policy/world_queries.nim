## Queue Lua's Minecraft observations and guarded interactions for the host.

import
  std/[json, locks, options, strutils, tables],
  ../[lua53, lua_fields],
  ../observations/queries,
  ../terrain_skills/pickup,
  ./[actors, block_interaction, block_pages, exact_transfer_reply, query_answers, query_payloads, query_wire]

export query_wire

type
  AwaitedQuery* = object
    folk*: string
    response*: WorldReplyKind

var
  worldRequests*: seq[QueryReq]
  nextQueryId* = 1
  eventLock*: Lock
  snapshotSerial*: uint64
  outstanding*: Table[int, AwaitedQuery]

proc luaFindBlocks(L: PState): cint {.cdecl.} =
  ## query.findBlocks(name, radius, after=nil) -> request id; on_query reply.
  ## A zero radius discovers matches in resident chunks.
  ## `after` is a previously observed "x,y,z" cursor, not a query centre.
  if L.kind(1) != TSTRING or L.toString(1).len > 256 or worldRequests.len >= 64:
    raise newException(ValueError, "invalid block query or too many queued queries")
  var payload=QueryPayload(shape: plainName, text: L.toString(1))
  if L.gettop()>=3 and L.kind(3)!=TNIL:
    if L.kind(3)!=TSTRING:raise newException(ValueError,"invalid observed block cursor")
    let after=L.toString(3)
    let parts=after.split(',')
    if parts.len!=3:raise newException(ValueError,"invalid observed block cursor")
    for part in parts:
      let coordinate=parseBiggestInt(part)
      if coordinate<low(int32) or coordinate>high(int32):raise newException(ValueError,"invalid observed block cursor")
    let page=BlockSearchPage(pattern: payload.text, after: after)
    payload=QueryPayload(shape: searchPage, page: page)
    if payload.encoded.len>256:raise newException(ValueError,"block query exceeds payload limit")
  let requestedRadius = L.toInt(2, 16).int
  let radius = if requestedRadius == 0: 0 else: clamp(requestedRadius, 1, int32.high.int)
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: "findBlocks", payload: payload, radius: radius)
    outstanding[id] = AwaitedQuery(folk: cur.name, response: wrBlockScan)
  L.pushinteger(id)
  1

proc luaRegion(L: PState): cint {.cdecl.} =
  ## query.region(x1, y1, z1, x2, y2, z2) -> request id; on_query gets every
  ## non-air block in the box as {x, y, z, block}. At most 16x16x16.
  if worldRequests.len >= 64:
    raise newException(ValueError, "too many queued region queries")
  let id = nextQueryId
  inc nextQueryId
  let box = RegionBox(low: BlockPosition(x: L.toInt(1).int, y: L.toInt(2).int, z: L.toInt(3).int),
    high: BlockPosition(x: L.toInt(4).int, y: L.toInt(5).int, z: L.toInt(6).int))
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: "region", payload: QueryPayload(shape: regionBox, region: box))
    outstanding[id] = AwaitedQuery(folk: cur.name, response: wrBlockScan)
  L.pushinteger(id)
  1

proc enqueueInteraction(L: PState, kind: string, payload: QueryPayload, radius = 0): cint =
  ## Queue a bounded world request without waiting for Java on the game tick.
  if worldRequests.len >= 64 or payload.encoded.len > 4096:
    raise newException(ValueError, "world interaction exceeds queue or payload limit")
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: kind, payload: payload, radius: radius)
    outstanding[id] = AwaitedQuery(folk: cur.name, response: answerKind(kind))
  L.pushinteger(id)
  1

proc luaInspect(L: PState): cint {.cdecl.} =
  ## Request block state and container contents at bounded world coordinates.
  var read = BlockRead(x: L.toInt(1), y: L.toInt(2), z: L.toInt(3))
  if L.gettop() >= 4 and L.kind(4) != TNIL:
    read.storageId = some(L.toString(4))
  L.enqueueInteraction("inspect", QueryPayload(shape: blockRead, blockLocation: read))

proc luaInspectInventory(L: PState): cint {.cdecl.} =
  ## Request current carried stack metadata without changing the snapshot ABI.
  L.enqueueInteraction("inventory", QueryPayload(shape: noPayload))

proc luaPickupDrops(L: PState): cint {.cdecl.} =
  ## Let the host filter observed item entities before applying its snapshot capacity.
  var request = PickupRead(radius: L.toNumber(1))
  if L.kind(2) == TTABLE:
    L.pushnil()
    while L.next(2) != 0:
      if L.kind(-2) == TSTRING and L.toBool(-1):
        request.items.add L.toString(-2)
      L.pop()
  if L.kind(3) == TTABLE:
    request.source = some(PickupSource(x: L.numberField(3, "x"), z: L.numberField(3, "z")))
  L.enqueueInteraction("pickupDrops", QueryPayload(shape: pickupRead, pickup: request))

proc luaChestDestinations(L: PState): cint {.cdecl.} =
  ## Request loaded chest coordinates and any titles from Minecraft.
  L.enqueueInteraction("chestDestinations", QueryPayload(shape: emptyPayload))

proc luaCraftIngredients(L: PState): cint {.cdecl.} =
  ## Request read-only ordinary ingredient stock from loaded chests in this level.
  L.enqueueInteraction("craftIngredients", QueryPayload(shape: emptyPayload))

proc luaWheatPlot(L: PState): cint {.cdecl.} =
  ## Read crop states for one page of a retained plot without moving the player.
  let wheat = WheatPlotReadRequest(x0: L.toInt(1).int, x1: L.toInt(2).int, y: L.toInt(3).int,
    z0: L.toInt(4).int, z1: L.toInt(5).int)
  L.enqueueInteraction("wheatPlot", QueryPayload(shape: observationRead,
    observation: ObservationQuery(kind: oqWheatPlot, wheat: wheat)))

proc luaSurvival(L:PState):cint {.cdecl.} =
  ## Observe actual equipment, food, health and nearby hostile mobs.
  L.enqueueInteraction("survival", QueryPayload(shape: noPayload))

proc luaLivestock(L:PState):cint {.cdecl.} =
  ## Observe bounded loaded cows, sheep and chickens without claiming ownership.
  L.enqueueInteraction("livestock", QueryPayload(shape: noPayload), if L.toBool(1): 0 else: NearbyEntityRadius)

proc luaVillagers(L:PState):cint {.cdecl.} =
  ## Observe visible loaded villagers without opening or generating trades.
  L.enqueueInteraction("villagers", QueryPayload(shape: noPayload), if L.toBool(1): 0 else: NearbyEntityRadius)

proc luaVillagerOffers(L:PState):cint {.cdecl.} =
  ## Explicit ordinary menu interaction, not a passive or remote observation.
  let id=L.toNumber(1)
  let uuid=L.toString(2)
  if id<1 or id>float64(int32.high) or float64(int64(id))!=id or uuid.len!=36:
    raise newException(ValueError,"a reached trader's observed integer id and UUID are required")
  L.enqueueInteraction("villagerOffers", QueryPayload(shape: entityRead, entity: EntityRead(id: int64(id), uuid: some(uuid))))

proc luaVillagerTrade(L:PState):cint {.cdecl.} =
  ## One owned slot-specific purchase; Java revalidates the actual vanilla menu.
  L.enqueueInteraction("villagerTrade", QueryPayload(shape: merchantTrade, trade: L.readMerchantTrade()))

proc luaVillagerTradeResolve(L:PState):cint {.cdecl.} =
  ## Ordered receipt recovery/cancellation; never opens or buys from a shop.
  let recovery = MerchantRecovery(plan: L.readMerchantTrade(), cancel: L.toBool(2))
  L.enqueueInteraction("villagerTradeResolve", QueryPayload(shape: merchantRecovery, recovery: recovery))

proc luaVillagerTradeLatest(L:PState):cint {.cdecl.} =
  ## Read the own player's terminal predecessor; unknown outcomes refuse.
  L.enqueueInteraction("villagerTradeResolve", QueryPayload(shape: latestMerchantReceipt, latest: LatestMerchantReceipt(latest: true)))

proc luaUseHeld(L:PState):cint {.cdecl.} =
  ## Use a selected held armor or food item through normal Minecraft mechanics.
  L.enqueueInteraction("useHeld", QueryPayload(shape: heldUse, use: L.readHeldUse()))

proc luaAttackEntity(L:PState):cint {.cdecl.} =
  ## Request a normal charged melee swing against a visible nearby hostile.
  let number=L.toNumber(1)
  if number<1 or number>float64(int32.high): raise newException(ValueError,"invalid hostile entity id")
  let id=int64(number)
  if float64(id)!=number: raise newException(ValueError,"hostile entity id must be an integer")
  L.enqueueInteraction("attackEntity", QueryPayload(shape: entityRead, entity: EntityRead(id: id)))

proc luaMinecraftPath(L: PState): cint {.cdecl.} =
  ## Ask Minecraft's server-thread pathfinder for collision-aware walking nodes.
  L.enqueueInteraction("path", QueryPayload(shape: pathRead, path: L.readPath()))

proc luaRecipe(L: PState): cint {.cdecl.} =
  ## Request fixed recipes for an exact item from the server's active recipe manager.
  L.enqueueInteraction("recipe", QueryPayload(shape: recipeRead, recipe: L.readRecipe()))

proc luaCraftRecipe(L: PState): cint {.cdecl.} =
  ## Request one batch of an exact crafting recipe using only listed carried items.
  L.enqueueInteraction("craft", QueryPayload(shape: recipeCraft, craft: L.readCraft()))

proc waitingExact*(folk: Folk): bool =
  ## Java drains after the current world snapshot. Neither dequeuing nor
  ## answering a transfer makes that snapshot safe for reconciliation.
  folk.exactQuery != 0 and (folk.exactQuery in outstanding or folk.snapshotAt <= folk.exactAnsweredAt or
    folk.snapshotAt != snapshotSerial)

proc luaExactReady(L: PState): cint {.cdecl.} =
  ## Poll only this folk's guarded write without retaining abandoned Lua events.
  let ready = not cur.waitingExact()
  if L.gettop() == 0: L.pushbool(ready)
  elif ready and L.toInt(1).int == cur.exactQuery and cur.exactReply != nil: L.pushExactTransfer(cur.exactReply)
  else: L.pushnil()
  1

proc luaInteract(L: PState): cint {.cdecl.} =
  ## Request a survival interaction; Java checks reach and the current block.
  let action = L.readInteraction()
  let exact = action.isExactTransfer()
  if exact:
    let receipt = cur.memory{"__transfer"}
    if not L.toBool(2) or cur.memory{"__remote"}.getBool() or cur.waitingExact() or receipt == nil:
      raise newException(ValueError, "exact food transfers require a compatible pending custody receipt")
    action.checkExactCustody($receipt)
  result = L.enqueueInteraction("interact", QueryPayload(shape: blockAction, interaction: action))
  if exact:
    cur.exactQuery = L.toInt(-1).int
    cur.exactReply = nil

proc luaChooseName(L: PState): cint {.cdecl.} =
  ## Ask the server to apply a name, retaining the bot's stable UUID and identity.
  let name=L.toString(1)
  if name.len notin 1..16 or not name.allCharsInSet({'a'..'z','A'..'Z','0'..'9','_'}):
    raise newException(ValueError,"name must be 1-16 letters, numbers or underscores")
  L.enqueueInteraction("chooseName", QueryPayload(shape: plainName, text: name))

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
  L.setFn("blockBatch", luaBlockBatch)
  L.setFn("region", luaRegion)
  L.setFn("inspect", luaInspect)
  L.setFn("chestDestinations", luaChestDestinations)
  L.setFn("craftIngredients", luaCraftIngredients)
  L.setFn("wheatPlot", luaWheatPlot)
  L.setFn("interact", luaInteract)
  L.setFn("exactReady", luaExactReady)
  L.setFn("recipe", luaRecipe)
  L.setFn("craft", luaCraftRecipe)
  L.setFn("chooseName",luaChooseName)
  L.setFn("inventory",luaInspectInventory)
  L.setFn("pickupDrops",luaPickupDrops)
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
