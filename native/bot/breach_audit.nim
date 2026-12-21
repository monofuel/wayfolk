## Deterministic exterior-to-interior hostile-mob breach flood-fill (#98)
## and closed-loop 3D building enclosure/doorway/lighting audit (#85).
## Evaluates surveyed perimeter volumes under vanilla hostile-mob movement rules:
## step up <= 1 block, drop any solid height, closed doors/gates/fences/walls solid,
## plus a separate 1-block crawl check for baby zombies and spiders.

import
  std/[deques, options, sets, strformat, strutils, tables],
  ./types

const
  Cardinal = [(1, 0), (-1, 0), (0, 1), (0, -1)]
  Dirs3D = [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)]
  RepairMasonry = ["cobblestone", "cobbled_deepslate", "stone_bricks", "deepslate_bricks", "bricks"]

type
  BreachKind* = enum
    bkNone
    bkWalk
    bkCrawl

  BreachReport* = object
    breached*: bool
    kind*: BreachKind
    breachPos*: BlockPos
    hasTorch*: bool
    pathLen*: int
    path*: seq[BlockPos]
    wallBlocks*: int

  BuildingLeakKind* = enum
    blkEnclosureLeak
    blkMissingDoorway
    blkDarkInterior

  BuildingLeak* = object
    kind*: BuildingLeakKind
    pos*: BlockPos
    anchor*: BlockPos
    anchorBlock*: string

proc isPassableMob(name: string): bool =
  ## Non-solid blocks a hostile mob can occupy (closed doors/gates/fences/walls are solid).
  name in ["", "air", "cave_air", "snow", "grass", "tall_grass", "fern",
    "torch", "wall_torch", "redstone_torch", "lever", "rail", "powered_rail",
    "detector_rail", "activator_rail", "wheat", "carrots", "potatoes", "beetroots",
    "dandelion", "poppy", "oak_sapling", "spruce_sapling", "birch_sapling"] or
    name.endsWith("_carpet") or name.endsWith("_pressure_plate") or name.endsWith("_sign")

proc isSolidSupport(name: string): bool =
  ## Solid floor a mob can stand on (excludes fluids, air, fences/walls that block walking).
  if isPassableMob(name): return false
  if name in ["water", "flowing_water", "lava", "flowing_lava", "fire", "campfire",
      "cactus", "sweet_berry_bush"]:
    return false
  if name.endsWith("_fence") or name.endsWith("_fence_gate") or name.endsWith("_wall") or
      name.endsWith("_door") or name.endsWith("_trapdoor"):
    return false
  true

proc isWallMaterial(name: string): bool =
  name in ["cobblestone", "cobbled_deepslate", "stone_bricks", "mossy_cobblestone",
    "deepslate_bricks", "polished_deepslate", "bricks"] or
    name.endsWith("_wall") or name.endsWith("_fence") or name.endsWith("_fence_gate")

proc isInteriorSettlementMarker(name: string): bool =
  ## Built roads, buildings, stations, walls, or torches proving a tile is active settlement.
  if name.len == 0: return false
  isWallMaterial(name) or name.endsWith("_planks") or name.endsWith("_slab") or
    name.endsWith("_stairs") or name.endsWith("_door") or name.endsWith("_bed") or
    name in ["dirt_path", "torch", "wall_torch", "chest", "trapped_chest", "barrel",
      "furnace", "blast_furnace", "smoker", "crafting_table", "enchanting_table",
      "bookshelf", "farmland", "rail", "powered_rail"]

proc isInteriorCourtyardSeed(blocks: Table[BlockPos, string], light: Table[BlockPos, int],
    p: BlockPos, hull: Option[BaseHull]): bool =
  ## Suppress survey-box edge seeds ONLY when strictly inside the observed exact base hull
  ## AND backed by active lit/built interior settlement evidence. Never skips outside-hull
  ## edges or unlit wilderness/shoreline approaches inside an L-shaped hull bounding box.
  if hull.isNone: return false
  let h = hull.get()
  if p.x <= h.minX or p.x >= h.maxX or p.z <= h.minZ or p.z >= h.maxZ:
    return false
  if light.getOrDefault(p, 0) >= 4:
    return true
  for dx in -3..3:
    for dz in -3..3:
      for dy in -1..2:
        if isInteriorSettlementMarker(blocks.getOrDefault((p.x + dx, p.y + dy, p.z + dz))):
          return true
  false

