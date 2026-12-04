## Read-only saved-scene diagnosis. It feeds the exact first survey to the
## installed reach/frontier algorithm inside an isolated policy runtime.
## No model, world movement, material change or physical-arrival claim.
import std/[json, os, strutils], bridge, policy

var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks: int64

proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)

proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc consumeLogs(): string =
  ## Drain policy diagnostics so the test can inspect the latest run's evidence.
  while pendingLogs() > 0: result.add takeLog() & "\n"

doAssert paramCount() in [1, 2], "Expected saved-layout JSON path and optional Lua directory"
let scene = parseFile(paramStr(1))
doAssert scene["saved_files_stable"].getBool
doAssert scene["missing_chunks"].len == 0
let survey = scene["initial_survey"]
w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0)+FolkEntityId, 7'i32)
w.write(folkSlot(0)+FolkPosX, -37.860667)
w.write(folkSlot(0)+FolkPosY, 69.0)
w.write(folkSlot(0)+FolkPosZ, 9.598591)
w.write(folkSlot(0)+FolkHealth, 20'f32)
w.write(folkSlot(0)+FolkOnGround, 1'u8)
policy.start(if paramCount() == 2: paramStr(2) else: "")
addFolk("Probe", 7)
step()
discard lua("update=function() end; say=function() end; scene=Site.new()")
var bounds: seq[string]
for n in survey["bounds"]: bounds.add $n.getInt
discard lua("scene.bounds={" & bounds.join(",") & "}")
var batch: string
for cell in survey["cells"]:
  let blockName = cell["block"].getStr.replace("minecraft:", "")
  doAssert blockName != "unobserved"
  batch.add "scene:set(" & $cell["x"].getInt & "," & $cell["y"].getInt & "," &
    $cell["z"].getInt & "," & $(%blockName) & ");"
  if batch.len > 8000:
    discard lua(batch)
    batch.setLen(0)
if batch.len > 0: discard lua(batch)
discard lua("""
diagnostic={done=false}
update=function() tasks.step() end
task('saved_scene_diagnosis',function()
 local target={x=-37.860667,y=69,z=9.598591}
 local reach=mining.reachable(scene)
 local explore={visited={{x=-38,y=69,z=9}},blocked={}}
 local frontier=mining.frontiers(scene,reach,explore,target,{buildings={},roads={}})
 local total,lowest,lower=0,99,{}
 for key,c in pairs(reach) do
  total=total+1
  lowest=math.min(lowest,c.y)
  if c.y<69 then lower[#lower+1]=c end
 end
 table.sort(lower,function(p,q)
  if p.y~=q.y then return p.y<q.y end
  return p.steps<q.steps
 end)
 local rows={'reachable='..total..' lowest='..lowest..' lower='..#lower..' frontiers='..#frontier}
 for i=1,math.min(#frontier,12) do
  local c=frontier[i]
  rows[#rows+1]='frontier '..i..' '..c.key..' score='..c.score..' steps='..c.steps
 end
 for i=1,math.min(#lower,16) do
  local c=lower[i]
  local distance=math.sqrt((c.x+38)^2+(c.y-69)^2+(c.z-9)^2)
  rows[#rows+1]='lower '..c.x..','..c.y..','..c.z..' distance='..distance..' steps='..c.steps
 end
 diagnostic.text=table.concat(rows,'\n')
 diagnostic.first=frontier[1]
 diagnostic.done=true
end)
""")
for _ in 0..2000:
  step()
  if lua("return diagnostic.done") == "true": break
doAssert lua("return diagnostic.done") == "true", consumeLogs()
echo lua("return diagnostic.text")
doAssert lua("return diagnostic.first and diagnostic.first.y==66") == "true",
  "saved descending frontier was rejected or ranked behind the surface"
echo "Read-only geometry diagnosis completed; no physical-arrival or protection claim."
policy.shutdown()
