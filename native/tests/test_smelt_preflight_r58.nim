## Normal private acceptance + production executor over controlled containers.
## Not a real model/human trial; real furnace evidence is a separate GameTest.
import std/[strutils,os,osproc], bridge, policy, fixture_action
if paramCount()>0 and paramStr(1)=="all":
  for name in ["carried","named","reserved","split","metadata","empty","fuel","startup","tagged-output"]:
    let code=execCmd(quoteShell(getAppFilename())&" "&quoteShell(name))
    if code!=0:quit(code)
  quit(0)
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks=0'i64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks;w.write(HeaderTick,ticks);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("update=function() end;decide=function() return true end;say=function(text) lastReply=text end")
const Owner="00000000-0000-0000-0000-000000000042"
heardPrivate("Probe",42,"Alice","please smelt the iron",Owner);step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"smelt_iron"));step()
doAssert lua("local r=memory.get('requests')[1];return r.kind=='smelt_iron' and r.status=='queued' and r.recipient=='"&Owner&"'")=="true","normal private smelt request was not accepted"
discard lua("""
initialRequest=memory.get('requests')[1]
initialRequest.status='queued'
carriedStacks={{slot=0,item='raw_iron',count=8,custom=false}}
local destination={x=4,y=64,z=0};local far={x=100,y=64,z=0}
memory.set('storage',{metals={destination,far}});memory.set('house',{wood='oak'})
memory.set('furnace',{x=2,y=64,z=0})
memory.set('requests',{initialRequest,{id=2,kind='craft',status='parked',recipient='other-owner',outputs={{item='chest',count=1,delivered=0}}}})
memory.set('metal_batch',nil);memory.set('charcoal_batch',nil);memory.set('__transfer',nil)
memory.set('storage_capacity_needed',{});memory.set('storage_capacity_sources',{})
inputDeposited=0;fuelDeposited=0;ingotsCollected=0;ingotsStored=0;outputCount=0;farAttempts=0;fuelLoaded=true;allowLegacyCustom=false;customMoved=0;outputCustom=false
ensureFurnace=function() return memory.get('furnace') end
approachContainer=function(x) if x==100 then farAttempts=farAttempts+1;return false end;return true end
inspectInventory=function() local rows={};for _,s in ipairs(carriedStacks) do rows[#rows+1]={slot=s.slot,item=s.item,count=s.count,custom=s.custom} end;return {ok=true,items=rows} end
inspectBlock=function(x,y,z)
 if x==100 then return nil,'remote container unobserved' end
 if x==2 then
  local rows={}
  if fuelLoaded then rows[#rows+1]={slot=1,item='coal',count=1,custom=false} end
  if outputCount>0 then rows[#rows+1]={slot=2,item='iron_ingot',count=outputCount,custom=outputCustom} end
  return {block='furnace',containerSlots=3,items=rows}
 end
 return {block='chest',containerSlots=27,items={}}
end
interactBlock=function(kind,x,y,z,args)
 assert(kind=='transfer')
 local moved=0
 if args.direction=='deposit' then
  for _,s in ipairs(carriedStacks) do
   if s.item==args.item and (args.fromSlot==nil or s.slot==args.fromSlot) then
    local n=math.min(args.count-moved,s.count);assert(allowLegacyCustom or n==0 or not s.custom,'custom supplies were transferred');if s.custom then customMoved=customMoved+n end;s.count=s.count-n;moved=moved+n
    if x==2 and args.slot==0 then inputDeposited=inputDeposited+n;outputCount=outputCount+n
    elseif x==2 then assert(args.slot==1 and args.item=='coal');fuelDeposited=fuelDeposited+n
    else assert(args.item=='iron_ingot');ingotsStored=ingotsStored+n end
   end
  end
 else
  assert(x==2 and args.item=='iron_ingot');moved=math.min(args.count,outputCount);outputCount=outputCount-moved;ingotsCollected=ingotsCollected+moved
  local found=false
  for _,s in ipairs(carriedStacks) do if s.slot==5 then s.count=s.count+moved;found=true;break end end
  if not found then carriedStacks[#carriedStacks+1]={slot=5,item='iron_ingot',count=moved,custom=false} end
 end
 return {moved=moved}
end
update=function() inventory=carriedStacks;tasks.step() end
""")
let scenario=if paramCount()>0:paramStr(1) else:"carried"
case scenario
of "named","startup":
  discard lua("carriedStacks={{slot=0,item='raw_iron',count=2,custom=true},{slot=1,item='raw_iron',count=8,custom=false},{slot=2,item='iron_ingot',count=3,custom=true},{slot=3,item='iron_ingot',count=2,custom=false}};local r=memory.get('requests');r[2].status='blocked';r[2].retryAt=tick+10000;r[2].outputs={{item='iron_ingot',count=2,delivered=0}};memory.set('requests',r)")
  if scenario=="startup":discard lua("outputCount=1;allowLegacyCustom=true")
