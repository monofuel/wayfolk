## Decode the current Minecraft world buffer for Lua policies and read tools.

import
  std/[hashes, json, options, strutils, tables],
  ../[bridge, crafting_skills, game_actions, lua53, lua_fields, pilot_goal, wood_goals],
  ../observations/actor_status,
  ../structure_skills/lua_building,
  ./actors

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
  ## Return a registry name without the default namespace, or empty for an unknown ID.
  if id >= 0 and id < names.len:
    names[id].replace("minecraft:", "")
  else:
    ""

proc setNum(L: PState, name: string, v: float64) =
  ## Set a numeric field of the Lua table on the stack.
  L.pushnumber(v)
  L.setfield(-2, name.cstring)

proc setInt*(L: PState, name: string, v: int64) =
  ## Set an integer field of the Lua table on the stack.
  L.pushinteger(v)
  L.setfield(-2, name.cstring)

proc setLook(L: PState, base, hitOff, xOff, yOff, zOff, blockOff: int) =
  ## Sets or clears `look` on the table on top of the stack, reusing the
  ## existing look table when there is one.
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
  ## Pushes global `name`, creating it as a table if it isn't one.
  if L.getglobal(name) != TTABLE:
    L.pop()
    L.createtable(0, nrec)
    L.pushvalue(-1)
    L.setglobal(name)

proc entry(L: PState, i: int, nrec: cint) =
  ## Pushes arr[i] of the array on top of the stack, creating it as a table
  ## if needed, so per-tick lists reuse their tables instead of allocating.
  if L.geti(-1, i) != TTABLE:
    L.pop()
    L.createtable(0, nrec)
    L.pushvalue(-1)
    L.seti(-3, i)

proc truncate(L: PState, count: int) =
  ## Removes entries past `count` from the array on top of the stack.
  var i = count + 1
  while i <= MaxContainerSlots and L.geti(-1, i) != TNIL:
    L.pop()
    L.pushnil()
    L.seti(-2, i)
    inc i
  if i <= MaxContainerSlots: L.pop()

proc isGlobalTable(L: PState, name: cstring): bool =
  ## Test whether Lua still has the cached observation table.
  result = L.getglobal(name) == TTABLE
  L.pop()

proc regionHash(offset, len: int): Hash =
  ## Fingerprint one snapshot region so unchanged observations can reuse Lua tables.
  hashData(world[offset].addr, len)

proc updateDrops(L: PState, s, dropCount: int) =
  ## Refresh visible drop observations and clear obsolete entries.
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
  ## Refresh observed player positions and crosshair targets.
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
    if L.getfield(-1, "look") == TTABLE:
      let hi = world.read[:uint64](p + PlayerLookStorageHi)
      let lo = world.read[:uint64](p + PlayerLookStorageLo)
      if hi == 0 and lo == 0: L.pushnil()
      else:
        let id = (toHex(hi, 16) & toHex(lo, 16)).toLowerAscii
        L.pushstring(id[0..7] & "-" & id[8..11] & "-" & id[12..15] & "-" & id[16..19] & "-" & id[20..31])
      L.setfield(-2, "storageId")
    L.pop()
    L.pop()
  L.truncate(playerCount)
  L.pop()

proc pushWorld*(L: PState, playerCount: int, tick: int64) =
  ## Refreshes the Lua view of the snapshot, reusing tables: `me`, `drops` and
  ## `players` are updated in place, `inventory` is rebuilt only when it
  ## changed.
  let s = cur.slot
  L.globalTable("me", 20)
  L.setInt("id", cur.entityId)
  L.pushstring(cur.name)
  L.setfield(-2, "name")
  L.pushstring(cur.memory{"display_name"}.getStr(cur.name))
  L.setfield(-2,"displayName")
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
  # This flag must exist even when an initially empty drop table hits the
  # unchanged-data cache. Saturation is unknown, never proof of absence.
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
  ## Take a typed position and inventory snapshot from the current world buffer.
  result.position = some(ActorPosition(x: some(world.read[:float64](folk.slot + FolkPosX)),
    y: some(world.read[:float64](folk.slot + FolkPosY)), z: some(world.read[:float64](folk.slot + FolkPosZ))))
  for slot in 0..<InventorySize:
    let offset = folk.slot + FolkInventory + slot * 8
    let count = world.read[:int32](offset + 4)
    if count > 0:
      result.inventory.add ActorInventoryEntry(slot: some(slot),
        item: itemNames.shortName(world.read[:int32](offset)), count: count)

proc luaBlockName(L: PState): cint {.cdecl.} =
  ## Resolve a block registry number observed by the actor.
  L.pushstring(blockNames.shortName(L.toInt(1).int32))
  1

proc luaItemName(L: PState): cint {.cdecl.} =
  ## Resolve an item registry number observed by the actor.
  L.pushstring(itemNames.shortName(L.toInt(1).int32))
  1

proc luaBlockId(L: PState): cint {.cdecl.} =
  ## Return a block registry number or nil for an unknown name.
  let id = blockIds.getOrDefault(L.toString(1), -1)
  if id < 0: L.pushnil() else: L.pushinteger(id)
  1

proc luaItemId(L: PState): cint {.cdecl.} =
  ## Return an item registry number or nil for an unknown name.
  let id = itemIds.getOrDefault(L.toString(1), -1)
  if id < 0: L.pushnil() else: L.pushinteger(id)
  1

