## Exercise the shared tree and recipe decisions through the Lua bridge.

import
  std/[json, locks, strutils],
  game_skills_lua, lua53,
  policy/[actors, world_queries]

const Scenarios = [staticRead("fixtures/request_recovery.lua") & "\nreturn 'passed'",
  staticRead("fixtures/ordinary_withdrawal.lua") & "\nreturn 'passed'",
  staticRead("fixtures/craft_batches.lua"),
  staticRead("fixtures/craft_request_budget.lua"),
  staticRead("fixtures/request_station_recovery.lua"),
  staticRead("fixtures/field_station_placement.lua"),
  staticRead("fixtures/field_station_material_budget.lua"),
  staticRead("fixtures/field_furnace_budget.lua"),
  staticRead("fixtures/smelting_request.lua"),
  staticRead("fixtures/portal_site_reservation.lua"),
  staticRead("fixtures/portal_frame_placement.lua"),
  staticRead("fixtures/portal_contact.lua") & "\nreturn 'passed'",
  staticRead("fixtures/portal_supplies.lua"),
  staticRead("fixtures/road_slab_supply.lua"),
  staticRead("fixtures/plank_preparation.lua"),
  staticRead("fixtures/repair_materials.lua"),
  staticRead("fixtures/road_plank_placement.lua"),
  staticRead("fixtures/house_door_placement.lua"),
  staticRead("fixtures/portal_run.lua"),
  staticRead("fixtures/walking.lua") & staticRead("fixtures/block_break.lua") & staticRead("fixtures/snow_placement.lua") &
    staticRead("fixtures/upkeep_facts.lua") &
    staticRead("fixtures/resource_preparation.lua") & staticRead("fixtures/road_traversal.lua") &
    staticRead("fixtures/pasture_observations.lua") & staticRead("fixtures/cane_planning.lua") &
    staticRead("fixtures/dirt_recovery.lua") &
    staticRead("fixtures/resource_search.lua") & staticRead("fixtures/workshop_wood.lua") &
    staticRead("fixtures/workshop_stock.lua") & """
local room={id='workshop',plan={x0=-4,x1=2,z0=-4,z1=2,floorY=63},
  footprint={x0=-4,x1=2,z0=-4,z1=2},entrance={x=-5,y=64,z=-3}}
local doorway=nativeInsideEntrance(room)
assert(doorway.x==-3 and doorway.y==64 and doorway.z==-3)
local workshop=nativeFurniturePlan(room)
assert(#workshop==5 and workshop[1].item=='crafting_table' and workshop[5].item=='furnace')
local occupied={}
for _,cell in ipairs(workshop) do
  assert(cell.y==64 and (cell.x~=doorway.x or cell.z~=doorway.z))
  local key=cell.x..','..cell.z
  assert(not occupied[key])
  occupied[key]=true
end
local chosen=nativeFurniturePoint(room,workshop[1],workshop)
assert(chosen.x==workshop[1].x and chosen.z==workshop[1].z)
local plan=nativeHousePlan(0,0,4,4,63,'oak','west')
do
  local first={kind='house_building',status='working',material='oak_planks',target={x=-.1,y=64,z=.4}}
  local next={kind='house_building',siteStrict=true,material='oak_planks',target={x=-.8,y=64,z=.8}}
  local anchor=nativeBuildingAnchor(first.target)
  assert(anchor.x==-1 and anchor.y==63 and anchor.z==0 and nativeRepeatsBuilding(first,next))
  next.target.y=65
  assert(not nativeRepeatsBuilding(first,next))
  next.target.y=64
  next.target.x=0
  assert(not nativeRepeatsBuilding(first,next))
  next.target.x=-.8
  next.material='cobblestone'
  assert(not nativeRepeatsBuilding(first,next))
  next.material='oak_planks'
  first.status='cancelled'
  assert(not nativeRepeatsBuilding(first,next))
  assert(nativeBuildingAnchor({x=0,y=64})==nil)
  local plots={{x0=0,x1=2,z0=0,z1=2}}
  local beside={x0=4,x1=6,z0=0,z1=2}
  assert(nativeProtectedSite(beside,{},{},nil,nil,plots))
  assert(not nativeProtectedSite(beside,{},{},nil,nil,plots,true))
  assert(nativeProtectedSite({x0=2,x1=4,z0=0,z1=2},{},{},nil,nil,plots,true))
  assert(nativeRequestedChestDeficit(4,1,2,3)==2)
  assert(nativeRequestedChestPlacement({block='chest',containerSlots=54},true,2,3,2))
  assert(nativeRequestedChestPlacement({block='chest',containerSlots=27},true,2,3,2)==nil)
  assert(nativeRequestedChestPlacement({block='chest',containerSlots=54},true,2,3,3)==nil)
  assert(nativeRequestedChestPlacement({block='air'},false,2,3,3)==false)
  local pair={cells={{x=0,y=64,z=0},{x=1,y=64,z=0}},stand={x=1,y=64,z=2.5}}
  local planned=nativeAvailableChestGroup({},pair,3)
  assert(#planned==2 and planned[2].stand.z==2.5)
  local single={cells={{x=3,y=64,z=0}},stand={x=3.5,y=64,z=2.5}}
  assert(#nativeAvailableChestGroup(planned,single,3)==1)
  single.cells[1].x=2
  assert(#nativeAvailableChestGroup(planned,single,3)==0)
  single.cells[1]={x=1,y=64,z=2}
  assert(#nativeAvailableChestGroup(planned,single,3)==0)
end
local signature=nativeMaintenanceSignature(plan)
assert(signature=='0,0,4,4,63,3,oak_planks,oak_door,0,2')
local fixture={x=2,y=64,z=2,item='chest'}
local report=nativeBuildingAssessment(plan,{['0,63,0']='water',['0,63,1']='stone',
  ['2,64,2']='chest'}, {fixture},nil,{})
local baseline=nativeMergeBuildingBaseline(signature,nil,report,10,64)
assert(baseline.cells:sub(1,2)=='01' and baseline.furniture['2,64,2']=='chest')
assert(baseline.since==10 and baseline.verified==10)
local edits={['0,65,2']='workshop|break|1'}
local changed=nativeBuildingAssessment(plan,{}, {fixture},baseline,edits)
assert(changed.doorEdited and not changed.door and #changed.cells==1 and changed.cells[1].z==1)
assert(#changed.fixtureIndices==1 and changed.fixtureIndices[1]==1)
local merged=nativeMergeBuildingBaseline(signature,baseline,changed,20,64)
assert(merged.cells==baseline.cells and merged.since==10 and merged.verified==20)
local observedLogs={{x=4,y=70,z=8},{x=4,y=67,z=8},{x=5,y=67,z=8},
  {x=6,y=67,z=8},{x=7,y=67,z=8},{x=8,y=67,z=8}}
local columns=nativeWoodSearchColumns(observedLogs,{['5,8']=110},{['6,8']='pass'},{['7,8']=true},'pass',100)
assert(#columns==2 and columns[1].cell.y==67 and columns[2].key=='8,8')
local timberColumns=nativeRecipeTimberColumns(observedLogs)
assert(#timberColumns==5 and #timberColumns[1]==2 and timberColumns[1][1].y==70 and timberColumns[1][2].y==67)
timberColumns=nativeRecipeTimberColumns(observedLogs,{['4,8']=true,['5,8']=false})
assert(#timberColumns==4 and timberColumns[1][1].x==5 and timberColumns[4][1].x==8)
local clientColumns=nativeClientTreeColumns(observedLogs,{['5,8']=true},{x=4,y=64,z=8},3,8)
assert(#clientColumns==3 and clientColumns[1].cell.y==70 and clientColumns[2].key=='6,8')
clientColumns=nativeClientTreeColumns(observedLogs,{},{x=4,y=64,z=8},1,4)
assert(#clientColumns==2 and clientColumns[1].cell.y==67)
assert(nativeNearbyTreeFoliage({x=4,y=67,z=8},{{x=6,y=71,z=5}}))
assert(not nativeNearbyTreeFoliage({x=4,y=67,z=8},{{x=4,y=68,z=8},{x=4,y=72,z=12}}))
local view=nativeWoodSearchViewpoint({}, {x=9,z=9}, {x=10,z=11}, 2)
assert(view.x==10 and view.z==-5 and nativeWoodSearchViewpoint({}, {x=9,z=9}, nil, 3)==nil)
local towardOrigin=nativeWoodSearchViewpoint({{x=24,y=64,z=0}}, {x=12,z=0}, nil, 1)
assert(towardOrigin.x==0 and towardOrigin.z==0)
assert(nativeWoodTripDeficit(100,0,0)==64 and nativeWoodTripDeficit(64,26,8)==30 and nativeWoodTripDeficit(8,12,0)==0)
assert(nativeWoodPass({id='old',at=50},nil,'Actor',100).id=='old')
assert(nativeWoodPass({id='old',at=50},nil,'Actor',20).id=='Actor:20')
assert(nativeWoodPass({id='old',at=50},'cut','Actor',20).id=='cut')
local carried={{item='raw_iron',slot=0,count=5,custom=false},{item='raw_iron',slot=1,count=2,custom=true},
  {item='bread',slot=2,count=4,custom=false},{item='bread',slot=3,count=3,custom=false},
  {item='diamond',slot=4,count=3}}
local deposit=nativeStockDepositPlan(carried,{raw_iron=2},8)
assert(#deposit==2 and deposit[1].item=='raw_iron' and deposit[1].count==3)
assert(deposit[2].item=='bread' and deposit[2].count==5)
assert(#nativeStockDepositPlan(carried,{raw_iron=5,bread=7})==0)
do
  local selected=nativeSelectOrdinaryInventory({
    {item='iron_ingot',slot=0,count=3,custom=false},
    {item='iron_ingot',slot=1,count=8,custom=true},
    {item='iron_ingot',slot=3,count=5,custom=false},
  })
  assert(selected.complete and selected.total==8 and #selected.rows==2)
  assert(selected.rows[1].slot==0 and selected.rows[2].slot==3 and selected.rows[2].count==5)
  assert(selected.rows[1].custom==false and selected.rows[2].custom==false)
  assert(nativeStockDepositPlan(selected.rows,{},8)[1].count==8)
  assert(not nativeSelectOrdinaryInventory({{item='iron_ingot',slot=0,count=2}}).complete)
  local home={bulk_store={state='complete'}}
  assert(nativeOrdinaryDepositWorksite(home,'stone','furnace')=='workshop')
  assert(nativeOrdinaryDepositWorksite(home,'stone','cobblestone')=='bulk_store')
  assert(nativeOrdinaryDepositWorksite(home,'stone','torch')=='')
  assert(nativeOrdinaryDepositWorksite({},'stone','cobblestone')=='')
end
local ranked=nativePreferDepositGroup({'near','bulk','other bulk','far'},{false,true,true,false})
assert(table.concat(ranked,',')=='bulk,other bulk,near,far')
local drop=nativeDropOffChests({{x=1,y=64,z=1,labels={'Food'}},{x=31,y=64,z=2,labels={'Drop-Off'}}},{x=1,y=64,z=1})
assert(#drop==1 and drop[1].x==31)
local contents=nativeDropOffContents(carried)
assert(contents.known==12 and contents.unknown==5)
local loot=nativeDropOffLoads(carried)
assert(#loot==3 and loot[1].item=='bread' and loot[3].item=='raw_iron' and loot[3].slot==0)
local balance={count=5,baseline=2,collected=0,stored=0}
assert(nativeDropOffStep(balance,2).action=='collect')
balance.collected,balance.stored=5,3
assert(nativeDropOffStep(balance,4).count==2 and nativeDropOffStep(balance,3).action=='changed')
balance.stored=5
assert(nativeDropOffStep(balance,2).action=='finished')
local furnace = {input='raw_iron',output='iron_ingot',fuel='coal',remaining=3,inputRemaining=2,fuelCount=1,fuelRemaining=0,collected=1}
local slots = {{slot=0,item='raw_iron',count=2,custom=false},{slot=2,item='iron_ingot',count=1,custom=false}}
assert(nativeReadFieldFurnace(furnace,slots).problem=='')
slots[2].custom=true
assert(nativeReadFieldFurnace(furnace,slots).problem:find('protected',1,true))
slots[2].custom=false
slots[1].count=1
assert(nativeReadFieldFurnace(furnace,slots).problem:find('quantity changed',1,true))
assert(nativeHeldSmeltingStock(furnace,'raw_iron')==2 and nativeHeldSmeltingStock(furnace,'iron_ingot')==1)
local sharedFuel={input='oak_log',inputRemaining=3,fuel='oak_log',fuelRemaining=2,output='charcoal',collected=1}
assert(nativeWorkshopHeldStock(sharedFuel,'oak_log')==3 and nativeHeldSmeltingStock(sharedFuel,'oak_log')==5)
assert(nativeWorkshopHeldStock(sharedFuel,'charcoal')==1 and nativeWorkshopHeldStock(sharedFuel,'birch_log')==0)
assert(nativeRequestedSmeltBatch({},false)==8)
assert(nativeRequestedSmeltBatch({requestedCount=11,delivered=0},false)==8)
assert(nativeRequestedSmeltBatch({requestedCount=11,delivered=8},false)==3)
assert(nativeRequestedSmeltBatch({requestedCount=11,delivered=11},true)==1)
assert(nativeRequestedSmeltBatch({requestedCount=11,delivered=11},false)==0)
local player={input='raw_iron',fuel='coal',amount=9,inputDeposited=8,fuelDeposited=0,fuelCount=2,collected=0,cookingTicks=200}
local observed={items={{slot=0,item='raw_iron',count=8,custom=false}}}
local now=1796400000
assert(nativeFurnaceDeadline(now,9,200)==now+110)
local next=nativePlayerFurnaceStep(player,'iron_ingot',observed,now,{})
assert(next.action=='input' and next.count==1 and next.problem=='')
observed.items[1].count=7
assert(nativePlayerFurnaceStep(player,'iron_ingot',observed,now,{}).problem:find('retained furnace supplies changed',1,true))
assert(nativeRecoverPlayerFurnace({direction='deposit',amount=2,before=7},6).failure~='')
assert(nativeRecoverPlayerFurnace({direction='deposit',amount=2,before=7},5).moved==2)
player.inputDeposited,player.fuelDeposited,player.untilAt=9,2,now-1
observed.items[1].count=9
observed.cooking={lit=true,progress=8}
local first=nativePlayerFurnaceStep(player,'iron_ingot',observed,now,{})
assert(first.action=='wait' and not first.recoveryDeadline)
observed.cooking.progress=9
local second=nativePlayerFurnaceStep(player,'iron_ingot',observed,now+1,first.observation)
assert(second.recoveryDeadline==now+111)
local saplings=nativePlantingStock({oak_sapling={count=3},spruce_sapling={count=1},mangrove_propagule={count=2},
  birch_sapling={count=0},oak_log={count=64}},{spruce_sapling=6},'oak_sapling',{mangrove_propagule=true})
assert(#saplings==3 and saplings[1].item=='spruce_sapling' and saplings[1].wanted==6
  and saplings[2].item=='oak_sapling' and saplings[3].item=='mangrove_propagule')
local load = {item='raw_iron',direction='deposit',payload={operation='load',remaining=3,inputRemaining=2}}
local applied = nativeConfirmFurnaceTransfer(furnace,load,2)
assert(applied.problem=='' and applied.remaining==5 and applied.inputRemaining==0 and applied.collected==nil)
furnace.remaining,furnace.inputRemaining=applied.remaining,applied.inputRemaining
assert(nativeConfirmFurnaceTransfer(furnace,load,2).remaining==5)
assert(nativeConfirmFurnaceTransfer(furnace,load,3).problem~='')
""" & staticRead("fixtures/wheat_field.lua") & """
do
  local function observed(x,y,z)
    if y==-1 then return 'stone' end
    if x==1 and z==0 and (y==0 or y==1) then return 'stone' end
    if y==0 and z==1 then return 'snow' end
    return 'air'
  end
  assert(nativeLocalWalkStance('stone','snow','air'))
  assert(not nativeLocalWalkStance(nil,'snow','air') and not nativeLocalWalkStance('water','air','air'))
  local actor={x=.5,y=64,z=.5}
  local step=nativeLocalWalkStep(3.5,.5,actor,observed)
  assert(step[1]==0 and step[2]==0 and math.abs(step[3])==1)
  assert(nativeLocalWalkStep(3.5,.5,actor,observed,{x0=1,x1=4,z0=-4,z1=4})==nil)
end
local ingredients = nativeIngredientCensus({
  {x=35,y=64,z=0,items={oak_log=7}}, {x=5,y=64,z=0,items={spruce_log=4}}
},{x=0,y=64,z=0})
local preferred = nativeIngredientOrder(ingredients,{'oak_log','spruce_log','birch_log'},{x=0,y=64,z=0})
assert(#preferred==2 and preferred[1]=='spruce_log' and preferred[2]=='oak_log')
local upkeep = nativeUpkeepStock({oak_log={count=64},spruce_log={count=13},oak_planks={count=32},
  charcoal={count=3},coal={count=8},coal_block={count=27},torch={count=12},wheat_seeds={count=5}})
assert(upkeep.logs==77 and upkeep.planks==32 and upkeep.fuel==11 and upkeep.torches==12 and upkeep.seeds==5)
local count, item = nativePlantingNeed({x=9,y=64,z=9,species='dark_oak',cells=roots})
assert(count==4 and item=='dark_oak_sapling')
count, item = nativePlantingNeed({x=9,y=64,z=9,species='spruce',cells=roots})
assert(count==1 and item=='spruce_sapling')
assert(#nativeReplantRoots('dark_oak',roots)==4 and #nativeReplantRoots('spruce',roots)==1)
do
  local tree={x=9,y=64,z=9,height=6,top=69,species='dark_oak',
    cells={{x=9,y=64,z=9,top=69},{x=10,y=64,z=9,top=68}}}
  local owed=nativePrepareForestryCut(tree,'original','dark_oak_sapling',4,3,12,3,true)
  assert(not owed.cut and owed.problem=='need 4 dark_oak_sapling carried to replant before felling')
  local ready=nativePrepareForestryCut(tree,'original','dark_oak_sapling',4,4,12,4,true).cut
  assert(ready.phase=='cutting' and ready.pass=='original' and ready.logs==12 and ready.hand)
  assert(ready.cells[1].x==9 and ready.cells[2].x==10 and ready.cells[2].top==68)
  assert(5-ready.saplings==1 and ready.trunkLogs==nil)
  assert(nativeOpeningTrunkCount({{}, {}})==2 and nativeOpeningTrunkCount({})==nil
    and nativeOpeningTrunkCount(nil)==nil)
  local tally=nativeForestryTally('new','old',5,12,2,42)
  assert(tally.restarted and tally.count==2 and tally.total==14 and tally.at==42)
  tally=nativeForestryTally('new','new',2,14,1,43)
  assert(not tally.restarted and tally.count==3 and tally.total==15)
  assert(nativeForestryTally('new','new',3,15,0,43)==nil)
end
assert((function()
  local stump={x=1,y=64,z=2}
  local moved={x=3,y=65,z=4}
  local history={{x=1,y=64,z=2,state='replaced',pass='today',to=moved}}
  assert(nativeSamePassGrowth(history,moved,65,'today'))
  assert(not nativeSamePassGrowth(history,stump,64,'today'))
  assert(not nativeSamePassGrowth(history,moved,65,'later'))
  history[1].to=nil
  return nativeSamePassGrowth(history,stump,64,'today')
end)())
local observed = {}
for index, root in ipairs(roots) do
  for y=64,64+index do observed[root.x..','..y..','..root.z]='spruce_log' end
end
local profile = nativeTreeProfile(tree,{8,64,8,9,69,9},observed,'spruce_log')
assert(profile.logCount==14 and profile.top==68 and profile.height==5)
assert(profile.cells[1].top==65 and profile.cells[4].top==68)
assert(nativeTreeProfile(tree,{8,64,8,9,68,9},observed,'spruce_log')==nil)
local selected = {x=9,y=64,z=9,top=profile.top,cells=profile.cells}
assert(#nativeTrunkCells(selected,false)==14 and nativeTrunkCells(selected,true)[1].y==65)
observed['8,67,8']='spruce_log'
observed['8,64,8']=nil
local remaining=nativeRemainingTrunk(selected,{8,64,8,9,69,9},observed,'spruce_log')
assert(#remaining==13 and remaining[1].y==64 and remaining[13].y==68)
do
  local seed={x=2,y=66,z=2}
  local bounds={0,63,0,4,71,4}
  local survey={['2,63,2']='grass_block',['1,67,2']='oak_leaves',['3,67,2']='oak_leaves',
    ['2,67,1']='oak_leaves',['2,67,3']='oak_leaves'}
  for y=64,67 do survey['2,'..y..',2']='oak_log' end
  local natural=nativeInspectRootedTree(seed,bounds,survey,true).tree
  local site=nativeSiteClearanceTree(seed,bounds,survey)
  assert(natural and site and natural.y==64 and site.y==64 and natural.logCount==4 and site.logCount==4)
  local clipped=nativeInspectRootedTree(seed,{0,63,0,4,67,4},survey,true)
  assert(not clipped.tree and clipped.problem:find('outside',1,true))
  survey['2,63,2']='stone'
  assert(nativeInspectRootedTree(seed,bounds,survey,true).problem=='trunk is not rooted in soil')
  assert(not nativeSiteClearanceTree(seed,bounds,survey))
  survey['2,63,2']='grass_block'
  survey['2,67,3']=nil
  assert(nativeInspectRootedTree(seed,bounds,survey,true).problem=='no living canopy')
end
local dues = nativePlantingWork({
  {state='owed',species='oak'},
  {state='blocked',species='spruce',retryAt=4000,reason='stump is occupied'},
  {state='planted',species='birch'},
  {state='blocked',species='mangrove',retryAt=48000}}, 2000)
assert(dues.waiting==1 and dues.reason=='stump is occupied' and #dues.due==2)
assert(dues.due[1]==1 and dues.due[2]==4 and dues.saplings.oak_sapling==1 and dues.saplings.mangrove_propagule==1)
assert(nativePlantingRetry(100,2)==4900 and nativePlantingRetry(100,8)==24100)
local planting = nativePlantingSites({-5,61,-5,5,70,5}, {
  ['-2,63,0']='grass_block',['-1,63,0']='grass_block',['0,63,-1']='grass_block',
  ['1,63,0']='grass_block',['0,63,2']='grass_block',['2,63,0']='grass_block',
  ['0,65,2']='spruce_planks'
}, {x=0,y=64,z=0}, 4, {{x=-1,y=64,z=0,to={x=1,y=64,z=0}}},0,-1)
assert(#planting==2 and planting[1].x==-2 and planting[2].x==2)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=67,z=9,block='spruce_log'}) == 1)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=67,z=10,block='spruce_log'}) == 0)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=67,z=10,block='spruce_leaves'}) == 2)
assert(nativeTreeRay(tree, 'spruce_log', {x=8,y=64,z=10,block='spruce_leaves'}) == 0)
assert(nativeTreeSpecies('oak_log')=='oak' and nativeTreeSpecies('stripped_oak_log')==nil)
assert(table.concat(nativeTreeFoliage('oak_log'),',')=='oak_leaves,azalea_leaves,flowering_azalea_leaves')
assert(nativeTreeRay(tree,'oak_log',{x=8,y=67,z=10,block='azalea_leaves'})==2)
assert(nativeTreeRay(tree,'oak_log',{x=8,y=67,z=10,block='flowering_azalea_leaves'})==2)
assert(nativeTreeRay(tree,'spruce_log',{x=8,y=67,z=10,block='azalea_leaves'})==0)
assert(nativeTreeRay(tree,'oak_log',{x=8,y=67,z=14,block='flowering_azalea_leaves'})==0)
local _, missing = nativeTreeRoots(9,64,9,'spruce_log',{'air',false})
assert(missing == 'The neighbouring trunk cells could not be observed.')
assert(nativeTreeLift(tree, {x=9.5,y=64,z=10.5}, 70, 4, 1.62, 4.3) == 1)
assert(nativePassableBody('snow') and nativePassableBody('grass'))
assert(not nativePassableBody('grass_block') and not nativePassableBody('spruce_leaves'))
assert(not nativeClearSupport('chest') and not nativeClearSupport('farmland') and nativeClearSupport('dirt'))
local stands = nativeTreeStands(tree, {x=9.5,y=64,z=11.5}, {6,59,6,12,69,12}, {
  ['9,63,11']='dirt', ['9,64,11']='snow', ['8,64,11']='grass_block', ['8,65,11']='fern',
  ['8,64,8']='dirt', ['11,63,11']='dirt', ['11,64,10']='lava'
})
assert(#stands == 2 and stands[1].x == 9.5 and stands[1].y == 64 and stands[1].score == 0)
assert(stands[2].x == 8.5 and stands[2].y == 65 and stands[2].score == 2)
assert(math.type(stands[1].y) == 'integer')
local short = {x=9,y=64,z=9,top=67,cells=roots}
assert(nativeWholeTrunkReach(short,{x=9.5,y=64,z=11.5},1.62,4.3))
assert(not nativeWholeTrunkReach(tree,{x=9.5,y=64,z=11.5},1.62,4.3))
local direct = nativeDirectTreeStands(short,stands,nil,nil,1.62,4.3)
assert(#direct==2 and direct[1].score==0 and direct[2].score==2)
local other = nativeDirectTreeStands(short,stands,{x=9,y=67,z=9},stands[1],1.62,4.3)
assert(#other==1 and other[1].x==8.5 and math.type(other[1].y)=='integer')
local lifts = nativeScaffoldStands(tree,stands,1.62,4.3,4)
assert(#lifts == 2 and lifts[1].lift < lifts[2].lift and lifts[1].stand.score == 2)
local shaft = {8,64,10,10,68,12}
assert(nativeScaffoldSoil('rooted_dirt') and not nativeScaffoldSoil('stone'))
assert(nativeClearScaffoldShaft(9,64,11,4,shaft,{['9,66,10']='spruce_log'},'spruce_log'))
assert(not nativeClearScaffoldShaft(9,64,11,4,shaft,{['9,66,10']='flowing_water'},'spruce_log'))
assert(not nativeClearScaffoldShaft(9,64,11,4,shaft,{['9,66,11']='dirt'},'spruce_log'))
local nearbyDirt={item='dirt',x=9.5,z=11.5}
local cutArea={x=8.5,z=12.5}
assert(nativeScaffoldDirtEvidence({nearbyDirt},false,cutArea)=='loose')
assert(nativeScaffoldDirtEvidence({},false,cutArea)=='unknown')
assert(nativeScaffoldDirtEvidence({nearbyDirt},true,{x=19.5,z=12.5})=='clear')
assert(nativeScaffoldDirtEvidence({nearbyDirt},false)=='loose')
do
  local soil={block='grass_block',requiresTool=false,fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
  assert(nativeOrdinarySoilCut(soil) and not nativeOrdinarySoilCut(soil,'dirt'))
  assert(nativeMiningBlockHazard(soil)==nil)
  assert(nativeScaffoldSupport(soil,true) and nativeScaffoldSupport(soil,false))
  local leaf={block='spruce_leaves',fluidAdjacent=false,fallingAbove=false}
  assert(nativeScaffoldShaftCell(leaf,2,true) and not nativeScaffoldShaftCell(leaf,1,true))
  assert(not nativeScaffoldShaftCell(leaf,2,false))
  leaf.fallingAbove=true
  assert(not nativeScaffoldShaftCell(leaf,2,true))
  soil.fluidAdjacent=nil
  assert(nativeMiningBlockHazard(soil)=='fluid beside it' and not nativeOrdinarySoilCut(soil))
  assert(not nativeScaffoldSupport(soil,true) and not nativeScaffoldSupport(soil,false))
  assert(nativeDirtPickupConfirmed(3,4) and not nativeDirtPickupConfirmed(3,5))
  assert(not nativeDirtPickupConfirmed(nil,1) and not nativeDirtPickupConfirmed(3,3))
  local digStances=nativeNearestMiningStances({{x=0,y=64,z=0,aimY=65.1},
    {x=3,y=64,z=2,aimY=65.5}}, {x=4.5,y=64,z=2.5})
  assert(digStances[1].x==3 and digStances[1].aimY==65.5)
end

do
  local tiers={wooden=true,stone=true,iron=true}
  local toolPlan=nativeMiningOptions({'iron_pickaxe','stone_pickaxe','diamond_pickaxe'},tiers)
  assert(toolPlan.allowed.stone_pickaxe and not toolPlan.allowed.wooden_pickaxe)
  assert(toolPlan.kinds[1].kind=='pickaxe' and toolPlan.kinds[1].stocked.wooden
      and table.concat(toolPlan.kinds[1].recipeTiers,',')=='stone,iron')
  local hard=nativeMiningOptions({'netherite_pickaxe','diamond_pickaxe'},tiers)
  assert(table.concat(hard.kinds[1].recipeTiers,',')=='diamond' and not hard.kinds[1].stocked.wooden)
  local available={'golden_pickaxe','wooden_pickaxe','stone_pickaxe'}
  local saved=nativePilotMiningTool(available,{stone_pickaxe=0},{stone_pickaxe={target=1}},'raw_iron')
  assert(saved.item=='stone_pickaxe' and saved.retained and saved.preferredAlternative=='')
  local fresh=nativePilotMiningTool(available,{},nil,'raw_iron')
  assert(fresh.item=='wooden_pickaxe' and fresh.preferredAlternative=='stone_pickaxe')
  assert(nativePilotMiningTool(available,{},nil,'cobblestone').preferredAlternative=='')
  local pending={block='stone',x=2}
  local tool={slot=1,item='stone_pickaxe',count=1,custom=false,damage=0,maxDamage=131}
  local bound,changed=nativeBindMiningUse(pending,1,tool)
  assert(bound and changed and pending.toolSlot==1 and pending.block=='stone' and pending.x==2)
  assert(not select(2,nativeBindMiningUse(pending,1,tool)))
  assert(not nativeConfirmMiningUse(pending,{{slot=2,item='stone_pickaxe',count=1,custom=false,damage=4,maxDamage=131}}))
  assert(not nativeConfirmMiningUse(pending,{tool}))
  tool.damage=1
  assert(nativeConfirmMiningUse(pending,{tool}))
  tool.custom=true
  assert(not nativeConfirmMiningUse(pending,{tool}))
  tool.custom=false
  assert(not nativeConfirmMiningUse({tool='stone_pickaxe',damage=0},{tool}))
  local slots={
    {item='diamond_pickaxe',slot=0,metadata={custom=false,damage=0,maxDamage=1561}},
    {item='iron_pickaxe',slot=1,metadata={custom=true,damage=0,maxDamage=250}},
    {item='stone_pickaxe',slot=2,metadata={custom=false,damage=121,maxDamage=131}},
    {item='stone_pickaxe',slot=3,metadata={custom=false,damage=3,maxDamage=131}},
    {item='wooden_pickaxe',slot=4,metadata={custom=false,damage=0,maxDamage=59}}}
  assert(nativeBestMiningTool(slots,toolPlan.allowed,16,.1)==3)
  assert(nativeBestMiningTool(slots,{iron_pickaxe=true},16,.1)==nil)
  local route={returnTo={x=28.42,y=-59,z=8.49},travel={nodes={A={x=27.50,y=-59,z=7.64}}},
    walkedSupports={['23,-60,6']=true}}
  assert(nativeRouteSupport(route,28,-60,8) and nativeRouteSupport(route,27,-60,7))
  assert(nativeRouteSupport(route,23,-60,6) and not nativeRouteSupport(route,28,-60,7))
end

assert(chooseHomesteadChore({wood=true, finish_charcoal=true, wait=true}) == 'finish_charcoal')
""" & staticRead("fixtures/portal_skills.lua") & """
assert(chooseHomesteadChore({wood=true, smelt_metals=false, wait=true}) == 'wood')
assert(chooseHomesteadChore({roads=true, wait=true}) == 'roads')
assert(chooseHomesteadChore({wait=true}) == 'wait')
local plan = nativeAvailableUpkeep({
  logs=64,logTarget=64,planks=32,plankTarget=32,torches=32,torchTarget=32,
  seedTarget=8,storedSeeds=20,matureWheat=3,emptyWheat=0,
  hasAxe=true,hasHoe=true,farmExpansionDue=true,workshopComplete=true,storageShedComplete=true,hasDropOff=true,
  upperCane=2,caneReady=true,caneReserveMet=true,metalPending=true,
})
assert(plan.farm and plan.expand_farm and plan.smelt_metals and not plan.harvest_cane and not plan.wood)
assert(nativeUrgentChore(plan,false,false)=='expand_farm')
assert(nativeUrgentChore({wood=true,storage_capacity=true},true,false)=='wood')
do
  local key=nativeUpkeepResourceKey('ordinary stock')
  local observed={stockFacts='ordinary stock',tick=12000,timberReady=true}
  local blocked={wood={state='ordinary stock',tick=11999},stage_timber={state=key,tick=11999}}
  local nextWork=nativeChoreAdmission({wood=true,farm=true},blocked,observed)
  assert(nextWork.choice=='farm' and nextWork.cooling and nextWork.resources==key)
  nextWork=nativeChoreAdmission({wood=true},blocked,observed,{choice='wait',cooling=true,resources=key})
  assert(nextWork.choice=='wait' and nextWork.keepPlan and not nextWork.stageTimber)
  observed.stockFacts='fresh ordinary stock'
  assert(nativeChoreAdmission({wood=true},blocked,observed).choice=='wood')
  assert(nativeChoreAdmission({},blocked,observed).stageTimber)
  observed.stockFacts='ordinary stock'
  observed.tick=17999
  assert(nativeChoreAdmission({wood=true},blocked,observed).choice=='wood')
  local furnace={smelt_metals={delivery='furnace-1',tick=20000}}
  local retained=nativeRetainedChore(nil,'furnace-1',furnace,12000)
  assert(retained.choice=='' and retained.rebase[1]=='smelt_metals')
  assert(nativeRetainedChore(nil,'furnace-2',furnace,12000).choice=='smelt_metals')
  assert(nativeRetainedChore('worksite_timber',nil,{},12000).choice=='stage_timber')
  assert(nativeRetainedChore('drop_off',nil,{sort_drop_off={tick=11999}},12000).choice=='')
end
local unknown = nativeAvailableUpkeep({logs=64,logTarget=64,seedTarget=8,farmExpansionDue=true,
  hasAxe=true,hasHoe=true,workshopComplete=true,storageShedComplete=true,hasDropOff=true})
assert(not unknown.farm and not unknown.expand_farm and not unknown.planks and not unknown.smelt_metals)
local oreSupply={raw_iron={count=8},raw_gold={count=2}}
local carriedOre,reservedOre={raw_iron=4,raw_gold=1},{raw_iron=4,raw_gold=3}
assert(nativeUpkeepMetalStock(oreSupply,carriedOre,reservedOre)==8)
assert(nativeUpkeepMetalStock(oreSupply,carriedOre,reservedOre,{item='raw_gold',count=2,custom=true})==8)
assert(nativeUpkeepMetalStock(oreSupply,carriedOre,reservedOre,{item='raw_gold',count=2,custom=false})==10)
local outcome=nativeChoreOutcome({completed=3,blocked=1,waits=2},'smelt_metals',nil,false,120,'a','batch04','no fuel available')
assert(outcome.metrics.completed==3 and outcome.metrics.blocked==2 and outcome.metrics.waits==2
  and outcome.metrics.lastChoice=='smelt_metals' and outcome.metrics.lastTick==120
  and not outcome.clearBlock and outcome.blocker.delivery=='batch04' and outcome.blocker.reason=='no fuel available')
outcome=nativeChoreOutcome(outcome.metrics,'harvest_cane','not_needed',true,121)
assert(outcome.clearBlock and not outcome.blocker and outcome.metrics.completed==3 and outcome.metrics.waits==3)
local rest=nativeHomesteadRest(false,'wait','loaded stock unavailable','loaded stock unavailable')
assert(rest.cycles==5 and rest.status=='loaded stock unavailable' and not rest.newReport)
rest=nativeHomesteadRest(true,'wait',nil,rest.report)
assert(rest.cycles==5 and rest.status=='waiting for crops or useful work' and rest.report==nil)
assert(nativeCharcoalShortfall({logs=4,fuel=1,charcoal=3,fuelTarget=8,furnaceKnown=true})==4)
assert(nativeCharcoalShortfall({logs=4,fuel=1,charcoal=3,fuelTarget=8,furnaceKnown=true,metalPending=true})==0)
assert(nativeFoodReserveMet(130,128,2) and not nativeFoodReserveMet(128,128,2))
assert(not nativeFoodReserveMet(nil,128,0) and nativeFoodReserveMet(nil,0,0))
assert(not nativeCaneWorkReady(100,1100) and nativeCaneWorkReady(100,2000) and nativeCaneWorkReady(100))
local penSite={x=-8,y=63,z=13}
local pen=nativePastureBlueprint(penSite,{oak_fence=31,oak_fence_gate=6,spruce_planks=10})
assert(pen.wood=='oak' and #pen.cells==38 and pen.cells[pen.chest].item=='chest')
assert(pen.entrance.z==4 and pen.cells[pen.inner].z==10 and pen.cells[pen.outer].z==5)
local penNeeds=nativePastureMaterials(pen)
assert(penNeeds[1].count==31 and penNeeds[2].count==6 and penNeeds[3].count==1
  and penNeeds[4].count==10 and penNeeds[5].count==10)
assert(nativePastureInside(pen,{x=-8,y=64,z=6},true)
  and not nativePastureInside(pen,{x=-8,y=64,z=6},false))
local penBlocks,edge={},nativePastureFootprint(penSite)
for x=edge.x0,edge.x1 do for z=edge.z0,edge.z1 do penBlocks[x..',63,'..z]='grass_block' end end
assert(nativePastureTerrain(penBlocks,penSite))
penBlocks['-8,64,10']='water'
assert(not nativePastureTerrain(penBlocks,penSite) and not nativePastureBlueprint(penSite,{stick=10}))
do
  local open=nativePastureGateSwitch(pen,pen.inner,true)
  assert(#open.gates==3 and #open.closedPeers==3 and open.gates[2].z==pen.z-3
    and open.closedPeers[2].z==pen.z-8 and open.closedPeers[2].block=='oak_fence_gate')
  assert(#nativePastureGateSwitch(pen,pen.outer,false).closedPeers==0)
  local legacy={cells=pen.cells,inner=pen.inner,outer=pen.outer}
  assert(#nativePastureGateSwitch(legacy,pen.outer,true).gates==1)
  assert(nativePastureGateSwitch(legacy,pen.chest,true)==nil)
  local aims=nativePastureGateAims(open.gates[2])
  assert(#aims==5 and aims[1].x==open.gates[2].x+.5 and aims[1].y==open.gates[2].y+.7)
  assert(nativePastureGateObservation('oak_fence_gate',{block='oak_fence_gate',open=false},false)=='gateInPosition')
  assert(nativePastureGateObservation('oak_fence_gate',{block='oak_fence_gate'},false)=='gateNeedsSwitch')
  assert(nativePastureGateObservation('oak_fence_gate',{block='spruce_fence_gate',open=false},false)=='gateChanged')
  assert(nativePasturePlacement('oak_fence','oak_fence',4,3)==true)
  assert(nativePasturePlacement('oak_fence','fern',4,4)==false)
  assert(nativePasturePlacement('oak_fence','oak_fence',4,4)==nil)
  assert(nativePasturePlacement('oak_fence','stone',4,4)==nil)
end
local floorCells={}
for x=-6,6 do for z=-6,6 do floorCells[x..',63,'..z]='stone' end end
local floorBounds={-6,63,-6,6,65,6}
local feet={x=.5,y=64,z=.5}
local reference=nativeReachablePassages(floorBounds,floorCells,feet)
local walk,complete,slices=nil,false,0
repeat
  local previous=walk and walk.head or 1
  walk,complete=nativePassageWalkStep(floorBounds,floorCells,feet,nil,nil,nil,walk)
  assert(walk.head-previous<=24)
  slices=slices+1
until complete
assert(slices>5 and walk.tail==169)
for key,node in pairs(reference) do assert(walk.reached[key] and walk.reached[key].steps==node.steps) end
local oldKey='snapshot:30:dda12af67f862ad1'
assert(nativeUpkeepResourceKey('Shared logs: 64; storage check')==oldKey and nativeUpkeepResourceKey(oldKey)==oldKey)
local pending={direction='deposit',count=4,beforeHave=5}
local recovery=nativeRecoverTransfer(pending,1)
assert(recovery.inspectContainer and recovery.moved==4 and recovery.failure=='')
assert(nativeRecoverTransfer(pending,0).failure~='')
pending.confirmed=4
assert(not nativeRecoverTransfer(pending,0).inspectContainer and nativeRecoverTransfer(pending,0).moved==4)
local barrel={block='barrel',containerSlots=27,items={}}
assert(nativeRecoveryContainer({block='barrel'},barrel))
assert(not nativeRecoveryContainer({block='chest'},barrel))
assert(not nativeRecoveryContainer({},{block='locked_chest'}))
do
  local admitted=nativeTransferAdmission('deposit',127,true)
  assert(admitted.count==64 and admitted.problem=='')
  assert(nativeTransferAdmission('withdraw',1,false).problem=='unregistered container transfer handler')
  assert(nativeTransferAdmission('withdraw',0,false).problem=='')
  local entry=nativeTransferHeader('food','bread','deposit',8,14,nil,2,true,{})
  assert(entry.schema==1 and entry.count==8 and entry.beforeHave==14 and entry.fromSlot==2 and entry.slot==nil)
  assert(entry.requirePlain==true and entry.exactMoved==false)
  local legacy=nativeTransferHeader('ordinary','bread','deposit',8,14)
  assert(legacy.exactMoved==nil and legacy.requirePlain==nil)
  entry.retryAt=nativeTransferRetryAt(35000000)
  entry.error='still waiting'
  assert(entry.retryAt==35000600 and nativeTransferGate(entry,true,35000599).issue=='still waiting')
  assert(nativeTransferGate(entry,true,35000600).action=='transferReconcile')
  assert(nativeTransferGate({schema='1'},true,35000600).action=='transferRefuse')
  assert(nativeValidTransferConfirmation(0,8) and not nativeValidTransferConfirmation(nil,8))
  assert(not nativeValidTransferConfirmation(9,8))
  local view={block='chest',containerSlots=27,items={},storageId='current'}
  assert(nativeRecoveryContainerIssue({block='chest',storageId='before'},view,true)=='the pending container was replaced')
  assert(nativeRecoveryContainerIssue({block='chest',storageId='before'},view,false)=='')
end
assert(nativeRequiredFuel(3, 200, 300) == 2)
assert(nativeRequiredFuel(3, 201, 300) == 3)
assert(nativeRequiredFuel(3, 200, 0) == nil)
do
  local fuel = nativeChooseFurnaceFuel({'coal','charcoal','oak_planks'},
    {coal=1600,charcoal=1600,oak_planks=300},{charcoal=1,oak_planks=2},3,200)
  assert(fuel.item=='charcoal' and fuel.count==1)
  fuel = nativeChooseFurnaceFuel({'coal','oak_planks'},{oak_planks=300},{},3,201)
  assert(fuel.item=='oak_planks' and fuel.count==3)
  assert(nativeChooseFurnaceFuel({'coal'},nil,{},3,200)==nil)
  local retainedFuel = nativeChooseFurnaceFuel({'coal','oak_planks'},
    {coal=1600,oak_planks=300},{coal=1,oak_planks=2},3,200,'oak_planks')
  assert(retainedFuel.item=='oak_planks' and retainedFuel.count==2)
  assert(nativeChooseFurnaceFuel({'coal'},{coal=1600},{coal=1},3,200,'oak_planks')==nil)
  local probes = nativePlayerFurnaceProbes({coal=1,oak_log=3},nil,'deepslate_iron_ore','oak_planks')
  assert(#probes.fuels==1 and probes.fuels[1]=='oak_planks')
  assert(table.concat(probes.recipeItems,','):find('deepslate_iron_ore'))
  local raw = {type='minecraft:smelting',id='raw',ingredients_complete=true,output_count=1,
    cooking_ticks=200,slots={{constraint={item='raw_iron'},candidates={'raw_iron'}}}}
  local ore = {type='minecraft:smelting',id='ore',ingredients_complete=true,output_count=1,
    cooking_ticks=200,slots={{constraint={item='iron_ore'},candidates={'iron_ore'}}}}
  local recipes = {recipes={{type='minecraft:blasting'},ore,raw}}
  local cooked,input = nativeChooseSmelting(recipes,{raw_iron=2,iron_ore=2})
  assert(cooked==raw and input=='raw_iron','prefer actual raw ore when supplies are tied')
  cooked,input = nativeChooseSmelting(recipes,{raw_iron=2,iron_ore=3})
  assert(cooked==ore and input=='iron_ore')
  cooked,input = nativeChooseSmelting(recipes,{raw_iron=2,iron_ore=3},'raw_iron')
  assert(cooked==raw and input=='raw_iron')
  assert(nativeChooseSmelting(recipes,{raw_iron=1},'deepslate_iron_ore')==nil)
  assert(nativeChooseSmelting({recipes={raw}},{})==raw)
  raw.slots[1].candidates=nil
  assert(nativeChooseSmelting({recipes={raw}},{raw_iron=9})==nil)
  assert(nativeChooseSmelting({recipes={{type='minecraft:blasting'}}},{})==nil)
end
local future = nativeFutureInputs({
  {item='crafting_table',batches=1,output_count=1,use={oak_planks=4}},
  {item='cobblestone',gather=8},
  {item='oak_planks',batches=1,output_count=4,use={oak_log=1}},
  {item='furnace',batches=1,output_count=1,use={cobblestone=8}},
  {item='chest',batches=1,output_count=1,use={oak_planks=8}}},1)
assert(future.cobblestone==0 and future.oak_planks==4 and future.oak_log==1 and future.crafting_table==nil)
""" & staticRead("fixtures/torch_crafting.lua") & staticRead("fixtures/farm_stock.lua") & """
local logChest={block='chest',containerSlots=2,items={
  {item='spruce_log',count=1,maxCount=64,custom=true},
  {item='birch_log',count=62,maxCount=64,custom=false}}}
assert(nativeOrdinaryChestRoom(logChest,'spruce_log')==false)
assert(nativeOrdinaryChestRoom(logChest,'')==true and nativeOrdinaryChestRoom(logChest,'birch_log')==true)
logChest.items[2].custom=nil
assert(nativeOrdinaryChestRoom(logChest,'birch_log')==nil)
logChest.items[2]=nil
assert(nativeOrdinaryChestRoom(logChest,'spruce_log')==true)
local farm={x0=4,x1=6,z0=4,z1=6,floorY=64}
local extent=nativeWheatGrowthScope(farm)
assert(extent.minSeeds==3 and extent.x0==-2 and extent.x1==12)
local ground={['9,64,5']='water'}
for x=7,8 do for z=4,6 do ground[x..',64,'..z]='dirt' end end
local bounds={-2,64,-2,12,66,12}
local grown=nativeWheatGrowth(bounds,ground,farm,{},6,true,{x=4,z=5})
assert(grown.irrigated and grown.x1==8 and #grown.cells==6 and not grown.separate)
local claimed=nativeWheatGrowth(bounds,ground,farm,{{x=7,z=4}},6,true,{x=4,z=5})
assert(claimed.blocked and #claimed.cells==0)
assert(#nativeWheatGrowth(bounds,ground,farm,{},3,false,{x=4,z=5}).cells==3)
local away={}
for x=-2,0 do for z=-2,0 do away[x..',64,'..z]='grass_block' end end
local second=nativeWheatGrowth(bounds,away,farm,{},9,true,{x=4,z=5})
assert(second.separate and second.x0==-2 and second.z0==-2 and #second.cells==9)
assert(nativeRemainingHeat(3, 200, 37, 11, 300) == 252)
assert(nativeRemainingHeat(3, 200, 37, 800, 0) == 0)

local tier, kind = nativeToolTier('iron_pickaxe')
assert(tier == 'iron' and kind == 'pickaxe' and not nativeToolTier('ordinary_axe'))
local custom = {damage=1,maxDamage=1561,custom=true}
local worn = {damage=244,maxDamage=250,custom=false}
local healthy = {damage=1,maxDamage=59,custom=false}
assert(nativeToolCondition(custom,16,.1) == 'custom')
assert(nativeToolCondition(worn,16,.1) == 'worn')
assert(nativeToolCondition({damage=12,maxDamage=59},16,.1) == 'unknown')
local tools = {{item='diamond_axe',slot=0,metadata=custom},
  {item='iron_axe',slot=2,metadata=worn},{item='wooden_axe',slot=9,metadata=healthy}}
assert(nativeBestCarriedTool(tools,'axe',16,.1) == 9)
assert(nativeBestCarriedTool(tools,'shovel',16,.1) == nil)
do
  local plan=nativeToolUpkeepPlan(tools,'axe',{wooden=true,iron=true},16,.1,false)
  assert(plan.condition=='healthy' and plan.arrangement.source==9 and plan.arrangement.hotbar==0)
  assert(plan.retireSlot==0 and plan.spareSlot==nil and plan.healthyCount==1)
  assert(nativeToolUpkeepNeed(plan,true,nil,1)=='store retired')
  assert(nativeToolUpkeepNeed(plan,false,nil,1)=='')
  plan=nativeToolUpkeepPlan(tools,'axe',{wooden=true,iron=true},16,.1,true)
  assert(plan.retireSlot==2)
  local copies={{item='stone_axe',slot=6,metadata={damage=0,maxDamage=131,custom=false}},tools[3]}
  plan=nativeToolUpkeepPlan(copies,'axe',{stone=true,wooden=true},16,.1,false)
  assert(plan.spareSlot==6 and plan.healthyCount==2)
  local unknown=nativeToolUpkeepPlan({{item='stone_axe',slot=6}},'axe',{stone=true},16,.1,false)
  assert(nativeToolUpkeepNeed(unknown,true,0,1)=='verify carried durability')
end
local spare,slot = nativeBestStoredTool({
  {item='iron_axe',slot=0,damage=0,maxDamage=250,custom=true},
  {item='iron_axe',slot=1,damage=245,maxDamage=250,custom=false},
  {item='iron_axe',slot=2,damage=5,maxDamage=250,custom=false},
  {item='diamond_axe',slot=3,damage=0,maxDamage=1561,custom=false},
  {item='iron_axe',slot=4,damage=1,maxDamage=250,custom=false}},
  {iron_axe=true,diamond_axe=true},16,.1)
assert(spare=='iron_axe' and slot==4)
local spares = nativeStoredSpares({
  {item='iron_axe',damage=0,maxDamage=250,custom=true,count=1},
  {item='iron_axe',damage=0,maxDamage=250,custom=false,count=1},
  {item='stone_axe',damage=5,maxDamage=131,custom=false,count=1},
  {item='diamond_axe',damage=0,maxDamage=1561,custom=false,count=1}},
  {axe=3},{iron=true,stone=true},16,.1)
assert(spares.axe==1)
assert(nativeStoredSpares({{item='iron_axe',damage=0,maxDamage=250,count=1}},
  {axe=3},{iron=true},16,.1)==nil)
assert(nativeHarvestSlot({{item='diamond_axe',slot=0,damage=1,maxDamage=1561,custom=true},
  {item='iron_axe',slot=2,damage=244,maxDamage=250,custom=false}},'axe') == 2)
assert(nativeHarvestSlot({{item='diamond_axe',slot=0,damage=1,maxDamage=1561,custom=true}},'axe') == 1)
assert(nativeEmptyHotbarSlot({{item='oak_log'}}) == nil)
do
  local own=nativeCarriedStock({
    {item='iron_ingot',count=2,metadata={custom=false}},
    {item='iron_ingot',count=4,metadata={custom=true}},
    {item='oak_planks',count=8}})
  assert(own.counts.iron_ingot==2 and not own.unverified.iron_ingot)
  assert(own.counts.oak_planks==0 and own.unverified.oak_planks)
  local source={iron_ingot={carried=2,stored=7,retained=4}}
  assert(nativeRecipeStockBudget(source,nativeRecipeReserveMode('craft',false)).iron_ingot==5)
  assert(nativeRecipeStockBudget(source,nativeRecipeReserveMode('other',false)).iron_ingot==7)
  assert(nativeRecipeStockBudget(source,nativeRecipeReserveMode('other',true)).iron_ingot==5)
  assert(nativeWorkingStockFloor('torch')==4 and nativeWorkingStockFloor('dirt')==8 and nativeWorkingStockFloor('lantern')==0)
  local posts={{fence='oak_fence',relocation={recovery={torch=3,fence=2}}},{fence='spruce_fence',relocation={recovery={torch=1,fence=4}}}}
  assert(nativeCarriedStockFloor('torch',{posts=posts})==4)
  assert(nativeCarriedStockFloor('torch',{posts=posts,spendWorking=true,outstanding=2})==3)
  assert(nativeCarriedStockFloor('spruce_fence',{posts=posts})==4)
  assert(nativeCarriedStockFloor('chest',{expansion={phase='planned'}})==1)
  assert(nativeCarriedStockFloor('chest',{expansion={phase='placed'}})==0)
  assert(nativeCarriedStockFloor('cooked_beef',{meals='cooked_beef'})==8)
  assert(nativeCarriedStockFloor('sugar_cane',{cane={beforeHave=2,expected=8,stored=3}})==7)
  assert(nativeCarriedStockFloor('cobblestone',{stone=true,carried=16,shifting={item='cobblestone',collected=20,stored=1}})==16)
  assert(nativeCarriedStockFloor('iron_ingot',{shifting={item='iron_ingot',baseline=1,collected=7,stored=4},workshop=6})==6)
  local tools={{slot=0,item='iron_axe',metadata={custom=false,damage=0,maxDamage=250}},
    {slot=1,item='stone_axe',metadata={custom=false,damage=0,maxDamage=131}},
    {slot=2,item='golden_apple'}}
  assert(nativeBestWorkingTool(tools,'iron_axe',2,.1) and not nativeBestWorkingTool(tools,'stone_axe',2,.1))
  assert(not nativeBestWorkingTool(tools,'golden_apple',2,.1))
  local torchStock={torch={carried=3,stored=0,retained=2}}
  assert(nativeRecipeStockBudget(torchStock,'reserveCombined').torch==1)
  torchStock.torch.carried=2
  assert(nativeRecipeStockBudget(torchStock,'reserveCombined').torch==0)
end
do
  local rows={
    {id=1,kind='craft',status='working',toolPreparation={reserve={iron_ingot=4}},
      outputs={{item='iron_ingot',count=5,delivered=2},{item='lever',count=1,ingredientReserve={iron_ingot=1}},
        {item='iron_ingot',count=10,unsupported='no recipe'}}},
    {id=2,kind='portal',status='parked',materials={iron_ingot={baseline=2,needed=6,used=3}},
      materialCraft={ingredientReserve={iron_ingot=3}}},
    {id=3,kind='craft',status='parked',toolPreparation={reserve={iron_ingot=2}},
      outputs={{item='iron_ingot',count=5}}}}
  assert(nativeRequestStockOutstanding(rows,'iron_ingot',4,true)==17)
  assert(nativeRequestStockOutstanding(rows,'iron_ingot',4,false)==13)
  assert(nativeRequestStockOutstanding(rows,'iron_ingot',4,true,2)==10)
  assert(nativeRequestStockOutstanding(rows,'iron_ingot',4,true,nil,'request:1')==13)
  local mine={id=5,kind='mine_ore',status='blocked',original={raw_iron=2},preexisting={raw_iron=1},
    yield={raw_iron=6},stored={raw_iron=3},active={baseline={raw_iron=0}}}
  assert(nativeRequestStockOutstanding({mine},'raw_iron',9,true)==9)
  mine.active=nil
  assert(nativeRequestStockOutstanding({mine},'raw_iron',9,true)==6)
  local wood={kind='wood',status='working',wood={original={spruce_log=2},yield={spruce_log=6},stored={spruce_log=4}}}
  assert(nativeRequestStockOutstanding({wood},'spruce_log',9,true)==4)
  local chests={kind='place_chests',status='queued',count=4,chestConsumed=2}
  assert(nativeRequestStockOutstanding({chests},'chest',0,true)==2)
  chests.toolPreparation={reserve={chest=1}}
  assert(nativeRequestStockOutstanding({chests},'chest',0,true,nil,'request:nil')==2)
end
do
  local stock={}
  for slot=0,8 do stock[#stock+1]={slot=slot,item='chest',maxDamage=0,custom=true} end
  stock[#stock+1]={slot=12,item='minecraft:chest',count=2,maxDamage=0,custom=false}
  assert(nativeOrdinaryHotbarPlan(stock,'chest').slot==-1)
  stock[9]={slot=8,item='stone_axe',count=1,damage=2,maxDamage=131,custom=false}
  local toolSwap=nativeOrdinaryHotbarPlan(stock,'chest')
  assert(toolSwap.source==12 and toolSwap.slot==8 and toolSwap.count==2)
  stock[8]={slot=7,item='stick',count=4,maxDamage=0,custom=false}
  assert(nativeOrdinaryHotbarPlan(stock,'chest').slot==7)
  stock[9]={slot=8,item='stick',maxDamage=0,custom=false}
  local plan=nativeOrdinaryHotbarPlan(stock,'chest')
  assert(plan.source==12 and plan.slot==8 and plan.count==2 and plan.issue=='')
  assert(nativeOrdinaryHotbarPlan(stock,'chest',{[0]=true}).source==-1)
  table.remove(stock,2)
  assert(nativeOrdinaryHotbarPlan(stock,'chest').slot==1)
  assert(nativeOrdinaryHotbarPlan(nil,'chest').slot==-1)
  local slots={{slot=12,matching=true},{slot=10,matching=true}}
  for slot=0,8 do slots[#slots+1]={slot=slot,retained=slot~=4} end
  local swap=nativePatternHotbarSwap(slots)
  assert(swap.source==12 and swap.hotbar==4)
  slots[7].retained=true
  assert(not nativePatternHotbarSwap(slots))
  table.remove(slots,7)
  swap=nativePatternHotbarSwap(slots)
  assert(swap.source==12 and swap.hotbar==4)
  assert(nativeCapacityChestFloor(4,5,3)==1)
  local chest={block='chest',containerSlots=27}
  local placement={beforeChests=3,beforePlain=2}
  assert(nativeCapacityChestReceipt(placement,chest,true,2,1)=='wpConfirmed')
  assert(nativeCapacityChestReceipt(placement,chest,true,2,2)=='wpUnknown')
  assert(nativeCapacityChestReceipt(placement,{block='snow'},false,3,2)=='wpUnchanged')
  assert(nativeCapacityChestReceipt({beforeChests=3},chest,true,2)=='wpConfirmed')
  local expansion={category='food',building='home',x=2,y=65,z=4,phase='planned',chestTarget=3,
    attempts=1,extension='preserve'}
  local key=nativeCapacityChestKey(expansion)
  assert(key=='capacity food@2,65,4' and nativeCapacityChestReserve(2,0,1,3)==3)
  assert(not nativeStartCapacityChest(expansion,{x=3,y=65,z=4},3,0))
  local batch=nativeFurnishPlan({},nil,key,'chest',1,2,3,0).receipt
  local other=nativeFurnishPlan({},nil,key,'torch',1,2,3,0).receipt
  assert(nativeCapacityFurnishAvailable(batch,key) and not nativeCapacityFurnishAvailable(other,key))
  assert(nativeCapacityFurnishReady(batch,batch,key,3,2,expansion))
  assert(not nativeCapacityFurnishReady(other,batch,key,3,2,expansion))
  assert(nativeStartCapacityChest(expansion,{x=3,y=65,z=4},3,2))
  assert(expansion.schema==1 and expansion.phase=='placing' and expansion.stand.x==3)
  assert(nativeVerifyCapacityChest(expansion,3,2,1,1))
  assert(not nativeVerifyCapacityChest(expansion,3,1,1,1) and not nativeVerifyCapacityChest(expansion,3,2,1,2))
  assert(nativeCapacityChestFloor(3,3,2,1,2)==2)
  local retained={}
  for k,v in pairs(expansion) do retained[k]=v end
  assert(nativeSameCapacityChestPlan(expansion,retained))
  retained.x=4
  assert(not nativeSameCapacityChestPlan(expansion,retained))
  assert(not nativeSettleCapacityChest(expansion,'wpUnknown') and expansion.beforePlain==2)
  assert(nativeSettleCapacityChest(expansion,'wpUnchanged') and expansion.attempts==1)
  assert(expansion.phase=='planned' and not expansion.beforeChests)
  assert(nativeStartCapacityChest(expansion,{x=3,y=65,z=4},3,2))
  assert(nativeSettleCapacityChest(expansion,'wpConfirmed') and expansion.phase=='placed')
  assert(not expansion.beforePlain and not expansion.attempts and expansion.extension=='preserve')
  local custody={{kind='place_chests',status='working',count=2,chestConsumed=1,
    chestBaseline=2,chestPlainBaseline=1}}
  local furnishing=nativeFurnishPlan(custody,nil,'room','chest',1,2,3,1)
  assert(furnishing.changed and furnishing.floor==3 and furnishing.ordinaryFloor==2 and furnishing.enough==0)
  local resumed=nativeFurnishPlan(custody,furnishing.receipt,'room','chest',1,3,4,1)
  assert(not resumed.changed and resumed.receipt.plain==2 and resumed.enough==1)
  local target,held=nativeFurnishTarget(1,4,resumed.enough,0,0,3)
  assert(target==4 and held==2)
  local receipt={}
  for key,value in pairs(resumed.receipt) do receipt[key]=value end
  receipt.extension='preserve'
  assert(not nativeSettleFurnishStock(receipt,resumed.receipt,2,4,2,1,0,1,0,1))
  assert(not receipt.ordinaryHeld and receipt.extension=='preserve')
  assert(not nativeFinishFurnishStock(receipt,'room','torch'))
  assert(nativeFurnishPlacementFloor(receipt,resumed.receipt,'room','chest',3)==3)
  assert(nativeSettleFurnishStock(receipt,resumed.receipt,3,4,2,1,0,1,0,1)==4)
  assert(receipt.ordinaryHeld==2 and receipt.reserve==1 and receipt.extension=='preserve')
  local expected={}
  for key,value in pairs(receipt) do expected[key]=value end
  assert(nativeFurnishPlacementFloor(receipt,expected,'room','chest',3)==4)
  receipt.key='other'
  assert(not nativeFurnishPlacementFloor(receipt,expected,'room','chest',3))
  assert(not nativeFurnishPlacementLeft(receipt,expected,'room','chest') and receipt.left==1)
  receipt.key='room'
  assert(not nativeFurnishPlacementLeft(receipt,expected,'room','torch') and receipt.left==1)
  assert(nativeFurnishPlacementLeft(receipt,expected,'room','chest')==0)
  assert(receipt.left==0 and receipt.extension=='preserve')
  assert(not nativeFurnishPlacementLeft(receipt,expected,'room','chest'))
  assert(nativeFreeInventorySlots({{slot=0},{slot=0},{slot=9},{slot=40}})==34)
  assert(nativeFreeInventorySlots({{item='oak_log'}})==nil)
end
local yield = nativeHarvestDelivery({oak_log=3}, {oak_log=8,spruce_log=9}, {oak_log=2}, {item='oak_log',count=4})
assert(yield.oak_log==4 and not yield.spruce_log)
local mixed = nativeHarvestDelivery({oak_log=3}, {oak_log=4,spruce_log=9,stripped_oak_log=8}, {}, {item='logs',count=4})
assert(mixed.oak_log==1 and mixed.spruce_log==3 and not mixed.stripped_oak_log)
local shortfall = nativeHarvestDelivery({oak_log=3}, {oak_log=3}, {oak_log=2}, {item='oak_log',count=4})
assert(shortfall.oak_log==2)

local categories = nativeStorageGroups({{item='wheat'}, {item='cooked_beef'},
  {item='wheat'}, {item='redstone'}, {item='spruce_fence_gate'}, {item='nautilus_shell'}})
assert(table.concat(categories.food,' ') == 'cooked_beef wheat')
assert(table.concat(categories.metals,' ') == 'redstone' and categories.wood[1] == 'spruce_fence_gate')
assert(not nativeStockCategory('nautilus_shell') and nativeStockCategory('stone_pickaxe') == 'tools')
do
  local lines=nativeLabelLines('stone','Stone & Building')
  local blank={'','','',''}
  assert(#lines==4 and lines[1]=='Stone &' and lines[2]=='Building')
  assert(nativeLabelState({front=blank},'stone','Stone & Building')=='labelUnknown')
  assert(nativeLabelState({front=blank,back=blank},'stone','Stone & Building')=='labelEmpty')
  assert(nativeLabelState({front=blank,back=lines},'stone','Stone & Building')=='labelExact')
  assert(nativeLabelState({front={'Extra stone','for the bridge','',''},back=blank},'stone','Stone & Building')=='labelCustom')
  assert(nativeLabelState({front=blank,back={'Family papers','','',''}},'stone','Stone & Building')=='labelOther')
end
local bulk=nativeBulkBatches({{item='cobblestone',slot=0,count=64,custom=false},
  {item='cobblestone',slot=1,count=64,custom=false},{item='cobblestone',slot=2,count=64,custom=true},
  {item='stone',slot=3,count=32,custom=false},{item='stone',slot=4,count=64},
  {item='wheat',slot=5,count=64,custom=false}})
assert(#bulk==2 and bulk[1].item=='cobblestone' and bulk[1].count==128 and bulk[2].count==32)
do
  local source,target,alternate={x=1,y=64,z=0},{x=5,y=64,z=0},{x=7,y=64,z=0}
  local batch={item='stone',count=64,collected=0,stored=0,source=source,target=target}
  local receipt={item='stone',direction='withdraw',target=source,payload={before=0}}
  assert(not nativeConfirmedMovement(batch,receipt,65))
  local part=nativeConfirmedMovement(batch,receipt,32)
  assert(part.collected==32 and part.stored==0)
  batch.collected=part.collected
  assert(nativeConfirmedMovement(batch,receipt,32).collected==32)
  assert(not nativeConfirmedMovement(batch,receipt,8))
  receipt.direction='deposit'
  assert(not nativeConfirmedMovement(batch,receipt,10))
  receipt.target=alternate
  assert(not nativeConfirmedMovement(batch,receipt,10))
  batch.purpose='drop_off'
  batch.target=nil
  assert(not nativeConfirmedMovement(batch,receipt,33))
  assert(nativeConfirmedMovement(batch,receipt,10).stored==10)
  batch.stored,receipt.payload.before=10,10
  receipt.target=target
  assert(nativeConfirmedMovement(batch,receipt,22).stored==32)
end
assert(nativeDropOffCategory({item='bread',slot=9,custom=false}) == 'food')
do
  local chest={block='chest',containerSlots=1,items={{item='raw_iron',slot=0,count=12,maxCount=64,custom=false}}}
  assert(nativeStorageCapacityFull('metals',chest,'raw_iron')==false)
  assert(nativeStorageCapacityFull('metals',chest,'raw_gold')==true)
  local full,sortable=nativeStorageCapacityFull('inbox',chest)
  assert(full==false and sortable and nativeReachedStorageCapacity(true,full,sortable).sortable)
  chest.items[1].custom=true
  assert(nativeStorageCapacityFull('inbox',chest)==true)
  assert(nativeStorageCapacityFull('metals',chest,'raw_iron')==true)
  chest.items[1].custom=nil
  assert(nativeStorageCapacityFull('metals',chest,'raw_iron')==nil)
  assert(not nativeReachedStorageCapacity(true,nil,false).available)
  assert(not nativeReachedStorageCapacity(false,false,false).available)
  assert(nativeSameStorageCapacitySource(nil,nil))
  assert(nativeSameStorageCapacitySource({x=2,y=65,z=4,item='raw_iron'},{x=2,y=65,z=4,item='raw_iron'}))
  assert(not nativeSameStorageCapacitySource({x=2,y=65,z=4,item='raw_iron'},{x=2,y=65,z=4,item='raw_gold'}))
end
do
  local source={x=4,y=64,z=-1}
  local wallet={acquired=1,paid={emerald=2},funds={emerald=3},
    fundSlots={emerald={['2']=2,['3']=1}},fundOrigins={{target=source,count=3}}}
  local payment=nativeConfirmTradeDebit(wallet,{{item='emerald',slot=2,count=3},{item='paper',slot=5,count=1}},1)
  assert(payment.issue=='' and payment.acquired==2 and payment.paid.emerald==5 and payment.paid.paper==1)
  assert(payment.funds.emerald==1 and payment.fundSlots.emerald['2']==0 and payment.fundSlots.emerald['3']==1)
  assert(payment.origins[1].count==1 and payment.origins[1].target.z==-1)
  assert(wallet.funds.emerald==3 and wallet.fundOrigins[1].count==3)
  wallet.fundOrigins[1].count=1
  assert(nativeConfirmTradeDebit(wallet,{{item='emerald',slot=2,count=3}},1).issue=='the currency source changed')
  local unowned=nativeConfirmTradeDebit({acquired=0},{{item='wheat',slot=5,count=8}},1)
  assert(unowned.issue=='' and unowned.paid.wheat==8 and unowned.funds==nil and unowned.origins==nil)
  local refund=nativeConfirmCurrencyTransfer('deposit',3,3,2,3,3)
  assert(refund.issue=='' and refund.balance==1 and refund.slotCount==1)
  assert(nativeConfirmCurrencyTransfer('deposit',1,3,2,1,3).balance==1)
  assert(nativeConfirmCurrencyTransfer('deposit',3,3,2,2,3).issue~='')
  local observed={{item='emerald',slot=5,count=5,custom=false}}
  local funded=nativeConfirmTradeFunding(observed,{['5']=2},{['5']=1},3,4,true)
  assert(funded.recordOrigin and funded.slots['5']==4)
  assert(not nativeConfirmTradeFunding(observed,{['5']=2},{['5']=1},3,4,false).recordOrigin)
  assert(not nativeConfirmTradeFunding(observed,{['5']=2},{['5']=1},4,4,true))
end
local left,right={x=0,y=64,z=0},{x=1,y=64,z=0}
assert(nativeJoinedChests({containerSlots=54,chestPeer=right},{containerSlots=54,chestPeer=left},left,right))
assert(not nativeJoinedChests({containerSlots=54,chestPeer=right},{containerSlots=27},left,right))
assert(not nativeJoinedChests({containerSlots=54,chestPeer=left},{containerSlots=54,chestPeer=left},left,right))
assert(not nativeDropOffCategory({item='bread',slot=9,custom=true}))
assert(not nativeDropOffCategory({item='bread',slot=9}))
assert(nativeClosestStorageGroup({wood=false, food=3, stone=3}) == 'food')
assert(nativeClosestStorageGroup({wood=false, food=false}) == 'food')
local foodChest={x=3,y=64,z=1,storageId='00000000-0000-4000-8000-000000000010'}
local foodStack={slot=0,item='bread',count='12',maxCount=64,custom=false,food=true}
local foodView={block='chest',storageId=foodChest.storageId,exactStackTransfer=true,
  containerSlots=27,containerProtected=false,items={foodStack}}
assert(nativeFoodSlots(foodChest,foodView)==nil and nativeFoodCarry({foodStack},'bread',12)==nil)
foodStack.count=12
assert(nativeFoodSlots(foodChest,foodView)[0].count==12 and nativeFoodCarry({foodStack},'bread',12)==0)
local supplies = nativeIngredientCensus({{x=35,y=64,z=0,items={iron_ingot=7}},
  {x=5,y=64,z=0,items={oak_planks=4}}, {x=1,y=64,z=0,items={iron_ingot=2}}}, {x=.5,y=64,z=.5})
assert(supplies.iron_ingot.count==9 and supplies.iron_ingot.chests[1].x==1)
assert(supplies.iron_ingot.chests[2].x==35 and supplies.iron_ingot.chests[2].count==7)
assert(supplies.oak_planks.count==4 and #supplies.oak_planks.chests==1)
local unreachable={x=35,y=64,z=0}
assert(nativeExcludeIngredientSource(supplies,unreachable))
assert(supplies.iron_ingot.count==2 and supplies.iron_ingot.chests[2].count==0)
assert(supplies.oak_planks.count==4 and not nativeExcludeIngredientSource(supplies,unreachable))
local withdrawal = nativeOrdinaryWithdrawals({{item='chest',slot=0,count=5,custom=true},
  {item='chest',slot=1,count=1,custom=false},{item='chest',slot=2,count=3,custom=false},
  {item='chest',slot=3,count=10}},'chest',3)
assert(#withdrawal==2 and withdrawal[1].slot==1 and withdrawal[1].count==1)
assert(withdrawal[2].slot==2 and withdrawal[2].count==2)
local retained, keep = nativeOrdinaryWithdrawals({{item='cobblestone',slot=0,count=8,custom=true},
  {item='cobblestone',slot=1,count=2,custom=false}},'cobblestone',3,4)
assert(#retained==0 and keep==2)
local surplus, remaining = nativeOrdinaryWithdrawals({{item='cobblestone',slot=2,count=6,custom=false}},
  'cobblestone',3,keep)
assert(#surplus==1 and surplus[1].count==3 and surplus[1].held==2 and remaining==0)
local buildingLedger={baseline=4,fetched=3,mined=7,used=2}
assert(nativeStructureSupplyRead(buildingLedger,10,9).deficit==3)
assert(nativeStructureSupplyRead(buildingLedger,14,9).deficit==1)
assert(nativeStructureSupplyRead(buildingLedger,3,9).reason=='the original carried building stock changed')
assert(nativeStructureSupplyRead(buildingLedger,nil,9).deficit==nil)
assert(nativeStructureQuarryState(nil)=='noQuarry')
assert(nativeStructureQuarryState({returned=true,step={}})=='returnedQuarry')
local exhaustedQuarry={trip={exhausted=true,returned=true},step={}}
assert(nativeStructureQuarryState(exhaustedQuarry)=='exhaustedQuarry')
exhaustedQuarry.step.cut={stage='pickup'}
assert(nativeStructureQuarryState(exhaustedQuarry)=='resumeQuarry')
assert(nativeStructureQuarryPlan('cobblestone',true,0,0).action=='suppliesReady')
assert(nativeStructureQuarryPlan('cobblestone',true,2,0).action=='quarrySearchExhausted')
assert(nativeStructureQuarryPlan('oak_planks',false,2,0).action=='ordinaryStockNeeded')
assert(nativeStructureQuarryPlan('cobblestone',false,2,1,5).action=='quarryMore')
assert(nativeStructureQuarryPlan('cobblestone',false,5,1,5).reason:find('not confirmed'))
assert(nativeStructureQuarryPlan('cobblestone',false,2,2,5).reason:find('more exposed stone'))
local structureGround={}
for x=-2,2 do for z=-2,2 do structureGround[x..',63,'..z]='grass_block' end end
structureGround['1,64,0']='water'
local stances=nativeStructureStances({-2,63,-2,2,67,2},structureGround,
  {x=0,y=64,z=0},{x=-0.5,y=64,z=0.5},1.27,4.5)
assert(#stances>0 and stances[1].x==-0.5 and stances[1].y==64 and stances[1].z==0.5)
for _,stand in ipairs(stances) do
  assert(not bodyOverlaps(stand.x,stand.y,stand.z,0,64,0))
  assert(stand.x~=1.5 or stand.z~=0.5)
end
assert(nativeQuantityLabel('minecraft:shears',1)=='a pair of shears')
assert(nativeQuantityLabel('minecraft:shears',2)=='2 pairs of shears')
local result,blocker,outcome = nativeCraftOutcome({
  {item='shears',count=2,delivered=2,destination={x=12,y=64,z=-9}},
  {item='iron_pickaxe',count=1,delivered=0,blocked='missing ingredients',missing={{label='iron ingot',count=3}}},
},'Tool Order')
assert(result=='blocked' and blocker=='missing ingredients')
assert(outcome=='your 2 pairs of shears are in the chest labeled Tool Order at 12, 64, -9; for an iron pickaxe I still need iron ingot ×3.')
result,blocker,outcome = nativeCraftOutcome({{item='chest',count=1,delivered=1}})
assert(result=='done' and blocker==nil and outcome:find('has no chest position',1,true))
do
  local output={count=3,delivered=1,craftTarget=5,planDelivered=0,plainBaseline=1}
  local next=nativeCraftOutputWindow(output,5,2)
  assert(next.ordinary and next.retained==1 and next.needed==1 and next.deliverable==1)
  assert(nativeCraftOutputWindow(output,5)==nil)
  output.plainBaseline=nil
  next=nativeCraftOutputWindow(output,3)
  assert(not next.ordinary and next.retained==2 and next.needed==1 and next.deliverable==1)
end
do
  local work={cancelRequested=true,retryClock=54000,recipient='original',uncheckedExtension={exact=true}}
  local progress={moved=3,freedSlots=1}
  local notice=nativeCommitFoodTurn(work,false,true,'the slot changed',progress,820)
  assert(work.status=='parked' and notice:find('the slot changed',1,true) and work.blockedAt==820 and work.retryAt==1420)
  assert(work.error=='the slot changed' and work.retryClock==54000 and work.uncheckedExtension.exact)
  notice=nativeCommitFoodTurn(work,true,true,nil,progress,840)
  assert(work.status=='parked' and work.blockedAt==nil and work.retryAt==nil and work.error==nil)
  assert(nativeCommitFoodTurn(work,true,true,nil,progress,840)==nil and work.recipient=='original')
  notice=nativeCommitFoodTurn(work,true,false,nil,progress,850)
  assert(work.status=='cancelled' and notice:find('1 chest slot.',1,true) and notice:find('cancelled',1,true))
end
local orders={
  {id=1,kind='road',status='queued'},
  {id=2,kind='craft',status='blocked',retryAt=31000001},
  {id=3,kind='consolidate_food',status='parked',retryAt=31000002},
  {id=4,kind='wood',status='parked',retryAt=0}
}
local interrupted={handler='food_consolidation',payload={id=3}}
assert(nativeReadyRequest(orders,interrupted,31000000)==orders[1])
assert(nativeReadyRequest(orders,interrupted,31000001)==orders[2])
assert(nativeReadyRequest(orders,interrupted,31000002)==orders[3])
assert(nativeReadyRequest(orders,{handler='other',payload={id=3}},31000002)==orders[2])
assert(nativeRecoveringFood(orders[3],interrupted) and not nativeRecoveringFood(orders[4],interrupted))
assert(nativeReadyRequest({{id=4,kind='wood',status='parked'}},nil,10)==nil)
local function food(slot, item, count, custom)
  return {slot=slot,item=item,count=count,maxCount=64,custom=custom,food=true}
end
local first={x=1,y=64,z=2,storageId='11111111-1111-4111-8111-111111111111'}
local second={x=12,y=64,z=2,storageId='22222222-2222-4222-8222-222222222222'}
local survey = {
  {point=first,block='chest',
    slots={[0]=food(0,'bread',12,false),[1]=food(1,'bread',13,false),[2]=food(2,'apple',1,true)}},
  {point=second,block='trapped_chest',slots={[5]=food(5,'bread',54,false),[6]=food(6,'apple',8,false)}}
}
local merges = nativeFoodMergePlans(survey, 8)
local plan = merges[1]
assert(#merges == 1 and plan.loan.item == 'bread' and plan.loan.count == 10 and plan.loan.sequence == 8)
assert(plan.sourceView == 1 and plan.loan.sourceSlot == 0 and plan.loan.source.storageId == first.storageId)
assert(plan.targetView == 2 and plan.loan.targetSlot == 5 and plan.loan.target.storageId == second.storageId)
assert(plan.loan.targetBlock == 'trapped_chest' and plan.loan.maxCount == 64)
nativeConfirmFoodMergeView(survey,plan)
assert(survey[1].slots[0].count == 2 and survey[2].slots[5].count == 64)
assert(survey[1].slots[2].custom and survey[2].slots[6].count == 8)
assert(#nativeFoodMergePlans({{point=first,block='chest',slots={[0]=food(0,'bread',12,false),
  [1]=food(1,'bread',54,false)}}}, 8) == 0)
assert((function()
  local source={block='chest',items={
    {slot=0,item='oak_log',count=64,custom=true},{slot=3,item='oak_log',count=8,custom=false}}}
  local timber={item='oak_log',count=12,target=second}
  local planned=nativeWorksiteWithdrawal(source,timber,true)
  assert(planned.slot==3 and planned.count==8 and not nativeWorksiteWithdrawal(source,timber,false))
  timber.slot=planned.slot
  assert(not nativeWorksiteSourceIssue(source,source,timber,8,true))
  assert(nativeWorksiteSourceIssue(source,{items=source.items,chestPeer=second},timber,8,true)=='the timber source changed')
  assert(nativeWorksiteSourceIssue(source,source,timber,9,true)=='the ordinary timber slot changed')
  assert(nativeWorksiteSourceIssue(source,source,timber,8,false)=='other timber work changed')
  return true
end)())
""" & staticRead("fixtures/placement_verification.lua") & """
local gold = {constraint={item='minecraft:gold_ingot'}, candidates={'minecraft:gold_ingot'}}
local dust = {constraint={item='minecraft:redstone'}, candidates={'minecraft:redstone'}}
local recipe = {id='minecraft:clock',type='minecraft:crafting',ingredients_complete=true,
  output_count=1,requires_crafting_table=true,slots={[2]=gold,[4]=gold,[5]=dust,[6]=gold,[8]=gold}}
local plan = nativeCraftPlan(recipe, 2, {gold_ingot=8,redstone=1}, true, 'clock')
assert(plan.table and plan.batches == 2 and plan.recipe == 'minecraft:clock')
assert(plan.use.gold_ingot == 8 and plan.use.redstone == 1 and not plan.incomplete)
assert(#plan.missing == 1 and plan.missing[1].accepted.redstone and plan.missing[1].count == 1)
local groups = nativeCraftIngredients(recipe, true)
assert(#groups == 2 and groups[1].per == 4 and groups[1].accepted.gold_ingot and not groups[1].unknown)
local milk = {constraint={item='minecraft:milk_bucket'}, candidates={'minecraft:milk_bucket'},
  remainders={['minecraft:milk_bucket']='minecraft:bucket'}}
local observedCake = {id='minecraft:cake',type='minecraft:crafting',ingredients_complete=true,output_count=1,slots={milk}}
assert(nativeCraftIngredients(observedCake, true)[1].remainders.milk_bucket == 'bucket')
assert(nativeCraftPlan(observedCake, 1, {milk_bucket=1}, true, 'cake').remainders.bucket)
local tag = {constraint={tag='minecraft:planks'}}
recipe.slots = {tag}
assert(nativeCraftPlan(recipe, 1, {oak_planks=4}, true, 'crafting_table').incomplete)
tag.candidates = {'minecraft:spruce_planks','minecraft:oak_planks'}
local supplied = nativeCraftPlan(recipe, 3, {spruce_planks=1,oak_planks=2}, true, 'crafting_table')
assert(supplied.use.oak_planks == 2 and supplied.use.spruce_planks == 1 and #supplied.missing == 0)
local other = {id='minecraft:alt',type='minecraft:crafting',ingredients_complete=true,
  output_count=1,slots={tag}}
local observed = {complete=true,recipes={recipe,other}}
local selected = nativeChooseRecipe(observed, 3, {spruce_planks=1,oak_planks=2}, 'crafting_table', true, other.id)
assert(selected.source == other and selected.use.oak_planks == 2)
local noRecipe, reason, permanent = nativeChooseRecipe({complete=false,recipes={recipe}}, 4, {}, 'crafting_table', true)
assert(not noRecipe and reason == 'has more recipe data than I could read' and not permanent)
local probes = nativeRecipeCandidates({stripped_spruce_log=3, oak_planks=1}, true)
assert(table.concat(probes, ' ') == 'stripped_spruce_log oak_planks cobblestone spruce_planks stick')
return 'passed'
"""]

