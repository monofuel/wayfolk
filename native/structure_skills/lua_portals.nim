## Pass observed portal volumes and saved frame coordinates to the shared skill.

import
  std/[options, sets],
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  ./[portal_contact, portal_trip, portals]

proc portalCell(L: PState, index: cint): TerrainCell =
  ## Decode the three exact block coordinates.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc readFrame(L: PState, index: cint): PortalFrame =
  ## Read the verified aperture position and its horizontal axis.
  let (x, y, z) = L.portalCell(index)
  PortalFrame(x: x, y: y, z: z, axis: L.textField(index, "axis"))

proc portalPose(L: PState, index: cint): PortalPose =
  ## Read an actor pose or a previously recorded departure coordinate.
  PortalPose(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc observedFrame(L: PState, index: cint): Option[PortalFrame] =
  ## Reject unusable observations without raising out of the actor's task.
  if L.kind(index) != TTABLE: return
  let table = L.absIndex(index)
  let top = L.gettop()
  defer: L.settop(top)
  for field in ["x".cstring, "y".cstring, "z".cstring]:
    discard L.getfield(table, field)
    if L.luaIsInteger(-1) == 0: return
    L.pop()
  try:
    result = some(L.readFrame(table))
  except LuaError:
    discard

proc luaValidPortalContact(L: PState): cint {.cdecl.} =
  let deadline = if L.kind(3) == TNUMBER: some(L.toNumber(3)) else: none(float64)
  let dimension = if L.kind(2) == TSTRING: L.toString(2) else: ""
  L.pushbool(validPortalContact(L.observedFrame(1), dimension, deadline, L.toNumber(4)))
  1

proc luaPortalContactShifted(L: PState): cint {.cdecl.} =
  L.pushbool(portalContactShifted(L.portalPose(1), L.portalPose(2)))
  1

proc luaObservedPortalContact(L: PState): cint {.cdecl.} =
  L.pushbool(observedPortalContact(L.readFrame(1), L.portalPose(2), L.toString(3)))
  1

proc luaPortalDimensionRead(L: PState): cint {.cdecl.} =
  L.pushRecord(portalDimensionRead(L.toString(1), L.toString(2), L.toString(3)))
  1

proc luaReusablePortalEntry(L: PState): cint {.cdecl.} =
  let completed = L.textField(1, "kind") == "portal" and L.textField(1, "status") == "done"
  var requested: Option[PortalPose]
  if L.kind(3) == TTABLE and L.boolField(3, "exact"):
    let kind = L.getfield(3, "target")
    if kind == TTABLE: requested = some(L.portalPose(-1))
    L.pop()
    if requested.isNone:
      L.pushbool(false)
      return 1
  var usable = false
  if L.getfield(1, "portal") == TTABLE:
    let frame = L.observedFrame(-1)
    if frame.isSome:
      usable = reusablePortalEntry(frame.get(), L.portalPose(2), completed, L.boolField(-1, "lit"), requested)
  L.pop()
  L.pushbool(usable)
  1

proc luaPortalCover(L: PState): cint {.cdecl.} =
  ## Check whether observed cover can be cleared for a new frame.
  L.pushbool(portalCover(L.toString(1)))
  1

proc luaPortalGround(L: PState): cint {.cdecl.} =
  ## Check the actual ground when looking for a level site.
  L.pushbool(portalGround(L.toString(1)))
  1

proc luaPortalFootprint(L: PState): cint {.cdecl.} =
  ## Return the exact box for the host's physical survey.
  L.pushRecord(portalFootprint(L.portalCell(1)))
  1

proc luaPortalSiteSelection(L: PState): cint {.cdecl.} =
  ## Supply the survey origin and optional neighboring-site bounds.
  L.pushRecord(portalSiteSelection(L.portalPose(1), L.toBool(2)))
  1

proc luaPortalPlan(L: PState): cint {.cdecl.} =
  ## Approve a frame only from a successfully scanned site.
  L.pushRecord(portalPlan(L.portalCell(1), L.readSparseCells(2)))
  1

proc retainedPortal(L: PState): bool =
  discard L.getfield(1, "portal")
  result = L.toBool(-1)
  L.pop()

proc requestedPortalSite(L: PState): tuple[target: PortalPose, exact: bool] =
  discard L.getfield(1, "target")
  result.target = L.portalPose(-1)
  L.pop()
  discard L.getfield(1, "exact")
  result.exact = L.toBool(-1)
  L.pop()

proc luaBeginPortalSite(L: PState): cint {.cdecl.} =
  ## Continue the same saved frame before proposing any fresh terrain survey.
  if L.retainedPortal():
    L.pushnil()
  else:
    let (target, exact) = L.requestedPortalSite()
    L.pushRecord(portalSiteSelection(target, exact))
  1

proc samePortalSite(L: PState, index: cint, entry: PortalSettlementEntry): bool =
  ## Preserve a matching settlement row's other fields across repeated reservation.
  if L.intField(index, "portalRequest") != some(entry.portalRequest): return false
  if L.getfield(index, "footprint") == TTABLE:
    let area = entry.footprint
    result = L.intField(-1, "x0") == some(area.x0) and L.intField(-1, "x1") == some(area.x1) and
      L.intField(-1, "y0") == some(area.y0) and L.intField(-1, "y1") == some(area.y1) and
      L.intField(-1, "z0") == some(area.z0) and L.intField(-1, "z1") == some(area.z1)
  L.pop()

proc luaReservePortalSite(L: PState): cint {.cdecl.} =
  ## Update the original request and settlement tables only from a confirmed site survey.
  if L.retainedPortal():
    L.pushbool(true)
    return 1
  if L.kind(4) != TTABLE:
    L.pushbool(false)
    return 1
  let (target, exact) = L.requestedPortalSite()
  let proposed = portalSiteReservation(L.intField(1, "id").get(), target, exact, L.portalCell(3), L.readSparseCells(4))
  if proposed.isNone:
    L.pushbool(false)
    return 1
  let reservation = proposed.get()
  let key = reservation.entry.id.cstring
  let existing = L.getfield(2, key)
  let compatible = existing == TNIL or (existing == TTABLE and L.samePortalSite(-1, reservation.entry))
  L.pop()
  if not compatible:
    L.pushbool(false)
    return 1
  if existing == TNIL:
    L.pushRecord(reservation.entry)
    L.setfield(2, key)
  L.pushRecord(reservation.plan)
  L.setfield(1, "portal")
  L.pushstring(reservation.entry.id)
  L.setfield(1, "buildingId")
  let materials = L.getfield(1, "materials")
  L.pop()
  if materials == TNIL:
    L.createtable(0, 0)
    L.setfield(1, "materials")
  L.pushbool(true)
  1

proc luaPortalConstruction(L: PState): cint {.cdecl.} =
  ## Describe the exact construction survey and ignition approach.
  L.pushRecord(portalConstruction(L.portalCell(1)))
  1

proc luaCheckPortalConstruction(L: PState): cint {.cdecl.} =
  ## Compare the saved placement receipts with a fresh, complete sparse survey.
  let kind = L.getfield(1, "cells")
  var placed: HashSet[TerrainCell]
  if kind == TTABLE:
    let cells = L.absIndex(-1)
    var index = 1
    while L.geti(cells, index) == TTABLE:
      let point = L.absIndex(-1)
      if L.boolField(point, "placed"): placed.incl L.portalCell(point)
      L.pop()
      inc index
    L.pop()
  L.pop()
  L.pushRecord(checkPortalConstruction(L.portalCell(1), placed, L.readSparseCells(2)))
  1

proc luaPortalFrameCellIssue(L: PState): cint {.cdecl.} =
  ## Pass the placement receipt and live block to the frame skill.
  let issue = portalFrameCellIssue(L.toBool(1), L.toString(2))
  if issue == "": L.pushnil()
  else: L.pushstring(issue)
  1

proc luaPortalFrameStep(L: PState): cint {.cdecl.} =
  ## Supply both approach poses and required lift to the actor.
  L.pushRecord(portalFrameStep(L.portalCell(1), L.portalCell(2)))
  1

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

proc luaPortalMaterialTarget(L: PState): cint {.cdecl.} =
  ## Read the saved target for ordinary usable carried stock.
  let ledger = PortalMaterialLedger(baseline: L.intField(1, "baseline").get(),
    needed: L.intField(1, "needed").get(), used: L.intField(1, "used").get())
  L.pushinteger(portalMaterialTarget(ledger))
  1

proc luaPortalPlacement(L: PState): cint {.cdecl.} =
  ## Update only the accepted cell and its ordinary-material receipt.
  var used = none(int)
  let observed = L.toString(3)
  if L.getfield(1, "obsidian") == TTABLE:
    used = L.intField(-1, "used")
  let receipt = portalPlacementReceipt(L.boolField(2, "placed"), used, observed,
    L.toInt(4, -1).int, L.toInt(5, -1).int)
  if receipt.used.isSome:
    L.pushbool(true)
    L.setfield(2, "placed")
    L.pushRecord(receipt.used.get())
    L.setfield(-2, "used")
  L.pushbool(receipt.settled)
  L.pushbool(receipt.used.isSome)
  2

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
  L.pushRecord(tool)
  1

proc luaInsidePortal(L: PState): cint {.cdecl.} =
  ## Compare a known block coordinate with the current frame, including its axis.
  L.pushbool(insidePortal(L.readFrame(1), (L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)))
  1

proc luaPortalFrameIssue(L: PState): cint {.cdecl.} =
  ## Explain which part of the observed lit frame changed.
  let issue = portalFrameIssue(L.readFrame(1), L.readSparseCells(2))
  if issue == "": L.pushnil()
  else: L.pushstring(issue)
  1

proc luaPortalDiscoveryBounds(L: PState): cint {.cdecl.} =
  L.pushRecord(portalDiscoveryBounds(L.portalPose(1).portalTargetCell))
  1

proc luaExactObservedPortal(L: PState): cint {.cdecl.} =
  let observation = exactObservedPortal(L.portalPose(1).portalTargetCell, L.readSparseCells(2))
  L.pushRecord(observation.frame)
  if observation.reason == "": L.pushnil() else: L.pushstring(observation.reason)
  2

proc luaArrivalPortal(L: PState): cint {.cdecl.} =
  ## Recognize the observable arrival shape without choosing a hidden destination.
  var
    cells: seq[TerrainCell]
    index = 1
  while L.geti(1, index) == TTABLE:
    cells.add L.portalCell(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  let arrival = arrivalPortal(cells)
  L.pushRecord(arrival.frame)
  if arrival.reason == "": L.pushnil()
  else: L.pushstring(arrival.reason)
  2

proc luaPortalExits(L: PState): cint {.cdecl.} =
  ## Return already observed standing positions; the host still tries normal walking.
  L.pushRecord(portalExits(L.readFrame(1), L.readBox(2, 3)))
  1

proc luaPortalTripAdvance(L: PState): cint {.cdecl.} =
  ## Check the phase using the observed crossing or supported exit result.
  let remaining = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
  L.pushRecord(portalTripAdvance(L.toString(1), L.toString(2), remaining))
  1

proc luaPortalTripWork(L: PState): cint {.cdecl.} =
  ## Select actor operations from the saved phase and observed dimension.
  L.pushRecord(portalTripWork(L.toString(1), L.toString(2), L.toBool(3)))
  1

proc luaPortalReturnStep(L: PState): cint {.cdecl.} =
  let feet = if L.kind(1) == TSTRING: L.toString(1) else: ""
  L.pushRecord(portalReturnStep(feet))
  1

proc luaPortalTripPending(L: PState): cint {.cdecl.} =
  ## Preserve a journey's return responsibility until its receipt is complete.
  var row = 1
  while L.geti(1, row) == TTABLE:
    if L.getfield(-1, "trip") == TTABLE and
        portalTripPending(L.textField(-1, "stage"), L.boolField(-1, "entered"), L.boolField(-1, "returned")):
      L.pushbool(true)
      return 1
    L.pop(2)
    inc row
  L.pop()
  L.pushbool(false)
  1

proc luaPortalOutsideWait(L: PState): cint {.cdecl.} =
  ## Return a durable wait slice and the resulting remaining ticks.
  L.pushRecord(portalOutsideWait(L.toString(1), L.toBool(2), L.toInt(3, -1).int))
  1

proc luaPortalReached(L: PState): cint {.cdecl.} =
  ## Check the last grounded position against the exact destination tolerance.
  L.pushbool(portalReached(L.portalPose(1), L.portalPose(2), L.boolField(1, "onGround"),
    L.toNumber(3), L.toNumber(4)))
  1

proc luaPortalApproach(L: PState): cint {.cdecl.} =
  ## Choose survey bounds from the observed frame and current actor pose.
  L.pushRecord(portalApproach(L.readFrame(1), L.portalPose(2)))
  1

proc luaPortalPathLegs(L: PState): cint {.cdecl.} =
  ## Read actual Minecraft path nodes and classify them in traversal order.
  var
    nodes: seq[PortalPose]
    index = 1
  while L.geti(2, index) == TTABLE:
    nodes.add L.portalPose(-1)
    L.pop()
    inc index
  L.pop()
  L.pushRecord(portalPathLegs(L.readFrame(1), nodes, L.readSparseCells(3)))
  1

proc luaPortalContactMotion(L: PState): cint {.cdecl.} =
  ## Compute movement and support offsets from the latest actor snapshot.
  let
    (x, y, z) = L.portalCell(1)
  if L.getfield(1, "target") != TTABLE:
    raise newException(ValueError, "the portal step is missing its target")
  let target = L.portalPose(-1)
  L.pop()
  L.pushRecord(portalContactMotion(PortalLeg(x: x, y: y, z: z, target: target),
    L.portalPose(2), L.boolField(2, "onGround")))
  1

proc luaPortalMotionSupported(L: PState): cint {.cdecl.} =
  ## Check the current blocks immediately before the actor moves.
  L.pushbool(portalMotionSupported(L.toString(1), L.toString(2), L.toString(3)))
  1

proc registerPortals*(L: PState) =
  L.register("nativeValidPortalContact", luaValidPortalContact)
  L.register("nativePortalContactShifted", luaPortalContactShifted)
  L.register("nativeObservedPortalContact", luaObservedPortalContact)
  L.register("nativePortalDimensionRead", luaPortalDimensionRead)
  L.register("nativeReusablePortalEntry", luaReusablePortalEntry)
  ## Expose portal decisions without performing movement or world mutations.
  L.register("nativePortalCover", luaPortalCover)
  L.register("nativePortalGround", luaPortalGround)
  L.register("nativePortalFootprint", luaPortalFootprint)
  L.register("nativePortalSiteSelection", luaPortalSiteSelection)
  L.register("nativePortalPlan", luaPortalPlan)
  L.register("nativeBeginPortalSite", luaBeginPortalSite)
  L.register("nativeReservePortalSite", luaReservePortalSite)
  L.register("nativePortalConstruction", luaPortalConstruction)
  L.register("nativeCheckPortalConstruction", luaCheckPortalConstruction)
  L.register("nativePortalFrameCellIssue", luaPortalFrameCellIssue)
  L.register("nativePortalFrameStep", luaPortalFrameStep)
  L.register("nativePortalSupplyRecovery", luaPortalSupplyRecovery)
  L.register("nativePortalMaterialNeeds", luaPortalMaterialNeeds)
  L.register("nativePortalMaterialLedger", luaPortalMaterialLedger)
  L.register("nativePortalMaterialTarget", luaPortalMaterialTarget)
  L.register("nativePortalPlacement", luaPortalPlacement)
  L.register("nativePortalIgnitionTool", luaPortalIgnitionTool)
  L.register("nativePortalIgnitionSlot", luaPortalIgnitionSlot)
  L.register("nativeInsidePortal", luaInsidePortal)
  L.register("nativePortalFrameIssue", luaPortalFrameIssue)
  L.register("nativePortalDiscoveryBounds", luaPortalDiscoveryBounds)
  L.register("nativeExactObservedPortal", luaExactObservedPortal)
  L.register("nativeArrivalPortal", luaArrivalPortal)
  L.register("nativePortalExits", luaPortalExits)
  L.register("nativePortalTripAdvance", luaPortalTripAdvance)
  L.register("nativePortalTripWork", luaPortalTripWork)
  L.register("nativePortalReturnStep", luaPortalReturnStep)
  L.register("nativePortalTripPending", luaPortalTripPending)
  L.register("nativePortalOutsideWait", luaPortalOutsideWait)
  L.register("nativePortalReached", luaPortalReached)
  L.register("nativePortalApproach", luaPortalApproach)
  L.register("nativePortalPathLegs", luaPortalPathLegs)
  L.register("nativePortalContactMotion", luaPortalContactMotion)
  L.register("nativePortalMotionSupported", luaPortalMotionSupported)
