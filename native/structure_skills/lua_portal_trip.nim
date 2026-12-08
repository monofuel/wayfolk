## Apply observed portal progress to the matching accepted request.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ../observations/settlement_requests,
  ./[portal_trip, portals]

const TripChanged = "the saved Nether visit changed before its progress was confirmed"

proc savedBool(L: PState, row: cint, field: cstring): Option[bool] =
  ## Preserve omitted fields in older receipts.
  if L.getfield(row, field) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc tripProgress(L: PState, row: cint): PortalTrip =
  ## Read the progress fields without rewriting the rest of the saved trip.
  PortalTrip(stage: L.textField(row, "stage"), remaining: L.intField(row, "remaining"),
    entered: L.savedBool(row, "entered"), returned: L.savedBool(row, "returned"))

proc tripSnapshot(L: PState, request: cint): Option[PortalTripSnapshot] =
  ## Bind the journal row and exact departure to its retained progress.
  if L.kind(request) != TTABLE or L.textField(request, "kind") != "portal": return
  let id = L.intField(request, "id")
  if id.isNone: return
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(request, "trip") != TTABLE: return
  let trip = L.tripProgress(L.absIndex(-1))
  if L.getfield(-1, "home") != TTABLE: return
  let home = L.absIndex(-1)
  for field in ["x".cstring, "y", "z"]:
    let present = L.getfield(home, field) == TNUMBER
    L.pop()
    if not present: return
  let owner = PortalTripOwner(id: id.get(), status: L.textField(request, "status"),
    actor: L.optionalTextField(request, "actor"), recipient: L.optionalTextField(request, "recipient"),
    sender: L.optionalTextField(request, "sender"), home: PortalPose(x: L.numberField(home, "x"),
      y: L.numberField(home, "y"), z: L.numberField(home, "z")))
  result = some(PortalTripSnapshot(owner: owner, trip: trip))

proc matchingTrip(L: PState): Option[PortalTrip] =
  ## Require the same saved visit before settling a possibly yielding operation.
  let
    prior = L.tripSnapshot(1)
    current = L.tripSnapshot(2)
  if prior.isSome and current.isSome and samePortalTrip(prior.get(), current.get()):
    result = some(current.get().trip)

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
  let trip = L.matchingTrip()
  let progress = if trip.isSome: portalTripAdvance(trip.get().stage, L.toString(3), trip.get().remaining)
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
  L.applyTripProgress(settlePortalCooldown(trip.get(), slice, L.toString(4), L.toString(5), L.toBool(6), L.toNumber(7)))

proc registerSavedPortalTrip*(L: PState) =
  ## Expose retained trip edits while leaving observation and persistence to the actor.
  L.register("nativeAdvanceSavedPortalTrip", luaAdvanceSavedPortalTrip)
  L.register("nativeSavedPortalCooldownCheckpoint", luaSavedPortalCooldownCheckpoint)
  L.register("nativePlanPortalCooldown", luaPlanPortalCooldown)
  L.register("nativeSettlePortalCooldown", luaSettlePortalCooldown)
