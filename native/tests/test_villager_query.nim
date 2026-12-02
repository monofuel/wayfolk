## A bounded read through the real Lua/native queue; it cannot spend or move items.
import std/[json,strutils],bridge,policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step()=
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string=
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("tasks.cancel();survival.poll=function() end;update=function() tasks.step() end")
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
local trader={id=99,uuid='00000000-0000-0000-0000-000000000099'}
local offer={index=0,out_of_stock=false,cost={item='minecraft:wheat',count=20,custom=false},cost_b={item='minecraft:air',count=0,custom=false},result={item='minecraft:emerald',count=1,custom=false}}
local seen={items={{slot=9,item='wheat',count=8,custom=true},{slot=10,item='wheat',count=40,custom=false},{slot=11,item='wheat',count=12,custom=false}}}
local wanted={item='minecraft:emerald',count=1}
memory.set('requests',{{id=81,kind='craft',status='blocked',outputs={{item='chest',count=1,ingredientReserve={wheat=12}}}}})
local plan=assert(trading.prepare(trader,offer,seen,wanted,{wheat=20},'owned-job:1'))
assert(plan.sources[1].slot==10 and plan.sources[1].count_before==40 and plan.output_slot==0)
assert(not trading.prepare(trader,offer,seen,wanted,{wheat=19},'owned-job:1'))
assert(not trading.prepare(trader,offer,seen,{item='minecraft:iron_ingot',count=1},{wheat=20},'owned-job:1'))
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
discard lua("tasks.cancel();survival.poll=function() end;update=function() tasks.step() end;on_task_done=function() end;jobs.start('trade',{id=81,item='emerald',count=1,maxCosts={wheat=20}})")
step();let recovery=takeQuery()
doAssert recovery.kind=="villagerTradeResolve" and parseJson(recovery.name)["plan"]["operation"].getStr=="owned:trade:1"
queryResult(recovery.id,recovery.folk,"""{"ok":true,"operation":"owned:trade:1","received":{"item":"minecraft:emerald","count":1},"paid":{"item":"minecraft:wheat","count":20},"paid_b":{"item":"minecraft:air","count":0},"uses_before":2,"uses_after":3}""")
step()
doAssert lua("local s=memory.get('__job').plan.trade;return s.goal.id==81 and s.goal.count==1 and s.acquired==1 and s.stored==0 and s.holding.count==1 and s.pending==nil and jobs.toolReserved('emerald')==1 and memory.get('other_receipt').retryClock==999999")=="true"
doAssert pendingQueries()==0
discard lua(PendingTrade)
discard lua("jobs.register('parked_test',function() memory.set('replacement_started',true);return false end);jobs.start('parked_test',{id=82})")
step();let cancel=takeQuery()
doAssert cancel.kind=="villagerTradeResolve" and parseJson(cancel.name)["cancel"].getBool
queryResult(cancel.id,cancel.folk,"""{"ok":true,"operation":"owned:trade:1","cancelled":true}""")
step()
doAssert lua("local s=memory.get('trade_status');return s.cancelled and s.acquired==0 and s.stored==0 and memory.get('replacement_started') and memory.get('__job').kind=='parked_test'")=="true"
doAssert pendingQueries()==0
discard lua(PendingTrade)
discard lua("memory.set('replacement_started',nil);jobs.start('parked_test',{id=83})")
step();let unknown=takeQuery()
doAssert unknown.kind=="villagerTradeResolve"
queryResult(unknown.id,unknown.folk,"""{"ok":false,"error":"the previous trade needs reconciliation"}""")
step();step()
doAssert lua("local r=memory.get('__job');return r.id=='owned' and r.pending.kind=='villager trade' and r.plan.trade.pending.operation=='owned:trade:1' and jobs.toolReserved('wheat')==20 and not memory.get('replacement_started')")=="true"
doAssert pendingQueries()==0
discard lua("for i=1,64 do query.inventory() end")
doAssert pendingQueries()==64
doAssert evalLua("Probe","query.villagers()").startsWith("error:")
doAssert pendingQueries()==64
policy.shutdown()
echo "PASS villager and explicit reached-offer queue/results, unknown passive offers, typed identity, retained private receipt and unchanged queue cap; no physical/trade claim"
