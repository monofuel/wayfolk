## Choose actual observed cane root sites and reachable placement stances.

import
  std/[algorithm, tables],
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
