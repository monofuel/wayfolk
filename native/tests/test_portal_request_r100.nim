## Ordinary private heard/route/action contract. Controlled decisions, no provider.
import std/[strutils,os], bridge, policy, fixture_action
let scenario=if paramCount()>0: paramStr(1) else: "missing"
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
discard lua("scenario='" & scenario & "'")
discard lua("""
say=function(s) memory.set('portal_test_speech',s) end
log=function(s) memory.set('portal_test_log',((memory.get('portal_test_log') or '')..'\n'..tostring(s)):sub(-1200)) end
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
agentPending=function() return true end
agentTurn=function(key,_,_,actions)
 if key:find('agent:',1,true)==1 then
  local portalAction=scenario=='tool_notice_visit' and 'visit_nether' or 'build_portal'
  memory.set('portal_test_offered',actions[portalAction]~=nil)
 end
 return true
end
local restock=scenario:match('^restock')~=nil
storage.loadedIngredients=function() return {} end
if scenario:match('^tool_notice') then
 mining.prepareTool=function(harvest,mayCraft)
  assert(mayCraft and harvest[1]=='diamond_pickaxe' and harvest[2]=='netherite_pickaxe')
  if scenario=='tool_notice_unknown' then return false,'ordinary tool ingredient metadata is unavailable' end
  jobs.toolPreparation({item='diamond_pickaxe',reserve={diamond=3,stick=2},
   toolAcquisition={step={item='diamond',harvested=0},trip={exhausted=true,returned=true}}},true)
  return false,'the finite resource search is exhausted; its reached progress is retained at the starting point'
 end
end
if scenario=='remote' or scenario=='remote_unreachable' or scenario=='remote_fallback' or restock then
 fixtureCarried={};prepVisits=0;remotePrepared=false;sourceVisible=false
 sourceItems={{slot=0,item='obsidian',count=16,custom=false,maxDamage=0,damage=0},
   {slot=1,item='dirt',count=11,custom=false,maxDamage=0,damage=0},
   {slot=2,item='flint_and_steel',count=1,custom=false,maxDamage=64,damage=0}}
 storage.loadedIngredients=function()
   local counts={}
   for _,stack in ipairs(sourceItems) do counts[stack.item]=(counts[stack.item] or 0)+stack.count end
   local loaded={{x=30,y=64,z=0,items=counts}}
   if scenario=='remote_fallback' then loaded[2]={x=35,y=64,z=0,items=counts} end
   return nativeIngredientCensus(loaded,me)
 end
 inspectInventory=function() return {items=fixtureCarried} end
 approachContainer=function(x) prepVisits=prepVisits+1;if scenario=='remote_unreachable' or scenario=='restock_unknown' or scenario=='remote_fallback' and x==30 then return false end;sourceVisible=true;return true end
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
 if restock then
  if scenario=='restock_short' then sourceItems[1].count=6 end
  restockReturns=0
  local prepare=portal.prepare
  portal.prepare=function(r)
   if not r.portalMining then
    r.portalMining={
     trip={exhausted=true,returned=scenario~='restock_return'},
     returnTo={x=0,y=64,z=0},
     search={workHops=6,visited={{x=0,y=64,z=0}},
       dig=scenario=='restock_dig' and {pending={marker='unsettled access cut'}} or nil},
     step={item='obsidian',count=8,harvested=0,breaks=0,
       cut=scenario=='restock_cut' and {marker='unsettled pickup'} or nil}}
    portal.save(r)
   end
   return prepare(r)
  end
  goalSkills.portalObsidian=function(_,count)
   assert(count==0,'a returned exhausted search must not be renewed')
   restockReturns=restockReturns+1
   return false,'the earlier owned obsidian work still needs recovery'
  end
 end
end
if scenario=='mine' or scenario=='mine_tool' or scenario=='mine_resume' then
 fixtureCarried={{slot=0,item='obsidian',count=2,custom=false,damage=0,maxDamage=0},
  {slot=1,item='obsidian',count=3,custom=true,damage=0,maxDamage=0},
  {slot=2,item='dirt',count=11,custom=false,damage=0,maxDamage=0},
  {slot=3,item='flint_and_steel',count=1,custom=false,damage=0,maxDamage=64},
  {slot=4,item='diamond_pickaxe',count=1,custom=false,damage=0,maxDamage=1561}}
 inspectInventory=function() return {items=fixtureCarried} end
 if scenario=='mine_tool' then
  fixtureCarried[5]=nil
  mining.prepareTool=function(harvest,mayCraft)
   assert(mayCraft,'accepted portal work may prepare its genuinely required tool')
   local correct,upkeep=false,false
   for _,item in ipairs(harvest) do correct=correct or item=='diamond_pickaxe';upkeep=upkeep or item=='wooden_pickaxe' or item=='stone_pickaxe' end
   return correct and not upkeep,'only the observed required tier is available'
  end
 end
 if scenario=='mine_resume' then
  local normalPrepare=portal.prepare
  portal.prepare=function(r)
   if not r.portalMining then
    fixtureCarried[1].count=6
    r.materials.obsidian={needed=14,used=0,fetched=0,baseline=2,mined=4}
    r.portalMining={returned=false,step={item='obsidian',count=8,harvested=4,breaks=4,cut={marker='pending pickup'}}}
    portal.save(r)
   end
   return normalPrepare(r)
  end
  storage.sources=function() return resumeDone and {} or {{x=2,y=64,z=0}} end
  inspectBlock=function() return {block='chest',items={{slot=0,item='obsidian',count=14,custom=false}}} end
  interactBlock=function() error('must finish the owned pickup before fetching different supplies') end
 end
 miningCalls,prepared=0,false
 goalSkills.acquireResource=function(request,holder,item,count,persist,key)
  assert(request.id==memory.get('requests')[2].id and request.kind=='portal' and holder==request and item=='obsidian' and key=='portalMining')
  assert(request.target.x==8 and request.target.y==64 and request.target.z==8)
  miningCalls=miningCalls+1;local amount=math.min(8,count)
  if scenario=='mine_resume' and miningCalls==1 then
   assert(count==0 and request.portalMining.step.cut.marker=='pending pickup')
   amount=4;resumeDone=true
  else assert((miningCalls==1 and amount==8) or (miningCalls==2 and amount==6),'exact missing portal quantity changed') end
  fixtureCarried[1].count=fixtureCarried[1].count+amount
  local previous=request.portalMining and request.portalMining.step.harvested or 0
  request.portalMining={returned=true,step={item=item,count=previous+amount,harvested=previous+amount,breaks=previous+amount}}
  persist(request);return true
 end
 portal.build=function(r)
  assert(fixtureCarried[1].count==16 and fixtureCarried[2].count==3 and r.materials.obsidian.mined==14 and r.materials.obsidian.fetched==0)
  prepared=true;return false,'controlled after material preflight'
 end
end
memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,
 actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
 source={key='intent:other'},outputs={{item='chest',count=1,delivered=0,ingredientReserve={obsidian=2}}}}})
otherClock=memory.get('requests')[1].retryClock
if scenario=='cover_survey' then memory.set('house',{x0=6,x1=10,z0=6,z1=10,floorY=63,wood='oak'});recallLocation=function() return nil,'unknown' end end
if scenario=='protected' then memory.set('settlement',{schema=1,buildings={human={state='complete',footprint={x0=8,x1=9,z0=8,z1=9}}},roads={}}) end
""")
let requestText=
  if scenario=="cover_survey": "Please build and light a Nether portal near our shared base."
  elif scenario=="tool_notice_visit": "Please visit the Nether and return, using our base at 8, 64, 8."
  else: "Please build and light a Nether portal at 8, 64, 8."
