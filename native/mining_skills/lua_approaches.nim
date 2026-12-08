## Adapt actual snapshot coordinates to the common mining approach planner.

import
  std/[math, options, sequtils, sets],
  ../[lua53, lua_fields, lua_values, mining_skills, terrain_skills],
  ../navigation/[passage_search, recorded_route_lua, recorded_routes, resource_search],
  ../structure_skills/lua_protection,
  ../terrain_skills/lua_box,
  ./[access, lua_observed_block, lua_tools, observed_block, ore_kinds, visible_access]

proc cellAt(L: PState, index: cint): TerrainCell =
  ## Read the requested ore's integral observed position.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc feetAt(L: PState, index: cint): Feet =
  ## Preserve fractional player and mine-domain positions.
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc visibleActor(L: PState, actor, eyeHeight, reach: cint): VisibleAccessActor =
  ## Bind exact feet and reach from the current actor rather than the survey anchor.
  VisibleAccessActor(feet: L.feetAt(actor), grounded: L.boolField(actor, "onGround"),
    eyeHeight: L.toNumber(eyeHeight), reach: L.toNumber(reach))

proc visibleDomain(L: PState, target, radius, depth: cint): PassageDomain =
  ## Keep the requested mine and its existing domain bounds.
  PassageDomain(center: L.feetAt(target), radius: L.toNumber(radius), depth: L.toNumber(depth))

proc luaVisibleAccessSurvey(L: PState): cint {.cdecl.} =
  ## Select from one completed region scan where omitted cells inside the bounds are air.
  let bounds = L.readBounds(1)
  let actor = L.visibleActor(3, 6, 7)
  let domain = L.visibleDomain(4, 8, 9)
  var attempted: HashSet[string]
  if L.kind(5) == TTABLE:
    for row in 1..L.rawLen(5).int:
      if L.geti(5, row) == TSTRING: attempted.incl L.toString(-1)
      L.pop()
  let candidate = visibleAccessSurvey(bounds, actor, domain, attempted, proc(cell: TerrainCell): string =
    if not bounds.contains(cell): return ""
    let key = passageKey(cell)
    let kind = L.getfield(2, key.cstring)
    result = if kind == TNIL: "air" else: L.toString(-1)
    L.pop(),
    proc(x, z: int): bool = L.protectedSurveyColumn(10, 11, x, z))
  L.pushRecord(candidate.face)
  L.pushinteger(candidate.pauseTicks)
  2

proc luaVisibleAccessInBounds(L: PState): cint {.cdecl.} =
  ## Keep a retained face within the actual survey before checking its live terrain.
  L.pushbool(L.readBounds(1).contains(L.cellAt(2)))
  1

proc liveAccessBlock(L: PState, cell, origin: TerrainCell, observe: cint): string =
  ## Read one cell from the actor's synchronous block grid, keeping absent cells unknown.
  L.pushvalue(observe)
  L.pushinteger(cell.x - origin.x)
  L.pushinteger(cell.y - origin.y)
  L.pushinteger(cell.z - origin.z)
  let issue = L.call(3, 1)
  if issue != "": raise newException(LuaError, issue)
  result = L.toString(-1)
  L.pop()

proc luaVisibleAccessLive(L: PState): cint {.cdecl.} =
  ## Recheck the saved face against the current native grid before breaking it.
  let (x, y, z) = L.cellAt(1)
  if L.protectedSurveyColumn(8, 9, x, z):
    L.pushbool(false)
    L.pushstring("the mine face is protected")
    return 2
  discard L.getfield(1, "aimY")
  let aimY = if L.toBool(-1): L.toNumber(-1) else: y.float + 0.5
  L.pop()
  let
    actor = L.visibleActor(2, 4, 5)
    domain = L.visibleDomain(3, 6, 7)
    origin: TerrainCell = (floor(actor.feet.x).int, floor(actor.feet.y).int, floor(actor.feet.z).int)
    face = VisibleAccessFace(x: x, y: y, z: z, `block`: L.textField(1, "block"), aimY: aimY)
    safe = actor.visibleAccessSafe(face, domain,
      proc(cell: TerrainCell): string = L.liveAccessBlock(cell, origin, 10))
  L.pushbool(safe)
  if safe: return 1
  L.pushstring("the visible mine face is no longer safe")
  2

