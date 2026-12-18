## Structured in-place building inspection and remodeling (#64).
## Inspects an existing house/shed/room around an anchor coordinate, detects its
## floor footprint, wood/masonry species, roof height, and stations/chests, and
## plans a minimal in-place remodeling blueprint that seals open walls/roofs,
## glazes 1x1 window openings with matching fences, installs/preserves a single
## ground-flush 1x2 walkable door (placed last from outside), ensures indoor
## lighting, and preserves every existing chest, station, crop, and solid block.

import
  std/[deques, math, options, sets, strformat, strutils, tables],
  ./[blueprints, build_site, demolition, nav, types]

const
  Cardinal = [(1, 0), (-1, 0), (0, 1), (0, -1)]
  WoodSpecies = ["spruce", "oak", "birch", "dark_oak", "acacia", "jungle", "cherry", "mangrove"]

type
  RemodelPlan* = object
    origin*: BlockPos
    facing*: int
    wood*: string
    blueprint*: Blueprint
    doorPos*: BlockPos

proc isBuildingFloor(name: string): bool =
  name.endsWith("_planks") or name.endsWith("_log") or name.endsWith("_wood") or
    name in ["cobblestone", "cobbled_deepslate", "stone_bricks", "mossy_cobblestone",
      "bricks", "polished_deepslate", "deepslate_bricks", "smooth_stone"]

proc isBuildingWall(name: string): bool =
  isBuildingFloor(name) or name.endsWith("_fence") or name.endsWith("_door") or
    name == "glass" or name.endsWith("_glass") or name == "glass_pane" or name.endsWith("_glass_pane")

proc isProtectedStation(name: string): bool =
  name in ["chest", "trapped_chest", "barrel", "furnace", "blast_furnace", "smoker",
    "crafting_table", "enchanting_table", "bookshelf", "anvil", "grindstone", "smithing_table",
    "lectern", "brewing_stand", "beacon", "ender_chest"] or name.endsWith("_bed") or
    name.endsWith("_sign") or isCropOrFarmBlock(name)

proc detectWoodPrefix(blocks: Table[BlockPos, string], minX, maxX, y0, y1, minZ, maxZ: int,
    fallback: string): string =
  var counts: Table[string, int]
  for x in minX..maxX:
    for z in minZ..maxZ:
      for y in y0..y1:
        let b = blocks.getOrDefault((x, y, z))
        for w in WoodSpecies:
          if b == w & "_planks" or b == w & "_log" or b == w & "_door" or b == w & "_fence":
            counts[w] = counts.getOrDefault(w) + 1
  var best = if fallback != "": fallback else: "oak"
  var bestN = 0
  for w, n in counts:
    if n > bestN:
      bestN = n
      best = w
  best

proc detectWallMaterial(blocks: Table[BlockPos, string], minX, maxX, y1, y2, minZ, maxZ: int,
    wood: string): string =
  var counts: Table[string, int]
  for x in minX..maxX:
    for z in minZ..maxZ:
      if x != minX and x != maxX and z != minZ and z != maxZ: continue
      for y in y1..y2:
        let b = blocks.getOrDefault((x, y, z))
        if b.endsWith("_planks") or b in ["stone_bricks", "cobblestone", "cobbled_deepslate", "bricks"]:
          counts[b] = counts.getOrDefault(b) + 1
  var best = wood & "_planks"
  var bestN = 0
  for mat, n in counts:
    if n > bestN:
      bestN = n
      best = mat
  best

proc isFootprintColumn(blocks: Table[BlockPos, string], x, floorY, z: int): bool =
  ## True when (x, floorY, z) belongs to a building rather than an adjacent stone road.
  let fl = blocks.getOrDefault((x, floorY, z))
  if fl.endsWith("_planks") or fl.endsWith("_log"):
    return true
  if isBuildingFloor(fl):
    for dy in 1..4:
      let above = blocks.getOrDefault((x, floorY + dy, z))
      if isBuildingWall(above) or isProtectedStation(above):
        return true
  false

