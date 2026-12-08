assert(nativeWorkstationPlacement('crafting_table','crafting_table',2,1) == true)
assert(nativeWorkstationPlacement('furnace','air',1,1) == false)
assert(nativeWorkstationPlacement('furnace','furnace',1,1) == nil)
assert(nativeWorkstationPlacement('crafting_table','air',1,nil) == nil)
assert(nativeFieldStationFloor('air','air','air','stone',true,false) == 'stone')
assert(nativeFieldStationFloor('air','air','air','stone',false,false) == nil)
assert(nativeFieldStationFloor('air','water','air','dirt',true,false) == nil)
local room={['1,64,0']='glass',['1,65,0']='glass',['2,63,0']='grass_block',
  ['-2,63,0']='grass_block',['0,63,-2']='water',['0,63,2']='grass_block',['0,65,2']='stone'}
local stances=nativeWorkstationSites({-3,63,-3,3,66,3},room,{x=.5,y=64,z=.5},4.5)
do
  local site={['1,63,0']='farmland',['0,63,-1']='stone',['0,65,-1']='cobblestone',
    ['0,63,1']='grass_block',['0,64,1']='fern',['-1,64,0']='stone'}
  local point={x=0,y=64,z=0}
  local actor={x=1.2,y=64,z=.4}
  local furniture=nativeSideAccessStances(site,point,actor,'furniture')
  assert(#furniture==2 and furniture[1].x==1 and furniture[2].z==1)
  local sapling=nativeSideAccessStances(site,point,actor,'sapling')
  assert(#sapling==1 and sapling[1].z==1)
  local road=nativeSideAccessStances(site,point,actor,'recessedRoad')
  assert(#road==4 and road[1].x==1 and road[1].y==64 and road[2].z==-1 and road[2].y==66)
  assert(road[3].z==1 and road[4].x==-1 and road[4].y==65)
end
assert(#stances==1 and stances[1].x==-2 and stances[1].y==64 and stances[1].z==0)
do
  local feet={x=.5,y=64,z=.5,grounded=true}
  local site={-3,63,-3,3,66,3}
  local open={['2,63,0']='grass_block',['-2,63,0']='grass_block',['0,63,2']='grass_block'}
  local west={x=-2,y=64,z=0}
  local east={x=2,y=64,z=0}
  local default=nativeWorkstationSites(site,open,feet,4.5)
  assert(#default==3 and default[1].x==2)
  local recovery=nativeWorkstationSites(site,open,feet,4.5,west)
  assert(#recovery==3 and recovery[1].x==-2 and recovery[2].x==2)
  local outside=nativeWorkstationSites(site,open,feet,4.5,west,east,{-2,63,-1,-1,70,1})
  assert(#outside==1 and outside[1].z==2)
  assert(nativeWorkstationOccupied(west,{{x=-1.25,y=65,z=.5}}))
  assert(not nativeWorkstationOccupied(west,{{x=-1.25,y=66,z=.5}}))
  assert(nativeLevelWorkstationStance(feet) and not nativeLevelWorkstationStance({y=64.5,grounded=true}))
end
assert(nativeFieldStationFloor('air','air','air','oak_planks',true,false,false)=='oak_planks')
assert(nativeFieldStationFloor('air','air','air','oak_planks',true,false)==nil)
local slots={{item='crafting_table',slot=3,count=2,custom=false},
  {item='crafting_table',slot=4,count=5,custom=true},{item='crafting_table',slot=5,count=7}}
assert(nativeOrdinaryInventory(slots).crafting_table==2)
do
  local progress=nativeBlueprintProgress()
  local stand={x=3,z=-4,h=1}
  local offer={index=2,key='3,-4,1:3,65,-3'}
  nativeBlueprintPlacement(progress,offer,false)
  assert(progress.failed[offer.key] and progress.active==0)
  nativeBlueprintStand(progress,stand,4,true,false)
  assert(progress.active==4 and progress.stance=='3,-4,1' and progress.unreachable[progress.stance])
  nativeBlueprintStand(progress,{x=5,z=-4,h=0},5,false,false)
  assert(progress.active==4 and progress.unreachable['5,-4,0'])
  local before={['3,64,-4']='dirt'}
  nativeBlueprintRefresh(progress,before,{['3,64,-4']='dirt'})
  assert(progress.failed[offer.key] and progress.unreachable[progress.stance])
  local first,reordered={},{}
  for x=1,80 do first[x..',64,0']='dirt' end
  for x=80,1,-1 do reordered[x..',64,0']='dirt' end
  assert(nativeUnchangedShell(first,reordered))
  nativeBlueprintRefresh(progress,first,reordered)
  assert(progress.failed[offer.key] and progress.unreachable[progress.stance])
  nativeBlueprintPlacement(progress,offer,true)
  assert(not _G.next(progress.failed) and progress.unreachable[progress.stance])
  nativeBlueprintRefresh(progress,before,{['3,64,-4']='stone'})
  assert(not _G.next(progress.unreachable) and not _G.next(progress.failed) and progress.active==4)
end
do
  local plan=nativeHousePlan(1,2,5,6,64,'oak','west')
  plan.material='cobblestone'
  local entry=nativeBuildingEntry('retained_shell','requested storage',plan,'planned')
  local crimson=nativeHousePlan(1,2,5,6,64,'oak','west')
  crimson.material='crimson_planks'
  local demand=nativeShellMaterialWork(crimson,{})
  assert(demand.timber and demand.separatePlanks and demand.needsDoor and demand.planks=='oak_planks')
  assert(demand.shell=='crimson_planks' and demand.needed>0)
  local joinery=nativeShellJoineryWork(demand,6,1)
  assert(joinery.needed==9 and joinery.keep==3 and not joinery.useShellSupply)
  local supply={item='cobblestone',held=9}
  entry.shellSupply,entry.doorSupply,entry.logSupply=supply,{item='oak_door'},{item='oak_log'}
  entry.joinerySupply,entry.joineryLogSupply={item='oak_planks'},{item='oak_log'}
  assert(nativeBuildingShellMode(entry)=='shellBuild')
  assert(nativeStageBuildingShell(entry).building=='retained_shell' and entry.state=='building')
  assert(nativeShellDoorSupply(entry,'air') and not nativeShellDoorSupply(entry,'birch_door'))
  local observed={}
  for _,cell in ipairs(nativeHouseCells(plan)) do
    observed[('%d,%d,%d'):format(cell.x,cell.y,cell.z)]=cell.floor and 'dirt' or 'cobblestone'
  end
  local lower=('%d,%d,%d'):format(plan.doorX,65,plan.doorZ)
  local upper=('%d,%d,%d'):format(plan.doorX,66,plan.doorZ)
  observed[lower]='oak_door'
  assert(not nativeFinishBuildingShell(entry,observed) and entry.shellSupply==supply)
  observed[upper]='birch_door'
  assert(not nativeFinishBuildingShell(entry,observed) and entry.state=='building' and entry.doorSupply)
  observed[upper]='oak_door'
  local done=nativeFinishBuildingShell(entry,observed)
  assert(done.phase=='building shell finished' and done.building=='retained_shell' and entry.state=='shell')
  assert(entry.plan==plan and not entry.shellSupply and not entry.doorSupply and not entry.logSupply)
  assert(not entry.joinerySupply and not entry.joineryLogSupply and nativeBuildingShellMode(entry)=='shellCheck')
  assert(not nativeStageBuildingShell(entry) and not nativeFinishBuildingShell(entry,observed))
end
do
  local workshop={id='original_workshop'}
  local chest={x=8,y=65,z=9,item='chest',category='wood'}
  local station={x=6,y=65,z=9,item='crafting_table'}
  assert(nativeFurnitureObservation(chest,nil)=='fixtureUnknown')
  assert(nativeFurnitureObservation(chest,{block='spruce_planks'})=='fixtureOccupied')
  assert(nativeFurnitureObservation(chest,{block='snow'})=='fixturePlaceable')
  assert(not nativeFurnitureReceipt(workshop,chest,{block='air'}) and not chest.storageId)
  local settled=nativeFurnitureReceipt(workshop,chest,{block='chest',storageId='physical-chest'})
  assert(settled.checkpoint.building=='original_workshop' and settled.checkpoint.item=='chest')
  assert(not settled.station and chest.storageId=='physical-chest')
  local table=nativeFurnitureReceipt(workshop,station,{block='crafting_table'})
  assert(table.station.key=='crafting_table' and table.station.position.x==6)
  assert(not nativeFurnitureReceipt({id='requested',requestedKind='house'},station,{block='crafting_table'}).station)
  local remaining=nativeFurnitureRemaining({{item='chest',block='air'},{item='chest',block='chest'},{item='torch',block='grass'}})
  assert(remaining.chest==1 and remaining.torch==1 and not remaining.crafting_table)
  assert(not nativeFurnitureRemaining({{item='chest'}}))
  local budget=nativeFurnitureBudget(3,1,5,2,0)
  assert(budget.planks==24 and budget.signBatches==1)
end
do
  local anchor={x=8.5,y=64.5,z=12.5}
  local near={x=4.5,y=64,z=12.5}
  local far={x=4.4,y=64,z=12.5}
  local entry={id='original_house',state='shell',plan=nativeHousePlan(6,10,10,14,63,'oak','west')}
  entry.plan.material='stone_bricks'
  local work=nativePlanBuildingWork(entry.id,'house',anchor,far,false)
  assert(work.purpose=='requested house' and work.approach.x==anchor.x and work.approach.z==anchor.z)
  assert(not nativePlanBuildingWork(entry.id,'house',anchor,near,false).approach)
  assert(not nativePlanBuildingWork(entry.id,'house',anchor,far,true).approach)
  local refused=nativeAdmitBuildingWork(entry,'cobblestone','house',true)
  assert(refused.problem and not entry.requestedKind and entry.plan.material=='stone_bricks')
  assert(nativeAdmitBuildingWork(entry,'stone_bricks','house',true).requestedKind=='house' and entry.requestedStorage)
  local failed=nativeFinishBuildingWork(entry,entry.id,false,'changed doorway')
  assert(not failed.announce and entry.state=='shell' and entry.blocker=='changed doorway')
  local done=nativeFinishBuildingWork(entry,entry.id,true)
  assert(done.announce and not done.clearStoneSurvey and entry.state=='complete' and not entry.blocker)
  assert(not nativeFinishBuildingWork(entry,entry.id,true).announce)
  assert(nativeFinishBuildingWork({state='shell'},'bulk_store',true).clearStoneSurvey)
  assert(entry.id=='original_house' and entry.plan.material=='stone_bricks' and entry.requestedKind=='house')
end
do
  local plan=nativeHousePlan(-10,-8,-6,-4,63,'spruce','north')
  plan.material='stone_bricks'
  local entry=nativeBuildingEntry('retained_store','requested storage',plan,'shell')
  assert(entry.plan==plan and entry.state=='shell' and entry.footprint.y0==63 and entry.footprint.y1==67)
  assert(entry.footprint.x0==-10 and entry.footprint.z1==-4)
  assert(entry.entrance.x==-8 and entry.entrance.y==64 and entry.entrance.z==-9)
  local fromOutside=nativeEnterBuilding(entry,{x=-8.5,y=64.5,z=-9.8})
  assert(fromOutside.approach.x==-8 and fromOutside.approach.z==-9)
  assert(fromOutside.inside.x==-8 and fromOutside.inside.y==64 and fromOutside.inside.z==-7)
  local fromInside=nativeEnterBuilding(entry,{x=-8.5,y=64.5,z=-6.5})
  assert(not fromInside.approach and fromInside.inside.z==-7)
  assert(not nativeEnterBuilding({plan=plan},{x=-8.5,y=64,z=-7.5}))
end
do
  local home={x0=-9,x1=-5,z0=-2,z1=2,floorY=63,wood='spruce'}
  local here={x=-12.5,y=67.5,z=7.5,strict=true}
  local exact=nativeBuildingSiteSearch(home,here)
  assert(exact.requested and not exact.surveyTerrain and exact.center.x==-13 and exact.center.y==67)
  assert(#exact.lots==1 and exact.lots[1].x==-13 and exact.lots[1].z==7)
  local plans=nativeBuildingLotPlans(exact,exact.lots[1],'cobblestone',{x=-11,y=64,z=7})
  assert(#plans==3 and plans[1].floorY==67 and plans[2].floorY==66 and plans[3].floorY==68)
  assert(plans[1].material=='cobblestone' and plans[1].planks=='spruce_planks' and plans[1].doorX==-11)
  here.strict=false
  local flexible=nativeBuildingSiteSearch(home,here)
  assert(flexible.requested and flexible.surveyTerrain and #flexible.lots==0)
  local observed={x=0,y=70,z=20}
  plans=nativeBuildingLotPlans(flexible,observed,'stone_bricks',{x=-17,y=68,z=7})
  assert(#plans==1 and plans[1].floorY==70 and plans[1].material=='stone_bricks')
  local localWork=nativeBuildingSiteSearch(home)
  assert(not localWork.requested and #localWork.lots==24 and localWork.center.x==-7)
  assert(#nativeBuildingLotPlans(localWork,localWork.lots[1],nil,{x=-7,y=64,z=0})==3)
  assert(#nativeBuildingLotPlans(localWork,localWork.lots[1],nil,{x=10,y=64,z=0})==0)

  local buildings={}
  local retained,search=nativeBeginBuildingSite(buildings,'fixed',home,{x=-12.5,y=67.5,z=7.5})
  assert(not retained and search.requested and not search.surveyTerrain)
  for _,height in ipairs({67,66,68}) do
    local attempt=nativeNextBuildingSite(search,search.lots,'fixed','cobblestone')
    assert(attempt.plan.floorY==height and attempt.plan.material=='cobblestone')
    assert(attempt.refusal.phase=='surveying building sites' and attempt.refusal.building=='fixed'
      and attempt.refusal.x==-13 and attempt.refusal.z==7)
  end
  local absent,reason=nativeNextBuildingSite(search,search.lots,'fixed','cobblestone',nil,'floor changed')
  assert(not absent and reason=='no clear, level building site found: floor changed')
  local _,nearby=nativeBeginBuildingSite(buildings,'upkeep',home)
  local first=nativeNextBuildingSite(nearby,nearby.lots,'upkeep',nil,{x=-7,y=64,z=0})
  local second=nativeNextBuildingSite(nearby,nearby.lots,'upkeep',nil,{x=100,y=64,z=100})
  assert(first.plan.floorY==63 and second.plan.floorY==62 and first.plan.x0==second.plan.x0)

  assert(not nativeReserveBuildingSite(buildings,'fixed','requested storage',plans[1],false,'blocked'))
  assert(not buildings.fixed)
  local chosen=plans[1]
  chosen.savedExtension='original'
  local entry,checkpoint=nativeReserveBuildingSite(buildings,'fixed','requested storage',chosen,true)
  assert(buildings.fixed==entry and entry.plan==chosen and entry.plan.savedExtension=='original'
    and checkpoint.phase=='planning building' and checkpoint.building=='fixed')
  local same,ignored=nativeBeginBuildingSite(buildings,'fixed',nil,nil)
  assert(same==entry and not ignored)
  same,ignored=nativeReserveBuildingSite(buildings,'fixed','new purpose',{},true)
  assert(same==entry and not ignored and same.purpose=='requested storage')
end
assert(nativeMaterialSlotReady(slots,{item='crafting_table',held=1},3))
assert(not nativeMaterialSlotReady(slots,{item='crafting_table',held=1},4))

do
  local uneven={x=10,y=64,z=10,top=69,cells={
    {x=10,y=64,z=10,top=69},{x=10,y=64,z=11,top=67},
    {x=11,y=64,z=10,top=67},{x=11,y=64,z=11,top=67}}}
  local feet={x=9.5,y=64,z=10.5}
  assert(nativeWholeTrunkReach(uneven,feet,1.62,4.3),
    'the reached tall column must not impose its cap on the shorter far column')
  assert(nativeTreeCutReach({x=10,y=69,z=10},feet,1.62,4.3)=='reachableCut')
  assert(nativeTreeCutReach({x=11,y=69,z=11},feet,1.62,4.3)=='aboveReach')
  assert(nativeTreeCutReach({x=11,y=59,z=11},feet,1.62,4.3)=='outsideReach')
  assert(#nativeScaffoldStands(uneven,{{x=9.5,y=64,z=10.5,score=0}},1.62,4.3,4)==0)
  uneven.cells[4].top=69
  assert(not nativeWholeTrunkReach(uneven,feet,1.62,4.3))
end

do
  local home={state="existing",plan={},entrance={}}
  local shed={state="complete",plan={},entrance={}}
  local outside={state="complete",observed=true,plan={},entrance={}}
  assert(nativeMaintainedBuilding("home",home,true) and not nativeMaintainedBuilding("home",home,false))
  assert(not nativeMaintainedBuilding("outside",outside,true))
  local ids={"home","shed","outside"}
  local entries={home=home,shed=shed,outside=outside}
  local state={pending={shed={}},review={},inspected={home=1000,shed=1000}}
  assert(nativeBuildingMaintenanceDue(ids,entries,state,true,25000)=="shed")
  state.review.shed={reason="edited"}
  assert(nativeBuildingMaintenanceDue(ids,entries,state,true,25000)=="home")
  assert(nativeBuildingMaintenanceDue(ids,entries,state,true,24999)==nil)
  local planned={}
  for i=1,17 do planned[i]={x=i,y=64,z=1,item="oak_planks"} end
  local bounded=nativeBuildingRepairCells(planned)
  assert(#bounded==16 and bounded[16].x==16)
  local edits={['1,64,1']='workshop|break|0'}
  local observed={['2,64,1']='oak_planks',['3,64,1']='snow'}
  local repair=nativeBuildingRepairTargets(bounded,observed,edits)
  assert(repair.problem=='' and #repair.cells==14 and repair.cells[1].x==3)
  observed['3,64,1']='glass'
  repair=nativeBuildingRepairTargets(bounded,observed,edits)
  assert(#repair.cells==0 and repair.problem:find("changed before repair",1,true))
  local plan={x0=0,x1=4,z0=0,z1=4,floorY=63,height=3,doorX=0,doorZ=2,
    planks="oak_planks",door="oak_door",log="oak_log"}
  local furniture={{x=1,y=64,z=2,item="chest",category="wood"},{x=3,y=64,z=2,item="crafting_table"}}
  local needed=nativeBuildingRepairMaterials(plan,{{x=1,y=66,z=1,item="oak_planks"}},furniture)
  assert(needed.shell=="oak_planks" and needed.sign=="oak_sign" and needed.labels==1 and needed.high)
  assert(nativeBuildingRepairPlankTarget(needed,furniture,6,2,0,0)==22)
  assert(nativeBuildingRepairPlankTarget(needed,furniture,0,3,1,1)==1)
end

local site = {['2,63,0']='dirt', ['3,64,0']='stone', ['1,64,0']='snow'}
local x,y,z,face,ax,ay,az,order = nativePlacementFrom(site,.5,65.27,.5,2,64,0,4.5,nil,true,true)
assert(x==2 and y==63 and z==0 and face==1 and ax==2.5 and ay==64 and az==.5 and order==1)
local nextX,_,_,nextFace,_,_,_,nextOrder = nativePlacementFrom(site,.5,65.27,.5,2,64,0,4.5,order,true,false)
assert(nextX==3 and nextFace==4 and nextOrder==6)
assert(nativePlacementRayClear(site,.5,65.27,.5,ax,ay,az,x,y,z,4.5))
do
  local aims=nativePlacementAims(site,.5,65.27,.5,ax,ay,az,x,y,z,face,4.5)
  assert(#aims>0 and aims[1].x==ax and aims[1].y==ay and aims[1].z==az)
  for _,aim in ipairs(aims) do
    assert(nativePlacementRayClear(site,.5,65.27,.5,aim.x,aim.y,aim.z,x,y,z,4.5))
  end
  assert(nativePlacementHit({x=x,y=y,z=z,face=face,block='stone'},2,64,0,x,y,z,face))
  assert(not nativePlacementHit({x=x,y=y,z=z,face=face+1,block='stone'},2,64,0,x,y,z,face))
  assert(nativePlacementHit({x=2,y=64,z=0,face=face,block='fern'},2,64,0,x,y,z,face))
  assert(not nativePlacementHit({x=2,y=64,z=0,face=face,block='chest'},2,64,0,x,y,z,face))
end

do
  local aim=nativeTopUseAim(-4,63,6,true)
  assert(aim.x==-3.5 and aim.y==63.9 and aim.z==6.5 and aim.attempts==2)
  assert(nativeTopUseAim(-4,63,6,false).attempts==1)
  local ground={x=-4,y=63,z=6,face=1,block='dirt'}
  assert(nativeTopUseHit(ground,-4,63,6,'dirt'))
  assert(not nativeTopUseHit(ground,-4,63,6,'grass_block'))
  assert(not nativeTopUseHit(ground,-4,63,7,nil))
  assert(not nativeTopUseHit({x=-4,y=63,z=6,face=2},-4,63,6,nil))
  assert(not nativeTopUseHit(nil,-4,63,6,nil))
  local dx,dy,dz=nativePlacementReadOffset(-3.2,64.7,5.99,-4,64,6)
  assert(dx==0 and dy==0 and dz==1)
  assert(nativeOrdinaryTopUseOutcome({block='wheat'},'wheat',nil)=='topUseApplied')
  assert(nativeOrdinaryTopUseOutcome({block='air'},'wheat','the ordinary block supply changed')=='topUseFailed')
  assert(nativeOrdinaryTopUseOutcome(nil,'wheat','the ordinary block supply changed')=='topUseRetry')
  assert(nativeOrdinaryTopUseOutcome(nil,'wheat','the observed placement cell changed or is out of reach')=='topUseFailed')
end
site['1,64,0']='oak_leaves'
assert(not nativePlacementRayClear(site,.5,65.27,.5,ax,ay,az,x,y,z,4.5))
assert(not nativePlacementFrom(site,.5,65.27,.5,2,64,0,4.5,nil,true,true))
assert(not nativePlacementFrom(site,-5.5,65.27,.5,2,64,0,4.5,nil,false,true))
assert(bodyOverlaps(.5,64,.5,0,65,0) and not bodyOverlaps(.5,64,.5,1,64,0))

