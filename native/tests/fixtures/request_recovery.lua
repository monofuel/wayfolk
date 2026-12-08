do
  local road={id=30,kind='road',status='working',sender='Owner',actor='owner',recipient='owner',
    destination='workshop',repairNetwork=true,retryClock=1700000020}
  local blocker='the road floor changed; preserving the new block'
  local notice=nativeFinishRequestedRoad(road,false,blocker,nil,100)
  assert(notice=='Owner, The road is unfinished: '..blocker..". I'll keep its progress and retry.")
  assert(road.status=='blocked' and road.error==blocker and road.blockedAt==100 and road.retryAt==700)
  assert(not nativeFinishRequestedRoad(road,false,blocker,nil,101) and road.retryAt==701)
  assert(road.id==30 and road.destination=='workshop' and road.actor=='owner' and road.recipient=='owner')
  assert(road.retryClock==1700000020 and road.repairNetwork)
  assert(nativeFinishRequestedRoad(road,true,nil,{purpose='the Workshop'},701)=='The road to the Workshop is ready.')
  assert(road.status=='done' and road.error==nil and road.destination=='workshop')
end

do
  local output={item='shears',count=2,delivered=1}
  local original={id=7,kind='craft',status='working',actor='owner',recipient='owner',
    outputs={output},retryClock=8600,requestedDestination='Tool Order'}
  local committed,notice=nativeCommitRequestFailure(original,false,100,nil)
  assert(committed and notice:find('2 pairs of shears',1,true))
  assert(original.status=='blocked' and original.failures==1 and original.blockedAt==100 and original.retryAt==1300)
  assert(original.outputs[1]==output and original.outputs[1].delivered==1 and original.id==7)
  assert(original.actor=='owner' and original.recipient=='owner' and original.requestedDestination=='Tool Order')
  assert(original.retryClock==8600 and original.error=='the work stopped unexpectedly')
  assert(nativeCommitRequestFailure(original,false,101,nil)==nil and original.failures==1)

  committed,notice=nativeCommitRequestFailure(original,false,1300,nil)
  assert(committed and notice==nil and original.failures==2 and original.retryAt==3700)
  assert(nativeCommitRequestFailure(original,false,1301,nil)==nil and original.failures==2)
  original.status='working'
  nativeCommitRequestFailure(original,false,3700,{retryAt=3700.5})
  assert(original.failures==3 and original.retryAt==3700)
  original.status='working'
  nativeCommitRequestFailure(original,false,4000,nil)
  assert(original.failures==4 and original.retryAt==10000)

  local loan={status='parked',kind='consolidate_food',consolidation={batch={count=12}}}
  committed,notice=nativeCommitRequestFailure(loan,true,100,nil)
  assert(committed and loan.status=='parked' and loan.consolidation.batch.count==12 and notice:find('loan remains reserved',1,true))
  local ended={status='cancelled',finishedAt=890}
  assert(nativeCommitRequestFailure(ended,false,891,nil)==nil and ended.finishedAt==890 and ended.failures==nil)
  assert(nativeOwnsRequestWork({pending={}}) and nativeOwnsRequestWork({plan={treeScaffold={}}}))
  assert(nativeOwnsRequestWork({temporary={dirt=true}}) and nativeOwnsRequestWork({excavations={stone=true}}))
  assert(not nativeOwnsRequestWork({plan={},temporary={},excavations={}}))
  assert(nativeJoinedItems({'two sticks','one table','three torches'})=='two sticks, one table and three torches')
end