proc planRemodel*(blocks: Table[BlockPos, string], anchor: BlockPos,
    defaultWood = "oak"): Option[RemodelPlan] =
  ## Inspect a surveyed region around `anchor` and build a minimal in-place remodeling
  ## Blueprint that seals open walls/roofs, glazes 1x1 windows with fences, installs/keeps
  ## one ground-flush walkable door, and preserves all stations, chests, and existing blocks.
  # 1. Pick the actual interior floorY directly under anchor (or closest walkable floor in -3..3).
  # Never count vertical outer-wall courses as floor tiles.
  var bestFloorY = anchor.y - 1
  var bestFloorScore = -1
  var bestSeed = (anchor.x, anchor.z)
  if isFootprintColumn(blocks, anchor.x, anchor.y - 1, anchor.z):
    bestFloorY = anchor.y - 1
    bestSeed = (anchor.x, anchor.z)
    bestFloorScore = 99
  else:
    for fy in (anchor.y - 2)..anchor.y:
      var count = 0
      var nearDist = 999
      var nearCol = (anchor.x, anchor.z)
      for dx in -3..3:
        for dz in -3..3:
          let cx = anchor.x + dx
          let cz = anchor.z + dz
          let above = blocks.getOrDefault((cx, fy + 1, cz))
          if isFootprintColumn(blocks, cx, fy, cz) and (isReplaceable(above) or isProtectedStation(above) or above == "torch"):
            inc count
            let d = abs(dx) + abs(dz)
            if d < nearDist:
              nearDist = d
              nearCol = (cx, cz)
      if count > bestFloorScore:
        bestFloorScore = count
        bestFloorY = fy
        bestSeed = nearCol
  if bestFloorScore < 1:
    return none(RemodelPlan)

  # 2. Flood-fill connected building footprint around bestSeed (bounded to 11x11).
  var visited: HashSet[(int, int)]
  var q = initDeque[(int, int)]()
  visited.incl bestSeed
  q.addLast bestSeed
  var minX = bestSeed[0]
  var maxX = bestSeed[0]
  var minZ = bestSeed[1]
  var maxZ = bestSeed[1]
  while q.len > 0:
    let (cx, cz) = q.popFirst()
    for (dx, dz) in Cardinal:
      let nx = cx + dx
      let nz = cz + dz
      if (nx, nz) in visited: continue
      if abs(nx - bestSeed[0]) > 5 or abs(nz - bestSeed[1]) > 5: continue
      if isFootprintColumn(blocks, nx, bestFloorY, nz):
        let nMinX = min(minX, nx)
        let nMaxX = max(maxX, nx)
        let nMinZ = min(minZ, nz)
        let nMaxZ = max(maxZ, nz)
        if nMaxX - nMinX <= 10 and nMaxZ - nMinZ <= 10:
          minX = nMinX; maxX = nMaxX; minZ = nMinZ; maxZ = nMaxZ
          visited.incl (nx, nz)
          q.addLast (nx, nz)

  let w = maxX - minX + 1
  let d = maxZ - minZ + 1
  if w < 3 or d < 3 or w > 11 or d > 11:
    return none(RemodelPlan)

  # 3. Detect roof level (existing solid roof deck in dy=3..5, defaulting to dy=4).
  var roofDy = 4
  var bestRoofHits = 0
  for dy in 3..5:
    var hits = 0
    for x in (minX + 1)..(maxX - 1):
      for z in (minZ + 1)..(maxZ - 1):
        if isBuildingFloor(blocks.getOrDefault((x, bestFloorY + dy, z))):
          inc hits
    if hits >= max(3, ((w - 2) * (d - 2)) div 2) and hits >= bestRoofHits:
      bestRoofHits = hits
      roofDy = dy

  let wood = detectWoodPrefix(blocks, minX, maxX, bestFloorY, bestFloorY + roofDy, minZ, maxZ, defaultWood)
  let wallMat = detectWallMaterial(blocks, minX, maxX, bestFloorY + 1, bestFloorY + roofDy - 1, minZ, maxZ, wood)
  let roofMat = if isBuildingFloor(blocks.getOrDefault((minX + 1, bestFloorY + roofDy, minZ + 1))):
    blocks.getOrDefault((minX + 1, bestFloorY + roofDy, minZ + 1))
  else:
    wood & "_planks"
  let floorMat = if isBuildingFloor(blocks.getOrDefault((bestSeed[0], bestFloorY, bestSeed[1]))):
    blocks.getOrDefault((bestSeed[0], bestFloorY, bestSeed[1]))
  else:
    wood & "_planks"
  let fenceMat = wood & "_fence"
  let doorMat = wood & "_door"

  # 4. Preserve an existing perimeter door or choose the best ground-flush 1x2 doorway.
  var doorDx = -1
  var doorDz = -1
  var facing = 0
  for dx in 0..<w:
    for dz in 0..<d:
      if dx != 0 and dx != w - 1 and dz != 0 and dz != d - 1: continue
      if (dx == 0 or dx == w - 1) and (dz == 0 or dz == d - 1): continue
      let b = blocks.getOrDefault((minX + dx, bestFloorY + 1, minZ + dz))
      if b.endsWith("_door"):
        doorDx = dx
        doorDz = dz
        facing = if dz == 0: 0 elif dx == w - 1: 1 elif dz == d - 1: 2 else: 3
        break
    if doorDx >= 0: break

  if doorDx < 0:
    var bestDoorScore = -999999
    for side in 0..3:
      let ed = entranceDir(side)
      let span = if side in [0, 2]: w else: d
      let mid = span div 2
      for offset in [0, -1, 1, -2, 2]:
        let idx = mid + offset
        if idx <= 0 or idx >= span - 1: continue
        let (cdx, cdz) = case side
          of 0: (idx, 0)
          of 1: (w - 1, idx)
          of 2: (idx, d - 1)
          else: (0, idx)
        let wx = minX + cdx
        let wz = minZ + cdz
        let at1 = blocks.getOrDefault((wx, bestFloorY + 1, wz))
        let at2 = blocks.getOrDefault((wx, bestFloorY + 2, wz))
        if isProtectedStation(at1) or isProtectedStation(at2): continue
        # Interior tile directly behind doorway must not be blocked by a chest/station.
        let inX = wx - ed.dx
        let inZ = wz - ed.dz
        let in1 = blocks.getOrDefault((inX, bestFloorY + 1, inZ))
        let in2 = blocks.getOrDefault((inX, bestFloorY + 2, inZ))
        if (in1 != "" and not isReplaceable(in1) and in1 != "torch") or
            (in2 != "" and not isReplaceable(in2)):
          continue
        # Exterior apron 1 block outside must have walkable headroom and no blocking building wall.
        let outX = wx + ed.dx
        let outZ = wz + ed.dz
        let out1 = blocks.getOrDefault((outX, bestFloorY + 1, outZ))
        let out2 = blocks.getOrDefault((outX, bestFloorY + 2, outZ))
        if isBuildingWall(out1) or isBuildingWall(out2) or isProtectedStation(out1):
          continue
        var score = -abs(offset) * 10
        # Strongly prefer a side that already has an open wall gap here!
        if isReplaceable(at1) and isReplaceable(at2):
          score += 50
        elif not isReplaceable(at1):
          continue # Don't break an intact wall when another side is open (or handled below).
        # Prefer road/path or solid ground right outside.
        let outGround0 = blocks.getOrDefault((outX, bestFloorY, outZ))
        let outGround1 = blocks.getOrDefault((outX, bestFloorY - 1, outZ))
        if isRoadSurface(outGround0) or isRoadSurface(outGround1):
          score += 30
        if outGround0 != "" and not isReplaceable(outGround0) and not isHazardFluid(outGround0):
          score += 15
        elif outGround1 != "" and not isReplaceable(outGround1) and not isHazardFluid(outGround1):
          score += 10
        # Slight preference toward the requesting anchor/player side.
        let dAnch = abs(outX - anchor.x) + abs(outZ - anchor.z)
        score -= dAnch
        if score > bestDoorScore:
          bestDoorScore = score
          doorDx = cdx
          doorDz = cdz
          facing = side
  if doorDx < 0:
    return none(RemodelPlan)

  let doorFacing = ["south", "west", "north", "east"][facing mod 4]
  var bp = Blueprint(name: "remodel", width: w, height: roofDy + 1, depth: d)
  template put(lx, ly, lz: int, it: string, fc = "") =
    bp.cells.add BlueprintCell(dx: lx, dy: ly, dz: lz, item: it, facing: fc)

  # 5. Floor: fill only air/replaceable gaps in footprint (including doorway threshold).
  for dx in 0..<w:
    for dz in 0..<d:
      let b = blocks.getOrDefault((minX + dx, bestFloorY, minZ + dz))
      if isReplaceable(b):
        put(dx, 0, dz, floorMat)

  # 6. Perimeter walls (dy = 1 .. roofDy - 1): seal cutouts, glaze 1x1 windows with fence, preserve existing blocks.
  for dy in 1 ..< roofDy:
    for dx in 0..<w:
      for dz in 0..<d:
        let onEdge = dx == 0 or dx == w - 1 or dz == 0 or dz == d - 1
        if not onEdge: continue
        if dx == doorDx and dz == doorDz and dy in 1..2: continue
        let cur = blocks.getOrDefault((minX + dx, bestFloorY + dy, minZ + dz))
        if cur != "" and not isReplaceable(cur): continue
        let isCorner = (dx == 0 or dx == w - 1) and (dz == 0 or dz == d - 1)
        var isWindowGap = false
        if dy == 2 and not isCorner:
          let below = blocks.getOrDefault((minX + dx, bestFloorY + 1, minZ + dz))
          if below != "" and not isReplaceable(below):
            let alongX = (dz == 0 or dz == d - 1)
            let leftBlk = blocks.getOrDefault((minX + dx - ord(alongX), bestFloorY + 2, minZ + dz - ord(not alongX)))
            let rightBlk = blocks.getOrDefault((minX + dx + ord(alongX), bestFloorY + 2, minZ + dz + ord(not alongX)))
            if (leftBlk != "" and not isReplaceable(leftBlk)) and
                (rightBlk != "" and not isReplaceable(rightBlk)):
              isWindowGap = true
        put(dx, dy, dz, if isWindowGap: fenceMat else: wallMat)

  # 7. Roof (dy = roofDy): fill only missing air/snow gaps across roof deck.
  for dx in 0..<w:
    for dz in 0..<d:
      let cur = blocks.getOrDefault((minX + dx, bestFloorY + roofDy, minZ + dz))
      if cur == "" or isReplaceable(cur):
        put(dx, roofDy, dz, roofMat)

  # 8. Door cell (always included so builder installs if missing and build_checks verifies 2-way crossing & closure).
  put(doorDx, 1, doorDz, doorMat, doorFacing)

  # 9. Interior torch if none exists inside the room yet.
  var hasTorch = false
  for dx in 1 ..< w - 1:
    for dz in 1 ..< d - 1:
      for dy in 1..2:
        if blocks.getOrDefault((minX + dx, bestFloorY + dy, minZ + dz)) in ["torch", "wall_torch"]:
          hasTorch = true
  if not hasTorch:
    let ed = entranceDir(facing)
    let aisleDx = doorDx - ed.dx
    let aisleDz = doorDz - ed.dz
    var placedTorch = false
    for dx in 1 ..< w - 1:
      if placedTorch: break
      for dz in 1 ..< d - 1:
        if dx == aisleDx and dz == aisleDz: continue
        let at1 = blocks.getOrDefault((minX + dx, bestFloorY + 1, minZ + dz))
        let fl = blocks.getOrDefault((minX + dx, bestFloorY, minZ + dz))
        if isReplaceable(at1) and (fl != "" and not isReplaceable(fl)):
          put(dx, 1, dz, "torch")
          placedTorch = true
          break

  bp.sortBlueprint()
  some(RemodelPlan(
    origin: (minX, bestFloorY, minZ),
    facing: facing,
    wood: wood,
    blueprint: bp,
    doorPos: (minX + doorDx, bestFloorY + 1, minZ + doorDz)
  ))

