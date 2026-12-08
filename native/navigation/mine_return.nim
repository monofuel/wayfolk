## Reconcile a retained mine exit with actual connected standing space.

import
  std/[math, options, sets],
  ../structure_skills/building,
  ../terrain_skills,
  ./[passage_search, recorded_routes, resource_search]

type
  MineSurvey* = object
    visited*: seq[TerrainCell]
    center*: Option[TerrainCell]
    indices*: Option[seq[int]]
    schema*, hops*: Option[int]

  MineSurveyRoute* = object
    indices*: seq[int]
    points*: seq[Feet]

  MineBacktrack* = object
    `from`*, parent*: int
    countWork*: Option[bool]

  MineBacktrackOutcome* = enum
    mineJunctionChanged, mineParentBlocked, mineParentReached

  MineFrontierAttempt* = object
    x*, y*, z*, tries*: int

  MineFrontierOutcome* = enum
    mineFrontierStale, mineFrontierPlanned, mineFrontierSpent, mineFrontierFailed, mineFrontierReached

  MineApproachPlan* = enum
    mineApproachReady, mineApproachUnavailable, mineApproachJunctionChanged, mineApproachExitOwned, mineApproachWalk

  MineApproachOutcome* = enum
    mineApproachChanged, mineApproachExitChanged, mineApproachBlocked, mineApproachReached

  MineApproachLeg* = object
    request*, leg*: int
    point*: Feet
    indices*: seq[int]
    backtrack*: Option[MineBacktrack]
    returned*: bool

  MineExitIdentity* = tuple[request, at: int]

  RecordedMineExit* = object
    schema*, request*, at*: int
    dimension*: string
    entrance*: Feet
    points*: seq[Feet]
    next*: int

  MineExitOutcome* = enum
    mineExitChanged, mineExitBlocked, mineExitReached

  LegacyMineAnchor* = object
    request*: int
    status*, dimension*: string
    returned*: bool
    entrance*: Feet

  LegacyMineExit* = object
    schema*, request*, at*: int
    dimension*: string
    entrance*: Feet
    legacy*: bool
    steps*: int
    blocked*: seq[Feet]
    pending*: Option[Feet]

  MineAscentPlan* = enum
    mineAscentUnknown, mineAscentObserve, mineAscentResume, mineAscentFinish

const
  MineParentRadius* = 0.8
  MineParentHeight* = 0.6
  MineFrontierRadius = 1.3
  MineFrontierHeight = 1.2

proc mineSurveyRoute*(entrance: Feet, survey: MineSurvey, historyLimit: int): Option[MineSurveyRoute] =
  ## Coverage includes abandoned branches. Only the active reached prefix leads home.
  let cells = survey.visited
  if cells.len == 0 or cells[0] != (floor(entrance.x).int, floor(entrance.y + 0.5).int,
      floor(entrance.z).int):
    return
  var route: MineSurveyRoute
  if survey.indices.isSome:
    if survey.schema != some(1): return
    route.indices = survey.indices.get()
  else:
    # Old linear surveys can be restored only when all reached legs are present.
    if survey.schema.isSome or survey.hops.get(0) != cells.high: return
    for index, cell in cells:
      if index > 0 and abs(cell.y - cells[index - 1].y) > 12: return
      route.indices.add index + 1
  if route.indices.len notin 1 .. historyLimit or route.indices[0] != 1: return
  var
    seen: HashSet[int]
    previous: TerrainCell
  for index in route.indices:
    if index notin 1 .. cells.len or index in seen: return
    seen.incl index
    previous = cells[index - 1]
    if index == 1:
      route.points.add entrance
    else:
      route.points.add Feet(x: previous.x.float + 0.5, y: previous.y.float, z: previous.z.float + 0.5)
  if survey.center.get(previous) != previous or survey.center.isNone and cells.len > 1: return
  some(route)

proc planMineBacktrack*(route: MineSurveyRoute, countWork: Option[bool],
    spent, limit: int): Option[MineBacktrack] =
  ## Choose the preceding reached junction inside the original work allowance.
  if route.indices.len < 2 or (countWork.get(false) and spent >= limit): return
  some(MineBacktrack(`from`: route.indices[^1], parent: route.indices[^2], countWork: countWork))

