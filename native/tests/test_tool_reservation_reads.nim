## Actual tool-planning loop and native memory bridge, controlled recipe/census.
## Reads are bounded by one synchronous reservation view, never across IO.
import std/[strutils,os,osproc],bridge,policy
if paramCount()==0:
  for mode in ["planning","equivalence","after_yield"]:
    let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=p.waitForExit();p.close();doAssert code==0,mode
  quit(0)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);policy.tick(w,a)
let setup="""
caseMode='MODE'
local requests={}
for id=1,40 do requests[id]={id=id,kind='craft',status='blocked',actor='other-owner',source={text=string.rep('Retain another accepted goal. ',8)},outputs={{item='wheat',count=1,delivered=0}}} end
memory.set('requests',requests)
local registry={buildings={},streetlights={}}
for i=1,120 do registry.streetlights[i]={x=i,y=64,z=2,fence='oak_fence',relocation={recovery={torch=1,fence=2}}} end
memory.set('settlement',registry)
supplies={}
for _,item in ipairs({'diamond','stick','coal','charcoal','raw_iron','raw_gold','raw_copper','iron_ingot','gold_ingot','copper_ingot','oak_log','spruce_log','birch_log','oak_planks','spruce_planks','birch_planks','cobblestone','cobbled_deepslate','dirt','torch','wheat','wheat_seeds','sugar_cane','redstone','lapis_lazuli','flint','sand','gravel','stone','obsidian'}) do supplies[item]={count=64} end
storage.loadedIngredients=function() return supplies end
tools.observe=function() return true end
fixtureInventory={};crafted=0
crafting.plainCount=function(item)
 local n=0;for _,s in ipairs(inventory) do if s.item==item and not s.custom then n=n+s.count end end;return n
end
lookupRecipe=function()
 lookups=lookups+1
 if caseMode~='after_yield' then return nil,'fixture stops after the reservation pass' end
 measuring=false
 coroutine.yield()
 local r=memory.get('requests');r[#r+1]={id=99,kind='craft',status='queued',outputs={{item='torch',count=1,delivered=0,ingredientReserve={diamond=64}}}};memory.set('requests',r)
 local slots={}
 for _=1,3 do slots[#slots+1]={constraint={item='minecraft:diamond'},candidates={'minecraft:diamond'},remainders={}} end
 for _=1,2 do slots[#slots+1]={constraint={item='minecraft:stick'},candidates={'minecraft:stick'},remainders={}} end
 return {complete=true,remainders_reported=true,registered_item=true,recipes={{id='minecraft:diamond_pickaxe',type='minecraft:crafting',output_count=1,requires_crafting_table=true,ingredients_complete=true,slots=slots}}}
end
if caseMode=='after_yield' then
 fixtureInventory={{slot=0,item='diamond',count=64,custom=false},{slot=1,item='diamond',count=2,custom=true},{slot=2,item='stick',count=2,custom=false}}
 supplies.diamond=nil;supplies.stick=nil
 findCraftingTable=function() return {x=2,y=64,z=2} end
 craftRecipe=function() crafted=crafted+1;error('newly reserved diamonds may not be spent') end
end
local observed=memory.get
reads={};lookups=0;measuring=false
memory.get=function(key)
 if measuring then reads[key]=(reads[key] or 0)+1 end
 return observed(key)
end
function update() inventory=fixtureInventory;tasks.step() end
task('tool reservation read pass',function()
 if caseMode=='equivalence' then
  local probes={}
  local stock={{item='oak_log'},{item='oak_log'},{item='birch_planks'},{item='stone'}}
  local sources={oak_log={count=3},stick={count=4},iron_ingot={count=6}}
  local ordinary={oak_log=5,birch_planks=0,stone=2}
  local function counts(item)
    probes[item]=(probes[item] or 0)+1
    return ordinary[item] or 0
  end
  local function holds(item) return item=='oak_log' and 6 or 0 end
  local all=nativeObservedRecipeBudget(stock,sources,counts,holds)
  assert(all.oak_log==2 and all.birch_planks==0 and all.stone==2 and all.iron_ingot==6 and all.stick==4)
  assert(probes.oak_log==1 and probes.birch_planks==1 and probes.stick==1)
  local wood=nativeObservedRecipeBudget(stock,sources,counts,holds,'stick')
  assert(wood.oak_log==2 and wood.birch_planks==0 and not wood.stone and not wood.iron_ingot and not wood.stick)
  assert(probes.oak_log==2 and probes.stone==1 and probes.stick==1)
  local unknown=nativeObservedRecipeBudget(stock,sources,function(item)
    if item~='oak_log' then return counts(item) end
  end,holds,'stick')
  assert(unknown==nil)
  fixtureInventory={{slot=0,item='raw_iron',count=9},{slot=1,item='oak_fence',count=10},{slot=2,item='obsidian',count=4},{slot=3,item='cobblestone',count=9}}
  inventory=fixtureInventory
  memory.set('requests',{
   {id=1,kind='craft',status='queued',toolPreparation={reserve={raw_iron=2}},outputs={{item='diamond_pickaxe',count=1,delivered=0,ingredientReserve={diamond=3,stick=2}}}},
   {id=2,kind='wood',status='working',wood={original={oak_log=2},yield={oak_log=5},stored={oak_log=2}}},
   {id=3,kind='mine_ore',status='blocked',original={raw_iron=2},preexisting={raw_iron=4},yield={raw_iron=3},stored={raw_iron=1},active={baseline={raw_iron=0}}},
   {id=4,kind='pasture',status='parked',materials={oak_fence={baseline=2,needed=8,used=3}},materialCraft={ingredientReserve={oak_planks=6}}},
   {id=5,kind='portal',status='blocked',materials={obsidian={baseline=1,needed=14,used=2}},materialCraft={ingredientReserve={flint_and_steel=1}}},
   {id=6,kind='structure',status='working',materials={stone={baseline=0,needed=3,used=1}}},
   {id=7,kind='place_chests',status='queued',count=3,chestConsumed=1},
   {id=8,kind='craft',status='done',outputs={{item='diamond',count=99,delivered=0,ingredientReserve={diamond=99}}}},
   {id=9,kind='consolidate_food',status='cancelled',retryClock=1266,consolidation={batch={item='wheat',count=4}}}
  })
  memory.set('__job',{id='base',kind='homestead',plan={toolPreparation={reserve={iron_ingot=2,coal=1}}}})
  memory.set('background_job',memory.get('__job'))
  jobs.toolPreparation({reserve={diamond=1}},true)
  memory.set('metal_batch',{startup=true,input='raw_iron',inputRemaining=2,output='iron_ingot',collected=1,fuel='coal',fuelRemaining=1})
  memory.set('survival_weapon','iron_sword');memory.set('survival_food',{bread=8,wheat=3})
  memory.set('sugar_cane_harvest',{beforeHave=2,expected=6,stored=1})
  memory.set('storage_balance',{item='coal',collected=4,stored=1})
  memory.set('storage_expansion',{phase='planned'});memory.set('surface_stone_batch',{goal=9})
  local site=memory.get('settlement')
  local posts=site.streetlights
  posts[121]={x=121,y=64,z=2,fence='torch',relocation={recovery={torch=7,fence=20}}}
  posts[122]={x=122,y=64,z=2,fence='spruce_fence',relocation={recovery={torch=1,fence=5}}}
  posts[123]={x=123,y=64,z=2,fence='spruce_fence',relocation={destination={x=8,y=64,z=2}}}
  memory.set('settlement',site)
  local s=goalSkills.reservationSnapshot()
  local indexed=s.byItem.raw_iron
  assert(#indexed==2 and rawequal(indexed[1],s.requests[1]) and rawequal(indexed[2],s.requests[3]))
  assert(rawequal(s.byItem.wheat[1],s.requests[9]) and s.requests[9].retryClock==1266)
  local duplicates=nativeReservationIndex({s.requests[3],s.requests[3]},nil)
  assert(#duplicates.raw_iron==2 and rawequal(duplicates.raw_iron[2],s.requests[3]))
  assert(#s.posts.oak_fence==120 and #s.posts.torch==122 and #s.posts.spruce_fence==1)
  assert(rawequal(s.posts.torch[121],s.settlement.streetlights[121]))
  assert(rawequal(s.posts.spruce_fence[1],s.settlement.streetlights[122]))
  assert(storage.reserved('torch',nil,nil,s)==7 and storage.reserved('spruce_fence',nil,nil,s)==5)
  assert(storage.requestedOutstanding('wheat',true,nil,nil,s)==4)
  assert(storage.reserved('raw_iron',nil,nil,s)==11 and storage.reserved('oak_log',nil,nil,s)==5 and storage.reserved('oak_fence',nil,nil,s)==7)
  assert(storage.reserved('iron_ingot',nil,nil,s)==3 and storage.reserved('sugar_cane',nil,nil,s)==7 and storage.reserved('chest',nil,nil,s)==2)
  assert(storage.reserved('oak_planks',nil,nil,s)==0 and storage.requestedOutstanding('oak_planks',true,nil,nil,s)==6)
  assert(storage.requestedOutstanding('diamond',true,nil,nil,s)==4 and storage.requestedOutstanding('diamond',true,nil,'task',s)==3)
  for _,exceptRequest in ipairs({false,1,3}) do for _,exceptTool in ipairs({false,'task','job:base','request:1'}) do
   for _,item in ipairs({'raw_iron','diamond','diamond_pickaxe','stick','oak_log','oak_fence','oak_planks','obsidian','stone','chest','iron_ingot','coal','sugar_cane','torch','bread','wheat','dirt','wheat_seeds','cobblestone','iron_sword','spruce_fence'}) do
    local er,et=exceptRequest or nil,exceptTool or nil
    assert(storage.reserved(item,er,et)==storage.reserved(item,er,et,s),'changed reserve for '..item)
    assert(storage.requestedOutstanding(item,false,er,et)==storage.requestedOutstanding(item,false,er,et,s),'changed requested output for '..item)
    assert(storage.requestedOutstanding(item,true,er,et)==storage.requestedOutstanding(item,true,er,et,s),'changed ingredient reserve for '..item)
    coroutine.yield()
   end
  end end
  memory.set('fixture_result',{equivalent=true});return
 end
 measuring=true
 local ok,why=goalSkills.craftOrdinaryTool('diamond_pickaxe')
 measuring=false
 memory.set('fixture_result',{ok=ok,why=why,reads=reads,lookups=lookups})
end)
""".replace("MODE",paramStr(1))
let loaded=evalLua("Probe",setup);doAssert not loaded.startsWith("error:"),loaded
for tick in 1..500:w.write(HeaderTick,tick.int64);policy.tick(w,a)
let report=evalLua("Probe","local r=memory.get('fixture_result');return r and (r.equivalent and 'equivalent' or 'requests='..tostring(r.reads.requests)..':settlement='..tostring(r.reads.settlement)..':lookups='..r.lookups..':why='..tostring(r.why)) or 'no result'")
echo report
while policy.pendingLogs()>0:
  let line=policy.takeLog()
  if line.contains("task failed") or line.contains("budget"):echo line
let valid=evalLua("Probe","""
local r=memory.get('fixture_result');if not r then return false end
if caseMode=='equivalence' then return r.equivalent end
if not r.ok and r.lookups==1 and (r.reads.requests or 0)<=6 and (r.reads.settlement or 0)<=1 and #memory.get('settlement').streetlights==120 then
 if caseMode=='after_yield' then return #memory.get('requests')==41 and memory.get('requests')[41].outputs[1].ingredientReserve.diamond==64 and crafted==0 and fixtureInventory[1].count==64 and fixtureInventory[2].count==2 and fixtureInventory[2].custom and r.why:find('cannot collect',1,true)~=nil end
 return #memory.get('requests')==40 and r.why=='fixture stops after the reservation pass'
end
return false
""")
doAssert valid=="true",report & ": repeated reservation reads exceeded the synchronous-pass contract: " & valid
echo "PASS actual tool-planning reservation bridge reads stay bounded, no world/census/recipe/model action or limit increase"
policy.shutdown()
