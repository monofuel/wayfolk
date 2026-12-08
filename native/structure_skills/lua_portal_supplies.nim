## Bind observed slots and retained portal material receipts.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ../mining_skills/lua_receipts,
  ./[lua_portal_frame, portal_ignition, portal_supplies, portals]

proc portalFieldPresent(L: PState, index: cint, field: cstring): bool =
  ## Read an outstanding action without inferring completion from an empty payload.
  discard L.getfield(index, field)
  result = L.toBool(-1)
  L.pop()

proc luaPortalSupplyRecovery(L: PState): cint {.cdecl.} =
  ## Bind the saved mined-material trip and every unsettled action to preparation.
  var state = PortalSupplyState(active: L.kind(1) == TTABLE, pendingTool: L.toBool(2),
    pendingExit: L.toBool(3), pendingTransfer: L.toBool(4))
  if state.active:
    state.returned = L.boolField(1, "returned")
    state.returning = L.boolField(1, "returning")
    if L.getfield(1, "trip") == TTABLE:
      state.exhaustedTrip = L.boolField(-1, "exhausted")
      state.returnedTrip = L.boolField(-1, "returned")
    L.pop()
    if L.getfield(1, "step") == TTABLE:
      let step = L.absIndex(-1)
      state.item = L.textField(step, "item")
      state.pendingCut = L.portalFieldPresent(step, "cut")
      state.pendingApproach = L.portalFieldPresent(step, "sourceApproach")
    L.pop()
    if L.getfield(1, "search") == TTABLE:
      if L.getfield(-1, "dig") == TTABLE:
        state.pendingDig = L.portalFieldPresent(L.absIndex(-1), "pending")
      L.pop()
    L.pop()
  L.pushRecord(portalSupplyRecovery(state))
  1

proc luaPortalMaterialNeeds(L: PState): cint {.cdecl.} =
  ## Enumerate the exact frame, scaffold and ignition requirements in work order.
  L.pushRecord(@PortalMaterialNeeds)
  1

