## Existing upkeep executor: finish an already delivered cane receipt from
## distant shared storage without repeating the harvest or deposit.
import std/[os, osproc, strutils], bridge, policy

if paramCount() == 0:
  for name in ["remote", "local", "pending", "blocked", "missing", "unknown", "cold"]:
    let child = startProcess(getAppFilename(), args = [name], options = {poParentStreams})
    let code = child.waitForExit()
    child.close()
    if code != 0: quit(code)
  quit(0)

var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks = 0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)
proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0) + FolkEntityId, 7'i32)
w.write(folkSlot(0) + FolkPosX, 30.5)
w.write(folkSlot(0) + FolkPosY, 64.0)
w.write(folkSlot(0) + FolkOnGround, 1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"))
addFolk("Probe", 7)
step()
let scenario = paramStr(1)
discard lua("""
tasks.cancel()
memory.set('cane_fixture_case',SCENARIO)
memory.set('cane_fixture_inventory',{{slot=0,item='sugar_cane',count=2,custom=false},
 {slot=1,item='raw_iron',count=4,custom=false},{slot=2,item='sugar_cane',count=2,custom=true,customName='kept'}})
memory.set('requests',{{id=77,kind='mine_ore',status='blocked',actor='other-owner',recipient='other-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={},retryAt=100000}})
local cells={{x=0,y=64,z=0},{x=2,y=64,z=0},{x=4,y=64,z=0}}
memory.set('sugar_cane_patch',{state='planted',cells=cells})
memory.set('sugar_cane_harvest',{schema=1,cells=cells,cursor=4,expected=1,stored=1,beforeHave=4,phase='storing'})
memory.set('sugar_cane_last_loss',{expected=5,stored=0,unrecovered=5,finished=1})
memory.set('sugar_cane_unrecovered_total',5)
memory.set('cane_fixture_stored',15)
memory.set('cane_fixture_x',SCENARIO=='local' and 0.5 or 30.5)
memory.set('cane_fixture_calls',0)
memory.set('cane_fixture_deposits',0)
if SCENARIO=='pending' then
 local b=memory.get('sugar_cane_harvest');b.stored=0;memory.set('sugar_cane_harvest',b)
 local inv=memory.get('cane_fixture_inventory');inv[1].count=3;memory.set('cane_fixture_inventory',inv)
 memory.set('cane_fixture_stored',14)
end
""".replace("SCENARIO", "'" & scenario & "'"))
if scenario == "cold":
  requestCheckpoint()
  step()
  let saved = exportState()
  policy.shutdown()
  importState(saved)
  while not restoreStep(): discard
discard lua("""
tasks.cancel()
local scenario=memory.get('cane_fixture_case')
inventory=memory.get('cane_fixture_inventory')
inspectInventory=function() return {items=inventory} end
update=function()
 inventory=memory.get('cane_fixture_inventory')
 me.x=memory.get('cane_fixture_x');me.y=64;me.z=0.5;me.onGround=true
 tasks.step()
end
storage.loadedDestinations=function() return {{x=30,y=64,z=0}} end
goTo=function(x,z,dist,timeout,groundY,targetY)
 memory.set('cane_fixture_calls',memory.get('cane_fixture_calls')+1)
 if scenario=='blocked' then return false,'ordinary path blocked' end
 assert(x==0.5 and z==0.5 and timeout==1200 and (targetY==nil or targetY==64),'unexpected root return target or budget')
 jobs.checkpoint({phase='fixture root return'})
 coroutine.yield()
 memory.set('cane_fixture_x',x);me.x=x;me.z=z;return true
end
inspectBlock=function(x,y,z)
 if x==30 then return {block='chest',containerSlots=27,items={{slot=0,item='sugar_cane',count=memory.get('cane_fixture_stored'),maxCount=64,custom=false}}} end
 if math.abs(me.x-(x+0.5))>20 or scenario=='unknown' then return nil,'not observed' end
 if y==64 then return {block=scenario=='missing' and 'air' or 'sugar_cane'} end
 return {block='air'}
end
approachContainer=function(x,y,z) memory.set('cane_fixture_x',x+0.5);me.x=x+0.5;return true end
interactBlock=function(action,x,y,z,args)
 assert(action=='transfer' and args.direction=='deposit' and args.item=='sugar_cane' and args.count==1,'unexpected action or replay')
 local inv=memory.get('cane_fixture_inventory');inv[1].count=inv[1].count-1;memory.set('cane_fixture_inventory',inv)
 memory.set('cane_fixture_stored',memory.get('cane_fixture_stored')+1)
 memory.set('cane_fixture_deposits',memory.get('cane_fixture_deposits')+1)
 return {moved=1}
end
collectDrops=function() error('a delivered receipt must not collect or reharvest') end
mine=function() error('a delivered receipt must not mine') end
jobs.register('cane_confirmation_probe',function()
 local ok,why=upkeep.run('harvest_cane');memory.set('cane_fixture_result',{ok=ok,reason=why});return ok
end)
jobs.start('cane_confirmation_probe')
""")
for unused in 0..<100:
  step()
  if lua("memory.get('cane_fixture_result')~=nil") == "true": break
echo scenario, ": ", lua("local r=memory.get('cane_fixture_result') or {};return 'ok='..tostring(r.ok)..';why='..tostring(r.reason)..';paths='..memory.get('cane_fixture_calls')..';deposits='..memory.get('cane_fixture_deposits')..';stored='..memory.get('cane_fixture_stored')")
if scenario in ["blocked", "missing", "unknown"]:
  doAssert lua("local r=memory.get('cane_fixture_result');local b=memory.get('sugar_cane_harvest');return r and r.ok==false and b and b.expected==1 and b.stored==1 and memory.get('sugar_cane_last_harvest')==nil") == "true", "failed observation lost or completed the delivered receipt"
else:
  doAssert lua("local r=memory.get('cane_fixture_result');local b=memory.get('sugar_cane_last_harvest');return r and r.ok==true and b and b.expected==1 and b.stored==1 and memory.get('sugar_cane_harvest')==nil") == "true", "remote delivered receipt never returned for grounded root confirmation"
  doAssert lua("memory.get('cane_fixture_calls')") == (if scenario == "local": "0" else: "1"), "unexpected root return queries"
doAssert lua("memory.get('cane_fixture_deposits')") == (if scenario == "pending": "1" else: "0"), "replayed the already confirmed deposit"
doAssert lua("local r=memory.get('requests')[1];local i=memory.get('cane_fixture_inventory');return r.actor=='other-owner' and r.status=='blocked' and r.retryAt==100000 and r.yield.raw_iron==4 and i[1].count==2 and i[2].count==4 and i[3].count==2 and i[3].customName=='kept' and memory.get('sugar_cane_unrecovered_total')==5 and memory.get('sugar_cane_last_loss').unrecovered==5 and memory.get('__transfer')==nil") == "true", "other request, named/baseline inventory, loss history or custody changed"
echo "PASS ", scenario
policy.shutdown()
