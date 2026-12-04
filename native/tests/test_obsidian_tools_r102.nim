## Mining tool prerequisite: observed plain diamond pick in loaded stock.
## Synthetic metadata/transfer scene; physical extraction is separate.
import std/[strutils,os], bridge, policy
let mode=if paramCount()>0:paramStr(1) else:"required"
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
discard lua("caseKind='" & mode & "'")
discard lua("""
say=function() end
survival.poll=function() end
carried={};moves=0
items={{slot=0,item='diamond_pickaxe',count=1,custom=true,damage=0,maxDamage=1561},
 {slot=1,item='diamond_pickaxe',count=1,custom=false,damage=1560,maxDamage=1561},
 {slot=3,item='diamond_pickaxe',count=1,custom=false,damage=0,maxDamage=1561}}
if caseKind=='custom' then items[3].custom=true end
if caseKind=='worn' then items[3].damage=1560 end
if caseKind=='unknown' then items[3].maxDamage=nil end
storage.loadedIngredients=function()
 local count=0
 for _,stack in ipairs(items) do if stack.custom==false then count=count+stack.count end end
 return nativeIngredientCensus({{x=2,y=64,z=0,items={diamond_pickaxe=count}}},me)
end
if caseKind=='reserved' then memory.set('requests',{{id=34,kind='craft',status='blocked',retryClock=wallClock()+2400,
 outputs={{item='diamond_pickaxe',count=1,delivered=0}}}}) end
inspectInventory=function() return {items=carried} end
inspectBlock=function() return {block='chest',items=items} end
approachContainer=function() return true end
interactBlock=function(op,x,y,z,args)
 assert(op=='transfer' and args.direction=='withdraw' and args.item=='diamond_pickaxe' and args.slot==3 and args.count==1,
  'mining selected custom/worn/wrong tool slot')
 assert(items[3].custom==false and items[3].damage==0)
 moves=moves+1;items[3].count=items[3].count-1
 carried[1]={slot=4,item='diamond_pickaxe',count=1,custom=false,damage=0,maxDamage=1561}
 return {moved=1}
end
jobs.register('r102_tools',function()
 local ok,why
 if caseKind=='upkeep' then ok,why=tools.fetchHealthy('pickaxe')
 elseif caseKind=='ordinary' then ok,why=mining.prepareTool({'stone_pickaxe','iron_pickaxe','diamond_pickaxe','netherite_pickaxe'},false)
 else ok,why=mining.prepareTool({'diamond_pickaxe','netherite_pickaxe'},false) end
 memory.set('r102_tool_result',{ok=ok,why=why,moves=moves})
 return ok
end)
update=function() inventory=carried;tasks.step() end
jobs.start('r102_tools',{})
""")
for _ in 0..<20:step()
echo lua("local r=memory.get('r102_tool_result');return r and ('tool '..caseKind..' ok='..tostring(r.ok)..' moves='..r.moves..' reason='..tostring(r.why)) or 'unfinished'")
let expected=if mode=="required":"true" else:"false"
doAssert lua("local r=memory.get('r102_tool_result');return r and r.ok==" & expected & " and r.moves==" & (if mode=="required":"1" else:"0") & " and items[1].custom and items[1].count==1 and items[2].damage==1560 and items[2].count==1")=="true","actual observed required-tier tool preflight/custody changed"
echo "PASS loaded ordinary tool prerequisite: ",mode,"; synthetic/no main claim."
policy.shutdown()
