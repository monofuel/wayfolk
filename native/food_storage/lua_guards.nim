## Read the exact observed chest and inventory fields for food custody.

import
  std/[options, tables],
  ../[food_storage, lua53, lua_fields, lua_values]

proc optionalFlag(L: PState, index: cint, name: cstring): Option[bool] =
  ## A missing metadata flag must remain distinct from an observed false value.
  if L.getfield(index, name) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc exactInteger(L: PState, index: cint, name: cstring): Option[int] =
  ## A partial or unavailable numeric slot field is not proof of a quantity.
  let kind = L.getfield(index, name)
  try:
    if kind in [TNUMBER, TSTRING]: result = some(L.toInt(-1).int)
  except LuaError:
    discard
  L.pop()

proc observedChest(L: PState, index: cint): Option[FoodChest] =
  ## Read a recorded cell without inventing a position or chest identity.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.exactInteger(index, "x"), L.exactInteger(index, "y"), L.exactInteger(index, "z"))
  if x.isSome and y.isSome and z.isSome:
    result = some(FoodChest(x: x.get(), y: y.get(), z: z.get(), storageId: L.optionalTextField(index, "storageId")))

proc integerField(L: PState, key: cstring, value: int) =
  ## Keep the original integral field representation at the Lua boundary.
  L.pushinteger(value)
  L.setfield(-2, key)

proc pushChest(L: PState, chest: FoodChest) =
  ## Return just the exact block coordinates and its confirmed identity.
  L.createtable(0, 4)
  L.integerField("x", chest.x)
  L.integerField("y", chest.y)
  L.integerField("z", chest.z)
  L.pushstring(chest.storageId.get())
  L.setfield(-2, "storageId")

proc luaFoodChests(L: PState): cint {.cdecl.} =
  ## Select actual retained locations, with one record per physical chest cell.
  var
    locations: seq[Option[FoodChest]]
    layout: FoodChestLayout
  if L.kind(1) != TTABLE:
    layout.failure = "the request has no recorded food chest locations"
  else:
    var index = 1
    while L.geti(1, index) > TNIL:
      locations.add L.observedChest(L.absIndex(-1))
      L.pop()
      inc index
    L.pop()
    layout = selectedFoodChests(locations)
  if layout.failure != "":
    L.pushnil()
    L.pushnil()
    L.pushstring(layout.failure)
    return 3
  L.createtable(layout.locations.len.cint, 0)
  for index, chest in layout.locations:
    L.pushChest(chest)
    L.seti(-2, index + 1)
  L.createtable(0, layout.identities.len.cint)
  for key, identity in layout.identities:
    L.pushstring(identity)
    L.setfield(-2, key.cstring)
  2

proc observedSlot(L: PState, index: cint): FoodSlotObservation =
  ## Read only the fields an exact stack transfer can verify.
  FoodSlotObservation(index: L.exactInteger(index, "slot"), count: L.exactInteger(index, "count"),
    maximum: L.exactInteger(index, "maxCount"), item: L.optionalTextField(index, "item"),
    custom: L.optionalFlag(index, "custom"), food: L.optionalFlag(index, "food"))

proc pushSlot(L: PState, slot: FoodSlotObservation) =
  ## Export the already verified stack fields in their previous Lua format.
  L.createtable(0, 6)
  L.integerField("slot", slot.index.get())
  L.integerField("count", slot.count.get())
  L.integerField("maxCount", slot.maximum.get())
  L.pushstring(slot.item.get())
  L.setfield(-2, "item")
  L.pushbool(slot.custom.get())
  L.setfield(-2, "custom")
  L.pushbool(slot.food.get())
  L.setfield(-2, "food")

proc luaFoodSlots(L: PState): cint {.cdecl.} =
  ## Verify the observed container and translate each exact slot once.
  let at = L.observedChest(1)
  if at.isNone or L.kind(2) != TTABLE:
    L.pushnil()
    L.pushstring("food chest location or contents are unavailable")
    return 2
  discard L.getfield(2, "chestPeer")
  let paired = L.toBool(-1)
  L.pop()
  var view = FoodContainer(blockName: L.textField(2, "block"), identity: L.textField(2, "storageId"),
    paired: paired, guarded: L.boolField(2, "exactStackTransfer"), locked: L.optionalFlag(2, "containerProtected"),
    slots: L.exactInteger(2, "containerSlots").get(0))
  if L.getfield(2, "items") == TTABLE:
    view.hasItems = true
    let items = L.absIndex(-1)
    var index = 1
    while L.geti(items, index) > TNIL:
      view.items.add(if L.kind(-1) == TTABLE: L.observedSlot(L.absIndex(-1)) else: FoodSlotObservation())
      L.pop()
      inc index
    L.pop()
  L.pop()
  let slots = exactFoodSlots(at.get(), view)
  if slots.failure != "":
    L.pushnil()
    L.pushstring(slots.failure)
    return 2
  L.createtable(0, 27)
  for index, slot in slots.items:
    if slot.isSome:
      L.pushSlot(slot.get())
      L.seti(-2, index)
  L.pushstring(view.blockName)
  2

proc luaFoodIdentity(L: PState): cint {.cdecl.} =
  ## A retained transfer must still have its original block identity.
  let at = L.observedChest(1)
  L.pushbool(at.isSome and at.get().storageId.get("").len == 36)
  1

proc luaFoodSlotMatches(L: PState): cint {.cdecl.} =
  ## Confirm the real matching slot just before a write or during recovery.
  let slot = if L.kind(1) == TTABLE: some(L.observedSlot(1)) else: none(FoodSlotObservation)
  L.pushbool(matchesFoodSlot(slot, L.toString(2), L.toInt(3).int, L.toInt(4).int))
  1

proc luaFoodCarry(L: PState): cint {.cdecl.} =
  ## Confirm a free slot or the exact carried stack before a guarded transfer.
  var items: seq[FoodSlotObservation]
  var index = 1
  while L.geti(1, index) == TTABLE:
    items.add L.observedSlot(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  let carry = foodCarry(items, L.toString(2), L.toInt(3).int)
  if carry.room: L.pushbool(true)
  elif carry.slot.isSome: L.pushinteger(carry.slot.get())
  else:
    L.pushnil()
    L.pushstring(carry.failure)
    return 2
  1

proc registerFoodGuards*(L: PState) =
  ## Expose only pure observation checks to the existing transfer executor.
  L.register("nativeFoodChests", luaFoodChests)
  L.register("nativeFoodIdentity", luaFoodIdentity)
  L.register("nativeFoodSlots", luaFoodSlots)
  L.register("nativeFoodSlotMatches", luaFoodSlotMatches)
  L.register("nativeFoodCarry", luaFoodCarry)
