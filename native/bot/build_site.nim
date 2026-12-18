## Flat clear site selection and hazard/road/crop preservation rules for tkBuild.

import
  std/[math, options, strformat, strutils, tables],
  ./[blueprints, build_checks, demolition, types]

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

iterator siteOrigins*(ax, az, width, depth: int): tuple[x,z:int] =
  ## Keep the checked footprint within the tiled survey.
  for x in ax-13..ax+13-width:
    for z in az-13..az+13-depth:
      yield (x,z)

proc pickFlatClearSite*(task: var BotTask, view: ActorView) =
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
              continue
        let originY = maxGround + 1
        let cx = ox.float64 + w.float64 * 0.5
        let cz = oz.float64 + d.float64 * 0.5
        let dPlayer = dist2(ax.float64, az.float64, cx, cz)
        let distPen = if dPlayer < 3.0: (3.0 - dPlayer) * 10.0 else: dPlayer * 1.2

        for facing in 0 .. 3:
          if w != d and facing mod 2 != turn: continue
          if baseBp.name == "fishing_pier" and not blocks.fishingShore((ox,originY,oz),facing): continue
          let rotBp = rotateBlueprint(baseBp, facing)
          var apronBad = false
          for (adx, adz) in entranceApron(rotBp, facing):
            let wx = ox + adx
            let wz = oz + adz
            let gy = groundAt(blocks, wx, wz, ay).get(low(int))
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

          let score = slope.float64 * 22.0 + clearPenalty.float64 * 2.5 + distPen + roadBonus + faceBonus + hullBonus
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
    task.siteBlocks.clear()
    task.finished = true
    task.ok = false
    task.message = &"I couldn't find a flat, clear spot nearby for the {baseBp.name} around {ax},{ay},{az} without hitting trees, water, buildings, or crops."
    return
  task.siteBlocks.clear()
  let facingName = ["north", "east", "south", "west"][task.buildFacing mod 4]
  task.status = &"checking path to {task.blueprint.name} at {task.origin.x} {task.origin.y} {task.origin.z} facing {facingName}"
  task.buildPhase = bsCheckSiteReach
