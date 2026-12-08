import
  std/options,
  bridge, policy,
  structure_skills/wide_roads

block:
  let
    target = (x: 4, y: 65, z: 5)
    fallback = [target, (x: 5, y: 65, z: 6)]
    alignments = [(-1, 1), (-1, -1), (1, 1), (1, -1)]
  for ordinal in 0..<12:
    let
      attempt = nextWideRoadAttempt(ordinal, target, fallback, hasPlan = ordinal > 4).get()
      expected = if ordinal < 8: target else: fallback[1]
    doAssert attempt.reroute == (ordinal >= 4)
    doAssert (attempt.target.x, attempt.target.y, attempt.target.z) == expected
    doAssert (attempt.dx, attempt.dz) == alignments[ordinal mod 4]
  doAssert nextWideRoadAttempt(4, target, fallback, hasPlan = true).isNone
  doAssert nextWideRoadAttempt(12, target, fallback, hasPlan = true).isNone

var
  worldBytes=newSeq[byte](WorldBufferSize)
  actionBytes=newSeq[byte](ActionBufferSize)
let
  world=cast[Buffer](worldBytes[0].addr)
  actions=cast[Buffer](actionBytes[0].addr)
world.write(HeaderFolkCount,1'i32)
world.write(folkSlot(0)+FolkEntityId,7'i32)
world.write(folkSlot(0)+FolkPosX,2.5)
world.write(folkSlot(0)+FolkPosY,65.0)
world.write(folkSlot(0)+FolkPosZ,4.5)
world.write(folkSlot(0)+FolkOnGround,1'u8)
policy.start("")
addFolk("Probe",7)
policy.tick(world,actions)
doAssert evalLua("Probe", """
local nodes=settlement.recordedRoadNodes{block='oak_slab',route=';-6,64,7;-6,65,8,spruce_slab;',
  shoulder='-7,64,7,',retained='-6,64,7',steps={['-6,64,7']=true}}
assert(#nodes==4 and nodes[1].x==-6 and nodes[1].y==64 and nodes[1].z==7)
assert(nodes[1].block=='oak_slab' and nodes[1].double==true)
assert(nodes[2].block=='spruce_slab' and nodes[2].double==nil)
assert(nodes[3].x==-7 and nodes[3].block=='oak_slab' and nodes[3].double==nil)
assert(nodes[4].x==nodes[1].x and nodes[4].double==true)
assert(nativeRoadTiles(nil,'1,2,3')==nil and nativeRoadTiles('oak_slab','1,2,3!')==nil)
local buildings={home={footprint={x0=0,x1=3,z0=0,z1=3}}}
local function at(x,z) return {x0=x,x1=x,z0=z,z1=z} end
assert(nativeRoadWideningProtected(at(3,3),buildings))
assert(not nativeRoadWideningProtected(at(4,3),buildings))
assert(nativeRoadWideningProtected(at(4,3),buildings,{{x=4,z=3}}))
assert(nativeRoadWideningProtected(at(5,3),buildings,nil,{at(5,3)}))
assert(nativeRoadWideningProtected(at(6,3),buildings,nil,nil,at(6,3)))
return #nativeRoadTiles('oak_slab')==0
""") == "true"
doAssert evalLua("Probe", """
local source,target={x=1,z=2},{x=6,z=7}
assert(nativeRoadSurface('',12,true,source,target,{stored=14,reserved=4})=='boardwalk')
assert(nativeRoadSurface('',12,true,source,target,{stored=14,reserved=5})=='dirt_path')
assert(nativeRoadSurface('',12,true,source,target,nil,{stored=5})=='dirt_path')
assert(nativeRoadSurface('',12,true,source,target,nil,{stored=2},{stored=1})=='boardwalk')
assert(nativeRoadSurface('',0,true,source,target)=='boardwalk')
return nativeRoadSurface('dirt_path',12,true,source,target,{stored=64})=='dirt_path'
""") == "true"
discard evalLua("Probe","""
memory.set("house",{x0=3,x1=7,z0=2,z1=6,floorY=64,wood="oak",door="west"})
memory.set("farm",{x0=9,x1=11,z0=3,z1=5,floorY=64})
local v=settlement.get()
v.roads.farm={id="farm",source={x=2,y=65,z=4},target={x=8,y=65,z=4},destination="farm",block="oak_slab",surface="boardwalk",state="complete",progress=11,
  route="2,64,5,oak_slab;2,64,6,oak_slab;2,64,7,oak_slab;3,64,7,oak_slab;4,64,7,oak_slab;5,64,7,oak_slab;6,64,7,oak_slab;7,64,7,oak_slab;8,64,7,oak_slab;8,64,6,oak_slab;8,64,5,oak_slab"}
memory.set("settlement",v)
goTo=function() return true end
inspectBlock=function() return {block="oak_slab",slabType="bottom",waterlogged=false} end
Site.scan=function(self,x0,y0,z0,x1,y1,z1)
  for x=x0,x1 do for z=z0,z1 do
    for y=y0,64 do self:set(x,y,z,"stone") end
    if x==-1 or x==16 or z==-1 or z==16 then for y=64,y1 do self:set(x,y,z,"bedrock") end end
    if x==7 and z>=2 and z<=6 then self:set(x,65,z,"oak_planks"); self:set(x,66,z,"oak_planks") end
    if x>=9 and x<=11 and z>=3 and z<=5 then self:set(x,64,z,"farmland"); self:set(x,65,z,"wheat") end
  end end
  self:set(10,64,2,"water")
  for row in v.roads.farm.route:gmatch("[^;]+") do
    local x,y,z=row:match("(-?%d+),(-?%d+),(-?%d+)")
    self:set(tonumber(x),tonumber(y),tonumber(z),"oak_slab")
  end
  return true
end
local step=nativeStepWideRoadSearch
local previousTick
nativeStepWideRoadSearch=function(search,...)
  local attempted=step(search,...)
  if attempted then
    assert(not previousTick or tick>previousTick)
    previousTick=tick
    if search.completed>4 then
      routes=(routes or 0)+1
      if search.best then routesFound=(routesFound or 0)+1 end
    end
  else
    assert(not previousTick or tick>previousTick)
  end
  return attempted
end
jobs.register("wide_fixture",function()
  local ok,reason=settlement.planWideRoad(v.roads.farm)
  memory.set("done",ok); memory.set("failure",reason)
  return ok
end)
jobs.start("wide_fixture")
update=function() tasks.step() end
""")
for tick in 1'i64..3000:
  world.write(HeaderTick,tick)
  policy.tick(world,actions)
  if evalLua("Probe","memory.get('done')")!="nil": break
doAssert evalLua("Probe","memory.get('done')")=="true",
  evalLua("Probe","tostring(memory.get('failure'))..'; routes='..tostring(routes)..'; found='..tostring(routesFound)")
doAssert evalLua("Probe","settlement.get().roads.farm.target.z")=="6"
doAssert evalLua("Probe","return routes and routes>0 and routesFound and routesFound>0")=="true"
policy.shutdown()
