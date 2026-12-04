## Real typed plain-slot recipe/task plumbing. Controlled portal acquisition;
## actual obsidian swings/construction are qualified separately in Minecraft.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
 for mode in ["mine","blocked","no_tool"]:
  let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
  let code=p.waitForExit();p.close();doAssert code==0,"required diamond tool " & mode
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
say=function() end;survival.poll=function() end;survival.guard=function() end
meta={{slot=0,item='diamond',count=5,custom=false,damage=0,maxDamage=0},
 {slot=1,item='diamond',count=3,custom=true,damage=0,maxDamage=0},
 {slot=2,item='stick',count=4,custom=false,damage=0,maxDamage=0},
 {slot=3,item='stick',count=2,custom=true,damage=0,maxDamage=0}}
meta[1].count=2
meta[5]={slot=4,item='iron_pickaxe',count=1,custom=false,damage=0,maxDamage=250}
if caseMode=='no_tool' then meta[5]=nil end
local function refresh() inventory={};for _,s in ipairs(meta) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end end
inspectInventory=function() return {items=meta} end
storage.loadedIngredients=function() return {} end
findCraftingTable=function() return {x=1,y=64,z=0} end
approachCraftingTable=function() return true end
lookupRecipe=function(item)
 if item~='diamond_pickaxe' then return {complete=true,remainders_reported=true,recipes={}} end
 local slots={}
 for _=1,3 do slots[#slots+1]={constraint={item='minecraft:diamond'},candidates={'diamond'},remainders={}} end
 for _=1,2 do slots[#slots+1]={constraint={item='minecraft:stick'},candidates={'stick'},remainders={}} end
 return {complete=true,remainders_reported=true,recipes={{id='minecraft:diamond_pickaxe',type='minecraft:crafting',ingredients_complete=true,output_count=1,requires_crafting_table=true,slots=slots}}}
end
crafts,acquisitions=0,0
craftRecipe=function(_,item,allowance)
 assert(item=='diamond_pickaxe' and allowance.diamond==3 and allowance.stick==2)
 assert(meta[1].custom==false and meta[1].count==5 and meta[3].count==4)
 meta[1].count=2;meta[3].count=2;meta[5]={slot=4,item=item,count=1,custom=false,damage=0,maxDamage=1561}
 refresh();crafts=crafts+1;return true
end
local original=goalSkills.craftOrdinaryTool
goalSkills.craftOrdinaryTool=function(item,...)
 assert(item~='wooden_pickaxe','valuable-only requirement started unrelated basic-tool work')
 return original(item,...)
end
local acquire=goalSkills.acquireResource
if caseMode=='no_tool' then
 local prepare=mining.prepareTool
 mining.prepareTool=function(harvest,mayCraft)
  if harvest[1]=='iron_pickaxe' then assert(mayCraft==false,'recursive tool recipe was enabled') end
  return prepare(harvest,mayCraft)
 end
 goalSkills.extract=function(_,_,_,_,prepare)
  local ok,why=prepare({'iron_pickaxe'})
  assert(not ok,'missing prerequisite tool was invented')
  return false,why,'tool_unavailable'
 end
end
goalSkills.acquireResource=function(r,holder,item,count,persist,key)
 if key=='toolAcquisition' then
  assert(r.id==41 and r.kind=='portal' and holder.item=='diamond_pickaxe' and item=='diamond' and count==3)
  assert(memory.get('requests')[1].toolPreparation.item=='diamond_pickaxe','material work was not durably owned before acquisition')
  acquisitions=acquisitions+1
  if caseMode=='no_tool' then return acquire(r,holder,item,count,persist,key) end
  if caseMode=='blocked' then return false,'the bounded tool-material route is blocked' end
  meta[1].count=5;holder.toolAcquisition={returned=true,step={item='diamond',count=3,harvested=3}};persist(r);refresh();return true
 end
 assert(r==holder and r.id==41 and r.kind=='portal' and item=='obsidian' and count==1 and key=='portalMining')
 assert(r.actor=='owner' and r.recipient=='owner');acquisitions=acquisitions+1;return true
end
memory.set('requests',{{id=41,kind='portal',status='working',actor='owner',recipient='owner',target={x=0,y=64,z=0},materials={obsidian={baseline=2,needed=14,used=0}}},
 {id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='enchanting_table',count=1,delivered=0,ingredientReserve={diamond=2,stick=2}}}}})
jobs.register('request',function()
 local r=memory.get('requests')[1];local ok,why
 ok,why=goalSkills.portalObsidian(r,1)
 memory.set('diamond_result',{ok=ok,why=why});return ok
end)
update=function() refresh();tasks.step() end
jobs.start('request',{id=41})
""")
for _ in 0..<35:step()
echo lua("local r=memory.get('diamond_result') or {};return caseMode..':ok='..tostring(r.ok)..':crafts='..crafts..':acquire='..acquisitions..':why='..tostring(r.why)")
let expected=if mode=="mine":"true" else:"false"
let craftCount=if mode=="mine":"1" else:"0"
let acquireCount=if mode=="mine":"2" else:"1"
doAssert lua("local r=memory.get('diamond_result');return r and r.ok==" & expected & " and crafts==" & craftCount & " and acquisitions==" & acquireCount & " and meta[2].count==3 and meta[4].count==2 and memory.get('requests')[2].retryClock==123456 and memory.get('__transfer')==nil")=="true","required valuable tool/retained goal/custody failed"
if mode=="mine":doAssert lua("meta[1].count==2 and meta[3].count==2 and meta[5].count==1")=="true"
if mode!="mine":doAssert lua("local w=memory.get('requests')[1].toolPreparation;return w.item=='diamond_pickaxe' and w.reserve.diamond==3 and meta[1].count==2 and meta[3].count==4")=="true","blocked prerequisite lost held recipe/other supplies"
echo "PASS tool mined inputs ",mode,": scoped plain recipe/private goal and future input custody; controlled acquisition, no physical/main claim"
policy.shutdown()
