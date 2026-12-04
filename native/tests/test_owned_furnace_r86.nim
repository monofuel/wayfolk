## Ordinary public dispatcher and real smelting/storage receipt executor over
## controlled containers. Physical navigation is a separate GameTest.
import std/[strutils,os,osproc], bridge, policy, fixture_action
if paramCount()==0:
  for name in ["delivery","partial","request-owned","unknown-inventory","missing-ordinary","blocked-destination","malformed-furnace","storage-balance","stop"]:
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
policy.start(if paramCount()>1:paramStr(2) else:"");addFolk("Probe",7);step()
discard lua("scenario='"&scenario&"';"&"""
tasks.cancel();woodReads=0;woodApproaches=0;smeltCalls=0;stored=0;depositCalls=0
decide=function() return true end;say=function(text) lastSpeech=text end
reply=function() error('no model reply permitted') end
carried={{slot=0,item='iron_ingot',count=3,custom=true},{slot=1,item='iron_ingot',count=11,custom=false}}
inspectInventory=function() if scenario=='unknown-inventory' then return nil,'controlled unavailable inventory' end;return {items=carried} end
survival.poll=function() end;survival.guard=function() end
survival.needsCare=function() return false end;survival.threat=function() return nil end
memory.set('house',{x0=-3,x1=3,z0=-3,z1=3,floorY=63,wood='oak'})
memory.set('storage',{wood={{x=40,y=64,z=0}},metals={{x=2,y=64,z=0}},
 food={{x=4,y=64,z=0}},tools={{x=6,y=64,z=0}},stone={{x=8,y=64,z=0}}})
memory.set('storage_labeled',true);memory.set('storage_label_style','wall')
memory.set('furnace',{x=3,y=64,z=0})
memory.set('metal_batch',{furnace={x=3,y=64,z=0},input='raw_iron',output='iron_ingot',
 remaining=0,inputRemaining=0,fuelRemaining=0,collected=8})
local due=tick+100000
memory.set('requests',{{id=77,kind='craft',status='blocked',blockedAt=tick,retryAt=due,retryClockTick=due,retryClock=wallClock()+5000,actor='other-owner',recipient='00000000-0000-0000-0000-000000000043',outputs={{item='iron_pickaxe',count=1,delivered=0,ingredientReserve={iron_ingot=3}}}}})
approachContainer=function(x,y,z)
 if x==40 then woodApproaches=woodApproaches+1;return false end
 return true
end
inspectBlock=function(x,y,z)
 if x==40 then woodReads=woodReads+1;return nil,'controlled unavailable wood chest' end
 if x==3 then return {block='furnace',containerSlots=3,items={}} end
 if x==2 or x==4 or x==6 or x==8 then return {block='chest',containerSlots=27,items={}} end
 error('unexpected observation')
end
storage.expand=function() return false,'controlled no safe alternate capacity' end
interactBlock=function(kind,x,y,z,args)
 assert(kind=='transfer' and x==2 and args.direction=='deposit' and args.item=='iron_ingot','unexpected action')
 depositCalls=depositCalls+1
 if scenario=='blocked-destination' then return {moved=0} end
 local moved=0
 for _,s in ipairs(carried) do if s.slot==args.fromSlot and s.item==args.item then
  assert(s.custom==false,'protected carried stock selected');local n=math.min(s.count,args.count);s.count=s.count-n;moved=n;break end end
 stored=stored+moved;return {moved=moved}
end
local realSmelt=smeltSuppliedMetals
smeltSuppliedMetals=function(...) smeltCalls=smeltCalls+1;return realSmelt(...) end
local realUpdate=update;update=function() inventory=carried;realUpdate() end
local b=memory.get('metal_batch')
if scenario=='partial' then b.remaining=1
elseif scenario=='request-owned' then b.requestId=777
elseif scenario=='missing-ordinary' then carried[2].count=3
elseif scenario=='malformed-furnace' then b.furnace.x=nil end
memory.set('metal_batch',b)
if scenario=='storage-balance' then
 carried[3]={slot=2,item='cobblestone',count=1,custom=false}
 memory.set('storage_balance',{schema=1,item='cobblestone',count=1,collected=1,stored=0,source={x=8,y=64,z=0},target={x=10,y=64,z=0}})
end
""")
heard(42,"Alice","Please maintain the shared base.","11111111-1111-1111-1111-111111111111");step()
let key=lua("local rows=memory.get('pending_chats');return rows[#rows].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
if scenario=="stop":
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"stay"));step()
else:
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"maintain_base",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
for unused in 0..<220:step()
let observed=lua("local b=memory.get('metal_batch');return 'smeltCalls='..smeltCalls..';stored='..stored..';woodReads='..woodReads..';woodApproaches='..woodApproaches..';collected='..tostring(b and b.collected)..';status='..tostring(memory.get('homestead_status'))")
echo scenario,": ",observed
if scenario=="delivery":
  doAssert lua("stored==8 and carried[2].count==3 and memory.get('metal_batch')==nil and smeltCalls==1 and memory.get('upkeep_metrics').completed==1")=="true",observed
elif scenario in ["unknown-inventory","missing-ordinary","blocked-destination"]:
  doAssert lua("stored==0 and memory.get('metal_batch').collected==8 and smeltCalls==1 and memory.get('homestead_blocked').smelt_metals.delivery~=nil")=="true","output lost or failed delivery retried before cooldown: "&observed
else:
  doAssert lua("stored==0 and smeltCalls==0 and memory.get('metal_batch').collected==8")=="true","partial/foreign/malformed/stopped batch got a completed-output shortcut: "&observed
doAssert lua("carried[1].custom and carried[1].count==3 and memory.get('__transfer')==nil")=="true","named stock/transfer custody changed"
doAssert lua("local r=memory.get('requests')[1];return r.id==77 and r.status=='blocked' and r.recipient=='00000000-0000-0000-0000-000000000043' and r.outputs[1].delivered==0 and r.outputs[1].ingredientReserve.iron_ingot==3 and r.retryAt==r.retryClockTick and r.retryClock>wallClock()")=="true","another request/reserve/deadline changed"
if scenario=="storage-balance":
  doAssert lua("memory.get('storage_balance').collected==1 and memory.get('storage_balance').stored==0 and carried[3].count==1")=="true","owned storage-balance custody changed"
echo "PASS ordinary owned-output admission/executor/conservation/cooldown/isolation: ",scenario,"; controlled observations, no physical/main-world claim."
policy.shutdown()
