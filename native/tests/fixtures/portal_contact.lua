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

do
  local over,nether='minecraft:overworld','minecraft:the_nether'
  local step=nativeBeginPortalCrossing(nether,over,nether,nil,100)
  assert(step.action=='arrived' and step.dimension==nether and not step.deadline and not step.remaining)
  step=nativeBeginPortalCrossing(nil,over,nether,'dimension query failed',100)
  assert(step.action=='blocked' and step.reason=='dimension query failed')
  step=nativeBeginPortalCrossing(over,over,nether,nil,100)
  assert(step.action=='approach' and step.deadline==700 and step.remaining==120)
  for attempt=1,120 do
    assert(step.remaining==121-attempt)
    step=nativeObservePortalCrossing(step.remaining,over,over,nether)
    assert(step.action=='waiting')
  end
  assert(not step.remaining and step.reason=='no natural portal dimension transition was observed')
  assert(nativeObservePortalCrossing(0,nether,over,nether).action=='blocked')
  step=nativeObservePortalCrossing(1,over,nether,over)
  assert(step.action=='arrived' and step.dimension==over and not step.remaining)
  step=nativeObservePortalCrossing(1,'minecraft:the_end',nether,over)
  assert(step.action=='blocked' and step.reason=='the portal led to an unexpected dimension' and not step.remaining)
end

do
  local frame={x=8,y=64,z=2,axis='x'}
  local b=nativePortalExitBounds(frame)
  assert(b.x0==6 and b.y0==62 and b.z0==0 and b.x1==11 and b.y1==66 and b.z1==5)
  local exits=nativePortalExits(frame,{b.x0,b.y0,b.z0,b.x1,b.y1,b.z1},{
    ['8,63,1']='stone',['8,62,3']='dirt'
  })
  assert(#exits==2)
  local first=nativeNextPortalExit(exits,nil,100)
  assert(first.index==1 and first.deadline==700 and first.walkTicks==600)
  assert(first.target.x==8.5 and first.target.y==64 and first.target.z==1.5)
  local second=nativeNextPortalExit(exits,first,165)
  local target=second.target
  assert(second.index==2 and second.deadline==700 and second.walkTicks==535)
  assert(target.x==8.5 and target.y==63 and target.z==3.5)
  local arrived={x=target.x,y=target.y,z=target.z,onGround=true}
  assert(nativePortalExitReached(true,arrived,target,'air'))
  assert(not nativePortalExitReached(false,arrived,target,'air'))
  assert(not nativePortalExitReached(true,arrived,target,'nether_portal'))
  assert(not nativePortalExitReached(true,arrived,target,nil))
  assert(not nativePortalExitReached(true,arrived,target,''))
  assert(not nativePortalExitReached(true,arrived,first.target,'air'))
  arrived.onGround=false
  assert(not nativePortalExitReached(true,arrived,target,'air'))
  assert(nativeNextPortalExit(exits,first,700).reason=='the supported portal exit time expired')
  assert(nativeNextPortalExit(exits,second,700).reason=='no observed supported exit from the portal was actually reached')
end

do
  local over,nether='minecraft:overworld','minecraft:the_nether'
  local function retained(stage,remaining)
    return {kind='portal',id=44,status='working',actor='owner',recipient='owner',
      target={x=4,y=64,z=5},materials={obsidian={used=14}},trip={stage=stage,remaining=remaining,
        entered=true,home={x=4.5,y=64,z=5.25},entry={x=10,y=64,z=11,axis='x'}}}
  end
  local old,current=retained('arrival'),retained('arrival')
  current.notice='keep'
  assert(not nativeAdvanceSavedPortalTrip(old,current,over))
  assert(current.trip.stage=='arrival' and not current.trip.remaining)
  assert(nativeAdvanceSavedPortalTrip(old,current,nether))
  assert(current.trip.stage=='cooldown' and current.trip.remaining==320)
  assert(current.trip.entered and current.trip.returned==nil and current.trip.entry.x==10)
  assert(current.notice=='keep' and current.target.x==4 and current.materials.obsidian.used==14)
  assert(old.trip.stage=='arrival' and old.trip.remaining==nil)

  old=retained('cooldown',320)
  assert(nativeSavedPortalCooldownCheckpoint(old.trip).remaining==320)
  assert(nativePlanPortalCooldown(old.trip,over,'air',true,100).issue~='')
  assert(nativePlanPortalCooldown(old.trip,nether,nil,true,100).issue~='')
  assert(nativePlanPortalCooldown(old.trip,nether,'nether_portal',true,100).issue~='')
  assert(nativePlanPortalCooldown(old.trip,nether,'air',false,100).issue~='')
  assert(nativePlanPortalCooldown(retained('cooldown').trip,nether,'air',true,100).issue~='')
  local slice=nativePlanPortalCooldown(old.trip,nether,'air',true,100)
  assert(slice.before==320 and slice.ticks==5 and slice.readyAt==105 and slice.issue=='')
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'air',true,104))
  assert(not nativeSettlePortalCooldown(old,current,slice,over,'air',true,105))
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'',true,105))
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'nether_portal',true,105))
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'air',false,105))
  current.actor='other'
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'air',true,105))
  current.actor='owner'
  current.trip.home.x=9
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'air',true,105))
  current.trip.home.x=4.5
  current.status='cancelled'
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'air',true,105))
  current.status='working'
  assert(current.trip.remaining==320)
  assert(nativeSettlePortalCooldown(old,current,slice,nether,'air',true,105))
  assert(current.trip.remaining==315 and current.trip.stage=='cooldown' and current.trip.entry.z==11)
  assert(not nativeSettlePortalCooldown(old,current,slice,nether,'air',true,106))
  assert(not nativeSettlePortalCooldown(current,current,slice,nether,'air',true,106))
  assert(current.trip.remaining==315 and current.materials.obsidian.used==14 and current.notice=='keep')

  old,current=retained('cooldown',2),retained('cooldown',2)
  slice=nativePlanPortalCooldown(old.trip,nether,'air',true,200)
  assert(slice.ticks==2 and slice.readyAt==202)
  assert(nativeSettlePortalCooldown(old,current,slice,nether,'air',true,202))
  assert(current.trip.remaining==0 and not nativeSavedPortalCooldownCheckpoint(current.trip))
  assert(nativeAdvanceSavedPortalTrip(current,current,nether) and current.trip.stage=='return')
  assert(nativeAdvanceSavedPortalTrip(current,current,over) and current.trip.stage=='home')
  assert(not nativeAdvanceSavedPortalTrip(current,current,over) and current.trip.stage=='home')
  assert(nativeConfirmPortalDeparture(current,current,over,{x=4.5,y=64,z=5.25,onGround=true},true)
    and current.trip.stage=='complete' and current.trip.returned)
  assert(current.trip.remaining==0 and current.trip.home.z==5.25)
