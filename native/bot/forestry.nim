## Clean survival tree-harvesting skill in Nim.
## Return only new logs to the marked wood aisle or carry them home.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[materials, nav, storage_sites, types]

const ReplantRadius = 7

proc isNaturalLog(name: string): bool =
  ## Identify natural overworld/nether tree trunk blocks.
  name.endsWith("_log") or name.endsWith("_stem")

proc isLeaves(name: string): bool =
  ## Identify natural tree foliage blocks.
  name.endsWith("_leaves") or name.endsWith("_wart_block")

proc isGround(name: string): bool =
  ## Identify natural soil blocks under a tree stump.
  name in ["dirt", "grass_block", "podzol", "coarse_dirt", "rooted_dirt", "moss_block", "mud", "mycelium"]

proc replantClear(blocks: Table[BlockPos, string], stump: BlockPos): bool =
  ## Keep a canopy-sized buffer from walls, roofs, roads and portals.
  if not isGround(blocks.getOrDefault((stump.x,stump.y-1,stump.z))) or
      blocks.getOrDefault(stump) notin ["","air","snow","grass"]: return false
  for p,name in blocks:
    if abs(p.x-stump.x) > ReplantRadius or abs(p.z-stump.z) > ReplantRadius: continue
    if isBuildingBlock(name) or roadTile(name) or name.endsWith("rail") or
        name.endsWith("_bricks") or name.endsWith("_tiles") or
        name in ["obsidian","crying_obsidian","nether_portal","farmland"]:
      return false
  true

proc finishPickup(task: var BotTask) =
  ## Keep the harvested wood even if the stump is unsuitable for replanting.
  if task.logsGained < task.logsWanted:
    task.forestPhase = fsScan
  elif task.subHarvest:
    task.finished = true
    task.ok = true
  else:
    task.forestPhase = fsFindChest

proc parseBlockScan(rawJson: string): seq[BlockPos] =
  ## Parse BlockDiscovery JSON rows into block positions.
  try:
    let doc = parseJson(rawJson)
    if doc{"rows"} != nil and doc["rows"].kind == JArray:
      for row in doc["rows"]:
        result.add (row{"x"}.getInt(), row{"y"}.getInt(), row{"z"}.getInt())
  except CatchableError:
    discard

proc parseRegionBlocks(raw: string): Table[BlockPos, string] =
  ## Parse Queries.region "x,y,z,name;..." string into a coordinate map.
  if raw.startsWith("error:") or raw.len == 0: return
  for entry in raw.split(';'):
    let parts = entry.split(',')
    if parts.len == 4:
      try:
        let pos: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
        result[pos] = parts[3]
      except ValueError:
        discard

proc crownDistance(p, stand: BlockPos, steps = 2): float =
  ## Distance to a reachable face after climbing the temporary steps.
  let
    dx = max(0.0, abs(p.x-stand.x).float - 0.49)
    dz = max(0.0, abs(p.z-stand.z).float - 0.49)
    dy = max(0.0, (p.y-stand.y).float + 0.01 - EyeHeight - steps.float)
  sqrt(dx*dx + dy*dy + dz*dz)

proc normalizeLogSpecies(raw: string): string =
  ## Normalize a requested wood/tree species to a valid vanilla *_log ID, or "" for any natural log.
  var s = raw.strip().toLowerAscii().replace(' ', '_')
  s.removePrefix("minecraft:")
  if s.endsWith("_logs"): s = s[0 ..< s.len - 1]
  elif s.endsWith("_wood"): s = s[0 ..< s.len - "_wood".len] & "_log"
  elif s.endsWith("_tree"): s = s[0 ..< s.len - "_tree".len] & "_log"
  elif s.endsWith("_trees"): s = s[0 ..< s.len - "_trees".len] & "_log"
  case s
  of "", "log", "logs", "wood", "tree", "trees", "any", "timber": ""
  of "oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry": s & "_log"
  of "crimson", "warped": s & "_stem"
  else:
    if isNaturalLog(s): s else: ""

