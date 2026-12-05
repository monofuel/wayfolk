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
