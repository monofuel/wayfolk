## Ordinary upkeep from actual loaded stock observations supplied to the fixture.
## Controlled scene: no actual main-world stock or human acceptance claim.
import std/[json,os,osproc,strutils], bridge, chattools, observations, policy, fixture_action, fixture_observation
if paramCount()==0:
  for name in ["loaded","known","complete","inventory-unknown","empty-cooldown","new-known","fuel-change","activity","recovered-read",
      "surveyed-empty","surveyed-stock","legacy-plan"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    if code!=0:quit(code)
  quit(0)
let scenario=paramStr(1)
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
if scenario=="legacy-plan":
  discard lua("""
  update=function() end
  memory.set('mode','stay')
  memory.set('homestead_plan',{key='homestead_plan:legacy',choice='wait',state=string.rep('R',2400),
    resources=string.rep('R',2400),cooling=true})
  memory.set('requests',{{id=77,kind='craft',status='parked',actor='private-owner',recipient='private-owner',
    outputs={{item='chest',count=2,delivered=1}}}})
  """)
  requestCheckpoint();step()
  doAssert checkpointsReady()
  let before=policy.exportState()
  let padding=65_500-($before["folks"][0]["memory"]).len-22
  doAssert padding>0
  discard lua("memory.set('fixture_padding',string.rep('P'," & $padding & "))")
  let saved=policy.exportState()
  doAssert ($saved["folks"][0]["memory"]).len>65_450
  policy.shutdown();policy.start("");policy.importState(saved)
  while not restoreStep():discard
  discard lua("survival.poll=function() end")
  step()
  discard lua("""
  jobs.register('pressure_checkpoint',function()
    jobs.checkpoint({phase='retaining owned storage custody'});coroutine.yield()
  end)
  jobs.start('pressure_checkpoint',{id=77});tasks.step()
  """)
  doAssert lua("local p=memory.get('homestead_plan');return p.state==nil and p.resources=='snapshot:2400:35bd329d2d40c525' and p.key=='homestead_plan:legacy' and p.choice=='wait' and p.cooling")=="true"
  doAssert lua("return #memory.get('fixture_padding')") == $padding
  doAssert lua("local r=memory.get('requests')[1];return r.id==77 and r.recipient=='private-owner' and r.outputs[1].count==2 and r.outputs[1].delivered==1 and memory.get('__job').payload.id==77")=="true"
  policy.shutdown()
  echo "PASS near-limit legacy plan restore, ordinary owned checkpoint and exact private/padding preservation; no cap increase."
  quit(0)
discard lua("scenario='"&scenario&"';"&"""
tasks.cancel();visits={};reads={};travel=0
decide=function() return true end
say=function() end
agentTurn=function() return true end
agentPending=function() return true end
reply=function() error('no model reply permitted') end
inspectInventory=function() if scenario=='inventory-unknown' then return nil,'fixture unavailable inventory' end;return {items={}} end
survival.poll=function() end;survival.guard=function() end
survival.needsCare=function() return false end;survival.threat=function() return nil end
memory.set('house',{x0=-3,x1=3,z0=-3,z1=3,floorY=63,wood='oak'})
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
setupStorage=function() return true end
fixtureContents={
 ['2,64,0']={{item='oak_log',count=64},{item='oak_planks',count=32}},
 ['4,64,0']={{item='wheat_seeds',count=8}},['6,64,0']={},
 ['8,64,0']={{item='torch',count=32},{item='cobblestone',count=8}},
 ['10,64,0']={{item='coal',count=8}},['12,64,0']={},
 ['40,64,0']={{item='raw_iron',count=8}}}
storage.loadedIngredients=function()
 if scenario=='recovered-read' and not restoredCensus then return nil,'fixture loaded census temporarily unavailable' end
 local observed={}
 for key,rows in pairs(fixtureContents) do
  local x,y,z=key:match('^(-?%d+),(-?%d+),(-?%d+)$')
  local chest={x=tonumber(x),y=tonumber(y),z=tonumber(z),items={}}
  for _,stack in ipairs(rows) do chest.items[stack.item]=stack.count end
  observed[#observed+1]=chest
 end
 return nativeIngredientCensus(observed,me)
end
approachContainer=function(x,y,z)
 local k=x..','..y..','..z;visits[#visits+1]=k
 travel=travel+distanceTo(x,z);me.x,me.y,me.z=x,y,z;return true
end
inspectBlock=function(x,y,z)
 if x==11 and y==64 and z==-10 then return {block='furnace',items={}} end
 if eyeDistance(x+0.5,y+0.5,z+0.5)>23 then unknownReads=(unknownReads or 0)+1;return nil,'outside current observation range' end
 local k=x..','..y..','..z;local rows=assert(fixtureContents[k],'unexpected read '..k)
 reads[k]=(reads[k] or 0)+1
 local items={};for i,s in ipairs(rows) do items[i]={slot=i-1,item=s.item,count=s.count,custom=false} end
 return {block='chest',containerSlots=27,items=items}
end
interactBlock=function() error('planning must not transfer or edit the world') end
smeltCalls=0
smeltSuppliedMetals=function()
 smeltCalls=smeltCalls+1
 if scenario=='activity' then while not resumeSpy do jobs.checkpoint({phase='checking supplied smelting inputs'});coroutine.yield() end end
 if scenario=='fuel-change' then return false,'controlled ordinary fuel obstacle' end
 return true,nil,0,'input_unavailable'
end
if scenario=='complete' or scenario=='recovered-read' then
 fixtureContents['40,64,0']={}
elseif scenario=='known' then fixtureContents['10,64,0'][2]={item='raw_iron',count=8} end
if scenario=='empty-cooldown' or scenario=='new-known' then fixtureContents['40,64,0']={} end
if scenario=='surveyed-empty' or scenario=='surveyed-stock' then
 fixtureContents['10,64,0']={}
 fixtureContents['40,64,0']={{item='coal',count=8}}
 if scenario=='surveyed-stock' then fixtureContents['40,64,0'][2]={item='raw_iron',count=8} end
end
""")
heard(42,"Alice","Please maintain the shared base.","11111111-1111-1111-1111-111111111111");step()
let key=lua("local rows=memory.get('pending_chats');return rows[#rows].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"maintain_base",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
if scenario=="recovered-read":
  for _ in 0..<40:
    step()
    if lua("memory.get('homestead_status')")=="fixture loaded census temporarily unavailable": break
  doAssert lua("memory.get('homestead_status')")=="fixture loaded census temporarily unavailable"
  discard lua("restoredCensus=true")
  for _ in 0..<160:
    step()
    if lua("local p=memory.get('homestead_plan');return p and p.choice=='wait'")=="true": break
  let memory=policy.memorySnapshot("Probe")
  let call=ToolRequest(folk:"Probe",read:readCall("inspect_self","{}"))
  let status=parseJson(finishObservation(beginFixtureObservation(call,memory,newJArray(),newJObject(),ticks),ticks))
  doAssert status["upkeep_status"].getStr=="waiting for crops or useful work",$status
  doAssert lua("local m=memory.get('upkeep_metrics');return m.waits==1 and m.completed==0 and m.blocked==0 and smeltCalls==0 and #visits==0")=="true"
  doAssert lua("local r=memory.get('requests')[1];return r.id==77 and r.recipient=='other-owner' and r.outputs[1].delivered==0 and memory.get('__transfer')==nil")=="true"
  echo "PASS the actual loaded stock recovery cleared the stale blocker without doing or claiming work"
  policy.shutdown()
  quit(0)
for unused in 0..<40:
  if lua("local p=memory.get('homestead_plan');return p and p.resources~=nil")=="true":break
  step()
if lua("memory.get('homestead_plan')==nil")=="true":
  while policy.pendingLogs()>0: echo policy.takeLog()
doAssert lua("local plan=memory.get('homestead_plan');return plan and plan.state==nil")=="true",
  "planner did not produce a compact observation"
doAssert lua("#visits==0 and reads['40,64,0']==nil")=="true","the plan walked to count loaded stock"
if scenario in ["complete","inventory-unknown","empty-cooldown","new-known","surveyed-empty"]:
  doAssert lua("smeltCalls==0 and memory.get('homestead_plan').choice=='wait'")=="true",
    "supply observations incorrectly caused speculative work"
else:
  doAssert lua("smeltCalls==1 and memory.get('homestead_plan').choice=='smelt_metals'")=="true","normal upkeep did not admit the existing supply-check executor"
if scenario=="activity":
  let memory=policy.memorySnapshot("Probe")
  let call=ToolRequest(folk:"Probe",read:readCall("inspect_self","{}"),recipient:"11111111-1111-1111-1111-111111111111")
  let activity=parseJson(finishObservation(beginFixtureObservation(call,memory,newJArray(),newJObject(),ticks),ticks))
  doAssert activity["chore"].getStr=="smelt_metals" and activity["phase"].getStr=="checking supplied smelting inputs",$activity
  doAssert lua("memory.get('metal_batch')==nil")=="true","the activity marked an unstarted furnace as cooking"
  discard lua("resumeSpy=true")
  step()
if scenario=="empty-cooldown":
  discard lua("fixtureContents['2,64,0'][2].count=48")
elif scenario=="new-known":
  discard lua("fixtureContents['10,64,0'][2]={item='raw_iron',count=8}")
elif scenario=="fuel-change":
  discard lua("fixtureContents['10,64,0'][1].count=9")
if scenario in ["empty-cooldown","new-known","fuel-change"]:
  for unused in 0..<220:step()
  let expected=if scenario=="empty-cooldown":0 elif scenario=="new-known":1 else:2
  doAssert lua("smeltCalls")== $expected,"the scheduler missed a relevant input/fuel change or acted on unrelated stock"
if scenario notin ["complete","inventory-unknown"]:
  doAssert lua("(memory.get('upkeep_metrics') or {}).completed==0")=="true","an empty scan was counted as productive smelting"
doAssert lua("local r=memory.get('requests')[1];return r.id==77 and r.status=='parked' and r.recipient=='other-owner' and r.outputs[1].delivered==0 and memory.get('__transfer')==nil")=="true","planning changed other request/custody"
echo scenario,": ",lua("local p=memory.get('homestead_plan');return 'executorCalls='..smeltCalls..';choice='..tostring(p and p.choice)..';blocked='..tostring((memory.get('upkeep_metrics') or {}).blocked)..';completed='..tostring((memory.get('upkeep_metrics') or {}).completed)")
echo "PASS normal public supply-check admission/outcome/cooldown/privacy; controlled executor spy, no physical smelting or main stock claim."
policy.shutdown()
