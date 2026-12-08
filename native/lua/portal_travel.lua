-- Explicit portal contact follows a real Minecraft path. Ordinary navigation
-- keeps treating portal membranes as unsuitable destinations; only this short
-- observed frame crossing uses normal move/jump inputs through those cells.

local function walkPortalContact(f,dimension,cursor,leg,clock)
  local target=leg.target
  while true do
    local turn=nativePortalContactTurn(cursor,clock,target,me,tick)
    if turn.action=='checkpoint' then
      local before={x=me.x,y=me.y,z=me.z}
      jobs.checkpoint({phase='walking through the observed Nether portal'})
      turn=nativePortalContactCheckpoint(cursor,clock,f,before,me,blocks.name(0,0,0),tick)
      if turn.action=='readDimension' then
        local view,why=inspectSurvival()
        turn=nativePortalContactDimension(cursor,clock,dimension,view,tick,why)
      end
    end
    if turn.action~='move' then return turn.action=='reached',turn.accepted,turn.reason end
    local step=nativePortalContactMotion(leg,me)
    local dx,dy,dz=step.dx,step.dy,step.dz
    if not nativePortalMotionSupported(blocks.name(dx,dy-1,dz),blocks.name(dx,dy,dz),blocks.name(dx,dy+1,dz)) then
      return false,false,'the portal step no longer has its observed frame and support'
    end
    lookAt(target.x,me.y+EYE_HEIGHT,target.z);move(step.speed,0)
    if step.jump then jump() end
    coroutine.yield()
  end
end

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
  local legs=nativePortalPathLegs(f,path.nodes or {},site.cells)
  local cursor={deadline=deadline}
  while true do
    local step=nativeNextPortalPathStep(legs,cursor,tick)
    if not step.leg then return step.accepted,step.reason end
    local n=step.leg.target
    if step.clock then
      local reached,accepted,reason=walkPortalContact(f,dimension,cursor,step.leg,step.clock)
      if not reached then return accepted,reason end
    else
      local ok;ok,why=goTo(n.x,n.z,.2,step.walkTicks,n.y)
      if not ok then return false,why or 'the ordinary portal approach is blocked' end
    end
  end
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
  local b,site=nativePortalExitBounds(f),Site.new()
  if not site:scan(b.x0,b.y0,b.z0,b.x1,b.y1,b.z1) then return false,'the portal exit terrain is unavailable' end
  local exits=nativePortalExits(f,site.bounds,site.cells)
  local step=nativeNextPortalExit(exits,nil,tick)
  while step.target do
    local p=step.target
    local walked=goTo(p.x,p.z,.15,step.walkTicks,nil,p.y)
    if nativePortalExitReached(walked,me,p,walked and blocks.name(0,0,0)) then return true end
    step=nativeNextPortalExit(exits,step,tick)
  end
  return false,step.reason
end
local function tripCross(f,from,to)
  local dim,why=tripDimension()
  local step=nativeBeginPortalCrossing(dim,from,to,why,tick)
  if step.action=='approach' then
    local ok;ok,why=goalSkills.enterPortal(f,from,step.deadline)
    if not ok then return false,why end
    while step.remaining do
      dim,why=tripDimension()
      step=nativeObservePortalCrossing(step.remaining,dim,from,to,why)
      if step.action=='waiting' then
        jobs.checkpoint({phase='waiting for the actual portal dimension transition'})
        coroutine.yield()
      end
    end
  end
  return step.action=='arrived',step.reason,step.dimension
end
function goalSkills.portalTripPending()
  return nativePortalTripPending(memory.get('requests') or {})
end
local function saveTripUpdate(r,apply,...)
  local latest=nativeReadAcceptedRequest(memory.get('requests') or {},r.id)
  local ok,issue=apply(r,latest,...)
  if not ok then return nil,issue end
  portal.save(latest)
  return latest
end
local function saveTripFrame(r,slot,frame,at)
  local dimension,why=tripDimension()
  if not dimension then return nil,why or 'the current dimension is unknown' end
  return saveTripUpdate(r,nativeRecordPortalTripFrame,slot,dimension,frame,at)
