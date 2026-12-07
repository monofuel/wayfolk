## Exercise actual goal dispatch with controlled world observations. Real client
## routing, survival cuts and pickups have a separate vanilla rehearsal.
import std/[json, os, strutils], bridge, policy

const DefaultSource = staticRead("../autopilot.lua")
let source = if getEnv("WAYFOLK_AUTOPILOT_POLICY") == "":
  DefaultSource else: readFile(getEnv("WAYFOLK_AUTOPILOT_POLICY"))
var wb = newSeq[byte](WorldBufferSize)
var ab = newSeq[byte](ActionBufferSize)
let w = cast[Buffer](wb[0].addr)
let a = cast[Buffer](ab[0].addr)
policy.start("")
setNames(0, "minecraft:air\nminecraft:stone\nminecraft:oak_log\nminecraft:oak_leaves")
setNames(1, "minecraft:air\nminecraft:oak_log")
w.write(HeaderFolkCount, 1'i32)
w.write(folkSlot(0)+FolkEntityId, 7'i32)
w.write(folkSlot(0)+FolkOnGround, 1'u8)
w.write(folkSlot(0)+FolkPosY, 64.0)
w.write(folkSlot(0)+FolkPosX, 0.5)
w.write(folkSlot(0)+FolkPosZ, 0.5)
addFolk("Pilot", 7)
var clock: int64
proc step() =
  ## Publish the simulated block ray before stepping the client policy.
  let ray = policy.evalLua("Pilot", "fixture_ray")
  w.write(folkSlot(0)+FolkLookHit, uint8(ray == "true"))
  if ray == "true":
    w.write(folkSlot(0)+FolkLookX, 1'i32)
    w.write(folkSlot(0)+FolkLookY, 65'i32)
    w.write(folkSlot(0)+FolkLookZ, 1'i32)
    w.write(folkSlot(0)+FolkLookBlock, 2'i32)
  inc clock
  w.write(HeaderTick, clock)
  policy.tick(w,a)
proc lua(code: string): string =
  ## Evaluate one expression in the fixture actor and fail the test on a Lua error.
  result = policy.evalLua("Pilot", code)
  doAssert not result.startsWith("error:"), result

let selected = getEnv("WAYFOLK_TREE_CASE")
for kind in ["raised", "finish", "too_tall", "occluded", "wide", "unknown_ground", "azalea"]:
  if selected != "" and selected != kind: continue
  doAssert setPolicy("Pilot", source) == ""
  step()
  discard lua("""
local tree={x=1,y=64,z=1,block='oak_log',cells={{x=1,y=64,z=1}}}
local observed={['1,64,1']={block='oak_log',axis='y'}}
assert(nativeClientCrownRead(tree,observed).next.y==65)
observed['1,65,1']=false
assert(nativeClientCrownRead(tree,observed).problem:find('outside the observed area',1,true))
observed['1,65,1']={block='oak_log',axis='x'}
local profile=nativeClientCrownRead(tree,observed).profile
assert(profile.top==64 and profile.logCount==1)
""")
  discard lua("fixture_kind=" & $(%kind))
  discard lua("""
cutCount=nil;approachCount=nil
fixture_ray=fixture_kind=='occluded'
pilotGoal=function(key) captured=key;return true end
local base=fixture_kind=='raised' and 65 or 64
local height=fixture_kind=='finish' and 6 or fixture_kind=='too_tall' and 12 or fixture_kind=='wide' and 3 or 4
local have,cut=10,{}
local width=fixture_kind=='wide' and 2 or 1
local function key(x,y,z) return x..','..y..','..z end
inspectInventory=function() return {items={{slot=0,item='stone',count=1,custom=false,maxDamage=0,damage=0},
 {slot=1,item='oak_log',count=have,custom=false,maxDamage=0,damage=0},
 {slot=2,item='oak_log',count=2,custom=true,maxDamage=0,damage=0}}} end
findBlocks=function(pattern)
 if fixture_kind=='azalea' and pattern=='oak_leaves' then return {} end
 if pattern:find('leaves',1,true) then return {{x=1,y=base+3,z=1}} end
 if fixture_kind=='finish' and have>=12 then return {} end -- upper logs hidden by leaves
 local out={}
 for x=1,width do for z=1,width do for y=base,base+height-1 do
  if not cut[key(x,y,z)] then out[#out+1]={x=x,y=y,z=z} end
 end end end
 return out
end
inspectBlock=function(x,y,z)
 if x>=1 and x<=width and z>=1 and z<=width then
  if y==base-1 then return {block='dirt'} end
  if y>=base and y<base+height and not cut[key(x,y,z)] then return {block='oak_log',axis='y'} end
 end
 return {block='air'}
end
regionBlocks=function(x1,y1,z1,x2,y2,z2)
 if fixture_kind=='unknown_ground' then return nil end
 local found={}
 for x=x1,x2 do for y=y1,y2 do for z=z1,z2 do
  local block=inspectBlock(x,y,z).block
  if block~='air' then found[#found+1]={x=x,y=y,z=z,block=block} end
 end end end
 return found
end
goTo=function(x,z,_,_,_,targetY)
 approachCount=(approachCount or 0)+1
 -- Received ground is at 64; the raised trunk's block is not a standing cell.
 return targetY==nil or targetY==64
end
selectSlot=function() end
mineAt=function(x,y,z)
 assert(not cut[key(x,y,z)] and x>=1 and x<=width and z>=1 and z<=width,'wrong or duplicate trunk cut')
 if fixture_kind=='occluded' and not cut[key(x,65,z)] and y~=65 then return false end
 if y==65 then fixture_ray=false end
 cut[key(x,y,z)]=true;cutCount=(cutCount or 0)+1;return true
end
collectDrops=function() have=10+(cutCount or 0);return true end
if fixture_kind=='azalea' then
 goalSkills.searchHop=function() return false,'The fixture has no other tree.' end
end
autopilotControl('goal',fixture_kind=='finish' and 'Collect two logs' or 'Collect four logs')
on_goal(captured,'gather_wood',{items={{item='oak_log',count=fixture_kind=='finish' and 2 or 4}},malformed=0})
""")
  for _ in 0..260: step()
  let state = lua("local r=memory.get('autopilot');return r.phase..': '..r.detail")
  if kind == "too_tall":
    doAssert lua("return (cutCount or 0)==0") == "true", "must not start an unfinishable trunk"
  elif kind == "unknown_ground":
    doAssert state == "blocked: I could not see the ground around the whole trunk."
    doAssert lua("return (cutCount or 0)==0") == "true", "unobserved ground must not authorize a cut"
  else:
    doAssert state.startsWith("done:"), kind & ": " & state
    doAssert lua("return cutCount==" & (if kind=="finish":"6" elif kind=="wide":"12" else:"4")) == "true", "left floating trunk: " & state
    doAssert lua("return memory.get('autopilot').plan[1].target==" & (if kind=="finish":"12" else:"14")) == "true"
    doAssert lua("return memory.get('autopilot').plan[1].confirmed==" & (if kind=="finish":"16" elif kind=="wide":"22" else:"14")) == "true"
  echo "PASS ", kind

if selected == "":
  doAssert setPolicy("Pilot", source) == ""
  step()
  doAssert lua("""
local joins={['0,0']='oak_log',['0,1']='oak_log',['1,0']='oak_log'}
local function get(x,_,z) return joins[x..','..z] or 'air' end
local partial=treeHarvest.roots(0,64,0,'oak_log',get)
joins['1,1']='oak_log'
local complete=treeHarvest.roots(1,64,1,'oak_log',get)
return partial==nil and #complete==4 and complete[1].x==0 and complete[1].z==0
""") == "true", "reject incomplete neighboring logs and accept a complete square from any root"
  doAssert lua("""
local cells=treeHarvest.dropFootprint(7.95,1.91)
return #cells==4 and cells[1].x==7 and cells[1].z==1 and cells[4].x==8 and cells[4].z==2
""") == "true", "log collision box must include bordering support columns"
  doAssert lua("""
local tree={x=7,y=64,z=1,top=70}
local drops={{x=7.95,y=69,z=1.91,item='oak_log'},{x=7,y=65,z=1,item='oak_log'},
  {x=7,y=69,z=1,item='birch_log'},{x=13,y=69,z=1,item='oak_log'}}
local cells=nativeCanopySupports(tree,'oak_log',64,drops,true)
return #cells==4 and cells[1].x==7 and cells[1].y==68 and cells[1].z==1
  and cells[4].x==8 and cells[4].z==2 and #nativeCanopySupports(tree,'oak_log',64,drops,false)==0
""") == "true", "inspect only actual matching elevated drops close to the selected crown"
  discard lua("""
pilotGoal=function(key) captured=key;return true end
inspectBlock=function() return {block='stone'} end
inspectInventory=function() return {items={{slot=0,item='dirt',count=12,custom=false}}} end
function mineAt() error('must not mine a foreign cell') end
function pillarDown() error('must not remove an unconfirmed pillar') end
function goTo() error('must not move until ownership is settled') end
autopilotControl('goal','Collect one log')
on_goal(captured,'gather_wood',{items={{item='oak_log',count=1}},malformed=0})
memory.set('autopilot_pillar',{origin={x=0.5,y=64,z=0.5},owned={},pending={x=0,y=64,z=0,block='dirt',before=13}})
autopilotControl('cancel','')
""")
  for _ in 0..5: step()
  doAssert lua("return memory.get('autopilot').phase=='cancelled' and memory.get('autopilot_pillar').pending.before==13") == "true"
  discard lua("""
autopilotControl('goal','Collect two logs')
on_goal(captured,'gather_wood',{items={{item='oak_log',count=2}},malformed=0})
""")
  for _ in 0..10: step()
  doAssert lua("""
local r,p=memory.get('autopilot'),memory.get('autopilot_pillar')
return r.phase=='blocked' and r.detail:find('verify the last dirt placement',1,true)~=nil
  and p.pending.before==13 and next(p.owned)==nil and r.plan[1].count==2
""") == "true"
  echo "PASS cancel preserves ambiguous placement without mining or claiming the cell"
  discard lua("""
inspectInventory=function() return {items={{slot=0,item='dirt',count=13,custom=false}}} end
autopilotControl('goal','Collect three logs')
on_goal(captured,'gather_wood',{items={{item='oak_log',count=3}},malformed=0})
""")
  for _ in 0..10: step()
  doAssert lua("""
local r,p=memory.get('autopilot'),memory.get('autopilot_pillar')
return r.phase=='blocked' and r.detail:find('verify the last dirt placement',1,true)~=nil
  and p and p.pending and p.pending.before==13 and next(p.owned)==nil and r.plan[1].count==3
""") == "true", "the unchanged dirt count does not make a replaced pillar cell an unchanged placement"
