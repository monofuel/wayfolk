## Normal authenticated private route: explicit visit-and-return remains the
## same durable goal, separate from a build-only request. No provider calls.
import std/[strutils,os], bridge, policy, fixture_action
let mode=if paramCount()>0:paramStr(1) else:"complete"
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
policy.start("");addFolk("Probe",7);step()
proc setup() =
 ## Prepare the departure and arrival observations for the selected trip case.
 discard lua("tripMode='" & mode & "'")
 discard lua("""
survival.poll=function() end
say=function(s) memory.set('trip_speech',s) end
tripRequest=function() for _,r in ipairs(memory.get('requests') or {}) do if r.tripRequested then return r end end end
decide=function(key,instructions,actions)
 if key:match('^intent:') then memory.set('trip_offered',actions.visit_nether~=nil) end
 return true
end
inspectSurvival=function() return {dimension=memory.get('fixture_dim') or 'minecraft:overworld'} end
goTo=function(x,z,_,_,_,y)
 if tripMode=='blocked_exit' and inspectSurvival().dimension=='minecraft:the_nether' then return false end
 me.x,me.y,me.z=x,y,z;memory.set('fixture_pos',{x=x,y=y,z=z});return true
end
local production=update
update=function()
 local p=memory.get('fixture_pos');if p then me.x,me.y,me.z=p.x,p.y,p.z end;me.onGround=true
 production()
end
blocks.name=function() return 'air' end
Site.new=function() return {scan=function() return true end} end
mining.standable=function(_,_,y) return tripMode~='lower_exit' or y==(inspectSurvival().dimension=='minecraft:the_nether' and 63 or 64) end
findBlocks=function()
 if tripMode=='unknown' then return nil,'controlled unknown arrival observation' end
 local cells={};for x=0,1 do for y=0,2 do cells[#cells+1]={x=20+x,y=64+y,z=20} end end;return cells
end
portal.run=function(r)
 assert(tripMode~='reuse','reused lit frame was rebuilt or charged again')
 assert(inspectSurvival().dimension=='minecraft:overworld')
 r.portal={x=8,y=64,z=8,cells={},lit=true};r.buildingId='portal_'..r.id
 r.materials={obsidian={needed=14,used=14,fetched=14,baseline=2}}
 local registry=settlement.get();registry.buildings[r.buildingId]={state='planned'};memory.set('settlement',registry)
 portal.save(r);return true
end
portal.verify=function(r) return r.id==33 and r.portal.lit end
goalSkills.enterPortal=function(_,from)
 local actual=inspectSurvival().dimension;assert(actual==from,'wrong-dimension coordinates used')
 memory.set('fixture_crossings',(memory.get('fixture_crossings') or 0)+1)
 memory.set('fixture_dim',from=='minecraft:overworld' and 'minecraft:the_nether' or tripMode=='wrong_return' and 'minecraft:the_end' or 'minecraft:overworld')
 return true
end
""")
setup()
discard lua("""
memory.set('requests',{{id=34,kind='craft',status='blocked',blockedAt=tick,retryAt=tick+48000,retryClock=wallClock()+2400,retryClockTick=tick+48000,
 actor='22222222-2222-2222-2222-222222222222',recipient='22222222-2222-2222-2222-222222222222',
 outputs={{item='clock',count=1,delivered=0,ingredientReserve={gold_ingot=4}}}}})
memory.set('fixture_other_clock',memory.get('requests')[1].retryClock)
if tripMode=='reuse' then
 local r=memory.get('requests');r[2]={id=33,kind='portal',status='done',buildingId='portal_33',portal={x=8,y=64,z=8,lit=true},materials={obsidian={used=14,fetched=14}}};memory.set('requests',r)
end
""")
let text=if mode=="reuse":"Please visit the Nether and return." else:"Please visit the Nether and return to our base at 8, 64, 8."
heardPrivate("Probe",42,"Alice",text,"11111111-1111-1111-1111-111111111111");step()
let key=lua("memory.get('pending_chats')[1].key")
deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
doAssert lua("memory.get('trip_offered') or false")=="true","ordinary dispatcher offers no actual visit-and-return goal, only construction"
deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"visit_nether",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
var restored=false
var stopped=false
for _ in 0..<800:
 step()
 if mode=="stop" and not stopped and lua("local r=tripRequest();return r and r.trip and r.trip.stage=='cooldown' and r.trip.remaining<250 or false")=="true":
  heardPrivate("Probe",42,"Alice","Stop and wait here.","11111111-1111-1111-1111-111111111111");step()
  let stopKey=lua("local c=memory.get('pending_chats');return c[#c].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey.replace("intent:","chat_route:"),choice:"task"));step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:stopKey,choice:"stay",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
  let held=lua("tostring(tripRequest().trip.remaining)")
  for _ in 0..<20:step()
  doAssert lua("memory.get('mode')=='stay' and memory.get('fixture_crossings')==1 and tasks.current()==nil")=="true","owner stop continued the trip"
  doAssert lua("tostring(tripRequest().trip.remaining)")==held,"stopped work mutated its retained cooldown"
  heardPrivate("Probe",42,"Alice","Please resume the Nether visit and return to base at 8, 64, 8.","11111111-1111-1111-1111-111111111111");step()
  let resumeKey=lua("local c=memory.get('pending_chats');return c[#c].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:resumeKey.replace("intent:","chat_route:"),choice:"task"));step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:resumeKey,choice:"visit_nether",payload:fixtureArguments("{\"items\":[],\"name\":\"\"}")));step()
  doAssert lua("#memory.get('requests')==2 and memory.get('mode')=='idle'")=="true","resume duplicated or failed to release the same receipt"
  stopped=true
 if mode=="cold" and not restored and lua("local r=tripRequest();return r and r.trip and r.trip.stage=='cooldown' and r.trip.remaining<250 or false")=="true":
  policy.requestCheckpoint()
  for _ in 0..<20:
   step()
   if policy.checkpointsReady():break
  doAssert policy.checkpointsReady(),"trip did not reach its existing reload checkpoint"
  let remaining=lua("tripRequest().trip.remaining")
  let saved=policy.exportState();policy.shutdown();policy.start("");policy.importState(saved)
  while not restoreStep():discard
  setup()
  doAssert lua("tostring(tripRequest().trip.remaining)")==remaining
  restored=true
 if lua("local r=tripRequest();return r and (r.status=='done' or r.status=='blocked') or false")=="true":break