proc luaCanonicalCraftItem(L: PState): cint {.cdecl.} =
  ## Resolve the shared crafting item name against the live registry.
  let item = canonicalCraftItem(L.toString(1), itemIds)
  if item == "": L.pushnil() else: L.pushstring(item)
  1

proc readCraftOutputs(L: PState, index = 1.cint): tuple[items: seq[RequestedItem], malformed: bool] =
  ## Decode the existing typed action fields without interpreting player prose.
  if L.kind(index) != TTABLE: return
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(index, "items") != TTABLE: return
  let items = L.gettop()
  discard L.getfield(index, "malformed")
  result.malformed = L.kind(-1) == TNUMBER and L.toNumber(-1) > 0
  L.pop()
  var position = 1
  while L.geti(items, position) != TNIL:
    var entry: RequestedItem
    if L.kind(-1) == TTABLE:
      let row = L.gettop()
      if L.getfield(row, "item") == TSTRING: entry.item = L.toString(-1)
      L.pop()
      discard L.getfield(row, "count")
      entry.count = L.toInt(-1).int
      L.pop()
    result.items.add entry
    L.pop()
    inc position

proc luaPilotGoalPlan(L: PState): cint {.cdecl.} =
  ## Resolve the model's selected action against the same live item registry.
  let args = L.readCraftOutputs(2)
  var geometry: Option[StructureSpec]
  var hasStructure = false
  if L.kind(2) == TTABLE:
    let kind = L.getfield(2, "structure")
    hasStructure = L.toBool(-1)
    if kind == TTABLE: geometry = some(L.readStructureSpec(L.gettop()))
    L.pop()
  L.pushRecord(pilotGoalPlan(L.toString(1), args.items, args.malformed or L.kind(2) != TTABLE, hasStructure, geometry, itemIds))
  1

proc luaPilotExtractionIssue(L: PState): cint {.cdecl.} =
  ## Apply the same terrain capability check when a previously saved plan resumes.
  let problem = extractionIssue(L.toString(1))
  if problem == "": L.pushnil() else: L.pushstring(problem)
  1

proc pushNames(L: PState, names: openArray[string]) =
  ## Return the specific rejected items in their original order.
  L.createtable(names.len.cint, 0)
  for index, name in names:
    L.pushstring(name)
    L.seti(-2, index + 1)

proc luaRequestedCraftOutputs(L: PState): cint {.cdecl.} =
  ## Validate and combine crafting outputs for the shared request executor.
  let args = L.readCraftOutputs()
  let outputs = requestedCraftOutputs(args.items, args.malformed, itemIds, L.toInt(2).int)
  L.createtable(outputs.items.len.cint, 0)
  for index, item in outputs.items:
    L.createtable(0, 3)
    L.pushstring(item.item)
    L.setfield(-2, "item")
    L.setInt("count", item.count)
    L.setInt("delivered", 0)
    L.seti(-2, index + 1)
  L.pushNames(outputs.unknown)
  L.pushNames(outputs.excessive)
  3

proc luaHarvestGoal(L: PState): cint {.cdecl.} =
  ## Decode the current action's timber outcome against the actual registry.
  let args = L.readCraftOutputs()
  let (goal, issue) = harvestGoal(args.items, args.malformed, itemIds)
  if issue != "":
    L.pushnil()
    L.pushstring(issue)
    return 2
  L.createtable(0, 2)
  L.pushstring(goal.item)
  L.setfield(-2, "item")
  L.setInt("count", goal.count)
  1

proc gridIndex(L: PState): int =
  ## Map a relative coordinate to the actor's received block grid, or return -1.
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
  ## Read the block registry value stored at a checked grid index.
  world.read[:int32](cur.slot + FolkGrid + i * 4)

proc luaBlockAt(L: PState): cint {.cdecl.} =
  ## Return the registry number at a received block position, or nil outside the grid.
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushinteger(gridBlock(i))
  1

proc luaBlockSolid(L: PState): cint {.cdecl.} =
  ## Report solid collision from the received block grid.
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushbool(gridBlock(i) != 0)
  1

proc luaBlockNameAt(L: PState): cint {.cdecl.} =
  ## Return the name of the received block at the supplied relative position.
  let i = L.gridIndex()
  if i < 0: L.pushnil() else: L.pushstring(blockNames.shortName(gridBlock(i)))
  1

proc snapshotCallback*(fn: CFunction): bool =
  ## Allow only these side-effect-free snapshot functions during Lua bootstrap.
  fn in [luaBlockName, luaItemName, luaBlockId, luaItemId, luaCanonicalCraftItem, luaPilotGoalPlan, luaPilotExtractionIssue,
    luaRequestedCraftOutputs, luaHarvestGoal, luaBlockAt, luaBlockSolid, luaBlockNameAt]

proc registerBlockSnapshot*(L: PState) =
  ## Expose the current block grid and item registry to Lua.
  L.register("blockName", luaBlockName)
  L.register("itemName", luaItemName)
  L.register("blockId", luaBlockId)
  L.register("itemId", luaItemId)
  L.register("nativeCanonicalCraftItem", luaCanonicalCraftItem)
  L.register("nativePilotGoalPlan", luaPilotGoalPlan)
  L.register("nativePilotExtractionIssue", luaPilotExtractionIssue)
  L.register("nativeRequestedCraftOutputs", luaRequestedCraftOutputs)
  L.register("nativeHarvestGoal", luaHarvestGoal)
  L.createtable(0, 3)
  L.setFn("at", luaBlockAt)
  L.setFn("solid", luaBlockSolid)
  L.setFn("name", luaBlockNameAt)
  L.setglobal("blocks")
