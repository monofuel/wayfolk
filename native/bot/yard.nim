## Plan repairs in observed yard basins without covering an unseen cave or mine.

import
  std/[algorithm, json, options, sets, strformat, strutils, tables],
  ./[breach_audit, mine_routes, perimeter_wall, rail_audit, types, visual_capture]

const
  Cardinal = [(1, 0), (-1, 0), (0, 1), (0, -1)]
  ScanBelow* = 12
  MaxShallowDepth = 2

type
  Column = tuple[x, z: int]
  Survey = Table[BlockPos, string]

proc ground*(name: string): bool =
  ## Only full, stable floor blocks can support a repair.
  name in ["grass_block", "dirt", "coarse_dirt", "rooted_dirt", "podzol", "mycelium",
    "stone", "cobblestone", "cobbled_deepslate", "deepslate", "andesite", "granite",
    "diorite", "clay", "snow_block", "stone_bricks", "tuff"]

proc open(name: string): bool =
  ## Treat missing cells in a successful region response as air.
  name in ["", "air", "cave_air", "snow", "grass", "tall_grass", "fern"]

proc isPortalBlock(name: string): bool =
  name.endsWith("_door") or name.endsWith("_fence_gate")

proc isRimSupport(name: string): bool =
  ground(name) or name.endsWith("_planks") or name == "dirt_path" or
    name.endsWith("_log") or isPortalBlock(name) or
    name in ["bricks", "mossy_cobblestone", "polished_deepslate", "deepslate_bricks"]

proc protected*(b: Survey, x, y, z: int): bool =
  ## Preserve marked access, portal blocks and built stairs in and beside a depression.
  for (dx, dz) in Cardinal:
    for dy in -ScanBelow..2:
      let name = b.getOrDefault((x + dx, y + dy, z + dz))
      if name.endsWith("_stairs") or
          name in ["ladder", "nether_portal", "obsidian", "rail", "powered_rail"]:
        return true

proc mineAccess*(task: BotTask, x,z: int): bool =
  ## Reserve only positively identified mine access. A shop sign is not a mine.
  for sign in task.tidyMines:
    if nearMineMarker(sign,x,z): return true
    # Look for descending treads leading into the protected area, including a
    # missing surface step beyond the marker. Leave unrelated flat scars alone.
    for (dx,dz) in Cardinal:
      if (sign.x-x)*dx + (sign.z-z)*dz <= 0: continue
      for h in task.tidyCenter.y-ScanBelow..task.tidyCenter.y:
        if not insideRamp(sign,(x,h,z)): continue
        var seen = 0
        for i in 1..4:
          let
            p: BlockPos = (x+i*dx,h-i,z+i*dz)
            floor = task.tidyBlocks.getOrDefault(p)
          if (ground(floor) or floor.endsWith("_stairs")) and
              open(task.tidyBlocks.getOrDefault((p.x,p.y+1,p.z))):
            inc seen
        if seen >= 3: return true

proc grade(b: Survey, c: BlockPos, r: int): int =
  ## Estimate local grade from the median of visible yard surfaces near the actor.
  var heights: seq[int]
  for x in c.x - r..c.x + r:
    for z in c.z - r..c.z + r:
      for y in countdown(c.y, c.y - 2):
        if ground(b.getOrDefault((x,y,z))) and open(b.getOrDefault((x,y+1,z))):
          heights.add y
          break
  if heights.len == 0: return c.y - 1
  heights.sort()
  heights[heights.len div 2]

proc wallFace(b: Survey, x, y, z, floor: int): bool =
  ## Solid vertical building wall (or ground footing under a masonry/plank wall) enclosing a pit.
  let
    atY = b.getOrDefault((x, y, z))
    above = b.getOrDefault((x, y + 1, z))
  let wallAbove = above in ["cobblestone", "cobbled_deepslate", "stone_bricks", "bricks",
      "mossy_cobblestone", "polished_deepslate"] or above.endsWith("_planks") or above.endsWith("_log")
  if not (wallAbove and (ground(atY) or atY.endsWith("_planks") or atY.endsWith("_log"))): return false
  for h in floor..y:
    let blk = b.getOrDefault((x, h, z))
    if not (ground(blk) or blk.endsWith("_planks") or blk.endsWith("_log")): return false
  true

