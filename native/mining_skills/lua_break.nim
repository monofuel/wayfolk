## Bind observed break aims and permitted swings to normal actor input.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ./block_break

proc breakName(L: PState, index: cint): Option[string] =
  ## Retain a missing cell as an absent observation.
  if L.kind(index) == TSTRING: some(L.toString(index)) else: none(string)

proc feetAt(L: PState, index: cint): Feet =
  ## Preserve the actor's fractional position and the exact surveyed aim.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc observedBreakCell(L: PState, index: cint): Option[TerrainCell] =
  ## Decode a full actor ray or target cell without supplying missing coordinates.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome: result = some((x.get(), y.get(), z.get()))

proc observedBreakHit(L: PState, index: cint): Option[BreakHit] =
  ## Keep a missing or incomplete ray distinct from a hit.
  let cell = L.observedBreakCell(index)
  if cell.isSome: result = some(BreakHit(cell: cell.get(), blockName: L.textField(index, "block")))

proc optionalTick(L: PState, index: cint, name: cstring): Option[float64] =
  ## Keep an absent clock reading distinct from tick zero.
  if L.getfield(index, name) == TNUMBER: result = some(L.toNumber(-1))
  L.pop()

proc luaStartBreakCadence(L: PState): cint {.cdecl.} =
  ## Start a transient break clock without persisting or rebasing the request's deadlines.
  let duration = if L.toBool(2): some(L.toNumber(2)) else: none(float)
  L.pushRecord(startBreakCadence(L.toNumber(1), duration, L.toBool(3)))
  1

proc luaBreakTurn(L: PState): cint {.cdecl.} =
  ## Select the next break phase at the actor's current tick.
  let deadline = L.numberField(1, "deadline")
  let kind = L.getfield(1, "nextCheck")
  let nextCheck = if kind == TNUMBER: some(L.toNumber(-1)) else: none(float)
  L.pop()
  L.pushRecord(breakTurn(BreakCadence(deadline: deadline, nextCheck: nextCheck), L.toNumber(2)))
  1

proc luaBreakCheckpointDone(L: PState): cint {.cdecl.} =
  ## Update the same transient clock only once the actor finishes the checkpoint.
  L.pushnumber(nextOreCheck(L.toNumber(2)))
  L.setfield(1, "nextCheck")
  0

proc luaBreakCellOutcome(L: PState): cint {.cdecl.} =
  ## Preserve the different confirmation rules for general clearing and exact aims.
  let mode = if L.toBool(5): oreBreak elif L.toBool(3): preciseBreak else: genericBreak
  L.pushRecord(breakCellOutcome(mode, L.breakName(1), L.breakName(2), L.toBool(4)))
  1

proc luaConfirmBreakInspection(L: PState): cint {.cdecl.} =
  ## Resolve a successful single-cell scan, leaving incomplete scans unconfirmed.
  var observed: Option[string]
  var available = false
  if L.kind(1) == TTABLE:
    case L.geti(1, 1)
    of TNIL: available = true
    of TTABLE:
      observed = L.optionalTextField(-1, "block")
      available = observed.isSome
    else: discard
    L.pop()
  L.pushbool(confirmedBreakInspection(L.breakName(2), observed, available))
  1

proc luaOreAimInReach(L: PState): cint {.cdecl.} =
  ## Test the originally selected aim against current feet and host reach.
  L.pushbool(oreAimInReach(L.feetAt(1), L.feetAt(2), L.toNumber(3), L.toNumber(4)))
  1

proc luaClearableCover(L: PState): cint {.cdecl.} =
  ## Read the observed block name using the common clearing rule.
  L.pushbool(L.toString(1).clearableCover)
  1

proc luaBreakAim(L: PState): cint {.cdecl.} =
  ## Return a precise aim using the target block state and optional height.
  let
    at = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
    aimY = if L.kind(5) == TNUMBER: some(L.toNumber(5)) else: none(float64)
  L.pushRecord(breakAim(at, L.toString(4), aimY))
  1

proc luaBreakAimSamples(L: PState): cint {.cdecl.} =
  ## Give tree and construction adapters the same exact face probes.
  let at = (L.intField(1, "x").get(), L.intField(1, "y").get(), L.intField(1, "z").get())
  L.pushRecord(breakAimSamples(at))
  1

proc readOreAim(L: PState, at: TerrainCell, height: cint): Option[Feet] =
  ## Decode the optional exact ore height and preserve invalid observations as a missing aim.
  if L.kind(height) == TNUMBER: oreBreakAim(at, some(L.toNumber(height)))
  elif L.kind(height) <= TNIL: oreBreakAim(at, none(float64))
  else: none(Feet)

proc luaOreBreakAim(L: PState): cint {.cdecl.} =
  ## Read the same exact block aim used by the pre-cut sight check.
  let at: TerrainCell = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  L.pushRecord(L.readOreAim(at, 4))
  1

proc luaStartOreAim(L: PState): cint {.cdecl.} =
  ## Return the exact aim and transient window for one surveyed stance.
  let target = L.observedBreakCell(1)
  let aim = if target.isSome: L.readOreAim(target.get(), 2) else: none(Feet)
  L.pushRecord(aim)
  L.pushRecord(startOreAimWindow(L.toNumber(3)))
  2

proc luaOreAimTurn(L: PState): cint {.cdecl.} =
  ## Advance the same window with the current actor ray, without issuing input or crediting a cut.
  let target = L.observedBreakCell(1)
  let deadline = L.optionalTick(2, "deadline")
  if target.isNone or deadline.isNone:
    L.pushRecord(oreAimExpired)
    return 1
  var window = OreAimWindow(deadline: deadline.get(), lastHitTick: L.optionalTick(2, "lastHitTick"))
  let turn = window.oreAimTurn(target.get(), L.toNumber(3), L.observedBreakHit(4))
  L.pushRecord(window.lastHitTick)
  L.setfield(2, "lastHitTick")
  L.pushRecord(turn)
  1

proc luaOreBelowFeet(L: PState): cint {.cdecl.} =
  ## Compare the exact cut against fractional feet in the current actor observation.
  let
    ore: TerrainCell = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
    feet = L.feetAt(4)
  L.pushbool(oreBelowFeet(ore, feet))
  1

proc luaBreakAction(L: PState): cint {.cdecl.} =
  ## Choose the next step from the actor's current ray hit.
  let at = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  L.pushRecord(breakAction(at, L.observedBreakHit(4), L.toBool(5),
    BreakAttempt(aimed: L.toBool(6), misses: L.toInt(7).int)))
  1

proc registerBlockBreaking*(L: PState) =
  ## Share aim, permitted cover and swing classification across all actor adapters.
  L.register("nativeStartBreakCadence", luaStartBreakCadence)
  L.register("nativeBreakTurn", luaBreakTurn)
  L.register("nativeBreakCheckpointDone", luaBreakCheckpointDone)
  L.register("nativeBreakCellOutcome", luaBreakCellOutcome)
  L.register("nativeConfirmBreakInspection", luaConfirmBreakInspection)
  L.register("nativeOreAimInReach", luaOreAimInReach)
  L.register("nativeClearableCover", luaClearableCover)
  L.register("nativeBreakAim", luaBreakAim)
  L.register("nativeBreakAimSamples", luaBreakAimSamples)
  L.register("nativeOreBreakAim", luaOreBreakAim)
  L.register("nativeStartOreAim", luaStartOreAim)
  L.register("nativeOreAimTurn", luaOreAimTurn)
  L.register("nativeOreBelowFeet", luaOreBelowFeet)
  L.register("nativeBreakAction", luaBreakAction)
