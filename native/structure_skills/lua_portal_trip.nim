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

proc tripSnapshot(L: PState, request: cint): Option[PortalTripSnapshot] =
  ## Bind the journal row and exact departure to its retained progress.
  if L.kind(request) != TTABLE or L.textField(request, "kind") != "portal": return
  let id = L.intField(request, "id")
  if id.isNone: return
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(request, "trip") != TTABLE: return
  let trip = L.tripProgress(L.absIndex(-1))
  discard L.getfield(-1, "home")
  let home = L.observedPose(-1)
  if home.isNone: return
  discard L.getfield(request, "target")
  let target = L.observedPose(-1)
  let owner = PortalTripOwner(id: id.get(), status: L.textField(request, "status"),
    actor: L.optionalTextField(request, "actor"), recipient: L.optionalTextField(request, "recipient"),
    sender: L.optionalTextField(request, "sender"), home: home.get(), exact: L.boolField(request, "exact"), target: target)
  result = some(PortalTripSnapshot(owner: owner, trip: trip))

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
  let progress = if visit.isSome: portalTripAdvance(visit.get().trip.stage, L.toString(3), visit.get().trip.remaining)
    else: PortalTransition(issue: TripChanged)
  L.applyTripProgress(progress)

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
  L.register("nativeSavedPortalCooldownCheckpoint", luaSavedPortalCooldownCheckpoint)
  L.register("nativePlanPortalCooldown", luaPlanPortalCooldown)
  L.register("nativeSettlePortalCooldown", luaSettlePortalCooldown)
  L.register("nativeRecordPortalTripFrame", luaRecordPortalTripFrame)