heardPrivate("Probe",42,"Alice",requestText,"11111111-1111-1111-1111-111111111111");step()
let key=lua("memory.get('pending_chats')[1].key")
echo "ordinary portal action offered=",lua("tostring(memory.get('portal_test_offered'))")
doAssert lua("tostring(memory.get('portal_test_offered'))")=="true","normal dispatcher has no supported portal construction action"
let action=if scenario=="tool_notice_visit": "visit_nether" else: "build_portal"
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:action,payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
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
if scenario.startsWith("mine"):echo lua("memory.get('portal_test_log')")
if scenario.startsWith("tool_notice"):
  echo "portal notice: ",lua("memory.get('requests')[2].notice")
discard lua("""
local r=memory.get('requests')[2]
assert(r and r.kind=='portal' and r.target.x==8 and r.target.y==64 and r.target.z==8)
assert(r.status=='blocked' and type(r.error)=='string')
if scenario=='remote_unreachable' then
 assert(not remotePrepared and prepVisits>0 and r.materials.obsidian.fetched==0
   and r.error:find('cannot reach a chest containing obsidian',1,true),'unreachable supplies became missing stock or started work')
 assert(sourceItems[1].count==16 and sourceItems[2].count==11 and sourceItems[3].count==1)
elseif scenario=='mine' or scenario=='mine_tool' or scenario=='mine_resume' then
 assert(prepared and miningCalls==2 and r.materials.obsidian.mined==14 and r.materials.obsidian.used==0 and r.materials.obsidian.fetched==0,'the same portal request never acquired its missing obsidian')
 assert(fixtureCarried[1].count==16 and fixtureCarried[2].count==3 and fixtureCarried[3].count==11 and fixtureCarried[4].damage==0,'original/reserved/custom/ignition supplies changed')
elseif scenario=='remote' or scenario=='remote_fallback' or scenario=='restock' then
 assert(remotePrepared and prepVisits>0 and r.materials.obsidian.fetched==14 and r.materials.dirt.fetched==3 and r.materials.flint_and_steel.fetched==1,'known remote supplies were never observed/fetched')
 assert(sourceItems[1].count==2 and sourceItems[2].count==8 and sourceItems[3].count==0,'shared reserves were consumed')
 if scenario=='restock' then assert(restockReturns==0 and (r.materials.obsidian.mined or 0)==0) end
elseif scenario=='restock_short' then
 assert(not remotePrepared and restockReturns==0 and r.materials.obsidian.fetched==4 and sourceItems[1].count==2 and r.error:find('finite resource search is exhausted',1,true))
 assert(not r.notice:find('pickaxe',1,true),'an actual obsidian search was mislabeled as tool preparation')
elseif scenario=='restock_unknown' then
 assert(not remotePrepared and restockReturns==0 and r.materials.obsidian.fetched==0 and sourceItems[1].count==16
   and r.error:find('cannot reach a chest containing obsidian',1,true))
elseif scenario=='restock_cut' or scenario=='restock_return' or scenario=='restock_dig' then
 assert(not remotePrepared and restockReturns==1 and prepVisits==0 and sourceItems[1].count==16 and r.error:find('owned obsidian work still needs recovery',1,true))
elseif scenario=='cover' or scenario=='cover_survey' then
 assert(r.portal and #r.portal.cells==14 and r.error:find('obsidian',1,true),'ordinary natural cover was rejected before supply preflight')
 if scenario=='cover_survey' then assert(r.exact==false and r.locationSource=='shared base survey' and pathQueries>0 and pathQueries<=8,'bounded original shared-base survey changed') end
elseif scenario=='missing' then assert(r.error:find('obsidian',1,true) and r.portal and #r.portal.cells==14)
elseif scenario:match('^tool_notice') then
 assert(r.portal and #r.portal.cells==14 and not r.portalMining and r.materials.obsidian.fetched==0 and r.materials.obsidian.used==0)
 assert((r.tripRequested==true)==(scenario=='tool_notice_visit'))
 if scenario=='tool_notice_unknown' then
  assert(r.error:find('metadata is unavailable',1,true) and not r.toolPreparation)
  assert(not r.notice:find('area I checked',1,true),'unknown metadata was reported as an exhausted search')
 else
  assert(r.error:find('finite resource search is exhausted',1,true) and r.toolPreparation.toolAcquisition.trip.returned)
  assert(r.notice:find('diamonds',1,true) and r.notice:find('area I checked',1,true),'notice did not identify the exhausted diamond search')
 end
 assert(r.notice:find('pickaxe',1,true) and r.notice:find('obsidian',1,true),'notice did not identify the needed mining tool')
 assert(memory.get('portal_test_speech')=='Alice, '..r.notice and r.retryClock and r.retryClockTick==r.retryAt,'notice, owner route, or ordinary retry changed')
else assert(r.portal==nil,'unsafe or unobserved site was accepted') end
assert((scenario=='cover_survey' or pathQueries==0) and memory.get('__transfer')==nil,'missing supplies caused physical work')
if scenario:match('^restock') then
 local saved=r.portalMining
 assert(saved.trip.exhausted and saved.trip.returned==(scenario~='restock_return') and not saved.returned)
 assert(saved.step.harvested==0 and saved.step.breaks==0 and saved.search.workHops==6 and #saved.search.visited==1)
 assert((saved.step.cut~=nil)==(scenario=='restock_cut'))
 assert((saved.search.dig~=nil)==(scenario=='restock_dig'))
end
assert(r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and r.source.key)
local other=memory.get('requests')[1]
assert(other.id==34 and other.actor=='22222222-2222-2222-2222-222222222222' and other.retryClock==otherClock and other.outputs[1].ingredientReserve.obsidian==2)
""")
echo "PASS normal private portal preflight/receipt: ",scenario,"; controlled decision, no physical/model/main claim"
