## Apply observed portal progress to the matching accepted request.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ../observations/settlement_requests,
  ./[lua_portal_frame, portal_trip, portals]

const TripChanged = "the saved Nether visit changed before its progress was confirmed"

proc savedBool(L: PState, row: cint, field: cstring): Option[bool] =
  ## Preserve omitted fields in older receipts.
  if L.getfield(row, field) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc savedFrame(L: PState, row: cint, field: cstring): Option[PortalFrame] =
  ## Keep an omitted legacy frame distinct from an observed aperture.
  discard L.getfield(row, field)
  result = L.observedFrame(-1)
  L.pop()

proc tripProgress(L: PState, row: cint): PortalTrip =
  ## Read the progress fields without rewriting the rest of the saved trip.
  PortalTrip(stage: L.textField(row, "stage"), remaining: L.intField(row, "remaining"),
    entered: L.savedBool(row, "entered"), returned: L.savedBool(row, "returned"),
    entry: L.savedFrame(row, "entry"), arrival: L.savedFrame(row, "arrival"),
    returnArrival: L.savedFrame(row, "returnArrival"))

proc observedPose(L: PState, index: cint): Option[PortalPose] =
  ## Require the actual three coordinates, retaining fractional locations.
  if L.kind(index) != TTABLE: return
  let pose = L.absIndex(index)
  for field in ["x".cstring, "y".cstring, "z".cstring]:
    let present = L.getfield(pose, field) == TNUMBER
    L.pop()
    if not present: return
  some(PortalPose(x: L.numberField(pose, "x"), y: L.numberField(pose, "y"), z: L.numberField(pose, "z")))

proc requestTripOwner(L: PState, request: cint): Option[PortalTripOwner] =
  ## Read the accepted owner, lifecycle state and original requested target.
  if L.kind(request) != TTABLE or L.textField(request, "kind") != "portal": return
  let id = L.intField(request, "id")
  if id.isNone: return
  discard L.getfield(request, "target")
  let target = L.observedPose(-1)
  L.pop()
  result = some(PortalTripOwner(id: id.get(), status: L.textField(request, "status"),
    actor: L.optionalTextField(request, "actor"), recipient: L.optionalTextField(request, "recipient"),
    sender: L.optionalTextField(request, "sender"), exact: L.boolField(request, "exact"), target: target))

proc tripSnapshot(L: PState, request: cint): Option[PortalTripSnapshot] =
  ## Bind the journal row and exact departure to its retained progress.
  let accepted = L.requestTripOwner(request)
  if accepted.isNone: return
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(request, "trip") != TTABLE: return
  let trip = L.tripProgress(L.absIndex(-1))
  discard L.getfield(-1, "home")
  let home = L.observedPose(-1)
  if home.isNone: return
  var owner = accepted.get()
  owner.homeGrounded = L.savedBool(L.absIndex(-1), "grounded")
  owner.home = home.get()
  result = some(PortalTripSnapshot(owner: owner, trip: trip))

proc readReusablePortal(L: PState, row: cint; actor: PortalPose; exact: bool;
    target: Option[PortalPose]; index: int): Option[ReusablePortalStep] =
  ## Bind one completed row to the shared eligibility and approach geometry.
  let completed = L.textField(row, "kind") == "portal" and L.textField(row, "status") == "done"
  if L.getfield(row, "portal") == TTABLE:
    let frame = L.observedFrame(-1)
    if frame.isSome:
      result = reusablePortalStep(frame.get(), actor, completed, L.boolField(-1, "lit"), exact, target, index)
  L.pop()

proc luaReusablePortalEntry(L: PState): cint {.cdecl.} =
  ## Check one recorded candidate through the same selection used by the visit.
  let actor = L.observedPose(2)
  let exact = L.kind(3) == TTABLE and L.boolField(3, "exact")
  var target: Option[PortalPose]
  if exact:
    discard L.getfield(3, "target")
    target = L.observedPose(-1)
    L.pop()
  L.pushbool(actor.isSome and L.readReusablePortal(1, actor.get(), exact, target, 1).isSome)
  1

proc luaPlanPortalTripEntry(L: PState): cint {.cdecl.} =
  ## Use the retained entry or the originally accepted discovery target.
  let visit = L.tripSnapshot(1)
  if visit.isNone: return 0
  L.pushRecord(portalTripEntryPlan(visit.get()))
  1

