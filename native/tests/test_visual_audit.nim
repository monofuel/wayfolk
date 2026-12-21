## Verify automatic #127 private visual audit capture, pure-Nim PNG rendering,
## off-tick worker lifecycle, and build/yard before/after hooks.

import
  std/[json, options, os, strformat, strutils, tables],
  bot/[build_checks, builder, types, visual_capture, yard],
  visual_audit

const PngMagic = "\x89PNG\r\n\x1A\n"

block pngEncoderAndMetadata:
  let tmpDir = getTempDir() / ("wf_test_visual_audit_" & $getCurrentProcessId())
  removeDir(tmpDir)
  defer: removeDir(tmpDir)

  var beforeB, afterB: Table[BlockPos, string]
  var beforeL, afterL: Table[BlockPos, int]
  for x in 0..4:
    for z in 0..4:
      beforeB[(x, 70, z)] = "grass_block"
      afterB[(x, 70, z)] = "grass_block"
      for y in 70..73:
        beforeL[(x, y, z)] = 10
        afterL[(x, y, z)] = 12
  afterB[(2, 71, 2)] = "cobblestone"
  afterB[(2, 72, 2)] = "torch"
  afterL[(2, 72, 2)] = 14

  let job = VisualAuditJob(
    folk: "Wayfarer",
    taskKind: "tkBuild",
    label: "house",
    worldTag: "snowhaven",
    buildId: "gen12",
    luaBuildId: "c61bc96c",
    tickBefore: 1000,
    tickAfter: 1250,
    x1: 0, y1: 70, z1: 0, x2: 4, y2: 73, z2: 4,
    beforeBlocks: beforeB, beforeLight: beforeL,
    afterBlocks: afterB, afterLight: afterL,
    sliceY: 71, sectionAxis: "z", sectionPlane: 2,
    eyeX: 2.5, eyeY: 72.62, eyeZ: 7.5, eyeYaw: 0.0,
    verifiedOk: true,
    summary: "Finished building house."
  )
  let res = writeVisualAuditNow(tmpDir, job, 1)
  doAssert res.changedCount == 2
  for p in [res.planPng, res.sectionPng, res.eyePng]:
    doAssert fileExists(p)
    let bytes = readFile(p)
    doAssert bytes.startsWith(PngMagic)
    doAssert "IHDR" in bytes and "IDAT" in bytes and "IEND" in bytes
  let metaDoc = parseFile(res.jsonPath)
  doAssert metaDoc["meta"]["world"].getStr == "snowhaven"
  doAssert metaDoc["meta"]["buildId"].getStr == "gen12"
  doAssert metaDoc["meta"]["luaBuildId"].getStr == "c61bc96c"
  doAssert metaDoc["meta"]["changedCells"].getInt == 2
  doAssert metaDoc["meta"]["verified"].getBool
  doAssert metaDoc["region"].len > metaDoc["before"]["region"].len
  doAssert "chat" notin $metaDoc and "inventory" notin $metaDoc

  # Unchanged volume must produce different rendered PNG bytes from changed volume.
  var sameJob = job
  sameJob.afterBlocks = beforeB
  let resSame = writeVisualAuditNow(tmpDir, sameJob, 2)
  doAssert resSame.changedCount == 0
  doAssert readFile(res.planPng) != readFile(resSame.planPng)
  doAssert readFile(res.eyePng) != readFile(resSame.eyePng)

block workerQueueAndQuiescence:
  let tmpBase = getTempDir() / ("wf_test_visual_worker_" & $getCurrentProcessId())
  removeDir(tmpBase)
  defer: removeDir(tmpBase)

  startVisualAudit(tmpBase)
  var blocks: Table[BlockPos, string]
  blocks[(0, 70, 0)] = "stone"
  let job = VisualAuditJob(
    folk: "Wayfarer", taskKind: "tkTidyBase", label: "audit",
    worldTag: "snowhaven", buildId: "gen1", luaBuildId: "abc12345",
    tickBefore: 10, tickAfter: 10,
    x1: 0, y1: 70, z1: 0, x2: 2, y2: 72, z2: 2,
    beforeBlocks: blocks, afterBlocks: blocks,
    sliceY: 70, sectionAxis: "z", sectionPlane: 0,
    eyeX: 1.5, eyeY: 71.62, eyeZ: 4.5, eyeYaw: 0.0,
    verifiedOk: true, summary: "clean audit"
  )
  enqueueVisualAudit(job)
  for _ in 0 ..< 100:
    if visualAuditQuiescent(): break
    sleep(20)
  doAssert visualAuditQuiescent()
  let logs = takeVisualAuditLogs()
  doAssert logs.len == 1 and "visual audit saved:" in logs[0]
  shutdownVisualAudit()

