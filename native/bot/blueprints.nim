## Clean survival blueprints for demo buildings (house, crafting building, storage building).
## Custom blueprints from Lua/LLM share the exact same cell list format.

import
  std/[algorithm, strutils, tables],
  ./types

proc addCell(bp: var Blueprint, dx, dy, dz: int, item: string, facing = "") =
  ## Append one block placement cell to a blueprint.
  bp.cells.add BlueprintCell(dx: dx, dy: dy, dz: dz, item: item, facing: facing)

proc sortBlueprint*(bp: var Blueprint) =
  ## Order cells bottom-to-top, roof outer-ring before interior, and doors last so the entrance stays open.
  let w = bp.width
  let h = bp.height
  let d = bp.depth
  proc layerRank(c: BlueprintCell): int =
    if c.item.endsWith("_door"): 100
    elif c.item == "torch": 99
    else: c.dy

  proc priority(c: BlueprintCell): int =
    if c.item in ["chest", "crafting_table", "furnace"]: return 1
    if c.dy >= h - 2 and h >= 4:
      # Roof layers: place outer ring first so interior roof cells always have an adjacent support block.
      let onEdge = c.dx == 0 or c.dx == w - 1 or c.dz == 0 or c.dz == d - 1
      return (if onEdge: 0 else: 2)
    0

  bp.cells.sort(proc(a, b: BlueprintCell): int =
    result = cmp(layerRank(a), layerRank(b))
    if result != 0: return
    result = cmp(priority(a), priority(b))
    if result != 0: return
    result = cmp(a.dz, b.dz)
    if result != 0: return
    result = cmp(a.dx, b.dx)
  )

proc houseBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x5x5 framed wooden survival cabin with log corner beams, windows, peaked roof, door, and optional torch.
  let planks = wood & "_planks"
  let log = wood & "_log"
  let door = wood & "_door"
  result = Blueprint(name: "house", width: 5, height: 5, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Walls (dy = 1..2) with timber-frame corner logs, front door at (2, 1..2, 0), and side/back windows
  for dy in 1..2:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx == 2: continue # doorway
        if dy == 2 and ((dx == 0 or dx == 4) and dz == 2): continue # side windows
        if dy == 2 and dz == 4 and dx == 2: continue # back window
        let isCorner = (dx == 0 or dx == 4) and (dz == 0 or dz == 4)
        result.addCell(dx, dy, dz, if isCorner: log else: planks)
  # Door at front center (dy = 1; vanilla door occupies dy=1 and dy=2)
  result.addCell(2, 1, 0, door, "south")
  # Roof deck (dy = 3) + peaked ridge cap (dy = 4)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, planks)
  for dx in 1..3:
    for dz in 1..3:
      result.addCell(dx, 4, dz, planks)
  # Optional interior floor torch (placed if carried)
  result.addCell(2, 1, 3, "torch")
  result.sortBlueprint()

proc craftingBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x5x5 timber-framed crafting workshop with log pillars, cobble hearth/chimney, peaked roof, and stations.
  let planks = wood & "_planks"
  let log = wood & "_log"
  result = Blueprint(name: "crafting_building", width: 5, height: 5, depth: 5)
  # Floor (dy = 0) with cobblestone hearth directly under the furnace at (3, 0, 3)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, if dx == 3 and dz == 3: "cobblestone" else: planks)
  # Timber corner pillars + back wall + low side walls (dy = 1..2)
  for dy in 1..2:
    for (dx, dz) in [(0, 0), (4, 0), (0, 4), (4, 4)]:
      result.addCell(dx, dy, dz, log)
    for dx in 1..3:
      result.addCell(dx, dy, 4, planks)
    if dy == 1:
      for dz in 1..3:
        result.addCell(0, dy, dz, planks)
        result.addCell(4, dy, dz, planks)
  # Roof deck (dy = 3) + peaked cap (dy = 4) + cobblestone chimney cap over furnace
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, planks)
  for dx in 1..3:
    for dz in 1..3:
      result.addCell(dx, 4, dz, planks)
  result.addCell(3, 4, 4, "cobblestone")
  # Stations along back wall (dy = 1) facing north into the room
  result.addCell(1, 1, 3, "crafting_table")
  result.addCell(2, 1, 3, "chest", "north")
  result.addCell(3, 1, 3, "furnace", "north")
  result.sortBlueprint()

