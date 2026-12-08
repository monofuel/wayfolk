## Carry confirmed inventory, pickup, and transfer observations into the ore ledger.

import
  std/[math, options, tables],
  ../[lua53, lua_fields, lua_values, storage_skills, terrain_skills],
  ../navigation/[passage_search, recorded_route_lua, recorded_routes],
  ./[access, lua_tools, ore_kinds, receipts, resource_trip]

proc mineCounts(L: PState, index: cint): MineCounts =
  ## An absent map in an older saved request means no recorded quantity.
  if L.kind(index) != TTABLE: return
  L.pushnil()
  while L.next(index) != 0:
    if L.kind(-2) != TSTRING:
      raise newException(LuaError, "expected an ore item name")
    result[L.toString(-2)] = L.toInt(-1).int
    L.pop()

proc countField(L: PState, index: cint, name: cstring): MineCounts =
  ## Read one independent ledger map without translating the full saved request.
  discard L.getfield(index, name)
  result = L.mineCounts(L.absIndex(-1))
  L.pop()

proc miningStock(L: PState, index: cint): MiningStock =
  ## Decode the stock currently bound to this request.
  MiningStock(original: L.countField(index, "original"), preexisting: L.countField(index, "preexisting"),
    mined: L.countField(index, "yield"), stored: L.countField(index, "stored"), lost: L.countField(index, "lost"))

proc luaMiningProgress(L: PState): cint {.cdecl.} =
  ## Preserve the user's unit of work as blocks or as collected items.
  let amount = if L.textField(1, "unit") == "blocks": L.intField(1, "minedBlocks").get(0)
    else: L.countField(1, "yield").getOrDefault(L.textField(1, "item"))
  L.pushinteger(amount)
  1

proc luaMiningOwed(L: PState): cint {.cdecl.} =
  ## Count only confirmed mined stock left to deliver.
  let stock = MiningStock(mined: L.countField(1, "yield"), stored: L.countField(1, "stored"))
  L.pushinteger(stock.owed(L.toString(2)))
  1

proc miningDepositIssue(L: PState, request: cint): string =
  ## A pending cut owns its pickup baseline until that effect settles.
  if L.kind(request) != TTABLE: return "the mining request is unavailable"
  if L.getfield(request, "active") == TTABLE: result = "the current block's collection is still unconfirmed"
  L.pop()

proc luaPendingMiningDeliveries(L: PState): cint {.cdecl.} =
  ## Expose only undelivered confirmed items, without touching the request.
  let issue = L.miningDepositIssue(1)
  let items = if issue == "": pendingMiningDeliveries(L.miningStock(1)) else: @[]
  L.pushRecord(items)
  L.pushRecord(issue)
  2

proc observedCarriedStock(L: PState, index: cint, item = ""): seq[ObservedStockSlot] =
  ## Read current slots and their contemporaneous metadata from the actor adapter.
  for i in 1 .. L.rawLen(index).int:
    if L.geti(index, i) == TTABLE:
      let row = L.absIndex(-1)
      let name = L.textField(row, "item")
      if item == "" or name == item:
        var custom: Option[bool]
        if L.getfield(row, "metadata") == TTABLE:
          if L.getfield(-1, "custom") == TBOOLEAN: custom = some(L.toBool(-1))
          L.pop()
        L.pop()
        result.add ObservedStockSlot(item: name, slot: L.intField(row, "slot"), count: L.intField(row, "count"),
          custom: custom)
    L.pop()

proc luaPlanMiningDeposit(L: PState): cint {.cdecl.} =
  ## Stage a single ordinary deposit from the latest observed inventory and request.
  var issue = L.miningDepositIssue(1)
  var plan: Option[MiningDeposit]
  let id = if issue == "": L.intField(1, "id") else: none(int)
  if id.isSome and L.kind(3) == TTABLE:
    let
      item = L.toString(2)
      stock = L.miningStock(1)
      budget = miningDeliveryBudget(stock, item, L.toInt(4).int, L.observedCarriedStock(3, item))
    issue = budget.issue
    if issue == "":
      plan = planMiningDeposit(stock, item, id.get(), budget)
      if plan.isNone: issue = "the ordinary mined stack is unavailable"
  elif issue == "":
    issue = "carried mining metadata is unavailable"
  L.pushRecord(plan)
  L.pushRecord(issue)
  2