block buildAndYardAutomaticCapture:
  # tkTidyBase audit captures visualBefore & visualAfter automatically.
  var auditTask = BotTask(kind: tkTidyBase, buildingKind: "audit", tidyCenter: (0, 71, 0), tidyRadius: 3)
  for x in -2..2:
    for z in -2..2:
      auditTask.tidyBlocks[(x, 70, z)] = "grass_block"
      for y in 70..72: auditTask.tidyLight[(x, y, z)] = 12
  auditTask.auditRemnants()
  doAssert auditTask.finished and auditTask.ok
  doAssert auditTask.visualBefore.valid and auditTask.visualAfter.valid
  doAssert auditTask.visualBefore.blocks[(0, 70, 0)] == "grass_block"

  # tkBuild captures visualBefore at bsSurveySite and visualAfter + light at bsReadLight.
  var buildTask = BotTask(
    kind: tkBuild, buildingKind: "entrance", origin: (0, 71, 0), buildFacing: 0,
    blueprint: Blueprint(name: "entrance", width: 3, height: 4, depth: 3, cells: @[
      BlueprintCell(dx: 1, dy: 1, dz: 0, item: "oak_door", facing: "south")
    ]),
    buildPhase: bsSurveySite
  )
  let actor = ActorView(tick: 50, inventory: @[InvItem(item: "oak_door", count: 1), InvItem(item: "cobblestone", count: 16)])
  var site = "1,70,0,grass_block"
  for x in 0..2:
    for z in -3.. -1:
      site.add &";{x},70,{z},grass_block"
  buildTask.handleBuildReply(actor, "region", site)
  doAssert not buildTask.finished and buildTask.visualBefore.valid
  doAssert buildTask.visualBefore.blocks[(1, 70, 0)] == "grass_block"
  doAssert buildTask.visualBefore.blocks[(2, 70, -3)] == "grass_block"
  doAssert buildTask.visualBefore.x2 - buildTask.visualBefore.x1 + 1 <= 16
  buildTask.entryDoor = BlueprintCell(dx: 1, dy: 1, dz: 0, item: "oak_door", facing: "south")
  buildTask.visualAfter = captureMatchingVolume(buildTask.visualBefore,
    {(1, 70, 0): "grass_block", (1, 71, 0): "oak_door"}.toTable, 90)
  buildTask.buildHome = some((1, 72, -3))
  buildTask.buildPhase = bsReadLight
  let lq = buildTask.entryQuery()
  doAssert lq.kind == "blockLightRegion"
  doAssert lq.payload == &"{buildTask.visualBefore.x1},{buildTask.visualBefore.y1},{buildTask.visualBefore.z1},{buildTask.visualBefore.x2},{buildTask.visualBefore.y2},{buildTask.visualBefore.z2}"
  buildTask.entryReply("1,72,1,12;1,71,0,10")
  doAssert not buildTask.finished and buildTask.buildPhase == bsStreet
  doAssert buildTask.visualAfter.light[(1, 72, 1)] == 12