end

do
  local over,nether='minecraft:overworld','minecraft:the_nether'
  local entry={x=11,y=65,z=4,axis='x'}
  local arrival={x=3,y=70,z=-4,axis='z'}
  local exit={x=5,y=65,z=9,axis='z'}
  local function visit(stage,exact)
    return {kind='portal',id=44,status='working',actor='owner',recipient='owner',exact=exact,
      target={x=10.25,y=64,z=4},materials={obsidian={used=14}},trip={stage=stage,
        home={x=4.5,y=64,z=5.25}}}
  end
  local prior,current=visit('prepare',true),visit('prepare',true)
  assert(not nativeRecordPortalTripFrame(prior,current,'entry',nether,entry))
  assert(not nativeRecordPortalTripFrame(prior,current,'entry',over,exit))
  assert(not nativeRecordPortalTripFrame(prior,current,'entry',over,nil))
  current.recipient='other'
  assert(not nativeRecordPortalTripFrame(prior,current,'entry',over,entry))
  current.recipient='owner'
  current.target.x=10.5
  assert(not nativeRecordPortalTripFrame(prior,current,'entry',over,entry))
  current.target.x=10.25
  assert(nativeRecordPortalTripFrame(prior,current,'entry',over,entry))
  assert(current.trip.entry.x==11 and current.trip.entry.axis=='x' and not prior.trip.entry)
  assert(current.materials.obsidian.used==14 and current.trip.home.z==5.25 and not current.portal)
  assert(not nativeRecordPortalTripFrame(prior,current,'entry',over,entry))

  prior,current=visit('prepare',false),visit('prepare',false)
  assert(nativeRecordPortalTripFrame(prior,current,'entry',over,exit))
  assert(current.trip.entry.axis=='z' and current.target.x==10.25)
  prior,current=visit('cooldown',true),visit('cooldown',true)
  prior.trip.entry,current.trip.entry=entry,entry
  assert(not nativeRecordPortalTripFrame(prior,current,'arrival',over,arrival))
  assert(nativeRecordPortalTripFrame(prior,current,'arrival',nether,arrival))
  assert(current.trip.entry.x==11 and current.trip.arrival.z==-4 and not current.trip.returnArrival)

  prior,current=visit('home',true),visit('home',true)
  prior.trip.entry,current.trip.entry=entry,entry
  prior.trip.arrival,current.trip.arrival=arrival,arrival
  assert(not nativeRecordPortalTripFrame(prior,current,'returnArrival',nether,exit,{x=5.5,y=65,z=9.5}))
  assert(not nativeRecordPortalTripFrame(prior,current,'returnArrival',over,exit,{x=5.5,y=65,z=8.5}))
  assert(nativeRecordPortalTripFrame(prior,current,'returnArrival',over,exit,{x=5.5,y=65,z=10.5}))
  assert(current.trip.returnArrival.z==9 and current.trip.returnArrival.axis=='z')
  assert(current.trip.entry.x==11 and current.trip.arrival.x==3 and current.trip.home.z==5.25)
end