proc canStandMob(blocks: Table[BlockPos, string], p: BlockPos, height: int): bool =
  if not isSolidSupport(blocks.getOrDefault((p.x, p.y - 1, p.z))): return false
  for dy in 0 ..< height:
    if not isPassableMob(blocks.getOrDefault((p.x, p.y + dy, p.z))): return false
  true

proc canTraverseMob(blocks: Table[BlockPos, string], p: BlockPos, height: int): bool =
  ## Include an exposed water surface as an approach for the crawl audit.
  if height == 1 and blocks.getOrDefault(p) in ["water", "flowing_water"] and
      isPassableMob(blocks.getOrDefault((p.x, p.y + 1, p.z))): return true
  blocks.canStandMob(p, height)

proc masonryOpeningMaterial*(blocks: Table[BlockPos, string], p: BlockPos): string =
  ## Identify an interrupted wall course while preserving doorway-shaped and marked passages.
  template at(dx,dy,dz: int): string =
    blocks.getOrDefault((p.x+dx,p.y+dy,p.z+dz))
  if at(0,0,0) notin ["","air","cave_air","snow","grass","tall_grass","fern","torch","wall_torch"] or
      not isSolidSupport(at(0,-1,0)): return
  for dx in -1..1:
    for dz in -1..1:
      for y in -2..2:
        if dx == 0 and dz == 0 and y == 1 and at(dx,y,dz).endsWith("_slab"): continue
        let b = at(dx,y,dz)
        if b in ["ladder","dirt_path","rail","nether_portal","obsidian"] or
            b.endsWith("_rail") or b.endsWith("_stairs") or b.endsWith("_door") or
            b.endsWith("_trapdoor") or b.endsWith("_sign") or b.endsWith("_fence_gate"): return
  let cap = at(0,1,0)
  for (dx,dz) in [(1,0),(0,1)]:
    let a = at(dx,0,dz)
    if a notin RepairMasonry or at(-dx,0,-dz) != a: continue
    if cap in RepairMasonry or cap.endsWith("_slab"): return a
    # An open notch in a continuous low wall has a single missing course.
    # A two-high opening flanked by upright jambs is treated as a passage.
    if isPassableMob(cap) and isPassableMob(at(0,2,0)) and
        isPassableMob(at(dx,1,dz)) and isPassableMob(at(-dx,1,-dz)) and
        at(dx*2,0,dz*2) == a and at(-dx*2,0,-dz*2) == a:
      return a

proc findStandY(blocks: Table[BlockPos, string], start: BlockPos, x, z, yMin, yMax, height: int): int =
  ## A step needs headroom above both feet; a drop must stay in the open destination column.
  let step: BlockPos = (x, start.y + 1, z)
  if step.y <= yMax and canTraverseMob(blocks, step, height) and
      isPassableMob(blocks.getOrDefault((start.x, start.y + height, start.z))):
    return step.y
  for y in countdown(start.y, yMin):
    let p: BlockPos = (x, y, z)
    if canTraverseMob(blocks, p, height): return y
    if not isPassableMob(blocks.getOrDefault(p)): break
    if y == start.y:
      for dy in 1..<height:
        if not isPassableMob(blocks.getOrDefault((x, y + dy, z))): return -9999
  -9999

