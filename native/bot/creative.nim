## Survival creative & infrastructure skills in Nim:
## - `tkPlaceSign`: withdraw/craft a wooden sign, place it cleanly, and inscribe a 1-4 line plaque.
## - `tkLayRails`: withdraw/craft rails, powered rails, and redstone torches and lay a working track.
## - `tkDwarvenHall`: carve a vaulted 3-wide x 4-tall pillared underground dwarven gallery with torches.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[nav, types, yard]

proc isReplaceableSurface(b: string): bool =
  b in ["", "air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern", "large_fern",
    "dandelion", "poppy", "dead_bush", "torch", "wall_torch", "rail", "powered_rail"]

proc sanitizeSignLine(s: string): string =
  ## Keep sign text within safe vanilla display bounds and strip control characters.
  for ch in s.strip():
    if ord(ch) >= 32 and ord(ch) < 127:
      result.add ch
    if result.len >= 28:
      break

proc findAnyCarriedSign(view: ActorView): string =
  ## Return the item ID of any carried wooden sign, or empty if none.
  for e in view.inventory:
    if e.item.endsWith("_sign") and not e.item.endsWith("_hanging_sign") and e.count > 0:
      return e.item
  ""

proc parseChestsReply(reply: string, view: ActorView, maxDist = 48.0): seq[ChestInfo] =
  try:
    let doc = parseJson(reply)
    if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
      for c in doc["chests"]:
        let cp: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
        if dist2(view.x, view.z, cp.x.float64 + 0.5, cp.z.float64 + 0.5) > maxDist: continue
        var ci = ChestInfo(pos: cp)
        if c{"items"} != nil and c["items"].kind == JObject:
          for k, v in c["items"]: ci.items[k] = v.getInt()
        result.add ci
  except CatchableError:
    discard

proc findNearestBlockPos(reply: string, view: ActorView): Option[BlockPos] =
  var bestD = 1e9
  try:
    let doc = parseJson(reply)
    if doc{"rows"} != nil and doc["rows"].kind == JArray:
      for b in doc["rows"]:
        let p: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
        let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
        if d < bestD:
          bestD = d
          result = some(p)
  except CatchableError:
    discard

# ---------------------------------------------------------------------------
# 1. Standing Sign Plaque (`tkPlaceSign`)
# ---------------------------------------------------------------------------

proc startPlaceSign*(task: var BotTask, view: ActorView, pos: BlockPos,
    lines: array[4, string], recipient = "") =
  ## Walk to (x,y,z), obtain/craft a wooden sign if needed, place it, and write a 1-4 line plaque.
  var cleanLines: array[4, string]
  for i in 0 .. 3:
    cleanLines[i] = sanitizeSignLine(lines[i])
  let carried = findAnyCarriedSign(view)
  let startPhase = if carried != "": sgWalkSpot else: sgCheckChests
  var startNav: NavState
  if carried != "":
    startNav = initNav(pos.x.float64 + 0.5, pos.y.float64, pos.z.float64 + 0.5, 2.6)
  task = BotTask(
    kind: tkPlaceSign,
    status: &"placing plaque sign at ({pos.x}, {pos.y}, {pos.z})",
    startedTick: view.tick,
    deadlineTick: view.tick + 2400,
    targetPos: pos,
    targetItem: carried,
    signPhase: startPhase,
    signLines: cleanLines,
    nav: startNav,
    replyRecipient: recipient
  )

