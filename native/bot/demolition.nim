## Survival dismantling tasks, separate from construction and completion review.
import
  std/[algorithm, math, options, strformat, strutils],
  ./[nav, types]

proc isReplaceable*(blockName: string): bool =
  ## Blocks that can be placed into directly without mining.
  blockName in ["", "air", "cave_air", "void_air", "grass", "short_grass", "tall_grass", "fern", "large_fern",
    "snow", "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "oxeye_daisy", "dead_bush",
    "cornflower", "lily_of_the_valley", "pink_petals", "sunflower", "lilac", "rose_bush", "peony"]

proc startDemolish*(task: var BotTask, view: ActorView, minPos, maxPos: BlockPos, recipient: string) =
  ## Dismantle placed building blocks inside a box (leaving natural trees and terrain intact).
  let lo: BlockPos = (min(minPos.x, maxPos.x), min(minPos.y, maxPos.y), min(minPos.z, maxPos.z))
  let hi: BlockPos = (max(minPos.x, maxPos.x), max(minPos.y, maxPos.y), max(minPos.z, maxPos.z))
  task = BotTask(
    kind: tkDemolish,
    status: &"dismantling building at {lo.x}, {lo.y}, {lo.z}",
    startedTick: view.tick,
    deadlineTick: view.tick + 6000,
    buildPhase: bsSurveySite,
    targetPos: lo,
    origin: hi,
    replyRecipient: recipient
  )

proc inBox(p, lo, hi: BlockPos): bool =
  p.x >= lo.x and p.x <= hi.x and p.y >= lo.y and p.y <= hi.y and p.z >= lo.z and p.z <= hi.z

proc handleDemolishReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Parse region blocks to dismantle only building materials (never trees or dirt).
  if kind == "path":
    applyPathReply(task.nav, reply, view.tick)
    return
  if task.buildPhase notin {bsSurveySite, bsVerifyBuild}: return
  var observed: seq[BlockPos]
  try:
    if kind != "region" or reply.startsWith("error:"): raise newException(ValueError, "missing region")
    if reply.len > 0:
      for entry in reply.split(';'):
        let parts = entry.split(',')
        if parts.len != 4: raise newException(ValueError, "bad region row")
        let p: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
        if not p.inBox(task.targetPos, task.origin): raise newException(ValueError, "outside region")
        if isBuildingBlock(parts[3]): observed.add p
  except ValueError:
    task.finished = true
    task.ok = false
    task.message = "Could not verify the dismantling area."
    return
  if task.buildPhase == bsVerifyBuild:
    task.finished = true
    task.ok = observed.len == 0
    task.placedCount = 0
    for p in task.clearCells:
      if p notin observed: inc task.placedCount
    task.message = if task.ok: &"Verified {task.placedCount} building blocks removed."
      else: &"Dismantling incomplete. {observed.len} building blocks remain, first at {observed[0]}."
    return
  task.clearCells = move(observed)
  task.clearIdx = 0
  if task.clearCells.len == 0:
    task.finished = true
    task.ok = true
    task.message = "No building blocks left to dismantle there."
    return
  let botY = floor(view.y).int
  # Break eye-level/above blocks nearest the bot first (frees bot if trapped), then top-down.
  task.clearCells.sort(proc(a, b: BlockPos): int =
    let da = dist3(view.x, view.y + 1.0, view.z, a.x.float64 + 0.5, a.y.float64 + 0.5, a.z.float64 + 0.5)
    let db = dist3(view.x, view.y + 1.0, view.z, b.x.float64 + 0.5, b.y.float64 + 0.5, b.z.float64 + 0.5)
    let aNear = a.y >= botY and da <= 4.0
    let bNear = b.y >= botY and db <= 4.0
    if aNear != bNear: return (if aNear: -1 else: 1)
    result = cmp(b.y, a.y)
    if result != 0: return
    return cmp(da, db)
  )
  let c = task.clearCells[0]
  task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 3.2)
  task.buildPhase = bsClearWalk

