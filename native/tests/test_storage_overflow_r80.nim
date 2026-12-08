## Capacity executor with controlled loaded building and container observations.
## Actual placement/conservation is a separate physical rehearsal.
import
  std/[os, osproc, strutils],
  bridge, policy
if paramCount()==0:
  for name in ["fallback", "doorway-mode", "local", "private", "unreachable", "unknown", "unsafe",
      "pool-linked", "pool-unlinked", "pool-other-category", "pool-private", "pool-cycle", "pool-missing", "pool-cold",
      "chest-plain", "chest-reserved", "chest-custom-only", "chest-unknown", "chest-hotbar",
      "stacked", "stack-ceiling", "stack-unknown", "stack-changed",
      "capacity-visible-full", "capacity-unobserved-full", "capacity-unreachable-spare", "retry-category",
      "expansion-records"]:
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
  ## Advance one ordinary policy tick in the controlled world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate fixture data and retain unexpected executor errors as failures.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
let scenario=paramStr(1)
if scenario=="expansion-records":
  discard lua("""
  local fixtures={{x=1,y=64,z=2,item='chest',category='food',note='preserve'}}
  local reserved=nativeStorageExpansionReservations({home={furniture=fixtures}},
    {x=4,y=64,z=2},{x=5,y=64,z=2},{x=6,x2=7,y=64,z=2})
  assert(reserved['1,64,2']=='chest' and reserved['4,64,2']=='crafting_table' and reserved['5,64,2']=='furnace')
  assert(reserved['6,64,2']=='chest' and reserved['7,64,2']=='chest')
  local site={cell={x=1,y=65,z=2},stand={x=2,y=64,z=2},floor='chest',raised=true}
  local lower={block='chest',containerSlots=27,items={}}
  assert(nativeStorageExpansionSupport(lower))
  assert(not nativeStorageExpansionSupport({block='chest',containerSlots=27}))
  assert(not nativeStorageExpansionPlan(site,'food','annex',{block='chest',containerSlots=54,items={}},'home','annex'))
  local upper=nativeStorageExpansionPlan(site,'food','annex',lower,'home','annex',true)
  assert(upper.schema==1 and upper.phase=='planned' and upper.building=='annex' and upper.category=='food')
  assert(upper.raised and upper.overflowFrom=='home' and upper.labelsComplete and upper.stand.y==64)
  site.raised=false
  local localPlan=nativeStorageExpansionPlan(site,'food','home',nil,'home','home')
  assert(not localPlan.raised and not localPlan.overflowFrom and not localPlan.labelsComplete)
  assert(not nativeAdoptStorageExpansionFurniture(fixtures,upper) and #fixtures==1)
  upper.phase='placed'
  assert(nativeAdoptStorageExpansionFurniture(fixtures,upper) and #fixtures==2)
  assert(not nativeAdoptStorageExpansionFurniture(fixtures,upper) and #fixtures==2)
  assert(fixtures[1].note=='preserve' and fixtures[2].y==65 and fixtures[2].category=='food')
  """)
  policy.shutdown()
  echo "PASS ",scenario
  quit(0)
