## Capture bounded, metadata-bound read-only world volumes for #127 visual checks
## and render matched before/after floor plans, vertical sections, and eye-level views.
##
## Usage:
##   nim r scripts/capture_view.nim \
##     --world snowhaven|softmax \
##     --box X1,Y1,Z1,X2,Y2,Z2 \
##     --out snapshot.json \
##     [--pair before.json] \
##     [--from-audit server/wayfolk/visual-audits/xxx.json] \
##     [--shapes] \
##     [--slice y:71:plan.png] \
##     [--street -14,66.6,-343,140:eye.png]
##
## Enforces the 16x16x16 (4096-cell) read-only bound, omits player names/chat/inventories,
## binds world/build/lua/tick/region/capture-time metadata into the snapshot and rendered PNGs,
## and tears down all temporary SVG files on exit.

import
  std/[json, os, osproc, parseopt, streams, strformat, strutils, times]

type
  SliceSpec = object
    axis: string
    plane: int
    outPng: string

  StreetSpec = object
    ex, ey, ez, yaw: string
    outPng: string

  Config = object
    world: string
    sshHost: string
    baseUrl: string
    x1, y1, z1, x2, y2, z2: int
    hasBox: bool
    outPath: string
    pairPath: string
    fromAuditPath: string
    withShapes: bool
    slices: seq[SliceSpec]
    streets: seq[StreetSpec]

const
  SoftmaxSsh = "wayfolk@wayfolk-softmax.tail0f4a29.ts.net"
  PqKex = "KexAlgorithms=mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com"

proc die(msg: string) {.noreturn.} =
  stderr.writeLine("capture_view error: " & msg)
  quit(1)

proc runChecked(cmd: string, args: seq[string], stdinData = ""): string =
  let p = startProcess(cmd, args = args, options = {poUsePath, poStdErrToStdOut})
  defer: p.close()
  if stdinData.len > 0:
    p.inputStream.write(stdinData)
    p.inputStream.flush()
  p.inputStream.close()
  result = p.outputStream.readAll()
  let code = p.waitForExit()
  if code != 0:
    die(&"command failed ({code}): {cmd} {args.join(\" \")}\n{result}")

proc httpGet(cfg: Config, path: string): string =
  let url = cfg.baseUrl & path
  if cfg.sshHost.len > 0:
    runChecked("ssh", @["-o", PqKex, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
      cfg.sshHost, &"curl -fsS {quoteShell(url)}"])
  else:
    runChecked("curl", @["-fsS", url])

proc httpPostJson(cfg: Config, path, body: string): string =
  let url = cfg.baseUrl & path
  if cfg.sshHost.len > 0:
    runChecked("ssh", @["-o", PqKex, "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
      cfg.sshHost, &"curl -fsS -X POST -H 'Content-Type: application/json' --data-binary @- {quoteShell(url)}"],
      stdinData = body)
  else:
    runChecked("curl", @["-fsS", "-X", "POST", "-H", "Content-Type: application/json",
      "--data-binary", "@-", url], stdinData = body)

proc evalLua(cfg: Config, folk, code: string): JsonNode =
  let body = $(%*{"folk": folk, "code": code})
  let raw = httpPostJson(cfg, "/lua", body)
  parseJson(raw)

