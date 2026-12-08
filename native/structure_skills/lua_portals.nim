## Pass observed portal volumes and saved frame coordinates to the shared skill.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  ./[lua_portal_frame, lua_portal_supplies, lua_portal_trip, portal_contact, portal_ignition, portal_trip, portals]

proc portalPose(L: PState, index: cint): PortalPose =
  ## Read an actor pose or a previously recorded departure coordinate.
  PortalPose(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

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

proc luaBeginPortalCrossing(L: PState): cint {.cdecl.} =
  ## Admit contact only from the observed origin and retain the crossing allowance.
  let failure = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  L.pushRecord(beginPortalCrossing(L.toString(1), L.toString(2), L.toString(3), failure, L.toNumber(5)))
  1

proc luaObservePortalCrossing(L: PState): cint {.cdecl.} =
  ## Consume one actual dimension read after contact and report the next action.
  let failure = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  L.pushRecord(observePortalCrossing(L.toInt(1).int, L.toString(2), L.toString(3), L.toString(4), failure))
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

proc completePortalSite(L: PState): bool =
  ## Mark only the site reservation that belongs to this confirmed built frame.
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE or L.textField(1, "kind") != "portal": return false
  let id = L.intField(1, "id")
  if id.isNone or L.getfield(1, "portal") != TTABLE: return false
  let portal = L.absIndex(-1)
  if not L.boolField(portal, "framed") or not L.boolField(portal, "lit"): return false
  let entry = portalSettlementEntry(id.get(), L.portalCell(portal))
  if L.textField(1, "buildingId") != entry.id or L.getfield(2, entry.id.cstring) != TTABLE: return false
  let existing = L.absIndex(-1)
  if L.textField(existing, "purpose") != entry.purpose or not L.samePortalSite(existing, entry): return false
  L.pushstring("complete")
  L.setfield(existing, "state")
  true

proc luaCompletePortalSite(L: PState): cint {.cdecl.} =
  ## Retain the registered site geometry and update its construction state only.
  let complete = L.completePortalSite()
  L.pushbool(complete)
  if complete: return 1
  L.pushstring("the confirmed portal no longer matches its settlement reservation")
  2

proc luaPortalConstruction(L: PState): cint {.cdecl.} =
  ## Describe the exact construction survey and ignition approach.
  L.pushRecord(portalConstruction(L.portalCell(1)))
  1

proc portalRunRequest(L: PState, row: cint): Option[PortalRunRequest] =
  ## Decode only identity, frame and terminal flags from the retained request.
  let owner = L.readAcceptedPortalOwner(row)
  if owner.isNone: return
  var request = PortalRunRequest(owner: owner.get(), frame: L.readPortalOwner(row))
  if L.getfield(row, "portal") == TTABLE:
    request.framed = L.boolField(-1, "framed")
    request.lit = L.boolField(-1, "lit")
  L.pop()
  some(request)

proc luaNextPortalRunStep(L: PState): cint {.cdecl.} =
  ## Return the next saved-work continuation from the last physical action.
  let problem = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  let notice = if L.kind(6) == TSTRING: some(L.toString(6)) else: none(string)
  let dimension = if L.kind(7) == TTABLE: L.textField(7, "dimension") else: ""
  L.pushRecord(nextPortalRunStep(L.portalRunRequest(1), L.portalRunRequest(2),
    L.toInt(3).int, L.toBool(4), problem, notice, dimension))
  1

proc placedPortalCells(L: PState; portal: cint): HashSet[TerrainCell] =
  ## Read the actual saved and committed placement flags.
  let kind = L.getfield(portal, "cells")
  if kind == TTABLE:
    let cells = L.absIndex(-1)
    var index = 1
    while L.geti(cells, index) == TTABLE:
      let point = L.absIndex(-1)
      if L.boolField(point, "placed"): result.incl L.portalCell(point)
      L.pop()
      inc index
    L.pop()
  L.pop()

proc luaCheckPortalConstruction(L: PState): cint {.cdecl.} =
  ## Compare the saved placement receipts with a fresh, complete sparse survey.
  if L.kind(2) != TTABLE:
    L.pushRecord(portalConstructionResult(none(PortalConstructionCheck), L.toBool(3)))
    return 1
  let placed = L.placedPortalCells(1)
  let observed = checkPortalConstruction(L.portalCell(1), placed, L.readSparseCells(2))
  L.pushRecord(portalConstructionResult(some(observed), L.toBool(3)))
  1

proc luaCommitPortalFramed(L: PState): cint {.cdecl.} =
  ## Finish the original accepted frame from its current flags, debit and real world survey.
  let
    owner = L.readPortalOwner(1)
    current = L.readPortalOwner(2)
    observed = if L.kind(3) == TTABLE: some(L.readSparseCells(3)) else: none(Table[TerrainCell, string])
  var
    placed: HashSet[TerrainCell]
    used: Option[int]
    portal: cint
  if current.isSome:
    discard L.getfield(2, "portal")
    portal = L.gettop()
    placed = L.placedPortalCells(portal)
    if L.getfield(2, "materials") == TTABLE and L.getfield(-1, "obsidian") == TTABLE:
      used = L.intField(-1, "used")
  let receipt = portalFramedReceipt(owner, current, placed, used, observed)
  if receipt.issue.len > 0:
    L.pushnil()
    L.pushstring(receipt.issue)
    return 2
  L.pushbool(true)
  L.setfield(portal, "framed")
  L.pushRecord(receipt)
  1

proc luaPortalIgnitionWindow(L: PState): cint {.cdecl.} =
  let deadline = if L.kind(1) == TNUMBER: some(L.toNumber(1)) else: none(float64)
  L.pushRecord(portalIgnitionWindow(deadline, L.toNumber(2)))
  1

proc luaPortalIgnitionOutcome(L: PState): cint {.cdecl.} =
  let reason = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  L.pushRecord(portalIgnitionOutcome(L.toInt(1).int, L.toBool(2), reason))
  1

proc luaCommitPortalLit(L: PState): cint {.cdecl.} =
  ## Retain the existing lit wire field, leaving newer unrelated request fields in place.
  let observed = if L.kind(3) == TTABLE:
    PortalConstructionCheck(lit: L.boolField(3, "lit"), issue: L.textField(3, "issue"))
  else:
    portalConstructionResult(none(PortalConstructionCheck), true)
  let issue = portalLitReceipt(L.readPortalOwner(1), L.readPortalOwner(2), observed)
  let confirmed = issue.len == 0
  if confirmed:
    discard L.getfield(2, "portal")
    L.pushbool(true)
    L.setfield(-2, "lit")
    L.pop()
  L.pushbool(confirmed)
  if confirmed: return 1
  L.pushstring(issue)
  2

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

proc luaPortalExitBounds(L: PState): cint {.cdecl.} =
  ## Keep the exit survey tied to the original observed aperture.
  L.pushRecord(portalExitBounds(L.readFrame(1)))
  1

proc luaNextPortalExit(L: PState): cint {.cdecl.} =
  ## Advance only to the next supported cell in the original survey.
  let
    prior = L.kind(2) == TTABLE
    index = if prior: L.intField(2, "index").get() + 1 else: 1
    deadline = if prior: some(L.numberField(2, "deadline")) else: none(float64)
    candidate = if L.geti(1, index) == TTABLE:
      let (x, y, z) = L.portalCell(-1)
      some(PortalPoint(x: x, y: y, z: z))
    else: none(PortalPoint)
  L.pop()
  L.pushRecord(nextPortalExit(candidate, index, deadline, L.toNumber(3)))
  1

proc luaPortalExitReached(L: PState): cint {.cdecl.} =
  ## Verify the actor's current footing after the physical walk.
  L.pushbool(portalExitReached(L.toBool(1), L.boolField(2, "onGround"),
    L.portalPose(2), L.portalPose(3), L.toString(4)))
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

proc readPortalLeg(L: PState, index: cint): PortalLeg =
  ## Read one retained path node with its original kind and coordinates.
  let row = L.absIndex(index)
  let
    (x, y, z) = L.portalCell(row)
    kind = case L.textField(row, "kind")
      of "walk": plWalk
      of "contact": plContact
      else: plBlocked
    issue = L.textField(row, "issue")
  if L.getfield(row, "target") != TTABLE:
    raise newException(ValueError, "the portal step is missing its target")
  let target = L.portalPose(-1)
  L.pop()
  PortalLeg(kind: kind, target: target, x: x, y: y, z: z, issue: issue)

proc readPortalCursor(L: PState, index: cint): PortalPathCursor =
  ## Read the transient path state without changing the durable trip.
  PortalPathCursor(index: L.intField(index, "index").get(0), deadline: L.numberField(index, "deadline"),
    contacted: L.boolField(index, "contacted"))

proc updatePortalCursor(L: PState, index: cint, cursor: PortalPathCursor) =
  ## Keep the admitted leg and actual contact through actor yields.
  L.pushRecord(cursor.index)
  L.setfield(index, "index")
  L.pushRecord(cursor.contacted)
  L.setfield(index, "contacted")

proc readPortalContactClock(L: PState, index: cint): PortalContactClock =
  ## Read the original leg deadline and the next scheduled dimension query.
  PortalContactClock(deadline: L.numberField(index, "deadline"), nextRead: L.numberField(index, "nextRead"))

proc luaNextPortalPathStep(L: PState): cint {.cdecl.} =
  ## Read only the next ordered path row, preserving its surveyed support and target.
  var cursor = L.readPortalCursor(2)
  let leg = if L.geti(1, cursor.index + 1) == TTABLE: some(L.readPortalLeg(-1)) else: none(PortalLeg)
  L.pop()
  let step = nextPortalPathStep(cursor, leg, L.toNumber(3))
  L.updatePortalCursor(2, cursor)
  L.pushRecord(step)
  1

proc luaPortalContactTurn(L: PState): cint {.cdecl.} =
  ## Credit contact only from grounded arrival or actual membrane observation.
  var cursor = L.readPortalCursor(1)
  let turn = portalContactTurn(cursor, L.readPortalContactClock(2), L.portalPose(3), L.portalPose(4),
    L.boolField(4, "onGround"), L.toNumber(5))
  L.updatePortalCursor(1, cursor)
  L.pushRecord(turn)
  1

proc luaPortalContactCheckpoint(L: PState): cint {.cdecl.} =
  ## Check the same observed leg after the actor's interruptible checkpoint.
  var cursor = L.readPortalCursor(1)
  let turn = portalContactCheckpoint(cursor, L.readPortalContactClock(2), L.readFrame(3),
    L.portalPose(4), L.portalPose(5), L.toString(6), L.toNumber(7))
  L.updatePortalCursor(1, cursor)
  L.pushRecord(turn)
  1

proc luaPortalContactDimension(L: PState): cint {.cdecl.} =
  ## Schedule the next query from the actual return tick.
  var clock = L.readPortalContactClock(2)
  let
    observed = if L.kind(4) == TTABLE: some(L.textField(4, "dimension")) else: none(string)
    failure = if L.kind(6) == TSTRING: some(L.toString(6)) else: none(string)
    turn = portalContactDimension(L.readPortalCursor(1), clock, L.toString(3), observed, failure, L.toNumber(5))
  L.pushRecord(clock.nextRead)
  L.setfield(2, "nextRead")
  L.pushRecord(turn)
  1

proc luaPortalContactMotion(L: PState): cint {.cdecl.} =
  ## Compute movement and support offsets from the latest actor snapshot.
  L.pushRecord(portalContactMotion(L.readPortalLeg(1), L.portalPose(2), L.boolField(2, "onGround")))
  1

proc luaPortalMotionSupported(L: PState): cint {.cdecl.} =
  ## Check the current blocks immediately before the actor moves.
  L.pushbool(portalMotionSupported(L.toString(1), L.toString(2), L.toString(3)))
  1

proc registerPortals*(L: PState) =
  L.registerPortalFrame()
  L.registerPortalSupplies()
  L.registerSavedPortalTrip()
  L.register("nativeValidPortalContact", luaValidPortalContact)
  L.register("nativePortalContactShifted", luaPortalContactShifted)
  L.register("nativeObservedPortalContact", luaObservedPortalContact)
  L.register("nativePortalDimensionRead", luaPortalDimensionRead)
  L.register("nativeBeginPortalCrossing", luaBeginPortalCrossing)
  L.register("nativeObservePortalCrossing", luaObservePortalCrossing)
  ## Expose portal decisions without performing movement or world mutations.
  L.register("nativePortalCover", luaPortalCover)
  L.register("nativePortalGround", luaPortalGround)
  L.register("nativePortalFootprint", luaPortalFootprint)
  L.register("nativePortalSiteSelection", luaPortalSiteSelection)
  L.register("nativePortalPlan", luaPortalPlan)
  L.register("nativeBeginPortalSite", luaBeginPortalSite)
  L.register("nativeReservePortalSite", luaReservePortalSite)
  L.register("nativeCompletePortalSite", luaCompletePortalSite)
  L.register("nativePortalConstruction", luaPortalConstruction)
  L.register("nativeNextPortalRunStep", luaNextPortalRunStep)
  L.register("nativeCheckPortalConstruction", luaCheckPortalConstruction)
  L.register("nativeCommitPortalFramed", luaCommitPortalFramed)
  L.register("nativePortalIgnitionWindow", luaPortalIgnitionWindow)
  L.register("nativePortalIgnitionOutcome", luaPortalIgnitionOutcome)
  L.register("nativeCommitPortalLit", luaCommitPortalLit)
  L.register("nativePortalFrameCellIssue", luaPortalFrameCellIssue)
  L.register("nativePortalFrameStep", luaPortalFrameStep)
  L.register("nativeInsidePortal", luaInsidePortal)
  L.register("nativePortalFrameIssue", luaPortalFrameIssue)
  L.register("nativePortalDiscoveryBounds", luaPortalDiscoveryBounds)
  L.register("nativeExactObservedPortal", luaExactObservedPortal)
  L.register("nativeArrivalPortal", luaArrivalPortal)
  L.register("nativePortalExits", luaPortalExits)
  L.register("nativePortalExitBounds", luaPortalExitBounds)
  L.register("nativeNextPortalExit", luaNextPortalExit)
  L.register("nativePortalExitReached", luaPortalExitReached)
  L.register("nativePortalTripAdvance", luaPortalTripAdvance)
  L.register("nativePortalTripWork", luaPortalTripWork)
  L.register("nativePortalReturnStep", luaPortalReturnStep)
  L.register("nativePortalTripPending", luaPortalTripPending)
  L.register("nativePortalOutsideWait", luaPortalOutsideWait)
  L.register("nativePortalReached", luaPortalReached)
  L.register("nativePortalApproach", luaPortalApproach)
  L.register("nativePortalPathLegs", luaPortalPathLegs)
  L.register("nativeNextPortalPathStep", luaNextPortalPathStep)
  L.register("nativePortalContactTurn", luaPortalContactTurn)
  L.register("nativePortalContactCheckpoint", luaPortalContactCheckpoint)
  L.register("nativePortalContactDimension", luaPortalContactDimension)
  L.register("nativePortalContactMotion", luaPortalContactMotion)
  L.register("nativePortalMotionSupported", luaPortalMotionSupported)
