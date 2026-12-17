## Survival road-building and on-demand irrigated farm plot construction (#15).
## Uses real cobblestone or dirt_path (via shovel) for connecting roads and real
## site selection, center water irrigation, grass-seed gathering, dirt leveling,
## hoe tilling, seed planting, and perimeter torch lighting for 9x9 irrigated crop
## plots (80 tiles around 1 center water source), strictly preserving existing
## buildings, chests, roads, and planted crops.

import
  std/[algorithm, json, math, options, strformat, strutils, tables],
  ./[cavity_light, farm_bounds, farm_review, footings, nav, types, yard]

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

proc isAirOrPlant(name: string): bool =
  ## Return true for empty air or soft replaceable ground cover (including swamp vines).
  name in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "large_fern", "snow",
    "vine", "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "oxeye_daisy", "dead_bush"]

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

proc totalCarriedSeeds(view: ActorView): int =
  ## Count all carried plantable crop seeds/tubers.
  view.countCarried("wheat_seeds") + view.countCarried("carrot") +
    view.countCarried("potato") + view.countCarried("beetroot_seeds")

proc isFarmStructureBlock(name: string): bool =
  ## True when a block belongs to a building, road, container, or hazard that a farm must never overwrite.
  name in [
    "lava", "flowing_lava", "chest", "trapped_chest", "barrel", "crafting_table", "furnace",
    "blast_furnace", "smoker", "enchanting_table", "bookshelf", "obsidian", "nether_portal",
    "bed", "cobblestone", "mossy_cobblestone", "stone_bricks", "bricks", "dirt_path",
    "polished_andesite", "anvil", "stonecutter", "grindstone", "loom", "cartography_table",
    "smithing_table", "brewing_stand", "beacon", "hopper", "dispenser", "dropper"
  ] or name.endsWith("_planks") or name.endsWith("_log") or name.endsWith("_wood") or
    name.endsWith("_door") or name.endsWith("_slab") or name.endsWith("_fence") or
    name.endsWith("_fence_gate") or name.endsWith("_sign") or name.endsWith("_bed") or
    name.endsWith("_stairs") or name.endsWith("_trapdoor") or name.endsWith("_wall")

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

proc buildRoadCells*(x1, z1, x2, z2, yHint: int): seq[BlockPos] =
  ## Plan a clean 3-wide L-shaped connecting road from (x1, z1) to (x2, z2), bounded to MaxRoadLength steps.
  ## Uses snake-ordered cross-sections (-1, 0, +1) so the bot walks smoothly along the corridor without zig-zagging.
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
    if (steps and 1) == 0:
      addTile(result, cx, cz - 1)
      addTile(result, cx, cz)
      addTile(result, cx, cz + 1)
    else:
      addTile(result, cx, cz + 1)
      addTile(result, cx, cz)
      addTile(result, cx, cz - 1)
    cx += dx
    inc steps
  # Fill a clean 3x3 corner junction at the L-bend before turning along Z.
  for ox in -1 .. 1:
    for oz in -1 .. 1:
      addTile(result, cx + ox, cz + oz)
  while cz != z2 and steps < MaxRoadLength:
    if (steps and 1) == 0:
      addTile(result, cx - 1, cz)
      addTile(result, cx, cz)
      addTile(result, cx + 1, cz)
    else:
      addTile(result, cx + 1, cz)
      addTile(result, cx, cz)
      addTile(result, cx - 1, cz)
    cz += dz
    inc steps
  for ox in -1 .. 1:
    addTile(result, cx + ox, cz)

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

proc buildFarmCellsAndTorches(task: var BotTask, cx, farmY, cz: int) =
  ## Populate the 80 spiral farm tiles around (cx, farmY, cz) and the 8 outer-rim torch spots.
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
  task.roadCells.setLen(0)
  for o in offsets:
    task.roadCells.add (cx + o.dx, farmY + 1, cz + o.dz)
  task.farmTorchCells.setLen(0)
  for (rx, rz) in FarmRim:
    let wx = cx + rx
    let wz = cz + rz
    var groundY = -9999
    if task.farmSurveyBlocks.len > 0:
      for y in countdown(farmY + 1, farmY - 1):
        let b = task.farmSurveyBlocks.getOrDefault((wx, y, wz))
        let above = task.farmSurveyBlocks.getOrDefault((wx, y + 1, wz))
        if (isGroundDirt(b) or b in ["stone", "cobblestone", "sand", "gravel", "clay"]) and isAirOrPlant(above):
          groundY = y
          break
      if groundY > -9000:
        task.farmTorchCells.add (wx, groundY, wz)
    else:
      task.farmTorchCells.add (wx, farmY, wz)
  task.farmTorchIdx = 0

