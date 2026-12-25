## Safe survival underground escape (#131, #132).
## Surveys 3D terrain around a stranded underground bot and plans the lowest-cost safe
## survival escape to rejoin `mineSteps` or reach a higher walkable landing:
##   1. Existing walkable stairs/treads (zero digging/placing — fixes obstructed route/off-step traps).
##   2. Layer-by-layer solid-supported scaffolding stairs using carried cobble/deepslate/dirt/planks.
##   3. Controlled natural-rock mining (never player builds, yard, signed ramps, or fluid-adjacent).
## Once on `mineSteps`, climbs the persisted route cleanly back toward the surface.

import
  std/[algorithm, heapqueue, json, math, options, sets, strformat, strutils, tables],
  ./[mine_routes, nav, types, yard]

const
  Cardinal = [(1, 0), (-1, 0), (0, 1), (0, -1)]
  Dirs6 = [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)]
  EscapeRadius* = 8
  EscapeScanBelow* = 3
  EscapeScanAbove* = 12
  MaxScaffoldHeight = 6
  ScaffoldItems = ["cobbled_deepslate", "cobblestone", "dirt", "spruce_planks", "oak_planks",
    "birch_planks", "dark_oak_planks", "andesite", "diorite", "granite", "tuff"]

type
  EscapePlan* = object
    found*: bool
    joinedRoute*: bool
    routeIdx*: int
    steps*: seq[EscapeStep]
    targetPos*: BlockPos
    reason*: string

  PQNode = object
    cost: int
    pos: BlockPos

proc `<`(a, b: PQNode): bool = a.cost < b.cost

proc isFluidBlock(name: string): bool =
  name in ["lava", "flowing_lava", "water", "flowing_water"]

proc isWaterBlock(name: string): bool =
  name in ["water", "flowing_water"]

proc hasAdjacentFluid(blocks: Table[BlockPos, string], p: BlockPos): bool =
  if isFluidBlock(blocks.getOrDefault(p)): return true
  for (dx, dy, dz) in Dirs6:
    if isFluidBlock(blocks.getOrDefault((p.x + dx, p.y + dy, p.z + dz))):
      return true
  false

proc hasNearbyLava(blocks: Table[BlockPos, string], p: BlockPos, r = 3): bool =
  for dx in -r..r:
    for dy in -2..2:
      for dz in -r..r:
        let b = blocks.getOrDefault((p.x + dx, p.y + dy, p.z + dz))
        if b == "lava" or b == "flowing_lava":
          return true
  false

proc isWalkFloor(name: string): bool =
  ground(name) or name.endsWith("_slab") or name.endsWith("_stairs") or
    name.endsWith("_planks") or name in ["dirt_path", "netherrack", "deepslate_bricks", "bricks"] or
    name.startsWith("polished_") or name.endsWith("_bricks") or name.endsWith("_tiles") or
    name.endsWith("_log") or name.endsWith("_wood") or name.endsWith("_copper") or
    name.endsWith("_terracotta") or name.endsWith("_concrete") or name.endsWith("_wool") or
    name in ["sandstone", "red_sandstone", "smooth_stone", "smooth_sandstone", "cut_sandstone",
      "copper_block", "terracotta", "calcite", "basalt", "blackstone", "moss_block",
      "packed_mud", "gravel", "sand", "red_sand", "farmland", "hay_block", "bookshelf",
      "crafting_table", "ice", "packed_ice", "blue_ice", "snow_block"]

proc isSlabBlock(name: string): bool =
  name.endsWith("_slab")

proc pickSlabScaffoldItem*(view: ActorView): string =
  for it in view.inventory:
    if it.count > 0 and it.item.endsWith("_slab"):
      return it.item
  ""

proc countSlabScaffoldBlocks*(view: ActorView): int =
  for it in view.inventory:
    if it.item.endsWith("_slab"):
      result += it.count

proc isSoftEarth(name: string): bool =
  ## Natural unconsolidated earth a stranded bot can break out by hand (#150).
  name in ["dirt", "grass_block", "podzol", "mycelium", "coarse_dirt", "rooted_dirt",
    "sand", "red_sand", "gravel", "mud", "clay", "snow_block"]

proc isEscapeDiggable(name: string): bool =
  ## Blocks an underground escape may clear: natural mine rock, soft earth, or sandstone.
  ## packed_ice/blue_ice break cleanly to air; regular ice is excluded (creates water).
  isNaturalMineRock(name) or isSoftEarth(name) or
    name in ["sandstone", "red_sandstone", "packed_ice", "blue_ice"]

proc hasAdjacentStructure(blocks: Table[BlockPos, string], p: BlockPos): bool =
  ## True when any Dirs6 neighbor of p is a player structure (masonry, farm, path...).
  for (dx, dy, dz) in Dirs6:
    if isShaftBuildingHazard(blocks.getOrDefault((p.x + dx, p.y + dy, p.z + dz))):
      return true
  false

proc protectedEscapeCell(task: BotTask, blocks: Table[BlockPos, string], p: BlockPos,
    allowAboveSign: bool): bool =
  ## Protect every persisted mineRoute/mineWaypoints step unconditionally, and protect
  ## insideRamp(mineSign, p) except soft-earth/scaffold breakout strictly above sign.y+2
  ## that is not adjacent to any structure (fixes live Snowhaven #150 overhead cone).
  for steps in [task.mineRoute, task.mineWaypoints]:
    for step in steps:
      if step.x == p.x and step.z == p.z and p.y in step.y - 2 .. step.y + 1:
        return true
  if task.mineSign.isSome:
    let sign = task.mineSign.get()
    if insideRamp(sign, p) and not task.pastRampEnd(p):
      if allowAboveSign and p.y > sign.y + 2 and not hasAdjacentStructure(blocks, p):
        return false
      return true
  false

