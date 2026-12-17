## Blast floor and wall recovery from observed terrain.

import
  std/[algorithm, options, strutils, tables],
  ./types

const
  WallFillers = [
    "oak_planks", "spruce_planks", "birch_planks", "jungle_planks", "acacia_planks",
    "dark_oak_planks", "mangrove_planks", "cherry_planks", "cobblestone", "stone_bricks",
    "cobbled_deepslate", "stone", "dirt", "coarse_dirt"
  ]

proc findCarriedCraterFiller*(view: ActorView): string =
  ## Pick the best carried block to patch a blast crater floor.
  for item in SurfaceFill:
    if view.countCarried(item) > 0:
      return item
  ""

proc findCarriedWallFiller*(view: ActorView): string =
  ## Prefer planks/cobblestone over dirt when patching a blown-out exterior wall breach.
  for item in WallFillers:
    if view.countCarried(item) > 0:
      return item
  findCarriedCraterFiller(view)

proc isWallStructureBlock(b: string): bool =
  ## True for solid building wall/roof blocks (excluding doors, chests, torches, and terrain dirt).
  if b == "" or b.endsWith("_door") or b in ["air", "cave_air", "void_air", "grass_block", "dirt",
      "coarse_dirt", "chest", "trapped_chest", "barrel", "crafting_table", "furnace", "torch", "wall_torch"]:
    return false
  b.endsWith("_planks") or b.endsWith("_log") or b.endsWith("_wood") or b.endsWith("_fence") or
    b.endsWith("_bricks") or b.endsWith("_terracotta") or b.endsWith("_concrete") or
    b in ["cobblestone", "mossy_cobblestone", "cobbled_deepslate", "stone", "bricks",
          "sandstone", "deepslate", "glass", "glass_pane", "andesite", "diorite", "granite"]

proc isCraterReplaceable(b: string): bool =
  ## Identify air or fragile ground cover in a blast site.
  b in ["", "air", "cave_air", "void_air", "grass", "tall_grass", "fern", "snow"]

