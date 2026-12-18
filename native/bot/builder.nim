## Generic survival blueprint builder in Nim.
## Builds house, crafting_building, storage_building, or custom blueprints:
## pulls supplies from ordinary nearby chests, crafts planks/tables/chests/doors,
## automatically harvests nearby trees if short on wood, clears site, places layer by layer.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[blueprints, build_checks, build_supplies, demolition, job_store, nav, types]

export demolition

proc isCropOrFarmBlock(blockName: string): bool =
  ## Farmland and planted crops that a new building must never overwrite.
  blockName in ["farmland", "wheat", "carrots", "potatoes", "beetroots", "sugar_cane",
    "melon_stem", "pumpkin_stem", "attached_melon_stem", "attached_pumpkin_stem",
    "sweet_berry_bush", "nether_wart", "cocoa", "bamboo"]

proc preserveSite(name: string): bool =
  ## Neither planned work nor late changes justify dismantling an unrelated structure.
  isBuildingBlock(name) or isCropOrFarmBlock(name) or name in ["dirt_path","nether_portal",
    "obsidian","cobbled_deepslate","rail","ladder"] or name.endsWith("_rail")

proc chooseOrigin(view: ActorView, explicitX, explicitY, explicitZ: Option[int],
    bp: Blueprint): BlockPos =
  ## Pick a grounded build origin at explicit coordinates or 3 blocks ahead of the actor.
  if explicitX.isSome and explicitY.isSome and explicitZ.isSome:
    return (explicitX.get(), explicitY.get(), explicitZ.get())
  let rad = degToRad(view.yaw.float64)
  let fx = -sin(rad)
  let fz = cos(rad)
  let cx = floor(view.x + fx * 4.5).int - bp.width div 2
  let cz = floor(view.z + fz * 4.5).int - bp.depth div 2
  let cy = floor(view.y).int
  (cx, cy, cz)

proc startBuild*(task: var BotTask, view: ActorView, kind: string,
    explicitX, explicitY, explicitZ: Option[int], recipient: string,
    customBlueprint = none(Blueprint), anchorPlayer = "") =
  ## Start a survival construction task from a named or custom blueprint.
  let wood = view.findAnyWoodPrefix()
  let bp = if customBlueprint.isSome: customBlueprint.get() else: resolveBlueprint(kind, wood)
  let hasExplicit = explicitX.isSome and explicitY.isSome and explicitZ.isSome
  let origin = chooseOrigin(view, explicitX, explicitY, explicitZ, bp)
  let anchorName = anchorPlayer.strip()
  var anchorPos = none(BlockPos)
  if not hasExplicit and anchorName != "":
    for p in view.players:
      if p.name.cmpIgnoreCase(anchorName) == 0:
        anchorPos = some((floor(p.x).int, floor(p.y).int, floor(p.z).int))
        break
  var startPhase = if hasExplicit: bsCheckChests else: bsPickSite
  var startNav: NavState
  var startStatus = if hasExplicit:
    &"planning {bp.name} at {origin.x} {origin.y} {origin.z}"
  else:
    &"picking a flat clear spot for {bp.name}"
  if anchorPos.isSome:
    let ap = anchorPos.get()
    if dist2(view.x, view.z, ap.x.float64 + 0.5, ap.z.float64 + 0.5) > 10.0:
      startPhase = bsApproachAnchor
      startNav = initNav(ap.x.float64 + 0.5, ap.y.float64, ap.z.float64 + 0.5, 5.0)
      startStatus = &"walking over to {anchorName} to pick a build site"
  let buildBudget = if bp.cells.len >= 150: 14400'i64 else: 7200'i64
  task = BotTask(
    kind: tkBuild,
    status: startStatus,
    startedTick: view.tick,
    deadlineTick: view.tick + buildBudget,
    nav: startNav,
    buildPhase: startPhase,
    buildHasExplicitOrigin: hasExplicit,
    buildAnchorPlayer: anchorName,
    buildAnchorPos: anchorPos,
    buildFacing: 0,
    siteTileIdx: 0,
    buildingKind: bp.name,
    blueprint: bp,
    origin: origin,
    woodPrefix: wood,
    replyRecipient: recipient
  )

  # A later request for this same site must not clear the partial shell.
  if hasExplicit and customBlueprint.isNone and not view.nonOverworld:
    let raw = unfinishedPlan(task.siteKey(view.name))
    if raw.len > 0:
      try:
        if not task.reviewDesign(parseJson(raw)):
          task.stopBuild("Unrecognized unfinished design.")
      except ValueError:
        task.stopBuild("Cannot read the unfinished design.")

proc startBuildNear*(task: var BotTask, view: ActorView, kind: string,
    ax, ay, az: int, recipient: string) =
  ## Start a survival build anchored near a target world coordinate (using smart site picking).
  startBuild(task, view, kind, none(int), none(int), none(int), recipient)
  task.buildAnchorPos = some((ax, ay, az))
  if dist2(view.x, view.z, ax.float64 + 0.5, az.float64 + 0.5) > 10.0:
    task.buildPhase = bsApproachAnchor
    task.nav = initNav(ax.float64 + 0.5, ay.float64, az.float64 + 0.5, 5.0)
    task.status = &"walking to {ax}, {ay}, {az} to pick a build site"

proc isHazardFluid(name: string): bool =
  ## Identify water/lava/crop blocks that shouldn't be built on top of.
  name in ["water", "lava", "flowing_water", "flowing_lava", "ice", "farmland", "wheat", "carrots", "potatoes", "beetroots"]

proc isTreeTrunk(name: string): bool =
  ## Identify solid natural tree trunks/roots so buildings never clip standing trees.
  name.endsWith("_log") or name.endsWith("_wood") or name.endsWith("_stem") or
    name in ["mangrove_roots", "muddy_mangrove_roots"]

proc isSoftFoliage(name: string): bool =
  ## Identify hanging leaves, vines, or bamboo that can be cleared cleanly on swamp/forest sites.
  name.endsWith("_leaves") or name in ["vine", "bamboo"]

