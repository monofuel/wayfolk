do
  local shell={x=-2,y=64,z=3}
  local target={x=-9,y=64,z=-2}
  local original={destination='farm',widthPlan=2,target=target}
  local value={buildings={mill={state='shell',entrance=shell},unfinished={state='reserved',entrance=target}},
    roads={field=original}}
  local main={x0=-7,z0=-4,z1=-1,floorY=63}
  local completed={id='farm_plot_2',requested=true,state='complete',x0=-6,x1=-3,z0=8,floorY=64}
  local pending={id='farm_plot_3',requested=true,state='reserved'}
  assert(nativeRoadForDestination(value,'farm')==original and nativeRoadForDestination(value,'mill')==nil)
  local endpoints=nativeRoadEndpoints(value,main,{completed,pending})
  assert(endpoints.mill==shell and endpoints.unfinished==nil and endpoints.farm==target)
  assert(endpoints.farm_plot_2.x==-5 and endpoints.farm_plot_2.y==65 and endpoints.farm_plot_2.z==7)
  assert(endpoints.farm_plot_3==nil and nativeRoadEndpoints(value).farm==nil)
  original.widthPlan=nil
  endpoints=nativeRoadEndpoints(value,main)
  assert(endpoints.farm.x==-8 and endpoints.farm.y==64 and endpoints.farm.z==-3)
  assert(nativeRoadEndpoints(value,{x0=-7}).farm==nil)
  local candidate={road='branch',node={x=-9,y=63,z=-2}}
  assert(nativeChosenRoadSource(candidate,'mill',shell,nil)==nil)
  assert(nativeChosenRoadSource(candidate,'mill',shell,{reached=false})==nil)
  local choice=nativeChosenRoadSource(candidate,'mill',shell,{reached=true})
  assert(choice.target==shell and choice.road=='branch' and choice.destination=='mill')
  assert(choice.source.x==-9 and choice.source.y==64 and choice.source.z==-2)
end

