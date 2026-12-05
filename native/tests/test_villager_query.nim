## A bounded read through the real Lua/native queue; it cannot spend or move items.
import std/[json,strutils,os],bridge,policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step()=
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string=
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start(getEnv("WAYFOLK_TEST_LUA_DIR"));addFolk("Probe",7);step()
discard lua("normalUpdate=update;normalTaskDone=on_task_done;tasks.cancel();survival.poll=function() end;update=function() tasks.step() end")
while pendingQueries()>0:
  let q=takeQuery();queryResult(q.id,q.folk,"""{"ok":true,"items":[],"equipment":{},"hostiles":[]}""")
discard lua("""
memory.set('other_receipt',{id=34,count=4,status='blocked',retryClock=999999,recipient='other-owner'})
task('villager-read',function()
 local seen=assert(inspectVillagers())
 assert(seen.radius==24 and seen.villagers[1].uuid=='visible-trader' and seen.villagers[1].busy and seen.villagers[1].named)
 assert(seen.offers_known==false and seen.offers==nil)
 memory.set('read_done',true)
end)
""")
step();doAssert pendingQueries()==1
let q=takeQuery()
doAssert q.kind=="villagers" and q.name=="" and q.folk=="Probe"
queryResult(q.id,q.folk,$(%*{"ok":true,"radius":24,"truncated":false,"offers_known":false,"offers":nil,
  "villagers":[{"id":99,"uuid":"visible-trader","profession":"farmer","named":true,"busy":true}]}))
step()
doAssert lua("memory.get('read_done') and memory.get('other_receipt').retryClock==999999 and memory.get('__transfer')==nil")=="true"
discard lua("""
task('reached-offers',function()
 local seen=assert(inspectVillagerOffers(99,'00000000-0000-0000-0000-000000000099'))
 assert(seen.offers_known and seen.offers[1].cost.count==20)
 memory.set('offers_done',true)
end)
""")
step();doAssert pendingQueries()==1
let shop=takeQuery()
doAssert shop.kind=="villagerOffers" and parseJson(shop.name) == %*{"id":99,"uuid":"00000000-0000-0000-0000-000000000099"}
queryResult(shop.id,shop.folk,"""{"ok":true,"offers_known":true,"offers":[{"cost":{"count":20}}]}""")
step();doAssert lua("memory.get('offers_done') and memory.get('other_receipt').retryClock==999999 and memory.get('__transfer')==nil")=="true"
discard lua("""
local a,b={x=4,y=64,z=7},{x=8,y=64,z=7}
local sources={{target=a,count=2},{target=b,peer={x=9,y=64,z=7},count=3}}
local spent=assert(nativeSpendTradeFunds(sources,3))
assert(spent[1].count==0 and spent[2].count==2 and spent[2].peer.x==9)
assert(nativeSpendTradeFunds(spent,3)==nil)
local returned=assert(nativeConfirmTradeRefund(spent,2,2,1))
assert(returned[1].count==0 and returned[2].count==1 and returned[2].target.x==8)
assert(nativeConfirmTradeRefund(returned,2,2,1)[2].count==1)
assert(nativeConfirmTradeRefund(returned,2,2,2)==nil)
local observed={{item='emerald',slot=7,count=6,custom=false},
  {item='emerald',slot=12,count=2,custom=true},{item='emerald',slot=13,count=1,custom=false}}
assert(nativeCurrencySlots(observed)['7']==6 and nativeCurrencySlots(observed)['12']==nil)
local gained=assert(nativeWithdrawnCurrency(observed,{['7']=4},3))
assert(gained['7']==2 and gained['13']==1 and gained['12']==nil)
assert(nativeWithdrawnCurrency(observed,{['7']=4},4)==nil)
""")
discard lua("""
local trader={id=99,uuid='00000000-0000-0000-0000-000000000099'}
local offer={index=0,out_of_stock=false,cost={item='minecraft:wheat',count=20,custom=false},cost_b={item='minecraft:air',count=0,custom=false},result={item='minecraft:emerald',count=1,custom=false}}
local seen={items={{slot=9,item='wheat',count=8,custom=true},{slot=10,item='wheat',count=40,custom=false},{slot=11,item='wheat',count=12,custom=false}}}
local wanted={item='minecraft:emerald',count=1}
memory.set('requests',{{id=81,kind='craft',status='blocked',outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}})
local plan=assert(trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
assert(plan.sources[1].slot==10 and plan.sources[1].count_before==40 and plan.output_slot==0)
local bought={operation=plan.operation,received=plan.result,paid=plan.cost,paid_b=plan.cost_b,
  uses_before=2,uses_after=3}
local settled=nativeTradeSettlement(plan,bought,false)
assert(settled.issue=='' and settled.delivery.count==1 and settled.debits[1].slot==10)
assert(nativeTradeSettlement(plan,bought,true).delivery==nil)
bought.uses_after=4
assert(nativeTradeSettlement(plan,bought,false).delivery==nil)
local tombstone=nativeTradeSettlement(plan,{operation=plan.operation,cancelled=true},false)
assert(tombstone.issue=='' and tombstone.delivery==nil and #tombstone.debits==0)
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},25))
offer.index=0.5
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
offer.index=0
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=19},'owned-job:1'))
assert(not trading.prepare(trader,offer,seen,{item='minecraft:iron_ingot',count=1},{wheat=20},'owned-job:1'))
offer.cost_b={item='minecraft:wheat',count=8,custom=false}
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=27},'owned-job:1'))
local two=assert(trading.prepare(trader,offer,seen,wanted,{wheat=28},'owned-job:1'))
assert(two.cost.count==20 and two.cost_b.count==8 and #two.sources==2 and
  two.sources[1].slot==10 and two.sources[1].count_before==40 and
  two.sources[2].slot==11 and two.sources[2].count_before==12)
offer.cost_b={item='minecraft:air',count=0,custom=false}
memory.set('requests',{{id=81,kind='craft',status='blocked',outputs={{item='chest',count=1,ingredientReserve={wheat=40}}}}})
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
memory.set('requests',{})
seen.items[2].custom=nil
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
seen.items[2].custom=false;offer.out_of_stock=true
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
offer.out_of_stock=false
local cost=offer.cost;offer.cost=nil
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
offer.cost=cost
for slot=0,35 do seen.items[#seen.items+1]={slot=slot,item='stone',count=64,custom=false} end
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
""")
for invalid in ["query.villagerOffers(1.5,'00000000-0000-0000-0000-000000000099')","query.villagerOffers(1,'unknown')"]:
 doAssert evalLua("Probe",invalid).startsWith("error:")