proc startRemodelBuilding*(task: var BotTask, view: ActorView,
    targetX, targetY, targetZ: Option[int], recipient: string, anchorPlayer = "") =
  ## Start a structured in-place building remodel / mob-proofing task (#64).
  let wood = view.findAnyWoodPrefix()
  var anchor: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
  let anchorName = anchorPlayer.strip()
  if targetX.isSome and targetY.isSome and targetZ.isSome:
    anchor = (targetX.get(), targetY.get(), targetZ.get())
  elif anchorName != "":
    for p in view.players:
      if p.name.cmpIgnoreCase(anchorName) == 0:
        anchor = (floor(p.x).int, floor(p.y).int, floor(p.z).int)
        break
  var startPhase = bsRemodelScan
  var startNav: NavState
  var startStatus = &"inspecting existing building near {anchor.x}, {anchor.y}, {anchor.z} to remodel in place"
  if dist2(view.x, view.z, anchor.x.float64 + 0.5, anchor.z.float64 + 0.5) > 12.0:
    startPhase = bsApproachAnchor
    startNav = initNav(anchor.x.float64 + 0.5, anchor.y.float64, anchor.z.float64 + 0.5, 4.0)
    startStatus = &"walking to {anchor.x}, {anchor.y}, {anchor.z} to inspect building for remodeling"
  task = BotTask(
    kind: tkBuild,
    status: startStatus,
    startedTick: view.tick,
    deadlineTick: view.tick + 7200,
    nav: startNav,
    buildPhase: startPhase,
    buildHasExplicitOrigin: true,
    buildAnchorPlayer: anchorName,
    buildAnchorPos: some(anchor),
    buildingKind: "remodel",
    origin: anchor,
    woodPrefix: wood,
    restoring: true,
    replyRecipient: recipient
  )
