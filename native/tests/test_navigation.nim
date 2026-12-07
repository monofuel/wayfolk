import
  std/[options, os, strutils, tables],
  bridge, navigation, navigation/survey_walk, policy, terrain_skills

block surveyedWalk:
  let actor = Feet(x: -0.5, y: 64, z: -0.5)
  let window = surveyWalkWindow(actor, 6.5, -0.5)
  doAssert window.pieces.len == 4 and window.bounds.low.x == -13 and window.bounds.low.z == -17
  let farther = surveyWalkWindow(actor, 40.5, -0.5)
  doAssert farther.onward.get().x == 19.5 and farther.pieces.len == 0
  var terrain = Terrain(low: (-2, 62, -3), high: (8, 66, 2))
  for x in -2..8:
    for z in -3..2:
      terrain.blocks[(x, 63, z)] = "stone"
  let course = surveyWalkCourse(terrain, some((x0: 1, x1: 3, z0: -1, z1: -1)),
    (-1, 64, -1), 6.5, -0.5, 0.2, 0)
  doAssert course.rawSteps == 9 and course.lastY == 64
  doAssert course.legs.len in 3..8 and course.legs[^1].target.x == 6 and course.legs[^1].target.z == -1

var
  worldBytes = newSeq[byte](WorldBufferSize)
  actionBytes = newSeq[byte](ActionBufferSize)
let
  world = cast[Buffer](worldBytes[0].addr)
  actions = cast[Buffer](actionBytes[0].addr)
  dir = getTempDir() / ("wayfolk_navigation_" & $getCurrentProcessId())

proc cell(dx, dy, dz: int): int =
  ## Locate a block in the test snapshot.
  folkSlot(0) + FolkGrid + ((dx + 4) + (dz + 4) * 9 + (dy + 2) * 81) * 4

