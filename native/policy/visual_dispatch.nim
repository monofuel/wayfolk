## Enqueue automatic private actual-world visual audits when build/repair/audit tasks finish (#127).

import
  std/[hashes, math, os, strutils],
  ../[visual_audit],
  ../bot/[blueprints, types],
  ./[actors, logging]

proc detectWorldTag(baseDir: string): string =
  ## Derive a non-private server/world label from environment or server directory.
  let envTag = getEnv("WAYFOLK_WORLD_NAME").strip()
  if envTag.len > 0: return envTag
  let low = baseDir.toLowerAscii()
  if "softmax" in low or low.startsWith("/srv/wayfolk"): return "softmax"
  if "wayfolk-server" in low or "snowhaven" in low: return "snowhaven"
  let parent = baseDir.parentDir.parentDir.lastPathPart
  if parent.len > 0 and parent != ".": return parent
  "wayfolk"

proc buildCamera(task: BotTask, vol: VisualVolume): tuple[ex, ey, ez, yaw: float64, sliceY: int, secAxis: string, secPlane: int] =
  ## Choose a useful standing eye-height camera and floor/section planes for a completed task.
  let
    cx = float64(vol.x1 + vol.x2 + 1) * 0.5
    cz = float64(vol.z1 + vol.z2 + 1) * 0.5
  if task.kind == tkBuild:
    let
      ed = entranceDir(task.buildFacing)
      ec = entranceCenter(task.blueprint, task.buildFacing)
      doorX = float64(task.origin.x + ec.dx) + 0.5
      doorZ = float64(task.origin.z + ec.dz) + 0.5
      dist = float64(max(task.blueprint.width, task.blueprint.depth)) * 0.75 + 2.5
      ex = doorX + float64(ed.dx) * dist - float64(ed.dz) * 1.5
      ez = doorZ + float64(ed.dz) * dist + float64(ed.dx) * 1.5
      ey = float64(task.origin.y) + 2.62
      yaw = radToDeg(arctan2(doorX - ex, -(doorZ - ez)))
      secAxis = if ed.dx != 0: "z" else: "x"
      secPlane = if secAxis == "z": task.origin.z + ec.dz else: task.origin.x + ec.dx
    return (ex, ey, ez, yaw, task.origin.y + 1, secAxis, secPlane)
  let
    ex = cx - 4.5
    ez = cz + 5.5
    ey = float64(clamp(task.tidyCenter.y, vol.y1, vol.y2)) + 1.62
    yaw = radToDeg(arctan2(cx - ex, -(cz - ez)))
  (ex, ey, ez, yaw, clamp(task.tidyCenter.y - 1, vol.y1, vol.y2), "z", int(floor(cz)))

proc emitVisualAudit*(folk: Folk, task: BotTask, baseDir, luaSig: string, doneOk: bool, doneMsg: string) =
  ## Enqueue an off-tick before/after private visual audit if this task captured bounded world volumes.
  if baseDir.len == 0: return
  if task.kind notin {tkBuild, tkTidyBase, tkBuildRoad}: return
  let hasBefore = task.visualBefore.valid
  let hasAfter = task.visualAfter.valid
  if not hasBefore and not hasAfter: return
  let beforeVol = if hasBefore: task.visualBefore else: task.visualAfter
  let afterVol = if hasAfter: task.visualAfter else: task.visualBefore
  if beforeVol.x1 != afterVol.x1 or beforeVol.y1 != afterVol.y1 or beforeVol.z1 != afterVol.z1 or
      beforeVol.x2 != afterVol.x2 or beforeVol.y2 != afterVol.y2 or beforeVol.z2 != afterVol.z2:
    return
  let
    cam = buildCamera(task, afterVol)
    label = if task.visualLabel.len > 0: task.visualLabel
      elif task.buildingKind.len > 0: task.buildingKind
      else: $task.kind
    buildTag = "gen" & $generation
    luaTag = if luaSig.len > 0: luaSig else: $hash("")
  var job = VisualAuditJob(
    folk: folk.name,
    taskKind: $task.kind,
    label: label,
    worldTag: detectWorldTag(baseDir),
    buildId: buildTag,
    luaBuildId: luaTag,
    tickBefore: beforeVol.tick,
    tickAfter: afterVol.tick,
    x1: afterVol.x1, y1: afterVol.y1, z1: afterVol.z1,
    x2: afterVol.x2, y2: afterVol.y2, z2: afterVol.z2,
    beforeBlocks: beforeVol.blocks,
    beforeLight: beforeVol.light,
    afterBlocks: afterVol.blocks,
    afterLight: afterVol.light,
    sliceY: cam.sliceY,
    sectionAxis: cam.secAxis,
    sectionPlane: cam.secPlane,
    eyeX: cam.ex, eyeY: cam.ey, eyeZ: cam.ez, eyeYaw: cam.yaw,
    verifiedOk: doneOk,
    summary: doneMsg[0 ..< min(doneMsg.len, 240)]
  )
  enqueueVisualAudit(job)
  # Emit companion bounded captures for any reported findings spanning wider than 16x16x16 (#127).
  for idx, extra in task.visualExtras:
    if not extra.valid: continue
    let
      ecx = float64(extra.x1 + extra.x2 + 1) * 0.5
      ecz = float64(extra.z1 + extra.z2 + 1) * 0.5
      eex = ecx - 4.5
      eez = ecz + 5.5
      eMidY = (extra.y1 + extra.y2) div 2
      eey = float64(clamp(eMidY + 1, extra.y1, extra.y2)) + 1.62
      eyaw = radToDeg(arctan2(ecx - eex, -(ecz - eez)))
    var cjob = VisualAuditJob(
      folk: folk.name,
      taskKind: $task.kind,
      label: label & "_c" & $(idx + 1),
      worldTag: detectWorldTag(baseDir),
      buildId: buildTag,
      luaBuildId: luaTag,
      tickBefore: extra.tick,
      tickAfter: extra.tick,
      x1: extra.x1, y1: extra.y1, z1: extra.z1,
      x2: extra.x2, y2: extra.y2, z2: extra.z2,
      beforeBlocks: extra.blocks,
      beforeLight: extra.light,
      afterBlocks: extra.blocks,
      afterLight: extra.light,
      sliceY: clamp(eMidY, extra.y1, extra.y2),
      sectionAxis: "z",
      sectionPlane: int(floor(ecz)),
      eyeX: eex, eyeY: eey, eyeZ: eez, eyeYaw: eyaw,
      verifiedOk: doneOk,
      summary: doneMsg[0 ..< min(doneMsg.len, 240)]
    )
    enqueueVisualAudit(cjob)

proc drainVisualAuditLogs*() =
  ## Forward background visual audit diagnostics to the server DevLog (never player chat).
  for line in takeVisualAuditLogs():
    log(line)
