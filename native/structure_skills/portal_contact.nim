## Plan a grounded walk through the actually observed Nether portal.

import
  std/[math, options, tables],
  ../terrain_skills,
  ./[portal_trip, portals]

type
  PortalLegKind* = enum
    plWalk = "walk"
    plContact = "contact"
    plBlocked = "blocked"

  PortalLeg* = object
    kind*: PortalLegKind
    target*: PortalPose
    x*, y*, z*: int
    issue*: string

  PortalMotion* = object
    dx*, dy*, dz*: int
    speed*: float64
    jump*: bool

  PortalPathCursor* = object
    index*: int
    deadline*: float64
    contacted*: bool

  PortalContactClock* = object
    deadline*, nextRead*: float64

  PortalContactAction* = enum
    pcCheckpoint = "checkpoint"
    pcReadDimension = "readDimension"
    pcMove = "move"
    pcReached = "reached"
    pcStop = "stop"

  PortalContactTurn* = object
    action*: PortalContactAction
    accepted*: bool
    reason*: Option[string]

  PortalPathStep* = object
    leg*: Option[PortalLeg]
    walkTicks*: Option[float64]
    clock*: Option[PortalContactClock]
    accepted*: bool
    reason*: string

  PortalExitStep* = object
    index*: int
    deadline*, walkTicks*: float64
    target*: Option[PortalPose]
    reason*: string

const
  ContactTolerance* = 0.2
  ApproachHorizontal = 6.0
  ApproachVertical = 3.0
  ApproachLegTicks = 180.0
  DimensionReadTicks = 5.0
  ApproachExpired = "the portal approach time expired"
  ExitWalkTicks = 600.0

proc validPortalContact*(frame: Option[PortalFrame], dimension: string, deadline: Option[float64], tick: float64): bool =
  ## A crossing starts with a real frame axis, a current dimension and time to make contact.
  frame.isSome and frame.get().axis in ["x", "z"] and dimension.len > 0 and deadline.isSome and tick < deadline.get()

proc portalContactShifted*(before, after: PortalPose): bool =
  ## A checkpoint must leave the actor at the same still-observed approach.
  let (dx, dz) = (before.x - after.x, before.z - after.z)
  dx * dx + dz * dz > ContactTolerance * ContactTolerance or abs(before.y - after.y) > ContactTolerance

proc observedPortalContact*(frame: PortalFrame, actor: PortalPose, feet: string): bool =
  ## Count actual contact only inside the selected lit frame.
  feet == "nether_portal" and frame.insidePortal((floor(actor.x).int, floor(actor.y).int, floor(actor.z).int))

proc portalApproach*(frame: PortalFrame, actor: PortalPose): Option[PortalFootprint] =
  ## Return the same local survey bounds when the actor is on the observed approach.
  let
    dx = frame.x.float64 + 0.5 - actor.x
    dz = frame.z.float64 + 0.5 - actor.z
  if dx * dx + dz * dz > ApproachHorizontal * ApproachHorizontal or
      abs(actor.y - frame.y.float64) > ApproachVertical:
    return
  some(PortalFootprint(x0: frame.x - 3, y0: frame.y - 2, z0: frame.z - 3,
    x1: frame.x + (if frame.axis == "x": 4 else: 3),
    y1: frame.y + 4, z1: frame.z + (if frame.axis == "z": 4 else: 3)))

proc portalExitBounds*(frame: PortalFrame): PortalFootprint =
  ## Survey the same supported exit volume around the observed aperture.
  PortalFootprint(x0: frame.x - 2, y0: frame.y - 2, z0: frame.z - 2,
    x1: frame.x + 3, y1: frame.y + 2, z1: frame.z + 3)

proc nextPortalExit*(candidate: Option[PortalPoint]; index: int; previousDeadline: Option[float64];
    tick: float64): PortalExitStep =
  ## Try the next ordered supported cell within the one shared exit budget.
  result.deadline = previousDeadline.get(tick + ExitWalkTicks)
  result.index = index
  if candidate.isNone:
    result.reason = "no observed supported exit from the portal was actually reached"
  elif tick >= result.deadline:
    result.reason = "the supported portal exit time expired"
  else:
    let cell = candidate.get()
    result.target = some(PortalPose(x: cell.x.float64 + 0.5, y: cell.y.float64, z: cell.z.float64 + 0.5))
    result.walkTicks = result.deadline - tick

proc portalExitReached*(walked, grounded: bool; actor, expected: PortalPose; feet: string): bool =
  ## Confirm actual grounded footing outside the membrane at this same candidate.
  walked and portalReached(actor, expected, grounded, ContactTolerance, ContactTolerance) and
    portalReturnStep(feet) == continueHome

