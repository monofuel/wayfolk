local carried={
  {item='iron_ingot',count=2,metadata={custom=false}},
  {item='iron_ingot',count=6,metadata={custom=true}},
  {item='stick',count=3,metadata={custom=false}},
  {item='bucket',count=1},
}
local loaded={
  iron_ingot={count=5},
  oak_planks={count=4},
  bucket={count=1},
  charcoal={count=0},
}
local reads={}
local function observer(label,iron)
  return function(item)
    assert(item~='bucket')
    reads[item]=label
    if item=='iron_ingot' then return iron end
    return 0
  end
end
local floors={
  reserveCarried=observer('carried',3),
  reserveCombined=observer('combined',3),
  craft=observer('craft',4),
}
local budget,names=nativeRequestRecipeBudget(carried,loaded,'bucket','mine_ore',floors)
assert(budget.iron_ingot==5 and reads.iron_ingot=='carried')
assert(budget.stick==3 and budget.oak_planks==4 and budget.charcoal==0 and not budget.bucket)
assert(names.iron_ingot and names.stick and names.oak_planks and names.charcoal and not names.bucket)

budget=nativeRequestRecipeBudget(carried,loaded,'bucket','pasture',floors)
assert(budget.iron_ingot==4 and reads.iron_ingot=='combined')
budget=nativeRequestRecipeBudget(carried,loaded,'bucket','portal',floors)
assert(budget.iron_ingot==4 and reads.iron_ingot=='combined')
budget=nativeRequestRecipeBudget(carried,loaded,'bucket','craft',floors)
assert(budget.iron_ingot==3 and reads.iron_ingot=='craft')

floors.reserveTool=observer('tool',5)
budget=nativeRequestRecipeBudget(carried,loaded,'bucket','craft',floors)
assert(budget.iron_ingot==2 and reads.iron_ingot=='tool')
assert(not nativeRequestRecipeBudget(carried,loaded,nil,'craft',floors))
carried[#carried+1]={item='iron_ingot',count=1}
assert(not nativeRequestRecipeBudget(carried,loaded,'bucket','craft',floors))
assert(loaded.iron_ingot.count==5 and carried[1].count==2 and carried[2].count==6)
return 'passed'
