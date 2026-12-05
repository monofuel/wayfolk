## Adapt actual snapshot coordinates to the common mining approach planner.

import
  std/[options, sets],
  ../[lua53, lua_fields, lua_values, mining_skills, terrain_skills],
  ../navigation/[passage_search, resource_search],
  ../terrain_skills/lua_box,
  ./[access, observed_block, ore_kinds]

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

proc luaNearestMiningStances(L: PState): cint {.cdecl.} =
  var
    positions: seq[MiningStance]
    row = 1
  while L.geti(1, row) == TTABLE:
    let at = L.absIndex(-1)
    let (x, y, z) = L.cellAt(at)
    positions.add MiningStance(x: x, y: y, z: z, aimY: L.numberField(at, "aimY"),
      score: L.numberField(at, "score"))
    L.pop()
    inc row
  L.pop()
  positions.nearestMiningStances(L.feetAt(2))
  L.pushRecord(positions)
  1

proc knownFlag(L: PState, key: cstring): Option[bool] =
  if L.getfield(1, key) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc observedBlock(L: PState): BreakObservation =
  if L.kind(1) == TTABLE:
    result = BreakObservation(blockName: L.textField(1, "block"), fluidAdjacent: L.knownFlag("fluidAdjacent"),
      fallingAbove: L.knownFlag("fallingAbove"), neighborsStable: L.knownFlag("neighborsStable"),
      requiresTool: L.knownFlag("requiresTool"))

proc luaMiningBlockHazard(L: PState): cint {.cdecl.} =
  let reason = L.observedBlock().breakHazard()
  if reason == "": L.pushnil()
  else: L.pushstring(reason)
  1

proc luaOrdinarySoilCut(L: PState): cint {.cdecl.} =
  L.pushbool(L.observedBlock().ordinarySoilCut(L.toString(2)))
  1

proc luaAccessFaceKind(L: PState): cint {.cdecl.} =
  ## Bind the actual observed access block for both actor types.
  let kind = if L.kind(1) == TTABLE:
      accessFaceKind(L.textField(1, "block"), L.boolField(1, "ore"))
    else: unseenAccess
  L.pushRecord(kind)
  1

proc luaProspectCandidates(L: PState): cint {.cdecl.} =
  ## Return only fresh candidates for the actor's real world queries.
  var
    preferred: Option[ProspectHeading]
    attempted: HashSet[string]
  if L.kind(2) == TTABLE:
    var heading: ProspectHeading
    for index in 0..1:
      discard L.geti(2, index + 1)
      heading[index] = L.toInt(-1).int
      L.pop()
    preferred = some(heading)
  if L.kind(3) == TTABLE:
    L.pushnil()
    while L.next(3) != 0:
      if L.kind(-2) == TSTRING and L.toBool(-1): attempted.incl L.toString(-2)
      L.pop()
  L.pushRecord(prospectCandidates(L.feetAt(1), preferred, attempted))
  1

proc luaReachedAccessStep(L: PState): cint {.cdecl.} =
  ## Recognize a physically reached, settled step before choosing another cut.
  let reached = L.kind(1) == TTABLE and L.intField(1, "steps").get(0) > 0
  var confirmed = false
  if reached:
    let cells = L.getfield(1, "cells")
    let pending = L.getfield(1, "pending")
    let destination = L.getfield(1, "destination")
    if cells == TNIL and pending == TNIL and destination == TTABLE:
      confirmed = groundedResourcePoint(L.feetAt(2), L.feetAt(-1), L.boolField(2, "onGround"), 0.3)
    L.pop(3)
  L.pushbool(confirmed)
  1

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
  L.register("nativeNearestMiningStances", luaNearestMiningStances)
  L.register("nativeMiningBlockHazard", luaMiningBlockHazard)
  L.register("nativeOrdinarySoilCut", luaOrdinarySoilCut)
  L.register("nativeAccessFaceKind", luaAccessFaceKind)
  L.register("nativeProspectCandidates", luaProspectCandidates)
  L.register("nativeReachedAccessStep", luaReachedAccessStep)
  L.registerMiningKinds()
