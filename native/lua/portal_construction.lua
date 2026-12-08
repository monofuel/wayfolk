-- A requested new frame uses only observed empty land and ordinary supplies.
-- Existing portals/structures are never adopted, mined or relit by this job.
portal={}
local function portalOrder(id)
  local r=nativeReadAcceptedRequest(memory.get('requests') or {},id)
  if r and r.kind=='portal' then return r end
end
function portal.plan(r)
  local selection=nativeBeginPortalSite(r)
  if not selection then return true end
  local ground=selection.ground
  local sites=selection.search and
    settlement.levelSites(ground.x,ground.z,ground.y,'portal',8,selection.search) or {ground}
  for _,s in ipairs(sites) do
    local area=nativePortalFootprint(s)
    if not settlement.protected(area) then
      local map=Site.new()
      if map:scan(area.x0,area.y0,area.z0,area.x1,area.y1,area.z1) then
        local registry=settlement.get()
        if nativeReservePortalSite(r,registry.buildings,s,map.cells) then
          memory.set('settlement',registry);portal.save(r);return true
        end
      end
    end
    coroutine.yield()
  end
  return false,'need an observed clear, supported portal site with room on both sides, away from crops, roads and existing builds'
end
function portal.resolvePlacement(pending,owner)
  local read=nativeBeginPortalPlacementRead(portalOrder(pending.id),pending,owner)
  if read.problem then return false,read.problem end
  if read.settled then jobs.intent(nil);return true end
  local c=read.cell
  local v,why=inspectBlock(c.x,c.y,c.z)
  local now=tools.observe() and crafting.plainCount('obsidian')
  local r=portalOrder(pending.id)
  local settled,changed,problem=nativeSettlePortalPlacement(r,pending,owner,c,v,now,why)
  if not settled then return false,problem end
  if changed then portal.save(r) end
  jobs.intent(nil)
  return true
end
jobs.registerTransfer('portal_material',function(receipt,moved)
  local r=portalOrder(receipt.payload and receipt.payload.id)
  local ok,changed,why=nativeCreditPortalMaterial(r,receipt,moved)
  assert(ok,why)
  if changed then portal.save(r) end
end)
local function observeConstructionVolume(work)
  local b,map=work.bounds,Site.new()
  return map:scan(b.x0,b.y0,b.z0,b.x1,b.y1,b.z1) and map.cells
end
function portal.observeConstruction(p,work,requireLit)
  local observed=nativeCheckPortalConstruction(p,observeConstructionVolume(work),requireLit)
  if observed.issue~='' then return nil,observed.issue end
  return observed
end
local function confirmLit(r,observed)
  local latest=portalOrder(r.id)
  local ok,why=nativeCommitPortalLit(r,latest,observed)
  if ok then portal.save(latest) end
  return ok,why
end
function portal.verify(r,record)
  local observed,why=portal.observeConstruction(r.portal,nativePortalConstruction(r.portal),true)
  if not observed then return false,why end
  if record then return confirmLit(r,observed) end
  return true
end

local function placeFrameCell(accepted,index,cell,map)
  local attempt=1
  while true do
    local seen=inspectInventory()
    local slot=seen and tools.plainSlot(seen,'obsidian')
    local before=slot and tools.observe() and crafting.plainCount('obsidian')
    local placement,why=nativeStagePortalFramePlacement(portalOrder(accepted.id),index,slot,before,accepted,cell)
    if not placement then return false,why end
    local c=placement.cell
    jobs.intent(placement.pending)
    local _,reason=placeOrdinaryAt(map,c.x,c.y,c.z,'obsidian',placement.slot,placement.held,{crouch=false})
    local ok,why=portal.resolvePlacement(placement.pending,accepted.id)
    sneak(false)
    if not ok then return false,why end
    local outcome=nativePortalFrameOutcome(portalOrder(accepted.id),index,attempt,reason)
    if not outcome.retry then return outcome.placed,outcome.problem end
    attempt=outcome.retry
  end
end

local function raisePortalScaffold(step,retainDirt)
  local owned={}
  local cell,clear=nativeNextPortalScaffoldRead(step,me)
  while cell do
    local seen=inspectBlock(cell.x,cell.y,cell.z)
    cell,clear=nativeNextPortalScaffoldRead(step,me,cell,seen)
  end
  if not clear then return owned,false end
  for _=1,step.lift do
    local x,y,z,item=pillarStep('^dirt$',nil,nil,retainDirt)
    if not x then return owned,false end
    nativeRememberPortalScaffoldBlock(owned,x,y,z,item)
  end
  return owned,true
end

