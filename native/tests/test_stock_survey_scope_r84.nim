## Real Lua jobs/interaction boundary, controlled world data. No physical proof.
import std/[os,osproc,strutils], bridge, policy
if paramCount()==0:
  for name in ["end","transfer","cancel","error","unknown","capacity","isolation","enough","short",
      "unreadable-enough","unreadable-short","pair-unreadable","pair-split","pair-joined"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    if code!=0:quit(code)
  quit(0)
let scenario=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string,folk="Probe"):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua(folk,code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,(if scenario=="isolation":2 else:1).int32)
for i in 0..<(if scenario=="isolation":2 else:1):
  w.write(folkSlot(i)+FolkEntityId,(7+i).int32)
  w.write(folkSlot(i)+FolkPosY,64.0)
  w.write(folkSlot(i)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7)
if scenario=="isolation":addFolk("Other",8)
step()
const Setup="""
tasks.cancel();qtyA,qtyB=32,32;reads=0;unknown=false;full=false
inv={{slot=0,item='raw_iron',count=4,custom=false},{slot=1,item='iron_ingot',count=2,custom=true}}
inventory=inv
update=function() inventory=inv;tasks.step() end
survival.guard=function() end
memory.set('storage',{wood={{x=2,y=64,z=0},{x=4,y=64,z=0}}})
memory.set('requests',{{id=77,kind='mine_ore',status='parked',actor='private-owner',recipient='private-owner',item='raw_iron',count=4,yield={raw_iron=4},stored={}}})
approachContainer=function() return true end
inspectInventory=function() return {items=inv} end
inspectBlock=function(x,y,z)
 reads=reads+1
 if unknown and x==2 then return nil,'unobserved fixture container' end
 assert((x==2 or x==4) and y==64 and z==0,'unexpected fixture location')
 local items={}
 if full then for i=1,27 do items[i]={slot=i-1,item='oak_log',count=64,custom=false} end
 else
  local count=x==2 and qtyA or qtyB
  if count>0 then items[1]={slot=0,item='oak_log',count=count,custom=false} end
 end
 return {block='chest',containerSlots=27,items=items}
end
query.interact=function(r)
 assert(r.action=='transfer' and r.direction=='withdraw' and r.item=='oak_log' and r.x==2 and r.slot==0 and r.count==1)
 qtyA=qtyA-1;inv[#inv+1]={slot=2,item='oak_log',count=1,custom=false}
 on_query(901,{ok=true,moved=1});return 901
end
jobs.register('survey_scope',function()
 storage.beginStockSurvey()
 if scenario=='enough' or scenario=='short' then
  memory.set('storage',{wood={{x=2,y=64,z=0},{x=38,y=64,z=0},{x=63,y=64,z=0}}})
  me.x=2
  local visited={}
  approachContainer=function(x) visited[#visited+1]=x;me.x=x;return true end
  inspectBlock=function(x)
   reads=reads+1
   local items=x==63 and {} or {{item='oak_log',count=32,custom=false}}
   if x==2 then items[#items+1]={item='oak_planks',count=32,custom=false} end
   if x==63 then items[1]={item='oak_planks',count=16,custom=false} end
   return {block='chest',containerSlots=27,items=items}
  end
  assert(storage.stock('wood','_log$',64)==64)
  local total=storage.stock('wood','_planks$',scenario=='enough' and 32 or 48,true)
  local route=table.concat(visited,',')
  memory.set('scope_observation','stock '..tostring(total)..'; approached '..route)
  if scenario=='enough' then
   assert(total==32 and route=='38','an extra survey walk came before a sufficient earlier observation: '..route)
  else
   assert(total==48 and route=='38,63','a genuine shortfall must still reach the next supply')
  end
 elseif scenario=='unreadable-enough' or scenario=='unreadable-short' then
  memory.set('storage',{wood={{x=2,y=64,z=0},{x=4,y=64,z=0},{x=40,y=64,z=0}}})
  unknown=true
  qtyB=scenario=='unreadable-enough' and 64 or 32
  local approaches=0
  approachContainer=function() approaches=approaches+1;return false end
  local n,why=storage.stock('wood','_log$',64,true)
  memory.set('scope_observation','stock '..tostring(n)..'; '..tostring(why)..'; reads '..reads..'; approaches '..approaches)
  if scenario=='unreadable-enough' then
   assert(n==64,'an unreadable source hid sufficient observed stock')
  else
   assert(n==nil and why=='unobserved fixture container','the observed shortfall replaced unknown stock with zero')
  end
  assert(reads==2 and approaches==0,'fallback must try the other local source without starting a remote walk')
 elseif scenario=='pair-unreadable' or scenario=='pair-split' or scenario=='pair-joined' then
  memory.set('storage',{wood={{x=2,y=64,z=0},{x=3,y=64,z=0}}})
  inspectBlock=function(x)
   reads=reads+1
   if scenario=='pair-unreadable' and x==3 then return nil,'unobserved fixture container' end
   local joined=scenario=='pair-unreadable' or (scenario=='pair-split' and x==2) or (scenario=='pair-joined' and x==3)
   local view={block='chest',containerSlots=27,items={{item='oak_log',count=32,custom=false}}}
   if joined then view.chestPeer={x=x==2 and 3 or 2,y=64,z=0};view.containerSlots=54 end
   return view
  end
  local stock,why=storage.stock('wood','_log$',48,true)
  local expected=scenario=='pair-unreadable' and 'unobserved fixture container' or 'the chest connection changed during the inventory check'
  assert(stock==nil and why==expected and reads==2,'the incomplete or changed pair fabricated a stock total')
  local supplies,unavailable,stood=storage.census(true)
  assert(reads==4 and #unavailable==1 and stood==nil,'the census did not report the incomplete or changed pair')
  if scenario=='pair-unreadable' then
   assert(supplies.oak_log.count==32 and #supplies.oak_log.chests==1,'the observed lid did not establish its lower bound')
  else
   assert(next(supplies)==nil and unavailable[1]=='shared chests whose connection changed','a contradictory mapping supplied a recipe')
  end
 elseif scenario=='unknown' then
  unknown=true
  local n,why=storage.stock('wood','_log$');assert(n==nil and why=='unobserved fixture container','unknown became zero/available stock')
  unknown=false;assert(storage.stock('wood','_log$')==64,'unknown result became a retained observation')
 elseif scenario=='transfer' then
  assert(storage.stock('wood','_log$')==64)
  assert(storage.transfer({x=2,y=64,z=0},'oak_log','withdraw',1,0)==1)
  assert(storage.stock('wood','_log$')==63 and countItem('^oak_log$')==1,'interaction kept an old view or lost stock')
 elseif scenario=='capacity' then
  assert(storage.stock('wood','_log$')==64)
  memory.set('storage_capacity_needed',{wood=true});memory.set('storage_capacity_sources',{wood={x=2,y=64,z=0}})
  full=true
  assert(storage.stock('wood','_log$')==64,'same-pass observation changed without a new read')
  assert(memory.get('storage_capacity_needed').wood,'cached spare view became a fresh capacity confirmation')
  storage.endStockSurvey()
  assert(storage.stock('wood','_log$')==3456 and memory.get('storage_capacity_needed').wood,'fresh full stock/capacity lost')
 elseif scenario=='cancel' or scenario=='error' or scenario=='isolation' then
  assert(storage.stock('wood','_log$')==64);memory.set('ready',true)
  if scenario=='error' then error('controlled fixture failure after observed stock') end
  while not resumeFixture do coroutine.yield() end
  assert(storage.stock('wood','_log$')==64,'another bot changed the owning coroutine observation')
 else
  assert(storage.stock('wood','_log$')==64);qtyA,qtyB=0,0
  assert(storage.stock('wood','_log$')==64,'read-only pass lost its actual earlier observation')
  storage.endStockSurvey()
  assert(storage.stock('wood','_log$')==0,'execution inherited a finished planning observation')
 end
 storage.endStockSurvey();memory.set('done',true);return true
end)
jobs.register('fresh_scope',function()
 assert(storage.stock('wood','_log$')==0,'cancelled/failed/other coroutine lent stale stock to new work')
 memory.set('done',true);return true
end)
"""
discard lua("scenario='"&scenario&"';"&Setup)
if scenario=="isolation":discard lua("scenario='other';"&Setup,"Other")
discard lua("jobs.start('survey_scope')")
for unused in 0..<20:
  step()
  if lua("memory.get('ready') or memory.get('done')")=="true":break
