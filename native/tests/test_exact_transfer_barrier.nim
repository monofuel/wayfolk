## Real Lua storage job and Nim query queue; the isolated host controls when
## the server answers and when its changed inventory reaches the world buffer.
import std/[json, os, strutils], bridge, policy, policy/exact_transfer_reply

block responseTypes:
  let refused = interpretExactTransfer("""{"ok":false}""", 12)
  doAssert refused.settledCount == 0 and not refused.reply.ok
  let moved = interpretExactTransfer("""{"ok":true,"moved":12}""", 12)
  doAssert moved.settledCount == 12 and moved.reply.ok and moved.reply.moved == 12
  for malformed in ["""{"ok":false,"moved":null}""", """{"ok":false,"moved":0}""",
      """{"ok":true,"moved":0}""", """{"ok":"true","moved":12}""",
      """{"ok":true,"moved":"12"}"""]:
    let unknown = interpretExactTransfer(malformed, 12)
    doAssert unknown.settledCount == -1 and not unknown.reply.ok, malformed

const SourceId = "5bd8539d-5d85-4361-9baa-35426e687496"
const TargetId = "27f91646-4a41-4088-8818-4944fb37a415"
const BundleSources = [("lib.lua", staticRead("../lua/lib.lua")), ("skills.lua", staticRead("../lua/skills.lua")),
  ("build.lua", staticRead("../lua/build.lua")), ("policy.lua", staticRead("../lua/policy.lua"))]

var worldBytes = newSeq[byte](WorldBufferSize)
var actionBytes = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](worldBytes[0].addr)
let actions = cast[Buffer](actionBytes[0].addr)
var tick: int64
var source = 12
var carried = 0
var transfers = 0
var sourceReads = 0
var hideCarried = false
let scenario = if paramCount() > 0: paramStr(1) else: "returned"

