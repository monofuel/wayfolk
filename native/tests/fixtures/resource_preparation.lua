do
  local room={plan={doorX=2,doorZ=4},
    footprint={x0=2,x1=8,z0=1,z1=7},entrance={x=1,y=64,z=4}}
  local buildings={home=room}
  local feet={x=8.75,y=63.5,z=4.5}
  local inner,outer=nativeResourceDeparture(buildings,feet,{x=5.5,y=64,z=4.5},96,96)
  assert(inner.x==3 and inner.y==64 and inner.z==4 and outer.x==1 and outer.z==4)
  assert(not nativeResourceDeparture(buildings,{x=9,y=63.5,z=4.5},feet,96,96))
  assert(not nativeResourceDeparture(buildings,{x=8.75,y=60,z=4.5},feet,96,96))
  local departed,_,issue=nativeResourceDeparture(buildings,feet,{x=105,y=64,z=4},96,96)
  assert(not departed and issue=='the recorded building exit is outside the resource search domain')

  local stone={block='stone',oreDrops={'cobblestone'}}
  local source={x=11,y=63,z=5}
  local structure={bounds={2,64,1,8,66,7}}
  local protected=false
  local function observedProtection(column)
    assert(column.x0==source.x and column.x1==source.x and column.z0==source.z and column.z1==source.z)
    return protected
  end
  assert(not nativeResourceMaterialSite('cobblestone',stone,source,true,structure,observedProtection))
  assert(nativeResourceMaterialSite('cobblestone',stone,source,false,structure,observedProtection))
  stone.visible=true
  assert(nativeResourceMaterialSite('cobblestone',stone,source,true,structure,observedProtection))
  protected=true
  assert(not nativeResourceMaterialSite('cobblestone',stone,source,true,structure,observedProtection))
  assert(not nativeResourceMaterialSite('cobblestone',stone,source,false,structure,observedProtection))
  protected=false
  source.x=8
  assert(not nativeResourceMaterialSite('cobblestone',stone,source,true,structure,observedProtection),
    'source below the exact building column is still part of its support')
  local gold={block='gold_ore',oreKinds={'gold'},oreDrops={'raw_gold'}}
  local function noStoneCheck() error('ore is not subject to the exposed stone rule') end
  assert(nativeResourceMaterialSite('raw_gold',gold,source,true,nil,noStoneCheck))
  gold.oreDrops=nil
  assert(not nativeResourceMaterialSite('raw_gold',gold,source,true,nil,noStoneCheck))
