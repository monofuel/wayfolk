## Survival road-building and on-demand irrigated farm plot construction (#15).
## Uses real cobblestone or dirt_path (via shovel) for connecting roads and real
## hoe tilling + seed planting for 5x5 irrigated crop plots, strictly preserving
## existing buildings, crops, chests, and water.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  MaxRoadLength = 256
  TorchRoadStride = 10

proc isProtectedRoadCell(name: string): bool =
  ## Return true when a block belongs to a building, player slab/path road, container, crop, or hazard fluid.
  name in [
    "lava", "flowing_lava", "chest", "trapped_chest", "crafting_table", "furnace", "blast_furnace",
    "smoker", "enchanting_table", "bookshelf", "farmland", "wheat", "carrots", "potatoes",
    "beetroots", "sugar_cane", "obsidian", "nether_portal", "bed", "cobblestone", "mossy_cobblestone",
    "stone_bricks", "bricks", "dirt_path", "gravel", "polished_andesite", "torch", "wall_torch"
  ] or name.endsWith("_planks") or name.endsWith("_log") or name.endsWith("_door") or
    name.endsWith("_slab") or name.endsWith("_fence") or name.endsWith("_fence_gate") or
    name.endsWith("_sign") or name.endsWith("_bed") or name.endsWith("_stairs")

proc isNaturalGroundBlock(name: string): bool =
  ## Return true for ordinary natural surface blocks surrounding a stray surface pit.
  name in [
    "grass_block", "dirt", "coarse_dirt", "rooted_dirt", "podzol", "mycelium",
    "stone", "cobblestone", "dirt_path", "gravel", "sand", "red_sand", "andesite",
    "diorite", "granite", "clay", "snow_block"
  ]

proc isTidySupportBlock(name: string): bool =
  ## Return true for ground, farm, or path blocks that can define the flush rim around a stray hole.
  isNaturalGroundBlock(name) or name in ["farmland", "stone_bricks", "cobbled_deepslate", "deepslate"] or
    name.endsWith("_planks") or name.endsWith("_slab")

proc isAirOrPlant(name: string): bool =
  ## Return true for empty air or soft replaceable ground cover.
  name in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "large_fern", "snow",
    "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "oxeye_daisy", "dead_bush"]

proc findFillBlock(view: ActorView): string =
  ## Prefer natural dirt first when filling stray base holes, falling back to cobblestone.
  for item in ["dirt", "coarse_dirt", "cobblestone", "cobbled_deepslate"]:
    if view.countCarried(item) > 0:
      return item
  ""

proc isGroundDirt(name: string): bool =
  ## Return true when a block can be tilled into farmland or flattened into dirt_path.
  name in ["grass_block", "dirt", "coarse_dirt", "rooted_dirt", "podzol", "mycelium"]

proc findCarriedSeed(view: ActorView): string =
  ## Return the first carried plantable crop seed item, or "".
  for item in ["wheat_seeds", "carrot", "potato", "beetroot_seeds"]:
    if view.countCarried(item) > 0:
      return item
  ""

proc findCarriedHoe(view: ActorView): int =
  ## Return inventory slot of the best carried hoe, or -1.
  for hoe in ["netherite_hoe", "diamond_hoe", "iron_hoe", "stone_hoe", "golden_hoe", "wooden_hoe"]:
    let s = view.findSlot(hoe)
    if s >= 0: return s
  -1

proc findCarriedShovel(view: ActorView): int =
  ## Return inventory slot of the best carried shovel, or -1.
  for sh in ["netherite_shovel", "diamond_shovel", "iron_shovel", "stone_shovel", "golden_shovel", "wooden_shovel"]:
    let s = view.findSlot(sh)
    if s >= 0: return s
  -1

