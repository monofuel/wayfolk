## Inspect existing track separately from laying a planned line.
import
  std/[json, options, sets, strformat, strutils, tables],
  ./[nav, types]

proc isRailTurn*(cells: seq[BlockPos], idx: int): bool =
  ## True when cell `idx` is a 90-degree turn/corner between two perpendicular track segments.
  ## In Minecraft, powered_rail cannot curve around corners—only regular rail can bend on turns!
  if idx <= 0 or idx + 1 >= cells.len: return false
  let prev = cells[idx - 1]
  let cur = cells[idx]
  let next = cells[idx + 1]
  let dx1 = cur.x - prev.x
  let dz1 = cur.z - prev.z
  let dx2 = next.x - cur.x
  let dz2 = next.z - cur.z
  (dx1 != dx2) or (dz1 != dz2)

proc isSolidRailBase*(name: string): bool =
  ## True when a full solid terrain/stone block can support a rail directly on top
  ## (never laying rails on roads, building roofs/planks, or furniture!).
  if name in ["", "air", "cave_air", "void_air", "water", "flowing_water", "lava", "flowing_lava",
      "snow", "grass", "tall_grass", "fern", "rail", "powered_rail", "dirt_path", "farmland",
      "chest", "trapped_chest", "crafting_table", "furnace", "blast_furnace", "torch", "wall_torch",
      "redstone_torch", "redstone_wall_torch", "stone_bricks", "copper_block", "bookshelf", "obsidian"]:
    return false
  if name.endsWith("_slab") or name.endsWith("_stairs") or name.endsWith("_door") or
      name.endsWith("_trapdoor") or name.endsWith("_fence") or name.endsWith("_fence_gate") or
      name.endsWith("_sign") or name.endsWith("_wall_sign") or name.endsWith("_carpet") or
      name.endsWith("_bed") or name.endsWith("_leaves") or name.endsWith("_planks") or
      name.endsWith("_log"):
    return false
  true

proc findRailSupportBlock*(view: ActorView): string =
  ## Pick a carried full stone/earth block to bridge a rail dip or water gap.
  for cand in ["cobblestone", "cobbled_deepslate", "stone_bricks", "stone", "dirt"]:
    if view.countCarried(cand) > 0:
      return cand
  ""

const
  Rails = ["rail","powered_rail","detector_rail","activator_rail"]
  Sides = [(1,0),(-1,0),(0,1),(0,-1)]

proc poweredTurn*(blocks: Table[BlockPos,string], p: BlockPos): bool =
  ## Only an unambiguous, level elbow can safely be converted to ordinary rail.
  if blocks.getOrDefault(p) != "powered_rail": return false
  var x, z = 0
  for (dx,dz) in Sides:
    for dy in -1..1:
      let name = blocks.getOrDefault((p.x+dx,p.y+dy,p.z+dz))
      if name notin Rails: continue
      if dy != 0: return false
      x += abs(dx)
      z += abs(dz)
  x == 1 and z == 1

proc railAudit*(task: var BotTask): string =
  ## Report short isolated components, preserving intentional stations and player track.
  var
    seen: HashSet[BlockPos]
    faults: seq[string]
  for p, name in task.tidyBlocks:
    if name notin Rails: continue
    if task.tidyBlocks.poweredTurn(p) and abs(p.x-task.tidyCenter.x) < task.tidyRadius and
        abs(p.z-task.tidyCenter.z) < task.tidyRadius and task.tidyLight.hasKey((p.x,p.y+1,p.z)) and
        task.tidyLight.hasKey((p.x,p.y-1,p.z)):
      faults.add &"powered turn at {p.x},{p.y},{p.z}"
      if task.buildingKind == "rails" and p.y == task.tidyCenter.y and
          abs(p.x-task.tidyCenter.x)+abs(p.z-task.tidyCenter.z) <= 1 and
          isSolidRailBase(task.tidyBlocks.getOrDefault((p.x,p.y-1,p.z))):
        task.railCells.add p
    if p in seen: continue
    var
      group = @[p]
      bounded = true
      i = 0
    seen.incl p
    while i < group.len:
      let a = group[i]
      inc i
      for (dx,dz) in Sides:
        for dy in -1..1:
          let q: BlockPos = (a.x+dx,a.y+dy,a.z+dz)
          if q notin task.tidyLight: bounded = false
          elif task.tidyBlocks.getOrDefault(q) in Rails and q notin seen:
            seen.incl q
            group.add q
    if bounded and group.len < 6:
      faults.add &"check {group.len}-rail stub near {p.x},{p.y},{p.z}"
      if task.buildingKind != "reclaim" or group.len != task.placedRails.len: continue
      var exact = true
      for q in group:
        if task.placedRails.getOrDefault(q) != task.tidyBlocks[q] or
            abs(q.x-task.tidyCenter.x)+abs(q.z-task.tidyCenter.z) > 2 or
            abs(q.y-task.tidyCenter.y) > 1: exact = false
        for (dx,dz) in Sides:
          for dy in 0..1:
            if task.tidyBlocks.getOrDefault((q.x+dx,q.y+dy,q.z+dz)).endsWith("_sign"):
              exact = false
      if exact: task.railCells = group
  faults.join("; ")

