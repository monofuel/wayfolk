local plan=nativeHousePlan(0,0,6,6,63,'oak','east')
local work=nativeHouseDoorPlacement(plan,{})
assert(work.inside.x==4 and work.outside.x==8 and work.inside.y==63)
assert(work.lower.y==64 and work.upper.y==65 and work.lower.x==plan.doorX)
assert(not nativeObserveHouseDoor(plan,nil))
assert(nativeObserveHouseDoor(plan,{}).clear)
local z=plan.doorZ
local other={x=6,y=64,z=z,block='birch_door'}
local upper={x=6,y=65,z=z,block='oak_door'}
assert(nativeObserveHouseDoor(plan,{other,upper}).existing)
assert(not nativeObserveHouseDoor(plan,{other,upper}).confirmed)
local lower={x=6,y=64,z=z,block='oak_door'}
assert(not nativeObserveHouseDoor(plan,{lower}).confirmed)
assert(not nativeObserveHouseDoor(plan,{{x=6,y=65,z=z,block='stone'}}).clear)
assert(nativeObserveHouseDoor(plan,{lower,upper}).confirmed)
return 'passed'