if scenario=="retry-category":
  discard lua("""
  local plan={phase='planned',category='food',x=1,y=64,z=2}
  local expected={phase='planned',category='food',x=1,y=64,z=2}
  local needed,blocked={metals=true},{wood={tick=5,reason='wood blocked'}}
  local function update(failed,p)
    return nativeChangeCapacitySite(p or plan,expected,needed,blocked,20,'site blocked',failed)
  end
  assert(update(true,{phase='planned',category='food',x=3,y=64,z=2})=='capacitySiteUnchanged')
  assert(update(true,{phase='placed',category='food',x=1,y=64,z=2})=='capacitySiteUnchanged')
  assert(not needed.food and blocked.wood.reason=='wood blocked')
  for attempts=1,2 do
    assert(update(true)=='capacitySiteRetry' and plan.attempts==attempts)
    assert(not needed.food and not blocked.food)
    expected.attempts=attempts
  end
  assert(update(true)=='capacitySiteCooldown' and needed.food and needed.metals)
  assert(blocked.food.tick==20 and blocked.food.reason=='site blocked' and blocked.wood.tick==5)
  assert(not nativeStorageSurveyCooling(blocked.food,19))
  assert(nativeStorageSurveyCooling(blocked.food,6019) and not nativeStorageSurveyCooling(blocked.food,6020))
  assert(update(false)=='capacitySiteRelease' and blocked.food.tick==20)
  local categories={'wood','stone','food','tools','metals','inbox'}
  assert(nativePendingStorageCategory(categories,plan,needed,{},blocked,false,21)=='metals')
  assert(nativePendingStorageCategory(categories,plan,needed,{},blocked,false,6020)=='food')
  assert(nativePendingStorageCategory(categories,nil,needed,{food={phase='placing'}},blocked,false,6020)=='metals')
  assert(nativePendingStorageCategory(categories,plan,needed,{metals={}},blocked,false,21)=='food')
  plan.phase='placing'
  assert(nativePendingStorageCategory(categories,plan,needed,{},blocked,false,21)=='food')
  assert(nativePendingStorageCategory(categories,plan,needed,{},blocked,true,21)=='stone')
  assert(not nativePendingStorageCategory(categories,nil,{},nil,nil,false,21))
  nativeSetStorageSurveyBlock(blocked,'food',22,nil)
  assert(not blocked.food and blocked.wood.reason=='wood blocked')
  """)
  policy.shutdown()
  echo "PASS ",scenario
  quit(0)
discard lua("""
tasks.cancel();scenario='SCENARIO';visits={}
inv={{slot=0,item='raw_iron',count=4,custom=false,maxDamage=0},{slot=1,item='iron_pickaxe',count=1,custom=true,customName='kept'}}
inventory=inv;update=function() inventory=inv;tasks.step() end
inspectInventory=function() return {items=inv} end
local hp=housePlan(0,0,4,4,63,'oak','west')
local sp=housePlan(10,0,14,4,63,'oak','west')
memory.set('house',{x0=0,x1=4,z0=0,z1=4,floorY=63,wood='oak',door='west'})
local home={id='home',state='existing',purpose='house',plan=hp,footprint={x0=0,x1=4,z0=0,z1=4},entrance={x=-1,y=64,z=2}}
local shed={id='requested_store_5',state='complete',purpose='shared storage shed',requestedKind='storage',requestedStorage=true,
 plan=sp,footprint={x0=10,x1=14,z0=0,z1=4},entrance={x=9,y=64,z=2}}
if scenario=='private' or scenario=='pool-private' then shed.id='human_home';shed.requestedKind='house';shed.requestedStorage=nil;shed.purpose='player house' end
memory.set('settlement',{schema=1,buildings={home=home,[shed.id]=shed},roads={}})
A={x=1,y=64,z=1}
loaded={A}
storage.loadedDestinations=function() return loaded end
memory.set('storage_capacity_needed',{food=true});memory.set('storage_capacity_sources',{food=A})
memory.set('requests',{{id=77,kind='mine_ore',item='raw_iron',status='parked',actor='other-owner',recipient='other-owner',count=4,yield={raw_iron=4},stored={}}})
inspectBlock=function()
 local items={};for i=1,27 do items[i]={slot=i-1,item='wheat',count=64} end
 return {block='chest',items=items,containerSlots=27}
end
approachContainer=function() return true end
if scenario:match('^capacity%-') then
 local fullView=inspectBlock
 loaded[#loaded+1]={x=3,y=64,z=1}
 capacityVisits={}
 local reachedFull=false
 inspectBlock=function(x)
  if x==3 then return {block='chest',items={},containerSlots=27} end
  if scenario=='capacity-unobserved-full' and not reachedFull then return nil,'chest not observed yet' end
  return fullView()
 end
 approachContainer=function(x)
  capacityVisits[#capacityVisits+1]=x
  if x==1 then reachedFull=true;return scenario=='capacity-unobserved-full' end
  return scenario~='capacity-unreachable-spare'
 end
end
goTo=function(x,z,dist,timeout,groundY,targetY)
 visits[#visits+1]={x=x,z=z}
 if scenario=='doorway-mode' and x>5 then
  modeObserved=tostring(groundY)..'/'..tostring(targetY)
  if groundY~=nil or targetY~=64 then return false end
 end
 return not (scenario=='unreachable' and x>5)
end
Site.scan=function(self,x0,y0,z0,x1,y1,z1)
 if scenario=='unknown' and x0>=5 then return false end
 self.bounds={x0,y0,z0,x1,y1,z1}
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do
  local b
  if y==63 then b='oak_planks'
  elseif y==64 and x==1 and z==1 then b='chest'
  elseif x<5 and y>=64 and scenario~='local' then b='stone'
  elseif x>=5 and scenario=='unsafe' and y==64 then b='water' end
  self:set(x,y,z,b)
 end end end
 return true
end
storage.fetch=function() return false end
craftUpTo=function() return false end
interactBlock=function() error('no placement/transfer should occur without chest materials') end
jobs.register('r80_capacity',function()
 local ok,why=storage.expand('food');memory.set('result',{ok=ok,reason=why});return true
end)
if not scenario:match('^pool%-') and not scenario:match('^chest%-') and not scenario:match('^stack') then jobs.start('r80_capacity') end
""".replace("SCENARIO",scenario))
if scenario.startsWith("stack"):
  discard lua("""
  local v=memory.get('settlement');v.buildings.requested_store_5=nil
  v.buildings.home.furniture={{item='chest',x=1,y=64,z=1},{item='chest',x=1,y=64,z=3},
    {item='chest',x=3,y=64,z=1},{item='torch',x=3,y=64,z=3}}
  memory.set('settlement',v)
  local scanCount=0
  Site.scan=function(self,x0,y0,z0,x1,y1,z1)
    scanCount=scanCount+1
    for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do
      local block
      if y==63 or y==67 or x==0 or x==4 or z==0 or z==4 then block='oak_planks' end
      if y==64 and ((x==1 and (z==1 or z==3)) or (x==3 and z==1)) then block='chest' end
      if x==3 and z==3 and y==64 then block='torch' end
      if x==1 and z==1 and y==66 and scenario=='stack-ceiling' then block='stone' end
      if x==1 and z==1 and y==64 and scenario=='stack-changed' and scanCount>1 then block='stone' end
      self:set(x,y,z,block)
    end end end
    return true
  end
  if scenario=='stack-unknown' then inspectBlock=function() return {block='chest'} end end
  jobs.start('r80_capacity')
  """)
