## Controlled ordinary dispatcher, retained blockers, stop and material custody.
import std/strutils, bridge, policy, fixture_action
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
proc hear(text:string):string =
  ## Deliver an addressed player message and return the resulting pending conversation key.
  heardPrivate("Probe",42,"Alice",text,"11111111-1111-1111-1111-111111111111")
  step()
  result=lua("local c=memory.get('pending_chats');return c[#c].key")
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("decide=function() return true end;say=function(s) memory.set('test_speech',s) end;survival.poll=function() end;pasture.plan=function() return false,'no level grassy site clear of crops' end")
let key=hear("Please build a pasture for cows, sheep and chickens at 8, 64, 10.")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_pasture",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
for _ in 0..<12: step()
doAssert lua("local r=memory.get('requests')[1];return r.kind=='pasture' and r.status=='blocked' and r.error=='no level grassy site clear of crops' and r.recipient=='11111111-1111-1111-1111-111111111111' and r.actor=='11111111-1111-1111-1111-111111111111' and r.source.key=='"&key&"'")=="true"
doAssert lua("memory.get('test_speech'):find('unfinished',1,true)~=nil and not memory.get('test_speech'):find('has cows',1,true)")=="true"
discard lua("memory.set('other_receipt',{id=34,item='raw_iron',count=4,status='blocked',retryClock=999999});local r=memory.get('requests')[1];r.materials={wheat_seeds={baseline=8,needed=10,used=8},chest={baseline=0,needed=1,used=0}};memory.set('requests',{r});memory.set('pasture_luring',{id=r.id,park=3,food='wheat'});tasks.cancel();assert(memory.get('pasture_luring')==nil)")
doAssert lua("storage.requestedOutstanding('wheat_seeds')==8 and storage.requestedOutstanding('wheat_seeds',false,memory.get('requests')[1].id)==0")=="true"
let snapshot=policy.exportState();policy.shutdown();policy.start("");policy.importState(snapshot)
while not restoreStep():discard
discard lua("decide=function() return true end;say=function(s) memory.set('test_speech',s) end;survival.poll=function() end")
step()
doAssert lua("local r=memory.get('requests')[1];return r.status=='blocked' and r.error=='no level grassy site clear of crops' and r.materials.wheat_seeds.used==8 and r.actor=='11111111-1111-1111-1111-111111111111' and memory.get('other_receipt').retryClock==999999 and memory.get('__transfer')==nil")=="true"
discard lua("local r=memory.get('requests')[1];r.pasture={feed={wheat=0},cells={{x=1,y=64,z=1,item='chest'}}};r.materials.chest={baseline=0,needed=1,used=0};memory.set('requests',{r});memory.set('__job',{pending={kind='pasture placement',id=r.id,index=1,before=1}});local n=0;tools.observe=function() return true end;crafting.plainCount=function() return n end;inspectBlock=function() return {block='chest'} end;local ok=pasture.resolvePlacement({id=r.id,index=1,before=1});assert(ok);assert(memory.get('requests')[1].pasture.cells[1].placed and memory.get('requests')[1].materials.chest.used==1);assert(pasture.resolvePlacement({id=r.id,index=1,before=1}));assert(memory.get('requests')[1].materials.chest.used==1);r=memory.get('requests')[1];r.pasture.cells[1].placed=nil;memory.set('requests',{r});n=1;local ok,why=pasture.resolvePlacement({id=r.id,index=1,before=1});assert(not ok and why:find('changed',1,true))")
discard lua("""
local cells,states={},{}
for i=1,6 do cells[i]={x=i,y=64,z=1,item='oak_fence_gate'};states[i]={block='oak_fence_gate',open=false} end
local r={pasture={cells=cells,inner=2,outer=5,innerGroup={1,2,3},outerGroup={4,5,6}}}
inspectBlock=function(x) return states[x] end
lookingAt=function() return true end
local writes=0
interactBlock=function(_,x,y,z,d) writes=writes+1;states[x].open=d.open;return states[x] end
local function run(index,open)
 local c=coroutine.create(function() return pasture.gate(r,index,open) end)
 local ok,result,why
 repeat ok,result,why=coroutine.resume(c);assert(ok,result) until coroutine.status(c)=='dead'
 return result,why
end
states[4].open=true;assert(not run(2,true) and writes==0,'opened one barrier with an open peer cell')
states[4].open=false;assert(run(2,true) and writes==3)
assert(states[1].open and states[2].open and states[3].open and not states[4].open and not states[5].open and not states[6].open)
assert(not run(5,true) and writes==3,'opened the other barrier before every peer closed')
assert(run(2,false) and writes==6);assert(run(2,false) and writes==6,'idempotent closure clicked again')
states[5].block='spruce_fence_gate';local ok,why=run(5,true);assert(not ok and why:find('changed',1,true))
assert(not states[1].open and not states[2].open and not states[3].open,'changed gate opened opposite barrier')
""")
policy.shutdown()
echo "PASS pasture ordinary private acceptance/actual blocked status/restore/other receipt/stop bait/own material floor/exact placement confirmation and ambiguity refusal; no physical procurement claim."
