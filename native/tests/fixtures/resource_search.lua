do
  local feet={x=0,y=64,z=0,onGround=true}
  local options={{x=-2,y=64,z=0},{x=2,y=64,z=0},{x=6,y=60,z=0},{x=97,y=60,z=0}}
  local localRange={range=40,depth=24,tries=2}
  local legs=nativeResourceLegs(options,feet,feet,{},'ore',96,96,localRange)
  assert(#legs.points==2 and legs.points[1].y==60 and legs.points[2].x==2 and not legs.needsDescent)
  legs=nativeResourceLegs(options,feet,feet,{mineDomain={x=50,y=64,z=0}},'ore',96,96,localRange)
  assert(#legs.points==0)
  legs=nativeResourceLegs({options[1],options[2]},feet,feet,{flatHops=2},'ore',96,96,localRange)
  assert(legs.needsDescent)
  legs=nativeResourceLegs({options[1],options[2]},feet,feet,{flatHops=2,followLevel=true},'ore',96,96,localRange)
  assert(not legs.needsDescent and legs.points[1].x==2)
  legs=nativeResourceLegs({options[3],{x=1,y=59,z=0}},feet,feet,{},'wood',96,96,localRange)
  assert(#legs.points==1 and legs.points[1].y==60)
  local search={flatHops=2,workHops=3,visited={options[1],options[2]},blocked={},followLevel=true}
  local actual={x=6.5,y=60,z=0.5,onGround=true}
  local arrived,changed=nativeRecordResourceLeg(search,options[3],feet,actual,true,2)
  assert(arrived and changed and search.workHops==4 and search.flatHops==0 and search.visited[3].x==6.5)
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,actual,true,2)
  assert(arrived and not changed and #search.visited==3 and search.workHops==4)
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,{x=6.5,y=60,z=0.5,onGround=false},true,2)
  assert(not arrived and changed and search.blocked[1]==options[3])
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,{x=6.9,y=60,z=0.5,onGround=true},true,2)
  assert(not arrived and changed and #search.blocked==2)
  arrived,changed=nativeRecordResourceLeg(search,options[3],feet,{x=6.5,y=60,onGround=true},true,2)
  assert(not arrived and not changed and #search.blocked==2 and #search.visited==3)
  
  local pending=nativePlanResourceBacktrack(search)
  assert(pending==search.backtrack and pending.index==2 and pending.point==search.visited[2])
  -- The two positions become independent tables after durable serialization.
  pending.point={x=2,y=64,z=0}
  assert(not nativeCommitResourceBacktrack(search,pending,{x=2,y=64,onGround=true},true))
  assert(not nativeCommitResourceBacktrack(search,pending,{x=3,y=64,z=0,onGround=true},true))
  assert(not nativeCommitResourceBacktrack(search,pending,{x=2,y=64,z=0,onGround=false},true))
  assert(not nativeCommitResourceBacktrack(search,{index=2,point=pending.point},{x=2,y=64,z=0,onGround=true},true))
  assert(not search.backtracked['2'] and search.backtrack==pending and search.workHops==4)
  assert(nativeCommitResourceBacktrack(search,pending,{x=2.1,y=64,z=.1,onGround=true},true))
  assert(search.backtracked['2'] and search.backtrack==nil and #search.visited==3 and search.workHops==4)
  assert(not nativeCommitResourceBacktrack(search,pending,{x=2,y=64,z=0,onGround=true},true))
  assert(nativePlanResourceBacktrack(search).index==1)
  local exhausted={visited=options,backtracked={['1']=true,['2']=true,['3']=true}}
  assert(nativePlanResourceBacktrack(exhausted)==nil and exhausted.backtrack==nil)
  local home={x=5.4467523447506,y=-59,z=7.5396333454268}
  local stopped={x=5.2463309933372,y=-59,z=7.7533944153975,onGround=true}
  assert(nativeGroundedResourcePoint(home,stopped,.3))
  stopped.y=-59.3
  assert(not nativeGroundedResourcePoint(home,stopped,.3))
end

do
  local entrance={x=0,y=64,z=0,mark='entrance'}
  local center={x=0,y=64,z=3}
  local rejected={x=8,y=64,z=3}
  local nextCell={x=0,y=63,z=6}
  local explore={center=center,visited={entrance,center},route={1,2},pathSchema=1,
    hops=1,workHops=1,blocked={}}
  local request={target={x=.5,y=64,z=.5},explore=explore}
  local action,attempt,indices=nativeBeginMineFrontier(request,rejected,3,2)
  assert(action=='mineFrontierPlanned' and attempt.tries==1 and explore.pending==attempt and indices[2]==2)
  local replaced={x=8,y=64,z=3,tries=2}
  explore.pending=replaced
  assert(nativeFinishMineFrontier(request,attempt,indices,{x=8.5,y=64,z=3.5,onGround=true},true,3)=='mineFrontierStale')
  local stale={1,3}
  assert(nativeFinishMineFrontier(request,replaced,stale,{x=8.5,y=64,z=3.5,onGround=true},true,3)=='mineFrontierStale')
  assert(explore.pending==replaced and #explore.blocked==0 and explore.workHops==1)
  action,attempt=nativeBeginMineFrontier(request,rejected,3,2)
  assert(action=='mineFrontierSpent' and attempt.tries==3 and not explore.pending and explore.blocked[1].x==8)

  action,attempt,indices=nativeBeginMineFrontier(request,nextCell,3,2)
  assert(action=='mineFrontierPlanned' and attempt.tries==1)
  assert(nativeFinishMineFrontier(request,attempt,indices,{x=.5,y=63,z=6.5,onGround=false},true,3)=='mineFrontierFailed')
  assert(explore.blocked[2].z==6 and not explore.pending and #explore.visited==2 and explore.hops==1)

  local safe={x=1,y=63,z=6}
  action,attempt,indices=nativeBeginMineFrontier(request,safe,3,2)
  local saved={x=attempt.x,y=attempt.y,z=attempt.z,tries=attempt.tries}
  assert(action=='mineFrontierPlanned' and nativeFinishMineFrontier(request,saved,indices,
    {x=1.5,y=63,z=6.5,onGround=true},true,3)=='mineFrontierReached')
  assert(not explore.pending and explore.center.x==1 and explore.visited[1]==entrance and #explore.visited==3
    and #explore.route==3 and explore.route[3]==3 and explore.hops==2 and explore.workHops==2)
  assert(nativeFinishMineFrontier(request,saved,indices,{x=1.5,y=63,z=6.5,onGround=true},true,3)=='mineFrontierStale')
  assert(nativeBeginMineFrontier(request,rejected,3,2)=='mineFrontierStale' and explore.hops==2)
end

do
  local first={x=0,y=64,z=0}
  local abandoned={x=3,y=64,z=0}
  local junction={x=0,y=64,z=3,tag='original'}
  local leaf={x=0,y=64,z=6}
  local explore={visited={first,abandoned,junction,leaf},center=leaf,route={1,3,4},
    pathSchema=1,hops=3,workHops=4,approachNext=4}
  local request={target={x=.4,y=64,z=.5},explore=explore,prospect={work=2}}
  assert(not nativeBeginMineBacktrack(request,true,24,6) and explore.backtrack==nil)
  explore.workHops=3
  assert(nativeBeginMineBacktrack(request,true,24,6))
  local pending,target=nativeMineBacktrackTarget(request,24)
  assert(pending.from==4 and pending.parent==3 and pending.countWork and target.z==3.5)
  local saved={from=4,parent=3,countWork=true}
  assert(nativeFinishMineBacktrack(request,saved,target,{x=.5,y=64,z=3.5,onGround=false},true,24)=='mineParentBlocked')
  assert(nativeFinishMineBacktrack(request,saved,target,{x=.5,y=64,onGround=true},true,24)=='mineParentBlocked')
  assert(explore.approachBlocked.leg==2 and explore.approachBlocked.z==3.5
    and explore.backtrack==pending and explore.workHops==3 and #explore.route==3)
  pending.countWork=false
  assert(nativeFinishMineBacktrack(request,saved,target,{x=.5,y=64,z=3.5,onGround=true},true,24)=='mineJunctionChanged')
  pending.countWork=true
  assert(nativeFinishMineBacktrack(request,saved,{x=.5,y=64,z=1.5},{x=.5,y=64,z=3.5,onGround=true},true,24)=='mineJunctionChanged')
  assert(nativeFinishMineBacktrack(request,saved,target,{x=.5,y=64,z=3.5,onGround=true},true,24)=='mineParentReached')
  assert(not explore.backtrack and not explore.approachBlocked and explore.pathSchema==1 and explore.approachNext==3)
  assert(explore.route[1]==1 and explore.route[2]==3 and #explore.route==2 and explore.center.z==3)
  assert(#explore.visited==4 and explore.visited[2]==abandoned and explore.visited[3].tag=='original'
    and explore.hops==3 and explore.workHops==4 and request.prospect.work==2)
  assert(nativeFinishMineBacktrack(request,saved,target,{x=.5,y=64,z=3.5,onGround=true},true,24)=='mineJunctionChanged')

  local legacy={target=request.target,explore={visited={first,junction},center=junction,hops=1}}
  assert(nativeBeginMineBacktrack(legacy,nil,24,6))
  local old,entrance=nativeMineBacktrackTarget(legacy,24)
  assert(old.from==2 and old.parent==1 and old.countWork==nil and entrance.x==.4)
  assert(nativeFinishMineBacktrack(legacy,old,entrance,{x=.4,y=64,z=.5,onGround=true},true,24)=='mineParentReached')
  assert(legacy.explore.workHops==nil and legacy.explore.hops==1 and #legacy.explore.visited==2)
end

do
  local entrance={x=.4,y=64,z=.5,onGround=true}
  local junction={x=9.5,y=61,z=.5,onGround=true}
  local leaf={x=17.5,y=58,z=.5,onGround=true}
  local backtrack={from=4,parent=3}
  local request={id=41,target=entrance,returnedFromMine=true,explore={
    visited={{x=0,y=64,z=0},{x=0,y=61,z=5},{x=9,y=61,z=0},{x=17,y=58,z=0}},
    route={1,3,4},pathSchema=1,center={x=17,y=58,z=0},backtrack=backtrack,
    hops=3,workHops=2,approachNext=3}}
  local e=request.explore
  assert(nativePlanMineApproach(request,leaf,nil,24,4,3)=='mineApproachReady')
  assert(nativePlanMineApproach(request,entrance,{request=7},24,4,3)=='mineApproachExitOwned')
  local plan,first,last=nativePlanMineApproach(request,entrance,nil,24,4,3)
  assert(plan=='mineApproachWalk' and first==1 and last==2 and not nativeBeginMineApproach(request,3,24))
  local step=nativeBeginMineApproach(request,1,24)
  assert(step.point.x==.4 and e.approachNext==1)
  assert(nativeFinishMineApproach(request,step,entrance,true,nil,24)=='mineApproachReached')
  request.returnedFromMine=nil -- The actor captures its own exit after the arrival.
  assert(e.approachNext==2 and not e.approachBlocked)
  local nextLeg=nativeBeginMineApproach(request,2,24)
  assert(nextLeg.point.x==9.5 and nextLeg.indices[2]==3)
  assert(nativeFinishMineApproach(request,nextLeg,junction,true,{request=7},24)=='mineApproachExitChanged')
  e.visited[3].x=8 -- Same index with a different physical endpoint after the yield.
  assert(nativeFinishMineApproach(request,nextLeg,junction,true,{request=41},24)=='mineApproachChanged')
  e.visited[3].x=9
  assert(e.approachNext==2 and not e.approachBlocked)
  assert(nativeFinishMineApproach(request,nextLeg,{x=9.5,y=61},true,nil,24)=='mineApproachBlocked')
  assert(e.approachBlocked.leg==2 and e.approachBlocked.x==9.5 and e.approachNext==2)
  assert(nativeFinishMineApproach(request,nextLeg,{x=9.5,y=61,z=.5,onGround=false},true,nil,24)=='mineApproachBlocked')
  assert(nativeFinishMineApproach(request,nextLeg,junction,true,{request=41},24)=='mineApproachReached')
  assert(nativeFinishMineApproach(request,nextLeg,junction,true,{request=41},24)=='mineApproachChanged')
  assert(e.approachNext==3 and not e.approachBlocked and e.backtrack==backtrack
    and #e.visited==4 and #e.route==3 and e.hops==3 and e.workHops==2)
end

do
  local request={id=41,dimension='minecraft:overworld',target={x=.4,y=64,z=.5},returnedFromMine=true}
  local survey={visited={{x=0,y=64,z=0},{x=3,y=63,z=0},{x=0,y=61,z=6}},
    route={1,3},pathSchema=1,center={x=0,y=61,z=6},hops=2}
  assert(not nativeCaptureMineExit(request,survey,3,51,24) and request.returnedFromMine)
  local route=nativeCaptureMineExit(request,survey,2,51,24)
  assert(route.schema==1 and route.request==41 and route.at==51 and route.dimension==request.dimension and
    route.entrance.x==.4 and #route.points==2 and route.points[2].z==6.5 and route.next==2 and not request.returnedFromMine)
  local function saved()
    return {schema=1,request=41,at=51,dimension=request.dimension,entrance={x=.4,y=64,z=.5},
      points={{x=.4,y=64,z=.5},{x=.5,y=61,z=6.5}},next=2,extra='preserve'}
  end
  local stance={x=.5,y=61,z=6.5,onGround=true}
  local current=saved()
  assert(nativeMineExitCurrent(route,current,24) and nativeMineExitWaypoint(current,24).z==6.5)
  current.points[2].z=7.5
  assert(not nativeMineExitCurrent(route,current,24) and nativeCommitMineExitLeg(route,current,stance,true,24)=='mineExitChanged')
  current=saved()
  current.at=52
  assert(nativeCommitMineExitLeg(route,current,stance,true,24)=='mineExitChanged')
  current=saved()
  assert(nativeCommitMineExitLeg(route,current,{x=.5,y=61,onGround=true},true,24)=='mineExitBlocked')
  assert(nativeCommitMineExitLeg(route,current,{x=.5,y=61,z=6.5,onGround=false},true,24)=='mineExitBlocked' and current.next==2)
  assert(nativeCommitMineExitLeg(route,current,stance,true,24)=='mineExitReached' and current.next==1 and current.extra=='preserve')
  assert(nativeCommitMineExitLeg(route,current,stance,true,24)=='mineExitChanged' and current.next==1)
  local rows={request,{id=87,recipient='other'}}
  assert(not nativeCompleteMineExit(rows,route,current,24) and not request.returnedFromMine)
  local final=nativeMineExitWaypoint(current,24)
  final.onGround=true
  local last=current
  current=saved()
  current.next=1
  assert(nativeCommitMineExitLeg(last,current,final,true,24)=='mineExitReached')
  local point,done=nativeMineExitWaypoint(current,24)
  assert(not point and done and nativeCompleteMineExit(rows,current,current,24)
    and request.returnedFromMine and not rows[2].returnedFromMine and rows[2].recipient=='other')
end

do
  local entrance={x=.4,y=69,z=.5}
  local feet={x=.5,y=51,z=.5,onGround=true}
  local waypoint={x=5.5,y=56,z=.5}
  local function mine(id,status,dimension,returned)
    return {id=id,kind='mine_ore',status=status,dimension=dimension or 'minecraft:overworld',
      target=entrance,returnedFromMine=returned,count=4,minedBlocks=0,recipient='owner'}
  end
  local older,selected=mine(41,'done'),mine(42,'blocked')
  local rows={mine(50,'done',nil,true),selected,mine(51,'active'),older,mine(52,'blocked','minecraft:the_nether')}
  local function saved()
    return nativeLegacyMineExit(rows,feet,51,4,40)
  end
  local route,current=saved(),saved()
  assert(route.request==42 and route.at==51 and route.legacy and route.steps==0 and route.entrance.x==.4)
  assert(selected.status=='blocked' and selected.count==4 and selected.minedBlocks==0)
  assert(not nativeLegacyMineExit(rows,{x=.5,y=51},51,4,40))
  local plan,direct=nativePlanLegacyMineAscent(route,feet,2)
  assert(plan=='mineAscentObserve' and not direct)
  assert(nativeStageLegacyMineAscent(route,current,waypoint,2))
  local pending=current.pending
  local restarted=saved()
  restarted.pending={x=pending.x,y=pending.y,z=pending.z}
  plan,direct=nativePlanLegacyMineAscent(restarted,{x=.5,y=60,z=.5,onGround=true},2)
  assert(plan=='mineAscentResume' and direct.x==waypoint.x and direct.y==waypoint.y)
  assert(not nativeStageLegacyMineAscent(current,restarted,entrance,2))
  restarted.at=52
  assert(nativeCommitLegacyMineAscent(current,restarted,feet,false)=='mineExitChanged')
  restarted.at=51
  assert(nativeCommitLegacyMineAscent(current,restarted,{x=5.5,y=56,z=.5,onGround=false},true)=='mineExitBlocked')
  assert(restarted.steps==0 and restarted.blocked[1].x==waypoint.x and not restarted.pending)
  assert(not nativeMineExitCurrent(current,restarted,24) and not nativeCompleteMineExit(rows,current,restarted,24))
  local reached=saved()
  reached.pending=pending
  assert(nativeCommitLegacyMineAscent(current,reached,{x=5.5,y=56,z=.5,onGround=true},true)=='mineExitReached')
  assert(reached.steps==1 and not reached.pending and #reached.blocked==0)
  assert(nativeCommitLegacyMineAscent(current,reached,feet,true)=='mineExitChanged')
  plan,direct=nativePlanLegacyMineAscent(reached,feet,1)
  assert(plan=='mineAscentFinish' and not direct)
  plan,direct=nativePlanLegacyMineAscent(reached,{x=.5,y=57,z=.5,onGround=true},1)
  assert(plan=='mineAscentFinish' and direct.x==entrance.x)
end

do
  local origin={x=5.5,y=64,z=4.5,onGround=true}
  local step={item='diamond',mineOrigin=origin}
  local dig={steps=1,destination=origin,opened={}}
  local search={dig=dig,workHops=3}
  local allowed,retained,reached=nativeBeginResourceAccessSurvey(search,step,origin)
  assert(allowed and retained and reached and search.mineDomain==origin)
  origin.onGround=false
  allowed,retained,reached=nativeBeginResourceAccessSurvey(search,step,origin)
  assert(allowed and retained and not reached and search.workHops==3)
  step.item='cobblestone'
  allowed,retained,reached=nativeBeginResourceAccessSurvey(search,step,origin)
  assert(not allowed and not retained and not reached and search.dig==dig)
  assert(nativeRetireUnissuedAccess(search)=='accessRefusalRetain' and dig.destination==origin)

  dig.steps=0;dig.cells={{x=5,y=64,z=4}};dig.destination=nil
  assert(nativeRetireUnissuedAccess(search)=='accessRefusalMissingDestination' and dig.cells[1].x==5)
  dig.destination=origin
  dig.opened[3]={x=5,y=64,z=4,block='stone'}
  assert(nativeRetireUnissuedAccess(search)=='accessRefusalRetain' and dig.opened[3].block=='stone')
  dig.opened[3]=nil
  assert(nativeRetireUnissuedAccess(search)=='accessRefusalRelease' and dig.attempted['5,64,4'])
  assert(not dig.cells and not dig.destination and search.workHops==3)
end

do
  local origin={x=5.5,y=64,z=4.5,onGround=true}
  local here={x=32.54,y=60,z=4.5,onGround=true}
  local a={returnTo=origin,search={workHops=6,flatHops=4,visited={origin,here}},step={count=3,harvested=1}}
  assert(not nativeRetainResourceTrip(a,{x=32.54,y=60},'first',false) and not a.trip)
  local trip,changed=nativeRetainResourceTrip(a,here,'first',false)
  assert(changed and a.trip==trip and trip.job=='first' and trip.point.x==here.x and trip.point.grounded)
  local retry,created=nativeRetainResourceTrip(a,origin,'second',false)
  assert(retry==trip and not created and retry.job=='first' and retry.point.x==here.x)
  assert(nativeResumeResourceTrip(a,'second')=='returnToOrigin')
  assert(not nativeCommitResourceTravel(a,trip,here,true,'parkTrip'))
  assert(not nativeCommitResourceTravel(a,trip,{x=5.5,y=64,onGround=true},true,'parkTrip'))
  assert(nativeCommitResourceTravel(a,trip,origin,true,'parkTrip') and trip.returned and not a.returned)
  assert(nativeResumeResourceTrip(a,'first')=='returnToOrigin' and nativeResumeResourceTrip(a,'second')=='reenterFrontier')
  assert(nativeResourceTripAction(trip,false,true)=='returnToOrigin')
  assert(nativeResourceTripAction(trip,false,false)=='reenterFrontier')
  assert(not nativeCommitResourceTravel(a,trip,origin,true,'resumeTrip'))
  assert(not nativeCommitResourceTravel(a,{},here,true,'resumeTrip') and a.search.workHops==6)
  assert(nativeCommitResourceTravel(a,trip,here,true,'resumeTrip') and not a.trip)
  assert(not nativeCommitResourceTravel(a,trip,here,true,'resumeTrip') and a.search.workHops==0
    and a.search.flatHops==4 and #a.search.visited==2 and a.step.harvested==1)

  trip=nativeRetainResourceTrip(a,here,'second',true)
  assert(trip.exhausted and nativeResumeResourceTrip(a,'third')=='returnExhausted')
  assert(nativeCommitResourceTravel(a,trip,origin,true,'parkTrip') and trip.returned and trip.exhausted)
  assert(not nativeCommitResourceTravel(a,trip,here,true,'resumeTrip') and nativeResumeResourceTrip(a,'third')=='returnExhausted')
  assert(not nativeCommitResourceTravel(a,nil,origin,true,'returnMaterials') and a.trip==trip)
  a.returning=true
  assert(nativeResumeResourceTrip(a,'third')=='finishRecordedReturn' and not a.trip and a.returning)
  assert(not nativeCommitResourceTravel(a,nil,here,true,'returnMaterials') and a.returning)
  assert(nativeCommitResourceTravel(a,nil,origin,true,'returnMaterials') and a.returned and not a.returning
    and a.step.harvested==1 and a.step.count==3)
end