proc luaCheckMiningDeposit(L: PState): cint {.cdecl.} =
  ## Recheck quantities after the walk, before the final Minecraft slot check.
  var issue = L.miningDepositIssue(1)
  if issue == "" and L.kind(2) == TTABLE and L.kind(3) == TTABLE:
    let count = L.intField(2, "count").get(0)
    if L.getfield(2, "payload") == TTABLE:
      let
        payload = L.absIndex(-1)
        item = L.textField(payload, "item")
        stock = L.miningStock(1)
      if item == "" or L.intField(1, "id").get(0) != L.intField(payload, "id").get(-1) or
          L.intField(payload, "stored") != some(stock.stored.getOrDefault(item)) or count <= 0:
        issue = "the mining delivery changed while I was walking"
      else:
        let budget = miningDeliveryBudget(stock, item, L.toInt(4).int, L.observedCarriedStock(3, item))
        issue = budget.issue
        if issue == "" and budget.count < count:
          issue = "the confirmed ordinary stock changed while I was walking"
    else:
      issue = "the planned mining delivery is unavailable"
  elif issue == "":
    issue = "carried mining metadata is unavailable"
  L.pushbool(issue == "")
  L.pushRecord(issue)
  2

proc explicitFaceItems(L: PState, face: cint): seq[string] =
  ## Read the loot set obtained from the same observed face.
  if L.getfield(face, "items") == TTABLE:
    let items = L.gettop()
    for row in 1 .. L.rawLen(items).int:
      if L.geti(items, row) == TSTRING: result.add L.toString(-1)
      L.pop()
  L.pop()

proc luaObserveExplicitMiningCarry(L: PState): cint {.cdecl.} =
  ## Report ordinary and total matching stacks from a single actor observation.
  let carry = if L.kind(1) == TTABLE and L.kind(2) == TTABLE:
      observeExplicitMiningCarry(L.explicitFaceItems(1), L.observedCarriedStock(2))
    else: none(ExplicitMiningCarry)
  L.pushRecord(carry)
  1

proc luaRememberExplicitMiningStock(L: PState): cint {.cdecl.} =
  ## Keep the first inventory baseline before any new pickup query can yield.
  let issue = L.miningDepositIssue(1)
  if issue == "" and L.kind(2) == TTABLE:
    L.pushRecord(accountStartingStock(L.miningStock(1), L.countField(2, "ordinary")))
    L.setfield(1, "original")
    L.pushstring("")
  else:
    L.pushRecord(if issue != "": issue else: "carried mining metadata is unavailable")
  1

proc luaStageExplicitMiningReceipt(L: PState): cint {.cdecl.} =
  ## Persist one old-drop or swing receipt without replacing unresolved work.
  var issue = L.miningDepositIssue(1)
  var staged = false
  if issue == "" and L.kind(2) == TTABLE and L.kind(3) == TTABLE:
    let
      cell = ExplicitMiningFace(x: L.intField(2, "x").get(), y: L.intField(2, "y").get(),
        z: L.intField(2, "z").get(), `block`: L.textField(2, "block"), items: L.explicitFaceItems(2))
      carry = ExplicitMiningCarry(ordinary: L.countField(3, "ordinary"), total: L.countField(3, "total"))
      tool = if L.kind(6) == TSTRING: some(L.toString(6)) else: none(string)
      plan = prepareExplicitMiningReceipt(L.miningStock(1), cell, carry, L.mineCounts(4), L.toBool(5), tool)
    issue = plan.issue
    if plan.active.isSome:
      if plan.incidental.isSome:
        L.pushRecord(plan.incidental.get())
        L.setfield(1, "preexisting")
      L.pushRecord(plan.active.get())
      L.setfield(1, "active")
      staged = true
  elif issue == "":
    issue = "the current mining observation is unavailable"
  L.pushbool(staged)
  L.pushRecord(issue)
  2

proc luaReconcileMiningCarry(L: PState): cint {.cdecl.} =
  ## Decide which untransferred mined stock the actor no longer carries.
  L.pushRecord(reconcileMiningCarry(L.miningStock(1), L.mineCounts(2)))
  1

