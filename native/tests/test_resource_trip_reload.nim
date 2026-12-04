## Same-job reload may finish a trip, but only fresh work can renew its budget.
## Controlled path/resource observations; real passage qualification is separate.
import std/strutils,bridge,policy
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
w.write(folkSlot(0)+FolkPosX,48.0);w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("""
local function point(x) return {x=x,y=64,z=0,grounded=true} end
local graph={nodes={},edges={}}
local visited={}
for x=0,48,12 do
 local key=tostring(x);graph.nodes[key]=point(x);graph.edges[key]={};visited[#visited+1]=point(x)
 if x>0 then graph.edges[key][tostring(x-12)]=true;graph.edges[tostring(x-12)][key]=true end
end
memory.set('fixture_request',{id=35,kind='craft',actor='owner',recipient='owner',source={text='Make one diamond pickaxe'},materialOrigin=point(0)})
memory.set('fixture_holder',{metalAcquisition={origin=point(0),returnTo=point(0),step={item='diamond',count=1,harvested=0,patterns={'*diamond_ore'}},search={workHops=6,flatHops=6,visited=visited,blocked={}},travel=graph}})
memory.set('fixture_feet',point(48));memory.set('fixture_other',{id=34,retryClock=123456,delivered=0})
""")
const Controls="""
survival.poll=function() end;survival.guard=function() end
goTo=function(x,z,_,_,_,y)
 assert(math.abs(x-me.x)<=12 and math.abs((y or me.y)-me.y)<=3,'query bounds changed')
 me.x=x;me.z=z;me.y=y or me.y;me.onGround=true
 memory.set('fixture_feet',{x=me.x,y=me.y,z=me.z,grounded=true});return true
end
goalSkills.extract=function(_,step)
 if me.x==56 then step.harvested=1;return true end
 return false,'no exposed source','source_missing'
end
goalSkills.prospectLeg=function() return false,'observed bedrock is not a safe descent' end
goalSkills.searchHop=function(r,s,_,save,move)
 if s.workHops>=6 then return false,'segment','segment' end
 assert(me.x==48 and move(56,0,.25,240,nil,64),'resume did not reach its retained actual survey centre')
 s.workHops=s.workHops+1;s.visited[#s.visited+1]={x=me.x,y=me.y,z=me.z};save();return true
end
jobs.register('resource_trip_fixture',function()
 local r,h=memory.get('fixture_request'),memory.get('fixture_holder')
 local phase=memory.get('fixture_phase')
 local function save() memory.set('fixture_request',r);memory.set('fixture_holder',h) end
 local ok,why=goalSkills.acquireResource(r,h,nil,nil,save)
 local work=h.metalAcquisition
 assert(r.id==35 and r.kind=='craft' and r.actor=='owner' and r.recipient=='owner' and r.source.text=='Make one diamond pickaxe')
 assert(work.origin.x==0 and work.step.count==1 and memory.get('fixture_other').retryClock==123456 and memory.get('fixture_other').delivered==0)
 if not phase then
  assert(not ok and me.x==0 and work.trip.returned and work.search.workHops==6 and #work.search.visited==5,'initial trip did not return without renewing its allowance')
  memory.set('fixture_phase','returned')
  while true do jobs.checkpoint({phase='bounded resource trip at base'});coroutine.yield() end
 elseif phase=='returned' then
  assert(not ok and me.x==0 and work.trip.returned and work.search.workHops==6 and #work.search.visited==5,'same job/reload renewed the work allowance')
  -- Like requestJob, a persisted blocked domain result completes this
  -- execution normally; it is not an executor failure checkpoint.
  memory.set('fixture_phase','restored');return true
 else
  assert(phase=='restored' and ok and me.x==0 and work.returned and work.trip==nil and work.search.workHops==1 and #work.search.visited==6 and work.search.visited[6].x==56 and work.step.harvested==1,'new job did not re-enter and extend the retained same search')
  memory.set('fixture_phase','done');return true
 end
end)
function update()
 local p=memory.get('fixture_feet');me.x=p.x;me.y=p.y;me.z=p.z;me.onGround=true
 tasks.step()
end
"""
discard lua(Controls)
discard lua("jobs.start('resource_trip_fixture',{id=35})")
for _ in 0..<8:step()
doAssert lua("memory.get('fixture_phase')=='returned'")=="true"
requestCheckpoint()
for _ in 0..<8:
  step()
  if checkpointsReady():break
doAssert checkpointsReady()
let frozen=exportState()
policy.shutdown();importState(frozen)
var restored=false
for _ in 0..<1000:
  if restoreStep():restored=true;break
doAssert restored
discard lua(Controls)
discard lua("jobs.start('resource_trip_fixture',{id=35})")
for _ in 0..<8:step()
echo lua("local j=memory.get('__job');local w=memory.get('fixture_holder').metalAcquisition;return 'after cold phase='..tostring(memory.get('fixture_phase'))..':job='..tostring(j and j.id)..':trip='..tostring(w.trip and w.trip.job)..':hops='..w.search.workHops")
while policy.pendingLogs()>0:echo policy.takeLog()
doAssert lua("memory.get('fixture_phase')=='restored' and memory.get('__job')==nil")=="true"
discard lua("jobs.start('resource_trip_fixture',{id=35})")
for _ in 0..<12:step()
doAssert lua("memory.get('fixture_phase')=='done' and memory.get('__job')==nil")=="true"
echo "PASS same accepted resource trip: actual known return, cold same-job no-renewal, fresh job reentry/new frontier, original anchor/history/other receipt retained; controlled world"
policy.shutdown()
