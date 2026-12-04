## Existing typed recipe/task plumbing, controlled furnace observation. Real
## furnace transfers/vanilla costs/navigation are qualified by ToolSmeltingTests.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["ordinary","pending","completed","reserved","unknown","foreign","startup"]:
    let child=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=child.waitForExit();child.close()
    doAssert code==0,"tool metal prerequisite: " & mode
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
discard lua("caseMode='" & mode & "'")
discard lua("""
say=function() end;survival.poll=function() end;survival.guard=function() end
fixtureMeta={{slot=0,item='iron_ingot',count=3,custom=true,damage=0,maxDamage=0},
 {slot=1,item='iron_ingot',count=3,custom=false,damage=0,maxDamage=0},
 {slot=2,item='raw_iron',count=3,custom=true,damage=0,maxDamage=0},
 {slot=3,item='raw_iron',count=3,custom=false,damage=0,maxDamage=0},
 {slot=4,item='stick',count=2,custom=true,damage=0,maxDamage=0},
 {slot=5,item='stick',count=4,custom=false,damage=0,maxDamage=0}}
if caseMode=='unknown' then fixtureMeta[4].custom=nil end
if caseMode=='completed' or caseMode=='pending' then fixtureMeta[4].count=0 end
if caseMode=='completed' then fixtureMeta[2].count=6 end
local otherReserve={iron_ingot=3,stick=2}
if caseMode=='reserved' then otherReserve.raw_iron=3 end
local request={id=1,kind='mine_ore',item='diamond',count=1,status='working',actor='owner',recipient='owner'}
if caseMode=='pending' or caseMode=='completed' then
 request.toolPreparation={item='iron_pickaxe',target=1,plainTarget=1,reserve={stick=2},metal={item='iron_ingot',count=3,target=3}}
end
memory.set('requests',{request,{id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='chest',count=1,delivered=0,ingredientReserve=otherReserve}}}})
if caseMode=='pending' or caseMode=='foreign' then memory.set('metal_batch',{requestId=caseMode=='foreign' and 99 or nil,output='iron_ingot',remaining=3}) end
local function refresh()
 inventory={};for _,s in ipairs(fixtureMeta) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end
end
inspectInventory=function() return {items=fixtureMeta} end
storage.loadedIngredients=function() return {} end
findCraftingTable=function() return {x=1,y=64,z=0} end
approachCraftingTable=function() return true end
lookupRecipe=function(item,candidates)
 local slots={}
 if item=='iron_pickaxe' then
  local accepted={};for _,name in ipairs(candidates) do if name=='iron_ingot' then accepted={'iron_ingot'} end end
  for _=1,3 do slots[#slots+1]={constraint={tag='forge:ingots/iron'},candidates=accepted,remainders={}} end
  for _=1,2 do slots[#slots+1]={constraint={item='minecraft:stick'},candidates={'stick'},remainders={}} end
  return {complete=true,remainders_reported=true,recipes={{id='minecraft:iron_pickaxe',type='minecraft:crafting',ingredients_complete=true,output_count=1,requires_crafting_table=true,slots=slots}}}
 end
 return {complete=true,remainders_reported=true,recipes={}}
end
smeltCalls,crafts=0,0
smeltSuppliedMetals=function(output,credit,limit)
 assert(output=='iron_ingot' and credit==nil and limit==3,'wrong tool output/count or mining credited as ingot delivery')
 assert(caseMode~='completed','completed retained metal stage started another furnace batch')
 smeltCalls=smeltCalls+1
 local _,work=jobs.toolPreparation()
 assert(work.metal and work.reserve.stick==2 and not work.reserve.iron_ingot)
 if caseMode=='startup' then return true,nil,0 end
 assert(caseMode=='pending' or fixtureMeta[4].count==3)
 fixtureMeta[4].count=0;fixtureMeta[2].count=6;memory.set('metal_batch',nil);refresh()
 return true,nil,1
end
craftRecipe=function(_,item,allowance)
 assert(item=='iron_pickaxe' and allowance.iron_ingot==3 and allowance.stick==2)
 assert(fixtureMeta[2].count==6 and fixtureMeta[6].count==4)
 fixtureMeta[2].count=3;fixtureMeta[6].count=2
 fixtureMeta[7]={slot=6,item='iron_pickaxe',count=1,custom=false,damage=0,maxDamage=250}
 crafts=crafts+1;refresh();return true
end
jobs.register('request',function()
 local made,why=tools.craftFresh('pickaxe',{'iron'},true)
 memory.set('tool_result',{made=made,why=why});return made~=nil
end)
on_task_done=function(_,ok,result) if not ok and result~=false then memory.set('tool_error',tostring(result)) end end
update=function() refresh();tasks.step() end
jobs.start('request',{id=1})
""")
for _ in 0..<25:step()
echo lua("local r=memory.get('tool_result') or {};return caseMode..':made='..tostring(r.made)..':why='..tostring(r.why)..':smelts='..smeltCalls..':crafts='..crafts..':error='..tostring(memory.get('tool_error'))")
let expected=if mode in ["ordinary","pending","completed"]:"true" else:"false"
doAssert lua("""
local r=memory.get('tool_result')
return r and (r.made=='iron_pickaxe')==EXPECTED and not memory.get('tool_error') and
 fixtureMeta[1].count==3 and fixtureMeta[3].count==3 and fixtureMeta[5].count==2 and
 fixtureMeta[2].count==3 and memory.get('requests')[2].retryClock==123456 and memory.get('__transfer')==nil and
 crafts==(EXPECTED and 1 or 0) and smeltCalls==CALLS
""".replace("EXPECTED",expected).replace("CALLS",if mode in ["ordinary","pending","startup"]:"1" else:"0"))=="true","tool metal prerequisite/retained custody failed"
echo "PASS tool smelting ",mode,": registered recipe/typed tag probe, scoped furnace credit and stock custody; controlled furnace, no main claim"
policy.shutdown()