proc main() =
  ## Verify exact recipe consumption, missing metadata and observed tree target selection.
  let vm = newstate()
  defer: vm.close()
  vm.openSandbox()
  vm.registerGameSkills()
  for scenario in Scenarios:
    let result = vm.eval(scenario)
    doAssert result == "passed", result

proc worldRequestWire() =
  ## Exercise the actual Lua callbacks and preserve the Java request contract.
  initLock(eventLock)
  defer: deinitLock(eventLock)
  cur = Folk(name: "Probe")
  defer: cur = nil
  let vm = newstate()
  defer: vm.close()
  vm.openSandbox()
  vm.registerQueries()
  let result = vm.eval("""
    query.path({x=2.5,z=-3.25,radius=.7,targetY=64,
      avoid={x0=5,x1=7,z0=3,z1=11},avoidSupport={x=1,y=63,z=2}})
    query.recipe({item='iron_ingot',candidates={'raw_iron','oak_planks'}})
    query.recipe({item='crafting_table'})
    query.craft({recipe='minecraft:crafting_table',output='crafting_table',use={oak_planks=4}})
    query.inspect(2,64,-3,'bound-chest')
    return 'passed'
    """)
  doAssert result == "passed", result
  for expected in [
    %*{"x":2.5,"z": -3.25,"radius":0.7,"targetY":64.0,"avoid":{"x0":5,"x1":7,"z0":3,"z1":11},
      "avoidSupport":{"x":1,"y":63,"z":2}},
    %*{"item":"iron_ingot","candidates":["raw_iron","oak_planks"]},
    %*{"item":"crafting_table"},
    %*{"recipe":"minecraft:crafting_table","output":"crafting_table","use":{"oak_planks":4}},
    %*{"x":2,"y":64,"z": -3,"storageId":"bound-chest"}]:
    doAssert parseJson(takeQuery().name) == expected
  doAssert pendingQueries() == 0
  let invalid = vm.eval("query.path({x=1,z=2,radius=.5,avoidSupport={x=1,z=2}})")
  doAssert invalid.contains("missing numeric field") and pendingQueries() == 0