proc runMobBfs(blocks: Table[BlockPos, string], light: Table[BlockPos, int],
    x0, x1, y0, y1, z0, z1: int, center: BlockPos, height: int,
    hull: Option[BaseHull]): tuple[reached: bool, breach: BlockPos, path: seq[BlockPos]] =
  ## Return the checked path from the interior landing back to the survey edge.
  var
    q = initDeque[BlockPos]()
    parent: Table[BlockPos, BlockPos]
    visited: HashSet[BlockPos]
  # Seed all valid exterior standing positions along the outer perimeter ring.
  for x in x0..x1:
    for z in z0..z1:
      if x != x0 and x != x1 and z != z0 and z != z1: continue
      for y in y0..y1:
        let p: BlockPos = (x, y, z)
        if p notin visited and canTraverseMob(blocks, p, height) and
            not isWallMaterial(blocks.getOrDefault((p.x, p.y - 1, p.z))) and
            not isInteriorCourtyardSeed(blocks, light, p, hull):
          visited.incl p
          q.addLast p
  while q.len > 0:
    let cur = q.popFirst()
    if abs(cur.x - center.x) <= 1 and abs(cur.z - center.z) <= 1 and abs(cur.y - center.y) <= 2:
      # Backtrack path to report the exact wall-opening cell first (sandwiched between walls
      # or directly beneath overhead wall masonry for a 1-block crawl gap), falling back to
      # the first wall-adjacent step only on open un-walled flanks.
      var path: seq[BlockPos] = @[cur]
      var node = cur
      while parent.hasKey(node):
        node = parent[node]
        path.add node
      for i in countdown(path.len - 2, 1):
        let p = path[i]
        if blocks.masonryOpeningMaterial(p).len == 0: continue
        let a = path[i+1]
        let b = path[i-1]
        if (a.x+b.x,a.z+b.z) == (2*p.x,2*p.z):
          return (true, p, path)
      for i in countdown(path.len - 1, 0):
        let p = path[i]
        if not isPassableMob(blocks.getOrDefault(p)): continue
        let ewFlank = isWallMaterial(blocks.getOrDefault((p.x - 1, p.y, p.z))) and
          isWallMaterial(blocks.getOrDefault((p.x + 1, p.y, p.z)))
        let nsFlank = isWallMaterial(blocks.getOrDefault((p.x, p.y, p.z - 1))) and
          isWallMaterial(blocks.getOrDefault((p.x, p.y, p.z + 1)))
        let overheadWall = isWallMaterial(blocks.getOrDefault((p.x, p.y + 1, p.z)))
        if ewFlank or nsFlank or overheadWall:
          return (true, p, path)
      for i in countdown(path.len - 1, 0):
        let p = path[i]
        if not isPassableMob(blocks.getOrDefault(p)): continue
        for (dx, dz) in Cardinal:
          if isWallMaterial(blocks.getOrDefault((p.x + dx, p.y, p.z + dz))) or
              isWallMaterial(blocks.getOrDefault((p.x + dx, p.y + 1, p.z + dz))):
            return (true, p, path)
      for i in path.len div 2..<path.len:
        if blocks.canStandMob(path[i], height): return (true, path[i], path)
      return (true, cur, path)
    for (dx, dz) in Cardinal:
      let nx = cur.x + dx
      let nz = cur.z + dz
      if nx notin x0..x1 or nz notin z0..z1: continue
      let ny = findStandY(blocks, cur, nx, nz, y0, y1, height)
      if ny == -9999: continue
      let nxt: BlockPos = (nx, ny, nz)
      if nxt notin visited:
        visited.incl nxt
        parent[nxt] = cur
        q.addLast nxt
  (false, (0, 0, 0), @[])

proc findMobBreaches*(blocks: Table[BlockPos, string], x0, x1, y0, y1, z0, z1: int,
    center: BlockPos, hull = none(BaseHull),
    light = initTable[BlockPos, int]()): BreachReport =
  ## Run standard (2-high) and baby-zombie/spider (1-high) exterior-to-interior mob BFS.
  for p, name in blocks:
    if p.x in x0..x1 and p.y in y0..y1 and p.z in z0..z1 and isWallMaterial(name):
      inc result.wallBlocks
  let walk = runMobBfs(blocks, light, x0, x1, y0, y1, z0, z1, center, 2, hull)
  if walk.reached:
    return BreachReport(breached: true, kind: bkWalk, breachPos: walk.breach,
      hasTorch: blocks.getOrDefault(walk.breach) in ["torch", "wall_torch"],
      pathLen: walk.path.len, path: walk.path, wallBlocks: result.wallBlocks)
  let crawl = runMobBfs(blocks, light, x0, x1, y0, y1, z0, z1, center, 1, hull)
  if crawl.reached:
    return BreachReport(breached: true, kind: bkCrawl, breachPos: crawl.breach,
      hasTorch: blocks.getOrDefault(crawl.breach) in ["torch", "wall_torch"],
      pathLen: crawl.path.len, path: crawl.path, wallBlocks: result.wallBlocks)

proc darkCoveredFloors*(blocks: Table[BlockPos, string], light: Table[BlockPos,int],
    center: BlockPos, grade: int, radius: int): tuple[count: int, nearest: BlockPos] =
  ## Report observed dry two-block floors under a roof below grade. Never infer a repair from a capped void.
  var best = int.high
  for p, level in light:
    if level >= 8 or p.y >= grade or abs(p.x-center.x) >= radius or abs(p.z-center.z) >= radius:
      continue
    if not light.hasKey((p.x,p.y+1,p.z)) or not blocks.canStandMob(p,2): continue
    for y in p.y+2..grade:
      let overhead = (p.x,y,p.z)
      if not light.hasKey(overhead): break
      if not isSolidSupport(blocks.getOrDefault(overhead)): continue
      inc result.count
      let distance = abs(p.x-center.x) + abs(p.y-center.y) + abs(p.z-center.z)
      if distance < best or (distance == best and (p.x,p.y,p.z) < result.nearest):
        best = distance
        result.nearest = p
      break