proc canEscapeDigBlock*(task: BotTask, blocks: Table[BlockPos, string], p: BlockPos,
    name: string, hasPick: bool): bool =
  ## Single source of truth for blocks tkUndergroundEscape may clear (used by planner + guardExcavation).
  isEscapeDiggable(name) and (hasPick or isSoftEarth(name)) and
    not isShaftBuildingHazard(name) and
    not task.protectedEscapeCell(blocks, p, isSoftEarth(name)) and
    not hasAdjacentFluid(blocks, p) and
    (not task.inYard(p) or not hasAdjacentStructure(blocks, p))

proc isPassableEscape(name: string): bool =
  isAirLike(name) or name == "ladder"

proc isWaterSurfaceNode(blocks: Table[BlockPos, string], pos: BlockPos): bool =
  ## A node the bot can tread: real water, or air directly above water (#259 sea-level bobbing).
  let b = blocks.getOrDefault(pos)
  isWaterBlock(b) or (isPassableEscape(b) and isWaterBlock(blocks.getOrDefault((pos.x, pos.y - 1, pos.z))))

proc isDescentEscape*(home: Option[BlockPos], y: int): bool =
  ## True when the bot is stranded well above home and must descend, not climb.
  home.isSome and y > home.get().y + 3

proc isScaffoldReplaceable(name: string): bool =
  ## Only truly replaceable cells can accept a vanilla placeBlock call; never try to
  ## place scaffold directly onto torches, ladders, rails, or non-replaceable fixtures.
  name in ["", "air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern",
    "dead_bush", "vine"]

proc pickScaffoldItem*(view: ActorView): string =
  for item in ScaffoldItems:
    if view.countCarried(item) > 0:
      return item
  ""

proc countScaffoldBlocks*(view: ActorView): int =
  for item in ScaffoldItems:
    result += view.countCarried(item)

proc hasUsablePickaxe*(view: ActorView): bool =
  view.findBestPickaxe() >= 0

proc escapeScanQuery*(task: BotTask): BotQueryReq =
  ## Four 9x16x9 terrain quadrants covering c.x+-8, c.y-3..c.y+12, c.z+-8.
  ## When stranded above home, scan downward instead of pillaring upward (#199).
  let
    c = task.tidyCenter
    r = task.tidyRadius
    q = task.tidyTileIdx
    x1 = if (q and 1) == 0: c.x - r else: c.x + 1
    x2 = if (q and 1) == 0: c.x else: c.x + r
    z1 = if (q and 2) == 0: c.z - r else: c.z + 1
    z2 = if (q and 2) == 0: c.z else: c.z + r
    descentMode = isDescentEscape(task.mineHome, c.y)
    bottom = if descentMode: max(-64, c.y - EscapeScanAbove) else: max(-64, c.y - EscapeScanBelow)
    top = min(319, bottom + 15)
  BotQueryReq(kind: "region", payload: &"{x1},{bottom},{z1},{x2},{top},{z2}")

