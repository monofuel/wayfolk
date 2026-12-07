do
  local sources=nativeMetalRecipeInputs('iron_ingot')
  assert(table.concat(sources,',')=='deepslate_iron_ore,iron_ore,raw_iron')
  assert(#nativeMetalRecipeInputs(nil)==9 and #nativeMetalRecipeInputs('coal')==0)
  assert(nativeSmeltSupplyNeed(3,1,8,6,4)==4)
  assert(nativeSmeltSupplyNeed(3,1,2,6,4)==0)
  local fuels=nativeFieldWoodFuelNames({'spruce_log','oak_planks','spruce_planks','warped_planks','coal'})
  assert(table.concat(fuels,',')=='oak_planks,spruce_planks')
  local needs=nativeObservedFuelNeeds(fuels,{oak_planks=300,spruce_planks=0},3,200)
  assert(#needs==1 and needs[1].item=='oak_planks' and needs[1].count==2)
  local field=nativePrepareMetalBatch('raw_iron','iron_ingot','oak_planks',3,2,false)
  assert(field.inputRemaining==3 and field.remaining==0 and field.fuelRemaining==2)
  local workshop=nativePrepareMetalBatch('iron_ore','iron_ingot','coal',3,0,true)
  assert(workshop.inputRemaining==0 and workshop.remaining==3 and workshop.fuelRemaining==0)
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