proc pickBestFarmSite(task: var BotTask) =
  ## Score the requested center first; if clear and open, keep it. Otherwise pick the closest
  ## clean open 9x9 spot with zero building/road collisions and maximum tillable ground.
  let req = task.roadCenter
  let blocks = task.farmSurveyBlocks

  proc colTopY(wx, wz, yHint: int): tuple[y: int, blk, above: string] =
    for y in countdown(yHint + 2, yHint - 3):
      let b = blocks.getOrDefault((wx, y, wz))
      if b != "" and not isAirOrPlant(b) and b notin ["torch", "wall_torch", "lily_pad", "vine", "oak_leaves", "spruce_leaves", "birch_leaves", "dark_oak_leaves", "acacia_leaves", "jungle_leaves"]:
        return (y, b, blocks.getOrDefault((wx, y + 1, wz)))
    (-9999, "", "")

  proc evalSite(cx, cz: int): tuple[score, usable, blocked, farmY: int, hasWater: bool] =
    var yCounts = initTable[int, int]()
    for dx in -4 .. 4:
      for dz in -4 .. 4:
        let top = colTopY(cx + dx, cz + dz, req.y - 1)
        if top.y > -9000 and (isGroundDirt(top.blk) or top.blk == "farmland"):
          yCounts[top.y] = yCounts.getOrDefault(top.y) + 1
    var bestY = req.y - 1
    var bestYCount = -1
    for y, cnt in yCounts:
      if cnt > bestYCount or (cnt == bestYCount and abs(y - (req.y - 1)) < abs(bestY - (req.y - 1))):
        bestY = y
        bestYCount = cnt
    var usable = 0
    var blocked = 0
    for dx in -4 .. 4:
      for dz in -4 .. 4:
        let wx = cx + dx
        let wz = cz + dz
        var colStruct = false
        for dy in -1 .. 2:
          let b = blocks.getOrDefault((wx, bestY + dy, wz))
          if b != "" and isFarmStructureBlock(b):
            colStruct = true
            break
        if colStruct:
          inc blocked
          continue
        if dx == 0 and dz == 0: continue
        let b0 = blocks.getOrDefault((wx, bestY, wz))
        let b1 = blocks.getOrDefault((wx, bestY + 1, wz))
        let bm1 = blocks.getOrDefault((wx, bestY - 1, wz))
        if (isGroundDirt(b0) or b0 == "farmland") and (isAirOrPlant(b1) or isFarmCropBlock(b1)):
          usable += 2
        elif isGroundDirt(b1) and (isAirOrPlant(blocks.getOrDefault((wx, bestY + 2, wz))) or isFarmCropBlock(blocks.getOrDefault((wx, bestY + 2, wz)))):
          usable += 1
        elif (isAirOrPlant(b0) or b0 in ["water", "flowing_water"]) and
            bm1 != "" and not isAirOrPlant(bm1) and bm1 notin ["water", "flowing_water", "lava", "flowing_lava"]:
          usable += 1
    let centerB = blocks.getOrDefault((cx, bestY, cz))
    let hasWater = centerB == "water"
    let centerPenalty = if isFarmStructureBlock(centerB): 200 else: 0
    let distPenalty = (abs(cx - req.x) + abs(cz - req.z)) * 3
    let score = usable * 8 - blocked * 80 - centerPenalty - distPenalty + (if hasWater: 25 else: 0)
    (score, usable, blocked, bestY, hasWater)

  let reqEval = evalSite(req.x, req.z)
  var bestX = req.x
  var bestZ = req.z
  var bestEval = reqEval
  # Keep exact requested center when it is already clean and has plenty of tillable ground.
  let existing = blocks.markedPlot(req)
  if existing.isSome:
    let c = existing.get()
    task.farmBed = existing
    bestX = c.x
    bestZ = c.z
    bestEval.farmY = c.y - 1
    bestEval.hasWater = blocks.getOrDefault((c.x,c.y-1,c.z)) == "water"
  elif reqEval.blocked > 0 or reqEval.usable < 96:
    const offsets = [-10, -8, -6, -4, -2, 0, 2, 4, 6, 8, 10]
    for ox in offsets:
      for oz in offsets:
        let ev = evalSite(req.x + ox, req.z + oz)
        if ev.score > bestEval.score:
          bestEval = ev
          bestX = req.x + ox
          bestZ = req.z + oz
  task.roadCenter = (bestX, bestEval.farmY + 1, bestZ)
  task.farmWaterPlaced = bestEval.hasWater
  if bestEval.hasWater:
    task.farmWaterDone = true
  buildFarmCellsAndTorches(task, bestX, bestEval.farmY, bestZ)
  task.farmSurveyBlocks.clear()

proc startBuildFarm*(task: var BotTask, view: ActorView, cx, cy, cz: int, recipient = "") =
  ## Start building a 9x9 irrigated, lit survival farm plot (up to 80 hydrated tiles around
  ## a real center water source, auto-surveying an open site, filling a bucket, gathering wild
  ## grass seeds when short, leveling minor dips, and placing perimeter torches).
  task = BotTask(
    kind: tkBuildRoad,
    status: &"surveying open 9x9 farm site near {cx}, {cy}, {cz}",
    startedTick: view.tick,
    deadlineTick: view.tick + 9600,
    roadPhase: rdFarmSurvey,
    roadIsFarm: true,
    roadIdx: 0,
    roadPlaced: 0,
    roadTorchesPlaced: 0,
    roadCenter: (cx, cy, cz),
    farmSurveyQuadrant: 0,
    replyRecipient: recipient
  )
  buildFarmCellsAndTorches(task, cx, cy - 1, cz)

proc finishRoadOrFarm(task: var BotTask)

