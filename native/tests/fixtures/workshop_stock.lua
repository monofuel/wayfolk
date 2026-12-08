do
  local surplus=nativeWorkshopStockBalance(6,2)
  assert(surplus.available==4 and surplus.keepStored==0)
  local retained=nativeWorkshopStockBalance(2,5)
  assert(retained.available==0 and retained.keepStored==3)
  local remaining=nativeConfirmedStockDifference(8,3)
  assert(remaining==5 and nativeConfirmedStockDifference(8,remaining)==3)
  assert(nativeConfirmedStockDifference(8,8)==0 and nativeConfirmedStockDifference(8,0)==8)
  assert(not nativeConfirmedStockDifference(8,9) and not nativeConfirmedStockDifference(8,nil))

  local inventory={
    {item='spruce_log',count=10,metadata={custom=true}},
    {item='oak_log',count=6,metadata={custom=false}},
    {item='spruce_log',count=3,metadata={custom=false}},
    {item='spruce_log',count=2,metadata={custom=false}},
    {item='birch_planks',count=20},
  }
  local observed={}
  local function reserve(item)
    observed[item]=(observed[item] or 0)+1
    return item=='spruce_log' and 1 or 2
  end
  local item,count,why=nativeCharcoalCarriedLogs(inventory,3,reserve)
  assert(item=='spruce_log' and count==3 and not why)
  assert(observed.spruce_log==1 and observed.oak_log==1 and not observed.birch_planks)
  item,count,why=nativeCharcoalCarriedLogs(inventory,8,function() return 6 end)
  assert(not item and not count and not why)
  inventory[6]={item='birch_log',count=1}
  item,count,why=nativeCharcoalCarriedLogs(inventory,8,reserve)
  assert(not item and not count and why=='the ordinary carried logs are unverified')
end