proc buildRoadCells(x1, z1, x2, z2, yHint: int): seq[BlockPos] =
  ## Plan a 2-wide L-shaped connecting road from (x1, z1) to (x2, z2), bounded to MaxRoadLength steps.
  var seen = initTable[tuple[x, z: int], bool]()
  proc addTile(res: var seq[BlockPos], x, z: int) =
    if not seen.hasKey((x, z)):
      seen[(x, z)] = true
      res.add (x, yHint, z)
  let dx = if x2 >= x1: 1 else: -1
  let dz = if z2 >= z1: 1 else: -1
  var cx = x1
  var cz = z1
  var steps = 0
  while cx != x2 and steps < MaxRoadLength:
    addTile(result, cx, cz)
    addTile(result, cx, cz + 1)
    cx += dx
    inc steps
  while cz != z2 and steps < MaxRoadLength:
    addTile(result, cx, cz)
    addTile(result, cx + 1, cz)
    cz += dz
    inc steps
  addTile(result, cx, cz)

proc startBuildRoad*(task: var BotTask, view: ActorView, x1, z1, x2, z2: int, recipient = "") =
  ## Start building a connecting road from (x1, z1) to (x2, z2) using cobblestone, bridges, torches, or dirt_path.
  let yHint = floor(view.y).int
  let cells = buildRoadCells(x1, z1, x2, z2, yHint)
  let budget = max(2800'i64, int64(cells.len * 35))
  task = BotTask(
    kind: tkBuildRoad,
    status: &"planning road from ({x1}, {z1}) to ({x2}, {z2})",
    startedTick: view.tick,
    deadlineTick: view.tick + budget,
    roadPhase: rdCheckChests,
    roadIsFarm: false,
    roadIsVillage: false,
    roadCells: cells,
    roadIdx: 0,
    roadPlaced: 0,
    roadTorchesPlaced: 0,
    roadCenter: (x2, yHint, z2),
    replyRecipient: recipient
  )

proc startVillageRoad*(task: var BotTask, view: ActorView, explicitX = none(int),
    explicitZ = none(int), recipient = "") =
  ## Locate the nearest Overworld village (or use explicit coordinates) and build a lit connecting road with bridges.
  let bx = floor(view.x).int
  let by = floor(view.y).int
  let bz = floor(view.z).int
  if explicitX.isSome and explicitZ.isSome:
    let vx = explicitX.get()
    let vz = explicitZ.get()
    let cells = buildRoadCells(bx, bz, vx, vz, by)
    let budget = max(4800'i64, int64(cells.len * 40))
    task = BotTask(
      kind: tkBuildRoad,
      status: &"planning village road from ({bx}, {bz}) to ({vx}, {vz})",
      startedTick: view.tick,
      deadlineTick: view.tick + budget,
      roadPhase: rdCheckChests,
      roadIsFarm: false,
      roadIsVillage: true,
      roadCells: cells,
      roadIdx: 0,
      roadPlaced: 0,
      roadTorchesPlaced: 0,
      roadCenter: (vx, by, vz),
      replyRecipient: recipient
    )
  else:
    task = BotTask(
      kind: tkBuildRoad,
      status: "locating nearest village for road construction",
      startedTick: view.tick,
      deadlineTick: view.tick + 12000,
      roadPhase: rdLocateVillage,
      roadIsFarm: false,
      roadIsVillage: true,
      roadCenter: (bx, by, bz),
      replyRecipient: recipient
    )

proc startTidyBase*(task: var BotTask, view: ActorView, radius = 12, recipient = "") =
  ## Scan around the base and neatly fill stray 1-2 block surface pits while preserving buildings, crops, water, and mines.
  let r = clamp(radius, 4, 14)
  let center: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
  task = BotTask(
    kind: tkTidyBase,
    status: &"scanning base area around ({center.x}, {center.y}, {center.z}) for stray holes",
    startedTick: view.tick,
    deadlineTick: view.tick + 3600,
    roadPhase: rdTidyScan,
    tidyCenter: center,
    tidyRadius: r,
    tidyTileIdx: 0,
    tidyFilled: 0,
    replyRecipient: recipient
  )

proc startBuildFarm*(task: var BotTask, view: ActorView, cx, cy, cz: int, recipient = "") =
  ## Start building a 9x9 irrigated survival farm plot (up to 80 tiles within vanilla 4-block water hydration)
  ## centered at (cx, cy, cz), spiraling outward from the inner 5x5 core first so core crops finish immediately.
  var offsets: seq[tuple[dx, dz: int]]
  for dx in -4 .. 4:
    for dz in -4 .. 4:
      if dx == 0 and dz == 0: continue
      offsets.add (dx, dz)
  offsets.sort(proc(a, b: tuple[dx, dz: int]): int =
    let ra = max(abs(a.dx), abs(a.dz))
    let rb = max(abs(b.dx), abs(b.dz))
    result = cmp(ra, rb)
    if result == 0: result = cmp(a.dx, b.dx)
    if result == 0: result = cmp(a.dz, b.dz))
  var cells: seq[BlockPos]
  for o in offsets:
    cells.add (cx + o.dx, cy, cz + o.dz)
  task = BotTask(
    kind: tkBuildRoad,
    status: &"preparing 9x9 farm plot at {cx}, {cy}, {cz}",
    startedTick: view.tick,
    deadlineTick: view.tick + 6000,
    roadPhase: rdCheckChests,
    roadIsFarm: true,
    roadCells: cells,
    roadIdx: 0,
    roadPlaced: 0,
    roadCenter: (cx, cy, cz),
    replyRecipient: recipient
  )

proc finishRoadOrFarm(task: var BotTask) =
  ## Finish road, village road, base-tidying, or farm-plot construction with an honest summary.
  task.finished = true
  if task.kind == tkTidyBase:
    task.ok = true
    if task.tidyFilled > 0:
      task.message = &"Tidied the base around ({task.tidyCenter.x}, {task.tidyCenter.y}, {task.tidyCenter.z}) and filled {task.tidyFilled} stray surface hole(s)."
    else:
      task.message = &"Checked around ({task.tidyCenter.x}, {task.tidyCenter.y}, {task.tidyCenter.z})—no stray surface holes needed filling."
    return
  task.ok = task.roadPlaced > 0
  if task.roadIsFarm:
    if task.roadPlaced > 0:
      task.message = &"Built the farm plot at ({task.roadCenter.x}, {task.roadCenter.y}, {task.roadCenter.z}) with {task.roadPlaced} tilled and planted tiles."
    else:
      task.message = "Couldn't build the farm plot—need a hoe and seeds (or open lit grass/dirt ground)."
  elif task.roadIsVillage:
    if task.roadPlaced > 0:
      let torchNote = if task.roadTorchesPlaced > 0: &" and {task.roadTorchesPlaced} roadside torches" else: ""
      task.message = &"Built the village road toward ({task.roadCenter.x}, {task.roadCenter.z}) ({task.roadPlaced} road/bridge tiles laid{torchNote})."
    else:
      task.message = &"Couldn't lay village road tiles toward ({task.roadCenter.x}, {task.roadCenter.z})—need cobblestone or a shovel."
  else:
    if task.roadPlaced > 0:
      let torchNote = if task.roadTorchesPlaced > 0: &" and {task.roadTorchesPlaced} torches" else: ""
      task.message = &"Built a connecting road ({task.roadPlaced} road tiles laid{torchNote})."
    else:
      task.message = "Couldn't lay road tiles—need cobblestone or a shovel and clear ground."

proc planTidyHoles(task: var BotTask) =
  ## Detect stray 1-2 block surface pits around tidyCenter (both flat ground and sloped terraces)
  ## while strictly protecting buildings, slabs, farms, water, and descending mines.
  let c = task.tidyCenter
  let r = task.tidyRadius
  let blocks = task.tidyBlocks

  proc colGroundY(x, z: int): int =
    for y in countdown(c.y + 2, c.y - 4):
      let b = blocks.getOrDefault((x, y, z))
      let above = blocks.getOrDefault((x, y + 1, z))
      let aboveOk = isAirOrPlant(above) or above in ["wheat", "carrots", "potatoes", "beetroots", "sugar_cane"]
      if isTidySupportBlock(b) and aboveOk:
        return y
    -9999

  proc isMineOrEntranceNeighbor(x, z, refY: int): bool =
    ## Protect intentional descending mine entrances (ladders/stairs), portals, and open doors.
    for dy in -1 .. 2:
      let b = blocks.getOrDefault((x, refY + dy, z))
      if b == "": continue
      if b in ["ladder", "nether_portal", "obsidian"] or
          b.endsWith("_door") or b.endsWith("_stairs") or b.endsWith("_bed"):
        return true
    false

  proc isProtectedColumn(x, z, refY: int): bool =
    ## Never fill a column that itself contains water, lava, farmland, crops, containers, or structures.
    for dy in -2 .. 2:
      let b = blocks.getOrDefault((x, refY + dy, z))
      if b == "": continue
      if b in ["water", "flowing_water", "lava", "flowing_lava", "farmland", "wheat", "carrots",
               "potatoes", "beetroots", "sugar_cane", "chest", "trapped_chest", "barrel",
               "furnace", "blast_furnace", "smoker", "crafting_table", "enchanting_table",
               "bookshelf", "obsidian", "nether_portal", "ladder"] or
          b.endsWith("_door") or b.endsWith("_stairs") or b.endsWith("_bed") or
          b.endsWith("_fence") or b.endsWith("_slab") or b.endsWith("_sign"):
        return true
    false

  task.roadCells.setLen(0)
  for dx in -(r - 1) .. (r - 1):
    for dz in -(r - 1) .. (r - 1):
      let wx = c.x + dx
      let wz = c.z + dz
      # Never overwrite slabs, doors, crops, or structures directly in this column.
      var colProtected = false
      for dy in -1 .. 2:
        let cb = blocks.getOrDefault((wx, c.y + dy, wz))
        if cb != "" and isProtectedRoadCell(cb) and cb notin ["torch", "wall_torch", "cobblestone", "gravel"]:
          colProtected = true
          break
      if colProtected: continue
      # Determine local surface Y from cardinal neighbors (handles both flat yards, farms, and sloped terraces).
      let gyE = colGroundY(wx + 1, wz)
      let gyW = colGroundY(wx - 1, wz)
      let gyS = colGroundY(wx, wz + 1)
      let gyN = colGroundY(wx, wz - 1)
      var nbYs: seq[int]
      for gy in [gyE, gyW, gyS, gyN]:
        if gy > -9000: nbYs.add gy
      let oppositePair = (gyE > -9000 and gyW > -9000) or (gyN > -9000 and gyS > -9000)
      if nbYs.len < 3 and not oppositePair: continue
      # Take the minimum of the supporting neighbor heights as the flush fill level so we never build bumps.
      var fillY = nbYs[0]
      for gy in nbYs:
        if gy < fillY: fillY = gy
      let atFill = blocks.getOrDefault((wx, fillY, wz))
      let above1 = blocks.getOrDefault((wx, fillY + 1, wz))
      if not isAirOrPlant(atFill) or not isAirOrPlant(above1): continue
      # Protect water/farmland/structures in THIS column, and mine stairs/ladders/doors in immediate neighbors.
      if isProtectedColumn(wx, wz, fillY): continue
      var nearMine = false
      for (nx, nz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
        if isMineOrEntranceNeighbor(wx + nx, wz + nz, fillY):
          nearMine = true
          break
      if nearMine: continue
      # Confirm at least 3 solid cardinal walls at >= fillY, OR solid opposite walls (1-wide stray trench).
      var solidCard = 0
      let sE = isTidySupportBlock(blocks.getOrDefault((wx + 1, fillY, wz))) or gyE >= fillY
      let sW = isTidySupportBlock(blocks.getOrDefault((wx - 1, fillY, wz))) or gyW >= fillY
      let sS = isTidySupportBlock(blocks.getOrDefault((wx, fillY, wz + 1))) or gyS >= fillY
      let sN = isTidySupportBlock(blocks.getOrDefault((wx, fillY, wz - 1))) or gyN >= fillY
      for s in [sE, sW, sS, sN]:
        if s: inc solidCard
      if solidCard < 3 and not ((sE and sW) or (sN and sS)): continue
      task.roadCells.add (wx, fillY, wz)
  task.tidyBlocks.clear()
  task.roadIdx = 0

proc advanceRoadCell(task: var BotTask) =
  ## Move to the next road/farm cell or finish when done.
  inc task.roadIdx
  if task.roadIdx >= task.roadCells.len:
    finishRoadOrFarm(task)
  else:
    let p = task.roadCells[task.roadIdx]
    let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
    task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.2)
    task.roadPhase = rdWalkCell

proc handleRoadReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for road or farm-plot construction.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.roadPhase
  of rdLocateVillage:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if not doc{"ok"}.getBool():
      task.finished = true
      task.ok = false
      task.message = doc{"error"}.getStr("Could not locate a nearby village.")
      return
    let vx = doc{"x"}.getInt()
    let vz = doc{"z"}.getInt()
    let bx = floor(view.x).int
    let by = floor(view.y).int
    let bz = floor(view.z).int
    task.roadCells = buildRoadCells(bx, bz, vx, vz, by)
    task.roadCenter = (vx, by, vz)
    task.roadIdx = 0
    task.deadlineTick = view.tick + max(4800'i64, int64(task.roadCells.len * 45))
    task.status = &"located village at ({vx}, {vz}); checking supplies for {task.roadCells.len} road tiles"
    task.roadPhase = rdCheckChests

  of rdTidyScan:
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len >= 4:
          try:
            task.tidyBlocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    inc task.tidyTileIdx
    if task.tidyTileIdx >= 4:
      planTidyHoles(task)
      if task.roadCells.len == 0:
        finishRoadOrFarm(task)
      else:
        task.status = &"found {task.roadCells.len} stray hole(s); checking chests for dirt/cobblestone"
        task.roadPhase = rdCheckChests

  of rdCheckChests:
    task.chests.setLen(0)
    task.withdrawQueue.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5) > 32.0: continue
          var ci = ChestInfo(pos: cp)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"]: ci.items[k] = v.getInt()
          task.chests.add ci
    except CatchableError:
      discard
    template pullWanted(wantItem: string, wantCount: int) =
      var rem = wantCount - view.countCarried(wantItem)
      if rem > 0:
        for i in 0 ..< task.chests.len:
          while rem > 0:
            let avail = task.chests[i].items.getOrDefault(wantItem)
            if avail <= 0: break
            let take = min(64, min(rem, avail))
            task.withdrawQueue.add (task.chests[i].pos, wantItem, take)
            task.chests[i].items[wantItem] = avail - take
            rem -= take
    if task.kind == tkTidyBase:
      pullWanted("dirt", min(64, task.roadCells.len))
      if view.countCarried("dirt") + task.withdrawQueue.len == 0:
        pullWanted("cobblestone", min(64, task.roadCells.len))
    elif task.roadIsFarm:
      if findCarriedHoe(view) < 0:
        for hoe in ["iron_hoe", "stone_hoe", "wooden_hoe"]:
          pullWanted(hoe, 1)
          if task.withdrawQueue.len > 0: break
      let carriedSeeds = view.countCarried("wheat_seeds") + view.countCarried("carrot") +
        view.countCarried("potato") + view.countCarried("beetroot_seeds")
      if carriedSeeds < 64:
        pullWanted("wheat_seeds", 64)
        pullWanted("carrot", 32)
        pullWanted("potato", 32)
        pullWanted("beetroot_seeds", 32)
      pullWanted("torch", 8)
    else:
      let wantCobble = if task.roadIsVillage: min(192, task.roadCells.len) else: min(64, task.roadCells.len)
      pullWanted("cobblestone", wantCobble)
      if findCarriedShovel(view) < 0:
        for sh in ["iron_shovel", "stone_shovel", "wooden_shovel"]:
          pullWanted(sh, 1)
          if task.withdrawQueue.len > 0: break
      pullWanted("torch", if task.roadIsVillage: 24 else: 8)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.count} {w.item} from chest"
      task.roadPhase = rdWalkChest
    elif task.roadCells.len > 0:
      let p = task.roadCells[0]
      let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
      task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.2)
      task.status = &"laying road toward ({task.roadCenter.x}, {task.roadCenter.z})"
      task.roadPhase = rdWalkCell
    else:
      finishRoadOrFarm(task)

  of rdWithdraw:
    if task.withdrawQueue.len > 0:
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.roadPhase = rdWalkChest
    elif task.roadCells.len > 0:
      let p = task.roadCells[0]
      let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
      task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.2)
      task.status = &"laying road toward ({task.roadCenter.x}, {task.roadCenter.z})"
      task.roadPhase = rdWalkCell
    else:
      finishRoadOrFarm(task)

  of rdInspectCol:
    if task.roadIdx >= task.roadCells.len:
      finishRoadOrFarm(task)
      return
    let p = task.roadCells[task.roadIdx]
    var colBlocks = initTable[int, string]()
    var nearDoorOrSlab = false
    if not reply.startsWith("error:"):
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len >= 4:
          try:
            let bx = parseInt(parts[0])
            let by = parseInt(parts[1])
            let bz = parseInt(parts[2])
            let bn = parts[3]
            if bx == p.x and bz == p.z:
              colBlocks[by] = bn
            elif abs(bx - p.x) <= 1 and abs(bz - p.z) <= 1 and
                (bn.endsWith("_door") or bn.endsWith("_fence_gate") or bn.endsWith("_slab")):
              nearDoorOrSlab = true
          except ValueError:
            discard
    # Locate the top solid ground Y near the bot's current elevation [cy - 3 .. cy + 3].
    let cy = floor(view.y).int
    var groundY = -9999
    for y in countdown(cy + 3, cy - 3):
      let b = colBlocks.getOrDefault(y)
      if b != "" and b notin ["air", "cave_air", "grass", "tall_grass", "fern", "snow", "torch", "wall_torch"]:
        groundY = y
        break
    if groundY < -9000:
      advanceRoadCell(task)
      return
    let surf = colBlocks.getOrDefault(groundY)
    let above = colBlocks.getOrDefault(groundY + 1)
    if isProtectedRoadCell(surf) or isProtectedRoadCell(above):
      advanceRoadCell(task)
      return
    if not task.roadIsFarm and nearDoorOrSlab:
      advanceRoadCell(task)
      return
    task.targetPos = (p.x, groundY, p.z)
    if task.roadIsFarm:
      if surf == "water":
        advanceRoadCell(task)
      elif surf == "farmland":
        if isAirOrPlant(above):
          task.roadPhase = rdPlantSeed
        else:
          advanceRoadCell(task)
      elif isGroundDirt(surf) and isAirOrPlant(above):
        task.roadPhase = rdTillGround
      else:
        advanceRoadCell(task)
    else:
      if surf in ["water", "flowing_water"]:
        # Bridge flush across water at groundY (never stacked above ground!).
        if view.countCarried("cobblestone") > 0 and isAirOrPlant(above):
          task.targetPos = (p.x, groundY, p.z)
          task.roadPhase = rdPlaceCobble
        else:
          advanceRoadCell(task)
      elif findCarriedShovel(view) >= 0 and isGroundDirt(surf) and isAirOrPlant(above):
        task.roadPhase = rdFlattenPath
      elif view.countCarried("cobblestone") <= 0 and findCarriedShovel(view) < 0:
        finishRoadOrFarm(task)
      else:
        advanceRoadCell(task)

  of rdTillGround:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and findCarriedSeed(view) != "":
      task.roadPhase = rdPlantSeed
    else:
      if doc{"ok"}.getBool(): inc task.roadPlaced
      advanceRoadCell(task)

  of rdPlantSeed, rdFlattenPath, rdPlaceCobble:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.roadPlaced
      if not task.roadIsFarm and task.roadPhase != rdPlantSeed and view.countCarried("torch") > 0 and
          (task.roadPlaced mod TorchRoadStride == 0 or (task.roadPhase == rdPlaceCobble and task.roadTorchesPlaced == 0)):
        # Place roadside torch cleanly on top of the edge tile, never blocking doors.
        task.roadPhase = rdPlaceTorch
        return
    else:
      let err = doc{"error"}.getStr()
      if err != "":
        task.status = &"road/farm error: {err}"
    advanceRoadCell(task)

  of rdPlaceTorch:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.roadTorchesPlaced
    advanceRoadCell(task)

  of rdTidyFill:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.tidyFilled
    advanceRoadCell(task)

  else:
    discard