if scenario.startsWith("chest-"):
  discard lua("""
  inv[#inv+1]={slot=3,item='chest',count=1,custom=true,customName='kept chest',maxDamage=0}
  if scenario~='chest-custom-only' then inv[#inv+1]={slot=scenario=='chest-hotbar' and 12 or 4,item='chest',count=1,custom=false,maxDamage=0} end
  if scenario=='chest-unknown' then inv[#inv].custom=nil end
  if scenario=='chest-reserved' then
    local rows=memory.get('requests');rows[#rows+1]={id=78,kind='place_chests',status='blocked',actor='other-owner',recipient='other-owner',count=1,chestBaseline=0,chestPlainBaseline=0}
    memory.set('requests',rows)
  end
  swapSlots=function(from,to)
    for _,s in ipairs(inv) do if s.slot==from then s.slot=to elseif s.slot==to then s.slot=from end end
  end
  local pending={category='food',building='requested_store_5',phase='planned',x=11,y=64,z=1}
  memory.set('storage_expansion',pending)
  jobs.register('r80_material_fixture',function()
    local p=memory.get('storage_expansion')
    local need,why=storage.capacityFixtures(p)
    local slot
    if need then p.chestTarget=need;memory.set('storage_expansion',p);slot,why=storage.capacityFixtureSlot(p) end
    memory.set('result',{need=need,slot=slot,reason=why})
    return true
  end)
  jobs.start('r80_material_fixture')
  """)
if scenario.startsWith("pool-"):
  discard lua("""
  memory.set('overflow_fixture_other',{x=11,y=64,z=1})
  local target=scenario=='pool-private' and 'human_home' or 'requested_store_5'
  if scenario~='pool-unlinked' then
    local links={home=target}
    if scenario=='pool-cycle' then links[target]='home' end
    if scenario=='pool-missing' then links.home='gone' end
    memory.set('storage_overflow',{[scenario=='pool-other-category' and 'wood' or 'food']=links})
  end
  memory.set('overflow_fixture_inv',inv)
  memory.set('overflow_fixture_visits',visits)
  """)
  if scenario=="pool-cold":
    requestCheckpoint();step()
    let saved=exportState()
    policy.shutdown();importState(saved)
    while not restoreStep():discard
    discard lua("inv=memory.get('overflow_fixture_inv');visits=memory.get('overflow_fixture_visits');inventory=inv;update=function() inventory=inv;tasks.step() end")
  discard lua("local r=memory.get('overflow_fixture_other');storage.observeCapacity('food',r,{block='chest',containerSlots=27,items={}});memory.set('result',{reason='pool observation'})")
