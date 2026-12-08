## Visible geometry only; real Lua selector/guard, ordinary execution budgets.
## Actual private dispatcher, survival breaking and custody are separate GameTests.
import std/strutils, bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosX,0.5)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkPosZ,0.5)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("");addFolk("Probe",7)
var tick=1'i64
w.write(HeaderTick,tick);policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
discard lua("""
tasks.cancel();update=function() tasks.step() end;say=function() end
results={};registry={buildings={},roads={}}
settlement.get=function() return registry end
function scene()
 local s=Site.new();s.bounds={-5,61,-5,5,68,5}
 local filled=0
 for x=-5,5 do for y=61,68 do for z=-5,5 do
  s:set(x,y,z,'bedrock');filled=filled+1
  if filled%128==0 and coroutine.isyieldable() then coroutine.yield() end
 end end end
 s:set(0,64,0,'air');s:set(0,65,0,'air');s:set(1,65,0,'stone')
 s:set(2,65,0,'iron_ore')
 return s
end
local target={x=0.5,y=64,z=0.5}
task('prospect_checks',function()
 local s=scene();local p=mining.prospectSpot(s,target)
 assert(p and p.key=='1,65,0','visible stone face was not selected')
 results.visible=p.block=='stone' and p.aimY>65 and p.aimY<66
 results.noSite=mining.prospectSpot(nil,target)==nil
 -- Change only occluded resource identities: first access must stay identical.
 s:set(2,65,0,'stone');s:set(3,65,0,'diamond_ore')
 local q=mining.prospectSpot(s,target)
 results.noOracle=q and q.key==p.key and q.aimY==p.aimY
 results.attempted=mining.prospectSpot(s,target,{p.key})==nil
 registry={buildings={private={footprint={x0=1,x1=1,z0=0,z1=0,y0=64,y1=66}}},roads={}}
 results.protected=mining.prospectSpot(s,target)==nil
 registry={buildings={},roads={}}
 for _,name in ipairs({'water','lava','sand','gravel','torch','chest','oak_slab','oak_wall_sign'}) do
  local unsafe=scene();unsafe:set(2,65,0,name)
  results[name]=mining.prospectSpot(unsafe,target)==nil
 end
 local knownAir=scene();knownAir.cells['2,65,0']=nil
 results.knownAir=mining.prospectSpot(knownAir,target)~=nil
 local unknown=scene();unknown.bounds[4]=1
 results.unknown=mining.prospectSpot(unknown,target)==nil
 local floor=scene();floor:set(1,65,0,'bedrock');floor:set(0,63,0,'stone')
 results.floor=mining.prospectSpot(floor,target)==nil
 local ceiling=scene();ceiling:set(1,65,0,'bedrock');ceiling:set(0,66,0,'stone')
 results.ceiling=mining.prospectSpot(ceiling,target)==nil
 local partial=scene();partial:set(0,63,0,'stone_slab')
 results.support=mining.prospectSpot(partial,target)==nil
 local airborne=scene();me.onGround=false;results.airborne=mining.prospectSpot(airborne,target)==nil;me.onGround=true
 results.range=mining.prospectSpot(scene(),{x=-39,y=64,z=0.5})==nil
 results.rangeBoundary=mining.prospectSpot(scene(),{x=-38.5,y=64,z=0.5})~=nil
 results.depth=mining.prospectSpot(scene(),{x=0.5,y=40,z=0.5})==nil
 results.depthBoundary=mining.prospectSpot(scene(),{x=0.5,y=41,z=0.5})~=nil
 results.limits=mining.explore.hops==6 and mining.explore.range==40 and mining.explore.depth==24 and mining.explore.memory==24
 -- Preserve the original physical short-window counterexample: seeing ore
 -- through a head aperture does not make its dropped items reachable.
 local window=scene();window:set(1,65,0,'air');window:set(0,66,0,'air')
 local ore={x=2,y=65,z=0}
 results.pickupWindow=not mining.pickupApproach(window,ore)
 window:set(1,66,0,'air');window:set(2,66,0,'air')
 results.pickupConnected=mining.pickupApproach(window,ore)
 registry={buildings={workshop={footprint={x0=2,x1=2,z0=0,z1=0}}},roads={}}
 results.pickupProtected=not mining.pickupApproach(window,ore)
 registry={buildings={},roads={}}
 results.oreRange=not mining.pickupApproach(window,ore,{x=-38.5,y=64,z=0.5})
 results.oreRangeBoundary=mining.pickupApproach(window,ore,{x=-37.5,y=64,z=0.5})
 local high=scene();high:set(0,66,0,'air');high:set(1,65,0,'air');high:set(1,66,0,'iron_ore');high:set(1,67,0,'air')
 results.oreDepth=not mining.pickupApproach(high,{x=1,y=66,z=0},{x=0.5,y=41,z=0.5})
 results.oreDepthBoundary=mining.pickupApproach(high,{x=1,y=66,z=0},{x=0.5,y=42,z=0.5})
 window:set(2,64,0,'water')
 results.pickupFluid=not mining.pickupApproach(window,ore)
 -- Actual breakBlock must call the guard AFTER a checkpoint can displace it.
 local live=scene()
 blocks.name=function() return nil end
 results.nativeUnknown=not mining.prospectReady(p,target,live)
 blocks.name=function(dx,dy,dz) return live:get(math.floor(me.x)+dx,math.floor(me.y)+dy,math.floor(me.z)+dz) end
 local checkpoint=jobs.checkpoint
 local tool={slot=0,item='stone_pickaxe',count=1}
 inventory={tool};mining.carriedTool=function() return tool end;mining.hold=function() return true,0 end
 tools.carriedCondition=function() return 'healthy' end;storage.requestedOutstanding=function() return 0 end
 selectSlot=function() end;lookAt=function() end;lookingAt=function() return true end
 local swings=0;mine=function() swings=swings+1 end
 jobs.checkpoint=function() me.y=66 end
 local ok=mining.openProspect(p,target,live)
 results.displaced=not ok and swings==0
 me.y=64;jobs.checkpoint=function() live:set(2,65,0,'water') end
 ok=mining.openProspect(p,target,live)
 results.changedFluid=not ok and swings==0
 live=scene();jobs.checkpoint=function() registry={buildings={new={footprint={x0=1,x1=1,z0=0,z1=0,y0=64,y1=66}}},roads={}} end
 ok=mining.openProspect(p,target,live)
 results.changedProtection=not ok and swings==0
 jobs.checkpoint=checkpoint
 results.done=true
end)
""")
for i in 0..<1000:
  inc tick;w.write(HeaderTick,tick);policy.tick(w,a)
  if lua("results.done")=="true":break
doAssert lua("results.done")=="true","visible-face checks did not finish"
for name in ["visible","noSite","noOracle","attempted","protected","water","lava","sand","gravel","torch","chest","oak_slab","oak_wall_sign","knownAir","unknown","floor","ceiling","support","airborne","range","rangeBoundary","depth","depthBoundary","limits","pickupWindow","pickupConnected","pickupProtected","oreRange","oreRangeBoundary","oreDepth","oreDepthBoundary","pickupFluid","nativeUnknown","displaced","changedFluid","changedProtection"]:
  doAssert lua("results."&name)=="true","visible-face constraint failed: "&name
policy.shutdown()
echo "PASS visible-face geometry/unknown/hazard/protection/domain/guard controls; no physical or main-world claim."