proc isTreeBlock(name: string): bool =
  ## Identify natural tree trunks, leaves, roots, and vines so buildings prefer tree-free clearings first.
  isTreeTrunk(name) or isSoftFoliage(name)

proc isRoadSurface(name: string): bool =
  ## Also avoid potential gravel-track margins in natural terrain.
  roadTile(name) or name in ["coarse_dirt","andesite"]

proc isOpenRoad(blocks: Table[BlockPos, string], x, y, z: int): bool =
  ## True when (x, y, z) is a road/path surface with 2 blocks of open headroom above it.
  let b = blocks.getOrDefault((x, y, z))
  if not isRoadSurface(b): return false
  let a1 = blocks.getOrDefault((x, y + 1, z))
  let a2 = blocks.getOrDefault((x, y + 2, z))
  (a1 == "" or isReplaceable(a1)) and (a2 == "" or isReplaceable(a2))

proc anchorCoords(task: BotTask, view: ActorView): BlockPos =
  ## Resolve the build anchor: saved player spot, live player spot, or bot position.
  if task.buildAnchorPos.isSome:
    return task.buildAnchorPos.get()
  if task.buildAnchorPlayer != "":
    for p in view.players:
      if p.name.cmpIgnoreCase(task.buildAnchorPlayer) == 0:
        return (floor(p.x).int, floor(p.y).int, floor(p.z).int)
  (floor(view.x).int, floor(view.y).int, floor(view.z).int)

proc groundAt(blocks: Table[BlockPos, string], x, z, ay: int): Option[int] =
  ## Find highest solid ground Y at (x, z) within [ay-4 .. ay+4].
  for y in countdown(ay + 4, ay - 4):
    let b = blocks.getOrDefault((x, y, z))
    if b != "" and not isReplaceable(b) and not isTreeBlock(b):
      return some(y)

iterator siteOrigins(ax, az, width, depth: int): tuple[x,z:int] =
  ## Keep the checked footprint within the tiled survey.
  for x in ax-13..ax+13-width:
    for z in az-13..az+13-depth:
      yield (x,z)