proc miningStances(L: PState, index: cint): seq[MiningStance] =
  ## Read ranked stances without losing their exact aim or score.
  for row in 1..L.rawLen(index).int:
    discard L.geti(index, row)
    let at = L.absIndex(-1)
    let (x, y, z) = L.cellAt(at)
    result.add MiningStance(x: x, y: y, z: z, aimY: L.numberField(at, "aimY"),
      score: L.numberField(at, "score"))
    L.pop()

proc protectedMiningApproach(L: PState, survey: ObservedBox, ore: TerrainCell, eyeHeight, reach: float64, pickup: bool,
    lookup, outsideLookup: cint): MiningApproach =
  ## Rank stances from the scanned terrain and retain those outside protected columns.
  result = survey.miningApproaches(ore, eyeHeight, reach, pickup)
  result.positions.keepIf(proc(spot: MiningStance): bool =
    not L.protectedSurveyColumn(lookup, outsideLookup, spot.x, spot.z))

proc luaMiningApproaches(L: PState): cint {.cdecl.} =
  ## Return ordered unprotected stances and the established scanning pauses.
  let ore: TerrainCell = (L.toInt(3).int, L.toInt(4).int, L.toInt(5).int)
  let approach = L.protectedMiningApproach(L.readBox(1, 2), ore, L.toNumber(6), L.toNumber(7), L.toBool(8), 9, 10)
  L.pushRecord(approach.positions)
  L.pushinteger(approach.pauseTicks)
  2

proc luaObservedOreFaces(L: PState): cint {.cdecl.} =
  ## Select candidates from the same loaded observation used for safe approaches.
  L.pushRecord(observedOreFaces(L.readBox(1, 2), L.feetAt(3)))
  1

proc countApproach(L: PState, tally: cint, field: cstring) =
  ## Add one rejected face to the current survey tally.
  L.pushinteger(L.intField(tally, field).get(0) + 1)
  L.setfield(tally, field)

proc recordOreApproach(L: PState, face, found, tally: cint, spots: seq[MiningStance]) =
  ## Record one reachable face with its remaining stances, or count that face once.
  if spots.len == 0:
    L.countApproach(tally, "unreachable")
    return
  L.pushRecord(spots)
  L.setfield(face, "spots")
  L.pushvalue(face)
  L.seti(found, L.rawLen(found).int + 1)

proc luaSurveyOreApproach(L: PState): cint {.cdecl.} =
  ## Record one exposed face before yielding to the next part of the observed survey.
  let ore = L.cellAt(3)
  var pauses = 0
  if L.protectedSurveyColumn(6, 7, ore.x, ore.z):
    L.countApproach(9, "protected")
  else:
    let approach = L.protectedMiningApproach(L.readBox(1, 2), ore, L.toNumber(4), L.toNumber(5), false, 6, 7)
    L.recordOreApproach(3, 8, 9, approach.positions)
    pauses = approach.pauseTicks
  L.pushinteger(pauses)
  1

proc luaKeepConnectedOreApproach(L: PState): cint {.cdecl.} =
  ## Keep only stances reached by the current passage scan, preserving their order.
  discard L.getfield(1, "spots")
  var spots = L.miningStances(L.absIndex(-1))
  L.pop()
  spots.keepIf(proc(spot: MiningStance): bool =
    let key = passageKey((spot.x, spot.y, spot.z))
    discard L.getfield(2, key.cstring)
    result = L.toBool(-1)
    L.pop())
  L.recordOreApproach(1, 3, 4, spots)
  0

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
  ## Re-rank the same observed stances from the actor's current feet.
  var positions = L.miningStances(1)
  positions.nearestMiningStances(L.feetAt(2))
  L.pushRecord(positions)
  1

proc luaMiningBlockHazard(L: PState): cint {.cdecl.} =
  let reason = L.readBreakObservation(1).breakHazard()
  if reason == "": L.pushnil()
  else: L.pushstring(reason)
  1

proc luaOrdinarySoilCut(L: PState): cint {.cdecl.} =
  L.pushbool(L.readBreakObservation(1).ordinarySoilCut(L.toString(2)))
  1

proc luaAccessFaceKind(L: PState): cint {.cdecl.} =
  ## Bind the actual observed access block for both actor types.
  let kind = if L.kind(1) == TTABLE:
      accessFaceKind(L.textField(1, "block"), L.boolField(1, "ore"))
    else: unseenAccess
  L.pushRecord(kind)
  1