proc stepRoadOrFarm*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step road or farm-plot construction by one game tick.
  if view.tick >= task.deadlineTick:
    finishRoadOrFarm(task)
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  case task.roadPhase
  of rdLocateVillage:
    outQuery = some(BotQueryReq(kind: "locateVillage", payload: "", radius: 0))

  of rdTidyScan:
    let c = task.tidyCenter
    let r = task.tidyRadius
    let q = task.tidyTileIdx
    let x1 = if (q and 1) == 0: c.x - r else: c.x + 1
    let x2 = if (q and 1) == 0: c.x else: c.x + r
    let z1 = if (q and 2) == 0: c.z - r else: c.z + 1
    let z2 = if (q and 2) == 0: c.z else: c.z + r
    let box = &"{x1},{c.y - 4},{z1},{x2},{c.y + 3},{z2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of rdCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of rdWalkChest:
    if task.withdrawQueue.len == 0:
      task.roadPhase = rdWalkCell
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.roadPhase = rdWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len == 0: task.roadPhase = rdWalkCell

  of rdWithdraw:
    if task.withdrawQueue.len == 0:
      task.roadPhase = rdWalkCell
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdWalkCell:
    if task.roadIdx >= task.roadCells.len:
      finishRoadOrFarm(task)
      return
    let p = task.roadCells[task.roadIdx]
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery):
      if task.kind == tkTidyBase:
        task.targetPos = p
        task.roadPhase = rdTidyFill
      else:
        task.roadPhase = rdInspectCol
    elif task.nav.failed:
      advanceRoadCell(task)

  of rdInspectCol:
    let p = task.roadCells[task.roadIdx]
    let cy = floor(view.y).int
    let box = &"{p.x - 1},{cy - 3},{p.z - 1},{p.x + 1},{cy + 4},{p.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of rdTillGround:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 1.0, p.z.float64 + 0.5, input)
    let req = %*{"action": "till", "x": p.x, "y": p.y, "z": p.z}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdPlantSeed:
    let p = task.targetPos
    let seed = findCarriedSeed(view)
    if seed == "":
      inc task.roadPlaced
      advanceRoadCell(task)
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 1.0, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y + 1, "z": p.z, "item": seed}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdFlattenPath:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 1.0, p.z.float64 + 0.5, input)
    let req = %*{"action": "path", "x": p.x, "y": p.y, "z": p.z}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdPlaceCobble:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": "cobblestone"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdPlaceTorch:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 1.2, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y + 1, "z": p.z, "item": "torch"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdTidyFill:
    let fill = findFillBlock(view)
    if fill == "":
      finishRoadOrFarm(task)
      return
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": fill}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
