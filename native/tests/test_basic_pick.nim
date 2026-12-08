## Required-tool task/checkpoint custody with controlled recipe execution.
## The real wood/quarry/iron recipe pipeline is qualified separately in Minecraft.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
 for mode in ["complete","interrupted"]:
  let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
  let code=p.waitForExit();p.close();doAssert code==0,"basic pick " & mode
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
  policy.tick(w,a)
proc lua(s:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", s)
  doAssert not result.startsWith("error:"), result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
const Fixture="""
say=function() end;survival.poll=function() end;survival.guard=function() end
local function checkMiningRecipeDecisions()
 local harvest={'stone_pickaxe','iron_pickaxe'}
 local retained={item='wooden_pickaxe',upgrade=true,target=2,plainTarget=1,reserve={stick=2}}
 assert(nativeResumeMiningRecipe(harvest,retained,true)==retained)
 assert(not nativeResumeMiningRecipe(harvest,retained,false))
 retained.upgrade=nil
 assert(not nativeResumeMiningRecipe(harvest,retained,true))
 retained.item='stone_pickaxe'
 assert(nativeResumeMiningRecipe(harvest,retained,true)==retained)
 local lower=nativeMiningBootstrap('pickaxe','stone',false)
 assert(lower.recipe.item=='wooden_pickaxe' and lower.recipe.upgrade and lower.stocked.wooden)
 assert(not nativeMiningBootstrap('pickaxe','stone',true) and not nativeMiningBootstrap('axe','stone',false))
 assert(not nativeMiningBootstrap('pickaxe','iron',false))
 assert(nativeMiningRecipeTarget(retained)=='stone_pickaxe')
 assert(not nativeMiningRecipeFinished(retained,2,nil) and not nativeMiningRecipeFinished(retained,2,0))
 assert(not nativeMiningRecipeFinished(retained,1,1))
 retained.toolAcquisition={returned=false}
 assert(not nativeMiningRecipeTarget(retained) and not nativeMiningRecipeFinished(retained,2,1))
 retained.toolAcquisition.returned=true
 assert(nativeMiningRecipeFinished(retained,2,1) and retained.reserve.stick==2)
end
local function refresh()
 inventory={}
 for _,s in ipairs(memory.get('basic_stock') or {}) do inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end
end
inspectInventory=function() return {items=memory.get('basic_stock') or {}} end
local function add(item,maxDamage)
 local stock=memory.get('basic_stock') or {}
 stock[#stock+1]={slot=#stock,item=item,count=1,custom=false,damage=0,maxDamage=maxDamage}
 memory.set('basic_stock',stock);refresh()
end
tools.fetchHealthy=function() memory.set('basic_fetches',(memory.get('basic_fetches') or 0)+1);return false,'no stored pick' end
goalSkills.craftOrdinaryTool=function(item,preparedMetal,upgrade)
 if item=='wooden_pickaxe' then
  assert(upgrade==true,'wood prerequisite lost its mining purpose')
  local _,work=jobs.toolPreparation()
  if work then assert(work.item==item and work.upgrade and work.reserve.oak_log==1) end
  jobs.toolPreparation(work or {item=item,target=1,plainTarget=1,reserve={oak_log=1,stick=2},upgrade=true},true)
  if memory.get('basic_mode')=='interrupted' and not memory.get('basic_released') then
   memory.set('basic_held',true);reloadRequested=true
   jobs.checkpoint({phase='controlled intermediate basic recipe'})
  end
  add(item,59);memory.set('basic_made',(memory.get('basic_made') or 0)+1)
  jobs.toolPreparation(nil,true);return true
 elseif item=='stone_pickaxe' then
  memory.set('basic_stone_attempts',(memory.get('basic_stone_attempts') or 0)+1)
  if mining.carriedTool({'wooden_pickaxe'}) then
   add(item,131);return true
  end
 end
 return false,'needs its real lower-tier prerequisite'
end
jobs.register('basic_fixture',function()
 checkMiningRecipeDecisions()
 memory.set('basic_receipt',memory.get('basic_receipt') or {id=41,item='raw_iron',count=3,recipient='owner'})
 local ok,why=mining.prepareTool({'stone_pickaxe','iron_pickaxe','diamond_pickaxe','netherite_pickaxe'},true)
 memory.set('basic_result',{ok=ok,why=why});memory.set('basic_done',ok)
 return ok
end)
update=function()
 refresh()
 if not memory.get('basic_done') and not tasks.current() and not memory.get('basic_result') then jobs.start('basic_fixture') end
 tasks.step()
end
"""
let fixtureError = setPolicy("Probe", Fixture)
doAssert fixtureError == "", fixtureError
discard lua("memory.set('basic_mode','" & mode & "');memory.set('requests',{{id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='chest',count=1,delivered=0}}}})")
for _ in 0..<30:
 step()
 if lua("jobs.paused or memory.get('basic_result')~=nil")=="true":break
if mode=="interrupted":
 doAssert lua("memory.get('basic_held') and jobs.paused and select(2,jobs.toolPreparation()).upgrade and storage.requestedOutstanding('oak_log',true)==1")=="true","basic recipe never reached a retained real checkpoint"
 let saved=policy.exportState();policy.shutdown();policy.importState(saved)
 while not restoreStep():discard
 discard lua("memory.set('basic_released',true);reloadRequested=false")
 for _ in 0..<30:step()
echo lua("local r=memory.get('basic_result') or {};return 'ok='..tostring(r.ok)..',made='..tostring(memory.get('basic_made'))..',why='..tostring(r.why)")
doAssert lua("""
local r=memory.get('basic_result');local goal=memory.get('basic_receipt')
return r and r.ok and memory.get('basic_done') and memory.get('basic_made')==1 and
 goal.id==41 and goal.item=='raw_iron' and goal.count==3 and goal.recipient=='owner' and
 memory.get('requests')[1].retryClock==123456 and memory.get('__transfer')==nil and
 storage.requestedOutstanding('oak_log',true)==0 and #memory.get('basic_stock')==2
""")=="true","basic recipe could not serve the same retained mining goal"
echo "PASS basic pick ",mode,": original goal/private quantity retained; prerequisite created once, future inputs survive cold checkpoint; controlled recipe"
policy.shutdown()