proc snapshot() =
  ## Publish the next snapshot with the fixture's selected custody count.
  inc tick
  world.write(HeaderTick, tick)
  let slot = folkSlot(0) + FolkInventory + 7 * 8
  world.write(slot, 1'i32)
  world.write(slot + 4, (if hideCarried: 0'i32 else: carried.int32))
  policy.tick(world, actions)

proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

proc stack(slot, count: int): JsonNode =
  ## Describe one ordinary bread stack using the host inventory shape.
  %*{"slot":slot,"item":"bread","count":count,"maxCount":64,"custom":false,"food":true}

proc answer(q: QueryReq) =
  ## Execute the simulated exact transfer or return an observed fixture inventory.
  case q.kind
  of "inventory":
    let items = if carried > 0: @[stack(7, carried)] else: newSeq[JsonNode]()
    queryResult(q.id, q.folk, $(%*{"ok":true,"items":items}))
  of "inspect":
    let req = parseJson(q.name)
    let x = req["x"].getInt()
    if x == 0: inc sourceReads
    let storageId = if x == 0: SourceId else: TargetId
    doAssert req{"storageId"}.getStr() == storageId
    let count = if x == 0: source else: 52
    let items = if count > 0: @[stack((if x == 0: 2 else: 8), count)] else: newSeq[JsonNode]()
    queryResult(q.id, q.folk, $(%*{"ok":true,"block":"chest","containerSlots":27,
      "exactStackTransfer":true,"containerProtected":false,"items":items,"storageId":storageId}))
  of "findBlocks": queryResult(q.id, q.folk, "")
  of "survival": queryResult(q.id, q.folk, """{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}""")
  of "interact":
    let req = parseJson(q.name)
    doAssert req["action"].getStr() == "transfer" and req.hasKey("exactStack")
    doAssert req["x"].getInt() == 0 and req["slot"].getInt() == 2 and req["count"].getInt() == 12
    doAssert req["exactStack"]["count"].getInt() == source
    doAssert req["exactStack"]["storageId"].getStr() == SourceId
    case req["direction"].getStr()
    of "withdraw":
      doAssert carried == 0 and source == 12 and not req["exactStack"]["restore"].getBool()
      carried = source
      source = 0
    of "deposit":
      doAssert carried == 12 and source == 0 and req["exactStack"]["restore"].getBool()
      doAssert req["fromSlot"].getInt() == 7
      source = carried
      carried = 0
    else: doAssert false, q.name
    inc transfers
    queryResult(q.id, q.folk, """{"ok":true,"moved":12}""")
  else: doAssert false, q.kind

proc drain() =
  ## Deliver the same bounded number of host results allowed after a snapshot.
  # Match Queries.answerPending's bounded drain, after the snapshot.
  for _ in 1..2:
    if pendingQueries() > 0: answer(takeQuery())

policy.start("")
policy.setNames(1, "minecraft:air\nminecraft:bread")
world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0) + FolkEntityId, 7'i32)
world.write(folkSlot(0) + FolkPosY, 64.0)
world.write(folkSlot(0) + FolkOnGround, 1'u8)
addFolk("Probe", 7)
snapshot()
discard lua("""
tasks.cancel()
update=function() tasks.step() end
approachContainer=function() return true end
local source={x=0,y=64,z=0,storageId=""" & $ %SourceId & """};local target={x=14,y=64,z=0,storageId=""" & $ %TargetId & """}
memory.set('storage',{food={source,target}})
memory.set('requests',{{id=1,kind='consolidate_food',status='working',locations={source,target}}})
task('consolidation',function() storage.consolidateSharedFood(memory.get('requests')[1]) end)
""")
for _ in 1..20:
  snapshot()
  drain()
  if sourceReads == 2: break
doAssert sourceReads == 2, "fixture did not reach the last pre-withdrawal read"
discard lua("for i=1,8 do query.findBlocks('air',1) end")
snapshot()
doAssert pendingQueries() == 9, "expected eight earlier reads and one queued withdrawal"
doAssert lua("return storage.reserved('bread')==12 and memory.get('__transfer').direction=='withdraw'") == "true"
discard lua("""
tasks.cancel()
local requests=memory.get('requests');requests[1].cancelRequested=true;memory.set('requests',requests)
""")
doAssert not checkpointsReady(), "reload must not drop a queued guarded write"
const cancel = """
task('cancel',function()
  local ok,why,progress=storage.cancelConsolidation(memory.get('requests')[1])
  memory.set('cancelResult',{ok=ok,why=why,progress=progress})
end)
"""
discard lua(cancel)
for _ in 1..4:
  snapshot()
  doAssert source == 12 and carried == 0
  doAssert lua("return storage.reserved('bread')==12 and memory.get('__transfer')~=nil and not memory.get('cancelResult')") == "true",
    "cancellation released custody before Java drained the exact withdrawal"
  drain()
doAssert pendingQueries() == 1 and transfers == 0
if scenario == "retired":
  removeFolk("Probe")
  doAssert pendingQueries() == 0 and source == 12 and carried == 0
  echo "retired controller: removed the queued write before it could hit a replacement"
  policy.shutdown()
  quit(0)
# A request can also be taken but not yet answered. Only the completion counts.
let write = takeQuery()
snapshot()
doAssert lua("return storage.reserved('bread')==12 and not memory.get('cancelResult')") == "true"
case scenario
of "refused": queryResult(write.id, write.folk, """{"ok":false,"error":"guard refused"}""")
of "invalid": queryResult(write.id, write.folk, """{"ok":true,"moved":0}""")
of "returned", "mismatch":
  answer(write)
  doAssert source == 0 and carried == 12 and transfers == 1
else: doAssert false, scenario
doAssert lua("local r=coroutine.create(jobs.resolveTransfer); assert(coroutine.resume(r)); return coroutine.status(r)") == "suspended",
  "the server receipt must not authorize reconciliation against the pre-write snapshot"
discard lua("tasks.cancel()")
doAssert not checkpointsReady(), "reload must not export an inventory snapshot older than the exact receipt"
world.write(HeaderFolkCount, 0'i32)
snapshot()
doAssert not checkpointsReady(), "a world snapshot without this folk does not refresh its inventory"
world.write(HeaderFolkCount, 1'i32)
snapshot()
doAssert checkpointsReady()
let exported = exportState()
let exactMoved = case scenario
  of "refused": 0
  of "invalid": -1
  else: 12
doAssert exported["folks"][0]["memory"]["__transfer"]["exactMoved"].getInt(-2) == exactMoved
let bundle = newJObject()
for (name, text) in BundleSources: bundle[name] = %text
let incompatible = bundle.copy()
incompatible["lib.lua"] = %bundle["lib.lua"].getStr().replace("exactStackTransfer = query.exactReady", "exactStackTransfer = true")
prepareLua($incompatible)
try:
  discard stageLua()
  doAssert false, "reload accepted a bundle unable to reconcile the exact receipt"
except ValueError as error:
  doAssert "requires receipt-aware Lua" in error.msg, error.msg
prepareLua($bundle)
doAssert not stageLua()
doAssert stageLua()
commitLua()
discard lua("update=function() tasks.step() end; approachContainer=function() return true end\n" & cancel)
hideCarried = scenario == "mismatch"
for _ in 1..30:
  snapshot()
  drain()
  if lua("return memory.get('cancelResult')~=nil") == "true": break
let cancellation = lua("local r=memory.get('cancelResult') or {}; return tostring(r.ok)..': '..tostring(r.why)")
case scenario
of "returned", "refused":
  let returned = if scenario == "returned": 12 else: 0
  doAssert lua("local r=memory.get('cancelResult'); return r and r.ok and r.progress.moved==0 and not r.progress.batch and r.progress.returned==" & $returned) == "true", cancellation
  doAssert source == 12 and carried == 0 and transfers == (if returned > 0: 2 else: 0)
  doAssert lua("return storage.reserved('bread')==0 and not memory.get('__transfer')") == "true"
  echo scenario, ": held custody across backlog, in-flight write, stale snapshot, and Lua reload; original slot has 12 bread, carried 0"
of "invalid", "mismatch":
  doAssert cancellation == "false: carried items disagree with the pending transfer", cancellation
  doAssert lua("return storage.reserved('bread')==12 and memory.get('__transfer')~=nil") == "true"
  doAssert transfers == (if scenario == "invalid": 0 else: 1)
  echo scenario, ": retained custody with a concrete blocker"
else: doAssert false, scenario
policy.shutdown()