do
  local over,nether='minecraft:overworld','minecraft:the_nether'
  local function visit()
    return {kind='portal',id=44,status='working',actor='owner',recipient='owner',
      target={x=12,y=64,z=4},materials={obsidian={used=14}}}
  end
  local prior,current=visit(),visit()
  local start={x=2.25,y=64,z=-4.5,onGround=false}
  assert(not nativeRetainPortalDeparture(prior,current,nether,start))
  assert(not nativeRetainPortalDeparture(prior,current,over,{x=2,y=64}))
  current.recipient='other'
  assert(not nativeRetainPortalDeparture(prior,current,over,start))
  current.recipient='owner'
  local ok,why,created=nativeRetainPortalDeparture(prior,current,over,start)
  assert(ok and not why and created and not prior.trip)
  local trip=current.trip
  assert(trip.stage=='prepare' and trip.home.z==-4.5 and trip.home.grounded==false)
  ok,why,created=nativeRetainPortalDeparture(prior,current,nether,{x=7,y=72,z=4,onGround=true})
  assert(ok and not why and not created and current.trip==trip and trip.home.x==2.25)
  assert(current.materials.obsidian.used==14 and current.target.x==12)

  trip.stage='arrival'
  local next=nativeNextPortalVisitStep(trip,nether)
  assert(next.action=='observeArrival')
  trip.arrival={x=3,y=65,z=7,axis='z'}
  next=nativeNextPortalVisitStep(trip,nether,next.cursor)
  assert(next.action=='exitArrival')
  next=nativeNextPortalVisitStep(trip,nether,next.cursor)
  assert(next.action=='beginOutsideWait')
  trip.stage='cooldown'
  next=nativeNextPortalVisitStep(trip,nether,next.cursor)
  assert(next.action=='waitOutside')
  next=nativeNextPortalVisitStep(trip,nether,next.cursor)
  assert(next.action=='advance')
  trip.stage='return'
  next=nativeNextPortalVisitStep(trip,nether,next.cursor)
  assert(next.readDimension and not next.action and not next.cursor)
  assert(nativeNextPortalVisitStep(trip,nether).action=='crossReturn')
  assert(nativeNextPortalVisitStep({stage='home'},nether,nil,'changed dimension').issue=='changed dimension')
  assert(nativeNextPortalVisitStep({stage='unknown',entered=true,returned=true},over).issue)

  trip.stage='home'
  local walk=nativePortalDepartureWalk(current)
  assert(walk.target.x==2.25 and walk.target.z==-4.5 and walk.distance==0.3 and walk.ticks==1200)
  local at={x=2.25,y=64,z=-4.5,onGround=true}
  assert(not nativeConfirmPortalDeparture(current,current,over,at,true))
  trip.entered=true
  assert(not nativeConfirmPortalDeparture(current,current,over,at,false))
  assert(not nativeConfirmPortalDeparture(current,current,nether,at,true))
  assert(not nativeConfirmPortalDeparture(current,current,over,{x=2.25,y=64,z=-4.5,onGround=false},true))
  assert(not nativeConfirmPortalDeparture(current,current,over,{x=2.25,y=64,z=-3.5,onGround=true},true))
  assert(trip.stage=='home' and not trip.returned)
  assert(nativeConfirmPortalDeparture(current,current,over,at,true))
  assert(trip.stage=='complete' and trip.returned and trip.home.grounded==false)
  next=nativeNextPortalVisitStep(trip,over)
  assert(next.complete and not next.action and not next.readDimension)
end

do
  local target={x=60.25,y=64,z=5.5}
  local visit={kind='portal',id=6,exact=true,target=target,
    trip={stage='prepare',home={x=0.5,y=64,z=5.5}}}
  local plan=nativePlanPortalTripEntry(visit)
  assert(not plan.retained and plan.target.x==60.25)
  local frame={x=61,y=65,z=5,axis='x'}
  visit.trip.entry=frame
  plan=nativePlanPortalTripEntry(visit)
  assert(plan.retained and not plan.target)
  visit.trip.entry=nil

  local function portal(id,x,status,lit)
    return {kind='portal',id=id,status=status,portal={x=x,y=64,z=5,lit=lit},
      materials={obsidian={used=14}}}
  end
  local rows={portal(6,60,'done',true),portal(1,60,'blocked',true),portal(2,15,'done',true),
    portal(3,60,'done',true),portal(4,60,'done',false),portal(5,60,'done',true)}
  local actor={x=0.5,y=64,z=5.5}
  local first,old=nativeNextReusablePortal(rows,visit,actor)
  assert(first.index==4 and old==rows[4] and first.opening.x==61 and first.approach.x==61.5)
  local second
  second,old=nativeNextReusablePortal(rows,visit,actor,first.index)
  assert(second.index==6 and old==rows[6] and second.opening.z==5)
  assert(not nativeNextReusablePortal(rows,visit,actor,second.index) and rows[4].materials.obsidian.used==14)
  visit.exact=false
  assert(not nativePlanPortalTripEntry(visit).target)
  first,old=nativeNextReusablePortal(rows,visit,actor)
  assert(first.index==3 and old==rows[3])
  assert(not nativeNextReusablePortal(rows,visit,actor,first.index))
  second,old=nativeNextReusablePortal(rows,visit,{x=16,y=64,z=5.5},first.index)
  assert(second.index==4 and old==rows[4])
end