do
  local home={x=0,y=64,z=10}
  local far={x=32,y=64,z=10}
  local branch={x=23,y=64,z=10}
  local remembered={id='retained',destination='workshop',source=branch,sourceRoad='home:mill',
    target=far,route='24,63,10',floorConflict={x=24,y=63,z=10},slabSupply={held=3}}
  local value={roads={retained=remembered}}
  local endpoints={home=home,workshop=far,field={x=5,y=64,z=10},other={x=32,y=64,z=11}}
  assert(nativeRoadPlanAdmission(value,endpoints,'workshop').road==remembered)
  local repair=nativeRoadPlanAdmission(value,endpoints,'workshop',remembered)
  assert(repair.source==branch and repair.sourceRoad=='home:mill' and repair.target==far and not repair.connect)
  assert(remembered.route=='24,63,10' and remembered.floorConflict.x==24 and remembered.slabSupply.held==3)
  local connection=nativeRoadPlanAdmission(value,endpoints,'other')
  assert(connection.connect and connection.source==home and connection.target==endpoints.other)
  assert(not nativeRoadPlanAdmission(value,endpoints,'field').connect)
  local invalid,why=nativeRoadPlanAdmission(value,{workshop=far},'workshop')
  assert(invalid==nil and why=='road endpoints are not remembered')

  local function phases(repairRequested,version)
    local work={}
    local road={networkRouting=version}
    local name,cursor=nativeNextRoadPreparation(nil,road,repairRequested)
    while name do
      work[#work+1]=name
      if name=='roadPrepReplan' then road={networkRouting=2} end
      name,cursor=nativeNextRoadPreparation(cursor,road,repairRequested)
    end
    return table.concat(work,',')
  end
  local original='roadPrepFloor,roadPrepRecord,roadPrepWiden,roadPrepLights,roadPrepGrade,'
  local finish='roadPrepEndpoint,roadPrepSteps'
  assert(phases(true,2)==original..finish and phases(false,nil)==original..finish)
  assert(phases(true,nil)==original..'roadPrepReplan,roadPrepWidenRepair,roadPrepGradeRepair,'..finish)
end

do
  local base={['1,62,2']='gravel',['1,61,2']='sand',['1,60,2']='stone'}
  assert(nativeRoadRecessibleGround(base,1,63,2))
  base['2,64,2']='water'
  assert(not nativeRoadRecessibleGround(base,1,63,2))
  base['2,64,2']=nil;base['1,60,2']=nil
  assert(not nativeRoadRecessibleGround(base,1,63,2))
  assert(nativeRoadClearance('spruce_wall_sign') and nativeRoadClearance(nil))
  assert(not nativeRoadClearance('oak_planks'))
  local tile={x=-1,y=64,z=2,block='oak_slab'}
  local site={['-1,63,2']='stone',['-1,64,2']='stone',['-1,65,2']='oak_planks'}
  local raised=nativeRoadRecession(tile,site,true)
  assert(raised.raisedMaterial=='oak_planks' and raised.tool=='pickaxe' and not raised.reason)
  assert(nativeRoadRecession(tile,site,false).reason:find('unexpected oak_planks',1,true))
  site['-1,65,2']=nil
  site['-1,64,2']='oak_slab'
  assert(nativeRoadRecession(tile,site,false).finished)
  site['-1,65,2']='snow'
  assert(not nativeRoadRecession(tile,site,false).finished)
  site['-1,64,2']=nil
  assert(nativeRoadRefillAdmission(tile,site,false,true).action=='floorRefill')
  site['0,64,2']='water'
  assert(nativeRoadRefillAdmission(tile,site,false,true).reason:find('safe dry support',1,true))
  site['0,64,2']=nil
  site['-1,64,2']='snow'
  assert(nativeRoadRefillAdmission(tile,site,false,false).action=='floorRefill')
  assert(nativeRoadRefillAdmission(tile,site,false,true).action=='floorContinue')
  assert(nativeRoadRefillAdmission(tile,nil,false,true).action=='floorWait')
  assert(nativeRaisedRoadWork(tile,'','spruce_planks').action=='refuseRoadBlock')
  local cut=nativeRaisedRoadWork(tile,'oak_planks','oak_planks')
  assert(cut.action=='cutRoadBlock' and cut.tool=='axe' and cut.edit.kind=='remove raised road')
  assert(cut.edit.y==65 and cut.edit.material=='oak_slab' and cut.edit.original=='oak_planks')
  assert(nativeRaisedRoadWork(tile,'oak_planks','spruce_planks').action=='refuseRoadBlock')
  assert(nativeRaisedRoadWork(tile,'oak_planks','air').action=='keepRoadBlock')
  assert(nativeRaisedRoadWork(tile,'oak_planks','snow').action=='clearRoadSnow')
  local ground=nativeRecessedRoadGroundWork(tile,'dirt_path')
  assert(ground.tool=='shovel' and ground.edit.kind=='replace road ground' and ground.edit.y==64)
  assert(nativeRoadFloorHit(ground.edit,{x=-1,y=64,z=2,block='dirt_path'}))
  assert(not nativeRoadFloorHit(ground.edit,{x=-1,y=65,z=2,block='dirt_path'}))
  assert(not nativeRoadFloorHit(ground.edit,{x=-1,y=64,z=2,block='stone'}))
  assert(nativeRecessedRoadGroundWork(tile,'air').action=='refillRoadBlock')
  assert(nativeRecessedRoadGroundWork(tile,'bricks').action=='refuseRoadBlock')
  assert(nativeRoadGroundTool('podzol')=='shovel')
  local clear=nativeRoadSoilWork(tile,'dirt','snow')
  assert(clear.action=='flattenClear' and clear.edit.kind=='flattening road soil')
  assert(clear.edit.x==-1 and clear.edit.y==64 and clear.edit.z==2)
  assert(clear.edit.original=='dirt' and clear.edit.cover=='snow' and clear.edit.material=='dirt_path')
  assert(nativeRoadSoilWork(tile,'dirt','air').action=='flattenSoil')
  assert(nativeRoadSoilWork(tile,'dirt','oak_planks').action=='flattenBlocked')
  assert(nativeRoadSoilWork(tile,'dirt',nil).edit==nil)
  assert(nativeRoadSoilWork(tile,'dirt_path','air').action=='flattenComplete')
end

do
  local low={x=-1,y=63,z=4,block='oak_slab'}
  local own={x=0,y=63,z=4,block='oak_slab'}
  local roof={x=1,y=65,z=4,block='oak_slab'}
  local nodes={low,own}
  local shared={['-1,63,4']='mill'}
  local steps={['-1,63,4']=true}
  local kept={['-1,63,4']=true}
  local cells=nativeLowerRoadCells(nodes,nil,64)
  local allowed=nativeRoadGradeChecks(cells,shared,steps,nil,64)
  local neighbor={id='neighbor',block='oak_slab',route='1,63,2,oak_slab',steps={['1,63,2']=true}}
  assert(nativeRoadGradeNeighbor(neighbor,'neighbor')==nil)
  local tiles,owner=nativeRoadGradeNeighbor(neighbor,'workshop')
  assert(owner=='neighbor' and #tiles==1 and tiles[1].y==63 and tiles[1].double)
  local sharedStep={cell=tiles[1],canObserve=true}
  local cell,approach=nativeRoadGradeObservation(sharedStep,{x=-20,y=64,z=2})
  assert(cell.x==1 and cell.y==63 and cell.z==2 and approach)
  cell,approach=nativeRoadGradeObservation(sharedStep,{x=-19,y=64,z=2})
  assert(cell.y==63 and not approach)
  sharedStep.canObserve=false
  assert(nativeRoadGradeObservation(sharedStep,{x=0,y=64,z=2})==nil)
  assert(#allowed==1 and allowed[1].owner=='mill' and allowed[1].canObserve)
  assert(not nativeRoadGradeChecks(cells,shared,steps,kept,64)[1].canObserve)
  local indexed,full={},{}
  local marked={x=low.x,y=low.y,z=low.z,double=true}
  local cursor,examined=nativeIndexGradeRoad({marked,own},'mill',indexed,full,1,255)
  assert(cursor==2 and examined==256 and not indexed['0,63,4'])
  cursor,examined=nativeIndexGradeRoad({marked,own},'mill',indexed,full,cursor,examined)
  assert(cursor==nil and examined==257 and indexed['0,63,4']=='mill' and full['-1,63,4'])
  nativeIndexGradeRoad({low},'branch',indexed,full,1,examined)
  assert(indexed['-1,63,4']=='branch' and full['-1,63,4'])
  local check=allowed[1]
  local dry={block='oak_slab',slabType='double',waterlogged=false}
  local issue,key=nativeAcceptRoadGradeStep(check,{block='spruce_slab',slabType='double',waterlogged=false})
  assert(issue and key=='-1,63,4' and not check.confirmed)
  assert(nativeAcceptRoadGradeStep(check,{block='oak_slab',slabType='double',waterlogged=true}) and not check.confirmed)
  assert(nativeAcceptRoadGradeStep(check,{block='oak_slab',slabType='bottom',waterlogged=false}) and not check.confirmed)
  local savedOverlap=nativeRoadGradeChecks(cells,shared,steps,kept,64)[1]
  assert(nativeAcceptRoadGradeStep(savedOverlap,dry) and not savedOverlap.confirmed)
  local road={id='branch',block='oak_slab',route='-1,63,4;0,63,4',
    shoulder='0,63,5,spruce_slab',retained='0,63,6,oak_slab',steps=steps,retired={},progress=2}
  assert(nativeAdmitRoadGrade(road,nodes,cells,allowed,steps,64) and not road.grade)
  assert(nativeAcceptRoadGradeStep(check,dry)==nil and check.confirmed)
  assert(nativeAdmitRoadGrade(road,{low,own,roof},cells,allowed,steps,64):find('full block below') and not road.grade)
  local deeper={x=0,y=61,z=4,block='oak_slab'}
  assert(nativeAdmitRoadGrade(road,nodes,{low,deeper},allowed,steps,64):find('more than one block') and not road.grade)
  local problem,admitted,staged=nativeAdmitRoadGrade(road,nodes,cells,allowed,steps,64)
  assert(not problem and staged and admitted['-1,63,4'])
  assert(road.grade['-1,63,4']==nil and road.grade['0,63,4'].y==63)
  local legacy={block='oak_slab',route=road.route}
  local legacyKept,legacyConfirmed={},{}
  assert(nativeAcceptRoadGradeStep(low,dry,legacyKept,legacyConfirmed)==nil)
  assert(legacyKept['-1,63,4'] and legacyConfirmed[1]==low)
  assert(nativeRoadGradeSlope(nodes,cells,legacyConfirmed,steps,road.steps,64)=='')
  assert(nativeStageRoadGrade(legacy,legacyKept,64) and not legacy.grade['-1,63,4'])
  assert(not nativeStageRoadGrade(legacy,{},64) and legacy.grade['0,63,4'].y==63)
  local levelled=nativeLevelRoadTiles(nodes,kept,64)
  assert(levelled[1].y==63 and levelled[2].y==64)
  assert(nativeRecordRestoredRoadCell(road,own,false).road=='branch')
  assert(road.grade['0,63,4'].done and not road.levelled and road.progress==2)
  assert(nativeFinishRoadRestorations(road,false,kept,64))
  assert(road.levelled and road.progress==0 and road.steps==steps)
  assert(road.route=='-1,63,4,oak_slab;0,64,4,oak_slab')
  assert(road.shoulder=='0,64,5,spruce_slab' and road.retained=='0,64,6,oak_slab')
  assert(nativeRecordRestoredRoadCell(road,own,true).phase=='recovering the redundant road spur')
  assert(road.retired['0,63,4'] and nativeFinishRoadRestorations(road,true) and road.spurRetired)
  local invalid={id='old',block='oak_slab',route='0,63,4',shoulder='',retained='bad',progress=3}
  assert(nativeFinishRoadRestorations(invalid,false,{},64)==nil)
  assert(invalid.route=='0,63,4' and invalid.progress==3 and not invalid.levelled)
end

do
  local road={id='branch',block='oak_slab',route='0,63,0;1,64,0',
    shoulder='0,63,1;1,64,1',offset={x=1,z=1}}
  local steps=nativePlanRoadSteps(road,{branch=road})
  assert(not steps.replan and steps.steps[1]=='0,63,0' and steps.steps[2]=='0,63,1')
  local existing={id='older',block='oak_slab',route='0,63,0'}
  local network={older=existing,branch=road}
  assert(nativePlanRoadSteps(road,network).replan)
  existing.steps={['0,63,0']=true}
  steps=nativePlanRoadSteps(road,network)
  assert(not steps.replan and steps.steps[1]=='0,63,0' and steps.steps[2]=='0,63,1')
  local protected=nativeProtectedRoadSteps('branch',network)
  assert(protected['0,63,0'] and not protected['0,63,1'])

  road.steps=protected
  local cells=nativeRoadWalkCells(road)
  assert(#cells==8 and cells[1].surface.double and cells[4].x==1 and cells[4].z==1)
  assert(cells[6].x==2 and cells[6].z==0 and cells[6].surface==nil)
  local step=cells[1].surface
  assert(nativeRoadWalkingHeight(step,{block='oak_slab',slabType='double'})==64)
  assert(nativeRoadWalkingHeight(step,{block='oak_slab',slabType='bottom'})==nil)
  local bottom=cells[3].surface
  assert(nativeRoadWalkingHeight(bottom,{block='oak_slab',slabType='bottom'})==63.5)
  assert(nativeRoadWalkingHeight(bottom,{block='oak_slab',slabType='bottom',waterlogged=true})==nil)
  assert(nativeRoadWalkingHeight(bottom,{block='stone'})==nil)
  assert(nativeRoadWalkingHeight(bottom,nil)==nil)
  assert(nativeRoadWalkingHeight({block='dirt_path',y=63},{block='dirt_path'})==64)
  local lane=cells[3]
  local dry={block='oak_slab',slabType='bottom',waterlogged=false}
  local goal=nativeRoadWalkTarget(lane,dry)
  assert(goal.x==lane.x+.5 and goal.y==63.5 and goal.z==lane.z+.5)
  local footing=nativeRoadWalkFooting(goal,{y=63.5})
  assert(footing.body==0 and footing.level==0 and footing.support==-1)
  footing=nativeRoadWalkFooting({y=64},{y=63.5})
  assert(footing.level==1 and footing.support==0)
  footing=nativeRoadWalkFooting({y=-59.5},{y=-58.99})
  assert(footing.level==-1 and footing.support==-2)
  assert(nativeRoadWalkTarget(lane,{block='oak_slab',slabType='bottom'})==nil)
  assert(nativeRoadWalkTarget({x=lane.x+1,z=lane.z,surface=bottom},dry)==nil)
  local feet={x=goal.x,y=goal.y,z=goal.z,onGround=true}
  assert(nativeRoadWalkArrived(lane,dry,feet,true,'oak_slab','oak_slab','stone'))
  assert(not nativeRoadWalkArrived(lane,dry,feet,false,'oak_slab','oak_slab','stone'))
  assert(not nativeRoadWalkArrived(lane,{block='birch_slab',slabType='bottom',waterlogged=false},
    feet,true,'birch_slab','birch_slab','stone'))
  feet.onGround=false
  assert(not nativeRoadWalkArrived(lane,dry,feet,true,'oak_slab','oak_slab','stone'))

  local supply={item='oak_slab',held=3}
  local branch={id='verified',destination='workshop',state='building',block='oak_slab',
    target={x=2,y=64,z=1},route='0,63,0',shoulder='1,63,0;0,63,1;1,63,1',
    offset={x=1,z=1},progress=4,slabSupply=supply}
  local walk=nativeBeginRoadVerification(branch)
  assert(#walk.cells==4 and not nativeRoadWalkDestination(walk))
  assert(nativeNextRoadWalkCell(walk)==walk.cells[1] and walk.visited==0)
  assert(not nativeFinishRoadVerification(branch,walk) and branch.slabSupply==supply)
  local function credit(cell)
    local goal=nativeRoadWalkTarget(cell,dry)
    local feet={x=goal.x,y=goal.y,z=goal.z,onGround=true}
    return nativeRoadWalkArrived(cell,dry,feet,true,'oak_slab','oak_slab','stone',walk)
  end
  assert(not credit(walk.cells[2]) and walk.visited==0)
  for ordinal=1,#walk.cells do
    local current=nativeNextRoadWalkCell(walk)
    assert(current==walk.cells[ordinal] and walk.visited==ordinal-1)
    local target=nativeRoadWalkTarget(current,dry)
    assert(not nativeRoadWalkArrived(current,nil,{x=target.x,y=target.y,z=target.z,onGround=true},
      true,'oak_slab','oak_slab','stone',walk))
    assert(nativeNextRoadWalkCell(walk)==current and credit(current) and not credit(current))
  end
  assert(nativeNextRoadWalkCell(walk)==nil)
  local dest=nativeRoadWalkDestination(walk)
  assert(dest.x==2.5 and dest.y==64 and dest.z==1.5)
  assert(not nativeConfirmRoadWalkDestination(walk,{x=2.5,y=64,z=1.5,onGround=false},true,'air','air','stone'))
  assert(nativeConfirmRoadWalkDestination(walk,{x=2.5,y=64,z=1.5,onGround=true},true,'air','air','stone'))
  branch.target.x=3
  assert(not nativeFinishRoadVerification(branch,walk) and branch.slabSupply==supply)
  branch.target.x=2
  branch.steps={['0,63,0']=true}
  assert(not nativeFinishRoadVerification(branch,walk) and branch.slabSupply==supply)
  branch.steps=nil
  assert(nativeFinishRoadVerification(branch,walk) and branch.state=='complete' and branch.width==2)
  assert(branch.progress==4 and branch.slabSupply==nil and branch.destination=='workshop')

  branch.shoulder='0,63,1;1,63,1'
  local gapped=nativeBeginRoadVerification(branch)
  local first=nativeNextRoadWalkCell(gapped)
  local target=nativeRoadWalkTarget(first,dry)
  assert(nativeRoadWalkArrived(first,dry,{x=target.x,y=target.y,z=target.z,onGround=true},
    true,'oak_slab','oak_slab','stone',gapped))
  local gap=nativeNextRoadWalkCell(gapped)
  assert(gap==gapped.cells[2] and gap.x==1 and gap.z==0 and gap.surface==nil)
  assert(nativeRoadWalkTarget(gap,nil)==nil and nativeRoadWalkDestination(gapped)==nil)
end

do
  local supply={item='oak_slab',held=3,reserved=3}
  local stepKeys={['-1,63,0']=true}
  local road={id='branch',block='oak_slab',route='0,63,0;1,64,0',shoulder='0,63,1;1,64,1',
    target={x=2,y=65,z=1},widthPlan=2,steps=stepKeys,slabSupply=supply,progress=4}
  assert(nativeCommitRoadEndpoint(road) and road.endpointPaved)
  local shoulder='0,63,1,oak_slab;1,64,1,oak_slab;2,64,1,oak_slab'
  assert(road.shoulder==shoulder and not nativeCommitRoadEndpoint(road) and road.shoulder==shoulder)
  local older={id='older',block='oak_slab',route='0,63,0'}
  local network={road,older}
  assert(nativeCommitRoadSteps(road,network)=='roadStepsNeedReplan')
  local blocked=nativePrepareRoadSteps(road,network)
  assert(blocked.save and blocked.reason=='replanning the height change to preserve the shared road surface')
  assert(road.widthPlan==nil and road.stepsPlanned==nil and road.progress==4)
  assert(road.steps==stepKeys and stepKeys['-1,63,0'] and not stepKeys['0,63,0'])
  assert(road.slabSupply==supply and road.route=='0,63,0;1,64,0' and road.shoulder==shoulder)
  older.steps={['0,63,0']=true}
  assert(nativeCommitRoadSteps(road,network)=='roadStepsPlanned')
  assert(road.stepsPlanned and road.steps==stepKeys and stepKeys['0,63,0'] and stepKeys['0,63,1'])
  assert(nativeCommitRoadSteps(road,network)=='roadStepsUnchanged')
  local settled=nativePrepareRoadSteps(road,network)
  assert(not settled.save and settled.reason==nil)
  local retained={block='oak_slab',route='0,63,0',shoulder='0,63,1',retained='2,63,1,birch_slab',target=road.target}
  assert(nativeCommitRoadEndpoint(retained) and retained.shoulder=='0,63,1,oak_slab')
  assert(retained.retained=='2,63,1,birch_slab')
end

do
  local window=nativeRoadSurveyWindow({x=-8,y=64,z=0},{x=16,y=72,z=1})
  assert(window.x0==-11 and window.x1==19 and window.y0==61 and window.y1==76)
  assert(nativeRoadSurveyWindow({x=-8,y=64,z=0},{x=17,y=72,z=1})==nil)
  local cells={['1,63,1']='oak_slab',['2,63,1']='oak_slab',['3,63,1']='oak_slab',['4,63,1']='dirt_path'}
  local repair={id='mill',block='oak_slab',route='1,63,1;2,63,1',progress=1}
  local other={id='branch',block='oak_slab',route='1,63,1;3,63,1',progress=1}
  local ledger,reads=nativeRoadSurfaceSurvey(cells,{repair,other},repair,'mill')
  assert(#reads==4 and ledger.existing['1,63,1']=='oak_slab' and not ledger.own['1,63,1'])
  assert(ledger.own['2,63,1'] and ledger.existing['2,63,1']==nil and ledger.existing['3,63,1']==nil)
  nativeRefreshRoadSurface(cells,ledger,{x=1,y=63,z=1},{block='birch_slab',slabType='bottom',waterlogged=false})
  assert(ledger.own['1,63,1'] and ledger.existing['1,63,1']=='birch_slab' and cells['1,63,1']=='birch_slab')
  nativeRefreshRoadSurface(cells,ledger,{x=2,y=63,z=1},{block='air'})
  assert(cells['2,63,1']==nil and ledger.existing['2,63,1']==nil)
  nativeRefreshRoadSurface(cells,ledger,{x=3,y=63,z=1},{block='oak_slab',slabType='bottom'})
  assert(ledger.existing['3,63,1']==nil)
  nativeRefreshRoadSurface(cells,ledger,{x=4,y=63,z=1},{block='bricks'})
  assert(cells['4,63,1']=='bricks' and ledger.existing['4,63,1']==nil)
end

do
  local source,target={x=-2,y=64,z=3},{x=1,y=64,z=3}
  local steps={source,{x=-1,y=64,z=3},{x=0,y=64,z=3},target}
  local prior={route='-2,63,3,oak_slab',shoulder='-2,63,4',retained='-2,63,2,birch_slab'}
  local request={destination='mill',label='Mill',surface='dirt_path',block='dirt_path',sourceRoad='known branch'}
  local observed={['-1,63,3']='podzol',['0,63,3']='stone'}
  local existing={['-2,63,3']='oak_slab'}
  local plan=nativeSavedRoadPlan(steps,source,target,request,existing,observed,prior)
  assert(plan.id==nativeRequestedRoadId('mill',source,target) and plan.id=='home:mill:-2,64,3:1,64,3')
  assert(plan.source.x==-2 and plan.target.x==1 and plan.target.y==64 and plan.destination=='mill')
  assert(plan.route=='-2,63,3,oak_slab;-1,63,3,dirt_path;0,63,3,stone')
  assert(plan.state=='planned' and plan.recessed and plan.progress==0 and plan.networkRouting==2)
  assert(plan.sourceRoad=='known branch' and plan.previousRoute==prior.route)
  assert(plan.previousShoulder==prior.shoulder and plan.previousRetained==prior.retained)
  observed['-1,63,3']=nil
  local missing,reason=nativeSavedRoadPlan(steps,source,target,request,existing,observed,prior)
  assert(missing==nil and reason=='road route has unknown support')
  for i=5,129 do steps[i]=target end
  assert(nativeSavedRoadPlan(steps,source,target,request,existing,observed,prior)==nil)
end

do
  local cells={['3,62,2']='stone',['3,63,2']='dirt'}
  local band={low=62,high=67,material='oak_slab',boardwalk=true,
    source={x=0,y=64,z=2},target={x=7,y=64,z=2}}
  assert(nativeRoadSoilColumn(cells,3,2,62,67)==1)
  local preview={}
  nativeProjectRoadTerrainColumn(cells,preview,{},3,2,band,false)
  assert(preview['3,63,2']=='oak_slab' and preview['3,64,2']==nil and cells['3,63,2']=='dirt')
  cells['4,63,2']='water'
  preview={}
  nativeProjectRoadTerrainColumn(cells,preview,{},3,2,band,false)
  assert(preview['3,63,2']==nil and preview['3,64,2']=='bedrock' and preview['3,67,2']=='bedrock')
  preview={}
  nativeProjectRoadTerrainColumn(cells,preview,{['3,63,2']='birch_slab'},3,2,band,false)
  assert(next(preview)==nil)
  band.target={x=3,y=64,z=2}
  nativeProjectRoadTerrainColumn(cells,preview,{},3,2,band,false)
  assert(next(preview)==nil)
  nativeProjectRoadTerrainColumn(cells,preview,{},3,2,band,true)
  assert(preview['3,62,2']=='bedrock' and preview['3,67,2']=='bedrock')
end

do
  local source,target={x=3,y=64,z=3},{x=10,y=64,z=3}
  local items=nativeRoadSurveyStockItems('oak',nil,1,true)
  assert(table.concat(items,',')=='oak_slab,oak_planks,oak_log')
  assert(#nativeRoadSurveyStockItems('oak',{surface='boardwalk'},1,true)==0)
  assert(#nativeRoadSurveyStockItems('oak',nil,0,true)==0)
  local carried={counts={oak_slab=2},unverified={}}
  local loaded={oak_slab={count=8},oak_log={count=1}}
  local reserve={oak_slab=1}
  local surface=nativeRoadSurveyMaterial('oak',nil,1,true,source,target,carried,loaded,reserve)
  assert(surface.boardwalk and surface.material=='oak_slab')
  carried.unverified.oak_slab=true
  assert(nativeRoadSurveyMaterial('oak',nil,1,true,source,target,carried,loaded,reserve).surface=='dirt_path')
  local repair={surface='boardwalk',block='birch_slab'}
  assert(nativeRoadSurveyMaterial('oak',repair,1,true,source,target,nil,nil,{}).material=='birch_slab')

  local window={x0=3,x1=10,y0=62,y1=67,z0=1,z1=5}
  local cells={['3,62,1']='stone',['3,63,1']='dirt',['3,63,3']='oak_slab',['3,63,4']='dirt'}
  local buildings={shed={footprint={x0=3,x1=3,z0=5,z1=5}}}
  local cane,farms={{x=3,z=2}},{{x0=3,x1=3,z0=4,z1=4}}
  assert(nativeRoadSurveySoilRow(cells,window,3,buildings,cane,farms,nil)==1)
  local terrain,ledger={},{existing={['3,63,3']='oak_slab'},own={}}
  nativeAppendRoadSurveyTerrainRow(terrain,cells,window,3,source,target,surface,ledger,buildings,cane,farms,nil)
  assert(#terrain==21 and terrain[1].y==62 and terrain[1].z==1 and terrain[1].block=='stone')
  assert(terrain[2].y==63 and terrain[2].z==1 and terrain[2].block=='oak_slab')
  assert(terrain[3].y==62 and terrain[3].z==2 and terrain[3].block=='bedrock')
  assert(terrain[9].y==63 and terrain[9].z==3 and terrain[9].block=='oak_slab' and terrain[9].preferred)
  assert(terrain[10].y==62 and terrain[10].z==4 and terrain[10].block=='bedrock')
  assert(terrain[21].y==67 and terrain[21].z==5 and terrain[21].block=='bedrock')
  assert(cells['3,63,1']=='dirt' and cells['3,63,4']=='dirt' and cells['3,64,3']==nil)
  ledger.own['3,63,3']=true
  nativeAppendRoadSurveyTerrainRow(terrain,cells,window,3,source,target,surface,ledger,buildings,cane,farms,nil)
  assert(#terrain==42 and not terrain[30].preferred)
end

do
  local cell={x=7,y=64,z=2,block='dirt_path'}
  local observed={['7,63,2']='stone',['7,64,2']='podzol'}
  local allowed=nativeRoadTileReadPlan(cell,{})
  assert(not allowed.shared and allowed.reason==nil and table.concat(allowed.bounds,',')=='5,61,0,9,67,4')
  local footprint={x0=7,x1=7,z0=2,z1=2}
  local protected=nativeRoadTileReadPlan(cell,{house={footprint=footprint}})
  assert(protected.reason=='road now intersects a protected building or farm' and #protected.bounds==0)
  assert(nativeRoadTileReadPlan(cell,{},{{x=7,z=2}}).reason==protected.reason)
  assert(nativeRoadTileReadPlan(cell,{},nil,{footprint}).reason==protected.reason)
  assert(nativeRoadTileReadPlan(cell,{},nil,nil,footprint).reason==protected.reason)
  assert(nativeRoadTileWork(cell,observed).action=='flattenRoadPath')
  observed['7,66,2']='bricks'
  assert(nativeRoadTileWork(cell,observed).reason=='path soil or headroom has changed')
  observed['7,64,2']='dirt_path'
  assert(nativeRoadTileWork(cell,observed).action=='keepRoadTile')
  cell.block='oak_slab'
  local recess=nativeRoadTileWork(cell,observed)
  assert(recess.action=='recessRoadSlab' and recess.followUp==nil)
  cell.double=true
  assert(nativeRoadTileWork(cell,observed).followUp=='completeRoadFullStep')
  cell.sharedStep=true
  local shared=nativeRoadTileReadPlan(cell,{})
  assert(shared.shared and shared.reason==nil and #shared.bounds==0)
  assert(nativeRoadTileReadPlan(cell,{},{{x=7,z=2}}).reason==protected.reason)
  assert(nativeRoadTileWork(cell,observed).action=='keepRoadTile' and nativeRoadTileWork(cell,observed).followUp==nil)
  cell.sharedStep=nil
  cell.block='oak_planks'
  observed['7,64,2']=nil
  observed['7,66,2']=nil
  local place=nativeRoadTileWork(cell,observed)
  assert(place.action=='layRoadPlanks' and table.concat(place.placementFloors,',')=='64,65')
  observed['7,63,2']=nil
  assert(nativeRoadTileWork(cell,observed).reason=='road ground or headroom has changed')
  local road={state='building',progress=12,destination='workshop',route='7,64,2',
    slabSupply={},slabLogs={},slabPlanks={},raised=true,restorationSupply={},steps={['7,64,2']=true}}
  local progressRoad={id='grade',state='planned',progress=7,slabSupply=road.slabSupply}
  local order={{x=7,y=64,z=2,block='oak_slab',double=true}}
  nativeBeginRoadBuild(progressRoad)
  assert(progressRoad.state=='building' and progressRoad.progress==7 and progressRoad.slabSupply==road.slabSupply)
  assert(not nativeRoadTileCheckpoint(progressRoad,order,1,{block='oak_slab',slabType='bottom',waterlogged=false}))
  assert(not nativeRoadTileCheckpoint(progressRoad,order,1,{block='oak_slab',slabType='double',waterlogged=true}))
  assert(not nativeRoadTileCheckpoint(progressRoad,order,1,nil) and progressRoad.progress==7)
  local complete=nativeRoadTileCheckpoint(progressRoad,order,1,{block='oak_slab',slabType='double',waterlogged=false})
  assert(complete.road=='grade' and complete.tile==1 and progressRoad.progress==1)
  assert(not nativeRoadTileCheckpoint(progressRoad,order,2,{block='oak_slab',slabType='double',waterlogged=false}))
  assert(progressRoad.slabSupply==road.slabSupply)
  nativeFinishRoadBuild(road)
  assert(road.state=='complete' and road.width==2 and road.progress==12 and road.destination=='workshop')
  assert(road.route=='7,64,2' and road.steps['7,64,2'] and not road.raised and
    not road.slabSupply and not road.slabLogs and not road.slabPlanks and not road.restorationSupply)
end

do
  local steps={['2,63,1']=true}
  local supply={item='oak_slab',held=3}
  local road={id='workshop',block='oak_planks',route='1,64,1;2,63,1,birch_slab',
    shoulder='1,64,2,spruce_planks',retained='-1,63,2,dirt_path',progress=2,state='complete',
    steps=steps,slabSupply=supply}
  local roads={road}
  assert(nativeRecessRoads(roads) and road.state=='complete')
  assert(nativeRecessRoads(roads,true))
  assert(road.route=='1,63,1,oak_slab;2,63,1,birch_slab' and road.shoulder=='1,63,2,spruce_slab')
  assert(road.retained=='-1,63,2,dirt_path' and road.block=='oak_slab')
  assert(road.raised and road.recessed and road.progress==0 and road.state=='renovating')
  assert(road.steps==steps and road.slabSupply==supply)
  assert(not nativeRecessRoads(roads) and not nativeRecessRoads(roads,true))
end

do
  local band={lowFloor=63,highFloor=64}
  local road={source={x=1,y=64,z=2},block='oak_slab',surface='boardwalk'}
  local cells={['1,64,2']='grass_block',['1,63,2']='stone',['1,62,2']='stone'}
  local terrain,sharedBottom,sharedDouble={},{},{}
  local function surface()
    return nativeWideRoadSurface(band,1,2,cells,road,terrain,sharedBottom,sharedDouble)
  end
  assert(surface().y==64 and surface().block=='oak_slab' and not surface().preferred)
  road.surface='dirt_path'
  assert(surface().block=='dirt_path')
  road.raised=true
  assert(surface()==nil)
  cells['1,64,2']='birch_slab'
  terrain['1,64,2']='birch_slab'
  sharedDouble['1,64,2']=true
  assert(surface().preferred and surface().double and surface().block=='birch_slab')
  cells['2,64,2']='water'
  assert(surface()==nil)
  cells['2,64,2']=nil
  cells['1,63,2']=nil
  assert(surface()==nil)
end

do
  local survey={x0=1,x1=1,z0=2,z1=7,lowFloor=63,highFloor=63}
  local road={source={x=1,y=64,z=2},block='oak_slab',surface='boardwalk'}
  local cells={}
  for z=2,7 do
    cells['1,63,'..z]='grass_block'
    if z<7 then cells['1,62,'..z]='stone' end
  end
  cells['1,63,2']='oak_slab'
  local reads=nativeWideRoadSlabReads(survey,cells,road,1)
  assert(#reads==1 and reads[1].x==1 and reads[1].y==63 and reads[1].z==2)
  local midpoint={x=1,y=64,z=4}
  survey.middle=midpoint
  assert(nativeWideRoadSurveyMidpoint(survey,{x=1,z=4})==nil)
  assert(nativeWideRoadSurveyMidpoint(survey,{x=1,z=-16})==nil)
  assert(nativeWideRoadSurveyMidpoint(survey,{x=1,z=-16.1})==midpoint)
  local observed={existing={},sharedBottom={},sharedDouble={}}
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='oak_slab',slabType='bottom',waterlogged=false},road.block)
  assert(observed.existing['1,63,2']=='oak_slab')
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='birch_slab',slabType='bottom',waterlogged=false},road.block)
  assert(observed.existing['1,63,2']==nil)
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='oak_slab',slabType='bottom'},road.block)
  assert(observed.existing['1,63,2']==nil)
  local function at(z) return {x0=1,x1=1,z0=z,z1=z} end
  local candidates={}
  for z=2,7 do candidates[#candidates+1]={x=1,y=63,z=z,sharedFull=z==7} end
  local buildings={workshop={footprint=at(2)}}
  local nextRead,cursor=nativeNextWideRoadSlabRead(candidates,1,buildings,{{x=1,z=3}},{at(4)},at(5))
  assert(nextRead==candidates[5] and cursor==6)
  assert(nativeNextWideRoadSlabRead(candidates,cursor,buildings,{{x=1,z=7}})==nil)
  local final,done=nativeNextWideRoadSlabRead(candidates,cursor,buildings)
  assert(final==candidates[6] and final.sharedFull and done==nil)
  local surfaces={}
  nativeAppendWideRoadSurfaces(surfaces,survey,1,cells,road,observed,
    {workshop={footprint=at(2)}},{{x=1,z=3}},{at(4)},at(5))
  assert(#surfaces==1 and surfaces[1].x==1 and surfaces[1].y==63 and surfaces[1].z==6)
  assert(surfaces[1].actual=='grass_block' and surfaces[1].block=='oak_slab')
end

do
  local cells={['1,63,1']='oak_slab',['2,63,1']='birch_slab',['3,63,1']='bricks',
    ['0,64,0']='oak_fence',['0,65,0']='torch',['0,64,1']='birch_fence',['0,65,1']='torch',
    ['4,64,1']='oak_planks',['5,64,1']='spruce_planks'}
  local roads={home={id='home',block='oak_slab',route='1,63,1'},
    mill={id='mill',block='birch_slab',route='2,63,1;3,63,1',steps={['2,63,1']=true}}}
  local posts={{x=0,y=64,z=0,fence='oak_fence',state='complete'},
    {x=0,y=64,z=1,fence='oak_fence',state='complete'}}
  local raised={{x=4,y=63,z=1,block='oak_slab'},{x=5,y=63,z=1,block='oak_slab'}}
  local survey=nativeWideningObservations(cells,roads,posts,'home',raised)
  assert(survey.existing['1,63,1']=='oak_slab' and not survey.sharedBottom['1,63,1'])
  assert(survey.existing['2,63,1']=='birch_slab' and survey.sharedDouble['2,63,1'])
  assert(survey.existing['3,63,1']==nil and not survey.sharedBottom['3,63,1'])
  assert(#survey.clear==3 and survey.clear[1].z==0 and survey.clear[2].y==65 and survey.clear[3].x==4)
  assert(cells['0,65,0']=='torch' and cells['4,64,1']=='oak_planks')
  local unraised=nativeWideningObservations(cells,roads,posts,roads.home,raised)
  assert(#unraised.clear==2)
  roads.home.raised=true
  local renovation=nativeWideningObservations(cells,roads,posts,roads.home,raised)
  assert(#renovation.clear==3 and renovation.existing['1,63,1']=='oak_slab')
  cells['4,64,1']='bricks'
  assert(nativeApplyWideRoadSurveyMask(cells,renovation,1)==nil)
  assert(cells['0,64,0']==nil and cells['0,65,0']==nil and cells['4,64,1']=='bricks')
  assert(cells['0,64,1']=='birch_fence' and cells['0,65,1']=='torch' and cells['5,64,1']=='spruce_planks')
  local mask={clear={}}
  for x=1,129 do
    mask.clear[x]={x=x,y=64,z=9,expected='oak_planks'}
    cells[x..',64,9']='oak_planks'
  end
  local nextSlice=nativeApplyWideRoadSurveyMask(cells,mask,1)
  assert(nextSlice==129 and cells['128,64,9']==nil and cells['129,64,9']=='oak_planks')
  assert(nativeApplyWideRoadSurveyMask(cells,mask,nextSlice)==nil and cells['129,64,9']==nil)
end

do
  local survey={x0=1,x1=1,z0=2,z1=2,lowFloor=63,highFloor=64}
  local road={source={x=1,y=65,z=2},block='oak_slab',surface='boardwalk'}
  local cell={['1,63,2']='oak_slab',['1,62,2']='lava'}
  local observed={existing={['1,63,2']='oak_slab'},sharedDouble={['1,63,2']=true},sharedBottom={},confirmedFull={}}
  local reads=nativeWideRoadSlabReads(survey,cell,road,1,observed)
  assert(#reads==1 and reads[1].sharedFull and reads[1].y==63)
  local function choose()
    local surfaces={}
    nativeAppendWideRoadSurfaces(surfaces,survey,1,cell,road,observed,{},nil,nil,nil)
    return surfaces[1]
  end
  assert(not choose())
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='oak_slab',slabType='bottom',waterlogged=false},road.block,observed)
  assert(not choose())
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='oak_slab',slabType='double',waterlogged=true},road.block,observed)
  assert(not choose())
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='birch_slab',slabType='double',waterlogged=false},road.block,observed)
  assert(not choose())
  nativeRecordWideRoadSlab(observed.existing,reads[1],{block='oak_slab',slabType='double',waterlogged=false},road.block,observed)
  assert(choose().preferred and choose().double and choose().y==63)
  cell['2,63,2']='lava'
  assert(not choose())
  cell['2,63,2']=nil
  cell['1,63,2']='dirt'
  assert(not choose())
end

do
  local source={x=0,y=64,z=0}
  local target={x=2,y=64,z=0}
  local centre={x=0,y=63,z=0,block='oak_slab'}
  local original={centre,{x=3,y=63,z=0,block='spruce_slab'}}
  local cells={centre,{x=1,y=63,z=0,block='oak_slab'},
    {x=0,y=63,z=1,block='oak_slab'},{x=1,y=63,z=1,block='oak_slab'},
    {x=3,y=63,z=0,block='spruce_slab'},{x=4,y=63,z=0,block='oak_slab'},
    {x=3,y=63,z=1,block='oak_slab'},{x=4,y=63,z=1,block='oak_slab'}}
  local bounds={0,62,0,4,66,1}
  local attempt={target=target,dx=1,dz=1}
  local best=nativeConsiderWideRoad(bounds,cells,source,attempt,original)
  assert(best.target.x==2 and best.dx==1 and best.dz==1)
  assert(nativeConsiderWideRoad(bounds,cells,source,attempt,original,best)==nil)
  local invalid,blocker=nativeConsiderWideRoad(bounds,cells,source,{target=target,dx=-1,dz=1},original)
  assert(invalid==nil and blocker:find('-1,1 at ',1,true))
  local search={}
  local alternates={target,{x=2,y=64,z=1}}
  for completed=1,4 do
    assert(nativeStepWideRoadSearch(search,bounds,cells,source,target,alternates,original))
    assert(search.completed==completed)
  end
  assert(search.best.target.x==target.x and search.best.dx==1 and search.best.dz==1)
  assert(not nativeStepWideRoadSearch(search,bounds,cells,source,target,alternates,original))
  assert(search.blocked=='-1,1 at -1,0; -1,-1 at -1,0; 1,-1 at 0,-1')
  local flat={}
  for x=-1,1 do
    for z=-1,1 do flat[#flat+1]={x=x,y=63,z=z,block='oak_slab',actual='oak_slab'} end
  end
  local tied={}
  for completed=1,4 do
    assert(nativeStepWideRoadSearch(tied,{-1,62,-1,1,66,1},flat,source,target,alternates,{centre}))
    assert(tied.completed==completed and tied.best.dx==-1 and tied.best.dz==1)
  end
  assert(not nativeStepWideRoadSearch(tied,{-1,62,-1,1,66,1},flat,source,target,alternates,{centre}))
  local supply={item='oak_slab',reserved=2,held=2}
  local road={id='unchanged',destination='farm',block='oak_slab',progress=4,retained='0,63,2',slabSupply=supply}
  assert(nativeApplyWideRoad(road,best,original,{['0,63,0']='oak_slab',['3,63,0']='spruce_slab'}))
  assert(road.id=='unchanged' and road.destination=='farm' and road.target.x==2)
  assert(road.widthPlan==2 and road.state=='widening' and road.progress==0 and road.offset.z==1)
  assert(road.route=='0,63,0,oak_slab;3,63,0,spruce_slab' and road.retained=='0,63,2,oak_slab')
  assert(road.shoulder:find('1,63,1,oak_slab',1,true) and road.slabSupply==supply)
end

do
  local node={x=0,y=64,z=0}
  assert(nativeExistingLightPost(node,{{x=1,y=79,z=0},{x=4,y=65,z=1}})==2)
  assert(nativeExistingLightPost(node,{{x=3,y=75,z=0}})==nil)
  local roads={upper={state='building',width=2},lower={state='complete',width=2},
    lit={state='complete',width=2,lit=true}}
  assert(nativePendingLighting(roads)=='lower')
  local marks=nativeRoadLightAnchors({node,{x=1,y=64,z=0},{x=2,y=64,z=0}})
  assert(#marks==2 and marks[1].x==0 and marks[2].x==2)
  local bounds={-2,64,-2,2,67,2}
  local cells={['0,64,1']='stone',['0,66,1']='glass',['0,64,-1']='dirt',
    ['1,64,0']='dirt',['-1,64,0']='dirt'}
  local occupied={['0,-1']=true}
  local function protected(x,z) return x==1 and z==0 end
  local site=assert(nativeSelectRoadLightSite(bounds,cells,node,occupied,protected))
  assert(site.x==-1 and site.y==65 and site.z==0)
  assert(nativeSelectRoadLightSite(bounds,cells,node,{['0,-1']=true,['-1,0']=true},protected)==nil)
  local retained={x=3,y=64,z=0,state='complete',relocation={x=3,y=64,z=-1}}
  local posts,lights={retained},{}
  assert(nativeBindRoadLight(lights,posts,1))
  assert(nativeBindRoadLight(lights,posts,1))
  assert(nativeBindRoadLight(lights,posts,nil,site,'oak_fence'))
  assert(#lights==2 and lights[1]==1 and lights[2]==2 and #posts==2)
  assert(posts[1]==retained and retained.relocation.z==-1 and posts[2].fence=='oak_fence')
  for i=3,32 do posts[i]={x=i,y=64,z=0} end
  local ok,reason=nativeBindRoadLight(lights,posts,nil,{x=0,y=65,z=1},'oak_fence')
  assert(not ok and reason=='road lighting registry is full' and #posts==32 and #lights==2)
  assert(nativeRoadLightComponent('oak_fence','oak_fence')=='lightPresent')
  assert(nativeRoadLightComponent('torch',nil)=='lightReplaceable')
  assert(nativeRoadLightComponent('torch','lantern')=='lightObstructed')
  local road={state='complete',lights=lights}
  local unfinished={state='building',progress=1,lights=lights}
  local column={{x=-1,y=65,z=0,block='stone'},{x=-1,y=66,z=0,block='torch'}}
  assert(not nativeConfirmRoadPost(road,posts,2,site,column,false))
  assert(posts[2].state==nil and not nativeFinishRoadLighting(road,posts) and road.lit==nil)
  column[1].block='oak_fence'
  assert(not nativeConfirmRoadPost(road,posts,1,site,column,false))
  assert(nativeConfirmRoadPost(road,posts,2,site,column,false))
  assert(nativeFinishRoadLighting(road,posts) and road.lit)
  assert(not nativeFinishRoadLighting(unfinished,posts) and unfinished.lit==nil and unfinished.progress==1)
  retained.fence='oak_fence'
  column={{x=3,y=64,z=-1,block='oak_fence'},{x=3,y=65,z=-1,block='wall_torch'}}
  assert(nativeMarkReplacementFence(retained,'oak_fence') and retained.relocation.fencePlaced)
  assert(not nativeConfirmRoadPost(road,posts,1,retained.relocation,column,true))
  assert(retained.relocation.lit==nil)
  column[2].block='torch'
  assert(nativeConfirmRoadPost(road,posts,1,retained.relocation,column,true))
  assert(retained.z==0 and retained.relocation.lit)
  local needs=nativeRoadLightNeeds({{plannedFence='oak_fence',fence='oak_fence',lamp='air'},
    {plannedFence='spruce_fence',fence='air',lamp='air'},
    {plannedFence='spruce_fence',fence='air',lamp='torch'}})
  assert(#needs.fences==1 and needs.fences[1].item=='spruce_fence' and needs.fences[1].count==2 and needs.torches==2)
end

do
  local posts={{x=3,y=64,z=0,fence='oak_fence',relocation={x=3,y=64,z=1}},
    {x=-3,y=65,z=2,fence='spruce_fence'}, {x=1,y=64,z=4,fence='oak_fence'}}
  local order={2,1,3}
  local survey=assert(nativeRoadLightSurvey(order,posts))
  assert(#survey==3 and survey[1].index==2 and survey[1].fence=='spruce_fence')
  assert(survey[1].base.x==-3 and survey[1].base.y==65 and survey[1].lamp.y==66 and survey[1].lamp.z==2)
  assert(survey[2].index==1 and survey[2].base.z==0 and survey[2].lamp.z==0)
  assert(not nativeRoadLightApproach(survey[1].base,{x=-22.5,z=2.5}))
  local approach=nativeRoadLightApproach(survey[1].base,{x=-22.51,z=2.5})
  assert(approach.x==-2.5 and approach.z==2.5 and approach.y==65)

  local observed={{{block='air'},{block='torch'}}, {{block='air'},{block='air'}},
    {{block='oak_fence'},{block='wall_torch'}}}
  local needs=nativeRoadLightSurveyNeeds(order,posts,survey,observed)
  assert(needs.reason=='' and needs.torches==2 and #needs.fences==2)
  assert(needs.fences[1].item=='spruce_fence' and needs.fences[1].count==1)
  assert(needs.fences[2].item=='oak_fence' and needs.fences[2].count==1)
  needs=nativeRoadLightSurveyNeeds({1,2,3},posts,survey,observed)
  assert(needs.reason:find('changed') and #needs.fences==0 and needs.torches==0)
  posts[2].y=64
  needs=nativeRoadLightSurveyNeeds(order,posts,survey,observed)
  assert(needs.reason:find('changed') and #needs.fences==0 and needs.torches==0)
  posts[2].y=65
  observed[3][2]=nil
  needs=nativeRoadLightSurveyNeeds(order,posts,survey,observed)
  assert(needs.reason=='cannot inspect a torch post' and #needs.fences==0 and needs.torches==0)
end

do
  local roads={wide={block='oak_slab',route='-1,63,0;-1,64,0',
    shoulder='-3,64,0,oak_slab',retained='0,62,3,oak_slab',
    source={x=-5,y=70,z=1},target={x=5,y=66,z=-1}}}
  local columns=assert(nativeRoadOccupied(roads,{workshop={x=6,y=65,z=1}}))
  local count=0
  for _ in pairs(columns) do count=count+1 end
  assert(count==6 and columns['-1,0'] and columns['-3,0'] and columns['0,3'] and
    columns['-5,1'] and columns['5,-1'] and columns['6,1'])
  local bounds={-3,61,-3,3,66,3}
  local cells={}
  for _,column in ipairs({{-1,0},{1,0},{0,-1},{-2,0},{2,0},{0,-2},{0,2}}) do
    local x,z=table.unpack(column)
    cells[x..',63,'..z]='dirt'
    cells[x..',62,'..z]='stone'
  end
  cells['0,63,1']='dirt'
  cells['3,63,0']='water'
  cells['0,66,-2']='bricks'
  cells['0,64,2']='snow'
  local post={x=0,y=64,z=0,state='complete',fence='oak_fence'}
  local other={x=1,y=65,z=0,relocation={x=0,y=65,z=-1}}
  local posts={post,other}
  local function clear() return false end
  cells['0,64,0']='stone'
  cells['0,65,0']='torch'
  local ok,reason=nativePlanRoadPostRelocation(bounds,cells,posts,1,columns,clear)
  assert(not ok and reason=='owned roadside post has changed' and post.relocation==nil)
  cells['0,64,0']='oak_fence'
  assert(nativePlanRoadPostRelocation(bounds,cells,posts,1,columns,clear))
  local chosen=post.relocation
  assert(chosen.x==-2 and chosen.y==64 and chosen.z==0)
  chosen.fencePlaced=true
  assert(nativePlanRoadPostRelocation(bounds,cells,posts,1,columns,function() return true end))
  assert(post.relocation==chosen and chosen.fencePlaced and other.relocation.z==-1)
  local fresh={x=0,y=64,z=0,state='complete',fence='oak_fence'}
  posts[1]=fresh
  assert(nativePlanRoadPostRelocation(bounds,cells,posts,1,columns,function(x,z) return x==-2 and z==0 end))
  assert(fresh.relocation.x==0 and fresh.relocation.y==64 and fresh.relocation.z==2)
end

do
  local home={x=0,y=64,z=0}
  local target={x=32,y=64,z=0}
  local roads={
    first={state='complete',source=home,route='0,63,0;11,63,0',block='oak_slab',retained='32,63,0'},
    orphan={state='complete',sourceRoad='missing',route='32,63,0',block='oak_slab'},
    cycle={state='complete',sourceRoad='loop',route='32,63,0',block='oak_slab'},
    loop={state='complete',sourceRoad='cycle',block='oak_slab'},
    unfinished={state='building',source=home,route='32,63,0',block='oak_slab'},
  }
  local previous='first'
  for x=12,30 do
    local id='link'..x
    roads[id]={state='complete',sourceRoad=previous,route=x..',63,0',block='oak_slab'}
    previous=id
  end
  roads.link30.steps={['30,63,0']=true}
  local choice=nativeRoadSourcePlan(roads,home,target,'store')
  assert(choice.roads==20 and choice.count==20 and #choice.candidates==4)
  local chosen=choice.candidates[1]
  assert(chosen.road=='link30' and chosen.node.double and chosen.node.x==30)
  local source={x=30,y=64,z=0}
  local retained=nativeRoadSourcePlan(roads,home,target,'store',{destination='store',target=target,road=chosen.road,source=source})
  assert(retained.source.x==30 and retained.road=='link30')
  assert(nativeRoadSourceStandable(chosen.node,{block='oak_slab',slabType='double',waterlogged=false},{block='snow'},{block='air'}))
  assert(not nativeRoadSourceStandable(chosen.node,{block='oak_slab',slabType='bottom'},{block='air'},{block='air'}))
  assert(not nativeRoadSourceStandable(chosen.node,{block='oak_slab',slabType='double'},nil,{block='air'}))
end
do
  local origin={x=1,y=64,z=1}
  local endpoints={home=origin,a=origin,m=origin,z=origin}
  local roads={
    {destination='a',state='complete',width=1},
    {destination='m',state='complete',width=2},
    {destination='z',state='building',progress=2},
    {destination='obsolete',state='building',progress=7}
  }
  assert(nativePendingRoadDestination(endpoints,roads)=='z')
  roads[3].progress=0
  assert(nativePendingRoadDestination(endpoints,roads)=='a')
  roads[1].width=2
  assert(nativePendingRoadDestination(endpoints,roads)=='z')
  roads[3].state='complete';roads[3].width=2
  assert(not nativePendingRoadDestination(endpoints,roads))
  assert(not nativePendingRoadDestination({a=origin},{}))
  assert(nativePendingRoadDestination({home=origin,new=origin},roads)=='new')
end