block breachAuditAnchorsOnActualFindings:
  # #127: Repro of T142123 breach audit bug — tidyCenter at (-23,71,54) inside a walled perimeter
  # with the only mob breach at (-13,70,54) and a masonry hole at (-15,70,57) (10 blocks east).
  # Automatic visualBefore/visualAfter MUST anchor on the actual reported findings so BOTH
  # (-13,70,54) and (-15,70,57) lie strictly inside the bounded <=16x16x16 audit volume.
  var task = BotTask(kind: tkTidyBase, buildingKind: "breach", tidyCenter: (-23, 71, 54), tidyRadius: 12)
  for x in -35.. -11:
    for z in 42..66:
      task.tidyBlocks[(x, 69, z)] = "grass_block"
      for y in 69..72: task.tidyLight[(x, y, z)] = 12
  # Enclose (-26..-13, 50..56) with a solid 3-high wall leaving a single breach gap at (-13, 70..71, 54).
  for x in -26.. -13:
    for dy in 0..2:
      task.tidyBlocks[(x, 70 + dy, 50)] = "cobblestone"
      task.tidyBlocks[(x, 70 + dy, 56)] = "cobblestone"
  for z in 50..56:
    for dy in 0..2:
      task.tidyBlocks[(-26, 70 + dy, z)] = "cobblestone"
      if z != 54:
        task.tidyBlocks[(-13, 70 + dy, z)] = "cobblestone"
  # Also place a masonry hole at (-15, 70, 57) surrounded on 3 sides by cobblestone.
  task.tidyBlocks[(-16, 70, 57)] = "cobblestone"
  task.tidyBlocks[(-14, 70, 57)] = "cobblestone"
  task.tidyBlocks[(-15, 70, 56)] = "cobblestone"
  task.tidyBlocks.del((-15, 69, 57))
  task.auditRemnants()
  doAssert task.finished and not task.ok
  doAssert "mob breach at -13,70,54" in task.message, "msg=" & task.message
  doAssert "masonry hole at -15,70,57" in task.message, "msg=" & task.message
  let v = task.visualBefore
  doAssert v.valid
  doAssert v.x2 - v.x1 + 1 <= 16 and v.y2 - v.y1 + 1 <= 16 and v.z2 - v.z1 + 1 <= 16
  doAssert -13 in v.x1..v.x2 and 70 in v.y1..v.y2 and 54 in v.z1..v.z2,
    &"breach (-13,70,54) excluded from audit bounds X={v.x1}..{v.x2} Y={v.y1}..{v.y2} Z={v.z1}..{v.z2}"
  doAssert -15 in v.x1..v.x2 and 70 in v.y1..v.y2 and 57 in v.z1..v.z2,
    &"hole (-15,70,57) excluded from audit bounds X={v.x1}..{v.x2} Y={v.y1}..{v.y2} Z={v.z1}..{v.z2}"

block wideSpanFindingsEmitCompanionCaptures:
  # #127: Regression for T153607 (16-wide span fitting in one <=16 volume) and T153235
  # (>16-wide findings across a radius-12 survey emitting companion volumes so zero targets are omitted).
  var fitBlocks: Table[BlockPos, string]
  var fitLight: Table[BlockPos, int]
  for x in -18..2:
    for z in 18..34:
      fitBlocks[(x, 70, z)] = "grass_block"
      fitLight[(x, 70, z)] = 12
  let exact16 = captureYardVolume(fitBlocks, fitLight, (-9, 71, 30),
    @[(-4, 70, 30), (-16, 70, 23), (-1, 66, 22)], 100)
  doAssert exact16.x2 - exact16.x1 + 1 <= 16 and exact16.z2 - exact16.z1 + 1 <= 16
  doAssert exact16.contains((-4, 70, 30))
  doAssert exact16.contains((-16, 70, 23))
  doAssert exact16.contains((-1, 66, 22))

  var wide = BotTask(kind: tkTidyBase, buildingKind: "breach", tidyCenter: (7, 71, -10), tidyRadius: 12)
  for x in -5..19:
    for z in -22..2:
      wide.tidyBlocks[(x, 69, z)] = "grass_block"
      for y in 69..74: wide.tidyLight[(x, y, z)] = 12
  # Place a masonry hole at (-4, 70, -1) and an overhanging cobblestone at (18, 72, -18) (22 blocks apart in X!).
  wide.tidyBlocks[(-5, 70, -1)] = "cobblestone"
  wide.tidyBlocks[(-3, 70, -1)] = "cobblestone"
  wide.tidyBlocks[(-4, 70, -2)] = "cobblestone"
  wide.tidyBlocks.del((-4, 69, -1))
  wide.tidyBlocks[(18, 72, -18)] = "cobblestone"
  wide.tidyBlocks[(17, 72, -18)] = "cobblestone"
  wide.tidyBlocks[(17, 71, -18)] = "cobblestone"
  wide.tidyBlocks[(17, 70, -18)] = "cobblestone"
  wide.auditRemnants()
  doAssert wide.finished and not wide.ok
  doAssert "masonry hole at -4,70,-1" in wide.message
  doAssert "overhanging cobblestone at 18,72,-18" in wide.message
  var allVols = @[wide.visualBefore] & wide.visualExtras
  doAssert allVols.len >= 2, "expected companion capture for 22-wide findings"
  for target in @[(-4, 70, -1), (18, 72, -18)]:
    var covered = false
    for vol in allVols:
      doAssert vol.x2 - vol.x1 + 1 <= 16 and vol.y2 - vol.y1 + 1 <= 16 and vol.z2 - vol.z1 + 1 <= 16
      if vol.contains(target): covered = true
    doAssert covered, "reported target omitted from visual audit + companions: " & $target