proc aimAtCorner*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Aim at the thin rail itself. Require a spare before breaking the corner.
  let p = task.targetPos
  let salvage = task.buildingKind == "reclaim"
  let expected = if salvage: task.placedRails.getOrDefault(p) else: "powered_rail"
  if view.players.len > 0 or expected == "" or (not task.mineAttempted and
      ((not salvage and view.countCarried("rail") < 1) or view.inventory.len >= 36 or task.chopTicks >= 60)):
    task.finished = true
    task.message = "Rail repair needs a clear site, inventory space and a reachable target."
    return
  if task.chopTicks >= 80:
    task.finished = true
    task.message = "Could not confirm corner removal."
    return
  inc task.chopTicks
  aimAt(view,p.x.float+0.5,p.y.float+0.06,p.z.float+0.5,input)
  if view.hasLook and view.look == p and view.lookBlock == expected and
      abs(input.pitch-view.pitch) < 0.1 and abs(input.yaw-view.yaw) < 0.1:
    input.mine = true
    task.mineAttempted = true
  elif task.mineAttempted:
    query = some(BotQueryReq(kind:"inspect",payload: &"""{{"x":{p.x},"y":{p.y},"z":{p.z}}}"""))

proc inspectCorner*(task: var BotTask, kind, reply: string) =
  ## Observe the empty slot and then its replacement, even when the action reply was late.
  let doc = try: parseJson(reply) except JsonParsingError: newJObject()
  let name = doc{"block"}.getStr()
  if kind == "inspect" and doc{"ok"}.getBool and task.railPhase == rlRemoveCorner and name == "air":
    if task.buildingKind == "reclaim":
      inc task.railIdx
      if task.railIdx == task.railCells.len:
        task.finished = true
        task.ok = task.message.len == 0
        task.message.add &" Reclaimed {task.railIdx} isolated rails."
      else:
        task.targetPos = task.railCells[task.railIdx]
        task.mineAttempted = false
        task.chopTicks = 0
      return
    task.railPhase = rlPlaceRail
    return
  task.finished = true
  task.ok = kind == "inspect" and task.railPhase == rlVerifyCorner and name == "rail" and doc{"ok"}.getBool
  task.message = if task.ok: &"Verified regular rail at {task.targetPos}."
    else: &"Could not verify the rail swap at {task.targetPos}."

proc buildRailPath(x1, y1, z1, x2, y2, z2: int): seq[BlockPos] =
  ## Generate an axis-aligned L-shaped path of up to 48 track cells (rails connect cleanly on orthogonal runs).
  const MaxCells = 48
  var cx = x1
  var cz = z1
  let totalSteps = max(1, abs(x2 - x1) + abs(z2 - z1))
  var step = 0
  template addPt(x, z: int) =
    if result.len < MaxCells:
      let interpY = y1 + ((y2 - y1) * step) div totalSteps
      result.add (x, interpY, z)
  addPt(cx, cz)
  while cx != x2 and result.len < MaxCells:
    cx += (if x2 > cx: 1 else: -1)
    inc step
    addPt(cx, cz)
  while cz != z2 and result.len < MaxCells:
    cz += (if z2 > cz: 1 else: -1)
    inc step
    addPt(cx, cz)

proc startLayRails*(task: var BotTask, view: ActorView, x1, y1, z1, x2, y2, z2: int, recipient = "") =
  ## Lay a powered minecart rail track between two points, pulling/crafting rails and redstone torches from chests.
  let cells = buildRailPath(x1, y1, z1, x2, y2, z2)
  if cells[^1] != (x2,y2,z2):
    task = BotTask(kind: tkLayRails, finished: true, replyRecipient: recipient,
      message: "Track destination exceeds one continuous line.")
    return
  if cells.len < 6:
    task = BotTask(
      kind: tkLayRails,
      finished: true,
      ok: false,
      message: "Refused to lay a tiny dead-end rail stub—give me two real destinations at least 6 blocks apart.",
      replyRecipient: recipient
    )
    return
  task = BotTask(
    kind: tkLayRails,
    status: &"planning {cells.len}-block minecart track",
    startedTick: view.tick,
    deadlineTick: view.tick + 4800,
    railPhase: rlCheckChests,
    railCells: cells,
    railIdx: 0,
    railSurfaceY: y1,
    replyRecipient: recipient
  )
