## Registered recipe executor and cold checkpoint, synthetic typed recipes and
## slot metadata. Actual vanilla costs/navigation are in ToolMaterialTests.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["request","job"]:
    let child=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=child.waitForExit();child.close()
    doAssert code==0,"tool recipe custody: " & mode
  quit(0)
let mode=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(s:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",s)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
const Fixture="""
say=function() end
survival.guard=function() end
survival.poll=function() end
function refreshToolStock()
 inventory={}
 for _,s in ipairs(memory.get('tool_meta')) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end
end
inspectInventory=function() return {items=memory.get('tool_meta')} end
storage.loadedIngredients=function() return {} end
findCraftingTable=function() return {x=1,y=64,z=0} end
approachCraftingTable=function() return true end
local function ingredient(item,n)
 local slots={}
 for _=1,n do slots[#slots+1]={constraint={item='minecraft:'..item},candidates={'minecraft:'..item},remainders={}} end
 return slots
end
local function recipe(item,n,slots)
 return {id='minecraft:'..item,type='minecraft:crafting',output_count=n,ingredients_complete=true,requires_crafting_table=true,slots=slots}
end
local parts=ingredient('cobblestone',3)
for _,s in ipairs(ingredient('stick',2)) do parts[#parts+1]=s end
local recipes={oak_planks=recipe('oak_planks',4,ingredient('oak_log',1)),stick=recipe('stick',4,ingredient('oak_planks',2)),stone_pickaxe=recipe('stone_pickaxe',1,parts)}
lookupRecipe=function(item) return {complete=true,remainders_reported=true,recipes=recipes[item] and {recipes[item]} or {}} end
craftRecipe=function(id,item,allowance)
 local meta=memory.get('tool_meta');local recipe=assert(recipes[item])
 local consumed={}
 for _,s in ipairs(recipe.slots) do local name=s.constraint.item:gsub('minecraft:','');consumed[name]=(consumed[name] or 0)+1 end
 for name,n in pairs(consumed) do
  assert(allowance[name]>=n)
  for _,s in ipairs(meta) do
   if s.item==name and s.custom==false then local used=math.min(n,s.count);s.count=s.count-used;n=n-used end
  end
  assert(n==0,'recipe consumed missing/custom input')
 end
 local found=false
 for _,s in ipairs(meta) do if s.item==item and s.custom==false then s.count=s.count+recipe.output_count;found=true;break end end
 if not found then meta[#meta+1]={item=item,count=recipe.output_count,slot=#meta,custom=false,damage=0,maxDamage=item=='stone_pickaxe' and 131 or 0} end
 memory.set('tool_meta',meta);memory.set('tool_crafts',(memory.get('tool_crafts') or 0)+1);refreshToolStock()
 if item=='oak_planks' and not memory.get('tool_released') then reloadRequested=true end
 return true
end
local function run()
 refreshToolStock()
 local name,why=tools.craftFresh('pickaxe',{'stone'})
 assert(name=='stone_pickaxe',tostring(why))
 memory.set('tool_done',true)
 return true
end
jobs.register('request',run)
jobs.register('tool_fixture',run)
update=function()
 refreshToolStock()
 if not memory.get('tool_done') and not tasks.current() then
  jobs.start(memory.get('tool_mode')=='request' and 'request' or 'tool_fixture',{id=7})
 end
 tasks.step()
end
on_task_done=function(_,ok,result) assert(ok and result~=false,tostring(result)) end
"""
doAssert setPolicy("Probe",Fixture)==""
discard lua("""
memory.set('tool_mode','MODE')
memory.set('tool_meta',{{slot=0,item='cobblestone',count=3,custom=true,damage=0,maxDamage=0},
 {slot=1,item='cobblestone',count=6,custom=false,damage=0,maxDamage=0},
 {slot=2,item='stick',count=2,custom=true,damage=0,maxDamage=0},
 {slot=3,item='stick',count=2,custom=false,damage=0,maxDamage=0},
 {slot=4,item='oak_log',count=1,custom=true,damage=0,maxDamage=0},
 {slot=5,item='oak_log',count=1,custom=false,damage=0,maxDamage=0}})
memory.set('requests',{{id=7,kind='craft',status='working',outputs={{item='chest',count=1,delivered=0,ingredientReserve={cobblestone=1}}}},
 {id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='chest',count=1,delivered=0,ingredientReserve={cobblestone=2,stick=2}}}}})
""".replace("MODE",mode))
for _ in 0..<20:
  step()
  if lua("jobs.paused")=="true":break
doAssert lua("jobs.paused and memory.get('tool_crafts')==1 and not memory.get('tool_done')")=="true","did not pause after actual intermediate executor"
discard lua("""
local owner,work=jobs.toolPreparation()
-- The pending stick recipe produces its own sticks; retain its planks and
-- the stone recipe's cobblestone, plus the other request's existing sticks.
assert(work.item=='stone_pickaxe' and work.reserve.cobblestone==3 and work.reserve.oak_planks==2 and (work.reserve.stick or 0)==0)
assert(storage.requestedOutstanding('cobblestone',true)==6 and storage.requestedOutstanding('stick',true)==2 and storage.requestedOutstanding('oak_planks',true)==2)
assert(storage.requestedOutstanding('cobblestone',true,nil,owner)==3,'tool exemption released the same request\'s other recipe')
local before=memory.get('__job')
tools.observe();tools.upkeepNeeds()
assert(memory.get('__job').id==before.id and jobs.toolPreparation()==owner,'observation changed owned recipe')
if memory.get('tool_mode')=='job' then
 memory.set('background_job',memory.get('__job'))
 assert(storage.requestedOutstanding('cobblestone',true)==6,'same parked/current job counted twice')
 memory.set('background_job',nil)
end
""")
let saved=policy.exportState();policy.shutdown();policy.importState(saved)
while not restoreStep():discard
discard lua("reloadRequested=false;memory.set('tool_released',true)")
for _ in 0..<50:
  step()
  if lua("memory.get('tool_done') or false")=="true":break
doAssert lua("""
refreshToolStock();assert(tools.observe())
assert(memory.get('tool_done') and memory.get('tool_crafts')==3,'recipe duplicated/lost after reload')
assert(crafting.plainCount('cobblestone')==3 and crafting.plainCount('stick')==4 and crafting.plainCount('oak_planks')==2 and crafting.plainCount('oak_log')==0)
assert(crafting.plainCount('stone_pickaxe')==1)
local meta=memory.get('tool_meta');assert(meta[1].count==3 and meta[3].count==2 and meta[5].count==1)
local r=memory.get('requests');assert(r[2].retryClock==123456 and r[1].outputs[1].ingredientReserve.cobblestone==1)
assert(r[1].toolPreparation==nil and memory.get('__transfer')==nil and storage.requestedOutstanding('cobblestone',true)==3)
return true
""")=="true","tool recipe custody did not survive cold checkpoint"
discard lua("""
local prepared,calls=goalSkills.craftOrdinaryTool,0
goalSkills.craftOrdinaryTool=function() calls=calls+1;return true end
jobs.register('tool_gate',function()
 assert(not tools.ironAllowed())
 assert(tools.craftFresh('pickaxe',{'iron'})==nil and calls==0,'upkeep spent iron while requests were pending')
 assert(tools.craftFresh('pickaxe',{'iron'},true)=='iron_pickaxe' and calls==1,'required work could not prepare its iron tool')
 goalSkills.craftOrdinaryTool=prepared
 local meta=memory.get('tool_meta');meta[2].custom=nil;memory.set('tool_meta',meta)
 local before=memory.get('tool_crafts')
 local ok=goalSkills.craftOrdinaryTool('wooden_pickaxe')
 assert(not ok and memory.get('tool_crafts')==before and select(2,jobs.toolPreparation())==nil,'unknown metadata spent ingredients or created a plan')
 memory.set('tool_gate_done',true);return true
end)
update=function() refreshToolStock();tasks.step() end
jobs.start('tool_gate')
""")
for _ in 0..<10:step()
doAssert lua("memory.get('tool_gate_done') or false")=="true","required/upkeep gate or unknown ingredients failed"
echo "PASS tool recipe ",mode,": typed chain, private/other-input custody, read-only observation, cold restore, no duplicate; upkeep/required iron policy and unknown-input refusal"
policy.shutdown()