proc luaMiningDropCounts(L: PState): cint {.cdecl.} =
  ## Count the matching item entities within the observed pickup area.
  var
    wanted: Table[string, bool]
    drops: seq[MiningDrop]
    row = 1
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-2) == TSTRING: wanted[L.toString(-2)] = L.toBool(-1)
    L.pop()
  while L.geti(3, row) == TTABLE:
    let index = L.absIndex(-1)
    drops.add MiningDrop(x: L.numberField(index, "x"), z: L.numberField(index, "z"),
      item: L.textField(index, "item"), count: L.intField(index, "count").get(0))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(nearbyMiningDrops(L.intField(1, "x").get(), L.intField(1, "z").get(), wanted, drops))
  1

proc luaMiningPickupWork(L: PState): cint {.cdecl.} =
  let observed = if L.kind(2) == TTABLE: L.optionalTextField(2, "block") else: none(string)
  L.pushRecord(miningPickupWork(L.textField(1, "phase") == "preexisting", L.boolField(1, "broken"),
    L.textField(1, "block"), observed))
  1

proc luaPickupGroundState(L: PState): cint {.cdecl.} =
  L.pushRecord(pickupGroundState(L.mineCounts(1), L.toBool(2)))
  1

proc luaResourceCutGroundIssue(L: PState): cint {.cdecl.} =
  ## Keep old drops and unobserved ground distinct before an extraction can start.
  let issue = case pickupGroundState(L.mineCounts(1), L.toBool(2))
    of remainingDrops:
      "existing loose " & L.toString(3) & " makes fresh mining yield ambiguous; no new block was broken"
    of unobservedDrops:
      "I could not check for old drops at the selected cut; the block was left alone."
    of clearGround: ""
  L.pushstring(issue)
  1

proc pickupCount(L: PState, index: cint): Option[int] =
  ## Keep unobserved inventory quantities distinct from an observed zero.
  if L.kind(index) == TNUMBER: some(L.toInt(index).int) else: none(int)

proc luaConfirmResourcePickup(L: PState): cint {.cdecl.} =
  ## Report the observed pickup without editing a caller's retained state.
  L.pushRecord(confirmResourcePickup(L.pickupCount(1), L.pickupCount(2), L.mineCounts(3), L.toBool(4), L.toInt(5).int))
  1

proc readMiningPickup(L: PState, index: cint): MiningPickup =
  ## Keep the old loose-stock baseline separate from actual cut receipts.
  MiningPickup(preexisting: L.textField(index, "phase") == "preexisting",
    baseline: L.countField(index, "baseline"), totalBaseline: L.countField(index, "totalBaseline"),
    expected: L.countField(index, "expected"))

proc readMinedCell(L: PState, index: cint): MinedCell =
  ## Read the exact retained cut without rewriting its saved observations.
  MinedCell(x: L.intField(index, "x").get(), y: L.intField(index, "y").get(), z: L.intField(index, "z").get(),
    `block`: L.textField(index, "block"), tool: L.optionalTextField(index, "tool"))

proc sameMiningCut(L: PState, current, pending: cint): bool =
  ## Compare the persisted cut expected before the actor's yielding observations.
  L.kind(current) == TTABLE and L.kind(pending) == TTABLE and
    L.readMinedCell(current) == L.readMinedCell(pending) and
    L.readMiningPickup(current) == L.readMiningPickup(pending) and
    L.retainedMiningUse(current) == L.retainedMiningUse(pending) and
    L.boolField(current, "broken") == L.boolField(pending, "broken")

proc luaSettleMiningCut(L: PState): cint {.cdecl.} =
  ## Preserve old drops and established breaks; verify new ones against the live cut and tool.
  discard L.getfield(1, "active")
  let cut = L.gettop()
  var
    work = pickupUnknown
    reason: string
    changed = false
  if not L.sameMiningCut(cut, 2):
    reason = "the pending mining cut changed during observation"
  else:
    let observed = if L.kind(3) == TTABLE: L.optionalTextField(3, "block") else: none(string)
    work = miningPickupWork(L.textField(cut, "phase") == "preexisting", L.boolField(cut, "broken"),
      L.textField(cut, "block"), observed)
    case work
    of pickupUnknown:
      reason = "cannot observe the ore being mined"
    of pickupUncut:
      L.pushnil()
      L.setfield(1, "active")
      changed = true
    of pickupConfirmCut:
      let state = miningCutState(L.textField(cut, "block"), observed.get())
      reason = resourceCutIssue(state, state == accessCutOpen and L.confirmedMiningUse(cut, 4))
      if reason == "":
        L.pushbool(true)
        L.setfield(cut, "broken")
        changed = true
      else:
        work = pickupUnknown
    of pickupOld, pickupRecordedCut:
      discard
  L.pushRecord(work)
  L.pushstring(reason)
  L.pushbool(changed)
  3