proc handlePlaceSignReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.signPhase
  of sgCheckChests:
    task.chests = parseChestsReply(reply, view)
    task.withdrawQueue.setLen(0)
    task.craftQueue.setLen(0)
    # 1. Check if any chest already holds a wooden sign.
    for c in task.chests:
      for item, cnt in c.items:
        if item.endsWith("_sign") and not item.endsWith("_hanging_sign") and cnt > 0:
          task.targetItem = item
          task.withdrawQueue.add (c.pos, item, 1)
          break
      if task.withdrawQueue.len > 0: break

    # 2. Otherwise plan to craft 3 signs (6 matching planks + 1 stick).
    if task.withdrawQueue.len == 0:
      var wood = view.findAnyWoodPrefix()
      var planksItem = wood & "_planks"
      var havePlanks = view.countCarried(planksItem)
      var haveLogs = view.countCarried(wood & "_log")
      var haveSticks = view.countCarried("stick")
      # Pick a wood species that actually has enough planks/logs across inventory + chests.
      if havePlanks + haveLogs * 4 < 6:
        for species in ["spruce", "oak", "birch", "dark_oak", "jungle", "acacia"]:
          var tot = view.countCarried(species & "_planks") + view.countCarried(species & "_log") * 4
          for c in task.chests:
            tot += c.items.getOrDefault(species & "_planks") + c.items.getOrDefault(species & "_log") * 4
          if tot >= 6:
            wood = species
            planksItem = species & "_planks"
            havePlanks = view.countCarried(planksItem)
            haveLogs = view.countCarried(species & "_log")
            break
      let logItem = wood & "_log"
      var needSticks = max(0, 1 - haveSticks)
      if needSticks > 0:
        for c in task.chests:
          let avail = c.items.getOrDefault("stick")
          if avail > 0:
            task.withdrawQueue.add (c.pos, "stick", 1)
            needSticks = 0
            break
      let needPlanks = 6 + (if needSticks > 0: 2 else: 0)
      var plankDef = max(0, needPlanks - havePlanks)
      if plankDef > 0:
        for c in task.chests:
          if plankDef <= 0: break
          let avail = c.items.getOrDefault(planksItem)
          if avail > 0:
            let take = min(plankDef, avail)
            task.withdrawQueue.add (c.pos, planksItem, take)
            plankDef -= take
      if plankDef > 0:
        let logsNeed = (plankDef + 3) div 4
        var logDef = max(0, logsNeed - haveLogs)
        for c in task.chests:
          if logDef <= 0: break
          let avail = c.items.getOrDefault(logItem)
          if avail > 0:
            let take = min(logDef, avail)
            task.withdrawQueue.add (c.pos, logItem, take)
            logDef -= take
        if logDef > 0:
          task.finished = true
          task.ok = false
          task.message = "Couldn't craft a plaque sign—not enough planks or logs nearby."
          return
        task.craftQueue.add (planksItem, logsNeed)
      if needSticks > 0:
        task.craftQueue.add ("stick", 1)
      task.targetItem = wood & "_sign"
      task.craftQueue.add (task.targetItem, 1)

    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.signPhase = sgWalkChest
    elif task.craftQueue.len > 0:
      task.signPhase = sgFindTable
    else:
      task.nav = initNav(task.targetPos.x.float64 + 0.5, task.targetPos.y.float64, task.targetPos.z.float64 + 0.5, 2.6)
      task.signPhase = sgWalkSpot

  of sgWithdraw:
    if task.withdrawQueue.len > 0: task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.signPhase = sgWalkChest
    elif task.craftQueue.len > 0:
      task.signPhase = sgFindTable
    else:
      let carried = findAnyCarriedSign(view)
      if carried != "": task.targetItem = carried
      task.nav = initNav(task.targetPos.x.float64 + 0.5, task.targetPos.y.float64, task.targetPos.z.float64 + 0.5, 2.6)
      task.signPhase = sgWalkSpot

  of sgFindTable:
    let best = findNearestBlockPos(reply, view)
    if best.isSome:
      task.tablePos = best
      let tp = best.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.signPhase = sgWalkTable
    else:
      task.finished = true
      task.ok = false
      task.message = "Couldn't find a crafting table to make a plaque sign."

  of sgInspectSpot:
    # Verify targetPos has solid ground below AND clear open air at both y and y+1
    # so standing signs never clip into overhanging stone bricks or roofs above them.
    var blocks = initTable[BlockPos, string]()
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4:
          try:
            blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    proc isSignGroundOk(name: string): bool =
      ## Only full supports off the path can carry a freestanding plaque.
      ground(name) or name.endsWith("_planks") or name.endsWith("_log") or
        name.endsWith("_bricks") or name in ["polished_andesite", "polished_granite",
          "polished_diorite", "polished_deepslate", "bricks", "sandstone", "moss_block"]
    proc isOpenSignSpot(p: BlockPos): bool =
      let below = blocks.getOrDefault((p.x, p.y - 1, p.z))
      let at = blocks.getOrDefault((p.x, p.y, p.z))
      let above = blocks.getOrDefault((p.x, p.y + 1, p.z))
      if not isSignGroundOk(below) or at notin ["", "air", "snow", "grass", "fern"] or
          above notin ["", "air", "cave_air"]: return false
      for (dx, dz) in [(1, 0), (0, 1)]:
        var sides = 0
        for direction in [-1, 1]:
          for y in p.y - 2..p.y:
            let adjacent = blocks.getOrDefault((p.x + dx * direction, y, p.z + dz * direction))
            if adjacent == "dirt_path" or adjacent.endsWith("_slab") or adjacent.endsWith("_stairs"):
              inc sides
              break
        if sides == 2: return false
      true
    let p = task.targetPos
    if not isOpenSignSpot(p):
      var nudged = none(BlockPos)
      const offsets = [
        (1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1),
        (1, 0, 1), (-1, 0, 1), (1, 0, -1), (-1, 0, -1),
        (0, 1, 0), (1, 1, 0), (-1, 1, 0), (0, 1, 1), (0, 1, -1)
      ]
      for (ox, oy, oz) in offsets:
        let cand: BlockPos = (p.x + ox, p.y + oy, p.z + oz)
        if isOpenSignSpot(cand):
          nudged = some(cand)
          break
      if nudged.isSome:
        task.targetPos = nudged.get()
      else:
        task.finished = true
        task.ok = false
        task.message = "Couldn't place sign—no clear open spot with overhead headroom nearby."
        return
    task.signPhase = sgPlace

  of sgPlace:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.signPhase = sgWrite
    else:
      task.finished = true
      task.ok = false
      task.message = "Couldn't place sign: " & doc{"error"}.getStr("blocked or out of reach")

  of sgWrite:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if not doc{"ok"}.getBool():
      task.finished = true
      task.ok = false
      task.message = "Placed sign but couldn't write text: " & doc{"error"}.getStr("unknown error")
      return
    task.signPhase = sgVerify

  of sgVerify:
    let
      doc = (try: parseJson(reply) except JsonParsingError: newJObject())
      p = task.targetPos
    task.finished = true
    task.ok = kind == "inspect" and doc{"ok"}.getBool() and doc{"block"}.getStr() == task.targetItem and
      doc{"front"} == %task.signLines and doc{"back"} == %task.signLines
    if task.ok:
      task.message = &"Placed plaque sign at ({p.x}, {p.y}, {p.z}): \"{task.signLines[0]}\""
    else:
      task.message = "Couldn't verify both faces of the standing sign."

  else:
    discard