proc planUndergroundEscape*(blocks: Table[BlockPos, string], start: BlockPos,
    routeSteps: seq[BlockPos], home: Option[BlockPos], hull: Option[BaseHull],
    mineSign: Option[BlockPos], hasPick: bool, scaffoldCount: int,
    radius = EscapeRadius, avoid: seq[BlockPos] = @[], slabCount = 0): EscapePlan =
  ## Pure-Nim 3D Dijkstra survival escape planner (#131).
  ## Finds the lowest-cost safe path from `start` to a `mineSteps` node or highest safe landing.
  var dummyTask = BotTask(
    kind: tkUndergroundEscape,
    mineHome: home,
    mineHull: hull,
    mineSign: mineSign,
    mineRoute: routeSteps
  )
  let
    x0 = start.x - radius + 1
    x1 = start.x + radius - 1
    descentMode = isDescentEscape(home, start.y)
    y0 = if descentMode: max(-63, start.y - EscapeScanAbove + 1) else: max(-63, start.y - EscapeScanBelow + 1)
    y1 = if descentMode: min(317, start.y + EscapeScanBelow - 2) else: min(317, start.y + EscapeScanAbove - 2)
    z0 = start.z - radius + 1
    z1 = start.z + radius - 1

  var routeMap: Table[BlockPos, int]
  for i, rp in routeSteps:
    # Prefer the earliest (closest-to-surface) index if a coordinate appears twice.
    if rp notin routeMap:
      routeMap[rp] = i

  var startIdx = -1
  if start in routeMap:
    startIdx = routeMap[start]

  var pq = initHeapQueue[PQNode]()
  var dist: Table[BlockPos, int]
  var parent: Table[BlockPos, BlockPos]
  var edgeClear: Table[BlockPos, seq[BlockPos]]
  var edgePlace: Table[BlockPos, seq[BlockPos]]
  var usedScaffold: Table[BlockPos, int]
  var pillarNodes: HashSet[BlockPos]

  dist[start] = 0
  usedScaffold[start] = 0
  pq.push(PQNode(cost: 0, pos: start))

  var bestRouteGoal = none(BlockPos)
  var bestRouteScore = high(int)
  var bestHighGoal = none(BlockPos)
  var bestHighY = start.y
  var bestHighCost = high(int)
  var bestLowGoal = none(BlockPos)
  var bestLowDist = high(int)
  var bestLowCost = high(int)
  var bestSurfaceGoal = none(BlockPos)
  var bestSurfaceCost = high(int)

  while pq.len > 0:
    let cur = pq.pop()
    if cur.cost > dist.getOrDefault(cur.pos, high(int)): continue
    let p = cur.pos

    if p != start:
      if not descentMode:
        if p in routeMap:
          let ri = routeMap[p]
          # Accept route nodes strictly above start, or any route node closer to surface than start.
          if p.y > start.y or (p.y == start.y and (startIdx < 0 or ri < startIdx)):
            # Prefer lower route index (closer to surface) and lower effort cost.
            let score = cur.cost * 4 + ri
            if score < bestRouteScore:
              bestRouteScore = score
              bestRouteGoal = some(p)
        if home.isSome and p notin pillarNodes and p.y > start.y and p.y >= home.get().y and
            edgePlace.getOrDefault(p).len == 0 and isWalkFloor(blocks.getOrDefault((p.x, p.y - 1, p.z))) and
            isPassableEscape(blocks.getOrDefault((p.x, p.y + 2, p.z))) and
            isPassableEscape(blocks.getOrDefault((p.x, p.y + 3, p.z))):
          if cur.cost < bestSurfaceCost:
            bestSurfaceCost = cur.cost
            bestSurfaceGoal = some(p)
        if p.y > bestHighY or (p.y == bestHighY and cur.cost < bestHighCost):
          if p notin pillarNodes and
              (isWalkFloor(blocks.getOrDefault((p.x, p.y - 1, p.z))) or edgePlace.getOrDefault(p).len > 0):
            bestHighY = p.y
            bestHighCost = cur.cost
            bestHighGoal = some(p)
      else:
        # #199: stranded above home — prefer the walkable landing closest to home elevation.
        if p.y < start.y and isWalkFloor(blocks.getOrDefault((p.x, p.y - 1, p.z))):
          let dHome = abs(p.y - home.get().y)
          if bestLowGoal.isNone or dHome < bestLowDist or
              (dHome == bestLowDist and cur.cost < bestLowCost):
            bestLowDist = dHome
            bestLowCost = cur.cost
            bestLowGoal = some(p)

    # Stop exploring very expensive states once a route goal is already locked in.
    if bestRouteGoal.isSome and cur.cost > (bestRouteScore div 4) + 32:
      continue
    if cur.cost > 180:
      continue

    let usedSoFar = usedScaffold.getOrDefault(p, 0)
    for (dx, dz) in Cardinal:
      for dy in (if descentMode: @[-3, -2, -1, 0, 1] else: @[-1, 0, 1]):
        let n: BlockPos = (p.x + dx, p.y + dy, p.z + dz)
        if n.x notin x0..x1 or n.y notin y0..y1 or n.z notin z0..z1: continue
        if n in avoid: continue
        # #229/#297: horizontal swim step across water (water->water cost 2, dry->water cost 12).
        # Never a final goal; lava is never entered. Dry routes always win over getting wet.
        if not descentMode and dy == 0 and isWaterSurfaceNode(blocks, n) and
            isPassableEscape(blocks.getOrDefault((n.x, n.y + 1, n.z))):
          let swimCost = if isWaterSurfaceNode(blocks, p): 2 else: 12
          let nextCost = cur.cost + swimCost + (if hasNearbyLava(blocks, n, 3): 35 else: 0)
          if nextCost < dist.getOrDefault(n, high(int)):
            dist[n] = nextCost
            parent[n] = p
            edgeClear[n] = @[]
            edgePlace[n] = @[]
            usedScaffold[n] = usedSoFar
            pillarNodes.excl n
            pq.push(PQNode(cost: nextCost, pos: n))
          continue
        if isFluidBlock(blocks.getOrDefault(n)) or isFluidBlock(blocks.getOrDefault((n.x, n.y + 1, n.z))):
          continue

        # #199: safe zero-fall-damage drops (dy in [-3, -2]) require the whole fall
        # column to be clear air; never dig or scaffold for a drop.
        if dy <= -2:
          var dropOk = true
          for fy in n.y..(p.y + 1):
            let fb = blocks.getOrDefault((n.x, fy, n.z))
            if not isPassableEscape(fb) or isFluidBlock(fb):
              dropOk = false
              break
          if not dropOk: continue

        # 1. Check headroom cells required for stepping p -> n.
        # Clear overhead (p.x, p.y+2, p.z) FIRST on climbs so the ceiling never occludes (n.x, n.y+1, n.z).
        var clears: seq[BlockPos]
        var headOk = true
        var checkCells: seq[BlockPos]
        if dy == 1:
          checkCells.add (p.x, p.y + 2, p.z)
        checkCells.add n
        checkCells.add (n.x, n.y + 1, n.z)
        if dy == -1:
          checkCells.add (n.x, n.y + 2, n.z)
        for hc in checkCells:
          let hb = blocks.getOrDefault(hc)
          if isPassableEscape(hb): continue
          # #150: soft earth (dirt/grass hillside pockets) is diggable even without a pick,
          # but never next to a player structure; yard digs stay allowed as a last resort.
          if dummyTask.canEscapeDigBlock(blocks, hc, hb, hasPick):
            clears.add hc
          else:
            headOk = false
            break
        if not headOk or clears.len > 3: continue

        # 2. Check floor support under n (existing solid OR safe bottom-up scaffold column).
        var places: seq[BlockPos]
        let belowPos: BlockPos = (n.x, n.y - 1, n.z)
        let belowBlk = blocks.getOrDefault(belowPos)
        var floorOk = isWalkFloor(belowBlk)
        if not floorOk and not descentMode and dy >= 0 and isScaffoldReplaceable(belowBlk) and scaffoldCount > usedSoFar:
          # Scan down for solid non-fluid floor within MaxScaffoldHeight blocks.
          var solidY = -999
          var columnSafe = true
          let surveyMinY = max(-64, start.y - EscapeScanBelow)
          for sy in countdown(n.y - 1, max(surveyMinY, n.y - MaxScaffoldHeight)):
            let sp: BlockPos = (n.x, sy, n.z)
            let sb = blocks.getOrDefault(sp)
            if isWalkFloor(sb):
              solidY = sy
              break
            # #150: scaffold columns may pass through the outer yard (a buried natural pocket
            # must still be buildable out of); stepCost penalizes yard placements below.
            if not isScaffoldReplaceable(sb) or
                dummyTask.protectedEscapeCell(blocks, sp, true) or hasAdjacentFluid(blocks, sp):
              columnSafe = false
              break
          if columnSafe and solidY > -999:
            let need = (n.y - 1) - solidY
            if need > 0 and usedSoFar + need <= scaffoldCount:
              for sy in (solidY + 1)..(n.y - 1):
                places.add (n.x, sy, n.z)
              floorOk = true
        if not floorOk: continue

        # Keep existing walkable moves cheapest, then scaffold steps, then controlled rock mining.
        # Strongly prefer climbing away from nearby lava falls/pools so we never route near lava hazards.
        # #150: digging/scaffolding inside the outer yard is heavily penalized so existing walkable
        # routes and free climbs always win first, while a buried pocket can still break out.
        let lavaPenalty = if hasNearbyLava(blocks, n, 3): 35 else: 0
        var yardDigCost = 0
        for hc in clears:
          if dummyTask.inYard(hc): inc yardDigCost
        var yardPlaceCost = 0
        for pl in places:
          if dummyTask.inYard(pl): inc yardPlaceCost
        let dropPenalty = if dy <= -2: abs(dy) * 2 else: 0
        # #261: digging/scaffolding from a water-surface node is heavily penalized so the
        # planner swims to an open dry shore first; walled-in flooded pits still break out.
        let waterWorkPenalty =
          if (clears.len > 0 or places.len > 0) and isWaterSurfaceNode(blocks, p):
            clears.len * 45 + places.len * 35
          else: 0
        let stepCost =
          (if clears.len == 0 and places.len == 0: 1
           elif clears.len == 0: 4 + places.len * 3
           else: 6 + clears.len * 6 + places.len * 4) + lavaPenalty +
          dropPenalty + waterWorkPenalty +
          yardDigCost * 16 + yardPlaceCost * 4
        let nextCost = cur.cost + stepCost
        if nextCost < dist.getOrDefault(n, high(int)):
          dist[n] = nextCost
          parent[n] = p
          edgeClear[n] = clears
          edgePlace[n] = places
          usedScaffold[n] = usedSoFar + places.len
          pillarNodes.excl n
          pq.push(PQNode(cost: nextCost, pos: n))

    # #200: allow straight-up 1x1 jump-pillar in the starting shaft (up to 3 blocks high)
    # ONLY as a stepping stone to climb out of 1x1/1x2 pits onto a Cardinal rim or mineRoute.
    if not descentMode and (p == start or p in pillarNodes) and p.y < start.y + 3 and scaffoldCount > usedSoFar:
      let n: BlockPos = (p.x, p.y + 1, p.z)
      let head2: BlockPos = (p.x, p.y + 2, p.z)
      if n.y in y0..y1 and n notin avoid and
          isScaffoldReplaceable(blocks.getOrDefault(p)) and
          not dummyTask.protectedEscapeCell(blocks, p, true) and
          not hasAdjacentFluid(blocks, p) and
          isPassableEscape(blocks.getOrDefault(n)) and not isFluidBlock(blocks.getOrDefault(n)) and
          isPassableEscape(blocks.getOrDefault(head2)) and not isFluidBlock(blocks.getOrDefault(head2)):
        let lavaPenalty = if hasNearbyLava(blocks, n, 3): 35 else: 0
        let yardPlaceCost = if dummyTask.inYard(p): 4 else: 0
        let nextCost = cur.cost + 14 + lavaPenalty + yardPlaceCost
        if nextCost < dist.getOrDefault(n, high(int)):
          dist[n] = nextCost
          parent[n] = p
          edgeClear[n] = @[]
          edgePlace[n] = @[p]
          usedScaffold[n] = usedSoFar + 1
          pillarNodes.incl n
          pq.push(PQNode(cost: nextCost, pos: n))

    # #247: bottom-slab 1x1 jump-pillar — a bot standing on a bottom *_slab places a slab
    # one block up and hops onto it, clearing constructed rims above the 1.25 jump height.
    if not descentMode and p == start and isSlabBlock(blocks.getOrDefault(p)) and slabCount > 0:
      let p1: BlockPos = (p.x, p.y + 1, p.z)
      let n: BlockPos = (p.x, p.y + 2, p.z)
      let head2: BlockPos = (p.x, p.y + 3, p.z)
      if n.y in y0..y1 and n notin avoid and
          isScaffoldReplaceable(blocks.getOrDefault(p1)) and
          not dummyTask.protectedEscapeCell(blocks, p1, true) and
          not hasAdjacentFluid(blocks, p1) and
          isPassableEscape(blocks.getOrDefault(n)) and not isFluidBlock(blocks.getOrDefault(n)) and
          isPassableEscape(blocks.getOrDefault(head2)) and not isFluidBlock(blocks.getOrDefault(head2)):
        let lavaPenalty = if hasNearbyLava(blocks, n, 3): 35 else: 0
        let yardPlaceCost = if dummyTask.inYard(p): 4 else: 0
        let nextCost = cur.cost + 14 + lavaPenalty + yardPlaceCost
        if nextCost < dist.getOrDefault(n, high(int)):
          dist[n] = nextCost
          parent[n] = p
          edgeClear[n] = @[]
          edgePlace[n] = @[p1]
          usedScaffold[n] = usedSoFar
          pillarNodes.incl n
          pq.push(PQNode(cost: nextCost, pos: n))

  let chosen =
    if descentMode: bestLowGoal
    elif bestRouteGoal.isSome: bestRouteGoal
    elif bestSurfaceGoal.isSome: bestSurfaceGoal
    elif bestHighGoal.isSome and bestHighY > start.y: bestHighGoal
    else: none(BlockPos)

  if chosen.isNone:
    let why =
      if descentMode:
        "No safe downward path toward home elevation inside surveyed terrain."
      elif not hasPick and scaffoldCount == 0:
        "No walkable climb, pickaxe, or scaffold blocks available."
      elif scaffoldCount == 0:
        "No walkable climb or safe dig route (and no scaffold blocks carried)."
      else:
        "No safe escape path inside surveyed terrain (protected/hazard/blocked)."
    return EscapePlan(found: false, routeIdx: -1, reason: why)

  var goal = chosen.get()
  var revSteps: seq[EscapeStep]
  var curPos = goal
  while curPos != start and curPos in parent:
    revSteps.add EscapeStep(
      pos: curPos,
      clearBlocks: edgeClear.getOrDefault(curPos),
      placeBlocks: edgePlace.getOrDefault(curPos)
    )
    curPos = parent[curPos]
  revSteps.reverse()

  let joined = goal in routeMap
  let rIdx = if joined: routeMap[goal] else: -1
  EscapePlan(
    found: revSteps.len > 0,
    joinedRoute: joined,
    routeIdx: rIdx,
    steps: revSteps,
    targetPos: goal,
    reason: if descentMode: &"descending to lower landing ({goal.x},{goal.y},{goal.z})"
            elif joined: &"rejoining mine route at ({goal.x},{goal.y},{goal.z})"
            else: &"climbing to higher landing ({goal.x},{goal.y},{goal.z})"
  )

