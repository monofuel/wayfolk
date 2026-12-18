## Hull-driven terrain-conforming perimeter wall generator (#88, #112, #113).
## Computes the base outer bounding hull, traces every wall column down through
## air/snow/water/ice to verified solid ground/riverbed, builds consistent
## stone-brick curtain walls with outward anti-spider overhang and lit parapets,
## cuts flush 3-wide lit road gates, and detects obsolete interior wall segments.

import
  std/[algorithm, options, sets, strutils, tables],
  ./[blueprints, types]

const
  WallMinMargin* = 4
  WallDefaultMargin* = 5
  WallMinHeight* = 4
  WallProbeDown* = 12
  WallProbeUp* = 6

proc computeBaseHull*(anchors: seq[BlockPos], margin = WallDefaultMargin): BaseHull =
  ## Compute the outer axis-aligned bounding hull around all active buildings,
  ## farms, and animal pastures plus a configurable yard margin (4-6 blocks).
  if anchors.len == 0:
    return BaseHull(minX: -margin, maxX: margin, minZ: -margin, maxZ: margin)
  let pad = max(WallMinMargin, margin)
  result = BaseHull(
    minX: anchors[0].x, maxX: anchors[0].x,
    minZ: anchors[0].z, maxZ: anchors[0].z
  )
  for p in anchors:
    if p.x < result.minX: result.minX = p.x
    if p.x > result.maxX: result.maxX = p.x
    if p.z < result.minZ: result.minZ = p.z
    if p.z > result.maxZ: result.maxZ = p.z
  result.minX -= pad
  result.maxX += pad
  result.minZ -= pad
  result.maxZ += pad

proc passableCover(name: string): bool =
  ## Non-structural cover that perimeter wall footings must extend through.
  name in ["", "air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern",
    "large_fern", "water", "ice", "packed_ice", "blue_ice", "kelp", "seagrass",
    "tall_seagrass", "lily_pad", "vine"] or name.endsWith("_leaves")

proc wallGround(name: string): bool =
  ## Natural solid ground or riverbed suitable for perimeter wall footings (#112).
  name in ["dirt", "grass_block", "coarse_dirt", "rooted_dirt", "podzol", "mud",
    "stone", "cobblestone", "deepslate", "cobbled_deepslate", "andesite", "diorite",
    "granite", "tuff", "sand", "red_sand", "gravel", "clay", "sandstone", "terracotta",
    "netherrack", "mycelium", "snow_block"]

proc groundSurfaceY*(terrain: Table[BlockPos, string], x, z, refY: int,
    minY = refY - WallProbeDown, maxY = refY + WallProbeUp): Option[int] =
  ## Locate the highest solid natural ground or riverbed block at (x, z) backed
  ## by solid support underneath, descending cleanly through water and ice (#112).
  for y in countdown(maxY, minY):
    let b = terrain.getOrDefault((x, y, z), "")
    if passableCover(b): continue
    if wallGround(b) and wallGround(terrain.getOrDefault((x, y - 1, z), "")):
      return some(y)
    # Non-ground obstacle (e.g. air pocket beneath ice/crust): keep probing down.
  none(int)

proc wallBasis(facing: int): tuple[alongX, alongZ, outX, outZ: int, doorFacing: string] =
  ## Return unit axis along the wall, outward exterior normal, and gate door facing.
  ## Matches blueprints.entranceDir: 0=North (-Z out), 1=East (+X out), 2=South (+Z out), 3=West (-X out).
  case ((facing mod 4) + 4) mod 4
  of 0: (1, 0, 0, -1, "north")
  of 1: (0, 1, 1, 0, "east")
  of 2: (1, 0, 0, 1, "south")
  else: (0, 1, -1, 0, "west")

