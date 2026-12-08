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

proc stockKey(cell: BlockPosition): string =
  ## Key a connection by its physical cell within this level.
  $cell.x & "," & $cell.y & "," & $cell.z

proc readStockConnection(L: PState; connections, observedPeer: cint; key: string):
    tuple[read: ChestRead, issue: string] =
  ## Record only a consistent fresh connection and count a joined inventory once.
  var peer = key
  if L.kind(observedPeer) > TNIL:
    let cell = L.observedPosition(observedPeer)
    if cell.isNone: return (connectionChanged, "Minecraft did not confirm the chest connection")
    peer = cell.get().stockKey()
  let read = inventoryRead(key, peer, L.optionalTextField(connections, key.cstring),
    L.optionalTextField(connections, peer.cstring))
  if read == connectionChanged: return (read, "the chest connection changed during the inventory check")
  L.pushstring(peer)
  L.setfield(connections, key.cstring)
  L.pushstring(key)
  L.setfield(connections, peer.cstring)
  (read, "")

proc luaFirstStockRead(L: PState): cint {.cdecl.} =
  ## Keep the caller's per-pass connection map and identify newly seen inventories.
  let (read, issue) = L.readStockConnection(1, 3, L.toString(2))
  if issue != "":
    L.pushnil()
    L.pushstring(issue)
    return 2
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

iterator observedStockRows(L: PState; items: cint): tuple[ordinal: int, stock: ObservedStockSlot] =
  ## Read known slot metadata and retain the raw row's ordinal for exact callbacks.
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
    yield (index, stock)
    inc index
  L.pop()

proc readOrdinaryStock*(L: PState, items: cint): seq[OrdinaryStockSlot] =
  ## Decode only freshly observed, explicitly ordinary slots.
  for (_, stock) in L.observedStockRows(items):
    let slot = ordinaryStockSlot(stock)
    if slot.isSome: result.add slot.get()

proc eligibleWithdrawalStock(L: PState; items, eligible: cint; item: string): Option[seq[OrdinaryStockSlot]] =
  ## Require known custom metadata for this item and apply the caller's synchronous slot predicate.
  var slots: seq[OrdinaryStockSlot]
  for (ordinal, stock) in L.observedStockRows(items):
    if stock.item != item: continue
    if stock.custom.isNone: return
    if L.toBool(eligible):
      L.pushvalue(eligible)
      discard L.geti(items, ordinal)
      let issue = L.call(1, 1)
      if issue != "": raise newException(LuaError, issue)
      let accepted = L.toBool(-1)
      L.pop()
      if not accepted: continue
    let slot = ordinaryStockSlot(stock)
    if slot.isSome: slots.add slot.get()
  some(slots)

proc pushOrdinaryWithdrawals(L: PState; choices: openArray[OrdinaryWithdrawal]) =
  ## Keep the current Lua receipt format, including the optional per-slot hold.
  L.createtable(choices.len.cint, 0)
  for i, choice in choices:
    L.createtable(0, 3)
    L.pushinteger(choice.slot)
    L.setfield(-2, "slot")
    L.pushinteger(choice.count)
    L.setfield(-2, "count")
    if choice.held > 0:
      L.pushinteger(choice.held)
      L.setfield(-2, "held")
    L.seti(-2, i + 1)

proc luaOrdinaryWithdrawals(L: PState): cint {.cdecl.} =
  ## Plan exact withdrawals from the available ordinary slots for existing callers.
  let (choices, keep, observed) = plannedWithdrawals(L.readOrdinaryStock(1), L.toString(2),
    L.toInt(3).int, max(0, L.toInt(4).int))
  L.pushOrdinaryWithdrawals(choices)
  L.pushinteger(keep)
  L.pushinteger(observed)
  3

proc planObservedWithdrawals(L: PState; items, eligible: cint; item: string; deficit, keep: int):
    Option[tuple[choices: seq[OrdinaryWithdrawal], uncovered: int]] =
  ## Plan one physical inventory and distinguish unknown matching metadata from ordinary stock.
  let source = L.eligibleWithdrawalStock(items, eligible, item)
  if source.isSome:
    let (choices, uncovered, _) = plannedWithdrawals(source.get(), item, deficit, max(0, keep))
    result = some((choices, uncovered))

proc luaObservedOrdinaryWithdrawals(L: PState): cint {.cdecl.} =
  ## Expose one observed inventory plan for the earlier Lua bundle during native reload.
  let source = L.planObservedWithdrawals(1, 5, L.toString(2), L.toInt(3).int, L.toInt(4).int)
  if source.isNone:
    L.pushnil()
    L.pushnil()
    L.pushstring("supply stack metadata is unavailable")
    return 3
  let (choices, keep) = source.get()
  L.pushOrdinaryWithdrawals(choices)
  L.pushinteger(keep)
  2