proc luaMiningPickupUpdate(L: PState): cint {.cdecl.} =
  ## Read typed balances from the exact open receipt and return its persisted update.
  L.pushRecord(miningPickupUpdate(L.readMiningPickup(1), L.mineCounts(2), L.mineCounts(3), L.mineCounts(4),
    L.mineCounts(5), L.toBool(6), L.readMinedCell(1), L.toInt(7).int, L.toInt(8).int))
  1

proc appendMiningHistory(L: PState, history: cint, count: int; cut: MinedCell; retireOldest: bool) =
  ## Retain original row objects and append the typed cut in chronological order.
  if retireOldest:
    for row in 1..<count:
      discard L.geti(history, row + 1)
      L.seti(history, row)
  L.pushRecord(cut)
  L.seti(history, count + 1 - ord(retireOldest))

proc luaApplyMiningPickup(L: PState): cint {.cdecl.} =
  ## Update the exact pending cut and return its confirmed row for logging.
  discard L.getfield(1, "active")
  let active = L.gettop()
  var reason: string
  var cut: Option[MinedCell]
  if L.kind(active) == TTABLE:
    let
      pickup = L.readMiningPickup(active)
      cell = L.readMinedCell(active)
    if L.kind(2) != TTABLE or cell != L.readMinedCell(2) or pickup != L.readMiningPickup(2):
      reason = "the pending mining receipt changed during pickup"
    elif not pickup.preexisting and not L.boolField(active, "broken"):
      reason = "the retained ore cut is still unconfirmed"
    else:
      let balance = if pickup.preexisting: "preexisting" else: "yield"
      discard L.getfield(1, "cells")
      let hasHistory = L.kind(-1) == TTABLE
      if not hasHistory and L.toBool(-1):
        raise newException(LuaError, "invalid saved mining history")
      let count = if hasHistory: L.rawLen(-1).int else: 0
      let update = miningPickupUpdate(pickup, L.mineCounts(3), L.mineCounts(4), L.mineCounts(5),
        L.countField(1, balance.cstring), L.toBool(6), cell, L.intField(1, "minedBlocks").get(0), count)
      reason = update.reason
      if reason == "":
        cut = update.cut
        if cut.isSome:
          if not hasHistory:
            L.pop()
            L.createtable(1, 0)
          L.appendMiningHistory(L.gettop(), count, cut.get(), update.retireOldest)
          L.setfield(1, "cells")
          L.pushinteger(update.minedBlocks)
          L.setfield(1, "minedBlocks")
        L.pushRecord(update.quantities)
        L.setfield(1, balance.cstring)
        L.pushnil()
        L.setfield(1, "active")
  L.pushstring(reason)
  L.pushRecord(cut)
  2

proc luaCommitResourceCut(L: PState): cint {.cdecl.} =
  ## Advance the exact pending cut after a fresh world and ordinary-tool observation.
  discard L.getfield(1, "cut")
  let cut = L.gettop()
  var reason: string
  var applied = false
  if L.kind(cut) != TTABLE or L.rawEqual(cut, 2) == 0:
    reason = "the pending extraction changed before pickup"
  elif L.textField(cut, "stage") == "breaking":
    let observed = if L.kind(3) == TTABLE: L.textField(3, "block") else: ""
    let state = miningCutState(L.textField(cut, "block"), observed)
    reason = resourceCutIssue(state, state == accessCutOpen and L.confirmedMiningUse(cut, 4))
    if reason == "":
      L.pushstring("pickup")
      L.setfield(cut, "stage")
      L.pushinteger(L.intField(1, "breaks").get(0) + 1)
      L.setfield(1, "breaks")
      applied = true
  elif L.textField(cut, "stage") != "pickup":
    reason = "the retained extraction has no confirmed cut phase"
  L.pushstring(reason)
  L.pushbool(applied)
  2

