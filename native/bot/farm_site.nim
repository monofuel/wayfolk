## Choose the farm footprint and prepare the planting and perimeter queues.
import
  std/[algorithm, options, strformat, strutils, tables],
  ./[farm_bounds, farm_review, farm_terrace, types]

proc isAirOrPlant*(name: string): bool =
  ## Return true for empty air or soft replaceable ground cover (including swamp vines).
  name in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "large_fern", "snow",
    "vine", "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "oxeye_daisy", "dead_bush"]

proc isFarmStructureBlock*(name: string): bool =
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

proc pickBestFarmSite*(task: var BotTask) =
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
  elif task.farmBed.isSome:
    task.finished = true
    task.message = "Shared bed changed during survey. Stopped before planting."
    return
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

proc startBuildFarm*(task: var BotTask, view: ActorView, cx, cy, cz: int, recipient = "",
    preferExisting = false) =
  ## Start building a 9x9 irrigated, lit survival farm plot (up to 80 hydrated tiles around
  ## a real center water source, auto-surveying an open site, filling a bucket, gathering wild
  ## grass seeds when short, leveling minor dips, and placing perimeter torches).
  task = BotTask(
    kind: tkBuildRoad,
    status: &"surveying open 9x9 farm site near {cx}, {cy}, {cz}",
    startedTick: view.tick,
    deadlineTick: view.tick + 9600,
    roadPhase: if preferExisting: rdFindBed else: rdFarmSurvey,
    farmPhase: fmBed,
    roadIsFarm: true,
    roadIdx: 0,
    roadPlaced: 0,
    roadTorchesPlaced: 0,
    roadCenter: (cx, cy, cz),
    farmSurveyQuadrant: 0,
    replyRecipient: recipient
  )
  buildFarmCellsAndTorches(task, cx, cy - 1, cz)