const PendingTrade="""
tasks.cancel();on_task_done=function() end
memory.set('background_job',nil)
local plan={operation='owned:trade:1',previous_operation='',id=99,uuid='00000000-0000-0000-0000-000000000099',offer=0,
cost={item='minecraft:wheat',count=20,custom=false},cost_b={item='minecraft:air',count=0,custom=false},
result={item='minecraft:emerald',count=1,custom=false},sources={{slot=10,count_before=40}},output_slot=0}
memory.set('__job',{schema=1,id='owned',kind='trade',payload={id=81},plan={trade={goal={id=81,item='emerald',count=1,maxCosts={wheat=20}},
acquired=0,stored=0,paid={},reserve={wheat=20},pending=plan}},progress={},temporary={},excavations={},pending={kind='villager trade'}})
"""
discard lua(PendingTrade)
discard lua("jobs.start('trade',{id=81,item='emerald',count=1,maxCosts={wheat=20}})")
step();let pending=takeQuery()
doAssert pending.kind=="villagerTradeResolve" and not parseJson(pending.name)["cancel"].getBool
discard lua("tasks.cancel()") # Supported interruption retains the owned pending record.
requestCheckpoint()
doAssert checkpointsReady()
let frozen=exportState()
policy.shutdown();importState(frozen)
var restored=false
for _ in 0..<1000:
 if restoreStep():restored=true;break
