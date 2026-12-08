## Read ordinary slot observations and expose shared hotbar decisions.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, tool_skills]

proc durabilityAt*(L: PState, table: cint): Durability =
  ## Keep missing durability and custom flags distinct from ordinary stack metadata.
  if L.kind(table) != TTABLE: return
  let index = L.absIndex(table)
  if L.getfield(index, "damage") == TNUMBER: result.damage = some(L.toNumber(-1))
  L.pop()
  if L.getfield(index, "maxDamage") == TNUMBER: result.maximum = some(L.toNumber(-1))
  L.pop()
  if L.getfield(index, "custom") == TBOOLEAN: result.custom = some(L.toBool(-1))
  L.pop()

proc observedTools*(L: PState, nestedMetadata: bool, table: cint = 1): Option[seq[ObservedTool]] =
  ## Decode the actual inventory slots, returning unknown for an incomplete slot list.
  if L.kind(table) != TTABLE: return
  let items = L.absIndex(table)
  let top = L.gettop()
  defer: L.settop(top)
  var inventory: seq[ObservedTool]
  var offset = 1
  while L.geti(items, offset) != TNIL:
    if L.kind(-1) != TTABLE: return
    let index = L.absIndex(-1)
    let slot = L.intField(index, "slot")
    if slot.isNone: return
    var metadata: Durability
    if nestedMetadata:
      discard L.getfield(index, "metadata")
      metadata = L.durabilityAt(-1)
      L.pop()
    else:
      metadata = L.durabilityAt(index)
    inventory.add ObservedTool(item: L.textField(index, "item"), slot: slot.get(),
      durability: metadata, count: L.intField(index, "count"))
    L.pop()
    inc offset
  some(inventory)

proc pushSlot*(L: PState, slot: Option[int]): cint =
  ## Return the observed slot number or nil if there is no supported selection.
  if slot.isSome: L.pushinteger(slot.get()) else: L.pushnil()
  1

proc luaEmptyHotbarSlot(L: PState): cint {.cdecl.} =
  ## Return a physically unoccupied hotbar slot.
  let inventory = L.observedTools(false)
  if inventory.isNone: return L.pushSlot(none(int))
  L.pushSlot(emptyHotbarSlot(inventory.get()))

proc luaEmptyHandPlan(L: PState): cint {.cdecl.} =
  ## Plan a verified inventory swap while retaining the actor's policy about reserved slots.
  let inventory = L.observedTools(false)
  if inventory.isNone:
    L.pushRecord(EmptyHandPlan(slot: -1, issue: "the carried slots could not be verified"))
    return 1
  var movable: set[0..8]
  if L.kind(2) == TTABLE:
    for slot in 0..8:
      if L.geti(2, slot) == TBOOLEAN and L.toBool(-1): movable.incl slot
      L.pop()
  L.pushRecord(emptyHandPlan(inventory.get(), movable, L.toBool(3), L.toBool(4)))
  1

proc luaHandParkingConfirmed(L: PState): cint {.cdecl.} =
  ## Compare the after-swap inventory with the same original slot and item metadata.
  let before = L.observedTools(false)
  let after = L.observedTools(false, 2)
  L.pushbool(before.isSome and after.isSome and
    handParkingConfirmed(before.get(), after.get(), L.toInt(3).int, L.toInt(4).int))
  1

proc luaSelectedHandClear(L: PState): cint {.cdecl.} =
  ## Check the live selected slot immediately before issuing a hand action.
  let slot = L.toInt(2).int
  let inventory = L.observedTools(false)
  var clear = inventory.isSome and slot in 0..8 and L.toInt(3).int == slot
  if clear:
    for stack in inventory.get():
      if stack.slot == slot:
        clear = false
        break
  L.pushbool(clear)
  1

proc luaFreeInventorySlots(L: PState): cint {.cdecl.} =
  ## Preserve unknown inventory as unknown instead of counting absent rows as free.
  let inventory = L.observedTools(false)
  if inventory.isSome: L.pushinteger(inventory.get().freeInventorySlots)
  else: L.pushnil()
  1

proc luaParkCarriedOutput(L: PState): cint {.cdecl.} =
  let inventory = L.observedTools(false)
  if inventory.isSome:
    L.pushRecord(parkCarriedOutput(inventory.get(), L.toString(2)))
  else:
    L.pushnil()
  1

