## Real Lua region/level-window/footprint selection; only block/path observations
## are controlled. This is not native walking or main-world acceptance.
import std/[os,strutils], bridge, policy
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
proc runCase(kind:string,expected:bool) =
  ## Exercise candidate search from the selected simulated pasture conditions.
  policy.start("");addFolk("Probe",7);step()
  discard lua("scenario='" & kind & "'")
  discard lua("""
update=function() tasks.step() end;survival.poll=function() end;decide=function() return true end
local r={id=36,kind='pasture',status='working',target={x=0,y=64,z=0},exact=scenario=='exact',source={key='intent:249'}}
memory.set('requests',{{id=34,kind='mine_ore',status='blocked',count=4,retryClock=999999,target={x=-37,y=69,z=9}},r})
memory.set('settlement',{schema=1,buildings={},roads={}})
if scenario=='protected' then memory.set('settlement',{schema=1,buildings={human={state='built',footprint={x0=18,x1=38,z0=-15,z1=15}}},roads={}}) end
storage.loadedIngredients=function() return {oak_log={count=64}} end
inspectInventory=function() return {items={}} end
queries=0;regions=0;mutations=0
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 regions=regions+1
 if scenario=='unloaded' then return nil end
 local out={}
 for x=x0,x1 do for z=z0,z1 do
  local flat=scenario=='base' or (x>=18 and x<=38 and z>=-15 and z<=15 and scenario~='absent')
  local y=flat and 63 or 63+(x+z)%2
  if y>=y0 and y<=y1 then out[#out+1]={x=x,y=y,z=z,block=(scenario=='unsafe' and flat) and 'water' or 'grass_block'} end
 end end
 return out
end
minecraftPath=function(x,z,tolerance,farm,y)
 queries=queries+1;assert(math.abs(x)<=48 and math.abs(z)<=48,'surface target exceeded unchanged native path range')
 if scenario=='path-blocked' then return nil,'unreachable' end
 return {reached=true,nodes={{x=x,y=y,z=z}}}
end
interactBlock=function() mutations=mutations+1;error('site search wrote to the world') end
task('pasture_site_observation',function()
 searchOK,searchWhy=pasture.plan(memory.get('requests')[2]);searchDone=true
end)
""")
  for i in 0..<2000:
    step()
    if lua("return tostring(searchDone)")=="true":break
  if lua("return tostring(searchDone)")!="true":
    while policy.pendingLogs()>0:echo policy.takeLog()
    echo "Fixture state: ",lua("return tostring(regions)..' regions, '..tostring(queries)..' paths, task='..tostring(tasks.current())..', paused='..tostring(jobs.paused)")
  doAssert lua("return tostring(searchDone)")=="true","bounded site search did not finish: " & kind
  discard lua("""
assert(mutations==0 and queries<=40,'site observation changed world or exhausted a new unbounded query allowance')
local original=memory.get('requests')[1];assert(original.id==34 and original.count==4 and original.retryClock==999999 and original.target.x==-37)
local request=memory.get('requests')[2];assert(request.target.x==0 and request.target.y==64 and request.target.z==0 and request.source.key=='intent:249')
if searchOK then
 assert(request.pasture and #request.pasture.cells==38 and request.pasture.wood=='oak')
 if scenario=='east' then assert(request.pasture.x>=22,'did not select the actually observed outlying flat site') end
end
""")
  doAssert lua("return tostring(searchOK)")== $expected,kind & " | " & lua("return tostring(searchWhy)")
  echo "PASS real-Lua pasture surface search ",kind," accepted=",expected," queries=",lua("return tostring(queries)")
  policy.shutdown()
runCase("east",true)
if paramCount()==0 or paramStr(1)!="baseline":
  runCase("base",true)
  for kind in ["protected","unsafe","exact","absent","path-blocked","unloaded"]:runCase(kind,false)
