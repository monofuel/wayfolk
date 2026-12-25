## Flat clear site selection and hazard/road/crop preservation rules for tkBuild.

import
  std/[algorithm, math, options, strformat, strutils, tables],
  ./[blueprints, build_checks, build_plots, demolition, door_landings, types]

proc protectCompletedPlot*(task: var BotTask) =
  ## Reject new authored plots before travel or placement; a resumed shell keeps its own site.
  if task.buildAdditive and task.buildPlan.len == 0 and
      overlapsBuilding(task.origin, task.blueprint.width, task.blueprint.depth, task.completedPlots):
    task.stopBuild("That footprint is too close to a completed build. Survey a different plot with one clear block around it.")

proc isCropOrFarmBlock*(blockName: string): bool =
  ## Farmland and planted crops that a new building must never overwrite.
  blockName in ["farmland", "wheat", "carrots", "potatoes", "beetroots", "sugar_cane",
    "melon_stem", "pumpkin_stem", "attached_melon_stem", "attached_pumpkin_stem",
    "sweet_berry_bush", "nether_wart", "cocoa", "bamboo"]

proc preserveSite*(name: string): bool =
  ## Neither planned work nor late changes justify dismantling an unrelated structure.
  isBuildingBlock(name) or isCropOrFarmBlock(name) or name in ["dirt_path","nether_portal",
    "obsidian","cobbled_deepslate","rail","ladder"] or name.endsWith("_rail")

proc isHazardFluid*(name: string): bool =
  ## Identify water/lava/crop blocks that shouldn't be built on top of.
  name in ["water", "lava", "flowing_water", "flowing_lava", "ice", "farmland", "wheat", "carrots", "potatoes", "beetroots"]

proc entranceClutter*(name: string): bool =
  ## Clear only soft natural clutter. Entrance work never cuts a solid obstruction.
  name notin ["", "air", "cave_air", "void_air"] and
    (isReplaceable(name) or name.endsWith("_leaves") or name == "vine" or name == "lily_pad")

proc planClearance*(task: var BotTask, existing: Table[BlockPos, string], planCells: seq[BlueprintCell]) =
  ## Check the footprint and collect any allowed clearance work before placing blocks.
  if task.buildAdditive:
    for cell in planCells:
      let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
      let occupied = existing.getOrDefault(p)
      let alreadyBuilt = (task.buildPlan.len > 0 or cell.dy == 0) and cell.matchesBuildCell(occupied)
      if not alreadyBuilt and not isReplaceable(occupied) and occupied notin ["vine", "glow_lichen"]:
        if occupied.endsWith("_leaves") or occupied == "lily_pad":
          if p notin task.clearCells: task.clearCells.add p
          continue
        let groundHint = if cell.dy == 0 and occupied in ["grass_block", "dirt", "coarse_dirt", "podzol",
            "sand", "red_sand", "gravel", "stone", "andesite", "diorite", "granite", "tuff",
            "deepslate", "sandstone", "snow_block", "clay", "mud", "moss_block", "mycelium", "rooted_dirt"]:
          &" Your origin y={task.origin.y} is inside the ground—try y={task.origin.y + 1} to build on top of terrain."
        else: ""
        task.stopBuild(&"Existing {occupied} at {p.x},{p.y},{p.z} blocks the design. " &
          &"The plan requests {cell.item} at that cell.{groundHint} For a patch, use '.' over existing blocks and place only in the gaps. " &
          "For a new structure, survey a different clear plot or omit x/y/z for site selection.")
        break
    return
  if task.buildingKind != "remodel":
    for cell in planCells:
      if cell.dy <= 0 and cell.item != "torch":
        let p: BlockPos = (task.origin.x + cell.dx, task.origin.y + cell.dy, task.origin.z + cell.dz)
        if existing.getOrDefault(p) == "torch":
          task.clearCells.add p
    for dy in 1 ..< task.blueprint.height:
      for dx in 0 ..< task.blueprint.width:
        for dz in 0 ..< task.blueprint.depth:
          let p: BlockPos = (task.origin.x + dx, task.origin.y + dy, task.origin.z + dz)
          let b = existing.getOrDefault(p)
          if b != "" and not isReplaceable(b):
            # Don't clear blocks that already match the blueprint cell.
            var matches = false
            for cell in planCells:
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
  if task.buildingKind == "remodel":
    # Only clear explicitly approved remodel doorway/archway/floor-prep cutout cells (never stations/chests/doors).
    for p in task.remodelClearCells:
      let b = existing.getOrDefault(p)
      let isStation = b in ["chest", "trapped_chest", "barrel", "furnace", "blast_furnace",
        "smoker", "crafting_table", "enchanting_table", "bookshelf", "anvil", "brewing_stand",
        "smithing_table", "lectern", "grindstone", "loom", "cartography_table", "stonecutter"] or
        b.endsWith("_bed") or b.endsWith("_door") or b.endsWith("_sign")
      if b != "" and not isReplaceable(b) and not isStation and not isHazardFluid(b):
        task.clearCells.add p
  else:
    # Also clear the 2-block entrance apron (dy = 1..3) so nothing blocks the doorway.
    for (adx, adz) in entranceApron(task.blueprint, task.buildFacing):
      for dy in 1 .. 3:
        let p: BlockPos = (task.origin.x + adx, task.origin.y + dy, task.origin.z + adz)
        let b = existing.getOrDefault(p)
        if entranceClutter(b):
          task.clearCells.add p