echo lua("local r=tripRequest();return r and (r.status..':'..tostring(r.error)..':stage='..tostring(r.trip and r.trip.stage)..':cross='..tostring(memory.get('fixture_crossings'))) or 'none'")
if lua("tripRequest()~=nil")!="true":echo lua("return tostring(memory.get('trip_speech'))..':'..tostring(((memory.get('pending_chats') or {})[1] or {}).validationError)")
doAssert lua("""
local r=tripRequest();local other=memory.get('requests')[1]
assert(r and r.kind=='portal' and r.tripRequested and r.target.y==64)
if tripMode=='reuse' then assert(r.target.x==0 and r.target.z==0 and r.locationSource=='current observed area','visit required a manual site despite the known portal')
else assert(r.target.x==8 and r.target.z==8) end
assert(r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and r.source.key)
assert(other.id==34 and other.retryClock==memory.get('fixture_other_clock') and other.outputs[1].ingredientReserve.gold_ingot==4)
if tripMode=='reuse' then
 assert(r.materials==nil and r.portal==nil and memory.get('requests')[2].materials.obsidian.used==14,'existing portal custody charged again')
else assert(r.materials.obsidian.used==14 and r.materials.obsidian.fetched==14 and r.materials.obsidian.baseline==2,'construction receipts clobbered by trip state') end
assert(not memory.get('__transfer'))
if tripMode=='complete' or tripMode=='cold' or tripMode=='lower_exit' or tripMode=='reuse' or tripMode=='stop' then
 assert(r.status=='done' and r.trip.entered and r.trip.returned and r.trip.stage=='complete' and memory.get('fixture_crossings')==2)
 assert(not goalSkills.portalTripPending())
else
 assert(r.status=='blocked' and r.retryAt>tick and r.trip.entered and not r.trip.returned and goalSkills.portalTripPending())
 assert(memory.get('fixture_crossings')==(tripMode=='wrong_return' and 2 or 1))
end
return true
""")=="true"
if mode=="cold":doAssert restored,"did not exercise actual checkpoint export/import during outside cooldown"
if mode=="stop":doAssert stopped,"did not exercise actual private Stop/resume during trip"
echo "PASS ordinary private durable visit-and-return; mode=",mode,"; controlled dimensions/movement, no physical/model/main claim"
policy.shutdown()