proc observedAccessCut(L: PState, cut, seen: cint): AccessCutState =
  ## Classify only the observed state of the original plan's access face.
  let observed = if L.kind(seen) == TTABLE: L.textField(seen, "block") else: ""
  accessCutState(L.textField(cut, "block"), observed)

proc luaAccessCutState(L: PState): cint {.cdecl.} =
  ## Share actual face classification between prospecting and resource trips.
  L.pushRecord(L.observedAccessCut(1, 2))
  1

proc luaAccessCutIssue(L: PState): cint {.cdecl.} =
  ## Return the concrete observed reason why the cut cannot be committed yet.
  L.pushstring(accessCutIssue(L.observedAccessCut(1, 2)))
  1

proc retainedAccessCell(L: PState, index: cint): Option[TerrainCell] =
  ## Incomplete saved or observed coordinates cannot identify the physical face.
  if L.kind(index) != TTABLE: return
  let x = L.intField(index, "x")
  let y = L.intField(index, "y")
  let z = L.intField(index, "z")
  if x.isSome and y.isSome and z.isSome: some((x.get(), y.get(), z.get())) else: none(TerrainCell)

proc plannedAccessCell(L: PState, dig: cint): Option[TerrainCell] =
  ## Read the original current cell without advancing the retained staircase.
  let top = L.gettop()
  defer: L.settop(top)
  let index = L.intField(dig, "index").get(0)
  if index > 0 and L.getfield(dig, "cells") == TTABLE and L.geti(-1, index) == TTABLE:
    return L.retainedAccessCell(L.gettop())

proc luaAccessCutFitsPlan(L: PState): cint {.cdecl.} =
  ## Only resume a solid pending cut at the staircase's original current cell.
  discard L.getfield(1, "pending")
  let pending = L.retainedAccessCell(L.gettop())
  L.pushbool(pending.isSome and L.plannedAccessCell(1) == pending)
  1

proc currentStair(L: PState, search, dig: cint): bool =
  ## Check that observations still belong to the same retained staircase.
  result = L.getfield(search, "dig") == TTABLE and L.rawEqual(-1, dig) != 0
  L.pop()

proc luaPlanAccessFace(L: PState): cint {.cdecl.} =
  ## Freeze the next observation coordinate and cursor before a physical walk or inspection.
  if not L.currentStair(1, 2): return 0
  let cell = L.plannedAccessCell(2)
  if cell.isNone: return 0
  let (x, y, z) = cell.get()
  L.pushRecord(AccessPosition(x: x, y: y, z: z))
  L.pushinteger(L.intField(2, "index").get())
  2

proc accessFaceDecision(L: PState, dig, observed: cint): cint =
  ## Reconcile only observations of the exact pending face. A new face can be observed independently.
  let cell = L.plannedAccessCell(dig)
  if L.getfield(dig, "pending") == TNIL:
    L.pushstring("continue")
    return 1
  let pending = L.gettop()
  if cell.isNone or cell != L.retainedAccessCell(pending):
    L.pushnil()
    L.pushstring("the retained access cut no longer matches its planned cell")
    return 2
  let state = L.observedAccessCut(pending, observed)
  case state
  of accessCutIntact: L.pushstring("continue")
  of accessCutOpen: L.pushstring("reconcile")
  of accessCutChanged, accessCutUnobserved:
    L.pushnil()
    L.pushstring(accessCutIssue(state))
    return 2
  1

proc luaCheckAccessFace(L: PState): cint {.cdecl.} =
  ## Revalidate the face and cursor after yielding for the observation or tool preparation.
  let planned = L.retainedAccessCell(3)
  if planned.isNone or not L.currentStair(1, 2) or L.intField(2, "index") != some(L.toInt(4).int) or
      L.plannedAccessCell(2) != planned:
    L.pushnil()
    L.pushstring("the retained access face changed during observation")
    return 2
  if L.gettop() >= 6:
    discard L.getfield(2, "pending")
    if L.rawEqual(-1, 6) == 0:
      L.pushnil()
      L.pushstring("the retained access cut changed during observation")
      return 2
    L.pop()
  L.accessFaceDecision(2, 5)