proc mineBacktrackTarget*(route: MineSurveyRoute, pending: MineBacktrack): Option[Feet] =
  ## Match the two saved indices to the current reached prefix.
  if route.indices.len >= 2 and route.indices[^1] == pending.`from` and route.indices[^2] == pending.parent:
    some(route.points[^2])
  else:
    none(Feet)

proc mineBacktrackOutcome*(route: MineSurveyRoute, pending: MineBacktrack,
    target: Feet, actual: Option[Feet], grounded, moved: bool): MineBacktrackOutcome =
  ## Allow a route pop only for the same observed parent and real grounded arrival.
  if route.mineBacktrackTarget(pending) != some(target): return mineJunctionChanged
  if not moved or actual.isNone or
      not groundedResourcePoint(actual.get(), target, grounded, MineParentRadius, MineParentHeight):
    return mineParentBlocked
  mineParentReached

proc cell*(attempt: MineFrontierAttempt): TerrainCell =
  ## Recover the coordinate of the existing saved attempt.
  (attempt.x, attempt.y, attempt.z)

proc nextMineFrontierAttempt*(target: TerrainCell, previous: Option[MineFrontierAttempt]): MineFrontierAttempt =
  ## A different observed frontier starts its own attempt count.
  let tries = if previous.isSome and previous.get().cell == target: previous.get().tries + 1 else: 1
  MineFrontierAttempt(x: target.x, y: target.y, z: target.z, tries: tries)

proc reachedMineFrontier*(attempt: MineFrontierAttempt, actual: Feet, grounded, moved: bool): bool =
  ## Confirm the same physical position within the existing frontier tolerances.
  let target = Feet(x: attempt.x.float + 0.5, y: attempt.y.float, z: attempt.z.float + 0.5)
  moved and groundedResourcePoint(actual, target, grounded, MineFrontierRadius, MineFrontierHeight)

proc mineApproachLimit*(route: MineSurveyRoute, backtrack: Option[MineBacktrack]): int =
  ## Use the parent prefix while a saved leaf still has a pending backtrack.
  if backtrack.isNone: return route.indices.len
  if route.mineBacktrackTarget(backtrack.get()).isSome: return route.indices.len - 1

proc planMineApproach*(route: MineSurveyRoute, backtrack: Option[MineBacktrack],
    actual: Option[Feet], grounded, exitOwned, returned: bool, cursor: int,
    surveyRadius, surveyDepth: float): tuple[plan: MineApproachPlan, first, last: int] =
  ## Skip the walk when the actor can already work, or start at its saved prefix.
  let last = route.mineApproachLimit(backtrack)
  if last == 0: return (mineApproachJunctionChanged, 0, 0)
  if actual.isSome:
    let feet = actual.get()
    # The departing leaf can take its parent leg directly. An actor coming
    # from outside this branch instead needs the reached prefix.
    if backtrack.isSome and groundedResourcePoint(feet, route.points[^1], grounded, MineParentRadius, MineParentHeight):
      return (mineApproachReady, 0, 0)
    if groundedResourcePoint(feet, route.points[last - 1], true, surveyRadius, surveyDepth):
      return (mineApproachReady, 0, 0)
  if not exitOwned: return (mineApproachExitOwned, 0, 0)
  let first = if returned: 1 else: clamp(cursor, 1, last)
  (mineApproachWalk, first, last)

proc reachedMineApproach*(actual: Option[Feet], target: Feet, grounded, moved: bool): bool =
  ## Advance the cursor only for an observed grounded arrival on this leg.
  moved and actual.isSome and groundedResourcePoint(actual.get(), target, grounded, MineParentRadius, MineParentHeight)

proc captureMineExit*(id: MineExitIdentity, route: MineSurveyRoute, dimension: string,
    reached: Option[int]): Option[RecordedMineExit] =
  ## Store the active reached prefix and the last reached index in the existing save format.
  let cursor = reached.get(route.points.len)
  if cursor notin 1 .. route.points.len: return
  some(RecordedMineExit(schema: 1, request: id.request, at: id.at, dimension: dimension,
    entrance: route.points[0], points: route.points, next: cursor))

proc mineExitWaypoint*(route: RecordedMineExit): Option[Feet] =
  ## Select the pending reverse leg by its saved cursor, without crediting movement.
  if route.next in 1 .. route.points.len: some(route.points[route.next - 1])
  else: none(Feet)