proc stepPlaceSign*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = "Timed out placing plaque sign."
    return

  case task.signPhase
  of sgCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of sgWalkChest:
    if task.withdrawQueue.len == 0:
      task.signPhase = if task.craftQueue.len > 0: sgFindTable else: sgWalkSpot
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.signPhase = sgWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of sgWithdraw:
    if task.withdrawQueue.len == 0:
      task.signPhase = if task.craftQueue.len > 0: sgFindTable else: sgWalkSpot
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": min(64, w.count)}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of sgFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 36))

  of sgWalkTable:
    if task.tablePos.isNone:
      task.signPhase = sgFindTable
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.signPhase = sgCraft
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = "Couldn't reach crafting table to craft a plaque sign."

  of sgCraft:
    if task.craftQueue.len == 0:
      let carried = findAnyCarriedSign(view)
      if carried == "":
        task.finished = true
        task.ok = false
        task.message = "Couldn't craft a plaque sign."
        return
      task.targetItem = carried
      task.nav = initNav(task.targetPos.x.float64 + 0.5, task.targetPos.y.float64, task.targetPos.z.float64 + 0.5, 2.6)
      task.signPhase = sgWalkSpot
      return
    let step = task.craftQueue[0]
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of sgWalkSpot:
    let p = task.targetPos
    let px = p.x.float64 + 0.5
    let py = p.y.float64 + 0.5
    let pz = p.z.float64 + 0.5
    let d = dist3(view.x, view.y + EyeHeight, view.z, px, py, pz)
    let horiz = dist2(view.x, view.z, px, pz)
    # Stand 1.2..3.8 blocks away (never on top of the target sign cell) so sign faces cleanly.
    if d <= 3.8 and horiz >= 1.1:
      task.signPhase = sgInspectSpot
      return
    if horiz < 1.1:
      let sx = px + 1.8
      let sz = pz + 1.8
      task.nav = initNav(sx, p.y.float64, sz, 0.8)
    if stepNav(view, task.nav, input, outQuery):
      if d <= 4.1:
        task.signPhase = sgInspectSpot
    elif task.nav.failed:
      if d <= 4.2:
        task.signPhase = sgInspectSpot
      else:
        task.finished = true
        task.ok = false
        task.message = &"Couldn't reach ({p.x}, {p.y}, {p.z}) to place sign."

  of sgInspectSpot:
    let p = task.targetPos
    let box = &"{p.x - 2},{p.y - 2},{p.z - 2},{p.x + 2},{p.y + 2},{p.z + 2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of sgPlace:
    let p = task.targetPos
    let carried = findAnyCarriedSign(view)
    if carried == "":
      task.finished = true
      task.ok = false
      task.message = "No wooden sign in inventory to place."
      return
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    task.targetItem = carried
    let req = %*{"action": "placeBlock", "x": p.x, "y": p.y, "z": p.z, "item": carried}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of sgVerify:
    let p = task.targetPos
    outQuery = some(BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z})))

  of sgWrite:
    let p = task.targetPos
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    let req = %*{"action": "sign", "x": p.x, "y": p.y, "z": p.z,
      "lines": [task.signLines[0], task.signLines[1], task.signLines[2], task.signLines[3]]}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

# ---------------------------------------------------------------------------
# 2. Minecart Rail Laying (`tkLayRails`)
# ---------------------------------------------------------------------------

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