proc planBank(task: var BotTask, y: int) =
  ## Trim blind turf notches from the lip, even beside a larger open cut or building wall.
  ## Require an exit at the same grade on the low side, never a descending step.
  let c = task.tidyCenter
  if c.y notin y..y+1: return
  template at(x,h,z: int): string = task.tidyBlocks.getOrDefault((x,h,z))
  let r = task.tidyRadius - 1
  for x in c.x-r..c.x+r:
    for z in c.z-r..c.z+r:
      if task.mineAccess(x,z) or task.tidyBlocks.protected(x,y,z): continue
      if at(x,y,z) notin ["","snow"] or not open(at(x,y+1,z)) or not open(at(x,y+2,z)): continue
      let floor = if at(x,y-1,z) in ["","snow"]: y-2 else: y-1
      if at(x,floor,z) notin ["grass_block","dirt","stone"] or
          not ground(at(x,floor-1,z)) or not ground(at(x,floor-2,z)): continue
      var banks = 0
      var walkable = 0
      var landing: BlockPos
      for (dx,dz) in Cardinal:
        let a = x+dx
        let b = z+dz
        if at(a,y,b) in ["grass_block","dirt","dirt_path"] and ground(at(a,y-1,b)) and
            ground(at(a,floor,b)) and open(at(a,y+1,b)) and open(at(a,y+2,b)):
          if walkable == 0 or abs(a-c.x)+abs(b-c.z) < abs(landing.x-c.x)+abs(landing.z-c.z):
            landing = (a,y+1,b)
          inc walkable
          inc banks
        elif task.tidyBlocks.wallFace(a, y, b, floor):
          inc banks
        elif at(a,y,b) in ["","snow"] and ground(at(a,floor,b)) and
            (floor != y-2 or (ground(at(a,y-1,b)) and open(at(a,y+1,b))) or at(a,y-1,b) in ["","snow"]):
          discard
        else: banks = -4
      if banks >= 3 and walkable >= 1:
        # Walk only to the surveyed rim. Keep both layers of a column together.
        for h in floor+1..y:
          task.roadCells.add (x,h,z)
          task.surfaceBanks.add landing

proc findDoorLandingHoles*(task: BotTask): seq[BlockPos] =
  ## Fill holes beneath door and fence-gate landings so thresholds stay solid.
  let
    c = task.tidyCenter
    r = task.tidyRadius
    b = task.tidyBlocks
  var holes = initHashSet[BlockPos]()
  for p, name in task.tidyBlocks:
    if not isPortalBlock(name): continue
    # Skip the upper half of a two-block door; only its lower half anchors a landing.
    if name.endsWith("_door") and task.tidyBlocks.getOrDefault((p.x, p.y - 1, p.z)).endsWith("_door"): continue
    let floorLevel = p.y - 1
    for dx in -1..1:
      for dz in -1..1:
        let lx = p.x + dx
        let lz = p.z + dz
        if abs(lx - c.x) > r or abs(lz - c.z) > r: continue
        if task.mineAccess(lx, lz) or b.protected(lx, floorLevel, lz): continue
        if not open(b.getOrDefault((lx, floorLevel, lz))): continue
        let above = b.getOrDefault((lx, floorLevel + 1, lz))
        if not (open(above) or isPortalBlock(above)): continue
        var bottomY = floorLevel - 1
        while bottomY >= c.y - ScanBelow and open(b.getOrDefault((lx, bottomY, lz))): dec bottomY
        if floorLevel - bottomY > 4: continue
        if not ground(b.getOrDefault((lx, bottomY, lz))): continue
        for level in bottomY + 1..floorLevel:
          holes.incl (lx, level, lz)
  for h in holes: result.add h
  result.sort(proc(a, b: BlockPos): int =
    ## Fill bottom-up so each layer lands on the one below.
    cmp((a.y, a.x, a.z), (b.y, b.x, b.z)))

