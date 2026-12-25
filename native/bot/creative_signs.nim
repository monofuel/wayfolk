## Standing sign plaque placement and inscription (`tkPlaceSign`).

import
  std/[json, options, strformat, strutils, tables],
  ./[creative_common, nav, types, yard]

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
      # #285: resolve the stick cost first so species selection sees the full plank need.
      var needSticks = max(0, 1 - haveSticks)
      if needSticks > 0:
        for c in task.chests:
          let avail = c.items.getOrDefault("stick")
          if avail > 0:
            task.withdrawQueue.add (c.pos, "stick", 1)
            needSticks = 0
            break
      let needPlanks = 6 + (if needSticks > 0: 2 else: 0)
      # Pick a wood species that actually has enough planks/logs across inventory + chests.
      if havePlanks + haveLogs * 4 < needPlanks:
        for species in ["spruce", "oak", "birch", "dark_oak", "jungle", "acacia"]:
          var tot = view.countCarried(species & "_planks") + view.countCarried(species & "_log") * 4
          for c in task.chests:
            tot += c.items.getOrDefault(species & "_planks") + c.items.getOrDefault(species & "_log") * 4
          if tot >= needPlanks:
            wood = species
            planksItem = species & "_planks"
            havePlanks = view.countCarried(planksItem)
            haveLogs = view.countCarried(species & "_log")
            break
      let logItem = wood & "_log"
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
    let cands = findSortedBlockPositions(reply, view)
    if cands.len > 0:
      task.candidates = cands
      task.candidateIdx = 0
      task.tablePos = some(cands[0])
      let tp = cands[0]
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
        (0, -1, 0), (0, -2, 0), (0, -3, 0),
        (1, -1, 0), (-1, -1, 0), (0, -1, 1), (0, -1, -1),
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
        let belowName = (let b = blocks.getOrDefault((p.x, p.y - 1, p.z)); if b == "": "air" else: b)
        let atName = (let a = blocks.getOrDefault((p.x, p.y, p.z)); if a == "": "air" else: a)
        let aboveName = (let u = blocks.getOrDefault((p.x, p.y + 1, p.z)); if u == "": "air" else: u)
        task.message = &"Couldn't place sign at ({p.x},{p.y},{p.z})—no clear open spot with overhead headroom nearby (below={belowName}, at={atName}, above={aboveName}). Walk to open ground or pick clear coordinates."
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
      # #285: re-point navigation at the next queued chest so later withdrawals don't all drop.
      if task.withdrawQueue.len > 0:
        let nw = task.withdrawQueue[0]
        task.nav = initNav(nw.pos.x.float64 + 0.5, nw.pos.y.float64, nw.pos.z.float64 + 0.5, 3.0)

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
      # #262: one unreachable table is not fatal; try the next candidate before giving up.
      if task.candidateIdx + 1 < task.candidates.len:
        inc task.candidateIdx
        let nt = task.candidates[task.candidateIdx]
        task.tablePos = some(nt)
        task.nav = initNav(nt.x.float64 + 0.5, nt.y.float64, nt.z.float64 + 0.5, 3.0)
      else:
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
    let box = &"{p.x - 2},{p.y - 4},{p.z - 2},{p.x + 2},{p.y + 2},{p.z + 2}"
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
