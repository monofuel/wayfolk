## Bounded acquisition trips retain reached progress and the same accepted goal.
## Walking/resource outcomes are controlled; Minecraft proof is separate.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["return","prospect","supplied_at_base","exhausted","exhausted_again","exhausted_return_blocked"]:
    let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=p.waitForExit();p.close();doAssert code==0,mode
  quit(0)
let mode=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,if mode in ["supplied_at_base","exhausted_again"]:0.0 elif mode=="prospect":24.0 else:48.0)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);policy.tick(w,a)
let setup="""
caseMode='MODE';walks={};surveys=0;prospects=0
local function point(x) return {x=x,y=64,z=0,grounded=true} end
local r={id=35,kind='craft',actor='owner',recipient='owner',materialOrigin=point(0)}
local search={workHops=caseMode~='prospect' and 6 or 2,flatHops=caseMode~='prospect' and 6 or 2,visited={},blocked={},followLevel=true}
local graph={nodes={},edges={}}
local last=caseMode~='prospect' and 48 or 24
for x=0,last,12 do
 local key=tostring(x);graph.nodes[key]=point(x);graph.edges[key]={};search.visited[#search.visited+1]=point(x)
 if x>0 then graph.edges[key][tostring(x-12)]=true;graph.edges[tostring(x-12)][key]=true end
end
local work={origin=point(0),returnTo=point(0),step={item='diamond',count=1,harvested=0,patterns={'*diamond_ore'}},search=search,travel=graph}
if caseMode:match('^exhausted') then
 search.workHops=5
 for i=#search.visited+1,24 do search.visited[i]={x=i,y=64,z=20,grounded=true} end
end
if caseMode=='exhausted_again' then work.trip={point=point(48),job='previous-job',returned=true,exhausted=true} end
if caseMode=='supplied_at_base' then work.trip={point=point(48),job='previous-job',returned=true,exhausted=true};work.returning=true end
local holder={metalAcquisition=work}
goTo=function(x,z,_,_,_,y)
 assert(math.abs(x-me.x)<=12 and math.abs((y or me.y)-me.y)<=3,'native leg bound bypassed')
 if caseMode=='exhausted_return_blocked' and x<me.x then return false,'the previously walked return leg changed' end
 walks[#walks+1]=x;me.x=x;me.z=z;me.y=y or me.y;me.onGround=true;return true
end
goalSkills.extract=function(_,step)
 if prospects>0 then step.harvested=1;return true end
 return false,'no received exposed source','source_missing'
end
goalSkills.searchHop=function(_,s,_,save,move)
 if #s.visited>=24 then return false,'the finite resource search has exhausted its reached-area budget','exhausted' end
 if s.workHops>=6 then return false,'segment','segment' end
 if caseMode=='prospect' then return false,'no lower continuation is visible from this reached area','blocked' end
 assert(move(me.x+8,0,.25,240,nil,me.y));surveys=surveys+1;s.workHops=s.workHops+1;s.flatHops=s.flatHops+1;save();return true
end
goalSkills.prospectLeg=function(_,s,save,_,move)
 if caseMode:match('^exhausted') then return false,'observed support does not allow a safe descent' end
 assert(caseMode=='prospect' and s.flatHops>=2,'prospecting ran before a bounded surface survey')
 assert(move(me.x+1,0,.2,240,nil,me.y-1));prospects=prospects+1;s.workHops=s.workHops+1;save();return true
end
function update() tasks.step() end
task('resource work trip',function()
 local ok,why=goalSkills.acquireResource(r,holder,nil,nil,function() memory.set('fixture_work',work) end)
 memory.set('trip_result',{ok=ok,why=why,feet={x=me.x,y=me.y,z=me.z},work=work,walks=walks,surveys=surveys,prospects=prospects,request=r})
end)
""".replace("MODE",mode)
let loaded=evalLua("Probe",setup);doAssert not loaded.startsWith("error:"),loaded
for tick in 1..10:w.write(HeaderTick,tick.int64);policy.tick(w,a)
let report=evalLua("Probe","local r=memory.get('trip_result');return r and tostring(r.ok)..':'..tostring(r.why)..':feet='..r.feet.x..':surveys='..r.surveys..':prospects='..r.prospects or 'no result'")
echo mode,":",report
let valid=evalLua("Probe","""
local r=memory.get('trip_result');if not r then return false end
assert(r.request.id==35 and r.request.kind=='craft' and r.request.actor=='owner' and r.request.recipient=='owner' and r.work.origin.x==0 and r.work.step.count==1)
if caseMode=='return' then return not r.ok and r.feet.x==0 and r.work.search.workHops==6 and #r.work.search.visited==5 and r.work.step.harvested==0 and not r.work.returned end
if caseMode=='supplied_at_base' then return r.ok and r.feet.x==0 and #r.walks==1 and r.work.search.workHops==6 and r.work.trip==nil and r.work.returned and r.work.step.harvested==0 and r.surveys==0 and r.prospects==0 end
if caseMode:match('^exhausted') then
 local t=r.work.trip
 assert(not r.ok and r.work.search.workHops==5 and #r.work.search.visited==24 and r.work.step.harvested==0 and not r.work.returned and t and t.exhausted)
 if caseMode=='exhausted_return_blocked' then return r.feet.x==48 and not t.returned and r.why=='the previously walked return leg changed' end
 return r.feet.x==0 and t.returned and (caseMode~='exhausted_again' or #r.walks==0) and r.why:find('finite',1,true)~=nil
end
return r.ok and r.feet.x==0 and r.prospects==1 and r.surveys==0 and r.work.returned and r.work.step.harvested==1
""")
if valid!="true":
  while policy.pendingLogs()>0:echo policy.takeLog()
doAssert valid=="true",report & ": bounded trip/meaningful prospect/original goal failed: " & valid
echo "PASS resource work trip ",mode,": retained goal/domain/known legs and per-work allowance; controlled world, not physical/main"
policy.shutdown()
