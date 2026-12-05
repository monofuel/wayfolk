## Record a short Nether visit only after its observed Minecraft actions finish.

import
  std/options,
  ./portals

const
  Overworld* = "minecraft:overworld"
  Nether* = "minecraft:the_nether"

type
  PortalTransition* = object
    stage*, issue*: string
    entered*, returned*: Option[bool]
    remaining*: Option[int]

  PortalWait* = object
    ticks*, remaining*: int
    issue*: string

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

proc portalReached*(position, expected: PortalPose, grounded: bool,
    horizontal, vertical: float64): bool =
  ## Confirm that the actor reached the recorded supported position.
  let
    dx = position.x - expected.x
    dz = position.z - expected.z
  grounded and abs(position.y - expected.y) <= vertical and
    dx * dx + dz * dz <= horizontal * horizontal
