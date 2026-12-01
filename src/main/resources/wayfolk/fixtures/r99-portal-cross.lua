-- Explicit portal contact follows a real Minecraft path. Ordinary navigation
-- keeps treating portal membranes as unsuitable destinations; only this short
-- observed frame crossing uses normal move/jump inputs through those cells.
portal={}
function portal.enter(f,dimension,deadline)
  if type(f)~='table' or (f.axis~='x' and f.axis~='z') or
      math.type(f.x)~='integer' or math.type(f.y)~='integer' or math.type(f.z)~='integer' or
      type(dimension)~='string' or type(deadline)~='number' or tick>=deadline then
    return false,'need an observed portal frame and remaining approach time'
  end
  local function at(u,v) return f.x+(f.axis=='x' and u or 0),f.y+v,f.z+(f.axis=='z' and u or 0) end
  local function within(x,y,z)
    local u=f.axis=='x' and x-f.x or z-f.z
    return (f.axis=='x' and z==f.z or f.axis=='z' and x==f.x) and u>=0 and u<=1 and y>=f.y and y<=f.y+2
  end
  local view,why=inspectSurvival()
  if not view or view.dimension~=dimension then return false,why or 'the portal approach dimension changed' end
  if tick>=deadline then return false,'the portal approach time expired' end
  if distanceTo(f.x+.5,f.z+.5)>6 or math.abs(me.y-f.y)>3 then return false,'need a nearby supported portal approach first' end
  local site=Site.new()
  if not site:scan(f.x-3,f.y-2,f.z-3,f.x+(f.axis=='x' and 4 or 3),f.y+4,f.z+(f.axis=='z' and 4 or 3)) then
    return false,'the portal frame observation is unavailable'
  end
  for u=0,1 do
    for v=0,2 do local x,y,z=at(u,v);if site:get(x,y,z)~='nether_portal' then return false,'the observed portal is no longer lit' end end
    for _,v in ipairs({-1,3}) do local x,y,z=at(u,v);if site:get(x,y,z)~='obsidian' then return false,'the observed portal frame changed' end end
  end
  for _,u in ipairs({-1,2}) do for v=0,2 do
    local x,y,z=at(u,v);if site:get(x,y,z)~='obsidian' then return false,'the observed portal side changed' end
  end end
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