proc matchesWithdrawalContainer(L: PState; original, current: cint): bool =
  ## Confirm the same block kind and inventory size before reconciling its actual connection.
  sameWithdrawalContainer(L.textField(original, "block"), L.textField(current, "block"),
    L.intField(original, "containerSlots"), L.intField(current, "containerSlots"))

proc luaMatchesWithdrawalContainer(L: PState): cint {.cdecl.} =
  ## Expose the shape check for the earlier Lua bundle during native reload.
  L.pushbool(L.matchesWithdrawalContainer(1, 2))
  1

proc luaConfirmedWithdrawalSlot(L: PState): cint {.cdecl.} =
  ## Return the same fresh stack record so a caller can also inspect tool metadata.
  let item = L.toString(2)
  let planned = OrdinaryWithdrawal(slot: L.intField(3, "slot").get(-1),
    count: L.intField(3, "count").get(0), held: L.intField(3, "held").get(0))
  for (ordinal, observed) in L.observedStockRows(1):
    let stack = ordinaryStockSlot(observed)
    if stack.isSome and confirmsWithdrawalSlot(stack.get(), item, planned):
      discard L.geti(1, ordinal)
      return 1
  L.pushnil()
  1

proc luaSelectOrdinaryInventory(L: PState): cint {.cdecl.} =
  ## Select exact slots from the adapter's matching inventory observation.
  var items: seq[ObservedStockSlot]
  for (_, stock) in L.observedStockRows(1): items.add stock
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

proc excludeIngredientSource(L: PState; supplies: cint; rejected: BlockPosition): bool =
  ## Remove the same unreachable physical source from each affected ingredient total.
  L.pushnil()
  while L.next(supplies) != 0:
    if L.kind(-1) == TTABLE:
      result = L.removeObservedSource(L.absIndex(-1), rejected) or result
    L.pop()

proc luaExcludeIngredientSource(L: PState): cint {.cdecl.} =
  ## Invalidate a failed reach assumption before reconsidering a recipe.
  L.pushbool(L.excludeIngredientSource(1, L.position(2)))
  1

proc luaNextOrdinarySource(L: PState): cint {.cdecl.} =
  ## Take the next census row in its recorded order while the request or reserve is outstanding.
  let
    deficit = L.intField(1, "deficit").get()
    keep = L.intField(1, "keep").get()
    skipDepleted = L.boolField(1, "recipe")
  if (deficit > 0 or keep > 0) and L.kind(2) == TTABLE and L.getfield(2, "chests") == TTABLE:
    let sources = L.absIndex(-1)
    var ordinal = L.intField(1, "ordinal").get(0) + 1
    while L.geti(sources, ordinal) == TTABLE:
      if not skipDepleted or L.quantity(-1) > 0:
        L.pushinteger(ordinal)
        L.setfield(1, "ordinal")
        return 1
      L.pop()
      inc ordinal
  L.pushnil()
  1

proc luaRejectOrdinarySource(L: PState): cint {.cdecl.} =
  ## Retain the scan's original refusal priority and update the optional current recipe census.
  let recipe = L.boolField(1, "recipe")
  if L.kind(4) == TSTRING and (recipe or L.optionalTextField(1, "reason").isNone):
    L.pushvalue(4)
    L.setfield(1, "reason")
  if L.kind(5) == TTABLE:
    let cell = L.position(3)
    if L.excludeIngredientSource(2, cell):
      L.pushvalue(3)
      L.setfield(5, cell.stockKey().cstring)
      if recipe:
        L.pushbool(true)
        L.setfield(1, "replan")
  0

proc observedStockConnection(L: PState; connections, source, view: cint): tuple[read: ChestRead, issue: string] =
  ## Compare the physical source and its other lid with the caller's prior observations.
  let key = L.position(source).stockKey()
  discard L.getfield(view, "chestPeer")
  result = L.readStockConnection(connections, L.absIndex(-1), key)
  L.pop()

proc scanStockConnection(L: PState): tuple[read: ChestRead, issue: string] =
  ## Keep the original connection map alongside the ordered source cursor.
  if L.getfield(1, "connections") != TTABLE:
    L.pop()
    L.createtable(0, 0)
    L.pushvalue(-1)
    L.setfield(1, "connections")
  result = L.observedStockConnection(L.absIndex(-1), 2, 3)
  L.pop()