end
do
  local owner={id=37,materialOrigin={x=1.5,y=64,z=2.5,grounded=true}}
  local output={station={cell={x=-1,y=65,z=4},stand={x=-.5,y=64.98,z=3.5}}}
  local feet={x=-2.25,y=65,z=4.5,onGround=true}
  local work,changed,issue=nativePrepareResourceWork(owner,output,'stationStone','cobblestone',50000000,feet)
  assert(changed and issue=='' and work==output.stationStone and work.origin==owner.materialOrigin)
  assert(work.returnTo.x==-2.25 and work.returnTo.grounded==nil and work.step.count==8)
  assert(work.step.patterns[1]=='stone' and #work.search.visited==0 and work.search.followLevel)
  local stand={x=7,y=65,z=3}
  work.step.harvested,work.step.mineOrigin,work.search.workHops=5,stand,3
  work.step.cut={block='stone',stage='breaking'}
  work.step.patterns={'old-probe'}
  local resumed,adjusted=nativePrepareResourceWork(owner,output,'stationStone',nil,nil,feet)
  assert(adjusted and resumed==work and work.step.patterns[1]=='stone' and work.step.count==8)
  assert(work.step.mineOrigin==stand and work.step.cut.stage=='breaking' and work.search.workHops==3)
  local _,same=nativePrepareResourceWork(owner,output,'stationStone','cobblestone',19,feet)
  assert(not same and work.step.harvested==5 and work.step.count==8)
  work.step.cut,work.returned=nil,true
  local rejected,wrote,why=nativePrepareResourceWork(owner,output,'stationStone','obsidian',4,feet)
  assert(not rejected and not wrote and why~='' and work.returned and work.search.workHops==3)
  local renewed,newBatch=nativePrepareResourceWork(owner,output,'stationStone','cobblestone',19,feet)
  assert(newBatch and renewed==work and not work.returned and work.step.count==16)
  assert(work.step.harvested==5 and work.step.mineOrigin==stand and work.search.workHops==0)
  owner.structurePlan={cells={{x=0,y=64,z=0}}}
  nativeReserveResourceWorkCells(work,owner,output,'stationStone')
  assert(work.reservedBlocks['0,64,0'] and work.reservedBlocks['-1,64,4'] and work.reservedBlocks['-1,64,3'])
  owner.portal={cells={}}
  nativeReserveResourceWorkCells(work,owner,output,'recipeQuarry')
  assert(next(work.reservedBlocks)==nil)
  owner.portal.cells={{x=5,y=65,z=6}}
  nativeReserveResourceWorkCells(work,owner,output,'recipeQuarry')
  assert(work.reservedBlocks['5,65,6'] and not work.reservedBlocks['0,64,0'] and owner.id==37)
end
do
  local stock={counts={oak_log=3,spruce_log=2,stripped_oak_log=7},unverified={spruce_log=true,stripped_oak_log=true}}
  local oak=nativeObservedTimber(stock,'oak_log')
  assert(oak.oak_log==3 and oak.spruce_log==nil and oak.stripped_oak_log==nil)
  assert(nativeObservedTimber(stock)==nil)
  stock.unverified.spruce_log=nil
  assert(nativeObservedTimber(stock).spruce_log==2)
  local goal={item='logs',count=6}
  local finish=nativeFinishHarvest({oak_log=4},goal,{carried=9,replants=0,felledBefore=1,felledNow=2})
  assert(finish.delivered==4 and finish.retryHarvest and finish.retryGoal==11)
  finish=nativeFinishHarvest({oak_log=6},goal,{carried=7,felledBefore=1,felledNow=2,pendingCut=true})
  assert(finish.delivered==6 and #finish.blocker>0 and not finish.retryHarvest)
  finish=nativeFinishHarvest({oak_log=6},goal,{carried=7,felledBefore=2,felledNow=2})
  assert(finish.retryHarvest and finish.retryGoal==nil and #finish.blocker>0)
  finish=nativeFinishHarvest({oak_log=6},goal,{carried=7,felledBefore=1,felledNow=2})
  assert(finish.delivered==6 and finish.blocker=='')
end
do
  local request={id=7,requestedDestination="Log Order",destination="Old chest",
    exactWood={item="spruce_log",count=6,destination="Fallback"}}
  local order=nativeBeginWoodOrder(request,64)
  assert(order.stage=="prepareWood" and order.destination=="Log Order" and order.pattern=="^spruce_log$" and order.requested==6)
  local spot={x=33,y=64,z=9}
  local work=request.wood
  nativePrepareWoodHarvest(work,{spruce_log=2},4,order.requested,3,spot,"saved-pass")
  assert(work.phase=="harvesting" and work.goal==10 and work.original.spruce_log==2
    and work.anchor.x==33 and work.felledBefore==3 and work.pass=="saved-pass")
  assert(not nativeRecordWoodHarvest(work,{oak_log=12,spruce_log=2},request.exactWood,false) and work.phase=="harvesting")
  assert(nativeRecordWoodHarvest(work,{oak_log=12,spruce_log=10},request.exactWood,true))
  assert(work.phase=="delivering" and work.yield.spruce_log==6 and work.yield.oak_log==nil)
  work.stored.spruce_log=4
  order=nativeBeginWoodOrder(request,64)
  local deliveries=nativePlanWoodDelivery(request.wood)
  assert(order.stage=="deliverWood" and order.destination=="Log Order"
    and #deliveries==1 and deliveries[1].item=="spruce_log" and deliveries[1].count==2)
  assert(nativeBeginWoodOrder({destination="Old chest"},64).requested==64)
  assert(nativeBeginWoodOrder({exactWood={item="oak_log",count=0}},64).requested==0)
end
do
  assert(nativeTrunkState(nil,8)==nil)
  assert(nativeTrunkState({},8)=='clear')
  assert(nativeTrunkState({{}},1)=='standing')
  assert(nativeTrunkState({{}},8)=='partial')
  local cut={x=7,y=64,z=9,trunkLogs=2,hand=true}
  local cleanup=nativeForestryCutResolution(cut,{},"borrowed soil still needs to be restored",true)
  assert(cleanup.action=="retainForestryCut" and cleanup.problem=="borrowed soil still needs to be restored")
  local unseen=nativeForestryCutResolution(cut,nil,nil,false)
  assert(unseen.action=="retainForestryCut" and unseen.problem=="cannot confirm the felled trunk")
  local partial=nativeForestryCutResolution(cut,{{}},nil,false)
  assert(partial.action=="retainForestryCut" and partial.problem=="the tree at 7 9 is only partly felled")
  local intact=nativeForestryCutResolution(cut,{{},{}},"the selected empty slot changed",false)
  assert(intact.action=="releaseUntouchedTree" and intact.problem=="the selected empty slot changed")
  assert(nativeForestryCutResolution(cut,{},nil,false).action=="recordFelledTree")
  assert(nativeRetainedCutRead('spruce_log',nil,true)=='cutUnknown')
  assert(nativeRetainedCutRead('spruce_log',{block='air'},false)=='cutChanged')
  assert(nativeRetainedCutRead('spruce_log',{block='air'},true)=='cutPickup')
  assert(nativeRetainedCutRead('spruce_log',{block='spruce_log',axis='x'},true)=='cutChanged')
  assert(nativeRetainedCutRead('spruce_log',{block='spruce_log',axis='y'},true)=='cutPresent')
  assert(nativeTreePickupCount(3,2)==0 and nativeTreePickupCount(3,6)==3)
  local cut={pickupBefore=2,trunkLogs=16}
  local rows={{item='spruce_log',x=3,y=64,z=1}}
  assert(nativeTreePickupState('spruce_log',cut,17,rows,true)=='treePickupWaiting')
  assert(nativeTreePickupState('spruce_log',cut,18,rows,true)=='treePickupClear')
  assert(nativeTreePickupState('spruce_log',cut,17,{},false)=='treePickupUnknown')
  assert(nativeTreePickupState('spruce_log',cut,17,{},true)=='treePickupClear')
  local partial=nativeFinishHarvest({spruce_log=15},{item='spruce_log',count=16},{
    carried=0,replants=0,pendingCut=true,pickupIssue='loose pickup',felledBefore=0,felledNow=1})
  assert(partial.delivered==15 and partial.retryHarvest and partial.retryGoal==1 and partial.blocker=='loose pickup')
end

do
  local site=nativePortalSiteSelection({x=1.5,y=65,z=.5},false)
  local p=site.ground
  local rows={}
  for x=p.x+site.search.x0,p.x+site.search.x1 do
    for z=p.z+site.search.z0,p.z+site.search.z1 do
      rows[#rows+1]={x=x,y=p.y,z=z,block='cobblestone'}
    end
  end
  rows[#rows+1]={x=p.x,y=p.y+1,z=p.z,block='snow'}
  local windows,paths=nativeLevelSiteWindows('portal',p,site.search,{rows})
  assert(#windows==1 and windows[1].x==p.x and windows[1].z==p.z and paths==8)
  local function surveyed()
    local survey=nativeBeginLevelSiteSurvey('portal',p,site.search,8)
    local pages=nativeLevelSiteRegions(p,site.search)
    for i,expected in ipairs(pages) do
      local page=nativeNextLevelSitePage(survey)
      assert(page.x0==expected.x0 and page.z0==expected.z0 and page.y1==expected.y1)
      nativeRecordLevelSitePage(survey,i==#pages and rows or nil)
    end
    assert(not nativeNextLevelSitePage(survey))
    nativeRankLevelSites(survey)
    local window=nativeNextLevelSiteWindow(survey)
    assert(window.x==p.x and window.z==p.z and window.protection.x1==p.x+site.search.x1)
    return survey
  end
  local protected=surveyed()
  assert(not nativeLevelSitePath(protected,true))
  assert(not nativeNextLevelSiteWindow(protected))
  local reached,summary=nativeFinishLevelSiteSurvey(protected)
  assert(#reached==0 and summary:find('0 path checks',1,true))
  for _,confirmed in ipairs({false,true}) do
    local survey=surveyed()
    local path=nativeLevelSitePath(survey,false)
    assert(path.x==p.x+.5 and path.z==p.z+.5 and path.y==p.y+1 and path.tolerance==1.5)
    assert(not nativeNextLevelSiteWindow(survey))
    nativeRecordLevelSitePath(survey,confirmed and {reached=true} or nil)
    nativeRecordLevelSitePath(survey,{reached=true})
    reached,summary=nativeFinishLevelSiteSurvey(survey)
    assert(#reached==(confirmed and 1 or 0) and summary:find('1 path checks',1,true))
    if confirmed then assert(reached[1].x==p.x and reached[1].y==p.y and reached[1].d==0) end
  end
  rows[#rows+1]={x=p.x,y=p.y+2,z=p.z,block='glass'}
  assert(#nativeLevelSiteWindows('portal',p,site.search,{rows})==0)
end
do
  local furnace={cookTotalTicks=200,cookTicks=30,burnTicks=70,storedFuelTicks=100,items={
    {slot=0,item='oak_log',count=2,custom=false},{slot=1,item='oak_planks',count=1,custom=false},
    {slot=2,item='charcoal',count=1,custom=false}}}
  local charcoal=nativeCharcoalFuel(furnace,3,true)
  assert(charcoal.needed==2 and charcoal.slotItem=='oak_planks' and not charcoal.canLoad)
  local current=nativeCharcoalRead(furnace,'oak_log',2)
  assert(current.hasInput and current.available==1 and current.problem=='')
  assert(nativeCharcoalRead(furnace,'spruce_log',2).problem~='')
  local charcoalBatch={input='oak_log',remaining=0,inputRemaining=2,fuelRemaining=4}
  local load={item='oak_log',direction='deposit',payload={operation='load',remaining=0,inputRemaining=2}}
  local confirm=nativeConfirmCharcoalTransfer(charcoalBatch,load,2)
  assert(confirm.problem=='' and confirm.remaining==2 and confirm.inputRemaining==0)
  assert(nativeConfirmCharcoalTransfer(charcoalBatch,load,3).problem~='')
  local fuel={item='stick',direction='deposit',payload={operation='fuel',fuelRemaining=4}}
  assert(nativeConfirmCharcoalTransfer(charcoalBatch,fuel,2).fuelRemaining==2)
  assert(nativeWorkshopFurnaceDeadline(3000000000,2)==3000000800)
  assert(nativeWorkshopHeatSufficient(furnace,1) and not nativeWorkshopHeatSufficient(furnace,2))
  local batch={remaining=2,fuel='coal',output='iron_ingot'}
  assert(nativeMetalFuelStep(furnace,batch)=='waitForFuel')
  furnace.items[2].item='crimson_planks'
  furnace.burnTicks,furnace.storedFuelTicks=0,0
  assert(nativeMetalFuelStep(furnace,batch)=='unusableFuel')
  furnace.items[3]={slot=2,item='iron_ingot',count=2,custom=false}
  assert(nativeMetalFuelStep(furnace,batch)=='fuelCovered')
  furnace.items[3].custom=true
  assert(nativeMetalFuelStep(furnace,batch)=='unusableFuel')
end
do
  local alloy={iron_ingot=3,stick=2}
  local stock={iron_ingot={carried=6,ordinary=4,retained=1},stick={carried=8,ordinary=4,retained=2}}
  assert(nativeCraftBatchInputProblem(alloy,stock)==nil)
  local remaining=nativeDebitedCraftBatch(alloy,stock,{iron_ingot=4,stick=10})
  assert(remaining.iron_ingot==1 and remaining.stick==2)
  stock.stick.ordinary=nil
  assert(nativeCraftBatchInputProblem(alloy,stock)=='carried ingredient metadata is unavailable')
  stock.stick.ordinary=3
  assert(nativeCraftBatchInputProblem(alloy,stock)=='the plain ingredients do not cover the retained supplies')
  assert(nativePrefetchCraftSlots(0,{stone=65},{stone={carried=0,retained=0}},{bucket=0})==4)
  assert(nativePrefetchCraftSlots(1,{stone=65},{stone={carried=2,retained=1}},{bucket=1})==1)
end
do
  local slots={{slot=5,item='coal',count=10,custom=false},{slot=6,item='coal',count=30,custom=true}}
  assert(nativeConfirmedWithdrawalSlot(slots,'coal',{slot=5,count=6,held=4})==slots[1])
  assert(nativeConfirmedWithdrawalSlot(slots,'coal',{slot=5,count=7,held=4})==nil)
  assert(nativeConfirmedWithdrawalSlot(slots,'coal',{slot=6,count=1})==nil)
  slots[2].custom=nil
  assert(nativeConfirmedWithdrawalSlot(slots,'coal',{slot=6,count=1})==nil)
end
do
  local iron={block='deepslate_iron_ore',ore=true,oreKinds={'iron'},oreDrops={'raw_iron'}}
  assert(nativeMiningMeasure('iron_ore')=='blocks' and nativeMiningMeasure('raw_iron')=='items')
  assert(nativeMatchesMiningRequest({item='iron_ore',family='iron',unit='blocks'},iron))
  assert(nativeMatchesMiningRequest({item='raw_iron',family='iron',unit='items'},iron))
  assert(not nativeMatchesMiningRequest({item='iron_ore',family='iron',unit='items'},iron))
  assert(nativeMatchesResourceInput('raw_iron',iron,true) and nativeResourcePatterns('raw_iron')[1]=='*iron_ore')
  iron.oreDrops=nil
  assert(nativeMatchesResourceInput('raw_iron',iron,false) and not nativeMatchesResourceInput('raw_iron',iron,true))
  assert(nativeResourcePatterns('cobblestone')[1]=='stone' and nativeResourcePatterns('obsidian')[1]=='obsidian')
  assert(nativeMineralResource({block='obsidian'}) and not nativeMineralResource({block='stone'}))
  local cells={}
  for x=0,4 do for y=64,66 do for z=0,2 do cells[x..','..y..','..z]='stone' end end end
  cells['0,65,1']='iron_ore'
  cells['2,65,1']='deepslate_iron_ore'
  cells['3,65,1']='obsidian'
  cells['2,66,1']='air'
  cells['4,65,1']=nil
  local survey=nativeObservedOreFaces({0,64,0,4,66,2},cells,{x=2.5,y=64,z=1.5})
  assert(survey.ores==3 and #survey.faces==2 and survey.faces[1].x==2 and survey.faces[2].x==3)
end
do
  local bounds={0,63,0,12,68,8}
  local cells={}
  for x=0,12 do for z=0,8 do cells[x..',63,'..z]='stone' end end
  cells['5,64,4']='iron_ore'
  cells['8,64,4']='iron_ore'
  cells['10,68,7']='iron_ore'
  local lookup={bounds={x0=0,x1=12,z0=0,z1=8},roads={[7]={[4]=true}}}
  local function expectCovered() error('the survey lookup already covers every column') end
  local survey=nativeObservedOreFaces(bounds,cells,{x=3.5,y=64,z=4.5})
  local found,counts={},{protected=0,unreachable=0}
  for _,face in ipairs(survey.faces) do
    nativeSurveyOreApproach(bounds,cells,face,1.62,4.5,lookup,expectCovered,found,counts)
  end
  assert(#found==1 and found[1].x==5 and #found[1].spots>1 and counts.protected==1 and counts.unreachable==1)
  for _,spot in ipairs(found[1].spots) do
    assert(math.abs(spot.x-7)>1 or math.abs(spot.z-4)>1)
  end
  local retained=found[1].spots[2]
  local connected={}
  nativeKeepConnectedOreApproach(found[1],{[retained.x..','..retained.y..','..retained.z]=retained},connected,counts)
  assert(#connected==1 and #connected[1].spots==1 and connected[1].spots[1].score==retained.score)
  nativeKeepConnectedOreApproach(connected[1],{},{},counts)
  assert(counts.unreachable==2 and counts.protected==1)

  local narrow={bounds={x0=5,x1=5,z0=4,z1=4}}
  local outside=0
  local spots=nativeMiningApproaches(bounds,cells,5,64,4,1.62,4.5,false,narrow,function(cache,plan)
    assert(cache==narrow and plan.x0==plan.x1 and plan.z0==plan.z1)
    outside=outside+1
    return plan.x0>5
  end)
  assert(outside>0 and #spots>0)
  for _,spot in ipairs(spots) do assert(spot.x<=5) end
end
do
  local wheat={
    {x=4,y=65,z=2,soil='farmland'},{x=3,y=65,z=2,soil='farmland'},
    {x=2,y=65,z=2},{x=1,y=65,z=2,soil='farmland'},{x=0,y=65,z=2,soil='farmland'},
    {x=1,y=65,z=2,soil='farmland'},{x=6,y=65,z=2,soil='stone'}}
  local rows=nativeObservedWheatRows(wheat,{{x0=0,x1=0,z0=2,z1=2,floorY=64}},0)
  assert(#rows==2 and rows[1].x0==1 and rows[1].x1==1 and rows[1].floorY==64 and rows[1].observed)
  assert(rows[2].x0==3 and rows[2].x1==4 and rows[2].z0==2 and rows[2].z1==2)
  assert(#nativeObservedWheatRows(wheat,{},16)==0)
  local roots=nativeObservedCaneRoots({
    {x=1,y=66,z=2,soil='sugar_cane'},{x=1,y=65,z=2,soil='dirt'},
    {x=3,y=65,z=2},{x=2,y=65,z=2,soil='air'},{x=1,y=65,z=2,soil='dirt'}})
  assert(#roots==1 and roots[1].x==1 and roots[1].y==65 and roots[1].z==2)
  local cells={{x=1,y=64,z=2,block='dirt'},{x=1,y=65,z=2,block='sugar_cane'}}
  assert(nativeObservedCropSoil(roots[1],cells,'sugar_cane')=='dirt')
  assert(nativeObservedCropSoil(roots[1],cells,'wheat')==nil)
  table.remove(cells,2)
  assert(nativeObservedCropSoil(roots[1],cells,'sugar_cane')==nil)
end
do
  local packs={{slot=35,item='stick'},{slot=10,item='stick'},{slot=8,item='dirt'},{slot=34,item='stone'}}
  local swaps=nativeParkCarriedOutput(packs,'stick')
  assert(#swaps==2 and swaps[1].source==10 and swaps[1].hotbar==8 and swaps[2].source==34 and swaps[2].hotbar==8)
  packs[2].slot=2
  swaps=nativeParkCarriedOutput(packs,'stick')
  assert(#swaps==1 and swaps[1].source==34 and swaps[1].hotbar==2)
  packs[2].slot,packs[4].slot=34,2
  assert(#nativeParkCarriedOutput(packs,'stick')==0)
  packs[4].slot=34
  assert(nativeParkCarriedOutput(packs,'stick')==nil)
end
do
  local inventory={
    {item='crafting_table',slot=1,count=3,custom=false},
    {item='crafting_table',slot=2,count=1,custom=false},
    {item='crafting_table',slot=3,count=2,custom=true},
    {item='crafting_table',slot=4,count=1}
  }
  assert(nativeMaterialSlotCount(inventory,'crafting_table',2,3)==4)
  assert(nativeMaterialSlotCount(inventory,'crafting_table',2,4)==nil)
  assert(nativeMaterialSlotCount(inventory,'crafting_table',3,0)==nil)
  assert(nativeMaterialSlotCount(inventory,'crafting_table',4,0)==nil)
  assert(nativeMaterialSlotReady(inventory,{item='crafting_table',held=3},2))
  assert(nativeMaterialShortfall({held=3},9,3)==9)
  assert(nativeMaterialShortfall({held=3},9,12)==0)
  assert(nativeMaterialShortfall({held=3},9,2)==nil)
  assert(nativeMaterialShortfall({held=3},9,nil)==nil)
  assert(nativeMaterialCraftFloor({held=3,reserved=6},9,2)==8)
  assert(nativeMaterialCraftFloor({held=3,reserved=6},4,2)==5)
end
do
  local bins={spruce_planks={count=2},oak_planks={count=4},oak_log={count=19},cobblestone={count=7},torch={count=2}}
  local wood=nativeWorkshopStock(bins,'oak_planks',8)
  assert(wood.stored==6 and wood.needed==2 and wood.category=='wood')
  local stone=nativeWorkshopStock(bins,'cobblestone',6)
  assert(stone.stored==7 and stone.needed==0 and stone.category=='stone')
  assert(nativeWorkshopStock(bins,'torch',8).needed==6)
  local plan=nativeStockRestock(8,wood.stored,1)
  assert(plan.deliver==2 and plan.produce==1)
end
do
  local planned={{x=25,y=64,z=0,block='oak_slab',double=true},
    {x=26,y=64,z=0,block='dirt_path'},{x=27,y=64,z=0,block='oak_slab'}}
  local tiles=nativeRoadMaterialTiles(planned,{['27,64,0']=true})
  assert(not tiles[1].sharedStep and tiles[3].sharedStep and not tiles[3].double)
  local slab,soil,shared=table.unpack(tiles)
  local approach=nativeRoadMaterialApproach(tiles,{block='oak_slab',route='25,64,0;26,64,0'}, {x=0,y=65,z=0})
  assert(approach.needed and approach.middle.x==25)
  assert(not nativeRoadMaterialApproach(tiles,{block='oak_slab'}, {x=25,y=65,z=0}).needed)
  local plan=nativeRoadMaterialSurvey({},slab,{},'oak_slab')
  assert(plan.slabs==2 and not plan.inspect)
  plan=nativeRoadMaterialSurvey(plan,soil,{{x=26,y=64,z=0,block='grass_block'}},'oak_slab')
  assert(plan.slabs==2 and plan.shovel)
  plan=nativeRoadMaterialSurvey(plan,slab,{{x=25,y=64,z=0,block='oak_slab'}},'oak_slab')
  assert(plan.inspect and plan.slabs==2 and plan.shovel)
  plan=nativeRoadMaterialSurvey(plan,slab,{block='oak_slab',slabType='bottom'},'oak_slab',true)
  assert(plan.slabs==3 and not plan.inspect and plan.reason=='')
  local retained=nativeRoadMaterialSurvey(plan,shared,{{x=27,y=64,z=0,block='oak_slab'}},'oak_slab')
  assert(retained.inspect and retained.slabs==3)
  local complete=nativeRoadMaterialSurvey(retained,shared,{block='oak_slab',slabType='double'},'oak_slab',true)
  assert(complete.slabs==3 and complete.reason=='')
  local wet=nativeRoadMaterialSurvey(retained,shared,{block='oak_slab',slabType='double',waterlogged=true},'oak_slab',true)
  assert(wet.slabs==3 and wet.reason~='')
  local missing=nativeRoadMaterialSurvey(plan,shared,{},'oak_slab')
  assert(missing.slabs==3 and missing.reason~='')
  assert(nativeRoadMaterialSurvey(plan,slab,nil,'oak_slab').reason=='road terrain is unavailable')
  assert(nativeRoadMaterialSurvey(plan,slab,{{x=26,y=64,z=0,block='oak_slab'}},'oak_slab').reason=='road terrain is unavailable')
  local scan=nativeBeginRoadMaterialScan({slab,soil,shared},'oak_slab')
  assert(scan.read.x==slab.x and not scan.read.detailed)
  nativeAdvanceRoadMaterialScan(scan,{{x=25,y=64,z=0,block='oak_slab'}})
  assert(scan.read.x==slab.x and scan.read.detailed and scan.cursor.slabs==0 and scan.cursor.ordinal==1)
  nativeAdvanceRoadMaterialScan(scan,{block='oak_slab',slabType='bottom'})
  assert(scan.cursor.slabs==1 and scan.read.x==soil.x and not scan.read.detailed)
  nativeAdvanceRoadMaterialScan(scan,{{x=26,y=64,z=0,block='grass_block'}})
  assert(scan.cursor.shovel and scan.read.x==shared.x)
  nativeAdvanceRoadMaterialScan(scan,{{x=27,y=64,z=0,block='oak_slab'}})
  assert(scan.read.x==shared.x and scan.read.detailed and scan.cursor.ordinal==3)
  nativeAdvanceRoadMaterialScan(scan,{block='oak_slab',slabType='double'})
  assert(scan.read==nil and not scan.cursor.failed and scan.cursor.slabs==1 and scan.cursor.shovel)
  nativeAdvanceRoadMaterialScan(scan,{block='oak_slab',slabType='bottom'})
  assert(scan.cursor.slabs==1 and scan.cursor.ordinal==4)
  local empty=nativeBeginRoadMaterialScan({slab},'oak_slab')
  nativeAdvanceRoadMaterialScan(empty,{})
  assert(empty.read==nil and empty.cursor.slabs==2 and not empty.cursor.failed)
  local unknown=nativeBeginRoadMaterialScan({slab},'oak_slab')
  nativeAdvanceRoadMaterialScan(unknown,nil,'chunk is unavailable')
  assert(unknown.read==nil and unknown.cursor.failed and unknown.cursor.slabs==0)
  assert(unknown.cursor.reason=='road terrain is unavailable')
  local changed=nativeBeginRoadMaterialScan({shared,slab},'oak_slab')
  nativeAdvanceRoadMaterialScan(changed,{{x=27,y=64,z=0,block='oak_slab'}})
  nativeAdvanceRoadMaterialScan(changed,{block='oak_slab',slabType='bottom'})
  assert(changed.read==nil and changed.cursor.failed and changed.cursor.ordinal==1)
  assert(changed.cursor.reason=='a shared road step changed; preserving its surface' and changed.cursor.slabs==0)
  local unavailable=nativeBeginRoadMaterialScan({shared},'oak_slab')
  nativeAdvanceRoadMaterialScan(unavailable,{{x=27,y=64,z=0,block='oak_slab'}})
  nativeAdvanceRoadMaterialScan(unavailable,nil,'slab read was interrupted')
  assert(unavailable.read==nil and unavailable.cursor.failed and unavailable.cursor.reason=='slab read was interrupted')
  assert(nativeRoadSlabWork('dark_oak_slab',0)==nil)
  local work=nativeRoadSlabWork('dark_oak_slab',7)
  assert(work.item=='dark_oak_slab' and work.count==7)
  local timber=work.timber
  assert(timber.planks=='dark_oak_planks' and timber.ingredient=='dark_oak_log'
    and timber.field=='slabPlanks' and timber.logField=='slabLogs')
  local plank={constraint={item='minecraft:dark_oak_planks'},candidates={'minecraft:dark_oak_planks'}}
  local recipe={id='minecraft:dark_oak_slab',type='minecraft:crafting',
    ingredients_complete=true,requires_crafting_table=true,output_count=6,slots={plank,plank,plank}}
  local recipes={complete=true,remainders_reported=true,recipes={recipe}}
  local material=nativeBuildingMaterialRecipe(recipes,work.item,work.timber.planks,work.count)
  assert(material.units==6 and material.count==7 and material.plan.batches==2 and material.plan.table)
  assert(material.plan.source==recipe and material.plan.use.dark_oak_planks==6)
  assert(nativeBuildingMaterialTarget(material,{item='dark_oak_planks'},2).ordinary==9)
  assert(not nativeBuildingMaterialTarget(material,{item='spruce_planks'},2))
  assert(not nativeBuildingMaterialTarget(material,{item='dark_oak_planks'},nil))
  local wrong,reason=nativeBuildingMaterialRecipe(recipes,work.item,'spruce_planks',work.count)
  assert(wrong==nil and reason=='the recipe uses different ingredients')
  recipes.remainders_reported=false
  assert(nativeBuildingMaterialRecipe(recipes,work.item,work.timber.planks,work.count)==nil)
  assert(nativeBuildingMaterialStock('dark_oak_log',0).state=='materialStockReady')
  local short=nativeBuildingMaterialStock('dark_oak_log',2)
  assert(short.state=='materialStockShort' and short.remaining==2 and short.problem=='need 2 more ordinary dark oak log')
  assert(nativeBuildingMaterialStock('dark_oak_log',nil,'source changed').problem=='source changed')
end
do
  local work={recipeQuarry={trip={exhausted=true,returned=true},step={}}}
  assert(nativeRecipePreparation(work)=='freshRecipe')
  work.recipeQuarry.step.cut={x=2,y=63,z=1}
  assert(nativeRecipePreparation(work)=='resumeQuarry')
  work.metalPreparation={field=true}
  assert(nativeRecipePreparation(work)=='resumeFieldSmelting')
  local plan={table=true,missing={}}
  assert(nativeRequestRecipeStep({},nil)=='unavailableRecipe')
  assert(nativeRequestRecipeStep({metalAcquisition={}},nil)=='resumeAcquisition')
  assert(nativeRequestRecipeStep({metalAcquisition={}},plan)=='returnFromAcquisition')
  assert(nativeRequestRecipeStep({fieldStation={}},plan)=='prepareTable')
  assert(nativeRequestRecipeStep({},plan)=='observeTable')
  assert(nativeRequestRecipeStep({},plan,false)=='prepareTable')
  assert(nativeRequestRecipeStep({},plan,true)=='executeRecipe')
  plan.missing={{count=3}}
  assert(nativeRequestRecipeStep({},plan,true)=='prepareIngredients')
  plan.incomplete=true
  assert(nativeRequestRecipeStep({},plan,true)=='uncertainIngredients')
  local retained=nativeRetainedRecipeIngredients({oak_log=2,dirt=0},{oak_log=1,iron_ingot=3,coal=-1})
  assert(retained.oak_log==3 and retained.iron_ingot==3 and retained.dirt==nil and retained.coal==nil)
end
do
  local iron={count=11,accepted={iron_ingot=true,diamond=true}}
  local supplied=nativeRecipeMaterialWork(iron,{raw_iron=3,raw_gold=40},nil)
  assert(supplied.smelt and supplied.item=='iron_ingot' and supplied.count==8)
  local missing=nativeRecipeMaterialWork(iron,{},nil)
  assert(not missing.smelt and missing.item=='raw_iron' and missing.count==11)
  assert(nativeRecipeMaterialWork(iron,{},'iron_ingot').smelt)
  local ore={count=3,accepted={diamond=true,emerald=true,oak_log=true,cobblestone=true}}
  assert(nativeRecipeMaterialWork(ore,{},nil).item=='diamond')
  assert(nativeRecipeMineralInput(ore,false)=='diamond' and nativeRecipeMineralInput(ore,true)=='cobblestone')
  local batch=nativeToolMetalBatch({count=3,accepted={iron_ingot=true}},{raw_iron=3,iron_ingot=2})
  assert(batch.item=='iron_ingot' and batch.count==3 and batch.target==5)
  assert(not nativeToolMetalBatch({count=3,accepted={iron_ingot=true}},{raw_iron=2,iron_ore=1}))
  local probes=nativeMaterialProbes({raw_iron=3},{'stick','iron_ingot'},false)
  assert(#probes==2 and probes[1]=='stick' and probes[2]=='iron_ingot')
  assert(#nativeRecipeMetalInputs(iron)==3)
end
do
  local carried={spruce_log=1,birch_planks=2}
  local projected=nativeRecipeTimberProjection(carried,'spruce_log',4)
  assert(carried.spruce_log==1 and projected.spruce_log==5 and projected.birch_planks==2)
  local need=nativeRecipeTimberNeed(carried,projected,{},'spruce_log')
  assert(need.used==5 and need.count==4 and need.target==5)
  need=nativeRecipeTimberNeed(carried,projected,{spruce_log=4},'spruce_log')
  assert(need.used==1 and need.count==0 and need.target==1)
end
local roots, why = nativeTreeRoots(9, 64, 9, 'spruce_log', {
  'spruce_log', 'spruce_log', 'air', 'spruce_log', 'air', 'air', 'air', 'air'
})
assert(roots and #roots == 4, why)
assert(roots[1].x == 8 and roots[1].z == 8 and roots[4].x == 9 and roots[4].z == 9)
local tree = {x=9,y=64,z=9,top=70,cells=roots}
local bounds = {nativeTreeGroundBounds(tree)}
assert(table.concat(bounds, ',') == '7,63,7,10,66,10')
local ground = {['8,63,8']='mycelium',['8,63,9']='podzol',['9,63,8']='dirt',['9,63,9']='grass_block'}
local verified = nativeTreeGround(tree,bounds,ground)
assert(verified.observed and verified.rooted and not verified.foreignLogs and not verified.construction)
ground['7,65,7']='spruce_log'
ground['7,66,8']='oak_planks'
local adjoining = nativeTreeGround(tree,bounds,ground)
assert(adjoining.rooted and adjoining.foreignLogs and adjoining.construction)
ground['9,63,9']='water'
assert(not nativeTreeGround(tree,bounds,ground).rooted)
assert(not nativeTreeGround(tree,{7,63,7,10,66,9},ground).observed)
local held = nativePlantingSupply(2,2,2)
assert(held.missing==2 and held.keepStored==0)
local stored = nativePlantingSupply(0,2,2)
assert(stored.missing==4 and stored.keepStored==2)
assert(nativePlantingSupply(4,2,2).missing==0)
local shores=nativeCaneShorePage({{x=0,y=63,z=0},{x=2,y=63,z=0},{x=0,y=63,z=0},truncated=true},{}).shores
assert(#shores==2 and #shores[1].roots==4 and #shores[2].roots==3)
assert(shores[1].roots[1].x==1 and shores[1].roots[1].y==64 and shores[2].water.x==2)
local caneRead=nativeCaneSupplyRead({{observed='sugar_cane',before=3},{observed='air'}},true,2)
assert(not caneRead.changed and caneRead.missing==1 and caneRead.confirmed[1]==1)
caneRead=nativeCaneSupplyRead({{observed='air',planted=true},{observed='sugar_cane',before=3}},true,2)
assert(caneRead.changed and #caneRead.confirmed==0)
assert(nativeCaneSupplyRead({{observed='sugar_cane',before=3}},true,3).changed)
assert(nativeCanePlantingCount(2,2,1)==nil and nativeCanePlantingCount(nil,2,1)==1)
assert(nativeCanePlantingCount(nil,2,2)==nil and nativeCanePlantingCount(2,2,0)==2)
assert(nativeCaneRootBlocker({block='air',caneRootSupported=true},false)==nil)
assert(nativeCaneRootBlocker({block='air',caneRootSupported=false},false):find('no longer supports',1,true))
assert(nativeCaneRootBlocker({block='air',caneRootSupported=true},true):find('occupied by a road',1,true))
assert(nativeCaneSupplyBlocker(2,0,1,1)==nil)
assert(nativeCaneSupplyBlocker(2,0,1,2):find('committed',1,true))
do
  local settlement={
    roads={first={block='stone_slab',route='3,64,5',source={x=3,z=3},target={x=3,z=7},state='complete',width=1}},
    streetlights={{x=9,z=4,relocation={x=9,z=5}}},
    buildings={shed={footprint={x0=11,x1=13,z0=6,z1=8}}}
  }
  local plots={{id='reserved',x0=6,x1=7,z0=7,z1=8},{id='other',x0=7,x1=8,z0=10,z1=11}}
  local cane={cells={{x=5,z=3}},water={x=5,z=4}}
  local _,blocked=nativeFarmGrowthClaims(settlement,{gate={x=3,z=9}},plots,cane,
    {x0=0,x1=14,z0=0,z1=12},'reserved')
  assert(blocked['4,5'] and not blocked['4,6'] and blocked['3,7'] and blocked['3,9'])
  assert(blocked['9,4'] and blocked['9,5'] and blocked['5,3'] and blocked['5,4'])
  assert(blocked['10,5'] and blocked['7,10'] and not blocked['6,7'])
  settlement.roads.first.width=2
  local _,remaining=nativeFarmGrowthClaims(settlement,{},plots,cane,{{x=3,z=5},{x=4,z=5}},'reserved')
  assert(remaining['3,5'] and not remaining['4,5'])
  local farm={x0=1,x1=2,z0=3,z1=4,floorY=64,torchX=2,torchZ=4,irrigation='existing'}
  local selection={x0=6,x1=8,z0=7,z1=9,wet=8,separate=true,irrigated=false,cells={{x=6,z=7}}}
  local reservation=nativeReserveWheatGrowth(farm,selection,false)
  assert(farm.x0==1 and farm.irrigation=='existing' and reservation.plot.wet==8)
  assert(reservation.plan.extra==reservation.plot.id and reservation.plan.state=='reserved')
  local plots={reservation.plot,{id='other',state='reserved'}}
  assert(not nativeCompleteWheatGrowth(reservation.plan,plots,0) and plots[1].state=='reserved')
  assert(nativeCompleteWheatGrowth(reservation.plan,plots,1))
  assert(reservation.plan.state=='complete' and plots[1].state=='complete' and plots[2].state=='reserved')
  selection.separate=false
  local attached=nativeReserveWheatGrowth(farm,selection,true)
  assert(not attached.plot and farm.x0==6 and farm.torchX==2 and farm.irrigation=='existing')
end
do
  local plain={damage=0,maxDamage=250,custom=false}
  local named={damage=0,maxDamage=250,custom=true}
  local bag={slot=9,item='iron_pickaxe',count=1,metadata=plain}
  local slots={bag,{slot=0,item='iron_pickaxe',count=1,metadata=named}}
  local harvest={'iron_pickaxe'}
  assert(nativeCarriedMiningSlot(slots,harvest,{iron_pickaxe=0},16,.1)==9)
  assert(not nativeCarriedMiningSlot(slots,harvest,{iron_pickaxe=1},16,.1))
  assert(not nativeCarriedMiningSlot(slots,harvest,{},16,.1))
  assert(nativeMiningToolHotbar(slots,9)==1 and nativeMiningToolHotbar(slots,0)==0)
  for slot=1,8 do slots[#slots+1]={slot=slot,item='dirt',count=1} end
  assert(nativeMiningToolHotbar(slots,9)==8)
  local held={slot=8,item='iron_pickaxe',count=1}
  assert(nativeHeldMiningTool(held,plain,8,8,harvest,0,16,.1))
  assert(not nativeHeldMiningTool(held,named,8,8,harvest,0,16,.1))
  assert(not nativeHeldMiningTool(held,nil,8,8,harvest,0,16,.1))
  assert(not nativeHeldMiningTool(held,plain,8,7,harvest,0,16,.1))
  assert(not nativeHeldMiningTool(held,plain,8,8,harvest,1,16,.1))
end
do
  local actor={x=.5,y=64,z=.5,onGround=true}
  local drops={
    {x=.6,y=64,z=.6,item='dirt'},
    {x=1.2,y=66,z=.5,item='oak_log'},
    {x=9.5,y=62,z=-.1,item='oak_log'}
  }
  local ledge=nativePickupApproach(drops,actor,6,{oak_log=true})
  assert(ledge.mode=='jumpFromBelow' and ledge.drop.x==1.2)
  assert(nativePickupMotion(ledge,false).jumpTicks==6)
  assert(nativePickupApproach(drops,actor,6).mode=='walk')
  actor.onGround=false
  assert(nativePickupApproach(drops,actor,6,{oak_log=true}).mode=='approachLedge')
  local lower=nativePickupApproach(drops,actor,2,{oak_log=true},{x=10,z=.5})
  assert(lower.mode=='checkLowerGround' and lower.dx==9 and lower.dy==-2 and lower.dz==-1)
  local lowered=nativePickupMotion(lower,true)
  assert(lowered.y==62 and lowered.z==-.5 and lowered.contact and not lowered.cropEdgeDistance)
  local regular=nativePickupMotion(lower,false)
  assert(regular.y==nil and regular.cropEdgeDistance==1.2 and regular.contact)
  local alternate,observed,stalled=nativePickupApproach(drops,actor,10,{oak_log=true},nil,{},ledge.drop)
  assert(alternate.cellKey==lower.cellKey and observed and stalled==ledge.cellKey)
  local other,seen=nativePickupApproach(drops,actor,10,{oak_log=true},nil,{[ledge.cellKey]=true})
  assert(other.cellKey==lower.cellKey and seen)
  local blocked,stillThere=nativePickupApproach(drops,actor,10,{oak_log=true},nil,
    {[ledge.cellKey]=true,[lower.cellKey]=true})
  assert(not blocked and stillThere)
  assert(nativePickupStep({},actor,10,{oak_log=true},nil,{},nil,false,true).action=='pickupSurvey')
  assert(nativePickupStep({},actor,10,{oak_log=true},nil,{},nil,false,false).action=='pickupBlocked')
  assert(nativePickupStep({},actor,10,{oak_log=true},nil,{},nil,true,false).action=='pickupDone')
  assert(nativePickupStep(drops,actor,10,{oak_log=true},nil,{[ledge.cellKey]=true,[lower.cellKey]=true},
    nil,true,true).action=='pickupBlocked')
  local nextStep=nativePickupStep(drops,actor,10,{oak_log=true},nil,{},ledge.drop,false,true)
  assert(nextStep.action=='pickupMove' and nextStep.approach.cellKey==lower.cellKey and nextStep.stalledCell==ledge.cellKey)
  assert(nativePickupApproach(drops,actor,2,{bread=true})==nil)
  local stand={x=4,y=60,z=5}
  local source={x=5.5,z=5.5}
  local underLedge={{item='raw_iron',x=5.8,y=60,z=5.5}}
  assert(nativePickupInReach(underLedge,stand,{raw_iron=true},source,4))
  local motion=nativePickupStance(underLedge,stand,{raw_iron=true},source,4)
  assert(motion.x==4.5 and motion.y==60 and motion.z==5.5 and motion.distance==.15)
  assert(nativePickupStanceReached({x=4.5,y=60,z=5.5,onGround=true},stand))
  assert(not nativePickupStanceReached({x=4.5,y=60,z=5.5,onGround=false},stand))
  assert(not nativePickupStanceReached({x=4.5,y=61,z=5.5,onGround=true},stand))
  assert(nativePickupGroundState({},false)=='unobservedDrops')
  assert(nativePickupGroundState({},true)=='clearGround')
  assert(not nativePickupInReach(underLedge,stand,{diamond=true},source,4))
  assert(not nativePickupInReach(underLedge,stand,{raw_iron=true},{x=10,z=5.5},4))
  underLedge[1].x=6
  assert(not nativePickupInReach(underLedge,stand,{raw_iron=true},source,4))
end
do
  local survey=nativeCaneHarvestSurvey({
    {x=0,y=64,z=0,'sugar_cane','sugar_cane','sugar_cane'},
    {x=1,y=64,z=0,'sugar_cane','air','sugar_cane'},
    {x=2,y=64,z=0,'air','sugar_cane'}
  })
  assert(survey.roots==2 and survey.upper==2 and #survey.cells==2 and survey.cells[2].x==1)
  local blocks={['1,63,0']='stone',['-1,63,0']='grass_block',['0,63,-1']='farmland',
    ['0,63,1']='water',['1,63,1']='stone'}
  local root={x=0,y=64,z=0}
  local stands=nativeCaneHarvestStands(blocks,root,{x=-.5,y=64,z=.5},
    {root,{x=1,y=64,z=0}},{{x0=0,x1=0,z0=-1,z1=-1}})
  assert(#stands==2 and stands[1].x==-.5 and stands[2].z==1.5)
end
local harvest={beforeHave=4,ordinaryFloor=2,expected=3,stored=1,unrecovered=1}
local balance=nativeCaneBalance(harvest,5,2)
assert(balance.remaining==1 and balance.required==3 and balance.missing==1)
assert(nativeCaneBalance(harvest,5,3).missing==0)
harvest.ordinaryFloor=nil
assert(nativeCaneBalance(harvest,5,-1).missing==0)
harvest.stored=3
assert(nativeCaneBalance(harvest,5,-1)==nil)
local restored=nativeSavedPickaxeOutput({count=1,delivered=0,craftTarget=1})
assert(restored.item=='iron_pickaxe' and restored.count==1 and restored.delivered==0 and restored.craftTarget==1)
assert(nativeSavedPickaxeOutput({count=1,delivered=2,craftTarget=2})==nil)
assert(nativeSavedPickaxeOutput({count=1,delivered=0}).craftTarget==nil)

do
  local sites=nativeRecentSaplingSites({{x=14,z=2,felled=950},{x=4,z=2,felled=960},
    {x=5,z=2,felled=940},{x=2,z=1,felled=1001},{x=1,z=2,felled=800},{x=40,z=2,felled=999}},
    {x=.5,z=.5},1000,100)
  assert(#sites==2 and sites[1].x==4 and sites[2].x==14)
  local site=sites[1]
  local target=nativeSaplingDropNear(site,{{x=4.5,z=2.5,item="wheat"},{x=6,z=2.5,item="oak_sapling"},
    {x=5,z=2.5,item="mangrove_propagule"},{x=19,z=2.5,item="oak_sapling"}})
  assert(target.x==5 and target.z==2.5)
  assert(not nativeApproachSaplingSite(site,{x=3,z=2.5},true,true))
  assert(nativeApproachSaplingSite(site,{x=-9,z=2.5},false,false))
  local carried={{item="oak_sapling",count=3},{item="mangrove_propagule",count=1},{item="wheat",count=12}}
  assert(nativeCarriedSaplings(carried)==4)
  local stump = {x=8,y=64,z=3}
  local history = {
    {x=1,y=64,z=1,state='planted',pass='old',felled=4},
    {x=2,y=64,z=1,state='owed',pass='old'},
    {x=3,y=64,z=1,state='planted',pass='now'},
    {x=8,y=64,z=3,state='blocked',pass='old',felled=17}}
  local edit = nativeEditPlantingHistory(history,stump,'now',3)
  assert(edit.accepted and edit.felled==17 and #edit.keep==2 and edit.keep[1]==2 and edit.keep[2]==3)
  assert(not nativeEditPlantingHistory(history,stump,'now',2).accepted)
  assert(nativePlantingHistoryRoom(history,{stump},'now',3))
  assert(not nativePlantingHistoryRoom(history,{{x=9,y=64,z=3}},'now',3))
  assert(nativePlantingAttempt(nil)=='plantingUnavailable')
  assert(nativePlantingAttempt(0)=='plantingUnfunded' and nativePlantingAttempt(1)=='plantingReady')
  assert(not nativeSaplingsShort({oak_sapling=3},{mangrove_propagule=1},carried))
  assert(nativeSaplingsShort({oak_sapling=4},nil,carried))
end

do
  local work=nativeRecipePrerequisite({oak_log=7,spruce_log=4},
    {label="log",count=2,accepted={spruce_log=true,oak_log=true,acacia_log=false}}).work
  assert(work.item=="oak_log" and work.count==2 and work.target==9)
  assert(nativeRecipePrerequisite({},nil)==nil)
  assert(nativeRecipePrerequisite({},{label="unknown",count=1,accepted={}}).work==nil)
  local done=nativePilotAcquisition({item="dirt",count=3,target=3},{},3)
  assert(done.source=="carriedStock" and not done.progress.needsBaseline)
  local pending=nativePilotAcquisition({item="dirt",count=3,target=3,cut={}}, {},3)
  assert(pending.source=="digDirt" and pending.progress.target==3)
end

do
  local item={oreDrops={'raw_iron','raw_iron'},oreItem='iron_ore'}
  local loot=nativeMiningLootItems(item)
  assert(#loot==2 and loot[1]=='raw_iron' and loot[2]=='iron_ore')
  local cut={x=2,y=64,z=3,block='iron_ore',tool='stone_pickaxe',baseline={raw_iron=3}}
  assert(nativeMiningPickupWork(cut,nil)=='pickupUnknown')
  assert(nativeMiningPickupWork(cut,{})=='pickupUnknown')
  assert(nativeMiningPickupWork(cut,{block='iron_ore'})=='pickupUncut')
  assert(nativeMiningPickupWork(cut,{block='air'})=='pickupConfirmCut')
  cut.broken=true
  assert(nativeMiningPickupWork(cut,{block='air'})=='pickupRecordedCut')
  local blocked=nativeMiningPickupUpdate(cut,{raw_iron=4},{},{raw_iron=1},{raw_iron=7},true,7,64)
  assert(nativePickupGroundState({raw_iron=1},false)=='remainingDrops')
  assert(nativePickupGroundState({},false)=='unobservedDrops')
  assert(nativeConfirmResourcePickup(2,4,{},true,3).harvested==5)
  assert(nativeConfirmResourcePickup(2,4,{raw_iron=1},true,3).harvested==3)
  assert(nativeConfirmResourcePickup(2,4,{},false,3).harvested==3)
  assert(nativeConfirmResourcePickup(2,nil,{},true,3).reason~='')
  assert(blocked.cut==nil and blocked.reason=='mined drops remain on the ground')
  local update=nativeMiningPickupUpdate(cut,{raw_iron=4},{},{},{raw_iron=7},true,7,64)
  assert(update.cut.x==2 and update.cut.y==64 and update.cut.z==3 and update.cut.block=='iron_ore')
  assert(update.cut.gained.raw_iron==1 and update.cut.tool=='stone_pickaxe')
  assert(update.quantities.raw_iron==8 and update.minedBlocks==8 and update.retireOldest)
  cut.phase='preexisting'
  cut.expected={raw_iron=1}
  cut.totalBaseline={raw_iron=3}
  assert(nativeMiningPickupWork(cut,{block='iron_ore'})=='pickupOld')
  local old=nativeMiningPickupUpdate(cut,{raw_iron=4},{raw_iron=4},{},{},true,7,64)
  assert(old.cut==nil and not old.retireOldest and old.quantities.raw_iron==1)
end

do
  local cut={x=2,y=64,z=3,block='iron_ore',tool='stone_pickaxe',baseline={raw_iron=2},
    toolSlot=1,damage=0,maxDamage=131}
  local request={active=cut,destinations={raw_iron={x=5,y=64,z=3}},stored={raw_iron=2}}
  local pick={slot=1,item='stone_pickaxe',count=1,custom=false,damage=1,maxDamage=131}
  local pending={x=2,y=64,z=3,block='iron_ore',tool='stone_pickaxe',baseline={raw_iron=2},
    toolSlot=2,damage=0,maxDamage=131}
  local work,issue,changed=nativeSettleMiningCut(request,pending,{block='air'},{pick})
  assert(work=='pickupUnknown' and not changed and issue:find('pending mining cut changed',1,true))
  work,issue,changed=nativeSettleMiningCut(request,cut,{block='granite'},{pick})
  assert(work=='pickupUnknown' and not changed and issue:find('changed before',1,true))
  work,issue,changed=nativeSettleMiningCut(request,cut,{block='air'},nil)
  assert(work=='pickupUnknown' and not changed and issue:find('tool-use',1,true) and not cut.broken)
  pending.toolSlot=1
  work,issue,changed=nativeSettleMiningCut(request,pending,{block='cave_air'},{pick})
  assert(work=='pickupConfirmCut' and issue=='' and changed and request.active==cut and cut.broken)
  assert(request.stored.raw_iron==2 and request.destinations.raw_iron.x==5)

  local legacy={x=2,y=64,z=3,block='iron_ore',tool='stone_pickaxe',baseline={raw_iron=2},broken=true}
  request.active=legacy
  assert(nativeSettleMiningCut(request,legacy,{block='granite'},nil)=='pickupRecordedCut')
  legacy.phase='preexisting'
  assert(nativeSettleMiningCut(request,legacy,{block='iron_ore'},nil)=='pickupOld')
  legacy.phase=nil;legacy.broken=nil
  assert(nativeSettleMiningCut(request,legacy,{block='air'},nil)=='pickupUnknown')
  assert(nativeSettleMiningCut(request,legacy,{block='iron_ore'},nil)=='pickupUncut' and request.active==nil)
end

do
  local request={id=18,yield={raw_iron=5,copper_ingot=1},stored={raw_iron=2,copper_ingot=1},
    original={raw_iron=2},preexisting={raw_iron=1},requestedDestination='Blue Crate'}
  local stacks={{item='raw_iron',slot=0,count=4,metadata={custom=true}},
    {item='raw_iron',slot=2,count=5,metadata={custom=false}},
    {item='raw_iron',slot=3,count=2,metadata={custom=false}}}
  local items,issue=nativePendingMiningDeliveries(request)
  assert(issue=='' and #items==1 and items[1]=='raw_iron')
  local plan,why=nativePlanMiningDeposit(request,'raw_iron',stacks,5)
  assert(why=='' and plan.slot==2 and plan.count==2 and plan.payload.id==18
    and plan.payload.item=='raw_iron' and plan.payload.stored==2)
  assert(nativeCheckMiningDeposit(request,plan,stacks,5))
  assert(not nativeCheckMiningDeposit(request,plan,stacks,6))
  request.stored.raw_iron=3
  assert(not nativeCheckMiningDeposit(request,plan,stacks,5))
  request.stored.raw_iron=2
  stacks[3].metadata=nil
  plan,why=nativePlanMiningDeposit(request,'raw_iron',stacks,0)
  assert(not plan and why=='carried mining metadata is unavailable')
  stacks[3].metadata={custom=false}
  plan=nativePlanMiningDeposit(request,'raw_iron',stacks,0)
  assert(plan.count==3 and plan.slot==2 and plan.payload.stored==2)
  request.active={before=2}
  items,issue=nativePendingMiningDeliveries(request)
  assert(#items==0 and issue~='' and not nativeCheckMiningDeposit(request,plan,stacks,0))
end

do
  local request={id=18,item='raw_iron',family='iron',count=1,requestedDestination='Blue Crate',stored={raw_iron=0}}
  local copper={block='copper_ore',ore=true,oreDrops={'raw_copper'}}
  local iron={block='iron_ore',ore=true,oreDrops={'raw_iron'},harvestTools={'stone_pickaxe'},
    fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
  local tally={}
  for _=1,13 do assert(not nativeRecordOreCandidate(tally,request,copper)) end
  assert(nativeRecordOreCandidate(tally,request,iron)[1]=='stone_pickaxe')
  assert(tally.attempted==14 and tally.other==13 and tally.matching==1)
  assert(nativeContinueOreSurvey(tally,true,false,0,0).action=='oreSurveyPrepareTool')
  assert(nativeContinueOreSurvey(tally,true,false,1,0).action=='oreSurveyNeedsTool')
  assert(not nativeRecordOreCandidate(tally,request,nil))
  assert(nativeContinueOreSurvey(tally,false,false,0,0).action=='oreSurveyRecheck')
  assert(nativeContinueOreSurvey(tally,false,false,0,0).rechecks==1)
  assert(nativeContinueOreSurvey(tally,false,false,0,1).action=='oreSurveyUnavailable')
  assert(nativeContinueOreSurvey(tally,false,true,0,0).action=='oreSurveyUnavailable')
  nativeRecordOreApproach(tally,true,nil)
  nativeRecordOreApproach(tally,false,'the original reach changed')
  nativeRecordOreApproach(tally,false,'ore drop observations are incomplete')
  local center={x=-12.5,y=-59,z=3.5}
  nativeSaveOreObservation(request,tally,center,{ores=18,exposed=16},15,1,40000000,1700000002.5)
  local report=request.lastOreObservation
  assert(report.at==40000000 and report.clock==1700000002.5 and report.center.x==-12.5
    and report.all_ore==18 and report.all_exposed==16 and report.candidates==15 and report.attempted==15
    and report.matching_blocks_observed==1 and report.other_blocks_observed==13 and report.unavailable_reads==1
    and report.approach_reads_unavailable==1 and report.metadata_missing==1 and report.tool_unconfirmed==0
    and report.rechecks==1 and request.requestedDestination=='Blue Crate' and request.stored.raw_iron==0
    and tally.actionError=='the original reach changed')
  local missing={}
  assert(not nativeRecordOreCandidate(missing,request,{block='iron_ore'}))
  assert(nativeContinueOreSurvey(missing,false,false,0,0).action=='oreSurveyUntagged')
  assert(not nativeRecordOreCandidate(missing,request,copper))
  assert(nativeContinueOreSurvey(missing,false,false,0,0).action=='oreSurveyPartial')
  local unsafe={}
  iron.fluidAdjacent=true
  assert(not nativeRecordOreCandidate(unsafe,request,iron) and unsafe.unsafe==1 and unsafe.matching==1)
  iron.fluidAdjacent=false
  iron.harvestTools={}
  assert(not nativeRecordOreCandidate(unsafe,request,iron) and unsafe.unknownTools==1)
  assert(nativeContinueOreSurvey(unsafe,false,false,0,0).action=='oreSurveyUnknownTool')
  iron.oreDrops=nil
  assert(not nativeRecordOreCandidate(unsafe,request,iron) and unsafe.missingDrops==1 and unsafe.other==0)
  assert(nativeContinueOreSurvey(unsafe,false,false,0,0).action=='oreSurveyMissingDrops')
end

do
  local request={id=18,item='raw_iron',family='iron',count=1,requestedDestination='Blue Crate',stored={raw_iron=0}}
  local cell={x=3,y=64,z=5}
  local stance={x=2,y=64,z=5}
  local actor={x=2.5,y=64,z=5.5,onGround=true}
  local ore={block='iron_ore',ore=true,oreDrops={'raw_iron'},oreItem='iron_ore',
    fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
  local face,state,wanted=nativeExplicitMiningFace(request,cell,ore,stance,actor)
  assert(state=='mineFaceReady' and face.x==3 and face.block=='iron_ore' and wanted.raw_iron and wanted.iron_ore)
  local _,unavailable=nativeExplicitMiningFace(request,cell,nil,stance,actor)
  assert(unavailable=='mineFaceUnavailable')
  local _,support=nativeExplicitMiningFace(request,cell,ore,{x=3,y=65,z=5},{x=3.5,y=65,z=5.5,onGround=true})
  assert(support=='mineFaceRefused')
  local _,missing=nativeExplicitMiningFace(request,cell,{block='iron_ore',ore=true},stance,actor)
  assert(missing=='mineFaceDropsUnavailable')
  local stacks={{item='raw_iron',slot=0,count=2,metadata={custom=false}},
    {item='raw_iron',slot=2,count=2,metadata={custom=true}},{item='stick',slot=4,count=5}}
  local carry=nativeObserveExplicitMiningCarry(face,stacks)
  assert(carry.ordinary.raw_iron==2 and carry.total.raw_iron==4 and carry.ordinary.iron_ore==0)
  assert(nativeRememberExplicitMiningStock(request,carry)=='' and request.original.raw_iron==2)
  local staged,why=nativeStageExplicitMiningReceipt(request,face,carry,{raw_iron=3},false)
  assert(not staged and why~='' and request.active==nil)
  assert(nativeStageExplicitMiningReceipt(request,face,carry,{raw_iron=3},true))
  local old=request.active
  assert(old.phase=='preexisting' and old.x==3 and old.expected.raw_iron==3 and old.baseline.raw_iron==2
    and old.totalBaseline.raw_iron==4 and not old.tool)
  assert(not nativeStageExplicitMiningReceipt(request,face,carry,{},true,'stone_pickaxe') and request.active==old)
  assert(nativeApplyMiningPickup(request,old,{raw_iron=5,iron_ore=0},{raw_iron=7,iron_ore=0},{},true)=='')
  assert(not request.active and request.preexisting.raw_iron==3 and not request.yield)
  stacks[1].count=5
  carry=nativeObserveExplicitMiningCarry(face,stacks)
  assert(not nativeStageExplicitMiningReceipt(request,face,carry,{raw_iron=1},true,'stone_pickaxe'))
  assert(nativeStageExplicitMiningReceipt(request,face,carry,{},true,'stone_pickaxe'))
  assert(request.active.tool=='stone_pickaxe' and request.active.baseline.raw_iron==5 and not request.active.phase
    and not request.active.totalBaseline and request.preexisting.raw_iron==3 and request.original.raw_iron==2
    and request.requestedDestination=='Blue Crate' and request.stored.raw_iron==0)
end

do
  local cut={x=2,y=64,z=3,block='iron_ore',tool='stone_pickaxe',baseline={raw_iron=2},broken=true}
  local request={active=cut,minedBlocks=64,yield={raw_iron=64},cells={note='retained'},
    requestedDestination='Blue Crate',stored={raw_iron=60},other={name='retained'}}
  for i=1,64 do request.cells[i]={x=i,extension={marker=i}} end
  local retained=request.cells[2]
  assert(nativeApplyMiningPickup(request,cut,{raw_iron=3},{},{},false)~='')
  assert(request.active==cut and request.yield.raw_iron==64 and #request.cells==64)
  local other={x=3,y=64,z=3,block='iron_ore',baseline={raw_iron=2},broken=true}
  assert(nativeApplyMiningPickup(request,other,{raw_iron=3},{},{},true)~='')
  assert(request.active==cut and request.cells[2]==retained)
  local issue,credited=nativeApplyMiningPickup(request,cut,{raw_iron=3},{},{},true)
  assert(issue=='' and credited.gained.raw_iron==1 and request.active==nil)
  assert(request.cells[1]==retained and retained.extension.marker==2 and request.cells.note=='retained')
  assert(#request.cells==64 and request.cells[64].gained.raw_iron==1 and request.minedBlocks==65)
  assert(request.yield.raw_iron==65 and request.stored.raw_iron==60 and request.requestedDestination=='Blue Crate'
    and request.other.name=='retained')
  assert(nativeApplyMiningPickup(request,cut,{raw_iron=3},{},{},true)=='')
  assert(request.minedBlocks==65 and #request.cells==64 and request.yield.raw_iron==65)
  local old={x=2,y=64,z=3,block='iron_ore',phase='preexisting',baseline={raw_iron=3},
    totalBaseline={raw_iron=4},expected={raw_iron=2}}
  request.active=old
  assert(nativeApplyMiningPickup(request,old,{raw_iron=5},{raw_iron=6},{},true)=='')
  assert(request.preexisting.raw_iron==2 and request.active==nil and request.minedBlocks==65
    and request.yield.raw_iron==65 and #request.cells==64)

  local pending={before=3,stage='pickup'}
  local step={cut=pending,harvested=6,breaks=2,count=10,returnTo={x=3}}
  assert(nativeApplyResourcePickup(step,pending,5,{},false)~='' and step.cut==pending and step.harvested==6)
  assert(nativeApplyResourcePickup(step,{before=3,stage='pickup'},5,{},true)~='' and step.cut==pending)
  assert(nativeApplyResourcePickup(step,pending,5,{},true)=='' and step.cut==nil and step.harvested==8)
  assert(nativeApplyResourcePickup(step,pending,5,{},true)=='' and step.harvested==8)
  assert(step.breaks==2 and step.count==10 and step.returnTo.x==3)
end

do
  local source={x=18,y=63,z=5}
  local feet={x=17.5,y=63,z=4.5,grounded=true}
  local seen={block='iron_ore',harvestTools={'stone_pickaxe'}}
  local step={item='raw_iron',count=4,harvested=1}
  local approach=nativeRetainResourceApproach(step,source,seen,feet)
  assert(approach==step.sourceApproach and approach.feet==feet and approach.block=='iron_ore')
  assert(nativeResourceApproachReached({x=18.5,y=63,z=4.5},feet))
  assert(not nativeResourceApproachReached({x=18.5,y=63,z=4.5},feet,true))
  assert(not nativeResourceApproachReached({x=17.5,y=64,z=4.5},feet))
  assert(nativeReleaseResourceApproach(step,approach,nil):find('unavailable',1,true) and step.sourceApproach==approach)
  assert(nativeReleaseResourceApproach(step,{},seen):find('changed',1,true) and step.sourceApproach==approach)
  assert(nativeReleaseResourceApproach(step,approach,{block='granite'})=='' and step.sourceApproach==nil)
  assert(not nativeResourceNeedsWalk(nil,feet,{x=18.5,y=63,z=4.5}))
  assert(nativeResourceNeedsWalk(nil,feet,{x=117.5,y=63,z=4.5}))

  local cut,first=nativeSelectResourceCut(step,source,seen,63.1,feet)
  assert(first and step.mineOrigin~=feet and step.mineOrigin.x==feet.x and step.mineOrigin.grounded)
  assert(cut.x==18 and cut.aimY==63.1 and cut.stand==feet and cut.harvest[1]=='stone_pickaxe')
  local _,second=nativeSelectResourceCut(step,{x=20,y=63,z=5},seen,63.5,{x=19.5,y=63,z=4.5})
  assert(not second and step.mineOrigin.x==feet.x)
  assert(nativeResourceCutGroundIssue({raw_iron=2},false,'raw iron'):find('existing loose raw iron',1,true))
  assert(nativeResourceCutGroundIssue({},false,'raw iron'):find('could not check',1,true))
  assert(nativeResourceCutGroundIssue({},true,'raw iron')=='')
  assert(nativeStageResourceCut(step,cut,nil,nil):find('inventory',1,true) and step.cut==nil and cut.before==nil)
  assert(nativeStageResourceCut(step,cut,0,nil):find('tool',1,true) and step.cut==nil and cut.stage==nil)
  assert(nativeStageResourceCut(step,cut,0,{slot=2})=='' and step.cut==cut and cut.before==0 and cut.stage=='breaking')
  assert(nativeStageResourceCut(step,{},2,{slot=2}):find('pending',1,true) and step.cut==cut)
  assert(step.item=='raw_iron' and step.count==4 and step.harvested==1)
end

do
  local cut={x=2,y=64,z=3,block='iron_ore',stage='breaking',before=2,tool='stone_pickaxe',
    toolSlot=1,damage=0,maxDamage=131,stand={x=.5,y=64,z=2.5}}
  local step={cut=cut,breaks=2,harvested=5,count=8,mineOrigin={x=1,y=64,z=2}}
  local pick={slot=1,item='stone_pickaxe',count=1,custom=false,damage=1,maxDamage=131}
  assert(nativeCommitResourceCut(step,cut,nil,{pick}):find('unavailable',1,true))
  assert(nativeCommitResourceCut(step,cut,{block='void_air'},{pick}):find('unavailable',1,true))
  assert(nativeCommitResourceCut(step,cut,{block='iron_ore'},{pick}):find('has not opened',1,true))
  assert(nativeCommitResourceCut(step,cut,{block='granite'},{pick}):find('changed',1,true))
  assert(nativeCommitResourceCut(step,{}, {block='air'},{pick}):find('pending extraction changed',1,true))
  pick.slot=2
  assert(nativeCommitResourceCut(step,cut,{block='air'},{pick}):find('tool-use',1,true))
  pick.slot=1
  assert(cut.stage=='breaking' and step.breaks==2 and step.harvested==5)
  local issue,applied=nativeCommitResourceCut(step,cut,{block='cave_air'},{pick})
  assert(issue=='' and applied and step.cut==cut and cut.stage=='pickup' and step.breaks==3)
  issue,applied=nativeCommitResourceCut(step,cut,nil,nil)
  assert(issue=='' and not applied and step.breaks==3 and step.harvested==5 and cut.stand.z==2.5
    and step.mineOrigin.x==1 and cut.before==2)
end

do
  local stand={x=10.5,y=64,z=10.5,grounded=true}
  local search={workHops=6,visited={{x=1},{x=2}}}
  local issue,state=nativeResourceSearchBudget(search,6,2)
  assert(issue=='segment' and state=='segment' and search.blocked==nil)
  search.workHops=5
  issue,state=nativeResourceSearchBudget(search,6,2)
  assert(state=='exhausted' and #search.visited==2 and #search.blocked==0)
  assert(not nativeResourceSearchBudget(search,6,3))
  assert(not nativeProspectStair(search,{x=10.5,y=63.5,z=10.5,onGround=true}))
  assert(not nativeProspectStair(search,{x=10.5,y=64,z=10.5,onGround=false}))
  assert(not nativeProspectStair(search,{x=10.5,z=10.5,onGround=true}))
  stand.onGround=true
  local stair,created=nativeProspectStair(search,stand)
  assert(created and stair==search.dig and stair.steps==0 and not next(stair.opened) and not next(stair.attempted))
  stair.pending={x=11,y=64,z=10,block='stone'}
  local restored,new=nativeProspectStair(search,{onGround=false})
  assert(restored==stair and not new and restored.pending.block=='stone')

  local dig={attempted={},heading={1,0},steps=1,opened={{block='dirt'}}}
  local candidates=nativeProspectCandidates(stand,dig.heading,dig.attempted)
  local east,south=candidates[1],candidates[2]
  local station={position={x=12,y=62,z=10}}
  assert(nativeAccessBesideStation(east.support,{furnace=station}))
  assert(not nativeAccessBesideStation(south.support,{furnace=station}))
  local acquisition={origin=stand,stations={furnace=station}}
  local registry,protectionQueries={},0
  local function protection(lookup,column)
    protectionQueries=protectionQueries+1
    assert(lookup==registry and column.x0==column.x1 and column.z0==column.z1)
    return registry.protected
  end
  local function eligible(candidate)
    return nativeProspectSite(acquisition,search,candidate,96,96,{range=40,depth=24},registry,protection)
  end
  assert(not eligible(east) and eligible(south) and protectionQueries==2)
  registry.protected=true
  assert(not eligible(south))
  registry.protected=false
  search.mineDomain={x=60.5,y=64,z=10.5}
  assert(not eligible(south) and protectionQueries==3)
  search.mineDomain=nil
  acquisition.origin=nil
  assert(not eligible(south) and protectionQueries==3)
  nativeRecordAccessCandidate(dig,east,nil)
  assert(dig.attempted[east.key] and dig.cells==nil and dig.heading[1]==1)
  assert(nativeProspectCandidates(stand,dig.heading,dig.attempted)[1].key==south.key)

  local dryStone={block='stone',fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
  local dryAir={block='cave_air',fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
  local lower=south.cells[3]
  local request={returnTo={x=lower.x+.5,y=lower.y+1,z=lower.z+.5}}
  assert(not nativeAccessSupport(nil) and not nativeAccessSupport(dryAir) and nativeAccessSupport(dryStone))
  assert(not nativeAccessClearance({},lower,nil) and not nativeAccessClearance({},lower,{block='air'}))
  assert(nativeAccessClearance({},lower,dryStone) and not nativeAccessClearance(request,lower,dryStone))
  assert(nativeAccessClearance(request,lower,dryAir))
  assert(not nativeAccessClearance({reservedBlocks={[south.key]=true}},lower,dryAir))
  dryStone.fluidAdjacent=true
  assert(not nativeAccessSupport(dryStone) and not nativeAccessClearance({},lower,dryStone))
  nativeRecordAccessCandidate(dig,south,stand)
  assert(dig.cells==south.cells and dig.stand==stand and dig.destination==south.destination
    and dig.index==1 and dig.heading[2]==1 and dig.steps==1 and dig.opened[1].block=='dirt'
    and dig.attempted[east.key] and not dig.attempted[south.key])

  local observed={block='stone',fluidAdjacent=false,fallingAbove=false,neighborsStable=true}
  local target=dig.cells[1]
  local stack={slot=2,item='stone_pickaxe',count=1,custom=true,damage=7,maxDamage=131}
  local function carried(entry) return entry end
  assert(not nativeStageProspectCut({},dig,target,observed,2,{stack},carried) and not dig.pending)
  assert(not nativeStageProspectCut({dig=dig},dig,lower,observed,2,{stack},carried) and not dig.pending)
  assert(not nativeStageProspectCut({dig=dig},dig,target,observed,2,{stack},carried) and not dig.pending)
  stack.custom=false
  local cut=nativeStageProspectCut({dig=dig},dig,target,observed,2,{stack},carried)
  assert(cut==dig.pending and cut.x==target.x and cut.y==target.y and cut.z==target.z
    and cut.block=='stone' and cut.toolSlot==2 and cut.damage==7 and #dig.opened==1 and dig.steps==1)
  assert(nativeAccessCutFitsPlan(dig))
  observed.block='granite'
  assert(not nativeStageProspectCut({dig=dig},dig,target,observed,2,{stack},carried)
    and dig.pending==cut and cut.block=='stone' and cut.damage==7)
  local worn=false
  local function current(entry)
    if worn then return {slot=2,item=entry.item,count=1,custom=false,damage=8,maxDamage=131} end
  end
  assert(not nativeRecordSelectedMiningUse(cut,2,{stack},current))
  worn=true
  local recorded,refresh=nativeRecordSelectedMiningUse(cut,2,{stack},current)
  assert(recorded and refresh and cut.damage==8 and dig.pending==cut)
  dig.pending=nil

  local ore={block='iron_ore',ore=true,visible=false}
  assert(nativeAccessAction(dig,ore)=='refuseHiddenFace' and dig.cells==south.cells and dig.index==1)
  assert(nativeAccessAction(dig,dryAir)=='advanceOpenFace' and dig.index==2)
  ore.visible=true
  assert(nativeAccessAction(dig,ore)=='handOffOre' and dig.cells==nil and dig.index==2
    and dig.attempted[south.key] and dig.opened[1].block=='dirt' and dig.steps==1)
  assert(not nativePreparedAccessFace(ore) and not nativePreparedAccessFace(dryStone))
  dryStone.fluidAdjacent=false
  assert(nativePreparedAccessFace(dryStone)=='cutAccessStone')
  dryStone.block='dirt'
  assert(nativePreparedAccessFace(dryStone)=='cutAccessSoil')
end

do
  local point={x=2,y=64,z=3,key='2,64,3',block='stone'}
  local prospect={attempted={},opened={'1,64,3'},work=0,unrelated='retained'}
  assert(nativeAccessCutState(point,nil)=='accessCutUnobserved')
  assert(nativeAccessCutState(point,{block='stone'})=='accessCutIntact')
  assert(nativeAccessCutState(point,{block='granite'})=='accessCutChanged')
  nativeBeginProspectOpening(prospect,point)
  nativeBeginProspectOpening(prospect,point)
  assert(prospect.active==point and #prospect.attempted==1 and prospect.work==1)
  assert(not nativeFinishProspectOpening(prospect,point,{block='granite'}) and prospect.active==point)
  assert(not nativeFinishProspectOpening(prospect,{key='3,64,3',block='stone'},{block='air'}))
  assert(prospect.active==point and #prospect.opened==1)
  assert(nativeFinishProspectOpening(prospect,point,{block='cave_air'}) and prospect.active==nil)
  assert(nativeFinishProspectOpening(prospect,point,{block='air'}))
  assert(#prospect.opened==2 and prospect.opened[2]=='2,64,3' and prospect.unrelated=='retained')
end

do
  local cut={x=2,y=64,z=3,block='stone',tool='stone_pickaxe',toolSlot=1,damage=0,maxDamage=131}
  local dig={pending=cut,cells={{x=2,y=64,z=3},{x=2,y=63,z=3}},index=1,
    opened={{x=1,y=64,z=3,block='stone',marker=true}},steps=0,stand={x=0.5,y=64,z=3.5}}
  local pick={slot=1,item='stone_pickaxe',damage=1,maxDamage=131,custom=false,count=1}
  assert(nativeAccessCutFitsPlan(dig))
  local stair={dig=dig}
  local face,cursor=nativePlanAccessFace(stair,dig)
  assert(face~=dig.cells[1] and face.x==cut.x and face.y==cut.y and face.z==cut.z and cursor==1)
  assert(nativeCheckAccessFace(stair,dig,face,cursor,{block='stone'},cut)=='continue')
  assert(nativeCheckAccessFace(stair,dig,face,cursor,{block='cave_air'},cut)=='reconcile')
  local action,reason=nativeCheckAccessFace(stair,dig,face,cursor,{block='granite'},cut)
  assert(not action and reason=='the retained access cut changed to another block')
  action,reason=nativeCheckAccessFace(stair,dig,face,cursor,nil,cut)
  assert(not action and reason=='the retained access cut is unavailable')
  dig.pending={x=cut.x,y=cut.y,z=cut.z,block=cut.block}
  assert(not nativeCheckAccessFace(stair,dig,face,cursor,{block='air'},cut))
  dig.pending=cut
  dig.index=2
  assert(not nativeAccessCutFitsPlan(dig) and not nativeCheckAccessFace(stair,dig,face,cursor,{block='air'},cut))
  local wrongFace,wrongCursor=nativePlanAccessFace(stair,dig)
  assert(not nativeCheckAccessFace(stair,dig,wrongFace,wrongCursor,{block='air'},cut))
  dig.index=1
  dig.cells[1].z=nil
  assert(not nativePlanAccessFace(stair,dig) and not nativeCheckAccessFace(stair,dig,face,cursor,{block='air'},cut))
  dig.cells[1].z=cut.z
  assert(not nativeCheckAccessFace({},dig,face,cursor,{block='air'},cut))
  assert(nativeApplyAccessOpening(dig,cut,nil,{pick})=='the retained access cut is unavailable')
  assert(nativeApplyAccessOpening(dig,cut,{block='granite'},{pick})=='the retained access cut changed to another block')
  pick.slot=2
  assert(nativeApplyAccessOpening(dig,cut,{block='air'},{pick})=='the opened access face has no confirmed tool-use receipt')
  assert(dig.pending==cut and #dig.opened==1 and dig.index==1)
  pick.slot=1
  local issue,applied=nativeApplyAccessOpening(dig,cut,{block='air'},{pick})
  assert(issue=='' and applied and dig.pending==nil and #dig.opened==2)
  assert(nativeCheckAccessFace(stair,dig,face,cursor,{block='air'},nil)=='continue')
  assert(dig.opened[1].marker and dig.opened[2].x==2 and dig.opened[2].block=='stone')
  assert(dig.index==1 and dig.steps==0 and dig.stand.x==0.5)
  issue,applied=nativeApplyAccessOpening(dig,cut,{block='air'},{pick})
  assert(issue=='' and not applied and #dig.opened==2)

  dig.steps=2
  dig.destination={x=2.5,y=63,z=3.5}
  local prior={steps=1}
  local search={dig=dig,access={prior},visited={},workHops=3}
  assert(not nativePlanAccessLanding(search,dig) and not nativeFinishAccessStep(search,dig,
    {x=2.5,y=63,z=3.5,grounded=true}))
  dig.index=#dig.cells+1
  local landing,window,radius=nativePlanAccessLanding(search,dig)
  assert(landing.x==2.5 and landing.y==63 and landing.z==3.5 and radius==.2)
  assert(table.concat(window,',')=='0,62,1,4,65,5')
  assert(not nativeAccessLandingSupported(search,dig,landing,nil,nil))
  local blocks={['2,62,3']='stone'}
  assert(nativeAccessLandingSupported(search,dig,landing,window,blocks))
  assert(not nativeAccessLandingSupported(search,dig,landing,{2,62,3,2,64,3},blocks))
  blocks['2,62,3']='magma_block'
  assert(not nativeAccessLandingSupported(search,dig,landing,window,blocks))
  blocks['2,62,3']='stone'
  blocks['2,64,3']='stone'
  assert(not nativeAccessLandingSupported(search,dig,landing,window,blocks))
  blocks['2,64,3']=nil
  blocks['2,65,3']='water'
  assert(not nativeAccessLandingSupported(search,dig,landing,window,blocks))
  blocks['2,65,3']=nil
  dig.destination.x=2.625
  assert(not nativeAccessLandingSupported(search,dig,landing,window,blocks))
  assert(not nativeFinishAccessStep(search,dig,{x=2.625,y=63,z=3.5,grounded=true},landing))
  dig.destination.x=2.5
  assert(not nativeFinishAccessStep(search,dig,{x=2.5,y=63,z=3.5,grounded=false}))
  assert(not nativeFinishAccessStep(search,dig,{x=2.5,y=64,z=3.5,grounded=true}))
  assert(not nativeFinishAccessStep(search,dig,{x=2.8,y=63,z=3.5,grounded=true},landing))
  assert(not nativeFinishAccessStep(search,dig,{x=2.5,y=63,grounded=true},landing))
  dig.pending=cut
  assert(not nativePlanAccessLanding(search,dig) and not nativeFinishAccessStep(search,dig,{x=2.5,y=63,z=3.5,grounded=true}))
  dig.pending=nil
  assert(dig.steps==2 and dig.cells and #search.visited==0 and search.workHops==3)
  local arrived={x=2.5,y=63,z=3.5,grounded=true}
  local initial={steps=0,index=2,cells={{x=2,y=64,z=3}},destination=dig.destination}
  local localLeg={dig=initial,visited={}}
  assert(nativeFinishAccessStep(localLeg,initial,{x=2.73,y=63,z=3.5,grounded=true})
    and initial.steps==1 and initial.cells==nil)
  assert(not nativeFinishAccessStep(localLeg,initial,arrived) and initial.steps==1)
  assert(nativeFinishAccessStep(search,dig,arrived,landing))
  assert(search.dig==nil and search.access[1]==prior and search.access[2]==dig and #search.access==2)
  assert(dig.steps==3 and dig.cells==nil and search.visited[1]==arrived and search.workHops==4)
  assert(not nativeFinishAccessStep(search,dig,arrived) and #search.access==2 and search.workHops==4)
end

do
  local target={x=0,y=64,z=0}
  local view={block='chest',containerSlots=2,items={
    {item='oak_log',count=62,maxCount=64,custom=false},
    {item='oak_log',count=1,maxCount=64,custom=true}}}
  local stock={{item='oak_log',carried=0,reserved=0,sources={
    {x=0,y=64,z=0,count=62},{x=30,y=64,z=0,count=64}}}}
  local plan=nativePlanWorksiteTimber(target,view,stock,64)
  assert(plan.count==2 and plan.source.x==30 and plan.target.x==0)
  stock[1].reserved=1
  assert(nativePlanWorksiteTimber(target,view,stock,64)==nil)
  stock[1].reserved=0
  view.items[1].custom=true
  assert(nativePlanWorksiteTimber(target,view,stock,64)==nil)
  local carried={{item='oak_log',count=2,slot=0,custom=true},
    {item='oak_log',count=1,slot=1,custom=false},{item='oak_log',count=1,slot=2,custom=false}}
  local deposit=nativeStagedTimberDeposit(carried,'oak_log',2)
  assert(deposit.slot==1 and deposit.count==1)
  assert(nativeStagedTimberDeposit(carried,'oak_log',3)==nil)
  assert(nativeStagedTimberDeposit(carried,'oak_log',2,1)==nil)
end
