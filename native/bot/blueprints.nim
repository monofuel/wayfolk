## Clean survival blueprints for demo buildings (house, crafting building, storage building).
## Custom blueprints from Lua/LLM share the exact same cell list format.

import
  std/[algorithm, sets, strutils, tables],
  ./types

proc addCell(bp: var Blueprint, dx, dy, dz: int, item: string, facing = "") =
  ## Append one block placement cell to a blueprint.
  bp.cells.add BlueprintCell(dx: dx, dy: dy, dz: dz, item: item, facing: facing)

proc sortBlueprint*(bp: var Blueprint) =
  ## Order cells bottom-to-top, supported cells before cantilevered overhangs/lintels/roof interiors, and doors last.
  let w = bp.width
  let h = bp.height
  let d = bp.depth
  var occupied = initHashSet[tuple[x, y, z: int]]()
  for c in bp.cells:
    if not c.item.endsWith("_door") and c.item != "torch":
      occupied.incl((c.dx, c.dy, c.dz))

  proc hasBelow(c: BlueprintCell): bool =
    c.dy <= 0 or (c.dx, c.dy - 1, c.dz) in occupied

  proc hasSupportedNeighbor(c: BlueprintCell): bool =
    for (ox, oz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
      let nx = c.dx + ox
      let nz = c.dz + oz
      if (nx, c.dy, nz) in occupied and (c.dy <= 0 or (nx, c.dy - 1, nz) in occupied):
        return true
    false

  proc layerRank(c: BlueprintCell): int =
    if c.item.endsWith("_door"): 100
    elif c.item == "torch": 99
    else: c.dy

  proc priority(c: BlueprintCell): int =
    if c.item == "ladder": return 4
    if c.item in ["chest", "crafting_table", "furnace"]: return 1
    if c.dy >= 1:
      if hasBelow(c): return 0
      if hasSupportedNeighbor(c): return 2
      return 3
    0

  proc perimeterOrder(c: BlueprintCell): int =
    ## Walk outer wall/edge cells clockwise (north -> east -> south -> west)
    ## so the builder never ping-pongs back and forth across opposite walls.
    if c.dz == 0: c.dx
    elif c.dx == w - 1: w + c.dz
    elif c.dz == d - 1: w + d + (w - 1 - c.dx)
    elif c.dx == 0: 2 * w + d + (d - 1 - c.dz)
    else: 10000 + c.dz * w + c.dx

  bp.cells.sort(proc(a, b: BlueprintCell): int =
    result = cmp(layerRank(a), layerRank(b))
    if result != 0: return
    result = cmp(priority(a), priority(b))
    if result != 0: return
    if a.dy >= 1 and priority(a) == 0:
      result = cmp(perimeterOrder(a), perimeterOrder(b))
      if result != 0: return
    result = cmp(a.dz, b.dz)
    if result != 0: return
    result = cmp(a.dx, b.dx)
  )

proc houseBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x6x5 fully enclosed mob-proof wooden survival cabin with log corners, 3-block headroom, fence windows, peaked roof, door, and torches.
  let planks = wood & "_planks"
  let log = wood & "_log"
  let door = wood & "_door"
  let fence = wood & "_fence"
  result = Blueprint(name: "house", width: 5, height: 6, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Enclosed walls (dy = 1..3) with timber-frame corner logs, front 1x2 doorway at (2, 1..2, 0), and mob-proof fence windows
  for dy in 1..3:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx == 2 and dy in 1..2: continue # 1x2 doorway
        let isCorner = (dx == 0 or dx == 4) and (dz == 0 or dz == 4)
        let isWindow = dy == 2 and (((dx == 0 or dx == 4) and dz == 2) or (dz == 4 and dx == 2))
        if isWindow:
          result.addCell(dx, dy, dz, fence)
        else:
          result.addCell(dx, dy, dz, if isCorner: log else: planks)
  # Door at front center (dy = 1; vanilla door occupies dy=1 and dy=2)
  result.addCell(2, 1, 0, door, "south")
  # Roof deck (dy = 4) + peaked ridge cap (dy = 5)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 4, dz, planks)
  for dx in 1..3:
    for dz in 1..3:
      result.addCell(dx, 5, dz, planks)
  # Interior floor torches (placed if carried)
  result.addCell(1, 1, 3, "torch")
  result.addCell(3, 1, 1, "torch")
  result.sortBlueprint()

proc largeHouseBlueprint*(wood = "oak"): Blueprint =
  ## Build a 7x6x7 fully enclosed mob-proof survival cabin with 3-block headroom, door, fence windows, stations, and torches.
  let planks = wood & "_planks"
  let log = wood & "_log"
  let door = wood & "_door"
  let fence = wood & "_fence"
  result = Blueprint(name: "large_house", width: 7, height: 6, depth: 7)
  # Floor (dy = 0)
  for dx in 0..6:
    for dz in 0..6:
      result.addCell(dx, 0, dz, planks)
  # Enclosed walls (dy = 1..3) with log corners, 1x2 front doorway at (3, 1..2, 0), and mob-proof fence windows at dy=2
  for dy in 1..3:
    for dx in 0..6:
      for dz in 0..6:
        let edge = dx == 0 or dx == 6 or dz == 0 or dz == 6
        if not edge: continue
        if dz == 0 and dx == 3 and dy in 1..2: continue # 1x2 doorway
        let isCorner = (dx == 0 or dx == 6) and (dz == 0 or dz == 6)
        let isWindow = dy == 2 and (
          ((dx == 0 or dx == 6) and dz in [2, 4]) or
          (dz == 6 and dx in [2, 4]) or
          (dz == 0 and dx in [1, 5])
        )
        if isWindow:
          result.addCell(dx, dy, dz, fence)
        else:
          result.addCell(dx, dy, dz, if isCorner: log else: planks)
  # Front door (occupies dy=1..2)
  result.addCell(3, 1, 0, door, "south")
  # Roof deck (dy = 4) + peaked ridge cap (dy = 5)
  for dx in 0..6:
    for dz in 0..6:
      result.addCell(dx, 4, dz, planks)
  for dx in 1..5:
    for dz in 1..5:
      result.addCell(dx, 5, dz, planks)
  # Interior stations along back wall + torches
  result.addCell(2, 1, 5, "crafting_table")
  result.addCell(3, 1, 5, "chest", "north")
  result.addCell(4, 1, 5, "chest", "north")
  result.addCell(5, 1, 5, "furnace", "north")
  result.addCell(1, 1, 1, "torch")
  result.addCell(5, 1, 1, "torch")
  result.addCell(1, 1, 5, "torch")
  result.sortBlueprint()

proc craftingBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x6x5 fully enclosed mob-proof crafting workshop with log corners, 3-block headroom, door, fence windows, cobble hearth/chimney, and stations.
  let planks = wood & "_planks"
  let log = wood & "_log"
  let door = wood & "_door"
  let fence = wood & "_fence"
  result = Blueprint(name: "crafting_building", width: 5, height: 6, depth: 5)
  # Floor (dy = 0) with cobblestone hearth directly under the furnace at (3, 0, 3)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, if dx == 3 and dz == 3: "cobblestone" else: planks)
  # Enclosed walls (dy = 1..3) with corner logs, 1x2 front door at (2, 1..2, 0), and mob-proof fence windows
  for dy in 1..3:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx == 2 and dy in 1..2: continue # 1x2 doorway
        let isCorner = (dx == 0 or dx == 4) and (dz == 0 or dz == 4)
        let isWindow = dy == 2 and ((dx == 0 or dx == 4) and dz == 2)
        if isWindow:
          result.addCell(dx, dy, dz, fence)
        else:
          result.addCell(dx, dy, dz, if isCorner: log else: planks)
  result.addCell(2, 1, 0, door, "south")
  # Roof deck (dy = 4) + peaked cap (dy = 5) + cobblestone chimney cap over furnace
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 4, dz, planks)
  for dx in 1..3:
    for dz in 1..3:
      result.addCell(dx, 5, dz, planks)
  result.addCell(3, 5, 4, "cobblestone")
  # Stations along back wall (dy = 1) facing north into the room + interior torch
  result.addCell(1, 1, 3, "crafting_table")
  result.addCell(2, 1, 3, "chest", "north")
  result.addCell(3, 1, 3, "furnace", "north")
  result.addCell(1, 1, 1, "torch")
  result.sortBlueprint()

proc storageBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x6x5 fully enclosed mob-proof storage house with 3-block headroom, door, fence windows, two paired double chests, and torches.
  let planks = wood & "_planks"
  let log = wood & "_log"
  let door = wood & "_door"
  let fence = wood & "_fence"
  result = Blueprint(name: "storage_building", width: 5, height: 6, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Enclosed walls (dy = 1..3) with 1x2 front door at (2, 1..2, 0), corner logs, and mob-proof fence windows
  for dy in 1..3:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx == 2 and dy in 1..2: continue # 1x2 doorway
        let isCorner = (dx == 0 or dx == 4) and (dz == 0 or dz == 4)
        let isWindow = dy == 2 and (((dx == 0 or dx == 4) and dz == 2) or (dz == 4 and dx == 2))
        if isWindow:
          result.addCell(dx, dy, dz, fence)
        else:
          result.addCell(dx, dy, dz, if isCorner: log else: planks)
  result.addCell(2, 1, 0, door, "south")
  # Roof deck (dy = 4) + peaked cap (dy = 5)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 4, dz, planks)
  for dx in 1..3:
    for dz in 1..3:
      result.addCell(dx, 5, dz, planks)
  # Two proper paired double chests along left and right interior walls, leaving the center aisle open
  result.addCell(1, 1, 2, "chest", "east")
  result.addCell(1, 1, 3, "chest", "east")
  result.addCell(3, 1, 2, "chest", "west")
  result.addCell(3, 1, 3, "chest", "west")
  # Interior torches (placed if carried)
  result.addCell(2, 1, 3, "torch")
  result.addCell(2, 1, 1, "torch")
  result.sortBlueprint()

proc enchantingBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 7x5x7 enchanting library matching Java 1.20.1 Level-30 rules:
  ## center enchanting_table at (3,1,3), strictly empty 3x3 air gap (2..4, 1..2, 2..4),
  ## 15 active bookshelves on the 5x5 ring, supply chest at (1,1,1), and torch outside the gap.
  let planks = wood & "_planks"
  result = Blueprint(name: "enchanting_building", width: 7, height: 5, depth: 7)
  # Floor (dy = 0)
  for dx in 0..6:
    for dz in 0..6:
      result.addCell(dx, 0, dz, planks)
  # Keep the center aisle clear from the door to the table.
  for dy in 1..3:
    for dx in 0..6:
      for dz in 0..6:
        let edge = dx == 0 or dx == 6 or dz == 0 or dz == 6
        if not edge: continue
        if dz == 0 and dx == 3 and dy in 1..2: continue
        let window = dy == 2 and (((dx == 0 or dx == 6) and dz in [2, 4]) or
          (dz == 6 and dx in [2, 4]))
        result.addCell(dx, dy, dz, if window: wood & "_fence" else: planks)
  result.addCell(3, 1, 0, wood & "_door", "south")
  # Solid roof (dy = 4)
  for dx in 0..6:
    for dz in 0..6:
      result.addCell(dx, 4, dz, planks)
  # Center enchanting table at (3, 1, 3) with strictly empty 3x3 air gap (2..4, 1..2, 2..4)
  result.addCell(3, 1, 3, "enchanting_table")
  # 15 bookshelves on the exact vanilla 5x5 ring (12 on dy=1 + 3 on dy=2 = max Level 30!)
  for dx in 1..5:
    result.addCell(dx, 1, 5, "bookshelf")
  for dz in 2..4:
    result.addCell(1, 1, dz, "bookshelf")
    result.addCell(5, 1, dz, "bookshelf")
  result.addCell(5, 1, 1, "bookshelf")
  for dx in 2..4:
    result.addCell(dx, 2, 5, "bookshelf")
  # Supply chest for lapis/books in front-left corner + torch on top of front-right bookshelf
  # (both strictly outside the 3x3 air gap so zero bookshelves are blocked!)
  result.addCell(1, 1, 1, "chest", "east")
  result.addCell(5, 2, 1, "torch")
  result.sortBlueprint()

proc netherPortalBlueprint*(): Blueprint =
  ## Build a 4x6x3 cobblestone-padded Nether portal with a 10-obsidian 4x5 frame (clear 2x3 interior).
  result = Blueprint(name: "nether_portal", width: 4, height: 6, depth: 3)
  # Non-flammable cobblestone base platform (dy = 0)
  for dx in 0..3:
    for dz in 0..2:
      result.addCell(dx, 0, dz, "cobblestone")
  # Bottom bar (dy = 1): 2 center obsidian + 2 decorative cobblestone corners
  result.addCell(0, 1, 1, "cobblestone")
  result.addCell(1, 1, 1, "obsidian")
  result.addCell(2, 1, 1, "obsidian")
  result.addCell(3, 1, 1, "cobblestone")
  # Left & right vertical pillars (dy = 2..4): 6 obsidian
  for dy in 2..4:
    result.addCell(0, dy, 1, "obsidian")
    result.addCell(3, dy, 1, "obsidian")
  # Top bar (dy = 5): 2 center obsidian + 2 decorative cobblestone corners
  result.addCell(0, 5, 1, "cobblestone")
  result.addCell(1, 5, 1, "obsidian")
  result.addCell(2, 5, 1, "obsidian")
  result.addCell(3, 5, 1, "cobblestone")
  result.sortBlueprint()

proc netherBunkerBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x4x5 Ghast-proof cobblestone Nether portal shelter with door, supply chest, and torch.
  let door = wood & "_door"
  result = Blueprint(name: "nether_bunker", width: 5, height: 4, depth: 5)
  # Cobblestone blast-resistant floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, "cobblestone")
  # Solid cobblestone walls (dy = 1..2) leaving a single doorway at (2, 1..2, 0)
  for dy in 1..2:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx == 2: continue
        result.addCell(dx, dy, dz, "cobblestone")
  # Blast-resistant cobblestone roof (dy = 3)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, "cobblestone")
  # Door, backup supply chest, and interior light
  result.addCell(2, 1, 0, door, "south")
  result.addCell(1, 1, 3, "chest", "north")
  result.addCell(3, 1, 3, "torch")
  result.sortBlueprint()

proc coopBlueprint(wood: string): Blueprint =
  ## Full two-high walls and roof with a single walk-through door for poultry care.
  result = Blueprint(name: "chicken_coop", width: 5, height: 4, depth: 5)
  for x in 0..4:
    for z in 0..4:
      result.addCell(x, 0, z, "cobblestone")
      result.addCell(x, 3, z, "cobbled_deepslate")
      if x in 1..3 and z in 1..3: continue
      if x == 2 and z == 0:
        result.addCell(x, 1, z, wood & "_door", "south")
        continue
      let post = x in [0,4] and z in [0,4]
      let wall = if post: "cobbled_deepslate" else: "cobblestone"
      result.addCell(x, 1, z, wall)
      result.addCell(x, 2, z, wall)
  result.addCell(2, 1, 3, "torch")
  result.sortBlueprint()

proc pastureBlueprint*(wood = "oak"): Blueprint =
  ## Build a 9x2x9 fenced livestock pasture with a front fence gate and corner torches.
  let fence = wood & "_fence"
  let gate = wood & "_fence_gate"
  result = Blueprint(name: "pasture", width: 9, height: 2, depth: 9)
  for dx in 0..8:
    for dz in 0..8:
      let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
      if not edge: continue
      if dz == 0 and dx == 4:
        result.addCell(dx, 0, dz, gate, "south")
      else:
        result.addCell(dx, 0, dz, fence)
  for (dx, dz) in [(0, 0), (8, 0), (0, 8), (8, 8)]:
    result.addCell(dx, 1, dz, "torch")
  result.sortBlueprint()

proc stoneStorageHallBlueprint*(wood = "spruce"): Blueprint =
  ## Build a 9x6x9 stone storage hall with a single door, barred windows,
  ## 12 organized chests (6 double chests), crafting table,
  ## furnace, crenellated roof battlements, and full interior + roof torch lighting.
  let door = wood & "_door"
  result = Blueprint(name: "stone_storage_hall", width: 9, height: 6, depth: 9)
  # Floor (dy = 0): cobblestone perimeter rim + stone_bricks interior floor
  for dx in 0..8:
    for dz in 0..8:
      let rim = dx == 0 or dx == 8 or dz == 0 or dz == 8
      result.addCell(dx, 0, dz, if rim: "cobblestone" else: "stone_bricks")
  # Walls (dy = 1..3): stone_bricks with cobblestone corner pillars, single door archway, and fenced openings
  for dy in 1..3:
    for dx in 0..8:
      for dz in 0..8:
        let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
        if not edge: continue
        if dz == 0 and dx in [4] and dy in 1..2: continue # zombie-proof single front doorway
        if dy == 2 and ((dx in [0, 8] and dz in [3, 5]) or (dz == 8 and dx in [3, 5])):
          result.addCell(dx, dy, dz, wood & "_fence")
          continue
        let corner = (dx == 0 or dx == 8) and (dz == 0 or dz == 8)
        result.addCell(dx, dy, dz, if corner: "cobblestone" else: "stone_bricks")
  # Solid fireproof stone_bricks roof deck (dy = 4)
  for dx in 0..8:
    for dz in 0..8:
      result.addCell(dx, 4, dz, "stone_bricks")
  # Crenellated castle battlements around roof perimeter (dy = 5) + corner torches so roof is 100% spawn-proof
  for dx in 0..8:
    for dz in 0..8:
      let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
      if not edge: continue
      if (dx == 0 or dx == 8) and (dz == 0 or dz == 8):
        result.addCell(dx, 5, dz, "torch")
      elif (dx + dz) mod 2 == 0:
        result.addCell(dx, 5, dz, "stone_bricks")
  # Front door + exterior entry torches
  result.addCell(4, 1, 0, door, "south")
  # 6 paired double chests (12 chests total) neatly arranged along left, right, and back interior walls
  for dz in [2, 3, 5, 6]:
    result.addCell(1, 1, dz, "chest", "east")
    result.addCell(7, 1, dz, "chest", "west")
  for dx in [2, 3, 5, 6]:
    result.addCell(dx, 1, 7, "chest", "north")
  # Utility stations near front interior corners
  result.addCell(1, 1, 1, "crafting_table")
  result.addCell(7, 1, 1, "furnace", "west")
  # Bright interior lighting (blockLight >= 10 everywhere inside)
  for (tx, tz) in [(3, 2), (5, 2), (3, 5), (5, 5)]:
    result.addCell(tx, 1, tz, "torch")
  result.sortBlueprint()

proc fortressKeepBlueprint*(wood = "spruce"): Blueprint =
  ## Build a 9x6x9 fireproof medieval stone-brick castle keep with cobblestone buttresses,
  ## arrow-slit windows, heavy doorway, crafting/furnace/4 storage chests, and crenellated lit parapet roof.
  let door = wood & "_door"
  result = Blueprint(name: "fortress_keep", width: 9, height: 6, depth: 9)
  for dx in 0..8:
    for dz in 0..8:
      let rim = dx == 0 or dx == 8 or dz == 0 or dz == 8
      result.addCell(dx, 0, dz, if rim: "cobblestone" else: "stone_bricks")
  for dy in 1..3:
    for dx in 0..8:
      for dz in 0..8:
        let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
        if not edge: continue
        if dz == 0 and dx == 4 and dy in 1..2: continue
        if dy == 2 and (dx == 0 or dx == 8) and dz in [2, 4, 6]: continue
        if dy == 2 and (dz == 0 or dz == 8) and dx in [2, 6]: continue
        let pillar = (dx in [0, 8] and dz in [0, 8]) or (dy == 1 and (dx in [0, 8] or dz in [0, 8]))
        result.addCell(dx, dy, dz, if pillar: "cobblestone" else: "stone_bricks")
  for dx in 0..8:
    for dz in 0..8:
      result.addCell(dx, 4, dz, "stone_bricks")
  for dx in 0..8:
    for dz in 0..8:
      let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
      if not edge: continue
      if (dx == 0 or dx == 8) and (dz == 0 or dz == 8):
        result.addCell(dx, 5, dz, "torch")
      elif (dx + dz) mod 2 == 0:
        result.addCell(dx, 5, dz, "stone_bricks")
  result.addCell(4, 1, 0, door, "south")
  result.addCell(1, 1, 6, "crafting_table")
  result.addCell(1, 1, 7, "furnace", "east")
  result.addCell(7, 1, 5, "chest", "west")
  result.addCell(7, 1, 6, "chest", "west")
  result.addCell(5, 1, 7, "chest", "north")
  result.addCell(6, 1, 7, "chest", "north")
  for (tx, tz) in [(2, 2), (6, 2), (2, 6), (6, 6)]:
    result.addCell(tx, 1, tz, "torch")
  result.sortBlueprint()

proc fortressWallBlueprint*(wood = "oak"): Blueprint =
  ## Build a 9x5x3 mob-proof perimeter curtain wall: 3-block-tall solid stone wall, 1-block outward
  ## anti-spider overhang lip on top (dz=0, dy=3), 1x2 gated wooden doorway, and lit crenellated parapet.
  let door = wood & "_door"
  result = Blueprint(name: "fortress_wall", width: 9, height: 5, depth: 3)
  for dx in 0..8:
    # Cobblestone ground foundation & threshold (dz=0 exterior, dz=1 wall, dz=2 interior)
    for dz in 0..2:
      result.addCell(dx, 0, dz, "cobblestone")
    # 3-block-tall solid wall at dz=1 with clear 1x2 doorway at dx=4, dy=1..2 and solid lintel at dy=3
    for dy in 1..3:
      if dx == 4 and dy in 1..2: continue
      let pillar = dx in [0, 3, 5, 8]
      result.addCell(dx, dy, 1, if pillar: "cobblestone" else: "stone_bricks")
    # 1-block outward anti-spider overhang lip on top of exterior face (dz=0, dy=3)
    result.addCell(dx, 3, 0, if dx in [0, 4, 8]: "cobblestone" else: "stone_bricks")
    # Lit parapet at dy=4 (torches + crenellations keep both overhang and ground bright)
    if dx in [0, 2, 4, 6, 8]:
      result.addCell(dx, 4, 1, "torch")
    else:
      result.addCell(dx, 4, 1, "stone_bricks")
  # Clear 1x2 wooden door at center (dy=1..2) so 1x2 players/bots pass cleanly while mobs are blocked
  result.addCell(4, 1, 1, door, "south")
  result.sortBlueprint()

proc pyramidBlueprint*(): Blueprint =
  ## Build a 9x6x9 stepped stone-brick pyramid trimmed with copper blocks, an open sanctum archway, and beacon torches.
  result = Blueprint(name: "pyramid", width: 9, height: 6, depth: 9)
  # Floor (dy = 0): cobblestone foundation with copper centerpiece & corners
  for dx in 0..8:
    for dz in 0..8:
      let copperInlay = (dx in [0, 8] and dz in [0, 8]) or (dx == 4 and dz == 4)
      result.addCell(dx, 0, dz, if copperInlay: "copper_block" else: "cobblestone")
  # Tier 1 outer stepped wall (dy = 1, 9x9 ring) with wide front doorway
  for dx in 0..8:
    for dz in 0..8:
      let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
      if not edge: continue
      if dz == 0 and dx in 3..5: continue
      let corner = (dx in [0, 8]) and (dz in [0, 8])
      result.addCell(dx, 1, dz, if corner: "copper_block" else: "stone_bricks")
  # Tier 2 stepped ring (dy = 2, 7x7 ring) with front entry arch + corner pedestal torches
  for dx in 1..7:
    for dz in 1..7:
      let edge = dx == 1 or dx == 7 or dz == 1 or dz == 7
      if not edge: continue
      if dz == 1 and dx == 4: continue
      let corner = (dx in [1, 7]) and (dz in [1, 7])
      result.addCell(dx, 2, dz, if corner: "copper_block" else: "stone_bricks")
  for (tx, tz) in [(0, 0), (8, 0), (0, 8), (8, 8)]:
    result.addCell(tx, 2, tz, "torch")
  # Tier 3 copper-trimmed ring (dy = 3, 5x5 ring)
  for dx in 2..6:
    for dz in 2..6:
      let edge = dx == 2 or dx == 6 or dz == 2 or dz == 6
      if not edge: continue
      let accent = (dx in [2, 6] and dz in [2, 6]) or dx == 4 or dz == 4
      result.addCell(dx, 3, dz, if accent: "copper_block" else: "stone_bricks")
  # Tier 4 cap (dy = 4, 3x3 solid cap)
  for dx in 3..5:
    for dz in 3..5:
      let center = dx == 4 and dz == 4
      result.addCell(dx, 4, dz, if center: "copper_block" else: "stone_bricks")
  # Tier 5 crowning copper apex + 4 beacon torches on cap corners
  result.addCell(4, 5, 4, "copper_block")
  for (tx, tz) in [(3, 3), (5, 3), (3, 5), (5, 5)]:
    result.addCell(tx, 5, tz, "torch")
  # Interior chamber torches
  result.addCell(2, 1, 4, "torch")
  result.addCell(6, 1, 4, "torch")
  result.sortBlueprint()

proc monumentBlueprint*(): Blueprint =
  ## Build a 7x6x7 stepped stone-brick and copper-trimmed obelisk monument with ceremonial plinth torches.
  result = Blueprint(name: "monument", width: 7, height: 6, depth: 7)
  # Base plaza (dy = 0, 7x7)
  for dx in 0..6:
    for dz in 0..6:
      let rim = dx == 0 or dx == 6 or dz == 0 or dz == 6
      result.addCell(dx, 0, dz, if rim: "cobblestone" else: "stone_bricks")
  # Stepped plinth (dy = 1, 5x5) + 4 outer plaza corner torches
  for dx in 1..5:
    for dz in 1..5:
      let corner = (dx in [1, 5]) and (dz in [1, 5])
      result.addCell(dx, 1, dz, if corner: "copper_block" else: "stone_bricks")
  for (tx, tz) in [(0, 0), (6, 0), (0, 6), (6, 6)]:
    result.addCell(tx, 1, tz, "torch")
  # Central obelisk shaft (dy = 2..4, 3x3) with copper mid-band at dy = 3
  for dy in 2..4:
    for dx in 2..4:
      for dz in 2..4:
        let isBand = dy == 3 and (dx == 3 or dz == 3)
        result.addCell(dx, dy, dz, if isBand: "copper_block" else: "stone_bricks")
  # Crowning copper monolith apex + corner torches (dy = 5)
  result.addCell(3, 5, 3, "copper_block")
  for (tx, tz) in [(2, 2), (4, 2), (2, 4), (4, 4)]:
    result.addCell(tx, 5, tz, "torch")
  result.sortBlueprint()

proc hangingGardenBlueprint*(wood = "spruce"): Blueprint =
  ## Build a 7x6x7 open-arch stone-brick pavilion supporting an elevated fenced garden terrace with planters and torches.
  let fence = wood & "_fence"
  let planks = wood & "_planks"
  let log = wood & "_log"
  result = Blueprint(name: "hanging_garden", width: 7, height: 6, depth: 7)
  # Ground patio (dy = 0, 7x7)
  for dx in 0..6:
    for dz in 0..6:
      let rim = dx == 0 or dx == 6 or dz == 0 or dz == 6
      result.addCell(dx, 0, dz, if rim: "cobblestone" else: "stone_bricks")
  # 4 corner columns (dy = 1..3) + archway lintels at dy = 3 + courtyard benches at dy = 1
  for dy in 1..3:
    for (cx, cz) in [(0, 0), (6, 0), (0, 6), (6, 6)]:
      result.addCell(cx, dy, cz, if dy == 2: log else: "stone_bricks")
  for dx in 1..5:
    result.addCell(dx, 3, 0, "stone_bricks")
    result.addCell(dx, 3, 6, "stone_bricks")
  for dz in 1..5:
    result.addCell(0, 3, dz, "stone_bricks")
    result.addCell(6, 3, dz, "stone_bricks")
  for dz in 2..4:
    result.addCell(1, 1, dz, planks)
    result.addCell(5, 1, dz, planks)
  result.addCell(3, 1, 3, "torch")
  # Elevated garden terrace deck (dy = 4): stone_bricks border + central 3x3 dirt planter bed
  for dx in 0..6:
    for dz in 0..6:
      let planter = dx in 2..4 and dz in 2..4
      result.addCell(dx, 4, dz, if planter: "dirt" else: "stone_bricks")
  # Terrace fence balustrade + corner copper finials/torches (dy = 5)
  for dx in 0..6:
    for dz in 0..6:
      let edge = dx == 0 or dx == 6 or dz == 0 or dz == 6
      if not edge: continue
      let corner = (dx in [0, 6]) and (dz in [0, 6])
      result.addCell(dx, 5, dz, if corner: "torch" else: fence)
  result.sortBlueprint()

proc watchtowerBlueprint*(wood = "spruce"): Blueprint =
  ## Build a 7x6x7 mob-proof, spider-proof stone-brick & timber guard tower:
  ## solid 5x5 enclosed walls with eye-level fence viewing slits on all 4 sides, 1x2 wooden door,
  ## Climb from inside to a lit, crenellated lookout with a one-block spider overhang.
  let door = wood & "_door"
  let log = wood & "_log"
  let fence = wood & "_fence"
  result = Blueprint(name: "watchtower", width: 7, height: 6, depth: 7)
  # Solid 5x5 cobblestone foundation (dx in 1..5, dz in 1..5) + front doorway step at (3, 0, 0).
  for dx in 1..5:
    for dz in 1..5:
      result.addCell(dx, 0, dz, "cobblestone")
  result.addCell(3, 0, 0, "cobblestone")
  # Enclosed 3-block-tall walls (dy = 1..3) with timber corners, 1x2 front door, and eye-level (dy = 2) fence slits on all 4 sides.
  for dy in 1..3:
    for dx in 1..5:
      for dz in 1..5:
        let edge = dx == 1 or dx == 5 or dz == 1 or dz == 5
        if not edge: continue
        if dz == 1 and dx == 3 and dy in 1..2: continue # 1x2 front doorway
        let corner = (dx in [1, 5]) and (dz in [1, 5])
        let isEyeSlit = dy == 2 and (
          (dz == 1 and dx in [2, 4]) or
          (dz == 5 and dx in [2, 4]) or
          ((dx == 1 or dx == 5) and dz == 3)
        )
        if isEyeSlit:
          result.addCell(dx, dy, dz, fence)
        else:
          result.addCell(dx, dy, dz, if corner: log else: "stone_bricks")
  # Continuous outward overhang with a ladder opening inside the tower.
  for dx in 0..6:
    for dz in 0..6:
      if (dx, dz) != (3, 4): result.addCell(dx, 4, dz, "stone_bricks")
  for dy in 1..4:
    result.addCell(3, dy, 4, "ladder", "north")
  # Lit crenellated parapet (dy = 5) on the 5x5 wall ring (100% reachable from interior floor).
  for dx in 1..5:
    for dz in 1..5:
      let edge = dx == 1 or dx == 5 or dz == 1 or dz == 5
      if not edge: continue
      let corner = (dx in [1, 5]) and (dz in [1, 5])
      if corner:
        result.addCell(dx, 5, dz, "torch")
      elif (dx + dz) mod 2 == 0:
        result.addCell(dx, 5, dz, "stone_bricks")
  result.addCell(3, 1, 1, door, "south")
  result.addCell(2, 1, 4, "torch")
  result.addCell(4, 1, 4, "torch")
  result.sortBlueprint()

proc fishingPierBlueprint*(wood = "spruce"): Blueprint =
  ## Build a 7x5x7 covered timber & stone lakeside gazebo/pier with railings, supply chest, and warm torches.
  let planks = wood & "_planks"
  let log = wood & "_log"
  let fence = wood & "_fence"
  result = Blueprint(name: "fishing_pier", width: 7, height: 5, depth: 7)
  for dx in 0..6:
    for dz in 0..6:
      let corner = (dx in [0, 6]) and (dz in [0, 6])
      result.addCell(dx, 0, dz, if corner: log else: planks)
  for dx in 0..6:
    for dz in 0..6:
      let edge = dx == 0 or dx == 6 or dz == 0 or dz == 6
      if not edge: continue
      let corner = (dx in [0, 6]) and (dz in [0, 6])
      if corner:
        for dy in 1..2:
          result.addCell(dx, dy, dz, log)
      elif not (dz == 0 and dx in 2..4):
        result.addCell(dx, 1, dz, fence)
  for dx in 0..6:
    for dz in 0..6:
      result.addCell(dx, 3, dz, planks)
  for dx in 1..5:
    for dz in 1..5:
      result.addCell(dx, 4, dz, "stone_bricks")
  result.addCell(1, 1, 3, "chest", "east")
  for (tx, tz) in [(0, 0), (6, 0), (0, 6), (6, 6)]:
    result.addCell(tx, 4, tz, "torch")
  result.sortBlueprint()

const
  AsciiMaxWidth* = 13
  AsciiMaxDepth* = 13
  AsciiMaxHeight* = 10
  AsciiMaxCells* = 450
  DisallowedBlueprintItems* = [
    "tnt", "lava", "lava_bucket", "fire", "soul_fire", "bedrock", "barrier",
    "command_block", "chain_command_block", "repeating_command_block",
    "structure_block", "structure_void", "jigsaw", "spawner",
    "end_portal_frame", "end_portal", "nether_portal", "water", "water_bucket"
  ]

proc sanitizeBlueprintItem*(raw: string): string =
  ## Normalize a Minecraft block/item id and reject unsafe or malformed names.
  var s = raw.strip().toLowerAscii()
  if s.startsWith("minecraft:"):
    s = s["minecraft:".len .. ^1]
  if s.len == 0 or s.len > 64:
    return ""
  for ch in s:
    if ch notin {'a'..'z', '0'..'9', '_'}:
      return ""
  if s in DisallowedBlueprintItems:
    return ""
  s

proc isAirBlueprintItem*(raw: string): bool =
  ## True for air block IDs that represent empty space and must never require carried inventory items.
  let clean = raw.strip().toLowerAscii()
  clean in ["air", "minecraft:air", "cave_air", "minecraft:cave_air", "void_air", "minecraft:void_air"]

proc parseAsciiBlueprint*(name: string, palette: Table[char, string],
    layers: seq[string]): tuple[ok: bool, bp: Blueprint, err: string] =
  ## Parse a layered 3D ASCII blueprint (layers[0] = dy=0, rows = dz, chars = dx) with strict safety caps.
  let cleanName = name.strip().toLowerAscii().replace(" ", "_")
  if cleanName.len == 0:
    return (false, Blueprint(), "blueprint name cannot be empty")
  if layers.len == 0 or layers.len > AsciiMaxHeight:
    return (false, Blueprint(), "layers count must be between 1 and " & $AsciiMaxHeight)
  var
    safePalette = initTable[char, string]()
    airSymbols: set[char] = {' ', '.'}
  for k, v in palette:
    if k in [' ', '.', '\t', '\r', '\n']:
      continue
    if isAirBlueprintItem(v):
      airSymbols.incl k
      continue
    let item = sanitizeBlueprintItem(v)
    if item == "":
      let lowered = v.strip().toLowerAscii().replace("minecraft:", "")
      if lowered in ["water", "flowing_water", "lava", "flowing_lava", "water_bucket", "lava_bucket", "bucket", "powder_snow_bucket"]:
        return (false, Blueprint(), "disallowed or invalid palette item for '" & $k & "': " & v & " (fluids cannot be placed in build_design—not even via buckets; use solid blocks like cobblestone, planks, glass, or stairs instead)")
      return (false, Blueprint(), "disallowed or invalid palette item for '" & $k & "': " & v)
    safePalette[k] = item
  var bp = Blueprint(name: if cleanName.startsWith("ascii:"): cleanName else: "ascii:" & cleanName)
  for dy, rawLayer in layers:
    let rows = rawLayer.replace("\r\n", "\n").replace("\r", "\n").split('\n')
    var dz = 0
    for row in rows:
      if rows.len > 1 and dz == 0 and row.len == 0:
        continue
      if dz >= AsciiMaxDepth:
        return (false, Blueprint(), "blueprint depth exceeds max " & $AsciiMaxDepth)
      if row.len > AsciiMaxWidth:
        return (false, Blueprint(), "blueprint width exceeds max " & $AsciiMaxWidth)
      for dx, ch in row:
        if ch in airSymbols:
          continue
        if ch notin safePalette:
          return (false, Blueprint(), "unknown ASCII symbol '" & $ch & "' at layer " & $dy)
        if bp.cells.len >= AsciiMaxCells:
          return (false, Blueprint(), "blueprint exceeds max " & $AsciiMaxCells & " blocks")
        bp.addCell(dx, dy, dz, safePalette[ch])
        bp.width = max(bp.width, dx + 1)
        bp.height = max(bp.height, dy + 1)
        bp.depth = max(bp.depth, dz + 1)
      inc dz
  if bp.cells.len == 0:
    return (false, Blueprint(), "ASCII blueprint contains no blocks")
  var grid = initTable[(int, int, int), string]()
  for c in bp.cells:
    grid[(c.dx, c.dy, c.dz)] = c.item
  var kept: seq[BlueprintCell]
  for c in bp.cells:
    if c.item.endsWith("_door"):
      if grid.getOrDefault((c.dx, c.dy - 1, c.dz)).endsWith("_door"):
        continue # Deduplicate explicit upper door half; placing lower half places both blocks.
      let above = grid.getOrDefault((c.dx, c.dy + 1, c.dz))
      if above.len > 0 and not above.endsWith("_door"):
        return (false, Blueprint(), "door '" & c.item & "' at (" & $c.dx & "," & $c.dy & "," & $c.dz & ") is blocked overhead by '" & above & "' at layer " & $(c.dy + 1) & " (doors are 2 blocks tall; leave the cell above a door empty)")
    kept.add c
  bp.cells = kept
  bp.sortBlueprint()
  (true, bp, "")

proc resolveBlueprint*(kind: string, wood = "oak"): Blueprint =
  ## Map a friendly building kind name to one of the built-in blueprints.
  let k = kind.strip().toLowerAscii().replace(" ", "_")
  if "bunker" in k or "shelter" in k or "outpost" in k:
    netherBunkerBlueprint(wood)
  elif "pyramid" in k or "ziggurat" in k or "temple" in k:
    pyramidBlueprint()
  elif "monument" in k or "obelisk" in k or "statue" in k or "shrine" in k:
    monumentBlueprint()
  elif "hanging_garden" in k or "garden" in k or "pavilion" in k or "gazebo" in k:
    hangingGardenBlueprint(wood)
  elif "fishing_pier" in k or "pier" in k or "dock" in k:
    fishingPierBlueprint(wood)
  elif "watchtower" in k or "lookout" in k or k == "tower":
    watchtowerBlueprint(wood)
  elif "fortress_wall" in k or "castle_wall" in k or "perimeter_wall" in k or "mob_proof_wall" in k or "spider_wall" in k or k == "wall":
    fortressWallBlueprint(wood)
  elif "stone_storage" in k or "storage_hall" in k or "vault" in k or "grand_storage" in k:
    stoneStorageHallBlueprint(wood)
  elif "fortress" in k or "castle" in k or "keep" in k:
    fortressKeepBlueprint(wood)
  elif "portal" in k or "nether" in k:
    netherPortalBlueprint()
  elif "coop" in k or "chicken" in k or "rabbit" in k:
    coopBlueprint(wood)
  elif "pasture" in k or "pen" in k or "barn" in k or "livestock" in k:
    pastureBlueprint(wood)
  elif "enchant" in k or "library" in k:
    enchantingBuildingBlueprint(wood)
  elif "storage" in k or "shed" in k or "warehouse" in k:
    storageBuildingBlueprint(wood)
  elif "craft" in k or "workshop" in k or "smith" in k:
    craftingBuildingBlueprint(wood)
  elif "large" in k or "big" in k or "cabin" in k or "mansion" in k or "expand" in k:
    largeHouseBlueprint(wood)
  else:
    houseBlueprint(wood)

proc entranceDir*(facing: int): tuple[dx, dz: int] =
  ## Unit outward direction of the building entrance for facing 0=N(-Z), 1=E(+X), 2=S(+Z), 3=W(-X).
  case facing mod 4
  of 1: (1, 0)
  of 2: (0, 1)
  of 3: (-1, 0)
  else: (0, -1)

proc rotateFacing*(facing: string, rot: int): string =
  ## Rotate a cardinal facing string clockwise by `rot` quarter-turns (0=N, 1=E, 2=S, 3=W).
  if facing == "": return ""
  const dirs = ["north", "east", "south", "west"]
  let idx = dirs.find(facing)
  if idx < 0: return facing
  dirs[(idx + ((rot mod 4) + 4)) mod 4]

proc rotateBlueprint*(bp: Blueprint, facing: int): Blueprint =
  ## Rotate a north-facing (dz=0) blueprint to face 0=N(-Z), 1=E(+X), 2=S(+Z), or 3=W(-X).
  let f = ((facing mod 4) + 4) mod 4
  if f == 0:
    return bp
  let swapDims = (f == 1 or f == 3)
  result = Blueprint(
    name: bp.name,
    width: (if swapDims: bp.depth else: bp.width),
    height: bp.height,
    depth: (if swapDims: bp.width else: bp.depth)
  )
  for cell in bp.cells:
    var nx, nz: int
    case f
    of 1:
      # North (-Z) becomes East (+X)
      nx = bp.depth - 1 - cell.dz
      nz = cell.dx
    of 2:
      # North (-Z) becomes South (+Z)
      nx = bp.width - 1 - cell.dx
      nz = bp.depth - 1 - cell.dz
    of 3:
      # North (-Z) becomes West (-X)
      nx = cell.dz
      nz = bp.width - 1 - cell.dx
    else:
      nx = cell.dx
      nz = cell.dz
    result.addCell(nx, cell.dy, nz, cell.item, rotateFacing(cell.facing, f))
  result.sortBlueprint()

proc entranceCenter*(bp: Blueprint, facing: int): tuple[dx, dz: int] =
  ## Local (dx, dz) of the entrance doorway center on the rotated footprint edge.
  case ((facing mod 4) + 4) mod 4
  of 1: (bp.width - 1, bp.depth div 2)
  of 2: (bp.width div 2, bp.depth - 1)
  of 3: (0, bp.depth div 2)
  else: (bp.width div 2, 0)

proc outdoorFixture*(bp: Blueprint): bool =
  ## A compact post or marker has no interior threshold to cross.
  if min(bp.width, bp.depth) != 1 or max(bp.width, bp.depth) > 3: return false
  for cell in bp.cells:
    if cell.item.endsWith("_door") or cell.item.endsWith("_fence_gate"): return false
  true

proc authoredEntrances*(bp: Blueprint): set[0..3] =
  ## Find entrances in the authored orientation and reject enclosed rooms with no route inside.
  if bp.width < 3 or bp.depth < 3 or bp.height < 3: return
  var cells: Table[tuple[x, y, z: int], string]
  for cell in bp.cells: cells[(cell.dx, cell.dy, cell.dz)] = cell.item
  template clear(x, y, z: int): bool =
    let item = cells.getOrDefault((x, y, z))
    item in ["", "torch", "wall_torch", "soul_torch", "soul_wall_torch", "lever"] or
      item.endsWith("_sign") or item.endsWith("_carpet") or item.endsWith("_pressure_plate") or
      item.endsWith("_button") or item.endsWith("_banner")
  proc covered(x, z: int): bool =
    for y in 2..<bp.height:
      if cells.getOrDefault((x, y, z)) notin ["", "torch", "wall_torch", "soul_torch",
          "lantern", "soul_lantern", "campfire", "flower_pot"]:
        return true
  let cx = bp.width div 2
  let cz = bp.depth div 2
  if (cx, 0, cz) notin cells or not covered(cx, cz): return
  for facing in 0..3:
    let (x, z) = bp.entranceCenter(facing)
    let (dx, dz) = entranceDir(facing)
    let edgeLen = if facing mod 2 == 0: bp.width else: bp.depth
    let half = max(1, (edgeLen - 1) div 2)
    for side in -half..half:
      let ax = x - dz * side
      let az = z + dx * side
      if ax notin 0..<bp.width or az notin 0..<bp.depth: continue
      if ax - dx notin 0..<bp.width or az - dz notin 0..<bp.depth: continue
      let feet = cells.getOrDefault((ax, 1, az))
      if (ax, 0, az) in cells and (clear(ax, 1, az) or feet.endsWith("_door")) and clear(ax, 2, az) and
          clear(ax - dx, 1, az - dz) and clear(ax - dx, 2, az - dz): result.incl facing
  if result.len == 0:
    proc closestDoorwayFix(): string =
      var bestIssues: seq[string] = @[]
      var bestKey = (high(int), high(int), high(int))
      for facing in 0..3:
        let (x, z) = bp.entranceCenter(facing)
        let (dx, dz) = entranceDir(facing)
        let edgeLen = if facing mod 2 == 0: bp.width else: bp.depth
        let half = max(1, (edgeLen - 1) div 2)
        for side in -half..half:
          let ax = x - dz * side
          let az = z + dx * side
          let ix = ax - dx
          let iz = az - dz
          if ax notin 0..<bp.width or az notin 0..<bp.depth: continue
          if ix notin 0..<bp.width or iz notin 0..<bp.depth: continue
          var issues: seq[string] = @[]
          if (ax, 0, az) notin cells:
            issues.add("missing floor at layer 1 row " & $(az + 1) & " col " & $(ax + 1))
          let e1 = cells.getOrDefault((ax, 1, az))
          if not (clear(ax, 1, az) or e1.endsWith("_door")):
            issues.add("layer 2 row " & $(az + 1) & " col " & $(ax + 1) & " (" & e1 & ")")
          if not clear(ax, 2, az):
            issues.add("layer 3 row " & $(az + 1) & " col " & $(ax + 1) & " (" & cells.getOrDefault((ax, 2, az)) & ")")
          if not clear(ix, 1, iz):
            issues.add("layer 2 row " & $(iz + 1) & " col " & $(ix + 1) & " (" & cells.getOrDefault((ix, 1, iz)) & ")")
          if not clear(ix, 2, iz):
            issues.add("layer 3 row " & $(iz + 1) & " col " & $(ix + 1) & " (" & cells.getOrDefault((ix, 2, iz)) & ")")
          let key = (issues.len, abs(side), facing)
          if issues.len > 0 and key < bestKey:
            bestKey = key
            bestIssues = issues
      if bestIssues.len > 0:
        return " Closest doorway fix (1-based): clear/fix " & bestIssues.join(", ") & "."
      ""
    let c1 = cells.getOrDefault((cx, 1, cz))
    let c2 = cells.getOrDefault((cx, 2, cz))
    var reason = ""
    if not clear(cx, 1, cz) or not clear(cx, 2, cz):
      var blockers: seq[string] = @[]
      if not clear(cx, 1, cz): blockers.add(c1)
      if not clear(cx, 2, cz): blockers.add(c2)
      reason = "blocking block(s) at (" & $cx & ", 1..2, " & $cz & "): " & blockers.join(", ") & ". "
      if bp.height <= 3:
        # #228: on a height-3 roofed blueprint dy=2 IS the roof, so clearing dy=1..2 is impossible.
        reason &= "A roofed design needs at least 4 layers (floor at layer 1/dy=0, 2 blocks of open headroom at layers 2-3/dy=1..2, roof at layer 4+/dy=3+); raise the roof to layer 4+ or omit the roof."
      elif c1 in ["lantern", "soul_lantern"] or c2 in ["lantern", "soul_lantern"]:
        # #240: a lantern hanging in the center walk column blocks the 2-block headroom.
        reason &= "A lantern at dy=1..2 blocks 2-block walking headroom—move the lantern off the center walk tile (e.g. onto an outer post/corner) or raise the roof to >=5 layers and hang it at layer 4/dy=3."
      elif bp.width <= 3 and bp.depth <= 3:
        reason &= "On a 3x3 roofed footprint, leave center dy=1..2 open (or use 5x5 for a center well/pedestal)."
      elif bp.width <= 3 or bp.depth <= 3:
        reason &= "On a narrow " & $bp.width & "x" & $bp.depth & " roofed footprint, leave at least one edge column and its inner cell clear at dy=1..2."
      else:
        reason &= "At least one edge needs floor at dy=0 and clear air (or a door at dy=1) at dy=1..2 on both the edge and one block inside." & closestDoorwayFix()
    else:
      if bp.height <= 3:
        # #228: defensive mirror of the blocked-center height-3 guidance.
        reason = "A roofed design needs at least 4 layers (floor at layer 1/dy=0, 2 blocks of open headroom at layers 2-3/dy=1..2, roof at layer 4+/dy=3+); raise the roof to layer 4+ or omit the roof."
      else:
        reason = "At least one edge needs floor at dy=0 and clear air (or a door at dy=1) at dy=1..2 on both the edge and one block inside." & closestDoorwayFix()
    raise newException(ValueError,
      "Leave two full blocks of headroom at the entrance and through to the floor under the roof. " &
      "Design is " & $bp.width & "x" & $bp.depth & " footprint, " & $bp.height & " tall; " & reason)

proc prepareAuthoredBlueprint*(bp: Blueprint): Blueprint =
  ## Align the entry north before automatic site search rotates the plan.
  let entrances = bp.authoredEntrances()
  if entrances.len > 0 and 0 notin entrances:
    for facing in entrances: return rotateBlueprint(bp, (4 - facing) mod 4)
  bp

proc entranceApron*(bp: Blueprint, facing: int, depth = 2): seq[tuple[dx, dz: int]] =
  ## Local (dx, dz) coordinates covering a three-wide apron directly outside the entrance.
  let c = entranceCenter(bp, facing)
  let d = entranceDir(facing)
  let perpX = -d.dz
  let perpZ = d.dx
  for step in 1 .. depth:
    for side in -1 .. 1:
      result.add (c.dx + d.dx * step + perpX * side, c.dz + d.dz * step + perpZ * side)

proc materialCounts*(bp: Blueprint): OrderedTable[string, int] =
  ## Count total blocks required per item ID for a blueprint (never counting air spaces).
  for cell in bp.cells:
    if isAirBlueprintItem(cell.item):
      continue
    result[cell.item] = result.getOrDefault(cell.item) + 1
