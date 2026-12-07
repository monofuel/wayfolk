## Bind observed break aims and permitted swings to normal actor input.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ./block_break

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

proc luaOreBreakAim(L: PState): cint {.cdecl.} =
  ## Decode the optional exact ore height and preserve invalid observations as a missing aim.
  let at: TerrainCell = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  if L.kind(4) == TNUMBER: L.pushRecord(oreBreakAim(at, some(L.toNumber(4))))
  elif L.gettop() < 4 or L.kind(4) == TNIL: L.pushRecord(oreBreakAim(at, none(float64)))
  else: L.pushnil()
  1

proc luaOreBelowFeet(L: PState): cint {.cdecl.} =
  ## Compare the exact cut against fractional feet in the current actor observation.
  let
    ore: TerrainCell = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
    feet = Feet(x: L.numberField(4, "x"), y: L.numberField(4, "y"), z: L.numberField(4, "z"))
  L.pushbool(oreBelowFeet(ore, feet))
  1

proc luaBreakAction(L: PState): cint {.cdecl.} =
  ## Choose the next step from the actor's current ray hit.
  let at = (L.toInt(1).int, L.toInt(2).int, L.toInt(3).int)
  var hit: Option[BreakHit]
  if L.kind(4) == TTABLE:
    let
      x = L.intField(4, "x")
      y = L.intField(4, "y")
      z = L.intField(4, "z")
    if x.isSome and y.isSome and z.isSome:
      hit = some(BreakHit(cell: (x.get(), y.get(), z.get()), blockName: L.textField(4, "block")))
  L.pushRecord(breakAction(at, hit, L.toBool(5), BreakAttempt(aimed: L.toBool(6), misses: L.toInt(7).int)))
  1

proc registerBlockBreaking*(L: PState) =
  ## Share aim, permitted cover and swing classification across all actor adapters.
  L.register("nativeClearableCover", luaClearableCover)
  L.register("nativeBreakAim", luaBreakAim)
  L.register("nativeBreakAimSamples", luaBreakAimSamples)
  L.register("nativeOreBreakAim", luaOreBreakAim)
  L.register("nativeOreBelowFeet", luaOreBelowFeet)
  L.register("nativeBreakAction", luaBreakAction)