proc planTidyHoles*(task: var BotTask) =
  ## Flood outward across each depression. Reject open slopes, shafts, underground
  ## side passages and incomplete floors as a unit before scheduling any top tile.
  let
    c = task.tidyCenter
    r = task.tidyRadius
    b = task.tidyBlocks
    y = grade(b, c, r)
  var seen: HashSet[Column]
  task.roadCells.setLen(0)
  task.roadIdx = 0
  if task.buildingKind == "surface":
    task.surfaceBanks.setLen(0)
    task.planBank(y)
    if task.roadCells.len > 0:
      task.visualBefore = captureYardVolume(task.tidyBlocks, task.tidyLight, task.tidyCenter, task.roadCells, task.startedTick)
      task.visualLabel = "surface"
    return
  for x in c.x-r..c.x+r:
    for z in c.z-r..c.z+r:
      if (x,z) in seen or not open(b.getOrDefault((x,y,z))): continue
      if task.mineAccess(x,z): continue
      var
        pending: seq[Column] = @[(x,z)]
        cells: seq[BlockPos]
        enclosed = true
        rim = 0
        deep = false
        dark = false
      seen.incl (x,z)
      while pending.len > 0:
        let p = pending.pop()
        if abs(p.x-c.x) == r or abs(p.z-c.z) == r:
          enclosed = false
        if not open(b.getOrDefault((p.x,y+1,p.z))) or b.protected(p.x,y,p.z):
          enclosed = false
        var floorY = y-1
        while floorY >= c.y-ScanBelow and open(b.getOrDefault((p.x,floorY,p.z))):
          dec floorY
        if y-floorY > MaxShallowDepth: deep = true
        if not ground(b.getOrDefault((p.x,floorY,p.z))):
          enclosed = false
        for level in floorY+1..y:
          cells.add (p.x,level,p.z)
          if task.tidyLight.getOrDefault((p.x,level,p.z), -1) < 8: dark = true
        for (dx,dz) in Cardinal:
          let n: Column = (p.x+dx,p.z+dz)
          if abs(n.x-c.x) > r or abs(n.z-c.z) > r: continue
          let edge = b.getOrDefault((n.x,y,n.z))
          if open(edge):
            if task.mineAccess(n.x,n.z):
              # A shallow neighboring scar can be repaired without entering the access.
              # Leave deeper connected passages open rather than walling off a stair.
              if floorY < y-1: enclosed = false
              continue
            if n notin seen:
              seen.incl n
              pending.add n
          elif isRimSupport(edge):
            let above = b.getOrDefault((n.x,y+1,n.z))
            if open(above) or above.endsWith("_sign") or above in ["torch", "wall_torch"] or
                isPortalBlock(above) or b.wallFace(n.x, y, n.z, floorY):
              inc rim
            for level in floorY+1..<y:
              let sub = b.getOrDefault((n.x,level,n.z))
              if not isRimSupport(sub): enclosed = false
          else:
            enclosed = false
      if enclosed and rim >= 3:
        if deep and dark:
          inc task.tidyDark
        else:
          task.roadCells.add cells
      elif deep:
        inc task.tidyUnresolved
  let doorHoles = task.findDoorLandingHoles()
  if doorHoles.len > 0:
    var have = initHashSet[BlockPos]()
    for cell in task.roadCells: have.incl cell
    for hole in doorHoles:
      if hole notin have:
        have.incl hole
        task.roadCells.add hole
  task.roadCells.sort(proc(a,b: BlockPos): int =
    ## Complete every lower layer before any of its caps.
    cmp((a.y,a.x,a.z), (b.y,b.x,b.z)))
  if task.roadCells.len > 0 or task.tidyDark + task.tidyUnresolved > 0:
    task.visualBefore = captureYardVolume(task.tidyBlocks, task.tidyLight, task.tidyCenter, task.roadCells, task.startedTick)
    task.visualLabel = if task.buildingKind.len > 0: task.buildingKind else: "yard"
  task.tidyBlocks.clear()
  task.tidyLight.clear()

