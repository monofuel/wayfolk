## Read the block's reported hazards without inferring missing observations.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, terrain_skills, work_requests],
  ../navigation/[passage_search, recorded_route_lua, resource_search],
  ../observations/mining_requests,
  ../structure_skills/[building, protection],
  ../terrain_skills/[lua_box, pickup],
  ./[block_break, observed_block, ore_kinds, receipts]

proc observedFlag(L: PState, index: cint, key: cstring): Option[bool] =
  if L.getfield(index, key) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc readBreakObservation*(L: PState, index: cint): BreakObservation =
  if L.kind(index) == TTABLE:
    result = BreakObservation(blockName: L.textField(index, "block"),
      fluidAdjacent: L.observedFlag(index, "fluidAdjacent"), fallingAbove: L.observedFlag(index, "fallingAbove"),
      neighborsStable: L.observedFlag(index, "neighborsStable"), requiresTool: L.observedFlag(index, "requiresTool"))

proc observedNames(L: PState, index: cint; field: cstring): seq[string] =
  if L.getfield(index, field) == TTABLE:
    let names = L.absIndex(-1)
    var offset = 1
    while L.geti(names, offset) != TNIL:
      if L.kind(-1) == TSTRING: result.add L.toString(-1)
      L.pop()
      inc offset
    L.pop()
  L.pop()

proc readMineral(L: PState, index: cint): MineralObservation =
  if L.kind(index) == TTABLE:
    result = MineralObservation(blockName: L.textField(index, "block"), ore: L.boolField(index, "ore"),
      families: L.observedNames(index, "oreKinds"), drops: L.observedNames(index, "oreDrops"))

proc luaMiningMeasure(L: PState): cint {.cdecl.} =
  L.pushstring($miningMeasure(L.toString(1)))
  1

proc luaMiningBlockName(L: PState): cint {.cdecl.} =
  L.pushbool(miningBlockName(L.toString(1)))
  1

proc luaMineralResource(L: PState): cint {.cdecl.} =
  let seen = MineralObservation(blockName: L.textField(1, "block"), ore: L.boolField(1, "ore"))
  L.pushbool(seen.mineralResource)
  1

proc luaMatchesMiningRequest(L: PState): cint {.cdecl.} =
  let unit = if L.textField(1, "unit") == "blocks": minedBlocks else: minedItems
  L.pushbool(L.readMineral(2).matchesMiningRequest(L.textField(1, "item"), L.textField(1, "family"), unit))
  1

proc luaMiningLootItems(L: PState): cint {.cdecl.} =
  L.pushRecord(miningLootItems(L.observedNames(1, "oreDrops"), L.optionalTextField(1, "oreItem")))
  1

proc oreSurveyTally(L: PState, index: cint): OreSurveyTally =
  ## Read the current scan's transient counters without rewriting its saved request.
  for name, value in result.fieldPairs:
    when value is int: value = L.intField(index, name.cstring).get(0)
    else: value = L.optionalTextField(index, name.cstring)

proc updateOreSurvey(L: PState, index: cint, tally: OreSurveyTally) =
  ## Keep the adapter's scan table current across per-candidate yields.
  for name, value in tally.fieldPairs:
    L.pushRecord(value)
    L.setfield(index, name.cstring)

proc luaRecordOreCandidate(L: PState): cint {.cdecl.} =
  ## Classify a fresh observed ore candidate and return only confirmed usable harvest choices.
  var read: Option[OreCandidate]
  if L.kind(3) == TTABLE:
    let tagged = L.observedFlag(3, "ore").isSome
    let dropsKnown = L.getfield(3, "oreDrops") == TTABLE
    L.pop()
    read = some(OreCandidate(mineral: L.readMineral(3), hazards: L.readBreakObservation(3),
      tagged: tagged, dropsKnown: dropsKnown, harvestTools: L.observedNames(3, "harvestTools")))
  let unit = if L.textField(2, "unit") == "blocks": minedBlocks else: minedItems
  let state = classifyOreCandidate(read, L.textField(2, "item"), L.textField(2, "family"), unit)
  var survey = L.oreSurveyTally(1)
  survey.countOreObservation(state)
  L.updateOreSurvey(1, survey)
  if state == oreReadReady: L.pushRecord(read.get().harvestTools)
  else: L.pushnil()
  1

proc luaRecordOreApproach(L: PState): cint {.cdecl.} =
  ## Retain approach observations and the first meaningful action blocker.
  let issue = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  var survey = L.oreSurveyTally(1)
  survey.countOreApproach(L.toBool(2), issue)
  L.updateOreSurvey(1, survey)
  0

proc luaContinueOreSurvey(L: PState): cint {.cdecl.} =
  ## Choose the existing tool or read retry before considering exploration.
  L.pushRecord(continueOreSurvey(L.oreSurveyTally(1), L.toBool(2), L.toBool(3), L.toInt(4).int, L.toInt(5).int))
  1

