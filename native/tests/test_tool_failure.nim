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
inventory={}
inspectInventory=function() return {items={}} end
storage.chests=function(category) return category=='metals' and {{x=1,y=64,z=1}} or {} end
survival.refresh=function() return {dimension='minecraft:overworld'} end
goalSkills.acquireResource=function(request)
 -- Controlled failure after a tool prerequisite has durably claimed its
 -- ingredients. The normal mining caller still owns an earlier snapshot.
 assert(request.id==1 and request.toolPreparation==nil)
 jobs.toolPreparation({item='iron_pickaxe',target=1,plainTarget=1,reserve={iron_ingot=3,stick=2}},true)
 return false,'controlled recipe continuation unavailable'
end
update=function() tasks.step() end
jobs.start('request',{id=1})
""")
for _ in 0..<30:step()
echo lua("local r=memory.get('requests')[1];return r.status..':tool='..tostring(r.toolPreparation and r.toolPreparation.item)..':iron='..storage.requestedOutstanding('iron_ingot',true)")
doAssert lua("""
local r=memory.get('requests')[1]
return r.status=='blocked' and r.item=='diamond' and r.count==1 and r.recipient=='00000000-0000-0000-0000-000000000042' and
 r.source.text=='Mine one diamond' and r.toolPreparation and r.toolPreparation.reserve.iron_ingot==3 and
 storage.requestedOutstanding('iron_ingot',true)==3 and storage.requestedOutstanding('stick',true)==2 and
 memory.get('__transfer')==nil
""")=="true","ordinary caller dropped the prerequisite recipe/custody on failure"
policy.shutdown()
echo "PASS ordinary private diamond request retains failed tool prerequisite despite stale caller snapshot; controlled failure, no model/world claim"
