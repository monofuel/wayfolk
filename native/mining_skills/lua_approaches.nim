## Adapt actual snapshot coordinates to the common mining approach planner.

import
  std/options,
  ../[lua53, lua_fields, mining_skills, terrain_skills],
  ../navigation/passage_search,
  ../terrain_skills/lua_box,
  ./ore_kinds

proc cellAt(L: PState, index: cint): TerrainCell =
  ## Read the requested ore's integral observed position.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc feetAt(L: PState, index: cint): Feet =
  ## Preserve fractional player and mine-domain positions.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaMiningSight(L: PState): cint {.cdecl.} =
  ## Check one ray without copying the rest of the survey for each visible face.
  let bounds = L.readBounds(1)
  let eye = Feet(x: L.toNumber(3), y: L.toNumber(4), z: L.toNumber(5))
  let ore: TerrainCell = (L.toInt(6).int, L.toInt(7).int, L.toInt(8).int)
  let clear = bounds.miningRayClear(eye, ore, L.toNumber(9), proc(cell: TerrainCell): string =
    let key = passageKey(cell)
    discard L.getfield(2, key.cstring)
    result = L.toString(-1)
    L.pop())
  L.pushbool(clear)
  1

proc luaMiningApproaches(L: PState): cint {.cdecl.} =
  ## Return ordered candidate stances and the established scanning pauses.
  let survey = L.readBox(1, 2)
  let ore: TerrainCell = (L.toInt(3).int, L.toInt(4).int, L.toInt(5).int)
  let approach = survey.miningApproaches(ore, L.toNumber(6), L.toNumber(7), L.toBool(8))
  L.pushRecord(approach.positions)
  L.pushinteger(approach.pauseTicks)
  2

proc luaPickupApproaches(L: PState): cint {.cdecl.} =
  ## Read a fresh copy of the complete physical observation before a predicted cut.
  var survey = L.readBox(1, 2)
  let domain = if L.kind(5) == TTABLE:
      some(PassageDomain(center: L.feetAt(5), radius: L.toNumber(6), depth: L.toNumber(7)))
    else: none(PassageDomain)
  let approach = survey.pickupApproaches(L.cellAt(3), L.feetAt(4), domain, L.toNumber(8), L.toNumber(9))
  L.pushRecord(approach.positions)
  L.pushinteger(approach.pauseTicks)
  2

proc registerMiningKinds(L: PState) =
  ## Present the same ore family names used by the typed action planner.
  L.createtable(0, MiningKinds.len.cint)
  for (item, family) in MiningKinds:
    L.pushstring(family)
    L.setfield(-2, item.cstring)
  L.setglobal("nativeMiningKinds")

proc registerMiningSkills*(L: PState) =
  ## Bind the same prospect aim, normal mining and projected pickup decisions for each actor.
  L.register("nativeMiningSight", luaMiningSight)
  L.register("nativeMiningApproaches", luaMiningApproaches)
  L.register("nativePickupApproaches", luaPickupApproaches)
  L.registerMiningKinds()