doAssert restored
discard lua("normalUpdate=update;normalTaskDone=on_task_done;tasks.cancel();survival.poll=function() end;update=function() tasks.step() end;on_task_done=function() end;jobs.start('trade',{id=81,item='emerald',count=1,maxCosts={wheat=20}})")
step();let recovery=takeQuery()
doAssert recovery.kind=="villagerTradeResolve" and parseJson(recovery.name)["plan"]["operation"].getStr=="owned:trade:1"
queryResult(recovery.id,recovery.folk,"""{"ok":true,"operation":"owned:trade:1","received":{"item":"minecraft:emerald","count":1},"paid":{"item":"minecraft:wheat","count":20},"paid_b":{"item":"minecraft:air","count":0},"uses_before":2,"uses_after":3}""")
step()
doAssert lua("local s=memory.get('__job').plan.trade;return s.goal.id==81 and s.goal.count==1 and s.acquired==1 and s.stored==0 and s.holding.count==1 and s.pending==nil and jobs.toolReserved('emerald')==1 and memory.get('other_receipt').retryClock==999999")=="true"
doAssert pendingQueries()==1
let destination = takeQuery()
doAssert destination.kind=="chestDestinations"
queryResult(destination.id,destination.folk,"""{"ok":true,"chests":[]}""")
step()
doAssert pendingQueries()==0
discard lua(PendingTrade)
discard lua("jobs.register('parked_test',function() memory.set('replacement_started',true);return false end);jobs.start('parked_test',{id=82})")
step();let cancel=takeQuery()
doAssert cancel.kind=="villagerTradeResolve" and parseJson(cancel.name)["cancel"].getBool
queryResult(cancel.id,cancel.folk,"""{"ok":true,"operation":"owned:trade:1","cancelled":true}""")
step()
doAssert lua("local s=memory.get('trade_status');local b=memory.get('background_job');return not s.cancelled and s.acquired==0 and s.stored==0 and b.id=='owned' and b.plan.trade.goal.id==81 and b.plan.trade.goal.count==1 and not b.plan.trade.cancelled and memory.get('replacement_started') and memory.get('__job').kind=='parked_test'")=="true"
doAssert pendingQueries()==0
discard lua(PendingTrade)
discard lua("trading.cancel();jobs.start('parked_test',{id=84})")
step();let explicitCancel=takeQuery()
doAssert explicitCancel.kind=="villagerTradeResolve" and parseJson(explicitCancel.name)["cancel"].getBool
queryResult(explicitCancel.id,explicitCancel.folk,"""{"ok":true,"operation":"owned:trade:1","cancelled":true}""")
step()
doAssert lua("memory.get('trade_status').cancelled and memory.get('trade_status').acquired==0 and memory.get('background_job')==nil")=="true"
doAssert pendingQueries()==0
discard lua(PendingTrade)
discard lua("memory.set('replacement_started',nil);jobs.start('parked_test',{id=83})")
step();let unknown=takeQuery()
doAssert unknown.kind=="villagerTradeResolve"
queryResult(unknown.id,unknown.folk,"""{"ok":false,"error":"the previous trade needs reconciliation"}""")
step();step()
doAssert lua("local r=memory.get('__job');return r.id=='owned' and r.pending.kind=='villager trade' and r.plan.trade.pending.operation=='owned:trade:1' and jobs.toolReserved('wheat')==20 and not memory.get('replacement_started')")=="true"
doAssert pendingQueries()==0
discard lua("""
local record=memory.get('__job');record.pending=nil
record.plan.trade={goal={id=81,item='stone_hoe',count=1,maxCosts={emerald=1}},acquired=0,stored=0,paid={},reserve={emerald=1},funds={emerald=3}}
memory.set('__job',record)
memory.set('requests',{{id=34,kind='craft',status='blocked',recipient='other-owner',retryClock=999999,outputs={{item='clock',count=1,ingredientReserve={emerald=2}}}}})
assert(jobs.toolReserved('emerald')==3)
local trader={id=99,uuid='00000000-0000-0000-0000-000000000099'}
local offer={index=0,out_of_stock=false,cost={item='minecraft:emerald',count=1,custom=false},cost_b={item='minecraft:air',count=0,custom=false},result={item='minecraft:stone_hoe',count=1,custom=false}}
local inventory={items={{slot=10,item='emerald',count=3,custom=false}}}
assert(not trading.prepare(trader,offer,inventory,{item=offer.result.item,count=1},{emerald=1},'owned:1'))
assert(trading.prepare(trader,offer,inventory,{item=offer.result.item,count=1},{emerald=1},'owned:1','job:owned'))
assert(memory.get('requests')[1].outputs[1].ingredientReserve.emerald==2)
memory.set('fixture_clock',1000);wallClock=function() return memory.get('fixture_clock') end
record.plan.trade={goal={id=81,item='emerald',count=2,maxCosts={wheat=20}},acquired=1,stored=1,paid={wheat=20},reserve={},holding={item='emerald',count=0},retryClock=1300,blocker='waiting for observed stock'}
memory.set('__job',record)
task('cooldown',function() local ok,why=trading.run();assert(not ok and why=='waiting for observed stock');memory.set('cooldown_checked',true) end)
""")
step()
doAssert pendingQueries()==0 and lua("memory.get('cooldown_checked') and memory.get('__job').plan.trade.acquired==1 and memory.get('__job').plan.trade.stored==1")=="true"
discard lua("memory.set('fixture_clock',1290);task('late cooldown',function() assert(not trading.run()) end)")
step()
let late=lua("memory.get('__job').plan.trade.retryClock")
echo "late stock cooldown deadline=" & late
doAssert late=="1300","late stock cooldown moved from 1300 to " & late
doAssert pendingQueries()==0
discard lua("memory.set('fixture_clock',1301);task('due stock',function() assert(not trading.run());memory.set('due_checked',true) end)")
step();let due=takeQuery()
doAssert due.kind=="villagers"
queryResult(due.id,due.folk,"""{"ok":true,"villagers":[],"offers_known":false,"offers":null}""")
step()
doAssert pendingQueries()==0 and lua("memory.get('due_checked') and memory.get('__job').plan.trade.retryClock==1601 and memory.get('__job').plan.trade.acquired==1 and memory.get('__job').plan.trade.stored==1 and memory.get('requests')[1].retryClock==999999")=="true"
discard lua(PendingTrade)
discard lua("""
local record=memory.get('__job');record.kind='homestead';record.payload={};record.plan.trade.retryClock=1060;record.plan.trade.blocker='unsettled trade'
memory.set('__job',record);memory.set('fixture_clock',1000);memory.set('requests',{});memory.set('pending_chats',{});memory.set('job','homestead');memory.set('mode','idle');mode='idle'
local start=jobs.start;jobs.start=function(...) memory.set('scheduler_starts',(memory.get('scheduler_starts') or 0)+1);return start(...) end
on_task_done=normalTaskDone;update=normalUpdate
""")
for _ in 0..<20:step()
let starts=lua("memory.get('scheduler_starts') or 0")
echo "trade recovery cooldown scheduler starts=" & starts
doAssert starts=="0","physical jobs restarted during trade recovery cooldown: " & starts
doAssert pendingQueries()==0
discard lua("memory.set('fixture_clock',1061)")
step();let retry=takeQuery()
doAssert retry.kind=="villagerTradeResolve"
queryResult(retry.id,retry.folk,"""{"ok":false,"error":"the previous trade needs reconciliation"}""")
for _ in 0..<20:step()
doAssert pendingQueries()==0 and lua("memory.get('scheduler_starts')==1 and memory.get('__job').plan.trade.retryClock==1121 and memory.get('__job').plan.trade.pending.operation=='owned:trade:1' and jobs.toolReserved('wheat')==20 and memory.get('other_receipt').retryClock==999999")=="true"
discard lua("for i=1,64 do query.inventory() end")
doAssert pendingQueries()==64
doAssert evalLua("Probe","query.villagers()").startsWith("error:")
doAssert pendingQueries()==64
policy.shutdown()
echo "PASS villager and explicit reached-offer queue/results, unknown passive offers, typed identity, retained private receipt and unchanged queue cap; no physical/trade claim"