proc isTreeTrunk*(name: string): bool =
  ## Identify solid natural tree trunks/roots so buildings never clip standing trees.
  name.endsWith("_log") or name.endsWith("_wood") or name.endsWith("_stem") or
    name in ["mangrove_roots", "muddy_mangrove_roots"]

proc isSoftFoliage*(name: string): bool =
  ## Identify hanging leaves, vines, or bamboo that can be cleared cleanly on swamp/forest sites.
  name.endsWith("_leaves") or name in ["vine", "bamboo"]

proc isTreeBlock*(name: string): bool =
  ## Identify natural tree trunks, leaves, roots, and vines so buildings prefer tree-free clearings first.
  isTreeTrunk(name) or isSoftFoliage(name)

proc isRoadSurface*(name: string): bool =
  ## Also avoid potential gravel-track margins in natural terrain.
  roadTile(name) or name in ["coarse_dirt","andesite"]

proc isOpenRoad*(blocks: Table[BlockPos, string], x, y, z: int): bool =
  ## True when (x, y, z) is a road/path surface with 2 blocks of open headroom above it.
  let b = blocks.getOrDefault((x, y, z))
  if not isRoadSurface(b): return false
  let a1 = blocks.getOrDefault((x, y + 1, z))
  let a2 = blocks.getOrDefault((x, y + 2, z))
  (a1 == "" or isReplaceable(a1)) and (a2 == "" or isReplaceable(a2))

proc anchorCoords*(task: BotTask, view: ActorView): BlockPos =
  ## Resolve the build anchor: saved player spot, live player spot, or bot position.
  if task.buildAnchorPos.isSome:
    return task.buildAnchorPos.get()
  if task.buildAnchorPlayer != "":
    for p in view.players:
      if p.name.cmpIgnoreCase(task.buildAnchorPlayer) == 0:
        return (floor(p.x).int, floor(p.y).int, floor(p.z).int)
  (floor(view.x).int, floor(view.y).int, floor(view.z).int)

proc groundAt*(blocks: Table[BlockPos, string], x, z, ay: int): Option[int] =
  ## Find highest solid ground Y at (x, z) within [ay-4 .. ay+4].
  for y in countdown(ay + 4, ay - 4):
    let b = blocks.getOrDefault((x, y, z))
    if b != "" and not isReplaceable(b) and not isTreeBlock(b):
      return some(y)

iterator siteOrigins*(ax, az, width, depth: int, radius: int = 13): tuple[x,z:int] =
  ## Keep the checked footprint within the tiled survey.
  for x in ax-radius..ax+radius-width:
    for z in az-radius..az+radius-depth:
      yield (x,z)

const SiteBands*: array[4, tuple[lo, hi: int]] = [(-30, -16), (-15, 0), (1, 15), (16, 30)]

proc outerRingTiles(): seq[(int, int)] =
  ## 12 (ix, iz) band pairs covering the outer survey ring, excluding the inner 4 tiles.
  for ix in 0..3:
    for iz in 0..3:
      if ix in 1..2 and iz in 1..2: continue
      result.add (ix, iz)