if scenario in ["cancel","error"]:
  if scenario=="cancel":discard lua("tasks.cancel()")
  else:
    # Existing R43 bookkeeping deliberately runs on the next normal tick.
    for unused in 0..<5:
      if lua("tasks.current()==nil")=="true":break
      step()
    doAssert lua("tasks.current()==nil")=="true","controlled failed job remained active after its normal completion ticks"
  discard lua("qtyA,qtyB=0,0;jobs.start('fresh_scope')")
elif scenario=="isolation":
  discard lua("qtyA,qtyB=0,0;jobs.start('fresh_scope')","Other")
  step()
  doAssert lua("memory.get('done')","Other")=="true","second bot inherited the first bot's observation"
  discard lua("resumeFixture=true")
for unused in 0..<20:
  if lua("memory.get('done')")=="true":break
  step()
doAssert lua("memory.get('done')")=="true",scenario&": registered scope case did not complete: "&lua("memory.get('scope_observation')")
doAssert lua("local r=memory.get('requests')[1];return countItem('^raw_iron$')==4 and countItem('^iron_ingot$')==2 and inv[2].custom and r.id==77 and r.status=='parked' and r.yield.raw_iron==4 and (r.stored.raw_iron or 0)==0 and r.recipient=='private-owner' and memory.get('__transfer')==nil")=="true","private/plain/named custody changed"
echo "PASS stock survey scope ",scenario,": reads=",lua("reads"),"; private/plain/named custody retained"
policy.shutdown()
