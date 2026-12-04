## Existing observed slot-based storage admission; controlled tool crafting.
## Actual same-goal quarry/mining/smelting is qualified separately in Minecraft.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
 for mode in ["plain","generic","generic_custom","generic_reserved","unregistered","custom","worn","unknown","reserved","adequate","supplied","pending"]:
  let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
  let code=p.waitForExit();p.close();doAssert code==0,"tool upgrade " & mode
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
 result=evalLua("Probe",s);doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("caseMode='" & mode & "'")
discard lua("""
say=function() end;survival.guard=function() end;survival.poll=function() end
carried={};moves,crafts=0,0
stored={{slot=3,item='wooden_pickaxe',count=1,custom=false,damage=0,maxDamage=59}}
if caseMode=='custom' or caseMode=='generic_custom' then stored[1].custom=true end
if caseMode=='worn' then stored[1].damage=58 end
if caseMode=='unknown' then stored[1].maxDamage=nil end
if caseMode=='adequate' then stored[1]={slot=3,item='stone_pickaxe',count=1,custom=false,damage=0,maxDamage=131} end
memory.set('storage',{tools={{x=2,y=64,z=0}}})
if caseMode=='generic' or caseMode=='generic_custom' or caseMode=='generic_reserved' or caseMode=='unregistered' then memory.set('storage',{});if caseMode~='unregistered' then memory.set('shared_storage',{{x=2,y=64,z=0}}) end end
if caseMode=='reserved' or caseMode=='generic_reserved' then memory.set('requests',{{id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='wooden_pickaxe',count=1,delivered=0}}}}) end
local function refresh() inventory={};for _,s in ipairs(carried) do inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end
inspectInventory=function() return {items=carried} end
inspectBlock=function() return {block='chest',items=stored} end
approachContainer=function() return true end
interactBlock=function(op,_,_,_,args)
 assert(op=='transfer' and args.direction=='withdraw' and args.slot==3 and args.count==1)
 assert(stored[1].custom==false and stored[1].damage==0 and stored[1].count==1)
 moves=moves+1;stored[1].count=0
 carried[1]={slot=0,item=stored[1].item,count=1,custom=false,damage=0,maxDamage=stored[1].maxDamage};refresh()
 return {moved=1}
end
tools.craftFresh=function(kind,tiers,required)
 assert(kind=='pickaxe' and required==true)
 crafts=crafts+1
 if caseMode=='pending' then jobs.toolPreparation({item='iron_pickaxe',target=1,plainTarget=1,reserve={iron_ingot=3}},true);return nil,'pending recipe' end
 if caseMode=='supplied' or #carried>0 then
  carried[#carried+1]={slot=#carried,item='stone_pickaxe',count=1,custom=false,damage=0,maxDamage=131};refresh()
  return 'stone_pickaxe'
 end
 return nil,'need a usable basic pick before stone gathering'
end
-- These admission scenes contain no wood recipe ingredients. The dedicated
-- basic-pick and physical cases exercise creating the missing prerequisite.
goalSkills.craftOrdinaryTool=function(item,_,upgrade)
 assert(item=='wooden_pickaxe' and upgrade==true)
 return false,'no ordinary wood supplies in this scene'
end
jobs.register('upgrade_fixture',function()
 local ok,why=mining.prepareTool({'stone_pickaxe','iron_pickaxe','diamond_pickaxe','netherite_pickaxe'},true)
 memory.set('upgrade_result',{ok=ok,why=why});return ok
end)
update=function() refresh();tasks.step() end
jobs.start('upgrade_fixture')
""")
for _ in 0..<40:step()
echo lua("local r=memory.get('upgrade_result') or {};return caseMode..':ok='..tostring(r.ok)..':moves='..moves..':crafts='..crafts..':why='..tostring(r.why)")
let expected=if mode in ["plain","generic","adequate","supplied"]:"true" else:"false"
let transfers=if mode in ["plain","generic","adequate"]:"1" else:"0"
let attempts=if mode in ["plain","generic"]:"2" elif mode=="adequate":"0" else:"1"
doAssert lua("local r=memory.get('upgrade_result');return r and r.ok==" & expected & " and moves==" & transfers & " and crafts==" & attempts & " and memory.get('__transfer')==nil")=="true","stored prerequisite admission/retry policy changed"
if mode=="pending":
 doAssert lua("local j=memory.get('__job');return j and j.plan.toolPreparation.reserve.iron_ingot==3 and stored[1].count==1")=="true","unfinished recipe was replaced by a different tool"
if mode in ["reserved","generic_reserved"]:
 doAssert lua("memory.get('requests')[1].retryClock==123456 and stored[1].count==1")=="true","other owner tool/clock changed"
echo "PASS required upgrade ",mode,": observed source slots/healthy ordinary prerequisite, bounded craft retry, no unrelated input/goal mutation"
policy.shutdown()
