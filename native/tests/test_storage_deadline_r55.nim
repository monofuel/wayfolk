## Real approachBuilding/approachContainer/goTo/task checkpoints, synthetic
## path replies, movement and container aiming. No physical arrival claim.
import std/[json,os,osproc,strutils], bridge, policy
const Cases=["checkpoint_expired","aim_expired","normal","unbudgeted","two_buildings",
  "label_occluded","above_occluded","wrong_container","upper_access"]
if paramCount()==0:
  for name in Cases:
    let child=startProcess(getAppFilename(),args=[name],options={poParentStreams})
    let code=child.waitForExit()
    child.close()
    doAssert code==0,"storage deadline case failed: " & name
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
    else:
      doAssert q.kind=="path","unexpected storage query: " & q.kind
      discard lua("queries=queries+1;lastQueryTick=tick")
      let target=parseJson(q.name)
      policy.queryResult(q.id,q.folk,$(%*{"ok":true,"reached":true,"nodes":[{"x":target["x"],"y":64,"z":target["z"]}]}))
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkHealth,20'f32)
w.write(folkSlot(0)+FolkOnGround,1'u8)
setNames(1,"minecraft:air\nminecraft:stone\nminecraft:oak_log")
policy.start("")
addFolk("Probe",7)
step()
discard lua("scenario='" & scenario & "'")
discard lua("""
tasks.cancel();queries,recoveries,aimCalls=0,0,0
pos={x=0.5,y=64,z=0.5}
if scenario=='aim_expired' or scenario=='unbudgeted' or scenario:match('_occluded$') or scenario=='wrong_container' or scenario=='upper_access' then pos.x,pos.z=12.5,2.5 end
if scenario=='two_buildings' or scenario=='checkpoint_expired' then pos.x,pos.z=1.5,1.5 end
local function position(x,z)
 pos.x,pos.z=x,z
 me.x,me.y,me.z,me.onGround=x,64,z,true
 me.container={}
 me.look=lastLook
end
blocks.name=function(dx,dy,dz) return dy<0 and 'stone' or 'air' end
walkTo=function(x,z) position(x,z);return true end
if scenario:match('_occluded$') or scenario=='wrong_container' then
 lookAt=function(x,y,z)
  firstAimY=firstAimY or y;lastAimY=y
  if scenario=='wrong_container' then lastLook={x=13,y=64,z=2,block='chest'}
  elseif y<64.3 then lastLook={x=12,y=64,z=2,block='chest'}
  elseif scenario=='label_occluded' then lastLook={x=12,y=64,z=3,block='oak_wall_sign'}
  else lastLook={x=12,y=65,z=2,block='chest'} end
  me.look=lastLook
 end
end
lookingAt=function(x,y,z)
 aimCalls=aimCalls+1;lastAimTick=tick
 if scenario=='upper_access' then return pos.x>=13.4 and me.y==64 end
 if scenario:match('_occluded$') or scenario=='wrong_container' then
  return me.look and me.look.x==x and me.look.y==y and me.look.z==z
 end
 return (scenario~='aim_expired' and scenario~='unbudgeted') or tick>=walkStarted+5
end
local buildings={target={footprint={x0=10,x1=14,z0=0,z1=4},entrance={x=9,y=64,z=2}}}
if scenario=='two_buildings' or scenario=='checkpoint_expired' then buildings.current={footprint={x0=0,x1=4,z0=0,z1=4},entrance={x=5,y=64,z=2}} end
if scenario=='aim_expired' or scenario=='unbudgeted' or scenario:match('_occluded$') or scenario=='wrong_container' or scenario=='upper_access' then buildings={} end
memory.set('settlement',{schema=1,buildings=buildings,roads={}})
memory.set('requests',{{id=77,kind='wood',status='working',recipient='private-owner',
 wood={original={oak_log=3},yield={oak_log=4},stored={oak_log=1}}},
 {id=78,kind='craft',status='queued',recipient='private-other',outputs={{item='chest',count=2,delivered=1}}}})
survival.guard=function()
 local j=memory.get('__job');local p=j and j.progress
 if scenario=='checkpoint_expired' and p and p.phase=='Minecraft pathfinding' and recoveries<2 then
  recoveries=recoveries+1
  -- Each recovery is below the old per-leg400/600 allowance, but their
  -- combined650 ticks exhaust the actual supplied wood approach budget600.
  local spent=recoveries==1 and 300 or 350
  for _=1,spent do coroutine.yield() end
  position(2.5,recoveries==1 and 1.5 or 3.5)
 end
end
jobs.register('storage_deadline_probe',function(payload)
 assert(payload.id==77)
 walkStarted=tick
 local budget=scenario=='aim_expired' and 3 or scenario=='checkpoint_expired' and 600 or 120
 -- Lua's and/or expression cannot represent the intended nil branch.
 if scenario=='unbudgeted' then budget=nil end
 deadline=budget and tick+budget
 return approachContainer(12,scenario=='upper_access' and 65 or 64,2,budget)
end)
local started=false
update=function()
 position(pos.x,pos.z)
 if not started then started=true;jobs.start('storage_deadline_probe',{id=77}) end
 tasks.step()
end
on_task_done=function(name,ok,result,payload)
 done,reason=ok,result
 finishedGrounded=me.onGround
 assert(payload.id==77,'lost the original private request payload')
end
""")
for _ in 0..<1000:
  step()
  if lua("done~=nil")=="true":break
doAssert lua("done~=nil")=="true","storage approach failed to return control"
echo "Storage deadline ",scenario,": ",lua("return 'done='..tostring(done)..',queries='..queries..',lastQuery='..tostring(lastQueryTick)..',lastAim='..tostring(lastAimTick)..',start='..walkStarted..',end='..tick..',deadline='..tostring(deadline)")
if scenario=="checkpoint_expired":
  doAssert lua("done==false and queries==1 and recoveries==2 and lastQueryTick<deadline")=="true","storage deadline was renewed after the doorway checkpoint exhausted it"
elif scenario=="aim_expired":
  doAssert lua("done==false and tick<=deadline and (lastAimTick or 0)<deadline")=="true","storage deadline was renewed while aiming at the container"
elif scenario=="wrong_container":
  doAssert lua("done==false")=="true","a neighbouring chest was mistaken for the requested container"
else:
  # evalLua refreshes me from the unchanged synthetic host frame. Observe the
  # synthetic movement state and grounding saved by the completion callback,
  # just as the retained endpoint fixture observes pos rather than re-read me.
  doAssert lua("done==true and finishedGrounded and math.sqrt((pos.x-12.5)^2+(pos.z-2.5)^2)<=2.5")=="true","ordinary storage approach stopped working"
  if scenario=="two_buildings":doAssert lua("queries==4")=="true","ordinary exit/entry did not preserve all four doorway legs"
  if scenario=="unbudgeted":doAssert lua("deadline==nil and tick==walkStarted+5")=="true","unbudgeted aiming allowance changed"
  if scenario.endsWith("_occluded"):
    doAssert lua("firstAimY==64.5 and lastAimY==64.15 and lastAimTick<deadline")=="true","container fallback lost the preferred centre or original deadline"
doAssert lua("local r=memory.get('requests');return #r==2 and r[1].id==77 and r[1].wood.original.oak_log==3 and r[1].wood.yield.oak_log==4 and r[1].wood.stored.oak_log==1 and r[1].recipient=='private-owner' and r[2].id==78 and r[2].outputs[1].count==2 and r[2].outputs[1].delivered==1 and r[2].recipient=='private-other' and memory.get('__transfer')==nil")=="true","storage approach changed owned or unrelated request custody"
policy.shutdown()
echo "Synthetic storage approach deadline case passed: ",scenario