proc accessOpeningResult(L: PState, issue: string; applied = false): cint =
  ## Tell the actor whether this call committed a cut and left drops to collect.
  L.pushstring(issue)
  L.pushbool(applied)
  2

proc luaApplyAccessOpening(L: PState): cint {.cdecl.} =
  ## Commit one physically confirmed access opening without touching the retained route.
  discard L.getfield(1, "pending")
  let pending = L.gettop()
  if L.kind(pending) != TTABLE: return L.accessOpeningResult("")
  if L.rawEqual(pending, 2) == 0:
    return L.accessOpeningResult("the retained access cut changed during observation")
  let issue = accessCutIssue(L.observedAccessCut(pending, 3))
  if issue != "": return L.accessOpeningResult(issue)
  if not L.confirmedMiningUse(pending, 4):
    return L.accessOpeningResult("the opened access face has no confirmed tool-use receipt")
  let (x, y, z) = L.cellAt(pending)
  let opening = AccessOpening(x: x, y: y, z: z, `block`: L.textField(pending, "block"))
  if L.getfield(1, "opened") != TTABLE:
    if L.toBool(-1): raise newException(LuaError, "invalid saved access openings")
    L.pop()
    L.createtable(1, 0)
  let next = L.rawLen(-1).int + 1
  L.pushRecord(opening)
  L.seti(-2, next)
  L.setfield(1, "opened")
  L.pushnil()
  L.setfield(1, "pending")
  L.accessOpeningResult("", true)

proc luaBeginProspectOpening(L: PState): cint {.cdecl.} =
  ## Record the first attempted face before the actor issues a swing.
  if L.getfield(1, "active") != TTABLE:
    if L.getfield(1, "attempted") != TTABLE:
      raise newException(LuaError, "invalid saved prospect attempts")
    let slot = L.rawLen(-1).int + 1
    L.pushstring(L.textField(2, "key"))
    L.seti(-2, slot)
    L.pushvalue(2)
    L.setfield(1, "active")
  L.pushinteger(1)
  L.setfield(1, "work")
  0

proc luaFinishProspectOpening(L: PState): cint {.cdecl.} =
  ## Credit an actually open face once, retaining the saved chronological key list.
  if L.observedAccessCut(2, 3) != accessCutOpen:
    L.pushbool(false)
    return 1

  let key = L.textField(2, "key")
  if L.getfield(1, "active") == TTABLE and L.textField(-1, "key") != key:
    L.pushbool(false)
    return 1
  L.pop()
  if L.getfield(1, "opened") != TTABLE:
    raise newException(LuaError, "invalid saved prospect openings")
  let count = L.rawLen(-1).int
  var recorded = false
  for row in 1..count:
    discard L.geti(-1, row)
    recorded = L.toString(-1) == key
    L.pop()
    if recorded: break
  if not recorded:
    L.pushstring(key)
    L.seti(-2, count + 1)
  L.pushnil()
  L.setfield(1, "active")
  L.pushinteger(1)
  L.setfield(1, "work")
  L.pushbool(true)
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

proc accessBesideStation(L: PState, stations: cint, support: AccessPosition): bool =
  ## Compare the candidate support with the actual retained field stations.
  if L.kind(stations) != TTABLE: return false
  let top = L.gettop()
  defer: L.settop(top)
  L.pushnil()
  while L.next(stations) != 0:
    if L.getfield(-1, "position") == TTABLE:
      let position = L.absIndex(-1)
      if support.besideAccessSupport(L.numberField(position, "x"), L.numberField(position, "z")):
        return true
    L.pop(2)

proc luaAccessBesideStation(L: PState): cint {.cdecl.} =
  ## Read the exact support position from the candidate table.
  let (x, y, z) = L.cellAt(1)
  L.pushbool(L.accessBesideStation(2, AccessPosition(x: x, y: y, z: z)))
  1

proc luaProspectStair(L: PState): cint {.cdecl.} =
  ## Resume the original stair or create one from actual grounded feet.
  discard L.getfield(1, "dig")
  if L.toBool(-1):
    L.pushbool(false)
    return 2
  L.pop()
  let point = L.observedRoutePoint(2)
  if point.isSome:
    let p = point.get()
    if groundedForProspecting(Feet(x: p.x, y: p.y, z: p.z), L.boolField(2, "onGround")):
      L.createtable(0, 3)
      L.pushinteger(0)
      L.setfield(-2, "steps")
      for field in ["opened", "attempted"]:
        L.createtable(0, 0)
        L.setfield(-2, field.cstring)
      L.pushvalue(-1)
      L.setfield(1, "dig")
      L.pushbool(true)
      return 2
  L.pushnil()
  L.pushbool(false)
  2