local function buildFrameCell(accepted,index,cell,step,retainDirt)
  local side=nativeNextPortalFrameApproach(step)
  while side.position do
    local approach=side.position
    local recovered,placed,problem
    if goTo(approach.x,approach.z,.15,600,nil,approach.y) then
      local pillar,raised=raisePortalScaffold(step,retainDirt)
      local b,map=step.bounds,Site.new()
      if raised and map:scan(b.x0,b.y0,b.z0,b.x1,b.y1,b.z1) then
        placed,problem=placeFrameCell(accepted,index,cell,map)
      end
      recovered=pillarDown(pillar)
    end
    side=nativeNextPortalFrameApproach(step,side.side,recovered,placed,problem)
    if side.collect then collectDrops(3) end
  end
  return side.problem
end

function portal.build(r)
  local accepted=r
  local p=r.portal
  if settlement.protected(p.footprint,r.buildingId) then return false,'the portal site now overlaps protected work' end
  local function retainScaffoldDirt(item)
    return nativePortalScaffoldDirtReserve(r,storage.requestedOutstanding(item,true,r.id),storage.workshopReserved(item))
  end
  local previous=0
  while true do
    local i,c=nativeNextPortalFrameCell(r,previous)
    if not i then break end
    previous=i
    local v,why=inspectBlock(c.x,c.y,c.z)
    local work,issue=nativeAdmitPortalFrameCell(r,i,v,why)
    if issue then return false,issue end
    if work.step then
      local carried=tools.observe() and crafting.plainCount('obsidian')
      if nativePortalFrameHeld(r,carried)==nil then return false,'need more ordinary unreserved obsidian' end
      local problem=buildFrameCell(accepted,i,c,work.step,retainScaffoldDirt)
      if problem then return false,problem end
      r=portalOrder(accepted.id)
    end
    jobs.checkpoint(work.checkpoint)
  end
  local cells=observeConstructionVolume(nativePortalConstruction(p))
  local latest=portalOrder(accepted.id)
  local observed,why=nativeCommitPortalFramed(accepted,latest,cells)
  if not observed then return false,why end
  portal.save(latest)
  return true,nil,observed
end
portal.usableIgnition=nativePortalIgnitionTool
function portal.light(r,observed)
  local p=r.portal
  local work=nativePortalConstruction(p)
  local why
  if not observed then observed,why=portal.observeConstruction(p,work) end
  if not observed then return false,why end
  if observed.lit then return confirmLit(r,observed) end
  if storage.requestedOutstanding('flint_and_steel',true,r.id)>0 then return false,'the ignition tool is reserved for other work' end
  local approach,aim,target=work.approach,work.aim,work.ignition
  if not goTo(approach.x,approach.z,.15,600,nil,approach.y) then return false,'cannot reach the safe portal approach' end
  local deadline
  local attempt=1
  while true do
    local seen=inspectInventory()
    local slot=seen and tools.plainSlot(seen,'flint_and_steel',portal.usableIgnition)
    seen=slot and inspectInventory()
    local ignition=seen and nativePortalIgnitionSlot(seen.items,slot,p)
    if not ignition then return false,'need a usable ordinary ignition tool' end
    jobs.checkpoint({phase='lighting the requested portal'})
    local window=nativePortalIgnitionWindow(deadline,tick)
    deadline=window.deadline
    if not window.remaining or not waitUntil(function()
      lookAt(aim.x,aim.y,aim.z)
      return nativeTopUseHit(me.look,target.x,target.y,target.z)
    end,window.remaining) then return false,'cannot see the portal bottom frame safely' end
    if storage.requestedOutstanding('flint_and_steel',true,r.id)>0 then return false,'the ignition tool is reserved for other work' end
    local applied,problem=interactBlock('ignitePortal',target.x,target.y,target.z,ignition)
    local outcome=nativePortalIgnitionOutcome(attempt,applied,problem)
    if outcome.verify then return portal.verify(r,true) end
    if not outcome.retry then return false,outcome.problem end
    attempt=outcome.retry
  end
end
function portal.run(r)
  jobs.plan({portal=true})
  local scene,why=inspectSurvival()
  if not scene or scene.dimension~='minecraft:overworld' then return false,why or 'portal construction needs the known Overworld worksite' end
  local ok;ok,why=jobs.resolveTransfer();if not ok then return false,why end
  ok,why=portal.plan(r);if not ok then return false,why end
  r=portalOrder(r.id)
  local notice
  ok,why,notice=portal.prepare(r);if not ok then return false,why,notice end
  r=portalOrder(r.id)
  local framed
  ok,why,framed=portal.build(r);if not ok then return false,why end
  r=portalOrder(r.id)
  ok,why=portal.light(r,framed);if not ok then return false,why end
  local approach=nativePortalConstruction(r.portal).approach
  if not goTo(approach.x,approach.z,.15,600,nil,approach.y) then return false,'the lit portal still needs a verified safe approach' end
  local recorded=portalOrder(r.id)
  if not recorded then return false,'the confirmed portal has no matching accepted request' end
  ok,why=portal.verify(recorded)
  if not ok then return false,why end
  local registry=settlement.get()
  ok,why=nativeCompletePortalSite(recorded,registry.buildings)
  if not ok then return false,why end
  memory.set('settlement',registry)
  return true
end