proc luaPortalMaterialLedger(L: PState): cint {.cdecl.} =
  ## Record the initial carried reserve without crediting new production.
  L.pushRecord(portalMaterialLedger(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc readPortalLedger(L: PState, index: cint): PortalMaterialLedger =
  PortalMaterialLedger(baseline: L.intField(index, "baseline").get(),
    needed: L.intField(index, "needed").get(), used: L.intField(index, "used").get())

proc luaPortalMaterialTarget(L: PState): cint {.cdecl.} =
  L.pushinteger(portalMaterialTarget(L.readPortalLedger(1)))
  1

proc luaPortalSupplyReserve(L: PState): cint {.cdecl.} =
  L.pushinteger(portalSupplyReserve(L.toInt(1).int, L.toInt(2).int))
  1

proc luaPreparePortalMaterial(L: PState): cint {.cdecl.} =
  ## Initialize only a missing ledger and keep the earlier per-item wire intact.
  let
    item = L.textField(2, "item")
    have = L.toInt(3).int
    reserve = L.toInt(4).int
    created = L.getfield(1, item.cstring) == TNIL
  let ledger = if created: portalMaterialLedger(L.intField(2, "count").get(), have, reserve)
    else: L.readPortalLedger(-1)
  L.pop()
  if created:
    L.pushRecord(ledger)
    L.setfield(1, item.cstring)
  L.pushRecord(portalSupplyBalance(ledger, have, reserve))
  L.pushbool(created)
  2

proc luaPortalSupplyDeficit(L: PState): cint {.cdecl.} =
  ## A missing carried observation cannot settle a withdrawal.
  if L.kind(2) == TNUMBER:
    L.pushinteger(portalSupplyDeficit(L.toInt(1).int, L.toInt(2).int))
  else: L.pushnil()
  1

proc luaCreditPortalMaterial(L: PState): cint {.cdecl.} =
  ## Reconcile the confirmed physical withdrawal against the exact saved material row.
  var requestId, fetched: Option[int]
  var ledger: cint
  let item = L.textField(2, "item")
  if L.kind(1) == TTABLE and L.textField(1, "kind") == "portal":
    requestId = L.intField(1, "id")
    if L.getfield(1, "materials") == TTABLE and L.getfield(-1, item.cstring) == TTABLE:
      ledger = L.gettop()
      fetched = L.intField(ledger, "fetched")
  let moved = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  var transfer = PortalMaterialTransfer(item: item, direction: L.textField(2, "direction"),
    count: L.intField(2, "count"), moved: moved)
  if L.getfield(2, "payload") == TTABLE:
    transfer.id = L.intField(-1, "id")
    transfer.before = L.intField(-1, "fetched")
  let credit = portalMaterialCredit(transfer, requestId, fetched)
  if credit.fetched.isSome:
    L.pushRecord(credit.fetched)
    L.setfield(ledger, "fetched")
  L.pushbool(credit.problem == "")
  L.pushbool(credit.fetched.isSome)
  L.pushstring(credit.problem)
  3

proc luaNextPortalObsidianPass(L: PState): cint {.cdecl.} =
  let recovery = if L.toString(1) == "restockAfterReturn": restockAfterReturn else: readSupplies
  let carried = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  let prior = if L.kind(4) == TTABLE: some(PortalObsidianPass(before: L.intField(4, "before").get(),
    attempts: L.intField(4, "attempts").get())) else: none(PortalObsidianPass)
  L.pushRecord(nextPortalObsidianPass(recovery, L.toInt(2).int, carried, prior))
  1

proc luaPortalObsidianTools(L: PState): cint {.cdecl.} =
  let active = L.kind(1) == TTABLE
  L.pushRecord(portalObsidianTools(active, active and L.portalFieldPresent(1, "returned")))
  1

proc luaPortalMiningToolBlocker(L: PState): cint {.cdecl.} =
  let reason = if L.kind(1) == TSTRING: some(L.toString(1)) else: none(string)
  var ingredient: string
  var exhausted, returned: bool
  if L.kind(3) == TTABLE and L.getfield(3, "toolAcquisition") == TTABLE:
    if L.getfield(-1, "step") == TTABLE: ingredient = L.textField(-1, "item")
    L.pop()
    if L.getfield(-1, "trip") == TTABLE:
      exhausted = L.boolField(-1, "exhausted")
      returned = L.boolField(-1, "returned")
    L.pop()
  L.pushRecord(portalMiningToolBlocker(reason, L.toString(2), ingredient, exhausted, returned))
  1

proc luaRetainPortalMiningOrigin(L: PState): cint {.cdecl.} =
  discard L.getfield(1, "target")
  L.retainResourceOrigin(1, -1)
  0

proc luaRecordPortalMinedStock(L: PState): cint {.cdecl.} =
  ## Copy the cumulative observed gain without counting fetched, spent or pending material.
  if L.getfield(1, "materials") != TTABLE or L.getfield(-1, "obsidian") != TTABLE: return 0
  let ledger = L.absIndex(-1)
  let initial = if L.getfield(ledger, "mined") == TNIL: some(0) else: none(int)
  L.pop()
  discard L.getfield(1, "portalMining")
  let mined = L.ownedResourceHarvest(L.absIndex(-1), "obsidian", initial)
  if mined.isSome:
    L.pushinteger(mined.get())
    L.setfield(ledger, "mined")
  0

proc ignitionTool(L: PState, index: cint): Option[PortalIgnition] =
  ## Bind an ordinary flint and steel to its actual current slot and wear.
  let
    damage = L.intField(index, "damage").get(-1)
    maximum = L.intField(index, "maxDamage").get(0)
    custom = if L.provenFalse(index, "custom"): some(false) else: none(bool)
  if portalIgnitionTool(L.textField(index, "item"), custom, damage, maximum):
    result = some(PortalIgnition(ignitionSlot: L.intField(index, "slot").get(-1),
      toolDamage: damage, toolMaxDamage: maximum))

proc luaPortalIgnitionTool(L: PState): cint {.cdecl.} =
  ## Use identical eligibility for acquisition and the final ignition receipt.
  L.pushbool(L.ignitionTool(1).isSome)
  1

proc luaPortalIgnitionSlot(L: PState): cint {.cdecl.} =
  ## Confirm the requested hotbar slot after any equip action has reached the game.
  let slot = L.toInt(2).int
  let hasPlan = L.kind(3) == TTABLE
  var
    index = 1
    tool = none(PortalIgnition)
  while L.geti(1, index) == TTABLE:
    let entry = L.absIndex(-1)
    let observed = L.intField(entry, "slot")
    if slot in 0..8 and observed == some(slot):
      tool = L.ignitionTool(entry)
      break
    L.pop()
    inc index
  if tool.isSome and hasPlan:
    L.pushRecord(portalIgnitionAction(portalConstruction(L.portalCell(3)), tool.get()))
  else:
    L.pushRecord(tool)
  1

proc luaPortalIgnitionCount(L: PState): cint {.cdecl.} =
  ## Count only genuine usable copies using the same metadata as the final slot check.
  if L.kind(1) != TTABLE or L.getfield(1, "items") != TTABLE:
    L.pushnil()
    return 1
  let items = L.absIndex(-1)
  var
    row = 1
    total = 0
  while L.geti(items, row) == TTABLE:
    if L.ignitionTool(-1).isSome:
      let count = L.intField(-1, "count")
      if count.isNone:
        L.pushnil()
        return 1
      total += count.get()
    L.pop()
    inc row
  L.pushinteger(total)
  1

proc registerPortalSupplies*(L: PState) =
  L.register("nativePortalSupplyRecovery", luaPortalSupplyRecovery)
  L.register("nativePortalMaterialNeeds", luaPortalMaterialNeeds)
  L.register("nativePortalMaterialLedger", luaPortalMaterialLedger)
  L.register("nativePortalMaterialTarget", luaPortalMaterialTarget)
  L.register("nativePortalIgnitionTool", luaPortalIgnitionTool)
  L.register("nativePortalIgnitionSlot", luaPortalIgnitionSlot)
  L.register("nativePortalSupplyReserve", luaPortalSupplyReserve)
  L.register("nativePreparePortalMaterial", luaPreparePortalMaterial)
  L.register("nativePortalSupplyDeficit", luaPortalSupplyDeficit)
  L.register("nativeCreditPortalMaterial", luaCreditPortalMaterial)
  L.register("nativeNextPortalObsidianPass", luaNextPortalObsidianPass)
  L.register("nativePortalObsidianTools", luaPortalObsidianTools)
  L.register("nativePortalMiningToolBlocker", luaPortalMiningToolBlocker)
  L.register("nativeRetainPortalMiningOrigin", luaRetainPortalMiningOrigin)
  L.register("nativeRecordPortalMinedStock", luaRecordPortalMinedStock)
  L.register("nativePortalIgnitionCount", luaPortalIgnitionCount)