proc captureBox(cfg: Config, folk: string): tuple[region, light, shapes: JsonNode] =
  let initCode = &"""
_G._wfCapPending = _G._wfCapPending or {{}}
_G._wfCapDone = _G._wfCapDone or {{}}
if on_query ~= _G._wfCapFn then
  local orig = on_query
  on_query = function(id, reply)
    if _G._wfCapPending[id] then
      _G._wfCapDone[id] = reply
      _G._wfCapPending[id] = nil
      return
    end
    if orig then return orig(id, reply) end
  end
  _G._wfCapFn = on_query
end
local rId = query.region({cfg.x1},{cfg.y1},{cfg.z1},{cfg.x2},{cfg.y2},{cfg.z2})
local lId = query.blockLightRegion({cfg.x1},{cfg.y1},{cfg.z1},{cfg.x2},{cfg.y2},{cfg.z2})
_G._wfCapPending[rId] = true
_G._wfCapPending[lId] = true
return string.format("%d,%d", rId, lId)
"""
  let idsStr = evalLua(cfg, folk, initCode){"result"}.getStr
  let idParts = idsStr.split(',')
  if idParts.len != 2: die("failed to queue region/light queries: " & idsStr)
  let rId = parseInt(idParts[0])
  let lId = parseInt(idParts[1])

  let pollCode = &"""
local r = _G._wfCapDone[{rId}]
local l = _G._wfCapDone[{lId}]
if not (r and l) then return "WAIT" end
_G._wfCapDone[{rId}] = nil
_G._wfCapDone[{lId}] = nil
local function encRows(rows)
  local out = {{}}
  for i = 1, #(rows or {{}}) do
    local e = rows[i]
    out[#out+1] = string.format('{{"x":%d,"y":%d,"z":%d,"block":"%s"}}', e.x, e.y, e.z, tostring(e.block):gsub('"',''))
  end
  return "[" .. table.concat(out, ",") .. "]"
end
return '{{"region":' .. encRows(r) .. ',"blockLightRegion":' .. encRows(l) .. '}}'
"""
  var parsed: JsonNode = nil
  for attempt in 0 ..< 40:
    let res = evalLua(cfg, folk, pollCode){"result"}.getStr
    if res != "WAIT":
      parsed = parseJson(res)
      break
    sleep(150)
  if parsed == nil:
    die("timed out waiting for region/blockLightRegion query results")
  result.region = parsed["region"]
  result.light = parsed["blockLightRegion"]
  result.shapes = newJObject()

  if cfg.withShapes:
    var need: seq[tuple[x, y, z: int, blk: string]]
    for row in result.region:
      let blk = row["block"].getStr
      if blk.endsWith("_slab") or blk.endsWith("_door") or blk.endsWith("_wall_sign"):
        need.add (row["x"].getInt, row["y"].getInt, row["z"].getInt, blk)
    var idx = 0
    while idx < need.len:
      let stop = min(need.len, idx + 24)
      var reqLines: seq[string]
      for k in idx ..< stop:
        let item = need[k]
        reqLines.add &"ids[#ids+1] = {{id=query.inspect({item.x},{item.y},{item.z}), k='{item.x},{item.y},{item.z}', b='{item.blk}'}}; _G._wfCapPending[ids[#ids].id] = true"
      let batchStart = &"""
local ids = {{}}
{reqLines.join("\n")}
_G._wfCapShapeBatch = ids
return tostring(#ids)
"""
      discard evalLua(cfg, folk, batchStart)
      let batchPoll = """
local ids = _G._wfCapShapeBatch or {}
for _, it in ipairs(ids) do
  if not _G._wfCapDone[it.id] then return "WAIT" end
end
local parts = {}
for _, it in ipairs(ids) do
  local d = _G._wfCapDone[it.id] or {}
  _G._wfCapDone[it.id] = nil
  local val = ""
  if it.b:sub(-5) == "_slab" then
    val = tostring(d.slabType or d.type or "")
  elseif it.b:sub(-5) == "_door" then
    local open = d.open and "open" or "closed"
    val = open .. "-" .. tostring(d.facing or "")
  elseif it.b:sub(-10) == "_wall_sign" then
    val = tostring(d.facing or "")
  end
  if val ~= "" then
    parts[#parts+1] = string.format('"%s":"%s"', it.k, val:gsub('"',''))
  end
end
_G._wfCapShapeBatch = nil
return "{" .. table.concat(parts, ",") .. "}"
"""
      for attempt in 0 ..< 40:
        let res = evalLua(cfg, folk, batchPoll){"result"}.getStr
        if res != "WAIT":
          let batchObj = parseJson(res)
          for k, v in batchObj.pairs:
            result.shapes[k] = v
          break
        sleep(150)
      idx = stop

proc renderSvgToPng(svgPath, pngPath: string) =
  createDir(pngPath.parentDir)
  let rsvg = findExe("rsvg-convert")
  if rsvg.len > 0:
    discard runChecked(rsvg, @["-o", pngPath, svgPath])
  else:
    discard runChecked("nix", @["shell", "nixpkgs#librsvg", "-c", "rsvg-convert", "-o", pngPath, svgPath])