proc pickFlatClearSite(task: var BotTask, view: ActorView) =
  ## Score candidate footprints and facings around the anchor, avoiding trees/buildings/water
  ## and attaching the entrance to any nearby road (or facing the requesting player).
  let blocks = task.siteBlocks
  let anchor = anchorCoords(task, view)
  let (ax, ay, az) = anchor
  let baseBp = task.blueprint

  var bestScore = 1e18
  var bestOrigin = task.origin
  var bestFacing = 0
  var bestRoadConn: seq[BlockPos]
  var foundAny = false

  # Prefer flat, roomy spots with a 2-block gap from existing buildings (eliminates awkward
  # 1-block dead-end alleys and floating slope corners), relaxing slope/margin only when needed.
  for (maxSlope, allowFoliage, margin) in [(0, false, 2), (1, false, 2), (1, false, 1), (2, false, 1), (2, true, 1)]:
    if foundAny: break
    for turn in 0..ord(baseBp.width != baseBp.depth):
      let
        w = if turn == 0: baseBp.width else: baseBp.depth
        d = if turn == 0: baseBp.depth else: baseBp.width
      for (ox,oz) in siteOrigins(ax,az,w,d):
        var blocked = false
        var minGround = 99999
        var maxGround = -99999
        var clearPenalty = 0
        # Reject footprint + margin touching existing buildings, crops, or tree trunks,
        # never build on or blocking an existing road/slab, and keep a 3-block clearance
        # in front of any existing building's doors/gates so no doorway is ever walled off!
        let checkM = max(margin, 3)
        for dx in -checkM .. (w - 1 + checkM):
          if blocked: break
          for dz in -checkM .. (d - 1 + checkM):
            let inside = dx in 0 ..< w and dz in 0 ..< d
            let inMargin = dx in -margin .. (w - 1 + margin) and dz in -margin .. (d - 1 + margin)
            for y in (ay - 3) .. (ay + 6):
              let b = blocks.getOrDefault((ox + dx, y, oz + dz))
              if b == "": continue
              if b.endsWith("_door") or b.endsWith("_fence_gate"):
                blocked = true
                break
              if not inMargin: continue
              if (isBuildingBlock(b) and b != "torch") or isCropOrFarmBlock(b) or isTreeTrunk(b):
                blocked = true
                break
              if isSoftFoliage(b):
                if not allowFoliage:
                  blocked = true
                  break
                elif inside:
                  inc clearPenalty
              if inside and (isHazardFluid(b) or isOpenRoad(blocks, ox + dx, y, oz + dz) or b.endsWith("_slab")):
                blocked = true
                break
              if (not inside) and (b.endsWith("_slab") or isOpenRoad(blocks, ox + dx, y, oz + dz)):
                # Keep a 1-block road clearance around footprints so buildings/walls never block or sit on half-slab roads!
                if dx in -1 .. w and dz in -1 .. d:
                  blocked = true
                  break
        if blocked: continue

        for dx in 0 ..< w:
          for dz in 0 ..< d:
            let ground = groundAt(blocks, ox + dx, oz + dz, ay)
            if ground.isNone:
              blocked = true
              break
            let gy = ground.get()
            minGround = min(minGround, gy)
            maxGround = max(maxGround, gy)
            if gy > ay:
              clearPenalty += gy - ay
            if isHazardFluid(blocks.getOrDefault((ox + dx, gy, oz + dz))) or
                isCropOrFarmBlock(blocks.getOrDefault((ox + dx, gy, oz + dz))):
              blocked = true
        if blocked: continue

        let slope = maxGround - minGround
        if slope > maxSlope: continue
        let originY = maxGround + 1
        let cx = ox.float64 + w.float64 * 0.5
        let cz = oz.float64 + d.float64 * 0.5
        let dPlayer = dist2(ax.float64, az.float64, cx, cz)
        # Prefer 3..9 blocks from where the player is standing (not right on top of them).
        let distPen = if dPlayer < 3.0: (3.0 - dPlayer) * 10.0 else: dPlayer * 1.2

        # Score all 4 entrance orientations (0=N, 1=E, 2=S, 3=W).
        for facing in 0 .. 3:
          if w != d and facing mod 2 != turn: continue
          if baseBp.name == "fishing_pier" and not blocks.fishingShore((ox,originY,oz),facing): continue
          let rotBp = rotateBlueprint(baseBp, facing)
          var apronBad = false
          for (adx, adz) in entranceApron(rotBp, facing):
            let wx = ox + adx
            let wz = oz + adz
            let gy = groundAt(blocks, wx, wz, ay).get(low(int))
            # Entrance apron must be at least at maxGround (never below it!) so the doorway threshold
            # (originY + 1 = maxGround + 2) is always reachable in <=1 jump, never 2-3 blocks up a wall!
            if gy < maxGround or gy > maxGround + 1 or isHazardFluid(blocks.getOrDefault((wx, gy, wz))) or
                isCropOrFarmBlock(blocks.getOrDefault((wx, gy, wz))):
              apronBad = true
              break
            for y in originY .. (originY + 3):
              let b = blocks.getOrDefault((wx, y, wz))
              if (isBuildingBlock(b) and b != "torch") or isTreeTrunk(b) or isHazardFluid(b) or isCropOrFarmBlock(b) or
                  ((not allowFoliage) and isSoftFoliage(b)):
                apronBad = true
                break
            if apronBad: break
          if apronBad: continue

          # Check if a road sits in a 5-wide cone (perp in -2..2, step in 1..10) out from the entrance,
          # aligning doors cleanly toward nearby roads instead of facing away from them!
          let ec = entranceCenter(rotBp, facing)
          let ed = entranceDir(facing)
          let perpX = -ed.dz
          let perpZ = ed.dx
          var roadBonus = 0.0
          var conn: seq[BlockPos]
          for step in 1 .. 10:
            var hitRoad = false
            var directHit = false
            for perp in [0, -1, 1, -2, 2]:
              let rx = ox + ec.dx + ed.dx * step + perpX * perp
              let rz = oz + ec.dz + ed.dz * step + perpZ * perp
              for ry in (maxGround - 1) .. (maxGround + 1):
                if isOpenRoad(blocks, rx, ry, rz):
                  hitRoad = true
                  if perp == 0: directHit = true
                  break
              if directHit: break
            if hitRoad:
              roadBonus = (if directHit: -95.0 else: -60.0) + step.float64 * 4.0
              if directHit:
                for s in 1 ..< step:
                  let cx = ox + ec.dx + ed.dx * s
                  let cz = oz + ec.dz + ed.dz * s
                  conn.add (cx, maxGround, cz)
                  if s <= 2:
                    conn.add (cx + perpX, maxGround, cz + perpZ)
              break

          # When no road is visible, prefer the settlement over a temporary anchor.
          let home = task.buildHome.get(anchor)
          let toHomeX = home.x.float64 - cx
          let toHomeZ = home.z.float64 - cz
          let toLen = max(0.01, sqrt(toHomeX * toHomeX + toHomeZ * toHomeZ))
          let faceDot = (toHomeX / toLen) * ed.dx.float64 + (toHomeZ / toLen) * ed.dz.float64
          let faceBonus = if roadBonus < 0.0: 0.0 else: -faceDot * 12.0

          let score = slope.float64 * 22.0 + clearPenalty.float64 * 2.5 + distPen + roadBonus + faceBonus
          if score < bestScore:
            bestScore = score
            bestOrigin = (ox, originY, oz)
            bestFacing = facing
            bestRoadConn = conn
            foundAny = true

  if foundAny:
    task.origin = bestOrigin
    task.buildFacing = bestFacing
    task.blueprint = rotateBlueprint(baseBp, bestFacing)
    task.roadConnector = bestRoadConn
  else:
    # Never blindly stamp a building on top of crops, water, trees, or a hillside!
    task.siteBlocks.clear()
    task.finished = true
    task.ok = false
    task.message = &"I couldn't find a flat, clear spot nearby for the {baseBp.name} around {ax},{ay},{az} without hitting trees, water, buildings, or crops."
    return
  task.siteBlocks.clear()
  let facingName = ["north", "east", "south", "west"][task.buildFacing mod 4]
  task.status = &"planning {task.blueprint.name} at {task.origin.x} {task.origin.y} {task.origin.z} facing {facingName}"
  task.buildPhase = bsCheckChests

proc siteSurvey(task: BotTask, view: ActorView): BotQueryReq =
  ## Use identical bounds for the initial masonry budget and pre-placement check.
  let
    o = task.origin
    bp = task.blueprint
    ed = entranceDir(task.buildFacing)
    minX = o.x + min(0, ed.dx * 2)
    maxX = o.x + bp.width - 1 + max(0, ed.dx * 2)
    minZ = o.z + min(0, ed.dz * 2)
    maxZ = o.z + bp.depth - 1 + max(0, ed.dz * 2)
    floorY = if view.nonOverworld: 0 else: -64
    depth = if task.buildingKind == "fortress_wall": min(WallDepth,o.y-floorY) else: 1
  BotQueryReq(kind:"region", payload: &"{minX},{o.y-depth},{minZ},{maxX},{o.y+bp.height-1},{maxZ}")

proc readSite(reply: string, terrain: var Table[BlockPos,string]): bool =
  ## A malformed survey cannot be interpreted as empty space.
  if reply.len == 0 or reply.startsWith("error:"): return false
  try:
    for entry in reply.split(';'):
      let parts = entry.split(',')
      if parts.len != 4 or parts[3].len == 0: return false
      let p: BlockPos = (parseInt(parts[0]),parseInt(parts[1]),parseInt(parts[2]))
      if p in terrain: return false
      terrain[p] = parts[3]
    return true
  except ValueError: return false

