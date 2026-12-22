## Plan a surveyed mining step without cutting protected access or exposing fluids.

import
  std/[math, options, strformat, strutils, tables],
  ./[mine_routes, nav, types, yard]

proc mineTread(name: string): bool =
  ## Accept existing walkable foundations, including supported loose blocks.
  ground(name) or name in ["gravel", "sand", "red_sand"]

proc supportedTread*(blocks: Table[BlockPos,string], p: BlockPos): bool =
  ## Recognize solid treads and rigid rock edging over dry pockets.
  let floor = blocks.getOrDefault((p.x,p.y-1,p.z))
  let below = blocks.getOrDefault((p.x,p.y-2,p.z))
  let rigid = floor in ["stone", "cobblestone", "andesite", "diorite", "granite",
    "deepslate", "cobbled_deepslate", "stone_bricks", "tuff"] or floor.endsWith("_stairs")
  ((mineTread(floor) or floor == "dirt_path") and mineTread(below)) or
    (rigid and not isUnsafeFluid(below)) or
    (floor.endsWith("_planks") and mineTread(below))

proc signedStep(task: var BotTask, p: BlockPos, kind: string) =
  ## Clear the trailing hitbox from the old tread before recording the next one.
  task.mineNextPos = p
  task.nav = initNav(p.x.float64+0.5,p.y.float64,p.z.float64+0.5)
  task.nav.radius = 0.18
  task.minePhase = mnShaftStep
  task.status = &"walking the signed mine {kind} to {p.x},{p.y},{p.z}"

proc trySignedLanding(task: var BotTask, blocks: Table[BlockPos,string], fromPos: BlockPos): bool =
  ## Follow a level elbow between flights using only existing returnable blocks.
  let (dx,dz) = (task.mineDirX,task.mineDirZ)
  for (sx,sz) in [(dx,dz),(dz,-dx),(-dz,dx)]:
    let p: BlockPos = (fromPos.x+sx,fromPos.y,fromPos.z+sz)
    if not task.markedFlight(p) or p in task.mineWaypoints or not supportedTread(blocks,p): continue
    if not signedClearance(blocks.getOrDefault(p)) or
        not signedClearance(blocks.getOrDefault((p.x,p.y+1,p.z))): continue
    task.mineDirX = sx
    task.mineDirZ = sz
    task.signedStep(p,"landing")
    return true