proc parseArgs(): Config =
  result.baseUrl = "http://127.0.0.1:25595"
  var p = initOptParser(shortNoVal = {}, longNoVal = @["shapes"])
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdShortOption, cmdLongOption:
      case p.key
      of "world":
        result.world = p.val
        if p.val.toLowerAscii() == "softmax":
          result.sshHost = SoftmaxSsh
      of "ssh": result.sshHost = p.val
      of "url": result.baseUrl = p.val
      of "out": result.outPath = p.val
      of "pair": result.pairPath = p.val
      of "from-audit": result.fromAuditPath = p.val
      of "shapes": result.withShapes = true
      of "box":
        let f = p.val.split(',')
        if f.len != 6: die("--box expects X1,Y1,Z1,X2,Y2,Z2")
        result.x1 = parseInt(f[0]); result.y1 = parseInt(f[1]); result.z1 = parseInt(f[2])
        result.x2 = parseInt(f[3]); result.y2 = parseInt(f[4]); result.z2 = parseInt(f[5])
        result.hasBox = true
      of "slice":
        let f = p.val.split(':')
        if f.len != 3: die("--slice expects axis:plane:out.png")
        result.slices.add SliceSpec(axis: f[0], plane: parseInt(f[1]), outPng: f[2])
      of "street":
        let f = p.val.split(':')
        if f.len != 2: die("--street expects ex,ey,ez,yaw:out.png")
        let c = f[0].split(',')
        if c.len != 4: die("--street camera expects ex,ey,ez,yaw")
        result.streets.add StreetSpec(ex: c[0], ey: c[1], ez: c[2], yaw: c[3], outPng: f[1])
      else: die("unknown option: " & p.key)
    of cmdArgument:
      die("unexpected argument: " & p.key)
  if result.fromAuditPath.len > 0:
    return
  if result.world.len == 0 or not result.hasBox or result.outPath.len == 0:
    die("required: --world, --box X1,Y1,Z1,X2,Y2,Z2, --out SNAPSHOT.json (or --from-audit AUDIT.json)")
  if result.x1 > result.x2 or result.y1 > result.y2 or result.z1 > result.z2:
    die("box min coordinates must be <= max coordinates")
  let dx = result.x2 - result.x1 + 1
  let dy = result.y2 - result.y1 + 1
  let dz = result.z2 - result.z1 + 1
  if dx > 16 or dy > 16 or dz > 16 or dx * dy * dz > 4096:
    die(&"box {dx}x{dy}x{dz} exceeds bounded 16x16x16 (4096) read limit")

