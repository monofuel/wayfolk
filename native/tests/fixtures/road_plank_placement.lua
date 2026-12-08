local node={x=4,y=64,z=6,block='oak_planks'}
local road={id='legacy',destination='workshop',block='oak_planks',route='4,64,6;5,64,6',
  shoulder='4,64,7',retained='',offset={x=0,z=1},target={x=5,y=65,z=6},state='building'}
local cells={['4,63,6']='stone',['3,63,6']='stone',['5,63,6']='stone',['4,64,7']='oak_planks'}
local roads={legacy=road}
local actor={x=3,y=64,z=6}
local approach=nativeNextRoadPlankApproach(node,cells,actor)
assert(approach.floor==1 and approach.position.x==3 and approach.position.y==64)
actor.x=5
approach=nativeNextRoadPlankApproach(node,cells,actor,approach)
assert(approach.floor==1 and approach.position.x==5)
approach=nativeNextRoadPlankApproach(node,cells,actor,approach)
assert(approach.floor==2 and approach.position.x==4 and approach.position.y==65 and approach.position.z==7)
assert(not nativeNextRoadPlankApproach(node,cells,actor,approach))
assert(not nativeRoadPlankAdmission(road,roads,node,cells,false))
assert(nativeRoadPlankAdmission(road,roads,node,cells,true))
cells['4,63,6']='water'
assert(nativeRoadPlankAdmission(road,roads,node,cells,false))
cells['4,63,6']='stone'
roads.shared={state='complete',block='oak_planks',route='4,64,6'}
assert(nativeRoadPlankAdmission(road,roads,node,cells,false))
roads.shared=nil
local change={id='legacy',destination='workshop',block='oak_planks',route='4,63,6;5,64,6'}
assert(nativeRoadPlankAdmission(road,{legacy=change},node,cells,false))

local action=nativeStageRoadPlank(road,node,'air',2)
assert(action.kind=='lay road plank' and action.road==road.id and action.destination==road.destination
  and action.x==4 and action.before==2)
assert(nativeResolveRoadPlank(road,action) and not nativeResolveRoadPlank(change,action))
road.destination='storage'
assert(not nativeResolveRoadPlank(road,action))
road.destination='workshop'
assert(nativeSettleRoadPlank(action,{block='air'},2).retry)
assert(nativeSettleRoadPlank(action,{block='oak_planks'},1).placed)
assert(nativeSettleRoadPlank(action,{block='oak_planks'},2).problem)
assert(nativeSettleRoadPlank(action,{block='birch_planks'},1).problem)
assert(nativeSettleRoadPlank(action,{block='snow'},2).problem)
assert(nativeSettleRoadPlank(action,nil,2).problem)
local snow=nativeStageRoadPlank(road,node,'snow',2)
assert(nativeSettleRoadPlank(snow,{block='snow'},2).retry)
assert(nativeSettleRoadPlank(snow,{block='air'},2).problem)
assert(nativeNextJobRecovery({pending=action},false,-1).action=='recoverRoadPlank')
return 'passed'
