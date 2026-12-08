local first={x=2,y=64,z=0}
local second={x=-2,y=64,z=0}
local candidates={first,second}
local probe=nativeWorkstationProbe(candidates)
assert(probe.ordinal==1 and probe.cell.x==2 and not probe.floor)
local alternate=nativeWorkstationProbe(candidates,probe.ordinal,nil)
assert(alternate.ordinal==2 and alternate.cell.x==-2 and not alternate.floor)
local selected=nativeWorkstationProbe(candidates,alternate.ordinal,'dirt')
assert(selected.ordinal==2 and selected.cell.x==-2 and selected.floor=='dirt')
assert(not nativeWorkstationProbe(candidates,alternate.ordinal,nil).cell)
assert(not nativeWorkstationProbe(candidates,3,'dirt').cell)

local work={cell=first,floor='stone',stand={x=.5,y=64,z=.5}}
local walk=nativeFieldStationApproach(work)
assert(walk.x==.5 and walk.y==64 and walk.z==.5 and walk.radius==.3 and walk.ticks==900)
assert(not nativeFieldStationApproach({cell=first}))
assert(not nativeFieldStationApproach({stand={x=.5,z=.5}}))
local area=nativeStationPlacementWindow(first)
assert(area.x0==-1 and area.y0==63 and area.z0==-3 and area.x1==5 and area.y1==66 and area.z1==3)

local terrain={['2,63,0']='stone'}
local feet={x=.5,y=64,z=.5}
assert(nativeFieldStationPlacementReady(terrain,work,feet,4.5,'stone'))
assert(not nativeFieldStationPlacementReady(terrain,work,feet,4.5,nil))
assert(not nativeFieldStationPlacementReady(terrain,work,feet,4.5,'dirt'))
assert(not nativeFieldStationPlacementReady(terrain,work,{x=.5,y=64},4.5,'stone'))
assert(not nativeFieldStationPlacementReady(terrain,{cell=second,floor='stone'},feet,4.5,'stone'))
assert(not nativeFieldStationPlacementReady({['3,64,0']='stone'},work,feet,4.5,'stone'))
terrain['1,64,0']='stone'
terrain['1,65,0']='stone'
assert(not nativeFieldStationPlacementReady(terrain,work,feet,4.5,'stone'))
assert(nativeSameFieldStationFloor('stone','stone'))
assert(not nativeSameFieldStationFloor('stone',nil) and not nativeSameFieldStationFloor(nil,nil))
return 'passed'
