## Real Lua goTo/jobs/checkpoints with synthetic path replies and movement.
## This proves bounded replan control flow, NOT physical path acceptance.
import std/[json, os, osproc, strutils], bridge, policy
const Cases=["endpoint_once","endpoint_only","endpoint_repeat","endpoint_expired","query_expired","node_once","unchanged",
  "partial_leg","partial_repeat","partial_expired","stationary"]
if paramCount()==0:
  for name in Cases:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit()
    child.close()
    doAssert code==0,"endpoint scenario failed: " & name
  quit(0)
let scenario=paramStr(1)
doAssert scenario in Cases
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
  while policy.pendingQueries()>0:
    let q=policy.takeQuery()
    if q.kind=="survival":
      policy.queryResult(q.id,q.folk,$(%*{"ok":true,"health":20,"maxHealth":20,"food":20,"equipment":{},"hostiles":[]}))
      continue
    doAssert q.kind=="path","unexpected endpoint query: " & q.kind
    discard lua("queries=queries+1;lastQueryTick=tick")
    let x=if scenario.startsWith("partial") or scenario=="stationary":8.5 else:2.5
    policy.queryResult(q.id,q.folk,$(%*{"ok":true,"reached":true,"nodes":[{"x":x,"y":64,"z":0.5}]}))
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkHealth,20'f32)
w.write(folkSlot(0)+FolkOnGround,1'u8)
setNames(1,"minecraft:air\nminecraft:stone\nminecraft:raw_iron")
policy.start(if paramCount()>1:paramStr(2) else:"")
addFolk("Probe",7)
step()
discard lua("scenario='" & scenario & "'")
discard lua("""
tasks.cancel()
queries,displacements,walks=0,0,0
pos={x=0.5,y=64,z=0.5}
if scenario=='endpoint_only' then pos.x=2.5 end
local function position(x,z)
 pos.x,pos.z=x,z
 me.x,me.y,me.z,me.onGround=x,64,z,true
end
blocks.name=function(dx,dy,dz) return dy<0 and 'stone' or 'air' end
local partial=scenario:match('^partial')~=nil or scenario=='stationary'
local lastMoveQuery=0
if partial then stepAlong=function() return false end end
walkTo=function(x,z)
 walks=walks+1
 if partial and (scenario~='partial_leg' or queries==1) then
  if scenario~='stationary' and queries~=lastMoveQuery then
   lastMoveQuery=queries;position(pos.x+1.3,z)
   if scenario=='partial_expired' then for _=1,130 do coroutine.yield() end end
  end
  return false
 end
 position(x,z);return true
end
memory.set('requests',{{id=77,kind='mine_ore',status='working',count=4,minedBlocks=0,
 yield={},stored={},original={raw_iron=3},recipient='private-owner'},
 {id=78,kind='craft',status='done',outputs={{item='torch',count=4,delivered=4}},recipient='private-other'}})
survival.guard=function()
 local job=memory.get('__job')
 local p=job and job.progress
 local queryPhase=p and scenario=='query_expired' and p.phase=='Minecraft pathfinding'
 if not p or (p.phase~='moving' and not queryPhase) then return end
 local endpoint=p.target.x==2.8
 local trigger=scenario=='node_once' and not endpoint and displacements==0 or
   (scenario=='endpoint_once' or scenario=='endpoint_only') and endpoint and displacements==0 or
   scenario=='endpoint_repeat' and endpoint or
   scenario=='endpoint_expired' and endpoint and displacements==0 or
   queryPhase and displacements==0
 if trigger then
  displacements=displacements+1;position(0.5,4.5)
  if scenario=='endpoint_expired' or scenario=='query_expired' then
   for _=1,130 do coroutine.yield() end
  end
 end
end
jobs.register('endpoint_probe',function(payload)
 assert(payload.id==77)
 walkStarted=tick
 return goTo(partial and 8.8 or 2.8,0.5,0.1,120,nil,64)
end)
local started=false
update=function()
 position(pos.x,pos.z)
 if not started then started=true;jobs.start('endpoint_probe',{id=77}) end
 tasks.step()
end
on_task_done=function(name,ok,result,payload)
 done,reason=ok,result
 assert(payload.id==77,'checkpoint lost its owned payload')
end
""")
for _ in 0..<160:
  step()
  if lua("done~=nil")=="true":break
doAssert lua("done~=nil")=="true","endpoint did not return control within its unchanged deadline"
if scenario in ["endpoint_expired","query_expired"]:
  let expected=if scenario=="endpoint_expired":1 else:0
  doAssert lua("done==false and queries==" & $expected & " and displacements==1 and tick>=walkStarted+120 and (lastQueryTick or 0)<walkStarted+120")=="true",
    "expired common deadline allowed another path query: " & lua("return tostring(done)..'/'..queries..'/'..tostring(lastQueryTick)..'/'..walkStarted..'/'..tick")
elif scenario=="endpoint_repeat":
  doAssert lua("done==false and queries==3 and displacements==3")=="true","repeated displacement exceeded bounded path attempts or claimed arrival"
elif scenario=="partial_leg":
  doAssert lua("done==true and queries==2 and math.abs(pos.x-8.8)<=0.1")=="true",
    "partial movement did not request another path: " & lua("return tostring(done)..'/'..queries..'/'..pos.x")
elif scenario=="partial_repeat":
  doAssert lua("done==false and queries==3 and pos.x>3")=="true","partial movement exceeded the original path limit"
elif scenario in ["partial_expired","stationary"]:
  doAssert lua("done==false and queries==1")=="true","expiry or stationary blockage started another query"
else:
  doAssert lua("done==true and math.abs(pos.x-2.8)<=0.1 and math.abs(pos.z-0.5)<=0.1")=="true",
    "endpoint checkpoint movement lost replan control: " & lua("return tostring(done)..'/'..queries..'/'..displacements")
  let expected=if scenario=="unchanged":1 else:2
  doAssert lua("queries==" & $expected)=="true","successful travel did not use the expected actual path requests"
doAssert lua("local r=memory.get('requests');return #r==2 and r[1].id==77 and r[1].count==4 and r[1].original.raw_iron==3 and next(r[1].yield)==nil and next(r[1].stored)==nil and r[1].recipient=='private-owner' and r[2].outputs[1].delivered==4 and r[2].recipient=='private-other'")=="true","replanning changed an unrelated request or receipt"
echo "Synthetic actual goTo endpoint checkpoint case passed: ",scenario
policy.shutdown()