proc luaApplyResourcePickup(L: PState): cint {.cdecl.} =
  ## Credit ordinary gain once and clear the exact pending extraction on the same saved step.
  discard L.getfield(1, "cut")
  let cut = L.gettop()
  var reason: string
  if L.kind(cut) == TTABLE:
    if L.rawEqual(cut, 2) == 0:
      reason = "The pending extraction changed during pickup."
    elif L.textField(cut, "stage") == "breaking":
      reason = "The retained extraction cut is still unconfirmed."
    else:
      let receipt = confirmResourcePickup(L.intField(cut, "before"), L.pickupCount(3), L.mineCounts(4),
        L.toBool(5), L.intField(1, "harvested").get(0))
      reason = receipt.reason
      if reason == "":
        L.pushinteger(receipt.harvested)
        L.setfield(1, "harvested")
        L.pushnil()
        L.setfield(1, "cut")
  L.pushstring(reason)
  1

proc readResourceTrip(L: PState, trip: cint, finishing: bool): ResourceTripState =
  ## Preserve the saved search exhaustion and final-delivery distinction.
  result.finishing = finishing
  result.exists = L.kind(trip) == TTABLE
  if result.exists:
    result.returned = L.boolField(trip, "returned")
    result.exhausted = L.boolField(trip, "exhausted")

proc luaResourceTripAction(L: PState): cint {.cdecl.} =
  ## Keep the selector available to the previously mounted Lua during native reload.
  var state = L.readResourceTrip(1, L.toBool(2))
  state.sameJob = L.toBool(3)
  L.pushRecord(resourceTripAction(state))
  1

proc luaResumeResourceTrip(L: PState): cint {.cdecl.} =
  ## Select the existing trip for this job and retire it only for the final return.
  discard L.getfield(1, "trip")
  let trip = L.gettop()
  var state = L.readResourceTrip(trip, L.boolField(1, "returning"))
  if state.exists:
    discard L.getfield(trip, "job")
    state.sameJob = L.toBool(-1) and L.rawEqual(-1, 2) != 0
    L.pop()
  let action = resourceTripAction(state)
  if action == finishRecordedReturn:
    L.pushnil()
    L.setfield(1, "trip")
  L.pushRecord(action)
  1

proc luaRetainResourceTrip(L: PState): cint {.cdecl.} =
  ## Keep the first frontier and job through retries, even when exhausted later.
  var changed = false
  if L.getfield(1, "trip") != TTABLE:
    if L.observedRoutePoint(2).isNone:
      L.pushnil()
      L.pushbool(false)
      return 2
    L.pop()
    L.createtable(0, 3)
    L.createtable(0, 4)
    for key in ["x", "y", "z"]:
      discard L.getfield(2, key.cstring)
      L.setfield(-2, key.cstring)
    discard L.getfield(2, "onGround")
    L.setfield(-2, "grounded")
    L.setfield(-2, "point")
    L.pushvalue(3)
    L.setfield(-2, "job")
    L.pushvalue(-1)
    L.setfield(1, "trip")
    changed = true
  if L.toBool(4) and not L.boolField(-1, "exhausted"):
    L.pushbool(true)
    L.setfield(-2, "exhausted")
    changed = true
  L.pushbool(changed)
  2

proc commitResourceTravel(L: PState, leg: ResourceTravelLeg): bool =
  ## Apply a physically reached leg to the exact retained trip and its counters.
  if not L.toBool(4): return false
  discard L.getfield(1, "trip")
  let trip = L.gettop()
  if L.rawEqual(trip, 2) == 0 or not L.readResourceTrip(trip, L.boolField(1, "returning")).permitsResourceTravel(leg):
    return false
  if leg == resumeTrip: discard L.getfield(trip, "point")
  else: discard L.getfield(1, "returnTo")
  let (actual, target) = (L.observedRoutePoint(3), L.observedRoutePoint(-1))
  if actual.isNone or target.isNone or not reachedRouteEndpoint(
      actual.get(), target.get(), 0.3, L.boolField(3, "onGround"), true): return false
  case leg
  of parkTrip:
    L.pushbool(true)
    L.setfield(trip, "returned")
  of resumeTrip:
    if L.getfield(1, "search") != TTABLE: return false
    L.pushinteger(0)
    L.setfield(-2, "workHops")
    L.pushnil()
    L.setfield(1, "trip")
  of returnMaterials:
    L.pushbool(true)
    L.setfield(1, "returned")
    L.pushnil()
    L.setfield(1, "returning")
  true

