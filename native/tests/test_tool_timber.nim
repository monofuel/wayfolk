## Typed recipe/task controls; actual tree felling/replanting is a separate GameTest.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
 for mode in ["complete","interrupted","stocked","stored_axe","cold_axe","stored_saplings","cold_saplings","changed_saplings","protected","saplings","mixed","reserved","reserved_axe","axe","absent","unrelated"]:
  let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
  let code=p.waitForExit();p.close();doAssert code==0,"tool timber " & mode
 quit(0)
let mode=paramStr(1)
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
proc lua(s:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", s)
  doAssert not result.startsWith("error:"), result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TIMBER_TEST_SOURCE"));addFolk("Probe",7);step()
discard lua("memory.set('timber_mode','" & mode & "')")
const Fixture="""
caseMode=memory.get('timber_mode')
say=function() end;survival.poll=function() end;survival.guard=function() end
local function refresh()
 inventory={}
 for _,s in ipairs(memory.get('timber_stock') or {}) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end
end
inspectInventory=function() return {items=memory.get('timber_stock')} end
local sourceMode=caseMode=='stored_saplings' or caseMode=='cold_saplings' or caseMode=='changed_saplings'
storage.census=function() return sourceMode and {oak_sapling={count=2,chests={{x=2,y=64,z=0,count=2}}}} or {},{} end
storage.loadedIngredients=function()
 if not sourceMode then return {} end
 return nativeIngredientCensus({{x=2,y=64,z=0,items={oak_sapling=memory.get('timber_shared_saplings')}}},me)
end
approachContainer=function(x,y,z) return sourceMode and x==2 and y==64 and z==0 end
inspectBlock=function(x,y,z)
 assert(sourceMode and x==2 and y==64 and z==0)
 local ordinary={slot=1,item='oak_sapling',count=memory.get('timber_shared_saplings'),custom=false}
 if caseMode=='changed_saplings' then ordinary.custom=nil end
 return {block='chest',items={{slot=0,item='oak_sapling',count=2,custom=true},ordinary}}
end
storage.transfer=function(chest,item,direction,n,slot,from,ordinary)
 assert(sourceMode and chest.x==2 and item=='oak_sapling' and direction=='withdraw' and n==1 and slot==1 and ordinary==true)
 assert(memory.get('timber_shared_saplings')==2,'repeated source sapling withdrawal')
 memory.set('timber_shared_saplings',1);local meta=memory.get('timber_stock');meta[2].count=1;memory.set('timber_stock',meta);refresh()
 if caseMode=='cold_saplings' and not memory.get('timber_released') then reloadRequested=true;jobs.checkpoint({phase='controlled observed shared sapling withdrawn'}) end
 return 1
end
tools.fetchHealthy=function(kind,allow)
 memory.set('timber_tool_fetches',(memory.get('timber_tool_fetches') or 0)+1)
 if caseMode~='stored_axe' and caseMode~='cold_axe' then return false,'no shared axe' end
 assert(kind=='axe' and allow('stone_axe'))
 local meta=memory.get('timber_stock');assert(meta[3].count==0,'fetched an unneeded axe')
 meta[3].count=1;memory.set('timber_stock',meta);memory.set('timber_tool_moved',1);refresh()
 if caseMode=='cold_axe' and not memory.get('timber_released') then reloadRequested=true;jobs.checkpoint({phase='controlled observed shared axe withdrawn'}) end
 return true
end
local chests=storage.chests
storage.chests=function(category) if category=='tools' and (caseMode=='stored_axe' or caseMode=='cold_axe') then return {{x=1,y=64,z=0}} end;return chests(category) end
findCraftingTable=function() return {x=1,y=64,z=0} end;approachCraftingTable=function() return true end
local function recipe(item,n,input)
 local slots={};for name,count in pairs(input) do for _=1,count do slots[#slots+1]={constraint={item='minecraft:'..name},candidates={name},remainders={}} end end
 return {id='minecraft:'..item,type='minecraft:crafting',output_count=n,ingredients_complete=true,requires_crafting_table=true,slots=slots}
end
local recipes={oak_planks=recipe('oak_planks',4,{oak_log=1}),stick=recipe('stick',4,{oak_planks=2}),wooden_pickaxe=recipe('wooden_pickaxe',1,{oak_planks=3,stick=2})}
lookupRecipe=function(item) return {complete=true,remainders_reported=true,recipes=recipes[item] and {recipes[item]} or {}} end
craftRecipe=function(_,item,allowance)
 local r=assert(recipes[item]);local meta=memory.get('timber_stock')
 for _,s in ipairs(r.slots) do
  local wanted=s.constraint.item:gsub('minecraft:','');assert(allowance[wanted]>0)
  local used=false
  for _,m in ipairs(meta) do if m.item==wanted and m.custom==false and m.count>0 then m.count=m.count-1;used=true;break end end
  assert(used,'missing plain material')
 end
 meta[#meta+1]={slot=#meta,item=item,count=r.output_count,custom=false,damage=0,maxDamage=item=='wooden_pickaxe' and 59 or 0}
 memory.set('timber_stock',meta);memory.set('timber_crafts',(memory.get('timber_crafts') or 0)+1);refresh();return true
end
findBlocks=function(pattern,radius)
 assert(pattern=='*_log' and radius==24);memory.set('timber_scans',(memory.get('timber_scans') or 0)+1)
 return caseMode=='absent' and {} or {{x=8,y=64,z=0,block='oak_log'},{x=8,y=65,z=0,block='oak_log'}}
end
forestry.inspect=function(x,y,z,pass)
 assert(x==8 and z==0)
 if caseMode=='protected' then return nil,'tree is protected' end
 return {x=8,y=64,z=0,species='oak',height=4,cells={{x=8,y=64,z=0}}}
end
forestry.fell=function(tree,pass)
 local _,work=jobs.toolPreparation();assert(work and work.timber and work.timber.pass==pass,'no durable timber ownership before felling')
 memory.set('timber_felled',(memory.get('timber_felled') or 0)+1)
 local meta=memory.get('timber_stock');meta[2].count=meta[2].count-1
 meta[#meta+1]={slot=#meta,item='oak_log',count=4,custom=false,damage=0,maxDamage=0}
 memory.set('timber_stock',meta);refresh();memory.set('timber_planted',true);memory.set('planted_trees',{{x=8,y=64,z=0,species='oak',pass=pass,felled=tick,state='planted'}})
 if caseMode=='interrupted' and not memory.get('timber_released') then
  reloadRequested=true;jobs.checkpoint({phase='controlled post-felling checkpoint'})
 end
 return 4,nil,false,false,true
end
jobs.register('request',function()
 refresh();local ok,why=goalSkills.craftOrdinaryTool(caseMode=='unrelated' and 'diamond_pickaxe' or 'wooden_pickaxe',nil,true)
 memory.set('timber_result',{ok=ok,why=why});return ok
end)
update=function() refresh();if not memory.get('timber_result') and not tasks.current() then jobs.start('request',{id=41}) end;tasks.step() end
"""
doAssert setPolicy("Probe",Fixture)==""
discard lua("""
memory.set('timber_stock',{{slot=0,item='oak_log',count=1,custom=true,damage=0,maxDamage=0},
 {slot=1,item='oak_sapling',count=(caseMode=='stored_saplings' or caseMode=='cold_saplings' or caseMode=='changed_saplings') and 0 or 2,custom=caseMode=='saplings',damage=0,maxDamage=0},
 {slot=2,item='stone_axe',count=(caseMode=='stored_axe' or caseMode=='cold_axe') and 0 or 1,custom=false,damage=caseMode=='axe' and 130 or 0,maxDamage=131},
 {slot=3,item='oak_planks',count=8,custom=false,damage=0,maxDamage=0}})
if caseMode=='stocked' then local m=memory.get('timber_stock');m[#m+1]={slot=#m,item='oak_log',count=4,custom=false,damage=0,maxDamage=0};memory.set('timber_stock',m) end
if caseMode=='mixed' then local m=memory.get('timber_stock');m[#m+1]={slot=#m,item='oak_sapling',count=1,custom=true,damage=0,maxDamage=0};memory.set('timber_stock',m) end
memory.set('requests',{{id=41,kind='craft',status='working',actor='owner',recipient='owner',outputs={{item='iron_pickaxe',count=1,delivered=0}}},
 {id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='oak_planks',count=8,delivered=0}}}})
if caseMode=='reserved_axe' then local r=memory.get('requests');r[2].outputs[1].ingredientReserve={stone_axe=1};memory.set('requests',r) end
if caseMode=='reserved' then local r=memory.get('requests');r[2].outputs[1].ingredientReserve={oak_sapling=2};memory.set('requests',r) end
memory.set('timber_shared_saplings',2)
jobs.start('request',{id=41})
""")
for _ in 0..<100:
 step()
 if lua("jobs.paused or memory.get('timber_result')~=nil")=="true":break
if mode in ["interrupted","cold_axe","cold_saplings"]:
 doAssert lua("jobs.paused and ((caseMode=='cold_axe' or caseMode=='cold_saplings') and memory.get('timber_felled')==nil or caseMode=='interrupted' and memory.get('timber_felled')==1) and select(2,jobs.toolPreparation()).timber~=nil")=="true","no retained actual checkpoint"
 let saved=policy.exportState();policy.shutdown();policy.importState(saved)
 while not restoreStep():discard
 discard lua("memory.set('timber_released',true);reloadRequested=false")
 for _ in 0..<100:step()
echo lua("local r=memory.get('timber_result') or {};return caseMode..':ok='..tostring(r.ok)..':fell='..tostring(memory.get('timber_felled'))..':why='..tostring(r.why)")
let expected=if mode in ["complete","interrupted","stocked","stored_axe","cold_axe","stored_saplings","cold_saplings"]:"true" else:"false"
doAssert lua("local r=memory.get('timber_result');return r and r.ok==" & expected & " and memory.get('timber_stock')[1].count==1 and memory.get('requests')[1].outputs[1].item=='iron_pickaxe' and memory.get('requests')[1].outputs[1].delivered==0 and memory.get('requests')[2].retryClock==123456 and memory.get('__transfer')==nil")=="true","timber prerequisite/original goal/custody failed"
if mode in ["stored_saplings","cold_saplings"]:doAssert lua("memory.get('timber_shared_saplings')==1")=="true","shared sapling fetched twice"
if mode=="changed_saplings":doAssert lua("memory.get('timber_shared_saplings')==2")=="true","changed source saplings moved"
if mode in ["stored_axe","cold_axe"]:doAssert lua("memory.get('timber_tool_moved')==1 and memory.get('timber_tool_fetches')==1")=="true","shared axe was repeated or skipped"
if mode in ["complete","interrupted","stocked","stored_axe","cold_axe","stored_saplings","cold_saplings"]:
 doAssert lua("tools.observe();return (caseMode=='stocked' or memory.get('timber_felled')==1 and memory.get('timber_planted')) and crafting.plainCount('wooden_pickaxe')==1 and crafting.plainCount('oak_planks')==11 and memory.get('requests')[1].toolPreparation==nil")=="true","timber repeated or not confirmed"
else:
 doAssert lua("memory.get('timber_felled')==nil and not memory.get('timber_planted')")=="true","negative harvested a tree"
echo "PASS tool timber ",mode,": original private goal/materials and one bounded acquisition retained; controlled forestry/recipe"
policy.shutdown()