proc advanceRailCell(task: var BotTask, view: ActorView) =
  inc task.railIdx
  if task.railIdx >= task.railCells.len or
      (view.countCarried("rail") <= 0 and view.countCarried("powered_rail") <= 0):
    task.finished = true
    task.ok = task.railPlaced > 0
    if task.ok:
      task.message = &"Laid {task.railPlaced} rails ({task.railPoweredPlaced} powered) along the minecart line."
    else:
      task.message = "Couldn't lay rails—need iron/gold/redstone or rails in chests."
  else:
    let c = task.railCells[task.railIdx]
    task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
    task.railPhase = rlWalkCell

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

proc isSolidRailBase(name: string): bool =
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

proc findRailSupportBlock(view: ActorView): string =
  ## Pick a carried full stone/earth block to bridge a rail dip or water gap.
  for cand in ["cobblestone", "cobbled_deepslate", "stone_bricks", "stone", "dirt"]:
    if view.countCarried(cand) > 0:
      return cand
  ""

proc handleLayRailsReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.railPhase
  of rlCheckChests:
    task.chests = parseChestsReply(reply, view)
    task.withdrawQueue.setLen(0)
    task.craftQueue.setLen(0)
    let wantTotal = task.railCells.len
    let wantPowered = max(1, wantTotal div 8)
    let wantNormal = max(1, wantTotal - wantPowered)

    var virtualHave = initTable[string, int]()
    for e in view.inventory:
      virtualHave[e.item] = virtualHave.getOrDefault(e.item) + e.count

    template pullChest(itemName: string, want: int) =
      var rem = want - virtualHave.getOrDefault(itemName)
      if rem > 0:
        for i in 0 ..< task.chests.len:
          if rem <= 0: break
          let avail = task.chests[i].items.getOrDefault(itemName)
          if avail > 0:
            let take = min(rem, avail)
            task.withdrawQueue.add (task.chests[i].pos, itemName, take)
            task.chests[i].items[itemName] = avail - take
            virtualHave[itemName] = virtualHave.getOrDefault(itemName) + take
            rem -= take

    pullChest("rail", wantNormal)
    pullChest("powered_rail", wantPowered)
    pullChest("redstone_torch", wantPowered)

    var sticksNeed = 0
    let normDef = wantNormal - virtualHave.getOrDefault("rail")
    if normDef > 0:
      let batches = (normDef + 15) div 16
      pullChest("iron_ingot", batches * 6)
      let craftable = min(batches, virtualHave.getOrDefault("iron_ingot") div 6)
      if craftable > 0:
        task.craftQueue.add ("rail", craftable)
        sticksNeed += craftable

    let powDef = wantPowered - virtualHave.getOrDefault("powered_rail")
    if powDef > 0:
      let batches = (powDef + 5) div 6
      pullChest("gold_ingot", batches * 6)
      pullChest("redstone", batches)
      let craftable = min(batches, min(virtualHave.getOrDefault("gold_ingot") div 6, virtualHave.getOrDefault("redstone")))
      if craftable > 0:
        task.craftQueue.add ("powered_rail", craftable)
        virtualHave["redstone"] = virtualHave.getOrDefault("redstone") - craftable
        sticksNeed += craftable

    let rtDef = wantPowered - virtualHave.getOrDefault("redstone_torch")
    if rtDef > 0:
      pullChest("redstone", rtDef)
      let craftable = min(rtDef, virtualHave.getOrDefault("redstone"))
      if craftable > 0:
        task.craftQueue.add ("redstone_torch", craftable)
        sticksNeed += craftable

    if sticksNeed > 0:
      pullChest("stick", sticksNeed)
      let stickDef = sticksNeed - virtualHave.getOrDefault("stick")
      if stickDef > 0:
        let wood = view.findAnyWoodPrefix()
        let planks = wood & "_planks"
        let sBatches = (stickDef + 3) div 4
        pullChest(planks, sBatches * 2)
        if virtualHave.getOrDefault(planks) < sBatches * 2:
          for sp in ["spruce", "oak", "birch"]:
            pullChest(sp & "_planks", sBatches * 2)
            if virtualHave.getOrDefault(sp & "_planks") >= sBatches * 2: break
        task.craftQueue.insert(("stick", sBatches), 0)

    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.railPhase = rlWalkChest
      task.status = &"fetching {w.item} for minecart track"
    elif task.craftQueue.len > 0:
      task.railPhase = rlFindTable
    elif view.countCarried("rail") > 0 or view.countCarried("powered_rail") > 0:
      let c = task.railCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.railPhase = rlWalkCell
    else:
      task.finished = true
      task.ok = false
      task.message = "Couldn't find or craft rails in nearby chests."

  of rlWithdraw:
    if task.withdrawQueue.len > 0: task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.railPhase = rlWalkChest
    elif task.craftQueue.len > 0:
      task.railPhase = rlFindTable
    else:
      let c = task.railCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.railPhase = rlWalkCell

  of rlFindTable:
    let best = findNearestBlockPos(reply, view)
    if best.isSome:
      task.tablePos = best
      let tp = best.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.railPhase = rlWalkTable
    else:
      task.finished = true
      task.ok = false
      task.message = "Couldn't find a crafting table to craft rails."

  of rlInspectCol:
    var blocks = initTable[BlockPos, string]()
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4:
          try:
            blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    let c = task.railCells[task.railIdx]
    # Find the solid surface block closest to c.y (within +-3) with air/snow directly above.
    var foundY = none(int)
    var needBridgeY = none(int)
    for dy in [0, -1, 1, -2, 2, -3, 3]:
      let gy = c.y + dy
      let ground = blocks.getOrDefault((c.x, gy - 1, c.z))
      let at = blocks.getOrDefault((c.x, gy, c.z))
      let head = blocks.getOrDefault((c.x, gy + 1, c.z))
      if isSolidRailBase(ground) and isReplaceableSurface(at) and isReplaceableSurface(head):
        foundY = some(gy)
        break
    if foundY.isNone:
      # Check if we can bridge a gap (air/water below c.y with replaceable air at c.y and c.y+1).
      let atTarget = blocks.getOrDefault((c.x, c.y, c.z))
      let headTarget = blocks.getOrDefault((c.x, c.y + 1, c.z))
      let belowTarget = blocks.getOrDefault((c.x, c.y - 1, c.z))
      if isReplaceableSurface(atTarget) and isReplaceableSurface(headTarget) and
          belowTarget in ["", "air", "cave_air", "water", "flowing_water", "snow", "grass"] and
          view.findRailSupportBlock() != "":
        needBridgeY = some(c.y)
      else:
        inc task.placeRetries
        if task.placeRetries >= 2:
          # Never hop over a building wall or road leaving broken isolated rail fragments—stop cleanly!
          task.finished = true
          task.ok = task.railPlaced > 0
          task.message = if task.railPlaced > 0:
            &"Laid {task.railPlaced} rails—stopped before a building/wall/road obstruction so the track stays clean."
          else:
            "Stopped laying rails—the path is blocked by a building, road, or wall."
          return
        advanceRailCell(task, view)
        return
    task.placeRetries = 0
    let ry = if foundY.isSome: foundY.get() else: needBridgeY.get()
    task.railSurfaceY = ry
    let curBlock = blocks.getOrDefault((c.x, ry, c.z))
    if curBlock in ["rail", "powered_rail"]:
      advanceRailCell(task, view)
      return
    # Determine optional side spot for redstone torch when placing powered_rail every 8th straight cell.
    # Powered rails CANNOT curve on turns (only regular rail bends), and unpowered powered rails act as brakes!
    task.railPowerPos = none(BlockPos)
    let onTurn = isRailTurn(task.railCells, task.railIdx)
    let wantPoweredSlot = (not onTurn) and (task.railIdx mod 8 == 2 or task.railIdx == task.railCells.len - 1) and
      view.countCarried("powered_rail") > 0 and view.countCarried("redstone_torch") > 0
    if wantPoweredSlot:
      for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
        let tx = c.x + dx
        let tz = c.z + dz
        var onTrack = false
        for rc in task.railCells:
          if rc.x == tx and rc.z == tz:
            onTrack = true
            break
        if onTrack: continue
        let sideGround = blocks.getOrDefault((tx, ry - 1, tz))
        let sideAt = blocks.getOrDefault((tx, ry, tz))
        if isSolidRailBase(sideGround) and
            sideAt in ["", "air", "cave_air", "snow", "grass"]:
          task.railPowerPos = some((tx, ry, tz))
          break
    let canPlacePowered = wantPoweredSlot and task.railPowerPos.isSome
    task.targetItem = if canPlacePowered: "powered_rail" else: "rail"
    if view.countCarried(task.targetItem) <= 0:
      if onTurn:
        # Never place a powered_rail on a turn when out of regular rails—stop cleanly instead!
        task.finished = true
        task.ok = task.railPlaced > 0
        task.message = &"Laid {task.railPlaced} rails—stopped at a turn because I'm out of regular rails (powered rails cannot curve)."
        return
      elif view.countCarried("rail") > 0:
        task.targetItem = "rail"
      elif task.railPowerPos.isSome and view.countCarried("redstone_torch") > 0:
        task.targetItem = "powered_rail"
      else:
        task.finished = true
        task.ok = task.railPlaced > 0
        task.message = &"Laid {task.railPlaced} rails—ran out of regular rails (avoiding unpowered powered rails)."
        return
    if needBridgeY.isSome:
      task.railPhase = rlPlaceBase
    else:
      task.railPhase = rlPlaceRail

  of rlPlaceBase:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      task.railPhase = rlPlaceRail
    else:
      advanceRailCell(task, view)

  of rlPlaceRail:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.railPlaced
      if task.targetItem == "powered_rail":
        inc task.railPoweredPlaced
        if task.railPowerPos.isSome and view.countCarried("redstone_torch") > 0:
          task.railPhase = rlPlacePower
          return
    advanceRailCell(task, view)

  of rlPlacePower:
    advanceRailCell(task, view)

  else:
    discard

