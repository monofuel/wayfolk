do
  local frame={x=8,y=64,z=2,axis='x',lit=true}
  local feet={x=8.5,y=64,z=2.5}
  assert(nativeValidPortalContact(frame,'minecraft:overworld',100,99))
  assert(not nativeValidPortalContact(frame,'minecraft:overworld',100,100))
  assert(nativeValidPortalContact(frame,'minecraft:overworld',100.5,100))
  assert(not nativeValidPortalContact({x=8.0,y=64,z=2,axis='x'},'minecraft:overworld',100,99))
  assert(not nativeValidPortalContact({x=30000001,y=64,z=2,axis='x'},'minecraft:overworld',100,99))
  assert(not nativeValidPortalContact({x=8.5,y=64,z=2,axis='x'},'minecraft:overworld',100,99))
  assert(nativeObservedPortalContact(frame,feet,'nether_portal'))
  assert(not nativeObservedPortalContact(frame,feet,'air'))
  assert(not nativePortalContactShifted(feet,{x=8.6,y=64,z=2.5}))
  assert(nativePortalContactShifted(feet,{x=8.5,y=64.25,z=2.5}))
  assert(nativePortalDimensionRead('minecraft:the_nether','minecraft:overworld','minecraft:the_nether')=='portalDestination')
  assert(nativePortalDimensionRead('minecraft:the_end','minecraft:overworld','minecraft:the_nether')=='unexpectedDimension')
  assert(nativeReusablePortalEntry({kind='portal',status='done',portal=frame},feet))
  assert(not nativeReusablePortalEntry({kind='portal',status='working',portal=frame},feet))
  local distant={kind='portal',status='done',portal={x=155,y=64,z=7,lit=true}}
  assert(not nativeReusablePortalEntry(distant,feet))
  assert(nativeReusablePortalEntry(distant,feet,{exact=true,target={x=155,y=64,z=7}}))
  assert(nativeReusablePortalEntry(distant,feet,{exact=true,target={x=156.5,y=65,z=7.5}}))
  assert(not nativeReusablePortalEntry(distant,feet,{exact=true,target={x=155,y=64,z=8}}))
  assert(not nativeReusablePortalEntry({kind='portal',status='done',portal=frame},feet,{exact=true}))
end

do
  local frame={x=8,y=64,z=2,axis='x'}
  local outside={x=8.5,y=64,z=1.5,onGround=true}
  local inside={x=8.5,y=64,z=2.5}
  local entered={x=8.5,y=64,z=2.5,onGround=true}
  local legs=nativePortalPathLegs(frame,{outside,inside,{x=8.5,y=64,z=3.5}},{
    ['8,63,1']='stone',['8,63,2']='obsidian',['8,64,2']='nether_portal',['8,65,2']='nether_portal'
  })
  local cursor={deadline=400}
  local step=nativeNextPortalPathStep(legs,cursor,100)
  assert(step.leg.kind=='walk' and step.leg.target.z==1.5 and step.walkTicks==180 and not step.clock)
  assert(cursor.index==1 and not cursor.contacted)
  step=nativeNextPortalPathStep(legs,cursor,105)
  local clock=step.clock
  assert(step.leg.kind=='contact' and step.leg.target.z==2.5 and not step.walkTicks)
  assert(cursor.index==2 and clock.deadline==285 and clock.nextRead==105)
  assert(nativePortalContactTurn(cursor,clock,inside,inside,105).action=='checkpoint' and not cursor.contacted)
  local turn=nativePortalContactCheckpoint(cursor,clock,frame,outside,inside,'nether_portal',105)
  assert(turn.action=='stop' and turn.reason:find('changed after a checkpoint') and not cursor.contacted)
  turn=nativePortalContactCheckpoint(cursor,clock,frame,outside,outside,'air',105)
  assert(turn.action=='readDimension' and not cursor.contacted)
  local over,nether='minecraft:overworld','minecraft:the_nether'
  turn=nativePortalContactDimension(cursor,clock,over,{dimension=nether},108)
  assert(turn.action=='stop' and not turn.accepted and clock.nextRead==113)
  turn=nativePortalContactDimension(cursor,clock,over,nil,108,'query unavailable')
  assert(turn.action=='stop' and turn.reason=='query unavailable')
  assert(nativePortalContactCheckpoint(cursor,clock,frame,outside,outside,'air',112).action=='move')
  assert(nativePortalContactCheckpoint(cursor,clock,frame,inside,inside,'nether_portal',113).action=='readDimension')
  assert(cursor.contacted)
  turn=nativePortalContactDimension(cursor,clock,over,{dimension=over},116)
  assert(turn.action=='move' and clock.nextRead==121)
  turn=nativePortalContactDimension(cursor,clock,over,{dimension=nether},121)
  assert(turn.action=='stop' and turn.accepted and turn.reason=='dimension changed during portal contact')
  assert(nativePortalContactDimension(cursor,clock,over,{dimension=over},285).reason=='the portal approach time expired')
  assert(nativePortalContactTurn(cursor,clock,inside,inside,285).reason=='the observed portal step did not finish in time')
  assert(nativePortalContactTurn(cursor,clock,inside,entered,285).action=='reached')
  step=nativeNextPortalPathStep(legs,cursor,286)
  assert(not step.leg and not step.accepted and step.reason=='the portal path leaves the observed approach')
  assert(cursor.index==2)
  local short={deadline=106,index=1}
  step=nativeNextPortalPathStep(legs,short,105)
  assert(step.clock.deadline==106)
  step=nativeNextPortalPathStep(legs,short,106)
  assert(not step.leg and step.reason=='the portal approach time expired')
  assert(not nativeNextPortalPathStep({}, {deadline=400},105).accepted)
  assert(nativeNextPortalPathStep({legs[1],legs[2]},cursor,400).accepted)
end
