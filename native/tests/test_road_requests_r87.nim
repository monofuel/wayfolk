## Normal chat/event/action/receipt controls; interpretation is controlled.
## Actual production interpretation/world delivery is separately retained.
import std/[os,osproc,strutils], bridge, policy, fixture_action
if paramCount()==0:
  for name in ["public-complete","private-complete","public-coordinate","private-coordinate","invalid-model-coordinate","unknown-coordinate","ambiguous-coordinate","coordinate-error","multi-coordinate","multi-labeled","repeated-coordinate","typed-multi-coordinate","unknown-target","information","general-upkeep"]:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit();child.close()
    if code!=0:quit(code)
  quit(0)
let scenario=paramStr(1)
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
const Actor="00000000-0000-0000-0000-000000000042"
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("""
tasks.cancel();update=function() end;captures={};replies=0
decide=function(key,instructions,options,state) captures[key]={instructions=instructions,options=options,state=state};return true end
say=function(text) lastSpeech=text end;reply=function() replies=replies+1;return true end
interactBlock=function() error('queue controls must not edit the world') end
memory.set('settlement',{schema=1,buildings={home={id='home',purpose='our home',state='existing',entrance={x=0,y=64,z=0}},
 requested_store_7={id='requested_store_7',purpose='shared storage shed',state='complete',entrance={x=8,y=64,z=0}}},
 roads={existing={id='existing',destination='requested_store_7',state='complete',width=2,progress=16}}})
memory.set('request_sequence',34)
memory.set('requests',{{id=34,kind='mine_ore',status='blocked',actor='other-owner',recipient='other-owner',
 item='raw_iron',count=4,minedBlocks=0,yield={},stored={},original={raw_iron=2},
 target={x=20,y=64,z=0},blockedAt=tick,retryAt=tick+48000,retryClockTick=tick+48000,retryClock=wallClock()+2400}})
""")
let before=lua("local r=memory.get('requests')[1];return r.id..'/'..r.status..'/'..r.retryClock..'/'..r.original.raw_iron..'/'..r.target.x..'/'..r.count")
let text=case scenario
  of "information":"Is the path to the storage shed complete?"
  of "general-upkeep":"Please tend the farms and keep our base supplied."
  of "public-coordinate","private-coordinate","invalid-model-coordinate","ambiguous-coordinate":"Please mend the path to the shed entrance at 8, 64, 0."
  of "unknown-coordinate":"Please mend the path to the entrance at 99, 64, 0."
  of "coordinate-error":"Please mend the path to the entrance at 8, 64."
  of "multi-coordinate","typed-multi-coordinate":"Please mend the connection from 0, 64, 0 to 8, 64, 0."
  of "multi-labeled":"Please mend the connection from X=0 Y=64 Z=0 to X=8 Y=64 Z=0."
  of "repeated-coordinate":"Please mend the path to the entrance at 8, 64, 0, yes the entrance at 8, 64, 0."
  else:"Please inspect and mend the existing path to our shared storage shed."
if scenario=="ambiguous-coordinate":
  discard lua("local s=memory.get('settlement');s.buildings.other={id='other',purpose='another shed',state='complete',entrance={x=8,y=64,z=0}};memory.set('settlement',s)")
if scenario in ["private-complete","private-coordinate"]:heardPrivate("Probe",42,"Alice",text,Actor)
else:heard(42,"Alice",text,Actor)
step()
let key=lua("local p=memory.get('pending_chats');return p[#p].key")
if scenario=="information":
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"status"));step()
  doAssert lua("#memory.get('requests')==1 and replies==1 and tasks.current()==nil")=="true","information question started physical road work"
else:
  deliverFixtureAction(FixtureAction(folk:"Probe",key:key.replace("intent:","chat_route:"),choice:"task"));step()
  doAssert lua("captures['"&key&"'].options.build_road~=nil")=="true","complete recorded connection hid the existing physical road action"
  if scenario=="general-upkeep":
    deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"maintain_base"));step()
    doAssert lua("#memory.get('requests')==1 and memory.get('job')=='homestead'")=="true","generic farm upkeep was turned into a named road order"
  else:
    let dest=if scenario in ["unknown-target","invalid-model-coordinate"]:"unknown_building" elif scenario in ["public-coordinate","private-coordinate","unknown-coordinate","ambiguous-coordinate","multi-coordinate","multi-labeled","repeated-coordinate"]:"" else:"requested_store_7"
    deliverFixtureAction(FixtureAction(folk:"Probe",key:key,choice:"build_road",payload:fixtureArguments("{\"name\":\""&dest&"\",\"items\":[]}")));step()
    if scenario in ["unknown-target","unknown-coordinate","ambiguous-coordinate","coordinate-error","multi-coordinate","multi-labeled"]:
      doAssert lua("#memory.get('requests')==1 and memory.get('request_sequence')==34 and lastSpeech~=nil")=="true","unknown destination was invented or another construction started"
    else:
      doAssert lua("local r=memory.get('requests')[2];return #memory.get('requests')==2 and r.id==35 and r.kind=='road' and r.status=='queued' and r.destination=='requested_store_7' and r.actor=='"&Actor&"' and r.source.key=='"&key&"'")=="true","ordinary road request lost destination/actor/source or became another chore"
      let recipient=lua("memory.get('requests')[2].recipient")
      doAssert recipient==(if scenario in ["private-complete","private-coordinate"]:Actor else:""),"private/public route changed: "&recipient
      doAssert lua("settlement.get().buildings.requested_store_7.state=='complete' and settlement.get().roads.existing.width==2")=="true","acceptance forged a new building or physical road completion"
doAssert lua("local r=memory.get('requests')[1];return r.id..'/'..r.status..'/'..r.retryClock..'/'..r.original.raw_iron..'/'..r.target.x..'/'..r.count")==before,"other owner mining contract/deadline/custody changed"
echo "PASS normal road action/typed destination/privacy/isolation: ",scenario,"; controlled interpretation, no model/world acceptance claim."
policy.shutdown()
