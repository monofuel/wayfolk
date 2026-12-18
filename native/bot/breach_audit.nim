## Deterministic exterior-to-interior hostile-mob breach flood-fill (#98).
## Evaluates surveyed perimeter volumes under vanilla hostile-mob movement rules:
## step up <= 1 block, drop any solid height, closed doors/gates/fences/walls solid,
## plus a separate 1-block crawl check for baby zombies and spiders.

import
  std/[deques, sets, strformat, strutils, tables],
  ./types

const
  Cardinal = [(1, 0), (-1, 0), (0, 1), (0, -1)]

type
  BreachKind* = enum
    bkNone
    bkWalk
    bkCrawl

  BreachReport* = object
    breached*: bool
    kind*: BreachKind
    breachPos*: BlockPos
    pathLen*: int
    wallBlocks*: int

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

proc canStandMob(blocks: Table[BlockPos, string], p: BlockPos, height: int): bool =
  if not isSolidSupport(blocks.getOrDefault((p.x, p.y - 1, p.z))): return false
  for dy in 0 ..< height:
    if not isPassableMob(blocks.getOrDefault((p.x, p.y + dy, p.z))): return false
  true

proc findStandY(blocks: Table[BlockPos, string], x, z, fromY, yMin, yMax, height: int): int =
  ## Hostile mob may step up <= 1 block or drop down onto the first solid floor in [yMin..fromY+1].
  for y in countdown(min(yMax, fromY + 1), max(yMin, fromY - 6)):
    if canStandMob(blocks, (x, y, z), height):
      if y <= fromY + 1:
        # Ensure headroom when stepping up 1 block.
        if y == fromY + 1 and not isPassableMob(blocks.getOrDefault((x, y + height - 1, z))):
          continue
        return y
  -9999

proc runMobBfs(blocks: Table[BlockPos, string], x0, x1, y0, y1, z0, z1: int,
    center: BlockPos, height: int): tuple[reached: bool, breach: BlockPos, dist: int] =
  var
    q = initDeque[BlockPos]()
    parent: Table[BlockPos, BlockPos]
    visited: HashSet[BlockPos]
  # Seed all valid standing positions along the outer perimeter ring.
  for x in x0..x1:
    for z in z0..z1:
      if x != x0 and x != x1 and z != z0 and z != z1: continue
      for y in y0..y1:
        let p: BlockPos = (x, y, z)
        if p notin visited and canStandMob(blocks, p, height):
          visited.incl p
          q.addLast p
  while q.len > 0:
    let cur = q.popFirst()
    if abs(cur.x - center.x) <= 1 and abs(cur.z - center.z) <= 1 and abs(cur.y - center.y) <= 2:
      # Backtrack path to report the breach cell adjacent to a perimeter wall (or first interior step).
      var path: seq[BlockPos] = @[cur]
      var node = cur
      while parent.hasKey(node):
        node = parent[node]
        path.add node
      var breach = cur
      for i in countdown(path.len - 1, 0):
        let p = path[i]
        for (dx, dz) in Cardinal:
          if isWallMaterial(blocks.getOrDefault((p.x + dx, p.y, p.z + dz))) or
              isWallMaterial(blocks.getOrDefault((p.x + dx, p.y + 1, p.z + dz))):
            breach = p
            return (true, breach, path.len)
      return (true, path[path.len div 2], path.len)
    for (dx, dz) in Cardinal:
      let nx = cur.x + dx
      let nz = cur.z + dz
      if nx notin x0..x1 or nz notin z0..z1: continue
      let ny = findStandY(blocks, nx, nz, cur.y, y0, y1, height)
      if ny == -9999: continue
      let nxt: BlockPos = (nx, ny, nz)
      if nxt notin visited:
        visited.incl nxt
        parent[nxt] = cur
        q.addLast nxt
  (false, (0, 0, 0), 0)

proc findMobBreaches*(blocks: Table[BlockPos, string], x0, x1, y0, y1, z0, z1: int,
    center: BlockPos): BreachReport =
  ## Run standard (2-high) and baby-zombie/spider (1-high) exterior-to-interior mob BFS.
  for p, name in blocks:
    if p.x in x0..x1 and p.y in y0..y1 and p.z in z0..z1 and isWallMaterial(name):
      inc result.wallBlocks
  let walk = runMobBfs(blocks, x0, x1, y0, y1, z0, z1, center, 2)
  if walk.reached:
    return BreachReport(breached: true, kind: bkWalk, breachPos: walk.breach,
      pathLen: walk.dist, wallBlocks: result.wallBlocks)
  let crawl = runMobBfs(blocks, x0, x1, y0, y1, z0, z1, center, 1)
  if crawl.reached:
    return BreachReport(breached: true, kind: bkCrawl, breachPos: crawl.breach,
      pathLen: crawl.dist, wallBlocks: result.wallBlocks)

proc formatBreach*(r: BreachReport): string =
  if not r.breached: return ""
  let tag = if r.kind == bkCrawl: "1-block crawl mob breach" else: "mob breach"
  &"{tag} at {r.breachPos.x},{r.breachPos.y},{r.breachPos.z} (path {r.pathLen} steps)"