proc startForestry*(task: var BotTask, view: ActorView, count: int, species, chestHint, recipient: string) =
  ## Start a clean tree-harvesting job.
  let cleanSpecies = normalizeLogSpecies(species)
  task = BotTask(
    kind: tkHarvestTrees,
    status: "looking for trees",
    startedTick: view.tick,
    deadlineTick: view.tick + 4800,
    forestPhase: fsOverhead,
    species: cleanSpecies,
    chestHint: chestHint.strip().toLowerAscii(),
    logsWanted: clamp(if count <= 0: 8 else: count, 1, 64),
    startLogs: view.countCarried(if cleanSpecies == "": "*_log" else: cleanSpecies),
    forestScoutIdx: 0, treeScanBelow: 6,
    forestOrigin: (floor(view.x).int, floor(view.y).int, floor(view.z).int),
    replyRecipient: recipient
  )
  for entry in view.inventory:
    if isNaturalLog(entry.item): task.carriedLogs.mgetOrPut(entry.item, 0) += entry.count

proc skipStand(task: var BotTask) =
  ## All seeds in this intact trunk lead to the same blocked stand.
  task.skippedTrees.add task.trunkCells
  inc task.candidateIdx
  task.forestPhase = if task.candidateIdx < task.candidates.len: fsInspectTrunk else: fsScan