proc stepDemolish*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## Advance survival dismantling by one tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = "Dismantling timed out before the final survey."
    return
  if task.waitingQueryId != 0: return

  case task.buildPhase
  of bsSurveySite, bsVerifyBuild:
    let lo = task.targetPos
    let hi = task.origin
    let box = &"{lo.x},{lo.y},{lo.z},{hi.x},{hi.y},{hi.z}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of bsClearWalk:
    if task.clearIdx >= task.clearCells.len:
      task.pickupTicks = 0
      task.buildPhase = bsPickupDrops
      task.status = &"picking up salvaged materials"
      return
    let c = task.clearCells[task.clearIdx]
    let d = dist3(view.x, view.y + EyeHeight, view.z,
      c.x.float64 + 0.5, c.y.float64 + 0.5, c.z.float64 + 0.5)
    if d <= 4.2:
      task.chopTicks = 0
      task.buildPhase = bsClearMine
      return
    if stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.buildPhase = bsClearMine
    elif task.nav.failed:
      if d <= 4.6:
        task.chopTicks = 0
        task.buildPhase = bsClearMine
      else:
        inc task.clearIdx
        if task.clearIdx < task.clearCells.len:
          let nc = task.clearCells[task.clearIdx]
          task.nav = initNav(nc.x.float64 + 0.5, nc.y.float64, nc.z.float64 + 0.5, 3.2)

  of bsClearMine:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsClearWalk
      return
    let stoneTarget = view.hasLook and view.lookBlock in [
      "cobblestone", "mossy_cobblestone", "stone", "stone_bricks", "bricks", "furnace",
      "blast_furnace", "smoker", "obsidian", "cobbled_deepslate", "deepslate_bricks",
      "anvil", "enchanting_table", "iron_bars"
    ]
    let tool = if stoneTarget: view.findBestPickaxe() else: view.findBestAxe()
    if tool >= 0 and tool < 9 and view.selectedSlot != tool:
      input.selectSlot = tool.int8
    elif tool >= 9:
      input.swapFrom = tool.int8
      input.swapTo = 0
    let c = task.clearCells[task.clearIdx]
    aimAt(view, c.x.float64 + 0.5, c.y.float64 + 0.5, c.z.float64 + 0.5, input)
    inc task.chopTicks
    let hitTarget = view.hasLook and view.look == c and not isReplaceable(view.lookBlock)
    let hitBoxBlock = view.hasLook and inBox(view.look, task.targetPos, task.origin) and
      isBuildingBlock(view.lookBlock)
    if hitTarget or hitBoxBlock:
      input.mine = true
      if task.chopTicks > 110:
        inc task.clearIdx
        task.buildPhase = bsClearWalk
    elif task.chopTicks > 5:
      inc task.clearIdx
      if task.clearIdx < task.clearCells.len:
        let nc = task.clearCells[task.clearIdx]
        task.nav = initNav(nc.x.float64 + 0.5, nc.y.float64, nc.z.float64 + 0.5, 3.2)
      task.buildPhase = bsClearWalk

  of bsPickupDrops:
    inc task.pickupTicks
    let cx = (task.targetPos.x + task.origin.x).float64 * 0.5 + 0.5
    let cz = (task.targetPos.z + task.origin.z).float64 * 0.5 + 0.5
    var nearestDist = 1e18
    var targetDrop = none(DropInfo)
    for d in view.drops:
      if dist2(cx, cz, d.x, d.z) <= 10.0:
        let dist = dist3(view.x, view.y, view.z, d.x, d.y, d.z)
        if dist < nearestDist:
          nearestDist = dist
          targetDrop = some(d)
    if targetDrop.isNone or task.pickupTicks > 120:
      task.buildPhase = bsVerifyBuild
      return
    let d = targetDrop.get()
    if dist2(task.nav.targetX, task.nav.targetZ, d.x, d.z) > 0.8 or task.nav.radius == 0:
      task.nav = initNav(d.x, d.y, d.z, 0.8)
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.nav.radius = 0

  else:
    task.buildPhase = bsSurveySite