proc siteSurveyTileBox*(ax, az, tileIdx: int): tuple[x1, x2, z1, z2: int] =
  ## Bounds of one 2-tier survey tile: 4 inner tiles (-15..0 / 1..15), then a
  ## 12-tile outer ring out to +/-30, each <= 16 per side with no gaps or overlaps.
  if tileIdx < 4:
    case tileIdx
    of 0: return (ax - 15, ax, az - 15, az)
    of 1: return (ax + 1, ax + 15, az - 15, az)
    of 2: return (ax - 15, ax, az + 1, az + 15)
    else: return (ax + 1, ax + 15, az + 1, az + 15)
  let (ix, iz) = outerRingTiles()[tileIdx - 4]
  (ax + SiteBands[ix].lo, ax + SiteBands[ix].hi,
   az + SiteBands[iz].lo, az + SiteBands[iz].hi)

proc isPathOrRailBlock*(name: string): bool =
  ## Preflight parity with build_preflight.nim:46-48 — rails, paths, farmland,
  ## slabs and stairs must stay clear, so auto-site never picks such a plot.
  name in ["rail", "dirt_path", "farmland"] or name.endsWith("_rail") or
    name.endsWith("_slab") or name.endsWith("_stairs")

proc pickFlatClearSite*(task: var BotTask, view: ActorView, searchRadius = 13,
    allowExpand = false) =
  ## Score candidate footprints and facings around the anchor, avoiding trees/buildings/water
  ## and attaching the entrance to any nearby road (or facing the requesting player).
  ## `allowExpand` keeps the build alive when no site fits inside `searchRadius`,
  ## so the caller can continue surveying the outer ring tiles (#118/#132).
  let blocks = task.siteBlocks
  let anchor = anchorCoords(task, view)
  let (ax, ay, az) = anchor
  let baseBp = task.blueprint

  var bestScore = 1e18
  var bestOrigin = task.origin
  var bestFacing = 0
  var bestRoadConn: seq[BlockPos]
  var foundAny = false

  let scanTop = ay + (if task.buildAdditive: max(6, baseBp.height + 3) else: 6)
  let plots = if task.buildAdditive:
    @[(0, false, 2), (1, false, 1), (1, false, 0), (1, true, 1), (1, true, 0)]
  else:
    @[(0, false, 2), (1, false, 2), (1, false, 1), (2, false, 1), (2, true, 1)]
  # #193: runner-up plots kept as reach-failure backups (same facing as the winner).
  var runners: seq[tuple[score: float64, origin: BlockPos, facing: int]]
  # Origins that are spatially distinct from each other, used to stop early once
  # enough backups exist.
  var distinctSpots: seq[BlockPos]
  # Additions can share an edge with masonry. The footprint, roads and door
  # approaches are still checked, and additive construction never clears blocks.
  var rejOverlap, rejBuildings, rejNature, rejSlope, rejApron = 0
  for tierIdx, (maxSlope, allowFoliage, margin) in plots:
    if foundAny and distinctSpots.len >= 4: break
    let countDiag = tierIdx == plots.high
    for turn in 0..ord(baseBp.width != baseBp.depth):
      let
        w = if turn == 0: baseBp.width else: baseBp.depth
        d = if turn == 0: baseBp.depth else: baseBp.width
      for (ox,oz) in siteOrigins(ax,az,w,d,searchRadius):
        if task.buildAdditive and overlapsBuilding((ox, ay, oz), w, d, task.completedPlots):
          if countDiag: inc rejOverlap
          continue
        var blocked = false
        var blockKind = 0
        var minGround = 99999
        var maxGround = -99999
        var clearPenalty = 0
        let checkM = max(margin, 3)
        for dx in -checkM .. (w - 1 + checkM):
          if blocked: break
          for dz in -checkM .. (d - 1 + checkM):
            let inside = dx in 0 ..< w and dz in 0 ..< d
            let inMargin = dx in -margin .. (w - 1 + margin) and dz in -margin .. (d - 1 + margin)
            for y in (ay - 3) .. scanTop:
              let b = blocks.getOrDefault((ox + dx, y, oz + dz))
              if b == "": continue
              let alongside = dx in -1 .. w and dz in -1 .. d
              if (not task.buildAdditive or inMargin or alongside) and
                  (b.endsWith("_door") or b.endsWith("_fence_gate")):
                blocked = true; blockKind = 1
                break
              if not inMargin and not alongside: continue
              if inMargin and isBuildingBlock(b) and (b != "torch" or (inside and task.buildAdditive)):
                blocked = true; blockKind = 1
                break
              if inMargin and (isCropOrFarmBlock(b) or isTreeTrunk(b)):
                blocked = true; blockKind = 2
                break
              if inMargin and isSoftFoliage(b):
                if not allowFoliage or (inside and task.buildAdditive and not isReplaceable(b) and b notin ["vine", "glow_lichen"]):
                  blocked = true; blockKind = 2
                  break
                elif inside:
                  inc clearPenalty
              if inside and isHazardFluid(b):
                blocked = true; blockKind = 2
                break
              if inside and (isOpenRoad(blocks, ox + dx, y, oz + dz) or b.endsWith("_slab")):
                blocked = true; blockKind = 1
                break
              # With a shared edge, a high wall cap isn't ground-level paving.
              if not inside and alongside and (margin > 0 or y <= ay) and
                  (b.endsWith("_slab") or isOpenRoad(blocks, ox + dx, y, oz + dz)):
                blocked = true; blockKind = 1
                break
        if blocked:
          if countDiag:
            if blockKind == 2: inc rejNature else: inc rejBuildings
          continue

        for dx in 0 ..< w:
          for dz in 0 ..< d:
            let ground = groundAt(blocks, ox + dx, oz + dz, ay)
            if ground.isNone:
              blocked = true; blockKind = 3
              break
            let gy = ground.get()
            minGround = min(minGround, gy)
            maxGround = max(maxGround, gy)
            if gy > ay:
              clearPenalty += gy - ay
            let gb = blocks.getOrDefault((ox + dx, gy, oz + dz))
            if isHazardFluid(gb) or isCropOrFarmBlock(gb):
              blocked = true; blockKind = 2
            elif isPathOrRailBlock(gb):
              blocked = true; blockKind = 1
        if blocked:
          if countDiag:
            if blockKind == 3: inc rejSlope
            elif blockKind == 2: inc rejNature
            else: inc rejBuildings
          continue

        let slope = maxGround - minGround
        if slope > maxSlope:
          if countDiag: inc rejSlope
          continue
        # #97: Wall-aware site selection — reject buildings straddling the base outer hull or
        # placed 0..3 blocks outside it (which creates hostile-mob siege ramps against walls),
        # and prefer clean interior footprints when an exact base hull is known.
        var hullBonus = 0.0
        if task.mineHull.isSome and baseBp.name notin ["fortress_wall", "perimeter_wall", "fishing_pier"]:
          let h = task.mineHull.get()
          let bx0 = ox
          let bx1 = ox + w - 1
          let bz0 = oz
          let bz1 = oz + d - 1
          let strictlyInside = bx0 >= h.minX + 1 and bx1 <= h.maxX - 1 and
            bz0 >= h.minZ + 1 and bz1 <= h.maxZ - 1
          if strictlyInside:
            hullBonus = -40.0
          else:
            let dxOut = max(0, max(h.minX - bx1, bx0 - h.maxX))
            let dzOut = max(0, max(h.minZ - bz1, bz0 - h.maxZ))
            let outerClearance = max(dxOut, dzOut)
            if outerClearance < 4:
              if countDiag: inc rejOverlap
              continue
        let originY = maxGround + 1
        # Preflight parity: the build floor itself must not carry rails, paths,
        # farmland, slabs or stairs (build_preflight.nim:46-48).
        for dx in 0 ..< w:
          if blocked: break
          for dz in 0 ..< d:
            if isPathOrRailBlock(blocks.getOrDefault((ox + dx, originY, oz + dz))):
              blocked = true
              break
        if blocked:
          if countDiag: inc rejBuildings
          continue
        let cx = ox.float64 + w.float64 * 0.5
        let cz = oz.float64 + d.float64 * 0.5
        let dPlayer = dist2(ax.float64, az.float64, cx, cz)
        let distPen = if dPlayer < 3.0: (3.0 - dPlayer) * 10.0 else: dPlayer * 1.2

        var originAccepted = false
        var originApronBad = false
        for facing in 0 .. 3:
          if w != d and facing mod 2 != turn: continue
          if baseBp.name == "fishing_pier" and not blocks.fishingShore((ox,originY,oz),facing): continue
          let rotBp = rotateBlueprint(baseBp, facing)
          let apronDepth = if rotBp.hasDoorLanding(task.buildingKind, facing): LandingDepth else: 2
          var apronBad = false
          for (adx, adz) in entranceApron(rotBp, facing, apronDepth):
            if task.buildAdditive and margin == 0:
              let ec = entranceCenter(rotBp, facing)
              if (facing mod 2 == 0 and adx != ec.dx) or (facing mod 2 == 1 and adz != ec.dz):
                continue
            let wx = ox + adx
            let wz = oz + adz
            let gy = groundAt(blocks, wx, wz, ay).get(low(int))
            let lowestApproach = maxGround - ord(task.buildAdditive)
            if gy < lowestApproach or gy > maxGround + 1 or isHazardFluid(blocks.getOrDefault((wx, gy, wz))) or
                isCropOrFarmBlock(blocks.getOrDefault((wx, gy, wz))):
              apronBad = true
              break
            let apronStartY = if task.buildAdditive: max(originY, gy + 1) else: originY
            for y in apronStartY .. (apronStartY + 2):
              let b = blocks.getOrDefault((wx, y, wz))
              if (isBuildingBlock(b) and b != "torch") or isTreeTrunk(b) or isHazardFluid(b) or isCropOrFarmBlock(b) or
                  ((not allowFoliage) and isSoftFoliage(b)):
                apronBad = true
                break
            if apronBad: break
          if apronBad:
            originApronBad = true
            continue

          if task.buildAdditive and not rotBp.outdoorFixture():
            let authoredFaces = openAuthoredFaces(rotBp, true)
            if authoredFaces != {} and
                openAuthoredApproach(blocks, rotBp, (ox, originY, oz), facing, authoredFaces).isNone:
              originApronBad = true
              continue

          let ec = entranceCenter(rotBp, facing)
          let ed = entranceDir(facing)
          let perpX = -ed.dz
          let perpZ = ed.dx
          var roadBonus = 0.0
          var conn: seq[BlockPos]
          for step in 1 .. 10:
            var hitRoad = false
            var directHit = false
            var hitPerp = 0
            for perp in [0, -1, 1, -2, 2]:
              let rx = ox + ec.dx + ed.dx * step + perpX * perp
              let rz = oz + ec.dz + ed.dz * step + perpZ * perp
              for ry in (maxGround - 1) .. (maxGround + 1):
                if isOpenRoad(blocks, rx, ry, rz):
                  hitRoad = true
                  hitPerp = perp
                  if perp == 0: directHit = true
                  break
              if hitRoad: break
            if hitRoad:
              roadBonus = (if directHit: -95.0 else: -60.0) + step.float64 * 4.0
              if directHit:
                for s in 1 ..< step:
                  let cx = ox + ec.dx + ed.dx * s
                  let cz = oz + ec.dz + ed.dz * s
                  conn.add (cx, maxGround, cz)
                  if s <= 2:
                    conn.add (cx + perpX, maxGround, cz + perpZ)
              elif step <= 6:
                for s in 1 .. step:
                  conn.add (ox + ec.dx + ed.dx * s, maxGround, oz + ec.dz + ed.dz * s)
                let pStep = if hitPerp > 0: 1 else: -1
                var p = pStep
                while p != hitPerp:
                  conn.add (ox + ec.dx + ed.dx * step + perpX * p, maxGround,
                    oz + ec.dz + ed.dz * step + perpZ * p)
                  p += pStep
              break

          let home = task.buildHome.get(anchor)
          let toHomeX = home.x.float64 - cx
          let toHomeZ = home.z.float64 - cz
          let toLen = max(0.01, sqrt(toHomeX * toHomeX + toHomeZ * toHomeZ))
          let faceDot = (toHomeX / toLen) * ed.dx.float64 + (toHomeZ / toLen) * ed.dz.float64
          let faceBonus = if roadBonus < 0.0: 0.0 else: -faceDot * 12.0

          let score = slope.float64 * 22.0 + clearPenalty.float64 * 2.5 + distPen + roadBonus + faceBonus + hullBonus +
            tierIdx.float64 * 1000.0
          originAccepted = true
          runners.add (score, (ox, originY, oz), facing)
          var spotDup = false
          for s in distinctSpots:
            if dist2(ox.float64, oz.float64, s.x.float64, s.z.float64) < 6.0:
              spotDup = true
              break
          if not spotDup: distinctSpots.add (ox, originY, oz)
          if score < bestScore:
            bestScore = score
            bestOrigin = (ox, originY, oz)
            bestFacing = facing
            bestRoadConn = conn
            foundAny = true
        if not originAccepted and originApronBad and countDiag:
          inc rejApron

  if foundAny:
    task.origin = bestOrigin
    task.buildFacing = bestFacing
    task.blueprint = rotateBlueprint(baseBp, bestFacing)
    task.roadConnector = bestRoadConn
    # #193: keep up to 3 spatially-distinct same-facing runner-ups as backups.
    runners.sort(proc(a, b: tuple[score: float64, origin: BlockPos, facing: int]): int =
      if a.score < b.score: -1 elif a.score > b.score: 1 else: 0)
    task.candidates.setLen(0)
    task.candidateFacings.setLen(0)
    task.candidateIdx = 0
    for r in runners:
      if task.candidates.len >= 6: break
      let o = r.origin
      if dist2(o.x.float64, o.z.float64, bestOrigin.x.float64, bestOrigin.z.float64) < 6.0: continue
      var dup = false
      for c in task.candidates:
        if dist2(o.x.float64, o.z.float64, c.x.float64, c.z.float64) < 6.0:
          dup = true
          break
      if not dup:
        task.candidates.add o
        task.candidateFacings.add r.facing
  else:
    if allowExpand:
      # No site inside this survey radius; keep the build alive so the caller
      # continues surveying the outer ring tiles (#118/#132).
      return
    task.siteBlocks.clear()
    task.finished = true
    task.ok = false
    task.message = &"I couldn't find a flat, clear spot nearby for the {baseBp.name} around {ax},{ay},{az} without hitting trees, water, buildings, or crops."
    if task.buildAdditive:
      task.message.add &" That design needs a {baseBp.width}x{baseBp.depth} plot. Try a smaller footprint or walk toward an open clearing and survey again."
    var causes: seq[tuple[cnt: int, label: string]]
    if rejSlope > 0: causes.add (rejSlope, "uneven terrain/slope")
    if rejOverlap > 0: causes.add (rejOverlap, "completed build clearance")
    if rejBuildings > 0: causes.add (rejBuildings, "buildings/roads")
    if rejNature > 0: causes.add (rejNature, "trees/water/crops")
    if rejApron > 0: causes.add (rejApron, "blocked doorway approach")
    if causes.len > 0:
      causes.sort(proc(a, b: tuple[cnt: int, label: string]): int = cmp(b.cnt, a.cnt))
      var topParts: seq[string]
      for i in 0 ..< min(2, causes.len):
        topParts.add &"{causes[i].label} ({causes[i].cnt})"
      task.message.add " Top blockers: " & topParts.join(", ") & "."
    return
  task.siteBlocks.clear()
  let facingName = ["north", "east", "south", "west"][task.buildFacing mod 4]
  task.status = &"checking path to {task.blueprint.name} at {task.origin.x} {task.origin.y} {task.origin.z} facing {facingName}"
  task.buildPhase = bsCheckSiteReach