of "reserved":
  discard lua("carriedStacks={{slot=0,item='raw_iron',count=12,custom=false}};local r=memory.get('requests');r[2]={id=2,kind='mine_ore',status='blocked',retryAt=tick+10000,recipient='other-owner',item='raw_iron',family='iron',count=4,yield={raw_iron=4},stored={},original={},target={x=0,y=64,z=0}};memory.set('requests',r)")
of "split":
  discard lua("carriedStacks={{slot=0,item='raw_iron',count=3,custom=false},{slot=1,item='raw_iron',count=5,custom=false}}")
of "metadata": discard lua("inspectInventory=function() return nil,'inventory unavailable' end")
of "tagged-output": discard lua("outputCount=1;outputCustom=true")
of "empty": discard lua("carriedStacks={}")
of "fuel": discard lua("fuelLoaded=false;carriedStacks={{slot=0,item='raw_iron',count=8,custom=false},{slot=1,item='coal',count=1,custom=true},{slot=2,item='coal',count=1,custom=false}}")
of "carried": discard
else: quit "Unknown fixture case"
let otherBefore=lua("local r=memory.get('requests')[2];return r.id..'/'..r.kind..'/'..r.status..'/'..r.recipient..'/'..tostring(r.count)..'/'..tostring(r.yield and r.yield.raw_iron)..'/'..tostring(r.outputs and r.outputs[1].item)..'/'..tostring(r.outputs and r.outputs[1].delivered)")
discard lua("inventory=carriedStacks;jobs.start('request',{id=initialRequest.id})")
for i in 0..<240:
  step()
  if lua("tasks.current()==nil")=="true":break
let actual=lua("local r=memory.get('requests')[1];return 'status='..r.status..';delivered='..(r.delivered or 0)..';input='..inputDeposited..';stored='..ingotsStored..';customMoved='..customMoved..';reason='..tostring(r.error)")
echo scenario," iron + remote unknown: ",actual
if scenario=="startup":
  doAssert lua("customMoved==0 and carriedStacks[3].count==3 and countItem('^iron_ingot$')==5")=="true","startup output moved protected carried stock: "&actual
  doAssert lua("inputDeposited==8 and ingotsCollected==9 and ingotsStored==9 and memory.get('requests')[1].delivered==8")=="true","existing output was lost or credited as newly smelted: "&actual
elif scenario in ["metadata","empty","tagged-output"]:
  doAssert lua("inputDeposited==0 and ingotsCollected==0 and ingotsStored==0 and memory.get('requests')[1].status=='blocked'")=="true","unknown inputs were called zero/complete or consumed"
else:
  doAssert lua("inputDeposited==8 and ingotsCollected==8 and ingotsStored==8 and memory.get('requests')[1].delivered==8")=="true","known carried plain iron was refused before smelting: "&actual
  doAssert lua("memory.get('requests')[1].status=='blocked'")=="true","unknown remaining shared inputs were called fully processed"
if scenario=="named": doAssert lua("carriedStacks[1].count==2 and carriedStacks[3].count==3 and countItem('^iron_ingot$')==5")=="true","named/original reserved ingots changed"
if scenario=="reserved": doAssert lua("countItem('^raw_iron$')==4")=="true","other mining custody consumed"
if scenario=="fuel": doAssert lua("fuelDeposited==1 and carriedStacks[2].count==1")=="true","custom fuel consumed or plain fuel not loaded"
if scenario=="tagged-output":doAssert lua("outputCount==1 and countItem('^raw_iron$')==8")=="true","protected furnace output or carried input changed"
doAssert lua("memory.get('requests')[1].recipient=='"&Owner&"' and memory.get('__transfer')==nil")=="true","private route or transfer custody changed"
doAssert lua("local r=memory.get('requests')[2];return r.id..'/'..r.kind..'/'..r.status..'/'..r.recipient..'/'..tostring(r.count)..'/'..tostring(r.yield and r.yield.raw_iron)..'/'..tostring(r.outputs and r.outputs[1].item)..'/'..tostring(r.outputs and r.outputs[1].delivered)")==otherBefore,"other receipt changed"
policy.shutdown()
echo "PASS actual private smelt dispatcher: ",scenario,"; no physical/model/main-world claim."
