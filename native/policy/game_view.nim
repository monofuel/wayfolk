## Decode the current Minecraft world buffer for Lua policies and read tools.

import
  std/[hashes, json, math, options, strutils, tables],
  ../[bridge, lua53],
  ../bot/[farm_bounds, mine_routes, types],
  ../observations/[actor_status, block_map],
  ./[actor_safety, actors, mine_memory]

var
  playerNames*: Table[int32, string]
  blockNames*, itemNames*: seq[string]
  blockIds*: Table[string, int32]

proc setNames*(kind: int, names: string) =
  ## Registry names by numeric id: kind 0 = blocks, 1 = items.
  var list = names.split('\n')
  var ids: Table[string, int32]
  for i, name in list:
    ids[name] = i.int32
    ids[name.replace("minecraft:", "")] = i.int32
  if kind == 0:
    blockNames = list
    blockIds = ids
  else:
    itemNames = list
    itemIds = ids

proc shortName*(names: seq[string], id: int32): string =
  ## Return a registry name without the minecraft: prefix.
  if id >= 0 and id < names.len:
    names[id].replace("minecraft:", "")
  else:
    ""

proc setNum(L: PState, name: string, v: float64) =
  ## Set a floating-point field on the table at the top of the Lua stack.
  L.pushnumber(v)
  L.setfield(-2, name.cstring)

proc setInt*(L: PState, name: string, v: int64) =
  ## Set an integer field on the table at the top of the Lua stack.
  L.pushinteger(v)
  L.setfield(-2, name.cstring)

proc setLook(L: PState, base, hitOff, xOff, yOff, zOff, blockOff: int) =
  ## Update the `look` subtable on top of the stack in place.
  if world.read[:uint8](base + hitOff) == 0:
    L.pushnil()
    L.setfield(-2, "look")
    return
  if L.getfield(-1, "look") != TTABLE:
    L.pop()
    L.createtable(0, 4)
    L.pushvalue(-1)
    L.setfield(-3, "look")
  L.setInt("x", world.read[:int32](base + xOff))
  L.setInt("y", world.read[:int32](base + yOff))
  L.setInt("z", world.read[:int32](base + zOff))
  L.pushstring(blockNames.shortName(world.read[:int32](base + blockOff)))
  L.setfield(-2, "block")
  L.pop()

proc globalTable(L: PState, name: cstring, nrec: cint) =
  ## Push global table `name`, creating it if missing.
  if L.getglobal(name) != TTABLE:
    L.pop()
    L.createtable(0, nrec)
    L.pushvalue(-1)
    L.setglobal(name)

proc entry(L: PState, i: int, nrec: cint) =
  ## Push arr[i] of the table on top of the stack, creating it if missing.
  if L.geti(-1, i) != TTABLE:
    L.pop()
    L.createtable(0, nrec)
    L.pushvalue(-1)
    L.seti(-3, i)

proc truncate(L: PState, count: int) =
  ## Clear trailing entries beyond `count` from the array on top of the stack.
  var i = count + 1
  while i <= MaxContainerSlots and L.geti(-1, i) != TNIL:
    L.pop()
    L.pushnil()
    L.seti(-2, i)
    inc i
  if i <= MaxContainerSlots: L.pop()

proc isGlobalTable(L: PState, name: cstring): bool =
  ## Check whether Lua global `name` is still a table.
  result = L.getglobal(name) == TTABLE
  L.pop()

proc regionHash(offset, len: int): Hash =
  ## Fingerprint a direct-buffer slice to avoid rebuilding unchanged Lua tables.
  hashData(world[offset].addr, len)

proc updateDrops(L: PState, s, dropCount: int) =
  ## Refresh the global `drops` table in place.
  L.globalTable("drops", 0)
  for i in 0 ..< dropCount:
    let d = s + FolkDrops + i * DropSize
    L.entry(i + 1, 5)
    L.setNum("x", world.read[:float64](d + DropPosX))
    L.setNum("y", world.read[:float64](d + DropPosY))
    L.setNum("z", world.read[:float64](d + DropPosZ))
    L.pushstring(itemNames.shortName(world.read[:int32](d + DropItem)))
    L.setfield(-2, "item")
    L.setInt("count", world.read[:int32](d + DropCount))
    L.pop()
  L.truncate(dropCount)
  L.pop()