proc pushOreObservation(L: PState, report: OreObservation) =
  ## Publish the typed report in the established Lua and saved-memory shape.
  L.createtable(0, 14)
  for name, value in report.fieldPairs:
    if value.isSome:
      when value is Option[RequestTarget]:
        let p = value.get()
        L.pushRecord(Feet(x: p.x.float64, y: p.y.float64, z: p.z.float64))
      elif value is Option[SavedWallClock]:
        L.pushnumber(value.get().float64)
      else:
        L.pushRecord(value.get())
      L.setfield(-2, name.cstring)

proc luaSaveOreObservation(L: PState): cint {.cdecl.} =
  ## Bind the observed local scan and its clock to the original mining request.
  let survey = L.oreSurveyTally(2)
  let point = L.observedRoutePoint(3)
  let center = if point.isSome:
      let p = point.get()
      some(RequestTarget(x: RequestCoordinate(p.x), y: RequestCoordinate(p.y), z: RequestCoordinate(p.z)))
    else: none(RequestTarget)
  let clock = if L.kind(8) == TNUMBER: some(SavedWallClock(L.toNumber(8))) else: none(SavedWallClock)
  let report = OreObservation(at: some(L.toNumber(7).int64), clock: clock, center: center,
    all_ore: L.intField(4, "ores"), all_exposed: L.intField(4, "exposed"), candidates: some(L.toInt(5).int),
    attempted: some(survey.attempted), rechecks: some(L.toInt(6).int), matching_blocks_observed: some(survey.matching),
    other_blocks_observed: some(survey.other), unavailable_reads: some(survey.unavailable),
    approach_reads_unavailable: some(survey.approachUnavailable), metadata_missing: some(survey.untagged + survey.missingDrops),
    tool_unconfirmed: some(survey.unknownTools))
  L.pushOreObservation(report)
  L.setfield(1, "lastOreObservation")
  0

proc luaExplicitMiningFace(L: PState): cint {.cdecl.} =
  ## Bind the observed matching ore and loot to the reached non-support stance.
  var
    state = mineFaceUnavailable
    face: Option[ExplicitMiningFace]
    wanted: Table[string, bool]
  if L.kind(3) == TTABLE:
    let seen = L.readMineral(3)
    let hasDrops = L.getfield(3, "oreDrops") == TTABLE
    L.pop()
    state = mineFaceRefused
    if seen.mineralResource and not hasDrops:
      state = mineFaceDropsUnavailable
    else:
      let unit = if L.textField(1, "unit") == "blocks": minedBlocks else: minedItems
      let actor = L.observedRoutePoint(5)
      let stance = L.observedRoutePoint(4)
      let (x, y, z) = (L.intField(2, "x"), L.intField(2, "y"), L.intField(2, "z"))
      if actor.isSome and stance.isSome and x.isSome and y.isSome and z.isSome and
          seen.matchesMiningRequest(L.textField(1, "item"), L.textField(1, "family"), unit) and
          L.readBreakObservation(3).breakHazard() == "":
        let
          feet = actor.get()
          stand = stance.get()
          actual = Feet(x: feet.x, y: feet.y, z: feet.z)
          planned = Feet(x: stand.x, y: stand.y, z: stand.z)
          cell: TerrainCell = (x.get(), y.get(), z.get())
        if pickupStanceReached(actual, planned, L.boolField(5, "onGround")) and not oreBelowFeet(cell, actual):
          let items = miningLootItems(seen.drops, L.optionalTextField(3, "oreItem"))
          face = some(ExplicitMiningFace(x: cell.x, y: cell.y, z: cell.z, `block`: seen.blockName, items: items))
          for item in items: wanted[item] = true
          state = mineFaceReady
  L.pushRecord(face)
  L.pushRecord(state)
  L.pushRecord(wanted)
  3

proc luaResourcePatterns(L: PState): cint {.cdecl.} =
  L.pushRecord(resourcePatterns(L.toString(1)))
  1

proc luaMatchesResourceInput(L: PState): cint {.cdecl.} =
  L.pushbool(L.readMineral(2).matchesResourceInput(L.toString(1), L.toBool(3)))
  1

proc resourceCell(L: PState, index: cint): Option[TerrainCell] =
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome: result = some((x.get(), y.get(), z.get()))

proc protectedMaterialColumn(L: PState, observer: cint, cell: TerrainCell): bool =
  ## Read the current settlement protection for this exact stone column.
  let (x, z) = (cell.x.float, cell.z.float)
  L.pushvalue(observer)
  L.pushRecord(HorizontalBounds(x0: x, x1: x, z0: z, z1: z))
  let issue = L.call(1, 1)
  if issue != "": raise newException(LuaError, issue)
  result = L.toBool(-1)
  L.pop()