proc luaNextReusablePortal(L: PState): cint {.cdecl.} =
  ## Read the next eligible original row in journal order from the actor's current location.
  let
    owner = L.requestTripOwner(2)
    actor = L.observedPose(3)
  if owner.isNone or actor.isNone: return 0
  let visit = owner.get()
  var index = L.toInt(4, 0).int + 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    if L.intField(row, "id") != some(visit.id):
      let step = L.readReusablePortal(row, actor.get(), visit.exact, visit.target, index)
      if step.isSome:
        L.pushRecord(step.get())
        L.pushvalue(row)
        return 2
    L.pop()
    inc index
  L.pop()
  0

proc matchingTrip(L: PState): Option[PortalTripSnapshot] =
  ## Require the same saved visit before settling a possibly yielding operation.
  let
    prior = L.tripSnapshot(1)
    current = L.tripSnapshot(2)
  if prior.isSome and current.isSome and samePortalTrip(prior.get(), current.get()):
    result = current

proc applyTripProgress(L: PState, progress: PortalTransition): cint =
  ## Update only the specified fields on the current request, including legacy omissions.
  if progress.issue.len != 0:
    L.pushbool(false)
    L.pushstring(progress.issue)
    return 2
  discard L.getfield(2, "trip")
  let trip = L.absIndex(-1)
  if progress.stage.len != 0:
    L.pushstring(progress.stage)
    L.setfield(trip, "stage")
  if progress.entered.isSome:
    L.pushRecord(progress.entered)
    L.setfield(trip, "entered")
  if progress.returned.isSome:
    L.pushRecord(progress.returned)
    L.setfield(trip, "returned")
  if progress.remaining.isSome:
    L.pushRecord(progress.remaining)
    L.setfield(trip, "remaining")
  L.pushbool(true)
  1

proc luaAdvanceSavedPortalTrip(L: PState): cint {.cdecl.} =
  ## Apply the transition to the exact accepted row from the observed dimension.
  let visit = L.matchingTrip()
  if visit.isNone: return L.applyTripProgress(PortalTransition(issue: TripChanged))
  let trip = visit.get().trip
  if trip.stage == "home": return L.applyTripProgress(PortalTransition(issue: DepartureUnconfirmed))
  L.applyTripProgress(portalTripAdvance(trip.stage, L.toString(3), trip.remaining))

proc luaRetainPortalDeparture(L: PState): cint {.cdecl.} =
  ## Save the initial observed home once on the same accepted visit.
  let prior = L.requestTripOwner(1)
  if prior.isNone or prior != L.requestTripOwner(2):
    return L.applyTripProgress(PortalTransition(issue: TripChanged))
  let priorKind = L.getfield(1, "trip")
  L.pop()
  let currentKind = L.getfield(2, "trip")
  L.pop()
  if currentKind == TTABLE:
    let same = if priorKind == TNIL: L.tripSnapshot(2).isSome else: L.matchingTrip().isSome
    if not same: return L.applyTripProgress(PortalTransition(issue: TripChanged))
    L.pushbool(true)
    return 1
  if priorKind != TNIL or currentKind != TNIL:
    return L.applyTripProgress(PortalTransition(issue: TripChanged))
  let grounded = if L.kind(4) == TTABLE: L.savedBool(4, "onGround") else: none(bool)
  let start = startPortalTrip(L.toString(3), L.observedPose(4), grounded)
  if start.issue.len != 0: return L.applyTripProgress(PortalTransition(issue: start.issue))
  L.createtable(0, 2)
  L.pushstring(start.stage)
  L.setfield(-2, "stage")
  L.pushRecord(start.home)
  L.pushRecord(start.grounded)
  L.setfield(-2, "grounded")
  L.setfield(-2, "home")
  L.setfield(2, "trip")
  L.pushbool(true)
  L.pushnil()
  L.pushbool(true)
  3

proc luaNextPortalVisitStep(L: PState): cint {.cdecl.} =
  ## Keep the original phase actions in order while their actor inputs yield.
  let
    prior = if L.kind(3) == TTABLE:
      some(PortalTripCursor(stage: L.textField(3, "stage"), dimension: L.textField(3, "dimension"),
        hasArrival: L.boolField(3, "hasArrival"), index: L.intField(3, "index").get(0)))
    else: none(PortalTripCursor)
    failure = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  L.pushRecord(nextPortalVisitStep(L.tripProgress(1), L.toString(2), prior, failure))
  1