proc buildPerimeterWallSegment*(origin: BlockPos, length, facing: int,
    terrain: Table[BlockPos, string], roadCrossings: seq[int] = @[],
    wood = "spruce", minHeight = WallMinHeight): Blueprint =
  ## Generate a terrain-conforming column-by-column perimeter wall blueprint (#113).
  ## Origin sits at column 0's reference ground level on the wall centerline:
  ## - Every column extends solidly from real ground/riverbed (dy < 0 if depressed/river)
  ##   up to max(origin.y + minHeight, groundY + 1 + minHeight).
  ## - Includes a 1-block outward anti-spider overhang lip and lit parapet.
  ## - Cuts flush 3-wide lit gates with a wooden door wherever roadCrossings cross.
  let
    n = max(3, length)
    basis = wallBasis(facing)
    doorItem = wood & "_door"
  var gateSet = initHashSet[int]()
  for cx in roadCrossings:
    if cx >= 1 and cx <= n - 2:
      gateSet.incl cx

  # Compute local blueprint bounds so all (dx, dz) coordinates remain non-negative.
  var
    minLx = 0
    maxLx = 0
    minLz = 0
    maxLz = 0
    maxDy = minHeight
  for i in 0 ..< n:
    for side in [-1, 0, 1]:
      let
        lx = i * basis.alongX + side * basis.outX
        lz = i * basis.alongZ + side * basis.outZ
      if lx < minLx: minLx = lx
      if lx > maxLx: maxLx = lx
      if lz < minLz: minLz = lz
      if lz > maxLz: maxLz = lz

  var cells: seq[BlueprintCell]
  var seen = initHashSet[(int, int, int)]()
  proc put(lx, dy, lz: int, item: string, face = "") =
    let
      dx = lx - minLx
      dz = lz - minLz
    if (dx, dy, dz) in seen: return
    seen.incl (dx, dy, dz)
    cells.add BlueprintCell(dx: dx, dy: dy, dz: dz, item: item, facing: face)
    if dy > maxDy: maxDy = dy

  for i in 0 ..< n:
    let
      lx = i * basis.alongX
      lz = i * basis.alongZ
      wx = origin.x + lx - minLx
      wz = origin.z + lz - minLz
      gOpt = groundSurfaceY(terrain, wx, wz, origin.y)
      gY = if gOpt.isSome: gOpt.get() else: origin.y - 1
      baseDy = gY + 1 - origin.y
      topDy = max(minHeight, baseDy + minHeight)
      inGateCenter = i in gateSet
      inGateFlank = (i - 1) in gateSet or (i + 1) in gateSet
      isGateOpening = inGateCenter or inGateFlank
      isPillar = i == 0 or i == n - 1 or (i mod 4 == 0) or
        ((i - 2) in gateSet) or ((i + 2) in gateSet)

    # 1. Grounded foundation down to verified riverbed/ground (through slopes, water, ice).
    if baseDy < 0:
      for dy in baseDy ..< 0:
        put(lx, dy, lz, "cobblestone")
        if isGateOpening:
          put(lx + basis.outX, dy, lz + basis.outZ, "cobblestone")
          put(lx - basis.outX, dy, lz - basis.outZ, "cobblestone")
    # Solid ground-level sill along wall & gate threshold (including 1-block interior/exterior aprons at gates).
    put(lx, 0, lz, "cobblestone")
    if isGateOpening:
      put(lx + basis.outX, 0, lz + basis.outZ, "cobblestone")
      put(lx - basis.outX, 0, lz - basis.outZ, "cobblestone")

    # 2. Curtain wall body (dy = 1 .. topDy - 1).
    for dy in 1 ..< topDy:
      if isGateOpening and dy in 1..2:
        if inGateCenter and dy == 1:
          put(lx, 1, lz, doorItem, basis.doorFacing)
        elif inGateFlank and dy == 1:
          # Solid 1-high side posts or double-door flanking keep mobs out while keeping 3-wide visual arch.
          put(lx, 1, lz, "stone_bricks")
        elif inGateFlank and dy == 2:
          put(lx, 2, lz, wood & "_fence")
        continue
      put(lx, dy, lz, if isPillar: "cobblestone" else: "stone_bricks")

    # 3. Outward 1-block anti-spider overhang lip at topDy - 1 on exterior face.
    let lipLx = lx + basis.outX
    let lipLz = lz + basis.outZ
    put(lipLx, topDy - 1, lipLz, if isPillar or inGateCenter: "cobblestone" else: "stone_bricks")
    # Gate archway exterior + interior torches keep the 3-wide road crossing brightly lit.
    if inGateCenter:
      put(lipLx, topDy, lipLz, "torch")
      put(lx - basis.outX, topDy - 1, lz - basis.outZ, "stone_bricks")
      put(lx - basis.outX, topDy, lz - basis.outZ, "torch")

    # 4. Lit crenellated parapet at topDy.
    if i == 0 or i == n - 1 or (i mod 4 == 0) or inGateCenter:
      put(lx, topDy, lz, "torch")
    elif i mod 2 == 0:
      put(lx, topDy, lz, "stone_bricks")

  result = Blueprint(
    name: "perimeter_wall",
    width: maxLx - minLx + 1,
    height: maxDy + 1,
    depth: maxLz - minLz + 1,
    cells: cells
  )
  result.sortBlueprint()

