## Actual Lua reservation defaults and ordinary-dispatch protected-animal refusal.
import std/[os,strutils], bridge, policy, fixture_action
let scenario=if paramCount()>0:paramStr(1) else:"idless"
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
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
if scenario=="idless":
  discard lua("tasks.cancel();memory.set('requests',{{kind='craft',status='working',outputs={{item='chest',count=2,delivered=0}}}})")
  let actual=lua("storage.requestedOutstanding('chest')")
  echo "legacy ID-less default reservation actual=",actual," expected=2"
  doAssert actual=="2","optional except-id changed default reservation behavior"
  doAssert lua("storage.requestedOutstanding('chest',false,1)")=="2"
  discard lua("""
memory.set('requests',{{id=1,kind='pasture',status='working',materials={},materialCraft={ingredientReserve={oak_planks=2}}},
 {id=2,kind='craft',status='blocked',outputs={{item='chest',count=1,delivered=0,ingredientReserve={oak_planks=4}}}}})
assert(storage.requestedOutstanding('oak_planks',true,1)==4)
assert(storage.requestedOutstanding('oak_planks',true)==6)
memory.set('storage',nil);memory.set('shared_storage',{{x=0,y=64,z=0,label='shared test supply'}})
inspectBlock=function() return {items={{slot=0,item='oak_planks',count=2,custom=true},{slot=1,item='oak_planks',count=3,custom=false},{slot=2,item='oak_planks',count=1}}} end
local plain,unknown=storage.census(true);assert(plain.oak_planks.count==3 and #unknown>0,'unknown/named ingredients counted as ordinary')
local legacy,unavailable=storage.census();assert(legacy.oak_planks.count==6 and #unavailable==0,'default census behavior changed')
""")
else:
  discard lua("""
decide=function() return true end;say=function(s) memory.set('test_speech',s) end;survival.poll=function() end
local production=update
update=function() inventory={{slot=0,item='wheat',count=2}};production() end
pasture.plan=function(r) r.pasture={x=0,y=64,z=0,cells={},enclosed=true,animals={},feed={}};r.buildingId='pasture_'..r.id;pasture.save(r);return true end
pasture.prepare=function() return true end;pasture.exit=function() return true end;pasture.verify=function() return true end;pasture.storeFeed=function() return true end
pasture.observe=function() return {animals={
 {uuid='free-cow',type='cow',x=8,y=64,z=0,distance=8,visible=true,named=false,leashed=false,passenger=false,baby=false,inLove=false},
 {uuid='named-sheep',type='sheep',x=0,y=64,z=0,distance=1,visible=true,named=true,leashed=false,passenger=false,baby=false,inLove=false}}} end
goTo=function() return true end
inspectInventory=function() return {items={{slot=0,item='wheat',count=2,custom=false,maxDamage=0}}} end
foodSelections=0;selectSlot=function(slot) if slot==0 then foodSelections=foodSelections+1 end end
minecraftPath=function() return nil,'bounded control stops after bait selection' end
""")
  heardPrivate("Probe",42,"Alice","Please build a pasture at 0, 64, 0.","11111111-1111-1111-1111-111111111111");step()
  let key=lua("memory.get('pending_chats')[1].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_pasture",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
  for _ in 0..<20:step()
  let actual=lua("local r=memory.get('requests')[1];return tostring(foodSelections)..':'..r.status..':'..tostring(r.error)")
  echo "named-inside ordinary pasture dispatcher: ",actual
  doAssert lua("foodSelections==0 and memory.get('requests')[1].status=='blocked' and memory.get('requests')[1].error:find('protected animal',1,true)~=nil")=="true",actual
  doAssert lua("memory.get('requests')[1].recipient=='11111111-1111-1111-1111-111111111111' and memory.get('pasture_luring')==nil")=="true"
policy.shutdown()
echo "PASS pasture protection control: ",scenario,"; synthetic only, no world/procurement claim."
