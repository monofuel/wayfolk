## Actual upkeep/receipt executor with slot-aware controlled transfers.
## The separate GameTest checks vanilla consumption and physical harvest.
import std/[os, osproc, strutils], bridge, policy
if paramCount()==0:
  for name in ["named", "split", "partial", "custom-only", "unknown", "missing-meta"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    if code!=0:quit(code)
  quit(0)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
let scenario=paramStr(1)
discard lua("""
tasks.cancel();scenario=SCENARIO
inv={{slot=0,item='sugar_cane',count=2,custom=true,customName='kept cane'},
 {slot=1,item='sugar_cane',count=5,custom=false},{slot=2,item='raw_iron',count=4,custom=false}}
if scenario=='split' then inv[2].count=1;inv[4]={slot=4,item='sugar_cane',count=4,custom=false} end
if scenario=='custom-only' then inv[2].count=0 end
inventory=inv;stored=14;movedTotal=0;room=scenario=='partial' and 1 or 100;calls=0
local cells={{x=0,y=64,z=0}}
memory.set('sugar_cane_patch',{cells=cells})
memory.set('sugar_cane_harvest',{schema=1,cells=cells,cursor=2,expected=scenario=='custom-only' and 2 or 3,stored=0,beforeHave=scenario=='custom-only' and 0 or 4,phase='storing'})
memory.set('sugar_cane_last_loss',{unrecovered=5});memory.set('sugar_cane_unrecovered_total',5)
memory.set('requests',{{id=77,kind='mine_ore',status='parked',item='raw_iron',count=4,yield={raw_iron=4},stored={},actor='other-owner',recipient='other-owner'}})
storage.loadedDestinations=function() return {{x=1,y=64,z=0}} end
inspectInventory=function()
 if scenario=='missing-meta' then return nil,'fixture unreadable inventory' end
 local rows={};for _,s in ipairs(inv) do
  local row={slot=s.slot,item=s.item,count=s.count,custom=s.custom};if scenario=='unknown' then row.custom=nil end
  rows[#rows+1]=row
 end
 return {items=rows}
end
inspectBlock=function(x,y,z)
 if x==1 then return {block='chest',containerSlots=27,items={{slot=0,item='sugar_cane',count=stored,maxCount=64,custom=false}}} end
 return {block=y==64 and 'sugar_cane' or 'air'}
end
approachContainer=function() return true end
goTo=function() error('nearby roots require no movement') end
storage.expand=function() return false,'fixture full' end
interactBlock=function(action,x,y,z,args)
 assert(action=='transfer' and args.direction=='deposit' and args.item=='sugar_cane')
 assert(type(args.fromSlot)=='number','harvest deposit omitted exact ordinary source slot')
 local source;for _,s in ipairs(inv) do if s.slot==args.fromSlot then source=s end end
 assert(source and source.custom==false and source.item=='sugar_cane','harvest selected custom stock')
 local moved=math.min(args.count,source.count,math.max(0,room-movedTotal))
 source.count=source.count-moved;stored=stored+moved;movedTotal=movedTotal+moved;calls=calls+1
 return {moved=moved}
end
collectDrops=function() error('stored-phase receipt must not collect again') end
jobs.register('cane_custody_probe',function()
 local ok,why=upkeep.run('harvest_cane');memory.set('result',{ok=ok,reason=why});return ok
end)
update=function() inventory=inv;tasks.step() end
on_task_done=function() end
jobs.start('cane_custody_probe')
""".replace("SCENARIO","'"&scenario&"'"))
for unused in 0..<100:
  step()
  if lua("memory.get('result')~=nil")=="true":break
if scenario=="partial":
  doAssert lua("local r=memory.get('result');local b=memory.get('sugar_cane_harvest');return r and not r.ok and b and b.expected==3 and b.stored==1 and movedTotal==1 and stored==15 and inv[1].count==2")=="true","partial transfer lost custody or moved named stock"
  discard lua("room=100;memory.set('result',nil);jobs.start('cane_custody_probe')")
  for unused in 0..<100:
    step()
    if lua("memory.get('result')~=nil")=="true":break
echo scenario,": ",lua("local r=memory.get('result') or {};return 'ok='..tostring(r.ok)..';why='..tostring(r.reason)..';stored='..stored..';moved='..movedTotal..';named='..inv[1].count..';calls='..calls")
if scenario in ["custom-only","unknown","missing-meta"]:
  doAssert lua("local r=memory.get('result');local b=memory.get('sugar_cane_harvest');return r and r.ok==false and b and b.stored==0 and movedTotal==0 and stored==14 and calls==0 and memory.get('sugar_cane_last_harvest')==nil")=="true","unconfirmed/custom-only inventory was delivered or erased"
else:
  doAssert lua("local r=memory.get('result');local b=memory.get('sugar_cane_last_harvest');local plain=0;for _,s in ipairs(inv) do if s.item=='sugar_cane' and not s.custom then plain=plain+s.count end end;return r and r.ok and b and b.expected==3 and b.stored==3 and memory.get('sugar_cane_harvest')==nil and movedTotal==3 and stored==17 and plain==2")=="true","split/partial ordinary yield failed to finish exactly once"
doAssert lua("local r=memory.get('requests')[1];return inv[1].customName=='kept cane' and inv[1].count==2 and inv[3].count==4 and r.actor=='other-owner' and r.status=='parked' and r.yield.raw_iron==4 and memory.get('sugar_cane_last_loss').unrecovered==5 and memory.get('sugar_cane_unrecovered_total')==5 and memory.get('__transfer')==nil")=="true","custom inventory, other owner, loss record or transfer custody changed"
echo "PASS ",scenario
policy.shutdown()