proc yardScan*(task: BotTask): BotQueryReq =
  ## Pair four terrain regions with matching light volumes, clipping to build limits.
  let
    c = task.tidyCenter
    r = task.tidyRadius
    q = task.tidyTileIdx
    x1 = if (q and 1) == 0: c.x - r else: c.x + 1
    x2 = if (q and 1) == 0: c.x else: c.x + r
    z1 = if (q and 2) == 0: c.z - r else: c.z + 1
    z2 = if (q and 2) == 0: c.z else: c.z + r
    below = if task.buildingKind == "ascent": 4 elif task.buildingKind in ["audit","breach","rails","reclaim"]: 8 else: ScanBelow
    bottom = max(-64, c.y - below)
    top = min(319, c.y + 15 - below)
    box = &"{x1},{bottom},{z1},{x2},{top},{z2}"
  BotQueryReq(kind: if q < 4: "region" else: "blockLightRegion", payload: box)

proc findWideYardDepressions*(task: BotTask, gy: int): tuple[pits, cols: int, first: BlockPos] =
  ## Detect wide multi-column grade-plane depressions (quarry trenches) for breach audits.
  let
    c = task.tidyCenter
    r = task.tidyRadius
    b = task.tidyBlocks
  var seen: HashSet[Column]
  for x in (c.x - r + 1)..(c.x + r - 1):
    for z in (c.z - r + 1)..(c.z + r - 1):
      let seed: Column = (x, z)
      if seed in seen: continue
      if task.mineAccess(x, z) or b.protected(x, gy, z): continue
      if not open(b.getOrDefault((x, gy + 1, z))): continue
      if not open(b.getOrDefault((x, gy, z))): continue
      if not open(b.getOrDefault((x, gy - 1, z))): continue
      var
        pending: seq[Column] = @[seed]
        comp: seq[Column] = @[]
        enclosed = true
        rim = 0
      seen.incl seed
      while pending.len > 0:
        let p = pending.pop()
        comp.add p
        if abs(p.x - c.x) == r or abs(p.z - c.z) == r:
          enclosed = false
        var floorY = gy - 2
        while floorY >= c.y - ScanBelow and open(b.getOrDefault((p.x, floorY, p.z))):
          dec floorY
        if gy - floorY > 6 or not ground(b.getOrDefault((p.x, floorY, p.z))):
          enclosed = false
        for (dx, dz) in Cardinal:
          let n: Column = (p.x + dx, p.z + dz)
          if abs(n.x - c.x) > r or abs(n.z - c.z) > r:
            enclosed = false
            continue
          if open(b.getOrDefault((n.x, gy, n.z))) and open(b.getOrDefault((n.x, gy - 1, n.z))):
            if task.mineAccess(n.x, n.z) or b.protected(n.x, gy, n.z):
              enclosed = false
            elif not open(b.getOrDefault((n.x, gy + 1, n.z))):
              enclosed = false
            elif n notin seen:
              seen.incl n
              pending.add n
          elif isRimSupport(b.getOrDefault((n.x, gy, n.z))) and
              isRimSupport(b.getOrDefault((n.x, gy - 1, n.z))):
            inc rim
          else:
            enclosed = false
      if enclosed and rim >= 3 and comp.len > 0:
        if result.pits == 0:
          result.first = (comp[0].x, gy, comp[0].z)
        inc result.pits
        result.cols += comp.len

