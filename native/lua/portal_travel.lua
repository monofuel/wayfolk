-- Explicit portal contact follows a real Minecraft path. Ordinary navigation
-- keeps treating portal membranes as unsuitable destinations; only this short
-- observed frame crossing uses normal move/jump inputs through those cells.

function goalSkills.enterPortal(f,dimension,deadline)
  if type(f)~='table' or (f.axis~='x' and f.axis~='z') or
      math.type(f.x)~='integer' or math.type(f.y)~='integer' or math.type(f.z)~='integer' or
      type(dimension)~='string' or type(deadline)~='number' or tick>=deadline then
    return false,'need an observed portal frame and remaining approach time'
  end
  local function within(x,y,z) return nativeInsidePortal(f,x,y,z) end
  local view,why=inspectSurvival()
  if not view or view.dimension~=dimension then return false,why or 'the portal approach dimension changed' end
  if tick>=deadline then return false,'the portal approach time expired' end
  if distanceTo(f.x+.5,f.z+.5)>6 or math.abs(me.y-f.y)>3 then return false,'need a nearby supported portal approach first' end
  local site=Site.new()
  if not site:scan(f.x-3,f.y-2,f.z-3,f.x+(f.axis=='x' and 4 or 3),f.y+4,f.z+(f.axis=='z' and 4 or 3)) then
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
  for _,n in ipairs(path.nodes or {}) do
    if tick>=deadline then return false,'the portal approach time expired' end
    local nx,ny,nz=math.floor(n.x),math.floor(n.y+.01),math.floor(n.z)
    if not site:get(nx,ny-1,nz) then return false,'the portal path leaves the observed approach' end
    if site:get(nx,ny,nz)=='nether_portal' or site:get(nx,ny+1,nz)=='nether_portal' then
      if not within(nx,ny,nz) or not within(nx,ny+1,nz) then return false,'the path touches another portal or its upper edge' end
      local untilTick=math.min(deadline,tick+180)
      local lastRead=tick-5
      while distanceTo(n.x,n.z)>.2 or not me.onGround or math.abs(me.y-n.y)>.2 do
        if tick>=untilTick then return false,'the observed portal step did not finish in time' end
        local bx,by,bz=me.x,me.y,me.z
        jobs.checkpoint({phase='walking through the observed Nether portal'})
        if tick>=untilTick then return false,'the portal approach time expired' end
        if (me.x-bx)^2+(me.z-bz)^2>.2^2 or math.abs(me.y-by)>.2 then return false,'the portal path changed after a checkpoint' end
        if blocks.name(0,0,0)=='nether_portal' and within(math.floor(me.x),math.floor(me.y),math.floor(me.z)) then contact=true end
        if tick-lastRead>=5 then
          view,why=inspectSurvival();lastRead=tick
          if not view then return false,why end
          if view.dimension~=dimension then return contact,'dimension changed during portal contact' end
        end
        if tick>=untilTick then return false,'the portal approach time expired' end
        local dx,dy,dz=nx-math.floor(me.x),ny-math.floor(me.y),nz-math.floor(me.z)
        if blocks.name(dx,dy-1,dz)~='obsidian' or blocks.name(dx,dy,dz)~='nether_portal' or blocks.name(dx,dy+1,dz)~='nether_portal' then
          return false,'the portal step no longer has its observed frame and support'
        end
        lookAt(n.x,me.y+EYE_HEIGHT,n.z);move(math.min(1,distanceTo(n.x,n.z)*2),0)
        if n.y>me.y+.2 and me.onGround then jump() end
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
local function tripExit(f)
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
  if dim==to then return true,nil,dim end
  if dim~=from then return false,why or 'the trip dimension is not the expected portal side' end
  local ok;ok,why=goalSkills.enterPortal(f,from,tick+600)
  if not ok then return false,why end
  for _=1,120 do
    dim,why=tripDimension()
    if dim==to then return true,nil,dim end
    if dim~=from then return false,why or 'the portal led to an unexpected dimension' end
    jobs.checkpoint({phase='waiting for the actual portal dimension transition'})
    coroutine.yield()
  end
  return false,'no natural portal dimension transition was observed'
