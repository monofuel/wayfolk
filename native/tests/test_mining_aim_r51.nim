## Reproduce the retained R42 foot-level row under its solid upper wall.
## Lua standing/sight selection is real; this world is synthetic. Vanilla ray
## targeting and actual survival mining require their separate physical case.
import std/strutils, bridge, policy
var wb=newSeq[byte](WorldBufferSize)
var ab=newSeq[byte](ActionBufferSize)
let w=cast[Buffer](wb[0].addr)
let a=cast[Buffer](ab[0].addr)
w.write(HeaderFolkCount,1'i32)
w.write(folkSlot(0)+FolkEntityId,7'i32)
w.write(folkSlot(0)+FolkPosY,64.0)
w.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
w.write(HeaderTick,1'i64)
policy.tick(w,a)
proc lua(code:string):string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result=evalLua("Probe",code)
  doAssert not result.startsWith("error:"),result
discard lua("""
tasks.cancel()
update=function() end
local world={}
local function carve(x0,x1,y0,y1,z0,z1)
 for x=x0,x1 do for y=y0,y1 do for z=z0,z1 do world[x..','..y..','..z]='air' end end end
end
-- Exact R42 retained negative: unchanged connected corridor and down-step.
carve(1,3,65,67,5,7)
carve(4,9,65,66,6,6)
carve(10,10,64,66,6,6)
carve(11,15,64,65,6,6)
for x=12,15 do world[x..',65,7']='iron_ore' end
world['14,65,5']='iron_ore';world['14,66,5']='sand'
carve(11,11,64,65,1,5)
world['11,63,4']='water';world['11,64,0']='iron_ore'
carve(6,6,65,66,7,9)
world['6,65,11']='iron_ore'
footSite=Site.new()
footSite.bounds={10,62,3,17,68,8}
for x=10,17 do for y=62,68 do for z=3,8 do footSite:set(x,y,z,world[x..','..y..','..z] or 'stone') end end end
for x=12,15 do footSite:set(x,64,7,'iron_ore');footSite:set(x,65,7,'stone') end
counts={};footSpots={}
for x=14,15 do footSpots[x]=mining.spots(footSite,x,64,7,settlement.get());counts[x]=#footSpots[x] end
""")
echo "Retained R42 foot-level geometry: ore14 spots=",lua("counts[14]"),", ore15 spots=",lua("counts[15]")
doAssert lua("counts[14]>0 and counts[15]>0")=="true",
  "retained exposed foot-level ores have no supported aiming cell"
doAssert lua("for x=14,15 do for _,p in ipairs(footSpots[x]) do if math.abs(p.aimY-64.1)>0.001 then return false end end end;return true")=="true",
  "foot-level selection did not retain the lower point on the actual target"
discard lua("""
wallSite=Site.new();wallSite.bounds=footSite.bounds
for key,name in pairs(footSite.cells) do wallSite.cells[key]=name end
for x=12,15 do wallSite:set(x,64,7,'stone');wallSite:set(x,65,7,'iron_ore') end
wallSpots=mining.spots(wallSite,14,65,7,settlement.get())
sealedSite=Site.new();sealedSite.bounds=footSite.bounds
for x=10,17 do for y=62,68 do for z=3,8 do sealedSite:set(x,y,z,'stone') end end end
sealedSite:set(14,64,7,'iron_ore')
""")
doAssert lua("return #wallSpots>0 and wallSpots[1].aimY==65.5")=="true",
  "ordinary wall mining stopped preferring its existing centre aim"
doAssert lua("#mining.spots(sealedSite,14,64,7,settlement.get())==0")=="true",
  "a buried ore acquired an invented standing or sight cell"
discard lua("""
pickupSite=Site.new()
pickupSite.bounds={10,62,3,17,68,8}
for x=10,17 do for z=3,8 do pickupSite:set(x,63,z,'stone') end end
pickupOre={x=14,y=65,z=6}
pickupSite:set(pickupOre.x,pickupOre.y,pickupOre.z,'iron_ore')
function pickupReachable()
  me.x,me.y,me.z=11.5,64,6.5
  return mining.pickupApproach(pickupSite,pickupOre,{x=11.5,y=64,z=6.5})
end
""")
doAssert lua("pickupReachable()") == "true",
  "the predicted ore removal lost the actual neighboring floor"
doAssert lua("pickupSite:get(14,65,6)") == "iron_ore", "planning changed the observed ore"
discard lua("""
for y=64,68 do for z=3,8 do pickupSite:set(13,y,z,'stone') end end
""")
doAssert lua("pickupReachable()") == "false",
  "the simulated cut opened an unrelated solid wall"
policy.shutdown()
echo "Foot-level standing/aim selection passed (synthetic scene; no physical claim)."