proc handleBuildReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Process one async query reply for the active construction job.
  if kind == "path" and task.buildPhase != bsStreet:
    applyPathReply(task.nav, reply, view.tick)
    return

  case task.buildPhase
  of bsPickSite:
    # A valid loaded tile entirely above a lake/valley returns "" (all air),
    # whereas unloaded chunks return "error: chunk unavailable".
    if kind != "region" or reply.startsWith("error:") or (reply.len > 0 and not readSite(reply, task.siteBlocks)):
      task.stopBuild("Missing footprint survey.")
      return
    inc task.siteTileIdx
    if task.siteTileIdx >= 4:
      pickFlatClearSite(task, view)

  of bsCheckChests:
    if task.buildingKind == "fortress_wall" and task.siteBlocks.len == 0:
      if kind != "region" or not readSite(reply,task.siteBlocks):
        task.stopBuild("Missing wall terrain survey.")
      return
    task.chests.setLen(0)
    try:
      let doc = parseJson(reply)
      if doc{"ok"}.getBool() and doc{"chests"} != nil and doc["chests"].kind == JArray:
        for c in doc["chests"]:
          let pos: BlockPos = (c{"x"}.getInt(), c{"y"}.getInt(), c{"z"}.getInt())
          if dist3(view.x, view.y, view.z, pos.x.float64, pos.y.float64, pos.z.float64) > 64.0:
            continue
          var info = ChestInfo(pos: pos)
          if c{"items"} != nil and c["items"].kind == JObject:
            for k, v in c["items"].pairs:
              info.items[k] = v.getInt()
          task.chests.add info
    except CatchableError:
      discard
    planSupplies(task, view)

  of bsWithdraw:
    if task.withdrawQueue.len > 0:
      if task.withdrawQueue[0].count > 64:
        task.withdrawQueue[0].count -= 64
        return
      task.withdrawQueue.delete(0)
    if task.withdrawQueue.len > 0:
      let nextW = task.withdrawQueue[0]
      task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      task.buildPhase = bsWalkChest
    elif task.craftQueue.len > 0:
      task.buildPhase = bsFindTable
    else:
      task.buildPhase = bsSurveySite

  of bsFindTable:
    var best: Option[BlockPos]
    var bestD = 1e9
    try:
      let doc = parseJson(reply)
      if doc{"rows"} != nil and doc["rows"].kind == JArray:
        for b in doc["rows"]:
          let p: BlockPos = (b{"x"}.getInt(), b{"y"}.getInt(), b{"z"}.getInt())
          let d = dist2(view.x, view.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
          if d < bestD:
            bestD = d
            best = some(p)
    except CatchableError:
      discard
    if best.isSome:
      task.tablePos = best
      let tp = best.get()
      task.nav = initNav(tp.x.float64 + 0.5, tp.y.float64, tp.z.float64 + 0.5, 3.0)
      task.buildPhase = bsWalkTable
    else:
      task.buildPhase = bsCraftMissing

  of bsSurveySite:
    var existing: Table[BlockPos, string]
    if kind != "region" or not readSite(reply,existing):
      task.stopBuild("Site and support survey unavailable.")
      return
    if task.buildingKind == "fishing_pier" and not task.restoring and
        not existing.fishingShore(task.origin,task.buildFacing):
      task.stopBuild("No safe bank with open casting water at this pier.")
      return
    for p,b in existing:
      if p.x-task.origin.x in 0..<task.blueprint.width and
          p.z-task.origin.z in 0..<task.blueprint.depth and p.y in task.origin.y-1..task.origin.y and
          (b in ["rail","dirt_path","farmland"] or b.endsWith("_rail") or
           b.endsWith("_slab") or b.endsWith("_stairs")):
        var matches = false
        for cell in task.blueprint.cells:
          if cell.item == b and (cell.dx,cell.dy,cell.dz) ==
              (p.x-task.origin.x,p.y-task.origin.y,p.z-task.origin.z): matches = true
        if matches: continue
        task.stopBuild(&"Keep {b} clear at {p.x},{p.y},{p.z}.")
        return
    task.clearCells.setLen(0)
    task.clearIdx = 0
    if task.buildingKind == "fortress_wall":
      let current = task.wallBase(existing)
      if task.finished: return
      var planned: seq[BlueprintCell]
      for cell in task.blueprint.cells:
        if cell.dy < 0: planned.add cell
      if planned.len != current.len:
        task.stopBuild("Wall foundation depth changed.")
        return
      for cell in current:
        if cell notin planned:
          task.stopBuild("Wall support moved during gathering.")
          return
    for dy in 1 ..< task.blueprint.height:
      for dx in 0 ..< task.blueprint.width:
        for dz in 0 ..< task.blueprint.depth:
          let p: BlockPos = (task.origin.x + dx, task.origin.y + dy, task.origin.z + dz)
          let b = existing.getOrDefault(p)
          if b != "" and not isReplaceable(b):
            # Don't clear blocks that already match the blueprint cell.
            var matches = false
            for cell in task.blueprint.cells:
              if cell.dx == dx and cell.dz == dz and
                  (cell.dy == dy or (cell.item.endsWith("_door") and cell.dy+1 == dy)) and
                  (cell.item == b or (cell.item == "torch" and b == "wall_torch")):
                matches = true
                break
            if not matches:
              if preserveSite(b):
                task.stopBuild(&"Existing {b} at {p.x},{p.y},{p.z} conflicts with the plan.")
                return
              task.clearCells.add p
    # Also clear the 2-block entrance apron (dy = 1..3) so nothing blocks the doorway.
    for (adx, adz) in entranceApron(task.blueprint, task.buildFacing):
      for dy in 1 .. 3:
        let p: BlockPos = (task.origin.x + adx, task.origin.y + dy, task.origin.z + adz)
        let b = existing.getOrDefault(p)
        if b != "" and not isReplaceable(b) and not preserveSite(b) and not isHazardFluid(b):
          task.clearCells.add p
    # Fill 1-block slope gaps directly underneath the floor (dy = -1) without stealing planks needed for walls/roof.
    var foundations: seq[BlueprintCell]
    for dx in 0 ..< task.blueprint.width:
      if task.buildingKind == "fortress_wall": break
      for dz in 0 ..< task.blueprint.depth:
        let below: BlockPos = (task.origin.x + dx, task.origin.y - 1, task.origin.z + dz)
        let b = existing.getOrDefault(below)
        if b == "" or isReplaceable(b) or isHazardFluid(b):
          foundations.add BlueprintCell(dx: dx, dy: -1, dz: dz, item: "")
    if foundations.len > 0:
      let planks = task.woodPrefix & "_planks"
      let bpPlanks = materialCounts(task.blueprint).getOrDefault(planks)
      var fillerItem = ""
      if view.countCarried("dirt") >= foundations.len: fillerItem = "dirt"
      elif view.countCarried("cobblestone") >= foundations.len: fillerItem = "cobblestone"
      elif view.countCarried(planks) >= bpPlanks + foundations.len: fillerItem = planks
      elif view.countCarried("dirt") > 0: fillerItem = "dirt"
      elif view.countCarried("cobblestone") > 0: fillerItem = "cobblestone"
      if fillerItem != "":
        for i in 0 ..< foundations.len:
          foundations[i].item = fillerItem
        task.blueprint.cells = foundations & task.blueprint.cells
    if task.roadConnector.len > 0:
      var pathItem = ""
      if view.countCarried("cobblestone") >= task.roadConnector.len: pathItem = "cobblestone"
      elif view.countCarried(task.woodPrefix & "_planks") > materialCounts(task.blueprint).getOrDefault(task.woodPrefix & "_planks") + task.roadConnector.len:
        pathItem = task.woodPrefix & "_planks"
      if pathItem != "":
        for rp in task.roadConnector:
          let b = existing.getOrDefault(rp)
          let belowB = existing.getOrDefault((rp.x, rp.y - 1, rp.z))
          # Never place floating connector blocks on top of half-height slabs or over air!
          if not isRoadSurface(b) and not b.endsWith("_slab") and not belowB.endsWith("_slab") and
              belowB != "" and not isReplaceable(belowB):
            task.blueprint.cells.add BlueprintCell(
              dx: rp.x - task.origin.x,
              dy: rp.y - task.origin.y,
              dz: rp.z - task.origin.z,
              item: pathItem
            )
    # Verify we actually carry required structural materials BEFORE placing a single block,
    # so we never build a half-finished floating shell (like a pier missing corner pillars/roof planks!).
    let reqMap = materialCounts(task.blueprint)
    for item, req in reqMap:
      if item in ["torch", "wall_torch", "furnace", "bookshelf"]: continue
      var alreadyPlaced = 0
      for cell in task.blueprint.cells:
        if cell.item == item:
          let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
          if existing.getOrDefault(p) == item: inc alreadyPlaced
      let needNow = req - alreadyPlaced
      let haveNow = view.countCarried(item)
      if needNow > 0 and haveNow < needNow:
        task.finished = true
        task.ok = false
        task.message = &"I need {needNow} {item} to finish the {task.buildingKind} (only carrying {haveNow})—not starting a partial build."
        return
    # Add a clean exterior entry step outside the doorway when the building floor (dy=0) sits above outside ground.
    if task.buildingKind != "nether_portal" and task.buildingKind != "pasture":
      let ec = entranceCenter(task.blueprint, task.buildFacing)
      let ed = entranceDir(task.buildFacing)
      let stepPos: BlockPos = (task.origin.x + ec.dx + ed.dx, task.origin.y, task.origin.z + ec.dz + ed.dz)
      let belowStep = existing.getOrDefault((stepPos.x, stepPos.y - 1, stepPos.z))
      let atStep = existing.getOrDefault(stepPos)
      if isReplaceable(atStep) and belowStep != "" and not isReplaceable(belowStep) and
          not belowStep.endsWith("_slab") and not isHazardFluid(belowStep):
        var stepMat = ""
        if view.countCarried("cobblestone") > reqMap.getOrDefault("cobblestone"): stepMat = "cobblestone"
        elif view.countCarried(task.woodPrefix & "_planks") > reqMap.getOrDefault(task.woodPrefix & "_planks"):
          stepMat = task.woodPrefix & "_planks"
        if stepMat == "":
          for cell in task.blueprint.cells:
            if cell.item.endsWith("_door"):
              task.stopBuild("Need one more cobblestone or plank for the entrance landing.")
              return
        if stepMat != "":
          task.blueprint.cells.insert(BlueprintCell(
            dx: stepPos.x - task.origin.x, dy: 0, dz: stepPos.z - task.origin.z, item: stepMat
          ), 0)
    task.placeIdx = 0
    task.placedCount = 0
    task.placeRetries = 0
    if task.clearCells.len > 0:
      let c = task.clearCells[0]
      task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 3.2)
      task.buildPhase = bsClearWalk
      task.status = &"clearing build site for {task.buildingKind}"
    else:
      task.chopTicks = 0
      task.buildPhase = bsPlaceWalk
      task.status = &"building {task.buildingKind}"

  of bsPlaceBlock:
    var ok = false
    try:
      let doc = parseJson(reply)
      ok = doc{"ok"}.getBool()
    except CatchableError:
      discard
    if ok:
      if task.placedCount == 0 and not view.nonOverworld:
        saveUnfinishedPlan(task.siteKey(view.name), $task.buildSnapshot())
      inc task.placedCount
      inc task.placeIdx
      task.placeRetries = 0
    else:
      inc task.placeRetries
      if task.placeRetries >= 3:
        task.beginReview()
        return
      else:
        # Force a closer reposition instead of retrying from an out-of-reach spot.
        task.nav.radius = 0
    task.buildPhase = bsPlaceWalk

  of bsVerifyBuild: task.reviewReply(view,reply)
  of bsOpenEntry, bsCloseEntry, bsReadEntry, bsReadLintel, bsReadLight, bsStreet:
    task.entryReply(reply)
    if task.finished and task.ok and not view.nonOverworld:
      saveUnfinishedPlan(task.siteKey(view.name), "")
  else: discard

