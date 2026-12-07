do
  local air,stone,snow={block='air'},{block='stone'},{block='snow'}
  assert(nativeWalkingRiseStep(stone,air,air,false,false)=='riseWalk')
  assert(nativeWalkingRiseStep(stone,snow,air,false,true)=='riseJump')
  assert(nativeWalkingRiseStep(nil,snow,air,true,true)=='riseBlocked')
  assert(nativeWalkingRiseStep(stone,air,stone,true,true)=='riseBlocked')
  assert(nativeWalkingJumpClear(air,snow) and not nativeWalkingJumpClear(air,nil))
  assert(not nativeMovementInvalidatesPath(0,64,0,{x=1,y=64.5,z=0}))
  assert(nativeMovementInvalidatesPath(0,64,0,{x=.9,y=64,z=.9}))
  assert(nativeWalkingProgressed(2,1.6) and not nativeWalkingProgressed(2,1.9))
  assert(nativeWalkingStall(90,100)=='walkingProgressing')
  assert(nativeWalkingStall(90,150)=='walkingTryDetour')
  assert(nativeWalkingStall(90,151)=='walkingRecover')
end

do
  local actor={x=0.5,y=64,z=0.5}
  local waypoints=nativeWalkWaypoints(50.5,0.5,actor)
  assert(#waypoints==9 and waypoints[1].x==32.5 and waypoints[1].z==0.5)
  assert(waypoints[2].z==8.5 and waypoints[3].z==-7.5 and waypoints[4].x==24.5)
  assert(#nativeWalkWaypoints(40.5,0.5,actor)==0)
  assert(#nativeWalkWaypoints(33.5,0.5,actor)==0)
  local clientWaypoints=nativeWalkWaypoints(33.5,0.5,actor,true)
  assert(#clientWaypoints==9 and clientWaypoints[1].x>8.5 and clientWaypoints[1].x<12.5)
  for _,step in ipairs(clientWaypoints) do
    assert(math.abs(step.x-actor.x)<12 and math.abs(step.z-actor.z)<12)
  end
  assert(nativeUsesWalkSupport(.5,63.95,.5,{x=0,y=63,z=0}))
  assert(not nativeUsesWalkSupport(.5,63.9,.5,{x=0,y=63,z=0}))

  local observations={
    {x=.5,y=64,z=.5},{x=1.5,y=64,z=.5},{x=2.5,y=64,z=.5},
    {x=2.5,y=64,z=1.5},{x=2.5,y=64,z=2.5,gateY=64},
    {x=2.5,y=64,z=3.5},{x=2.5,y=64,z=4.5,water=false},{x=2.5,y=65,z=5.5,water=true}
  }
  local route=nativeWalkingCourse(observations)
  assert(route.issue=='' and #route.course==#observations)
  local first=nativeWalkingLeg(route.course,1,actor)
  assert(first.walk and first.node.x==2.5 and first.next==4 and first.gate==nil)
  actor.z=.8
  local unaligned=nativeWalkingLeg(route.course,1,actor)
  assert(unaligned.node.x==.5 and unaligned.next==2)
  actor.z=.5
  local bend=nativeWalkingLeg(route.course,4,actor)
  assert(bend.node.z==1.5 and bend.next==5 and bend.gate==nil)
  local gate=nativeWalkingLeg(route.course,5,actor)
  assert(gate.node.gateY==64 and gate.gate.z==2.5 and gate.next==6)
  local exit=nativeWalkingLeg(route.course,6,actor)
  assert(exit.node.z==3.5 and exit.gate.gateY==64 and exit.next==7)
  local water=nativeWalkingLeg(route.course,7,actor)
  assert(water.node.water==false and water.next==8)
  assert(nativeWalkingCourse(observations,{x=2,y=63,z=3}).issue=='the path uses the designated support')
  local diagonal=nativeWalkingCourse({{x=.5,y=64,z=.5},{x=1,y=64,z=1}})
  assert(nativeWalkingLeg(diagonal.course,1,actor).next==2)

  local partial={x=.5,y=64.5,z=.5,onGround=true}
  assert(nativeWalkingFeetLevel(partial,'oak_slab')==65)
  assert(nativeReachedWalkingLevel(partial,65,false,'oak_slab','air','oak_slab'))
  assert(not nativeReachedWalkingLevel(partial,65,false,'water','air','stone'))
  local afloat={x=.5,y=65.4,z=.5,onGround=false}
  assert(nativeReachedWalkingLevel(afloat,65,true,'water','water','stone'))
  assert(not nativeReachedWalkingLevel(afloat,65,false,'water','water','stone'))
  local rise=nativeWalkingMotion(partial,1.5,65,.5,1,'oak_slab',false,nil,true)
  assert(rise.kind=='rise' and rise.x==.7 and rise.speed==1 and not rise.jump)
  local shallow=nativeWalkingMotion(partial,1,65,.5,.5,'stone',true)
  assert(shallow.kind=='water' and shallow.jump)
  local closed={block='oak_fence_gate',open=false}
  local open={block='oak_fence_gate',open=true}
  local stone,air={block='stone'},{block='air'}
  assert(nativeGateWalkable(open,stone,open,air,true))
  assert(not nativeGateWalkable(open,stone,open,air,false))
  assert(not nativeGateWalkable(closed,stone,air,air,false))
  assert(not nativeGateWalkable(open,nil,air,air,false))
end
