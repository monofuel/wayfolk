## Bounded <=16x16x16 before/after volume capture helpers shared by build, yard,
## and repair tasks for automatic #127 private visual audits.

import
  std/[strformat, strutils, tables],
  ./types

const MaxVisualSide* = 16

proc clampSpan(lo, hi, anchor: int): tuple[a, b: int] =
  ## Clamp an inclusive coordinate span to at most MaxVisualSide blocks centered near anchor.
  if hi - lo + 1 <= MaxVisualSide:
    return (lo, hi)
  let
    half = MaxVisualSide div 2
    a = clamp(anchor - half, lo, hi - MaxVisualSide + 1)
  (a, a + MaxVisualSide - 1)

proc clipBlocks(src: Table[BlockPos, string], x1, y1, z1, x2, y2, z2: int): Table[BlockPos, string] =
  ## Copy only non-air cells within the inclusive bounding box.
  for p, b in src:
    if p.x in x1..x2 and p.y in y1..y2 and p.z in z1..z2 and b.len > 0 and b != "air":
      result[p] = b

proc clipLight(src: Table[BlockPos, int], x1, y1, z1, x2, y2, z2: int): Table[BlockPos, int] =
  ## Copy block-light readings within the inclusive bounding box.
  for p, lv in src:
    if p.x in x1..x2 and p.y in y1..y2 and p.z in z1..z2:
      result[p] = lv

proc captureBuildVolume*(blocks: Table[BlockPos, string], origin: BlockPos,
    width, height, depth, facing: int, tick: int64, apronDepth = 2, supportDepth = 1): VisualVolume =
  ## Snapshot a bounded <=16x16x16 volume with the surveyed approach and supports.
  let
    d = case facing mod 4
      of 0: (dx: 0, dz: -1)
      of 1: (dx: 1, dz: 0)
      of 2: (dx: 0, dz: 1)
      else: (dx: -1, dz: 0)
    rawX1 = origin.x + min(0, d.dx * apronDepth)
    rawX2 = origin.x + width - 1 + max(0, d.dx * apronDepth)
    rawY1 = origin.y - supportDepth
    rawY2 = origin.y + max(1, height - 1)
    rawZ1 = origin.z + min(0, d.dz * apronDepth)
    rawZ2 = origin.z + depth - 1 + max(0, d.dz * apronDepth)
    cx = origin.x + width div 2
    cy = origin.y + max(0, (height - 1) div 2)
    cz = origin.z + depth div 2
    (x1, x2) = clampSpan(rawX1, rawX2, cx)
    (y1, y2) = clampSpan(rawY1, rawY2, cy)
    (z1, z2) = clampSpan(rawZ1, rawZ2, cz)
  VisualVolume(
    valid: true,
    tick: tick,
    x1: x1, y1: y1, z1: z1,
    x2: x2, y2: y2, z2: z2,
    blocks: clipBlocks(blocks, x1, y1, z1, x2, y2, z2)
  )

proc captureMatchingVolume*(templateVol: VisualVolume, blocks: Table[BlockPos, string],
    tick: int64): VisualVolume =
  ## Snapshot blocks over the exact same bounded coordinates as a prior before-volume.
  if not templateVol.valid: return
  VisualVolume(
    valid: true,
    tick: tick,
    x1: templateVol.x1, y1: templateVol.y1, z1: templateVol.z1,
    x2: templateVol.x2, y2: templateVol.y2, z2: templateVol.z2,
    blocks: clipBlocks(blocks, templateVol.x1, templateVol.y1, templateVol.z1,
      templateVol.x2, templateVol.y2, templateVol.z2)
  )

proc contains*(vol: VisualVolume, p: BlockPos): bool =
  ## True when a world cell lies strictly inside this captured volume.
  vol.valid and p.x in vol.x1..vol.x2 and p.y in vol.y1..vol.y2 and p.z in vol.z1..vol.z2