do
  local storage={item='bread',count=7}
  local delivery={x=81,y=63,z=4}
  local rows={
    {id=1,status='done',completionOrder=14},
    {id=2,status='done'},
    {id=3,status='cancelled'},
    {id=4,status='unsupported',toolPreparation=storage},
    {id=5,status='parked'},
    {id=6,status='parked',consolidation={moved=3}},
    {id=7,status='parked',outputs={{item='shears',count=2,delivered=1,destination=delivery}}},
    {id=8,status='working'},
    {id=9,status='queued'},
    {id=10,status='blocked'},
    {id=11,status='rejected'},
    {id=12,status='parked'},
  }
  local kept=nativeAcceptedRequestQueue(rows,{payload={id=3}},
    {kind='request',payload={id=1}},{kind='request',payload={id=4}})
  assert(#rows==12 and #kept==9)
  assert(kept[1]==rows[1] and kept[2]==rows[3] and kept[3]==rows[4]
    and kept[4]==rows[6] and kept[5]==rows[7] and kept[9]==rows[12])
  assert(kept[5].outputs[1].destination==delivery and kept[3].toolPreparation==storage)
  assert(nativeReadAcceptedRequest(kept,7)==rows[7] and nativeReadAcceptedRequest(kept,'7')==nil)
  local active={}
  for id=1,8 do active[id]={id=id,status='queued'} end
  assert(nativeAcceptedRequestQueue(active,nil,nil,nil)==nil)
  assert(not nativeCanAcceptRequestCount(active,1))
  active[8].status='done'
  assert(nativeCanAcceptRequestCount(active,1) and not nativeCanAcceptRequestCount(active,2))

  local original={id=82,status='blocked',retryAt=2402,retryClockTick=2402,retryClock=1700000120.1,
    toolPreparation=storage,actor='requester',outputs={{destination=delivery}}}
  local journal={rows[1],original}
  local updated={id=82,status='blocked',retryAt=2402,toolPreparation={},actor=original.actor,outputs=original.outputs}
  assert(nativeCommitAcceptedRequest(journal,updated,102,1700000000,10,false)==nil)
  assert(journal[2]==updated and updated.toolPreparation==storage and updated.outputs[1].destination==delivery)
  assert(updated.retryClock==original.retryClock and updated.retryClockTick==2402)
  local newlyBlocked={id=82,status='blocked',retryAt=2502,actor=updated.actor,outputs=updated.outputs}
  assert(nativeCommitAcceptedRequest(journal,newlyBlocked,102,1700000000,10,false)==nil)
  assert(newlyBlocked.retryClock==1700000120 and newlyBlocked.retryClockTick==2502)
  newlyBlocked.status='done'
  newlyBlocked.error='earlier blocker'
  assert(nativeCommitAcceptedRequest(journal,newlyBlocked,400,1700000200,10,false)==15)
  assert(newlyBlocked.finishedAt==400 and newlyBlocked.completionOrder==15 and newlyBlocked.error==nil
    and newlyBlocked.retryAt==nil and newlyBlocked.retryClock==nil and newlyBlocked.retryClockTick==nil
    and newlyBlocked.toolPreparation==storage and newlyBlocked.outputs[1].destination==delivery)
  assert(nativeCommitAcceptedRequest(journal,newlyBlocked,70,1700000300,15,false)==nil)
  assert(newlyBlocked.finishedAt==400 and newlyBlocked.completionOrder==15)
end

do
  local work={item='wooden_pickaxe',upgrade=true,target=1,plainTarget=1,reserve={oak_log=1,stick=2}}
  local other={id=84,toolPreparation={reserve={stick=7}},retryClock=1700000998}
  local request={id=85,actor='owner',recipient='owner',retryClock=1700000999,
    outputs={{item='iron_pickaxe',count=1,delivered=0,destination={x=9,y=60,z=5}}}}
  local rows={other,request}
  local current={}
  local remote={id='remote-job',kind='remote',plan={keep='untouched'}}
  local companion={id='companion-job',kind='request',payload={id=request.id}}
  local bound=nativeBoundJobRequestId(remote,{request=request.id})
  assert(bound==request.id and nativeBoundJobRequestId(companion)==bound
    and not nativeBoundJobRequestId(remote,{}) and not nativeBoundJobRequestId(nil,rows))

  local owner,recipe,row=nativeOwnedToolPreparation(current,remote,bound,rows,work,true)
  assert(owner=='request:85' and recipe==work and row==request and request.toolPreparation==work)
  assert(remote.plan.keep=='untouched' and remote.plan.toolPreparation==nil and not current.toolPreparation)
  assert(not nativeOwnedToolPreparation(current,companion,'85',rows,nil,true))
  assert(not nativeOwnedToolPreparation(current,remote,123,rows,nil,true))
  assert(not nativeOwnedToolPreparation(nil,remote,bound,rows,nil,true))
  owner,recipe,row=nativeOwnedToolPreparation(current,companion,bound,rows,nil,false)
  assert(owner=='request:85' and recipe==work and row==request and request.toolPreparation.reserve.stick==2)
  owner,recipe,row=nativeOwnedToolPreparation(current,companion,bound,rows,nil,true)
  assert(owner=='request:85' and not recipe and row==request and not request.toolPreparation)
  assert(other.toolPreparation.reserve.stick==7 and other.retryClock==1700000998
    and request.retryClock==1700000999 and request.actor==request.recipient
    and request.outputs[1].destination.x==9 and request.outputs[1].delivered==0)

  local job={id='homestead',kind='homestead'}
  owner,recipe=nativeOwnedToolPreparation(current,job,nil,nil,work,true)
  assert(owner=='job:homestead' and recipe==work and job.plan.toolPreparation==work)
  owner,recipe=nativeOwnedToolPreparation(current,nil,nil,nil,work,true)
  assert(owner=='task' and recipe==work and current.toolPreparation==work)
  nativeOwnedToolPreparation(current,job,nil,nil,nil,true)
  assert(not job.plan.toolPreparation and current.toolPreparation==work)
end

do
  local function receipt(id,ingredients,reserve,funds,hold)
    return {id=id,kind='trade',plan={toolPreparation={reserve={emerald=ingredients}},
      trade={reserve={emerald=reserve},funds={emerald=funds},holding={item='emerald',count=hold}}}}
  end
  local active=receipt('active',2,4,6,1)
  local duplicate=receipt('active',20,40,60,10)
  local parked=receipt('parked',1,3,2,2)
  local transient={toolPreparation={reserve={emerald=7}}}
  assert(nativeJobStockHeld('emerald',nil,active,duplicate,transient)==16)
  assert(nativeJobStockHeld('emerald','job:active',active,duplicate,transient)==7)
  assert(nativeJobStockHeld('emerald','task',active,parked,transient)==15)
  assert(nativeJobStockHeld('emerald','job:parked',active,parked,transient)==16)
  assert(nativeJobStockHeld('emerald','request:active',active,parked,transient)==22)
  local request=receipt('active',80,80,80,80)
  request.kind='request'
  assert(nativeJobStockHeld('emerald',nil,request,active,nil)==9)
  active.plan.trade.holding.item='iron_ingot'
  assert(nativeJobStockHeld('emerald',nil,active,parked,nil)==14)
  assert(nativeJobStockHeld('iron_ingot',nil,active,parked,nil)==1)
end

do
  local loan={status='parked',kind='consolidate_food',consolidation={batch={count=12}},retryAt=2402}
  assert(nativeBeginAcceptedWork(nil,false).entry=='noWork')
  assert(nativeBeginAcceptedWork(loan,false).entry=='noWork')
  assert(nativeBeginAcceptedWork(loan,true).entry=='recoverFood')
  assert(loan.status=='parked' and loan.consolidation.batch.count==12 and loan.retryAt==2402)

  local origin,point,cut={x=4.5,y=64,z=8.5},{x=16.5,y=59,z=9.5},{x=17,y=58,z=9}
  local r={id=7,kind='mine_ore',status='blocked',error='earlier blocker',blockedAt=100,retryAt=700,
    retryClock=1700000030,retryClockTick=700,actor='owner',recipient='owner',count=4,target=origin,
    explore={workHops=6,visited={point}},prospect={work=3,pending=cut}}
  local start=nativeBeginAcceptedWork(r,false)
  assert(start.entry=='runWork' and start.resetMineSegment and not start.returnFromMine)
  assert(r.status=='working' and r.error==nil and r.blockedAt==nil and r.retryAt==nil)
  assert(r.retryClock==1700000030 and r.retryClockTick==700)
  assert(r.explore.workHops==0 and r.explore.visited[1]==point and r.prospect.work==0 and r.prospect.pending==cut)
  r.explore.workHops=2
  assert(not nativeBeginAcceptedWork(r,false).resetMineSegment and r.explore.workHops==2)
  nativeFinishAcceptedWork(r,false,'the actual return is obstructed',801,600)
  assert(r.status=='blocked' and r.error=='the actual return is obstructed' and r.retryAt==1401 and r.blockedAt==801)
  assert(r.actor=='owner' and r.recipient==r.actor and r.id==7 and r.count==4 and r.target==origin)

  local destination={x=82,y=64,z=5}
  local output={item='shears',count=2,delivered=1,destination=destination}
  local craft={id=8,kind='craft',status='queued',outputs={output}}
  assert(nativeBeginAcceptedWork(craft,false).returnFromMine)
  nativeFinishAcceptedWork(craft,false,'the chest is full',900,6000)
  assert(craft.retryAt==6900 and craft.blockedAt==900 and craft.outputs[1]==output)
  assert(nativeBeginAcceptedWork(craft,false).entry=='runWork')
  output.delivered=2
  nativeFinishAcceptedWork(craft,true,nil,7000,6000)
  assert(craft.status=='done' and craft.error==nil and craft.retryAt==nil and output.destination==destination)
end

do
  local route,cut={visited={{x=5,y=60,z=6}}},{x=9,y=58,z=7,block='iron_ore'}
  local mine={id=18,item='raw_iron',status='working',minedBlocks=3,noProgress=4,explore=route,active=cut,
    prospect={opened={'one','two'}},stored={raw_iron=2},
    destinations={raw_copper={x=2,y=64,z=2},raw_iron={x=8,y=64,z=2},coal={x=4,y=64,z=2}}}
  local plan={mining=18,mineStart={blocks=3,opened=1}}
  local started=nativeMiningAttemptStart(mine,plan,18)
  assert(started.blocks==3 and started.opened==1)
  assert(nativeMiningAttemptStart(mine,plan,19).opened==2)
  assert(nativeMiningAttemptStart(mine,{mining=18,mineStart={blocks=1.5,opened=1}},18).blocks==3)
  local opened,destination=nativeFinishMiningWork(mine,false,'no room',nil,40000000)
  assert(opened==0 and destination==nil and mine.noProgress==5 and mine.retryAt==40048000)
  opened=nativeFinishMiningWork(mine,false,'the chest is full',started,40000000)
  assert(opened==1 and mine.noProgress==0 and mine.status=='blocked' and mine.retryAt==40000600
    and mine.blockedAt==40000000 and mine.active==cut and mine.explore==route and mine.stored.raw_iron==2)
  started=nativeMiningAttemptStart(mine,nil,nil)
  for index,delay in ipairs({6000,12000,24000,48000,48000}) do
    opened=nativeFinishMiningWork(mine,false,'the chest is full',started,1000)
    assert(opened==0 and mine.retryAt==1000+delay and mine.noProgress==index and mine.active==cut)
  end
  local old={id=18,status='blocked',retryAt=mine.retryAt,retryClockTick=mine.retryAt,retryClock=1700000120.5}
  nativeCommitAcceptedRequest({old},mine,1000,1700000000,0,false)
  assert(mine.retryClock==1700000120.5 and mine.retryClockTick==mine.retryAt)
  mine.active=nil
  mine.minedBlocks=4
  nativeFinishMiningWork(mine,false,'the chest is full',started,1100)
  assert(mine.noProgress==0 and mine.retryAt==1700)
  opened,destination=nativeFinishMiningWork(mine,true,nil,started,1200)
  assert(destination.x==8 and mine.status=='done' and mine.error==nil and mine.noProgress==0
    and mine.retryAt==nil and mine.blockedAt==nil and mine.notice==nil and not mine.explore and not mine.prospect)
  mine.destinations.raw_iron=nil
  opened,destination=nativeFinishMiningWork(mine,true,nil,started,1200)
  assert(destination.x==4 and mine.stored.raw_iron==2)
end

do
  local site={x=64.5,y=70,z=82.5}
  local spec=nativeRequestedBuildingSpec({text='Build the house out of Stone Bricks here.'},
    {items={{item='minecraft:stone_bricks',count=1}}})
  assert(spec.material=='stone_bricks' and spec.strict)
  local suggested=nativeRequestedBuildingSpec({text='Build a house somewhere.',target=site},
    {items={{item='minecraft:dark_oak_planks'}}})
  assert(suggested.material=='dark_oak_planks' and suggested.strict)
  local nonStrict=nativeRequestedBuildingSpec({text='Build a house nowhere near the farm.'})
  assert(not nonStrict.strict and not nonStrict.material)
  local rejected,why=nativeRequestedBuildingSpec({text='Build a house out of wool.'})
  assert(not rejected and why:find('instead of substituting wood',1,true))
  rejected,why=nativeRequestedBuildingSpec({text='Build a house out of stone.'},
    {items={{item='minecraft:oak_planks'}}})
  assert(not rejected and why:find('disagrees',1,true))
  local r={kind='storage_building',id=19,actor='owner',recipient='owner',
    target=site,material='cobblestone',status='working',retryClock=1700000030}
  local work=nativeRequestedBuildingWork(r)
  assert(work.kind=='storage' and work.buildingId=='requested_store_19' and work.needsSpec and work.strict)
  r.buildingId,r.phase,r.siteStrict='existing_store',work.roadPhase,false
  work=nativeRequestedBuildingWork(r)
  assert(work.roadOnly and not work.needsSpec and not work.strict and work.buildingId=='existing_store')
  assert(nativeFinishRequestedBuilding(r,work.kind,false,'the road is obstructed',nil,884))
  assert(r.status=='blocked' and r.phase=='connecting road' and r.retryAt==1484)
  assert(not nativeFinishRequestedBuilding(r,work.kind,false,'the road is obstructed',nil,885))
  assert(nativeFinishRequestedBuilding(r,work.kind,true,nil,{x=64,z=82},890))
  assert(r.status=='blocked' and r.phase=='connecting road' and r.error:find('no recorded building endpoint'))
  nativeBeginAcceptedWork(r,false)
  assert(nativeFinishRequestedBuilding(r,work.kind,true,nil,{x=64,y=70,z=82},1500))
  assert(r.status=='done' and r.phase=='complete' and r.error==nil and r.retryAt==nil)
  assert(r.notice=='the storage and its road are ready at 64, 70, 82.')
  assert(r.id==19 and r.target==site and r.buildingId=='existing_store' and r.material=='cobblestone')
  assert(r.actor=='owner' and r.recipient=='owner' and r.retryClock==1700000030)

  local source={text='Build a stone storage building here'}
  local chosen=nativeRequestedBuildingAction('build_house')
  assert(chosen.kind=='house' and chosen.requestKind=='house_building' and chosen.needsSpec)
  assert(not nativeRequestedBuildingAction('status'))
  local order=nativeRequestedBuildingOrder('build_storage',site,'explicit coordinates',spec,source)
  assert(order.kind=='storage_building' and order.source==source and order.locationSource=='explicit coordinates')
  assert(order.target.x==64.5 and order.target.y==70 and order.target.z==82.5)
  assert(order.material=='stone_bricks' and order.siteStrict)
  local farmOrder=nativeRequestedBuildingOrder('build_farm',site,'captured speaker position',nil,source)
  assert(farmOrder.kind=='farm_building' and farmOrder.source==source and farmOrder.siteStrict and not farmOrder.material)
  assert(not nativeRequestedBuildingOrder('build_storage',site,'explicit coordinates',nil,source))
  assert(not nativeRequestedBuildingOrder('build_farm',nil,'captured speaker position',nil,source))
  local legacy={kind='house_building',id=22,target=site,source=source,actor='owner',material='stone_bricks'}
  work=nativeSetRequestedBuildingSpec(legacy,{material='oak_planks',strict=false})
  assert(work.material=='stone_bricks' and not work.strict and not work.needsSpec)
  assert(legacy.source==source and legacy.target==site and legacy.actor=='owner')
  local retained={kind='storage_building',id=20,target=site,source=source,actor='owner',recipient='owner',
    locationSource='explicit coordinates',retryClock=1700000080}
  work=nativeBeginRequestedBuilding(retained)
  assert(retained.buildingId=='requested_store_20' and work.specInput.text==source.text)
  assert(work.specInput.target.x==64.5 and work.specInput.target.y==70 and work.specInput.target.z==82.5)
  assert(not nativeStageRequestedBuildingRoad(retained,false) and not retained.phase)
  work=nativeSetRequestedBuildingSpec(retained,{material='stone',strict=true})
  assert(work.anchor.x==64.5 and work.anchor.y==70 and work.anchor.z==82.5 and work.anchor.strict)
  assert(work.material=='stone' and not work.specInput and retained.material=='stone')
  local road=nativeStageRequestedBuildingRoad(retained,true)
  assert(road.building=='requested_store_20' and retained.phase=='connecting road')
  work=nativeBeginRequestedBuilding(retained)
  assert(work.roadOnly and work.buildingId==road.building and not work.needsSpec)
  nativeSetRequestedBuildingSpec(retained,{material='oak_planks',strict=false})
  assert(retained.target==site and retained.source==source and retained.material=='stone' and retained.siteStrict)
  assert(retained.actor=='owner' and retained.recipient=='owner' and retained.retryClock==1700000080)
  local farm={kind='farm_building',id=21,target=site,locationSource='captured speaker position'}
  assert(not nativeBeginRequestedBuilding(farm).specInput and farm.buildingId=='requested_farm_21')
end
do
  local job={plan={treeScaffold={},trade={}},pending={kind='container transfer'}}
  local transfer=nativeNextJobRecovery(job,true,-1,true,true)
  assert(transfer.action=='recoverTransfer')
  job.pending={kind='requested chest placement'}
  local scaffold=nativeNextJobRecovery(job,false,transfer.order,true,true)
  assert(scaffold.action=='recoverScaffold')
  local trade=nativeNextJobRecovery(job,false,scaffold.order,true,true)
  assert(trade.action=='recoverTrade')
  assert(nativeNextJobRecovery(job,false,trade.order,true,false).action=='recoveryPending')
  local placement=nativeNextJobRecovery(job,false,trade.order,true,true)
  assert(placement.action=='recoverRequestedChest')
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoveryPending')
  job.pending=nil
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoveryReady')
  job.pending={kind='complete road half-step'}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverRoadHalfStep')
  job.pending={kind='replace road ground'}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoveryPending')
  job.pending.original='dirt'
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverRoadFloor')
  job.pending={kind='flattening road soil',x=1,y=2,z=3}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverRoadFloor')
  job.pending={kind='remove raised road',x=1,y=3,z=3}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverRoadFloor')
  job.pending={kind='restore lower road floor',x=1,y=2,z=3,material='dirt'}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverRoadFloor')
  job.pending={kind='restore excavated surface'}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverExcavationRefill')
  job.pending={kind='road post placement',x=1,y=3,z=4,item='torch'}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverRoadPost')
  job.pending={kind='recovering owned torch post',x=1,y=3,z=4,original='torch'}
  assert(nativeNextJobRecovery(job,false,placement.order,true,true).action=='recoverOldRoadPost')
end

do
  local post={x=1,y=2,z=4}
  assert(nativeRoadPostTarget(post,'oak_fence','torch').y==3)
  assert(nativeRoadPostTarget(post,'oak_fence','oak_fence').y==2)
  assert(nativeRoadPostTarget(post,'oak_fence','spruce_fence')==nil)
  assert(nativeRoadPostTarget(nil,'oak_fence','torch')==nil)
  local receipt={item='torch',replaced='snow',before=4}
  assert(nativeRoadPostReceipt(receipt,{block='torch'},3)=='wpConfirmed')
  assert(nativeRoadPostReceipt(receipt,{block='snow'},4)=='wpUnchanged')
  assert(nativeRoadPostReceipt(receipt,{block='torch'},4)=='wpUnknown')
  assert(nativeRoadPostReceipt(receipt,{block='air'},4)=='wpUnknown')
  assert(nativeRoadPostReceipt(receipt,nil,nil)=='wpUnknown')
  local target=nativeRoadPostTarget(post,'oak_fence','torch')
  local pending=nativeRoadPostPlacementIntent(target,2,true,'torch','snow',4,1,3,4)
  assert(pending.kind=='road post placement' and pending.post==2 and pending.relocation)
  assert(pending.item=='torch' and pending.replaced=='snow' and pending.before==4 and pending.y==3)
  assert(not nativeRoadPostPlacementIntent(target,2,true,'torch','snow',4,1,2,4))
  assert(not nativeRoadPostPlacementIntent(target,2,true,'torch','stone',4,1,3,4))
  assert(not nativeRoadPostPlacementIntent(target,2,true,'torch','snow',nil,1,3,4))
  local changed=nativeRoadPostAttempt(nil,'the ordinary block supply changed')
  assert(not changed.inspect and changed.clearIntent and not changed.confirmed)
  assert(nativeRoadPostAttempt(true,nil).inspect)
  assert(nativeRoadPostAttempt(nil,'action unconfirmed').inspect)
  local unknown=nativeRoadPostAttempt(nil,'action unconfirmed','wpUnknown','the block is unobserved')
  assert(not unknown.inspect and not unknown.clearIntent and not unknown.confirmed and unknown.reason=='the block is unobserved')
  local unchanged=nativeRoadPostAttempt(nil,'action unconfirmed','wpUnchanged')
  assert(unchanged.clearIntent and not unchanged.confirmed and unchanged.reason=='action unconfirmed')
  local applied=nativeRoadPostAttempt(true,nil,'wpConfirmed')
  assert(applied.clearIntent and applied.confirmed and not applied.reason)
  assert(nativeOldPostComponent('torch','air')=='oldPostCleared')
  assert(nativeOldPostComponent('torch','torch')=='oldPostPresent')
  assert(nativeOldPostComponent('torch','lantern')=='oldPostChanged')
  local old={x=4,y=65,z=-3,fence='oak_fence'}
  local oldWork=nativeOldRoadPostWork(old,2)
  assert(oldWork.dropRadius==6 and #oldWork.cuts==2)
  assert(oldWork.cuts[1].original=='torch' and oldWork.cuts[1].post==2 and oldWork.cuts[1].y==66)
  assert(oldWork.cuts[2].original=='oak_fence' and oldWork.cuts[2].y==65)
  assert(oldWork.cuts[1].kind=='recovering owned torch post')
  local around={['5,64,-3']='stone',['4,64,-2']='stone',['4,66,-2']='bricks',['4,64,-4']='dirt'}
  local stances=nativeOldRoadPostStances(around,old)
  assert(#stances==2 and stances[1].x==5 and stances[2].z==-4)
  assert(nativeOldRoadPostDropsPresent(old,{{item='torch',x=10.5,z=-2.5}}))
  assert(not nativeOldRoadPostDropsPresent(old,{{item='torch',x=10.6,z=-2.5},
    {item='spruce_fence',x=4.5,z=-2.5}}))
  assert(nativeOldRoadPostDropsPresent(old,{{item='oak_fence'}}))
  local layout={roads={path={}},streetlights={{x=0,y=65,z=0,fence='oak_fence',
    relocation={x=2,y=65,z=0,lit=true,recovery={}}}}}
  local pending={post=1,item='oak_fence',x=0,y=65,z=0}
  assert(nativeMatchesRoadPostIntent(layout,pending,'path',false))
  pending.relocation=true
  assert(not nativeMatchesRoadPostIntent(layout,pending,'path',false))
  pending.x=2
  assert(nativeMatchesRoadPostIntent(layout,pending,'path',false))
  assert(not nativeMatchesRoadPostIntent(layout,pending,'other',false))
  local cut={post=1,original='torch',x=0,y=66,z=0}
  assert(nativeMatchesRoadPostIntent(layout,cut,'path',true))
  layout.streetlights[1].relocation.lit=false
  assert(not nativeMatchesRoadPostIntent(layout,cut,'path',true))
  layout.streetlights[1].relocation.lit=true
  cut.y=nil
  assert(not nativeMatchesRoadPostIntent(layout,cut,'path',true))
  local recovery=nativePlanRoadPostRecovery(nil,'oak_fence','oak_fence','torch',4,0)
  assert(recovery.ordinary and recovery.torch==5 and recovery.fence==1)
  assert(nativeRoadPostShortfall(recovery,4,1).missingTorch==1)
  assert(not nativeRoadPostShortfall(recovery,5,1).pending)
  recovery.failedAt=18;recovery.remainingTorch=1;recovery.remainingFence=0
  local rebased=nativePlanRoadPostRecovery(recovery,'oak_fence','air','air',1,0)
  assert(rebased.failedAt==18 and rebased.torch==2 and rebased.fence==0 and rebased.remainingTorch==nil)
  local unknown=nativePlanRoadPostRecovery(nil,'oak_fence','oak_fence','air',2,0)
  assert(nativeRoadPostShortfall(unknown,3,1).unconfirmedTorch==1)
  local start=31000000
  unknown.failedAt=start+9
  assert(nativeRetryRoadPostRecovery(unknown,3,1,start)==false)
  assert(unknown.failedAt==start and unknown.remainingTorch==0 and unknown.remainingFence==0)
  assert(nativeRetryRoadPostRecovery(unknown,3,1,start+5999)==false)
  assert(nativeRetryRoadPostRecovery(unknown,3,1,start+6000)==true)
  local post={x=1,y=64,z=2,fence='oak_fence',unconfirmedTorch=2,metadata='retained',
    relocation={x=2,y=65,z=2,fencePlaced=true,lit=true,recovery=unknown}}
  local issue=nativeFinishRoadPostRelocation(post,3,1,start+6000)
  assert(post.x==2 and post.y==65 and post.z==2 and post.relocation==nil and post.state=='complete')
  assert(post.fence=='oak_fence' and post.metadata=='retained' and post.unconfirmedTorch==3)
  assert(issue.at==start+6000 and issue.torchShortfall==1 and issue.fenceShortfall==0)
end

do
  local pending={x=-2,y=64,z=1}
  local excavation={x=-2,y=64,z=1,replacement='oak_slab'}
  assert(nativePendingExcavation({['-2,64,1']=excavation},pending)==excavation)
  assert(nativePendingExcavation({['-2,64,1']={x=-2,y=63,z=1}},pending)==nil)
  assert(nativePendingExcavation({},pending)==nil)
  local other={x=2,y=64,z=1}
  local job={id='original',excavations={['2,64,1']=other},pending=pending}
  local supply={item='dirt',held=2,reserved=2,spendWorking=true}
  nativeConfirmExcavation(job,-2,64,1,'dirt',supply,'oak_slab')
  local owned=job.excavations['-2,64,1']
  assert(job.pending==nil and job.id=='original' and job.excavations['2,64,1']==other)
  assert(nativePendingExcavation(job.excavations,pending)==owned)
  assert(owned.replacement=='dirt' and owned.supply==supply and owned.reclaim=='oak_slab')
  assert(nativeExcavationRefillRecovery(owned,nil)=='waitForRefillObservation')
  assert(nativeExcavationRefillRecovery(owned,{})=='retainExcavation')
  assert(nativeExcavationRefillRecovery(owned,{{block='dirt'}})=='retainExcavation')
  local outcome,key=nativeExcavationRefillRecovery(excavation,{{block='oak_slab'}})
  assert(outcome=='finishRefillRecovery' and key=='-2,64,1')
  job.pending=pending
  nativeForgetExcavation(job,key)
  assert(job.pending==nil and job.excavations[key]==nil and job.excavations['2,64,1']==other)
  nativeConfirmExcavation(job,3,64,1,nil,nil,nil)
  local soil=job.excavations['3,64,1']
  assert(soil.x==3 and soil.y==64 and soil.z==1 and not soil.replacement and not soil.supply and not soil.reclaim)
end

do
  local road={block='oak_slab',route='1,2,3,oak_slab'}
  assert(nativeRoadFloorMatches(road,{x=1,y=2,z=3,material='oak_slab'}))
  assert(not nativeRoadFloorMatches(road,{x=1,y=2,z=4,material='oak_slab'}))
  assert(not nativeRoadFloorMatches(road,{x=1,y=2,z=3,material='stone_slab'}))
  assert(nativeRoadFloorReceipt('dirt','dirt')=='roadFloorUnchanged')
  assert(nativeRoadFloorReceipt('dirt','air')=='roadFloorOpening')
  assert(nativeRoadFloorReceipt('dirt','polished_andesite')=='roadFloorChanged')
  assert(nativeRoadFloorReceipt('dirt',nil)=='roadFloorUncertain')
  road.shoulder='1,2,4,dirt_path'
  assert(nativeRoadFloorMatches(road,{x=1,y=2,z=4,material='dirt_path'}))
  assert(nativeRoadSoilReceipt('dirt','snow','dirt_path','air')=='roadFloorComplete')
  assert(nativeRoadSoilReceipt('dirt','snow','dirt','air')=='roadFloorUnchanged')
  assert(nativeRoadSoilReceipt('dirt','air','podzol','air')=='roadFloorChanged')
  assert(nativeRoadSoilReceipt('dirt','air','dirt','grass')=='roadFloorChanged')
  assert(nativeRoadSoilReceipt('dirt','air','dirt',nil)=='roadFloorUncertain')
  assert(nativeRoadSoilReceipt(nil,nil,'dirt_path','air')=='roadFloorComplete')
  local raised={kind='remove raised road',x=1,y=3,z=3,material='oak_slab'}
  assert(not nativeRoadFloorMatches(road,raised))
  road.raised=true
  assert(nativeRoadFloorMatches(road,raised))
  raised.y=2
  assert(not nativeRoadFloorMatches(road,raised))
  assert(nativeRoadRaisedReceipt('oak_slab','oak_planks','air')=='roadFloorComplete')
  assert(nativeRoadRaisedReceipt('oak_slab','oak_planks','oak_planks')=='roadFloorUnchanged')
  assert(nativeRoadRaisedReceipt('oak_slab','oak_planks','spruce_planks')=='roadFloorChanged')
  assert(nativeRoadRaisedReceipt('oak_slab','spruce_planks','air')=='roadFloorUncertain')
  assert(nativeRoadRaisedReceipt('oak_slab',nil,'air')=='roadFloorComplete')
  raised.material=nil
  assert(not nativeResolveRoadFloorEdit(road,{road},raised) and raised.material==nil)
  raised.y=3
  assert(nativeResolveRoadFloorEdit(road,{road},raised) and raised.material=='oak_slab')
  assert(nativeRoadFloorCoverCell(raised)==nil)
  assert(nativeObserveRoadFloor(raised,{block='air'})=='roadFloorComplete')
  assert(nativeObserveRoadFloor(raised,{block='spruce_planks'})=='roadFloorChanged')
  local soil={kind='flattening road soil',x=1,y=2,z=4,original='dirt',cover='snow'}
  assert(nativeResolveRoadFloorEdit(road,{road},soil) and soil.material=='dirt_path')
  local cover=nativeRoadFloorCoverCell(soil)
  assert(cover.x==1 and cover.y==3 and cover.z==4)
  assert(nativeObserveRoadFloor(soil,{block='dirt'},{block='air'})=='roadFloorUnchanged')
  assert(nativeObserveRoadFloor(soil,{block='dirt'})=='roadFloorUncertain')
  assert(nativeObserveRoadFloor(soil,{block='podzol'},{block='air'})=='roadFloorChanged')
  road.id='workshop'
  local savedRoad={block='oak_slab',route=road.route,shoulder=road.shoulder,raised=true,progress=8}
  local roads={workshop=savedRoad,other={progress=4}}
  assert(nativeReconcileRoadFloorConflict(road,roads,soil,'roadFloorUncertain')=='floorConflictPending')
  assert(not savedRoad.floorConflict and not road.floorConflict)
  assert(nativeReconcileRoadFloorConflict(road,roads,soil,'roadFloorChanged')=='floorConflictRecorded')
  assert(savedRoad.floorConflict==soil and road.floorConflict==soil)
  assert(nativeReconcileRoadFloorConflict(road,roads,raised,'roadFloorChanged')=='floorConflictPending')
  assert(nativeReconcileRoadFloorConflict(road,roads,raised,'roadFloorComplete',true)=='floorConflictPending')
  assert(nativeReconcileRoadFloorConflict(road,roads,soil,'roadFloorUncertain',true)=='floorConflictPending')
  assert(savedRoad.floorConflict==soil and road.floorConflict==soil)
  local reloaded={kind=soil.kind,x=soil.x,y=soil.y,z=soil.z,original=soil.original,cover=soil.cover,material=soil.material}
  assert(nativeReconcileRoadFloorConflict(road,roads,reloaded,'roadFloorUnchanged',true)=='floorConflictCleared')
  assert(not savedRoad.floorConflict and not road.floorConflict and savedRoad.progress==8 and roads.other.progress==4)
  local lower={x=1,y=2,z=3,original='oak_slab',slabType='bottom'}
  road.grade={['1,2,3']={x=1,y=2,z=3}}
  assert(nativeRoadRestorationMatches(road,{road},lower))
  assert(not nativeRoadRestorationMatches(road,{road,{block='oak_slab',route='1,2,3,oak_slab'}},lower))
  assert(nativeRoadRestorationReceipt(lower,{block='air'})=='roadFloorOpening')
  assert(nativeRoadRestorationReceipt(lower,{block='dirt'})=='roadFloorComplete')
  assert(nativeRoadRestorationReceipt(lower,{block='oak_slab',slabType='bottom',waterlogged=false})=='roadFloorUnchanged')
  assert(nativeRoadRestorationReceipt(lower,{block='oak_slab',slabType='double',waterlogged=false})=='roadFloorChanged')
  assert(nativeRoadRestorationReceipt(lower,{block='oak_slab',slabType='bottom',waterlogged=true})=='roadFloorChanged')
  assert(nativeRoadRestorationReceipt(lower,{block='polished_andesite'})=='roadFloorChanged')
  assert(nativeRoadRestorationReceipt({original='oak_planks'},{block='oak_planks'})=='roadFloorUnchanged')
  local tile={x=1,y=2,z=3,block='oak_slab'}
  local dry={block='oak_slab',slabType='bottom',waterlogged=false}
  local cut=nativeLowerRoadCut(tile,dry,false)
  assert(cut.kind=='restore lower road floor' and cut.x==1 and cut.y==2 and cut.z==3)
  assert(cut.original=='oak_slab' and cut.material=='dirt' and cut.slabType=='bottom' and cut.spur==false)
  assert(nativeLowerRoadCut(tile,dry,true).spur==true)
  assert(nativeLowerRoadCut(tile,nil)==nil)
  assert(nativeLowerRoadCut(tile,{block='oak_slab',slabType='bottom'})==nil)
  assert(nativeLowerRoadCut(tile,{block='oak_slab',waterlogged=false})==nil)
  assert(nativeLowerRoadCut(tile,{block='air'})==nil)
  assert(nativeLowerRoadCut(tile,{block='spruce_slab',slabType='bottom',waterlogged=false})==nil)
  lower.kind,lower.material='restore lower road floor','dirt'
  assert(nativeResolveRoadFloorEdit(road,{road},lower))
  assert(nativeObserveRoadFloor(lower,{block='oak_slab',slabType='bottom'})=='roadFloorChanged')
  assert(nativeObserveRoadFloor(lower,{block='oak_slab',slabType='bottom',waterlogged=false})=='roadFloorUnchanged')
  assert(nativeObserveRoadFloor(lower,{block='air'})=='roadFloorOpening')
  local unknown=nativeRoadFloorDecision(lower,nil,true)
  assert(unknown.action=='floorWait' and not unknown.clearIntent)
  local refill=nativeRoadFloorDecision(lower,'roadFloorOpening',true)
  assert(refill.action=='floorRefill' and not refill.clearIntent)
  local preserved=nativeRoadFloorDecision(lower,'roadFloorChanged',true)
  assert(preserved.action=='floorPreserve' and not preserved.clearIntent)
  local retry=nativeRoadFloorDecision(soil,'roadFloorUnchanged')
  assert(retry.action=='floorContinue' and retry.clearIntent and not retry.reason)
  local noCut=nativeRoadFloorDecision(lower,'roadFloorUnchanged')
  assert(noCut.action=='floorWait' and noCut.clearIntent and noCut.reason:find('lower road slab'))
  local finished=nativeRoadFloorDecision(raised,'roadFloorComplete')
  assert(finished.action=='floorComplete' and finished.clearIntent)
  road.restorationSupply={item='dirt',held=2}
  road.slabSupply={item='oak_slab',held=4}
  local opening,supply=nativeRoadFloorRefill(road,lower)
  assert(supply==road.restorationSupply and opening.reclaim=='oak_slab' and opening.replacement=='dirt')
  assert(opening.x==lower.x and opening.y==lower.y and opening.z==lower.z)
  opening,supply=nativeRoadFloorRefill(road,raised)
  assert(supply==road.slabSupply and opening.reclaim==nil and opening.replacement=='oak_slab')
  assert(nativeRoadFloorRefill(road,soil)==nil)
  assert(not nativeResolveRoadFloorEdit(road,{road},lower,true))
  road.restorationSupply=nil
  road.slabSupply={item='dirt',held=2}
  opening,supply=nativeRoadFloorRefill(road,lower)
  assert(supply==road.slabSupply and opening.replacement=='dirt' and opening.reclaim=='oak_slab')
  lower.material='gravel'
  road.slabSupply={item='gravel'}
  assert(nativeRoadFloorRefill(road,lower)==nil)
  lower.material='dirt'
  road.grade['1,2,3'].done=true
  assert(not nativeRoadRestorationMatches(road,{road},lower))
  road.previousRoute='1,2,3,oak_slab;1,2,5,oak_slab;1,2,5,oak_slab'
  local spur=nativeRoadRestorations(road,{road},true)
  assert(#spur==1 and spur[1].z==5)
  local graded={block='oak_slab',source={x=1,y=4,z=1},target={x=4,y=4,z=1},
    route='1,2,1,oak_slab;2,2,1,oak_slab;3,3,1,oak_slab'}
  assert(nativeRoadGradeFloor(graded)==3 and not nativeStageRoadSpur(graded))
  local nodes=nativeRoadTiles(graded.block,graded.route)
  local marks={['1,2,1']=true}
  local shared={['1,2,1']='neighbor'}
  local cells=nativeLowerRoadCells(nodes,graded.grade,3)
  local checks=nativeRoadGradeChecks(cells,shared,marks,graded.grade,3)
  local slab={block='oak_slab',slabType='double',waterlogged=false}
  assert(nativeAcceptRoadGradeStep(checks[1],slab)==nil)
  local issue,kept,staged=nativeAdmitRoadGrade(graded,nodes,cells,checks,marks,3)
  assert(not issue and staged and kept['1,2,1'])
  assert(not graded.grade['1,2,1'] and graded.grade['2,2,1'].done==false and not graded.grade['3,3,1'])
  local savedGrade=graded.grade
  savedGrade['2,2,1'].done=true
  cells=nativeLowerRoadCells(nodes,graded.grade,3)
  checks=nativeRoadGradeChecks(cells,shared,marks,graded.grade,3)
  assert(nativeAcceptRoadGradeStep(checks[1],slab)==nil)
  issue,kept,staged=nativeAdmitRoadGrade(graded,nodes,cells,checks,marks,3)
  assert(not issue and not staged and kept['1,2,1'] and graded.grade==savedGrade and savedGrade['2,2,1'].done)
  graded.target.y=5
  assert(nativeRoadGradeFloor(graded)==nil)
  assert(nativeStageRoadSpur(road) and type(road.retired)=='table')
  road.retired['1,2,5']=true
  local retirement=road.retired
  assert(nativeStageRoadSpur(road) and road.retired==retirement and retirement['1,2,5'])
  road.spurRetired=true
  assert(not nativeStageRoadSpur(road) and road.retired==retirement)
  assert(nativeRoadRestoreStep('oak_slab','oak_slab',true)=='restoreCut')
  assert(nativeRoadRestoreStep('oak_slab','air',false)=='restoreComplete')
  assert(nativeRoadRestoreStep('oak_slab','polished_andesite',false)=='restorePreserve')
  local cuts={}
  local complete,problem=nativeSurveyRoadRestoration(cuts,tile,nil,true,true)
  assert(not complete and not problem and nativeRoadRestorationMaterials(cuts)==nil)
  complete,problem=nativeSurveyRoadRestoration(cuts,tile,nil,false,true)
  assert(not complete and problem:find('intersects') and #cuts==0)
  complete,problem=nativeSurveyRoadRestoration(cuts,tile,{block='polished_andesite'},false,false)
  assert(not complete and problem:find('preserving') and #cuts==0)
  assert(nativeSurveyRoadRestoration(cuts,tile,{block='dirt'},false,false) and #cuts==0)
  complete,problem=nativeSurveyRoadRestoration(cuts,tile,dry,false,false)
  assert(not complete and not problem and cuts[1]==tile)
  local spur={x=4,y=2,z=3,block='birch_slab'}
  nativeSurveyRoadRestoration(cuts,spur,{block='birch_slab'},true,false)
  local need=nativeRoadRestorationMaterials(cuts)
  assert(need.item=='dirt' and need.count==2 and cuts[2]==spur)
  local ordinary=nativeMaterialSupply('dirt',3,2,nil,true)
  assert(ordinary.spendWorking==true and ordinary.held==2 and nativeMaterialShortfall(ordinary,1,3)==0)
  assert(nativeMaterialSupply('dirt',3,8).spendWorking==nil)
end

do
  local road={id='west',block='oak_slab',grade={
    ['1,2,1']={x=1,y=2,z=1},['2,2,1']={x=2,y=2,z=1},['3,2,1']={x=3,y=2,z=1},
  }}
  local work=nativeBeginRoadRestoration(road,{road},false)
  local first=nativeNextRoadRestorationCell(work)
  assert(first.x==1 and nativeNextRoadRestorationCell(work)==first)
  local complete,problem=nativeObserveRoadRestoration(work,first,{block='oak_slab'},false)
  assert(not complete and not problem and not nativeNextRoadRestorationCell(work,true))
  assert(not nativeRoadRestorationDemand(work))
  local second=nativeNextRoadRestorationCell(work)
  assert(second.x==2)
  complete,problem=nativeObserveRoadRestoration(work,first,{block='oak_slab'},false)
  assert(not complete and problem and nativeNextRoadRestorationCell(work)==second)
  complete,problem=nativeObserveRoadRestoration(work,second,nil,true)
  assert(not complete and problem:find('intersects') and not nativeRoadRestorationDemand(work))
  assert(nativeNextRoadRestorationCell(work)==second)
  assert(nativeObserveRoadRestoration(work,second,{block='dirt'},false))
  nativeRecordRestoredRoadCell(road,second,false)
  local third=nativeNextRoadRestorationCell(work)
  local completeThird,problemThird=nativeObserveRoadRestoration(work,third,{block='oak_slab'},false)
  assert(third.x==3 and not completeThird and not problemThird)
  assert(not nativeNextRoadRestorationCell(work) and nativeRoadRestorationDemand(work).count==2)
  assert(nativeNextRoadRestorationCell(work,true)==first and not nativeAdvanceRoadRestorationCut(work,third))
  assert(nativeAdvanceRoadRestorationCut(work,first))
  nativeRecordRestoredRoadCell(road,first,false)
  assert(nativeRoadRestorationDemand(work).count==1 and nativeNextRoadRestorationCell(work,true)==third)
  local resumed=nativeBeginRoadRestoration(road,{road},false)
  assert(nativeNextRoadRestorationCell(resumed).x==3 and not nativeRoadRestorationDemand(resumed))
  assert(nativeAdvanceRoadRestorationCut(work,third) and not nativeRoadRestorationDemand(work))
  assert(not nativeNextRoadRestorationCell(work,true) and not nativeAdvanceRoadRestorationCut(work,third))

  local spurRoad={id='spur',block='oak_slab',previousRoute='4,2,1,birch_slab;5,2,1,oak_slab',retired={}}
  local spurWork=nativeBeginRoadRestoration(spurRoad,{spurRoad},true)
  local protected=nativeNextRoadRestorationCell(spurWork)
  complete,problem=nativeObserveRoadRestoration(spurWork,protected,nil,true)
  assert(protected.x==4 and protected.block=='birch_slab' and not complete and not problem)
  local adjacent=nativeNextRoadRestorationCell(spurWork)
  assert(adjacent.x==5 and nativeObserveRoadRestoration(spurWork,adjacent,{block='polished_andesite'},false))
  assert(not nativeRoadRestorationDemand(spurWork) and not nativeNextRoadRestorationCell(spurWork,true))
end

do
  local bottom={block='oak_slab',slabType='bottom',waterlogged=false}
  local filled={block='oak_slab',slabType='double',waterlogged=false}
  assert(nativeRoadHalfStepState('oak_slab',bottom)=='halfStepBottom')
  local step=nativeRoadHalfStepEdit({x=1,y=64,z=2,block='oak_slab'},7)
  local approach=nativeRoadHalfStepApproach(step,{x=-20,y=65,z=2})
  assert(approach.distant and approach.aim.x==1.5 and approach.aim.y==64.49 and approach.aim.z==2.5)
  assert(#approach.sides==4 and approach.sides[1].x==0 and approach.sides[2].x==2
    and approach.sides[3].z==1 and approach.sides[4].z==3)
  assert(not nativeRoadHalfStepApproach(step,{x=-19,y=65,z=2}).distant)
  local top={x=1,y=64,z=2,face=1,block='oak_slab'}
  assert(nativeTopUseHit(top,1,64,2,step.material))
  top.block='birch_slab'
  assert(not nativeTopUseHit(top,1,64,2,step.material))
  assert(step.kind=='complete road half-step' and step.before==7)
  assert(nativeRoadHalfStepReceipt(step,bottom,7)=='roadSlabUnchanged')
  assert(nativeRoadHalfStepReceipt(step,filled,6)=='roadSlabApplied')
  assert(nativeRoadHalfStepReceipt(step,filled,7)=='roadSlabUncertain')
  assert(nativeRoadHalfStepReceipt(step,bottom,6)=='roadSlabUncertain')
  assert(nativeSettleRoadHalfStep(step,bottom,7).receipt=='roadSlabUnchanged')
  assert(nativeSettleRoadHalfStep(step,filled,6).receipt=='roadSlabApplied')
  local uncertain=nativeSettleRoadHalfStep(step,{block='polished_andesite',waterlogged=false},6)
  assert(not uncertain.receipt and uncertain.reason=='the road half-step or its slab debit could not be confirmed')
  assert(not nativeCompleteRoadHalfStep('roadSlabApplied',nil,'timed out'))
  assert(nativeCompleteRoadHalfStep(nil,uncertain.reason,'timed out')==uncertain.reason)
  assert(nativeCompleteRoadHalfStep('roadSlabUnchanged',nil,'timed out')=='timed out')
  assert(nativeOrdinaryPlacementNeedsSlotRefresh(nil,'the ordinary block supply changed'))
  assert(not nativeOrdinaryPlacementNeedsSlotRefresh(true,'the ordinary block supply changed'))
  assert(not nativeOrdinaryPlacementNeedsSlotRefresh(nil,'timed out'))
  local older={x=1,y=64,z=2}
  local road={block='oak_slab',steps={['1,64,2']=true}}
  assert(nativeResolveRoadHalfStep(road,older) and older.material=='oak_slab')
  assert(nativeRoadHalfStepReceipt(older,filled)== 'roadSlabApplied')
  assert(not nativeResolveRoadHalfStep(road,{x=1,y=63,z=2,material='oak_slab'}))
  assert(not nativeResolveRoadHalfStep(road,{x=1,y=64,z=2,material='spruce_slab'}))
  assert(not nativeResolveRoadHalfStep(road,{x=1,y=64,z=2,material=7}))
  assert(nativeRoadHalfStepReceipt(step,{block='oak_slab',slabType='double'},6)=='roadSlabUncertain')
  filled.waterlogged=true
  assert(nativeRoadHalfStepReceipt(step,filled,6)=='roadSlabUncertain')
end

do
  local peer={x=8,y=64,z=1}
  local other={x=6,y=64,z=1}
  local view={block='chest',items={},chestPeer=peer,storageId='original'}
  local saved={target={x=7,y=64,z=1},peer=peer,storageId='original',count=2}
  assert(nativeCurrencySourceIssue(view,saved)=='')
  assert(nativeCurrencySourceIssue(view,{peer=peer})=='')
  assert(nativeCurrencySourceIssue(view,{peer=other}):find('connection changed'))
  assert(nativeCurrencySourceIssue(view,{peer=peer,storageId='replaced'}):find('was replaced'))
  assert(nativeCurrencySourceIssue(nil,saved):find('unavailable'))
  local sources={saved,{target={x=12,y=64,z=1},count=3}}
  local first=nativeNextTradeRefund(5,sources,{['11']=3,['2']=2},0,-1)
  assert(first.origin==1 and first.slot==2 and first.count==2 and first.slotBefore==2)
  sources[1].count=0
  local second=nativeNextTradeRefund(3,sources,{['11']=3,['2']=0},first.origin,first.slot)
  assert(second.origin==2 and second.slot==11 and second.count==3)
  assert(nativeNextTradeRefund(0,nil,nil,0,-1).complete)
  assert(nativeNextTradeRefund(1,nil,{['11']=1},0,-1).issue:find('no recorded source'))
  local confirmed=nativeConfirmTradeRefund({saved},1,0,0)
  assert(confirmed and confirmed[1].storageId=='original' and confirmed[1].peer.x==8)
end
