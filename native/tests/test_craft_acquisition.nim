## Ordinary private craft admission must use an existing material-preparation
## skill before giving up on a missing metal ingredient. Smelting is controlled
## here; the actual furnace and its custody are verified in physical tests.
import std/[strutils], bridge, policy, fixture_action

const Recipes=staticRead("craft_recipes.lua")
const Fixture=staticRead("craft_fixture.lua")
const Owner="00000000-0000-0000-0000-000000000042"
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
  while policy.pendingQueries() > 0:
    let query = policy.takeQuery()
    if query.kind == "chestDestinations":
      policy.queryResult(query.id, query.folk,
        """{"ok":true,"chests":[{"x":3,"y":64,"z":1,"labels":["Tools"]}]}""")
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=policy.evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result

policy.start("")
setNames(1,"minecraft:air\nminecraft:clock\nminecraft:compass\nminecraft:raw_gold\nminecraft:gold_ingot\nminecraft:iron_ingot\nminecraft:redstone\nminecraft:torch\nminecraft:chest")
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
addFolk("Probe",7)
step()
discard lua(Recipes)
discard lua("""
productionUpdate=update;update=function() end
inventory={{slot=0,item='raw_gold',count=2,custom=true},{slot=1,item='torch',count=4}}
chests={metals={x=1,y=64,z=1,items={raw_gold=8,redstone=1}},tools={x=3,y=64,z=1,items={}}}
memory.set('furnace',{x=2,y=64,z=1})
memory.set('requests',{{id=34,kind='craft',status='blocked',sender='other',actor='other',recipient='other',outputs={{item='chest',count=2,delivered=0}},retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000}})
memory.set('request_sequence',34);memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)
""")
discard lua(Fixture)
doAssert lua("""
local c=goalSkills.metalCandidates({raw_iron=3,raw_gold=1},{'raw_iron','raw_gold'})
local found={};for _,id in ipairs(c) do found[id]=(found[id] or 0)+1 end
return found.iron_ingot==1 and found.gold_ingot==1 and not found.copper_ingot and
 goalSkills.smeltLimit()==8 and goalSkills.smeltLimit(2)==2 and
 goalSkills.smeltLimit(0)==nil and goalSkills.smeltLimit(9)==nil and goalSkills.smeltLimit(1.5)==nil
""")=="true"
discard lua("""
smelts=0
smeltSuppliedMetals=function(output,requestId,limit)
 assert(output=='gold_ingot' and requestId==nil and limit==4)
 assert(chests.metals.items.raw_gold==8)
 smelts=smelts+1;chests.metals.items.raw_gold=4;chests.metals.items.gold_ingot=4
 return true,nil,1
end
decide=function(key) captured=key;return true end
""")
heardPrivate("Probe",42,"FixtureOwner","Make one clock",Owner)
step()
let key=lua("memory.get('pending_chats')[#memory.get('pending_chats')].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"))
step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"craft_items",payload:fixtureArguments("""{"items":[{"item":"clock","count":1}],"malformed":0}""")))
step()
discard lua("update=productionUpdate")
for _ in 0..<500:
  step()
  if lua("local r=(memory.get('requests') or {})[2];return r and (r.status=='done' or r.status=='blocked') or false")=="true":break
let result=lua("""
local other,r=table.unpack(memory.get('requests'))
return tostring(r.status)..':'..smelts..':'..(chests.tools.items.clock or 0)..':'..chests.metals.items.raw_gold..':'..countItem('^raw_gold$')..':'..countItem('^torch$')..':'..tostring(r.recipient)..':'..tostring(other.retryClock==memory.get('fixture_other_clock'))
""")
if result!="done:1:1:4:2:4:" & Owner & ":true":
  echo lua("local r=memory.get('requests')[2];return tostring(r.error)..' / '..tostring(r.outputs[1].blocked)..' / '..tostring(r.outputs[1].notice)")
doAssert result=="done:1:1:4:2:4:" & Owner & ":true",result
doAssert lua("local r=memory.get('requests')[2];return r.id==35 and r.kind=='craft' and r.outputs[1].item=='clock' and r.outputs[1].count==1 and r.outputs[1].delivered==1 and r.source.text=='Make one clock' and memory.get('__transfer')==nil")=="true"

