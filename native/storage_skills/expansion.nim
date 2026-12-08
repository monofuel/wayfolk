## Plan chest expansion inside observed buildings and preserve access to their furniture.

import
  std/[algorithm, options, tables],
  ../terrain_skills,
  ../structure_skills/building,
  ../terrain_skills/survey_windows,
  ./chest_places

type
  ExpansionRoom* = object
    plan*: BuildingPlan
    blocks*, furniture*: Table[TerrainCell, string]

  ExpansionSite* = object
    cell*, stand*: ChestCell
    floor*: string
    raised*: bool

  ExpansionFurniture* = object
    x*, y*, z*: int
    item*, category*: string

  ExpansionPlan* = object
    schema*: int
    category*, building*, floor*, phase*: string
    x*, y*, z*: int
    stand*: ChestCell
    raised*, labelsComplete*: Option[bool]
    overflowFrom*: Option[string]

const Sides = [(1, 0), (-1, 0), (0, 1), (0, -1)]

proc expansionReservations*(fixtures: openArray[ExpansionFurniture]): Table[string, string] =
  ## Keep planned furniture cells available to their original fixtures.
  for fixture in fixtures:
    let key = surveyCellKey((fixture.x, fixture.y, fixture.z))
    result[key] = if fixture.item == "": "furniture" else: fixture.item

proc expansionSupport*(blockName: string, slots: int, observedInventory: bool): bool =
  ## Check that the lower chest is a real, readable single chest.
  blockName == "chest" and slots == 27 and observedInventory

proc expansionPlan*(site: ExpansionSite, category, building, sourcePool, destinationPool: string,
    supported: bool, labelsComplete: Option[bool]): Option[ExpansionPlan] =
  ## Retain the observed site and record an overflow link only after placement.
  if site.raised and not supported: return
  var plan = ExpansionPlan(schema: 1, phase: "planned", category: category, building: building,
    x: site.cell.x, y: site.cell.y, z: site.cell.z, stand: site.stand, floor: site.floor,
    labelsComplete: labelsComplete)
  if site.raised: plan.raised = some(true)
  if sourcePool notin ["", "unhoused"] and sourcePool != destinationPool:
    plan.overflowFrom = some(sourcePool)
  some(plan)

proc placedExpansionFurniture*(fixtures: openArray[ExpansionFurniture], cell: ChestCell,
    category: string): Option[ExpansionFurniture] =
  ## Adopt an already confirmed chest once, keeping any existing entry at that cell.
  for fixture in fixtures:
    if (fixture.x, fixture.y, fixture.z) == (cell.x, cell.y, cell.z): return
  some(ExpansionFurniture(x: cell.x, y: cell.y, z: cell.z, item: "chest", category: category))

proc solid(room: ExpansionRoom, cell: TerrainCell): bool =
  ## Interpret solid blocks consistently with the placement adapter.
  let name = room.blocks.getOrDefault(cell)
  name.len > 0 and not name.passableBody

proc openStand(room: ExpansionRoom, x, y, z: int): bool =
  ## Leave the interior standing cell, headroom and underlying support usable.
  let cell: TerrainCell = (x, y, z)
  room.plan.inside(x, z) and not room.furniture.hasKey(cell) and
    not room.blocks.hasKey(cell) and not room.blocks.hasKey((x, y + 1, z)) and
    room.solid((x, y - 1, z))

proc accessible(room: ExpansionRoom, x, y, z: int, target: ChestCell): bool =
  ## Keep a standing cell next to the furniture after adding this chest.
  for (dx, dz) in Sides:
    let (sx, sz) = (x + dx, z + dz)
    if (sx != target.x or sz != target.z) and room.openStand(sx, y, sz): return true

proc expansionStance*(room: ExpansionRoom, target: ChestCell, floor: string,
    prefer: Option[ChestCell], groundY: int): tuple[stand: Option[ChestCell], reason: string] =
  ## Reuse the same geometry before both planning and placement.
  let (x, y, z) = (target.x, target.y, target.z)
  if not room.plan.inside(x, z): return (none(ChestCell), "new storage site is outside the building")
  if room.blocks.getOrDefault((x, y, z)) notin ["", "snow"]:
    return (none(ChestCell), "new storage site is occupied")
  if room.furniture.hasKey((x, y, z)): return (none(ChestCell), "new storage site belongs to managed furniture")
  if room.blocks.hasKey((x, y + 1, z)): return (none(ChestCell), "new chest needs clear space above")
  if not room.solid((x, y - 1, z)) or (floor != "" and room.blocks.getOrDefault((x, y - 1, z)) != floor):
    return (none(ChestCell), "new storage floor changed")
  for (dx, dz) in Sides:
    let
      (nx, nz) = (x + dx, z + dz)
      cell: TerrainCell = (nx, y, nz)
      managed = room.furniture.getOrDefault(cell)
    if room.blocks.getOrDefault(cell) in ["chest", "trapped_chest"] or managed == "chest":
      return (none(ChestCell), "new chest would join neighbouring storage")
    if managed != "":
      if not room.accessible(nx, y, nz, target):
        return (none(ChestCell), "new chest would block access to managed furniture")
    elif room.openStand(nx, groundY, nz):
      if result.stand.isNone or (prefer.isSome and prefer.get().x == nx and prefer.get().z == nz):
        result.stand = some(ChestCell(x: nx, y: groundY, z: nz))
  if result.stand.isNone: result.reason = "new storage site has no clear standing space"

proc expansionSites*(room: ExpansionRoom, supports: openArray[ChestCell], feet: Feet): seq[ExpansionSite] =
  ## Prefer interior floor positions and use the upper tier after exhausting floor space.
  let
    plan = room.plan
    floorLevel = plan.floorY + 1
  var candidates: seq[tuple[cell: ChestCell, raised: bool]]
  for x in plan.x0 + 1 ..< plan.x1:
    for z in plan.z0 + 1 ..< plan.z1:
      if x == plan.doorX or z == plan.doorZ: continue
      if x in [plan.x0 + 1, plan.x1 - 1] or z in [plan.z0 + 1, plan.z1 - 1]:
        candidates.add (ChestCell(x: x, y: floorLevel, z: z), false)
  for support in supports:
    if support.y == floorLevel and plan.inside(support.x, support.z) and
        support.x != plan.doorX and support.z != plan.doorZ:
      candidates.add (ChestCell(x: support.x, y: support.y + 1, z: support.z), true)
  for (cell, raised) in candidates:
    let
      floor = room.blocks.getOrDefault((cell.x, cell.y - 1, cell.z))
      standing = room.expansionStance(cell, (if raised: "chest" else: ""),
        none(ChestCell), floorLevel)
    if standing.stand.isSome:
      result.add ExpansionSite(cell: cell, stand: standing.stand.get(), floor: floor, raised: raised)
  proc distance(cell: ChestCell): float =
    let dx = cell.x.float - feet.x
    let dz = cell.z.float - feet.z
    dx * dx + dz * dz
  result.sort(proc(a, b: ExpansionSite): int =
    result = cmp(a.raised, b.raised)
    if result == 0: result = cmp(a.cell.distance, b.cell.distance))
