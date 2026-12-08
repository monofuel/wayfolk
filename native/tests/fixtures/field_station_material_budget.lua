local available={oak_planks=7,stick=2,coal=1}
local original={oak_planks=4,stick=3,cobblestone=5}
local budget=nativeStationMaterialBudget(available,original)
assert(budget.oak_planks==3 and budget.stick==0 and budget.coal==1 and not budget.cobblestone)
local projected={oak_planks=1,coal=1}
local following=nativeRestoreStationMaterials(projected,available,original)
assert(following.oak_planks==5 and following.stick==2 and following.coal==1 and following.cobblestone==0)
assert(projected.oak_planks==1 and not projected.stick and available.oak_planks==7 and original.stick==3)
local holds=nativeStationReserves({oak_planks=4,stick=1},{oak_planks=1,coal=1})
assert(holds.oak_planks==5 and holds.stick==1 and holds.coal==1)

local pending={timber={origin={x=7,y=64,z=4}}}
assert(nativeFieldStationTimberStep(pending)=='resumeStationTimber')
pending.timber.returned=true
assert(nativeFieldStationTimberStep(pending)=='inspectStationRecipe')
assert(nativeFieldStationTimberStep(pending,false,{})=='prepareStationTimber')
local rejected={['3,64,8']={x=3,y=64,z=8,count=0}}
assert(nativeFieldStationTimberStep(pending,false,rejected)=='returnForStationTimber')
assert(nativeFieldStationTimberStep(pending,true,rejected)=='useStationRecipe')
assert(pending.timber.origin.x==7 and pending.timber.returned==true and rejected['3,64,8'].count==0)

local craft={item='crafting_table',table=false,batches=1,output_count=1,use={oak_planks=4}}
local hasTable={item='stick',table=true,batches=1,output_count=4,use={oak_planks=2}}
local gather={item='cobblestone',gather=3}
assert(not nativeFieldStationRecipeProblem({craft},true,true))
assert(not nativeFieldStationRecipeProblem({craft},false,false))
local heldProblem='making the field table would spend materials needed for the accepted recipe'
local tableProblem='the field table needs a table-free ordinary recipe'
assert(nativeFieldStationRecipeProblem({craft},false,true)==heldProblem)
assert(nativeFieldStationRecipeProblem({hasTable},false,true)==heldProblem)
assert(nativeFieldStationRecipeProblem({craft,hasTable},true,false)==tableProblem)
assert(nativeFieldStationRecipeProblem({craft,gather},true,false)==tableProblem)
assert(nativeFieldStationCraftReceipt(true,false)=='stationStepCrafted')
assert(nativeFieldStationCraftReceipt(false,nil)=='stationStepBlocked')
assert(nativeFieldStationCraftReceipt(false,true)=='stationRecheckSources')
return 'passed'