# A concrete preparation failure retains the original goal and private route;
# it cannot become a completed smelting order or generic idle success.
discard lua("""
chests.metals.items.redstone=1
smeltSuppliedMetals=function(output,requestId,limit)
 assert(output=='gold_ingot' and requestId==nil and limit==4)
 smelts=smelts+1;return false,'need ordinary furnace fuel'
end
""")
heardPrivate("Probe",42,"FixtureOwner","Make another clock",Owner)
step()
let blockedKey=lua("memory.get('pending_chats')[#memory.get('pending_chats')].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:blockedKey.replace("intent:","chat_route:"),choice:"task"))
step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:blockedKey,choice:"craft_items",payload:fixtureArguments("""{"items":[{"item":"clock","count":1}],"malformed":0}""")))
for _ in 0..<500:
  step()
  if lua("local r=(memory.get('requests') or {})[3];return r and r.status=='blocked' or false")=="true":break
doAssert lua("""
local r=memory.get('requests')[3]
return r and r.id==36 and r.kind=='craft' and r.status=='blocked' and r.recipient=='00000000-0000-0000-0000-000000000042' and
 r.source.text=='Make another clock' and r.outputs[1].item=='clock' and r.outputs[1].count==1 and r.outputs[1].delivered==0 and
 r.outputs[1].preparationBlocker=='need ordinary furnace fuel' and smelts==2 and
 chests.metals.items.raw_gold==4 and chests.tools.items.clock==1 and memory.get('__transfer')==nil
""")=="true"

# Backtracking retains an uncompleted walking leg across saved state; it is
# marked covered only after arrival. It spends neither a new visited area nor
# a new work hop, and cannot bypass the ordinary segment/history caps.
doAssert lua("""
local oldSite,oldReach,oldFrontiers=Site.new,mining.reachable,mining.frontiers
Site.new=function() return {scan=function() return true end} end
mining.reachable=function() return {} end;mining.frontiers=function() return {} end
local search={followLevel=true,workHops=5,visited={{x=0,y=64,z=0},{x=7,y=64,z=0},{x=14,y=64,z=0}},blocked={}}
local r={origin={x=0,y=64,z=0}}
local calls=0
local function save() memory.set('fixture_search',search) end
local ok,why=goalSkills.searchHop(r,search,'ore',save,function(x,z)
 assert(x==7 and z==0);calls=calls+1;return false,'known leg blocked'
end)
assert(not ok and why=='known leg blocked' and search.backtrack.index==2 and not search.backtracked['2'])
search=memory.get('fixture_search')
Site.new=function() error('must finish the saved return leg before surveying again') end
ok=goalSkills.searchHop(r,search,'ore',save,function(x,z)
 assert(x==7 and z==0);calls=calls+1;return true
end)
assert(ok and search.backtrack==nil and search.backtracked['2'] and search.workHops==5 and #search.visited==3 and calls==2)
search.workHops=6
local _,reason=goalSkills.searchHop(r,search,'ore',save,function() error('work limit bypassed') end)
assert(reason=='segment')
search.workHops=0;for i=4,24 do search.visited[i]={x=i,y=64,z=0} end
local _,_,kind=goalSkills.searchHop(r,search,'ore',save,function() error('history limit bypassed') end)
assert(kind=='exhausted')
Site.new,mining.reachable,mining.frontiers=oldSite,oldReach,oldFrontiers
return true
""")=="true"
doAssert lua("""
local oldExtract,oldWalk=goalSkills.extract,goalSkills.walk
goalSkills.extract=function(_,step,_,matches)
 assert(not matches({oreKinds={'gold'},oreDrops={'gold_nugget'}}),'same ore family is not proof of the required raw material')
 assert(not matches({oreKinds={'gold'}}),'unknown loot is not usable raw material')
 assert(matches({oreKinds={'gold'},oreDrops={'raw_gold'}}))
 step.harvested=step.count;return true
end
goalSkills.walk=function() return true end
local r,o={id=99},{}
assert(goalSkills.acquireResource(r,o,'raw_gold',4,function() end))
assert(o.metalAcquisition.returned and o.metalAcquisition.step.harvested==4)
goalSkills.extract,goalSkills.walk=oldExtract,oldWalk
return true
""")=="true"
policy.shutdown()
echo "PASS same private craft receipt: bounded metal prerequisite -> actual craft/delivery; original custom stock, other receipt and raw remainder retained"