proc portalPathLegs*(frame: PortalFrame, path: openArray[PortalPose],
    observed: Table[TerrainCell, string]): seq[PortalLeg] =
  ## Keep each Minecraft path node and identify where ordinary movement meets a membrane.
  for node in path:
    let
      at = (floor(node.x).int, floor(node.y + 0.01).int, floor(node.z).int)
      (x, y, z) = at
      head = (x, y + 1, z)
    var leg = PortalLeg(kind: plWalk, target: node, x: x, y: y, z: z)
    if (x, y - 1, z) notin observed:
      leg.kind = plBlocked
      leg.issue = "the portal path leaves the observed approach"
    elif observed.getOrDefault(at) == "nether_portal" or observed.getOrDefault(head) == "nether_portal":
      if frame.insidePortal(at) and frame.insidePortal(head):
        leg.kind = plContact
      else:
        leg.kind = plBlocked
        leg.issue = "the path touches another portal or its upper edge"
    result.add leg

proc portalContactMotion*(leg: PortalLeg, actor: PortalPose, grounded: bool): PortalMotion =
  ## Describe a normal movement step and the relative cells the adapter must recheck.
  let
    dx = leg.target.x - actor.x
    dz = leg.target.z - actor.z
  PortalMotion(dx: leg.x - floor(actor.x).int, dy: leg.y - floor(actor.y).int,
    dz: leg.z - floor(actor.z).int, speed: min(1.0, sqrt(dx * dx + dz * dz) * 2.0),
    jump: grounded and leg.target.y > actor.y + ContactTolerance)

proc portalMotionSupported*(floor, feet, head: string): bool =
  ## Require the still-lit body cells and the actual obsidian support immediately before movement.
  floor == "obsidian" and feet == "nether_portal" and head == "nether_portal"

proc nextPortalPathStep*(cursor: var PortalPathCursor; leg: Option[PortalLeg];
    tick: float64): PortalPathStep =
  ## Admit the next original path node after the adapter finishes the preceding leg.
  if leg.isNone:
    return PortalPathStep(accepted: cursor.contacted, reason:
      if cursor.contacted: "actual portal contact" else: "the path did not reach the observed portal")
  if tick >= cursor.deadline: return PortalPathStep(reason: ApproachExpired)
  let current = leg.get()
  if current.kind == plBlocked: return PortalPathStep(reason: current.issue)
  inc cursor.index
  result.leg = leg
  let remaining = min(ApproachLegTicks, cursor.deadline - tick)
  if current.kind == plContact:
    result.clock = some(PortalContactClock(deadline: min(cursor.deadline, tick + ApproachLegTicks), nextRead: tick))
  else:
    result.walkTicks = some(remaining)

proc stopContact(reason: string): PortalContactTurn =
  ## Report a physical blocker without crediting the crossing.
  PortalContactTurn(action: pcStop, reason: some(reason))

proc portalContactTurn*(cursor: var PortalPathCursor; clock: PortalContactClock;
    target, actor: PortalPose; grounded: bool; tick: float64): PortalContactTurn =
  ## Confirm actual grounded arrival before checking the remaining contact budget.
  if portalReached(actor, target, grounded, ContactTolerance, ContactTolerance):
    cursor.contacted = true
    return PortalContactTurn(action: pcReached)
  if tick >= clock.deadline: return stopContact("the observed portal step did not finish in time")
  PortalContactTurn(action: pcCheckpoint)

proc portalContactCheckpoint*(cursor: var PortalPathCursor; clock: PortalContactClock;
    frame: PortalFrame; before, actor: PortalPose; feet: string; tick: float64): PortalContactTurn =
  ## Check the same local leg after a yield and ask for actual dimension evidence when due.
  if tick >= clock.deadline: return stopContact(ApproachExpired)
  if portalContactShifted(before, actor): return stopContact("the portal path changed after a checkpoint")
  if observedPortalContact(frame, actor, feet): cursor.contacted = true
  PortalContactTurn(action: if tick >= clock.nextRead: pcReadDimension else: pcMove)

proc portalContactDimension*(cursor: PortalPathCursor; clock: var PortalContactClock;
    origin: string; observed, failure: Option[string]; tick: float64): PortalContactTurn =
  ## Count the read when it returns and keep actual contact distinct from a dimension change.
  clock.nextRead = tick + DimensionReadTicks
  if observed.isNone: return PortalContactTurn(action: pcStop, reason: failure)
  if observed.get() != origin:
    return PortalContactTurn(action: pcStop, accepted: cursor.contacted,
      reason: some("dimension changed during portal contact"))
  if tick >= clock.deadline: return stopContact(ApproachExpired)
  PortalContactTurn(action: pcMove)
