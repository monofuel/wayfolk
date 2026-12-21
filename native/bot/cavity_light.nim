## Relight walkable underground floors before another yard backfill pass.

import
  std/[algorithm, json, math, options, sets, strformat, strutils, tables],
  ./[nav, types, yard]

const
  Directions = [(1,0), (-1,0), (0,1), (0,-1)]
  CaveRoof = ["stone","deepslate","andesite","diorite","granite","tuff","dirt","grass_block"]

proc passable(name: string): bool =
  ## Require open head and foot space along the return walk.
  name in ["", "air", "cave_air", "snow", "ladder", "torch", "wall_torch", "grass", "fern"]

proc walkable(task: BotTask, p: BlockPos): bool =
  ## Exclude drops, water, and occupied cells. Stairs and slabs permit access only.
  let
    b = task.tidyBlocks.getOrDefault((p.x,p.y-1,p.z))
    c = task.tidyCenter
  abs(p.x-c.x) < task.tidyRadius and abs(p.z-c.z) < task.tidyRadius and
    (ground(b) or b.endsWith("_slab") or b.endsWith("_stairs") or b.endsWith("_planks") or b == "dirt_path" or
      (task.buildingKind == "ascent" and b in ["ice", "packed_ice", "blue_ice"])) and
    passable(task.tidyBlocks.getOrDefault(p)) and passable(task.tidyBlocks.getOrDefault((p.x,p.y+1,p.z)))

proc planCavityLights*(task: var BotTask) =
  ## Follow reversible one-block steps, avoiding inaccessible caves through walls.
  let
    c = task.tidyCenter
    ascending = task.buildingKind == "ascent"
    # A ladder foot can be below the roof of the passage it serves.
    landing = task.tidyBlocks.getOrDefault(c) == "ladder"
    underground = task.tidyBlocks.getOrDefault((c.x,c.y+2,c.z)) in CaveRoof or
      task.tidyBlocks.getOrDefault((c.x,c.y+3,c.z)) in CaveRoof
    ceiling = if landing or underground: c.y+3 else: c.y
  var
    pending: seq[BlockPos]
    seen: HashSet[BlockPos]
    parent: Table[BlockPos,BlockPos]
    choices: seq[tuple[light, steps: int, pos: BlockPos]]
    highest = c
    idx = 0
  for y in c.y..(if ascending: c.y else: c.y+1):
    let start: BlockPos = (c.x,y,c.z)
    if task.walkable(start):
      pending.add start
      seen.incl start
      break
  # At a ledge the actor can still be grounded on the adjacent tread.
  let vineFoot = ascending and task.tidyBlocks.getOrDefault(c) == "vine" and
    task.tidyBlocks.getOrDefault((c.x,c.y+1,c.z)) == "ladder"
  if ascending and pending.len == 0 and (vineFoot or passable(task.tidyBlocks.getOrDefault(c))):
    pending.add c
    seen.incl c
  while idx < pending.len:
    let p = pending[idx]
    inc idx
    let level = task.tidyLight.getOrDefault(p, -1)
    if ascending:
      if p.y > highest.y: highest = p
      if p.y.float >= task.goalY: break
    elif level in 0..7 and not task.mineAccess(p.x,p.z) and p.y <= ceiling-2 and
        ground(task.tidyBlocks.getOrDefault((p.x,p.y-1,p.z))) and
        task.tidyBlocks.getOrDefault(p) == "" and not task.tidyBlocks.protected(p.x,p.y,p.z):
      # Keep a torch out of the column that must itself be solid-filled.
      for h in p.y+2..ceiling:
        if ground(task.tidyBlocks.getOrDefault((p.x,h,p.z))):
          choices.add (level,idx,p)
          break
    for (dx,dz) in Directions:
      if ascending and (task.tidyBlocks.getOrDefault(p) == "ladder" or (vineFoot and p == c)):
        let first = if vineFoot and p == c: p.y+2 else: p.y+1
        for h in first..c.y+10:
          if task.tidyBlocks.getOrDefault((p.x,h-1,p.z)) != "ladder": break
          let tread = task.tidyBlocks.getOrDefault((p.x,h,p.z))
          if not (passable(tread) or tread.isWoodenTrapdoor): break
          # The hatch above the last rung opens at the exit, one level later.
          if not passable(task.tidyBlocks.getOrDefault((p.x,h+1,p.z))): continue
          let exit: BlockPos = (p.x+dx,h,p.z+dz)
          if exit notin seen and task.walkable(exit):
            parent[exit] = p
            seen.incl exit
            pending.add exit
      for dy in [0,1,-1]:
        let n: BlockPos = (p.x+dx,p.y+dy,p.z+dz)
        if n in seen or not task.walkable(n): continue
        let lower = if dy > 0: p else: n
        if dy != 0 and not passable(task.tidyBlocks.getOrDefault((lower.x, lower.y+2, lower.z))): continue
        if ascending and (n.y > c.y+10 or n.y < c.y-3): continue
        parent[n] = p
        seen.incl n
        pending.add n
  if ascending:
    if highest.y > c.y: choices.add (0,0,highest)
  else: choices.sort()
  task.lightSpots.setLen(0)
  task.lightIdx = 0
  task.roadCells.setLen(0)
  task.roadIdx = 0
  if choices.len == 0: return
  task.lightSpots.add choices[0].pos
  # Lateral turns in undercut rock matter even when the entrance has no ladder.
  var p = choices[0].pos
  while p in parent:
    task.roadCells.add p
    p = parent[p]
  task.roadStart = p
  task.roadCells.reverse()

