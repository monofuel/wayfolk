-- Explicit portal contact follows a real Minecraft path. Ordinary navigation
-- keeps treating portal membranes as unsuitable destinations; only this short
-- observed frame crossing uses normal move/jump inputs through those cells.

function goalSkills.enterPortal(f,dimension,deadline)
  if not nativeValidPortalContact(f,dimension,deadline,tick) then
    return false,'need an observed portal frame and remaining approach time'
  end
  local view,why=inspectSurvival()
  if not view or view.dimension~=dimension then return false,why or 'the portal approach dimension changed' end
  if tick>=deadline then return false,'the portal approach time expired' end
  local bounds=nativePortalApproach(f,me)
  if not bounds then return false,'need a nearby supported portal approach first' end
  local site=Site.new()
  if not site:scan(bounds.x0,bounds.y0,bounds.z0,bounds.x1,bounds.y1,bounds.z1) then
    return false,'the portal frame observation is unavailable'
  end
  local issue=nativePortalFrameIssue(f,site.cells)
  if issue then return false,issue end
  if tick>=deadline then return false,'the portal approach time expired' end
  jobs.checkpoint({phase='approaching the observed Nether portal'})
  if tick>=deadline then return false,'the portal approach time expired' end
  local path;path,why=minecraftPath(f.x+.5,f.z+.5,.2,nil,f.y)
  if not path or not path.reached then return false,why or 'no complete Minecraft path into the portal' end
  local contact=false
  for _,leg in ipairs(nativePortalPathLegs(f,path.nodes or {},site.cells)) do
    if tick>=deadline then return false,'the portal approach time expired' end
    if leg.kind=='blocked' then return false,leg.issue end
    local n=leg.target
    if leg.kind=='contact' then
      local untilTick=math.min(deadline,tick+180)
      local lastRead=tick-5
      while not nativePortalReached(me,n,.2,.2) do
        if tick>=untilTick then return false,'the observed portal step did not finish in time' end
        local before={x=me.x,y=me.y,z=me.z}
        jobs.checkpoint({phase='walking through the observed Nether portal'})
        if tick>=untilTick then return false,'the portal approach time expired' end
        if nativePortalContactShifted(before,me) then return false,'the portal path changed after a checkpoint' end
        if nativeObservedPortalContact(f,me,blocks.name(0,0,0)) then contact=true end
        if tick-lastRead>=5 then
          view,why=inspectSurvival();lastRead=tick
          if not view then return false,why end
          if view.dimension~=dimension then return contact,'dimension changed during portal contact' end
        end
        if tick>=untilTick then return false,'the portal approach time expired' end
        local step=nativePortalContactMotion(leg,me)
        local dx,dy,dz=step.dx,step.dy,step.dz
        if not nativePortalMotionSupported(blocks.name(dx,dy-1,dz),blocks.name(dx,dy,dz),blocks.name(dx,dy+1,dz)) then
          return false,'the portal step no longer has its observed frame and support'
        end
        lookAt(n.x,me.y+EYE_HEIGHT,n.z);move(step.speed,0)
        if step.jump then jump() end
        coroutine.yield()
      end
      contact=true
    else
      local ok;ok,why=goTo(n.x,n.z,.2,math.min(180,deadline-tick),n.y)
      if not ok then return false,why or 'the ordinary portal approach is blocked' end
    end
  end
  return contact,contact and 'actual portal contact' or 'the path did not reach the observed portal'
end

-- An explicitly requested short Nether visit returns through the observed
-- arrival frame. Build-only requests never enter it. Coordinates are scoped
-- to their actual dimension; received portal cells are not hidden targets.
local function tripDimension()
  local view,why=inspectSurvival()
  return view and view.dimension,why
end
local function tripFrame()
  local cells,why=findBlocks('nether_portal',6)
  if not cells then return nil,why or 'the arrival portal observation is unavailable' end
  return nativeArrivalPortal(cells)
end
local function observedPortal(point)
  local bounds=nativePortalDiscoveryBounds(point)
  local site=Site.new()
  if not site:scan(bounds.x0,bounds.y0,bounds.z0,bounds.x1,bounds.y1,bounds.z1) then
    return nil,nil
  end
  return nativeExactObservedPortal(point,site.cells)
end
local function portalStanding(f)
  local site=Site.new()
  if not site:scan(f.x-2,f.y-2,f.z-2,f.x+3,f.y+2,f.z+3) then return false,'the portal exit terrain is unavailable' end
  local deadline=tick+600
  for _,p in ipairs(nativePortalExits(f,site.bounds,site.cells)) do
    if tick>=deadline then return false,'the supported portal exit time expired' end
    local reached=goTo(p.x+.5,p.z+.5,.15,deadline-tick,nil,p.y)
    if reached and nativePortalReached(me,{x=p.x+.5,y=p.y,z=p.z+.5},.2,.2) and
        blocks.name(0,0,0)~='nether_portal' then return true end
  end
  return false,'no observed supported exit from the portal was actually reached'
