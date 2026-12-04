## Ordinary private route/action admission for the real portal-supply resource.
## Controlled interpretation, synthetic snapshot; no provider or main-world claim.
import std/[strutils,os], bridge, policy, fixture_action
const Actor="11111111-1111-1111-1111-111111111111"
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
setNames(1,"minecraft:air\nminecraft:obsidian\nminecraft:chest\nminecraft:diamond_pickaxe\nminecraft:iron_pickaxe\nminecraft:stone")
policy.start(if paramCount()>0:paramStr(1) else:"")
addFolk("Probe",7);step()
discard lua("""
update=function() end
say=function() end
decide=function(key,instructions,options) offered=options;return true end
memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,
 retryClock=wallClock()+2400,retryClockTick=tick+48000,
 actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
 source={key='intent:other'},outputs={{item='obsidian',count=2,delivered=0}}}})
otherClock=memory.get('requests')[1].retryClock
""")
heardPrivate("Probe",42,"Alice","Please mine four obsidian at 4, 64, 4 and store what you actually collect.",Actor);step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
doAssert lua("offered.mine_ore~=nil")=="true","normal extraction action missing"
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"mine_ore",payload:fixtureArguments("""{"items":[{"item":"obsidian","count":4}],"name":""}""")));step()
echo lua("local r=(memory.get('requests') or {})[2];local c=(memory.get('pending_chats') or {})[1];return r and ('accepted '..r.kind..' '..r.item..' '..r.count) or ('not accepted: '..tostring(c and c.validationError))")
doAssert lua("""
local rows=memory.get('requests') or {};local r=rows[2];local other=rows[1]
return #rows==2 and r.kind=='mine_ore' and r.item=='obsidian' and r.count==4 and r.unit=='items'
 and r.target.x==4 and r.target.y==64 and r.target.z==4 and r.exact==nil
 and r.actor=='%ACTOR%' and r.recipient==r.actor and r.source.key=='%KEY%'
 and other.id==34 and other.retryClock==otherClock and other.outputs[1].count==2 and other.outputs[1].delivered==0
""".replace("%ACTOR%",Actor).replace("%KEY%",key))=="true","ordinary exact-count obsidian extraction not admitted with private other-receipt preserved"
echo "PASS ordinary controlled private obsidian route/count/target/other-receipt; no physical/model/main claim."
