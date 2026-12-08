## An unissued access plan is not an owned excavation. Real Lua planning,
## controlled block/path observations; separate Minecraft evidence stays scoped.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["uncut","opened","pending","walked"]:
    let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=p.waitForExit();p.close();doAssert code==0,mode
  quit(0)
let mode=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,24.0);w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);policy.tick(w,a)
let setup="""
caseMode='MODE';walks=0;surveys=0;cuts=0;inspections=0
local function point(x) return {x=x,y=64,z=0,grounded=true} end
r={id=35,kind='craft',actor='owner',recipient='owner',source={text='Make one diamond pickaxe'},materialOrigin=point(0)}
work={origin=point(0),returnTo=point(0),step={item='diamond',count=1,harvested=0,patterns={'*diamond_ore'}},search={workHops=2,flatHops=2,visited={point(0),point(12),point(24)},blocked={},followLevel=true},travel={nodes={},edges={}}}
for x=0,24,12 do
 local key=tostring(x);work.travel.nodes[key]=point(x);work.travel.edges[key]={}
 if x>0 then work.travel.edges[key][tostring(x-12)]=true;work.travel.edges[tostring(x-12)][key]=true end
end
work.search.dig={steps=0,opened={},attempted={['23,63,0']=true},cells={{x=25,y=63,z=0}},index=1,
 stand=point(24),destination={x=25.5,y=63,z=.5},heading={1,0}}
if caseMode=='opened' then work.search.dig.opened={{x=25,y=65,z=0,block='stone'}}
elseif caseMode=='pending' then work.search.dig.pending={x=25,y=63,z=0,block='stone',tool='iron_pickaxe',damage=0}
elseif caseMode=='walked' then work.search.dig.steps=1 end
inspectBlock=function(x,y,z)
 inspections=inspections+1
 if y>=64 then return {block='air',visible=true,fluidAdjacent=false,fallingAbove=false,neighborsStable=true} end
 return {block='stone',visible=false,fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
end
mineAt=function() cuts=cuts+1;error('no invisible access cut may be issued') end
mining.breakBlock=mineAt
settlement.get=function() return {buildings={}} end
settlement.protection=function() return {} end
settlement.protectedBy=function() return false end
goTo=function(x,z,_,_,_,y)
 assert(math.abs(x-me.x)<=12 and math.abs((y or me.y)-me.y)<=3)
 walks=walks+1;me.x=x;me.z=z;me.y=y or me.y;me.onGround=true;return true
end
goalSkills.extract=function(_,step)
 if me.x==32 then step.harvested=1;return true end
 return false,'no exposed source','source_missing'
end
goalSkills.searchHop=function(_,s,_,save,move)
 surveys=surveys+1;assert(move(32,0,.25,240,nil,64));s.workHops=s.workHops+1;s.visited[#s.visited+1]=point(32);save();return true
end
function update() tasks.step() end
task('retained access plan',function()
 local ok,why=goalSkills.acquireResource(r,{metalAcquisition=work},nil,nil,function() memory.set('fixture_work',work) end)
 memory.set('fixture_result',{ok=ok,why=why,feet=me.x,work=work,surveys=surveys,cuts=cuts,inspections=inspections})
end)
""".replace("MODE",mode)
let loaded=evalLua("Probe",setup);doAssert not loaded.startsWith("error:"),loaded
for tick in 1..20:w.write(HeaderTick,tick.int64);policy.tick(w,a)
let report=evalLua("Probe","local r=memory.get('fixture_result');return r and tostring(r.ok)..':'..tostring(r.why)..':feet='..r.feet..':surveys='..r.surveys..':cuts='..r.cuts or 'no result'")
echo mode,":",report
let valid=evalLua("Probe","""
local v=memory.get('fixture_result');if not v then return false end
assert(r.id==35 and r.kind=='craft' and r.actor=='owner' and r.recipient=='owner' and r.source.text=='Make one diamond pickaxe' and work.origin.x==0 and work.step.count==1 and v.cuts==0)
local dig=work.search.dig
assert(dig.attempted['23,63,0'] and dig.heading[1]==1 and dig.heading[2]==0)
if caseMode=='uncut' then
 return v.ok and v.feet==0 and v.surveys==1 and work.returned and work.step.harvested==1 and work.search.workHops==3 and
  #work.search.visited==4 and not dig.cells and not dig.index and not dig.destination and not dig.stand and dig.attempted['25,63,0']
end
return not v.ok and v.feet==24 and v.surveys==0 and work.step.harvested==0 and work.search.workHops==2 and
 #work.search.visited==3 and dig.cells~=nil and not dig.attempted['25,63,0'] and
 (caseMode=='opened' and #dig.opened==1 or caseMode=='pending' and dig.pending~=nil or caseMode=='walked' and dig.steps==1)
""")
if valid!="true":
  while policy.pendingLogs()>0:echo policy.takeLog()
doAssert valid=="true",report & ": access custody/fallback failed: " & valid
echo "PASS ",mode,": actual Lua access selection, no invisible cut; original goal/domain/history and issued excavation custody preserved; controlled world"
policy.shutdown()