proc storageBuildingBlueprint*(wood = "oak"): Blueprint =
  ## Build a 5x5x5 covered storage barn with entrance log trim, peaked roof cap, and two paired double chests.
  let planks = wood & "_planks"
  let log = wood & "_log"
  result = Blueprint(name: "storage_building", width: 5, height: 5, depth: 5)
  # Floor (dy = 0)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 0, dz, planks)
  # Walls (dy = 1..2) with wide 3-block front entrance (dz = 0, dx = 1..3), log base accents, and windows
  for dy in 1..2:
    for dx in 0..4:
      for dz in 0..4:
        let edge = dx == 0 or dx == 4 or dz == 0 or dz == 4
        if not edge: continue
        if dz == 0 and dx in 1..3: continue # open 3-wide front entrance
        if dy == 2 and ((dx == 0 or dx == 4) and dz == 2): continue # side windows
        if dy == 2 and dz == 4 and dx == 2: continue # back window
        let frontBaseAccent = dy == 1 and dz == 0 and (dx == 0 or dx == 4)
        result.addCell(dx, dy, dz, if frontBaseAccent: log else: planks)
  # Roof deck (dy = 3) + peaked cap (dy = 4)
  for dx in 0..4:
    for dz in 0..4:
      result.addCell(dx, 3, dz, planks)
  for dx in 1..3:
    for dz in 1..3:
      result.addCell(dx, 4, dz, planks)
  # Two proper paired double chests along left and right interior walls, leaving the center aisle open
  result.addCell(1, 1, 2, "chest", "east")
  result.addCell(1, 1, 3, "chest", "east")
  result.addCell(3, 1, 2, "chest", "west")
  result.addCell(3, 1, 3, "chest", "west")
  # Optional torch on back center floor (placed only if bot carries a torch)
  result.addCell(2, 1, 3, "torch")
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
  # Walls (dy = 1..3) with wide 3-block front entrance (dz = 0, dx = 2..4, dy = 1..2) and windows
  for dy in 1..3:
    for dx in 0..6:
      for dz in 0..6:
        let edge = dx == 0 or dx == 6 or dz == 0 or dz == 6
        if not edge: continue
        if dz == 0 and dx in 2..4 and dy in 1..2: continue # 3-wide front doorway
        if dy == 2 and (dx == 0 or dx == 6) and dz in [2, 4]: continue # side windows
        if dy == 2 and dz == 6 and dx in [2, 4]: continue # back windows
        result.addCell(dx, dy, dz, planks)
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
  ## Build a 9x6x9 fireproof, zombie-proof stone-brick storage vault with cobblestone buttresses,
  ## double doors, arrow-slit windows, 12 organized chests (6 double chests), crafting table,
  ## furnace, crenellated roof battlements, and full interior + roof torch lighting.
  let door = wood & "_door"
  result = Blueprint(name: "stone_storage_hall", width: 9, height: 6, depth: 9)
  # Floor (dy = 0): cobblestone perimeter rim + stone_bricks interior floor
  for dx in 0..8:
    for dz in 0..8:
      let rim = dx == 0 or dx == 8 or dz == 0 or dz == 8
      result.addCell(dx, 0, dz, if rim: "cobblestone" else: "stone_bricks")
  # Walls (dy = 1..3): stone_bricks with cobblestone corner pillars, 2-wide door archway, and 1-wide arrow slits
  for dy in 1..3:
    for dx in 0..8:
      for dz in 0..8:
        let edge = dx == 0 or dx == 8 or dz == 0 or dz == 8
        if not edge: continue
        if dz == 0 and dx in [4] and dy in 1..2: continue # zombie-proof single front doorway
        if dy == 2 and (dx == 0 or dx == 8) and dz in [3, 5]: continue # narrow side arrow slits
        if dy == 2 and dz == 8 and dx in [3, 5]: continue # narrow back arrow slits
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

proc fortressWallBlueprint*(): Blueprint =
  ## Build a 9x5x3 zombie-proof stone-brick fortress curtain wall segment with crenellations and parapet torches.
  result = Blueprint(name: "fortress_wall", width: 9, height: 5, depth: 3)
  for dx in 0..8:
    for dz in 0..2:
      result.addCell(dx, 0, dz, "cobblestone")
    for dy in 1..3:
      result.addCell(dx, dy, 1, if dx in [0, 4, 8]: "cobblestone" else: "stone_bricks")
    if dx in [0, 4, 8]:
      result.addCell(dx, 4, 1, "torch")
    elif dx mod 2 == 1:
      result.addCell(dx, 4, 1, "stone_bricks")
  result.sortBlueprint()

proc resolveBlueprint*(kind: string, wood = "oak"): Blueprint =
  ## Map a friendly building kind name to one of the built-in blueprints.
  let k = kind.strip().toLowerAscii().replace(" ", "_")
  if "bunker" in k or "shelter" in k or "outpost" in k:
    netherBunkerBlueprint(wood)
  elif "fortress_wall" in k or "castle_wall" in k or "perimeter_wall" in k or k == "wall":
    fortressWallBlueprint()
  elif "stone_storage" in k or "storage_hall" in k or "vault" in k or "grand_storage" in k:
    stoneStorageHallBlueprint(wood)
  elif "fortress" in k or "castle" in k or "keep" in k or "watchtower" in k:
    fortressKeepBlueprint(wood)
  elif "portal" in k or "nether" in k:
    netherPortalBlueprint()
  elif "pasture" in k or "pen" in k or "barn" in k or "livestock" in k:
    pastureBlueprint(wood)
  elif "enchant" in k or "library" in k:
    enchantingBuildingBlueprint(wood)
  elif "storage" in k or "shed" in k or "warehouse" in k:
    storageBuildingBlueprint(wood)
  elif "craft" in k or "workshop" in k or "smith" in k:
    craftingBuildingBlueprint(wood)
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

proc entranceApron*(bp: Blueprint, facing: int): seq[tuple[dx, dz: int]] =
  ## Local (dx, dz) coordinates covering a 3-wide, 2-deep clear apron directly outside the entrance.
  let c = entranceCenter(bp, facing)
  let d = entranceDir(facing)
  let perpX = -d.dz
  let perpZ = d.dx
  for step in 1 .. 2:
    for side in -1 .. 1:
      result.add (c.dx + d.dx * step + perpX * side, c.dz + d.dz * step + perpZ * side)

proc materialCounts*(bp: Blueprint): OrderedTable[string, int] =
  ## Count total blocks required per item ID for a blueprint.
  for cell in bp.cells:
    result[cell.item] = result.getOrDefault(cell.item) + 1
