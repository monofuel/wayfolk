function planSugarCane(wanted)
  local existing=memory.get("sugar_cane_patch")
  if existing and not wanted then return existing end
  local water=findBlockBatch("water",24,64)
  local ice=findBlockBatch("frosted_ice",24,64)
  if not water or not ice then return nil,"cannot survey nearby water or frosted ice" end
  for _,iceCell in ipairs(ice) do water[#water+1]=iceCell end
  local seen,occupied={},settlement.roadOccupied(settlement.get())
  local plan={cells={},state="planned",exactRoots=true}
  for _,edge in ipairs(water) do
    local observations={}
    for _,cell in ipairs(nativeCaneNeighbors({x=edge.x,y=edge.y+1,z=edge.z})) do
      local x,y,z=cell.x,cell.y,cell.z
      local key=x..","..y..","..z
      if not seen[key] then
        seen[key]=true
        cell.protected=occupied[x..","..z] or settlement.roadProtected(x,z)
        local view=not cell.protected and inspectBlock(x,y,z)
        cell.supported=view and view.caneRootSupported==true
        observations[#observations+1]=cell
      end
    end
    for _,root in ipairs(nativeCaneSites(observations)) do
      plan.water=plan.water or edge
      plan.cells[#plan.cells+1]=root
    end
    if #plan.cells>=(wanted or 1) then return plan end
  end
  return nil,"cannot find enough plantable root cells beside observed water"
end

function plantSugarCane(plan,count,supply,persist)
  jobs.plan({sugarCane=true})
  for index=1,count do
    local cell=plan.cells[index]
    local current,why=inspectBlock(cell.x,cell.y,cell.z)
    if not current then return false,why end
    local ordinary=tools.observe() and crafting.plainCount("sugar_cane")
    local progress=nativeCaneProgress(cell,current.block,plan.exactRoots,ordinary or -1)
    if progress=="rootChanged" then return false,"a selected cane root changed before placement was confirmed" end
    if progress=="rootPlaced" then
      cell.before,cell.planted=nil,true
      persist()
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
      local placed
      for _,stand in ipairs(nativeCaneStands(site.cells,cell,me,protected)) do
        if goTo(stand.x,stand.z,0.2,nil,cell.y) then
          local slot=goalSkills.plainSlot("sugar_cane")
          if not slot then return false,"need an ordinary sugar cane to plant" end
          local function verify(selected)
            local actual=inspectBlock(cell.x,cell.y,cell.z)
            if not actual or actual.caneRootSupported~=true or not nativeReplaceableBuildingSite(actual.block) or
                settlement.roadOccupied(settlement.get())[cell.x..","..cell.z] or
                not tools.observe() or storage.materialReserve("sugar_cane")>supply.reserved then return false end
            local n=crafting.plainCount("sugar_cane")
            if not n or n<=supply.held then return false end
            for _,carried in ipairs(inventory) do
              local meta=tools.carried(carried)
              if carried.slot==selected and carried.item=="sugar_cane" and meta and meta.custom==false then
                cell.before=n
                persist()
                return true
              end
            end
            return false
          end
          if placeAt(site,cell.x,cell.y,cell.z,"^sugar_cane$",
              {slot=slot,belowOnly=true,crouch=false,verify=verify}) then
            local actual=inspectBlock(cell.x,cell.y,cell.z)
            local now=tools.observe() and crafting.plainCount("sugar_cane")
            if not actual or nativeCaneProgress(cell,actual.block,true,now or -1)~="rootPlaced" then
              return false,"cannot confirm the sugar-cane placement and its inventory debit"
            end
            cell.before,cell.planted=nil,true
            persist()
            placed=true
            break
          end
        end
      end
      if not placed then return false,"cannot reach and plant the selected sugar-cane cell" end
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
  local missing=0
  for i=1,count do
    local cell=plan.cells[i]
    local view,why=inspectBlock(cell.x,cell.y,cell.z)
    if not view then return false,why end
    local progress=nativeCaneProgress(cell,view.block,plan.exactRoots,ordinary)
    if progress=="rootChanged" then return false,"a selected cane root changed before placement was confirmed" end
    if progress=="rootPlaced" then
      cell.before,cell.planted=nil,true
      saveRequest(request)
    elseif progress=="rootMissing" then missing=missing+1 end
  end
  local supply=nativeMaterialSupply("sugar_cane",ordinary,storage.materialReserve("sugar_cane"),request.caneSupply)
  request.caneSupply=supply
  saveRequest(request)
  local short;short,reason=storage.acquireMaterials(supply,missing)
  if short==nil then return false,reason end
  if short>0 then
    if request.count or count==short then
      return false,reason or ("need "..short.." more ordinary sugar cane for this patch")
    end
    count=count-short
  end
  if not request.count then request.count=count;saveRequest(request) end
  if not approach() then return false,"cannot return to the selected cane patch" end
  local ok,error,planted=plantSugarCane(plan,count,supply,function() saveRequest(request) end)
  if ok then request.planted,request.caneSupply=planted,nil end
  return ok,error
end

