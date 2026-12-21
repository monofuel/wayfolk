## Queue Lua and Nim bot world queries for the Minecraft host thread.

import
  std/[json, locks, strutils, tables],
  ../[lua53, lua_values],
  ../bot/types,
  ../observations/queries,
  ./[actors, query_answers, query_payloads, query_wire]

export query_wire

type
  AwaitedQuery* = object
    folk*: string
    response*: WorldReplyKind
    forBotTask*: bool
    stockCaller*: int  ## Original Lua query awaiting verified shared supplies.
    stock*, destinations*: string  ## Pending ingredients until the shared aisle is verified.
    supplyRows*: seq[ChestInfo]
    supplyIndex*: int

var
  worldRequests*: seq[QueryReq]
  nextQueryId* = 1
  eventLock*: Lock
  snapshotSerial*: uint64
  outstanding*: Table[int, AwaitedQuery]

proc enqueueBotQuery*(folkName, kind, payload: string, radius = 0, forBotTask = true): int =
  ## Enqueue a host query owned directly by a Nim bot task (bypasses Lua JSON marshalling).
  if worldRequests.len >= 64: return 0
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    # Keep navigation replies separate from the enclosing task's interactions.
    let wireKind = case kind
      of "navClose": "interact"
      of "navRead": "inspect"
      of "navGateScan": "region"
      else: kind
    worldRequests.add QueryReq(id: id, folk: folkName, kind: wireKind,
      payload: QueryPayload(shape: rawJson, text: payload), radius: radius)
    outstanding[id] = AwaitedQuery(folk: folkName, response: wrLegacy, forBotTask: forBotTask)
  id

proc luaFindBlocks(L: PState): cint {.cdecl.} =
  ## query.findBlocks(name, radius) -> request id.
  if L.kind(1) != TSTRING or L.toString(1).len > 256 or worldRequests.len >= 64:
    raise newException(ValueError, "invalid block query or too many queued queries")
  let payload = QueryPayload(shape: plainName, text: L.toString(1))
  let requestedRadius = L.toInt(2, 16).int
  let radius = if requestedRadius == 0: 0 else: clamp(requestedRadius, 1, int32.high.int)
  let id = nextQueryId
  inc nextQueryId
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: "findBlocks", payload: payload, radius: radius)
    outstanding[id] = AwaitedQuery(folk: cur.name, response: wrBlockScan)
  L.pushinteger(id)
  1

proc requestBox(L: PState, kind: string): cint =
  ## query.region(x1, y1, z1, x2, y2, z2) -> request id (at most 16x16x16).
  if worldRequests.len >= 64:
    raise newException(ValueError, "too many queued region queries")
  let x1 = L.toInt(1)
  let y1 = L.toInt(2)
  let z1 = L.toInt(3)
  let x2 = L.toInt(4)
  let y2 = L.toInt(5)
  let z2 = L.toInt(6)
  if abs(x2 - x1) >= 16 or abs(y2 - y1) >= 16 or abs(z2 - z1) >= 16:
    raise newException(ValueError, "region query exceeds 16x16x16 limit")
  let id = nextQueryId
  inc nextQueryId
  let box = RegionBox(
    low: BlockPosition(x: x1.int, y: y1.int, z: z1.int),
    high: BlockPosition(x: x2.int, y: y2.int, z: z2.int)
  )
  withLock eventLock:
    worldRequests.add QueryReq(id: id, folk: cur.name, kind: kind, payload: QueryPayload(shape: regionBox, region: box))
    outstanding[id] = AwaitedQuery(folk: cur.name, response: wrBlockScan)
  L.pushinteger(id)
  1

proc luaRegion(L: PState): cint {.cdecl.} =
  ## Read non-air blocks only.
  requestBox(L, "region")

proc luaBlockLightRegion(L: PState): cint {.cdecl.} =
  ## Read block light values, including air and excluding sunlight, in the same compact rows.
  requestBox(L, "blockLightRegion")

proc enqueueInteraction(L: PState, kind: string, payload: QueryPayload, radius = 0): cint =
  ## Queue a bounded world request from Lua without blocking the game tick.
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
  ## Request block state and container contents at world coordinates.
  let read = BlockRead(x: L.toInt(1), y: L.toInt(2), z: L.toInt(3))
  L.enqueueInteraction("inspect", QueryPayload(shape: blockRead, blockLocation: read))

proc luaInspectInventory(L: PState): cint {.cdecl.} =
  ## Request carried inventory stack details.
  L.enqueueInteraction("inventory", QueryPayload(shape: noPayload))

proc luaChestDestinations(L: PState): cint {.cdecl.} =
  ## Request all ordinary loaded chest coordinates and optional sign labels.
  L.enqueueInteraction("chestDestinations", QueryPayload(shape: emptyPayload))