proc main() =
  let cfg = parseArgs()
  let scriptDir = currentSourcePath().parentDir()
  var tempFiles: seq[string]
  if cfg.fromAuditPath.len > 0:
    let doc = parseFile(cfg.fromAuditPath)
    let tmpBefore = getTempDir() / &"wf_cap_audit_before_{getCurrentProcessId()}.json"
    let tmpAfter = getTempDir() / &"wf_cap_audit_after_{getCurrentProcessId()}.json"
    tempFiles.add tmpBefore
    tempFiles.add tmpAfter
    try:
      let beforeDoc = %*{"meta": doc["meta"], "region": doc["before"]["region"], "blockLightRegion": doc["before"]["blockLightRegion"]}
      let afterDoc = %*{"meta": doc["meta"], "region": doc["region"], "blockLightRegion": doc["blockLightRegion"]}
      writeFile(tmpBefore, $beforeDoc)
      writeFile(tmpAfter, $afterDoc)
      for idx, sl in cfg.slices:
        let tmpSvg = getTempDir() / &"wf_cap_slice_{getCurrentProcessId()}_{idx}.svg"
        tempFiles.add tmpSvg
        discard runChecked("nim", @["r", "--hints:off", "--warnings:off", scriptDir / "site_view.nim",
          tmpBefore, tmpAfter, sl.axis, $sl.plane, tmpSvg])
        renderSvgToPng(tmpSvg, sl.outPng)
        echo &"rendered audit slice {sl.axis}={sl.plane} -> {sl.outPng}"
      for idx, st in cfg.streets:
        let tmpSvg = getTempDir() / &"wf_cap_street_{getCurrentProcessId()}_{idx}.svg"
        tempFiles.add tmpSvg
        discard runChecked("nim", @["r", "--hints:off", "--warnings:off", scriptDir / "street_view.nim",
          tmpBefore, tmpAfter, st.ex, st.ey, st.ez, st.yaw, tmpSvg])
        renderSvgToPng(tmpSvg, st.outPng)
        echo &"rendered audit street ({st.ex},{st.ey},{st.ez} yaw={st.yaw}) -> {st.outPng}"
    finally:
      for f in tempFiles:
        if fileExists(f): removeFile(f)
    return
  let status = parseJson(httpGet(cfg, "/status"))
  if not status.hasKey("folks") or status["folks"].len == 0:
    die("no active folk reported by /status")
  let folk = status["folks"][0]{"identity"}.getStr(status["folks"][0]{"name"}.getStr)
  let tick = status{"tick"}.getBiggestInt
  let reload = status{"reload"}
  let buildId = if reload != nil: reload{"buildId"}.getStr else: ""
  let luaBuildId = if reload != nil: reload{"luaBuildId"}.getStr else: ""
  let capturedAt = now().utc().format("yyyy-MM-dd'T'HH:mm:ss'Z'")
  let regionLabel = &"X={cfg.x1}..{cfg.x2} Y={cfg.y1}..{cfg.y2} Z={cfg.z1}..{cfg.z2}"

  let (region, light, shapes) = captureBox(cfg, folk)
  let expectedCells = (cfg.x2 - cfg.x1 + 1) * (cfg.y2 - cfg.y1 + 1) * (cfg.z2 - cfg.z1 + 1)
  if light.len != expectedCells:
    die(&"incomplete light coverage: got {light.len}, expected {expectedCells}")

  var doc = %*{
    "meta": {
      "world": cfg.world,
      "buildId": buildId,
      "luaBuildId": luaBuildId,
      "tick": tick,
      "capturedAt": capturedAt,
      "region": regionLabel
    },
    "region": region,
    "blockLightRegion": light
  }
  if shapes.len > 0:
    doc["shapes"] = shapes

  createDir(cfg.outPath.parentDir)
  writeFile(cfg.outPath, $doc)
  echo &"captured {cfg.world} {regionLabel} ({region.len} blocks, {light.len} light, build={buildId[0 ..< min(8, buildId.len)]}/{luaBuildId[0 ..< min(8, luaBuildId.len)]}) -> {cfg.outPath}"

  let beforeJson = if cfg.pairPath.len > 0: cfg.pairPath else: cfg.outPath
  try:
    for idx, sl in cfg.slices:
      let tmpSvg = getTempDir() / &"wf_cap_slice_{getCurrentProcessId()}_{idx}.svg"
      tempFiles.add tmpSvg
      discard runChecked("nim", @["r", "--hints:off", "--warnings:off", scriptDir / "site_view.nim",
        beforeJson, cfg.outPath, sl.axis, $sl.plane, tmpSvg])
      renderSvgToPng(tmpSvg, sl.outPng)
      echo &"rendered slice {sl.axis}={sl.plane} -> {sl.outPng}"
    for idx, st in cfg.streets:
      let tmpSvg = getTempDir() / &"wf_cap_street_{getCurrentProcessId()}_{idx}.svg"
      tempFiles.add tmpSvg
      discard runChecked("nim", @["r", "--hints:off", "--warnings:off", scriptDir / "street_view.nim",
        beforeJson, cfg.outPath, st.ex, st.ey, st.ez, st.yaw, tmpSvg])
      renderSvgToPng(tmpSvg, st.outPng)
      echo &"rendered street ({st.ex},{st.ey},{st.ez} yaw={st.yaw}) -> {st.outPng}"
  finally:
    for f in tempFiles:
      if fileExists(f):
        removeFile(f)

when isMainModule: main()
