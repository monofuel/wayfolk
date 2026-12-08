## Clean survival blueprints for demo buildings (house, crafting building, storage building).
## Custom blueprints from Lua/LLM share the exact same cell list format.

import
  std/[algorithm, strutils, tables],
  ./types

proc addCell(bp: var Blueprint, dx, dy, dz: int, item: string) =
  ## Append one block placement cell to a blueprint.
  bp.cells.add BlueprintCell(dx: dx, dy: dy, dz: dz, item: item)

proc sortBlueprint*(bp: var Blueprint) =
  ## Order cells bottom-to-top, outer-to-inner, with furniture/doors/torches last on their layer.
  proc priority(item: string): int =
    if item == "torch": 3
    elif item.endsWith("_door"): 2
    elif item in ["chest", "crafting_table", "furnace"]: 1
    else: 0

  bp.cells.sort(proc(a, b: BlueprintCell): int =
    result = cmp(a.dy, b.dy)
    if result != 0: return
    result = cmp(priority(a.item), priority(b.item))
    if result != 0: return
    result = cmp(a.dz, b.dz)
    if result != 0: return
    result = cmp(a.dx, b.dx)
  )

proc houseBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x4x5 wooden survival cabin with floor, walls, doorway, windows, roof, and door.
  let planks = wood & "_planks"
  let door = wood & "_door"
  result = Blueprint(name: "house", width: 5, height: 4, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Walls (dy = 1..2), leaving front door at (2, 1..2, 0) and side windows at dy=2
  for dy in 1..2:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx == 2: continue # doorway
        if dy == 2 and ((dx == 0 or dx == 4) and dz == 2): continue # side windows
        if dy == 2 and dz == 4 and dx == 2: continue # back window
        result.addCell(dx, dy, dz, planks)
  # Door at front center (dy = 1; vanilla oak_door occupies dy=1 and dy=2)
  result.addCell(2, 1, 0, door)
  # Roof (dy = 3)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, planks)
  result.sortBlueprint()

proc craftingBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x4x5 covered crafting workshop with crafting table, chest, and optional furnace.
  let planks = wood & "_planks"
  result = Blueprint(name: "crafting_building", width: 5, height: 4, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Open-air corner pillars + back wall (dy = 1..2) so it looks like a proper workshop
  for dy in 1..2:
    for (dx, dz) in [(0, 0), (4, 0), (0, 4), (4, 4)]:
      result.addCell(dx, dy, dz, planks)
    for dx in 1..3:
      result.addCell(dx, dy, 4, planks)
    if dy == 1:
      for dz in 1..3:
        result.addCell(0, dy, dz, planks)
        result.addCell(4, dy, dz, planks)
  # Roof (dy = 3)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, planks)
  # Stations along back wall (dy = 1)
  result.addCell(1, 1, 3, "crafting_table")
  result.addCell(2, 1, 3, "chest")
  result.addCell(3, 1, 3, "furnace")
  result.sortBlueprint()

proc storageBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x4x5 covered storage shed with a row of ordinary chests (zero permissions).
  let planks = wood & "_planks"
  result = Blueprint(name: "storage_building", width: 5, height: 4, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Walls (dy = 1..2) with wide 3-block front entrance (dz = 0, dx = 1..3)
  for dy in 1..2:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx in 1..3: continue # open entrance
        result.addCell(dx, dy, dz, planks)
  # Roof (dy = 3)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, planks)
  # Ordinary chests along back and side walls (dy = 1)
  result.addCell(1, 1, 3, "chest")
  result.addCell(2, 1, 3, "chest")
  result.addCell(3, 1, 3, "chest")
  result.addCell(1, 1, 2, "chest")
  result.sortBlueprint()

proc resolveBlueprint*(kind: string, wood = "oak"): Blueprint =
  ## Map a friendly building kind name to one of the built-in blueprints.
  let k = kind.strip().toLowerAscii().replace(" ", "_")
  if "storage" in k or "shed" in k or "warehouse" in k:
    storageBuildingBlueprint(wood)
  elif "craft" in k or "workshop" in k or "smith" in k:
    craftingBuildingBlueprint(wood)
  else:
    houseBlueprint(wood)

proc materialCounts*(bp: Blueprint): OrderedTable[string, int] =
  ## Count total blocks required per item ID for a blueprint.
  for cell in bp.cells:
    result[cell.item] = result.getOrDefault(cell.item) + 1