proc luaCommitResourceTravel(L: PState): cint {.cdecl.} =
  ## Bind the actor's observed arrival to one of the existing resource legs.
  let committed = case L.toString(5)
    of "parkTrip": L.commitResourceTravel(parkTrip)
    of "resumeTrip": L.commitResourceTravel(resumeTrip)
    of "returnMaterials": L.commitResourceTravel(returnMaterials)
    else: false
  L.pushbool(committed)
  1

proc resourceFeet(L: PState, index: cint): Feet =
  ## Read one actual or persisted feet position.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaResourceReturnReached(L: PState): cint {.cdecl.} =
  ## Require a grounded arrival at the saved material origin.
  L.pushbool(L.observedRoutePoint(1).isSome and L.observedRoutePoint(2).isSome and
    L.boolField(1, "onGround") and resourcePositionNear(L.resourceFeet(1), L.resourceFeet(2), 0.3))
  1

proc luaResourceSourceReentry(L: PState): cint {.cdecl.} =
  ## Read the original source only while additional extraction is still owed.
  L.pushbool(resourceSourceReentry(L.toBool(1), L.intField(2, "harvested").get(0),
    L.intField(2, "count").get(), L.resourceFeet(3), L.resourceFeet(4)))
  1

proc luaResourceApproachReached(L: PState): cint {.cdecl.} =
  ## Compare the actor with the retained source or exact cut stance before moving.
  L.pushbool(L.observedRoutePoint(1).isSome and L.observedRoutePoint(2).isSome and
    resourceApproachReached(L.resourceFeet(1), L.resourceFeet(2), L.toBool(3)))
  1

proc retainResourceOrigin*(L: PState; request, candidate: cint) =
  ## Keep the original accepted origin record, including any older observation fields.
  let fallback = L.absIndex(candidate)
  discard L.getfield(request, "materialOrigin")
  let retained = L.toBool(-1)
  L.pop()
  if not retained:
    L.pushvalue(fallback)
    L.setfield(request, "materialOrigin")

proc ownedResourceHarvest*(L: PState; work: cint; wanted: string;
    initial: Option[int]): Option[int] =
  ## Read only the measured carried gain from the work step that owns this material.
  if L.kind(work) != TTABLE: return
  if L.getfield(work, "step") == TTABLE and L.textField(-1, "item") == wanted:
    case L.getfield(-1, "harvested")
    of TNIL: result = initial
    of TNUMBER:
      let harvested = L.toInt(-1).int
      if harvested >= 0: result = some(harvested)
    else: discard
    L.pop()
  L.pop()

proc rememberResourceWork(L: PState, key: string) =
  ## Start one material subtask without changing a previously chosen request origin.
  let step = resourceWorkStep(L.toString(4), L.toWholeNumber(5))
  if step.item == "": raise newException(LuaError, "the requested material is unavailable")
  let point = L.observedRoutePoint(6).get()
  let feet = Feet(x: point.x, y: point.y, z: point.z)
  L.createtable(0, 4)
  let work = L.gettop()
  L.pushRecord(feet)
  L.retainResourceOrigin(1, -1)
  L.pop()
  discard L.getfield(1, "materialOrigin")
  L.setfield(work, "origin")
  L.pushRecord(feet)
  L.setfield(work, "returnTo")
  L.createtable(0, 3)
  for field in ["visited", "blocked"]:
    L.createtable(0, 0)
    L.setfield(-2, field.cstring)
  L.pushbool(true)
  L.setfield(-2, "followLevel")
  L.setfield(work, "search")
  L.pushRecord(step)
  L.setfield(work, "step")
  L.pushvalue(work)
  L.setfield(2, key.cstring)

proc matchingResourcePatterns(L: PState, step: cint, patterns: seq[string]): bool =
  ## Compare the current ore-family probes in their original order.
  let kind = L.getfield(step, "patterns")
  defer: L.pop()
  if kind != TTABLE or L.rawLen(-1).int != patterns.len: return false
  let saved = L.absIndex(-1)
  for i, pattern in patterns:
    let name = L.geti(saved, i + 1)
    let matches = name == TSTRING and L.toString(-1) == pattern
    L.pop()
    if not matches: return false
  true

