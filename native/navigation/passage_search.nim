## Reach and rank standing cells from an observed Minecraft volume.

import
  std/[algorithm, math, options, sets, tables],
  ../terrain_skills

type
  FloorStep* = object
    x*, z*: int

  PassageCell* = object
    cell*: TerrainCell
    steps*: int
    key*: string

  PassageDomain* = object
    center*: Feet
    radius*, depth*: float

  PassageFrontier* = object
    reached*: PassageCell
    lower*, score*: float

const Directions = [(1, 0), (-1, 0), (0, 1), (0, -1)]

proc shortestFloorPath*(start, target: FloorStep,
    open: proc(step: FloorStep): bool): Option[seq[FloorStep]] =
  ## Trace the shortest supported level route. An empty path means already at the target.
  if not open(target): return
  var
    previous: Table[FloorStep, FloorStep]
    queue = @[start]
    head = 0
  previous[start] = start
  while head < queue.len:
    var current = queue[head]
    inc head
    if current == target:
      var path: seq[FloorStep]
      while current != start:
        path.add current
        current = previous[current]
      path.reverse()
      return some(path)
    for (dx, dz) in Directions:
      let next = FloorStep(x: current.x + dx, z: current.z + dz)
      if next in previous or not open(next): continue
      previous[next] = current
      queue.add next

proc passageKey*(cell: TerrainCell): string =
  ## Keep the existing coordinate-key format used by the game adapter.
  $cell.x & "," & $cell.y & "," & $cell.z

proc contains*(domain: PassageDomain, point: Feet): bool =
  ## Keep candidate positions within the original horizontal and vertical ranges.
  let dx = point.x - domain.center.x
  let dz = point.z - domain.center.z
  dx * dx + dz * dz <= domain.radius * domain.radius and
    abs(point.y - floor(domain.center.y + 0.5)) <= domain.depth

proc passageSeeds*(bounds: ObservedBox, feet: Feet, blockAt: auto): seq[PassageCell] =
  ## Start at the actor's supported cell or a directly adjacent support.
  let start: TerrainCell = (floor(feet.x).int, floor(feet.y + 0.5).int, floor(feet.z).int)
  if observedStanding(bounds, start, blockAt): return @[PassageCell(cell: start)]
  for dy in [0, -1, 1]:
    for dx in -1..1:
      for dz in -1..1:
        let cell: TerrainCell = (start.x + dx, start.y + dy, start.z + dz)
        if observedStanding(bounds, cell, blockAt): result.add PassageCell(cell: cell, steps: 1)

proc passageNeighbors*(bounds: ObservedBox, reached: PassageCell, blockAt: auto): seq[PassageCell] =
  ## The same safe level, ascent and descent rules apply to both actors.
  let (x, y, z) = reached.cell
  proc clearAt(cell: TerrainCell): bool =
    cell.x in bounds.low.x..bounds.high.x and cell.y in bounds.low.y..bounds.high.y and
      cell.z in bounds.low.z..bounds.high.z and blockAt(cell).clearBody()
  for (dx, dz) in Directions:
    let
      next: TerrainCell = (x + dx, y, z + dz)
      above: TerrainCell = (next.x, y + 1, next.z)
      below: TerrainCell = (next.x, y - 1, next.z)
      steps = reached.steps + 1
    if observedStanding(bounds, next, blockAt): result.add PassageCell(cell: next, steps: steps)
    elif observedStanding(bounds, above, blockAt) and clearAt((x, y + 2, z)):
      result.add PassageCell(cell: above, steps: steps)
    elif observedStanding(bounds, below, blockAt) and clearAt(above):
      result.add PassageCell(cell: below, steps: steps)

proc withinPassages*(domain: Option[PassageDomain], cell: TerrainCell): bool =
  ## Filter both initial and subsequent cells against the same retained domain.
  domain.isNone or domain.get().contains(Feet(x: cell.x.float + 0.5, y: cell.y.float, z: cell.z.float + 0.5))

proc reachablePassages*(survey: ObservedBox, feet: Feet,
    domain: Option[PassageDomain]): seq[PassageCell] =
  ## Map actual dry supported standing cells connected by ordinary walking.
  var seen: HashSet[TerrainCell]
  var head = 0
  proc blockAt(cell: TerrainCell): string = survey.blocks.getOrDefault(cell)
  template add(passage: PassageCell) =
    if passage.cell notin seen and domain.withinPassages(passage.cell):
      seen.incl passage.cell
      result.add passage
  for passage in passageSeeds(survey, feet, blockAt): add(passage)
  while head < result.len:
    let reached = result[head]
    inc head
    for passage in passageNeighbors(survey, reached, blockAt): add(passage)

proc distance(cell: TerrainCell, other: Feet): float =
  ## Compare against the real position, including fractional prior arrivals.
  let (dx, dy, dz) = (cell.x.float - other.x, cell.y.float - other.y, cell.z.float - other.z)
  sqrt(dx * dx + dy * dy + dz * dz)

proc passageFrontiers*(bounds: ObservedBox, reached: openArray[PassageCell],
    visited, refused: openArray[Feet], domain: PassageDomain, spacing: float,
    walkOnly: bool): seq[PassageFrontier] =
  ## Rank passage edges by newly observed depth, spacing and actual route cost.
  let originX = floor(domain.center.x)
  let originY = floor(domain.center.y + 0.5)
  let originZ = floor(domain.center.z)
  var lowest = originY
  for prior in visited: lowest = min(lowest, prior.y)
  for entry in reached:
    let cell = entry.cell
    let (x, y, z) = cell
    let edge = x <= bounds.low.x + 1 or x >= bounds.high.x - 1 or
      z <= bounds.low.z + 1 or z >= bounds.high.z - 1 or
      y - 1 <= bounds.low.y + 1 or y + 1 >= bounds.high.y - 1
    let (dx, dz) = (x.float - originX, z.float - originZ)
    if not edge or sqrt(dx * dx + dz * dz) > domain.radius or abs(y.float - originY) > domain.depth:
      continue
    var nearest = Inf
    var reachedLower = false
    for prior in visited:
      let gap = distance(cell, prior)
      nearest = min(nearest, gap)
      if walkOnly and prior.y <= y.float and gap < spacing: reachedLower = true
    var lower = max(0.0, lowest - y.float)
    if walkOnly and not reachedLower: lower = max(lower, originY - y.float)
    var rejected = nearest < spacing and lower == 0
    for prior in refused:
      if distance(cell, prior) <= 2.0: rejected = true
    if not rejected:
      let score = min(nearest, 32.0) + 0.5 * max(0.0, originY - y.float)
      result.add PassageFrontier(reached: entry, lower: lower, score: score)
  result.sort(proc(a, b: PassageFrontier): int =
    result = cmp(b.lower, a.lower)
    if result == 0: result = cmp(b.score, a.score)
    if result == 0: result = cmp(a.reached.steps, b.reached.steps)
    if result == 0: result = cmp(a.reached.key, b.reached.key))
