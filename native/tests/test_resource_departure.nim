## Resource discovery starts indoors too. Controlled movement/extraction;
## actual doors, source discovery and tool/material custody are qualified separately.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["inside","blocked","outside","retained_failed_access","half_step","fork"]:
    let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=p.waitForExit();p.close();doAssert code==0,mode
  quit(0)
let mode=paramStr(1)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,if mode=="fork":15.5 elif mode=="outside":12.5 else:5.5)
w.write(folkSlot(0)+FolkPosY,if mode=="fork":63.0 else:64.0)
w.write(folkSlot(0)+FolkPosZ,if mode=="fork":5.5 else:4.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(if mode=="fork":getEnv("WAYFOLK_RESOURCE_DEPARTURE_LUA") else:"")
addFolk("Probe",7);policy.tick(w,a)
if mode=="fork":
  doAssert evalLua("Probe", "fixtureSite=Site.new();fixtureSite.bounds={7,59,-3,23,68,13};return true") == "true"
  for x in 7..23:
    doAssert evalLua("Probe", """
local x=FIXTURE_X
for y=59,68 do for z=-3,13 do
  local floor=68-z
  local air=x==15 and z>=5 and z<=8 and y>=floor and y<=floor+2
  fixtureSite:set(x,y,z,air and 'air' or 'stone')
end end
return true
""".replace("FIXTURE_X", $x)) == "true"
  let result=evalLua("Probe","""
local site=fixtureSite
local reach=mining.reachable(site)
assert(reach['15,60,8'],'the descending passage must already be connected')
local current={x=15.5,y=63,z=5.5}
local search={visited={{x=31.68,y=34,z=-5.5},current},blocked={}}
local registry={buildings={},roads={}}
local walking=mining.frontiers(site,reach,search,current,registry,true)
assert(walking[1] and walking[1].y==60,'another branch suppressed this reachable descent')
assert(#mining.frontiers(site,reach,search,current,registry)==0,'excavation frontier rules changed')
search.visited[#search.visited+1]={x=15.5,y=60,z=8.5}
assert(#mining.frontiers(site,reach,search,current,registry,true)==0,'already reached lower passage looped')
return true
""")
  doAssert result=="true",result
  echo "PASS supported resource descent survives an unrelated earlier deeper branch"
  policy.shutdown()
  quit(0)
let code="""
caseMode='MODE';calls={};extracted=0
memory.set('settlement',{schema=1,roads={},buildings={home={state='existing',footprint={x0=2,x1=8,z0=1,z1=7},entrance={x=1,y=64,z=4},plan={doorX=2,doorZ=4,floorY=63}}}})
local origin={x=me.x,y=me.y,z=me.z}
local r={id=35,kind='craft',actor='owner',recipient='owner',materialOrigin=origin}
local o={}
if caseMode~='retained_failed_access' then
 local site={bounds={-7,60,-4,9,69,12}}
 local reach={edge={x=8,y=64,z=9,steps=7}}
 local search={visited={{x=1,y=64,z=4}},blocked={}}
 local registry=settlement.get()
 assert(#mining.frontiers(site,reach,search,{x=1,y=64,z=4},registry)==0,'default mining frontier lost protection')
 assert(#mining.frontiers(site,reach,search,{x=1,y=64,z=4},registry,true)==1,'connected walking frontier was rejected as an excavation site')
 assert(settlement.protectedBy(mining.protection(site,registry),{x0=8,x1=8,z0=9,z1=9}),'travel exception removed excavation protection')
else
 o.metalAcquisition={origin=origin,returnTo=origin,step={item='diamond',count=3,harvested=0},search={visited={origin},blocked={},dig={steps=0,attempted={oldProtectedCell=true},opened={}}}}
end
local surveyed=false
goTo=function(x,z,_,_,_,y)
 calls[#calls+1]={x=x,z=z,y=y}
 if caseMode=='blocked' then return false,'known house exit is blocked' end
 me.x=x;me.z=z;me.y=caseMode=='half_step' and x==3.5 and 63.5 or y or 64;me.onGround=true;return true
end
goalSkills.extract=function(_,step)
 if me.x>=2 and me.x<9 or caseMode=='retained_failed_access' and not surveyed then return false,'no source inside the protected room','source_missing' end
 extracted=extracted+1;step.harvested=3;return true
end
goalSkills.searchHop=function(_,search)
 if caseMode=='retained_failed_access' then
  assert(me.x<2,'survey ran inside before the actual exit')
  assert(goTo(12.5,4.5,.25,240,nil,64));surveyed=true
  search.workHops=1;return true
 end
 return false,'static observed cells do not connect through the door','blocked'
end
goalSkills.prospectLeg=function() return false,'protected room floors cannot be excavated' end
function update() tasks.step() end
task('resource departure',function()
 local ok,why=goalSkills.acquireResource(r,o,'diamond',3,function() end)
 memory.set('departure_result',{ok=ok,why=why,extracted=extracted,calls=calls,work=o.metalAcquisition})
end)
""".replace("MODE",mode)
let setup=evalLua("Probe",code);doAssert not setup.startsWith("error:"),setup
for tick in 1..5:w.write(HeaderTick,tick.int64);policy.tick(w,a)
let state=evalLua("Probe","local r=memory.get('departure_result');return r and tostring(r.ok)..':'..r.extracted..':'..#r.calls..':'..tostring(r.why) or 'no result'")
echo mode,":",state
let valid=evalLua("Probe","""
local r=memory.get('departure_result');if not r then return false end
if caseMode=='blocked' then return not r.ok and #r.calls==1 and r.extracted==0 and r.work.step.harvested==nil and not r.work.returned end
if not (r.ok and r.extracted==1 and r.work.returned and r.work.origin.x==(caseMode=='outside' and 12.5 or 5.5)) then return false end
if caseMode=='retained_failed_access' then return r.work.search.workHops==1 and r.work.search.dig.attempted.oldProtectedCell and r.calls[1].x==3.5 and r.calls[2].x==1.5 end
if caseMode=='half_step' then
 local recorded=false
 for _,p in pairs(r.work.travel.nodes) do if p.x==3.5 then assert(p.y==63.5 and p.grounded,'walk receipt invented the nominal room height');recorded=true end end
 assert(recorded,'actual half-step endpoint was not retained')
end
return caseMode=='outside' and #r.calls==1 or (caseMode=='inside' or caseMode=='half_step') and r.calls[1].x==3.5 and r.calls[2].x==1.5
""")
if valid!="true":
  while policy.pendingLogs()>0:echo policy.takeLog()
doAssert valid=="true",state & ": retained goal/actual exit/original domain failed: " & valid
echo "PASS resource departure ",mode,": recorded indoor waypoints/blocked exit/outdoor no-op; controlled movement, not physical"
policy.shutdown()
