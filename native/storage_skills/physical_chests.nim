## Preserve a single stock count for either observed lid of a joined chest.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, storage_skills],
  ../observations/queries,
  ./capacity_network

proc observedPosition*(L: PState, index: cint): Option[BlockPosition] =
  ## Return an exact reported block cell, or an unavailable observation.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome:
    some(BlockPosition(x: x.get(), y: y.get(), z: z.get()))
  else:
    none(BlockPosition)

proc observedChestPeer*(L: PState, index: cint): Option[BlockPosition] =
  ## Read the other lid of the observed physical container, if present.
  if L.kind(index) != TTABLE: return
  discard L.getfield(index, "chestPeer")
  result = L.observedPosition(-1)
  L.pop()

proc luaJoinedChests(L: PState): cint {.cdecl.} =
  ## Compare each chest's actual peer with the two recorded cells.
  let first = L.observedPosition(3)
  let second = L.observedPosition(4)
  L.pushbool(first.isSome and second.isSome and L.kind(1) == TTABLE and L.kind(2) == TTABLE and
    joinedChests(first.get(), second.get(), L.observedChestPeer(1), L.observedChestPeer(2),
      L.intField(1, "containerSlots").get(0), L.intField(2, "containerSlots").get(0)))
  1

proc luaSameStorageCell(L: PState): cint {.cdecl.} =
  ## Compare two known chest positions without using their signs as identity.
  let first = L.observedPosition(1)
  L.pushbool(first.isSome and first == L.observedPosition(2))
  1

proc luaFirstStockRead(L: PState): cint {.cdecl.} =
  ## Keep the caller's per-pass connection map and identify newly seen inventories.
  let key = L.toString(2)
  var peer = key
  if L.kind(3) > TNIL:
    if L.kind(3) != TTABLE:
      L.pushnil()
      L.pushstring("Minecraft did not confirm the chest connection")
      return 2
    let (x, y, z) = (L.intField(3, "x"), L.intField(3, "y"), L.intField(3, "z"))
    if x.isNone or y.isNone or z.isNone:
      L.pushnil()
      L.pushstring("Minecraft did not confirm the chest connection")
      return 2
    peer = $x.get() & "," & $y.get() & "," & $z.get()
  let read = inventoryRead(key, peer, L.optionalTextField(1, key.cstring),
    L.optionalTextField(1, peer.cstring))
  if read == connectionChanged:
    L.pushnil()
    L.pushstring("the chest connection changed during the inventory check")
    return 2
  L.pushstring(peer)
  L.setfield(1, key.cstring)
  L.pushstring(key)
  L.setfield(1, peer.cstring)
  L.pushbool(read == first)
  1

proc readChestRoom*(L: PState, index: cint): Option[ChestRoomRead] =
  let chest = L.absIndex(index)
  if L.kind(chest) != TTABLE or L.textField(chest, "block") notin ["chest", "trapped_chest"]: return
  if L.getfield(chest, "items") != TTABLE:
    L.pop()
    return
  let items = L.absIndex(-1)
  var known = ChestRoomRead(slots: L.intField(chest, "containerSlots").get(0))
  var i = 1
  while L.geti(items, i) == TTABLE:
    let row = L.absIndex(-1)
    var custom: Option[bool]
    if L.getfield(row, "custom") == TBOOLEAN: custom = some(L.toBool(-1))
    L.pop()
    known.stacks.add ChestStackRoom(item: L.textField(row, "item"), count: L.intField(row, "count").get(0),
      maximum: L.intField(row, "maxCount"), slot: L.intField(row, "slot"), custom: custom)
    L.pop()
    inc i
  L.pop(2)
  some(known)

proc luaOrdinaryChestRoom(L: PState): cint {.cdecl.} =
  let known = L.readChestRoom(1)
  if known.isNone: L.pushnil()
  else: L.pushRecord(ordinaryChestRoom(known.get().slots, known.get().stacks, L.toString(2)))
  1

