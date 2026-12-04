## Actual heard/decision/private request dispatcher with controlled observations.
## These are sequencing/custody controls, not physical animal acquisition.
import std/[os,strutils],bridge,policy,fixture_action
let scenario=if paramCount()>0:paramStr(1) else:"sheep"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc controlSetup() =
  ## Provide the fixture’s carried foods and animal observations before running its case.
  discard lua("scenario='" & scenario & "'")
  discard lua("""
decide=function() return true end;say=function(s) memory.set('test_speech',s) end;survival.poll=function() end
local production=update
update=function() inventory={{slot=0,item='wheat',count=2},{slot=1,item='wheat_seeds',count=2}};production() end
pasture.plan=function(r)
 if not r.pasture then
  r.pasture={x=0,y=64,z=0,cells={},enclosed=true,animals={},feed={wheat=8,wheat_seeds=8},search={cow={next=9,observed={{x=-8,y=64,z=0}}}}}
  if scenario=='chicken' then r.pasture.search.sheep={next=9,observed={{x=8,y=64,z=0}}} end
  if scenario=='owned_cow' then r.pasture.target='observed-cow' end
  r.buildingId='pasture_'..r.id;pasture.save(r)
 end
 return true
end
pasture.prepare=function() return true end;pasture.exit=function() return true end
pasture.verify=function() return true end;pasture.storeFeed=function() return true end
observations=0;approachCalls=0;pathQueries=0;foodSelections=0
pasture.observe=function()
 observations=observations+1
 if scenario=='unavailable' then return nil,'fixture livestock observation unavailable' end
 local animals={}
 if scenario=='population' then
  for i=1,7 do animals[i]={uuid='inside-'..i,type='sheep',x=0,y=64,z=0,distance=1,visible=true} end
 elseif scenario~='empty' then
  animals[1]={uuid='free-later-species',type=scenario=='chicken' and 'chicken' or 'sheep',x=8,y=64,z=0,distance=8,visible=true,named=false,leashed=false,passenger=false,baby=false,inLove=false}
  if scenario=='protected' then animals[2]={uuid='protected-cow',type='cow',x=0,y=64,z=0,distance=1,visible=true,named=true,leashed=false,passenger=false,baby=false,inLove=false} end
  if scenario=='unreachable_cow' or scenario=='owned_cow' then
   animals[2]={uuid='observed-cow',type='cow',x=12,y=64,z=0,distance=12,visible=true}
   animals[3]={uuid='free-chicken',type='chicken',x=-8,y=64,z=0,distance=8,visible=true}
  end
 end
 return {animals=animals}
end
goTo=function() approachCalls=approachCalls+1;return scenario=='protected' end
minecraftPath=function() pathQueries=pathQueries+1;return nil,'controlled unreachable search waypoint' end
inspectInventory=function() return {items={{slot=0,item='wheat',count=2,custom=false},{slot=1,item='wheat_seeds',count=2,custom=false}}} end
selectSlot=function() foodSelections=foodSelections+1 end
function pastureReceipt()
 for _,r in ipairs(memory.get('requests') or {}) do if r.kind=='pasture' then return r end end
end
""")
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step();controlSetup()
discard lua("""
memory.set('requests',{{id=34,kind='craft',status='blocked',retryAt=99999999,retryClock=wallClock()+99999,
 actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
 source={key='intent:other'},outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=8}}}}})
otherClock=memory.get('requests')[1].retryClock
""")
heardPrivate("Probe",42,"Alice","Please build a pasture at 0, 64, 0.","11111111-1111-1111-1111-111111111111");step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_pasture",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
for _ in 0..<100:step()
echo "actual dispatcher ",scenario,": ",lua("local r=pastureReceipt();return r.status..'; '..tostring(r.error)..'; approaches='..approachCalls..'; paths='..pathQueries")
discard lua("""
local r=pastureReceipt();assert(r and r.status=='blocked' and not r.pasture.complete)
assert(r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor)
assert(r.target.x==0 and r.target.y==64 and r.target.z==0)
assert(r.pasture.search.cow.next==9 and #r.pasture.search.cow.observed==1,'exhausted cow search was reset')
assert(r.pasture.feed.wheat==8 and r.pasture.feed.wheat_seeds==8 and memory.get('__transfer')==nil and memory.get('pasture_luring')==nil)
local other=memory.get('requests')[1]
assert(other.id==34 and other.actor=='22222222-2222-2222-2222-222222222222' and other.recipient==other.actor and other.source.key=='intent:other' and other.retryClock==otherClock and other.outputs[1].ingredientReserve.oak_planks==8 and other.outputs[1].delivered==0)
assert(foodSelections==0,'unreachable/protected animals selected bait')
if scenario=='sheep' or scenario=='chicken' then
 assert(approachCalls==1,'later visible '..scenario..' was never attempted after exhausted cow search')
 assert(r.error:find('observed '..scenario,1,true),'lost actual later-species approach reason')
elseif scenario=='empty' then
 assert(pathQueries==16 and approachCalls==0 and r.pasture.search.sheep.next==9 and r.pasture.search.chicken.next==9,'later bounded searches did not finish independently')
elseif scenario=='protected' then
 assert(approachCalls==1 and r.error:find('protected animal',1,true),'protected group did not remain a hard refusal')
elseif scenario=='population' then
 assert(approachCalls==0 and pathQueries==0 and r.error:find('modest population',1,true),'modest population limit changed')
elseif scenario=='unreachable_cow' then
 assert(approachCalls==3 and pathQueries==0 and not r.pasture.target and r.error:find('observed cow has no safe walking approach',1,true),'a refused initial approach prevented independent species work')
elseif scenario=='owned_cow' then
 assert(approachCalls==1 and pathQueries==0 and r.pasture.target=='observed-cow' and r.error:find('observed cow has no safe walking approach',1,true),'an already-owned animal approach was abandoned or another lure started')
else
 assert(approachCalls==0 and pathQueries==0 and not r.pasture.search.sheep and r.error:find('unavailable',1,true),'unavailable observation became fabricated absence')
end
""")
let clock=lua("pastureReceipt().retryClock")
let state=policy.exportState();policy.shutdown();policy.start("");policy.importState(state)
while not restoreStep():discard
controlSetup()
for _ in 0..<3:step()
doAssert lua("pastureReceipt().retryClock")==clock,"ordinary restore changed canonical retry deadline"
doAssert lua("approachCalls==0 and pathQueries==0 and pastureReceipt().pasture.search.cow.next==9")=="true","cold restore replayed blocked search"
heardPrivate("Probe",42,"Alice","Stay here.","11111111-1111-1111-1111-111111111111");step()
let stopKey=lua("local c=memory.get('pending_chats');return c[#c].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey,choice:"stay"));step()
for _ in 0..<5:step()
doAssert lua("memory.get('mode')=='stay' and approachCalls==0 and foodSelections==0 and pastureReceipt().pasture.search.cow.next==9 and memory.get('pasture_luring')==nil")=="true"
policy.shutdown()
echo "PASS species sequencing/private/custody/search/cold-backoff/ownerStay: ",scenario