proc standingSpotFor(origin: BlockPos, bp: Blueprint, cell: BlueprintCell, facing: int): tuple[x, y, z: float64] =
  ## Pick a close, reachable standing point so every wall, chest, roof, and portal cell stays inside 4.2-block reach.
  let tx = origin.x + cell.dx
  let tz = origin.z + cell.dz
  var sx = tx.float64 + 0.5
  var sz = tz.float64 + 0.5
  if bp.name == "nether_portal":
    # Stand clearly in front of the frame (never on the dz=1 frame row itself) while keeping dy=5 inside 4.1 reach.
    let ec = entranceCenter(bp, facing)
    let ed = entranceDir(facing)
    sx = (origin.x + ec.dx).float64 + 0.5 + ed.dx.float64 * 1.1
    sz = (origin.z + ec.dz).float64 + 0.5 + ed.dz.float64 * 1.1
    return (sx, float64(origin.y + 1), sz)
  if cell.item.endsWith("_door"):
    let ed = entranceDir(facing)
    sx = tx.float64 + 0.5 + ed.dx.float64 * 1.8
    sz = tz.float64 + 0.5 + ed.dz.float64 * 1.8
  elif cell.dy >= 4 and bp.width >= 5 and bp.depth >= 5:
    # High roof / battlement / pyramid apex / monument crown cells: stand inside or on the plinth/floor
    # (feet at origin.y + 1, eyes at origin.y + 2.62) so dy=4..5 stays within ~3.5-block reach!
    if cell.dy >= 1 and bp.width <= 5 and bp.depth <= 5:
      # On 5x5 buildings, the center aisle (2.5, 1, 2.5) stays clear of wall-mounted chests/furnaces
      # and reaches every dy=4..5 roof cell (max 3.40 blocks from eyes).
      return (origin.x.float64 + 2.5, float64(origin.y + 1), origin.z.float64 + 2.5)
    sx = clamp(tx.float64 + 0.5, origin.x.float64 + 1.5, (origin.x + bp.width).float64 - 1.5)
    sz = clamp(tz.float64 + 0.5, origin.z.float64 + 1.5, (origin.z + bp.depth).float64 - 1.5)
    return (sx, float64(origin.y + 1), sz)
  elif cell.dz <= 0: sz = origin.z.float64 - 1.1
  elif cell.dz >= bp.depth - 1: sz = (origin.z + bp.depth).float64 + 1.1
  elif cell.dx <= 0: sx = origin.x.float64 - 1.1
  elif cell.dx >= bp.width - 1: sx = (origin.x + bp.width).float64 + 1.1
  else:
    # Interior cell (floor, furniture, interior roof): stand cleanly inside the room near the cell
    # without stepping on top of dy=0..1 cells we are about to place.
    sx = clamp(tx.float64 + 0.5, origin.x.float64 + 1.5, (origin.x + bp.width).float64 - 1.5)
    sz = clamp(tz.float64 + 0.5, origin.z.float64 + 1.5, (origin.z + bp.depth).float64 - 1.5)
    if cell.dy <= 1 and abs(sx - (tx.float64 + 0.5)) < 1.0 and abs(sz - (tz.float64 + 0.5)) < 1.0:
      if cell.dx <= bp.width div 2:
        sx = min((origin.x + bp.width).float64 - 1.5, tx.float64 + 2.0)
      else:
        sx = max(origin.x.float64 + 1.5, tx.float64 - 1.0)
    if cell.dy >= 1 and bp.width <= 5 and bp.depth <= 5:
      let ec = entranceCenter(bp, facing)
      let ed = entranceDir(facing)
      sx = (origin.x + ec.dx).float64 + 0.5 - ed.dx.float64 * 1.0
      sz = (origin.z + ec.dz).float64 + 0.5 - ed.dz.float64 * 1.0
  (sx, float64(origin.y + (if cell.dy >= 2: 1 else: 0)), sz)

