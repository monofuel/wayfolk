## Choose furniture cells within the retained building and its actual doorway.

import
  std/[math, options, tables],
  ../terrain_skills,
  ../observations/queries,
  ./[building, survey]

type
  FurnitureCell* = object
    x*, y*, z*: int
    item*: string
    category*: Option[string]

  FurnitureRead* = object
    item*: string
    blockName*: Option[string]

  FixtureObservation* = enum fixtureUnknown, fixturePresent, fixturePlaceable, fixtureOccupied

  FurnitureCheckpoint* = object
    phase*, building*, item*: string

  FurnitureStation* = object
    key*: string
    position*: BlockPosition

  FurnitureReceipt* = object
    checkpoint*: FurnitureCheckpoint
    station*: Option[FurnitureStation]

  FurnitureBudget* = object
    planks*, signBatches*: int

const RoomEntranceHeightTolerance = 3.0

proc fixtureObservation*(read: FurnitureRead): FixtureObservation =
  ## Only an actual block observation can establish the fixture or a placeable cell.
  if read.blockName.isNone: return fixtureUnknown
  let name = read.blockName.get()
  if name == read.item: fixturePresent
  elif name.replaceableSite: fixturePlaceable
  else: fixtureOccupied

proc furnitureRemaining*(reads: openArray[FurnitureRead]): Option[Table[string, int]] =
  ## Count unfinished furniture without advancing past an unavailable cell.
  var remaining: Table[string, int]
  for read in reads:
    case read.fixtureObservation
    of fixtureUnknown: return
    of fixturePresent: discard
    of fixturePlaceable, fixtureOccupied: inc remaining.mgetOrPut(read.item, 0)
  some(remaining)

proc furnitureBudget*(chests, heldChests, labels, heldSigns, sticks: int): FurnitureBudget =
  ## Retain the exact batch sizes of the ordinary chest, sign and stick recipes.
  result.signBatches = (max(0, labels - heldSigns) + 2) div 3
  result.planks = 8 * max(0, chests - heldChests) + 6 * result.signBatches +
    2 * ((max(0, result.signBatches - sticks) + 3) div 4)

proc furnitureReceipt*(building: string, cell: FurnitureCell, read: FurnitureRead,
    requested: bool): Option[FurnitureReceipt] =
  ## Record only the fixture confirmed on the observed cell.
  if read.item != cell.item or read.fixtureObservation != fixturePresent: return
  var receipt = FurnitureReceipt(checkpoint: FurnitureCheckpoint(phase: "furnishing building",
    building: building, item: cell.item))
  if cell.category.isNone and (cell.item == "furnace" or (cell.item == "crafting_table" and not requested)):
    receipt.station = some(FurnitureStation(key: cell.item, position: BlockPosition(x: cell.x, y: cell.y, z: cell.z)))
  some(receipt)

proc insideEntrance*(outer: TerrainCell, bounds: Footprint): TerrainCell =
  ## Reserve the first cell after crossing the recorded doorway.
  let
    x = if outer.x < bounds.x0: bounds.x0 + 1 elif outer.x > bounds.x1: bounds.x1 - 1 else: outer.x
    z = if outer.z < bounds.z0: bounds.z0 + 1 elif outer.z > bounds.z1: bounds.z1 - 1 else: outer.z
  (x, outer.y, z)

proc roomDeparture*(feet: Feet, bounds: Footprint, entrance: TerrainCell): Option[TerrainCell] =
  ## Use the recorded doorway when the actor is in the room, including fractional floors.
  if feet.x >= bounds.x0.float and feet.x < (bounds.x1 + 1).float and
      feet.z >= bounds.z0.float and feet.z < (bounds.z1 + 1).float and
      abs(feet.y - entrance.y.float) <= RoomEntranceHeightTolerance:
    return some(insideEntrance(entrance, bounds))

proc furniturePosition*(plan: BuildingPlan, entrance, preferred: TerrainCell,
    occupied: openArray[TerrainCell]): Option[TerrainCell] =
  ## Preserve the existing cell when it fits, then try interior corners and wall centers.
  let
    (left, right) = (plan.x0 + 1, plan.x1 - 1)
    (front, back) = (plan.z0 + 1, plan.z1 - 1)
    mx = floorDiv(plan.x0 + plan.x1, 2)
    mz = floorDiv(plan.z0 + plan.z1, 2)
  for (x, z) in [(preferred.x, preferred.z), (left, front), (right, front),
      (left, back), (right, back), (mx, back), (right, mz), (left, mz), (mx, front), (mx, mz)]:
    if not plan.inside(x, z) or (x == entrance.x and z == entrance.z): continue
    var blocked = false
    for cell in occupied:
      if cell.x == x and cell.z == z:
        blocked = true
        break
    if not blocked: return some((x, preferred.y, z))

proc furniturePlan*(plan: BuildingPlan, entrance: Option[TerrainCell],
    building, requestedKind: string): Option[seq[FurnitureCell]] =
  ## Keep one editable plan for an ordinary store, a workshop, a bulk store or a requested house.
  let
    (left, right) = (plan.x0 + 1, plan.x1 - 1)
    (front, back) = (plan.z0 + 1, plan.z1 - 1)
    mx = floorDiv(plan.x0 + plan.x1, 2)
    mz = floorDiv(plan.z0 + plan.z1, 2)
    y = plan.floorY + 1
  proc fixture(x, z: int, item: string, category = ""): FurnitureCell =
    FurnitureCell(x: x, y: y, z: z, item: item,
      category: (if category == "": none(string) else: some(category)))
  var pieces =
    if building == "workshop":
      @[fixture(left, front, "crafting_table"), fixture(right, front, "chest", "stone"),
        fixture(right, back, "chest", "metals"), fixture(left, back, "torch"), fixture(mx, front, "furnace")]
    elif building == "bulk_store":
      @[fixture(left, front, "chest", "stone"), fixture(right, front, "chest", "stone"),
        fixture(left, back, "chest", "stone"), fixture(right, back, "chest", "wood"), fixture(mx, mz, "torch")]
    elif requestedKind == "house":
      @[fixture(left, front, "crafting_table"), fixture(right, front, "chest", "wood"), fixture(left, back, "torch")]
    else:
      @[fixture(left, front, "chest", "wood"), fixture(right, front, "chest", "stone"), fixture(left, back, "torch")]
  if entrance.isSome:
    for i in 0 ..< pieces.len:
      var occupied: seq[TerrainCell]
      for index, cell in pieces:
        if index != i: occupied.add (cell.x, cell.y, cell.z)
      let chosen = plan.furniturePosition(entrance.get(), (pieces[i].x, pieces[i].y, pieces[i].z), occupied)
      if chosen.isNone: return none(seq[FurnitureCell])
      (pieces[i].x, pieces[i].y, pieces[i].z) = chosen.get()
  some(pieces)
