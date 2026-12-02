## Real survival guard, controlled hostile observations/walking.
## A targeted visible archer outside melee range is still a ranged threat.
import std/[os,osproc,strutils],bridge,policy
if paramCount()==0:
  for mode in ["skeleton","witch","creeper","not_targeted","hidden"]:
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
policy.start("");addFolk("Probe",7);policy.tick(w,a)
let setup="""
caseMode='MODE';walks=0;firstDistance=nil
local kind=caseMode=='witch' and 'witch' or caseMode=='creeper' and 'creeper' or 'skeleton'
enemy={id=42,type=kind,x=2.5,y=64,z=0,distance=2.5,target=caseMode~='not_targeted' and 7 or nil,visible=caseMode~='hidden',attackable=true}
view={at=tick,health=20,maxHealth=20,food=20,attackCharge=1,hostiles={enemy}}
inv={{slot=0,item='raw_iron',count=2,custom=false},{slot=1,item='raw_iron',count=2,custom=true}}
memory.set('requests',{{id=38,kind='craft',status='working',actor='owner',recipient='owner',source={text='Make one chest'},outputs={{item='chest',count=1,delivered=0}}}})
survival.poll=function() end
survival.refresh=function() view.at=tick;return view end
survival.weapon=function() return 'iron_sword' end
goTo=function(x,z,_,allowance)
 assert(allowance<=120 and allowance>0)
 walks=walks+1;waitTicks(20)
 me.x=x;me.z=z;me.onGround=true
 enemy.distance=math.sqrt((me.x-enemy.x)^2+(me.z-enemy.z)^2)
 if walks==1 then firstDistance=enemy.distance end
 if me.x<=-12 then enemy.visible=false end
 return true
end
function update() inventory=inv;view.at=tick;survival.view=view;tasks.step() end
task('ranged retreat visibility',function()
 local started=tick;survival.guard()
 memory.set('fixture_result',{walks=walks,firstDistance=firstDistance,visible=enemy.visible,remaining=survival.threat(view)~=nil,elapsed=tick-started})
end)
""".replace("MODE",mode)
let loaded=evalLua("Probe",setup);doAssert not loaded.startsWith("error:"),loaded
for tick in 1..100:w.write(HeaderTick,tick.int64);policy.tick(w,a)
let report=evalLua("Probe","local r=memory.get('fixture_result');return r and 'walks='..r.walks..':first='..r.firstDistance..':visible='..tostring(r.visible)..':elapsed='..r.elapsed or 'no result'")
echo mode,":",report
let valid=evalLua("Probe","""
local r=memory.get('fixture_result');local goal=memory.get('requests')[1]
if not r then return false end
assert(goal.id==38 and goal.kind=='craft' and goal.status=='working' and goal.actor=='owner' and goal.recipient=='owner' and goal.source.text=='Make one chest' and goal.outputs[1].item=='chest' and goal.outputs[1].count==1 and goal.outputs[1].delivered==0 and inv[1].count==2 and inv[2].count==2 and inv[2].custom and survival.active==false and r.firstDistance>6 and r.elapsed<=600)
if caseMode=='skeleton' or caseMode=='witch' then return r.walks==2 and not r.visible and r.elapsed==40 end
return r.walks==1 and r.elapsed==20
""")
if valid!="true":
  while policy.pendingLogs()>0:echo policy.takeLog()
doAssert valid=="true",report & ": visible ranged-target escape contract failed: " & valid
echo "PASS ",mode,": real guard/unchanged deadline, retained original goal/plain+named stock; controlled target/path, not live combat acceptance"
policy.shutdown()