end
local function findTripEntry(r)
  if r.trip.entry then return r end
  if r.exact and r.target then
    local opening,why=observedPortal(r.target)
    if why then return nil,why end
    if opening then return saveTripFrame(r,'entry',opening) end
  end
  -- Reuse a completed portal from this bot's actual records without
  -- taking its material receipt or editing its frame.
  for _,old in ipairs(memory.get('requests') or {}) do
    if old.id~=r.id and nativeReusablePortalEntry(old,me,r) then
      local work=nativePortalConstruction(old.portal)
      local at=work.approach
      if goTo(at.x,at.z,.15,600,nil,at.y) and portal.verify(old) then
        return saveTripFrame(r,'entry',work.opening)
      end
    end
  end
  local ok,why,notice=portal.run(r)
  if not ok then return nil,why,notice end
  r=nativeReadAcceptedRequest(memory.get('requests') or {},r.id) or r
  local recorded,issue=saveTripFrame(r,'entry',nativePortalConstruction(r.portal).opening)
  if not recorded then return nil,issue end
  local registry=settlement.get()
  registry.buildings[recorded.buildingId].state='complete'
  memory.set('settlement',registry)
  return recorded
end

function goalSkills.visitPortal(r)
  local dim,why=tripDimension()
  if not dim then return false,why or 'the current dimension is unknown' end
  local latest=nativeReadAcceptedRequest(memory.get('requests') or {},r.id)
  local retained,issue,created=nativeRetainPortalDeparture(r,latest,dim,me)
  if not retained then return false,issue end
  r=latest
  if created then portal.save(r) end
  local t=r.trip
  local walkedHome
  local function cross(frame,from,to)
    local ok;ok,why,dim=tripCross(frame,from,to)
    return ok,why
  end
  local function updateTrip(apply,...)
    local latest,issue=saveTripUpdate(r,apply,...)
    if not latest then return false,issue end
    r,t=latest,latest.trip
    return true
  end
  local function advance() return updateTrip(nativeAdvanceSavedPortalTrip,dim) end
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
      local opening,issue=tripFrame()
      if not opening then return false,issue end
      local latest,problem=saveTripFrame(r,'arrival',opening)
      if not latest then return false,problem end
      r,t=latest,latest.trip
      return true
    end,
    exitArrival=function() return portalStanding(t.arrival) end,
    beginOutsideWait=advance,
    waitOutside=function()
      local checkpoint=nativeSavedPortalCooldownCheckpoint(t)
      while checkpoint do
        jobs.checkpoint(checkpoint)
        dim,why=tripDimension()
        local slice=nativePlanPortalCooldown(t,dim,blocks.name(0,0,0),me.onGround,tick)
        if slice.issue~='' then return false,why or slice.issue end
        waitTicks(slice.ticks)
        dim,why=tripDimension()
        local ok,issue=updateTrip(nativeSettlePortalCooldown,slice,dim,blocks.name(0,0,0),me.onGround,tick)
        if not ok then return false,why or issue end
        checkpoint=nativeSavedPortalCooldownCheckpoint(t)
      end
      return true
    end,
    crossReturn=function() return cross(t.arrival,'minecraft:the_nether','minecraft:overworld') end,
    exitReturn=function()
      local step=nativePortalReturnStep(blocks.name(0,0,0))
      if step=='continueHome' then return true end
      if step=='returnPositionUnknown' then return false,'the Overworld return position is not observable yet' end
      local at={x=me.x,y=me.y,z=me.z}
      local actual,issue=observedPortal(at)
      if not actual then return false,issue or 'I could not see a complete frame at the portal I returned through' end
      local latest,problem=saveTripFrame(r,'returnArrival',actual,at)
      if not latest then return false,problem end
      r,t=latest,latest.trip
      return portalStanding(t.returnArrival)
    end,
    reachDeparture=function()
      local work=nativePortalDepartureWalk(r)
      if not work.target then return false,work.issue end
      local home=work.target
      walkedHome=goTo(home.x,home.z,work.distance,work.ticks,nil,home.y)
      return true
    end,
    confirmDeparture=function()
      if walkedHome then dim,why=tripDimension() end
      return updateTrip(nativeConfirmPortalDeparture,dim,me,walkedHome)
    end,
    advance=advance,
  }
  local cursor
  while true do
    local step=nativeNextPortalVisitStep(t,dim,cursor,why)
    cursor=step.cursor
    if step.issue then return false,step.issue end
    if step.readDimension then
      dim,why=tripDimension()
    elseif step.action then
      local ok,issue,notice=actions[step.action]()
      if not ok then return false,issue,notice end
    else
      return step.complete
    end
  end
end