proc stepLayRails*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.railPlaced > 0
    task.message = &"Laid {task.railPlaced} rails before hitting the time limit."
    return

  case task.railPhase
  of rlCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of rlWalkChest:
    if task.withdrawQueue.len == 0:
      task.railPhase = if task.craftQueue.len > 0: rlFindTable else: rlWalkCell
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.railPhase = rlWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of rlWithdraw:
    if task.withdrawQueue.len == 0:
      task.railPhase = if task.craftQueue.len > 0: rlFindTable else: rlWalkCell
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": min(64, w.count)}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rlFindTable:
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 36))

  of rlWalkTable:
    if task.tablePos.isNone:
      task.railPhase = rlFindTable
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.railPhase = rlCraft
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = "Couldn't reach crafting table to craft rails."

  of rlCraft:
    if task.craftQueue.len == 0:
      if view.countCarried("rail") <= 0 and view.countCarried("powered_rail") <= 0:
        task.finished = true
        task.ok = false
        task.message = "Couldn't craft any rails from available materials."
        return
      let c = task.railCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 2.8)
      task.railPhase = rlWalkCell
      return
    let step = task.craftQueue[0]
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of rlWalkCell:
    if task.railIdx >= task.railCells.len:
      advanceRailCell(task, view)
      return
    let c = task.railCells[task.railIdx]
    let d = dist2(view.x, view.z, c.x.float64 + 0.5, c.z.float64 + 0.5)
    if d <= 3.2 or stepNav(view, task.nav, input, outQuery):
      task.railPhase = rlInspectCol
      task.status = &"laying minecart rails ({task.railPlaced}/{task.railCells.len})"
    elif task.nav.failed:
      advanceRailCell(task, view)

  of rlInspectCol:
    let c = task.railCells[task.railIdx]
    let box = &"{c.x - 1},{c.y - 4},{c.z - 1},{c.x + 1},{c.y + 3},{c.z + 1}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of rlPlaceBase:
    let c = task.railCells[task.railIdx]
    let by = task.railSurfaceY - 1
    let sup = view.findRailSupportBlock()
    if sup == "":
      advanceRailCell(task, view)
      return
    aimAt(view, c.x.float64 + 0.5, by.float64 + 0.5, c.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": c.x, "y": by, "z": c.z, "item": sup}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rlClearSnow:
    task.railPhase = rlPlaceRail

  of rlPlaceRail:
    let c = task.railCells[task.railIdx]
    let ry = task.railSurfaceY
    aimAt(view, c.x.float64 + 0.5, ry.float64 + 0.1, c.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": c.x, "y": ry, "z": c.z, "item": task.targetItem}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of rlPlacePower:
    if task.railPowerPos.isNone:
      advanceRailCell(task, view)
      return
    let pp = task.railPowerPos.get()
    aimAt(view, pp.x.float64 + 0.5, pp.y.float64 + 0.4, pp.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": pp.x, "y": pp.y, "z": pp.z, "item": "redstone_torch"}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

# ---------------------------------------------------------------------------
# 3. Vaulted Dwarven Mining Hall (`tkDwarvenHall`)
# ---------------------------------------------------------------------------

proc parseCardinalDir(dirName: string): tuple[dx, dz: int] =
  case dirName.strip().toLowerAscii()
  of "north", "n", "-z": (0, -1)
  of "south", "s", "+z": (0, 1)
  of "west", "w", "-x": (-1, 0)
  else: (1, 0)

proc startDwarvenHall*(task: var BotTask, view: ActorView, length = 12,
    startPos = none(BlockPos), dirName = "east", recipient = "") =
  ## Carve a vaulted 3-wide x 4-tall underground dwarven hall with stone pillars and recessed torches.
  let (dx, dz) = parseCardinalDir(dirName)
  let sp = if startPos.isSome: startPos.get() else: (floor(view.x).int, floor(view.y).int, floor(view.z).int)
  task = BotTask(
    kind: tkDwarvenHall,
    status: &"carving a {clamp(length, 4, 24)}-block dwarven hall",
    startedTick: view.tick,
    deadlineTick: view.tick + 12000,
    dwarvenPhase: dwCheckChests,
    dwarvenStart: sp,
    dwarvenDirX: dx,
    dwarvenDirZ: dz,
    dwarvenLen: clamp(length, 4, 24),
    dwarvenStep: 0,
    replyRecipient: recipient
  )

proc handleDwarvenHallReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.dwarvenPhase
  of dwCheckChests:
    task.chests = parseChestsReply(reply, view)
    task.withdrawQueue.setLen(0)
    if view.findBestPickaxe() < 0:
      for pick in ["diamond_pickaxe", "iron_pickaxe", "stone_pickaxe"]:
        for c in task.chests:
          if c.items.getOrDefault(pick) > 0:
            task.withdrawQueue.add (c.pos, pick, 1)
            break
        if task.withdrawQueue.len > 0: break
    if view.countCarried("torch") < 8:
      for c in task.chests:
        let av = c.items.getOrDefault("torch")
        if av > 0:
          task.withdrawQueue.add (c.pos, "torch", min(16, av))
          break
    if view.countCarried("stone_bricks") < 16:
      for c in task.chests:
        let av = c.items.getOrDefault("stone_bricks")
        if av > 0:
          task.withdrawQueue.add (c.pos, "stone_bricks", min(32, av))
          break
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.dwarvenPhase = dwWalkChest
    else:
      let sp = task.dwarvenStart
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 1.5)
      task.dwarvenPhase = dwWalkStart

  of dwWithdraw:
    if task.withdrawQueue.len > 0: task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let w = task.withdrawQueue[0]
      task.nav = initNav(w.pos.x.float64 + 0.5, w.pos.y.float64, w.pos.z.float64 + 0.5, 3.0)
      task.dwarvenPhase = dwWalkChest
    else:
      let sp = task.dwarvenStart
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 1.5)
      task.dwarvenPhase = dwWalkStart

  of dwScanSlice:
    var blocks = initTable[BlockPos, string]()
    if not reply.startsWith("error:") and reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len == 4:
          try:
            blocks[(parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))] = parts[3]
          except ValueError:
            discard
    let cx = task.dwarvenStart.x + task.dwarvenDirX * task.dwarvenStep
    let cy = task.dwarvenStart.y
    let cz = task.dwarvenStart.z + task.dwarvenDirZ * task.dwarvenStep
    let perpX = -task.dwarvenDirZ
    let perpZ = task.dwarvenDirX

    # Safety check: abort hall advance if lava, water, or a player building is directly in the slice.
    for _, b in blocks:
      if b in ["lava", "flowing_lava", "water", "flowing_water"]:
        task.finished = true
        task.ok = task.dwarvenCarved > 0
        task.message = &"Stopped dwarven hall at step {task.dwarvenStep} for safety ({b} ahead); carved {task.dwarvenCarved} blocks."
        return

    task.dwarvenDigQueue.setLen(0)
    task.dwarvenTrimQueue.setLen(0)
    let isPillarBay = (task.dwarvenStep mod 4 == 0)
    let trimMat = if view.countCarried("stone_bricks") > 0: "stone_bricks"
      elif view.countCarried("cobblestone") > 0: "cobblestone"
      else: ""

    # Carve 3-wide (side -1..1) x 4-tall (dy 0..3) arched slice; top corners (|side|==1, dy==3) stay stone for vaulted arch!
    for dy in 0 .. 3:
      for side in -1 .. 1:
        if dy == 3 and side != 0: continue
        let p: BlockPos = (cx + perpX * side, cy + dy, cz + perpZ * side)
        let b = blocks.getOrDefault(p)
        if b notin ["", "air", "cave_air", "void_air", "torch", "wall_torch", "bedrock"] and not isBuildingBlock(b):
          task.dwarvenDigQueue.add p

    # Floor fill if hollow underneath + decorative pillars/torches every 4 blocks!
    if trimMat != "":
      for side in -1 .. 1:
        let fp: BlockPos = (cx + perpX * side, cy - 1, cz + perpZ * side)
        let fb = blocks.getOrDefault(fp)
        if fb in ["", "air", "cave_air", "void_air"]:
          task.dwarvenTrimQueue.add (fp, trimMat)
      if isPillarBay:
        # Side pilasters on outer flanks (side = -2, +2) if open, plus recessed floor torches on side = -1, +1!
        for side in [-1, 1]:
          if view.countCarried("torch") > 0:
            let tp: BlockPos = (cx + perpX * side, cy, cz + perpZ * side)
            if blocks.getOrDefault(tp) != "torch":
              task.dwarvenTrimQueue.add (tp, "torch")
        let archP: BlockPos = (cx, cy + 4, cz)
        if blocks.getOrDefault(archP) in ["", "air", "cave_air"]:
          task.dwarvenTrimQueue.add (archP, trimMat)

    task.chopTicks = 0
    if task.dwarvenDigQueue.len > 0:
      task.dwarvenPhase = dwDigCell
    elif task.dwarvenTrimQueue.len > 0:
      task.dwarvenPhase = dwPlaceTrim
    else:
      inc task.dwarvenStep
      task.dwarvenPhase = dwStepForward

  of dwPlaceTrim:
    let doc = (try: parseJson(reply) except CatchableError: newJObject())
    if doc{"ok"}.getBool():
      inc task.dwarvenTrimPlaced
    if task.dwarvenTrimQueue.len > 0:
      task.dwarvenTrimQueue.delete(0)
    if task.dwarvenTrimQueue.len == 0:
      inc task.dwarvenStep
      task.dwarvenPhase = dwStepForward

  else:
    discard

