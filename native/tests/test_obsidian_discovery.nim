## The ordinary implicit-site obsidian request must retain the actual non-ore
## resource identity. World actions are controlled here; vanilla is separate.
import std/[strutils,os], bridge, policy, fixture_action
const Owner="00000000-0000-0000-0000-000000000042"
let restored=paramCount()>0 and paramStr(1)=="restore"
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
setNames(1,"minecraft:air\nminecraft:obsidian\nminecraft:diamond_pickaxe")
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
addFolk("Probe",7);step()
discard lua("restoreCase=" & $restored)
discard lua("""
update=function() end;decide=function() return true end
fixtureLog='';log=function(m) fixtureLog=fixtureLog..'\n'..tostring(m) end
fixtureInv={{slot=0,item='obsidian',count=2,custom=false},{slot=1,item='obsidian',count=2,custom=true}}
tools.observe=function() inventory=fixtureInv;return true end;tools.carried=function(s) return s end
survival.refresh=function() return {dimension='minecraft:overworld'} end
storage.chests=function(category) return category=='stone' and {{x=1,y=64,z=1}} or {} end
goalSkills.extract=function(_,step,_,matches)
 assert(#step.patterns==1 and step.patterns[1]=='obsidian','obsidian was searched as '..table.concat(step.patterns,','))
 assert(matches({block='obsidian',ore=false,oreKinds={},oreDrops={'obsidian'}}),'non-ore obsidian identity rejected')
 assert(not matches({block='stone',ore=false,oreKinds={},oreDrops={'obsidian'}}),'unrelated block accepted')
 assert(not matches({block='obsidian',ore=false,oreKinds={}}),'unknown server drops accepted')
 if restoreCase then assert(step.cut.marker=='retained-pickup','pattern correction lost pending block custody') end
 step.cut=nil
 fixtureInv[1].count=3;step.breaks=1;step.harvested=1;return true
end
goalSkills.walk=function() return true end
stored=0
jobs.transfer=function(handler,target,item,direction,count,slot,payload,fromSlot)
 assert(handler=='mining_delivery' and item=='obsidian' and direction=='deposit' and count==1 and fromSlot==0)
 fixtureInv[1].count=fixtureInv[1].count-1;stored=stored+1
 jobs.transfers[handler]({item=item,direction=direction,target=target,payload=payload},1);return 1
end
""")
heardPrivate("Probe",42,"FixtureOwner","Mine one obsidian",Owner);step()
let key=lua("memory.get('pending_chats')[#memory.get('pending_chats')].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"mine_ore",payload:fixtureArguments("""{"items":[{"item":"obsidian","count":1}],"malformed":0}""")));step()
if restored:
  discard lua("""
local list=memory.get('requests');local r=list[1]
r.discovery={origin=r.target,returnTo=r.target,search={workHops=2,visited={{x=0,y=64,z=0},{x=7,y=64,z=0}},blocked={}},
 step={item='obsidian',count=1,harvested=0,patterns={'*obsidian_ore'},cut={stage='pickup',marker='retained-pickup'}}}
memory.set('requests',list)
""")
discard lua("update=function() inventory=fixtureInv;tasks.step() end;jobs.start('request',{id=1})")
for _ in 0..<80:
  step()
  if lua("local r=memory.get('requests')[1];return r.status=='done' or r.status=='blocked'")=="true":break
let outcome=lua("local r=memory.get('requests')[1];return r.status..':'..tostring(r.error)..':'..stored..fixtureLog")
doAssert lua("""
local r=memory.get('requests')[1]
return r.kind=='mine_ore' and r.item=='obsidian' and r.count==1 and r.status=='done' and r.minedBlocks==1 and
 r.yield.obsidian==1 and r.stored.obsidian==1 and r.original.obsidian==2 and r.recipient=='00000000-0000-0000-0000-000000000042' and
 stored==1 and fixtureInv[1].count==2 and fixtureInv[2].count==2 and memory.get('__transfer')==nil
""")=="true",outcome
if restored:
  doAssert lua("local a=memory.get('requests')[1].discovery;return a.step.count==1 and a.step.patterns[1]=='obsidian' and a.step.cut==nil and a.search.workHops==2 and #a.search.visited==2")=="true"
doAssert lua("""
return goalSkills.resourcePatterns('diamond')[1]=='*diamond_ore' and goalSkills.resourcePatterns('raw_iron')[1]=='*iron_ore' and
 goalSkills.resourcePatterns('cobblestone')[1]=='stone' and goalSkills.resourcePatterns('ancient_debris')[1]=='ancient_debris' and
 goalSkills.resourceMatches('obsidian',{block='obsidian',ore=false,oreKinds={}}) and
 not goalSkills.resourceMatches('obsidian',{block='obsidian',ore=false,oreKinds={}},true) and
 not goalSkills.resourceMatches('obsidian',{block='stone',oreKinds={'obsidian'},oreDrops={'obsidian'}},true)
""")=="true"
policy.shutdown()
echo "PASS ordinary private obsidian discovery: actual block identity, exact goal and original plain/custom custody; restored=",restored