proc startUndergroundEscape*(task: var BotTask, view: ActorView, recipient = "") =
  ## Start a surveyed safe survival underground escape (#131).
  let c: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
  let es = EscapeState(
    phase: ueSurvey,
    routeIdx: -1,
    standPos: c
  )
  task = BotTask(
    kind: tkUndergroundEscape,
    status: &"surveying underground escape from ({c.x}, {c.y}, {c.z})",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    tidyCenter: c,
    tidyRadius: EscapeRadius,
    tidyTileIdx: 0,
    escapeState: es,
    replyRecipient: recipient
  )

proc finishEscape(task: var BotTask, ok: bool, msg: string) =
  task.finished = true
  task.ok = ok
  task.message = msg
  task.status = msg

proc resurveyEscape(task: var BotTask, view: ActorView): bool =
  ## Replan from grounded footing after a real gain or a rejected transition.
  let es = task.escapeState
  if (not view.onGround and not view.inWater) or view.inLava or es.surveys >= 4: return false
  inc es.surveys
  task.tidyCenter = (floor(view.x).int, floor(view.y + 0.08).int, floor(view.z).int)
  task.tidyTileIdx = 0
  task.tidyBlocks.clear()
  es.phase = ueSurvey
  es.standPos = task.tidyCenter
  task.status = "surveying the next safe escape from current footing"
  true