proc captureYardVolume*(blocks: Table[BlockPos, string], light: Table[BlockPos, int],
    center: BlockPos, cells: openArray[BlockPos], tick: int64): VisualVolume =
  ## Snapshot a bounded <=16x16x16 before-volume centered on planned yard/foundation/audit cells.
  var
    minX = center.x - 4
    maxX = center.x + 4
    minY = center.y - 4
    maxY = center.y + 3
    minZ = center.z - 4
    maxZ = center.z + 4
    ax = center.x
    ay = center.y
    az = center.z
  if cells.len > 0:
    minX = cells[0].x; maxX = cells[0].x
    minY = cells[0].y; maxY = cells[0].y
    minZ = cells[0].z; maxZ = cells[0].z
    for p in cells:
      minX = min(minX, p.x); maxX = max(maxX, p.x)
      minY = min(minY, p.y); maxY = max(maxY, p.y)
      minZ = min(minZ, p.z); maxZ = max(maxZ, p.z)
    # Fit every cell inside <=16x16x16 with slack-aware padding whenever span <= MaxVisualSide;
    # otherwise anchor on cells[0] so the primary finding is never clipped (#127).
    let
      spanX = maxX - minX + 1
      spanY = maxY - minY + 1
      spanZ = maxZ - minZ + 1
    if spanX <= MaxVisualSide:
      let
        slack = MaxVisualSide - spanX
        padL = min(2, slack div 2)
        padR = min(2, slack - padL)
      minX -= padL; maxX += padR
      ax = (minX + maxX) div 2
    else:
      ax = cells[0].x
      minX -= 2; maxX += 2
    if spanY <= MaxVisualSide:
      let
        slack = MaxVisualSide - spanY
        padD = min(2, slack div 2)
        padU = min(3, slack - padD)
      minY -= padD; maxY += padU
      ay = (minY + maxY) div 2
    else:
      ay = cells[0].y
      minY -= 2; maxY += 3
    if spanZ <= MaxVisualSide:
      let
        slack = MaxVisualSide - spanZ
        padL = min(2, slack div 2)
        padR = min(2, slack - padL)
      minZ -= padL; maxZ += padR
      az = (minZ + maxZ) div 2
    else:
      az = cells[0].z
      minZ -= 2; maxZ += 2
  let
    (x1, x2) = clampSpan(minX, maxX, ax)
    (y1, y2) = clampSpan(max(-64, minY), min(319, maxY), ay)
    (z1, z2) = clampSpan(minZ, maxZ, az)
  VisualVolume(
    valid: true,
    tick: tick,
    x1: x1, y1: y1, z1: z1,
    x2: x2, y2: y2, z2: z2,
    blocks: clipBlocks(blocks, x1, y1, z1, x2, y2, z2),
    light: clipLight(light, x1, y1, z1, x2, y2, z2)
  )

proc visualRegionQuery*(vol: VisualVolume, kind: string): BotQueryReq =
  ## Build a bounded region or blockLightRegion query matching vol exactly.
  BotQueryReq(kind: kind, payload: &"{vol.x1},{vol.y1},{vol.z1},{vol.x2},{vol.y2},{vol.z2}")

proc parseVisualBlocks*(vol: var VisualVolume, reply: string, tick: int64): bool =
  ## Parse a bounded region reply into vol.blocks.
  if reply.startsWith("error:"): return false
  vol.blocks.clear()
  vol.tick = tick
  if reply.len == 0:
    vol.valid = true
    return true
  try:
    for row in reply.split(';'):
      let parts = row.split(',')
      if parts.len != 4 or parts[3].len == 0: return false
      let p: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
      if p.x notin vol.x1..vol.x2 or p.y notin vol.y1..vol.y2 or p.z notin vol.z1..vol.z2:
        return false
      vol.blocks[p] = parts[3]
    vol.valid = true
    true
  except ValueError:
    false

proc parseVisualLight*(vol: var VisualVolume, reply: string): bool =
  ## Parse a bounded blockLightRegion reply into vol.light.
  if reply.len == 0 or reply.startsWith("error:"): return false
  vol.light.clear()
  try:
    for row in reply.split(';'):
      let parts = row.split(',')
      if parts.len != 4: return false
      let
        p: BlockPos = (parseInt(parts[0]), parseInt(parts[1]), parseInt(parts[2]))
        lv = parseInt(parts[3])
      if p.x notin vol.x1..vol.x2 or p.y notin vol.y1..vol.y2 or p.z notin vol.z1..vol.z2 or
          lv notin 0..15:
        return false
      vol.light[p] = lv
    true
  except ValueError:
    false

proc stepTidyAfter*(task: BotTask): BotQueryReq =
  ## Query matched post-repair blocks or block light over the captured before-volume.
  let kind = if task.roadPhase == rdTidyAfterBlocks: "region" else: "blockLightRegion"
  task.visualBefore.visualRegionQuery(kind)

proc handleTidyAfter*(task: var BotTask, view: ActorView, kind, reply: string): bool =
  ## Advance post-repair readback; returns true when ready for final reportSurvey.
  if task.roadPhase == rdTidyAfterBlocks:
    task.visualAfter = VisualVolume(
      valid: false, tick: view.tick,
      x1: task.visualBefore.x1, y1: task.visualBefore.y1, z1: task.visualBefore.z1,
      x2: task.visualBefore.x2, y2: task.visualBefore.y2, z2: task.visualBefore.z2
    )
    if kind == "region" and task.visualAfter.parseVisualBlocks(reply, view.tick):
      task.roadPhase = rdTidyAfterLight
      return false
    task.visualAfter.valid = false
    return true
  if kind == "blockLightRegion":
    discard task.visualAfter.parseVisualLight(reply)
  true
