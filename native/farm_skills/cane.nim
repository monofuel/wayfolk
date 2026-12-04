## Choose actual observed cane root sites and reachable placement stances.

import
  std/[algorithm, options, sets, tables],
  ../terrain_skills

type
  CaneCell* = object
    x*, y*, z*: int

  CaneObservation* = object
    cell*: CaneCell
    supported*, protected*: bool

  CaneStand* = object
    x*, z*: float64

  CaneProgress* = enum rootMissing, rootPresent, rootPlaced, rootChanged

  CaneShore* = object
    water*: CaneCell
    roots*: seq[CaneCell]

  CaneRootRead* = object
    observed*: string
    planted*: bool
    before*: int

  CaneSupplyRead* = object
    confirmed*: seq[int]
    missing*: int
    changed*: bool

proc caneProgress*(observed: string, exact, placed: bool, before, ordinary: int): CaneProgress =
  ## A new root earns credit only alongside its exact ordinary inventory debit.
  if observed != "sugar_cane":
    return if placed: rootChanged else: rootMissing
  if placed or not exact: return rootPresent
  if before > 0 and ordinary == before - 1: return rootPlaced
  rootChanged

proc caneNeighbors*(root: CaneCell): array[4, CaneCell] =
  ## Sugar cane uses the horizontally adjacent blocks at its root level.
  for index, (dx, dz) in [(1, 0), (0, 1), (0, -1), (-1, 0)]:
    result[index] = CaneCell(x: root.x + dx, y: root.y, z: root.z + dz)

proc caneShores*(water, frostedIce: openArray[CaneCell]): seq[CaneShore] =
  ## Survey each possible root once, retaining the actual observed adjacent water or ice.
  var seen: HashSet[CaneCell]
  for edge in @water & @frostedIce:
    var shore = CaneShore(water: edge)
    for cell in caneNeighbors(CaneCell(x: edge.x, y: edge.y + 1, z: edge.z)):
      if cell in seen: continue
      seen.incl cell
      shore.roots.add cell
    if shore.roots.len > 0: result.add shore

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
