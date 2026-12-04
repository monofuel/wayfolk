## Real typed recipe/checkpoint plumbing with controlled stone gathering. The
## existing quarry accepts an absolute carried target, not a recipe deficit.
import std/strutils,bridge,policy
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
 result=evalLua("Probe",s);doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("""
say=function() end;survival.poll=function() end;survival.guard=function() end
memory.set('house',{wood='oak',x0=0,x1=8,z0=0,z1=8,floorY=63})
memory.set('requests',{{id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='chest',count=1,delivered=0,ingredientReserve={stick=2}}}}})
meta={{slot=0,item='wooden_pickaxe',count=1,custom=false,damage=0,maxDamage=59},
 {slot=1,item='cobblestone',count=3,custom=true,damage=0,maxDamage=0},
 {slot=2,item='stick',count=2,custom=true,damage=0,maxDamage=0},
 {slot=3,item='stick',count=4,custom=false,damage=0,maxDamage=0}}
local function refresh() inventory={};for _,s in ipairs(meta) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end end
inspectInventory=function() return {items=meta} end
storage.loadedIngredients=function() return {} end
findCraftingTable=function() return {x=1,y=64,z=0} end
approachCraftingTable=function() return true end
lookupRecipe=function(item)
 if item~='stone_pickaxe' then return {complete=true,remainders_reported=true,recipes={}} end
 local slots={}
 for _=1,3 do slots[#slots+1]={constraint={item='minecraft:cobblestone'},candidates={'cobblestone'},remainders={}} end
 for _=1,2 do slots[#slots+1]={constraint={item='minecraft:stick'},candidates={'stick'},remainders={}} end
 return {complete=true,remainders_reported=true,recipes={{id='minecraft:stone_pickaxe',type='minecraft:crafting',ingredients_complete=true,output_count=1,requires_crafting_table=true,slots=slots}}}
end
quarryCalls,crafts=0,0
gatherCobblestone=function(target)
 quarryCalls=quarryCalls+1
 memory.set('quarry_target',target)
 assert(target==6,'recipe passed deficit '..target..' as absolute target; named carried3 must remain')
 jobs.plan({quarry=true,target=target})
 local _,work=jobs.toolPreparation();assert(work and work.reserve.cobblestone==3 and work.reserve.stick==2,'quarry planning dropped the recipe reservation')
 meta[5]={slot=4,item='cobblestone',count=3,custom=false,damage=0,maxDamage=0};refresh();return true
end
craftRecipe=function(_,item,allowance)
 assert(item=='stone_pickaxe' and allowance.cobblestone==3 and allowance.stick==2)
 assert(meta[2].count==3 and meta[2].custom and meta[5].count==3)
 meta[5].count=0;meta[4].count=2
 meta[6]={slot=5,item='stone_pickaxe',count=1,custom=false,damage=0,maxDamage=131};refresh();crafts=crafts+1;return true
end
jobs.register('tool_quarry',function()
 local made,why=tools.craftFresh('pickaxe',{'stone'},true)
 memory.set('quarry_result',{made=made,why=why});return made~=nil
end)
on_task_done=function(_,ok,result) if not ok then memory.set('quarry_error',tostring(result)) end end
update=function() refresh();tasks.step() end
jobs.start('tool_quarry')
""")
for _ in 0..<20:step()
echo lua("local r=memory.get('quarry_result') or {};return 'target='..tostring(memory.get('quarry_target'))..',made='..tostring(r.made)..',error='..tostring(memory.get('quarry_error'))")
doAssert lua("local r=memory.get('quarry_result');return r and r.made=='stone_pickaxe' and quarryCalls==1 and crafts==1 and meta[2].count==3 and meta[3].count==2 and meta[4].count==2 and meta[1].count==1 and memory.get('requests')[1].retryClock==123456 and memory.get('__transfer')==nil")=="true","recipe deficit/absolute quarry target mismatch"
echo "PASS recipe quarry: existing named3 retained, absolute6 requested for additional plain3, own checkpoint/future ingredients retained; controlled quarry"
policy.shutdown()
