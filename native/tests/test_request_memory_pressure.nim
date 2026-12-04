## Real 64-KiB native memory failure in the ordinary private request dispatcher.
## Only planner comparison text is compactable; source/custody/user facts survive.
import std/[json,strutils,os,osproc],bridge,policy,fixture_action
if paramCount()==0:
  for mode in ["current","legacy","covered","uncovered","client"]:
    let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
    let code=p.waitForExit();p.close();doAssert code==0,mode
  quit(0)
const Actor="11111111-1111-1111-1111-111111111111"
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
w.write(folkSlot(0)+FolkPosY,71.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32);w.write(playerSlot(0)+PlayerEntityId,42'i32)
policy.start("");setNames(1,"minecraft:air\nminecraft:chest\nminecraft:diamond_pickaxe\nminecraft:diamond\nminecraft:stick");addFolk("Probe",7);step()
discard lua("pressureMode='" & paramStr(1) & "'")
discard lua("""
decide=function() return true end;survival.poll=function() end;survival.guard=function() end
notifyRequester=function(id,text) notes[#notes+1]={id=id,text=text} end
reply=function() error('no model permitted') end
notes={};runs=0
memory.set('request_sequence',37)
memory.set('requests',{{id=34,kind='mine_ore',status='blocked',item='raw_iron',count=4,blockedAt=1,retryAt=1000000,notice='Other retained notice',actor='other-owner',source={text='Other accepted goal'}}})
memory.set('personal_fact',string.rep('Keep this private fact. ',100))
memory.set('autopilot_routes',{nodes={old={x=0,y=71,z=0},latest={x=8,y=71,z=0}},edges={old={latest=true},latest={old=true}}})
jobs.resumers.request=function(payload)
 runs=runs+1;assert(payload.id==38)
 local requests=memory.get('requests');requests[2].status='working';memory.set('requests',requests)
 if pressureMode=='covered' or pressureMode=='uncovered' or pressureMode=='client' then
  local graph={nodes={},edges={}}
  for x=0,88,8 do
   local k=x..',71,0';graph.nodes[k]={x=x,y=71,z=0,grounded=true};graph.edges[k]={}
   if x>0 then local p=(x-8)..',71,0';graph.edges[k][p]=true;graph.edges[p][k]=true end
  end
  memory.set('autopilot_routes',graph)
  if pressureMode=='uncovered' then graph.edges['80,71,0']['88,71,0']=nil end
  requests=memory.get('requests');requests[2].toolPreparation={item='diamond_pickaxe',reserve={},toolAcquisition={travel=graph}}
  memory.set('requests',requests)
  if pressureMode=='client' then autopilotControl=function() end end
 end
 local resources=pressureMode=='covered' and 'snapshot:0:0000000000000000' or string.rep('Shared logs: 64; ',250)
 memory.set('homestead_plan',{key='homestead_plan:7',choice='wait',resources=resources,cooling=false})
 local blocker={tick=1,reason='Retain this real blocker',state=pressureMode=='covered' and resources or string.rep('Shared logs: 63; ',250)}
 if pressureMode=='legacy' then blocker.choice='wood';memory.set('homestead_blocked',blocker)
 else memory.set('homestead_blocked',{wood=blocker}) end
 local lo,hi=0,65536
 while lo<hi do
  local n=math.floor((lo+hi+1)/2)
  if pcall(memory.set,'pressure_padding',string.rep('p',n)) then lo=n else hi=n-1 end
 end
 memory.set('pressure_padding',string.rep('p',lo))
 padding=lo
 local _,work=jobs.toolPreparation();work=work or {item='diamond_pickaxe'}
 work.reserve={diamond=3,stick=2};work.target=1;work.plainTarget=1
 jobs.toolPreparation(work,true)
 error('native limit was not exercised')
end
""")
heardPrivate("Probe",42,"Alice","Please make one chest.",Actor);step()
let key=lua("local c=memory.get('pending_chats');return c[#c].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"craft_items",payload:fixtureArguments("{\"items\":[{\"item\":\"chest\",\"count\":1}]}")));step()
for _ in 0..<30:step()
let report=lua("local r=memory.get('requests')[2];return r.status..':runs='..runs..':failures='..tostring(r.failures)..':task='..tostring(tasks.current())..':notes='..#notes")
echo report," bytes=",($policy.memorySnapshot("Probe")).len
while policy.pendingLogs()>0:
  let line=policy.takeLog()
  if line.contains("task failed") or line.contains("failed during"):echo line
let valid=lua("""
local other,r=table.unpack(memory.get('requests'));local graph=memory.get('autopilot_routes')
local blockers=memory.get('homestead_blocked');local blocker=blockers.choice and blockers or blockers.wood
local ordinary=pressureMode=='current' or pressureMode=='legacy'
local routeOK=ordinary and r.toolPreparation==nil and graph and graph.nodes.latest.x==8 and graph.edges.old.latest
if not ordinary then
 local owned=r.toolPreparation and r.toolPreparation.toolAcquisition.travel
 routeOK=owned and owned.nodes['88,71,0'].x==88 and owned.edges['88,71,0']['80,71,0'] and next(r.toolPreparation.reserve)==nil
 if pressureMode=='covered' then routeOK=routeOK and graph==nil
 else routeOK=routeOK and graph and graph.edges['80,71,0']['88,71,0'] end
end
return routeOK and runs==1 and r.id==38 and r.status=='blocked' and r.failures==1 and r.retryAt-r.blockedAt==1200 and r.actor=='ACTOR' and r.recipient=='ACTOR' and r.source.text=='Please make one chest.' and r.outputs[1].item=='chest' and r.outputs[1].count==1 and r.outputs[1].delivered==0 and tasks.current()==nil and memory.get('__job')==nil and memory.get('personal_fact')==string.rep('Keep this private fact. ',100) and #memory.get('pressure_padding')==padding and other.id==34 and other.status=='blocked' and other.retryAt==1000000 and other.notice=='Other retained notice' and other.source.text=='Other accepted goal' and #notes==1 and notes[1].id==38 and not notes[1].text:find('64 KiB',1,true) and blocker.tick==1 and blocker.reason=='Retain this real blocker'
""".replace("ACTOR",Actor))
doAssert valid=="true",report & ": actual pressure recovery lost truthful blocked work/custody: " & valid
for _ in 0..<100:step()
doAssert lua("runs==1 and #notes==1")=="true","tight retry or repeated private notice"
let snapshot=policy.exportState();policy.shutdown();policy.importState(snapshot)
while not restoreStep():discard
# Do not execute a new world job after restore; inspect the real persisted state.
let restored=policy.memorySnapshot("Probe")
doAssert restored["requests"][1]["status"].getStr=="blocked"
doAssert restored["requests"][1]["source"]["text"].getStr=="Please make one chest."
if paramStr(1)=="covered":
  doAssert restored{"autopilot_routes"}.isNil
  doAssert restored["requests"][1]["toolPreparation"]["toolAcquisition"]["travel"]["nodes"]["88,71,0"]["x"].getInt==88
elif paramStr(1) in ["current","legacy"]:doAssert restored["autopilot_routes"]["nodes"]["latest"]["x"].getInt==8
else:doAssert restored["autopilot_routes"]["edges"]["80,71,0"]["88,71,0"].getBool
echo "PASS actual native memory-cap failure: one private blocked receipt/cooldown/no tight retry, untouched other request/private fact/padding/latest reached graph; real cold import retained. No cap increase/eviction or physical claim"
policy.shutdown()