proc rejectLanding(task: var BotTask, view: ActorView, p: BlockPos) =
  ## Do not retry the same failed landing with blind steering.
  let es = task.escapeState
  if p notin es.failedLandings: es.failedLandings.add p
  if not task.resurveyEscape(view):
    task.finishEscape(false, &"Could not settle on escape step ({p.x},{p.y},{p.z}).")

proc aabbOverlapsBlock*(vx, vy, vz: float64, p: BlockPos): bool =
  ## True when a player's 0.6x1.8 hitbox overlaps block `p` (with small safety margin so vanilla placeBlock never rejects).
  (vx + 0.35 > p.x.float64 and vx - 0.35 < p.x.float64 + 1.0) and
  (vz + 0.35 > p.z.float64 and vz - 0.35 < p.z.float64 + 1.0) and
  (vy + 1.85 > p.y.float64 and vy < p.y.float64 + 1.0)

proc queueNextLayerPlacements(task: var BotTask, view: ActorView): bool =
  ## Schedule unplaced scaffold blocks at or below curFeetY (ascending Y, furthest-first per layer)
  ## so every block sits on verified solid support within real survival arm reach.
  let es = task.escapeState
  if es.isNil: return false
  let curY = floor(view.y).int
  var needed: seq[BlockPos]
  var seen: HashSet[BlockPos]
  for i in es.stepIdx ..< es.steps.len:
    for b in es.steps[i].placeBlocks:
      if (b.y <= curY or (b.y == curY + 1 and
          isSlabBlock(task.tidyBlocks.getOrDefault((b.x, b.y - 1, b.z))))) and b notin seen:
        let curBlk = task.tidyBlocks.getOrDefault(b)
        if not isPassableEscape(curBlk): continue
        let belowSolid = isWalkFloor(task.tidyBlocks.getOrDefault((b.x, b.y - 1, b.z))) or
            (b.x, b.y - 1, b.z) in seen
        if not belowSolid: continue
        let inside = aabbOverlapsBlock(view.x, view.y, view.z, b)
        let d = dist3(view.x, view.y + EyeHeight, view.z, b.x.float64 + 0.5, b.y.float64 + 0.5, b.z.float64 + 0.5)
        if i == es.stepIdx or (not inside and d <= 4.1):
          seen.incl b
          needed.add b
  if needed.len == 0: return false
  # Sort ascending by Y, and within each Y layer furthest-first from the bot so we never wall off reach.
  let vx = view.x
  let vz = view.z
  needed.sort(proc(a, b: BlockPos): int =
    result = cmp(a.y, b.y)
    if result == 0:
      let da = (a.x.float64 + 0.5 - vx) * (a.x.float64 + 0.5 - vx) + (a.z.float64 + 0.5 - vz) * (a.z.float64 + 0.5 - vz)
      let db = (b.x.float64 + 0.5 - vx) * (b.x.float64 + 0.5 - vx) + (b.z.float64 + 0.5 - vz) * (b.z.float64 + 0.5 - vz)
      result = cmp(db, da)
  )
  es.placeQueue = needed
  true

proc prepareNextEscapeStep(task: var BotTask, view: ActorView) =
  let es = task.escapeState
  if es.stepIdx >= es.steps.len:
    if es.joinedRoute and es.routeIdx > 0 and es.routeIdx < task.mineRoute.len:
      dec es.routeIdx
      let wp = task.mineRoute[es.routeIdx]
      task.nav = initNav(wp.x.float64 + 0.5, wp.y.float64, wp.z.float64 + 0.5, 0.5)
      es.phase = ueClimbRoute
      es.landingTicks = 0
      task.status = &"climbing persisted mine route ({es.routeIdx} steps left)"
      return
    let rx = floor(view.x).int
    let ry = floor(view.y).int
    let rz = floor(view.z).int
    if not es.joinedRoute and task.mineHome.isSome:
      let upward = not isDescentEscape(task.mineHome, task.tidyCenter.y) and
          ry > task.tidyCenter.y and ry < task.mineHome.get().y - 3
      let downward = isDescentEscape(task.mineHome, task.tidyCenter.y) and
          ry < task.tidyCenter.y and ry > task.mineHome.get().y + 3
      if (upward or downward) and task.resurveyEscape(view): return
    let suffix = if es.joinedRoute: " and rejoined mine route" else: ""
    task.finishEscape(true, &"Escaped to ({rx},{ry},{rz}){suffix} ({es.placedCount} placed, {es.minedCount} mined).")
    return
  if task.queueNextLayerPlacements(view):
    es.retries = 0
    es.phase = uePlaceWalk
    let p = es.placeQueue[0]
    task.status = &"placing escape step at ({p.x}, {p.y}, {p.z})"
    return
  let st = es.steps[es.stepIdx]
  if st.clearBlocks.len > 0:
    es.clearQueue = st.clearBlocks
    es.mineTicks = 0
    es.phase = ueClearMine
    let c = es.clearQueue[0]
    task.status = &"clearing natural rock at ({c.x}, {c.y}, {c.z}) for escape"
    return
  task.nav = initNav(st.pos.x.float64 + 0.5, st.pos.y.float64, st.pos.z.float64 + 0.5, 0.25)
  es.landingTicks = 0
  es.phase = ueWalkStep
  let verb = if st.pos.y < es.standPos.y: "stepping down to" else: "stepping up to"
  task.status = &"{verb} ({st.pos.x}, {st.pos.y}, {st.pos.z})"