proc auditRemnants*(task: var BotTask) =
  ## Report suspended masonry and partial portal bars. Never infer permission to mine.
  var faults: seq[string]
  var faultPts: seq[BlockPos]
  var primaryPts: seq[BlockPos]
  var perimeterCovered = false
  template empty(p: BlockPos): bool =
    task.tidyLight.hasKey(p) and task.tidyBlocks.getOrDefault(p) in ["","air","snow"]
  const craftedMasonry = ["cobblestone", "cobbled_deepslate", "stone_bricks"]
  const masonry = ["cobblestone", "cobbled_deepslate", "stone_bricks", "stone"]
  var masonryHoles: HashSet[BlockPos]
  for p, name in task.tidyBlocks:
    if name notin ["cobblestone","obsidian","dirt"]: continue
    if not empty((p.x,p.y-1,p.z)): continue
    let openTop = empty((p.x,p.y+1,p.z))
    var neighbors = 0
    for (dx,dz) in Cardinal:
      let q: BlockPos = (p.x+dx,p.y,p.z+dz)
      if empty(q): continue
      inc neighbors
      if name == "obsidian" and task.tidyBlocks.getOrDefault(q) == "obsidian" and
          openTop and empty((q.x,q.y+1,q.z)) and
          empty((p.x,p.y+4,p.z)) and empty((q.x,q.y+4,q.z)):
        faults.add &"possible partial portal at {p.x},{p.y},{p.z}"
        faultPts.add p
        break
    if openTop and neighbors == 0:
      faults.add &"floating {name} at {p.x},{p.y},{p.z}"
      faultPts.add p
    elif openTop and name == "cobblestone" and neighbors == 1 and empty((p.x,p.y-2,p.z)):
      # Require open air beside the drop beneath `p` so a lintel capping a 4-walled lit stairwell is not false-flagged.
      var openUnderSide = false
      for (dx,dz) in Cardinal:
        if empty((p.x+dx, p.y-1, p.z+dz)):
          openUnderSide = true
          break
      if openUnderSide:
        faults.add &"overhanging {name} at {p.x},{p.y},{p.z}"
        faultPts.add p
  for p, _ in task.tidyLight:
    if p in masonryHoles or p.y < task.tidyCenter.y - 1 or task.mineAccess(p.x, p.z): continue
    if not empty(p) or not empty((p.x,p.y+1,p.z)) or not empty((p.x,p.y-1,p.z)): continue
    var rim = 0
    var craftedRim = 0
    for (dx,dz) in Cardinal:
      let nb = task.tidyBlocks.getOrDefault((p.x+dx,p.y,p.z+dz))
      if nb in masonry:
        inc rim
        if nb in craftedMasonry: inc craftedRim
    # Require surface elevation (>= tidyCenter.y - 1) and >=2 crafted masonry blocks in the rim so
    # underground basements, mine ramps, and natural stone caves are never false-flagged as surface holes.
    if rim >= 3 and craftedRim >= 2:
      masonryHoles.incl p
      faults.add &"masonry hole at {p.x},{p.y},{p.z}"
      faultPts.add p
  let track = task.railAudit()
  if track.len > 0: faults.add track
  if task.buildingKind in ["audit", "breach"]:
    let
      c = task.tidyCenter
      r = task.tidyRadius
      leaks = findBuildingEnclosureLeaks(task.tidyBlocks, task.tidyLight,
        c.x - r, c.x + r, c.y - 4, c.y + 7, c.z - r, c.z + r)
    for lk in leaks:
      faults.add lk.formatBuildingLeak()
      primaryPts.add lk.pos
    let doorHoles = task.findDoorLandingHoles()
    if doorHoles.len > 0:
      let dh = doorHoles[^1]
      faults.add &"unsafe door landing ({doorHoles.len} missing fill blocks) at {dh.x},{dh.y},{dh.z}"
      primaryPts.add dh
  if task.buildingKind == "breach":
    let
      c = task.tidyCenter
      r = task.tidyRadius
      gy = grade(task.tidyBlocks, c, r)
      rep = findMobBreaches(task.tidyBlocks, c.x - r, c.x + r, c.y - 7, c.y + 4,
        c.z - r, c.z + r, c, task.mineHull, task.tidyLight)
      p = rep.breachPos
      repairableCrawl = rep.kind in {bkCrawl, bkWalk} and p.y >= gy and
        not task.mineAccess(p.x, p.z) and task.tidyBlocks.isMasonryCrawlOpening(p)
      msg = if repairableCrawl and rep.kind != bkCrawl:
        rep.formatBreach().replace("mob breach", "1-block crawl mob breach")
      elif rep.kind == bkCrawl and not repairableCrawl:
        rep.formatBreach().replace("1-block crawl mob breach", "mob breach") &
          " (narrow route needs review)"
      else: rep.formatBreach()
    if task.mineHull.isSome:
      let h = task.mineHull.get()
      perimeterCovered = c.x-r < h.minX and c.x+r > h.maxX and c.z-r < h.minZ and c.z+r > h.maxZ
    if msg.len > 0:
      faults.add msg
      primaryPts.add rep.breachPos
    # Detect enclosed 2-deep yard pits inside the breach survey so autonomous repair (#94)
    # discovers deep surface hazards in the same audit pass without false-flagging natural 1-block slopes.
    let underground = darkCoveredFloors(task.tidyBlocks, task.tidyLight, c, gy, r)
    if underground.count > 0:
      let p = underground.nearest
      faults.add &"{underground.count} dark covered floor cells below grade near {p.x},{p.y},{p.z}"
      primaryPts.add p
    let widePits = task.findWideYardDepressions(gy)
    if widePits.pits > 0:
      faults.add &"{widePits.pits} deep yard pit(s) at {widePits.first.x},{widePits.first.y},{widePits.first.z}"
      primaryPts.add widePits.first
    if task.mineHull.isSome:
      let obsolete = findObsoleteInteriorWalls(task.tidyBlocks, task.mineHull.get(),
        task.protectedBuildings, gy)
      if obsolete.len > 0:
        let p = obsolete[0]
        var q = p
        for cand in obsolete:
          if (cand.x == p.x and cand.y == p.y) or (cand.z == p.z and cand.y == p.y):
            if (cand.x == p.x and q.x == p.x) or (cand.z == p.z and q.z == p.z):
              q = cand
        if p == q:
          faults.add &"obsolete interior wall ({obsolete.len} cols) at {p.x},{p.y},{p.z}"
        else:
          faults.add &"obsolete interior wall ({obsolete.len} cols) at {p.x},{p.y},{p.z}..{q.x},{q.y},{q.z}"
        primaryPts.add p
  if task.buildingKind == "reclaim":
    if task.railCells.len == 0:
      task.finished = true
      task.message = "No complete nearby stub matches the placement record."
      return
    task.kind = tkLayRails
    task.railPhase = rlRemoveCorner
    task.targetPos = task.railCells[0]
    task.status = "recovering isolated track from interrupted line"
    return
  if task.buildingKind == "rails" and task.railCells.len == 1:
    task.targetPos = task.railCells[0]
    task.railSurfaceY = task.targetPos.y
    task.targetItem = "rail"
    task.kind = tkLayRails
    task.railPhase = rlRemoveCorner
    task.status = &"replacing powered corner at {task.targetPos}"
    return
  faults.sort()
  let auditAnchors = primaryPts & faultPts
  if auditAnchors.len > 0:
    task.tidyCenter = (auditAnchors[0].x, auditAnchors[0].y + 1, auditAnchors[0].z)
  task.visualBefore = captureYardVolume(task.tidyBlocks, task.tidyLight, task.tidyCenter, auditAnchors, task.startedTick)
  task.visualAfter = task.visualBefore
  task.visualExtras.setLen(0)
  var uncovered: seq[BlockPos]
  for p in auditAnchors:
    if not task.visualBefore.contains(p):
      uncovered.add p
  while uncovered.len > 0 and task.visualExtras.len < 3:
    let extra = captureYardVolume(task.tidyBlocks, task.tidyLight,
      (uncovered[0].x, uncovered[0].y + 1, uncovered[0].z), uncovered, task.startedTick)
    task.visualExtras.add extra
    var nextUncovered: seq[BlockPos]
    for p in uncovered:
      if not extra.contains(p):
        nextUncovered.add p
    if nextUncovered.len == uncovered.len: break
    uncovered = nextUncovered
  task.visualLabel = if task.buildingKind.len > 0: task.buildingKind else: "audit"
  task.finished = true
  task.ok = faults.len == 0
  task.message = if task.ok:
    if task.buildingKind == "breach" and perimeterCovered:
      "No mob breaches, building enclosure leaks, isolated masonry, unsupported portal bars or track faults found within the surveyed perimeter."
    elif task.buildingKind == "breach":
      "No defects found in this local survey. The full perimeter was outside its bounds."
    else:
      "No isolated masonry, unsupported portal bars or track faults found in this survey."
  else:
    faults.join("; ")