proc luaResourceMaterialSite(L: PState): cint {.cdecl.} =
  ## Admit the observed drop only from a source outside the work it would supply.
  L.pushbool(false)
  let item = L.toString(1)
  let position = L.resourceCell(3)
  if position.isNone or not L.readMineral(2).matchesResourceInput(item, true): return 1
  let cell = position.get()
  if item == "cobblestone" and
      ((L.toBool(4) and not L.boolField(2, "visible")) or L.protectedMaterialColumn(6, cell)):
    return 1
  if L.kind(5) == TTABLE:
    if L.getfield(5, "bounds") != TTABLE:
      raise newException(LuaError, "the structure material footprint is unavailable")
    let volume = L.readBounds(L.absIndex(-1))
    let area = HorizontalBounds(x0: volume.low.x.float, x1: volume.high.x.float,
      z0: volume.low.z.float, z1: volume.high.z.float)
    L.pop()
    if area.containsColumn(cell.x.float, cell.z.float, 0): return 1
  L.pushbool(true)
  1

proc reservedResourceCell(L: PState, request: cint, cell: TerrainCell): bool =
  if L.getfield(request, "reservedBlocks") == TTABLE:
    discard L.getfield(-1, cell.passageKey().cstring)
    result = L.toBool(-1)
    L.pop()
  L.pop()

proc luaReservedResourceCell(L: PState): cint {.cdecl.} =
  let cell = L.resourceCell(2)
  L.pushbool(cell.isSome and L.reservedResourceCell(1, cell.get()))
  1

proc withinResourceDomain(L: PState, request: cint, cell: TerrainCell, radius, depth: float): bool =
  let kind = L.getfield(request, "origin")
  let origin = L.observedRoutePoint(L.absIndex(-1))
  L.pop()
  kind == TNIL or (origin.isSome and resourceInside(Feet(x: cell.x.float, y: cell.y.float, z: cell.z.float),
    Feet(x: origin.get().x, y: origin.get().y, z: origin.get().z), radius, depth))

proc withinResourceMine(L: PState, step: cint, cell: TerrainCell, radius, depth: float): bool =
  let kind = L.getfield(step, "mineOrigin")
  let origin = L.observedRoutePoint(L.absIndex(-1))
  L.pop()
  if kind == TNIL: return true
  if origin.isNone: return false
  let point = origin.get()
  let domain = PassageDomain(center: Feet(x: point.x, y: point.y, z: point.z), radius: radius, depth: depth)
  domain.contains(Feet(x: cell.x.float + 0.5, y: cell.y.float, z: cell.z.float + 0.5))

proc luaResourceCandidateEligible(L: PState): cint {.cdecl.} =
  ## Apply the two existing mining scopes and live route protections before inspecting a candidate.
  let cell = L.resourceCell(3)
  L.pushbool(cell.isSome and not L.reservedResourceCell(1, cell.get()) and
    L.withinResourceDomain(1, cell.get(), L.toNumber(4), L.toNumber(5)) and
    L.withinResourceMine(2, cell.get(), L.toNumber(6), L.toNumber(7)) and
    not L.routeSupport(1, cell.get().x, cell.get().y, cell.get().z))
  1

proc luaResourceFace(L: PState): cint {.cdecl.} =
  ## Classify the observed face only after the caller confirms its requested material.
  let seen = L.readBreakObservation(1)
  let matched = L.kind(1) == TTABLE and L.toBool(2) and
    (L.kind(3) != TSTRING or seen.blockName == L.toString(3))
  let issue = if matched: seen.breakHazard() else: ""
  L.pushbool(matched and issue == "")
  if issue == "": L.pushnil()
  else: L.pushstring(issue)
  2

proc registerMineralObservations*(L: PState) =
  ## Share the mineral selectors while preserving each actor's observed facts.
  L.pushRecord(OreDropsIncomplete)
  L.setglobal("nativeOreDropsIncomplete")
  L.register("nativeMiningMeasure", luaMiningMeasure)
  L.register("nativeMiningBlockName", luaMiningBlockName)
  L.register("nativeMineralResource", luaMineralResource)
  L.register("nativeMatchesMiningRequest", luaMatchesMiningRequest)
  L.register("nativeMiningLootItems", luaMiningLootItems)
  L.register("nativeRecordOreCandidate", luaRecordOreCandidate)
  L.register("nativeRecordOreApproach", luaRecordOreApproach)
  L.register("nativeContinueOreSurvey", luaContinueOreSurvey)
  L.register("nativeSaveOreObservation", luaSaveOreObservation)
  L.register("nativeExplicitMiningFace", luaExplicitMiningFace)
  L.register("nativeResourcePatterns", luaResourcePatterns)
  L.register("nativeMatchesResourceInput", luaMatchesResourceInput)
  L.register("nativeResourceMaterialSite", luaResourceMaterialSite)
  L.register("nativeResourceCandidateEligible", luaResourceCandidateEligible)
  L.register("nativeReservedResourceCell", luaReservedResourceCell)
  L.register("nativeResourceFace", luaResourceFace)
