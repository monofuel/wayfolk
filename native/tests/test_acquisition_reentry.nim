## Known acquisition legs are resumed before extracting after displacement.
## Movement/ore are controlled here; Minecraft qualification is separate.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["displaced","blocked","at_source"]:
    let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=p.waitForExit();p.close();doAssert code==0,mode
  quit(0)
let mode=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
if mode=="at_source":w.write(folkSlot(0)+FolkPosX,24.0)
policy.start("");addFolk("Probe",7);policy.tick(w,a)
let setup="""
caseMode='MODE';calls={};extractions=0
local function point(x) return {x=x,y=64,z=0,grounded=true} end
local record={origin=point(0),returnTo=point(0),step={item='diamond',count=3,harvested=1,mineOrigin=point(24)},search={workHops=6,visited={point(0),point(12),point(24)}},travel={nodes={a=point(0),b=point(12),c=point(24)},edges={a={b=true},b={a=true,c=true},c={b=true}}}}
local r={id=35,kind='craft',actor='owner',recipient='owner',materialOrigin=point(0)}
local holder={metalAcquisition=record}
local function save() memory.set('acquisition_fixture',record) end
save()
goTo=function(x,z,_,_,_,y)
 assert(math.abs(x-me.x)<=12 and y==64,'re-entry bypassed existing native leg bounds')
 calls[#calls+1]=x
 if caseMode=='blocked' then return false,'known leg changed' end
 me.x=x;me.z=z;me.y=y;me.onGround=true;return true
end
goalSkills.extract=function(_,step)
 memory.set('extract_started_at',{x=me.x,y=me.y,z=me.z})
 assert(me.x==24 and me.y==64 and me.onGround,'extraction restarted from displaced feet instead of the reached source')
 extractions=extractions+1;step.harvested=3;return true
end
function update() tasks.step() end
local done=false
task('known acquisition reentry',function()
 local ok,why=goalSkills.acquireResource(r,holder,nil,nil,save)
 memory.set('reentry_result',{ok=ok,why=why,returned=record.returned,calls=calls,extractions=extractions,harvested=record.step.harvested,workHops=record.search.workHops,origin=record.origin})
 done=true
end)
""".replace("MODE",mode)
let loaded=evalLua("Probe",setup);doAssert not loaded.startsWith("error:"),loaded
for tick in 1..5:w.write(HeaderTick,tick.int64);policy.tick(w,a)
let outcome=evalLua("Probe","local r=memory.get('reentry_result');return r and tostring(r.ok)..':'..#r.calls..':'..r.extractions or 'no result'")
echo mode,":",outcome
let valid=evalLua("Probe","""
local r=memory.get('reentry_result');if not r then return false end
assert(r.workHops==6 and r.origin.x==0 and r.origin.y==64)
if caseMode=='blocked' then return r.ok==false and r.why=='known leg changed' and #r.calls==1 and r.extractions==0 and r.harvested==1 and not r.returned end
if caseMode=='displaced' then
 local reachedParent=false
 for _,x in ipairs(r.calls) do
  if x==12 then reachedParent=true end
  if x==24 then assert(reachedParent,'deep source bypassed its recorded parent leg') end
 end
end
return r.ok and r.returned and r.extractions==1 and r.harvested==3
""")
if valid!="true":
  echo evalLua("Probe","local p=memory.get('extract_started_at');return p and 'extraction at '..p.x..','..p.y..','..p.z or 'extract not reached'")
  while policy.pendingLogs()>0:echo policy.takeLog()
doAssert valid=="true","known source re-entry/return/custody failed: " & valid
echo "PASS known acquisition reentry ",mode,": actual saved legs, original domain/work count retained; controlled path/ore, not physical"
policy.shutdown()
