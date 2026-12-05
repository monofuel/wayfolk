function installFarmExpansion(roadNodes,farmSeedStock,farmSeedReserve,prepareFarmSeeds,useOnTop)
  -- Farm enlargement. The remembered farm stays one rectangle so every reader
  -- (upkeep, protection, roads, navigation masking, inspect_farm) sees the
  -- enlarged bounds; inspect_farm observes at most 8x8 cells.
  -- Cells the farm must leave alone: road tiles, entrances, endpoints and torch
  -- posts, a walkway around each building, the cane patch and its water, and
  -- the shoulders of roads that may still be widened.
  local function farmClaims(exceptPlot)
    local value=settlement.get()
    local plots=memory.get("farm_plots") or {}
    local claimed=settlement.roadOccupied(value)
    for _,road in pairs(value.roads) do
      if road.state~="complete" or road.width~=2 then
        for _,n in ipairs(roadNodes(road)) do
          for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do claimed[(n.x+d[1])..","..(n.z+d[2])]=true end
        end
      end
    end
    for _,p in ipairs(value.streetlights or {}) do
      claimed[p.x..","..p.z]=true
      if p.relocation then claimed[p.relocation.x..","..p.relocation.z]=true end
    end
    local cane=memory.get("sugar_cane_patch")
    for _,cell in ipairs(cane and cane.cells or {}) do claimed[cell.x..","..cell.z]=true end
    if cane and cane.water then claimed[cane.water.x..","..cane.water.z]=true end
    return function(x,z)
      if claimed[x..","..z] then return true end
      for _,plot in ipairs(plots) do
        if plot.id~=exceptPlot and x>=plot.x0 and x<=plot.x1 and z>=plot.z0 and z<=plot.z1 then return true end
      end
      for _,building in pairs(value.buildings) do
        if nativeBuildingOverlap({x0=x,x1=x,z0=z,z1=z},building.footprint,1) then return true end
      end
      return false
    end
  end

  function farmExpansionDue(farm)
    local blocked=memory.get("farm_expansion_blocked")
    local retry=nativeWheatGrowthRetry(farm,farmPlots(),(memory.get("stock_targets") or {}).farm_area or 24,tick,blocked)
    if retry.resetTick then
      blocked.tick=tick
      memory.set("farm_expansion_blocked",blocked)
    end
    return retry.due
  end

  -- Yielding: acquire the observed site and persist the selected footprint.
  local function planFarmExpansion(seeds)
    local pending=memory.get("farm_expansion")
    if pending and pending.state=="reserved" then return pending end
    local farm=memory.get("farm")
    if not farm then return nil,"need a remembered farm" end
    local scope=nativeWheatGrowthScope(farm)
    if not scope then return nil,"the farm already fills its observed area" end
    if seeds<scope.minSeeds then return nil,"need at least "..scope.minSeeds.." wheat seeds to enlarge the farm" end
    local y=farm.floorY
    local torchX=farm.torchX or math.floor((farm.x0+farm.x1)/2)
    local torchZ=farm.torchZ or math.floor((farm.z0+farm.z1)/2)
    if not goTo(torchX+0.5,torchZ+0.5,3,600) then return nil,"cannot reach the farm to survey it" end
    local site=Site.new()
    if not site:scan(scope.x0,y,scope.z0,scope.x1,y+2,scope.z1) then return nil,"cannot survey around the farm" end
    local claimed,claims=farmClaims(),{}
    for x=scope.x0,scope.x1 do
      for z=scope.z0,scope.z1 do
        if claimed(x,z) then claims[#claims+1]={x=x,z=z} end
      end
      coroutine.yield()
    end
    local chosen=nativeWheatGrowth(site.bounds,site.cells,farm,claims,seeds,#(memory.get("farm_plots") or {})==0,me)
    if #chosen.cells==0 then
      if chosen.blocked then
        memory.set("farm_expansion_blocked",{farm=nativeWheatGrowthKey(farm),tick=tick,reason=chosen.reason})
      end
      return nil,chosen.reason
    end
    local plan={schema=1,state="reserved",floorY=y,cells=chosen.cells,irrigated=chosen.irrigated}
    if chosen.separate then
      plan.extra="second_plot"
      memory.set("farm_plots",{{id=plan.extra,state="reserved",floorY=y,wet=chosen.wet,
        x0=chosen.x0,x1=chosen.x1,z0=chosen.z0,z1=chosen.z1}})
      log("farm: reserved a second nine-cell plot at "..chosen.x0..","..y..","..chosen.z0.."; hydrated "..chosen.wet.."/9")
    else
      farm.x0,farm.x1,farm.z0,farm.z1=chosen.x0,chosen.x1,chosen.z0,chosen.z1
      if site:get(torchX,y+1,torchZ)=="torch" then farm.torchX,farm.torchZ=torchX,torchZ end
      memory.set("farm",farm)
      log("farm: reserved "..#plan.cells.." cells to enlarge the farm to "..(farm.x1-farm.x0+1).."x"..(farm.z1-farm.z0+1))
    end
    memory.set("farm_expansion",plan)
    memory.set("farm_expansion_blocked",nil)
    jobs.checkpoint({phase="reserved farm extension",cells=#plan.cells})
    return plan
  end

  -- Yielding: enlarge the remembered farm and plant the new cells. Each crop is
  -- confirmed from the world. Safe to rerun: planted cells are kept, and cells
  -- something else has since occupied are left alone.
  function expandFarm(seedReserve)
    local pending=memory.get("farm_expansion")
    local plan,reason=pending
    if not pending or pending.state~="reserved" then
      if (memory.get("storage_capacity_needed") or {}).food then return false,"need usable food storage before expanding the farm" end
      local ok,why=ensureTool("hoe")
      if not ok then return false,why end
      local supplies
      supplies,why=storage.loadedIngredients()
      if not supplies then return false,why end
      local carried=farmSeedStock()
      if carried==nil then return false,"cannot verify ordinary carried wheat seeds" end
      local budget=nativeFarmGrowthBudget(carried,(supplies.wheat_seeds or {}).count or 0,farmSeedReserve(),seedReserve or 0)
      plan,reason=planFarmExpansion(budget)
      if not plan then return false,reason end
    end
    jobs.plan(memory.get("farm"))
    local y=plan.floorY
    local claimed=farmClaims(plan.extra)
    local todo,confirmed,tilling={},0,false
    local function observe(cell)
      local crop,why=inspectBlock(cell.x,y+1,cell.z)
      if not crop then return nil,why end
      local soil,above
      if crop.block~="wheat" then
        soil,why=inspectBlock(cell.x,y,cell.z)
        if not soil then return nil,why end
        above,why=inspectBlock(cell.x,y+2,cell.z)
        if not above then return nil,why end
      end
      local work=nativeWheatGrowthWork(crop.block,soil and soil.block,above and above.block,claimed(cell.x,cell.z))
      if work.state=="growthUnknown" then return nil,"cannot observe the reserved extension cell" end
      if work.state=="growthOccupied" then
        cell.skipped=true
        memory.set("farm_expansion",plan)
        log("farm: leaving occupied extension cell "..cell.x..","..cell.z.." alone")
      elseif work.state=="growthPlanted" then
        confirmed=confirmed+1
      end
      return work
    end
    for _,cell in ipairs(plan.cells) do
      if not cell.skipped then
        local work,why=observe(cell)
        if not work then return false,why end
        if work.state=="growthReady" then
          todo[#todo+1]=cell
          tilling=tilling or work.till
        end
      end
    end
    if tilling then
      local ok
      ok,reason=ensureTool("hoe")
      if not ok then return false,reason end
    end
    local supplyReason
    if #todo>0 then
      local ready
      ready,supplyReason=prepareFarmSeeds(#todo)
      if not ready and memory.get("__transfer") then return false,supplyReason end
    end
    local planted=0
    local function plant(cell,work)
      local x,z=cell.x,cell.z
      local available=farmSeedStock()
      if not available or available<=farmSeedReserve() then
        return false,supplyReason or "need ordinary wheat seeds to finish the farm extension"
      end
      if work.cover~="air" and work.cover~="snow" then
        local near=goTo(x+0.5,z+0.5,2,300)
        local why
        work,why=observe(cell)
        if not work then return false,why end
        if work.state~="growthReady" then return true end
        if not near or (work.cover~="air" and not mineAt(x,y+1,z,100,work.cover)) then
          return false,"cannot clear the farm extension"
        end
      end
      local arrived=goTo(x+0.5,z+0.5,0.25)
      local why
      work,why=observe(cell)
      if not work then return false,why end
      if work.state~="growthReady" then return true end
      if not arrived then return false,"cannot reach the farm extension" end
      if work.cover=="snow" and not mineAt(x,y+1,z,100,"snow") then return false,"cannot clear snow from the farm extension" end
      if work.till and not useOnTop(x,y,z,"_hoe$",y,"farmland") then return false,"cannot till the farm extension" end
      if not useOnTop(x,y,z,"^wheat_seeds$",y+1,"wheat",true) then return false,"cannot plant the farm extension" end
      local seen=inspectBlock(x,y+1,z)
      if not seen or seen.block~="wheat" then return false,"farm extension planting was not confirmed" end
      planted=planted+1
      confirmed=confirmed+1
      jobs.checkpoint({phase="enlarging farm",x=x,z=z,planted=planted})
      return true
    end
    claimed=farmClaims(plan.extra)
    for _,cell in ipairs(todo) do
      local work,why=observe(cell)
      if not work then return false,why end
      if work.state=="growthReady" then
        local ok
        ok,why=plant(cell,work)
        if not ok then return false,why end
      end
    end
    if confirmed==0 then return false,"all planned extension cells are occupied; preserving the pending farm plan" end
    plan.state="complete"
    memory.set("farm_expansion",plan)
    if plan.extra then
      local plots=memory.get("farm_plots") or {}
      for _,plot in ipairs(plots) do if plot.id==plan.extra then plot.state="complete" end end
      memory.set("farm_plots",plots)
    end
    local farm=memory.get("farm")
    log("farm: enlarged to "..(farm.x1-farm.x0+1).."x"..(farm.z1-farm.z0+1).."; planted "..planted.." new wheat crops")
    return true
  end
end