proc wallMasonry(name: string): bool =
  ## Masonry blocks characteristic of perimeter curtain walls.
  name in ["cobblestone", "stone_bricks", "cobbled_deepslate", "deepslate_bricks",
    "mossy_cobblestone", "mossy_stone_bricks"]

proc settlementEvidence(name: string): bool =
  ## Built structures, walls, roads, pens, or stations proving a side is active interior settlement.
  if name.len == 0: return false
  wallMasonry(name) or name.endsWith("_planks") or name.endsWith("_slab") or
    name.endsWith("_stairs") or name.endsWith("_door") or name.endsWith("_fence") or
    name.endsWith("_fence_gate") or name.endsWith("_bed") or
    name in ["dirt_path", "chest", "trapped_chest", "barrel", "furnace",
      "blast_furnace", "smoker", "crafting_table", "enchanting_table", "bookshelf", "farmland"]

proc isRoofedBuildingWall(blocks: Table[BlockPos, string], p: BlockPos, ewLine: bool): bool =
  ## True when either side has a >=2-block-deep roof spanning away from the wall
  ## (distinguishing real building walls from freestanding 1-thick curtain walls with 1-block overhang lips).
  for side in [-1, 1]:
    for roofDy in [2, 3, 4]:
      let
        p1 = if ewLine: (p.x, p.y + roofDy, p.z + side) else: (p.x + side, p.y + roofDy, p.z)
        p2 = if ewLine: (p.x, p.y + roofDy, p.z + side * 2) else: (p.x + side * 2, p.y + roofDy, p.z)
        b1 = blocks.getOrDefault(p1, "")
        b2 = blocks.getOrDefault(p2, "")
      if b1 notin ["", "air", "cave_air", "snow", "torch", "wall_torch"] and
          b2 notin ["", "air", "cave_air", "snow", "torch", "wall_torch"]:
        return true
  false

proc hasTwoSidedSettlement(blocks: Table[BlockPos, string], p: BlockPos, ewLine: bool): bool =
  ## True only when BOTH perpendicular sides strictly beyond p (>=3 blocks out, aligned within
  ## +-1 laterally so adjacent corner returns of the same exterior wall never match) contain
  ## >=2 settlement blocks. Prevents exterior walls (including L-shaped hulls and step-outs)
  ## from ever being misclassified as obsolete interior walls (#88).
  var negCount = 0
  var posCount = 0
  for q, name in blocks:
    if not settlementEvidence(name): continue
    if abs(q.y - p.y) > 3: continue
    if ewLine:
      if abs(q.x - p.x) > 1: continue
      if q.z <= p.z - 3: inc negCount
      elif q.z >= p.z + 3: inc posCount
    else:
      if abs(q.z - p.z) > 1: continue
      if q.x <= p.x - 3: inc negCount
      elif q.x >= p.x + 3: inc posCount
    if negCount >= 2 and posCount >= 2: return true
  negCount >= 2 and posCount >= 2