proc handleForestryReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async Minecraft query reply for the active forestry job.
  case kind
  of "path":
    applyPathReply(task.nav, reply, view.tick)
  of "findBlocks":
    let found = parseBlockScan(reply)
    task.candidates.setLen(0)
    task.candidateIdx = 0
    for pos in found:
      if pos notin task.skippedTrees: task.candidates.add pos
    if task.candidates.len == 0:
      let gained = max(0, view.countCarried(if task.species == "": "*_log" else: task.species) - task.startLogs)
      if task.subHarvest:
        # Keep material at the worksite. Only standalone harvests have a scout origin.
        task.finished = true
        task.ok = gained > 0
        task.logsGained = gained
      elif gained > 0:
        task.forestPhase = fsFindChest
      elif task.forestScoutIdx < 4:
        const offsets = [(0, -56), (-56, 0), (0, 56), (56, 0)]
        let (ox, oz) = offsets[task.forestScoutIdx]
        inc task.forestScoutIdx
        let tx = task.forestOrigin.x + ox
        let tz = task.forestOrigin.z + oz
        task.nav = initNav(tx.float64 + 0.5, -999.0, tz.float64 + 0.5, 6.0)
        task.status = &"scouting farther out for trees ({tx}, {tz})"
        task.forestPhase = fsScout
      else:
        task.finished = true
        task.ok = false
        task.message = &"I couldn't find any reachable natural trees near ({task.forestOrigin.x}, {task.forestOrigin.y}, {task.forestOrigin.z}). Try walking toward open woods, or plant saplings where you'd like trees."
    else:
      task.forestPhase = fsInspectTrunk
  of "region":
    if task.forestPhase == fsFindChest:
      if task.deliveryReady(view,kind,reply,"oak_log") and task.targetChest.isSome:
        task.status = &"bringing new logs to Wood at {task.targetChest.get}"
        task.forestPhase = fsWalkChest
        return
      task.finished = true
      task.ok = true
      task.message = "I kept the logs. I couldn't verify the shared Wood aisle."
      return
    let blocks = parseRegionBlocks(reply)
    if task.forestPhase == fsCheckReplant:
      if task.stumpPos.isSome and blocks.replantClear(task.stumpPos.get):
        task.forestPhase = fsReplant
      else:
        task.stumpPos = none(BlockPos)
        task.finishPickup()
      return
    if task.forestPhase == fsOverhead:
      # Sixteen nearer logs can hide the crown even directly under it.
      task.forestPhase = fsScan
      let origin = task.forestOrigin
      for dy in 6..9:
        let
          p: BlockPos = (origin.x,origin.y+dy,origin.z)
          name = blocks.getOrDefault(p)
        if isNaturalLog(name) and (task.species == "" or name == task.species):
          task.candidates = @[p]
          task.forestPhase = fsInspectTrunk
          break
      return
    if task.forestPhase in {fsCheckStump, fsVerifyTree}:
      let base = task.treeStand
      if not isGround(blocks.getOrDefault((base.x,base.y-1,base.z))) or
          blocks.getOrDefault(base) in ["dirt","grass_block","cobblestone"]:
        task.finished = true
        task.message = "Lost the tree survey."
        return
      # A missed ray can mean an occluded stump. Confirm the footing
      # before cutting higher logs or trying to climb through the stump.
      if task.forestPhase == fsCheckStump:
        if blocks.getOrDefault(base) in ["", "air"]:
          task.forestPhase = fsChop
          return
        var intact = true
        for p in task.trunkCells:
          if not isNaturalLog(blocks.getOrDefault(p)): intact = false
        if intact:
          task.skipStand()
          return
      for p in task.trunkCells:
        if isNaturalLog(blocks.getOrDefault(p)):
          task.finished = true
          task.ok = false
          task.message = &"Unfinished tree. Log remains at {p}."
          return
      task.pickupTicks = 0
      task.status = "picking up logs and saplings"
      task.forestPhase = fsPickup
      return
    let seed = task.candidates[task.candidateIdx]
    let species = blocks.getOrDefault(seed)
    var
      trunk: seq[BlockPos]
      base = seed
      stand = seed
      rooted = false
      sawLeaves = false
      unsafe = false
    if isNaturalLog(species) and (task.species == "" or species == task.species):
      trunk.add seed
    # Follow the actual component in both directions. A cut through the survey
    # boundary or a second rooted trunk makes ownership and reach ambiguous.
    var i = 0
    while i < trunk.len:
      let a = trunk[i]
      inc i
      let bottom = seed.y - task.treeScanBelow
      if abs(a.x-seed.x) >= 6 or abs(a.z-seed.z) >= 6 or a.y <= bottom or a.y >= bottom+15:
        unsafe = true
        break
      if a.y < base.y: base = a
      if isGround(blocks.getOrDefault((a.x,a.y-1,a.z))):
        if rooted: unsafe = true
        rooted = true
        stand = a
      for dx in -1..1:
        for dz in -1..1:
          for dy in -1..1:
            let
              p: BlockPos = (a.x+dx,a.y+dy,a.z+dz)
              name = blocks.getOrDefault(p)
            if name == species and p notin trunk: trunk.add p
            if isLeaves(name): sawLeaves = true
            if isBuildingBlock(name) or name.endsWith("rail") or
                name in ["farmland","nether_portal","obsidian","dirt_path"]: unsafe = true
    # Only a detached single log can need a third step. Never start a
    # rooted tree that extends beyond the normal two-step reach.
    let steps = if not rooted and trunk.len == 1 and task.treeScanBelow == 10 and
        view.countCarried("dirt") >= 3: 3 else: 2
    if rooted:
      # Cutting a submerged stump floods the footing used to climb and replant.
      for (dx,dz) in [(1,0),(-1,0),(0,1),(0,-1)]:
        if blocks.getOrDefault((stand.x+dx,stand.y,stand.z+dz)) == "water":
          unsafe = true
      for pos,name in blocks:
        # A tunnel light below two layers of soil is separate from the tree.
        if name in ["torch","wall_torch"] and pos.y < stand.y-2 and
            isGround(blocks.getOrDefault((pos.x,stand.y-1,pos.z))) and
            isGround(blocks.getOrDefault((pos.x,stand.y-2,pos.z))): continue
        if abs(pos.x-stand.x) <= 2 and abs(pos.z-stand.z) <= 2 and pos.y <= stand.y+5 and
            (isBuildingBlock(name) or name.endsWith("rail") or
            name in ["farmland","nether_portal","obsidian","dirt_path"]): unsafe = true
    else:
      # A remnant can overhang water or a replanted sapling. Use a clear
      # neighboring column with natural footing and reach to every branch.
      var best = Inf
      for dx in -2..2:
        for dz in -2..2:
          var p: BlockPos = (base.x+dx,base.y,base.z+dz)
          while p.y > seed.y-task.treeScanBelow+1 and blocks.getOrDefault((p.x,p.y-1,p.z)) == "": dec p.y
          if p.y > base.y-3 or not isGround(blocks.getOrDefault((p.x,p.y-1,p.z))): continue
          if blocks.getOrDefault((p.x,p.y+3,p.z)) notin ["",species]: continue
          var reach = 0.0
          for log in trunk: reach = max(reach, crownDistance(log,p,steps))
          if reach < best or (reach == best and dx == 0 and dz == 0):
            stand = p
            best = reach
      if best > 4.45: unsafe = true
    for p in trunk:
      if crownDistance(p,stand,steps) > 4.45 or (p.y-stand.y >= 6 and
          view.countCarried("dirt") < 2 and (view.countCarried("cobblestone") < 2 or view.findBestPickaxe() < 0)):
        unsafe = true
    if trunk.len == 0 or not sawLeaves or unsafe:
      task.skippedTrees.add seed
      for p in trunk:
        if p notin task.skippedTrees: task.skippedTrees.add p
      inc task.candidateIdx
      if task.candidateIdx >= task.candidates.len:
        task.forestPhase = fsScan
    else:
      trunk.sort(proc(a, b: BlockPos): int = cmp(a.y, b.y))
      task.treeStand = stand
      task.treeSteps = 0
      task.treeStepItem = if view.countCarried("dirt") >= 2: "dirt" else: "cobblestone"
      task.trunkCells = trunk
      task.trunkIdx = 0
      task.stumpPos = if rooted: some(stand) else: none(BlockPos)
      task.treeSapling = species.replace("_log", "_sapling")
      # A low crown two blocks out stops the player's centre at 2.8.
      # Start the existing aimed leaf clearing there, before navigation stalls.
      var radius = if rooted: 2.6 else: 0.2
      if rooted:
        for (dx,dz) in [(2,0),(-2,0),(0,2),(0,-2)]:
          if isLeaves(blocks.getOrDefault((stand.x+dx,stand.y+1,stand.z+dz))):
            radius = 2.95
      task.nav = initNav(stand.x.float64 + 0.5, stand.y.float64, stand.z.float64 + 0.5, radius)
      task.status = &"walking to tree at {base.x} {base.y} {base.z}"
      task.forestPhase = fsWalk
  of "chestDestinations":
    if task.chestHint notin ["","wood","logs"] or task.deliveryReady(view,kind,reply,"oak_log"):
      task.finished = true
      task.ok = true
      task.message = "I kept the logs. I couldn't identify a unique shared destination."
  of "interact":
    case task.forestPhase
    of fsClimb:
      let doc = (try: parseJson(reply) except JsonParsingError: newJObject())
      if doc{"ok"}.getBool():
        inc task.treeSteps
        task.chopTicks = 0
        task.forestPhase = fsCrown
      else:
        task.forestPhase = fsDescend
    of fsReplant:
      task.finishPickup()
    of fsDeposit:
      let doc = (try: parseJson(reply) except JsonParsingError: newJObject())
      if doc{"moved"}.getInt(0) <= 0 or task.placeRetries >= 8:
        task.finished = true
        task.message = "Wood transfer incomplete. I'm carrying the remaining logs."
      else:
        inc task.placeRetries
    else:
      discard
  else:
    discard

