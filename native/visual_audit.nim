## Automatic private actual-world visual audit renderer and off-tick worker (#127).
## Generates matched before/after floor plan, vertical section, and standing eye-height
## PNGs plus metadata-bound JSON snapshots without touching player chat or server ticks.

import
  std/[algorithm, json, locks, math, os, strformat, strutils, tables, times],
  bot/types,
  visual_png

type
  VisualAuditJob* = object
    folk*: string
    taskKind*: string
    label*: string
    worldTag*: string
    buildId*: string
    luaBuildId*: string
    tickBefore*, tickAfter*: int64
    x1*, y1*, z1*, x2*, y2*, z2*: int
    beforeBlocks*, afterBlocks*: Table[BlockPos, string]
    beforeLight*, afterLight*: Table[BlockPos, int]
    sliceY*: int
    sectionAxis*: string
    sectionPlane*: int
    eyeX*, eyeY*, eyeZ*, eyeYaw*: float64
    verifiedOk*: bool
    summary*: string

  VisualAuditResult* = object
    prefix*: string
    planPng*, sectionPng*, eyePng*, jsonPath*: string
    changedCount*: int

const
  MaxAuditSets = 40
  TilePitch = 40
  PaperCol: Rgb = (13'u8, 24'u8, 39'u8)
  InkCol: Rgb = (236'u8, 242'u8, 248'u8)
  SubtleCol: Rgb = (163'u8, 181'u8, 203'u8)
  MintCol: Rgb = (88'u8, 242'u8, 186'u8)
  LightCol: Rgb = (255'u8, 223'u8, 148'u8)
  SkyCol: Rgb = (174'u8, 199'u8, 220'u8)
  EdgeCol: Rgb = (36'u8, 41'u8, 57'u8)

var
  auditLock: Lock
  auditCond: Cond
  auditQueue: seq[VisualAuditJob]
  auditLogs: seq[string]
  auditDir: string
  auditRunning = false
  auditBusy = false
  auditStop = false
  auditSerial = 0
  auditThread: Thread[void]

initLock(auditLock)
initCond(auditCond)

proc sanitizeToken(s: string): string =
  ## Keep filenames ASCII-safe and bounded.
  for ch in s:
    if ch in {'a'..'z', 'A'..'Z', '0'..'9', '-', '_'}:
      result.add ch
    elif ch == ' ':
      result.add '_'
  if result.len == 0: result = "audit"
  if result.len > 32: result.setLen(32)

proc shortHash(s: string): string =
  ## Format a short build hash for image headers.
  if s.len <= 8: s else: s[0 ..< 8]

proc blockFillColor(name: string, light: int): Rgb =
  ## Map Minecraft block IDs to schematic floor/section swatch colors.
  case name
  of "", "air", "cave_air":
    if light < 0: (24'u8, 36'u8, 52'u8)
    elif light < 8: (22'u8, 35'u8, 52'u8)
    else: (64'u8, 64'u8, 54'u8)
  of "stone", "andesite", "granite", "diorite", "deepslate": (70'u8, 87'u8, 107'u8)
  of "cobblestone", "cobblestone_slab", "cobbled_deepslate": (113'u8, 98'u8, 119'u8)
  of "stone_bricks", "stone_brick_stairs", "stone_brick_slab": (123'u8, 130'u8, 140'u8)
  of "dirt", "grass_block", "coarse_dirt": (104'u8, 81'u8, 60'u8)
  of "dirt_path": (150'u8, 122'u8, 82'u8)
  of "wheat", "farmland": (55'u8, 107'u8, 80'u8)
  of "chest", "trapped_chest", "barrel": (151'u8, 81'u8, 42'u8)
  of "torch", "wall_torch": (184'u8, 108'u8, 28'u8)
  of "water", "ice": (63'u8, 120'u8, 173'u8)
  of "copper_block", "cut_copper", "exposed_copper": (184'u8, 109'u8, 69'u8)
  of "oak_door", "spruce_door", "birch_door", "dark_oak_door": (204'u8, 136'u8, 62'u8)
  of "oak_planks", "spruce_planks", "birch_planks", "oak_log", "spruce_log", "oak_fence", "spruce_fence":
    (147'u8, 106'u8, 69'u8)
  of "snow", "snow_block": (188'u8, 206'u8, 224'u8)
  else: (55'u8, 80'u8, 104'u8)

proc blockPalette3d(name: string): array[3, Rgb] =
  ## Top, Z-face, and X-face swatch colors for eye-level 3D projection.
  case name
  of "cobblestone", "cobblestone_slab", "cobbled_deepslate":
    [(169'u8, 176'u8, 185'u8), (131'u8, 140'u8, 154'u8), (101'u8, 110'u8, 127'u8)]
  of "stone_bricks", "stone_brick_stairs", "stone_brick_slab":
    [(147'u8, 154'u8, 163'u8), (123'u8, 130'u8, 140'u8), (97'u8, 104'u8, 115'u8)]
  of "oak_planks", "oak_fence", "oak_stairs", "oak_fence_gate", "oak_slab":
    [(206'u8, 177'u8, 126'u8), (184'u8, 148'u8, 96'u8), (139'u8, 112'u8, 73'u8)]
  of "spruce_planks", "spruce_fence", "spruce_slab", "spruce_stairs", "spruce_fence_gate":
    [(178'u8, 137'u8, 96'u8), (147'u8, 106'u8, 69'u8), (113'u8, 76'u8, 52'u8)]
  of "oak_log", "spruce_log", "birch_log":
    [(180'u8, 139'u8, 88'u8), (118'u8, 83'u8, 57'u8), (82'u8, 60'u8, 49'u8)]
  of "oak_door", "spruce_door", "birch_door":
    [(245'u8, 191'u8, 116'u8), (204'u8, 136'u8, 62'u8), (158'u8, 100'u8, 44'u8)]
  of "grass_block":
    [(125'u8, 162'u8, 89'u8), (133'u8, 96'u8, 67'u8), (105'u8, 74'u8, 57'u8)]
  of "dirt_path":
    [(188'u8, 158'u8, 101'u8), (144'u8, 107'u8, 73'u8), (120'u8, 86'u8, 60'u8)]
  of "dirt", "coarse_dirt":
    [(153'u8, 115'u8, 79'u8), (134'u8, 97'u8, 66'u8), (104'u8, 73'u8, 51'u8)]
  of "chest", "crafting_table":
    [(239'u8, 168'u8, 81'u8), (191'u8, 121'u8, 62'u8), (134'u8, 85'u8, 43'u8)]
  of "torch", "wall_torch":
    [(255'u8, 241'u8, 172'u8), (255'u8, 195'u8, 83'u8), (255'u8, 172'u8, 51'u8)]
  of "snow", "snow_block":
    [(239'u8, 246'u8, 255'u8), (196'u8, 213'u8, 227'u8), (165'u8, 182'u8, 206'u8)]
  of "copper_block", "cut_copper", "exposed_copper":
    [(217'u8, 138'u8, 91'u8), (184'u8, 109'u8, 69'u8), (142'u8, 81'u8, 50'u8)]
  of "farmland":
    [(123'u8, 87'u8, 59'u8), (101'u8, 70'u8, 46'u8), (81'u8, 55'u8, 35'u8)]
  of "wheat":
    [(217'u8, 197'u8, 87'u8), (189'u8, 167'u8, 62'u8), (158'u8, 138'u8, 46'u8)]
  of "water", "ice":
    [(107'u8, 168'u8, 223'u8), (83'u8, 144'u8, 199'u8), (63'u8, 120'u8, 173'u8)]
  else:
    [(124'u8, 135'u8, 144'u8), (102'u8, 112'u8, 125'u8), (82'u8, 88'u8, 97'u8)]

proc shortBlockLabel(name: string): string =
  ## Abbreviate a block name to fit inside one schematic tile.
  if name == "" or name == "air": return "AIR"
  var s = name.replace("cobblestone", "CBL").replace("stone_bricks", "BRK")
    .replace("grass_block", "TRF").replace("dirt_path", "PTH")
    .replace("wall_torch", "LGT").replace("spruce_", "S_").replace("oak_", "O_")
    .replace("farmland", "FRM").replace("copper_block", "COP").replace("planks", "PLK")
  if s.len > 5: s.setLen(5)
  s

proc countChangedCells*(job: VisualAuditJob): int =
  ## Count cells whose block ID differs between before and after volumes.
  for x in job.x1 .. job.x2:
    for y in job.y1 .. job.y2:
      for z in job.z1 .. job.z2:
        let p: BlockPos = (x, y, z)
        if job.beforeBlocks.getOrDefault(p) != job.afterBlocks.getOrDefault(p):
          inc result

proc renderSliceCanvas*(job: VisualAuditJob, axis: string, plane: int, capturedAt: string): RgbCanvas =
  ## Render a paired Before/After 2D plan or vertical section with bound metadata.
  let
    horizMin = if axis == "x": job.z1 else: job.x1
    cols = max(1, (if axis == "x": job.z2 - job.z1 else: job.x2 - job.x1) + 1)
    rows = max(1, (if axis == "y": job.z2 - job.z1 else: job.y2 - job.y1) + 1)
    panelW = max(260, 56 + cols * TilePitch)
    width = max(760, panelW * 2 + 24)
    headerH = 74
    height = headerH + 34 + rows * TilePitch + 28
  result = newCanvas(width, height, PaperCol)
  let
    title = (if axis == "y": &"FLOOR PLAN Y={plane}" else: &"SECTION {axis.toUpperAscii}={plane}") &
      &"  |  {job.taskKind} ({job.label})"
    statusStr = if job.verifiedOk: "VERIFIED" else: "OPEN/DEFECT"
    regionStr = &"X={job.x1}..{job.x2} Y={job.y1}..{job.y2} Z={job.z1}..{job.z2}"
    meta1 = &"{job.worldTag} | {capturedAt} | BUILD {shortHash(job.buildId)}/{shortHash(job.luaBuildId)} | {statusStr}"
    meta2 = &"T={job.tickBefore}->{job.tickAfter} | {regionStr} | CHANGED={countChangedCells(job)}"
  result.drawText(14, 10, title, InkCol, 2)
  result.drawText(14, 30, meta1, SubtleCol, 1)
  result.drawText(14, 42, meta2, SubtleCol, 1)

  for idx in 0 .. 1:
    let
      startX = 48 + panelW * idx
      blocks = if idx == 0: job.beforeBlocks else: job.afterBlocks
      lights = if idx == 0: job.beforeLight else: job.afterLight
    result.drawText(startX, headerH - 14, if idx == 0: "BEFORE" else: "AFTER", MintCol, 2)
    result.drawText(startX - 36, headerH + 4, if axis == "y": "Z/X" elif axis == "x": "Y/Z" else: "Y/X", SubtleCol, 1)
    for col in 0 ..< cols:
      result.drawText(startX + col * TilePitch + 4, headerH + 4, $(horizMin + col), InkCol, 1)
    for row in 0 ..< rows:
      let
        v = if axis == "y": job.z1 + row else: job.y2 - row
        topY = headerH + 16 + row * TilePitch
      result.drawText(startX - 36, topY + 14, $v, InkCol, 1)
      for col in 0 ..< cols:
        let
          x = startX + col * TilePitch
          p: BlockPos =
            case axis
            of "x": (plane, v, job.z1 + col)
            of "z": (job.x1 + col, v, plane)
            else: (job.x1 + col, plane, v)
          blk = blocks.getOrDefault(p)
          light = lights.getOrDefault(p, -1)
          changed = job.beforeBlocks.getOrDefault(p) != job.afterBlocks.getOrDefault(p)
          fill = blockFillColor(blk, light)
          border = if changed: MintCol else: (23'u8, 37'u8, 52'u8)
        result.fillRect(x, topY, TilePitch - 2, TilePitch - 2, fill)
        result.drawRect(x, topY, TilePitch - 2, TilePitch - 2, border, if changed: 2 else: 1)
        result.drawText(x + 3, topY + 4, shortBlockLabel(blk), InkCol, 1)
        if light >= 0:
          result.drawText(x + 12, topY + 22, $light, LightCol, 1)
  result.drawText(14, height - 18, "MINT OUTLINE = BLOCK CHANGE | GOLD = BLOCK LIGHT 0..15 | PRIVATE ACTUAL-WORLD CAPTURE", SubtleCol, 1)

proc renderEyePanel(c: var RgbCanvas, vx, vy, vw, vh: int, job: VisualAuditJob,
    blocks: Table[BlockPos, string]) =
  ## Project one 3D standing eye-height view into the target viewport rectangle.
  c.fillRect(vx, vy, vw, vh, SkyCol)
  let
    rad = degToRad(job.eyeYaw)
    side = sin(rad)
    fwd = cos(rad)
    eyeX = job.eyeX
    eyeY = job.eyeY
    eyeZ = job.eyeZ
    exCell = int(floor(eyeX))
    eyCell = int(floor(eyeY))
    ezCell = int(floor(eyeZ))
    scale = float64(vw) * 0.44
    cx = float64(vx) + float64(vw) * 0.5
    cy = float64(vy) + float64(vh) * 0.54
  var cells: seq[tuple[rank: int, p: BlockPos, name: string]]
  for p, name in blocks:
    if name in ["", "air", "cave_air", "grass", "tall_grass", "fern"]: continue
    let
      dx = float64(p.x) + 0.5 - eyeX
      dz = float64(p.z) + 0.5 - eyeZ
    if dx * side - dz * fwd <= 0.15: continue
    let rank = abs(p.x - exCell) + abs(p.z - ezCell) + abs(p.y - eyCell)
    cells.add (rank, p, name)
  cells.sort(SortOrder.Descending)

  proc proj(px, py, pz: float64): Pt2 =
    let
      dx = px - eyeX
      dz = pz - eyeZ
      depth = max(0.05, dx * side - dz * fwd)
    (cx + scale * (dx * fwd + dz * side) / depth, cy - scale * (py - eyeY) / depth)

  for (_, p, name) in cells:
    var
      x0 = float64(p.x)
      y0 = float64(p.y)
      z0 = float64(p.z)
      x1 = x0 + 1.0
      y1 = y0 + 1.0
      z1 = z0 + 1.0
    if name == "snow": y1 -= 0.875
    elif name == "dirt_path": y1 -= 0.0625
    elif name.endsWith("_slab"): y1 -= 0.5
    elif name.endsWith("torch") or name.endsWith("_fence"):
      x0 += 0.40; z0 += 0.40; x1 -= 0.40; z1 -= 0.40
      if name.endsWith("torch"): y1 -= 0.375
    let cols = blockPalette3d(name)
    if eyeX < x0 or eyeX > x1:
      let xx = if eyeX < x0: x0 else: x1
      c.fillPoly([proj(xx, y0, z0), proj(xx, y1, z0), proj(xx, y1, z1), proj(xx, y0, z1)],
        cols[2], EdgeCol, vx, vy, vx + vw, vy + vh)
    if eyeZ < z0 or eyeZ > z1:
      let zz = if eyeZ < z0: z0 else: z1
      c.fillPoly([proj(x0, y0, zz), proj(x1, y0, zz), proj(x1, y1, zz), proj(x0, y1, zz)],
        cols[1], EdgeCol, vx, vy, vx + vw, vy + vh)
    if eyeY > y1 or eyeY < y0:
      let yy = if eyeY > y1: y1 else: y0
      c.fillPoly([proj(x0, yy, z0), proj(x1, yy, z0), proj(x1, yy, z1), proj(x0, yy, z1)],
        cols[0], EdgeCol, vx, vy, vx + vw, vy + vh)

proc renderEyeCanvas*(job: VisualAuditJob, capturedAt: string): RgbCanvas =
  ## Render paired Before/After standing eye-height perspective views with metadata.
  const
    vw = 560
    vh = 380
    width = vw * 2 + 24
    height = vh + 106
  result = newCanvas(width, height, PaperCol)
  let
    statusStr = if job.verifiedOk: "VERIFIED" else: "OPEN/DEFECT"
    regionStr = &"X={job.x1}..{job.x2} Y={job.y1}..{job.y2} Z={job.z1}..{job.z2}"
    title = &"EYE VIEW | {job.taskKind} ({job.label}) | {statusStr}"
    meta = &"{job.worldTag} | {capturedAt} | BUILD {shortHash(job.buildId)}/{shortHash(job.luaBuildId)} | T={job.tickBefore}->{job.tickAfter}"
  result.drawText(12, 10, title, InkCol, 2)
  result.drawText(12, 30, meta, SubtleCol, 1)
  result.drawText(12, 46, "BEFORE", MintCol, 2)
  result.drawText(16 + vw, 46, "AFTER", MintCol, 2)
  result.renderEyePanel(8, 64, vw, vh, job, job.beforeBlocks)
  result.renderEyePanel(16 + vw, 64, vw, vh, job, job.afterBlocks)
  result.drawText(12, height - 24, &"EYE ({job.eyeX:.1f},{job.eyeY:.1f},{job.eyeZ:.1f}) YAW {job.eyeYaw:.0f} | {regionStr} | CHANGED={countChangedCells(job)}", InkCol, 1)
  result.drawText(12, height - 12, "MATCHED ACTUAL-WORLD GEOMETRY | PRIVATE AUDIT VIEW (ZERO PLAYER CHAT/INVENTORY)", SubtleCol, 1)

proc encodeRows(blocks: Table[BlockPos, string]): JsonNode =
  ## Serialize non-air blocks in site_view/street_view compatible JSON format.
  result = newJArray()
  var keys: seq[BlockPos]
  for p in blocks.keys: keys.add p
  keys.sort()
  for p in keys:
    let b = blocks[p]
    if b.len > 0 and b != "air":
      result.add %*{"x": p.x, "y": p.y, "z": p.z, "block": b}

proc encodeLightRows(job: VisualAuditJob, lights: Table[BlockPos, int]): JsonNode =
  ## Serialize complete light coverage for the bounded box (defaulting 0 when unread).
  result = newJArray()
  for x in job.x1 .. job.x2:
    for y in job.y1 .. job.y2:
      for z in job.z1 .. job.z2:
        let lv = clamp(lights.getOrDefault((x, y, z), 0), 0, 15)
        result.add %*{"x": x, "y": y, "z": z, "block": $lv}

proc atomicWriteBytes(path, data: string) =
  ## Write a file atomically via a temporary sibling file and rename.
  createDir(path.parentDir)
  let tmp = path & ".tmp"
  writeFile(tmp, data)
  moveFile(tmp, path)

proc pruneOldAudits(dir: string) =
  ## Keep audit directory bounded to the newest MaxAuditSets captures.
  var jsons: seq[string]
  for kind, path in walkDir(dir):
    if kind == pcFile and path.endsWith(".json"):
      jsons.add path
  if jsons.len <= MaxAuditSets: return
  jsons.sort()
  let removeCount = jsons.len - MaxAuditSets
  for i in 0 ..< removeCount:
    let base = jsons[i][0 ..< jsons[i].len - 5]
    for suffix in [".json", "_plan.png", "_section.png", "_eye.png"]:
      if fileExists(base & suffix):
        try: removeFile(base & suffix)
        except OSError: discard

proc writeVisualAuditNow*(dir: string, job: VisualAuditJob, serial = 0): VisualAuditResult =
  ## Render and atomically write all private actual-world audit images and metadata JSON.
  createDir(dir)
  let
    ts = now().utc().format("yyyyMMdd'T'HHmmss'Z'")
    capturedAt = now().utc().format("yyyy-MM-dd'T'HH:mm:ss'Z'")
    prefix = dir / &"{ts}_{serial:04d}_{sanitizeToken(job.folk)}_{sanitizeToken(job.taskKind)}_{sanitizeToken(job.label)}"
    planPath = prefix & "_plan.png"
    sectionPath = prefix & "_section.png"
    eyePath = prefix & "_eye.png"
    jsonPath = prefix & ".json"
    changed = countChangedCells(job)
    regionLabel = &"X={job.x1}..{job.x2} Y={job.y1}..{job.y2} Z={job.z1}..{job.z2}"

  let
    planImg = renderSliceCanvas(job, "y", clamp(job.sliceY, job.y1, job.y2), capturedAt)
    secAxis = if job.sectionAxis in ["x", "z"]: job.sectionAxis else: "z"
    secPlane = if secAxis == "x": clamp(job.sectionPlane, job.x1, job.x2)
      else: clamp(job.sectionPlane, job.z1, job.z2)
    secImg = renderSliceCanvas(job, secAxis, secPlane, capturedAt)
    eyeImg = renderEyeCanvas(job, capturedAt)

  atomicWriteBytes(planPath, encodePng(planImg))
  atomicWriteBytes(sectionPath, encodePng(secImg))
  atomicWriteBytes(eyePath, encodePng(eyeImg))

  let doc = %*{
    "meta": {
      "world": job.worldTag,
      "folk": job.folk,
      "taskKind": job.taskKind,
      "label": job.label,
      "buildId": job.buildId,
      "luaBuildId": job.luaBuildId,
      "tick": job.tickAfter,
      "tickBefore": job.tickBefore,
      "tickAfter": job.tickAfter,
      "capturedAt": capturedAt,
      "region": regionLabel,
      "verified": job.verifiedOk,
      "changedCells": changed,
      "summary": job.summary
    },
    "images": {
      "plan": planPath,
      "section": sectionPath,
      "eye": eyePath
    },
    "region": encodeRows(job.afterBlocks),
    "blockLightRegion": encodeLightRows(job, job.afterLight),
    "before": {
      "region": encodeRows(job.beforeBlocks),
      "blockLightRegion": encodeLightRows(job, job.beforeLight)
    }
  }
  atomicWriteBytes(jsonPath, $doc)
  pruneOldAudits(dir)
  VisualAuditResult(
    prefix: prefix,
    planPng: planPath,
    sectionPng: sectionPath,
    eyePng: eyePath,
    jsonPath: jsonPath,
    changedCount: changed
  )

proc auditWorkerLoop() {.thread.} =
  ## Off-tick worker thread draining queued visual audit renders.
  {.gcsafe.}:
    while true:
      var job: VisualAuditJob
      var outDir: string
      var seqNo = 0
      var hasJob = false
      withLock auditLock:
        while auditQueue.len == 0 and not auditStop:
          wait(auditCond, auditLock)
        if auditQueue.len > 0:
          job = auditQueue[0]
          auditQueue.delete(0)
          outDir = auditDir
          inc auditSerial
          seqNo = auditSerial
          auditBusy = true
          hasJob = true
        elif auditStop:
          auditBusy = false
          break
      if not hasJob: break
      try:
        let res = writeVisualAuditNow(outDir, job, seqNo)
        let line = &"{job.folk}: visual audit saved: {res.prefix} (changed={res.changedCount}, ok={job.verifiedOk}, plan+section+eye PNG)"
        withLock auditLock:
          auditLogs.add line
          auditBusy = false
      except CatchableError as e:
        let line = &"{job.folk}: visual audit write failed: {e.msg}"
        withLock auditLock:
          auditLogs.add line
          auditBusy = false

proc startVisualAudit*(baseDir: string) =
  ## Start the off-tick visual audit worker storing private views under baseDir/visual-audits.
  if baseDir.len == 0: return
  withLock auditLock:
    auditDir = baseDir / "visual-audits"
    if auditRunning: return
    auditStop = false
    auditBusy = false
    auditQueue.setLen(0)
    auditRunning = true
  createThread(auditThread, auditWorkerLoop)

proc enqueueVisualAudit*(job: VisualAuditJob) =
  ## Enqueue one bounded actual-world visual audit render off the server tick.
  let
    dx = job.x2 - job.x1 + 1
    dy = job.y2 - job.y1 + 1
    dz = job.z2 - job.z1 + 1
  if dx notin 1..16 or dy notin 1..16 or dz notin 1..16 or dx * dy * dz > 4096:
    return
  withLock auditLock:
    if not auditRunning or auditStop or auditQueue.len >= 16: return
    auditQueue.add job
  signal(auditCond)

proc visualAuditQuiescent*(): bool =
  ## Report whether no visual audit jobs are queued or actively rendering.
  withLock auditLock:
    result = (not auditBusy) and (auditQueue.len == 0)

proc takeVisualAuditLogs*(): seq[string] =
  ## Drain diagnostic log lines emitted by the background visual audit worker.
  withLock auditLock:
    if auditLogs.len > 0:
      swap(result, auditLogs)

proc shutdownVisualAudit*() =
  ## Drain and join the visual audit worker cleanly before library disposal.
  var wasRunning = false
  withLock auditLock:
    wasRunning = auditRunning
    auditStop = true
  if wasRunning:
    signal(auditCond)
    joinThread(auditThread)
  withLock auditLock:
    auditRunning = false
    auditBusy = false
    auditStop = false
    auditQueue.setLen(0)
    auditLogs.setLen(0)
