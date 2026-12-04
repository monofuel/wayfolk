## Ordinary private craft -> real missing-material block -> checkpoint/restore.
## Reads/crafting are isolated fixtures; no physical gameplay/model claim.
import std/[options, os, osproc, strutils], bridge, policy, request_schedule, fixture_action

const
  Alice="11111111-1111-1111-1111-111111111111"
  Cases=["cold","expired","legacy","skew","explicit","parked","same_runtime"]
  Recipes=staticRead("craft_recipes.lua")
  Fixture=staticRead("craft_fixture.lua")
if paramCount()==0:
  for name in Cases:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit()
    child.close()
    doAssert code==0,"cooldown scenario failed: " & name
  quit(0)
let scenario=paramStr(1)
doAssert scenario in Cases
if scenario == "expired":
  let expired = restoreRetry(RetryCheckpoint(retryAt: 4200, blockedAt: some(200.0),
    retryClock: some(2_000_000_200.0), retryClockTick: some(4200.0)),
    4420, some(2_000_000_211.0))
  doAssert expired.retryAt == 4420 and expired.retryClockTick == some(4420.0)
  doAssert expired.retryClock == some(2_000_000_200.0), "restoration overwrote the already due wall deadline"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=100_000'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc setup(clock:int64) =
  ## Restore the fixture’s pending requests and retry observations for the cooldown case.
  discard lua(Recipes)
  discard lua("""
inventory={{slot=0,item='raw_iron',count=2},{slot=1,item='raw_iron',count=2,custom=true}}
chests={metals={x=1,y=64,z=1,items={}},tools={x=3,y=64,z=1,items={}}}
""")
  discard lua(Fixture)
  discard lua("local old=memory.get('cooldown_fixture_stock');if old then inventory,chests,crafts=old.inventory,old.chests,old.crafts end")
  discard lua("wallClock=function() return " & $clock & " end;agentTurn=function() return false end;" &
    "censusCalls=0;local census=storage.loadedIngredients;" &
    "storage.loadedIngredients=function(...) censusCalls=censusCalls+1;return census(...) end")
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosY,64.0)
setNames(1,"minecraft:air\nminecraft:clock\nminecraft:compass\nminecraft:gold_ingot\nminecraft:iron_ingot\nminecraft:redstone\nminecraft:raw_iron")
policy.start(if paramCount()>1: paramStr(2) else: "")
addFolk("Probe",7)
step()
const Started=2_000_000_000'i64
setup(Started)
heardPrivate("Probe",42,"Alice","[Isolated cooldown rehearsal] Please craft two clocks.",Alice)
step()
let key = lua("local chats=memory.get('pending_chats');return chats and chats[1] and chats[1].key")
if not key.startsWith("intent:"):
  while policy.pendingLogs() > 0: echo policy.takeLog()
  doAssert false, "private cooldown request was not recorded"
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"craft_items",payload:fixtureArguments("""{"items":[{"item":"clock","count":2}],"name":""}""")))
for _ in 0..<800:
  step()
  if lua("local r=memory.get('requests');return r and r[1] and r[1].status=='blocked'")=="true":break
doAssert lua("local r=memory.get('requests')[1];return r.status=='blocked' and r.outputs[1].count==2 and r.outputs[1].delivered==0 and r.recipient=='" & Alice & "' and r.source.key=='" & key & "'")=="true"
for _ in 0..<8:step()
let delay=parseInt(lua("local r=memory.get('requests')[1];return r.retryAt-tick"))
doAssert delay>1200,"fixture did not establish a long ordinary cooldown"
let beforeRetry=parseBiggestInt(lua("memory.get('requests')[1].retryAt"))
discard lua("""
local r=memory.get('requests')
r[#r+1]={id=99,kind='craft',status='done',recipient='private-B',outputs={{item='compass',count=1,delivered=1}},completionOrder=1}
memory.set('requests',r)
""")
if scenario=="same_runtime":
  discard lua("censusCalls=0")
  ticks=beforeRetry
  for _ in 0..<60:
    step()
    if lua("censusCalls>0")=="true":break
  doAssert lua("censusCalls>0")=="true","ordinary tick-based cooldown stopped working"
else:
  if scenario=="legacy":discard lua("local r=memory.get('requests');r[1].retryClock=nil;r[1].retryClockTick=nil;memory.set('requests',r)")
  if scenario=="parked":discard lua("local r=memory.get('requests');r[1].status='parked';memory.set('requests',r)")
  discard lua("memory.set('cooldown_fixture_stock',{inventory=inventory,chests=chests,crafts=crafts})")
  policy.requestCheckpoint()
  step()
  let snapshot=policy.exportState()
  policy.shutdown()
  policy.importState(snapshot)
  while not policy.restoreStep():discard
  let elapsed=if scenario=="expired":delay.int64 div 20+60 elif scenario=="skew": -3600'i64 else:10'i64
  setup(Started+elapsed)
  if scenario=="explicit":discard lua("local r=memory.get('requests');r[1].retryAt=0;memory.set('requests',r)")
  ticks=100
  for _ in 0..<60:
    step()
    if scenario in ["expired","explicit"] and lua("censusCalls>0")=="true":break
  if scenario in ["expired","explicit"]:
    doAssert lua("censusCalls>0")=="true","a genuinely due or explicitly resumed request was held"
  else:
    doAssert lua("censusCalls==0")=="true","restart replayed accepted blocked/parked work"
    if scenario!="parked":
      let remaining=parseInt(lua("local r=memory.get('requests')[1];return r.retryAt-tick"))
      let expected=if scenario in ["legacy","skew"]:delay else:delay-200
      doAssert remaining>=expected-100 and remaining<=expected+25,
        "restart shortened or extended the original cooldown: " & $remaining & " expected about " & $expected
doAssert lua("local r=memory.get('requests');return #r==2 and r[1].id==1 and r[1].outputs[1].count==2 and r[1].outputs[1].delivered==0 and r[1].recipient=='" & Alice & "' and r[1].source.key=='" & key & "' and r[2].id==99 and r[2].status=='done' and r[2].outputs[1].delivered==1 and r[2].recipient=='private-B'")=="true","restart changed quantity/private/custody/other request"
doAssert lua("return inventory[1].item=='raw_iron' and inventory[1].count==2 and inventory[2].custom and inventory[2].count==2 and #crafts==0")=="true","clock blocker spent unrelated plain/custom stock"
echo "Ordinary request cooldown: ",scenario," passed (isolated reads, no physical/model claim)."
policy.shutdown()