proc acceptYardScan*(task: var BotTask, kind, reply: string): bool =
  ## Missing light is never evidence that a cavity is safe to close.
  let request = task.yardScan()
  if kind != request.kind or reply.startsWith("error:"): return false
  let
    box = request.payload.split(',')
    x1 = parseInt(box[0])
    y1 = parseInt(box[1])
    z1 = parseInt(box[2])
    x2 = parseInt(box[3])
    y2 = parseInt(box[4])
    z2 = parseInt(box[5])
  var samples: Table[BlockPos,int]
  if reply.len > 0:
    try:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len != 4: return false
        let p: BlockPos = (parseInt(parts[0]),parseInt(parts[1]),parseInt(parts[2]))
        if p.x notin x1..x2 or p.y notin y1..y2 or p.z notin z1..z2: return false
        if kind == "region":
          task.tidyBlocks[p] = parts[3]
        else:
          let level = parseInt(parts[3])
          if level notin 0..15 or samples.hasKey(p): return false
          samples[p] = level
    except ValueError:
      return false
  if kind == "blockLightRegion":
    if samples.len != (x2-x1+1)*(y2-y1+1)*(z2-z1+1): return false
    for p, level in samples: task.tidyLight[p] = level
  inc task.tidyTileIdx
  if task.tidyTileIdx == 8:
    if task.buildingKind in ["audit","breach","rails","reclaim"]:
      task.auditRemnants()
      return true
    task.roadPhase = rdYardSigns
    task.minePhase = mnFindMineSign
    task.candidates.setLen(0)
  true