proc headToTread(task: var BotTask, p: BlockPos) =
  ## Aim for the center of the surveyed floor across a step or narrow lip.
  task.nav = initNav(p.x.float+0.5,p.y.float,p.z.float+0.5)
  # Clear the 0.3-block half-width from the lip before expecting a drop.
  task.nav.radius = 0.18
  task.pickupTicks = 0

proc nextTread(task: var BotTask) =
  ## Advance to the next surveyed tread in the outbound direction.
  task.headToTread(task.roadCells[task.roadIdx])

proc stopAscent(task: var BotTask) =
  task.finished = true
  task.ok = false
  task.message = "No supported climb from this landing."

proc acceptAscent*(task: var BotTask, reply: string) =
  ## Use only the terrain half of the yard survey. Do not dig or place blocks.
  if task.buildingKind != "ascent" or not task.acceptYardScan("region",reply):
    task.stopAscent()
  elif task.tidyTileIdx == 4:
    task.planCavityLights()
    if task.roadCells.len == 0: task.stopAscent()
    else: task.nextTread()

proc stepAscent*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Stop on the highest reachable landing. Never fall back to a horizontal hike.
  if view.tick >= task.deadlineTick or view.inWater or view.inLava:
    task.stopAscent()
  elif task.tidyTileIdx < 4:
    if not (view.onGround or view.onLadder):
      task.stopAscent()
      return
    if task.waitingQueryId == 0: query = some(task.yardScan())
  else:
    task.stepGoto(view,input,query)
    if not task.finished or not task.ok: return
    if abs(task.nav.targetY-view.y) > 0.55 or not (view.onGround or view.onLadder):
      task.finished = false
      inc task.pickupTicks
      if task.pickupTicks >= 16: task.stopAscent()
    elif task.roadIdx+1 < task.roadCells.len:
      inc task.roadIdx
      task.finished = false
      task.nextTread()

proc nextCavity*(task: var BotTask, view: ActorView): bool =
  ## Select a reachable dark floor without losing the survey origin.
  if task.lightIdx >= task.lightSpots.len or view.countCarried("torch") == 0: return false
  let p = task.lightSpots[task.lightIdx]
  inc task.lightIdx
  task.targetPos = p
  task.nav = initNav(p.x.float64+0.5, p.y.float64, p.z.float64+0.5, 1.2)
  if task.roadCells.len > 0:
    task.nextTread()
  task.roadPhase = rdCavityWalk
  task.status = &"lighting cavity at ({p.x}, {p.y}, {p.z})"
  true

proc completeCavity(task: var BotTask, returnStatus = "") =
  ## Report only observed lit targets. Resurvey before any later fill job.
  task.finished = true
  task.ok = false
  task.message = &"Verified light at {task.lightPlaced} of {task.lightSpots.len} dark floors. A new survey is needed before filling."
  if returnStatus.len > 0: task.message.add " " & returnStatus

