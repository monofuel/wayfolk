## Existing bounded query queue and protected Lua result delivery, no world actions.
import std/[json,strutils], bridge, policy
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
discard lua("tasks.cancel();survival.poll=function() end;update=function() tasks.step() end")
while pendingQueries()>0:
  let q=takeQuery();queryResult(q.id,q.folk,"""{"ok":true,"items":[],"equipment":{},"hostiles":[]}""")
discard lua("memory.set('other_receipt',{id=34,count=4,status='blocked',retryClock=999999,recipient='other-owner'});task('livestock-read',function() local v=assert(inspectLivestock());assert(v.radius==24 and v.truncated==false and v.animals[1].uuid=='animal-id' and v.animals[1].named==true and v.animals[1].leashed==false and v.animals[1].visible==false);memory.set('read_done',true) end)")
step()
doAssert pendingQueries()==1
let q=takeQuery()
doAssert q.kind=="livestock" and q.name=="" and q.folk=="Probe"
queryResult(q.id,q.folk,$(%*{"ok":true,"radius":24,"truncated":false,"animals":[{"id":99,"uuid":"animal-id","type":"cow","named":true,"leashed":false,"visible":false}]}))
step()
doAssert lua("memory.get('read_done') and memory.get('other_receipt').retryClock==999999 and memory.get('__transfer')==nil")=="true"
discard lua("for i=1,64 do query.inventory() end")
doAssert pendingQueries()==64
doAssert evalLua("Probe","query.livestock()").startsWith("error:")
doAssert pendingQueries()==64
policy.shutdown()
echo "Livestock bounded query/result/privacy flags/queue limit passed; no physical or ownership claim."
