## Select the next ordinary break action from the actual hit and prior aiming.

import
  std/options,
  ../terrain_skills

type
  BreakActionKind* = enum
    baWait = "wait"
    baSwing = "swing"
    baInspect = "inspect"
    baMissed = "missed"

  BreakHit* = object
    cell*: TerrainCell
    blockName*: string

  BreakAttempt* = object
    aimed*: bool
    misses*: int

  BreakAction* = object
    state*: BreakAttempt
    kind*: BreakActionKind
    x*, y*, z*: int

const
  ConfirmDisplacedRayTicks = 3
  InitialMissTicks = 20
  NormalAimHeight = 0.5
  SnowAimHeight = 0.0625

proc breakAim*(at: TerrainCell, blockName: string, aimY: Option[float64]): Feet =
  ## Aim at the observed block centre or lower snow outline, unless a specific height was requested.
  let height = if blockName == "snow": SnowAimHeight else: NormalAimHeight
  Feet(x: at.x.float64 + 0.5, y: aimY.get(at.y.float64 + height), z: at.z.float64 + 0.5)

proc breakAimSamples*(at: TerrainCell): seq[Feet] =
  ## Observe the center and exposed upper or lower portions of a block face.
  for height in [NormalAimHeight, 0.15, 0.85]:
    result.add breakAim(at, "", some(at.y.float64 + height))

proc breakAction*(target: TerrainCell, hit: Option[BreakHit], exactRay: bool,
    attempt: BreakAttempt): BreakAction =
  ## Confirm an aimed break before credit and retain ordinary swing targets for the executor.
  result = BreakAction(state: attempt)
  let aimedAtTarget = hit.isSome and hit.get().cell == target
  let clearCover = not exactRay and not attempt.aimed and hit.isSome and hit.get().blockName.clearableCover
  if aimedAtTarget or clearCover:
    let (x, y, z) = hit.get().cell
    return BreakAction(state: BreakAttempt(aimed: aimedAtTarget), kind: baSwing, x: x, y: y, z: z)
  inc result.state.misses
  if attempt.aimed and result.state.misses >= ConfirmDisplacedRayTicks:
    result.kind = baInspect
  elif not attempt.aimed and result.state.misses >= InitialMissTicks:
    result.kind = baMissed