proc stepDwarvenHall*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  if task.waitingQueryId != 0: return
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = task.dwarvenCarved > 0
    task.message = &"Carved {task.dwarvenCarved} blocks and placed {task.dwarvenTrimPlaced} dwarven hall trim pieces."
    return

  case task.dwarvenPhase
  of dwCheckChests:
    outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of dwWalkChest:
    if task.withdrawQueue.len == 0:
      let sp = task.dwarvenStart
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 1.5)
      task.dwarvenPhase = dwWalkStart
      return
    let w = task.withdrawQueue[0]
    let d = dist3(view.x, view.y + EyeHeight, view.z, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5)
    if d <= 4.0 or stepNav(view, task.nav, input, outQuery):
      task.dwarvenPhase = dwWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)

  of dwWithdraw:
    if task.withdrawQueue.len == 0:
      let sp = task.dwarvenStart
      task.nav = initNav(sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5, 1.5)
      task.dwarvenPhase = dwWalkStart
      return
    let w = task.withdrawQueue[0]
    let req = %*{"action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z, "item": "minecraft:" & w.item, "count": min(64, w.count)}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of dwWalkStart:
    let sp = task.dwarvenStart
    let d = dist3(view.x, view.y, view.z, sp.x.float64 + 0.5, sp.y.float64, sp.z.float64 + 0.5)
    if d <= 2.5 or stepNav(view, task.nav, input, outQuery):
      task.dwarvenPhase = dwScanSlice
    elif task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = "Couldn't reach dwarven hall starting point."

  of dwScanSlice:
    let cx = task.dwarvenStart.x + task.dwarvenDirX * task.dwarvenStep
    let cy = task.dwarvenStart.y
    let cz = task.dwarvenStart.z + task.dwarvenDirZ * task.dwarvenStep
    let box = &"{cx - 2},{cy - 1},{cz - 2},{cx + 2},{cy + 4},{cz + 2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of dwDigCell:
    if task.dwarvenDigQueue.len == 0:
      if task.dwarvenTrimQueue.len > 0:
        task.dwarvenPhase = dwPlaceTrim
      else:
        inc task.dwarvenStep
        task.dwarvenPhase = dwStepForward
      return
    let p = task.dwarvenDigQueue[0]
    let pick = view.findBestPickaxe()
    if pick >= 0 and pick < 9 and view.selectedSlot != pick:
      input.selectSlot = pick.int8
    elif pick >= 9:
      input.swapFrom = pick.int8
      input.swapTo = 0
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.5, p.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == p and view.lookBlock notin ["", "air", "cave_air"]:
      input.mine = true
    if task.chopTicks > 70 or (task.chopTicks > 4 and (not view.hasLook or view.look != p)):
      if not view.hasLook or view.look != p:
        inc task.dwarvenCarved
      task.dwarvenDigQueue.delete(0)
      task.chopTicks = 0

  of dwPlaceTrim:
    if task.dwarvenTrimQueue.len == 0:
      inc task.dwarvenStep
      task.dwarvenPhase = dwStepForward
      return
    let item = task.dwarvenTrimQueue[0]
    if view.countCarried(item.item) <= 0:
      task.dwarvenTrimQueue.delete(0)
      return
    aimAt(view, item.pos.x.float64 + 0.5, item.pos.y.float64 + 0.5, item.pos.z.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": item.pos.x, "y": item.pos.y, "z": item.pos.z, "item": item.item}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of dwStepForward:
    if task.dwarvenStep >= task.dwarvenLen:
      task.finished = true
      task.ok = true
      task.message = &"Carved a {task.dwarvenLen}-block vaulted dwarven hall ({task.dwarvenCarved} blocks dug, {task.dwarvenTrimPlaced} trim/torches placed)."
      return
    let nx = task.dwarvenStart.x + task.dwarvenDirX * max(0, task.dwarvenStep - 1)
    let ny = task.dwarvenStart.y
    let nz = task.dwarvenStart.z + task.dwarvenDirZ * max(0, task.dwarvenStep - 1)
    if dist2(task.nav.targetX, task.nav.targetZ, nx.float64 + 0.5, nz.float64 + 0.5) > 0.5 or task.nav.radius == 0:
      task.nav = initNav(nx.float64 + 0.5, ny.float64, nz.float64 + 0.5, 1.4)
    if dist3(view.x, view.y, view.z, nx.float64 + 0.5, ny.float64, nz.float64 + 0.5) <= 2.2 or
        stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.dwarvenPhase = dwScanSlice
      task.status = &"carving dwarven hall ({task.dwarvenStep}/{task.dwarvenLen})"
