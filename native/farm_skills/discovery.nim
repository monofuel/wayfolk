## Describe existing crop beds from observed crops and their supporting blocks.

import
  std/[algorithm, sets, tables],
  ../terrain_skills,
  ./[cane, wheat]

type
  CropSoil* = object
    position*: TerrainCell
    soil*: string

  ObservedWheatRow* = object
    x0*, x1*, z0*, z1*, floorY*: int
    state*: string
    observed*: bool

const MaxObservedRows = 16

proc observedCropSoil*(position: TerrainCell, expected: string, cells: Table[TerrainCell, string]): string =
  ## A paged crop location must still contain that crop in the current world read.
  if expected == "" or cells.getOrDefault(position) != expected: return
  cells.getOrDefault((position.x, position.y - 1, position.z))

proc covers(plot: WheatPlot, position: TerrainCell): bool =
  position.y == plot.floorY + 1 and position.x in plot.x0..plot.x1 and
    position.z in plot.z0..plot.z1

proc observedWheatRows*(crops: openArray[CropSoil], known: openArray[WheatPlot],
    retained: int): seq[ObservedWheatRow] =
  ## Leave gaps and existing plots intact. Prefer row order from the Minecraft query.
  var rows: OrderedTable[tuple[y, z: int], seq[int]]
  var visited: HashSet[TerrainCell]
  for crop in crops:
    if crop.soil != "farmland" or crop.position in visited: continue
    visited.incl crop.position
    var overlaps = false
    for plot in known:
      if plot.covers(crop.position):
        overlaps = true
        break
    if overlaps: continue
    let (x, y, z) = crop.position
    rows.mgetOrPut((y, z), @[]).add x

  for row, columns in rows.mpairs:
    columns.sort()
    var current = -1
    for x in columns:
      if current >= 0 and x == result[current].x1 + 1:
        result[current].x1 = x
      elif retained + result.len < MaxObservedRows:
        current = result.len
        result.add ObservedWheatRow(x0: x, x1: x, z0: row.z, z1: row.z, floorY: row.y - 1,
          state: "observed", observed: true)

proc observedCaneRoots*(crops: openArray[CropSoil]): seq[CaneCell] =
  ## Keep the bottom of each observed column, with unknown soil left out.
  var visited: HashSet[TerrainCell]
  for crop in crops:
    if crop.soil in ["", "air", "sugar_cane"] or crop.position in visited: continue
    visited.incl crop.position
    let (x, y, z) = crop.position
    result.add CaneCell(x: x, y: y, z: z)