proc findObsoleteInteriorWalls*(blocks: Table[BlockPos, string], hull: BaseHull,
    protectedCenters: seq[BlockPos], floorY: int): seq[BlockPos] =
  ## Detect obsolete 1-thick masonry wall columns sitting strictly inside the
  ## unpadded expanded base hull (such as an old curtain wall slicing through a pasture
  ## or blocking a guard tower doorway) while preserving exterior walls and building shells (#88, #117).
  let
    innerMinX = hull.minX + 3
    innerMaxX = hull.maxX - 3
    innerMinZ = hull.minZ + 3
    innerMaxZ = hull.maxZ - 3
  if innerMinX > innerMaxX or innerMinZ > innerMaxZ: return

  for p, b in blocks:
    if p.y != floorY + 1: continue
    if p.x notin innerMinX..innerMaxX or p.z notin innerMinZ..innerMaxZ: continue
    if not wallMasonry(b): continue
    # Require vertical wall column (at least 2 masonry blocks tall).
    if not wallMasonry(blocks.getOrDefault((p.x, p.y + 1, p.z), "")): continue
    # Skip anything close to a protected building shell center (5-block radius).
    var nearBuilding = false
    for c in protectedCenters:
      if abs(p.x - c.x) <= 4 and abs(p.z - c.z) <= 4:
        nearBuilding = true
        break
    if nearBuilding: continue
    # Never flag wall columns directly adjacent to wooden building shells, animal pens, storage chests, or signs (#88).
    var touchesProtected = false
    for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
      for dy in -1..1:
        let adj = blocks.getOrDefault((p.x + dx, p.y + dy, p.z + dz), "")
        if adj.endsWith("_planks") or adj.endsWith("_log") or adj.endsWith("_fence") or
            adj.endsWith("_fence_gate") or adj.endsWith("_sign") or
            adj in ["chest", "trapped_chest", "barrel", "furnace", "crafting_table", "bookshelf", "enchanting_table"]:
          touchesProtected = true
          break
      if touchesProtected: break
    if touchesProtected: continue
    # Must look like a 1-thick linear wall (masonry along one axis, non-masonry on both perpendicular faces).
    let
      nM = wallMasonry(blocks.getOrDefault((p.x, p.y, p.z - 1), ""))
      sM = wallMasonry(blocks.getOrDefault((p.x, p.y, p.z + 1), ""))
      eM = wallMasonry(blocks.getOrDefault((p.x + 1, p.y, p.z), ""))
      wM = wallMasonry(blocks.getOrDefault((p.x - 1, p.y, p.z), ""))
      nsLine = (nM or sM) and not (eM or wM)
      ewLine = (eM or wM) and not (nM or sM)
    if nsLine or ewLine:
      # Exclude walls of roofed buildings (>=2-block roof span on either side, or enclosed ceiling on both sides).
      let
        perpA = if ewLine: (p.x, p.y + 3, p.z - 1) else: (p.x - 1, p.y + 3, p.z)
        perpB = if ewLine: (p.x, p.y + 3, p.z + 1) else: (p.x + 1, p.y + 3, p.z)
      if blocks.getOrDefault(perpA, "") != "" and blocks.getOrDefault(perpB, "") != "":
        continue
      if isRoofedBuildingWall(blocks, p, ewLine):
        continue
      # Exterior defensive walls have wild/open ground on their outward side; require verified settlement
      # structures or outer walls on BOTH perpendicular sides before classifying any wall as obsolete (#88).
      if not hasTwoSidedSettlement(blocks, p, ewLine):
        continue
      result.add p
  result.sort()
