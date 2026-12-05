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

  original.status='working'
  committed,notice=nativeCommitRequestFailure(original,false,1300,nil)
  assert(committed and notice==nil and original.failures==2 and original.retryAt==3700)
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
