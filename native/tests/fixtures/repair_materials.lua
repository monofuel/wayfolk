local plan={x0=0,x1=4,z0=0,z1=4,floorY=63,height=3,doorX=0,doorZ=2,
  planks="oak_planks",door="oak_door",log="oak_log"}
local furniture={{x=1,y=64,z=2,item="chest",category="wood"},{x=3,y=64,z=2,item="crafting_table"}}
local missing={{x=1,y=66,z=1,item="oak_planks"}}
local supplies=nativePlanBuildingRepairSupplies(plan,missing,true,furniture)
assert(supplies.labelPattern=="^oak_sign$" and #supplies.stock==1 and supplies.stock[1].field=="doorSupply")
assert(nativeBuildingRepairLabelShortfall(supplies.need,0)==1 and nativeBuildingRepairLabelShortfall(supplies.need,2)==0)
local doorStock={item="oak_door",held=1,reserved=3}
local doorAction=supplies.stock[1]
assert(not nativeBuildingRepairStockReceipt(doorAction,supplies.planks,doorStock,0).recipe)
local unknown=nativeBuildingRepairStockReceipt(doorAction,supplies.planks,doorStock,nil,"withdrawal pending")
assert(unknown.problem=="withdrawal pending" and not unknown.recipe)
local short=nativeBuildingRepairStockReceipt(doorAction,supplies.planks,doorStock,1)
assert(short.recipe.item=="oak_door" and short.recipe.ingredient=="oak_planks" and short.recipe.count==1)
local doorRecipe={item="oak_door",ingredient="oak_planks",count=1,units=6}
local joinery=nativeBuildingRepairJoinery(supplies,furniture,doorRecipe,2,0,0)
assert(joinery.count==22 and joinery.keep==16 and joinery.timber.field=="shellSupply")
assert(joinery.timber.ingredient=="oak_log" and joinery.timber.logField=="logSupply")
doorRecipe.ingredient="birch_planks"
assert(nativeBuildingRepairJoinery(supplies,furniture,doorRecipe,2,0,0).problem)
doorRecipe.ingredient="oak_planks"
assert(not nativeConfirmBuildingRepairDoor(doorStock,"oak_door",2,3))
assert(nativeConfirmBuildingRepairDoor(doorStock,"oak_door",1,3))
assert(nativeConfirmBuildingRepairDoor(doorStock,"oak_door",2,4))
assert(nativeConfirmBuildingRepairDoor(doorStock,"oak_door",nil,3))

plan.material="cobblestone"
missing[1].item="cobblestone"
supplies=nativePlanBuildingRepairSupplies(plan,missing,true,furniture)
assert(#supplies.stock==2 and supplies.stock[1].field=="shellSupply" and supplies.stock[2].field=="doorSupply")
local wallAction=supplies.stock[1]
local stone={item="cobblestone",held=0,reserved=0}
assert(wallAction.count==1 and not nativeBuildingRepairStockReceipt(wallAction,supplies.planks,stone,0).problem)
local noStone=nativeBuildingRepairStockReceipt(wallAction,supplies.planks,stone,1)
assert(noStone.problem=="need 1 more ordinary cobblestone for the repair" and not noStone.recipe)
joinery=nativeBuildingRepairJoinery(supplies,furniture,doorRecipe,2,0,0)
assert(joinery.count==21 and joinery.keep==15 and joinery.timber.field=="joinerySupply")
return 'passed'