proc handleUndergroundEscapeReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  let es = task.escapeState
  if es.isNil:
    task.finishEscape(false, "Escape state missing.")
    return
  case es.phase
  of ueSurvey:
    if kind != "region" or reply.startsWith("error:"):
      task.finishEscape(false, "Underground escape survey unavailable.")
      return
    for entry in reply.split(';'):
      let f = entry.split(',')
      if f.len == 4:
        try:
          task.tidyBlocks[(parseInt(f[0]), parseInt(f[1]), parseInt(f[2]))] = f[3]
        except ValueError: discard
    inc task.tidyTileIdx
    if task.tidyTileIdx >= 4:
      let plan = planUndergroundEscape(
        task.tidyBlocks, task.tidyCenter, task.mineRoute, task.mineHome,
        task.mineHull, task.mineSign, view.hasUsablePickaxe(), view.countScaffoldBlocks(),
        task.tidyRadius, es.failedLandings, view.countSlabScaffoldBlocks()
      )
      if not plan.found:
        task.finishEscape(false, plan.reason)
        return
      es.steps = plan.steps
      es.stepIdx = 0
      es.joinedRoute = plan.joinedRoute
      es.routeIdx = plan.routeIdx
      es.targetLabel = plan.reason
      task.prepareNextEscapeStep(view)
  of uePlaceStep:
    let ok = (try: parseJson(reply){"ok"}.getBool() except CatchableError: false)
    if es.placeQueue.len > 0:
      let p = es.placeQueue[0]
      if ok:
        let slabStep = isSlabBlock(task.tidyBlocks.getOrDefault((p.x, p.y - 1, p.z)))
        task.tidyBlocks[p] = if slabStep: pickSlabScaffoldItem(view) else: pickScaffoldItem(view)
        if task.tidyBlocks[p] == "": task.tidyBlocks[p] = (if slabStep: "spruce_slab" else: "cobblestone")
        inc es.placedCount
        es.placeQueue.delete(0)
        es.retries = 0
      else:
        inc es.retries
        if es.retries >= 4:
          task.finishEscape(false, &"Could not place escape step at ({p.x},{p.y},{p.z}).")
          return
    if es.placeQueue.len > 0:
      es.phase = uePlaceWalk
    else:
      task.prepareNextEscapeStep(view)
  else:
    discard