proc settleMineExitLeg*(expected: RecordedMineExit, current: var RecordedMineExit,
    actual: Option[Feet], grounded, moved: bool): MineExitOutcome =
  ## Reconcile the same saved exit, waypoint and real grounded arrival exactly once.
  if current != expected: return mineExitChanged
  let target = current.mineExitWaypoint()
  if target.isNone: return mineExitChanged
  if not reachedMineApproach(actual, target.get(), grounded, moved): return mineExitBlocked
  dec current.next
  mineExitReached

proc legacyMineExit*(anchors: openArray[LegacyMineAnchor], current: Feet,
    at: int, depth, radius: float): Option[LegacyMineExit] =
  ## Recover the latest qualifying accepted Overworld entrance without reopening its job.
  for anchor in anchors:
    if anchor.status notin ["blocked", "done"] or anchor.returned or anchor.dimension != "minecraft:overworld":
      continue
    let (dx, dz) = (current.x - anchor.entrance.x, current.z - anchor.entrance.z)
    if current.y >= anchor.entrance.y - depth or dx * dx + dz * dz > radius * radius: continue
    if result.isNone or anchor.request > result.get().request:
      result = some(LegacyMineExit(schema: 1, request: anchor.request, at: at,
        dimension: anchor.dimension, entrance: anchor.entrance, legacy: true))

proc planLegacyMineAscent*(route: LegacyMineExit, current: Option[Feet],
    limit: int): tuple[plan: MineAscentPlan, target: Option[Feet]] =
  ## Resume a real pending waypoint or offer the entrance only within the native vertical span.
  if route.steps < limit and route.pending.isSome: return (mineAscentResume, route.pending)
  if current.isNone: return (mineAscentUnknown, none(Feet))
  let direct = if abs(route.entrance.y - current.get().y) <= RecordedLocalSpan: some(route.entrance) else: none(Feet)
  if route.steps >= limit: (mineAscentFinish, direct)
  else: (mineAscentObserve, direct)

proc stageLegacyMineAscent*(expected: LegacyMineExit, current: var LegacyMineExit,
    waypoint: Feet, limit: int): bool =
  ## Keep the existing waypoint across interruption and refuse to replace a newer route.
  if current != expected or current.steps >= limit or current.pending.isSome and current.pending != some(waypoint):
    return false
  current.pending = some(waypoint)
  true

proc settleLegacyMineAscent*(expected: LegacyMineExit, current: var LegacyMineExit,
    actual: Option[Feet], grounded, moved: bool): MineExitOutcome =
  ## Record a refusal without spending a step, or count one exact grounded arrival.
  if current != expected or current.pending.isNone: return mineExitChanged
  let point = current.pending.get()
  current.pending = none(Feet)
  if not reachedMineApproach(actual, point, grounded, moved):
    current.blocked.add point
    return mineExitBlocked
  inc current.steps
  mineExitReached

proc distance(a, b: Feet): float =
  ## Use the actual block height when comparing routes out of a shaft.
  let (x, y, z) = (a.x - b.x, a.y - b.y, a.z - b.z)
  sqrt(x * x + y * y + z * z)

proc ascendingMineReturn*(passages: openArray[PassageCell], current, entrance: Feet,
    refused: openArray[Feet]): Option[Feet] =
  ## Select the closest connected uphill cell without reusing a refused leg.
  let limit = current.distance(entrance) - 0.5
  var best: tuple[distance: float, steps: int, key: string]
  for passage in passages:
    if passage.cell.y.float <= current.y + 0.5: continue
    let point = Feet(x: passage.cell.x.float + 0.5, y: passage.cell.y.float, z: passage.cell.z.float + 0.5)
    let score = point.distance(entrance)
    if score >= limit: continue
    var blocked = false
    for previous in refused:
      if point.distance(previous) < 1:
        blocked = true
        break
    if blocked: continue
    let rank = (score, passage.steps, passage.key)
    if result.isNone or rank < best:
      best = rank
      result = some(point)

proc mineReturnBaseFloor*(current: Feet, grounded: bool, footprint: Footprint,
    floorY: int): Option[TerrainCell] =
  ## Request the actual support only when the actor stands inside the retained base on its floor.
  let
    x = floor(current.x).int
    z = floor(current.z).int
  if grounded and footprint.inside(x, z) and abs(current.y - (floorY + 1).float) <= 0.6:
    some((x, floorY, z))
  else:
    none(TerrainCell)