proc enterNextFarmStage(task: var BotTask, view: ActorView) =
  ## Advance farm preparation through bucket-filling, grass-seed gathering, center water placement,
  ## and finally the 80-tile 9x9 planting spiral.
  let c = task.roadCenter
  let farmY = c.y - 1
  if not task.farmWaterPlaced and not task.farmWaterDone:
    if view.countCarried("water_bucket") > 0:
      task.farmCenterDigTicks = 0
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.status = &"installing center water source at ({c.x}, {farmY}, {c.z})"
      task.roadPhase = rdWalkCenter
      return
    elif view.countCarried("bucket") > 0:
      task.status = "finding water to fill bucket for farm irrigation"
      task.roadPhase = rdFindWater
      return
    else:
      task.farmWaterDone = true

  # Light the 9x9 perimeter FIRST so seeds can be planted even at night (Minecraft requires light >= 8).
  if view.countCarried("torch") > 0 and task.farmTorchIdx < task.farmTorchCells.len:
    let tp = task.farmTorchCells[task.farmTorchIdx]
    task.nav = initNav(tp.x.float64 + 0.5, (tp.y + 1).float64, tp.z.float64 + 0.5, 3.2)
    task.status = "lighting 9x9 farm perimeter with torches"
    task.roadPhase = rdFarmTorchWalk
    return

  # Only pause before tilling to gather wild grass seeds if we have almost no seeds on hand (< 8).
  if totalCarriedSeeds(view) < 8 and not task.farmGrassDone:
    task.status = "gathering wheat seeds from nearby wild grass"
    task.roadPhase = rdScanGrass
    return

  if task.roadIdx < task.roadCells.len:
    let p = task.roadCells[task.roadIdx]
    task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.2)
    task.status = &"tilling and planting 9x9 farm at ({c.x}, {c.y}, {c.z})"
    task.roadPhase = rdWalkCell
  else:
    finishRoadOrFarm(task)

proc finishRoadOrFarm(task: var BotTask) =
  ## Finish road, village road, base-tidying, or farm-plot construction with an honest summary.
  task.finished = true
  if task.kind == tkTidyBase:
    task.reportSurvey()
    return
  if task.roadIsFarm:
    task.finished = false
    task.roadPhase = rdReviewFarm
    task.status = "checking the crop bed and irrigation"
    return
  task.ok = task.roadPlaced > 0
  if task.roadIsVillage:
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

proc advanceRoadCell(task: var BotTask, view: ActorView) =
  ## Move to the next road/farm cell or finish when done; gather wild grass seeds mid-farm if we run dry.
  inc task.roadIdx
  if task.roadIdx >= task.roadCells.len:
    finishRoadOrFarm(task)
  elif task.roadIsFarm and totalCarriedSeeds(view) == 0 and not task.farmGrassDone:
    task.status = "gathering more wheat seeds from nearby wild grass"
    task.roadPhase = rdScanGrass
  else:
    let p = task.roadCells[task.roadIdx]
    let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
    task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.2)
    task.roadPhase = rdWalkCell