proc prospectSiteInDomain(L: PState, destination: Feet): bool =
  ## Compare the proposed stair with the original resource and reached mine domains.
  discard L.getfield(1, "origin")
  let origin = L.observedRoutePoint(-1)
  L.pop()
  if origin.isNone: return false
  let point = origin.get()
  if not resourceInside(destination, Feet(x: point.x, y: point.y, z: point.z),
      L.toNumber(4), L.toNumber(5)): return false
  discard L.getfield(2, "mineDomain")
  let retained = L.toBool(-1)
  let mine = L.observedRoutePoint(-1)
  L.pop()
  if not retained: return true
  if mine.isNone: return false
  let m = mine.get()
  let domain = PassageDomain(center: Feet(x: m.x, y: m.y, z: m.z),
    radius: L.numberField(6, "range"), depth: L.numberField(6, "depth"))
  domain.contains(destination)

proc luaProspectSite(L: PState): cint {.cdecl.} =
  ## Screen the existing candidate geometry before the actor inspects terrain.
  L.pushbool(false)
  discard L.getfield(3, "destination")
  let point = L.observedRoutePoint(-1)
  L.pop()
  if point.isNone: return 1
  let p = point.get()
  if not L.prospectSiteInDomain(Feet(x: p.x, y: p.y, z: p.z)): return 1
  if L.getfield(3, "support") != TTABLE:
    L.pop()
    return 1
  let (x, y, z) = L.cellAt(L.gettop())
  L.pop()
  if L.queryProtectedColumn(7, 8, x, z): return 1
  discard L.getfield(1, "stations")
  let coupled = L.accessBesideStation(L.gettop(), AccessPosition(x: x, y: y, z: z))
  L.pop()
  L.pushbool(not coupled)
  1

proc observedAccessClearance(L: PState, view: cint): AccessClearance =
  ## Use the host's actual face and hazard observations.
  L.readBreakObservation(view).accessClearance(L.kind(view) == TTABLE and L.boolField(view, "ore"))

proc luaAccessSupport(L: PState): cint {.cdecl.} =
  ## Require a dry and stable natural block beneath the planned stair.
  L.pushbool(L.observedAccessClearance(1) == accessNaturalBlock)
  1

proc luaAccessClearance(L: PState): cint {.cdecl.} =
  ## Screen body cells against the same retained support map used for return travel.
  let cell = L.cellAt(2)
  let clearance = L.observedAccessClearance(3)
  var reserved = false
  if L.getfield(1, "reservedBlocks") == TTABLE:
    discard L.getfield(-1, passageKey(cell).cstring)
    reserved = L.toBool(-1)
    L.pop()
  L.pop()
  let (x, y, z) = cell
  L.pushbool(not reserved and clearance != accessObstructed and
    (clearance == accessAir or not L.routeSupport(1, x, y, z)))
  1

proc luaRecordAccessCandidate(L: PState): cint {.cdecl.} =
  ## Update the existing save fields after each candidate's observation.
  if L.kind(3) == TTABLE:
    for field in ["cells", "destination", "heading"]:
      discard L.getfield(2, field.cstring)
      L.setfield(1, field.cstring)
    L.pushinteger(1)
    L.setfield(1, "index")
    L.pushvalue(3)
    L.setfield(1, "stand")
  else:
    if L.getfield(1, "attempted") != TTABLE:
      raise newException(LuaError, "invalid saved access attempts")
    L.pushbool(true)
    L.setfield(-2, L.textField(2, "key").cstring)
  0

proc luaAccessAction(L: PState): cint {.cdecl.} =
  ## Apply the observed open or exposed-ore outcome to the saved stair.
  let action = L.readBreakObservation(2).accessAction(L.boolField(2, "ore"), L.boolField(2, "visible"))
  case action
  of advanceOpenFace:
    L.pushinteger(L.intField(1, "index").get() + 1)
    L.setfield(1, "index")
  of handOffOre:
    discard L.getfield(1, "destination")
    let feet = L.feetAt(L.gettop())
    let key = routeKey((feet.x, feet.y, feet.z))
    if L.getfield(1, "attempted") != TTABLE:
      raise newException(LuaError, "invalid saved access attempts")
    L.pushbool(true)
    L.setfield(-2, key.cstring)
    L.pushnil()
    L.setfield(1, "cells")
  else: discard
  L.pushRecord(action)
  1