proc stepForestry*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance tree harvesting by one game tick.
  if task.treeSteps > 0 and view.tick >= task.deadlineTick - 240 and task.waitingQueryId == 0:
    task.forestPhase = fsDescend
  if view.tick >= task.deadlineTick:
    let gained = max(0, view.countCarried(if task.species == "": "*_log" else: task.species) - task.startLogs)
    task.finished = true
    task.ok = false
    task.message = &"Tree harvest incomplete at timeout. {gained} logs collected, {task.treeSteps} temporary blocks remaining."
    return

  if task.waitingQueryId != 0: return

  let pattern = if task.species == "": "*_log" else: task.species
  let carriedNow = view.countCarried(pattern)
  if carriedNow > task.startLogs:
    task.logsGained = max(task.logsGained, carriedNow - task.startLogs)

  case task.forestPhase
  of fsOverhead:
    let p = task.forestOrigin
    outQuery = some(BotQueryReq(kind:"region", payload: &"{p.x},{p.y+6},{p.z},{p.x},{p.y+9},{p.z}"))

  of fsScan:
    if task.logsGained >= task.logsWanted:
      if task.subHarvest:
        task.finished = true
        task.ok = true
        return
      task.forestPhase = fsFindChest
      return
    task.status = "scanning for nearby trees"
    var payload = pattern
    # Page past rejected building logs before walking out to scout.
    if task.candidates.len > 0 and task.candidateIdx >= task.candidates.len and
        task.skippedTrees.len < 128:
      let p = task.candidates[^1]
      payload = $(%*{"pattern":pattern,"after": &"{p.x},{p.y},{p.z}"})
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: payload, radius: 64))

  of fsScout:
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.forestPhase = fsScan

  of fsInspectTrunk, fsCheckStump, fsVerifyTree:
    while task.forestPhase == fsInspectTrunk and task.candidateIdx < task.candidates.len and
        task.candidates[task.candidateIdx] in task.skippedTrees:
      inc task.candidateIdx
    if task.candidateIdx >= task.candidates.len:
      task.forestPhase = fsScan
      return
    let c = task.candidates[task.candidateIdx]
    # Keep a margin above the highest usable log in the 16-layer query.
    # Verify with the same box even after the actor changes elevation.
    if task.forestPhase == fsInspectTrunk:
      task.treeScanBelow = if c.y.float-view.y >= 6: 10 else: 6
    let bottom = c.y-task.treeScanBelow
    let box = &"{c.x - 6},{bottom},{c.z - 6},{c.x + 6},{bottom+15},{c.z + 6}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of fsWalk:
    if stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.status = "chopping tree"
      task.forestPhase = fsChop
    elif task.nav.failed or (task.nav.noProgressTicks >= 120 and task.nav.openedDoors.len == 0):
      # A vine can keep the actor bouncing without closing the distance.
      task.skipStand()
    elif view.onVine and not view.onGround and not view.inWater and
        task.treeStand.y.float < view.y and task.nav.noProgressTicks >= 8:
      # Let go above a low canopy entrance. Pressing into the leaves
      # climbs the vine again before our feet can reach the path.
      input.jump = false
      input.forward = 0
      input.strafe = 0

  of fsClimb, fsDescend:
    let
      up = task.forestPhase == fsClimb
      p = task.treeStand
      y = p.y + task.treeSteps - ord(not up)
      cell: BlockPos = (p.x,y,p.z)
    if not up and task.treeSteps == 0:
      task.forestPhase = fsVerifyTree
      return
    if dist2(view.x,view.z,p.x.float+0.5,p.z.float+0.5) > 0.24:
      discard stepNav(view,task.nav,input,outQuery)
      input.mine = false
      return
    aimAt(view,p.x.float+0.5,y.float+0.5,p.z.float+0.5,input)
    if up:
      inc task.chopTicks
      if task.chopTicks > 70:
        task.forestPhase = fsDescend
      elif view.onGround and abs(view.y-y.float) < 0.05:
        input.jump = true
      elif view.y > y.float+1 and view.y < y.float+1.3 and view.vy > 0:
        let req = %*{"action":"placeBlock","x":p.x,"y":y,"z":p.z,"item":task.treeStepItem}
        outQuery = some(BotQueryReq(kind:"interact",payload: $req))
    elif view.onGround and abs(view.y-y.float) < 0.05:
      dec task.treeSteps
    elif view.onGround and view.hasLook and view.look == cell and
        (view.lookBlock == task.treeStepItem or
          (task.treeStepItem == "dirt" and view.lookBlock == "grass_block")):
      # Only a confirmed step in this climb. Grass can spread before descent.
      # A wood axe destroys the temporary masonry without dropping it.
      let pick = view.findBestPickaxe()
      if task.treeStepItem == "cobblestone" and pick >= 9:
        input.swapFrom = pick.int8
        input.swapTo = 0
      elif task.treeStepItem == "cobblestone" and pick >= 0 and pick != view.selectedSlot:
        input.selectSlot = pick.int8
      else:
        input.mine = true

  of fsChop, fsCrown:
    if task.treeSteps > 0 and not view.onGround: return
    # Equip best axe if available; otherwise punch by hand (preferring an empty/non-tool hotbar slot).
    let axe = view.findBestAxe()
    if axe >= 0 and axe < 9 and view.selectedSlot != axe:
      input.selectSlot = axe.int8
    elif axe >= 9:
      input.swapFrom = axe.int8
      input.swapTo = 0
    elif axe < 0:
      # Punch wood bare-handed instead of wasting sword/pickaxe durability.
      var occupied: array[9, bool]
      var heldIsTool = false
      for entry in view.inventory:
        if entry.slot in 0..8:
          occupied[entry.slot] = true
          if entry.slot == view.selectedSlot and
              (entry.item.endsWith("_sword") or entry.item.endsWith("_pickaxe") or
               entry.item.endsWith("_shovel") or entry.item.endsWith("_hoe")):
            heldIsTool = true
      if heldIsTool:
        for s in 0..8:
          if not occupied[s]:
            input.selectSlot = s.int8
            break

    while task.trunkIdx < task.trunkCells.len:
      let cell = task.trunkCells[task.trunkIdx]
      let d = dist3(view.x, view.y + EyeHeight, view.z, cell.x.float64 + 0.5, cell.y.float64 + 0.5, cell.z.float64 + 0.5)
      let horiz = dist2(view.x, view.z, cell.x.float64 + 0.5, cell.z.float64 + 0.5)
      let steps = if cell.y-task.treeStand.y == 9: 3 else: 2
      if d > 4.45 and cell.y.float-view.y >= 4.0 and task.treeSteps < steps and
          task.treeStand.y + task.treeSteps < cell.y - 2 and task.deadlineTick-view.tick > 320:
        let p = task.treeStand
        task.nav = initNav(p.x.float+0.5,(p.y+task.treeSteps).float,p.z.float+0.5,0.4)
        task.nav.radius = 0.2
        task.chopTicks = 0
        task.forestPhase = fsClimb
        return
      if d > 5.6 or (task.treeSteps > 0 and horiz > 4.6):
        task.forestPhase = fsDescend
        return
      let stump = task.stumpPos == some(cell)
      if stump:
        aimAt(view,cell.x.float+0.5,cell.y.float+0.5,cell.z.float+0.5,input)
      else:
        aimAt(view, clamp(view.x,cell.x.float+0.01,cell.x.float+0.99),
          clamp(view.y+EyeHeight,cell.y.float+0.01,cell.y.float+0.99),
          clamp(view.z,cell.z.float+0.01,cell.z.float+0.99), input)
      inc task.chopTicks
      # Check if already broken or air.
      if view.hasLook and view.look == cell and isNaturalLog(view.lookBlock):
        input.mine = true
      elif task.chopTicks > 6 and (not view.hasLook or view.look != cell or not isNaturalLog(view.lookBlock)):
        # Either broken or occluded; advance if broken, otherwise mine blocking leaves.
        if view.hasLook and isLeaves(view.lookBlock) and abs(view.look.x-cell.x) <= 2 and
            abs(view.look.z-cell.z) <= 2:
          input.mine = true
        else:
          if view.hasLook and view.look != cell and not isNaturalLog(view.lookBlock):
            # Occluded by terrain/ledge (e.g. standing in a ditch below the tree) — skip this tree cleanly.
            if cell notin task.skippedTrees: task.skippedTrees.add cell
            if task.candidateIdx < task.candidates.len and task.candidates[task.candidateIdx] notin task.skippedTrees:
              task.skippedTrees.add task.candidates[task.candidateIdx]
          inc task.trunkIdx
          task.chopTicks = 0
      if task.chopTicks > 110:
        if cell notin task.skippedTrees: task.skippedTrees.add cell
        if task.candidateIdx < task.candidates.len and task.candidates[task.candidateIdx] notin task.skippedTrees:
          task.skippedTrees.add task.candidates[task.candidateIdx]
        inc task.trunkIdx
        task.chopTicks = 0
      if stump and task.chopTicks == 0:
        task.forestPhase = fsCheckStump
      return

    task.forestPhase = fsDescend

  of fsPickup:
    inc task.pickupTicks
    var bestDrop: Option[DropInfo]
    var bestDist = 7.5
    for d in view.drops:
      if isNaturalLog(d.item) or d.item.endsWith("_sapling"):
        let dist = dist2(view.x, view.z, d.x, d.z)
        let yaw = radToDeg(arctan2(view.x-d.x, d.z-view.z)).float32
        if dist < bestDist and view.isForwardDirSafe(yaw) and abs(d.y-view.y) <= 1.5:
          bestDist = dist
          bestDrop = some(d)
    if bestDrop.isSome and task.pickupTicks < 80:
      let d = bestDrop.get()
      let dx = d.x - view.x
      let dz = d.z - view.z
      input.yaw = radToDeg(arctan2(-dx, dz)).float32
      input.pitch = 0.0'f32
      input.forward = 1.0'f32
      input.sneak = true
      return
    # The last crown drop can still be above pickup height when the stump
    # clears. Let it fall before ending collection on an empty ground scan.
    if task.pickupTicks < 16: return
    let sapling = task.treeSapling
    if task.stumpPos.isSome and sapling.endsWith("_sapling") and view.countCarried(sapling) > 0:
      let s = task.stumpPos.get()
      if dist3(view.x, view.y + EyeHeight, view.z, s.x.float64 + 0.5, s.y.float64 + 0.5, s.z.float64 + 0.5) <= 4.5:
        task.forestPhase = fsCheckReplant
        return
    task.finishPickup()

  of fsCheckReplant:
    let p = task.stumpPos.get()
    let r = ReplantRadius
    outQuery = some(BotQueryReq(kind: "region",
      payload: &"{p.x-r},{p.y-3},{p.z-r},{p.x+r},{p.y+12},{p.z+r}"))

  of fsReplant:
    let p = task.stumpPos.get()
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": task.treeSapling}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req))

  of fsFindChest:
    # A scout can cut well beyond the 64-block delivery radius. Return
    # toward the start before looking for loaded signs and surveying the room.
    let p = task.forestOrigin
    if not task.deliveryPending and task.chestHint in ["","wood","logs"] and
        dist3(view.x,view.y,view.z,p.x.float+0.5,p.y.float,p.z.float+0.5) > 32:
      task.status = "carrying logs back from the forest"
      task.nav = initNav(p.x.float+0.5,p.y.float,p.z.float+0.5,12)
      task.targetChest = none(BlockPos)
      task.forestPhase = fsWalkChest
      return
    task.status = "checking nearby chests"
    outQuery = some(task.deliveryQuery())

  of fsWalkChest:
    if task.targetChest.isNone:
      if stepNav(view,task.nav,input,outQuery):
        task.forestPhase = fsFindChest
        return
    elif task.stepToChest(task.targetChest.get,view,input,outQuery):
      task.forestPhase = fsDeposit
      return
    if task.nav.failed:
      task.finished = true
      task.ok = true
      task.message = &"Harvested {task.logsGained} logs (couldn't reach the chest, so I'm carrying them)."

  of fsDeposit:
    if task.targetChest.isNone:
      task.finished = true
      task.ok = true
      task.message = &"Harvested {task.logsGained} logs."
      return
    let p = task.targetChest.get()
    var logItem = ""
    var logCount = 0
    for entry in view.inventory:
      if isNaturalLog(entry.item) and (task.species == "" or entry.item == task.species):
        let gained = view.countCarried(entry.item) - task.carriedLogs.getOrDefault(entry.item)
        if gained <= 0: continue
        logItem = entry.item
        logCount = min(64, gained)
        break
    if logItem == "":
      task.finished = true
      task.ok = true
      task.message = &"Harvested {task.logsGained} logs and put them in the chest at {p.x}, {p.y}, {p.z}."
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "deposit",
      "x": p.x, "y": p.y, "z": p.z,
      "item": "minecraft:" & logItem, "count": logCount
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