proc updatePlayers(L: PState, playerCount: int) =
  ## Refresh the global `players` table in place.
  L.globalTable("players", 0)
  for i in 0 ..< playerCount:
    let p = playerSlot(i)
    let id = world.read[:int32](p + PlayerEntityId)
    L.entry(i + 1, 6)
    L.setInt("id", id)
    L.pushstring(playerNames.getOrDefault(id))
    L.setfield(-2, "name")
    L.setNum("x", world.read[:float64](p + PlayerPosX))
    L.setNum("y", world.read[:float64](p + PlayerPosY))
    L.setNum("z", world.read[:float64](p + PlayerPosZ))
    L.setLook(p, PlayerLookHit, PlayerLookX, PlayerLookY, PlayerLookZ, PlayerLookBlock)
    L.pop()
  L.truncate(playerCount)
  L.pop()

proc pushWorld*(L: PState, playerCount: int, tick: int64) =
  ## Refresh `me`, `inventory`, `drops`, `players`, and `tick` in the Lua state.
  let s = cur.slot
  L.globalTable("me", 32)
  L.setInt("id", cur.entityId)
  L.pushstring(cur.name)
  L.setfield(-2, "name")
  L.pushstring(cur.memory{"display_name"}.getStr(cur.name))
  L.setfield(-2, "displayName")
  L.setNum("x", folkF64(FolkPosX))
  L.setNum("y", folkF64(FolkPosY))
  L.setNum("z", folkF64(FolkPosZ))
  L.setNum("vx", world.read[:float32](s + FolkVelX))
  L.setNum("vy", world.read[:float32](s + FolkVelY))
  L.setNum("vz", world.read[:float32](s + FolkVelZ))
  L.setNum("yaw", world.read[:float32](s + FolkYaw))
  L.setNum("pitch", world.read[:float32](s + FolkPitch))
  L.setNum("health", world.read[:float32](s + FolkHealth))
  L.setNum("mining", world.read[:float32](s + FolkMining))
  L.setInt("slot", world.read[:int32](s + FolkSelectedSlot))
  L.pushbool(world.read[:uint8](s + FolkOnGround) != 0)
  L.setfield(-2, "onGround")
  L.pushbool(world.read[:uint8](s + FolkHorizontalCollision) != 0)
  L.setfield(-2, "blocked")
  let tFlags = world.read[:uint8](s + FolkThreatFlags)
  L.setNum("threatDist", world.read[:float32](s + FolkThreatDist))
  L.setNum("reachableThreatDist", cur.verifiedThreatDistance())
  L.setInt("threatCount", cur.lastView.threatCount)
  L.pushbool((tFlags and 1'u8) != 0)
  L.setfield(-2, "threatPresent")
  L.pushbool((tFlags and 2'u8) != 0)
  L.setfield(-2, "threatCreeper")
  L.pushbool((tFlags and 4'u8) != 0)
  L.setfield(-2, "threatSwelling")
  L.pushbool((tFlags and 4'u8) != 0)
  L.setfield(-2, "threatCreeperSwelling")
  L.pushbool((tFlags and 8'u8) != 0)
  L.setfield(-2, "threatRanged")
  L.pushbool((tFlags and 16'u8) != 0)
  L.setfield(-2, "canSleepNow")
  L.pushbool(tickNow < cur.sleepRetryAt)
  L.setfield(-2, "sleepBackoff")
  L.pushbool((tFlags and 32'u8) != 0)
  L.setfield(-2, "hasShieldOffhand")
  L.pushbool((tFlags and 64'u8) != 0)
  L.setfield(-2, "shieldBlocking")
  L.pushbool((tFlags and 128'u8) != 0)
  L.setfield(-2, "nonOverworld")
  let bounds = cur.observedHull
  L.pushbool(cur.lastView.nearStructure or (cur.lastView.inPit and bounds.isSome and
    bounds.get.contains(floor(cur.lastView.x).int,floor(cur.lastView.z).int)))
  L.setfield(-2, "nearStructure")
  L.pushbool(cur.lastView.cropBacklog)
  L.setfield(-2, "cropBacklog")
  L.pushbool(cur.lastView.inFire)
  L.setfield(-2, "inFire")
  L.pushbool(cur.lastView.inWater)
  L.setfield(-2, "inWater")
  L.pushbool(cur.lastView.headInWater)
  L.setfield(-2, "headInWater")
  L.pushbool(cur.lastView.iceOverhead)
  L.setfield(-2, "iceOverhead")
  L.pushbool(cur.lastView.inLava)
  L.setfield(-2, "inLava")
  L.pushbool(cur.lastView.nearLava)
  L.setfield(-2, "nearLava")
  L.pushbool(cur.lastView.hasClimbableShore)
  L.setfield(-2, "hasClimbableShore")
  L.pushbool(cur.lastView.inPit)
  L.setfield(-2, "inPit")
  var nearbyDrops = 0
  var hasValuableDrop = false
  for d in cur.lastView.drops:
    let ddx = d.x - cur.lastView.x
    let ddy = d.y - cur.lastView.y
    let ddz = d.z - cur.lastView.z
    if abs(ddy) <= 2.5 and ddx * ddx + ddz * ddz <= 13.0 * 13.0:
      inc nearbyDrops
      if isSalvageValuable(d.item):
        hasValuableDrop = true
  L.setInt("dropCount", nearbyDrops)
  L.pushbool(hasValuableDrop)
  L.setfield(-2, "hasValuableDrop")
  L.setLook(s, FolkLookHit, FolkLookX, FolkLookY, FolkLookZ, FolkLookBlock)
  if world.read[:uint8](s + FolkLookHit) != 0:
    discard L.getfield(-1, "look")
    L.setInt("face", world.read[:uint8](s + FolkLookFace).int)
    L.pop()
  let containerCount = world.read[:int32](s + FolkContainerCount).int
  if containerCount < 0:
    L.pushnil()
  else:
    L.createtable(cint(containerCount), 0)
    var n = 1
    for i in 0 ..< min(containerCount, MaxContainerSlots):
      let
        item = world.read[:int32](s + FolkContainer + i * 8)
        count = world.read[:int32](s + FolkContainer + i * 8 + 4)
      if count > 0:
        L.createtable(0, 3)
        L.setInt("slot", i)
        L.pushstring(itemNames.shortName(item))
        L.setfield(-2, "item")
        L.setInt("count", count)
        L.seti(-2, n)
        inc n
  L.setfield(-2, "container")
  L.pop()

  let invHash = regionHash(s + FolkInventory, InventorySize * 8)
  if invHash != cur.invHash or not L.isGlobalTable("inventory"):
    cur.invHash = invHash
    L.createtable(InventorySize, 0)
    var n = 1
    for i in 0 ..< InventorySize:
      let
        item = world.read[:int32](s + FolkInventory + i * 8)
        count = world.read[:int32](s + FolkInventory + i * 8 + 4)
      if count > 0:
        L.createtable(0, 4)
        L.setInt("slot", i)
        L.pushstring(itemNames.shortName(item))
        L.setfield(-2, "item")
        L.setInt("id", item)
        L.setInt("count", count)
        L.seti(-2, n)
        inc n
    L.setglobal("inventory")

  let dropCount = clamp(world.read[:int32](s + FolkDropCount).int, 0, MaxDrops)
  L.pushbool(dropCount < MaxDrops)
  L.setglobal("dropsComplete")
  let dropsHash = regionHash(s + FolkDropCount, 4) !& regionHash(s + FolkDrops, dropCount * DropSize)
  if dropsHash != cur.dropsHash or not L.isGlobalTable("drops"):
    cur.dropsHash = dropsHash
    L.updateDrops(s, dropCount)

  let playersHash = regionHash(PlayersOffset, playerCount * PlayerSlotSize) !& hash(playerNames.len)
  if playersHash != cur.playersHash or not L.isGlobalTable("players"):
    cur.playersHash = playersHash
    L.updatePlayers(playerCount)

  L.pushinteger(tick)
  L.setglobal("tick")

proc observedActor*(folk: Folk): ActorSnapshot =
  ## Take a typed position, inventory, and active-task snapshot from the current world buffer.
  result.position = some(ActorPosition(
    x: some(world.read[:float64](folk.slot + FolkPosX)),
    y: some(world.read[:float64](folk.slot + FolkPosY)),
    z: some(world.read[:float64](folk.slot + FolkPosZ))
  ))
  if not folk.lastView.nonOverworld:
    if folk.task.farmBed.isSome: result.bed = folk.task.farmBed
    elif folk.hasWatchedCenter: result.bed = some(folk.watchedCenter)
    else: result.bed = folk.observedFarmBed()
  result.taskKind = $folk.task.kind
  result.taskStatus = folk.task.status
  for slot in 0 ..< InventorySize:
    let offset = folk.slot + FolkInventory + slot * 8
    let count = world.read[:int32](offset + 4)
    if count > 0:
      result.inventory.add ActorInventoryEntry(slot: some(slot),
        item: itemNames.shortName(world.read[:int32](offset)), count: count)

proc luaBlockName(L: PState): cint {.cdecl.} =
  ## Resolve a numeric block registry ID to its short name.
  L.pushstring(blockNames.shortName(L.toInt(1).int32))
  1

proc luaItemName(L: PState): cint {.cdecl.} =
  ## Resolve a numeric item registry ID to its short name.
  L.pushstring(itemNames.shortName(L.toInt(1).int32))
  1

proc luaBlockId(L: PState): cint {.cdecl.} =
  ## Look up a block registry ID by name.
  let id = blockIds.getOrDefault(L.toString(1), -1)
  if id < 0: L.pushnil() else: L.pushinteger(id)
  1

proc luaItemId(L: PState): cint {.cdecl.} =
  ## Look up an item registry ID by name.
  let id = itemIds.getOrDefault(L.toString(1), -1)
  if id < 0: L.pushnil() else: L.pushinteger(id)
  1

proc gridIndex(L: PState): int =
  ## Map a relative (dx, dy, dz) offset into the 9x5x9 local block grid.
  if world == nil or cur.slot <= 0:
    return -1
  let
    x = L.toInt(1)
    y = L.toInt(2)
    z = L.toInt(3)
  if x notin -4'i64 .. 4'i64 or y notin -2'i64 .. 2'i64 or z notin -4'i64 .. 4'i64:
    return -1
  let
    dx = x.int + GridWidth div 2
    dy = y.int + 2
    dz = z.int + GridDepth div 2
  if dx notin 0 ..< GridWidth or dy notin 0 ..< GridHeight or dz notin 0 ..< GridDepth:
    return -1
  dx + dz * GridWidth + dy * GridWidth * GridDepth

proc gridBlock(i: int): int32 =
  ## Read the numeric block ID from the validated grid slot.
  world.read[:int32](cur.slot + FolkGrid + i * 4)

proc botGridPos*(folk: Folk): BlockPos =
  ## Integer block position matching the center of the actor's 9x5x9 local grid.
  (floor(folk.lastView.x).int, floor(folk.lastView.y).int, floor(folk.lastView.z).int)

proc localBlockAt*(folk: Folk, pos: BlockPos): string =
  ## Read one block short name from the actor's cached 9x5x9 local snapshot without world I/O.
  if world == nil or folk.slot <= 0:
    return ""
  let
    bot = folk.botGridPos()
    dx = pos.x - bot.x + GridWidth div 2
    dy = pos.y - bot.y + GridHeight div 2
    dz = pos.z - bot.z + GridDepth div 2
  if dx notin 0..<GridWidth or dy notin 0..<GridHeight or dz notin 0..<GridDepth:
    return ""
  let index = dx + dz * GridWidth + dy * GridWidth * GridDepth
  blockNames.shortName(world.read[:int32](folk.slot + FolkGrid + index * 4))

proc snapshotBlockMap*(folk: Folk, args: BlockMapArguments): BlockMap =
  ## Read a bounded subset of the already-populated local grid without a world query.
  let bot = folk.botGridPos()
  let plots = folk.settlementPlots()
  renderBlockMap(args, bot, tickNow,
    proc(pos: BlockPos): string = folk.localBlockAt(pos), plots)

proc luaBlockMap(L: PState): cint {.cdecl.} =
  ## blocks.map([opts]) -> stacked Y-level ASCII map string from the local 9x5x9 snapshot.
  ## Optional opts table supports x, y, z, radius (0..4), vertical (0..2), or x1..z2 inside local view.
  if world == nil or cur.slot <= 0:
    L.pushnil()
    return 1
  var args: BlockMapArguments
  if L.gettop() >= 1 and L.kind(1) == TTABLE:
    template readOptInt(field: untyped, key: cstring) =
      let k = L.getfield(1, key)
      if k == TNUMBER:
        args.field = some(L.toInt(-1).int)
      L.pop()
    readOptInt(x, "x")
    readOptInt(y, "y")
    readOptInt(z, "z")
    readOptInt(radius, "radius")
    readOptInt(vertical, "vertical")
    readOptInt(x1, "x1")
    readOptInt(y1, "y1")
    readOptInt(z1, "z1")
    readOptInt(x2, "x2")
    readOptInt(y2, "y2")
    readOptInt(z2, "z2")
  let bot = cur.botGridPos()
  let bounds = resolveBlockMapBounds(args, bot)
  if not bounds.fitsLocalSnapshot(bot):
    raise newException(ValueError, "blocks.map only reads the cached 9x5x9 local grid around the bot")
  let rendered = cur.snapshotBlockMap(args)
  L.pushstring(rendered.map)
  1

proc luaBlockAt(L: PState): cint {.cdecl.} =
  ## Return numeric block ID at relative (dx, dy, dz), or nil outside the grid.
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushinteger(gridBlock(i))
  1

proc luaBlockSolid(L: PState): cint {.cdecl.} =
  ## Return true when the relative block is non-air.
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushbool(gridBlock(i) != 0)
  1

proc luaBlockNameAt(L: PState): cint {.cdecl.} =
  ## Return the short block name at relative (dx, dy, dz).
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushstring(blockNames.shortName(gridBlock(i)))
  1

proc worldGridIndex(L: PState): int =
  ## Map world integer coordinates (x, y, z) into the 9x5x9 local block grid around `me`.
  if world == nil or cur.slot <= 0:
    return -1
  let
    bx = floor(folkF64(FolkPosX)).int64
    by = floor(folkF64(FolkPosY)).int64
    bz = floor(folkF64(FolkPosZ)).int64
    rx = L.toInt(1) - bx
    ry = L.toInt(2) - by
    rz = L.toInt(3) - bz
  if rx notin -4'i64 .. 4'i64 or ry notin -2'i64 .. 2'i64 or rz notin -4'i64 .. 4'i64:
    return -1
  let
    dx = rx.int + GridWidth div 2
    dy = ry.int + 2
    dz = rz.int + GridDepth div 2
  if dx notin 0 ..< GridWidth or dy notin 0 ..< GridHeight or dz notin 0 ..< GridDepth:
    return -1
  dx + dz * GridWidth + dy * GridWidth * GridDepth

proc luaBlockWorldAt(L: PState): cint {.cdecl.} =
  ## Return numeric block ID at world integer (x, y, z), or nil outside the local 9x5x9 grid.
  let i = L.worldGridIndex()
  if i < 0: L.pushnil() else: L.pushinteger(gridBlock(i))
  1

proc luaBlockWorldSolid(L: PState): cint {.cdecl.} =
  ## Return true when the block at world integer (x, y, z) is non-air, or nil outside the grid.
  let i = L.worldGridIndex()
  if i < 0: L.pushnil() else: L.pushbool(gridBlock(i) != 0)
  1

proc luaBlockWorldName(L: PState): cint {.cdecl.} =
  ## Return short block name at world integer (x, y, z), or nil outside the local 9x5x9 grid.
  let i = L.worldGridIndex()
  if i < 0: L.pushnil() else: L.pushstring(blockNames.shortName(gridBlock(i)))
  1

proc snapshotCallback*(fn: CFunction): bool =
  ## Allow side-effect-free snapshot readers during Lua bootstrap.
  fn in [luaBlockName, luaItemName, luaBlockId, luaItemId,
    luaBlockAt, luaBlockSolid, luaBlockNameAt,
    luaBlockWorldAt, luaBlockWorldSolid, luaBlockWorldName, luaBlockMap]

proc registerBlockSnapshot*(L: PState) =
  ## Register registry helpers and the `blocks` local-grid table in Lua.
  L.register("blockName", luaBlockName)
  L.register("itemName", luaItemName)
  L.register("blockId", luaBlockId)
  L.register("itemId", luaItemId)
  L.createtable(0, 7)
  L.setFn("at", luaBlockAt)
  L.setFn("solid", luaBlockSolid)
  L.setFn("name", luaBlockNameAt)
  L.setFn("world_at", luaBlockWorldAt)
  L.setFn("world_solid", luaBlockWorldSolid)
  L.setFn("world_name", luaBlockWorldName)
  L.setFn("map", luaBlockMap)
  L.setglobal("blocks")