proc preparedAccessFace(L: PState, seen: cint): AccessAction =
  ## Classify the latest face after tool preparation, using the original hazard rules.
  if L.kind(seen) != TTABLE: return refuseUnsafeFace
  L.readBreakObservation(seen).accessAction(L.boolField(seen, "ore"), true)

proc luaPreparedAccessFace(L: PState): cint {.cdecl.} =
  ## Reclassify the cut after tool preparation. The physical swing rechecks aim.
  let action = L.preparedAccessFace(1)
  if action in {cutAccessStone, cutAccessSoil}: L.pushRecord(action)
  else: L.pushnil()
  1

proc accessStageIssue(L: PState, issue: string): cint =
  ## Return an unsuccessful staging result with its concrete reason.
  L.pushnil()
  L.pushstring(issue)
  2

proc luaStageProspectCut(L: PState): cint {.cdecl.} =
  ## Bind the exact retained access face and its selected ordinary tool before issuing input.
  discard L.getfield(1, "dig")
  if L.kind(-1) != TTABLE or L.rawEqual(-1, 2) == 0 or L.kind(3) != TTABLE or
      L.plannedAccessCell(2) != some(L.cellAt(3)):
    return L.accessStageIssue("the retained access cut no longer matches its planned cell")
  L.pop()
  if L.preparedAccessFace(4) notin {cutAccessStone, cutAccessSoil}:
    return L.accessStageIssue("the access face changed during preparation")
  discard L.getfield(2, "pending")
  if L.toBool(-1):
    if L.kind(-1) != TTABLE or L.cellAt(L.gettop()) != L.cellAt(3):
      return L.accessStageIssue("the retained access cut no longer matches its planned cell")
    if L.observedAccessCut(L.gettop(), 4) != accessCutIntact:
      return L.accessStageIssue("the access face changed during preparation")
  else:
    L.pop()
    let (x, y, z) = L.cellAt(3)
    L.pushRecord(AccessOpening(x: x, y: y, z: z, `block`: L.textField(4, "block")))
  let cut = L.gettop()
  let bound = L.recordSelectedMiningUse(cut, 6, 7, L.toInt(5).int)
  if not bound.ok: return L.accessStageIssue("the selected mining tool could not be confirmed")
  L.pushvalue(cut)
  L.setfield(2, "pending")
  1

proc reachedAccessStep(L: PState, dig, actor: cint): bool =
  ## Recognize a physically reached, settled step before choosing another cut.
  if L.kind(dig) != TTABLE or L.intField(dig, "steps").get(0) <= 0: return false
  let cells = L.getfield(dig, "cells")
  let pending = L.getfield(dig, "pending")
  let destination = L.getfield(dig, "destination")
  result = cells == TNIL and pending == TNIL and destination == TTABLE and
    groundedResourcePoint(L.feetAt(actor), L.feetAt(-1), L.boolField(actor, "onGround"), 0.3)
  L.pop(3)

proc luaReachedAccessStep(L: PState): cint {.cdecl.} =
  ## Expose the same grounded access observation to the actor adapters.
  L.pushbool(L.reachedAccessStep(1, 2))
  1

proc accessProgress(L: PState, dig: cint): AccessPlanProgress =
  ## Observe pending work and even sparsely recorded openings in the existing stair.
  if L.kind(dig) != TTABLE: return
  let top = L.gettop()
  defer: L.settop(top)
  discard L.getfield(dig, "cells")
  result.planned = L.toBool(-1)
  L.pop()
  discard L.getfield(dig, "pending")
  result.pending = L.toBool(-1)
  L.pop()
  result.steps = L.intField(dig, "steps").get(0)
  if L.getfield(dig, "opened") == TTABLE:
    let opened = L.gettop()
    L.pushnil()
    result.opened = L.next(opened) != 0