proc signQuery*(task: BotTask): BotQueryReq =
  ## Include the four-block apron outside the last surveyed column.
  if task.roadPhase == rdYardSigns:
    return BotQueryReq(kind: "findBlocks", payload: task.signPattern(), radius: 24)
  let p = task.candidates[task.candidateIdx]
  BotQueryReq(kind: "inspect", payload: $(%*{"x":p.x,"y":p.y,"z":p.z}))

proc yardReady*(task: var BotTask, kind, reply: string): bool =
  ## Gather all markers, including those after page one, before planning any work.
  try:
    case task.roadPhase
    of rdTidyScan:
      if task.acceptYardScan(kind,reply): return false
    of rdYardSigns:
      if kind == "findBlocks" and parseJson(reply){"complete"}.getBool():
        task.readSignPage(reply)
        if task.finished or task.minePhase == mnFindMineSign: return false
        if task.candidates.len == 0: return true
        task.roadPhase = rdYardLabel
        return false
    of rdYardLabel:
      let doc = parseJson(reply)
      if kind == "inspect" and doc{"ok"}.getBool() and (doc.hasKey("front") or doc.hasKey("back")):
        if mineLabel(doc): task.tidyMines.add task.candidates[task.candidateIdx]
        inc task.candidateIdx
        return task.candidateIdx == task.candidates.len
    else: discard
  except CatchableError:
    discard
  task.finished = true
  task.ok = false
  task.message = "Incomplete yard, light or sign survey. No blocks changed."

proc supportedFill*(p: BlockPos, reply: string, depth = 1): bool =
  ## Recheck the exact supporting block and target before each survival placement.
  if reply.startsWith("error:"): return false
  var supports: HashSet[int]
  for row in reply.split(';'):
    let fields = row.split(',')
    if fields.len != 4: return false
    let pos: BlockPos = (parseInt(fields[0]),parseInt(fields[1]),parseInt(fields[2]))
    if pos == p and not open(fields[3]): return false
    if pos.x == p.x and pos.z == p.z and pos.y in p.y-depth..<p.y and ground(fields[3]):
      supports.incl pos.y
  supports.len == depth