end
function goalSkills.portalTripPending()
  for _,r in ipairs(memory.get('requests') or {}) do
    if r.trip and not r.trip.returned and (r.trip.entered or r.trip.stage~='prepare') then return true end
  end
  return false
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
  if t.stage=='prepare' then
    local prepared=nativePortalTripAdvance(t.stage,dim)
    if prepared.issue~='' then return false,prepared.issue end
    -- Reuse a completed shared portal from this bot's actual records without
    -- taking its material receipt or editing/rebuilding somebody's frame.
    for _,old in ipairs(memory.get('requests') or {}) do
      if old.id~=r.id and old.kind=='portal' and old.status=='done' and old.portal and old.portal.lit and
          distanceTo(old.portal.x,old.portal.z)<=48 and math.abs(me.y-old.portal.y)<=12 then
        local work=nativePortalConstruction(old.portal)
        local at=work.approach
        if goTo(at.x,at.z,.15,600,nil,at.y) and portal.verify(old) then
          t.entry=work.opening;break
        end
      end
    end
    if not t.entry then
      local ok,notice;ok,why,notice=portal.run(r)
      if not ok then return false,why,notice end
      for _,latest in ipairs(memory.get('requests') or {}) do if latest.id==r.id then r=latest;break end end
      t=r.trip
      t.entry=nativePortalConstruction(r.portal).opening
      local registry=settlement.get();registry.buildings[r.buildingId].state='complete';memory.set('settlement',registry)
    end
    savePhase(r,prepared)
  end
  if t.stage=='outbound' then
    if dim=='minecraft:overworld' then
      local f=t.entry
      if not goTo(f.x+.5,f.z-1.5,.15,600,nil,f.y-1) then return false,'the recorded portal approach is not reachable' end
    end
    local ok;ok,why,dim=tripCross(t.entry,'minecraft:overworld','minecraft:the_nether')
    if not ok then return false,why end
    ok,why=advanceTrip(r,dim)
    if not ok then return false,why end
  end
  if t.stage=='arrival' or t.stage=='cooldown' then
    dim,why=tripDimension()
    if dim~='minecraft:the_nether' then return false,why or 'the observed Nether arrival dimension changed' end
    if not t.arrival then
      t.arrival,why=tripFrame()
      if not t.arrival then return false,why end
      portal.save(r)
    end
    local ok;ok,why=tripExit(t.arrival)
    if not ok then return false,why end
    if t.stage=='arrival' then
      ok,why=advanceTrip(r,dim)
      if not ok then return false,why end
    end
    -- Remaining actual outside ticks are durable; wall-clock jumps/reloads
    -- cannot prematurely declare vanilla cooldown complete. A partial five
    -- tick interval can only be repeated conservatively after interruption.
    while t.remaining~=0 do
      jobs.checkpoint({phase='outside the portal before the requested return',remaining=t.remaining})
      dim,why=tripDimension()
      local slice=nativePortalOutsideWait(dim,blocks.name(0,0,0)~='nether_portal',t.remaining)
      if slice.issue~='' then return false,why or slice.issue end
      waitTicks(slice.ticks)
      t.remaining=slice.remaining;portal.save(r)
    end
    ok,why=advanceTrip(r,dim)
    if not ok then return false,why end
  end
  if t.stage=='return' then
    local ok;ok,why,dim=tripCross(t.arrival,'minecraft:the_nether','minecraft:overworld')
    if not ok then return false,why end
    ok,why=advanceTrip(r,dim)
    if not ok then return false,why end
  end
  if t.stage=='home' then
    dim,why=tripDimension()
    if dim~='minecraft:overworld' then return false,why or 'the return dimension is not the Overworld' end
    local ok;ok,why=tripExit(t.entry)
    if not ok then return false,why end
    if not goTo(t.home.x,t.home.z,.3,1200,nil,t.home.y) or not nativePortalReached(me,t.home,.35,.3) then
      return false,'the final supported route back to the recorded departure is blocked'
    end
    ok,why=advanceTrip(r,dim)
    if not ok then return false,why end
  end
  return t.entered==true and t.returned==true
end