proc luaBeginResourceAccessSurvey(L: PState): cint {.cdecl.} =
  ## Keep the original domain and choose whether to resume access or check an open passage.
  discard L.getfield(2, "mineOrigin")
  L.setfield(1, "mineDomain")
  discard L.getfield(1, "dig")
  let dig = L.gettop()
  let canProspect = L.textField(2, "item") != "cobblestone"
  let retained = canProspect and L.accessProgress(dig).hasAccessWork()
  L.pushbool(canProspect)
  L.pushbool(retained)
  L.pushbool(retained and L.reachedAccessStep(dig, 3))
  3

proc luaRetireUnissuedAccess(L: PState): cint {.cdecl.} =
  ## Record a refused unissued plan without dropping any evidence of physical work.
  var action = accessRefusalUnchanged
  if L.getfield(1, "dig") == TTABLE:
    let dig = L.gettop()
    discard L.getfield(dig, "destination")
    let point = L.observedRoutePoint(-1)
    L.pop()
    action = L.accessProgress(dig).accessRefusal(point.isSome)
    if action == accessRefusalRelease:
      let p = point.get()
      let key = refusedAccessKey(Feet(x: p.x, y: p.y, z: p.z))
      if L.getfield(dig, "attempted") != TTABLE:
        L.pop()
        L.createtable(0, 1)
        L.pushvalue(-1)
        L.setfield(dig, "attempted")
      L.pushbool(true)
      L.setfield(-2, key.cstring)
      L.pop()
      for field in ["cells", "index", "destination", "stand"]:
        L.pushnil()
        L.setfield(dig, field.cstring)
  L.pushRecord(action)
  1

proc archiveAccess(L: PState, search, dig: cint) =
  ## Move the same saved staircase to chronological history without changing its observations.
  if L.getfield(search, "access") != TTABLE:
    if L.toBool(-1): raise newException(LuaError, "invalid saved access history")
    L.pop()
    L.createtable(1, 0)
  let row = L.rawLen(-1).int + 1
  L.pushvalue(dig)
  L.seti(-2, row)
  L.setfield(search, "access")
  L.pushnil()
  L.setfield(search, "dig")

proc luaArchiveAccess(L: PState): cint {.cdecl.} =
  ## Retain the previous staircase after an observed passage leg succeeds.
  if L.getfield(1, "dig") == TTABLE: L.archiveAccess(1, L.gettop())
  0

proc retainedAccessLanding(L: PState, search, dig: cint): Option[AccessLanding] =
  ## Require the original active stair with all planned faces observed and no cut outstanding.
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(search, "dig") != TTABLE or L.rawEqual(-1, dig) == 0 or
      L.getfield(dig, "pending") != TNIL or L.getfield(dig, "cells") != TTABLE: return
  let index = L.intField(dig, "index")
  if index.isNone or index.get() <= L.rawLen(-1).int: return
  discard L.getfield(dig, "destination")
  let point = L.observedRoutePoint(-1)
  if point.isSome:
    let p = point.get()
    result = accessLanding(Feet(x: p.x, y: p.y, z: p.z))

proc sameAccessLanding(L: PState, landing: AccessLanding, expected: cint): bool =
  ## Compare with the exact landing captured before the yielding survey and walk.
  let point = L.observedRoutePoint(expected)
  point.isSome and point.get() == (landing.target.x, landing.target.y, landing.target.z)

proc luaPlanAccessLanding(L: PState): cint {.cdecl.} =
  ## Return a frozen stance and its bounded survey to the actor's observation adapter.
  let retained = L.retainedAccessLanding(1, 2)
  if retained.isNone: return 0
  let landing = retained.get()
  let (low, high) = (landing.window.low, landing.window.high)
  L.pushRecord(landing.target)
  L.pushRecord(@[low.x, low.y, low.z, high.x, high.y, high.z])
  L.pushnumber(AccessLandingRadius)
  3

proc luaAccessLandingSupported(L: PState): cint {.cdecl.} =
  ## Check the completed survey only for the same still-pending landing.
  let retained = L.retainedAccessLanding(1, 2)
  L.pushbool(retained.isSome and L.sameAccessLanding(retained.get(), 3) and
    L.kind(4) == TTABLE and L.kind(5) == TTABLE and
    retained.get().supportedAccessLanding(L.readBox(4, 5)))
  1

