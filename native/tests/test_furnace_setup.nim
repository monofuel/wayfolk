## Existing registered job, sparse carried snapshot plus fresh rich metadata.
## Synthetic placement/recipe observations; real private crafting is physical.
import std/[os,strutils],bridge,policy
let mode=if paramCount()>0:paramStr(1) else:"ordinary"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("setupMode='" & mode & "'")
discard lua("""
fixtureMeta={{slot=0,item='furnace',count=1,custom=false,damage=0,maxDamage=0},
 {slot=1,item='furnace',count=1,custom=true,damage=0,maxDamage=0},
 {slot=2,item='cobblestone',count=7,custom=false,damage=0,maxDamage=0},
 {slot=3,item='cobblestone',count=8,custom=true,damage=0,maxDamage=0}}
if setupMode=='unknown' then fixtureMeta[1].custom=nil end
if setupMode=='shared' or setupMode=='shared_reserved' then fixtureMeta[1].count=0 end
reads,placements,recipes=0,0,0;fixtureBlock='air'
setupHouse={wood='oak',x0=4,x1=8,z0=7,z1=12,floorY=63}
if setupMode=='entry' then
 setupHouse={wood='oak',x0=5,x1=7,z0=7,z1=10,floorY=63}
 memory.set('house',setupHouse)
end
if setupMode=='foreign' then memory.set('house',{wood='oak',x0=0,x1=4,z0=0,z1=4,floorY=63}) end
if setupMode=='workshop' or setupMode=='legacy_workshop' then
 local p=housePlan(4,7,8,12,63,'oak','north')
 local e={id='workshop',state='shell',plan=p,footprint={x0=4,x1=8,z0=7,z1=12},entrance={x=6,y=64,z=6}}
 if setupMode=='legacy_workshop' then e.furniture={{x=6,y=64,z=8,item='furnace'}} end
 memory.set('settlement',{schema=1,buildings={workshop=e},roads={}})
end
sourceLeft=1
if setupMode=='occupied' then fixtureBlock='chest' end
if setupMode=='remembered' then memory.set('furnace',{x=6,y=64,z=8});fixtureBlock='furnace' end
local function refresh()
 inventory={}
 for _,s in ipairs(fixtureMeta) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end
end
refresh()
inspectInventory=function() reads=reads+1;return {items=fixtureMeta} end
inspectBlock=function(x)
 if x==2 then return {block='chest',items={{slot=0,item='furnace',count=3,custom=true},{slot=5,item='furnace',count=sourceLeft,custom=false}}} end
 return {block=fixtureBlock,items={}}
end
storage.loadedIngredients=function()
 if setupMode=='shared' or setupMode=='shared_reserved' then return {furnace={count=sourceLeft,chests={{x=2,y=64,z=0,count=sourceLeft}}}} end
 return {}
end
interactBlock=function(action,x,_,_,r)
 assert(action=='transfer' and x==2 and r.item=='furnace' and r.direction=='withdraw' and r.count==1 and r.slot==5 and r.requirePlain==true)
 assert(sourceLeft==1);sourceLeft=0;fixtureMeta[1].count=1;refresh();return {moved=1}
end
approachContainer=function() return true end
Site.new=function() return {scan=function() return true end} end
lookupRecipe=function(_,candidates)
 recipes=recipes+1
 local parts={};for i=1,8 do parts[i]={constraint={item='minecraft:cobblestone'},candidates={'cobblestone'}} end
 return {complete=true,remainders_reported=true,recipes={{id='minecraft:furnace',type='minecraft:crafting',ingredients_complete=true,output_count=1,requires_crafting_table=true,slots=parts}}}
end
craft=function() error('legacy craft would spend named materials') end
craftRecipe=function() error('reserved/insufficient materials must not be crafted') end
placeFurniture=function(_,x,y,z,_,_,_,options)
 memory.set('fixture_setup_point',x..','..y..','..z)
 assert(x==6 and y==64 and (setupMode=='entry' or z==(setupMode=='workshop' and 11 or 8)) and options.slot==0)
 if setupMode=='changed' then fixtureMeta[1].custom=true end
 if not options.verify(options.slot) then return false end
 assert(fixtureMeta[1].custom==false,'named item selected')
 fixtureMeta[1].count=fixtureMeta[1].count-1;refresh();placements=placements+1;fixtureBlock='furnace';return true
end
if setupMode=='reserved' or setupMode=='shared_reserved' then
 memory.set('requests',{{id=99,kind='craft',status='blocked',retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,
 actor='other-owner',recipient='other-owner',outputs={{item='furnace',count=1,delivered=0}}}})
end
jobs.register('furnace_setup_fixture',function()
 local f,why=ensureFurnace(setupHouse)
 memory.set('fixture_result',{ok=f~=nil,why=why});return true
end)
update=function() refresh();tasks.step() end
jobs.start('furnace_setup_fixture',{})
""")
for _ in 0..<80:
  step()
  if lua("memory.get('fixture_result')~=nil") == "true": break
echo lua("local r=memory.get('fixture_result');return tostring(r and r.ok)..':'..tostring(r and r.why)..':placed='..placements")
if mode=="entry":echo lua("memory.get('fixture_setup_point')")
doAssert lua("""
local r=memory.get('fixture_result');assert(r)
assert(fixtureMeta[2].count==1 and fixtureMeta[2].custom and fixtureMeta[3].count==7 and fixtureMeta[4].count==8 and fixtureMeta[4].custom)
if setupMode=='ordinary' or setupMode=='shared' or setupMode=='entry' or setupMode=='foreign' or setupMode=='workshop' then
 assert(r.ok and placements==1 and fixtureMeta[1].count==0 and memory.get('furnace').x==6)
 if setupMode=='entry' then assert(memory.get('furnace').z==9,'furnace occupies the existing inside-door step6,8 instead of the available interior6,9') end
 if setupMode=='foreign' then assert(memory.get('furnace').z==8,'a different saved house replaced the supplied furnace domain') end
 if setupMode=='workshop' then
  local e=memory.get('settlement').buildings.workshop;local n=0
  for _,c in ipairs(e.furniture) do if c.item=='furnace' then assert(c.x==6 and c.z==11);n=n+1 end end
  assert(n==1 and #e.furniture==5 and memory.get('furnace').z==11,'setup disagrees with its durable future furniture layout')
 end
 if setupMode=='shared' then assert(sourceLeft==0) end
elseif setupMode=='remembered' then assert(r.ok and placements==0 and reads==0)
else
 assert(not r.ok and placements==0 and fixtureMeta[1].count==(setupMode=='shared_reserved' and 0 or 1))
 if setupMode=='occupied' then assert(recipes==0 and reads==0 and fixtureBlock=='chest') end
 if setupMode=='unknown' then assert(recipes==0) end
 if setupMode=='legacy_workshop' then
  assert(reads==0 and recipes==0 and memory.get('settlement').buildings.workshop.furniture[1].z==8,'an existing layout was silently changed or charged')
 end
 if setupMode=='reserved' or setupMode=='shared_reserved' then
  assert(memory.get('requests')[1].outputs[1].count==1 and memory.get('requests')[1].outputs[1].delivered==0)
  assert(r.why=='need ordinary unreserved materials for a furnace' and recipes==1)
  if setupMode=='shared_reserved' then assert(sourceLeft==1) end
 end
end
assert(memory.get('__transfer')==nil)
return true
""")=="true"
policy.shutdown()
echo "PASS protected ordinary furnace setup: ",mode,"; controlled placement, no model/main claim"