proc formatBreach*(r: BreachReport): string =
  if not r.breached: return ""
  let tag = if r.kind == bkCrawl: "1-block crawl mob breach" else: "mob breach"
  let torchNote = if r.hasTorch: "torch, " else: ""
  &"{tag} at {r.breachPos.x},{r.breachPos.y},{r.breachPos.z} ({torchNote}path {r.pathLen} steps)"

proc isMasonryCrawlOpening*(blocks: Table[BlockPos,string], p: BlockPos): bool =
  ## Confirm the observed missing wall course before authorizing a repair.
  blocks.masonryOpeningMaterial(p).len > 0

proc isEnclosureBarrier(name: string): bool =
  ## Solid wall, roof, floor, window, fence, door, or gate that bounds an enclosed room (#85).
  if name.len == 0: return false
  not isPassableMob(name)

proc isStructureShellBlock(name: string): bool =
  ## Structural wall/roof material distinguishing an indoor room from an outdoor roadside chest.
  isWallMaterial(name) or name.endsWith("_planks") or name.endsWith("_log") or
    name.endsWith("_wood") or name.endsWith("_glass") or name == "glass" or
    name == "glass_pane" or name.endsWith("_glass_pane") or name == "bookshelf"

proc isEnclosureAnchor(blocks: Table[BlockPos, string], p: BlockPos, name: string): bool =
  ## Identify indoor room anchors: enchanting tables and beds always require shelter;
  ## chests/furnaces/crafting tables qualify when sitting on a built floor (not outdoor grass/dirt)
  ## and flanked by real 2-high building walls on at least 2 distinct cardinal sides
  ## (requiring 3 wall sides on waterfront pier decks so open-sided fishing piers are not false-flagged).
  let floorBlk = blocks.getOrDefault((p.x, p.y - 1, p.z))
  if not isSolidSupport(floorBlk):
    return false
  if name == "enchanting_table" or name.endsWith("_bed"):
    return true
  if name notin ["chest", "trapped_chest", "furnace", "blast_furnace", "smoker", "crafting_table"]:
    return false
  if not (isStructureShellBlock(floorBlk) or floorBlk.endsWith("_slab")):
    return false
  var sides = 0
  for (sdx, sdz) in Cardinal:
    var sideHit = false
    for dist in 1..4:
      let wx = p.x + sdx * dist
      let wz = p.z + sdz * dist
      let b0 = blocks.getOrDefault((wx, p.y, wz))
      let b1 = blocks.getOrDefault((wx, p.y + 1, wz))
      if isStructureShellBlock(b0) and (isStructureShellBlock(b1) or b1.endsWith("_fence") or b1.endsWith("_glass")):
        sideHit = true
        break
    if sideHit: inc sides
  var nearWater = false
  for dx in -2..2:
    for dz in -2..2:
      for dy in -2 .. -1:
        if blocks.getOrDefault((p.x + dx, p.y + dy, p.z + dz)) == "water":
          nearWater = true
          break
      if nearWater: break
    if nearWater: break
  var hasRoofAbove = false
  for ry in (p.y + 2) .. (p.y + 5):
    let rb = blocks.getOrDefault((p.x, ry, p.z))
    if isStructureShellBlock(rb) or rb.endsWith("_slab") or rb.endsWith("_stairs"):
      hasRoofAbove = true
      break
  if nearWater or not hasRoofAbove:
    return sides >= 3
  sides >= 2