proc luaPortalDepartureWalk(L: PState): cint {.cdecl.} =
  ## Return the target and walking allowance from the retained departure.
  let visit = L.tripSnapshot(1)
  let walk = if visit.isSome: portalDepartureWalk(visit.get()) else: PortalDepartureWalk(issue: TripChanged)
  L.pushRecord(walk)
  1

proc luaConfirmPortalDeparture(L: PState): cint {.cdecl.} =
  ## Commit completion only from fresh grounded arrival in the original dimension.
  let visit = L.matchingTrip()
  if visit.isNone: return L.applyTripProgress(PortalTransition(issue: TripChanged))
  let grounded = L.kind(4) == TTABLE and L.boolField(4, "onGround")
  L.applyTripProgress(confirmPortalDeparture(visit.get(), L.toString(3), L.toBool(5), grounded, L.observedPose(4)))

proc luaSavedPortalCooldownCheckpoint(L: PState): cint {.cdecl.} =
  ## Retain the existing checkpoint between outside wait slices.
  L.pushRecord(portalCooldownCheckpoint(L.tripProgress(1)))
  1

proc luaPlanPortalCooldown(L: PState): cint {.cdecl.} =
  ## Bind the wait duration to the current saved count and fresh physical footing.
  L.pushRecord(planPortalCooldown(L.tripProgress(1), L.toString(2), L.toString(3), L.toBool(4), L.toNumber(5)))
  1

proc luaSettlePortalCooldown(L: PState): cint {.cdecl.} =
  ## Credit the finished wait once and preserve unrelated request and material fields.
  let trip = L.matchingTrip()
  if trip.isNone: return L.applyTripProgress(PortalTransition(issue: TripChanged))
  let slice = PortalCooldownSlice(before: L.intField(3, "before").get(-1), ticks: L.intField(3, "ticks").get(0),
    readyAt: L.numberField(3, "readyAt"), issue: L.textField(3, "issue"))
  L.applyTripProgress(settlePortalCooldown(trip.get().trip, slice, L.toString(4), L.toString(5), L.toBool(6), L.toNumber(7)))

proc luaRecordPortalTripFrame(L: PState): cint {.cdecl.} =
  ## Credit one observed aperture to the matching active trip without rewriting its other receipts.
  let visit = L.matchingTrip()
  if visit.isNone: return L.applyTripProgress(PortalTransition(issue: TripChanged))
  let slot = case L.toString(3)
    of "entry": ptEntryFrame
    of "arrival": ptArrivalFrame
    of "returnArrival": ptReturnFrame
    else: return L.applyTripProgress(PortalTransition(issue: "the portal receipt has no matching trip phase"))
  let frame = L.observedFrame(5)
  if frame.isNone: return L.applyTripProgress(PortalTransition(issue: "the portal aperture is unavailable"))
  let issue = portalTripFrameIssue(visit.get(), slot, L.toString(4), frame.get(), L.observedPose(6))
  if issue.len != 0: return L.applyTripProgress(PortalTransition(issue: issue))
  discard L.getfield(2, "trip")
  L.pushRecord(frame.get())
  L.setfield(-2, ($slot).cstring)
  L.pushbool(true)
  1

proc registerSavedPortalTrip*(L: PState) =
  ## Expose retained trip edits while leaving observation and persistence to the actor.
  L.register("nativeAdvanceSavedPortalTrip", luaAdvanceSavedPortalTrip)
  L.register("nativeReusablePortalEntry", luaReusablePortalEntry)
  L.register("nativePlanPortalTripEntry", luaPlanPortalTripEntry)
  L.register("nativeNextReusablePortal", luaNextReusablePortal)
  L.register("nativeRetainPortalDeparture", luaRetainPortalDeparture)
  L.register("nativeNextPortalVisitStep", luaNextPortalVisitStep)
  L.register("nativePortalDepartureWalk", luaPortalDepartureWalk)
  L.register("nativeConfirmPortalDeparture", luaConfirmPortalDeparture)
  L.register("nativeSavedPortalCooldownCheckpoint", luaSavedPortalCooldownCheckpoint)
  L.register("nativePlanPortalCooldown", luaPlanPortalCooldown)
  L.register("nativeSettlePortalCooldown", luaSettlePortalCooldown)
  L.register("nativeRecordPortalTripFrame", luaRecordPortalTripFrame)
