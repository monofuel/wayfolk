## Ordinary maintain-base dispatch and actual stock/planning helpers.
## Controlled container reads/travel count, not real native walking proof.
import std/[os, strutils], bridge, policy, fixture_action
let scenario = if paramCount()==0: "ordinary" else: paramStr(1)
doAssert scenario in ["ordinary", "furnace-ready", "furnace-missing", "outbound-local"]
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
w.write(HeaderPlayerCount,1'i32)
w.write(playerSlot(0)+PlayerEntityId,42'i32)
w.write(playerSlot(0)+PlayerPosY,64.0)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
discard lua("local scenario='" & scenario & "'\n" & """
tasks.cancel();visits={};reads={};travel=0
local inspections,previousCheckpoint=0,0
redundantStockChecks=0
decide=function() return true end;say=function() end
reply=function() error('no model reply permitted') end
inspectInventory=function() return {items={}} end
storage.loadedIngredients=function() return {} end
survival.poll=function() end;survival.guard=function() end
survival.needsCare=function() return false end;survival.threat=function() return nil end
memory.set('house',{x0=-3,x1=3,z0=-3,z1=3,floorY=63,wood='oak'})
memory.set('storage',{wood={{x=-20,y=64,z=0}},food={{x=20,y=64,z=0}},
 tools={{x=0,y=64,z=20}},stone={{x=0,y=64,z=-20}},metals={{x=10,y=64,z=-10}}})
memory.set('shared_storage',{{x=20,y=64,z=20,label='authorized mixed supplies'}})
memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
memory.set('drop_off',{state='complete'})
memory.set('furnace',{x=11,y=64,z=-10})
memory.set('requests',{{id=77,kind='craft',status='parked',actor='other-owner',recipient='other-owner',outputs={{item='stick',count=2,delivered=0}}}})
tools.upkeepNeeds=function() return {},'healthy controlled tools' end
bestTool=function() return {item='iron_axe',custom=false} end
farmExpansionDue=function() return false end
settlement.get=function() return {buildings={workshop={state='complete'},storage_shed={state='complete'}},roads={}} end
settlement.summary=function() return 'existing controlled buildings' end
settlement.maintenanceDue=function() return nil end
settlement.pendingRoad=function() return nil end;settlement.pendingLighting=function() return nil end
settlement.needsRecessing=function() return false end
storage.inboxState=function() return nil end
local contents={
 ['-20,64,0']={{item='oak_log',count=32},{item='oak_planks',count=16}},
 ['20,64,0']={{item='wheat_seeds',count=4}},['0,64,20']={},
 ['0,64,-20']={{item='torch',count=16},{item='cobblestone',count=4}},
 ['10,64,-10']={{item='coal',count=4}},
 ['20,64,20']={{item='oak_log',count=32},{item='oak_planks',count=16},
   {item='wheat_seeds',count=4},{item='torch',count=16},{item='cobblestone',count=4},{item='coal',count=4}}}
if scenario=='outbound-local' then
 contents={
   ['42,64,0']={{item='oak_log',count=64},{item='oak_planks',count=32}},
   ['2,64,0']={{item='wheat_seeds',count=8}},['4,64,0']={},
   ['6,64,0']={{item='torch',count=32}},['8,64,0']={{item='charcoal',count=8}}}
 memory.set('storage',{wood={{x=42,y=64,z=0}},food={{x=2,y=64,z=0}},
   tools={{x=4,y=64,z=0}},stone={{x=6,y=64,z=0}},metals={{x=8,y=64,z=0}}})
 memory.set('shared_storage',nil)
elseif scenario~='ordinary' then
 table.remove(contents['0,64,-20'],2)
 table.remove(contents['20,64,20'],5)
 contents['60,64,50']={{item='cobblestone',count=8}}
 local registered=memory.get('storage')
 registered.stone[2]={x=60,y=64,z=50}
 memory.set('storage',registered)
 if scenario=='furnace-missing' then memory.set('furnace',nil) end
end
approachContainer=function(x,y,z)
 local k=x..','..y..','..z;visits[#visits+1]=k
 travel=travel+distanceTo(x,z);me.x,me.y,me.z=x,y,z;return true
end
inspectBlock=function(x,y,z)
 if x==11 and y==64 and z==-10 then return {block='furnace',items={}} end
 local k=x..','..y..','..z;local rows=assert(contents[k],'unexpected read '..k)
 inspections=inspections+1
 reads[k]=(reads[k] or 0)+1
 local items={};for i,s in ipairs(rows) do items[i]={slot=i-1,item=s.item,count=s.count,custom=false} end
 return {block='chest',containerSlots=27,items=items}
end
local checkpoint=jobs.checkpoint
jobs.checkpoint=function(progress)
 if progress and progress.phase=='checking storage' then
  if inspections==previousCheckpoint then redundantStockChecks=redundantStockChecks+1 end
  previousCheckpoint=inspections
 end
 return checkpoint(progress)
end
interactBlock=function() error('planning must not transfer or edit the world') end
""")
heard(42,"Alice","Please maintain the shared base.","11111111-1111-1111-1111-111111111111");step()
let key=lua("local rows=memory.get('pending_chats');return rows[#rows].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"maintain_base",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
for unused in 0..<40:
  if lua("local p=memory.get('homestead_plan');return p and p.resources~=nil")=="true":break
  step()
echo lua("local p=memory.get('homestead_plan');return 'visits='..#visits..';travel='..travel..';reads='..tostring(reads['20,64,20'])..';choice='..tostring(p and p.choice)..';facts='..tostring(memory.get('base_facts'))")
while pendingLogs()>0:echo takeLog()
doAssert lua("local p=memory.get('homestead_plan');return p and p.choice=='wait'")=="true","fully supplied normal planning did not settle on wait"
doAssert lua("local seen={};for _,k in ipairs(visits) do if seen[k] then return true end;seen[k]=true end;return false")=="false","one read-only planning pass revisited a previously observed chest"
if scenario=="ordinary":
  doAssert lua("#visits<=3 and travel<150")=="true","planning did not reduce the retained six-trip/235-block control"
elif scenario=="outbound-local":
  let visits = lua("return table.concat(visits,';')")
  doAssert visits=="42,64,0","local supplies caused a second approach after the real wood search: " & visits
  let redundantChecks = lua("return redundantStockChecks")
  doAssert redundantChecks=="0","storage checkpoint repeated without another observation: " & redundantChecks
else:
  let visits = lua("return table.concat(visits,';')")
  doAssert ("60,64,50" in visits)==(scenario=="furnace-missing"),scenario & ": " & visits
doAssert lua("local r=memory.get('requests')[1];return r.id==77 and r.status=='parked' and r.recipient=='other-owner' and r.outputs[1].delivered==0 and memory.get('__transfer')==nil")=="true","planning changed other request/custody"
echo "Candidate planning reuses current-pass observations; synthetic scene, no physical or main-world acceptance."
policy.shutdown()