proc luaPrepareResourceWork(L: PState): cint {.cdecl.} =
  ## Retain in-flight work; renew the quantity only after it returned for the same material.
  let key = L.toString(3)
  discard L.getfield(2, key.cstring)
  var changed = not L.toBool(-1)
  if changed:
    L.pop()
    L.rememberResourceWork(key)
  let work = L.gettop()
  discard L.getfield(work, "step")
  let step = L.gettop()
  let item = L.textField(step, "item")
  if L.boolField(work, "returned"):
    if item != L.toString(4):
      L.pushnil()
      L.pushbool(false)
      L.pushstring("the retained resource work belongs to another material")
      return 3
    discard L.getfield(step, "count")
    let batch = resourceWorkStep(item, L.toWholeNumber(5), L.toWholeNumber(-1))
    L.pop()
    L.pushinteger(batch.count)
    L.setfield(step, "count")
    L.pushbool(false)
    L.setfield(work, "returned")
    discard L.getfield(work, "search")
    L.pushinteger(0)
    L.setfield(-2, "workHops")
    L.pop()
    changed = true
  let patterns = resourcePatterns(item)
  if not L.matchingResourcePatterns(step, patterns):
    L.pushRecord(patterns)
    L.setfield(step, "patterns")
    changed = true
  L.pushvalue(work)
  L.pushbool(changed)
  L.pushstring("")
  3

proc plannedResourceCells(L: PState, request: cint, field: cstring): Option[seq[TerrainCell]] =
  ## Read the planned cells, retaining the distinction between absent and empty.
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(request, field) != TTABLE or L.getfield(-1, "cells") != TTABLE: return
  let cells = L.absIndex(-1)
  var planned: seq[TerrainCell]
  for i in 1..L.rawLen(cells).int:
    if L.geti(cells, i) == TTABLE:
      let (x, y, z) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"))
      if x.isNone or y.isNone or z.isNone:
        raise newException(LuaError, "a planned material exclusion has no exact position")
      planned.add (x.get(), y.get(), z.get())
    L.pop()
  some(planned)

proc luaReserveResourceWorkCells(L: PState): cint {.cdecl.} =
  ## Exclude existing exact project cells and the two station supports from extraction.
  let key = L.toString(4)
  # An existing empty portal plan still takes precedence over the structure plan.
  let portal = L.plannedResourceCells(2, "portal")
  let cells = if portal.isSome: portal.get() else: L.plannedResourceCells(2, "structurePlan").get(@[])
  var reserved: Table[string, bool]
  for cell in cells: reserved[cell.passageKey()] = true
  if key == "stationStone":
    if L.getfield(3, "station") != TTABLE:
      raise newException(LuaError, "the field station geometry is unavailable")
    let station = L.absIndex(-1)
    for role in ["cell", "stand"]:
      discard L.getfield(station, role.cstring)
      let point = L.observedRoutePoint(L.absIndex(-1))
      L.pop()
      if point.isNone: raise newException(LuaError, "the field station support position is unavailable")
      let p = point.get()
      reserved[(floor(p.x).int, floor(p.y + 0.05).int - 1, floor(p.z).int).passageKey()] = true
    L.pop()
  L.pushRecord(reserved)
  L.setfield(1, "reservedBlocks")
  0

proc observedResourceCell(L: PState, position, observation: cint): MinedCell =
  ## Bind an actual cell to the block freshly observed at that position.
  MinedCell(x: L.intField(position, "x").get(), y: L.intField(position, "y").get(),
    z: L.intField(position, "z").get(), `block`: L.textField(observation, "block"))

proc luaRetainResourceApproach(L: PState): cint {.cdecl.} =
  ## Record the source and exact feet before tool preparation can move or yield.
  L.pushRecord(L.observedResourceCell(2, 3))
  L.pushvalue(4)
  L.setfield(-2, "feet")
  L.pushvalue(-1)
  L.setfield(1, "sourceApproach")
  1

proc luaReleaseResourceApproach(L: PState): cint {.cdecl.} =
  ## Release only the same saved source after re-entry, keeping it on an unavailable read.
  let missingRead = L.gettop() >= 3 and L.kind(3) != TTABLE
  discard L.getfield(1, "sourceApproach")
  let sameSource = L.kind(-1) == TTABLE and L.rawEqual(-1, 2) != 0
  L.pop()
  if not sameSource:
    L.pushstring("the retained resource approach changed during return")
  elif missingRead:
    L.pushstring("the retained observed resource is unavailable")
  else:
    L.pushnil()
    L.setfield(1, "sourceApproach")
    L.pushstring("")
  1

