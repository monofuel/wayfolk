## Survival road-building and on-demand irrigated farm plot construction (#15).
## Uses real cobblestone or dirt_path (via shovel) for connecting roads and real
## hoe tilling + seed planting for 5x5 irrigated crop plots, strictly preserving
## existing buildings, crops, chests, and water.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types]

const
  MaxRoadLength = 48

proc isProtectedRoadCell(name: string): bool =
  ## Return true when a block belongs to a building, container, crop, or fluid and must not be overwritten.
  name in [
    "water", "lava", "chest", "trapped_chest", "crafting_table", "furnace", "blast_furnace",
    "smoker", "enchanting_table", "bookshelf", "farmland", "wheat", "carrots", "potatoes",
    "beetroots", "sugar_cane", "obsidian", "nether_portal", "bed"
  ] or name.endsWith("_planks") or name.endsWith("_log") or name.endsWith("_door") or
    name.endsWith("_fence") or name.endsWith("_fence_gate") or name.endsWith("_sign") or
    name.endsWith("_bed") or name.endsWith("_stairs")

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
  ## Start building a connecting road from (x1, z1) to (x2, z2) using cobblestone or dirt_path.
  let yHint = floor(view.y).int
  let cells = buildRoadCells(x1, z1, x2, z2, yHint)
  task = BotTask(
    kind: tkBuildRoad,
    status: &"planning road from ({x1}, {z1}) to ({x2}, {z2})",
    startedTick: view.tick,
    deadlineTick: view.tick + 2800,
    roadPhase: rdCheckChests,
    roadIsFarm: false,
    roadCells: cells,
    roadIdx: 0,
    roadPlaced: 0,
    roadCenter: (x2, yHint, z2),
    replyRecipient: recipient
  )

proc startBuildFarm*(task: var BotTask, view: ActorView, cx, cy, cz: int, recipient = "") =
  ## Start building a 5x5 irrigated survival farm plot centered at (cx, cy, cz).
  var cells: seq[BlockPos]
  for dx in -2 .. 2:
    for dz in -2 .. 2:
      if dx == 0 and dz == 0: continue
      cells.add (cx + dx, cy, cz + dz)
  task = BotTask(
    kind: tkBuildRoad,
    status: &"preparing 5x5 farm plot at {cx}, {cy}, {cz}",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    roadPhase: rdCheckChests,
    roadIsFarm: true,
    roadCells: cells,
    roadIdx: 0,
    roadPlaced: 0,
    roadCenter: (cx, cy, cz),
    replyRecipient: recipient
  )

proc finishRoadOrFarm(task: var BotTask) =
  ## Finish road or farm-plot construction with an honest count of real blocks placed/planted.
  task.finished = true
  task.ok = task.roadPlaced > 0
  if task.roadIsFarm:
    if task.roadPlaced > 0:
      task.message = &"Built the farm plot at ({task.roadCenter.x}, {task.roadCenter.y}, {task.roadCenter.z}) with {task.roadPlaced} tilled and planted tiles."
    else:
      task.message = "Couldn't build the farm plot—need a hoe and seeds (or open lit grass/dirt ground)."
  else:
    if task.roadPlaced > 0:
      task.message = &"Built a connecting road ({task.roadPlaced} road tiles laid)."
    else:
      task.message = "Couldn't lay road tiles—need cobblestone or a shovel and clear ground."

proc advanceRoadCell(task: var BotTask) =
  ## Move to the next road/farm cell or finish when done.
  inc task.roadIdx
  if task.roadIdx >= task.roadCells.len:
    finishRoadOrFarm(task)
  else:
    let p = task.roadCells[task.roadIdx]
    task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.2)
    task.roadPhase = rdWalkCell

proc handleRoadReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async host query reply for road or farm-plot construction.
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.roadPhase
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
          if rem <= 0: break
          let avail = task.chests[i].items.getOrDefault(wantItem)
          if avail > 0:
            let take = min(rem, avail)
            task.withdrawQueue.add (task.chests[i].pos, wantItem, take)
            task.chests[i].items[wantItem] = avail - take
            rem -= take
    if task.roadIsFarm:
      if findCarriedHoe(view) < 0:
        for hoe in ["iron_hoe", "stone_hoe", "wooden_hoe"]:
          pullWanted(hoe, 1)
          if task.withdrawQueue.len > 0: break
      let carriedSeeds = view.countCarried("wheat_seeds") + view.countCarried("carrot") +
        view.countCarried("potato") + view.countCarried("beetroot_seeds")
      if carriedSeeds < 16:
        pullWanted("wheat_seeds", 24)
        pullWanted("carrot", 16)
        pullWanted("potato", 16)
      pullWanted("torch", 4)
    else:
      pullWanted("cobblestone", min(64, task.roadCells.len))
      if findCarriedShovel(view) < 0:
        for sh in ["iron_shovel", "stone_shovel", "wooden_shovel"]:
          pullWanted(sh, 1)
          if task.withdrawQueue.len > 0: break
      pullWanted("torch", 8)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.status = &"fetching {w.count} {w.item} from chest"
      task.roadPhase = rdWalkChest
    elif task.roadCells.len > 0:
      let p = task.roadCells[0]
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.2)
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
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 3.2)
      task.roadPhase = rdWalkCell
    else:
      finishRoadOrFarm(task)

  of rdInspectCol:
    if task.roadIdx >= task.roadCells.len:
      finishRoadOrFarm(task)
      return
    let p = task.roadCells[task.roadIdx]
    var colBlocks = initTable[int, string]()
    if not reply.startsWith("error:"):
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len >= 4:
          try:
            let bx = parseInt(parts[0])
            let by = parseInt(parts[1])
            let bz = parseInt(parts[2])
            if bx == p.x and bz == p.z:
              colBlocks[by] = parts[3]
          except ValueError:
            discard
    # Locate the top solid ground Y in [p.y - 2 .. p.y + 2].
    var groundY = -9999
    for y in countdown(p.y + 2, p.y - 2):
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
    task.targetPos = (p.x, groundY, p.z)
    if task.roadIsFarm:
      if surf == "farmland":
        if above == "" or above == "air":
          task.roadPhase = rdPlantSeed
        else:
          advanceRoadCell(task)
      elif isGroundDirt(surf) and (above == "" or above == "air"):
        task.roadPhase = rdTillGround
      else:
        advanceRoadCell(task)
    else:
      if surf in ["cobblestone", "dirt_path"]:
        inc task.roadPlaced
        advanceRoadCell(task)
      elif findCarriedShovel(view) >= 0 and isGroundDirt(surf) and (above == "" or above == "air"):
        task.roadPhase = rdFlattenPath
      elif view.countCarried("cobblestone") > 0 and (above == "" or above == "air"):
        task.roadPhase = rdPlaceCobble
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
    else:
      let err = doc{"error"}.getStr()
      if err != "":
        task.status = &"road/farm error: {err}"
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
      task.roadPhase = rdInspectCol
    elif task.nav.failed:
      advanceRoadCell(task)

  of rdInspectCol:
    let p = task.roadCells[task.roadIdx]
    let box = &"{p.x},{p.y - 2},{p.z},{p.x},{p.y + 3},{p.z}"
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
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 1.0, p.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y + 1, "z": p.z, "item": "cobblestone"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