proc luaCraftIngredients(L: PState): cint {.cdecl.} =
  ## Request read-only ordinary item stock across loaded chests.
  L.enqueueInteraction("craftIngredients", QueryPayload(shape: emptyPayload))

proc luaSurvival(L: PState): cint {.cdecl.} =
  ## Observe equipment, health, food, and nearby hostiles.
  L.enqueueInteraction("survival", QueryPayload(shape: noPayload))

proc luaLivestock(L: PState): cint {.cdecl.} =
  ## Observe loaded cows, sheep, and chickens.
  L.enqueueInteraction("livestock", QueryPayload(shape: noPayload), if L.toBool(1): 0 else: NearbyEntityRadius)

proc luaUseHeld(L: PState): cint {.cdecl.} =
  ## Use a held armor or food item.
  L.enqueueInteraction("useHeld", QueryPayload(shape: heldUse, use: L.readHeldUse()))

proc luaEatFood(L: PState): cint {.cdecl.} =
  ## Eat the best carried safe food item (or optional preferred food such as "golden_apple").
  let prefer = if L.gettop() >= 1 and L.kind(1) == TSTRING: L.toString(1) else: ""
  let payload = if prefer != "": $(%*{"prefer": prefer}) else: "{}"
  L.enqueueInteraction("eatFood", QueryPayload(shape: rawJson, text: payload))

proc luaLocateVillage(L: PState): cint {.cdecl.} =
  ## Locate the nearest Overworld village (checking loaded villagers first, then nearest map structure).
  L.enqueueInteraction("locateVillage", QueryPayload(shape: noPayload))

proc luaAttackEntity(L: PState): cint {.cdecl.} =
  ## Request a melee attack against a visible nearby hostile.
  let number = L.toNumber(1)
  if number < 1 or number > float64(int32.high) or float64(int64(number)) != number:
    raise newException(ValueError, "hostile entity id must be a positive integer")
  L.enqueueInteraction("attackEntity", QueryPayload(shape: entityRead, entity: EntityRead(id: int64(number))))

proc luaMinecraftPath(L: PState): cint {.cdecl.} =
  ## Request vanilla collision-aware walking waypoints.
  L.enqueueInteraction("path", QueryPayload(shape: pathRead, path: L.readPath()))

proc luaRecipe(L: PState): cint {.cdecl.} =
  ## Request fixed Minecraft recipes for an item.
  L.enqueueInteraction("recipe", QueryPayload(shape: recipeRead, recipe: L.readRecipe()))

proc luaCraftRecipe(L: PState): cint {.cdecl.} =
  ## Request one exact crafting batch.
  L.enqueueInteraction("craft", QueryPayload(shape: recipeCraft, craft: L.readCraft()))

proc luaInteract(L: PState): cint {.cdecl.} =
  ## Queue an ordinary survival block interaction (placeBlock, transfer, openDoor, harvest).
  if L.kind(1) != TTABLE:
    raise newException(ValueError, "interact requires a table argument")
  let encoded = $L.toJson(1)
  L.enqueueInteraction("interact", QueryPayload(shape: rawJson, text: encoded))

proc luaChooseName(L: PState): cint {.cdecl.} =
  ## Change the bot's presented Minecraft name.
  let name = L.toString(1)
  if name.len notin 1..16 or not name.allCharsInSet({'a'..'z', 'A'..'Z', '0'..'9', '_'}):
    raise newException(ValueError, "name must be 1-16 letters, numbers or underscores")
  L.enqueueInteraction("chooseName", QueryPayload(shape: plainName, text: name))

proc pendingQueries*(): int =
  ## Count queued world queries waiting for the host thread.
  withLock eventLock:
    result = worldRequests.len

proc takeQuery*(): QueryReq =
  ## Pop the next queued world query for the host thread.
  withLock eventLock:
    if worldRequests.len > 0:
      result = worldRequests[0]
      worldRequests.delete(0)

proc registerQueries*(L: PState) =
  ## Register the clean `query` table in Lua.
  L.createtable(0, 14)
  L.setFn("findBlocks", luaFindBlocks)
  L.setFn("region", luaRegion)
  L.setFn("blockLightRegion", luaBlockLightRegion)
  L.setFn("inspect", luaInspect)
  L.setFn("chestDestinations", luaChestDestinations)
  L.setFn("craftIngredients", luaCraftIngredients)
  L.setFn("interact", luaInteract)
  L.setFn("recipe", luaRecipe)
  L.setFn("craft", luaCraftRecipe)
  L.setFn("chooseName", luaChooseName)
  L.setFn("inventory", luaInspectInventory)
  L.setFn("survival", luaSurvival)
  L.setFn("livestock", luaLivestock)
  L.setFn("useHeld", luaUseHeld)
  L.setFn("eatFood", luaEatFood)
  L.setFn("locateVillage", luaLocateVillage)
  L.setFn("attackEntity", luaAttackEntity)
  L.setFn("path", luaMinecraftPath)
  L.setglobal("query")
