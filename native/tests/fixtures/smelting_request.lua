do
  local sources=nativeMetalRecipeInputs('iron_ingot')
  assert(table.concat(sources,',')=='deepslate_iron_ore,iron_ore,raw_iron')
  assert(#nativeMetalRecipeInputs(nil)==9 and #nativeMetalRecipeInputs('coal')==0)
  assert(nativeSmeltSupplyNeed(3,1,8,6,4)==4)
  assert(nativeSmeltSupplyNeed(3,1,2,6,4)==0)
  local fuels=nativeFieldWoodFuelNames({
    {item='spruce_log',count=1,metadata={custom=false}},
    {item='spruce_planks',count=3,metadata={custom=false}},
    {item='birch_log',count=4,metadata={custom=true}},
    {item='cherry_log',count=5},
  },{oak_planks={count=2},acacia_log={count=0},warped_planks={count=9},coal={count=10}})
  assert(table.concat(fuels,',')=='oak_planks,spruce_planks')
  local needs=nativeObservedFuelNeeds(fuels,{oak_planks=300,spruce_planks=0},3,200)
  assert(#needs==1 and needs[1].item=='oak_planks' and needs[1].count==2)
  local field=nativePrepareMetalBatch('raw_iron','iron_ingot','oak_planks',3,2,false)
  assert(field.inputRemaining==3 and field.remaining==0 and field.fuelRemaining==2)
  local workshop=nativePrepareMetalBatch('iron_ore','iron_ingot','coal',3,0,true)
  assert(workshop.inputRemaining==0 and workshop.remaining==3 and workshop.fuelRemaining==0)
end

do
  assert(nativeWoodFuelLog('dark_oak_planks')=='dark_oak_log')
  assert(nativeWoodFuelFetch(5,2,0).count==3 and nativeWoodFuelFetch(5,2,8).count==0)
  assert(nativeWoodFuelFetch(9,0,0).problem=='wood fuel needs a larger material batch')
  assert(nativeWoodFuelFetchProgress(0,0,1,2))
  assert(nativeWoodFuelFetchProgress(3,4,1,nil))
  assert(not nativeWoodFuelFetchProgress(0,0,2,2) and not nativeWoodFuelFetchProgress(2,2,nil,nil))

  local recipe={id='minecraft:acacia_planks',type='minecraft:crafting',output_count=4,
    ingredients_complete=true,slots={{constraint={item='acacia_log'},candidates={'acacia_log'}}}}
  local seen={complete=true,remainders_reported=true,recipes={recipe}}
  local hold=nativePlanWoodFuelConversion(seen,'acacia_planks',6,1,1,false)
  assert(hold.logs==2 and not hold.plan and not hold.problem)
  local ready=nativePlanWoodFuelConversion(seen,'acacia_planks',6,1,2,true)
  assert(ready.outputCount==8 and ready.plan.use.acacia_log==2 and ready.plan.source==recipe)
  assert(nativePlanWoodFuelConversion(seen,'acacia_planks',6,1,1,true,'source changed').problem=='source changed')
  assert(nativePlanWoodFuelConversion(seen,'acacia_planks',36,0,9,true).problem=='wood fuel needs a larger material batch')
  seen.remainders_reported=false
  assert(nativePlanWoodFuelConversion(seen,'acacia_planks',6,1,2,false).problem=='cannot inspect the wood fuel recipe')
  seen.remainders_reported=true
  recipe.slots[1]={constraint={item='birch_log'},candidates={'birch_log'}}
  assert(nativePlanWoodFuelConversion(seen,'acacia_planks',6,1,1,false).problem=='need different ordinary ingredients for wood fuel')
end

do
  local names={'iron_ore','raw_iron','deepslate_iron_ore'}
  local carried={{item='raw_iron',count=2},{item='iron_ore',count=1}}
  assert(table.concat(nativeCarriedSmeltCandidates(names,carried),',')=='iron_ore,raw_iron')
  local supplies={iron_ore={count=2},raw_iron={count=7},deepslate_iron_ore={count=3}}
  local first=nativeNextLoadedSmeltCandidate(names,supplies,0)
  assert(first==1)
  supplies.raw_iron.count=0
  assert(nativeNextLoadedSmeltCandidate(names,supplies,first)==3)
  assert(nativeNextLoadedSmeltCandidate(names,supplies,3)==nil)
  assert(nativeSmeltWithdrawalLimit()==8 and nativeSmeltWithdrawalLimit(12)==8)
  assert(nativeSmeltWithdrawalLimit(2)==2 and nativeSmeltWithdrawalLimit(0)==0)

  local moved=nativeSmeltWithdrawalReceipt(8,5,'the second source is unavailable')
  assert(moved.state=='smeltSupplyConfirmed' and moved.count==3)
  local skipped=nativeSmeltWithdrawalReceipt(8,8,'ordinary stock changed')
  assert(skipped.state=='smeltSupplyEmpty' and skipped.problem=='ordinary stock changed')
  assert(nativeSmeltWithdrawalReceipt(8,nil,'transfer could not be read').state=='smeltSupplyUnavailable')
  assert(nativeSmeltWithdrawalReceipt(8,9).state=='smeltSupplyUnavailable')
  assert(nativeSmeltInputReceipt(11).count==8 and nativeSmeltInputReceipt(11,nil,3).count==3)
  assert(nativeSmeltInputReceipt(0).state=='smeltSupplyEmpty')
  assert(nativeSmeltInputReceipt(nil,'unknown metadata').problem=='unknown metadata')
  assert(nativeFieldSmeltStockAfterFetch(2,nil,'the second chest was moved').count==2)
  assert(nativeFieldSmeltStockAfterFetch(0,nil,'the chest was moved').problem=='the chest was moved')
  assert(nativeFieldSmeltStockAfterFetch(nil,'metadata unavailable','the chest was moved').problem=='metadata unavailable')
end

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

do
  local input={slot=0,item="raw_iron",count=5,custom=false}
  local output={slot=2,item="iron_ingot",count=3,custom=false}
  local fuel={slot=1,item="coal",count=2,custom=true}
  local furnace={items={input,fuel,output}}
  local old=nativeWorkshopStart(furnace,"iron_ingot",true)
  assert(old.problem=="" and old.startup.remaining==3 and old.startup.collected==0)
  furnace.items={input,fuel}
  assert(nativeWorkshopFuelRead(furnace).problem:find("custom",1,true))
  fuel.custom=false
  local counted=nativeWorkshopStart(furnace,"iron_ingot",true)
  assert(counted.problem:find("earlier batch",1,true) and counted.startup==nil)
  local seen=nativeWorkshopStart(furnace,"iron_ingot",false)
  assert(seen.problem=="" and seen.input=="raw_iron" and seen.amount==5 and seen.existingFuel=="coal")
  assert(nativeWorkshopStart(furnace,"gold_ingot",false).problem:find("different metal",1,true))
  local batch={input="raw_iron",output="iron_ingot",remaining=2}
  furnace.items={input,output}
  assert(nativeWorkshopCollection(furnace,batch).count==2)
  output.custom=nil
  assert(nativeWorkshopCollection(furnace,batch).problem:find("unverified output",1,true))
  assert(not nativeOrdinaryMetalOutput(output))
end

return 'passed'