proc luaStorageCapacityFull(L: PState): cint {.cdecl.} =
  let chest = L.readChestRoom(2)
  var item: Option[string]
  if L.kind(3) == TSTRING: item = some(L.toString(3))
  let observed = if chest.isSome: storageCapacity(chest.get(), L.toString(1), item) else: CapacityRead()
  L.pushRecord(observed.full)
  L.pushbool(observed.sortable)
  2

proc luaSameStorageCapacitySource(L: PState): cint {.cdecl.} =
  let first = L.observedPosition(1)
  if first.isSome:
    L.pushbool(first == L.observedPosition(2) and L.optionalTextField(1, "item") == L.optionalTextField(2, "item"))
  else:
    L.pushbool(L.kind(1) == TNIL and L.kind(2) == TNIL)
  1

proc luaConfirmedWithdrawalSlot(L: PState): cint {.cdecl.} =
  ## Return the same fresh stack record so a caller can also inspect tool metadata.
  let item = L.toString(2)
  let planned = OrdinaryWithdrawal(slot: L.intField(3, "slot").get(-1),
    count: L.intField(3, "count").get(0), held: L.intField(3, "held").get(0))
  var row = 1
  while L.geti(1, row) == TTABLE:
    let stack = OrdinaryStockSlot(item: L.textField(-1, "item"), slot: L.intField(-1, "slot").get(-2),
      count: L.intField(-1, "count").get(0))
    if L.provenFalse(-1, "custom") and confirmsWithdrawalSlot(stack, item, planned):
      return 1
    L.pop()
    inc row
  L.pop()
  L.pushnil()
  1

iterator observedStock(L: PState, items: cint): ObservedStockSlot =
  ## Decode observed inventory rows without defaulting unknown stack metadata.
  var index = 1
  while L.geti(items, index) == TTABLE:
    let
      row = L.absIndex(-1)
      slot = L.intField(row, "slot")
      count = L.intField(row, "count")
    var custom: Option[bool]
    if L.getfield(row, "custom") == TBOOLEAN: custom = some(L.toBool(-1))
    L.pop()
    let stock = ObservedStockSlot(item: L.textField(row, "item"), slot: slot, count: count, custom: custom)
    L.pop()
    yield stock
    inc index
  L.pop()

proc readOrdinaryStock*(L: PState, items: cint): seq[OrdinaryStockSlot] =
  ## Decode only freshly observed, explicitly ordinary slots.
  for row in L.observedStock(items):
    if row.slot.isSome and row.count.isSome and row.custom == some(false):
      result.add OrdinaryStockSlot(item: row.item, slot: row.slot.get(), count: row.count.get())

proc luaSelectOrdinaryInventory(L: PState): cint {.cdecl.} =
  ## Select exact slots from the adapter's matching inventory observation.
  var items: seq[ObservedStockSlot]
  for stock in L.observedStock(1): items.add stock
  L.pushRecord(selectOrdinaryInventory(items))
  1

proc counts(L: PState, index: cint): Table[string, int64] =
  ## Read exact item names and quantities from a transient stock or reserve table.
  L.pushnil()
  while L.next(index) != 0:
    result[L.toString(-2)] = L.toNumber(-1).int64
    L.pop()

proc luaAvailableStock(L: PState): cint {.cdecl.} =
  ## Deduct each accepted material reserve from the independently observed stock.
  L.pushinteger(availableStock(L.counts(1), L.counts(2)))
  1

proc position(L: PState, index: cint): BlockPosition =
  ## Read a source's exact physical coordinates without using a label as identity.
  BlockPosition(x: L.intField(index, "x").get(), y: L.intField(index, "y").get(), z: L.intField(index, "z").get())

