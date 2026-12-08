## Read exact harvest options and pending recipe targets from each actor.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, tool_skills],
  ../tool_skills/lua_hotbar,
  ./tools

proc luaHarvestItems(L: PState, index: cint = 1): seq[string] =
  ## Keep the Minecraft harvest list's original fallback order.
  if L.kind(index) != TTABLE: return
  var row = 1
  while L.geti(index, row) == TSTRING:
    result.add L.toString(-1)
    L.pop()
    inc row
  L.pop()

proc luaCarriedMiningSlot(L: PState): cint {.cdecl.} =
  ## Combine the actor's inventory and harvest list with outstanding counts.
  let inventory = L.observedTools(true)
  if inventory.isNone: return L.pushSlot(none(int))
  let harvest = L.luaHarvestItems(2)
  var outstanding: Table[string, int]
  for item in harvest:
    let amount = L.intField(3, item.cstring)
    if amount.isSome: outstanding[item] = amount.get()
  L.pushSlot(carriedMiningSlot(inventory.get(), harvest, outstanding, L.toNumber(4), L.toNumber(5)))

proc luaMiningToolHotbar(L: PState): cint {.cdecl.} =
  ## Find the hotbar destination using physically occupied inventory slots.
  let inventory = L.observedTools(false)
  if inventory.isNone: return L.pushSlot(none(int))
  L.pushSlot(miningToolHotbar(inventory.get(), L.toInt(2).int))

proc luaHeldMiningTool(L: PState): cint {.cdecl.} =
  ## Read the current stack and its matching inspection metadata.
  let
    stack = ObservedTool(slot: L.intField(1, "slot").get(-1), item: L.textField(1, "item"),
      count: L.intField(1, "count"), durability: L.durabilityAt(2))
    outstanding = if L.kind(6) == TNUMBER: L.toInt(6).int else: -1
  L.pushbool(heldMiningTool(stack, L.toInt(3).int, L.toInt(4).int, L.luaHarvestItems(5),
    outstanding, L.toNumber(7), L.toNumber(8)))
  1

proc luaMiningOptions(L: PState): cint {.cdecl.} =
  ## Present actual alternatives in existing stocked and crafting preference order.
  var upkeep: Table[string, bool]
  if L.kind(2) == TTABLE:
    L.pushnil()
    while L.next(2) != 0:
      if L.kind(-2) == TSTRING: upkeep[L.toString(-2)] = L.toBool(-1)
      L.pop()
  L.pushRecord(miningToolOptions(L.luaHarvestItems(), upkeep))
  1

proc luaPilotMiningTool(L: PState): cint {.cdecl.} =
  ## Use only current ordinary inventory and the retained recipe's target.
  var carried, pending: Table[string, int]
  let harvest = L.luaHarvestItems()
  for item in harvest:
    let name = item.cstring
    carried[item] = L.intField(2, name).get(0)
    if L.kind(3) == TTABLE:
      if L.getfield(3, name) == TTABLE:
        let target = L.intField(L.absIndex(-1), "target")
        if target.isSome: pending[item] = target.get()
      L.pop()
  L.pushRecord(pilotMiningTool(harvest, carried, pending, L.toString(4)))
  1

proc observedMiningUse(L: PState, index: cint, slot: int): Option[MiningToolUse] =
  if L.kind(index) != TTABLE: return
  miningToolUse(slot, L.textField(index, "item"), L.intField(index, "count").get(0),
    L.provenFalse(index, "custom"), L.intField(index, "damage"), L.intField(index, "maxDamage"))

proc retainedMiningUse*(L: PState, index: cint): Option[MiningToolUse] =
  ## Older checkpoints can lack a slot or durability and are then unverified.
  if L.kind(index) != TTABLE: return
  miningToolUse(L.intField(index, "toolSlot").get(-1), L.textField(index, "tool"), 1, true,
    L.intField(index, "damage"), L.intField(index, "maxDamage"))

proc luaBindMiningUse(L: PState): cint {.cdecl.} =
  ## Record observed wear on the original pending cut immediately before input.
  let current = L.observedMiningUse(3, L.toInt(2).int)
  if current.isNone:
    L.pushbool(false)
    return 1
  let changed = current != L.retainedMiningUse(1)
  if changed:
    let use = current.get()
    for key, value in use.fieldPairs:
      L.pushRecord(value)
      L.setfield(1, key.cstring)
  L.pushbool(true)
  L.pushbool(changed)
  2

proc confirmedMiningUse*(L: PState, cut, inventory: cint): bool =
  ## Recheck the same slot against the actual ordinary inventory snapshot.
  let before = L.retainedMiningUse(cut)
  if before.isNone or L.kind(inventory) != TTABLE: return false
  let items = L.absIndex(inventory)
  var row = 1
  while L.geti(items, row) == TTABLE:
    let observed = L.observedMiningUse(-1, L.intField(-1, "slot").get(-1))
    L.pop()
    if observed.isSome and confirmsMiningUse(before.get(), observed.get()): return true
    inc row
  L.pop()

proc luaConfirmMiningUse(L: PState): cint {.cdecl.} =
  ## Return whether the retained cut's ordinary tool shows exactly one use.
  L.pushbool(L.confirmedMiningUse(1, 2))
  1

proc registerMiningTools*(L: PState) =
  ## Bind the typed plans while each player host obtains the selected actual tool.
  L.register("nativeCarriedMiningSlot", luaCarriedMiningSlot)
  L.register("nativeMiningToolHotbar", luaMiningToolHotbar)
  L.register("nativeHeldMiningTool", luaHeldMiningTool)
  L.register("nativeMiningOptions", luaMiningOptions)
  L.register("nativePilotMiningTool", luaPilotMiningTool)
  L.register("nativeBindMiningUse", luaBindMiningUse)
  L.register("nativeConfirmMiningUse", luaConfirmMiningUse)
