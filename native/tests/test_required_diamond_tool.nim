## Real typed plain-slot recipe/task plumbing. Controlled portal acquisition;
## actual obsidian swings/construction are qualified separately in Minecraft.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
 for mode in ["required","adequate","reserved","unknown","lower","save",
              "survey_exhausted","survey_supplied","survey_displaced","survey_unreturned"]:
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
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)
proc lua(s:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", s)
  doAssert not result.startsWith("error:"), result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
discard lua("caseMode='" & mode & "'")
discard lua("""
say=function() end;survival.poll=function() end;survival.guard=function() end
meta={{slot=0,item='diamond',count=5,custom=false,damage=0,maxDamage=0},
 {slot=1,item='diamond',count=3,custom=true,damage=0,maxDamage=0},
 {slot=2,item='stick',count=4,custom=false,damage=0,maxDamage=0},
 {slot=3,item='stick',count=2,custom=true,damage=0,maxDamage=0}}
if caseMode=='reserved' then meta[1].count=3 end
if caseMode=='unknown' then meta[1].custom=nil end
if caseMode=='adequate' then meta[5]={slot=4,item='diamond_pickaxe',count=1,custom=false,damage=0,maxDamage=1561} end
local surveyCase=caseMode:match('^survey_')~=nil
if surveyCase and caseMode~='survey_supplied' then meta[1].count=2 end
local function refresh() inventory={};for _,s in ipairs(meta) do if s.count>0 then inventory[#inventory+1]={slot=s.slot,item=s.item,count=s.count} end end end
inspectInventory=function() return {items=meta} end
storage.loadedIngredients=function() return {} end
storage.census=function()
 if surveyCase then return {},{},{x=me.x+(caseMode=='survey_displaced' and 4 or 0),y=me.y,z=me.z} end
 return {},{}
end
findCraftingTable=function() return {x=1,y=64,z=0} end
approachCraftingTable=function() return true end
lookupRecipe=function(item)
 if item~='diamond_pickaxe' then return {complete=true,remainders_reported=true,recipes={}} end
 local slots={}
 for _=1,3 do slots[#slots+1]={constraint={item='minecraft:diamond'},candidates={'diamond'},remainders={}} end
 for _=1,2 do slots[#slots+1]={constraint={item='minecraft:stick'},candidates={'stick'},remainders={}} end
 return {complete=true,remainders_reported=true,recipes={{id='minecraft:diamond_pickaxe',type='minecraft:crafting',ingredients_complete=true,output_count=1,requires_crafting_table=true,slots=slots}}}
end
crafts,acquisitions,toolReturns=0,0,0
craftRecipe=function(_,item,allowance)
 assert(item=='diamond_pickaxe' and allowance.diamond==3 and allowance.stick==2)
 assert(meta[1].custom==false and meta[1].count==5 and meta[3].count==4)
 meta[1].count=2;meta[3].count=2;meta[5]={slot=4,item=item,count=1,custom=false,damage=0,maxDamage=1561}
 refresh();crafts=crafts+1;return true
end
local original=goalSkills.craftOrdinaryTool
goalSkills.craftOrdinaryTool=function(item,...)
 assert(caseMode=='lower' or item~='wooden_pickaxe','valuable-only requirement started unrelated basic-tool work')
 return original(item,...)
end
goalSkills.acquireResource=function(r,holder,item,count,_,key)
 if key=='toolAcquisition' then
  toolReturns=toolReturns+1
  return false,'no observed reachable new tool inputs in this control'
 end
 assert(r==holder and r.id==41 and r.kind=='portal' and item=='obsidian' and count==1 and key=='portalMining')
 assert(r.actor=='owner' and r.recipient=='owner');acquisitions=acquisitions+1;return true
end
memory.set('requests',{{id=41,kind='portal',status='working',actor='owner',recipient='owner',target={x=0,y=64,z=0},materials={obsidian={baseline=2,needed=14,used=0}}},
 {id=99,kind='craft',status='blocked',retryClock=123456,outputs={{item='enchanting_table',count=1,delivered=0,ingredientReserve={diamond=2,stick=2}}}}})
jobs.register('request',function()
 local r=memory.get('requests')[1];local ok,why
 if surveyCase then
  jobs.toolPreparation({item='diamond_pickaxe',target=1,plainTarget=1,reserve={diamond=3,stick=2},
    toolAcquisition={trip={exhausted=true,returned=caseMode~='survey_unreturned'},step={item='diamond',harvested=0},
      search={workHops=5,visited={{x=0,y=64,z=0}}}}},true)
 end
 if caseMode=='save' then
  jobs.toolPreparation({item='diamond_pickaxe',target=1,plainTarget=1,reserve={diamond=3,stick=2}},true)
  portal.save(r)
  ok=memory.get('requests')[1].toolPreparation~=nil
 elseif caseMode=='lower' then ok,why=mining.prepareTool({'stone_pickaxe','iron_pickaxe','diamond_pickaxe','netherite_pickaxe'},true)
 else ok,why=goalSkills.portalObsidian(r,1) end
 memory.set('diamond_result',{ok=ok,why=why});return ok
end)
update=function() refresh();tasks.step() end
jobs.start('request',{id=41})
""")
for _ in 0..<35:step()
echo lua("local r=memory.get('diamond_result') or {};return caseMode..':ok='..tostring(r.ok)..':crafts='..crafts..':acquire='..acquisitions..':why='..tostring(r.why)")
let expected=if mode in ["required","adequate","save","survey_supplied"]:"true" else:"false"
let craftCount=if mode in ["required","survey_supplied"]:"1" else:"0"
let acquireCount=if mode in ["required","adequate","survey_supplied"]:"1" else:"0"
doAssert lua("local r=memory.get('diamond_result');return r and r.ok==" & expected & " and crafts==" & craftCount & " and acquisitions==" & acquireCount & " and meta[2].count==3 and meta[4].count==2 and memory.get('requests')[2].retryClock==123456 and memory.get('__transfer')==nil")=="true","required valuable tool/retained goal/custody failed"
if mode=="required":doAssert lua("meta[1].count==2 and meta[3].count==2 and meta[5].count==1")=="true"
if mode=="save":doAssert lua("storage.requestedOutstanding('diamond',true)==5 and memory.get('requests')[1].toolPreparation.reserve.diamond==3")=="true"
if mode=="survey_exhausted":
 doAssert lua("""local r=memory.get('diamond_result');local w=memory.get('requests')[1].toolPreparation.toolAcquisition
 return toolReturns==0 and r.why:find('finite resource search is exhausted',1,true)~=nil and w.trip.returned
   and w.search.workHops==5 and #w.search.visited==1 and w.step.harvested==0""")=="true","a completed return was reconsidered after the new storage survey"
if mode=="survey_supplied":doAssert lua("toolReturns==0 and meta[1].count==2 and meta[3].count==2")=="true"
if mode in ["survey_displaced","survey_unreturned"]:doAssert lua("toolReturns==1")=="true","an outstanding return was skipped"
echo "PASS required diamond tool ",mode,": scoped plain recipe/private goal and future input custody; controlled acquisition, no physical/main claim"
policy.shutdown()
