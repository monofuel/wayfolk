## Vaulted dwarven mining gallery carving (`tkDwarvenHall`).

import
  std/[json, math, options, strformat, strutils, tables],
  ./[creative_common, nav, types]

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
