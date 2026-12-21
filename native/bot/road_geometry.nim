## Road footprints and off-road lighting positions.
import
  std/[math, options, strformat, strutils, tables],
  ./[farm_terrace, types]
from ./mine_routes import parseRegionMap

const MaxRoadLength = 256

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
    roadStart: (x1, yHint, z1),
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
      roadStart: (bx, by, bz),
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

proc verge*(task: BotTask): Option[BlockPos] =
  ## Offset a real edge tile outwards. Deduplication changes lane indices at bends.
  let
    p = task.targetPos
    a = task.roadStart
    b = task.roadCenter
  # On a bridge the lateral neighbor is also water. Light the approach bank.
  var q = p
  if p.x in min(a.x,b.x)..max(a.x,b.x) and abs(p.z-a.z) == 1:
    q.z += p.z-a.z
    if task.roadPhase == rdPlaceCobble: q.x -= cmp(b.x,a.x)
  elif p.z in min(a.z,b.z)..max(a.z,b.z) and abs(p.x-b.x) == 1:
    q.x += p.x-b.x
    if task.roadPhase == rdPlaceCobble: q.z -= cmp(b.z,a.z)
  else:
    return
  for cell in task.roadCells:
    if q.x == cell.x and q.z == cell.z: return
  some(q)

proc clearVerge*(p: BlockPos, reply: string, view: ActorView): bool =
  ## Require a supported grass shoulder clear of fixtures and plantings.
  let blocks = parseRegionMap(reply)
  if view.occupiedCrop(p) or blocks.getOrDefault(p) != "grass_block" or
      blocks.getOrDefault((p.x,p.y-1,p.z)) notin ["stone","dirt","grass_block"]: return
  for pos, name in blocks:
    if pos.y > p.y or name.endsWith("_door") or name == "farmland": return
  true

proc missingShoulder*(blocks: Table[BlockPos,string], p: BlockPos): bool =
  ## Only join a corner between paved neighbors on firm soil. A single road
  ## edge beside an unpaved verge or growing area is not a missing tile.
  if blocks.getOrDefault(p) notin ["grass_block","dirt"] or
      blocks.getOrDefault((p.x,p.y-1,p.z)) notin ["dirt","stone","grass_block"]: return
  var across, along = false
  for q,b in blocks:
    if b in ["farmland","water","sugar_cane"] or b.endsWith("_slab"): return false
    if b == "dirt_path" and q.y == p.y:
      if q.x == p.x and abs(q.z-p.z) == 1: along = true
      if q.z == p.z and abs(q.x-p.x) == 1: across = true
  across and along
proc isProtectedRoadCell*(name: string): bool =
  ## Return true when a block belongs to a building, player slab/path road, container, crop, or hazard fluid.
  name in [
    "lava", "flowing_lava", "chest", "trapped_chest", "crafting_table", "furnace", "blast_furnace",
    "smoker", "enchanting_table", "bookshelf", "farmland", "wheat", "carrots", "potatoes",
    "beetroots", "sugar_cane", "obsidian", "nether_portal", "bed", "cobblestone", "mossy_cobblestone",
    "stone_bricks", "bricks", "dirt_path", "gravel", "polished_andesite", "torch", "wall_torch"
  ] or name.endsWith("rail") or name.endsWith("_planks") or name.endsWith("_log") or name.endsWith("_door") or
    name.endsWith("_slab") or name.endsWith("_fence") or name.endsWith("_fence_gate") or
    name.endsWith("_sign") or name.endsWith("_bed") or name.endsWith("_stairs")