proc updateSingleSource(L: PState; entry, source, view: cint; remaining: int64) =
  ## Update one census source only when the read represents a single physical inventory.
  let single = L.getfield(view, "chestPeer") <= TNIL
  L.pop()
  if single:
    L.replaceSourceCount(entry, source, remaining)

proc luaStartRecipeSource(L: PState): cint {.cdecl.} =
  ## Fetch the missing ingredients and the reserve carried into crafting.
  let
    needed = L.toInt(1)
    held = L.toInt(2)
    carried = L.toInt(3)
    canReplan = L.toBool(4)
  L.createtable(0, 4)
  L.pushinteger(needed + held - carried)
  L.setfield(-2, "deficit")
  L.pushinteger(0)
  L.setfield(-2, "keep")
  L.pushbool(true)
  L.setfield(-2, "recipe")
  L.pushbool(canReplan)
  L.setfield(-2, "canReplan")
  1

proc luaPlanOrdinarySource(L: PState): cint {.cdecl.} =
  ## Plan once from a fresh inventory, using the caller's actual reserve and census policy.
  L.settop(6)
  if L.getfield(3, "items") != TTABLE:
    L.pushnil()
    L.pushstring("the supply chest is unavailable")
    return 2
  let items = L.absIndex(-1)
  let (read, issue) = L.scanStockConnection()
  if issue != "":
    L.pushnil()
    L.pushstring(issue)
    return 2
  if read == alreadyCounted:
    L.createtable(0, 0)
    return 1
  let
    item = L.toString(4)
    deficit = L.intField(1, "deficit").get()
  if L.boolField(1, "recipe"):
    let (choices, _, observed) = plannedWithdrawals(L.readOrdinaryStock(items), item, deficit, 0)
    if L.boolField(1, "canReplan") and observed.int64 < L.quantity(2):
      L.pushbool(true)
      L.setfield(1, "replan")
    L.updateSingleSource(6, 2, 3, observed.int64)
    L.pushOrdinaryWithdrawals(choices)
    return 1
  let planned = L.planObservedWithdrawals(items, 5, item, deficit, L.intField(1, "keep").get())
  if planned.isNone:
    L.pushnil()
    L.pushstring("supply stack metadata is unavailable")
    return 2
  let (choices, uncovered) = planned.get()
  L.pushinteger(uncovered)
  L.setfield(1, "keep")
  L.pushOrdinaryWithdrawals(choices)
  1

proc luaApplyRecipeSourceTransfer(L: PState): cint {.cdecl.} =
  ## Account for the confirmed debit and outstanding carried demand before the adapter handles a transfer error.
  let moved = L.toInt(5)
  L.updateSingleSource(2, 3, 4, L.quantity(3) - moved)
  L.pushinteger(L.intField(1, "deficit").get().int64 - moved)
  L.setfield(1, "deficit")
  0

proc luaRecheckOrdinarySource(L: PState): cint {.cdecl.} =
  ## Confirm the same observed container shape and connection before the caller transfers a slot.
  if not L.matchesWithdrawalContainer(3, 4):
    L.pushbool(false)
    L.pushstring("the supply chest changed")
    return 2
  let (_, issue) = L.observedStockConnection(1, 2, 4)
  L.pushbool(issue == "")
  if issue != "":
    L.pushstring(issue)
    return 2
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
  L.register("nativeOrdinaryWithdrawals", luaOrdinaryWithdrawals)
  L.register("nativeObservedOrdinaryWithdrawals", luaObservedOrdinaryWithdrawals)
  L.register("nativeMatchesWithdrawalContainer", luaMatchesWithdrawalContainer)
  L.register("nativeConfirmedWithdrawalSlot", luaConfirmedWithdrawalSlot)
  L.register("nativeAvailableStock", luaAvailableStock)
  L.register("nativeIngredientOrder", luaIngredientOrder)
  L.register("nativeSetIngredientSourceCount", luaSetIngredientSourceCount)
  L.register("nativeExcludeIngredientSource", luaExcludeIngredientSource)
  L.register("nativeNextOrdinarySource", luaNextOrdinarySource)
  L.register("nativeRejectOrdinarySource", luaRejectOrdinarySource)
  L.register("nativeStartRecipeSource", luaStartRecipeSource)
  L.register("nativePlanOrdinarySource", luaPlanOrdinarySource)
  L.register("nativeApplyRecipeSourceTransfer", luaApplyRecipeSourceTransfer)
  L.register("nativeRecheckOrdinarySource", luaRecheckOrdinarySource)
