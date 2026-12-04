## Existing real-Lua terrain/path planner. Controlled block/path observations;
## no model, native walking or main-world acceptance.
import std/[os,strutils],bridge,policy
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
proc runCase(kind:string) =
  ## Start an isolated pasture policy with the selected terrain footprint.
  policy.start("");addFolk("Probe",7);step()
  discard lua("scenario='" & kind & "'")
  discard lua("""
update=function() tasks.step() end;survival.poll=function() end;decide=function() return true end
memory.set('settlement',{schema=1,buildings={},roads={}})
if scenario=='protected' then memory.set('settlement',{schema=1,buildings={human={state='built',footprint={x0=15,x1=18,z0=1,z1=14}}},roads={}}) end
local original={id=34,kind='mine_ore',status='blocked',count=4,retryClock=999999,target={x=-37,y=69,z=9}}
local r={id=36,kind='pasture',status='working',target={x=0,y=64,z=0},exact=false,source={key='intent:249'}}
memory.set('requests',{original,r})
storage.loadedIngredients=function() return {oak_log={count=64}} end
inspectInventory=function() return {items={}} end
queries=0;regions=0;mutations=0
regionBlocks=function(x0,y0,z0,x1,y1,z1)
 regions=regions+1
 if scenario=='unknown' then return nil end
 local out={}
 for x=x0,x1 do for z=z0,z1 do
  local flat
  if scenario=='outer' then flat=x>=-34 and x<=-18 and z>=27 and z<=43
  elseif scenario=='outside' then flat=x>=36 and x<=46 and z>=36 and z<=49
  else flat=(x>=6 and x<=16 and z>=1 and z<=14) or (x>=-3 and x<=3 and z>=-12 and z<=12) end
  local y=flat and 63 or 63+(x+z)%2
  if scenario=='ragged' and x==16 and z==14 then y=64 end
  if y>=y0 and y<=y1 then out[#out+1]={x=x,y=y,z=z,block='grass_block'} end
 end end
 return out
end
minecraftPath=function(x,z,tolerance,farm,y)
 queries=queries+1
 assert(x*x+z*z<=48*48,'candidate exceeded original-anchor native-distance bound')
 if scenario=='unreachable' then return nil,'unreachable' end
 return {reached=true,nodes={{x=x,y=y,z=z}}}
end
interactBlock=function() mutations=mutations+1;error('site search wrote to the world') end
task('pasture_footprint_observation',function()
 if scenario=='outer' then
  searchOK,searchWhy=pasture.plan(memory.get('requests')[2])
 else
  local air=function(n) return n==nil or n=='air' or n=='grass' end
  local ground=function(n) return n=='grass_block' end
  local shape=scenario~='legacy' and {x0=-4,x1=6,z0=-9,z1=4,origin={x=0,z=0},range=48} or nil
  local c=scenario=='outside' and 32 or 0
  sites=settlement.levelSites(c,c,63,air,ground,8,shape)
  searchOK=#sites>0
 end
 searchDone=true
end)
""")
  for i in 0..<5000:
    step()
    if lua("return tostring(searchDone)")=="true":break
  doAssert lua("return tostring(searchDone)")=="true","bounded search did not finish: " & kind
  discard lua("""
assert(mutations==0 and queries<=104 and regions<=118,'bounded observation contract changed')
local old=memory.get('requests')[1]
assert(old.id==34 and old.count==4 and old.retryClock==999999 and old.target.x==-37)
local r=memory.get('requests')[2]
assert(r.target.x==0 and r.target.y==64 and r.target.z==0 and r.source.key=='intent:249')
if scenario=='outer' then
 assert(searchOK,'old search missed actual full-size outlying plot')
 assert(r.pasture and #r.siteSurvey>5 and #r.siteSurvey<=13 and #r.pasture.cells==38)
 assert(r.pasture.x< -16 and r.pasture.z>16 and r.pasture.x^2+r.pasture.z^2<=48^2)
elseif scenario=='legacy' then
 assert(searchOK and #sites==8 and queries==8 and sites[1].x==0,'default building survey changed')
elseif scenario=='unknown' or scenario=='protected' or scenario=='outside' or scenario=='ragged' then
 assert(not searchOK and queries==0,'unknown/protected full footprint spent a path query')
elseif scenario=='unreachable' then
 assert(not searchOK and queries==1,'unreachable full-size plot was accepted or path budget spent on undersized windows')
else
 assert(searchOK and #sites==1 and sites[1].x==10 and sites[1].z==10 and queries==1,'tiny nearest windows consumed the full-footprint path budget')
end
""")
  echo "PASS full-footprint real Lua ",kind,"; paths=",lua("return tostring(queries)"),"; regions=",lua("return tostring(regions)")
  policy.shutdown()
if paramCount()>0:runCase(paramStr(1))
else:
  for kind in ["outer","shape","legacy","protected","unknown","unreachable","ragged","outside"]:runCase(kind)
