## Ordinary private craft dispatcher; controlled extraction/return. Actual
## Minecraft movement/ore/crafting is a separate physical qualification.
import std/[os,osproc,strutils],bridge,policy,fixture_action
if paramCount()==0:
 for mode in ["ordinary","late_return","blocked","unknown"]:
  let p=startProcess(getAppFilename(),args=[mode],options={poParentStreams})
  let code=p.waitForExit();p.close();doAssert code==0,"mined craft inputs " & mode
 quit(0)
let mode=paramStr(1)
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
proc lua(s:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",s)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");setNames(1,"minecraft:air\nminecraft:diamond_pickaxe\nminecraft:diamond\nminecraft:stick\nminecraft:torch\nminecraft:chest");addFolk("Probe",7);step()
discard lua("caseMode='" & mode & "';productionUpdate=update;update=function() end;decide=function() return true end")
discard lua("""
inventory={{slot=0,item='stick',count=4},{slot=1,item='torch',count=4},{slot=2,item='diamond',count=2}}
chests={metals={x=1,y=64,z=1,items={}},tools={x=3,y=64,z=1,items={}}}
memory.set('requests',{{id=34,kind='craft',status='blocked',actor='other',recipient='other',retryAt=tick+100000,retryClock=wallClock()+5000,retryClockTick=tick+100000,outputs={{item='chest',count=1,delivered=0,ingredientReserve={stick=2,diamond=2}}}}})
memory.set('request_sequence',34);memory.set('fixture_clock',memory.get('requests')[1].retryClock)
""")
discard lua(Fixture)
discard lua("""
local slots={}
for _=1,3 do slots[#slots+1]={constraint={item='minecraft:diamond'},candidates={'minecraft:diamond'},remainders={}} end
for _=1,2 do slots[#slots+1]={constraint={item='minecraft:stick'},candidates={'minecraft:stick'},remainders={}} end
lookupRecipe=function(item,candidates)
 local found=false;for _,candidate in ipairs(candidates) do found=found or candidate=='diamond' end
 assert(found,'tagged recipe omitted the supported missing resource probe')
 return {complete=true,remainders_reported=true,registered_item=true,recipes=item=='diamond_pickaxe' and {{id='minecraft:diamond_pickaxe',type='minecraft:crafting',output_count=1,ingredients_complete=caseMode~='unknown',requires_crafting_table=true,slots=slots}} or {}}
end
local noAcquisition=goalSkills.metalCandidates({}, {},false)
for _,item in ipairs(noAcquisition) do assert(item~='diamond','tool-only probe pretended it could acquire diamonds') end
acquisitions=0;returned=false
craftRecipe=function(id,item,use)
 assert(item=='diamond_pickaxe' and id=='minecraft:diamond_pickaxe' and use.diamond==3 and use.stick==2)
 assert(returned,'craft started before its outstanding material return completed')
 assert(countItem('^diamond$')==5 and countItem('^stick$')==4)
 carry('diamond',-3);carry('stick',-2);carry(item,1);crafts[#crafts+1]=id;return true
end
goalSkills.acquireResource=function(r,o,raw,count,persist)
 assert(r.id==35 and r.kind=='craft' and r.recipient=='00000000-0000-0000-0000-000000000042')
 assert(o.item=='diamond_pickaxe' and o.count==1 and o.delivered==0)
 acquisitions=acquisitions+1
 if caseMode=='late_return' then assert(raw==nil and count==nil and o.metalAcquisition.returned==false)
 else assert(raw=='diamond' and count==3);carry('diamond',3) end
 o.metalAcquisition={step={item='diamond',count=3,harvested=3},returned=caseMode~='blocked'};persist(r)
 if caseMode=='blocked' then return false,'the same finite material route is blocked' end
 returned=true;return true
end
""")
heardPrivate("Probe",42,"FixtureOwner","Make one diamond pickaxe",Owner);step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"craft_items",payload:fixtureArguments("""{"items":[{"item":"diamond_pickaxe","count":1}],"malformed":0}""")));step()
if mode=="late_return":discard lua("local r=memory.get('requests');r[2].outputs[1].metalAcquisition={step={item='diamond',count=3,harvested=3},returned=false};memory.set('requests',r);carry('diamond',3)")
discard lua("update=productionUpdate")
for _ in 0..<500:
 step()
 if lua("local r=(memory.get('requests') or {})[2];return r and (r.status=='done' or r.status=='blocked') or false")=="true":break
echo lua("local r=memory.get('requests')[2];return caseMode..':status='..r.status..':acquire='..acquisitions..':crafts='..#crafts..':why='..tostring(r.error)")
let good=mode in ["ordinary","late_return"]
doAssert lua("local r=memory.get('requests')[2];return r.id==35 and r.kind=='craft' and r.actor=='" & Owner & "' and r.recipient=='" & Owner & "' and r.source.text=='Make one diamond pickaxe' and r.outputs[1].item=='diamond_pickaxe' and r.outputs[1].count==1 and memory.get('requests')[1].retryClock==memory.get('fixture_clock') and memory.get('__transfer')==nil and countItem('^torch$')==4")=="true","original accepted goal/private/custody changed"
if good:
 doAssert lua("memory.get('requests')[2].status=='done' and acquisitions==1 and #crafts==1 and chests.tools.items.diamond_pickaxe==1 and countItem('^stick$')==2 and countItem('^diamond$')==2")=="true","ordinary craft did not acquire/return/deliver its exact missing inputs"
else:
 doAssert lua("local s=memory.get('requests')[2].status;return (s=='blocked' or s=='unsupported') and #crafts==0 and (chests.tools.items.diamond_pickaxe or 0)==0")=="true","blocked or unknown input became success"
 if mode=="unknown":doAssert lua("acquisitions==0")=="true","unknown recipe caused mining"
 if mode=="blocked":doAssert lua("memory.get('requests')[2].outputs[1].preparationBlocker=='the same finite material route is blocked'")=="true"
if mode=="ordinary":
 doAssert lua("""
local r=memory.get('requests')[2]
local o={item='diamond_pickaxe',count=1,delivered=0,metalAcquisition={step={item='raw_gold',count=2,harvested=2},returned=true}}
local old=o.metalAcquisition
local ok=goalSkills.prepareMetalInputs(r,o,{missing={{accepted={diamond=true},count=3}}},{},function() end)
assert(ok and o.materialReceipts.raw_gold==old and old.returned and old.step.harvested==2 and o.metalAcquisition.step.item=='diamond')
return true
""")=="true","switching recipe ingredients lost completed material custody"
echo "PASS mined craft inputs ",mode,": same normal private craft, observed ingredient/owned return gate; controlled acquisition, not physical/main"
policy.shutdown()
