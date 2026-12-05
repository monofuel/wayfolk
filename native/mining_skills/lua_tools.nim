## Read exact harvest options and pending recipe targets from each actor.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values],
  ./tools

proc luaHarvestItems(L: PState): seq[string] =
  ## Keep the Minecraft harvest list's original fallback order.
  if L.kind(1) != TTABLE: return
  var row = 1
  while L.geti(1, row) == TSTRING:
    result.add L.toString(-1)
    L.pop()
    inc row
  L.pop()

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

proc retainedMiningUse(L: PState, index: cint): Option[MiningToolUse] =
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

proc luaConfirmMiningUse(L: PState): cint {.cdecl.} =
  ## Recheck the same slot against the actual ordinary inventory snapshot.
  let before = L.retainedMiningUse(1)
  var confirmed = false
  if before.isSome and L.kind(2) == TTABLE:
    var row = 1
    while L.geti(2, row) == TTABLE:
      let observed = L.observedMiningUse(-1, L.intField(-1, "slot").get(-1))
      L.pop()
      if observed.isSome and confirmsMiningUse(before.get(), observed.get()):
        confirmed = true
        break
      inc row
    if not confirmed: L.pop()
  L.pushbool(confirmed)
  1

proc registerMiningTools*(L: PState) =
  ## Bind the typed plans while each player host obtains the selected actual tool.
  L.register("nativeMiningOptions", luaMiningOptions)
  L.register("nativePilotMiningTool", luaPilotMiningTool)
  L.register("nativeBindMiningUse", luaBindMiningUse)
  L.register("nativeConfirmMiningUse", luaConfirmMiningUse)
