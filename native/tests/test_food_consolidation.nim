## Exercise the real Lua executor and transfer ledger with isolated chest views.
import std/[os, strutils], bridge, policy

var worldBytes = newSeq[byte](WorldBufferSize)
var actionBytes = newSeq[byte](ActionBufferSize)
let world = cast[Buffer](worldBytes[0].addr)
let actions = cast[Buffer](actionBytes[0].addr)
var tick: int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc tick
  world.write(HeaderTick, tick)
  policy.tick(world, actions)
proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

world.write(HeaderFolkCount, 1'i32)
world.write(folkSlot(0)+FolkEntityId, 7'i32)
world.write(folkSlot(0)+FolkPosY, 64.0)
world.write(folkSlot(0)+FolkOnGround, 1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"))
addFolk("Probe", 7)
step()
discard lua("""
tasks.cancel()
function item(slot,name,count,max,custom,food)
  return {slot=slot,item=name,count=count,maxCount=max,custom=custom,food=food}
end
function chest(at,items)
  return {block='chest',containerSlots=27,exactStackTransfer=true,containerProtected=false,storageId=at.storageId,items=items}
end
function startFixture(case)
  tasks.cancel();memory.set('__job',nil);memory.set('__transfer',nil);memory.set('test_result',nil)
  caseMode=case;used={};inventory={};reached=nil;reads=0
  first={x=0,y=64,z=0,storageId='11111111-1111-4111-8111-111111111111'}
  second={x=14,y=64,z=0,storageId='22222222-2222-4222-8222-222222222222'}
  private={x=18,y=64,z=0,storageId='33333333-3333-4333-8333-333333333333'}
  chests={
    [0]=chest(first,{item(2,'bread',12,64,false,true),item(4,'bread',3,64,true,true)}),
    [14]=chest(second,{item(8,'bread',52,64,false,true),item(11,'wheat',4,64,false,false)}),
    [18]=chest(private,{item(1,'bread',50,64,false,true)})}
  memory.set('storage',nil)
  memory.set('requests',{{id=1,kind='consolidate_food',status='working',locations={first,second}}})
  if case=='reserved' then
    local requests=memory.get('requests')
    requests[2]={id=2,kind='craft',status='queued',outputs={{item='cake',count=1,ingredientReserve={bread=3}}}}
    memory.set('requests',requests)
  elseif case=='double' then chests[14].chestPeer=private
  elseif case=='protected' then chests[14].containerProtected=true
  elseif case=='replaced' then chests[14].storageId=private.storageId
  elseif case=='labeled-replacement' then
    chests[14].storageId=private.storageId
    memory.set('storage',{food={{x=14,y=64,z=0,storageId=private.storageId}}})
  elseif case=='legacy' then
    local r=memory.get('requests');r[1].locations[2].storageId=nil;memory.set('requests',r)
  elseif case=='unguarded' then chests[14].exactStackTransfer=nil
  elseif case=='unknown-stack' then chests[14].items[1].food=nil
  elseif case=='empty-target' then table.remove(chests[14].items,1)
  elseif case=='custom-target' then chests[14].items[1].custom=true
  end
end
function stackAt(view,slot)
  for i,s in ipairs(view.items) do if s.slot==slot then return s,i end end
end
approachContainer=function(x)
  reached=x;return true
end
local function copy(v)
  if type(v)~='table' then return v end
  local out={};for k,value in pairs(v) do out[k]=copy(value) end;return out
end
inspectBlock=function(x,y,z,id)
  assert(x==reached,'must approach the chest before reading')
  assert(id==first.storageId or id==second.storageId,'must read only the recorded chest identities')
  reads=reads+1
  return copy(chests[x])
end
inspectInventory=function() return {items=copy(inventory)} end
interactBlock=function(action,x,y,z,args)
  assert(action=='transfer' and reached==x and x~=18 and args.requirePlain)
  local view=chests[x]
  local stack,index=stackAt(view,args.slot)
  local guard=assert(args.exactStack,'transfer has no atomic slot guard')
  if (caseMode=='destination-race' or caseMode=='return-blocked') and x==14 and args.direction=='deposit' then
    -- The target was changed after the Lua slot read but before server mutation.
    table.remove(view.items,index)
    if caseMode=='return-blocked' then chests[0].items[#chests[0].items+1]=item(2,'carrot',6,64,false,true) end
    return nil,'the exact target slot has changed'
  end
  assert(guard.storageId==view.storageId and guard.block==view.block and guard.count==(stack and stack.count or 0))
  assert(guard.maxCount==64 and args.item=='bread' and args.count==12)
  used[#used+1]=args.direction
  if args.direction=='withdraw' then
    assert(x==0 and args.slot==2 and not args.fromSlot)
    table.remove(view.items,index)
    inventory={item(7,args.item,args.count,64,false,true)}
    if caseMode=='cancel' or caseMode=='resume-take' then coroutine.yield() end
  elseif guard.restore then
    assert(x==0 and args.slot==2 and args.fromSlot==7 and not stack)
    view.items[#view.items+1]=item(args.slot,args.item,args.count,64,false,true)
    inventory={}
  else
    assert(x==14 and args.slot==8 and args.fromSlot==7 and stack and stack.custom==false)
    stack.count=stack.count+args.count
    inventory={}
    if caseMode=='resume-deposit' then coroutine.yield() end
  end
  return {moved=args.count}
end
update=function() tasks.step() end
jobs.register('consolidation_fixture',function()
  local request=memory.get('requests')[1]
  local ok,why,progress=storage.consolidateFood(request)
  memory.set('test_result',{ok=ok,why=why,progress=progress});return true
end)
jobs.register('consolidation_cancel_fixture',function()
  local ok,why,progress=storage.cancelConsolidation(memory.get('requests')[1])
  memory.set('test_result',{ok=ok,why=why,progress=progress});return true
end)
startFixture('merge')
assert(type(storage.consolidateFood)=='function','durable food-chest executor is missing')
jobs.start('consolidation_fixture')
""")
for _ in 1..100:
  step()
  if lua("return memory.get('test_result')~=nil") == "true": break
let observed = lua("local r=memory.get('test_result') or {};return 'ok='..tostring(r.ok)..'; reason='..tostring(r.why)..'; transfers='..table.concat(used,',')")
doAssert lua("local r=memory.get('test_result');return r and r.ok and r.progress.moved==12 and r.progress.freedSlots==1 and r.progress.transfers==1") == "true", observed
doAssert lua("return #used==2 and #inventory==0 and stackAt(chests[0],2)==nil and stackAt(chests[0],4).count==3 and stackAt(chests[14],8).count==64 and stackAt(chests[14],11).count==4 and stackAt(chests[18],1).count==50") == "true", "food conservation or protected contents changed: " & observed
doAssert lua("local r=memory.get('requests')[1];return r.consolidation.moved==12 and r.consolidation.batch==nil and memory.get('__transfer')==nil") == "true", "confirmed movement not retained"
echo "food consolidation: ", observed

discard lua("startFixture('cancel');jobs.start('consolidation_fixture')")
for _ in 1..100:
  step()
  if lua("return #inventory==1") == "true": break
doAssert lua("return #inventory==1 and memory.get('__transfer').direction=='withdraw'") == "true", "must interrupt after withdrawal, before the receipt"
doAssert lua("return storage.reserved('bread')==12") == "true", "pending withdrawal was not protected"
doAssert lua("""
  local requests=memory.get('requests')
  requests[1].status='cancelled'
  memory.set('requests',requests)
  local observed=goalSkills.reservationSnapshot()
  local ok=storage.requestedOutstanding('bread',false,nil,nil,observed)==12
    and storage.requestedOutstanding('bread',true,nil,nil,observed)==12
    and storage.requestedOutstanding('bread',true,1,nil,observed)==0
    and storage.requestedOutstanding('bread',true,'1',nil,observed)==12
    and storage.requestedOutstanding('wheat',true,nil,nil,observed)==0
    and storage.foodCustody('bread',nil,observed)==12
    and storage.foodCustody('bread',1,observed)==0
    and nativeRequestStockOutstanding(requests,'bread',12,true,nil,nil)==0
  requests[1].status='working'
  memory.set('requests',requests)
  return ok
""") == "true", "the planning snapshot lost or double-counted the pending return"
discard lua("assert(type(storage.cancelConsolidation)=='function','food cancellation recovery is missing');tasks.cancel();jobs.start('consolidation_cancel_fixture')")
for _ in 1..100:
  step()
  if lua("return memory.get('test_result')~=nil") == "true": break
let cancellation = lua("local r=memory.get('test_result') or {};return 'ok='..tostring(r.ok)..'; reason='..tostring(r.why)..'; transfers='..table.concat(used,',')")
doAssert lua("local r=memory.get('test_result');return r and r.ok and r.progress.moved==0 and r.progress.returned==12 and not r.progress.batch") == "true", cancellation
doAssert lua("return #used==2 and #inventory==0 and stackAt(chests[0],2).count==12 and stackAt(chests[14],8).count==52 and memory.get('__transfer')==nil") == "true", cancellation
doAssert lua("return storage.requestedOutstanding('bread',true,nil,nil,goalSkills.reservationSnapshot())==0") == "true", "the confirmed return still reserves bread"
echo "food consolidation cancellation: ", cancellation

for scenario in ["protected", "double", "replaced", "labeled-replacement", "legacy", "unguarded", "unknown-stack", "reserved", "empty-target", "custom-target", "destination-race", "return-blocked", "resume-take", "resume-deposit"]:
  discard lua("startFixture('" & scenario & "');jobs.start('consolidation_fixture')")
  if scenario.startsWith("resume-"):
    let direction = if scenario == "resume-take": "withdraw" else: "deposit"
    for _ in 1..100:
      step()
      if lua("local t=memory.get('__transfer'); return t and t.direction=='" & direction & "'") == "true": break
    doAssert lua("return memory.get('__transfer').direction=='" & direction & "'") == "true", "must interrupt before the receipt"
    discard lua("tasks.cancel();jobs.start('consolidation_fixture')")
  for _ in 1..100:
    step()
    if lua("return memory.get('test_result')~=nil") == "true": break
  let info = lua("local r=memory.get('test_result') or {};return 'ok='..tostring(r.ok)..'; reason='..tostring(r.why)..'; transfers='..table.concat(used,',')")
  let isDone = scenario.startsWith("resume-") or scenario in ["empty-target", "custom-target"]
  doAssert lua("local r=memory.get('test_result'); return r and r.ok==" & $isDone) == "true", scenario & ": " & info
  case scenario
  of "destination-race":
    doAssert lua("local p=memory.get('test_result').progress; return p.moved==0 and p.returned==12 and not p.batch and #used==2 and #inventory==0 and stackAt(chests[0],2).count==12 and not stackAt(chests[14],8)") == "true", info
  of "return-blocked":
    doAssert lua("local p=memory.get('test_result').progress; return p.moved==0 and p.returned==0 and p.batch.stage=='carried' and #used==1 and inventory[1].count==12 and storage.reserved('bread')==12 and stackAt(chests[0],2).item=='carrot'") == "true", info
  of "resume-take", "resume-deposit":
    doAssert lua("local p=memory.get('test_result').progress; return p.moved==12 and p.transfers==1 and p.freedSlots==1 and not p.batch and #used==2 and #inventory==0 and stackAt(chests[14],8).count==64 and not memory.get('__transfer')") == "true", info
  else:
    doAssert lua("local p=memory.get('test_result').progress;return #used==0 and #inventory==0 and p.moved==0 and not p.batch and stackAt(chests[0],2).count==12 and stackAt(chests[18],1).count==50") == "true", info
  echo scenario, ": ", info

discard lua("""
  local loan={source=first,target=second,item='bread',count=12,maxCount=64,
    sourceSlot=2,sourceBlock='chest',sourceCount=12,targetSlot=8,targetBlock='chest',targetCount=52}
  local _,ids=nativeFoodChests({first,second})
  local move=nativeFoodMove(loan,'merge')
  local slot=item(8,'bread',52,64,false,true)
  local verified=nativeGuardFoodMove(move,loan,ids,'chest',slot,false,true)
  assert(verified.exact.storageId==second.storageId and verified.exact.count==52 and not verified.exact.restore)
  assert(nativeGuardFoodMove(move,loan,ids,'chest',slot,true,true).problem=='food consolidation was cancelled')
  assert(not nativeGuardFoodMove(move,loan,ids,'chest',slot,false,false).exact)
  slot.custom=true
  assert(not nativeGuardFoodMove(move,loan,ids,'chest',slot,false,true).exact)
  local restore=nativeFoodMove(loan,'return')
  assert(nativeGuardFoodMove(restore,loan,ids,'chest',nil,true,false).exact.restore)
  ids['0,64,0']=second.storageId
  assert(not nativeGuardFoodMove(restore,loan,ids,'chest',nil,true,false).exact)
  local choices={{loan={item='bread'}},{loan={item='potato'}},{loan={item='carrot'}}}
  assert(nativeChooseFoodMerge(choices,{item(1,'bread',2,64,true,true)},{bread=true,potato=false,carrot=true})==3)
  assert(not nativeChooseFoodMerge(choices,{},{}))
  assert(nativeFoodMergeDelivery(loan,12,false,false,nil).delivered)
  local pending=nativeFoodMergeDelivery(loan,0,true,true,'unconfirmed')
  assert(not pending.restore and pending.problem=='unconfirmed')
  assert(nativeFoodMergeDelivery(loan,0,false,true,nil).restore)
  assert(nativeFoodMergeRestoreNotice(loan,12,'merge refused',nil):find('returned to its original slot',1,true))
  assert(nativeFoodMergeRestoreNotice(loan,0,'merge refused','source changed')==
    'merge refused; source changed; 12 bread remain in custody')
  assert(nativeFoodSurveyProblem('unreachable target',true)=='unreachable target')
""")
