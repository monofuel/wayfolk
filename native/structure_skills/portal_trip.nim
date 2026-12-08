## Record a short Nether visit only after its observed Minecraft actions finish.

import
  std/options,
  ../observations/settlement_requests,
  ./portals

const
  Overworld* = "minecraft:overworld"
  Nether* = "minecraft:the_nether"
  CrossingApproachTicks = 600.0
  CrossingObservations = 120
  CrossingExhausted = "no natural portal dimension transition was observed"

type
  PortalTransition* = object
    stage*, issue*: string
    entered*, returned*: Option[bool]
    remaining*: Option[int]

  PortalWait* = object
    ticks*, remaining*: int
    issue*: string

  PortalTripOwner* = object
    id*: int
    actor*, recipient*, sender*: Option[string]
    status*: string
    home*: PortalPose
    exact*: bool
    target*: Option[PortalPose]

  PortalTripSnapshot* = object
    owner*: PortalTripOwner
    trip*: PortalTrip

  PortalTripFrameSlot* = enum
    ptEntryFrame = "entry"
    ptArrivalFrame = "arrival"
    ptReturnFrame = "returnArrival"

  PortalCooldownCheckpoint* = object
    phase*: string
    remaining*: Option[int]

  PortalCooldownSlice* = object
    before*, ticks*: int
    readyAt*: float64
    issue*: string

  PortalTripAction* = enum
    ptPrepareFrame = "prepareFrame"
    ptApproachEntry = "approachEntry"
    ptCrossOutbound = "crossOutbound"
    ptObserveArrival = "observeArrival"
    ptExitArrival = "exitArrival"
    ptBeginOutsideWait = "beginOutsideWait"
    ptWaitOutside = "waitOutside"
    ptCrossReturn = "crossReturn"
    ptExitReturn = "exitReturn"
    ptReachDeparture = "reachDeparture"
    ptAdvance = "advance"

  PortalTripWork* = object
    actions*: seq[PortalTripAction]
    issue*: string

  PortalDimensionRead* = enum portalOrigin, portalDestination, unexpectedDimension

  PortalCrossAction* = enum
    pcApproachFrame = "approach"
    pcWaitForCrossing = "waiting"
    pcCrossed = "arrived"
    pcCrossBlocked = "blocked"

  PortalCrossStep* = object
    action*: PortalCrossAction
    dimension*, reason*: Option[string]
    deadline*: Option[float64]
    remaining*: Option[int]

  PortalReturnStep* = enum returnPositionUnknown, leaveReturnPortal, continueHome

proc portalReturnStep*(feet: string): PortalReturnStep =
  ## Minecraft can return the player through a different lit portal.
  case feet
  of "": returnPositionUnknown
  of "nether_portal": leaveReturnPortal
  else: continueHome

proc portalDimensionRead*(current, origin, destination: string): PortalDimensionRead =
  ## An observed crossing gets credit only for its exact expected dimension.
  if current == destination: portalDestination
  elif current == origin: portalOrigin
  else: unexpectedDimension

proc beginPortalCrossing*(current, origin, destination: string; failure: Option[string];
    tick: float64): PortalCrossStep =
  ## Accept an already-observed destination or approach from the exact origin.
  case portalDimensionRead(current, origin, destination)
  of portalDestination:
    PortalCrossStep(action: pcCrossed, dimension: some(current))
  of portalOrigin:
    PortalCrossStep(action: pcApproachFrame, deadline: some(tick + CrossingApproachTicks),
      remaining: some(CrossingObservations))
  of unexpectedDimension:
    PortalCrossStep(action: pcCrossBlocked, reason: some(failure.get("the trip dimension is not the expected portal side")))