proc luaFinishAccessStep(L: PState): cint {.cdecl.} =
  ## Advance the original stair only after an observed grounded arrival at its exact landing.
  const StaircaseSteps = 3
  let retained = L.retainedAccessLanding(1, 2)
  let point = L.observedRoutePoint(3)
  if retained.isNone or point.isNone or (L.gettop() >= 4 and not L.sameAccessLanding(retained.get(), 4)):
    L.pushbool(false)
    return 1
  let p = point.get()
  if not retained.get().reachedAccessLanding(Feet(x: p.x, y: p.y, z: p.z), L.boolField(3, "grounded")):
    L.pushbool(false)
    return 1
  let steps = L.intField(2, "steps").get(0) + 1
  var visits: cint
  if steps >= StaircaseSteps:
    if L.getfield(1, "access") != TTABLE and L.toBool(-1):
      raise newException(LuaError, "invalid saved access history")
    L.pop()
    if L.getfield(1, "visited") != TTABLE:
      raise newException(LuaError, "invalid saved access visits")
    visits = L.gettop()
  L.pushinteger(steps)
  L.setfield(2, "steps")
  L.pushnil()
  L.setfield(2, "cells")
  if steps >= StaircaseSteps:
    let visit = L.rawLen(visits).int + 1
    L.pushvalue(3)
    L.seti(visits, visit)
    L.pushinteger(L.intField(1, "workHops").get(0) + 1)
    L.setfield(1, "workHops")
    L.archiveAccess(1, 2)
  L.pushbool(true)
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
  L.registerMineralObservations()
  L.register("nativeVisibleAccessSurvey", luaVisibleAccessSurvey)
  L.register("nativeVisibleAccessInBounds", luaVisibleAccessInBounds)
  L.register("nativeVisibleAccessLive", luaVisibleAccessLive)
  L.register("nativeMiningApproaches", luaMiningApproaches)
  L.register("nativeObservedOreFaces", luaObservedOreFaces)
  L.register("nativeSurveyOreApproach", luaSurveyOreApproach)
  L.register("nativeKeepConnectedOreApproach", luaKeepConnectedOreApproach)
  L.register("nativePickupApproaches", luaPickupApproaches)
  L.register("nativeNearestMiningStances", luaNearestMiningStances)
  L.register("nativeMiningBlockHazard", luaMiningBlockHazard)
  L.register("nativeOrdinarySoilCut", luaOrdinarySoilCut)
  L.register("nativeAccessFaceKind", luaAccessFaceKind)
  L.register("nativeAccessCutState", luaAccessCutState)
  L.register("nativeAccessCutIssue", luaAccessCutIssue)
  L.register("nativeAccessCutFitsPlan", luaAccessCutFitsPlan)
  L.register("nativePlanAccessFace", luaPlanAccessFace)
  L.register("nativeCheckAccessFace", luaCheckAccessFace)
  L.register("nativeApplyAccessOpening", luaApplyAccessOpening)
  L.register("nativeBeginProspectOpening", luaBeginProspectOpening)
  L.register("nativeFinishProspectOpening", luaFinishProspectOpening)
  L.register("nativeProspectCandidates", luaProspectCandidates)
  L.register("nativeAccessBesideStation", luaAccessBesideStation)
  L.register("nativeProspectStair", luaProspectStair)
  L.register("nativeProspectSite", luaProspectSite)
  L.register("nativeAccessSupport", luaAccessSupport)
  L.register("nativeAccessClearance", luaAccessClearance)
  L.register("nativeRecordAccessCandidate", luaRecordAccessCandidate)
  L.register("nativeAccessAction", luaAccessAction)
  L.register("nativePreparedAccessFace", luaPreparedAccessFace)
  L.register("nativeStageProspectCut", luaStageProspectCut)
  L.register("nativeReachedAccessStep", luaReachedAccessStep)
  L.register("nativeBeginResourceAccessSurvey", luaBeginResourceAccessSurvey)
  L.register("nativeRetireUnissuedAccess", luaRetireUnissuedAccess)
  L.register("nativeArchiveAccess", luaArchiveAccess)
  L.register("nativePlanAccessLanding", luaPlanAccessLanding)
  L.register("nativeAccessLandingSupported", luaAccessLandingSupported)
  L.register("nativeFinishAccessStep", luaFinishAccessStep)
  L.registerMiningKinds()
