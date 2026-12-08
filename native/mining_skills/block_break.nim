## Select the next ordinary break action from the actual hit and prior aiming.

import
  std/[math, options],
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

  BreakCadence* = object
    deadline*: float
    nextCheck*: Option[float]

  BreakTurn* = enum
    breakReady, breakCheckpoint, breakTimedOut

  BreakMode* = enum
    genericBreak, preciseBreak, oreBreak

  BreakCellOutcome* = enum
    breakKeepAiming, breakCellDone, breakChangedBeforeAim

  OreAimWindow* = object
    deadline*: float64
    lastHitTick*: Option[float64]

  OreAimTurn* = enum
    oreAimPending, oreAimConfirmed, oreAimExpired

const
  ConfirmDisplacedRayTicks = 3
  InitialMissTicks = 20
  NormalAimHeight = 0.5
  SnowAimHeight = 0.0625
  DefaultBlockBreakTicks = 600.0
  DefaultOreBreakTicks = 300.0
  OreCheckInterval = 10.0
  OreAimConfirmationTicks = 20

proc startBreakCadence*(tick: float, duration: Option[float], ore: bool): BreakCadence =
  ## Measure the original timeout before tool preparation or any yielding action.
  let defaultDuration = if ore: DefaultOreBreakTicks else: DefaultBlockBreakTicks
  BreakCadence(deadline: tick + duration.get(defaultDuration),
    nextCheck: (if ore: some(tick) else: none(float)))

proc breakTurn*(cadence: BreakCadence, tick: float): BreakTurn =
  ## Stop at the deadline or request the next scheduled ore validation.
  if tick >= cadence.deadline: return breakTimedOut
  if cadence.nextCheck.isSome and tick >= cadence.nextCheck.get(): return breakCheckpoint
  breakReady

proc nextOreCheck*(tick: float): float =
  ## Start the next interval when the current checkpoint and tool refresh actually finish.
  tick + OreCheckInterval

proc breakCellOutcome*(mode: BreakMode, expected, observed: Option[string], aimed: bool): BreakCellOutcome =
  ## Stop on an observed changed cell without treating an unavailable read as a break.
  if observed.isNone: return breakKeepAiming
  let changed = if mode == oreBreak: observed != expected
    else: observed.get() == "air" or (expected.isSome and observed != expected)
  if not changed: return breakKeepAiming
  if mode == preciseBreak and not aimed: return breakChangedBeforeAim
  breakCellDone

proc confirmedBreakInspection*(original, observed: Option[string], available: bool): bool =
  ## Settle a displaced hit only from a successful exact-cell region observation.
  available and (observed.isNone or observed != original)

proc breakAim*(at: TerrainCell, blockName: string, aimY: Option[float64]): Feet =
  ## Aim at the observed block centre or lower snow outline, unless a specific height was requested.
  let height = if blockName == "snow": SnowAimHeight else: NormalAimHeight
  Feet(x: at.x.float64 + 0.5, y: aimY.get(at.y.float64 + height), z: at.z.float64 + 0.5)

proc breakAimSamples*(at: TerrainCell): seq[Feet] =
  ## Observe the center and exposed upper or lower portions of a block face.
  for height in [NormalAimHeight, 0.15, 0.85]:
    result.add breakAim(at, "", some(at.y.float64 + height))

proc oreBreakAim*(at: TerrainCell; height: Option[float64]): Option[Feet] =
  ## Preserve a surveyed aim height only when the point lies inside the original ore cell.
  let y = height.get(at.y.float64 + NormalAimHeight)
  if y > at.y.float64 and y < at.y.float64 + 1:
    some(breakAim(at, "", some(y)))
  else: none(Feet)

proc startOreAimWindow*(tick: float64): OreAimWindow =
  ## Start a fresh, transient sight check without touching the mining receipt.
  OreAimWindow(deadline: tick + OreAimConfirmationTicks)

proc oreAimTurn*(window: var OreAimWindow, target: TerrainCell, tick: float64, hit: Option[BreakHit]): OreAimTurn =
  ## Confirm two consecutive tick observations of the same cell before the original deadline.
  if tick >= window.deadline: return oreAimExpired
  if hit.isSome and hit.get().cell == target:
    let confirmed = window.lastHitTick == some(tick - 1)
    window.lastHitTick = some(tick)
    if confirmed: return oreAimConfirmed
  else:
    window.lastHitTick = none(float64)
  oreAimPending

proc oreBelowFeet*(ore: TerrainCell; feet: Feet): bool =
  ## Protect the actor's standing column before an approach or a resumed swing.
  ore.x.float64 == floor(feet.x) and ore.z.float64 == floor(feet.z) and ore.y.float64 < feet.y

proc oreAimInReach*(aim, feet: Feet, eyeHeight, reach: float): bool =
  ## Check the exact aimed point after a checkpoint's current actor observation.
  let
    dx = aim.x - feet.x
    dy = aim.y - (feet.y + eyeHeight)
    dz = aim.z - feet.z
  sqrt(dx * dx + dy * dy + dz * dz) <= reach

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
