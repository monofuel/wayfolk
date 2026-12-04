## Actual private dispatcher: completed pasture structure vs missing livestock,
## and default building jobs which really do include their own road.
## World observations are controlled; this is not physical road delivery.
import std/[os,strutils],bridge,policy,fixture_action
let scenario=if paramCount()>0:paramStr(1) else:"publish"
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
const Actor="11111111-1111-1111-1111-111111111111"
proc send(text,choice,details:string):string =
  ## Send the owner’s private request and return its pending conversation key.
  heardPrivate("Probe",42,"Alice",text,Actor);step()
  result=lua("local c=memory.get('pending_chats');return c[#c].key")
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result.replace("intent:","chat_route:"),choice:"task"));step()
  deliverFixtureAction(FixtureAction(folk:"Probe",key:result,choice:choice,payload:fixtureArguments(details)));step()
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7);step()
discard lua("scenario='" & scenario & "'")
discard lua("""
decide=function() return true end;survival.poll=function() end;say=function(s) lastSpeech=s end
interactBlock=function() error('metadata controls must not edit the world') end
memory.set('settlement',{schema=1,buildings={home={id='home',state='existing',entrance={x=0,y=64,z=0}},
 spare={id='spare',state='complete',entrance={x=-8,y=64,z=0}}},roads={}})
memory.set('request_sequence',34)
memory.set('requests',{{id=34,kind='mine_ore',status='blocked',actor='other-owner',recipient='other-owner',
 item='raw_iron',count=4,minedBlocks=0,yield={},stored={},original={raw_iron=2},source={key='intent:other'},
 target={x=20,y=64,z=0},blockedAt=tick,retryAt=tick+48000,retryClockTick=tick+48000,retryClock=wallClock()+2400}})
pasture.plan=function(r)
 r.buildingId='pasture_'..r.id
 r.pasture={x=8,y=64,z=10,cells={},enclosed=true,animals={},feed={wheat=8,wheat_seeds=8},search={cow={next=9}}}
 local s=settlement.get()
 if scenario~='missing' then
  s.buildings[r.buildingId]={id=r.buildingId,state='planned',purpose='existing shared enclosure',pastureRequest=scenario=='foreign' and 999 or r.id,entrance={x=8,y=64,z=1}}
  memory.set('settlement',s)
 end
 pasture.save(r);return true
end
pasture.prepare=function() return true end;pasture.exit=function() return true end;pasture.storeFeed=function() return true end
pasture.verify=function() return scenario~='changed','the observed enclosure changed' end
pasture.gather=function() return false,'no safely reachable free-roaming cow was seen during the retained local surface search' end
""")
let otherBefore=lua("local r=memory.get('requests')[1];return r.id..'/'..r.retryClock..'/'..r.original.raw_iron..'/'..r.target.x..'/'..r.source.key")
let pastureKey=send("Please build a pasture at 8, 64, 10.","build_pasture","{\"items\":[],\"name\":\"\"}")
for _ in 0..<30:step()
discard lua("""
local r=memory.get('requests')[2]
assert(r.id==35 and r.kind=='pasture' and r.status=='blocked' and r.pasture.enclosed and r.pasture.feed.wheat==8)
assert(r.actor=='11111111-1111-1111-1111-111111111111' and r.recipient==r.actor and not r.pasture.complete)
pastureClock=r.retryClock
tasks.cancel();memory.set('job',nil);update=function() end
if scenario=='guard' or scenario=='complete' then
 local s=settlement.get();s.buildings.pasture_35.state=scenario=='complete' and 'complete' or 'shell';memory.set('settlement',s)
end
if scenario=='publish' then assert(settlement.get().buildings.pasture_35.state=='shell','verified enclosure was not published as an existing structure before livestock completion') end
""")
var dest="pasture_35"
var count=2
if scenario=="default-building":
  dest="requested_store_36";count=3
  discard lua("""
local s=settlement.get();s.buildings.requested_store_36={id='requested_store_36',state='shell',entrance={x=12,y=64,z=0}};memory.set('settlement',s)
local rs=memory.get('requests');rs[#rs+1]={id=36,kind='storage_building',status='blocked',buildingId='requested_store_36',phase='connecting road',actor='11111111-1111-1111-1111-111111111111'};memory.set('requests',rs);memory.set('request_sequence',36)
""")
if scenario=="unknown":dest="unrecognized_place"
let roadKey=send("Please connect our base to "&dest&" with a usable road.","build_road","{\"items\":[],\"name\":\""&dest&"\"}")
if scenario in ["guard","publish","complete","duplicate"]:
  doAssert lua("local r=memory.get('requests')[3];return #memory.get('requests')==3 and r.kind=='road' and r.status=='queued' and r.destination=='pasture_35' and r.actor=='"&Actor&"' and r.recipient==r.actor and r.source.key=='"&roadKey&"'")=="true",
    "ordinary road request was swallowed by a livestock job that does not include road execution: " & lua("return tostring(lastSpeech)")
  if scenario=="duplicate":
    discard send("Please finish the road to pasture_35.","build_road","{\"items\":[],\"name\":\"pasture_35\"}")
    doAssert lua("#memory.get('requests')==3")=="true","duplicate road request enqueued twice"
  if scenario=="complete":doAssert lua("settlement.get().buildings.pasture_35.state=='complete'")=="true","complete registry entry was downgraded"
else:
  doAssert lua("#memory.get('requests')==" & $count)=="true","unready/unknown/default-building target fabricated an independent road"
  if scenario=="default-building":doAssert lua("lastSpeech:find('already includes its road',1,true)~=nil")=="true"
  else:doAssert lua("lastSpeech:find('already includes its road',1,true)==nil")=="true","false road-included promise remained"
discard lua("""
local r=memory.get('requests')[2]
assert(r.kind=='pasture' and r.status=='blocked' and r.retryClock==pastureClock and r.pasture.enclosed and not r.pasture.complete and r.pasture.search.cow.next==9)
assert(r.source.key~=nil and r.pasture.feed.wheat==8 and r.pasture.feed.wheat_seeds==8 and memory.get('__transfer')==nil)
""")
doAssert lua("local r=memory.get('requests')[1];return r.id..'/'..r.retryClock..'/'..r.original.raw_iron..'/'..r.target.x..'/'..r.source.key")==otherBefore,"unrelated mining contract/clock/custody changed"
echo "PASS normal private pasture structure/road boundary: ",scenario,"; source=",pastureKey
policy.shutdown()
