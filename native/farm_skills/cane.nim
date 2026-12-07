## Choose actual observed cane root sites and reachable placement stances.

import
  std/[algorithm, options, sets, tables],
  ../terrain_skills,
  ../structure_skills/[building, survey]

type
  CaneCell* = object
    x*, y*, z*: int

  CaneObservation* = object
    cell*: CaneCell
    supported*, protected*: bool

  CaneStand* = object
    x*, z*: float64

  CaneColumnRead* = object
    root*: CaneCell
    blocks*: array[3, string]

  CaneHarvestSurvey* = object
    roots*, upper*: int
    cells*: seq[CaneCell]

  CaneProgress* = enum rootMissing, rootPresent, rootPlaced, rootChanged

  CaneShore* = object
    water*: CaneCell
    roots*: seq[CaneCell]

  CaneShoreProbe* = object
    `block`*: string
    radius*: int

  CaneShorePage* = object
    shores*: seq[CaneShore]
    after*: Option[string]
    done*, complete*: bool

  CanePlantPlan* = object
    cells*: seq[CaneCell]
    water*: Option[CaneCell]
    state*: string
    exactRoots*: bool

  CanePlannedCount* = object
    count*: int
    issue*: string

  CaneRootRead* = object
    observed*: string
    planted*: bool
    before*: int

  CaneSupplyRead* = object
    confirmed*: seq[int]
    missing*: int
    changed*: bool

  CaneYield* = object
    beforeHave*, expected*, stored*, unrecovered*: int
    ordinaryFloor*: Option[int]

  CaneBalance* = object
    remaining*, required*, missing*: int

proc caneProgress*(observed: string, exact, placed: bool, before, ordinary: int): CaneProgress =
  ## A new root earns credit only alongside its exact ordinary inventory debit.
  if observed != "sugar_cane":
    return if placed: rootChanged else: rootMissing
  if placed or not exact: return rootPresent
  if before > 0 and ordinary == before - 1: return rootPlaced
  rootChanged

proc caneRootBlocker*(blockName: string, supported, road: bool): string =
  ## Explain the Minecraft observation that prevents this same root from being planted.
  if blockName == "":
    return "cannot inspect the selected cane root"
  if road:
    return "the selected crop cell is now occupied by a road"
  if not supported or not blockName.replaceableSite:
    return "the selected crop cell no longer supports sugar cane"

proc caneSupplyBlocker*(ordinary: Option[int], held, reserved, currentReserve: int): string =
  ## Keep the action within the verified ordinary stack and its current commitments.
  if ordinary.isNone:
    return "ordinary carried cane is unavailable"
  if currentReserve > reserved:
    return "the amount of cane committed to other work changed before planting"
  if ordinary.get() <= held:
    return "need an ordinary sugar cane to plant"

proc caneNeighbors*(root: CaneCell): array[4, CaneCell] =
  ## Sugar cane uses the horizontally adjacent blocks at its root level.
  for index, (dx, dz) in [(1, 0), (0, 1), (0, -1), (-1, 0)]:
    result[index] = CaneCell(x: root.x + dx, y: root.y, z: root.z + dz)

proc caneShoreProbes*(): seq[CaneShoreProbe] =
  ## Discover suitable shore material from the actual loaded area, nearest observations first.
  @[CaneShoreProbe(`block`: "water", radius: 0), CaneShoreProbe(`block`: "frosted_ice", radius: 0)]

proc caneShoreBlocker*(observed, complete: bool): string =
  ## Distinguish an unavailable observation from a shore whose surveyed roots were insufficient.
  if not observed: return "cannot survey loaded water or frosted ice"
  if not complete: return "I couldn't find enough room along the water I could check"
  "cannot find enough plantable root cells beside observed water"

proc caneShores(water: openArray[CaneCell]): seq[CaneShore] =
  ## Survey each possible root once, retaining the actual observed adjacent water or ice.
  var seen: HashSet[CaneCell]
  for edge in water:
    var shore = CaneShore(water: edge)
    for cell in caneNeighbors(CaneCell(x: edge.x, y: edge.y + 1, z: edge.z)):
      if cell in seen: continue
      seen.incl cell
      shore.roots.add cell
    if shore.roots.len > 0: result.add shore

proc caneShoreKey*(cell: CaneCell): string =
  ## Address the same block as the rotating loaded-block query.
  $cell.x & "," & $cell.y & "," & $cell.z

proc caneShorePage*(blocks: openArray[CaneCell], seen: var HashSet[CaneCell],
    covered, truncated: bool): CaneShorePage =
  ## Stop on an actual wrapped coordinate while preserving the host's coverage.
  result.complete = covered
  result.done = not truncated or blocks.len == 0
  var fresh: seq[CaneCell]
  for cell in blocks:
    if seen.containsOrIncl(cell):
      result.done = true
      break
    fresh.add cell
    result.after = some(cell.caneShoreKey())
  result.shores = caneShores(fresh)

proc caneSupplyRead*(observations: openArray[CaneRootRead]; exact: bool; ordinary: int): CaneSupplyRead =
  ## Reconcile completed roots in their saved order before requesting more inventory.
  for index, root in observations:
    case caneProgress(root.observed, exact, root.planted, root.before, ordinary)
    of rootChanged:
      result.changed = true
      return
    of rootMissing: inc result.missing
    of rootPlaced: result.confirmed.add index + 1
    of rootPresent: discard