proc stepBuild*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq], itemIds: Table[string, int32]) =
  ## Advance blueprint construction by one game tick.
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.stopBuild(&"Time limit reached after {task.placedCount} placements.")
    return
  if task.waitingQueryId != 0: return

  case task.buildPhase
  of bsApproachAnchor:
    if stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.siteTileIdx = 0
      task.siteBlocks.clear()
      task.buildPhase = bsPickSite
      task.status = &"picking a flat clear spot for {task.buildingKind}"

  of bsPickSite:
    let (ax, ay, az) = anchorCoords(task, view)
    # Query 4 tiles (each <= 15 per side, safely under Queries.MAX_REGION_SIDE = 16)
    # to inspect the full 31x11x31 neighborhood around the player/anchor.
    var x1, x2, z1, z2: int
    case task.siteTileIdx
    of 0:
      x1 = ax - 15; x2 = ax; z1 = az - 15; z2 = az
    of 1:
      x1 = ax + 1; x2 = ax + 15; z1 = az - 15; z2 = az
    of 2:
      x1 = ax - 15; x2 = ax; z1 = az + 1; z2 = az + 15
    else:
      x1 = ax + 1; x2 = ax + 15; z1 = az + 1; z2 = az + 15
    let box = &"{x1},{ay - 4},{z1},{x2},{ay + 6},{z2}"
    outQuery = some(BotQueryReq(kind: "region", payload: box, radius: 0))

  of bsCheckChests:
    if task.buildingKind == "fortress_wall" and task.siteBlocks.len == 0:
      outQuery = some(task.siteSurvey(view))
    else:
      outQuery = some(BotQueryReq(kind: "craftIngredients", payload: "{}", radius: 0))

  of bsGatherWood:
    # Sub-phase: chop trees until we have enough logs, then re-plan supplies.
    let gained = max(0, view.countCarried("*_log") - task.startLogs)
    if gained >= task.logsWanted:
      task.subHarvest = false
      let wood = view.findAnyWoodPrefix()
      let isCustomBp = task.buildingKind == "custom" or task.buildingKind.startsWith("ascii:")
      if not isCustomBp and wood != task.woodPrefix:
        task.woodPrefix = wood
        task.blueprint = rotateBlueprint(resolveBlueprint(task.buildingKind, wood), task.buildFacing)
      task.buildPhase = bsCheckChests
      return
    # Handled by runner delegating to forestry when subHarvest == true.
    discard

  of bsWalkChest:
    if task.withdrawQueue.len == 0:
      task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite
      return
    if stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsWithdraw
    elif task.nav.failed:
      task.withdrawQueue.delete(0)
      if task.withdrawQueue.len > 0:
        let nextW = task.withdrawQueue[0]
        task.nav = initNav(nextW.pos.x.float64 + 0.5, nextW.pos.y.float64, nextW.pos.z.float64 + 0.5, 3.0)
      else:
        task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite

  of bsWithdraw:
    if task.withdrawQueue.len == 0:
      task.buildPhase = if task.craftQueue.len > 0: bsFindTable else: bsSurveySite
      return
    let w = task.withdrawQueue[0]
    aimAt(view, w.pos.x.float64 + 0.5, w.pos.y.float64 + 0.5, w.pos.z.float64 + 0.5, input)
    let req = %*{
      "action": "transfer", "direction": "withdraw",
      "x": w.pos.x, "y": w.pos.y, "z": w.pos.z,
      "item": "minecraft:" & w.item, "count": min(64, w.count)
    }
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bsFindTable:
    if task.craftQueue.len == 0:
      task.buildPhase = bsSurveySite
      return
    outQuery = some(BotQueryReq(kind: "findBlocks", payload: "crafting_table", radius: 14))

  of bsWalkTable:
    if task.tablePos.isNone:
      task.buildPhase = bsCraftMissing
      return
    let tp = task.tablePos.get()
    let d = dist3(view.x, view.y + EyeHeight, view.z, tp.x.float64 + 0.5, tp.y.float64 + 0.5, tp.z.float64 + 0.5)
    if d <= 3.8 or stepNav(view, task.nav, input, outQuery):
      task.buildPhase = bsCraftMissing
    elif task.nav.failed:
      task.tablePos = none(BlockPos)
      task.buildPhase = bsCraftMissing

  of bsCraftMissing:
    if task.craftQueue.len == 0:
      task.buildPhase = bsSurveySite
      return
    let step = task.craftQueue[0]
    # Ensure a crafting table is placed nearby if this item needs 3x3 crafting.
    let needsTable = step.item in ["chest", "furnace", "paper", "bookshelf", "enchanting_table",
        "copper_block", "rail", "powered_rail"] or
      step.item.endsWith("_door") or step.item.endsWith("_fence") or
      step.item.endsWith("_fence_gate") or step.item.endsWith("_sign") or step.item.endsWith("_boat") or
      step.item.endsWith("_slab") or step.item.endsWith("_stairs")
    if needsTable and task.tablePos.isNone:
      let reservedTables = materialCounts(task.blueprint).getOrDefault("crafting_table")
      if view.countCarried("crafting_table") <= reservedTables:
        let id = itemIds.getOrDefault("crafting_table", 0)
        if id > 0 and view.countCarried("*_planks") >= 4:
          input.craft = true
          input.craftItem = id
          return
        # No crafting table reachable and no planks to craft one — skip this 3x3 craft item instead of spinning.
        task.craftQueue.delete(0)
        return
      # Place a temporary crafting table next to the bot (keeping any table needed for the blueprint).
      let tp: BlockPos = (floor(view.x).int + 1, floor(view.y).int, floor(view.z).int)
      task.tablePos = some(tp)
      let req = %*{"action": "placeBlock", "x": tp.x, "y": tp.y, "z": tp.z, "item": "crafting_table"}
      outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))
      return
    # Craft one batch per tick using FolkPlayer's direct ActionCraft (handles 2x2 and nearby 3x3).
    let id = itemIds.getOrDefault(step.item, 0)
    if id > 0:
      input.craft = true
      input.craftItem = id
    dec task.craftQueue[0].count
    if task.craftQueue[0].count <= 0:
      task.craftQueue.delete(0)

  of bsSurveySite:
    outQuery = some(task.siteSurvey(view))

  of bsClearWalk:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsPlaceWalk
      return
    if stepNav(view, task.nav, input, outQuery):
      task.chopTicks = 0
      task.buildPhase = bsClearMine
    elif task.nav.failed:
      inc task.clearIdx
      if task.clearIdx < task.clearCells.len:
        let c = task.clearCells[task.clearIdx]
        task.nav = initNav(c.x.float64 + 0.5, c.y.float64, c.z.float64 + 0.5, 3.2)

  of bsClearMine:
    if task.clearIdx >= task.clearCells.len:
      task.buildPhase = bsPlaceWalk
      return
    let c = task.clearCells[task.clearIdx]
    aimAt(view, c.x.float64 + 0.5, c.y.float64 + 0.5, c.z.float64 + 0.5, input)
    inc task.chopTicks
    if view.hasLook and view.look == c and not isReplaceable(view.lookBlock):
      if preserveSite(view.lookBlock):
        task.stopBuild(&"Protected {view.lookBlock} at {c.x},{c.y},{c.z}.")
        return
      input.mine = true
    if task.chopTicks > 80 or (task.chopTicks > 5 and (not view.hasLook or view.look != c)):
      inc task.clearIdx
      if task.clearIdx < task.clearCells.len:
        let nextC = task.clearCells[task.clearIdx]
        task.nav = initNav(nextC.x.float64 + 0.5, nextC.y.float64, nextC.z.float64 + 0.5, 3.2)
        task.buildPhase = bsClearWalk
      else:
        task.chopTicks = 0
        task.buildPhase = bsPlaceWalk

  of bsPickupDrops:
    task.chopTicks = 0
    task.buildPhase = bsPlaceWalk

  of bsPlaceWalk:
    # Check the actual lower layer before continuing past a failed placement.
    if task.placeIdx >= task.blueprint.cells.len or
        view.countCarried(task.blueprint.cells[task.placeIdx].item) == 0:
      task.beginReview()
      return
    let cell = task.blueprint.cells[task.placeIdx]
    let wx = (task.origin.x + cell.dx).float64 + 0.5
    let wy = (task.origin.y + cell.dy).float64 + 0.5
    let wz = (task.origin.z + cell.dz).float64 + 0.5
    let dist = dist3(view.x, view.y + EyeHeight, view.z, wx, wy, wz)
    let feetInside = abs(view.x - wx) < 0.75 and abs(view.z - wz) < 0.75 and
      view.y <= wy + 0.5 and view.y + 1.8 >= wy - 0.5
    # Step outside before placing doors so the bot never seals itself behind a closed door.
    let insideFootprint =
      view.x >= task.origin.x.float64 - 0.1 and view.x <= (task.origin.x + task.blueprint.width).float64 + 0.1 and
      view.z >= task.origin.z.float64 - 0.1 and view.z <= (task.origin.z + task.blueprint.depth).float64 + 0.1
    let mustStepOut = insideFootprint and cell.item.endsWith("_door") and task.blueprint.depth >= 5
    if dist <= 4.1 and not feetInside and not mustStepOut:
      task.chopTicks = 0
      task.buildPhase = bsPlaceBlock
      return
    var stand = standingSpotFor(task.origin, task.blueprint, cell, task.buildFacing)
    if feetInside and dist2(stand.x, stand.z, wx, wz) < 1.25:
      # Never clamp back onto a corner block's own center; step inward toward the building center.
      let cx = task.origin.x.float64 + task.blueprint.width.float64 * 0.5
      let cz = task.origin.z.float64 + task.blueprint.depth.float64 * 0.5
      let offX = if wx >= cx: wx - 1.8 else: wx + 1.8
      let offZ = if wz >= cz: wz - 1.8 else: wz + 1.8
      stand = (offX, stand.y, offZ)
    let goalX = if task.placeRetries > 0 and not mustStepOut and not feetInside: wx else: stand.x
    let goalZ = if task.placeRetries > 0 and not mustStepOut and not feetInside: wz else: stand.z
    let goalR = if mustStepOut or feetInside: 0.6 elif task.placeRetries > 0: 1.5 else: 1.0
    if dist2(task.nav.targetX, task.nav.targetZ, goalX, goalZ) > 0.5 or task.nav.radius == 0:
      task.nav = initNav(goalX, stand.y, goalZ, goalR)
    if stepNav(view, task.nav, input, outQuery):
      if dist <= 4.35 and not feetInside and not mustStepOut:
        task.buildPhase = bsPlaceBlock
      elif mustStepOut or feetInside:
        inc task.placeRetries
        if task.placeRetries >= 4:
          task.beginReview()
          return
        else:
          task.nav = initNav(stand.x, stand.y, stand.z, 0.5)
      else:
        # Still out of reach from stand — increment placeRetries so goalX/goalZ switches cleanly to (wx, wz)
        # without ping-ponging back to stand, and review after 3 attempts if permanently out of vertical reach.
        inc task.placeRetries
        if task.placeRetries >= 3:
          task.beginReview()
          return
        else:
          task.nav = initNav(wx, stand.y, wz, 1.5)
    elif task.nav.failed:
      if dist <= 4.45 and not feetInside:
        task.chopTicks = 0
        task.buildPhase = bsPlaceBlock
      else:
        if dist > 12.0:
          inc task.chopTicks
          if task.chopTicks >= 5:
            # Don't waste 12 minutes failing A* on all 200+ blueprint cells when the build site is unreachable!
            task.finished = true
            task.ok = false
            task.message = if task.placedCount > 0:
              &"Stopped building {task.buildingKind} after placing {task.placedCount} block(s)—couldn't reach the site."
            else:
              &"Couldn't reach the build site for {task.buildingKind}."
            return
        task.beginReview()

  of bsPlaceBlock:
    if task.placeIdx >= task.blueprint.cells.len:
      task.buildPhase = bsPlaceWalk
      return
    let cell = task.blueprint.cells[task.placeIdx]
    let tx = task.origin.x + cell.dx
    let ty = task.origin.y + cell.dy
    let tz = task.origin.z + cell.dz
    aimAt(view, tx.float64 + 0.5, ty.float64 + 0.5, tz.float64 + 0.5, input)
    let req = %*{"action": "placeBlock", "x": tx, "y": ty, "z": tz, "item": cell.item, "facing": cell.facing}
    outQuery = some(BotQueryReq(kind: "interact", payload: $req, radius: 0))

  of bsVerifyBuild: outQuery = some(task.reviewQuery())
  of bsOpenEntry, bsCloseEntry, bsReadEntry, bsReadLintel, bsReadLight, bsStreet: outQuery = some(task.entryQuery())

  of bsIgnitePortal:
    let flintSlot = view.findSlot("flint_and_steel")
    if flintSlot < 0:
      task.ignitionAttempted = true
      task.beginReview()
      return
    if flintSlot < 9 and view.selectedSlot != flintSlot:
      input.selectSlot = flintSlot.int8
    elif flintSlot >= 9:
      input.swapFrom = flintSlot.int8
      input.swapTo = 0
      return
    # Aim at the top face of the lower inner obsidian block (rotated from (1, 1, 1)).
    var obsCell = (1, 1, 1)
    for c in task.blueprint.cells:
      if c.item == "obsidian" and c.dy == 1:
        obsCell = (c.dx, c.dy, c.dz)
        break
    let ox = (task.origin.x + obsCell[0]).float64 + 0.5
    let oy = (task.origin.y + obsCell[1]).float64 + 0.98
    let oz = (task.origin.z + obsCell[2]).float64 + 0.5
    let d = dist3(view.x, view.y + EyeHeight, view.z, ox, oy, oz)
    # Must stand at least at origin.y + 1 (on the pad) so eyes look DOWN onto the top face of the bottom obsidian bar.
    if d > 3.2 or view.y + EyeHeight < oy + 0.35:
      discard stepNav(view, task.nav, input, outQuery)
      return
    aimAt(view, ox, oy, oz, input)
    inc task.chopTicks
    if task.chopTicks == 4:
      input.use = true
    if task.chopTicks >= 16:
      task.ignitionAttempted = true
      task.beginReview()

  of bsExitBuilding:
    task.stepEntry(view,input,outQuery)
    if task.finished and task.ok and not view.nonOverworld:
      saveUnfinishedPlan(task.siteKey(view.name), "")