proc planMineShaft*(task: var BotTask, view: ActorView, reply: string) =
  ## Choose a walkable stair, suitable mining face, or a safe return from the observed region.
  let blocks = parseRegionMap(reply)
  let bx = floor(view.x).int
  let bz = floor(view.z).int
  var by = floor(view.y).int
  if task.mineSign.isSome and task.mineWaypoints.len > 0:
    let landing = task.mineWaypoints[^1]
    # A dirt path is just below its cell ceiling. Use the verified standing
    # cell while grounded on that tread so the next descending step keeps its grade.
    if view.onSignedTread(landing): by = landing.y
  # Universal anti-drowning reflex (both descending and ascending!): if submerged underwater,
  # immediately switch to ascent and check the column straight above our head for ANY breathable air
  # (including cave_air!). Swim straight up through open water, punch 1-2 thin ceiling blocks while
  # standing on the floor (5x faster than floating), or carve an overhead 1-block dry air-bubble alcove!
  if view.headInWater:
    task.mineAscending = true
    task.mineBypassSteps = 0
    var roofBlocks: seq[BlockPos]
    var foundAirAbove = false
    var blockedByDeepRock = false
    for dy in 2..8:
      let upPos: BlockPos = (bx, by + dy, bz)
      let ub = blocks.getOrDefault(upPos)
      if isAirLike(ub):
        foundAirAbove = true
        break
      elif isWaterFluid(ub):
        continue
      elif task.protectedDig(upPos,ub) or isLavaFluid(ub):
        blockedByDeepRock = true
        break
      else:
        if roofBlocks.len < 2:
          roofBlocks.add upPos
        else:
          blockedByDeepRock = true
          break
    if foundAirAbove and not blockedByDeepRock:
      task.clearCells.setLen(0)
      task.clearIdx = 0
      task.chopTicks = 0
      for selfPos in [(bx, by + 1, bz), (bx, by, bz)]:
        let sb = blocks.getOrDefault(selfPos)
        if not isAirLike(sb) and not isWaterFluid(sb) and not task.protectedDig(selfPos,sb):
          task.clearCells.add selfPos
      for rp in roofBlocks:
        if rp notin task.clearCells:
          task.clearCells.add rp
      if task.clearCells.len == 0:
        let surfY = by + 4
        task.mineNextPos = (bx, surfY, bz)
        task.nav = initNav(bx.float64 + 0.5, surfY.float64, bz.float64 + 0.5, 0.8)
        task.minePhase = mnShaftStep
        task.status = &"swimming straight up to breathe (from Y={by})"
        return
      else:
        task.mineNextPos = (bx, by + 2, bz)
        task.minePhase = mnShaftDig
        task.status = &"punching straight up through ceiling for air (Y={by})"
        return
    else:
      # Deep inside a flooded aquifer with solid ceiling rock: breaking `(bx, by+2, bz)` when its
      # top & cardinal neighbors are solid rock traps an instant dry air bubble (water cannot flow up!).
      let ceilPos: BlockPos = (bx, by + 2, bz)
      let cb = blocks.getOrDefault(ceilPos)
      if not isAirLike(cb) and not isWaterFluid(cb) and cb != "bedrock" and not isLavaFluid(cb):
        var bubbleSafe = not task.protectedDig(ceilPos,cb)
        for (ddx, ddy, ddz) in [(0, 1, 0), (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1)]:
          if isUnsafeFluid(blocks.getOrDefault((ceilPos.x + ddx, ceilPos.y + ddy, ceilPos.z + ddz))):
            bubbleSafe = false
            break
        if bubbleSafe:
          task.clearCells = @[ceilPos]
          task.clearIdx = 0
          task.chopTicks = 0
          task.mineNextPos = ceilPos
          task.minePhase = mnShaftDig
          task.status = &"carving overhead air pocket to breathe (Y={by})"
          return
  if task.mineAscending:
    # Stop ascending once we reach dry surface elevation (by >= 64) OR open surface water (by >= 61,
    # head above water) with open sky (not cave_air) above so we swim to shore instead of digging in a swamp.
    var openSky = ((not view.inWater) and by >= 64) or (view.inWater and (not view.headInWater) and by >= 61)
    if openSky:
      for dy in 1..8:
        let ab = blocks.getOrDefault((bx, by + dy, bz))
        if ab == "cave_air" or not isAirLike(ab):
          openSky = false
          break
    if openSky:
      task.mineAscending = false
      task.mineWaypoints.setLen(0)
      if task.mineDropItem == "surface":
        task.finished = true
        task.ok = true
        task.message = "Made it back up to the surface."
        return
      task.minePhase = mnFindChestOut
      task.status = &"back on surface — finding chest for {task.mineDropItem}"
      return
  let previous = (task.mineLastDirX, task.mineLastDirZ)
  if previous != (0, 0) and previous != (task.mineDirX, task.mineDirZ):
    if previous == (-task.mineDirX, -task.mineDirZ) and not task.mineBranchReturning:
      transitionToSurfaceReturn(task, view, "backtracking instead of undermining the exit")
      return
    if task.mineAscending or by > task.mineTargetY:
      task.mineBypassSteps = max(2, task.mineBypassSteps)
  # #132: Verify return route continuity, headroom, hazards, and supplies before advancing underground.
  if not task.mineAscending and task.mineDropItem != "surface":
    if by >= 56 and task.mineTargetY < 48 and task.mineWaypoints.len <= 1 and task.mineSign.isSome:
      let sup = checkMiningReturnSupplies(view, task.mineMinTier, true)
      if not sup.ok:
        task.blockedMine(sup.reason)
        return
    if task.mineWaypoints.len >= 2:
      let lastWp = task.mineWaypoints[^1]
      if abs(by - lastWp.y) > 2 or abs(bx - lastWp.x) > 4 or abs(bz - lastWp.z) > 4:
        transitionToSurfaceReturn(task, view,
          &"displaced off recorded return route ({lastWp.x},{lastWp.y},{lastWp.z}) to ({bx},{by},{bz})")
        return
      if abs(bx - lastWp.x) + abs(bz - lastWp.z) == 1 and abs(by - lastWp.y) <= 1 and
          (lastWp.x, lastWp.y - 1, lastWp.z) in blocks:
        let chk = verifyReturnStepWalkable(blocks, (bx, by, bz), lastWp)
        if not chk.ok:
          transitionToSurfaceReturn(task, view, chk.reason)
          return
  template hasOpenStep(dx, dz: int): bool =
    let np: BlockPos = (bx + dx, by - 1, bz + dz)
    (np notin task.mineWaypoints) and
      signedClearance(blocks.getOrDefault(np)) and
      signedClearance(blocks.getOrDefault((np.x, by, np.z))) and
      signedClearance(blocks.getOrDefault((np.x, by + 1, np.z))) and supportedTread(blocks,np)
  var openStepDown = false
  if (not task.mineAscending) and task.mineSign.isSome and task.mineBypassSteps <= 0 and by > -50:
    if hasOpenStep(task.mineDirX, task.mineDirZ):
      openStepDown = true
    elif not isAirLike(blocks.getOrDefault((bx + task.mineDirX, by, bz + task.mineDirZ))) and
        (by <= task.mineTargetY or not task.canContinueSignedRamp(blocks, (bx, by, bz),
          (bx + task.mineDirX, by - 1, bz + task.mineDirZ))):
      for (tx, tz) in [(task.mineDirZ, -task.mineDirX), (-task.mineDirZ, task.mineDirX)]:
        if hasOpenStep(tx, tz):
          task.mineDirX = tx
          task.mineDirZ = tz
          openStepDown = true
          break
  let descending = (not task.mineAscending) and (by > task.mineTargetY or openStepDown) and task.mineBypassSteps <= 0
  let ascendingStep = task.mineAscending and task.mineBypassSteps <= 0
  let steppingUp = (not task.mineAscending) and task.mineSign.isNone and by < task.mineTargetY - 1 and task.mineBypassSteps <= 0 and task.mineSteps > 4
  let nx = bx + task.mineDirX
  let ny = if ascendingStep or steppingUp: by + 1 elif descending: by - 1 else: by
  let nz = bz + task.mineDirZ

  if descending and task.mineSign.isSome and insideRamp(task.mineSign.get(),(nx,ny,nz)) and
      task.mineRampEndPos.isNone:
    # A sign beside the tread is a hazard for cutting, not for walking.
    # Never bridge or clear a cell within the marked flight.
    if not supportedTread(blocks,(nx,ny,nz)):
      if task.trySignedLanding(blocks,(bx,by,bz)): return
      task.transitionToSurfaceReturn(view,"Unsupported marked stair. Returning without digging.")
      return
    var blockedCell = false
    for h in ny..ny+2:
      let cell = blocks.getOrDefault((nx,h,nz))
      if not signedClearance(cell):
        blockedCell = true
        break
    if blockedCell:
      if task.trySignedLanding(blocks,(bx,by,bz)): return
      if task.canContinueSignedRamp(blocks, (bx, by, bz), (nx, ny, nz)):
        # Player's open signed flight ended cleanly at natural underground rock below base depth (#118):
        # lock all prior steps at/above (bx, by, bz) and continue the structured lit staircase cleanly.
        task.mineRampEndPos = some((bx, by, bz))
        task.mineRampDir = (task.mineDirX, task.mineDirZ)
      else:
        task.transitionToSurfaceReturn(view,"End of open marked stairs. Returning without digging.")
        return
    else:
      task.signedStep((nx,ny,nz),"stairs")
      return
  elif (not task.mineAscending) and (not descending) and task.mineSign.isSome and
      insideRamp(task.mineSign.get(), (nx, ny, nz)) and task.mineRampEndPos.isNone:
    # Handle open flat landings (e.g. a 1-block landing between flights or a bottom mine chamber)
    # and clean natural-rock end walls below target depth without digging or aborting on ramp walls (#118).
    if task.trySignedLanding(blocks,(bx,by,bz)): return
    if task.canContinueSignedRamp(blocks, (bx, by, bz), (nx, ny, nz)):
      task.mineRampEndPos = some((bx, by, bz))
      task.mineRampDir = (task.mineDirX, task.mineDirZ)

  # Safety check: require the full 3x5x3 shell around the next step to be completely free of
  # water/lava (prevents flooding from diagonals/ceilings!) and free of player buildings.
  # While ascending, route horizontally around overhead aquifers BEFORE ever carving into wet rock
  # (prevents drowning inside flooded underground caves!). Only ignore water when already submerged
  # or after horizontal aquifer-bypass retries are exhausted.
  # Near the surface (by >= 52), NEVER voluntarily break into an overhead lake/swamp/river unless already
  # submerged — keep routing horizontally to dry land! Deep underground (< 52), allow cutting through
  # non-lava water after horizontal bypass retries are exhausted.
  let escapeFlood = task.mineAscending and (view.inWater or view.headInWater or (by < 52 and task.mineShaftRetries >= 16))
  var hazard = (not task.mineAscending and ny < -58) or
    (descending and task.mineLastDirX == -task.mineDirX and task.mineLastDirZ == -task.mineDirZ)
  for dx in -1..1:
    if hazard: break
    for dz in -1..1:
      for dy in -1..3:
        if not descending and not task.mineAscending and not steppingUp and dy == 3:
          continue
        let p: BlockPos = (nx + dx, ny + dy, nz + dz)
        let b = blocks.getOrDefault(p)
        let fluidDanger =
          if escapeFlood: isLavaFluid(b)
          elif task.mineAscending and dy < 0: isLavaFluid(b)
          else: isUnsafeFluid(b)
        if fluidDanger or (dx == 0 and dz == 0 and dy in 0..2 and b == "bedrock"):
          hazard = true
          break
        if dy >= 0 and p != (bx, by, bz) and isShaftBuildingHazard(b):
          # A retaining wall or step on the player's own protected ramp behind us is never dug
          # (protectedTravel locks it); only treat masonry/structures ahead of the ramp end as hazards.
          let ownRampWall = task.mineRampEndPos.isSome and task.mineSign.isSome and
            insideRamp(task.mineSign.get(), p) and not task.pastRampEnd(p)
          if not ownRampWall:
            hazard = true
            break
  # Near the surface during ascent, also scan 4..7 blocks overhead so we sidestep horizontally
  # BEFORE breaking up through a base building floor, road, farm yard, or swamp/river/ocean lakebed!
  if not hazard and task.mineAscending and by >= 50:
    for dx in -2..2:
      if hazard: break
      for dz in -2..2:
        if hazard: break
        for dy in 4..7:
          let b = blocks.getOrDefault((nx + dx, ny + dy, nz + dz))
          if isShaftBuildingHazard(b) or (not escapeFlood and abs(dx) <= 1 and abs(dz) <= 1 and isUnsafeFluid(b)):
            hazard = true
            break
  if hazard:
    if task.targetPos != (0, 0, 0) and
        dist3(view.x, view.y, view.z, task.targetPos.x.float64 + 0.5, task.targetPos.y.float64 + 0.5, task.targetPos.z.float64 + 0.5) <= 8.0:
      # Don't keep oscillating toward a vein immediately behind lava/water — skip AND clear it!
      if task.targetPos notin task.skippedTrees:
        task.skippedTrees.add task.targetPos
      task.targetPos = (0, 0, 0)
      task.status = &"avoiding fluid hazard — branch-mining at Y={by} ({task.mineGained}/{task.targetCount})"
    task.rotateMineDirSafely(descending or ascendingStep, descending)
    if task.mineTurns >= 4:
      if task.mineAscending:
        if (not view.inWater) and (not view.headInWater) and by < 64 and task.mineShaftRetries < 24:
          # Overhead aquifer blocking ascent: bypass horizontally 8 blocks through dry rock first!
          inc task.mineShaftRetries
          task.mineBypassSteps = 8
          task.mineTurns = 0
          task.status = &"routing horizontally around overhead aquifer at Y={by}"
          return
        if (view.inWater or view.headInWater) and task.mineTurns < 8 and by < 64:
          # Already submerged; keep carving upward out of water while avoiding lava/bedrock.
          return
        task.mineTurns = 0
        task.mineAscending = false
        task.minePhase = mnFindChestOut
      elif by <= -45 and task.mineShaftRetries < 16:
        # Deep underground surrounded by a Y=-55 lava lake: step up 2 blocks over the lava roof and continue!
        inc task.mineShaftRetries
        task.mineTargetY = min(-46, by + 2)
        task.mineBypassSteps = 0
        task.mineTurns = 0
        task.status = &"climbing over deep lava pocket at Y={by}"
      elif by < 55 and task.mineShaftRetries < 20:
        # Already underground: bypass horizontally around an aquifer/lava pocket and retry descent.
        inc task.mineShaftRetries
        task.mineBypassSteps = 8
        task.mineTurns = 0
        task.status = &"routing horizontally around underground fluids at Y={by}"
      elif by >= 55 and task.mineShaftRetries < 6:
        # Still on the surface near buildings/ponds: walk outward in an expanding search for dry ground!
        const offsets = [(20, 0), (0, -22), (20, 18), (-38, 0), (0, 26), (24, -24)]
        let (ox, oz) = offsets[task.mineShaftRetries mod 6]
        inc task.mineShaftRetries
        task.skippedTrees.add (bx, by, bz)
        task.mineWaypoints.setLen(0)
        task.mineTurns = 0
        task.mineBypassSteps = 0
        task.nav = initNav((bx + ox).float64 + 0.5, -999.0, (bz + oz).float64 + 0.5, 2.5)
        task.minePhase = mnWalkShaft
        task.status = &"walking out to a clear dry mine spot ({task.mineShaftRetries}/6)"
      else:
        transitionToSurfaceReturn(task, view, &"hit fluids/hazards underground — climbing back up")
    return

  # Check if the floor we would step onto is air/void (cave drop-off or ascending step).
  let floorPos: BlockPos = (nx, ny - 1, nz)
  let floorBlock = blocks.getOrDefault(floorPos)
  if isAirLike(floorBlock):
    if pickBridgeItem(view) != "":
      task.mineBridgePos = some(floorPos)
      task.minePhase = mnShaftBridge
      return
    else:
      task.rotateMineDirSafely(descending or ascendingStep, descending)
      if task.mineTurns >= 4:
        if task.mineAscending:
          task.mineAscending = false
          task.minePhase = mnFindChestOut
        else:
          transitionToSurfaceReturn(task, view, "hit a cave drop with no bridge blocks — climbing back up")
      return

  # Collect blocks to clear:
  # - Ascending: clear ceiling above current head (bx, by+2, bz) + (nx, ny..ny+2, nz) so stepping UP is smooth.
  # - Descending: open 4 blocks vertically (by+2 down to ny) so climbing back up NEVER head-bonks.
  # - Horizontal branch: 2 high (by+1 down to by).
  task.clearCells.setLen(0)
  task.clearIdx = 0
  # Never cut the support blocks of a saved stair waypoint (#101): if a required
  # forward step cell is a recorded stair support, treat it as a hazard right away.
  let topCheck = if ascendingStep or steppingUp: ny + 2 elif descending: by + 2 else: by + 1
  for y in ny..topCheck:
    let p: BlockPos = (nx, y, nz)
    let b = blocks.getOrDefault(p)
    if not isAirLike(b) and not isWaterFluid(b) and task.isStairSupportBlock(p):
      task.clearCells.setLen(0)
      task.rotateMineDirSafely(descending or ascendingStep, descending)
      if task.mineTurns >= 4:
        if task.mineAscending:
          task.mineAscending = false
          task.minePhase = mnFindChestOut
        else:
          transitionToSurfaceReturn(task, view, "avoiding cutting exit stairs — climbing back up")
      return
  # Immediately clear fallen gravel/sand at our own head/feet before anything else so we never suffocate.
  # Never add water to clearCells (water cannot be mined).
  for selfPos in [(bx, by + 1, bz), (bx, by, bz)]:
    let sb = blocks.getOrDefault(selfPos)
    if not isAirLike(sb) and not isWaterFluid(sb):
      task.clearCells.add selfPos
  if ascendingStep or steppingUp:
    let headAbove: BlockPos = (bx, by + 2, bz)
    let hb = blocks.getOrDefault(headAbove)
    if not isAirLike(hb) and not isWaterFluid(hb):
      task.clearCells.add headAbove
    for y in countdown(ny + 2, ny):
      let p: BlockPos = (nx, y, nz)
      let pb = blocks.getOrDefault(p)
      if not isAirLike(pb) and not isWaterFluid(pb) and p notin task.clearCells:
        task.clearCells.add p
  else:
    let topClear = if descending: by + 2 else: by + 1
    for y in countdown(topClear, ny):
      let p: BlockPos = (nx, y, nz)
      let b = blocks.getOrDefault(p)
      if not isAirLike(b) and not isWaterFluid(b) and p notin task.clearCells:
        task.clearCells.add p
  # Mine connected reachable ore clusters adjacent to the carved step (bounded BFS up to 12 blocks),
  # NEVER mining the staircase floor block we just stepped off (bx, by - 1, bz) or ore above our pickaxe tier!
  let hasTier1 = view.findPickaxeOfTier(1) >= 0
  let hasTier2 = view.findPickaxeOfTier(2) >= 0
  template isCollectibleOre(b: string): bool =
    (b in task.mineBlocks and b notin ["stone", "deepslate"]) or
      (b in ["coal_ore", "deepslate_coal_ore"]) or
      (hasTier1 and b in ["iron_ore", "deepslate_iron_ore", "lapis_ore", "deepslate_lapis_ore"]) or
      (hasTier2 and b in ["diamond_ore", "deepslate_diamond_ore", "redstone_ore", "deepslate_redstone_ore"])
  if not task.mineAscending:
    var veinQueue: seq[BlockPos]
    # Seed unoccluded overhead & wall-adjacent ore right beside our current cell (bx,by,bz) first
    # so ceiling veins like (-105,0,36) from (-105,-2,36) aren't skipped behind the ceiling edge (#118).
    for (dx, dy, dz) in [(0,2,0), (1,0,0), (-1,0,0), (0,0,1), (0,0,-1), (1,1,0), (-1,1,0), (0,1,1), (0,1,-1)]:
      let p: BlockPos = (bx + dx, by + dy, bz + dz)
      if p == (bx, by - 1, bz) or p.y < min(by, ny) or task.isStairSupportBlock(p): continue
      let b = blocks.getOrDefault(p)
      if (b in task.mineBlocks or isCollectibleOre(b)) and p notin task.clearCells and p notin veinQueue and
          not task.protectedDig(p, b):
        veinQueue.add p
    for (dx, dy, dz) in [(1,0,0), (-1,0,0), (0,0,1), (0,0,-1), (1,1,0), (-1,1,0), (0,1,1), (0,1,-1), (0,2,0)]:
      let p: BlockPos = (nx + dx, ny + dy, nz + dz)
      if p == (bx, by - 1, bz) or p.y < ny or task.isStairSupportBlock(p) or
          (descending and dx == -task.mineDirX and dz == -task.mineDirZ and dy == 0):
        continue
      let b = blocks.getOrDefault(p)
      if (b in task.mineBlocks or isCollectibleOre(b)) and p notin task.clearCells and p notin veinQueue and
          not task.protectedDig(p, b):
        veinQueue.add p
    var qIdx = 0
    var extraAdded = 0
    while qIdx < veinQueue.len and extraAdded < 12:
      let p = veinQueue[qIdx]
      inc qIdx
      if p in task.clearCells or p == (bx, by - 1, bz) or p.y < ny: continue
      if dist3(view.x, view.y + EyeHeight, view.z,
          p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5) > 4.1:
        continue
      var oreSafe = true
      for ox in -1..1:
        for oy in -1..1:
          for oz in -1..1:
            if isUnsafeFluid(blocks.getOrDefault((p.x + ox, p.y + oy, p.z + oz))):
              oreSafe = false
      if not oreSafe: continue
      task.clearCells.add p
      inc extraAdded
      if isCollectibleOre(blocks.getOrDefault(p)):
        for (ndx, ndy, ndz) in [(1,0,0), (-1,0,0), (0,0,1), (0,0,-1), (0,1,0)]:
          let np: BlockPos = (p.x + ndx, p.y + ndy, p.z + ndz)
          let nb = blocks.getOrDefault(np)
          if np != (bx, by - 1, bz) and np.y >= ny and np notin task.clearCells and np notin veinQueue and
              isCollectibleOre(nb) and not task.protectedDig(np, nb) and not task.isStairSupportBlock(np):
            veinQueue.add np

  for p in task.clearCells:
    if task.protectedDig(p,blocks.getOrDefault(p)):
      task.clearCells.setLen(0)
      if not task.mineAscending and task.mineRampEndPos.isSome and not task.inYard(p) and task.mineTurns < 3:
        let (rdx, rdz) = task.mineRampDir
        let cur = (task.mineDirX, task.mineDirZ)
        let rev = (-task.mineLastDirX, -task.mineLastDirZ)
        var turned = false
        for cand in [(rdx, rdz), (-task.mineDirZ, task.mineDirX), (task.mineDirZ, -task.mineDirX)]:
          if cand != (0, 0) and cand != cur and cand != rev:
            task.mineDirX = cand[0]
            task.mineDirZ = cand[1]
            turned = true
            break
        if turned:
          task.targetPos = (0, 0, 0)
          inc task.mineTurns
          task.status = &"turning away from protected ramp at Y={by}"
          return
      task.transitionToSurfaceReturn(view,"protected block in proposed shaft")
      return
  task.mineNextPos = (nx, ny, nz)
  if task.clearCells.len > 0:
    task.mineEmptySteps = 0
    task.chopTicks = 0
    task.minePhase = mnShaftDig
    task.status = if task.mineAscending: &"digging staircase back up to surface (at Y={by})"
      elif descending: &"digging staircase down to Y={task.mineTargetY} (at Y={by}) for {task.mineDropItem}"
      elif task.targetPos != (0, 0, 0): &"tunneling to {task.mineDropItem} at {task.targetPos.x}, {task.targetPos.y}, {task.targetPos.z} ({task.mineGained}/{task.targetCount})"
      else: &"branch-mining at Y={by} for {task.mineDropItem} ({task.mineGained}/{task.targetCount})"
  else:
    if not task.mineAscending:
      inc task.mineEmptySteps
      if task.mineEmptySteps >= 16:
        # Pacing in circles inside an already-carved lava-rimmed pocket resets `mineTurns` on every
        # open-air step. Break out by stepping up 3 blocks over deep lava (or rotating cleanly)!
        task.mineEmptySteps = 0
        task.targetPos = (0, 0, 0)
        if by <= -45:
          task.mineTargetY = min(-44, by + 3)
          task.mineBypassSteps = 0
          task.status = &"climbing over deep lava pocket at Y={by} into fresh rock"
        else:
          let oldX = task.mineDirX
          task.mineDirX = -task.mineDirZ
          task.mineDirZ = oldX
          task.status = &"re-routing out of open pocket at Y={by}"
        return
    task.nav = initNav(nx.float64 + 0.5, ny.float64, nz.float64 + 0.5, 0.35)
    task.minePhase = mnShaftStep
