## A fresh ordinary resource goal must not require the owner to choose a mine.
## Interpretation is controlled; actual movement/mining/delivery is qualified
## separately in an isolated Minecraft world.
import std/strutils, bridge, policy, fixture_action
const Owner="00000000-0000-0000-0000-000000000042"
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
policy.start("")
setNames(1,"minecraft:air\nminecraft:diamond\nminecraft:raw_iron")
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
addFolk("Probe",7);step()
discard lua("update=function() end;decide=function(key) captured=key;return true end")
heardPrivate("Probe",42,"FixtureOwner","Mine one diamond",Owner);step()
let key=lua("memory.get('pending_chats')[#memory.get('pending_chats')].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"mine_ore",payload:fixtureArguments("""{"items":[{"item":"diamond","count":1}],"malformed":0}""")));step()
let accepted=lua("""
local list=memory.get('requests') or {};local r=list[1]
return r and r.kind=='mine_ore' and r.item=='diamond' and r.count==1 and r.autoDiscover==true and
 r.target.x==me.x and r.target.y==me.y and r.target.z==me.z and r.recipient=='00000000-0000-0000-0000-000000000042' and
 r.source.text=='Mine one diamond' and #(memory.get('clarifications') or {})==0 or false
""")
doAssert accepted=="true","ordinary resource admission still requires a human-selected site: " & accepted
discard lua("""
fixtureInv={{slot=0,item='diamond',count=2,custom=false},{slot=1,item='diamond',count=2,custom=true}}
tools.observe=function() inventory=fixtureInv;return true end
tools.carried=function(s) return s end
survival.refresh=function() return {dimension='minecraft:overworld'} end
storage.chests=function(category) return category=='metals' and {{x=1,y=64,z=1}} or {} end
calls,stored=0,0
goalSkills.acquireResource=function(request,holder,item,count,persist,key)
 assert(request.id==1 and holder==request and item=='diamond' and count==1 and key=='discovery')
 calls=calls+1;fixtureInv[1].count=3
 holder[key]={returned=true,step={item=item,count=1,harvested=1,breaks=1,mineOrigin={x=7,y=64,z=0}}}
 persist();return true
end
jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot)
 assert(handler=='mining_delivery' and item=='diamond' and direction=='deposit' and count==1 and fromSlot==0)
 fixtureInv[1].count=fixtureInv[1].count-count;stored=stored+count
 jobs.transfers[handler]({item=item,direction=direction,target=target,payload=payload},count)
 return count
end
update=function() inventory=fixtureInv;tasks.step() end
jobs.start('request',{id=1})
""")
for _ in 0..<100:
  step()
  if lua("memory.get('requests')[1].status=='done'")=="true":break
doAssert lua("""
local r=memory.get('requests')[1]
return r.status=='done' and r.item=='diamond' and r.count==1 and r.kind=='mine_ore' and r.recipient=='00000000-0000-0000-0000-000000000042' and
 r.minedBlocks==1 and r.yield.diamond==1 and r.stored.diamond==1 and calls==1 and stored==1 and
 fixtureInv[1].count==2 and fixtureInv[2].count==2 and r.original.diamond==2 and
 r.target.x==0 and r.target.y==64 and r.target.z==0 and memory.get('__transfer')==nil
""")=="true"
# A synthetic in-flight receipt has lost its fresh drop while the original
# stock remains. The real registered executor must block before acquisition
# can restore a stale cumulative yield or spend the old stock as delivery.
discard lua("""
local list=memory.get('requests');list[#list+1]={id=2,kind='mine_ore',autoDiscover=true,status='working',item='diamond',family='diamond',unit='items',count=1,
 target={x=0,y=64,z=0},sender='FixtureOwner',actor='00000000-0000-0000-0000-000000000042',recipient='00000000-0000-0000-0000-000000000042',
 original={diamond=2},yield={diamond=1},stored={},minedBlocks=1,discovery={returned=true,step={harvested=1,breaks=1}}}
memory.set('requests',list);jobs.start('request',{id=2})
""")
for _ in 0..<30:step()
doAssert lua("""
local r=memory.get('requests')[2]
return r.status=='blocked' and r.error=='collected ore is no longer carried' and r.lost.diamond==1 and
 r.yield.diamond==0 and (r.stored.diamond or 0)==0 and calls==1 and stored==1 and fixtureInv[1].count==2 and fixtureInv[2].count==2
""")=="true"
doAssert lua("""
local oldFind,oldInspect=findBlocks,inspectBlock
findBlocks=function() return {{x=97,y=64,z=0}} end
inspectBlock=function() error('must not use resources beyond the fixed goal domain') end
local ok,_,kind=goalSkills.extract({origin={x=0,y=64,z=0}},{item='diamond',count=1},function() end,function() return true end,function() return true end)
findBlocks,inspectBlock=oldFind,oldInspect
return not ok and kind=='source_missing'
""")=="true"
doAssert lua("""
local oldInspect,oldInv,oldCollect=inspectBlock,inspectInventory,mining.collect
inspectBlock=function() return {block='air'} end
mining.collect=function() error('an unconfirmed tool receipt must not collect') end
for _,case in ipairs({
 {bound=4,actual=1,damage=1}, -- wear on a different exact slot
 {bound=4,actual=4,damage=2}, -- greater wear does not prove this one cut
 {actual=4,damage=1}, -- legacy receipt never observed the selected slot
}) do
 inspectInventory=function()
  return {items={{slot=case.actual,item='iron_pickaxe',count=1,custom=false,damage=case.damage,maxDamage=250}}}
 end
 local cut={x=1,y=64,z=0,block='iron_ore',stage='breaking',tool='iron_pickaxe',damage=0,maxDamage=250,toolSlot=case.bound}
 local step={item='raw_iron',count=1,cut=cut}
 local ok,why=goalSkills.extract({},step,function() end,function() return true end,function() return true end)
 assert(not ok and why:find('no confirmed tool-use receipt',1,true) and step.harvested==0 and step.cut==cut)
end
inspectBlock,inspectInventory,mining.collect=oldInspect,oldInv,oldCollect
return true
""")=="true"
policy.shutdown()
echo "PASS ordinary private mining goal: exact resource/count/origin retained without a human-selected site"
