## Time ignition attempts and confirm lighting against the accepted construction.

import
  std/options,
  ./[portal_supplies, portals]

type
  PortalIgnitionWindow* = object
    deadline*: float64
    remaining*: Option[float64]

  PortalIgnitionAction* = object
    ignitionSlot*, toolDamage*, toolMaxDamage*: int
    frame*: seq[PortalPoint]

  PortalIgnitionOutcome* = object
    verify*: bool
    retry*: Option[int]
    problem*: Option[string]

  PortalLightingOwner* = object
    id*: int
    buildingId*: string
    bottom*: PortalPoint

proc portalIgnitionWindow*(previous: Option[float64], tick: float64): PortalIgnitionWindow =
  ## A refreshed tool shares the first attempt's deadline.
  result.deadline = previous.get(tick + 40)
  if tick < result.deadline:
    result.remaining = some(result.deadline - tick)

proc portalIgnitionAction*(work: PortalConstruction, tool: PortalIgnition): PortalIgnitionAction =
  ## Keep the original exact frame with the observed ordinary tool in the physical request.
  PortalIgnitionAction(ignitionSlot: tool.ignitionSlot, toolDamage: tool.toolDamage,
    toolMaxDamage: tool.toolMaxDamage, frame: work.frame)

proc portalIgnitionOutcome*(attempt: int; applied: bool;
    reason: Option[string]): PortalIgnitionOutcome =
  ## Only a refusal on the ordinary tool permits another attempt.
  if applied: return PortalIgnitionOutcome(verify: true)
  if attempt == 1 and reason == some("the ordinary ignition tool changed"):
    return PortalIgnitionOutcome(retry: some(2))
  PortalIgnitionOutcome(problem: reason)

proc portalConstructionResult*(observed: Option[PortalConstructionCheck];
    requireLit: bool): PortalConstructionCheck =
  ## A complete survey of the saved frame is the only proof of lighting.
  if observed.isNone:
    return PortalConstructionCheck(issue: "the portal frame observation is unavailable")
  result = observed.get()
  if requireLit and result.issue.len == 0 and not result.lit:
    result.issue = "the portal is not confirmed lit"

proc portalLitReceipt*(owner, current: Option[PortalLightingOwner];
    observed: PortalConstructionCheck): string =
  ## Apply the lit observation only to the same accepted construction.
  result = portalConstructionResult(some(observed), true).issue
  if result.len == 0 and (owner.isNone or owner != current):
    result = "the confirmed portal no longer matches the accepted request"