proc luaSelectResourceCut(L: PState): cint {.cdecl.} =
  ## Bind fresh face, observed harvest list and reached stance after the actual aim succeeds.
  discard L.getfield(1, "mineOrigin")
  let firstStance = not L.toBool(-1)
  L.pop()
  if firstStance:
    L.pushRecord(L.resourceFeet(5))
    discard L.getfield(5, "grounded")
    L.setfield(-2, "grounded")
    L.setfield(1, "mineOrigin")
  L.pushRecord(L.observedResourceCell(2, 3))
  discard L.getfield(3, "harvestTools")
  L.setfield(-2, "harvest")
  L.pushvalue(4)
  L.setfield(-2, "aimY")
  L.pushvalue(5)
  L.setfield(-2, "stand")
  L.pushbool(firstStance)
  2

proc luaStageResourceCut(L: PState): cint {.cdecl.} =
  ## Record one new cut from the observed ordinary baseline and available tool.
  discard L.getfield(1, "cut")
  let pending = L.toBool(-1)
  L.pop()
  if pending:
    L.pushstring("the previous resource cut is still pending")
  elif L.kind(3) != TNUMBER:
    L.pushstring("ordinary mining inventory metadata is unavailable")
  elif not L.toBool(4):
    L.pushstring("the required mining tool cannot be observed")
  else:
    L.pushvalue(3)
    L.setfield(2, "before")
    L.pushstring("breaking")
    L.setfield(2, "stage")
    L.pushvalue(2)
    L.setfield(1, "cut")
    L.pushstring("")
  1

proc registerMiningReceipts*(L: PState) =
  ## Let the actor adapters retain queries and world actions; the ledger is shared.
  L.register("nativeMiningProgress", luaMiningProgress)
  L.register("nativeMiningOwed", luaMiningOwed)
  L.register("nativePendingMiningDeliveries", luaPendingMiningDeliveries)
  L.register("nativePlanMiningDeposit", luaPlanMiningDeposit)
  L.register("nativeCheckMiningDeposit", luaCheckMiningDeposit)
  L.register("nativeObserveExplicitMiningCarry", luaObserveExplicitMiningCarry)
  L.register("nativeRememberExplicitMiningStock", luaRememberExplicitMiningStock)
  L.register("nativeStageExplicitMiningReceipt", luaStageExplicitMiningReceipt)
  L.register("nativeReconcileMiningCarry", luaReconcileMiningCarry)
  L.register("nativeMiningDropCounts", luaMiningDropCounts)
  L.register("nativePickupGroundState", luaPickupGroundState)
  L.register("nativeResourceCutGroundIssue", luaResourceCutGroundIssue)
  L.register("nativeConfirmResourcePickup", luaConfirmResourcePickup)
  L.register("nativeCommitResourceCut", luaCommitResourceCut)
  L.register("nativeApplyResourcePickup", luaApplyResourcePickup)
  L.register("nativeResourceTripAction", luaResourceTripAction)
  L.register("nativeResumeResourceTrip", luaResumeResourceTrip)
  L.register("nativeRetainResourceTrip", luaRetainResourceTrip)
  L.register("nativeCommitResourceTravel", luaCommitResourceTravel)
  L.register("nativeResourceReturnReached", luaResourceReturnReached)
  L.register("nativeResourceSourceReentry", luaResourceSourceReentry)
  L.register("nativeResourceApproachReached", luaResourceApproachReached)
  L.register("nativePrepareResourceWork", luaPrepareResourceWork)
  L.register("nativeReserveResourceWorkCells", luaReserveResourceWorkCells)
  L.register("nativeRetainResourceApproach", luaRetainResourceApproach)
  L.register("nativeReleaseResourceApproach", luaReleaseResourceApproach)
  L.register("nativeSelectResourceCut", luaSelectResourceCut)
  L.register("nativeStageResourceCut", luaStageResourceCut)
  L.register("nativeMiningPickupWork", luaMiningPickupWork)
  L.register("nativeSettleMiningCut", luaSettleMiningCut)
  L.register("nativeMiningPickupUpdate", luaMiningPickupUpdate)
  L.register("nativeApplyMiningPickup", luaApplyMiningPickup)