proc canePlantingCount*(requested: Option[int]; planned, shortage: int): Option[int] =
  ## Only an order without a stated quantity can use a smaller available batch.
  if shortage <= 0: return some(planned)
  if requested.isNone and shortage < planned: return some(planned - shortage)

proc availableCaneSites*(observations: openArray[CaneObservation]): seq[CaneCell] =
  ## The Minecraft adapter supplies crop survival; a guarded footprint stays untouched.
  for observation in observations:
    if observation.supported and not observation.protected: result.add observation.cell

proc addCaneShore*(plan: var CanePlantPlan, water: CaneCell, observations: openArray[CaneObservation],
    wanted: int): bool =
  ## Keep actual supported roots and the first contributing shoreline together.
  let roots = availableCaneSites(observations)
  for root in roots:
    if root in plan.cells: continue
    if plan.water.isNone: plan.water = some(water)
    plan.cells.add root
  plan.cells.len >= wanted

proc canePlannedCount*(available: int, requested: Option[int]): CanePlannedCount =
  ## Never silently reduce an explicitly retained number of roots.
  let count = requested.get(available)
  if count > available:
    result.issue = "the retained cane patch does not contain enough plantable cells"
  elif count <= 0:
    result.issue = "the retained cane patch has no root cells"
  else:
    result.count = count

proc caneObservationNear*(cell: CaneCell, actor: Feet, eyeHeight: float64): bool =
  ## Use the same observation distance before and after any material trip.
  let
    dx = cell.x.float64 + 0.5 - actor.x
    dy = cell.y.float64 + 0.5 - actor.y - eyeHeight
    dz = cell.z.float64 + 0.5 - actor.z
  dx * dx + dy * dy + dz * dz < 144.0

proc caneHarvestSurvey*(columns: openArray[CaneColumnRead]): CaneHarvestSurvey =
  ## Count contiguous sugar cane only above a surviving observed root.
  for column in columns:
    if column.blocks[0] != "sugar_cane": continue
    inc result.roots
    result.cells.add column.root
    for height in 1 .. column.blocks.high:
      if column.blocks[height] != "sugar_cane": break
      inc result.upper

proc caneHarvestStands*(blocks: Table[TerrainCell, string]; root: CaneCell; actor: Feet;
    patch: openArray[CaneCell]; plots: openArray[Footprint]): seq[CaneStand] =
  ## Rank dry approaches without stepping on the known crop or cane columns.
  type Candidate = tuple[stand: CaneStand, reach: int, travel: float]
  var
    candidates: seq[Candidate]
    plantings: HashSet[(int, int)]
  for cell in patch: plantings.incl (cell.x, cell.z)
  for dx in -2..2:
    for dz in -2..2:
      let
        (x, y, z) = (root.x + dx, root.y, root.z + dz)
        reach = dx * dx + dz * dz
        floor = blocks.getOrDefault((x, y - 1, z))
        body = blocks.getOrDefault((x, y, z), "air")
        head = blocks.getOrDefault((x, y + 1, z), "air")
      if reach == 0 or (x, z) in plantings or floor in ["", "water", "lava"] or
          floor.passableBody or not body.passableBody or not head.passableBody: continue
      var inCrop = false
      for plot in plots:
        if x in plot.x0..plot.x1 and z in plot.z0..plot.z1:
          inCrop = true
          break
      if inCrop: continue
      let
        stand = CaneStand(x: x.float + 0.5, z: z.float + 0.5)
        distanceX = stand.x - actor.x
        distanceZ = stand.z - actor.z
      candidates.add (stand, reach, distanceX * distanceX + distanceZ * distanceZ)
  candidates.sort(proc(a, b: Candidate): int =
    result = cmp(a.reach, b.reach)
    if result == 0: result = cmp(a.travel, b.travel))
  for candidate in candidates: result.add candidate.stand

proc caneStands*(blocks: Table[TerrainCell, string], root: CaneCell, actor: Feet,
    protected: openArray[CaneCell]): seq[CaneStand] =
  ## Keep stance selection independent of which actor drives the actual controls.
  for neighbor in root.caneNeighbors():
    let (x, y, z) = (neighbor.x, neighbor.y, neighbor.z)
    var blocked = false
    for cell in protected:
      if cell.x == x and cell.z == z: blocked = true
    if blocked or not blocks.getOrDefault((x, y - 1, z)).clearSupport: continue
    if not blocks.getOrDefault((x, y, z), "air").clearBody or
        not blocks.getOrDefault((x, y + 1, z), "air").clearBody: continue
    result.add CaneStand(x: x.float + 0.5, z: z.float + 0.5)
  proc distance(stand: CaneStand): float64 =
    let (dx, dz) = (actor.x - stand.x, actor.z - stand.z)
    dx*dx + dz*dz
  result.sort(proc(a, b: CaneStand): int = cmp(a.distance, b.distance))

proc caneBalance*(harvest: CaneYield, total, ordinary: int): Option[CaneBalance] =
  ## Compare the retained yield with carried stock without crediting the original stack.
  let
    remaining = harvest.expected - harvest.stored - harvest.unrecovered
    baseline = harvest.ordinaryFloor.get(harvest.beforeHave)
    carried = if harvest.ordinaryFloor.isSome: ordinary else: total
  if remaining < 0 or baseline < 0 or carried < 0 or harvest.stored < 0 or harvest.unrecovered < 0:
    return none(CaneBalance)
  let required = baseline + remaining
  some(CaneBalance(remaining: remaining, required: required, missing: max(0, required - carried)))