proc advanceFarmTorch(task: var BotTask, view: ActorView) =
  ## Move to the next perimeter farm torch slot, then proceed into seed-gathering / 9x9 tilling.
  inc task.farmTorchIdx
  if task.farmTorchIdx >= task.farmTorchCells.len or view.countCarried("torch") <= 0:
    enterNextFarmStage(task, view)
  else:
    let tp = task.farmTorchCells[task.farmTorchIdx]
    task.nav = initNav(tp.x.float64 + 0.5, (tp.y + 1).float64, tp.z.float64 + 0.5, 3.2)
    task.roadPhase = rdFarmTorchWalk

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

  of rdReviewFarm:
    task.reviewFarm(kind,reply)
  of rdFarmSurvey:
    if kind != "region" or reply.startsWith("error:"):
      task.finished = true
      task.ok = false
      task.message = "Could not inspect the farm site."
      return
    if reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len >= 4:
          try:
            task.farmSurveyBlocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    inc task.farmSurveyQuadrant
    if task.farmSurveyQuadrant >= 4:
      pickBestFarmSite(task)
      task.status = &"checking supplies for 9x9 farm at ({task.roadCenter.x}, {task.roadCenter.y}, {task.roadCenter.z})"
      if task.farmBed.isSome and task.farmWaterPlaced and findCarriedHoe(view) >= 0 and
          totalCarriedSeeds(view) >= 80 and task.farmTorchCells.len == 0:
        enterNextFarmStage(task, view)
      else:
        task.roadPhase = rdCheckChests

  of rdTidyScan, rdYardSigns, rdYardLabel:
    if task.yardReady(kind, reply):
      if task.buildingKind == "foundations": task.planFootings()
      else:
        task.planCavityLights()
        planTidyHoles(task)
      if task.nextCavity(view): return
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
      if task.buildingKind == "foundations":
        var need: CountTable[string]
        for item in task.siteBlocks.values: need.inc item
        for item, n in need: pullWanted(item, n)
      else: pullWanted("dirt", min(64, task.roadCells.len))
      if task.buildingKind != "foundations" and view.countCarried("dirt") + task.withdrawQueue.len == 0:
        pullWanted("cobblestone", min(64, task.roadCells.len))
    elif task.roadIsFarm:
      if findCarriedHoe(view) < 0:
        for hoe in ["netherite_hoe", "diamond_hoe", "iron_hoe", "stone_hoe", "wooden_hoe"]:
          pullWanted(hoe, 1)
          if task.withdrawQueue.len > 0: break
      if not task.farmWaterPlaced and view.countCarried("water_bucket") == 0:
        let beforeW = task.withdrawQueue.len
        pullWanted("water_bucket", 1)
        if task.withdrawQueue.len == beforeW and view.countCarried("bucket") == 0:
          pullWanted("bucket", 1)
      let carriedSeeds = totalCarriedSeeds(view)
      if carriedSeeds < 80:
        pullWanted("wheat_seeds", 80)
        pullWanted("carrot", 32)
        pullWanted("potato", 32)
        pullWanted("beetroot_seeds", 32)
      pullWanted("dirt", 32)
      pullWanted("torch", 12)
    else:
      let wantCobble = if task.roadIsVillage: min(192, task.roadCells.len) else: min(64, task.roadCells.len)
      pullWanted("cobblestone", wantCobble)
      pullWanted("dirt", min(32, task.roadCells.len))
      if findCarriedShovel(view) < 0:
        let beforeSh = task.withdrawQueue.len
        for sh in ["netherite_shovel", "diamond_shovel", "iron_shovel", "stone_shovel", "wooden_shovel"]:
          pullWanted(sh, 1)
          if task.withdrawQueue.len > beforeSh: break
      pullWanted("torch", if task.roadIsVillage: 24 else: 8)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.count} {w.item} from chest"
      task.roadPhase = rdWalkChest
    elif task.roadIsFarm:
      enterNextFarmStage(task, view)
    elif task.roadCells.len > 0:
      let p = task.roadCells[0]
      let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
      task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.2)
      task.status = if task.kind == tkTidyBase: "backfilling supported yard holes" else: &"laying road toward ({task.roadCenter.x}, {task.roadCenter.z})"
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
    elif task.roadIsFarm:
      enterNextFarmStage(task, view)
    elif task.roadCells.len > 0:
      let p = task.roadCells[0]
      let navY = if task.kind == tkBuildRoad and not task.roadIsFarm: -999.0 else: p.y.float64
      task.nav = initNav(p.x.float64 + 0.5, navY, p.z.float64 + 0.5, 3.2)
      task.status = if task.kind == tkTidyBase: "backfilling supported yard holes" else: &"laying road toward ({task.roadCenter.x}, {task.roadCenter.z})"
      task.roadPhase = rdWalkCell
    else:
      finishRoadOrFarm(task)

  of rdFindWater:
    var bestDist = 1e18
    var found = false
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for row in doc["rows"]:
          let wx = row{"x"}.getInt()
          let wy = row{"y"}.getInt()
          let wz = row{"z"}.getInt()
          let d = dist3(view.x, view.y, view.z, wx.float64 + 0.5, wy.float64 + 0.5, wz.float64 + 0.5)
          if d < bestDist:
            bestDist = d
            task.farmWaterSource = (wx, wy, wz)
            found = true
    except CatchableError:
      discard
    if found:
      let wp = task.farmWaterSource
      task.nav = initNav(wp.x.float64 + 0.5, (wp.y + 1).float64, wp.z.float64 + 0.5, 3.4)
      task.status = &"walking to water at ({wp.x}, {wp.y}, {wp.z}) to fill bucket"
      task.roadPhase = rdWalkWater
    else:
      task.farmWaterDone = true
      enterNextFarmStage(task, view)

  of rdScoopWater:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      # Inventory snapshot updates on the next tick, so jump directly to installing the center water source
      # instead of checking stale view.countCarried("water_bucket") inside this same reply tick.
      let c = task.roadCenter
      let farmY = c.y - 1
      task.farmCenterDigTicks = 0
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.status = &"installing center water source at ({c.x}, {farmY}, {c.z})"
      task.roadPhase = rdWalkCenter
    else:
      task.farmWaterDone = true
      enterNextFarmStage(task, view)

  of rdScanGrass:
    task.farmGrassCandidates.setLen(0)
    task.farmGrassIdx = 0
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        var pts: seq[tuple[d: float64, pos: BlockPos]]
        for row in doc["rows"]:
          let gx = row{"x"}.getInt()
          let gy = row{"y"}.getInt()
          let gz = row{"z"}.getInt()
          let d = dist3(view.x, view.y, view.z, gx.float64 + 0.5, gy.float64, gz.float64 + 0.5)
          pts.add (d, (gx, gy, gz))
        pts.sort(proc(a, b: tuple[d: float64, pos: BlockPos]): int = cmp(a.d, b.d))
        for i in 0 ..< min(pts.len, 40):
          task.farmGrassCandidates.add pts[i].pos
    except CatchableError:
      discard
    if task.farmGrassCandidates.len > 0:
      let g = task.farmGrassCandidates[0]
      task.nav = initNav(g.x.float64 + 0.5, g.y.float64, g.z.float64 + 0.5, 2.8)
      task.pickupTicks = 0
      task.roadPhase = rdWalkGrass
    else:
      task.farmGrassDone = true
      enterNextFarmStage(task, view)

  of rdBedSupport:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.roadPhase = rdDigCenter
    else:
      task.finished = true
      task.ok = false
      task.message = &"Could not line the irrigation basin at {task.roadCenter}."

  of rdDigCenter:
    task.roadPhase = if kind == "region": task.basinPhase(reply, view.countCarried("dirt") > 0) else: rdReviewFarm
    if task.roadPhase == rdReviewFarm:
      task.finished = true
      task.ok = false
      if kind != "region": task.message = &"Missing irrigation survey at {task.roadCenter} ({kind})."

  of rdPourWater:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.farmWaterPlaced = true
      task.farmWaterDone = true
      enterNextFarmStage(task, view)
    else:
      task.finished = true
      task.ok = false
      task.message = &"Could not place water at {task.roadCenter}."

  of rdHarvestTerrace:
    # Vanilla refuses immature crops. In that case leave both plant and soil.
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if kind == "interact" and doc{"ok"}.getBool() and doc{"harvested"}.getInt() == 1:
      task.pickupTicks = 0
      task.roadPhase = rdCollectTerrace
    else:
      advanceRoadCell(task,view)

  of rdInspectCol:
    if task.roadIdx >= task.roadCells.len:
      finishRoadOrFarm(task)
      return
    let p = task.roadCells[task.roadIdx]
    var colBlocks = initTable[int, string]()
    var nearDoor = false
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
                (bn.endsWith("_door") or bn.endsWith("_fence_gate")):
              nearDoor = true
          except ValueError:
            discard
    # Locate the top solid ground Y near the farm plane (or bot elevation for roads).
    let cy = if task.roadIsFarm: task.roadCenter.y - 1 else: floor(view.y).int
    var groundY = -9999
    for y in countdown(cy + 3, cy - 3):
      let b = colBlocks.getOrDefault(y)
      if b != "" and not isAirOrPlant(b) and not (task.roadIsFarm and isFarmCropBlock(b)) and
          b notin ["torch", "wall_torch", "lily_pad", "vine"] and
          not b.endsWith("_leaves"):
        groundY = y
        break
    if groundY < -9000:
      advanceRoadCell(task, view)
      return
    let surf = colBlocks.getOrDefault(groundY)
    let above = colBlocks.getOrDefault(groundY + 1)
    if task.roadIsFarm:
      let farmY = task.roadCenter.y - 1
      # Do not uncover a void or convert a covered shaft into cultivated soil.
      if task.farmBed.isSome:
        var support: Table[BlockPos,string]
        for y in farmY-2..farmY-1:
          support[(p.x,y,p.z)] = colBlocks.getOrDefault(y)
        if not support.farmSupport((p.x,farmY+1,p.z)):
          advanceRoadCell(task,view)
          return
      if isFarmStructureBlock(surf) or isFarmStructureBlock(above):
        advanceRoadCell(task, view)
        return
      if groundY == farmY and surf == "farmland":
        if isFarmCropBlock(above):
          inc task.farmAlreadyPlanted
          advanceRoadCell(task, view)
        elif isAirOrPlant(above) and findCarriedSeed(view) != "":
          task.targetPos = (p.x, groundY, p.z)
          task.roadPhase = rdPlantSeed
        else:
          advanceRoadCell(task, view)
      elif groundY == farmY and isGroundDirt(surf) and isAirOrPlant(above):
        task.targetPos = (p.x, groundY, p.z)
        task.roadPhase = rdTillGround
      elif task.farmBed.isSome and task.farmWaterPlaced and groundY == farmY+1 and
          surf == "farmland" and isGroundDirt(colBlocks.getOrDefault(farmY)) and
          above in ["","air","wheat"] and view.countCarried("wheat_seeds") > 0 and
          findCarriedHoe(view) >= 0:
        task.targetPos = (p.x,groundY,p.z)
        task.chopTicks = 0
        task.mineAttempted = false
        task.roadPhase = if above == "wheat": rdHarvestTerrace else: rdShaveDirt
      elif groundY == farmY + 1 and isGroundDirt(surf) and isAirOrPlant(above) and
          isGroundDirt(colBlocks.getOrDefault(farmY)):
        # Flatten 1-block dirt/grass mounds down to farmY so the entire 9x9 farm is one clean uniform level!
        task.targetPos = (p.x, groundY, p.z)
        task.chopTicks = 0
        task.mineAttempted = false
        task.roadPhase = rdShaveDirt
      elif (colBlocks.getOrDefault(farmY) in ["", "air", "cave_air", "water", "flowing_water"] or
            isAirOrPlant(colBlocks.getOrDefault(farmY))) and
          colBlocks.getOrDefault(farmY - 1) notin ["", "air", "cave_air", "water", "flowing_water", "lava", "flowing_lava"] and
          isAirOrPlant(colBlocks.getOrDefault(farmY + 1)) and
          view.countCarried("dirt") > 0:
        # Level minor 1-block dips or shallow swamp puddles inside the 9x9 farm with carried dirt.
        task.targetPos = (p.x, farmY, p.z)
        task.roadPhase = rdPlaceDirt
      else:
        advanceRoadCell(task, view)
    else:
      if isProtectedRoadCell(surf) or isProtectedRoadCell(above):
        advanceRoadCell(task, view)
        return
      if nearDoor:
        advanceRoadCell(task, view)
        return
      task.targetPos = (p.x, groundY, p.z)
      if surf in ["water", "flowing_water"]:
        # Bridge flush across water at groundY (never stacked above ground!).
        if view.countCarried("cobblestone") > 0 and isAirOrPlant(above):
          task.targetPos = (p.x, groundY, p.z)
          task.roadPhase = rdPlaceCobble
        else:
          advanceRoadCell(task, view)
      elif groundY == cy - 2 and isAirOrPlant(above) and isAirOrPlant(colBlocks.getOrDefault(groundY + 2)) and
          view.countCarried("dirt") > 0:
        # Level minor 1-block potholes along the 3-wide road flush with grade, then flatten to dirt_path.
        task.targetPos = (p.x, groundY + 1, p.z)
        task.roadPhase = rdPlaceDirt
      elif findCarriedShovel(view) >= 0 and isGroundDirt(surf) and isAirOrPlant(above):
        task.roadPhase = rdFlattenPath
      elif view.countCarried("cobblestone") <= 0 and findCarriedShovel(view) < 0:
        finishRoadOrFarm(task)
      else:
        advanceRoadCell(task, view)

  of rdPlaceDirt:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      if task.roadIsFarm:
        task.roadPhase = rdTillGround
      elif findCarriedShovel(view) >= 0:
        task.roadPhase = rdFlattenPath
      else:
        inc task.roadPlaced
        advanceRoadCell(task, view)
    else:
      advanceRoadCell(task, view)

  of rdTillGround:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool() and findCarriedSeed(view) != "":
      task.roadPhase = rdPlantSeed
    else:
      if doc{"ok"}.getBool(): inc task.roadPlaced
      advanceRoadCell(task, view)

  of rdPlantSeed, rdFlattenPath, rdPlaceCobble:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.roadPlaced
      let onEdgeLane = (task.roadIdx mod 3) == 2
      if not task.roadIsFarm and task.roadPhase != rdPlantSeed and onEdgeLane and view.countCarried("torch") > 0 and
          (task.roadPlaced mod TorchRoadStride == 0 or (task.roadPhase == rdPlaceCobble and task.roadTorchesPlaced == 0)):
        # Place roadside torch cleanly on top of the outer edge curb, never blocking the center walking lane or doors.
        task.roadPhase = rdPlaceTorch
        return
    else:
      let err = doc{"error"}.getStr()
      if err != "":
        task.status = &"road/farm error: {err}"
    advanceRoadCell(task, view)

  of rdPlaceTorch:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.roadTorchesPlaced
    advanceRoadCell(task, view)

  of rdFarmTorchPlace:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.roadTorchesPlaced
    advanceFarmTorch(task, view)

  of rdCavityCheck, rdCavityPlace, rdCavityVerify:
    task.cavityReply(view,reply)
  of rdTidySupport:
    if supportedFill(task.targetPos, reply, if task.buildingKind == "foundations": 3 else: 1):
      task.roadPhase = rdTidyFill
    else:
      advanceRoadCell(task, view)
  of rdTidyFill:
    task.roadPhase = rdTidyVerify
  of rdTidyVerify:
    let doc = parseJson(reply)
    if doc{"ok"}.getBool() and doc{"block"}.getStr() == task.targetItem:
      inc task.tidyFilled
    advanceRoadCell(task, view)

  else:
    discard