proc setup() =
  ## Reset the folk on a flat stone floor.
  zeroMem(worldBytes[0].addr, worldBytes.len)
  world.write(HeaderFolkCount, 1'i32)
  world.write(folkSlot(0) + FolkEntityId, 7'i32)
  world.write(folkSlot(0) + FolkPosY, 64.0)
  world.write(folkSlot(0) + FolkOnGround, 1'u8)
  world.write(folkSlot(0) + FolkHorizontalCollision, 1'u8)
  for dx in -4 .. 4:
    for dz in -4 .. 4:
      for dy in -2 .. -1:
        world.write(cell(dx, dy, dz), 1'i32)

policy.start(dir / "lua")
setNames(0, "minecraft:air\nminecraft:stone\nminecraft:dirt_path\nminecraft:farmland\nminecraft:oak_slab\nminecraft:chest\nminecraft:water")
addFolk("Wayfarer", 7)
doAssert setPolicy("Wayfarer", "function update() end") == ""
setup()
policy.tick(world, actions)
let surveyResult = evalLua("Wayfarer", """
local actual=regionBlocks
local calls=0
regionBlocks=function(x,y,z,x1,y1,z1)
  calls=calls+1
  assert(y==60 and y1==60 and z==3 and z1==3)
  if calls==1 then
    assert(x==-4 and x1==11)
    return {{x=-3,y=60,z=3,block='stone'}}
  end
  assert(calls==2 and x==12 and x1==12)
  return {}
end
local site=Site.new()
site:set(-4,60,3,'dirt')
site:set(12,60,3,'dirt')
site:set(30,60,3,'oak_log')
assert(site:scan(-4,60,3,12,60,3))
assert(not site:get(-4,60,3) and not site:get(12,60,3))
assert(site:get(-3,60,3)=='stone' and site:get(30,60,3)=='oak_log')
regionBlocks=function() return nil end
assert(not site:scan(-4,60,3,12,60,3) and site:get(-3,60,3)=='stone')
regionBlocks=actual
return true
""")
doAssert surveyResult == "true", surveyResult

for surface in [2'i32,3'i32,4'i32,5'i32]:
  setup()
  world.write(folkSlot(0) + FolkPosY, if surface==4: 63.5 elif surface==5: 63.875 else: 63.9375)
  for dx in -4 .. 4:
    for dz in -4 .. 4:
      world.write(cell(dx, 0, dz), surface)
  doAssert setPolicy("Wayfarer", "function update() walkTo(0, 10) end") == ""
  policy.tick(world, actions)
  doAssert actions.read[:float32](ActionForward) > 0
  doAssert actions.read[:uint8](ActionJump) == 0
  world.write(cell(0, 0, 1), 0'i32)
  world.write(cell(0, -1, 1), 0'i32)
  policy.tick(world, actions)
  doAssert actions.read[:float32](ActionForward) == 0
  doAssert actions.read[:uint8](ActionJump) == 0

setup()
for dy in -2 .. -1:
  world.write(cell(1, dy, 0), 0'i32)
doAssert setPolicy("Wayfarer", "function update() walkTo(10, 0) end") == ""
policy.tick(world, actions)
doAssert actions.read[:float32](ActionForward) == 0
doAssert actions.read[:uint8](ActionJump) == 0

setup()
for dy in 0 .. 2:
  world.write(cell(1, dy, 0), 1'i32)
doAssert setPolicy("Wayfarer", "function update() walkTo(0.5, 0, 0.1) end") == ""
policy.tick(world, actions)
doAssert actions.read[:float32](ActionForward) > 0
doAssert actions.read[:uint8](ActionJump) == 0

setup()
world.write(cell(0, 0, 1), 1'i32)
doAssert setPolicy("Wayfarer", "function update() walkTo(0, 10) end") == ""
policy.tick(world, actions)
doAssert actions.read[:uint8](ActionJump) == 1
world.write(cell(0, 1, 1), 1'i32)
policy.tick(world, actions)
doAssert actions.read[:float32](ActionForward) == 0
doAssert actions.read[:uint8](ActionJump) == 0

setup()
doAssert setPolicy("Wayfarer", "function update() walkTo(0, 3, 1) end") == ""
policy.tick(world, actions)
doAssert actions.read[:uint8](ActionSprint) == 0, "ordinary short approach sprinted"
doAssert setPolicy("Wayfarer", "function update() walkTo(0, 3, 1, true) end") == ""
policy.tick(world, actions)
doAssert actions.read[:uint8](ActionSprint) == 1, "close retreat slowed on a level path"
world.write(folkSlot(0) + FolkOnGround, 0'u8)
policy.tick(world, actions)
doAssert actions.read[:uint8](ActionSprint) == 0, "retreat sprinted while airborne"
setup()
world.write(cell(0, 0, 1), 1'i32)
policy.tick(world, actions)
doAssert actions.read[:uint8](ActionJump) == 1
doAssert actions.read[:uint8](ActionSprint) == 0, "retreat sprinted into a step up"
for support in [0'i32,6'i32]:
  setup()
  world.write(cell(0, -1, 1), support)
  world.write(cell(0, -2, 1), 0'i32)
  policy.tick(world, actions)
  doAssert actions.read[:float32](ActionForward) == 0, "retreat stepped into an unsupported or wet cell"
  doAssert actions.read[:uint8](ActionSprint) == 0

setup()
for dx in -4 .. 4:
  for dy in 0 .. 2:
    world.write(cell(dx, dy, 1), 1'i32)
doAssert setPolicy("Wayfarer", """
local started = false
function update()
  if not started then
    started = true
    task('walk', function() return goTo(0, 10, 1, 600, 64) end)
  end
  tasks.step()
end
function on_task_done(name, ok) done = ok end
""") == ""
for tick in 1 .. 110:
  world.write(HeaderTick, tick.int64)
  policy.tick(world, actions)
  doAssert actions.read[:uint8](ActionJump) == 0
doAssert evalLua("Wayfarer", "tostring(done)") == "false"
doAssert evalLua("Wayfarer", "tasks.current() == nil") == "true"
doAssert evalLua("Wayfarer", """
local terrain = {{x=0,y=0,z=0,block='grass_block'}}
for x=1,4 do for y=0,3 do terrain[#terrain+1]={x=x,y=y,z=0,block='stone'} end end
local route = planRoute({{0,-1,0},{4,7,0}},terrain,{0,1,0},4.5,0.5,0.15,2)
return route and route.climb == 2 and #route.steps == 4 and route.steps[4].y == 4
""") == "true"
doAssert evalLua("Wayfarer", "planRoute({}, {}, {}, 0, 0, 1, 0) == nil") == "true"
setNames(0, "minecraft:air\nminecraft:stone\nminecraft:spruce_door")
setup()
world.write(cell(0, 0, 1), 2'i32)
world.write(cell(0, 1, 1), 2'i32)
world.write(folkSlot(0) + FolkLookHit, 1'u8)
world.write(folkSlot(0) + FolkLookX, 0'i32)
world.write(folkSlot(0) + FolkLookY, 65'i32)
world.write(folkSlot(0) + FolkLookZ, 1'i32)
world.write(folkSlot(0) + FolkLookBlock, 2'i32)
doAssert setPolicy("Wayfarer", "function update() tasks.step() end") == ""
var doorTick=111'i64
for observed in ["true", "false", "null"]:
  doAssert evalLua("Wayfarer", "task('door', function() doorResult=openDoorAhead() end); return true") == "true"
  var inspections, interactions=0
  for frame in 0 .. 10:
    world.write(HeaderTick, doorTick)
    inc doorTick
    policy.tick(world, actions)
    doAssert actions.read[:uint8](ActionUse) == 0
    while pendingQueries()>0:
      let q=takeQuery()
      if q.kind=="inspect":
        inc inspections
        queryResult(q.id,q.folk,"{\"ok\":true,\"block\":\"spruce_door\",\"open\":" & observed & "}")
      else:
        doAssert q.kind=="interact" and "openDoor" in q.name
        inc interactions
        queryResult(q.id,q.folk,"{\"ok\":true,\"block\":\"spruce_door\",\"open\":true}")
  doAssert inspections==1
  doAssert interactions==(if observed=="false": 1 else: 0)
  doAssert evalLua("Wayfarer", "tostring(doorResult)")==(if observed=="false": "true" else: "false")
  doorTick+=20

for delayed in ["clear", "inspect", "aim"]:
  let code = "local delayed='" & delayed & "'\n" & """
local started=false
local realLook,realMove=lookAt,move
clearableAhead=function() if delayed=='clear' then return 0,64,1 end end
mineAt=function(x,y,z,timeout)
  clearBudget=timeout
  waitTicks(5)
  return true
end
inspectBlock=function()
  doorReads=(doorReads or 0)+1
  if delayed=='inspect' then waitTicks(5) end
  if delayed=='aim' then waitTicks(2) end
  return {block='spruce_door',open=false}
end
lookAt=function(...)
  if tick>=expires then lateLook=tick end
  return realLook(...)
end
move=function(...)
  if tick>=expires then lateMove=tick end
  return realMove(...)
end
interactBlock=function()
  openedAt=tick
  return {open=true}
end
function update()
  if not started then
    started=true
    task('bounded_walk',function()
      expires=tick+3
      return goTo(0,4,0.2,3,64)
    end)
  end
  tasks.step()
end
function on_task_done(_,ok) done=ok end
"""
  doAssert setPolicy("Wayfarer",code)==""
  for _ in 0..12:
    world.write(HeaderTick,doorTick)
    inc doorTick
    policy.tick(world,actions)
  let proof=evalLua("Wayfarer","return tostring(done)..'/'..tostring(openedAt)..'/'..tostring(lateLook)..'/'..tostring(lateMove)..'/'..tostring(clearBudget or doorReads)")
  let expected=if delayed=="clear":"false/nil/nil/nil/3" else:"false/nil/nil/nil/1"
  doAssert proof==expected,delayed & " started a door or movement action after the original deadline: " & proof
  echo "PASS unchanged walking deadline after ",delayed

setNames(0, "minecraft:air\nminecraft:stone\nminecraft:oak_slab")
setup()
world.write(folkSlot(0) + FolkPosY, 63.5)
world.write(folkSlot(0) + FolkHorizontalCollision, 0'u8)
world.write(cell(0, 0, 0), 2'i32)
var slabFailures: seq[string]
for delayedRead in [1, 4, 0]:
  let code = "local delayedRead=" & $delayedRead & "\n" & """
local started=false
reads,moves,jumps=0,0,0
local realMove,realJump=move,jump
inspectBlock=function()
  reads=reads+1
  if reads==delayedRead then waitTicks(5) end
  return {block=reads%4==1 and 'stone' or 'air'}
end
move=function(...)
  moves=moves+1
  if tick>=expires then lateMove=true end
  return realMove(...)
end
jump=function()
  jumps=jumps+1
  if tick>=expires then lateJump=true end
  return realJump()
end
function update()
  if not started then
    started=true
    task('bounded_step',function()
      expires=tick+3
      return goTo(0,1,0.2,3,64.5)
    end)
  end
  tasks.step()
end
function on_task_done(_,ok) done=ok end
"""
  doAssert setPolicy("Wayfarer",code)==""
  for _ in 0..12:
    world.write(HeaderTick,doorTick)
    inc doorTick
    policy.tick(world,actions)
  let counts=evalLua("Wayfarer","return tostring(done)..'/'..tostring(lateMove)..'/'..tostring(lateJump)..'/'..moves..'/'..jumps")
  let expected=case delayedRead
    of 1: "false/nil/nil/0/0"
    of 4: "false/nil/nil/1/0"
    else: "false/nil/nil/3/3"
  let outcome="slab step with delayed read " & $delayedRead & ": " & counts
  if counts!=expected: slabFailures.add(outcome)
  else: echo "PASS ",outcome
doAssert slabFailures.len==0,slabFailures.join("\n")
policy.shutdown()
removeDir(dir)