proc observePortalCrossing*(remaining: int; current, origin, destination: string;
    failure: Option[string]): PortalCrossStep =
  ## Decide from one actual post-contact observation and retain the exact read allowance.
  if remaining <= 0:
    return PortalCrossStep(action: pcCrossBlocked, reason: some(CrossingExhausted))
  case portalDimensionRead(current, origin, destination)
  of portalDestination:
    PortalCrossStep(action: pcCrossed, dimension: some(current))
  of portalOrigin:
    if remaining > 1:
      PortalCrossStep(action: pcWaitForCrossing, remaining: some(remaining - 1))
    else:
      # The final origin observation still checkpoints and yields before reporting exhaustion.
      PortalCrossStep(action: pcWaitForCrossing, reason: some(CrossingExhausted))
  of unexpectedDimension:
    PortalCrossStep(action: pcCrossBlocked, reason: some(failure.get("the portal led to an unexpected dimension")))

proc reusablePortalEntry*(frame: PortalFrame, actor: PortalPose, completed, lit: bool,
    requested: Option[PortalPose] = none(PortalPose)): bool =
  ## An explicitly requested existing frame is eligible before any attempt to build another.
  if not completed or not lit: return false
  if requested.isSome:
    let opening = portalConstruction((frame.x, frame.y, frame.z)).opening
    return opening.portalTargetMatches(requested.get().portalTargetCell)
  let dx = frame.x.float64 - actor.x
  let dz = frame.z.float64 - actor.z
  dx * dx + dz * dz <= 48.0 * 48.0 and abs(frame.y.float64 - actor.y) <= 12.0

proc portalTripWork*(stage, dimension: string, hasArrival: bool): PortalTripWork =
  ## Issue only the effects for the retained journey phase. Transitions are
  ## still committed separately, after the actor observes their real result.
  case stage
  of "prepare":
    if dimension != Overworld: result.issue = "the portal preparation dimension changed"
    else: result.actions = @[ptPrepareFrame, ptAdvance]
  of "outbound":
    if dimension == Overworld: result.actions.add ptApproachEntry
    result.actions.add [ptCrossOutbound, ptAdvance]
  of "arrival", "cooldown":
    if dimension != Nether:
      result.issue = "the observed Nether arrival dimension changed"
      return
    if not hasArrival: result.actions.add ptObserveArrival
    result.actions.add ptExitArrival
    if stage == "arrival": result.actions.add ptBeginOutsideWait
    result.actions.add [ptWaitOutside, ptAdvance]
  of "return":
    result.actions = @[ptCrossReturn, ptAdvance]
  of "home":
    if dimension != Overworld: result.issue = "the return dimension is not the Overworld"
    else: result.actions = @[ptExitReturn, ptReachDeparture, ptAdvance]
  else: discard

proc portalTripPending*(stage: string, entered, returned: bool): bool =
  ## An accepted trip outside the preparation phase still owns its return.
  not returned and (entered or stage != "prepare")

proc portalTripAdvance*(stage, dimension: string, remaining: Option[int]): PortalTransition =
  ## Advance the retained phase only after the corresponding dimension and action.
  case stage
  of "":
    if dimension == Overworld: result.stage = "prepare"
    else: result.issue = "start this round trip from the observed Overworld base"
  of "prepare":
    if dimension == Overworld: result.stage = "outbound"
    else: result.issue = "the portal preparation dimension changed"
  of "outbound":
    if dimension == Nether:
      result.stage = "arrival"
      result.entered = some(true)
    else: result.issue = "the Nether arrival was not observed"
  of "arrival":
    if dimension == Nether:
      result.stage = "cooldown"
      result.remaining = some(320)
    else: result.issue = "the observed Nether arrival dimension changed"
  of "cooldown":
    if dimension != Nether: result.issue = "the safe outside cooldown position changed"
    elif remaining != some(0): result.issue = "the outside portal cooldown has not finished"
    else: result.stage = "return"
  of "return":
    if dimension == Overworld: result.stage = "home"
    else: result.issue = "the return dimension is not the Overworld"
  of "home":
    if dimension == Overworld:
      result.stage = "complete"
      result.returned = some(true)
    else: result.issue = "the return dimension is not the Overworld"
  else: result.issue = "the saved Nether visit has no recognized phase"

proc portalOutsideWait*(dimension: string, outside: bool, remaining: int): PortalWait =
  ## Count only an actual wait slice away from the portal in the correct dimension.
  if dimension != Nether or not outside:
    result.issue = "the safe outside cooldown position changed"
  elif remaining < 0:
    result.issue = "the retained portal cooldown is unavailable"
  else:
    result.ticks = min(remaining, 5)
    result.remaining = remaining - result.ticks

