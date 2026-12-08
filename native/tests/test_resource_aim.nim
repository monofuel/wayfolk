## A reached cell's ideal center ray can differ from actual feet. The shared
## extractor must choose an actually clear standing pose before committing.
import std/strutils, bridge, policy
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
policy.start("")
w.write(HeaderFolkCount,1'i32);w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0);w.write(folkSlot(0)+FolkOnGround,1'u8)
addFolk("Probe",7);step()
discard lua("""
fixtureInv={{slot=0,item='obsidian',count=2,custom=false,damage=0,maxDamage=0},
 {slot=1,item='diamond_pickaxe',count=1,custom=false,damage=0,maxDamage=1561},
 {slot=2,item='obsidian',count=2,custom=true,damage=0,maxDamage=0}}
simX,simZ=.5,.5;fixtureBroken=false;fixtureMoves=0;fixtureBlockedLooks=0;fixtureLog=''
log=function(s) fixtureLog=fixtureLog..'\n'..s end
inspectInventory=function() return {items=fixtureInv} end
tools.observe=function() inventory=fixtureInv;return true end;tools.carried=function(s) return s end
Site.new=function() return {scan=function() return true end} end
findBlocks=function() return {{x=3,y=65,z=3}} end
inspectBlock=function() return {block=fixtureBroken and 'air' or 'obsidian',ore=false,oreDrops={'obsidian'},
 harvestTools={'diamond_pickaxe'},fluidAdjacent=false,fallingAbove=false,neighborsStable=true} end
mining.spots=function() return {{x=2,y=64,z=2,aimY=65.5},{x=3,y=64,z=2,aimY=65.5}} end
local targetRay={x=3,y=65,z=3,block='obsidian'}
local blockedRay={x=2,y=65,z=3,block='stone'}
lookAt=function(x,y,z)
 assert(x==3.5 and y==65.5 and z==3.5)
 if fixtureMoves==1 then fixtureBlockedLooks=fixtureBlockedLooks+1 end
end
mining.breakBlock=function(_,_,_,_,_,_,_,_,_,beforeSwing)
 assert(me.look==targetRay and fixtureMoves==2,'committed a target from the occluded actual standing pose')
 assert(beforeSwing(1),'the selected plain tool slot must be bound before the break')
 fixtureBroken=true;fixtureInv[2].damage=fixtureInv[2].damage+1;return true
end
mining.collect=function() assert(fixtureBroken);fixtureInv[1].count=3 end
local function move(x,z,_,_,_,y)
 assert(y==64);simX,simZ=x,z;me.x,me.y,me.z=x,y,z;fixtureMoves=fixtureMoves+1;return true
end
jobs.checkpoint=function() coroutine.yield() end
jobs.register('resource_aim',function()
 local r={origin={x=.5,y=64,z=.5}}
 local s={item='obsidian',count=1,patterns={'obsidian'}}
 local ok,why=goalSkills.extract(r,s,function() end,function(v) return v.block=='obsidian' end,function() return true end,move)
 memory.set('fixture_result',{ok=ok,why=why,step=s})
end)
update=function()
 inventory=fixtureInv;me.x,me.y,me.z,me.onGround=simX,64,simZ,true
 if fixtureMoves==2 then me.look=targetRay
 elseif tick%4==1 then me.look=targetRay
 elseif tick%4==3 then me.look=blockedRay
 else me.look=nil end
 tasks.step()
end
jobs.start('resource_aim',{})
""")
for _ in 0..<100:
  step()
  if lua("memory.get('fixture_result')~=nil")=="true":break
let result=lua("""
local r=memory.get('fixture_result')
return tostring(r and r.ok)..':'..fixtureMoves..':'..fixtureInv[2].damage..':'..fixtureLog
""")
doAssert lua("""
local r=memory.get('fixture_result')
return r and r.ok and r.step.breaks==1 and r.step.harvested==1 and not r.step.cut and fixtureMoves==2 and fixtureBlockedLooks==20 and
 fixtureInv[1].count==3 and fixtureInv[2].damage==1 and fixtureInv[3].count==2
""")=="true",result
doAssert lua("""
local oldInspect=inspectBlock
local r={origin={x=.5,y=64,z=.5},reservedBlocks={['3,65,3']=true}}
inspectBlock=function() error('must not inspect or mine the accepted structure as a resource') end
local ok,_,kind=goalSkills.extract(r,{item='obsidian',count=1,patterns={'obsidian'}},function() end,function() return true end,function() return true end)
assert(not ok and kind=='source_missing')
inspectBlock=function() return {block='obsidian',fluidAdjacent=false,fallingAbove=false,neighborsStable=true} end
local s={item='obsidian',count=1,cut={x=3,y=65,z=3,block='obsidian',stage='breaking',marker='preserve pending'}}
local _,why=goalSkills.extract(r,s,function() end,function() return true end,function() return true end)
assert(why=='the retained mining block belongs to the accepted structure' and s.cut.marker=='preserve pending' and s.harvested==0)
inspectBlock=oldInspect
return fixtureInv[1].count==3 and fixtureInv[2].damage==1 and fixtureInv[3].count==2
""")=="true"
doAssert lua("""
local candidate={x=45,y=65,z=3}
local request={origin={x=.5,y=64,z=.5}}
local step={mineOrigin={x=6.5,y=64,z=3.5}}
local function eligible() return nativeResourceCandidateEligible(request,step,candidate,96,96,40,24) end
assert(eligible(),'a candidate past the former local observation window is still within the accepted domain')
step.mineOrigin.x=5
assert(not eligible(),'the retained mine domain uses the actual block center')
step.mineOrigin.x=6.5
request.travel={nodes={base={x=45.5,y=66,z=3.5}}}
assert(not eligible(),'a reached route supports feet above the candidate')
request.travel=nil
request.origin.x=-60
assert(not eligible(),'the wider accepted origin still bounds this specific trip')
request.origin.x=.5
assert(eligible())
local seen={block='obsidian',fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
assert(nativeResourceFace(seen,true,'obsidian'))
local unknown,why=nativeResourceFace(nil,true,'obsidian')
assert(not unknown and why==nil)
seen.block='crying_obsidian'
local changed,reason=nativeResourceFace(seen,true,'obsidian')
assert(not changed and reason==nil)
seen.fluidAdjacent=true
local wet,issue=nativeResourceFace(seen,true)
assert(not wet and issue=='fluid beside it')
return true
""")=="true"
policy.shutdown()
echo "PASS shared extraction: rejected occluded actual pose, used next existing standing cell, exact one break/pickup/tool use"
