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
    mainDoorCell*: BlueprintCell
    clearCells*: seq[BlockPos]
    feature*: string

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
    defaultWood = "oak", feature = ""): Option[RemodelPlan] =
  ## Inspect a surveyed region around `anchor` and build an in-place remodeling Blueprint (#64):
  ## - default / "mob_proof": seals open walls/roofs, glazes 1x1 windows with fences, installs/keeps
  ##   one ground-flush walkable door, adds interior torch, and preserves all stations/chests.
  ## - "balcony": cuts a safe 1x2 doorway on an open side wall (preserving stations/chests), attaches
  ##   a 3x2 timber balcony deck with solid ground supports, perimeter fence railings, lighting, and door.
  ## - "expand": fuses a contiguous +3-block in-place wing onto an open side (floor, walls, glazed
  ##   windows, roof, lighting) and cuts a safe 2-wide x 2-tall interior archway through the shared wall.
  let featLow = feature.toLowerAscii().strip()
  let wantBalcony = "balcony" in featLow or "porch" in featLow or "deck" in featLow or "terrace" in featLow
  let wantExpand = (not wantBalcony) and ("expand" in featLow or "enlarge" in featLow or "bigger" in featLow or
    "wing" in featLow or "extend" in featLow or "add_room" in featLow)
  let normFeature = if wantBalcony: "balcony" elif wantExpand: "expand" else: ""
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
  var existingDoor = false
  for dx in 0..<w:
    for dz in 0..<d:
      if dx != 0 and dx != w - 1 and dz != 0 and dz != d - 1: continue
      if (dx == 0 or dx == w - 1) and (dz == 0 or dz == d - 1): continue
      let b = blocks.getOrDefault((minX + dx, bestFloorY + 1, minZ + dz))
      if b.endsWith("_door"):
        doorDx = dx
        doorDz = dz
        existingDoor = true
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
  let mainDoorWorld: BlockPos = (minX + doorDx, bestFloorY + 1, minZ + doorDz)
  var clearList: seq[BlockPos]
  var worldCells: seq[tuple[pos: BlockPos, item: string, fc: string]]
  var outMinX = minX
  var outMaxX = maxX
  var outMinZ = minZ
  var outMaxZ = maxZ
  var minDy = 0
  var maxDy = roofDy

  template addWorld(wx, wy, wz: int, it: string, fc = "") =
    outMinX = min(outMinX, wx)
    outMaxX = max(outMaxX, wx)
    outMinZ = min(outMinZ, wz)
    outMaxZ = max(outMaxZ, wz)
    minDy = min(minDy, wy - bestFloorY)
    maxDy = max(maxDy, wy - bestFloorY)
    worldCells.add ((wx, wy, wz), it, fc)

  # Helpers for balcony / expansion side selection (preferring non-front-door clear sides).
  var balcDoorWorld = none(BlockPos)
  var expandSide = -1
  var expandArch: HashSet[(int, int)]

  if wantBalcony:
    var bestSide = -1
    var bestScore = -999999
    var bestDoorXZ = (0, 0)
    for side in 0..3:
      let ed = entranceDir(side) # outward unit vector (0=N:-Z, 1=E:+X, 2=S:+Z, 3=W:-X)
      let alongX = side in [0, 2]
      let span = if alongX: w else: d
      if span < 3: continue
      let mid = span div 2
      for offset in [0, -1, 1]:
        let idx = mid + offset
        if idx <= 0 or idx >= span - 1: continue
        let wallX = if alongX: minX + idx else: (if side == 1: maxX else: minX)
        let wallZ = if alongX: (if side == 0: minZ else: maxZ) else: minZ + idx
        if (wallX, bestFloorY + 1, wallZ) == mainDoorWorld: continue
        # Never break protected stations on the wall or directly behind the balcony doorway.
        let w1 = blocks.getOrDefault((wallX, bestFloorY + 1, wallZ))
        let w2 = blocks.getOrDefault((wallX, bestFloorY + 2, wallZ))
        let in1 = blocks.getOrDefault((wallX - ed.dx, bestFloorY + 1, wallZ - ed.dz))
        let in2 = blocks.getOrDefault((wallX - ed.dx, bestFloorY + 2, wallZ - ed.dz))
        if isProtectedStation(w1) or isProtectedStation(w2) or w1.endsWith("_door"): continue
        if (in1 != "" and not isReplaceable(in1) and in1 != "torch") or
            (in2 != "" and not isReplaceable(in2)):
          continue
        # Verify 3-wide x 2-deep exterior balcony volume is clear of buildings/stations/crops/rails.
        var okSpace = true
        for lat in -1..1:
          for dist in 1..2:
            let bx = wallX + ed.dx * dist + (if alongX: lat else: 0)
            let bz = wallZ + ed.dz * dist + (if alongX: 0 else: lat)
            for dy in 0..3:
              let blk = blocks.getOrDefault((bx, bestFloorY + dy, bz))
              if isBuildingWall(blk) or isProtectedStation(blk) or isHazardFluid(blk) or
                  blk == "rail" or blk.endsWith("_rail"):
                okSpace = false
                break
              if dy >= 1 and blk != "" and not isReplaceable(blk):
                okSpace = false
                break
            if not okSpace: break
          if not okSpace: break
        if not okSpace: continue
        var score = (if side != facing: 60 else: 0) - abs(offset) * 10
        if score > bestScore:
          bestScore = score
          bestSide = side
          bestDoorXZ = (wallX, wallZ)
    if bestSide < 0:
      return none(RemodelPlan)
    let ed = entranceDir(bestSide)
    let alongX = bestSide in [0, 2]
    let (bdxW, bdzW) = bestDoorXZ
    balcDoorWorld = some((bdxW, bestFloorY + 1, bdzW))
    # Clear existing non-protected wall blocks at the 1x2 balcony doorway.
    for dy in 1..2:
      let wp: BlockPos = (bdxW, bestFloorY + dy, bdzW)
      let cur = blocks.getOrDefault(wp)
      if cur != "" and not isReplaceable(cur) and not isProtectedStation(cur):
        clearList.add wp
    let bDoorFacing = ["south", "west", "north", "east"][bestSide mod 4]
    addWorld(bdxW, bestFloorY + 1, bdzW, doorMat, bDoorFacing)
    # Build 3-wide x 2-deep projecting timber balcony deck + solid ground supports + perimeter fence railing + corner torch.
    var torchAdded = false
    for lat in -1..1:
      for dist in 1..2:
        let bx = bdxW + ed.dx * dist + (if alongX: lat else: 0)
        let bz = bdzW + ed.dz * dist + (if alongX: 0 else: lat)
        # Solid support pillar under outer corners when balcony projects above lower ground.
        if dist == 2 and (lat == -1 or lat == 1):
          for sy in countdown(bestFloorY - 1, bestFloorY - 2):
            let sb = blocks.getOrDefault((bx, sy, bz))
            if sb == "" or isReplaceable(sb):
              addWorld(bx, sy, bz, wallMat)
            else:
              break
        let flCur = blocks.getOrDefault((bx, bestFloorY, bz))
        if flCur in ["grass_block", "dirt", "coarse_dirt", "podzol", "sand", "gravel", "snow_block"]:
          clearList.add (bx, bestFloorY, bz)
          addWorld(bx, bestFloorY, bz, floorMat)
        elif flCur == "" or isReplaceable(flCur):
          addWorld(bx, bestFloorY, bz, floorMat)
        # Outer 3 edges of the 3x2 deck get mob-proof fence railings at dy = 1.
        let isOuterEdge = (dist == 2) or (lat == -1) or (lat == 1)
        if isOuterEdge:
          addWorld(bx, bestFloorY + 1, bz, fenceMat)
          if not torchAdded and dist == 2 and lat == 1:
            addWorld(bx, bestFloorY + 2, bz, "torch")
            torchAdded = true

  elif wantExpand:
    var bestSide = -1
    var bestScore = -999999
    var bestArchCols: seq[(int, int)]
    for side in 0..3:
      if side == facing and existingDoor: continue
      let ed = entranceDir(side)
      let alongX = side in [0, 2]
      let span = if alongX: w else: d
      if span < 4: continue
      # Check contiguous 3-block-deep expansion zone matching house width/depth.
      var okZone = true
      for i in 0 ..< span:
        for dist in 1..3:
          let ex = if alongX: minX + i else: (if side == 1: maxX + dist else: minX - dist)
          let ez = if alongX: (if side == 0: minZ - dist else: maxZ + dist) else: minZ + i
          for dy in 0..roofDy:
            let blk = blocks.getOrDefault((ex, bestFloorY + dy, ez))
            if isBuildingWall(blk) or isProtectedStation(blk) or isHazardFluid(blk) or
                blk == "rail" or blk.endsWith("_rail"):
              okZone = false
              break
            if dy >= 1 and blk != "" and not isReplaceable(blk):
              okZone = false
              break
          if not okZone: break
          # Require solid ground within 2 blocks beneath the expansion floor.
          var hasBase = false
          for gy in (bestFloorY - 2)..bestFloorY:
            let gb = blocks.getOrDefault((ex, gy, ez))
            if gb != "" and not isReplaceable(gb) and not isHazardFluid(gb):
              hasBase = true
              break
          if not hasBase:
            okZone = false
            break
        if not okZone: break
      if not okZone: continue
      # Find the widest clear archway (prefer 2-wide, allow 1-wide when chests/stations line compact walls).
      var arch: seq[(int, int)]
      var bestSideArch: seq[(int, int)]
      for i in 1 ..< span - 1:
        let wx = if alongX: minX + i else: (if side == 1: maxX else: minX)
        let wz = if alongX: (if side == 0: minZ else: maxZ) else: minZ + i
        let w1 = blocks.getOrDefault((wx, bestFloorY + 1, wz))
        let w2 = blocks.getOrDefault((wx, bestFloorY + 2, wz))
        let in1 = blocks.getOrDefault((wx - ed.dx, bestFloorY + 1, wz - ed.dz))
        let in2 = blocks.getOrDefault((wx - ed.dx, bestFloorY + 2, wz - ed.dz))
        if (not isProtectedStation(w1)) and (not isProtectedStation(w2)) and (not w1.endsWith("_door")) and
            (in1 == "" or isReplaceable(in1) or in1 == "torch") and (in2 == "" or isReplaceable(in2)):
          arch.add (wx, wz)
          if arch.len > bestSideArch.len:
            bestSideArch = arch
          if bestSideArch.len == 2: break
        else:
          arch.setLen(0)
      if bestSideArch.len < 1: continue
      let score = (if side != facing: 50 else: 0) + bestSideArch.len * 20 + span * 5
      if score > bestScore:
        bestScore = score
        bestSide = side
        bestArchCols = bestSideArch
    if bestSide < 0:
      return none(RemodelPlan)
    expandSide = bestSide
    for col in bestArchCols:
      expandArch.incl col
      for dy in 1..2:
        let wp: BlockPos = (col[0], bestFloorY + dy, col[1])
        let cur = blocks.getOrDefault(wp)
        if cur != "" and not isReplaceable(cur) and not isProtectedStation(cur):
          clearList.add wp
    let alongX = bestSide in [0, 2]
    let span = if alongX: w else: d
    # Build contiguous +3-block wing fused onto existing house (floor, walls, fenced windows, roof, torch).
    for i in 0 ..< span:
      for dist in 1..3:
        let ex = if alongX: minX + i else: (if bestSide == 1: maxX + dist else: minX - dist)
        let ez = if alongX: (if bestSide == 0: minZ - dist else: maxZ + dist) else: minZ + i
        # Floor + 1-block footing if terrain dips below floorY; replace natural turf with matching wood floor.
        let below = blocks.getOrDefault((ex, bestFloorY - 1, ez))
        if below == "" or isReplaceable(below):
          addWorld(ex, bestFloorY - 1, ez, floorMat)
        let flCur = blocks.getOrDefault((ex, bestFloorY, ez))
        if flCur != floorMat and flCur in ["grass_block", "dirt", "coarse_dirt", "podzol", "sand", "gravel", "snow_block"]:
          clearList.add (ex, bestFloorY, ez)
        if flCur != floorMat:
          addWorld(ex, bestFloorY, ez, floorMat)
        # Outer walls on the 3 new exterior faces.
        let isOuter = (dist == 3) or (i == 0) or (i == span - 1)
        let isCorner = (dist == 3) and (i == 0 or i == span - 1)
        if isOuter:
          for dy in 1 ..< roofDy:
            let isWindow = (dy == 2) and (not isCorner) and
              ((dist == 3 and i == span div 2) or (dist == 2 and (i == 0 or i == span - 1)))
            addWorld(ex, bestFloorY + dy, ez, if isWindow: fenceMat else: wallMat)
        # Roof seamlessly fused at roofDy.
        addWorld(ex, bestFloorY + roofDy, ez, roofMat)
    # Interior torch inside the new expanded wing.
    let tx = if alongX: minX + span div 2 else: (if bestSide == 1: maxX + 2 else: minX - 2)
    let tz = if alongX: (if bestSide == 0: minZ - 2 else: maxZ + 2) else: minZ + span div 2
    addWorld(tx, bestFloorY + 1, tz, "torch")

  # 5. Floor: fill only air/replaceable gaps in existing footprint (including doorway threshold).
  for dx in 0..<w:
    for dz in 0..<d:
      let wx = minX + dx
      let wz = minZ + dz
      let b = blocks.getOrDefault((wx, bestFloorY, wz))
      if isReplaceable(b):
        addWorld(wx, bestFloorY, wz, floorMat)

  # 6. Existing perimeter walls (dy = 1 .. roofDy - 1): seal cutouts, glaze 1x1 windows with fence,
  #    preserve existing blocks, and leave balcony doorway / expansion archway open.
  for dy in 1 ..< roofDy:
    for dx in 0..<w:
      for dz in 0..<d:
        let onEdge = dx == 0 or dx == w - 1 or dz == 0 or dz == d - 1
        if not onEdge: continue
        let wx = minX + dx
        let wz = minZ + dz
        if dx == doorDx and dz == doorDz and dy in 1..2: continue
        if balcDoorWorld.isSome and wx == balcDoorWorld.get().x and wz == balcDoorWorld.get().z and dy in 1..2: continue
        if (wx, wz) in expandArch and dy in 1..2: continue
        let cur = blocks.getOrDefault((wx, bestFloorY + dy, wz))
        if cur != "" and not isReplaceable(cur): continue
        let isCorner = (dx == 0 or dx == w - 1) and (dz == 0 or dz == d - 1)
        var isWindowGap = false
        if dy == 2 and not isCorner:
          let below = blocks.getOrDefault((wx, bestFloorY + 1, wz))
          if below != "" and not isReplaceable(below):
            let alongX = (dz == 0 or dz == d - 1)
            let leftBlk = blocks.getOrDefault((wx - ord(alongX), bestFloorY + 2, wz - ord(not alongX)))
            let rightBlk = blocks.getOrDefault((wx + ord(alongX), bestFloorY + 2, wz + ord(not alongX)))
            if (leftBlk != "" and not isReplaceable(leftBlk)) and
                (rightBlk != "" and not isReplaceable(rightBlk)):
              isWindowGap = true
        addWorld(wx, bestFloorY + dy, wz, if isWindowGap: fenceMat else: wallMat)

  # 7. Existing roof (dy = roofDy): fill only missing air/snow gaps across roof deck.
  for dx in 0..<w:
    for dz in 0..<d:
      let wx = minX + dx
      let wz = minZ + dz
      let cur = blocks.getOrDefault((wx, bestFloorY + roofDy, wz))
      if cur == "" or isReplaceable(cur):
        addWorld(wx, bestFloorY + roofDy, wz, roofMat)

  # 8. Main exterior door cell (always included so builder installs if missing and build_checks verifies 2-way crossing & closure).
  let mainDoorFc = if existingDoor: "" else: doorFacing
  addWorld(mainDoorWorld.x, mainDoorWorld.y, mainDoorWorld.z, doorMat, mainDoorFc)

  # 9. Interior torch if none exists inside the original room yet.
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
          addWorld(minX + dx, bestFloorY + 1, minZ + dz, "torch")
          placedTorch = true
          break

  # Convert worldCells into a Blueprint relative to (outMinX, bestFloorY, outMinZ).
  var bp = Blueprint(
    name: "remodel",
    width: outMaxX - outMinX + 1,
    height: maxDy + 1,
    depth: outMaxZ - outMinZ + 1
  )
  var seenPos: HashSet[BlockPos]
  for entry in worldCells:
    if entry.pos in seenPos: continue
    seenPos.incl entry.pos
    bp.cells.add BlueprintCell(
      dx: entry.pos.x - outMinX,
      dy: entry.pos.y - bestFloorY,
      dz: entry.pos.z - outMinZ,
      item: entry.item,
      facing: entry.fc
    )
  bp.sortBlueprint()
  let mainDoorCell = BlueprintCell(
    dx: mainDoorWorld.x - outMinX,
    dy: 1,
    dz: mainDoorWorld.z - outMinZ,
    item: doorMat,
    facing: mainDoorFc
  )
  some(RemodelPlan(
    origin: (outMinX, bestFloorY, outMinZ),
    facing: facing,
    wood: wood,
    blueprint: bp,
    doorPos: mainDoorWorld,
    mainDoorCell: mainDoorCell,
    clearCells: clearList,
    feature: normFeature
  ))

proc startRemodelBuilding*(task: var BotTask, view: ActorView,
    targetX, targetY, targetZ: Option[int], recipient: string, anchorPlayer = "", feature = "") =
  ## Start a structured in-place building remodel / balcony / expansion task (#64).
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
  let modeLabel = if feature.strip().len > 0: feature.strip() else: "remodel"
  var startStatus = &"inspecting existing building near {anchor.x}, {anchor.y}, {anchor.z} for in-place {modeLabel}"
  if dist2(view.x, view.z, anchor.x.float64 + 0.5, anchor.z.float64 + 0.5) > 12.0:
    startPhase = bsApproachAnchor
    startNav = initNav(anchor.x.float64 + 0.5, anchor.y.float64, anchor.z.float64 + 0.5, 4.0)
    startStatus = &"walking to {anchor.x}, {anchor.y}, {anchor.z} to inspect building for {modeLabel}"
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
    remodelFeature: feature.strip(),
    origin: anchor,
    woodPrefix: wood,
    restoring: true,
    replyRecipient: recipient
  )