proc tryNextBuildSite*(task: var BotTask): bool =
  ## Fall back to the next spatially-distinct auto-picked candidate plot when bsCheckSiteReach fails (#193).
  if task.candidateIdx >= task.candidates.len:
    if task.siteTileIdx == 4 and (task.buildingKind.startsWith("ascii:") or task.buildAdditive):
      task.siteBlocks.clear()
      task.candidates.setLen(0)
      task.candidateFacings.setLen(0)
      task.candidateIdx = 0
      task.roadConnector.setLen(0)
      task.buildPhase = bsPickSite
      task.status = &"expanding plot search for {task.blueprint.name}"
      return true
    return false
  task.origin = task.candidates[task.candidateIdx]
  let nextFacing = if task.candidateIdx < task.candidateFacings.len: task.candidateFacings[task.candidateIdx] else: task.buildFacing
  let rotDelta = ((nextFacing - task.buildFacing) mod 4 + 4) mod 4
  if rotDelta != 0:
    task.blueprint = rotateBlueprint(task.blueprint, rotDelta)
    task.buildFacing = nextFacing
  inc task.candidateIdx
  task.siteBlocks.clear()
  task.roadConnector.setLen(0)
  let facingName = ["north", "east", "south", "west"][task.buildFacing mod 4]
  task.status = &"checking alternate plot for {task.blueprint.name} at {task.origin.x} {task.origin.y} {task.origin.z} facing {facingName}"
  true
