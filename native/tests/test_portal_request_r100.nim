## Ordinary private heard/route/action contract. Controlled decisions, no provider.
import std/[strutils,os], bridge, policy, decide
let scenario=if paramCount()>0: paramStr(1) else: "missing"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("scenario='" & scenario & "'")
discard lua("""
say=function(s) memory.set('portal_test_speech',s) end
survival.poll=function() end
pathQueries=0
minecraftPath=function() pathQueries=pathQueries+1;if scenario=='cover_survey' then return {reached=true} end;error('must preflight supplies before walking') end
inspectInventory=function() return {items={}} end
inspectSurvival=function() return {dimension=scenario=='dimension' and 'minecraft:the_nether' or 'minecraft:overworld'} end
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 if scenario=='unknown' then return nil end
 local out={}
 if y0<=63 and y1>=63 then for x=x0,x1 do for z=z0,z1 do out[#out+1]={x=x,y=63,z=z,block='stone'} end end end
 if scenario=='cover' or scenario=='cover_survey' or scenario=='cover_crop' then
  if y0<=64 and y1>=64 then for x=x0,x1 do for z=z0,z1 do out[#out+1]={x=x,y=64,z=z,block='snow'} end end end
  if scenario=='cover_crop' then out[#out+1]={x=8,y=63,z=8,block='farmland'};out[#out+1]={x=8,y=64,z=8,block='wheat'} end
 end
 if scenario=='occupied' then out[#out+1]={x=8,y=64,z=8,block='chest'} end
 return out
end

local production=update
update=function() inventory=fixtureCarried or {};production() end
decide=function(key,instructions,actions)
 if key:find('intent:',1,true)==1 then memory.set('portal_test_offered',actions.build_portal~=nil) end
 return true
end
if scenario=='remote' or scenario=='remote_unreachable' or scenario=='remote_fallback' then
 fixtureCarried={};prepVisits=0;remotePrepared=false;sourceVisible=false
 sourceItems={{slot=0,item='obsidian',count=16,custom=false,maxDamage=0,damage=0},
   {slot=1,item='dirt',count=11,custom=false,maxDamage=0,damage=0},
   {slot=2,item='flint_and_steel',count=1,custom=false,maxDamage=64,damage=0}}
 memory.set('storage',{stone={{x=30,y=64,z=0}},tools={{x=30,y=64,z=0}}})
 if scenario=='remote_fallback' then memory.set('storage',{stone={{x=30,y=64,z=0},{x=35,y=64,z=0}},tools={{x=30,y=64,z=0},{x=35,y=64,z=0}}}) end
 inspectInventory=function() return {items=fixtureCarried} end
 approachContainer=function(x) prepVisits=prepVisits+1;if scenario=='remote_unreachable' or scenario=='remote_fallback' and x==30 then return false end;sourceVisible=true;return true end
 inspectBlock=function(x)
   if x==30 or x==35 then return sourceVisible and {block='chest',items=sourceItems} or nil,'outside current read range' end
   return {block='air'}
 end
 interactBlock=function(op,x,y,z,args)
   assert(op=='transfer' and args.direction=='withdraw' and args.requirePlain==true and (x==30 or x==35))
   local stack=sourceItems[args.slot+1];assert(stack.item==args.item and stack.custom==false and stack.count>=args.count)
   stack.count=stack.count-args.count
   fixtureCarried[#fixtureCarried+1]={slot=#fixtureCarried,item=stack.item,count=args.count,custom=false,maxDamage=stack.maxDamage,damage=stack.damage}
   inventory=fixtureCarried
   return {moved=args.count}
 end
 portal.build=function() remotePrepared=true;return false,'controlled after material preflight' end
end
memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,
 actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
 source={key='intent:other'},outputs={{item='chest',count=1,delivered=0,ingredientReserve={obsidian=2}}}}})
otherClock=memory.get('requests')[1].retryClock
if scenario=='cover_survey' then memory.set('house',{x0=6,x1=10,z0=6,z1=10,floorY=63,wood='oak'});recallLocation=function() return nil,'unknown' end end
if scenario=='protected' then memory.set('settlement',{schema=1,buildings={human={state='complete',footprint={x0=8,x1=9,z0=8,z1=9}}},roads={}}) end
""")
let requestText=if scenario=="cover_survey": "Please build and light a Nether portal near our shared base." else: "Please build and light a Nether portal at 8, 64, 8."
heardPrivate("Probe",42,"Alice",requestText,"11111111-1111-1111-1111-111111111111");step()
let key=lua("memory.get('pending_chats')[1].key")
deliverDecision(Decision(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
echo "ordinary portal action offered=",lua("tostring(memory.get('portal_test_offered'))")
doAssert lua("tostring(memory.get('portal_test_offered'))")=="true","normal dispatcher has no supported portal construction action"
deliverDecision(Decision(folk:"Probe",key:key,choice:"build_portal",details:"{\"items\":[],\"name\":\"\"}"));step()
if scenario=="cover_survey":
  # Existing radius14 means <=841 candidate windows plus29row/9tile/8path
  # yields. Observe actual receipt completion within that unchanged bound;
  # fixed80ticks ends during the legitimate protected-window enumeration.
  for _ in 0..<1000:
    step()
    if lua("local r=memory.get('requests')[2];return r and r.status=='blocked' or false")=="true":break
else:
  for _ in 0..<80:step()

echo lua("local r=memory.get('requests')[2];return r and (r.kind..'; '..r.status..'; '..tostring(r.error)) or 'no accepted portal receipt'")
discard lua("""
local r=memory.get('requests')[2]
assert(r and r.kind=='portal' and r.target.x==8 and r.target.y==64 and r.target.z==8)
assert(r.status=='blocked' and type(r.error)=='string')
if scenario=='remote_unreachable' then
 assert(not remotePrepared and prepVisits>0 and r.materials.obsidian.fetched==0 and r.error:find('known shared',1,true),'unreachable supplies became missing stock or started work')
 assert(sourceItems[1].count==16 and sourceItems[2].count==11 and sourceItems[3].count==1)
elseif scenario=='remote' or scenario=='remote_fallback' then
 assert(remotePrepared and prepVisits>0 and r.materials.obsidian.fetched==14 and r.materials.dirt.fetched==3 and r.materials.flint_and_steel.fetched==1,'known remote supplies were never observed/fetched')
 assert(sourceItems[1].count==2 and sourceItems[2].count==8 and sourceItems[3].count==0,'shared reserves were consumed')
elseif scenario=='cover' or scenario=='cover_survey' then
 assert(r.portal and #r.portal.cells==14 and r.error:find('obsidian',1,true),'ordinary natural cover was rejected before supply preflight')
 if scenario=='cover_survey' then assert(r.exact==false and r.locationSource=='shared base survey' and pathQueries>0 and pathQueries<=8,'bounded original shared-base survey changed') end
elseif scenario=='missing' then assert(r.error:find('obsidian',1,true) and r.portal and #r.portal.cells==14)
else assert(r.portal==nil,'unsafe or unobserved site was accepted') end
assert((scenario=='cover_survey' or pathQueries==0) and memory.get('__transfer')==nil,'missing supplies caused physical work')
assert(r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and r.source.key)
local other=memory.get('requests')[1]
assert(other.id==34 and other.actor=='22222222-2222-2222-2222-222222222222' and other.retryClock==otherClock and other.outputs[1].ingredientReserve.obsidian==2)
""")
echo "PASS normal private portal preflight/receipt: ",scenario,"; controlled decision, no physical/model/main claim"