proc samePortalTrip*(prior, current: PortalTripSnapshot): bool =
  ## Confirm the request, departure and exact progress before writing into a fresh row.
  prior.owner == current.owner and prior.trip.stage == current.trip.stage and
    prior.trip.entered == current.trip.entered and prior.trip.returned == current.trip.returned and
    prior.trip.remaining == current.trip.remaining and prior.trip.entry == current.trip.entry and
    prior.trip.arrival == current.trip.arrival and prior.trip.returnArrival == current.trip.returnArrival

proc portalTripFrameIssue*(visit: PortalTripSnapshot; slot: PortalTripFrameSlot; dimension: string;
    frame: PortalFrame; at: Option[PortalPose]): string =
  ## Admit only a frame for the exact route phase and dimension that actually observed it.
  if frame.axis notin ["x", "z"]: return "the portal aperture is unavailable"
  let trip = visit.trip
  case slot
  of ptEntryFrame:
    if dimension != Overworld or trip.stage != "prepare":
      return "the portal entry is not in the observed preparation dimension"
    if visit.owner.exact and (visit.owner.target.isNone or
        not frame.portalTargetMatches(visit.owner.target.get().portalTargetCell)):
      return "the observed portal does not match the accepted location"
    if trip.entry.isSome and trip.entry.get() != frame:
      return "the retained portal entry changed"
  of ptArrivalFrame:
    if dimension != Nether or trip.stage notin ["arrival", "cooldown"]:
      return "the observed Nether arrival dimension changed"
    if trip.arrival.isSome and trip.arrival.get() != frame:
      return "the retained Nether arrival frame changed"
  of ptReturnFrame:
    if dimension != Overworld or trip.stage != "home":
      return "the return dimension is not the Overworld"
    if at.isNone or not frame.insidePortal(at.get().portalTargetCell):
      return "the observed Overworld exit is outside the return aperture"

proc portalCooldownCheckpoint*(trip: PortalTrip): Option[PortalCooldownCheckpoint] =
  ## Expose the remaining saved work at the original between-slice checkpoint.
  if trip.remaining != some(0):
    result = some(PortalCooldownCheckpoint(phase: "outside the portal before the requested return",
      remaining: trip.remaining))

proc planPortalCooldown*(trip: PortalTrip; dimension, feet: string; grounded: bool;
    tick: float64): PortalCooldownSlice =
  ## Authorize only a full slice at an observed grounded position outside the portal.
  if trip.stage != "cooldown": return PortalCooldownSlice(issue: "the saved visit is not waiting outside the portal")
  let before = trip.remaining.get(-1)
  let wait = portalOutsideWait(dimension, grounded and portalReturnStep(feet) == continueHome, before)
  PortalCooldownSlice(before: before, ticks: wait.ticks, readyAt: tick + wait.ticks.float64, issue: wait.issue)

proc settlePortalCooldown*(trip: PortalTrip; slice: PortalCooldownSlice; dimension, feet: string;
    grounded: bool; tick: float64): PortalTransition =
  ## Credit one finished slice against the exact retained count and current world observation.
  let current = planPortalCooldown(trip, dimension, feet, grounded, tick)
  if current.issue.len > 0: return PortalTransition(issue: current.issue)
  if slice.issue.len > 0 or slice.before != current.before or slice.ticks != current.ticks or current.ticks <= 0:
    return PortalTransition(issue: "the retained portal cooldown changed before the wait was confirmed")
  if tick < slice.readyAt: return PortalTransition(issue: "the portal cooldown wait has not finished")
  PortalTransition(remaining: some(current.before - current.ticks))

proc portalReached*(position, expected: PortalPose, grounded: bool,
    horizontal, vertical: float64): bool =
  ## Confirm that the actor reached the recorded supported position.
  let
    dx = position.x - expected.x
    dz = position.z - expected.z
  grounded and abs(position.y - expected.y) <= vertical and
    dx * dx + dz * dz <= horizontal * horizontal