proc occupiedCrop(view: ActorView, p: BlockPos): bool =
  ## Leave an active player's planting or footing alone.
  for player in view.players:
    if abs(player.x-p.x.float64-0.5) < 1.4 and abs(player.z-p.z.float64-0.5) < 1.4 and
        abs(player.y-p.y.float64-1) < 2.1: return true

proc aligned(view: ActorView, input: ActorInput, pos: BlockPos): bool =
  ## The ray belongs to the previous actor tick. Never swing through a turn.
  view.hasLook and view.look == pos and abs(input.pitch-view.pitch) < 0.1 and
    abs(input.yaw-view.yaw) < 0.1

proc stepRoadOrFarm*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Step road or farm-plot construction by one game tick.
  if view.tick >= task.deadlineTick:
    if task.roadIsFarm:
      task.finished = true
      task.ok = false
      task.message = "Farm deadline reached before the full bed and water could be verified."
      return
    finishRoadOrFarm(task)
    return
  if task.waitingQueryId != 0: return
  if view.headInWater:
    input.jump = true

  if task.roadIsFarm and task.roadPhase in {rdHarvestTerrace,rdShaveDirt,rdTillGround,
      rdPlantSeed,rdPlaceDirt,rdCutBasin,rdPourWater,rdBedSupport}:
    let p = if task.roadPhase in {rdCutBasin,rdPourWater,rdBedSupport}: task.roadCenter else: task.targetPos
    if view.occupiedCrop(p):
      task.finished = true
      task.ok = false
      task.message = &"Someone is working at {p}. I left the cell alone."
      return

  case task.roadPhase
  of rdLocateVillage:
    outQuery = some(BotQueryReq(kind: "locateVillage", payload: "", radius: 0))

  of rdReviewFarm: outQuery = some(task.farmReviewQuery())
  of rdFarmSurvey:
    let c = task.roadCenter
    let q = task.farmSurveyQuadrant
    let r = 15
    let x1 = if (q and 1) == 0: c.x - r else: c.x + 1
    let x2 = if (q and 1) == 0: c.x else: c.x + r
    let z1 = if (q and 2) == 0: c.z - r else: c.z + 1
    let z2 = if (q and 2) == 0: c.z else: c.z + r
    let box = &"{x1},{c.y - 4},{z1},{x2},{c.y + 2},{z2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of rdYardSigns, rdYardLabel:
    outQuery = some(task.signQuery())
  of rdTidyScan:
    outQuery = some(task.yardScan())

  of rdCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of rdWalkChest:
    if task.withdrawQueue.len == 0:
      if task.roadIsFarm: enterNextFarmStage(task, view)
      else: task.roadPhase = rdWalkCell
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.roadPhase = rdWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len == 0:
        if task.roadIsFarm: enterNextFarmStage(task, view)
        else: task.roadPhase = rdWalkCell

  of rdWithdraw:
    if task.withdrawQueue.len == 0:
      if task.roadIsFarm: enterNextFarmStage(task, view)
      else: task.roadPhase = rdWalkCell
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": w.count}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdFindWater:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "water", radius: 28))

  of rdWalkWater:
    let wp = task.farmWaterSource
    let d = dist3(view.x, view.y + EyeHeight, view.z, wp.x.float64 + 0.5, wp.y.float64 + 0.5, wp.z.float64 + 0.5)
    if d <= 4.2 or stepNav(view, task.nav, input, outQuery):
      task.roadPhase = rdScoopWater
    elif task.nav.failed:
      task.farmWaterDone = true
      enterNextFarmStage(task, view)

  of rdScoopWater:
    let wp = task.farmWaterSource
    aimAt(view, wp.x.float64 + 0.5, wp.y.float64 + 0.5, wp.z.float64 + 0.5, input)
    let req = %*{"mode": "scoop", "x": wp.x, "y": wp.y, "z": wp.z}
    outQuery = some(BotQueryReq(kind: "useWaterBucket", payload: $req, radius: 0))

  of rdScanGrass:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "grass", radius: 28))

  of rdWalkGrass:
    inc task.farmGrassTicks
    if totalCarriedSeeds(view) >= 64 or task.farmGrassTicks >= 360 or task.farmGrassIdx >= task.farmGrassCandidates.len:
      task.farmGrassDone = true
      enterNextFarmStage(task, view)
      return
    # Scoop up any nearby dropped wheat_seeds right away.
    var seedDrop: Option[DropInfo]
    var bestSD = 4.5
    for dr in view.drops:
      if dr.item == "wheat_seeds":
        let dd = dist3(view.x, view.y, view.z, dr.x, dr.y, dr.z)
        if dd < bestSD:
          bestSD = dd
          seedDrop = some(dr)
    if seedDrop.isSome:
      let sd = seedDrop.get()
      let dx = sd.x - view.x
      let dz = sd.z - view.z
      input.yaw = radToDeg(arctan2(-dx, dz)).float32
      input.forward = 1.0'f32
      input.sprint = bestSD > 1.5
      return
    let g = task.farmGrassCandidates[task.farmGrassIdx]
    let d = dist3(view.x, view.y + EyeHeight, view.z, g.x.float64 + 0.5, g.y.float64 + 0.35, g.z.float64 + 0.5)
    if d <= 3.6 or stepNav(view, task.nav, input, outQuery):
      task.pickupTicks = 0
      task.roadPhase = rdBreakGrass
    elif task.nav.failed:
      inc task.farmGrassIdx
      if task.farmGrassIdx < task.farmGrassCandidates.len:
        let ng = task.farmGrassCandidates[task.farmGrassIdx]
        task.nav = initNav(ng.x.float64 + 0.5, ng.y.float64, ng.z.float64 + 0.5, 2.8)

  of rdBreakGrass:
    inc task.farmGrassTicks
    inc task.pickupTicks
    if task.farmGrassIdx >= task.farmGrassCandidates.len:
      task.farmGrassDone = true
      enterNextFarmStage(task, view)
      return
    let g = task.farmGrassCandidates[task.farmGrassIdx]
    aimAt(view, g.x.float64 + 0.5, g.y.float64 + 0.35, g.z.float64 + 0.5, input)
    if task.pickupTicks <= 5:
      input.mine = view.aligned(input,g) and view.lookBlock == "grass"
    else:
      inc task.farmGrassIdx
      if totalCarriedSeeds(view) >= 64 or task.farmGrassTicks >= 360 or task.farmGrassIdx >= task.farmGrassCandidates.len:
        task.farmGrassDone = true
        enterNextFarmStage(task, view)
      else:
        let ng = task.farmGrassCandidates[task.farmGrassIdx]
        task.nav = initNav(ng.x.float64 + 0.5, ng.y.float64, ng.z.float64 + 0.5, 2.8)
        task.roadPhase = rdWalkGrass

  of rdWalkCenter:
    let c = task.roadCenter
    let farmY = c.y - 1
    let d = dist2(view.x, view.z, c.x.float64 + 0.5, c.z.float64 + 0.5)
    if d <= 3.2 and d >= 1.1:
      task.roadPhase = rdDigCenter
    elif d < 1.1:
      # Step slightly off the center tile so we don't fall into the water hole we're digging.
      aimAt(view, c.x.float64 + 0.5, farmY.float64 + 0.5, c.z.float64 + 0.5, input)
      input.forward = -0.8'f32
    elif stepNav(view, task.nav, input, outQuery):
      task.roadPhase = rdDigCenter
    elif task.nav.failed:
      task.farmWaterDone = true
      enterNextFarmStage(task, view)

  of rdBedSupport:
    let c = task.roadCenter
    let req = %*{"action":"placeBlock","x":c.x,"y":c.y-2,"z":c.z,"item":"dirt"}
    outQuery = some(BotQueryReq(kind:"interact",payload: $req))

  of rdDigCenter:
    let c = task.roadCenter
    outQuery = some(BotQueryReq(kind:"region",payload: &"{c.x-1},{c.y-3},{c.z-1},{c.x+1},{c.y},{c.z+1}"))

  of rdCutBasin:
    let c = task.roadCenter
    let farmY = task.targetPos.y
    let d = dist2(view.x, view.z, c.x.float64 + 0.5, c.z.float64 + 0.5)
    if d < 1.05:
      aimAt(view, c.x.float64 + 0.5, farmY.float64 + 0.5, c.z.float64 + 0.5, input)
      input.forward = -0.8'f32
      return
    let sh = findCarriedShovel(view)
    if sh >= 9:
      input.swapFrom = sh.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    elif sh >= 0 and view.selectedSlot != sh:
      input.selectSlot = sh.int8
    # From three blocks back the center ray hits the lip of the preceding tile.
    aimAt(view, c.x.float64 + 0.5, farmY.float64 + 0.98, c.z.float64 + 0.5, input)
    inc task.farmCenterDigTicks
    if task.farmCenterDigTicks > 100:
      task.finished = true
      task.ok = false
      task.message = &"Couldn't reach the irrigation tile at {c}."
    elif view.aligned(input,task.targetPos) and view.lookBlock in ["grass_block","dirt"]:
      input.mine = true
    elif task.farmCenterDigTicks mod 5 == 0:
      task.roadPhase = rdDigCenter

  of rdPourWater:
    let c = task.roadCenter
    let farmY = c.y - 1
    aimAt(view, c.x.float64 + 0.5, farmY.float64 + 0.5, c.z.float64 + 0.5, input)
    let req = %*{"mode": "place", "x": c.x, "y": farmY, "z": c.z}
    outQuery = some(BotQueryReq(kind: "useWaterBucket", payload: $req, radius: 0))

  of rdWalkCell:
    if task.roadIdx >= task.roadCells.len:
      advanceRoadCell(task, view)
      return
    let p = task.roadCells[task.roadIdx]
    let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
    if d <= 3.5 or stepNav(view, task.nav, input, outQuery):
      if task.kind == tkTidyBase:
        task.targetPos = p
        task.roadPhase = rdTidySupport
      else:
        task.roadPhase = rdInspectCol
    elif task.nav.failed:
      advanceRoadCell(task, view)
    # Avoid needless jumping on farmland while tending/planting so we never trample tilled tiles.
    if task.roadIsFarm and view.onGround and (not view.blocked) and (not view.inWater):
      input.jump = false

  of rdInspectCol:
    let p = task.roadCells[task.roadIdx]
    let cy = if task.roadIsFarm: task.roadCenter.y - 1 else: floor(view.y).int
    let box = &"{p.x - 1},{cy - 3},{p.z - 1},{p.x + 1},{cy + 4},{p.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of rdHarvestTerrace:
    let p = task.targetPos
    let req = %*{"action":"harvest","x":p.x,"y":p.y+1,"z":p.z}
    outQuery = some(BotQueryReq(kind:"interact",payload: $req))
  of rdCollectTerrace:
    let p = task.targetPos
    inc task.pickupTicks
    if task.pickupTicks == 1:
      task.nav = initNav(p.x.float64+0.5,p.y.float64+1,p.z.float64+0.5,0.83)
    if task.pickupTicks < 45:
      for d in view.drops:
        if d.item in ["wheat","wheat_seeds"] and
            dist3(p.x.float64+0.5,p.y.float64+1,p.z.float64+0.5,d.x,d.y,d.z) < 1.6:
          discard stepNav(view, task.nav, input, outQuery)
          return
    if task.pickupTicks >= 6: task.roadPhase = rdInspectCol
  of rdShaveDirt:
    let p = task.targetPos
    let sh = findCarriedShovel(view)
    if sh >= 9:
      input.swapFrom = sh.int8
      input.swapTo = 0'i8
      input.selectSlot = 0'i8
      return
    elif sh >= 0 and view.selectedSlot != sh:
      input.selectSlot = sh.int8
    let terrace = task.farmBed.isSome and task.farmWaterPlaced and view.lookBlock == "farmland"
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.92, p.z.float64 + 0.5, input)
    input.mine = view.aligned(input,p) and (isGroundDirt(view.lookBlock) or terrace)
    inc task.chopTicks
    if input.mine: task.mineAttempted = true
    # The ray can land on a neighboring tile rather than the bottom of the cut.
    # Reinspect the actual column before tilling.
    if task.mineAttempted and not input.mine:
      task.roadPhase = rdInspectCol
    elif task.chopTicks >= 32: advanceRoadCell(task, view)

  of rdPlaceDirt:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": "dirt"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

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
      advanceRoadCell(task, view)
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 1.0, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y + 1, "z": p.z, "item": seed}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rdFarmTorchWalk:
    if task.farmTorchIdx >= task.farmTorchCells.len or view.countCarried("torch") <= 0:
      enterNextFarmStage(task, view)
      return
    let tp = task.farmTorchCells[task.farmTorchIdx]
    let d = dist2(view.x, view.z, tp.x.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.6 or stepNav(view, task.nav, input, outQuery):
      task.roadPhase = rdFarmTorchPlace
    elif task.nav.failed:
      advanceFarmTorch(task, view)

  of rdFarmTorchPlace:
    if task.farmTorchIdx >= task.farmTorchCells.len or view.countCarried("torch") <= 0:
      enterNextFarmStage(task, view)
      return
    let tp = task.farmTorchCells[task.farmTorchIdx]
    aimAt(view, tp.x.float64 + 0.5, tp.y.float64 + 1.1, tp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": tp.x, "y": tp.y + 1, "z": tp.z, "item": "torch"}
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

  of rdCavityWalk, rdCavityCheck, rdCavityPlace, rdCavityVerify:
    task.stepCavity(view,input,outQuery)
  of rdTidySupport: outQuery = some(task.checkFill())
  of rdTidyVerify: outQuery = some(task.verifyFill())
  of rdTidyFill:
    if view.workOccupied(task.targetPos):
      advanceRoadCell(task,view)
      return
    let fill = task.siteBlocks.getOrDefault(task.targetPos,findFillBlock(view))
    if fill == "" or view.countCarried(fill) == 0:
      finishRoadOrFarm(task)
      return
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    task.targetItem = fill
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": fill}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