proc previousTread(task: var BotTask) =
  ## Retrace the dry survey to the start without navigating toward home through unknown terrain.
  dec task.roadIdx
  let p = if task.roadIdx < 0: task.roadStart else: task.roadCells[task.roadIdx]
  task.headToTread(p)

proc unobstructed(view: ActorView, p: BlockPos, reply: string): bool =
  ## Check the support and the sightline from the eye to the top of the floor.
  if not supportedFill(p, reply): return false
  var occupied: HashSet[BlockPos]
  for row in reply.split(';'):
    let f = row.split(',')
    if not passable(f[3]):
      occupied.incl (parseInt(f[0]),parseInt(f[1]),parseInt(f[2]))
  for i in 0..32:
    let
      t = i.float64 / 32
      x = floor(view.x*(1-t) + (p.x.float64+0.5)*t).int
      y = floor((view.y+EyeHeight)*(1-t) + (p.y.float64+0.05)*t).int
      z = floor(view.z*(1-t) + (p.z.float64+0.5)*t).int
    if (x,y,z) in occupied: return false
  true

proc cavityReply*(task: var BotTask, view: ActorView, reply: string) =
  ## Ignore a successful placement unless the host also reports adequate light.
  let p = task.targetPos
  try:
    case task.roadPhase
    of rdCavityCheck:
      if unobstructed(view,p,reply):
        task.roadPhase = rdCavityPlace
        return
    of rdCavityPlace:
      if parseJson(reply){"ok"}.getBool():
        task.roadPhase = rdCavityVerify
        return
    of rdCavityVerify:
      let f = reply.split(',')
      if f.len == 4 and reply.startsWith(&"{p.x},{p.y},{p.z},") and parseInt(f[3]) in 8..15:
        inc task.lightPlaced
    else: discard
  except ValueError: discard
  if task.roadCells.len == 0:
    task.completeCavity()
  else:
    # The lighting action was evaluated at the final tread. Skip that tread
    # when initiating the walk back.
    task.roadIdx = task.roadCells.high
    task.previousTread()
    task.roadPhase = rdCavityReturn
    task.status = "returning by the surveyed cavity steps"

proc stepCavity*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Approach on foot and place a carried torch against a surveyed solid floor.
  let
    p = task.targetPos
    x = floor(view.x).int
    y = floor(view.y+EyeHeight).int
    z = floor(view.z).int
  case task.roadPhase
  of rdCavityWalk:
    if stepNav(view,task.nav,input,query):
      if task.roadCells.len > 0:
        if not view.onGround or abs(task.nav.targetY-view.y) > 0.55:
          inc task.pickupTicks
          if task.pickupTicks >= 16: task.completeCavity()
          return
        inc task.roadIdx
        if task.roadIdx < task.roadCells.len:
          task.nextTread()
          return
      task.roadPhase = rdCavityCheck
    elif task.nav.failed:
      task.completeCavity()
  of rdCavityReturn:
    if stepNav(view,task.nav,input,query):
      if not (view.onGround or view.onLadder) or abs(task.nav.targetY-view.y) > 0.55:
        inc task.pickupTicks
        if task.pickupTicks >= 16: task.completeCavity("Could not settle on the return tread.")
      elif task.roadIdx < 0:
        task.completeCavity("Returned to the surveyed landing.")
      else:
        task.previousTread()
    elif task.nav.failed:
      task.completeCavity("Could not reach the surveyed return tread.")
  of rdCavityCheck:
    let box = &"{min(p.x,x)},{min(p.y-1,y)},{min(p.z,z)},{max(p.x,x)},{max(p.y,y)},{max(p.z,z)}"
    query = some(BotQueryReq(kind:"region", payload:box))
  of rdCavityPlace:
    aimAt(view,p.x.float64+0.5,p.y.float64,p.z.float64+0.5,input)
    let req = %*{"action":"placeBlock","x":p.x,"y":p.y,"z":p.z,"item":"torch"}
    query = some(BotQueryReq(kind:"interact", payload: $req))
  of rdCavityVerify:
    let xyz = &"{p.x},{p.y},{p.z}"
    query = some(BotQueryReq(kind:"blockLightRegion", payload:xyz & "," & xyz))
  else: discard
