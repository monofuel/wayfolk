## Plan pasture geometry and supplies from observed Minecraft blocks and stock.

import
  std/[options, tables],
  observations/queries, terrain_skills

type
  PastureBounds* = object
    x0*, x1*, y0*, y1*, z0*, z1*: int

  PastureCell* = object
    x*, y*, z*: int
    item*: string
    barrier*: Option[string]

  PasturePlan* = object
    x*, y*, z*: int
    footprint*, occupied*: PastureBounds
    entrance*: BlockPosition
    cells*: seq[PastureCell]
    chest*, inner*, outer*: int
    innerGroup*, outerGroup*: seq[int]
    wood*: string

  PastureMaterial* = object
    item*: string
    count*: int

const PastureWoods = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry"]

proc pastureGround*(name: string): bool =
  name in ["grass_block", "dirt", "podzol"]

proc pastureAir*(name: string): bool =
  name in ["", "air", "snow", "grass", "fern", "tall_grass", "large_fern"]

proc pastureFootprint*(site: BlockPosition): PastureBounds =
  ## The full grounded clearance includes access from outside both gates.
  PastureBounds(x0: site.x - 4, x1: site.x + 6, y0: site.y, y1: site.y + 3,
    z0: site.z - 9, z1: site.z + 4)

proc pastureTerrain*(blocks: Table[TerrainCell, string], site: BlockPosition): bool =
  ## The actor has completed the scan. Absent body cells represent air.
  let area = site.pastureFootprint
  for x in area.x0..area.x1:
    for z in area.z0..area.z1:
      if not blocks.getOrDefault((x, area.y0, z)).pastureGround: return false
      for y in area.y0 + 1..area.y1:
        if not blocks.getOrDefault((x, y, z)).pastureAir: return false
  true

proc pastureWood(stock: Table[string, int]): string =
  ## Rank currently available wood and finished fixtures by equivalent recipe inputs.
  var best = 0
  for wood in PastureWoods:
    let score = stock.getOrDefault(wood & "_log") * 24 + stock.getOrDefault(wood & "_planks") * 6 +
      stock.getOrDefault(wood & "_fence") * 10 + stock.getOrDefault(wood & "_fence_gate") * 24
    if score > best:
      result = wood
      best = score

proc pastureBlueprint*(site: BlockPosition, stock: Table[string, int]): Option[PasturePlan] =
  ## Retain the original ordered pen, feed chest, and two three-gate barriers.
  let wood = pastureWood(stock)
  if wood == "": return
  let (x, y, z) = (site.x, site.y + 1, site.z)
  var plan = PasturePlan(x: x, y: y, z: z, wood: wood, footprint: site.pastureFootprint,
    occupied: PastureBounds(x0: x - 3, x1: x + 5, y0: site.y, y1: site.y + 3, z0: z - 8, z1: z + 3),
    entrance: BlockPosition(x: x, y: y, z: z - 9))
  let fence = wood & "_fence"
  for px in x - 3..x + 3:
    for pz in z - 3..z + 3:
      let edge = px == x - 3 or px == x + 3 or pz == z - 3 or pz == z + 3
      let gate = abs(px - x) <= 1 and pz == z - 3
      if edge and not gate: plan.cells.add PastureCell(x: px, y: y, z: pz, item: fence)
  for pz in z - 8..z - 4:
    plan.cells.add PastureCell(x: x - 2, y: y, z: pz, item: fence)
    plan.cells.add PastureCell(x: x + 2, y: y, z: pz, item: fence)
  plan.cells.add PastureCell(x: x + 5, y: y, z: z - 4, item: "chest")
  plan.chest = plan.cells.len
  for gate in ["inner", "outer"]:
    let pz = z - (if gate == "inner": 3 else: 8)
    var group: seq[int]
    for px in x - 1..x + 1:
      plan.cells.add PastureCell(x: px, y: y, z: pz, item: wood & "_fence_gate", barrier: some(gate))
      group.add plan.cells.len
    if gate == "inner":
      plan.inner = group[1]
      plan.innerGroup = group
    else:
      plan.outer = group[1]
      plan.outerGroup = group
  some(plan)

proc pastureMaterials*(wood: string, cells: openArray[string]): seq[PastureMaterial] =
  ## Count the saved blueprint, retaining the original feed quantities.
  var wants = {"wheat": 10, "wheat_seeds": 10}.toTable
  for item in cells: wants.mgetOrPut(item, 0) += 1
  for item in [wood & "_fence", wood & "_fence_gate", "chest", "wheat", "wheat_seeds"]:
    result.add PastureMaterial(item: item, count: wants.getOrDefault(item))

proc pastureInside*(x, y, z, ax, ay, az: float, airlock: bool): bool =
  ## A sheep or cow standing against the outside wall does not count as enclosed.
  if abs(ay - y) > 1.2: return false
  if ax > x - 2.7 and ax < x + 3.7 and az > z - 2.7 and az < z + 3.7: return true
  airlock and ax > x - 1.7 and ax < x + 2.7 and az > z - 7.7 and az < z - 2.7