proc luaHarvestSlot(L: PState): cint {.cdecl.} =
  ## Choose a usable tool or ordinary hand for a harvest without touching a custom slot.
  let inventory = L.observedTools(false)
  if inventory.isNone: return L.pushSlot(none(int))
  L.pushSlot(harvestSlot(inventory.get(), L.toString(2)))

proc luaBestWorkingTool(L: PState): cint {.cdecl.} =
  let inventory = L.observedTools(true)
  L.pushbool(inventory.isSome and bestWorkingTool(inventory.get(), L.toString(2), L.toNumber(3), L.toNumber(4)))
  1

proc luaOrdinaryHotbarPlan(L: PState): cint {.cdecl.} =
  ## Preserve the actor's eligible slots while choosing the movement from observed stock.
  let inventory = L.observedTools(false)
  if inventory.isNone:
    L.pushRecord(OrdinaryHotbarPlan(source: -1, slot: -1, issue: "cannot inspect the carried slots"))
    return 1
  var allowed: set[0..35] = {0..35}
  if L.kind(3) == TTABLE:
    allowed = {}
    for slot in 0..35:
      if L.geti(3, slot) == TBOOLEAN and L.toBool(-1): allowed.incl slot
      L.pop()
  L.pushRecord(ordinaryHotbarPlan(inventory.get(), L.toString(2), allowed))
  1

proc luaPatternHotbarSwap(L: PState): cint {.cdecl.} =
  ## Preserve the caller's Lua pattern matches and select the actual hotbar movement.
  var
    slots: seq[PatternInventorySlot]
    row = 1
  while L.geti(1, row) == TTABLE:
    slots.add PatternInventorySlot(slot: L.intField(-1, "slot").get(-1),
      matching: L.boolField(-1, "matching"), retained: L.boolField(-1, "retained"))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(patternHotbarSwap(slots))
  1

proc luaToolUpkeepPlan(L: PState): cint {.cdecl.} =
  ## Decide which exact observed carried slots can move while a work tool stays available.
  let inventory = L.observedTools(true)
  if inventory.isNone:
    L.pushRecord(ToolUpkeepPlan(condition: "missing"))
    return 1
  var tiers: Table[string, bool]
  if L.kind(3) == TTABLE:
    L.pushnil()
    while L.next(3) != 0:
      if L.kind(-2) == TSTRING and L.kind(-1) == TBOOLEAN:
        tiers[L.toString(-2)] = L.toBool(-1)
      L.pop()
  L.pushRecord(toolUpkeepPlan(inventory.get(), L.toString(2), tiers, L.toNumber(4), L.toNumber(5), L.toBool(6)))
  1

proc luaToolUpkeepNeed(L: PState): cint {.cdecl.} =
  ## Select the next kind of upkeep without confusing unknown stored stock with zero.
  let
    plan = ToolUpkeepPlan(condition: L.textField(1, "condition"), retireSlot: L.intField(1, "retireSlot"))
    count = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  L.pushstring(toolUpkeepNeed(plan, L.toBool(2), count, L.toInt(4).int))
  1

proc registerHotbar*(L: PState) =
  ## Install inventory selection bindings for both player adapters.
  L.register("nativeEmptyHotbarSlot", luaEmptyHotbarSlot)
  L.register("nativeEmptyHandPlan", luaEmptyHandPlan)
  L.register("nativeHandParkingConfirmed", luaHandParkingConfirmed)
  L.register("nativeSelectedHandClear", luaSelectedHandClear)
  L.register("nativeFreeInventorySlots", luaFreeInventorySlots)
  L.register("nativeParkCarriedOutput", luaParkCarriedOutput)
  L.register("nativeHarvestSlot", luaHarvestSlot)
  L.register("nativeBestWorkingTool", luaBestWorkingTool)
  L.register("nativeOrdinaryHotbarPlan", luaOrdinaryHotbarPlan)
  L.register("nativePatternHotbarSwap", luaPatternHotbarSwap)
  L.register("nativeToolUpkeepPlan", luaToolUpkeepPlan)
  L.register("nativeToolUpkeepNeed", luaToolUpkeepNeed)
