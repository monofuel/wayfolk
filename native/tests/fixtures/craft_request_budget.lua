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

do
  local slots={
    {item='crimson_stem',count=4,metadata={custom=false}},
    {item='crimson_stem',count=10,metadata={custom=true}},
    {item='crimson_planks',count=2,metadata={custom=false}},
    {item='oak_log',count=5,metadata={custom=true}},
  }
  local census={crimson_stem={count=3},crimson_planks={count=8},oak_log={count=0}}
  local retained={item='crimson_stem',held=2,reserved=1}
  local function reserve(item)
    return nativeShellMaterialFloor(retained,item,item=='crimson_stem' and 1 or 0)
  end
  local stock=nativeShellRecipeBudget(slots,census,'crimson_planks',reserve)
  assert(stock.crimson_stem==5 and stock.oak_log==0 and not stock.crimson_planks)
  assert(nativeShellMaterialFloor(retained,'crimson_stem',3,{crimson_stem=2})==6)
  assert(nativeShellMaterialFloor(retained,'oak_log',3,{oak_log=2})==5)
  slots[#slots+1]={item='crimson_stem',count=1}
  assert(not nativeShellRecipeBudget(slots,census,'crimson_planks',reserve))
  assert(census.crimson_stem.count==3 and slots[2].count==10)

  local steps={
    {item='crimson_planks',batches=2,output_count=4,use={crimson_stem=2}},
    {item='chest',batches=1,output_count=1,use={crimson_planks=8}},
  }
  local chain=nativeShellCraftSteps(steps)
  assert(chain[1].item=='crimson_planks' and chain[1].outputCount==8 and chain[1].future.crimson_planks==8)
  assert(chain[2].item=='chest' and chain[2].outputCount==1 and not next(chain[2].future))
  assert(nativeShellCraftTarget(chain[1],2).ordinary==10 and not nativeShellCraftTarget(chain[1],nil))
  steps[2]={item='cobblestone',gather=3}
  assert(not nativeShellCraftSteps(steps))
end
return 'passed'
