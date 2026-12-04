## Material eligibility must not widen the actual clear opening before ignition.
import std/[os,strutils],bridge,policy
let obstruction=if paramCount()>0:paramStr(1) else:"snow"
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
discard lua("obstruction='" & obstruction & "'")
discard lua("""
walks=0;uses=0;decide=function() return true end;survival.poll=function() end
local production=update;update=function() inventory={};production() end
goTo=function() walks=walks+1;return false end
use=function() uses=uses+1 end
inspectBlock=function(x,y,z)
 if x==1 or x==2 then if y>=65 and y<=67 then
   if obstruction=='unknown' then return nil,'controlled unavailable opening' end
   return {block=obstruction}
 end end
 return {block='obsidian'}
end
local r={id=38,kind='portal',portal={x=0,y=64,z=0,cells={}}}
for x=0,3 do for dy=0,4 do if x==0 or x==3 or dy==0 or dy==4 then
 r.portal.cells[#r.portal.cells+1]={x=x,y=64+dy,z=0,item='obsidian',placed=true}
end end end
local ok,why=portal.light(r)
assert(ok==false and why=='the portal opening changed; leaving it untouched')
assert(walks==0 and uses==0 and r.portal.lit==nil,'occupied/unknown opening spent ignition or began replacement work')
""")
policy.shutdown()
echo "PASS actual opening remains strict before ignition: ",obstruction