proc stepUndergroundEscape*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  let es = task.escapeState
  if es.isNil:
    task.finishEscape(false, "Escape state missing.")
    return
  if view.tick >= task.deadlineTick:
    let ry = floor(view.y).int
    if isDescentEscape(task.mineHome, task.tidyCenter.y):
      if ry < task.tidyCenter.y - 1:
        task.finishEscape(true, &"Escaped downward from Y={task.tidyCenter.y} to Y={ry} ({es.placedCount} placed, {es.minedCount} mined).")
      else:
        task.finishEscape(false, "Timed out executing underground escape.")
    elif ry > task.tidyCenter.y + 1:
      task.finishEscape(true, &"Escaped upward from Y={task.tidyCenter.y} to Y={ry} ({es.placedCount} placed, {es.minedCount} mined).")
    else:
      task.finishEscape(false, "Timed out executing underground escape.")
    return
  if view.inLava:
    task.finishEscape(false, "Aborted underground escape due to lava.")
    return
  # #229: keep treading water so the bot never sinks during survey/mine/place steps.
  if view.inWater:
    input.jump = true

  case es.phase
  of ueSurvey:
    if task.waitingQueryId == 0:
      outQuery = some(task.escapeScanQuery())

  of uePlaceWalk:
    if es.placeQueue.len == 0:
      task.prepareNextEscapeStep(view)
      return
    let p = es.placeQueue[0]
    let pillarUnderSelf = es.stepIdx < es.steps.len and es.steps[es.stepIdx].pos == (p.x, p.y + 1, p.z)
    let slabPillar = pillarUnderSelf and isSlabBlock(task.tidyBlocks.getOrDefault((p.x, p.y - 1, p.z)))
    let item = if slabPillar: pickSlabScaffoldItem(view) else: pickScaffoldItem(view)
    if item == "":
      task.finishEscape(false, "Ran out of scaffold blocks while building escape stairs.")
      return
    let
      by = floor(view.y).int
      insideTarget =
        if slabPillar:
          (view.x + 0.35 > p.x.float64 and view.x - 0.35 < p.x.float64 + 1.0) and
          (view.z + 0.35 > p.z.float64 and view.z - 0.35 < p.z.float64 + 1.0) and
          (view.y + 1.85 > p.y.float64 and view.y < p.y.float64 + 0.55)
        else:
          aabbOverlapsBlock(view.x, view.y, view.z, p)
      d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if not insideTarget and d <= 4.1:
      es.phase = uePlaceStep
      aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
      let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": item}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req))
      return
    # #200/#247: jump-pillar — the placement target is directly under the bot's feet (or 1 above a bottom slab).
    if pillarUnderSelf:
      let
        pdx = p.x.float64 + 0.5 - view.x
        pdz = p.z.float64 + 0.5 - view.z
        pHoriz = hypot(pdx, pdz)
      aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
      if pHoriz > 0.30 and view.onGround:
        input.yaw = radToDeg(arctan2(-pdx, pdz)).float32
        input.forward = 0.45'f32
        input.sneak = true
      elif view.onGround:
        input.jump = true
      inc es.landingTicks
      if es.landingTicks >= 60:
        task.finishEscape(false, &"Could not jump-place escape block at ({p.x},{p.y},{p.z}).")
      return
    # Walk to a safe adjacent standing cell (hitbox fully clear of p) within placement reach.
    if task.nav.radius == 0 or task.nav.failed:
      var stand = es.standPos
      var bestD = 1e9
      for (dx, dz) in Cardinal:
        let cand: BlockPos = (p.x + dx, by, p.z + dz)
        if cand == p: continue
        if isWalkFloor(task.tidyBlocks.getOrDefault((cand.x, cand.y - 1, cand.z))) and
            isPassableEscape(task.tidyBlocks.getOrDefault(cand)) and
            isPassableEscape(task.tidyBlocks.getOrDefault((cand.x, cand.y + 1, cand.z))):
          let cd = dist2(view.x, view.z, cand.x.float64 + 0.5, cand.z.float64 + 0.5)
          if cd < bestD:
            bestD = cd
            stand = cand
      task.nav = initNav(stand.x.float64 + 0.5, stand.y.float64, stand.z.float64 + 0.5, 0.3)
      es.landingTicks = 0
    let
      sdx = task.nav.targetX - view.x
      sdz = task.nav.targetZ - view.z
      sdHoriz = hypot(sdx, sdz)
    if insideTarget and sdHoriz <= 1.8:
      # Direct micro-reposition off the block seam so distant cavern nearLava cannot freeze step-back (#131).
      input.yaw = radToDeg(arctan2(-sdx, sdz)).float32
      input.pitch = 0.0'f32
      input.forward = 0.85'f32
      input.sprint = false
      input.sneak = true
      inc es.landingTicks
      if es.landingTicks >= 40:
        inc es.retries
        task.nav.radius = 0
        es.landingTicks = 0
        if es.retries >= 4:
          task.finishEscape(false, &"Could not step clear to place escape step at ({p.x},{p.y},{p.z}).")
    elif stepNav(view, task.nav, input, outQuery):
      task.nav.radius = 0
    elif task.nav.failed:
      inc es.retries
      task.nav.radius = 0
      if es.retries >= 4:
        task.finishEscape(false, &"Could not reach safe footing to place escape step at ({p.x},{p.y},{p.z}).")

  of uePlaceStep:
    # Waiting on interact reply; keep aiming at target.
    if es.placeQueue.len > 0:
      let p = es.placeQueue[0]
      aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)

  of ueClearMine:
    if es.clearQueue.len == 0:
      let st = es.steps[es.stepIdx]
      task.nav = initNav(st.pos.x.float64 + 0.5, st.pos.y.float64, st.pos.z.float64 + 0.5, 0.25)
      es.landingTicks = 0
      es.phase = ueWalkStep
      return
    let p = es.clearQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5)
    if d > 4.2:
      if task.nav.radius == 0:
        task.nav = initNav(p.x.float64 + 0.5, view.y, p.z.float64 + 0.5, 2.5)
      discard stepNav(view, task.nav, input, outQuery)
      if task.nav.failed:
        task.finishEscape(false, &"Could not reach rock at ({p.x},{p.y},{p.z}) to clear escape.")
      return
    let slot = view.findBestPickaxe()
    if slot >= 0 and slot < 9 and view.selectedSlot != slot:
      input.selectSlot = slot.int8
    elif slot >= 9:
      input.swapFrom = slot.int8
      input.swapTo = 0
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    if view.hasLook and view.look == p and isEscapeDiggable(view.lookBlock):
      input.mine = true
      inc es.mineTicks
      if es.mineTicks > 180:
        task.finishEscape(false, &"Could not break rock at ({p.x},{p.y},{p.z}) during escape.")
    elif view.hasLook and view.look == p and isPassableEscape(view.lookBlock):
      task.tidyBlocks[p] = "air"
      inc es.minedCount
      es.clearQueue.delete(0)
      es.mineTicks = 0
      task.nav.radius = 0
    elif view.hasLook and view.look in es.clearQueue and isEscapeDiggable(view.lookBlock):
      # Another queued clear block is directly occluding `p`; mine it first so `p` becomes visible!
      input.mine = true
      inc es.mineTicks
      if es.mineTicks > 180:
        task.finishEscape(false, &"Could not break occluding rock at ({view.look.x},{view.look.y},{view.look.z}) during escape.")
    else:
      inc es.mineTicks
      let rayPastTarget = (not view.hasLook) or
        dist3(view.x, view.y + EyeHeight, view.z,
          view.look.x.float64 + 0.5, view.look.y.float64 + 0.5, view.look.z.float64 + 0.5) > d + 0.25
      if es.mineTicks > 20 and rayPastTarget:
        # Block is already air (ray passed through/behind it).
        task.tidyBlocks[p] = "air"
        es.clearQueue.delete(0)
        es.mineTicks = 0
        task.nav.radius = 0
      elif es.mineTicks > 45:
        task.finishEscape(false, &"Line of sight to rock at ({p.x},{p.y},{p.z}) is occluded.")

  of ueWalkStep:
    let target = es.steps[es.stepIdx].pos
    let
      tx = target.x.float64 + 0.5
      ty = target.y.float64
      tz = target.z.float64 + 0.5
      dx = tx - view.x
      dz = tz - view.z
      dHoriz = hypot(dx, dz)
      floorOk = isWalkFloor(task.tidyBlocks.getOrDefault((target.x, target.y - 1, target.z)))
    if floorOk and dHoriz <= 0.32 and view.onGround and abs(view.y - ty) <= 0.55:
      es.standPos = target
      inc es.stepIdx
      es.landingTicks = 0
      task.prepareNextEscapeStep(view)
      return
    inc es.landingTicks
    # #229: water-surface step — swim across the pool instead of demanding dry footing.
    let waterStep = isWaterSurfaceNode(task.tidyBlocks, target) and
      isPassableEscape(task.tidyBlocks.getOrDefault((target.x, target.y + 1, target.z)))
    if waterStep:
      if dHoriz <= 0.45 and abs(view.y - ty) <= 0.9:
        es.standPos = target
        inc es.stepIdx
        es.landingTicks = 0
        task.prepareNextEscapeStep(view)
        return
      elif es.landingTicks >= 120:
        task.rejectLanding(view, target)
        return
      else:
        input.yaw = radToDeg(arctan2(-dx, dz)).float32
        input.forward = 0.85'f32
        input.jump = true
        return
    let maxYDelta = max(1.25, abs(target.y - es.standPos.y).float64 + 0.35)
    if (view.onGround and (not floorOk or dHoriz > 1.85 or
        abs(ty - view.y) > maxYDelta or es.landingTicks >= 70)) or
        (view.inWater and es.landingTicks >= 120):
      task.rejectLanding(view,target)
      return
    if not floorOk or dHoriz > 1.85 or
        (not view.inWater and view.y < min(ty,es.standPos.y.float)-0.3):
      # Settle after a fall before resurveying. Do not steer further into an unobserved gallery.
      return
    if isFluidBlock(task.tidyBlocks.getOrDefault(target)) or
        isFluidBlock(task.tidyBlocks.getOrDefault((target.x,target.y+1,target.z))):
      task.rejectLanding(view,target)
      return
    # #200/#247: straight-up jump-pillar step — jump in place instead of steering into the block face.
    let sameColRise = target.x == es.standPos.x and target.z == es.standPos.z and target.y in es.standPos.y + 1 .. es.standPos.y + 2
    if sameColRise:
      let needJumpY = if isSlabBlock(task.tidyBlocks.getOrDefault((target.x, target.y - 1, target.z))): ty - 0.55 else: ty - 0.1
      if view.onGround and view.y < needJumpY:
        input.jump = true
      elif dHoriz > 0.20:
        input.yaw = radToDeg(arctan2(-dx, dz)).float32
        input.forward = 0.45'f32
        input.sneak = true
      return
    let rising = target.y > es.standPos.y
    input.yaw = radToDeg(arctan2(-dx, dz)).float32
    if (rising or view.inWater) and ty > view.y + 0.08:
      if view.inWater:
        # #229: push smoothly out of the water onto the dry bank; onGround is false while swimming.
        input.forward = 0.85'f32
        input.jump = true
      else:
        # Jump from the old tread before pushing into the face of the higher one.
        let sx = es.standPos.x.float+0.5-view.x
        let sz = es.standPos.z.float+0.5-view.z
        if view.onGround and hypot(sx,sz) > 0.27:
          input.yaw = radToDeg(arctan2(-sx,sz)).float32
          input.forward = 0.5
          input.sneak = true
        else:
          input.jump = view.onGround
    elif dHoriz > 0.20:
      input.forward = if dHoriz > 0.55: 0.85 else: 0.45
      input.sneak = not rising and target.y >= es.standPos.y and ty <= view.y + 0.08

  of ueClimbRoute:
    if task.mineHome.isSome and view.onGround and floor(view.y).int >= task.mineHome.get().y - 3:
      let rx = floor(view.x).int
      let ry = floor(view.y).int
      let rz = floor(view.z).int
      task.finishEscape(true, &"Climbed mine route to surface ({rx},{ry},{rz}) ({es.placedCount} placed, {es.minedCount} mined).")
      return
    if stepNav(view, task.nav, input, outQuery):
      let wp = task.mineRoute[es.routeIdx]
      if view.onGround and abs(view.y - wp.y.float64) <= 0.65:
        es.standPos = wp
        es.retries = 0
        # Keep extending deadline while actively climbing a long signed staircase (capped at 8 min).
        task.deadlineTick = min(task.startedTick + 9600, max(task.deadlineTick, view.tick + 1200))
        if es.routeIdx <= 0:
          let rx = floor(view.x).int
          let ry = floor(view.y).int
          let rz = floor(view.z).int
          task.finishEscape(true, &"Climbed mine route to ({rx},{ry},{rz}) ({es.placedCount} placed, {es.minedCount} mined).")
          return
        # Advance toward route index 0, collapsing tiny redundant duplicate tiles.
        let prev = wp
        dec es.routeIdx
        while es.routeIdx > 0 and task.mineRoute[es.routeIdx] == prev:
          dec es.routeIdx
        let nxt = task.mineRoute[es.routeIdx]
        task.nav = initNav(nxt.x.float64 + 0.5, nxt.y.float64, nxt.z.float64 + 0.5, 0.5)
        es.landingTicks = 0
        task.status = &"climbing persisted mine route ({es.routeIdx} steps left)"
      else:
        inc es.landingTicks
        if es.landingTicks >= 16:
          let ry = floor(view.y).int
          if ry > task.tidyCenter.y + 1:
            task.finishEscape(true, &"Climbed to Y={ry} along mine route before landing miss at ({wp.x},{wp.y},{wp.z}).")
          else:
            task.finishEscape(false, &"Missed mine route step at ({wp.x},{wp.y},{wp.z}).")
    elif task.nav.failed:
      let wp = task.mineRoute[es.routeIdx]
      if es.retries < 3:
        inc es.retries
        task.nav = initNav(wp.x.float64 + 0.5, wp.y.float64, wp.z.float64 + 0.5, 0.55)
        return
      let ry = floor(view.y).int
      if ry > task.tidyCenter.y + 1:
        task.finishEscape(true, &"Climbed to Y={ry} before mine route obstruction at ({wp.x},{wp.y},{wp.z}).")
      else:
        task.finishEscape(false, &"Mine route obstructed near ({wp.x},{wp.y},{wp.z}).")
