## Tight descending passages reveal new survey layers before the ordinary
## horizontal spacing threshold. Synthetic block observations, real Lua
## reachability/frontier code, normal instruction/time limits, no model calls.
import std/[os, strutils], bridge, policy

var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
var ticks: int64

proc step() =
  ## Advance one deterministic tick using the fixture's current world snapshot.
  inc ticks
  w.write(HeaderTick, ticks)
  policy.tick(w, a)

proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = evalLua("Probe", code)
  doAssert not result.startsWith("error:"), result

w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0)+FolkEntityId, 7'i32)
w.write(folkSlot(0)+FolkPosX, 0.5)
w.write(folkSlot(0)+FolkPosY, 70.0)
w.write(folkSlot(0)+FolkPosZ, 0.5)
w.write(folkSlot(0)+FolkHealth, 20'f32)
w.write(folkSlot(0)+FolkOnGround, 1'u8)
policy.start(if paramCount() > 0: paramStr(1) else: "")
addFolk("Probe", 7)
step()
discard lua("""
update=function() end
say=function() end
results={done=false}
function newScene()
 local site=Site.new()
 site.bounds={-8,66,-8,8,75,8}
 for x=-8,8 do for y=66,75 do for z=-8,8 do site:set(x,y,z,'stone') end end end
 for x=-8,8 do site:set(x,70,0,'air');site:set(x,71,0,'air') end
 for i=1,3 do for y=70-i,72-i do site:set(i,y,1,'air') end end
 return site
end
local function first(list) return list[1] end
local function deep(list)
 for _,c in ipairs(list) do if c.y<70 then return true end end
 return false
end
update=function() tasks.step() end
task('frontier_regression',function()
 local site=newScene()
 local target={x=0,y=70,z=0}
 local empty={buildings={},roads={}}
 local explore={visited={target},blocked={}}
 local previousReach=nativeReachablePassages
 local entered=tick
 local searched
 nativeReachablePassages=function(...)
   searched=tick
   return previousReach(...)
 end
 local reach=mining.reachable(site)
 nativeReachablePassages=previousReach
 results.freshTick=searched and searched>entered
 assert(reach['3,67,1'],'connected descending stair was not reachable')
 local list=mining.frontiers(site,reach,explore,target,empty)
 local top=first(list)
 results.tight=top and top.x==3 and top.y==67 and top.z==1
 results.first=top and top.key or 'none'

 -- The same floor was already surveyed: no new lower coverage and no
 -- exception to ordinary spacing. This also covers persisted visited state.
 explore.visited={target,{x=3,y=67,z=1}}
 local visited=mining.frontiers(site,reach,explore,target,empty)
 results.visited=not deep(visited) and first(visited) and first(visited).y==70
 explore.visited={target,{x=-8,y=66,z=-8}}
 results.history=not deep(mining.frontiers(site,reach,explore,target,empty))

 -- Failed approaches remain excluded even when they would reveal lower
 -- layers. Both staircase edge cells are within the existing two-block radius.
 explore.visited={target};explore.blocked={{x=3,y=67,z=1}}
 local blocked=mining.frontiers(site,reach,explore,target,empty)
 results.blocked=not deep(blocked) and first(blocked) and first(blocked).y==70
 explore.blocked={}

 -- A real registered footprint still excludes its columns; descending
 -- preference cannot bypass protection. The other end of the surface remains.
 local protected={buildings={fixture={footprint={x0=1,x1=3,z0=1,z1=1,y0=66,y1=72}}},roads={}}
 local safe=mining.frontiers(site,reach,explore,target,protected)
 results.protected=not deep(safe) and first(safe)~=nil

 -- Fluid beside the deepest step makes it unstandable before ranking.
 -- The next shallower connected layer is still useful and may be selected.
 local wet=newScene();wet:set(4,67,1,'water')
 local wetReach=mining.reachable(wet)
 local dry=mining.frontiers(wet,wetReach,explore,target,empty)
 results.fluid=wetReach['3,67,1']==nil and first(dry) and first(dry).y==68

 -- Filling the middle foot cell disconnects the deep step. No frontier
 -- score can invent a two-block drop through solid/unobserved terrain.
 local gap=newScene();gap:set(2,68,1,'stone')
 local gapReach=mining.reachable(gap)
 results.disconnected=gapReach['3,67,1']==nil and not deep(mining.frontiers(gap,gapReach,explore,target,empty))
 results.unknown=not mining.standable(gap,9,70,0)

 results.range=#mining.frontiers(site,reach,explore,{x=100,y=70,z=0},empty)==0
 results.depth=#mining.frontiers(site,reach,explore,{x=0,y=100,z=0},empty)==0
 results.limits=mining.explore.hops==6 and mining.explore.range==40 and mining.explore.depth==24 and
  mining.explore.spacing==5 and mining.explore.tries==2 and mining.explore.frontiers==2
 results.done=true
end)
""")
for _ in 0..3000:
  step()
  if lua("return results.done") == "true": break
doAssert lua("return results.done") == "true", "frontier checks did not finish within normal ticks"
doAssert lua("return results.tight") == "true",
  "tight descending frontier was rejected/ranked behind surface: " & lua("return results.first")
for name in ["freshTick", "visited", "history", "blocked", "protected", "fluid", "disconnected", "unknown", "range", "depth", "limits"]:
  doAssert lua("return results." & name) == "true", "frontier constraint failed: " & name
echo "Tight descending frontier selected; visited, blocked, protected, fluid, disconnected, unknown and existing limits preserved."
policy.shutdown()