end
local function tripCross(f,from,to)
  local dim,why=tripDimension()
  local observed=nativePortalDimensionRead(dim,from,to)
  if observed=='portalDestination' then return true,nil,dim end
  if observed=='unexpectedDimension' then return false,why or 'the trip dimension is not the expected portal side' end
  local ok;ok,why=goalSkills.enterPortal(f,from,tick+600)
  if not ok then return false,why end
  for _=1,120 do
    dim,why=tripDimension()
    local observed=nativePortalDimensionRead(dim,from,to)
    if observed=='portalDestination' then return true,nil,dim end
    if observed=='unexpectedDimension' then return false,why or 'the portal led to an unexpected dimension' end
    jobs.checkpoint({phase='waiting for the actual portal dimension transition'})
    coroutine.yield()
  end
  return false,'no natural portal dimension transition was observed'
end
function goalSkills.portalTripPending()
  return nativePortalTripPending(memory.get('requests') or {})
end
local function savePhase(r,transition)
  local trip=r.trip
  for _,field in ipairs({'stage','entered','returned','remaining'}) do
    if transition[field]~=nil then trip[field]=transition[field] end
  end
  portal.save(r)
end
local function advanceTrip(r,dim)
  local next=nativePortalTripAdvance(r.trip.stage,dim,r.trip.remaining)
  if next.issue~='' then return false,next.issue end
  savePhase(r,next)
  return true
end
local function findTripEntry(r)
  local t=r.trip
  if t.entry then return r end
  if r.exact and r.target then
    local opening,why=observedPortal(r.target)
    if why then return nil,why end
    if opening then
      t.entry=opening
      portal.save(r)
      return r
    end
  end
  -- Reuse a completed portal from this bot's actual records without
  -- taking its material receipt or editing its frame.
  for _,old in ipairs(memory.get('requests') or {}) do
    if old.id~=r.id and nativeReusablePortalEntry(old,me,r) then
      local work=nativePortalConstruction(old.portal)
      local at=work.approach
      if goTo(at.x,at.z,.15,600,nil,at.y) and portal.verify(old) then
        t.entry=work.opening
        break
      end
    end
  end
  if not t.entry then
    local ok,why,notice=portal.run(r)
    if not ok then return nil,why,notice end
    r=nativeReadAcceptedRequest(memory.get('requests') or {},r.id) or r
    r.trip.entry=nativePortalConstruction(r.portal).opening
    local registry=settlement.get()
    registry.buildings[r.buildingId].state='complete'
    memory.set('settlement',registry)
  end
  return r
end

function goalSkills.visitPortal(r)
  local dim,why=tripDimension()
  if not dim then return false,why or 'the current dimension is unknown' end
  if not r.trip then
    local initial=nativePortalTripAdvance('',dim)
    if initial.issue~='' then return false,initial.issue end
    r.trip={stage=initial.stage,home={x=me.x,y=me.y,z=me.z,grounded=me.onGround}}
    portal.save(r)
  end
  local t=r.trip
  local function cross(frame,from,to)
    local ok;ok,why,dim=tripCross(frame,from,to)
    return ok,why
  end
  local function advance() return advanceTrip(r,dim) end
  local actions={
    prepareFrame=function()
      local next,issue,notice=findTripEntry(r)
      if not next then return false,issue,notice end
      r,t=next,next.trip
      return true
    end,
    approachEntry=function() return portalStanding(t.entry) end,
    crossOutbound=function() return cross(t.entry,'minecraft:overworld','minecraft:the_nether') end,
    observeArrival=function()
      t.arrival,why=tripFrame()
      if not t.arrival then return false,why end
      portal.save(r)
      return true
    end,
    exitArrival=function() return portalStanding(t.arrival) end,
    beginOutsideWait=advance,
    waitOutside=function()
      -- Count only confirmed time spent outside the frame in the correct dimension.
      while t.remaining~=0 do
        jobs.checkpoint({phase='outside the portal before the requested return',remaining=t.remaining})
        dim,why=tripDimension()
        local slice=nativePortalOutsideWait(dim,blocks.name(0,0,0)~='nether_portal',t.remaining)
        if slice.issue~='' then return false,why or slice.issue end
        waitTicks(slice.ticks)
        t.remaining=slice.remaining;portal.save(r)
      end
      return true
    end,
    crossReturn=function() return cross(t.arrival,'minecraft:the_nether','minecraft:overworld') end,
    exitReturn=function()
      local step=nativePortalReturnStep(blocks.name(0,0,0))
      if step=='continueHome' then return true end
      if step=='returnPositionUnknown' then return false,'the Overworld return position is not observable yet' end
      local actual,issue=observedPortal({x=me.x,y=me.y,z=me.z})
      if not actual then return false,issue or 'I could not see a complete frame at the portal I returned through' end
      t.returnArrival=actual
      portal.save(r)
      return portalStanding(actual)
    end,
    reachDeparture=function()
      return goTo(t.home.x,t.home.z,.3,1200,nil,t.home.y) and nativePortalReached(me,t.home,.35,.3),
        'the final supported route back to the recorded departure is blocked'
    end,
    advance=advance,
  }
  while t.stage~='complete' do
    local work=nativePortalTripWork(t.stage,dim,t.arrival~=nil)
    if work.issue~='' then return false,why or work.issue end
    if #work.actions==0 then break end
    for _,action in ipairs(work.actions) do
      local ok,issue,notice=actions[action]()
      if not ok then return false,issue,notice end
    end
    if t.stage~='complete' then dim,why=tripDimension() end
  end
  return t.entered==true and t.returned==true
end