proc nearestIngredient(L: PState, item: string): Option[BlockPosition] =
  ## The ingredient census has already ordered each item's physical source list.
  if L.getfield(1, item.cstring) == TTABLE:
    if L.getfield(-1, "chests") == TTABLE:
      if L.geti(-1, 1) == TTABLE:
        let row = L.gettop()
        let (x, y, z) = (L.intField(row, "x"), L.intField(row, "y"), L.intField(row, "z"))
        if x.isSome and y.isSome and z.isSome:
          result = some(BlockPosition(x: x.get(), y: y.get(), z: z.get()))
      L.pop()
    L.pop()
  L.pop()

proc luaIngredientOrder(L: PState): cint {.cdecl.} =
  var choices: seq[IngredientOption]
  if L.kind(1) == TTABLE and L.kind(2) == TTABLE and L.kind(3) == TTABLE:
    var index = 1
    while L.geti(2, index) == TSTRING:
      let item = L.toString(-1)
      let nearest = L.nearestIngredient(item)
      if nearest.isSome: choices.add IngredientOption(item: item, nearest: nearest.get())
      L.pop()
      inc index
    L.pop()
    L.pushRecord(ingredientOrder(choices, L.numberField(3, "x"), L.numberField(3, "y"), L.numberField(3, "z")))
  else:
    L.createtable(0, 0)
  1

proc quantity(L: PState, index: cint): int64 =
  ## Read the current physical source or aggregate count, which may exceed a block coordinate.
  if L.getfield(index, "count") == TNUMBER: result = L.toNumber(-1).int64
  L.pop()

proc replaceSourceCount(L: PState, entry, source: cint, count: int64) =
  ## Update the census entry and its physical source from one observation.
  L.pushinteger(revisedIngredientTotal(L.quantity(entry), L.quantity(source), count))
  L.setfield(entry, "count")
  L.pushinteger(count)
  L.setfield(source, "count")

proc luaSetIngredientSourceCount(L: PState): cint {.cdecl.} =
  ## Keep stock from other chests available when this one changes.
  L.replaceSourceCount(1, 2, L.toInt(3))
  0

proc removeObservedSource(L: PState, entry: cint, rejected: BlockPosition): bool =
  ## Remove only this observed source from the transient ingredient totals.
  if L.getfield(entry, "chests") == TTABLE:
    let sources = L.absIndex(-1)
    var index = 1
    while L.geti(sources, index) == TTABLE:
      let source = L.absIndex(-1)
      if L.position(source) == rejected:
        let count = L.quantity(source)
        if count > 0:
          L.replaceSourceCount(entry, source, 0)
          result = true
      L.pop()
      inc index
    L.pop()
  L.pop()

proc luaExcludeIngredientSource(L: PState): cint {.cdecl.} =
  ## Invalidate a failed reachable-source assumption for this plan before reconsidering a recipe.
  let rejected = L.position(2)
  var changed = false
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-1) == TTABLE:
      changed = L.removeObservedSource(L.absIndex(-1), rejected) or changed
    L.pop()
  L.pushbool(changed)
  1

proc registerPhysicalChests*(L: PState) =
  L.register("nativeSameStorageCell", luaSameStorageCell)
  ## Share physical stock accounting with crafting, mining and workshop policy.
  L.register("nativeFirstStockRead", luaFirstStockRead)
  L.register("nativeJoinedChests", luaJoinedChests)
  L.register("nativeOrdinaryChestRoom", luaOrdinaryChestRoom)
  L.register("nativeStorageCapacityFull", luaStorageCapacityFull)
  L.register("nativeSameStorageCapacitySource", luaSameStorageCapacitySource)
  L.register("nativeSelectOrdinaryInventory", luaSelectOrdinaryInventory)
  L.register("nativeConfirmedWithdrawalSlot", luaConfirmedWithdrawalSlot)
  L.register("nativeAvailableStock", luaAvailableStock)
  L.register("nativeIngredientOrder", luaIngredientOrder)
  L.register("nativeSetIngredientSourceCount", luaSetIngredientSourceCount)
  L.register("nativeExcludeIngredientSource", luaExcludeIngredientSource)
