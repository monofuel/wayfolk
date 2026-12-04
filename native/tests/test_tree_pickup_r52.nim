## Controlled harvest-cloud counterexample; NOT the unrecorded R29 trajectory.
## The real Lua chopTree/collectDrops scheduler executes. Block breaking,
## movement and vanilla-sized pickup boxes are synthetic in this native case.
import std/strutils, bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
var ticks:int64
proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick,ticks)
  policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,-1.3)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
step()
discard lua("""
tasks.cancel()
survival.poll=function() end
survival.guard=function() end
say=function() end
pos={x=-1.3,y=64,z=0.5}
inv={{slot=0,item='stone_axe',count=1},{slot=1,item='dirt',count=8},
 {slot=2,item='oak_log',count=1},{slot=3,item='oak_log',count=2,custom=true}}
local fresh=nil
local west={item='oak_log',count=0,x=-3.1,y=64.2,z=0.5}
local east={item='oak_log',count=0,x=4.1,y=64.2,z=0.5}
local trunk={}
for y=64,70 do trunk[y]=true end
broken,walks,done,gained=0,{},false,nil
findBlocks=function()
 local rows={};for y=64,70 do if trunk[y] then rows[#rows+1]={x=0,y=y,z=0,block='oak_log'} end end;return rows
end
mineAt=function(x,y,z)
 assert(x==0 and z==0 and trunk[y],'unexpected synthetic harvest')
 assert(eyeDistance(x+0.5,y+0.5,z+0.5)<=REACH,'invented harvest reach')
 coroutine.yield()
 trunk[y]=nil;broken=broken+1
 if broken<=6 then west.count=west.count+1 else east.count=east.count+1 end
 return true
end
pillarSlot=function() return 1,'^dirt$' end
pillarStep=function()
 local y=pos.y;pos.y=y+1;me.y=pos.y;inv[2].count=inv[2].count-1
 coroutine.yield();return -2,y,0,'dirt'
end
pillarDown=function() pos.y=64;me.y=64;inv[2].count=8;coroutine.yield();return true end
goTo=function(x,z,radius)
 local d=math.sqrt((x-pos.x)^2+(z-pos.z)^2)
 if d<=(radius or 0)+0.001 then return true end
 walks[#walks+1]={from=pos.x,x=x,z=z}
 coroutine.yield()
 pos.x,pos.z=x,z;me.x,me.z=x,z
 return true
end
update=function()
 me.x,me.y,me.z,me.onGround=pos.x,pos.y,pos.z,true
 inventory,drops=inv,{}
 for _,drop in ipairs({west,east}) do
  if drop.count>0 then
   if math.abs(drop.x-pos.x)<=1.4 and math.abs(drop.z-pos.z)<=1.4 and drop.y>=pos.y-0.5 and drop.y<=pos.y+2.3 then
    if not fresh then fresh={slot=4,item='oak_log',count=0};inv[#inv+1]=fresh end
    fresh.count=fresh.count+drop.count;drop.count=0
   else drops[#drops+1]=drop end
  end
 end
 tasks.step()
end
remaining=function() return west.count+east.count end
newStock=function() return fresh and fresh.count or 0 end
task('controlled tree harvest',function() gained=chopTree(0,64,0);done=true;return true end)
""")
for _ in 0..<600:
  step()
  if lua("done")=="true":break
doAssert lua("done and broken==7")=="true","bounded synthetic harvest did not finish its seven real Lua targets"
doAssert lua("inv[1].item=='stone_axe' and inv[1].count==1 and inv[2].count==8 and inv[3].count==1 and inv[4].custom and inv[4].count==2")=="true",
  "pickup changed initial tools/filler/plain/custom stock"
echo "Controlled harvest cloud: broken=",lua("broken"),", collected=",lua("newStock()"),
  ", ground=",lua("remaining()"),", gained=",lua("gained"),", walks=",lua("#walks"),", finalX=",lua("pos.x")
doAssert lua("newStock()==7 and remaining()==0 and gained==7")=="true",
  "moving harvest radius abandoned a drop inside the original tree scope"
policy.shutdown()
echo "Tree-origin pickup scope passed (synthetic trajectory; original R29 cause unproved)."
