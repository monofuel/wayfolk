do
  local order={requestedCount=11,delivered=8}
  local next=nativeRequestedSmeltStep(order,true,1)
  assert(next.nextBatch and not next.ok)
  next=nativeRequestedSmeltStep(order,true,0)
  assert(not next.nextBatch and not next.ok and next.issue:find('raw iron'))
  assert(nativeRequestedSmeltStep({},true,0).ok)
  assert(not nativeRequestedSmeltStep(order,true,nil).ok)
  assert(nativeRequestedSmeltStep(order,false,nil,'reserved fuel').issue=='reserved fuel')
  local result=nativeRequestedSmeltReceipt(order,true,nil)
  assert(not result.ok and result.issue:find('no saved chest position'))
  order.destination={x=-1,y=64,z=19};order.delivered=11
  result=nativeRequestedSmeltReceipt(order,true,nil)
  assert(result.ok and result.issue==nil and result.notice:find('11 iron ingots',1,true))
  assert(result.notice:find('-1, 64, 19',1,true))
  assert(nativeRequestedSmeltReceipt(order,false,'named chest changed').notice:find('named chest changed',1,true))
end