proc worldActionWire() =
  ## Verify exact world-action fields and trade identity at the Lua callbacks.
  initLock(eventLock)
  defer: deinitLock(eventLock)
  cur = Folk(name: "Probe")
  defer: cur = nil
  let vm = newstate()
  defer: vm.close()
  vm.openSandbox()
  vm.registerGameSkills()
  vm.registerQueries()
  let result = vm.eval("""
    local plan = {operation='next-trade',previous_operation='',id=52,
      uuid='00000000-0000-0000-0000-000000000052',offer=2,output_slot=7,
      cost={item='minecraft:emerald',count=3,custom=false},
      cost_b={item='minecraft:stick',count=1,custom=false},
      result={item='minecraft:iron_axe',count=1,custom=false,damage=0,maxDamage=250},
      sources={{slot=31,count_before=9},{slot=30,count_before=4}}}
    query.villagerTrade(plan)
    query.villagerTradeResolve(plan, true)
    query.useHeld({slot=0,item='bread'})
    query.useHeld({release=true})
    query.interact({action='setGate',x=4,y=64,z=4,block='oak_fence_gate',open=true,
      closedPeers={{x=5,y=64,z=4,block='birch_fence_gate'}}})
    query.interact({action='transfer',x=1,y=64,z=1,item='raw_iron',count=3,
      direction='deposit',fromSlot=8,toSlot=0,requirePlain=false})
    query.interact({action='sign',x=5,y=64,z=4,lines={'Ores','','and Metals',''}})
    query.interact({action='inspect',x=1,y=64,z=1})
    query.interact({action='harvest',x=2,y=64,z=1})
    query.interact({action='ignitePortal',x=2,y=64,z=1,ignitionSlot=4,toolDamage=3,toolMaxDamage=64,
      frame=nativePortalConstruction({x=1,y=64,z=1}).frame})
    query.interact({action='placeOrdinaryBlock',x=2,y=64,z=1,
      placement={item='obsidian',replaces='air',slot=2,held=2}})
    return 'passed'
    """)
  doAssert result == "passed", result
  let trade = takeQuery()
  doAssert trade.kind == "villagerTrade"
  let plan = parseJson(trade.name)
  doAssert plan == %*{"operation":"next-trade", "previous_operation":"", "id":52,
    "uuid":"00000000-0000-0000-0000-000000000052", "offer":2, "output_slot":7,
    "cost":{"item":"minecraft:emerald","count":3,"custom":false},
    "cost_b":{"item":"minecraft:stick","count":1,"custom":false},
    "result":{"item":"minecraft:iron_axe","count":1,"custom":false,"damage":0,"maxDamage":250},
    "sources":[{"slot":31,"count_before":9},{"slot":30,"count_before":4}]}
  let recovery = takeQuery()
  doAssert recovery.kind == "villagerTradeResolve" and parseJson(recovery.name) == %*{"plan":plan,"cancel":true}
  let held = takeQuery()
  doAssert held.kind == "useHeld" and parseJson(held.name) == %*{"slot":0,"item":"bread"}
  let release = takeQuery()
  doAssert release.kind == "useHeld" and parseJson(release.name) == %*{"release":true}
  var frame = newJArray()
  for y in 64..68:
    for x in 1..4:
      if x in [1,4] or y in [64,68]:
        frame.add %*{"x":x,"y":y,"z":1}
  for expected in [
      %*{"action":"setGate","x":4,"y":64,"z":4,"block":"oak_fence_gate","open":true,
        "closedPeers":[{"x":5,"y":64,"z":4,"block":"birch_fence_gate"}]},
      %*{"action":"transfer","x":1,"y":64,"z":1,"item":"raw_iron","count":3,
        "direction":"deposit","fromSlot":8,"toSlot":0,"requirePlain":false},
      %*{"action":"sign","x":5,"y":64,"z":4,"lines":["Ores","","and Metals",""]},
      %*{"action":"inspect","x":1,"y":64,"z":1},
      %*{"action":"harvest","x":2,"y":64,"z":1},
      %*{"action":"ignitePortal","x":2,"y":64,"z":1,"ignitionSlot":4,"toolDamage":3,"toolMaxDamage":64,"frame":frame},
      %*{"action":"placeOrdinaryBlock","x":2,"y":64,"z":1,
        "placement":{"item":"obsidian","replaces":"air","slot":2,"held":2}}]:
    let query = takeQuery()
    doAssert query.kind == "interact" and parseJson(query.name) == expected
  doAssert vm.eval("query.useHeld({slot=0.5,item='bread'})").contains("expected an integer field")
  let missingPeer = vm.eval("""query.interact({action='setGate',x=4,y=64,z=4,block='oak_fence_gate',open=true,
    closedPeers={[2]={x=5,y=64,z=4,block='birch_fence_gate'}}})""")
  doAssert missingPeer.contains("action list has missing entries")
  let invalidPlacement = vm.eval("""query.interact({action='placeOrdinaryBlock',x=2,y=64,z=1,
    placement={item='obsidian',replaces='air',slot=9,held=2}})""")
  doAssert invalidPlacement.contains("invalid placement slot")
  doAssert pendingQueries() == 0

when isMainModule:
  main()
  worldRequestWire()
  worldActionWire()
