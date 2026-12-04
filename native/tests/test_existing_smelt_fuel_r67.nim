## Normal private smelt executor with low-slot named fuel and usable plain fuel.
## Not a real model/human trial; real furnace evidence is a separate GameTest.
import std/[strutils,os,osproc], bridge, policy, fixture_action
if paramCount()>0 and paramStr(1)=="all":
  for name in ["partial-fuel","named-loaded","unknown-loaded","unusable-loaded","preloaded-fuel","existing-heat","empty-hot","cooked-legacy","cooked-short","cooked-custom"]:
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
sharedStacks={{slot=0,item='raw_iron',count=8,custom=false}};failSource=false;sharedCustomMoved=0
ensureFurnace=function() return memory.get('furnace') end
approachContainer=function(x) if x==100 then farAttempts=farAttempts+1;return false end;return true end
inspectInventory=function() local rows={};for _,s in ipairs(carriedStacks) do rows[#rows+1]={slot=s.slot,item=s.item,count=s.count,custom=s.custom} end;return {ok=true,items=rows} end
inspectBlock=function(x,y,z)
 if x==100 then return nil,'remote container unobserved' end
 if x==2 then
  local rows={}
  if loadedFuel and (not fuelClearAt or tick<fuelClearAt) then rows[#rows+1]=loadedFuel
  elseif fuelLoaded then rows[#rows+1]={slot=1,item='coal',count=1,custom=false} end
  if outputCount>0 then rows[#rows+1]={slot=2,item='iron_ingot',count=outputCount,custom=outputCustom} end
  return {block='furnace',containerSlots=3,items=rows,burnTicks=loadedBurn or 0,storedFuelTicks=loadedStored or 0}
 end
 return {block='chest',containerSlots=27,items=sharedStacks}
end
interactBlock=function(kind,x,y,z,args)
 assert(kind=='transfer')
 local moved=0
 if args.direction=='deposit' then
  for _,s in ipairs(carriedStacks) do
   if s.item==args.item and (args.fromSlot==nil or s.slot==args.fromSlot) then
    local n=math.min(args.count-moved,s.count);assert(allowLegacyCustom or n==0 or not s.custom,'custom supplies were transferred');if s.custom then customMoved=customMoved+n end;s.count=s.count-n;moved=moved+n
    if x==2 and args.slot==0 then inputDeposited=inputDeposited+n;if partialWaiting then pendingOutput=(pendingOutput or 0)+n else outputCount=outputCount+n end
    elseif x==2 then assert(args.slot==1 and (args.item=='coal' or args.item=='charcoal'));fuelDeposited=fuelDeposited+n;outputCount=outputCount+(pendingOutput or 0);pendingOutput=0
    else assert(args.item=='iron_ingot');ingotsStored=ingotsStored+n end
   end
  end
 else
  if x==4 then
   if failSource then return nil,'source changed before withdrawal' end
   if zeroSource then return {moved=0} end
   for _,s in ipairs(sharedStacks) do
    if s.item==args.item and (args.slot==nil or s.slot==args.slot) then
     local n=math.min(args.count-moved,s.count);s.count=s.count-n;moved=moved+n
     if s.custom then sharedCustomMoved=sharedCustomMoved+n end
     if n>0 then carriedStacks[#carriedStacks+1]={slot=6+#carriedStacks,item=args.item,count=n,custom=s.custom} end
    end
   end
   return {moved=moved}
  end
  assert(x==2 and args.item=='iron_ingot');moved=math.min(args.count,outputCount);outputCount=outputCount-moved;ingotsCollected=ingotsCollected+moved
  local found=false
  for _,s in ipairs(carriedStacks) do if s.slot==5 then s.count=s.count+moved;found=true;break end end
  if not found then carriedStacks[#carriedStacks+1]={slot=5,item='iron_ingot',count=moved,custom=false} end
 end
 return {moved=moved}
end
update=function() inventory=carriedStacks;tasks.step() end
""")
let scenario=if paramCount()>0:paramStr(1) else:"partial-fuel"
discard lua("carriedStacks={}")
case scenario
of "cooked-legacy": discard lua("fuelLoaded=false;loadedFuel={slot=1,item='bucket',count=1,custom=false};loadedBurn=100;outputCount=8;inputDeposited=8;sharedStacks[1].count=0;sharedStacks[2]={slot=1,item='coal',count=1,custom=false};memory.set('metal_batch',{furnace={x=2,y=64,z=0},input='raw_iron',output='iron_ingot',remaining=8,inputRemaining=0,fuel='coal',fuelRemaining=1,collected=0})")
of "cooked-short","cooked-custom":
  discard lua("fuelLoaded=false;loadedFuel={slot=1,item='bucket',count=1,custom=false};loadedBurn=100;outputCount=8;inputDeposited=8;sharedStacks[1].count=0;sharedStacks[2]={slot=1,item='coal',count=1,custom=false};memory.set('metal_batch',{furnace={x=2,y=64,z=0},input='raw_iron',output='iron_ingot',remaining=8,inputRemaining=0,fuel='coal',fuelRemaining=1,collected=0})")
  if scenario=="cooked-short":discard lua("outputCount=7")
  else:discard lua("outputCustom=true")
of "existing-heat": discard lua("fuelLoaded=false;loadedFuel={slot=1,item='bucket',count=1,custom=false};loadedBurn=5000;sharedStacks[2]={slot=1,item='coal',count=1,custom=false}")
of "empty-hot": discard lua("fuelLoaded=false;loadedBurn=5000;sharedStacks[2]={slot=1,item='coal',count=1,custom=false}")
of "partial-fuel": discard lua("fuelLoaded=false;partialWaiting=true;loadedFuel={slot=1,item='oak_planks',count=1,custom=false};fuelClearAt=tick+40;loadedBurn=200;loadedStored=300;sharedStacks[2]={slot=1,item='coal',count=1,custom=false}")
of "named-loaded": discard lua("fuelLoaded=false;loadedFuel={slot=1,item='coal',count=1,custom=true}")
of "unknown-loaded": discard lua("fuelLoaded=false;loadedFuel={slot=1,item='coal',count=1}")
of "unusable-loaded": discard lua("fuelLoaded=false;partialWaiting=true;loadedFuel={slot=1,item='dirt',count=1,custom=false};sharedStacks[2]={slot=1,item='coal',count=1,custom=false}")
of "named-fuel-source": discard lua("fuelLoaded=false;sharedStacks={{slot=0,item='raw_iron',count=8,custom=false},{slot=1,item='coal',count=1,custom=true},{slot=2,item='coal',count=1,custom=false}}")
of "named-charcoal-source": discard lua("fuelLoaded=false;sharedStacks={{slot=0,item='raw_iron',count=8,custom=false},{slot=1,item='coal',count=1,custom=true},{slot=2,item='charcoal',count=1,custom=true},{slot=3,item='charcoal',count=1,custom=false}}")
of "reserved-carried-fuel": discard lua("fuelLoaded=false;carriedStacks={{slot=0,item='coal',count=1,custom=false}};sharedStacks={{slot=0,item='raw_iron',count=8,custom=false},{slot=1,item='coal',count=1,custom=true},{slot=2,item='coal',count=1,custom=false}};local r=memory.get('requests');r[2].status='blocked';r[2].retryAt=100000;r[2].outputs[1].ingredientReserve={coal=1};memory.set('requests',r)")
of "preloaded-fuel": discard lua("sharedStacks={{slot=0,item='raw_iron',count=8,custom=false},{slot=1,item='coal',count=1,custom=true},{slot=2,item='coal',count=1,custom=false}}")
of "named-source": discard lua("sharedStacks={{slot=0,item='raw_iron',count=3,custom=true},{slot=1,item='raw_iron',count=8,custom=false}}")
of "unknown-first": discard lua("storage.sources=function() return {{x=100,y=64,z=0},{x=4,y=64,z=0}} end")
of "partial": discard lua("sharedStacks[1].count=3")
of "all-empty": discard lua("sharedStacks={};memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "empty-registry": discard lua("sharedStacks={};memory.set('storage',{});memory.set('shared_storage',nil)")
of "custom-only": discard lua("sharedStacks[1].custom=true;memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "metadata": discard lua("sharedStacks[1].custom=nil;memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "failed-source": discard lua("failSource=true")
of "zero-source": discard lua("zeroSource=true;memory.set('storage',{metals={{x=4,y=64,z=0}}})")
of "shared": discard
else: quit "Unknown fixture case"
let otherBefore=lua("local r=memory.get('requests')[2];return r.id..'/'..r.kind..'/'..r.status..'/'..r.recipient..'/'..tostring(r.count)..'/'..tostring(r.yield and r.yield.raw_iron)..'/'..tostring(r.outputs and r.outputs[1].item)..'/'..tostring(r.outputs and r.outputs[1].delivered)")
discard lua("inventory=carriedStacks;jobs.start('request',{id=initialRequest.id})")
for i in 0..<240:
  step()
  if lua("tasks.current()==nil")=="true":break
let actual=lua("local r=memory.get('requests')[1];return 'status='..r.status..';delivered='..(r.delivered or 0)..';input='..inputDeposited..';stored='..ingotsStored..';sharedCustomMoved='..sharedCustomMoved..';reason='..tostring(r.error)")
echo scenario," shared source: ",actual
if scenario in ["cooked-short","cooked-custom"]:
  doAssert lua("inputDeposited==8 and ingotsCollected==0 and ingotsStored==0 and fuelDeposited==0 and memory.get('requests')[1].status=='working' and memory.get('metal_batch').remaining==8")=="true","partial or custom output falsely completed the owned batch: "&actual
elif scenario in ["named-loaded","unknown-loaded"]:
  doAssert lua("inputDeposited==0 and ingotsStored==0 and fuelDeposited==0 and memory.get('requests')[1].status=='blocked' and memory.get('requests')[1].error:find('fuel',1,true) and memory.get('metal_batch')==nil")=="true",actual
elif scenario=="unusable-loaded":
  doAssert lua("inputDeposited==8 and ingotsStored==0 and fuelDeposited==0 and memory.get('requests')[1].status=='blocked' and memory.get('metal_batch').remaining==8 and memory.get('requests')[1].error:find('unusable fuel',1,true)~=nil")=="true",actual
elif scenario=="all-empty":
  doAssert lua("inputDeposited==0 and ingotsStored==0 and memory.get('requests')[1].status=='done'")=="true",actual
elif scenario in ["metadata","custom-only","failed-source","zero-source","empty-registry"]:
  doAssert lua("inputDeposited==0 and ingotsCollected==0 and ingotsStored==0 and memory.get('requests')[1].status=='blocked'")=="true","unknown inputs were called zero/complete or consumed"
else:
  let count=if scenario=="partial":3 else:8
  let expected = $count
  doAssert lua("inputDeposited==" & expected & " and ingotsCollected==" & expected & " and ingotsStored==" & expected & " and memory.get('requests')[1].delivered==" & expected)=="true","known shared plain iron was refused before smelting: "&actual
  doAssert lua("memory.get('requests')[1].status=='blocked'")=="true","unknown remaining shared inputs were called fully processed"
doAssert lua("sharedCustomMoved==0")=="true","named shared input moved: "&actual
if scenario=="reserved-carried-fuel":
  doAssert lua("countItem('^coal$')==1 and memory.get('requests')[2].outputs[1].ingredientReserve.coal==1")=="true","fuel ingredient reserve was consumed"
if scenario in ["named-loaded","unknown-loaded","unusable-loaded","cooked-short","cooked-custom"]:
  discard
elif scenario in ["existing-heat","empty-hot","cooked-legacy"]:
  doAssert lua("fuelDeposited==0 and sharedStacks[2].count==1")=="true","existing heat spent spare fuel"
  if scenario=="existing-heat":doAssert lua("loadedFuel.item=='bucket' and loadedFuel.count==1")=="true","bucket remainder changed"
  if scenario=="cooked-legacy":doAssert lua("loadedFuel.item=='bucket' and loadedFuel.count==1")=="true","legacy bucket remainder changed"
elif scenario=="preloaded-fuel":
  doAssert lua("fuelDeposited==0 and sharedStacks[3].count==1")=="true","loaded furnace fetched extra fuel"
else:
  doAssert lua("fuelDeposited==1")=="true","wrong bounded fuel amount"
if scenario=="empty-registry":doAssert lua("lastReply and lastReply:find('usable shared storage',1,true)~=nil")=="true","missing knowledge did not produce a practical storage blocker"
if scenario=="named-source":doAssert lua("sharedStacks[1].count==3")=="true","named shared input changed"
doAssert lua("memory.get('requests')[1].recipient=='"&Owner&"' and memory.get('__transfer')==nil")=="true","private route or transfer custody changed"
doAssert lua("local r=memory.get('requests')[2];return r.id..'/'..r.kind..'/'..r.status..'/'..r.recipient..'/'..tostring(r.count)..'/'..tostring(r.yield and r.yield.raw_iron)..'/'..tostring(r.outputs and r.outputs[1].item)..'/'..tostring(r.outputs and r.outputs[1].delivered)")==otherBefore,"other receipt changed"
policy.shutdown()
echo "PASS actual private smelt dispatcher: ",scenario,"; no physical/model/main-world claim."