proc findBuildingEnclosureLeaks*(blocks: Table[BlockPos, string], light: Table[BlockPos, int],
    x0, x1, y0, y1, z0, z1: int): seq[BuildingLeak] =
  ## Closed-loop 3D BFS from indoor station/bed anchors (#85).
  ## Detects missing walls/roof leaks to exterior/sky, missing doorways, and dark (<8) floors.
  var anchors: seq[BlockPos]
  for p, name in blocks:
    if p.x in (x0 + 2)..(x1 - 2) and p.y in (y0 + 1)..(y1 - 2) and p.z in (z0 + 2)..(z1 - 2):
      if isEnclosureAnchor(blocks, p, name):
        anchors.add p
  var checkedAir: HashSet[BlockPos]
  for anchor in anchors:
    # Seed BFS from open air cell directly above or cardinally adjacent to the anchor.
    var seed = none(BlockPos)
    for raw in [(anchor.x, anchor.y + 1, anchor.z),
        (anchor.x + 1, anchor.y, anchor.z), (anchor.x - 1, anchor.y, anchor.z),
        (anchor.x, anchor.y, anchor.z + 1), (anchor.x, anchor.y, anchor.z - 1)]:
      let cand: BlockPos = raw
      if cand.x in x0..x1 and cand.y in y0..y1 and cand.z in z0..z1 and
          not isEnclosureBarrier(blocks.getOrDefault(cand)):
        seed = some(cand)
        break
    if seed.isNone: continue
    let start = seed.get()
    if start in checkedAir: continue

    let
      bx0 = max(x0, anchor.x - 10)
      bx1 = min(x1, anchor.x + 10)
      by0 = max(y0, anchor.y)
      by1 = min(y1, anchor.y + 5)
      bz0 = max(z0, anchor.z - 10)
      bz1 = min(z1, anchor.z + 10)
    var
      q = initDeque[BlockPos]()
      visited: HashSet[BlockPos]
      leaked = false
      truncated = false
      leakPos = start
      hasDoor = false
      darkPos = none(BlockPos)
    visited.incl start
    q.addLast start
    while q.len > 0:
      let cur = q.popFirst()
      if cur.x == x0 or cur.x == x1 or cur.z == z0 or cur.z == z1:
        # Do not false-flag a horizontal survey boundary that slices through the interior
        # of a still-roofed, built-floor room (e.g. a 9x9 storage hall partly outside r=10).
        var hasRoofHere = false
        for ry in (cur.y + 1) .. min(y1, anchor.y + 5):
          if isStructureShellBlock(blocks.getOrDefault((cur.x, ry, cur.z))):
            hasRoofHere = true
            break
        let flHere = blocks.getOrDefault((cur.x, anchor.y - 1, cur.z))
        let hasFloorHere = isStructureShellBlock(flHere) or flHere.endsWith("_slab")
        if hasRoofHere and hasFloorHere:
          truncated = true
          continue
        leaked = true
        leakPos = cur
        break
      if cur.y >= anchor.y + 5:
        # Rising 5+ blocks above anchor floor with no solid roof in the surveyed volume => unroofed leak.
        # Do not false-flag high-ceiling halls when the survey box itself truncates below anchor.y + 5.
        var hasRoofAbove = false
        for ry in cur.y .. y1:
          if isEnclosureBarrier(blocks.getOrDefault((cur.x, ry, cur.z))):
            hasRoofAbove = true
            break
        if not hasRoofAbove:
          leaked = true
          leakPos = cur
          break
      if light.len > 0 and cur.y == anchor.y and
          isSolidSupport(blocks.getOrDefault((cur.x, cur.y - 1, cur.z))):
        if light.hasKey(cur) and light[cur] < 8 and darkPos.isNone:
          darkPos = some(cur)
      for (dx, dy, dz) in Dirs3D:
        let nxt: BlockPos = (cur.x + dx, cur.y + dy, cur.z + dz)
        if nxt.x notin bx0..bx1 or nxt.y notin by0..by1 or nxt.z notin bz0..bz1:
          continue
        let nb = blocks.getOrDefault(nxt)
        if nb.endsWith("_door") or nb.endsWith("_fence_gate"):
          hasDoor = true
          continue
        if isEnclosureBarrier(nb):
          continue
        if nxt notin visited:
          visited.incl nxt
          q.addLast nxt
    for v in visited:
      checkedAir.incl v
    let ab = blocks.getOrDefault(anchor)
    if leaked:
      result.add BuildingLeak(kind: blkEnclosureLeak, pos: leakPos, anchor: anchor, anchorBlock: ab)
    else:
      if not hasDoor and not truncated:
        result.add BuildingLeak(kind: blkMissingDoorway, pos: anchor, anchor: anchor, anchorBlock: ab)
      if darkPos.isSome:
        result.add BuildingLeak(kind: blkDarkInterior, pos: darkPos.get(), anchor: anchor, anchorBlock: ab)

proc formatBuildingLeak*(leak: BuildingLeak): string =
  case leak.kind
  of blkEnclosureLeak:
    &"building enclosure leak at {leak.pos.x},{leak.pos.y},{leak.pos.z} (near {leak.anchorBlock} {leak.anchor.x},{leak.anchor.y},{leak.anchor.z})"
  of blkMissingDoorway:
    &"missing doorway at {leak.pos.x},{leak.pos.y},{leak.pos.z} ({leak.anchorBlock})"
  of blkDarkInterior:
    &"dark building interior at {leak.pos.x},{leak.pos.y},{leak.pos.z} (near {leak.anchorBlock})"
