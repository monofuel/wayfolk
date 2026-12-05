local function planSugarCane(wanted)
  local existing=memory.get("sugar_cane_patch")
  if existing and not wanted then return existing end
  local water=findBlockBatch("water",24,64)
  local ice=findBlockBatch("frosted_ice",24,64)
  if not water or not ice then return nil,"cannot survey nearby water or frosted ice" end
  local occupied=settlement.roadOccupied(settlement.get())
  local plan={cells={},state="planned",exactRoots=true}
  for _,shore in ipairs(nativeCaneShores(water,ice)) do
    local observations={}
    for _,cell in ipairs(shore.roots) do
      local x,y,z=cell.x,cell.y,cell.z
      cell.protected=occupied[x..","..z] or settlement.roadProtected(x,z)
      local view=not cell.protected and inspectBlock(x,y,z)
      cell.supported=view and view.caneRootSupported==true
      observations[#observations+1]=cell
    end
    for _,root in ipairs(nativeCaneSites(observations)) do
      plan.water=plan.water or shore.water
      plan.cells[#plan.cells+1]=root
    end
    if #plan.cells>=(wanted or 1) then return plan end
  end
  return nil,"cannot find enough plantable root cells beside observed water"
end

local function confirmCaneRoot(cell,persist)
  cell.before,cell.planted=nil,true
  persist()
end

local function placeCaneRoot(site,cell,supply,persist)
  local function verify()
    local actual=inspectBlock(cell.x,cell.y,cell.z)
    if not actual or actual.caneRootSupported~=true or not nativeReplaceableBuildingSite(actual.block) or
        settlement.roadOccupied(settlement.get())[cell.x..","..cell.z] or
        not tools.observe() or storage.materialReserve("sugar_cane")>supply.reserved then return false end
    local ordinary=crafting.plainCount("sugar_cane")
    if not ordinary or ordinary<=supply.held then return false end
    cell.before=ordinary
    persist()
    return true
  end
  for _=1,2 do
    local slot=goalSkills.plainSlot("sugar_cane")
    if not slot then return false,"need an ordinary sugar cane to plant" end
    local placed,why=placeOrdinaryAt(site,cell.x,cell.y,cell.z,"sugar_cane",slot,supply.held,
      {belowOnly=true,crouch=false,verify=verify})
    if placed or why~="the ordinary block supply changed" then return placed,why end
  end
  return false,"the ordinary sugar cane changed before planting"
end

local function plantSugarCane(plan,count,supply,persist)
  jobs.plan({sugarCane=true})
  for index=1,count do
    local cell=plan.cells[index]
    local current,why=inspectBlock(cell.x,cell.y,cell.z)
    if not current then return false,why end
    local ordinary=tools.observe() and crafting.plainCount("sugar_cane")
    local progress=nativeCaneProgress(cell,current.block,plan.exactRoots,ordinary or -1)
    if progress=="rootChanged" then return false,"a selected cane root changed before placement was confirmed" end
    if progress=="rootPlaced" then
      confirmCaneRoot(cell,persist)
    elseif progress=="rootMissing" then
      if current.caneRootSupported~=true or not nativeReplaceableBuildingSite(current.block) then
        return false,"the selected crop cell no longer supports sugar cane"
      end
      local site=Site.new()
      if not site:scan(cell.x-2,cell.y-2,cell.z-2,cell.x+2,cell.y+2,cell.z+2) then
        return false,"cannot inspect the planting approach"
      end
      local protected={}
      for _,neighbor in ipairs(nativeCaneNeighbors(cell)) do
        if settlement.roadProtected(neighbor.x,neighbor.z) then protected[#protected+1]=neighbor end
      end
      local placed,problem
      for _,stand in ipairs(nativeCaneStands(site.cells,cell,me,protected)) do
        if goTo(stand.x,stand.z,0.2,nil,cell.y) then
          local applied,why=placeCaneRoot(site,cell,supply,persist)
          if applied then
            local actual=inspectBlock(cell.x,cell.y,cell.z)
            local now=tools.observe() and crafting.plainCount("sugar_cane")
            if not actual or nativeCaneProgress(cell,actual.block,true,now or -1)~="rootPlaced" then
              return false,"cannot confirm the sugar-cane placement and its inventory debit"
            end
            confirmCaneRoot(cell,persist)
            placed=true
            break
          end
          problem=why or problem
        end
      end
      if not placed then return false,problem or "cannot reach and plant the selected sugar-cane cell" end
    end
    jobs.checkpoint({phase="planting sugar cane",planted=index})
  end
  plan.state="planted"
  memory.set("sugar_cane_patch",plan)
  return true,nil,count
end

function runCanePlanting(request,saveRequest)
  local plan=request.canePlan
  local reason
  if not plan then
    plan,reason=planSugarCane(request.count)
    if not plan then return false,reason end
    request.canePlan=plan
    saveRequest(request)
  end
  local count=request.count or #plan.cells
  if count>#plan.cells then return false,"the retained cane patch does not contain enough plantable cells" end
  if count==0 then return false,"the retained cane patch has no root cells" end
  local first=plan.cells[1]
  local function approach()
    if eyeDistance(first.x+.5,first.y+.5,first.z+.5)<12 then return true end
    return goTo(first.x+.5,first.z+.5,3,600,nil,first.y)
  end
  if not approach() then return false,"cannot return to the selected cane patch" end
  if not tools.observe() then return false,"cannot inspect the carried cane" end
  local ordinary=crafting.plainCount("sugar_cane")
  if ordinary==nil then return false,"ordinary carried cane is unavailable" end
  local observations,unavailable={}
  for i=1,count do
    local cell=plan.cells[i]
    local view,why=inspectBlock(cell.x,cell.y,cell.z)
    if not view then
      unavailable=why or "cannot inspect a selected cane root"
      break
    end
    observations[i]={observed=view.block,planted=cell.planted,before=cell.before}
  end
  local function persist() saveRequest(request) end
  local observed=nativeCaneSupplyRead(observations,plan.exactRoots,ordinary)
  for _,index in ipairs(observed.confirmed) do
    confirmCaneRoot(plan.cells[index],persist)
  end
  if observed.changed then return false,"a selected cane root changed before placement was confirmed" end
  if unavailable then return false,unavailable end
  local supply=nativeMaterialSupply("sugar_cane",ordinary,storage.materialReserve("sugar_cane"),request.caneSupply)
  request.caneSupply=supply
  saveRequest(request)
  local short;short,reason=storage.acquireMaterials(supply,observed.missing)
  if short==nil then return false,reason end
  count=nativeCanePlantingCount(request.count,count,short)
  if not count then return false,reason or ("need "..short.." more ordinary sugar cane for this patch") end
  if not request.count then request.count=count;saveRequest(request) end
  if not approach() then return false,"cannot return to the selected cane patch" end
  local ok,error,planted=plantSugarCane(plan,count,supply,persist)
  if ok then request.planted,request.caneSupply=planted,nil end
  return ok,error
end