for _ in 0..<250:
  step()
  if lua("memory.get('result')~=nil")=="true":break
echo scenario,": ",lua("local p=memory.get('storage_expansion');local r=memory.get('result') or {};return 'planned='..tostring(p and p.building)..'; reason='..tostring(r.reason)..'; visits='..#visits..'; need='..tostring(r.need)..'; slot='..tostring(r.slot)")
case scenario
of "stacked":
  doAssert lua("local p=memory.get('storage_expansion');return p and p.x==1 and p.y==65 and p.z==1 and p.stand.y==64")=="true","full floor ignored safe capacity above its loaded chest"
of "stack-ceiling", "stack-unknown", "stack-changed":
  doAssert lua("memory.get('storage_expansion')==nil")=="true","unknown/obstructed/changed upper storage became a placement plan"
of "fallback", "doorway-mode":
  doAssert lua("local p=memory.get('storage_expansion');return p and p.building=='requested_store_5' and p.phase=='planned'")=="true","full home ignored its existing shared storage building"
  if scenario=="doorway-mode":doAssert lua("modeObserved=='nil/64'")=="true","capacity approach bypassed actual native pathfinding"
of "local":
  doAssert lua("local p=memory.get('storage_expansion');return p and p.building=='home'")=="true","remote overflow displaced safe local capacity"
of "private", "unreachable", "unknown", "unsafe":
  doAssert lua("memory.get('storage_expansion')==nil")=="true","private/unobserved/unusable overflow became a placement plan"
of "capacity-visible-full", "capacity-unobserved-full", "capacity-unreachable-spare":
  let walks=if scenario=="capacity-unobserved-full": "1,3" else: "3"
  let reachable= $(scenario!="capacity-unreachable-spare")
  doAssert lua("table.concat(capacityVisits,',')") == walks,
    "known-full storage caused a detour or an unknown view skipped its required approach"
  doAssert lua("return memory.get('result').ok and not (memory.get('storage_capacity_needed') or {}).food or false") == reachable,
    "only a freshly checked reachable spare chest may clear capacity pressure"
  doAssert lua("memory.get('storage_expansion')==nil")=="true","a capacity probe started unsolicited placement"
else:
  if scenario.startsWith("chest-"):
    let ready=scenario in ["chest-plain","chest-hotbar"]
    doAssert lua("local r=memory.get('result');return r and r.slot~=nil")==($ready),"custom/unknown/reserved fixture selection was unsafe or plain stock was ignored"
    if ready:
      doAssert lua("local r=memory.get('result');local s;for _,c in ipairs(inv) do if c.slot==r.slot then s=c end end;return r.need==2 and s.item=='chest' and s.custom==false and s.count==1")=="true","selected stack lacks actual ordinary metadata"
    doAssert lua("local kept=0;for _,s in ipairs(inv) do if s.item=='chest' and s.customName=='kept chest' then kept=kept+s.count end end;return kept==1")=="true","named fixture was changed"
  else:
    if not scenario.startsWith("pool-"):quit("unknown scenario")
    let cleared=scenario in ["pool-linked","pool-cold"]
    doAssert lua("(memory.get('storage_capacity_needed') or {}).food==nil")==($cleared),"unproved remote capacity cleared pressure or confirmed assignment was forgotten"
    doAssert lua("storage.capacityGroup({x=1,y=64,z=1})=='home'")=="true","logical overflow changed physical location identity"
if not scenario.startsWith("pool-"):
  doAssert lua("memory.get('storage_overflow')==nil")=="true","unplaced capacity plan published an overflow assignment"
doAssert lua("local r=memory.get('requests')[1];return r.id==77 and r.status=='parked' and r.recipient=='other-owner' and r.yield.raw_iron==4 and inventory[1].count==4 and inventory[2].customName=='kept' and memory.get('__transfer')==nil")=="true","planning changed custody/another receipt"
policy.shutdown()
echo "PASS ",scenario