proc planCrater*(task: var BotTask, view: ActorView, reply: string) =
  ## Identify supported explosion repairs without disturbing pre-existing structures.
  var existing: Table[BlockPos, string]
  var doorPositions: seq[BlockPos]
  if not reply.startsWith("error:") and reply.len > 0:
    for entry in reply.split(';'):
      let parts = entry.split(',')
      if parts.len == 4:
        try:
          let bp: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
          existing[bp] = parts[3]
          if parts[3].endsWith("_door") or parts[3].endsWith("_fence_gate"):
            doorPositions.add bp
        except ValueError:
          discard
  task.salvageCraterCells.setLen(0)
  task.salvageCraterIdx = 0
  if task.salvageCenter.isSome:
    let c = task.salvageCenter.get()
    proc nearEntrance(p: BlockPos): bool =
      ## Guard the floor and wall. Require the entire two-block margin inside the survey.
      if abs(p.x - c.x) > 5 or abs(p.z - c.z) > 5: return true
      for d in doorPositions:
        if abs(d.x-p.x) <= 2 and abs(d.z-p.z) <= 2 and abs(d.y-p.y) <= 2: return true

    let surfY = task.salvageSurfaceY
    # Pass 1: Fill missing blast floor blocks bottom-up (surfY-2 then surfY-1), strictly above solid support
    # so we never bridge outward over a cliff or floating platform void edge.
    var queued: Table[BlockPos, bool]
    var craterSumX = 0
    var craterSumZ = 0
    var craterCount = 0
    for y in (surfY - 2) .. (surfY - 1):
      for dx in -5 .. 5:
        for dz in -5 .. 5:
          if dx * dx + dz * dz > 26: continue
          let p: BlockPos = (c.x + dx, y, c.z + dz)
          if nearEntrance(p): continue
          if task.targetChest.isSome and task.targetChest.get() == p: continue
          let cur = existing.getOrDefault(p)
          if not isCraterReplaceable(cur): continue
          # Never fill under-floor crawlspaces, cellars, or building foundations where surface floor is solid.
          let surfAt = existing.getOrDefault((p.x, surfY, p.z))
          let
            above = some((p.x, surfY, p.z))
            ownTable = task.salvagePlacedTable and task.tablePos == above and surfAt == "crafting_table"
            ownChest = task.salvagePlacedChest and task.targetChest == above and surfAt == "chest"
          if not (ownTable or ownChest or isCraterReplaceable(surfAt)): continue
          # Never pack blocks into staircases, doorways, ladders, or signed entries.
          var nearArch = false
          for (adx, adz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
            let ab = existing.getOrDefault((p.x + adx, p.y, p.z + adz))
            if ab.endsWith("_stairs") or ab.endsWith("_door") or ab.endsWith("_sign") or
                ab.endsWith("_fence_gate") or ab == "ladder":
              nearArch = true
              break
          if nearArch: continue
          let below: BlockPos = (p.x, p.y - 1, p.z)
          let belowB = existing.getOrDefault(below)
          if belowB.endsWith("_slab") or belowB.endsWith("_stairs") or belowB.endsWith("_fence") or
              belowB.endsWith("_fence_gate") or belowB in ["dirt_path", "farmland", "rail", "powered_rail"]:
            continue
          let hasSupport = (belowB != "" and not isCraterReplaceable(belowB)) or queued.getOrDefault(below)
          if not hasSupport: continue
          # Require an actual enclosed concave crater: solid floor rim at (surfY-1) in at least 3 of 4
          # cardinal directions within 1..4 blocks, with at least 2 exposed floor rims (never mistake an
          # elevated porch, stairwell, or walled interior crawlspace for a blast crater!).
          var rimSides = 0
          var openFloorRims = 0
          for (rdx, rdz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
            for step in 1 .. 4:
              let rx = p.x + rdx * step
              let rz = p.z + rdz * step
              let nb = existing.getOrDefault((rx, surfY - 1, rz))
              if nb != "" and not isCraterReplaceable(nb) and nb notin ["water", "flowing_water"]:
                inc rimSides
                let aboveRim = existing.getOrDefault((rx, surfY, rz))
                if aboveRim == "" or isCraterReplaceable(aboveRim):
                  inc openFloorRims
                break
          if rimSides < 3 or openFloorRims < 2: continue
          queued[p] = true
          task.salvageCraterCells.add p
          craterSumX += p.x
          craterSumZ += p.z
          inc craterCount

    # Anchor wall-breach scan on the actual blast crater centroid when available (drops can bounce off-center).
    let wallCenterX = if craterCount > 0: craterSumX div craterCount else: c.x
    let wallCenterZ = if craterCount > 0: craterSumZ div craterCount else: c.z

    # A small explosion can strip the bottom wall course with only two floor
    # hits. Require a surviving wall directly above and a roof on just one side
    # for these small impacts, so walking lanes and full door openings stay open.
    if craterCount >= 2:
      for y in surfY .. (surfY + 1):
        for dx in -5 .. 5:
          for dz in -5 .. 5:
            if dx * dx + dz * dz > 32: continue
            let p: BlockPos = (wallCenterX + dx, y, wallCenterZ + dz)
            if task.targetChest.isSome and task.targetChest.get() == p: continue
            if task.tablePos.isSome and task.tablePos.get() == p: continue
            let cur = existing.getOrDefault(p)
            if not isCraterReplaceable(cur): continue
            if nearEntrance(p): continue
            let below: BlockPos = (p.x, p.y - 1, p.z)
            let belowB = existing.getOrDefault(below)
            if belowB.endsWith("_slab") or belowB.endsWith("_stairs") or belowB.endsWith("_fence") or
                belowB.endsWith("_fence_gate") or belowB in ["dirt_path", "farmland", "rail", "powered_rail"]:
              continue
            let hasSupport = (belowB != "" and not isCraterReplaceable(belowB)) or queued.getOrDefault(below)
            if not hasSupport: continue

            proc hasWallCol(wx, wz: int): bool =
              ## Check either of the two wall courses.
              isWallStructureBlock(existing.getOrDefault((wx, surfY, wz))) or
                isWallStructureBlock(existing.getOrDefault((wx, surfY + 1, wz)))

            proc hasRoofAbove(wx, wz: int): bool =
              ## Distinguish interior space from an exterior breach.
              isWallStructureBlock(existing.getOrDefault((wx, surfY + 2, wz))) or
                isWallStructureBlock(existing.getOrDefault((wx, surfY + 3, wz))) or
                isWallStructureBlock(existing.getOrDefault((wx, surfY + 4, wz)))

            let adjLeftX = hasWallCol(p.x - 1, p.z) or queued.getOrDefault((p.x - 1, surfY, p.z))
            let adjRightX = hasWallCol(p.x + 1, p.z) or queued.getOrDefault((p.x + 1, surfY, p.z))
            let farLeftX = hasWallCol(p.x - 1, p.z) or hasWallCol(p.x - 2, p.z) or hasWallCol(p.x - 3, p.z)
            let farRightX = hasWallCol(p.x + 1, p.z) or hasWallCol(p.x + 2, p.z) or hasWallCol(p.x + 3, p.z)
            let notInteriorX = not (hasRoofAbove(p.x, p.z - 1) and hasRoofAbove(p.x, p.z + 1))
            let xSpan = ((adjLeftX and farRightX) or (farLeftX and adjRightX)) and notInteriorX and
              not (hasWallCol(p.x, p.z - 1) and hasWallCol(p.x, p.z + 1))

            let adjLeftZ = hasWallCol(p.x, p.z - 1) or queued.getOrDefault((p.x, surfY, p.z - 1))
            let adjRightZ = hasWallCol(p.x, p.z + 1) or queued.getOrDefault((p.x, surfY, p.z + 1))
            let farLeftZ = hasWallCol(p.x, p.z - 1) or hasWallCol(p.x, p.z - 2) or hasWallCol(p.x, p.z - 3)
            let farRightZ = hasWallCol(p.x, p.z + 1) or hasWallCol(p.x, p.z + 2) or hasWallCol(p.x, p.z + 3)
            let notInteriorZ = not (hasRoofAbove(p.x - 1, p.z) and hasRoofAbove(p.x + 1, p.z))
            let zSpan = ((adjLeftZ and farRightZ) or (farLeftZ and adjRightZ)) and notInteriorZ and
              not (hasWallCol(p.x - 1, p.z) and hasWallCol(p.x + 1, p.z))
            if not (xSpan or zSpan): continue
            if craterCount == 2:
              if y != surfY or abs(p.x - wallCenterX) > 2 or abs(p.z - wallCenterZ) > 2: continue
              if not isWallStructureBlock(existing.getOrDefault((p.x, y+1, p.z))): continue
              let
                roofX = hasRoofAbove(p.x-1, p.z) xor hasRoofAbove(p.x+1, p.z)
                roofZ = hasRoofAbove(p.x, p.z-1) xor hasRoofAbove(p.x, p.z+1)
              if not ((xSpan and roofZ) or (zSpan and roofX)): continue
            queued[p] = true
            task.salvageCraterCells.add p

    task.salvageCraterCells.sort(proc(a, b: BlockPos): int =
      result = cmp(a.y, b.y)
      if result != 0: return
      let da = dist2(view.x, view.z, a.x.float64 + 0.5, a.z.float64 + 0.5)
      let db = dist2(view.x, view.z, b.x.float64 + 0.5, b.z.float64 + 0.5)
      result = cmp(da, db)
    )
    if task.salvageCraterCells.len > 56:
      task.salvageCraterCells.setLen(56)
