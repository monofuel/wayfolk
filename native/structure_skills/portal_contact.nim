## Plan a grounded walk through the actually observed Nether portal.

import
  std/[math, options, tables],
  ../terrain_skills,
  ./portals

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

const
  ContactTolerance* = 0.2
  ApproachHorizontal = 6.0
  ApproachVertical = 3.0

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
