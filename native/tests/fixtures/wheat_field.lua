do
  local field = {x0=-3,x1=-1,z0=-3,z1=-1,floorY=63}
  local fieldBounds = {-3,63,-3,-1,65,-1}
  local soil = {}
  for x=-3,-1 do for z=-3,-1 do soil[x..',63,'..z]='dirt' end end
  local empty = nativeWheatPlotStudy(fieldBounds,soil,field)
  assert(empty.observed and empty.newSite and empty.missing==8 and #empty.cells==8 and not empty.lit)
  assert(empty.cells[1].till and not empty.cells[1].clearSnow)
  soil['-3,63,-3']='farmland'
  soil['-3,64,-3']='snow'
  local lightSnow = nativeWheatPlotStudy(fieldBounds,soil,field)
  assert(lightSnow.cells[1].clearSnow and not lightSnow.cells[1].till)
  do
    local function steps(bed, fetch)
      return nativeWheatPlantSteps(-3,63,-3,bed,fetch)
    end
    local work=steps(empty.cells[1],true)
    assert(#work==3 and work[1].action=='prepareHoe' and work[2].action=='tillSeedbed')
    assert(work[2].target.y==63 and work[2].top.resultY==63 and work[2].top.expected=='farmland')
    assert(work[3].action=='sowWheat' and work[3].target.x==-3 and work[3].target.z==-3)
    assert(work[3].target.y==63 and work[3].top.resultY==64 and work[3].top.ordinarySeed)
    work=steps(empty.cells[1],false)
    assert(#work==2 and work[1].action=='tillSeedbed' and work[2].action=='sowWheat')
    work=steps(lightSnow.cells[1],true)
    assert(#work==2 and work[1].action=='clearSeedbed' and work[1].target.y==64 and work[2].action=='sowWheat')
    local extension=nativeWheatPlantSteps(-3,63,-3,{till=true,clearSnow=true},false,true)
    assert(#extension==3 and extension[1].failure=='cannot clear snow from the farm extension')
    assert(extension[2].top.expected=='farmland' and extension[3].failure=='cannot plant the farm extension')
    assert(#steps(nil,true)==0 and #steps({ready=false},true)==0)
    local torch=nativeWheatTorchCell({x0=-7,x1=-4,z0=1,z1=4,floorY=63,torchZ=4})
    assert(torch.x==-6 and torch.y==64 and torch.z==4)
    assert(nativeWheatFieldWork(nil,false).problem=="cannot inspect the farm's planting cells")
    assert(nativeWheatFieldWork(nil,true).problem=="cannot recheck the farm's planting cells")
    assert(nativeWheatFieldWork(empty,false).action=='wheatFetchTorch')
    assert(nativeWheatFieldWork(empty,true).action=='wheatPlaceTorch')
    assert(nativeWheatFieldWork({observed=true,lit=true},true).action=='wheatStartPlanting')
    local a={ok=true,mature=3,empty=6}
    local b={ok=true,mature=0,empty=1}
    local combined=nativeCombineWheatCounts(a,b)
    assert(combined.ok and combined.mature==3 and combined.empty==7)
    assert(nativeCombineWheatCounts(combined,{ok=false,error='unloaded'}).error=='unloaded')
    local small={x0=-1,x1=0,z0=1,z1=2,floorY=63}
    local cursor,coordinates=nativeNextWheatCell(small),{}
    while cursor do
      coordinates[#coordinates+1]=cursor.x..':'..cursor.y..':'..cursor.z
      cursor=nativeNextWheatCell(small,cursor)
    end
    assert(table.concat(coordinates,',')=='-1:64:1,-1:64:2,0:64:1,0:64:2')
    assert(nativeNextWheatCell(small,{x=0,y=65,z=1})==nil)
  end
  soil['-3,63,-3']='dirt'
  soil['-3,64,-3']=nil
  do
    soil['-3,65,-3']='gravel'
    local covered=nativeWheatPlotStudy(fieldBounds,soil,field)
    assert(not covered.newSite and covered.siteBlocker=='gravel blocks the space above the crop at -3, 65, -3')
    soil['-3,65,-3']=nil
  end
  soil['-2,64,-2']='torch'
  soil['-3,64,-3']='wheat'
  soil['-3,64,-2']='fern'
  soil['-1,64,-1']='chest'
  local resumed = nativeWheatPlotStudy(fieldBounds,soil,field)
  assert(resumed.lit and resumed.wheat==1 and resumed.missing==7 and resumed.occupied)
  assert(#resumed.cells==5 and #resumed.vegetation==1 and resumed.vegetation[1].crop=='fern')
  assert(not nativeWheatPlotStudy({-3,63,-3,-1,64,-1},soil,field).observed)
  do
    local other={id='farm_1',state='complete'}
    local plan,retained=nativeRequestedWheatPlan({other},'farm_2',{x=-2,y=63,z=-2})
    assert(not retained and plan.requested and plan.state=='reserved' and plan.id=='farm_2')
    assert(plan.x0==-3 and plan.x1==-1 and plan.z0==-3 and plan.z1==-1 and plan.floorY==63)
    local plots={other}
    assert(not nativeReserveRequestedWheat(plots,plan,nil) and #plots==1)
    local reserved=nativeReserveRequestedWheat(plots,plan,empty)
    assert(reserved.phase=='reserved requested farm' and reserved.farm=='farm_2' and plots[2]==plan)
    assert(not nativeReserveRequestedWheat(plots,plan,empty) and #plots==2)
    local existing,found=nativeRequestedWheatPlan(plots,'farm_2',{x=5,y=66,z=4})
    assert(found and existing==plan)
    local centre=nativeWheatPlotCenter(existing)
    assert(centre.x==-2 and centre.y==64 and centre.z==-2)
    local supplies=nativeRequestedWheatSupplies(empty)
    assert(supplies.problem=='' and supplies.seeds==8 and supplies.torch)
    assert(nativeRequestedWheatSupplies(nil).problem=='cannot inspect the requested field')
    assert(nativeRequestedWheatSupplies(resumed).problem:find('preserving its contents'))
    assert(nativeRequestedWheatClearing(plan,resumed).problem:find('preserving its contents'))
    assert(nativeRequestedWheatClearing(plan,nil).problem=='cannot inspect the requested field')
    local clearing=nativeRequestedWheatClearing(plan,{observed=true,vegetation={{x=-2,z=-2,crop='fern'}}})
    assert(clearing.problem=='' and clearing.fieldY==64 and clearing.cells[1].crop=='fern')
    assert(not nativeCompleteRequestedWheat(plots,plan,resumed) and plan.state=='reserved')
    local finalSoil={}
    for x=-3,-1 do for z=-3,-1 do
      finalSoil[x..',63,'..z]='farmland'
      finalSoil[x..',64,'..z]='wheat'
    end end
    finalSoil['-2,64,-2']='torch'
    local finished=nativeWheatPlotStudy(fieldBounds,finalSoil,plan)
    assert(not nativeCompleteRequestedWheat({other},plan,finished) and plan.state=='reserved')
    local alternate=nativeRequestedWheatPlan({},'farm_2',{x=5,y=66,z=4})
    assert(not nativeCompleteRequestedWheat({other,alternate},plan,finished) and alternate.state=='reserved')
    local changedView=nativeWheatPlotStudy(fieldBounds,finalSoil,plan)
    changedView.plot.x0=changedView.plot.x0+1
    assert(not nativeCompleteRequestedWheat(plots,plan,changedView) and plan.state=='reserved')
    local saved={}
    for name,value in pairs(plan) do saved[name]=value end
    saved.note='retained independently'
    local current={other,saved}
    assert(nativeCompleteRequestedWheat(current,plan,finished) and saved.state=='complete' and current[1]==other)
    assert(current[2]==saved and saved.note=='retained independently')
  end
end
