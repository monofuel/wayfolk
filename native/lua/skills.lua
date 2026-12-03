-- Skills shared by every policy. Non-yielding skills set this tick's actions
-- and return; yielding skills (goTo, mineAt, chopTree, ...) must run inside a
-- task and return true/false when done.

EYE_HEIGHT = 1.62
REACH = 4.5
-- Distance ahead of a blocked half-step at which navigation re-aims at the
-- node's centre line.
local BLOCKED_STEP_LOOKAHEAD = 0.2

local navigationFarm = nil

local function navigationFeetY()
  local ground=blocks.name(0,0,0)
  if me.onGround and (ground == "dirt_path" or ground == "farmland" or
      ((ground=="chest" or ground=="trapped_chest" or ground=="ender_chest") and
        math.abs(me.y-math.floor(me.y)-0.875)<0.05) or
      (ground and ground:match("_slab$") and math.abs(me.y-math.floor(me.y)-0.5)<0.05)) then
    return math.floor(me.y) + 1
  end
  return math.floor(me.y + 0.01)
end

local function navigationBlock(dx, dy, dz)
  return blocks.name(dx, dy + navigationFeetY() - math.floor(me.y), dz)
end

local function walkingAllowed(x, z)
  return not navigationFarm or x < navigationFarm.x0 or x > navigationFarm.x1 or
    z < navigationFarm.z0 or z > navigationFarm.z1
end

-- True when the next block in the facing direction has no ground within two
-- blocks below, so walking on would mean a drop we can't see the bottom of.
function dropAhead(x, z)
  local yaw = x and math.atan(-(x - me.x), z - me.z) or math.rad(me.yaw)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  local offset = navigationFeetY() - math.floor(me.y)
  return not blocks.solid(dx, offset - 1, dz) and not blocks.solid(dx, offset - 2, dz)
end

-- One tick of walking toward (x, z). Returns true once within stopDist.
function walkTo(x, z, stopDist)
  local dist = distanceTo(x, z)
  if dist <= (stopDist or 1) then return true end
  lookAt(x, me.y + EYE_HEIGHT, z)
  if math.floor(x) == math.floor(me.x) and math.floor(z) == math.floor(me.z) then
    move(math.min(1, dist * 2), 0)
    return false
  end
  if dropAhead(x, z) then return false end
  local yaw = math.atan(-(x - me.x), z - me.z)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  if not walkingAllowed(math.floor(me.x) + dx, math.floor(me.z) + dz) then return false end
  local canStepUp = standable(dx, 1, dz) and passableName(navigationBlock(0, 2, 0))
  if not standable(dx, 0, dz) and not standable(dx, -1, dz) and not canStepUp then
    return false
  end
  move(1, 0)
  sprint(dist > 4 and me.onGround)
  local supportedSnow = navigationBlock(dx,0,dz) == "snow" and standable(dx,0,dz) and
    passableName(navigationBlock(dx,2,dz)) and passableName(navigationBlock(0,2,0))
  if me.blocked and me.onGround and (canStepUp or supportedSnow) then jump() end
  return false
end

-- The first clearable block (feet or head height) one step ahead in the
-- facing direction, as world coordinates, or nil.
function clearableAhead()
  local yaw = math.rad(me.yaw)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  for dy = 0, 1 do
    local block=navigationBlock(dx,dy,dz)
    if block~="snow" and clearable(block) then
      return math.floor(me.x) + dx, navigationFeetY() + dy, math.floor(me.z) + dz
    end
  end
  return nil
end

local doorAt = -math.huge
function openDoorAhead(deadline)
  deadline=deadline or math.huge
  if tick>=deadline or tick-doorAt<20 then return false end
  local yaw = math.rad(me.yaw)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  for _,d in ipairs({{dx,dz},{0,0}}) do
    local n=navigationBlock(d[1],0,d[2])
    if n and n:match("_door$") then
      local x,y,z=math.floor(me.x)+d[1],navigationFeetY(),math.floor(me.z)+d[2]
      local seen=inspectBlock(x,y,z)
      if tick>=deadline or not seen or seen.open~=false then return false end
      for _,offset in ipairs({{0.5,0.5},{0.9,0.5},{0.1,0.5},{0.5,0.9},{0.5,0.1}}) do
        lookAt(x+offset[1],y+0.5,z+offset[2])
        coroutine.yield()
        if tick>=deadline then return false end
        local l=me.look
        if l and l.x==x and l.z==z and math.abs(l.y-y)<=1 and l.block:match("_door$") then
          doorAt=tick
          local opened=interactBlock("openDoor",l.x,l.y,l.z)
          return opened and opened.open==true or false
        end
      end
    end
  end
  return false
end

-- Local path planning over the 9x5x9 block view around the feet.

local PLANTS = {"grass", "fern", "flower", "tulip", "orchid", "allium",
  "bluet", "daisy", "poppy", "dandelion", "sapling", "vine", "bush",
  "wheat", "carrots", "potatoes", "beetroots", "_stem"}

-- Can a body move through a block with this name? Air, thin snow, small plants.
function passableName(n)
  if n == nil then return false end
  if n == "air" or n == "snow" or n == "torch" or n == "wall_torch" or n=="sugar_cane" or
      n:match("_sign$") or n:find("_door", 1, true) then return true end
  if n:find("leaves", 1, true) or n == "grass_block" then return false end
  for _, p in ipairs(PLANTS) do
    if n:find(p, 1, true) then return true end
  end
  return false
end

function passable(dx, dy, dz)
  return passableName(blocks.name(dx, dy, dz))
end

-- Can a folk stand with its feet in this cell?
function standable(dx, dy, dz)
  if not walkingAllowed(math.floor(me.x) + dx, math.floor(me.z) + dz) then return false end
  local support = navigationBlock(dx, dy - 1, dz)
  return dy >= -1 and dy <= 1 and support ~= nil and support ~= "water" and support ~= "lava" and
    not support:match("_fence$") and not support:match("_wall$") and not support:match("_fence_gate$") and
    not passableName(support) and passableName(navigationBlock(dx, dy, dz)) and passableName(navigationBlock(dx, dy + 1, dz))
end

local DIRS = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}}

-- Breadth-first search from the feet over standable cells, stepping up one
-- block (with room to jump) or down one. Returns the first step toward the
-- reachable cell closest to world (tx, tz) as relative {dx, dy, dz}, or nil
-- if no reachable cell is closer than where we stand.
function planStep(tx, tz)
  local fx, fz = math.floor(me.x), math.floor(me.z)
  local function key(c) return c[1] .. "," .. c[2] .. "," .. c[3] end
  local function goalDist(c)
    local dx, dz = fx + c[1] + 0.5 - tx, fz + c[3] + 0.5 - tz
    return math.sqrt(dx * dx + dz * dz)
  end
  local start = {0, 0, 0}
  local prev = {[key(start)] = false}
  local queue, head = {start}, 1
  local best, bestDist = start, goalDist(start)
  while head <= #queue do
    local c = queue[head]
    head = head + 1
    for _, d in ipairs(DIRS) do
      local nx, nz = c[1] + d[1], c[3] + d[2]
      if nx >= -4 and nx <= 4 and nz >= -4 and nz <= 4 then
        for _, dy in ipairs({0, 1, -1}) do
          local ny = c[2] + dy
          local n = {nx, ny, nz}
          local k = key(n)
          if prev[k] == nil and standable(nx, ny, nz) and
              (dy <= 0 or passableName(navigationBlock(c[1], c[2] + 2, c[3]))) then
            prev[k] = c
            queue[#queue + 1] = n
            local gd = goalDist(n)
            if gd < bestDist - 0.01 then best, bestDist = n, gd end
            break
          end
        end
      end
    end
  end
  if best == start then return nil end
  local step = best
  while prev[key(step)] ~= start do step = prev[key(step)] end
  return step
end

-- One tick of following a planned step. False if no route gets closer.
function stepAlong(tx, tz, waypoint)
  if waypoint and distanceTo(waypoint.x, waypoint.z) <= 0.2 and me.onGround then
    waypoint = nil
  end
  if not waypoint then
    local step = planStep(tx, tz)
    if not step then return false end
    waypoint = {x = math.floor(me.x) + step[1] + 0.5,
      y = navigationFeetY() + step[2], z = math.floor(me.z) + step[3] + 0.5}
  end
  lookAt(waypoint.x, me.y + EYE_HEIGHT, waypoint.z)
  move(1, 0)
  sprint(distanceTo(tx,tz)>4 and me.onGround)
  if waypoint.y > navigationFeetY() and me.onGround then jump() end
  return true, waypoint
end

-- Yielding: walk to (x, z) until within dist. Walks straight while that
-- makes progress; when stuck, breaks leaves/snow in the way and follows a
-- planned route (stairs, around obstacles). False on timeout.
function surveyRouteTo(x, z, dist, deadline)
  if distanceTo(x, z) <= (dist or 1) then return true end
  if not planRoute then return false end
  local span = math.max(math.abs(x - me.x), math.abs(z - me.z))
  if span > 24 then
    local wx, wz = me.x + (x - me.x) * 20 / span, me.z + (z - me.z) * 20 / span
    if not surveyRouteTo(wx, wz, 1, deadline) then return false end
    return goTo(x, z, dist, math.max(1, deadline - tick))
  end
  local x0 = math.floor((me.x + x) / 2) - 16
  local z0 = math.floor((me.z + z) / 2) - 16
  -- Include the supporting floor beneath a safe three-block descent.
  local y0 = math.floor(me.y) - 4
  local terrain = {}
  status("finding a route around the terrain")
  for bx = x0, x0 + 16, 16 do
    for bz = z0, z0 + 16, 16 do
      if tick >= deadline then return false end
      local result = regionBlocks(bx, y0, bz, bx + 15, y0 + 15, bz + 15)
      if not result then return false end
      for _, b in ipairs(result) do terrain[#terrain + 1] = b end
      coroutine.yield()
    end
  end
  if navigationFarm then
    local masked = {}
    for _, block in ipairs(terrain) do masked[block.x .. "," .. block.y .. "," .. block.z] = block end
    for bx = math.max(x0, navigationFarm.x0), math.min(x0 + 31, navigationFarm.x1) do
      for bz = math.max(z0, navigationFarm.z0), math.min(z0 + 31, navigationFarm.z1) do
        for by = y0, y0 + 15 do masked[bx .. "," .. by .. "," .. bz] = {x = bx, y = by, z = bz, block = "bedrock"} end
      end
    end
    terrain = {}
    for _, block in pairs(masked) do terrain[#terrain + 1] = block end
  end
  local route = planRoute({{x0, y0, z0}, {x0 + 31, y0 + 15, z0 + 31}}, terrain,
    {math.floor(me.x), navigationFeetY(), math.floor(me.z)}, x, z,
    math.max(0.15, (dist or 1) - math.sqrt(0.5)), countItem("^dirt$"))
  if not route then
    log("navigation: no supported route in the surveyed terrain")
    return false
  end
  log(string.format("navigation: %d supported steps, %d climbing blocks", #route.steps, route.climb))
  for _ = 1, route.climb do
    if tick >= deadline then return false end
    local fx, fy, fz = math.floor(me.x), math.floor(me.y + 0.01), math.floor(me.z)
    for dy = 1, 2 do
      local name = blocks.name(0, dy, 0)
      if name and clearable(name) and name ~= "snow" then
        if not mineAt(fx, fy + dy, fz, 100) then return false end
      end
    end
    if not toHotbar("^dirt$") or not pillarStep() then return false end
  end
  local started,legs=tick,0
  local i=1
  while i<=#route.steps do
    local step=route.steps[i]
    if tick >= deadline then return false end
    for _, b in ipairs(step.clear) do
      local name = blocks.name(b[1] - math.floor(me.x), b[2] - math.floor(me.y), b[3] - math.floor(me.z))
      if name ~= "air" and not mineAt(b[1], b[2], b[3], 100) then return false end
    end
    local last=i
    if #step.clear==0 and i<#route.steps then
      local next=route.steps[i+1]
      local dx,dz=next.x-step.x,next.z-step.z
      if next.y==step.y and math.abs(dx)+math.abs(dz)==1 then
        while last<#route.steps do
          local a,b=route.steps[last],route.steps[last+1]
          if b.y~=step.y or b.x-a.x~=dx or b.z-a.z~=dz or #b.clear>0 then break end
          last=last+1
        end
      end
    end
    local target=route.steps[last]
    if not goTo(target.x+0.5,target.z+0.5,0.2,
        math.min(160*math.max(1,last-i+1),deadline-tick),target.y) then return false end
    legs=legs+1
    i=last+1
  end
  local metrics=memory.get("navigation_metrics") or {surveys=0,rawSteps=0,legs=0,elapsedTicks=0}
  metrics.surveys=metrics.surveys+1
  metrics.rawSteps=metrics.rawSteps+#route.steps
  metrics.legs=metrics.legs+legs
  metrics.elapsedTicks=metrics.elapsedTicks+tick-started
  metrics.lastRawSteps,metrics.lastLegs,metrics.lastTicks=#route.steps,legs,tick-started
  memory.set("navigation_metrics",metrics)
  log("navigation: walked "..#route.steps.." supported steps in "..legs.." legs, "..(tick-started).." ticks")
  return goTo(x, z, dist, math.max(1, deadline - tick), route.steps[#route.steps].y)
end

function goTo(x, z, dist, timeout, groundY, targetY, waterStep, gateCell)
  local record = memory.get("__job")
  navigationFarm = record and record.plan and (record.plan.road or record.plan.quarry or record.plan.sugarCane or record.plan.pasture) and memory.get("farm") or nil
  if not groundY and query.path then
    local deadline=tick+(timeout or 600)
    while math.abs(x-me.x)>40 or math.abs(z-me.z)>40 do
      local before=distanceTo(x,z)
      local dx,dz=(x-me.x)/before,(z-me.z)/before
      local originX,originZ=me.x,me.z
      local progressed=false
      for _,length in ipairs({32,24,16}) do
        for _,side in ipairs({0,8,-8}) do
          if tick>=deadline then return false end
          local legX,legZ=originX+dx*length-dz*side,originZ+dz*length+dx*side
          local path=minecraftPath(legX,legZ,1.5,navigationFarm)
          if path and path.reached then
            goTo(legX,legZ,1.5,math.max(1,deadline-tick))
            if distanceTo(x,z)<before-1 then progressed=true; break end
          else
            local metrics=memory.get("minecraft_navigation_metrics") or {paths=0,nodes=0,legs=0,ticks=0}
            metrics.intermediateRejected=(metrics.intermediateRejected or 0)+1
            memory.set("minecraft_navigation_metrics",metrics)
          end
        end
        if progressed then break end
      end
      if not progressed then
        memory.set("navigation_blocker",{x=x,z=z,reason="no reachable intermediate Minecraft path toward the destination",at=tick})
        return false
      end
    end
    timeout=math.max(1,deadline-tick)
  end
  -- Ordinary travel asks the engine for its actual collision-aware path. Nodes
  -- still use survival player movement; no position changes or synthetic speed.
  if not groundY and query.path then
    local deadline=tick+(timeout or 600)
    for attempt=1,3 do
      if distanceTo(x,z)<=(dist or 1) and (not targetY or math.abs(me.y-targetY)<=1.2) then memory.set("navigation_blocker",nil); return true end
      if tick>=deadline then return false end
      jobs.checkpoint({phase="Minecraft pathfinding",target={x=x,z=z}})
      if tick>=deadline then return false end
      local path,reason=minecraftPath(x,z,math.max(0.2,math.min(5,dist or 1)),navigationFarm,targetY)
      if not path then
        status(reason or "Minecraft path unavailable")
        log("navigation: Minecraft query failed: "..tostring(reason).." target="..x..","..z.." feet="..me.x..","..me.y..","..me.z)
        return false
      end
      if not path.reached then
        status(path.error or "no supported Minecraft path to the destination")
        log("navigation: Minecraft pathfinder reports destination unreachable")
        memory.set("navigation_blocker",{x=x,z=z,reason=path.error,at=tick})
        return false
      end
      local progressed=false
      local nodes=path.nodes or {}
      local fromX,fromZ=me.x,me.z
      local started,legs,index,replan=tick,0,1,false
      while index<=#nodes do
        local last=index
        if index<#nodes and not nodes[index].gateY and not (nodes[index-1] or {}).gateY and math.abs(me.y-nodes[index].y)<=0.2 then
          local a,b=nodes[index],nodes[index+1]
          local dx,dz=b.x-a.x,b.z-a.z
          local aligned=dx==0 and math.abs(me.x-a.x)<=0.2 or dz==0 and math.abs(me.z-a.z)<=0.2
          if aligned and not b.gateY and a.y==b.y and a.water==b.water and math.abs(dx)+math.abs(dz)==1 then
            while last<#nodes do
              local p,q=nodes[last],nodes[last+1]
              if q.gateY or q.y~=a.y or q.water~=a.water or q.x-p.x~=dx or q.z-p.z~=dz then break end
              last=last+1
            end
          end
        end
        local node=nodes[last]
        if tick>=deadline then return false end
        if distanceTo(node.x,node.z)>0.18 or math.abs(me.y-node.y)>0.2 then
          status("walking a Minecraft path")
          local gate=node.gateY and node or ((nodes[index-1] or {}).gateY and nodes[index-1])
          local reached,why=goTo(node.x,node.z,0.2,math.min(180,deadline-tick),node.y,nil,node.water,gate)
          if not reached then
            if why=="replan after checkpoint movement" then
              replan=true
              log("navigation: replan after checkpoint movement")
              break
            end
            log("navigation: blocked Minecraft node "..node.x..","..node.y..","..node.z.." feet="..me.x..","..me.y..","..me.z.." target="..x..","..z)
            break
          end
          progressed=true
          legs=legs+1
        end
        index=last+1
      end
      local metrics=memory.get("minecraft_navigation_metrics") or {paths=0,nodes=0,legs=0,ticks=0}
      metrics.paths=metrics.paths+1; metrics.nodes=metrics.nodes+#nodes; metrics.legs=metrics.legs+legs; metrics.ticks=metrics.ticks+tick-started
      metrics.lastNodes=#nodes; metrics.lastLegs=legs; metrics.lastTicks=tick-started
      memory.set("minecraft_navigation_metrics",metrics)
      log("navigation: Minecraft path "..#nodes.." nodes, "..legs.." legs, "..(tick-started).." ticks")
      local last=path.nodes and path.nodes[#path.nodes]
      if not replan and last and distanceTo(x,z)<=(dist or 1)+1 then
        local arrived,why=goTo(x,z,dist,math.max(1,deadline-tick),last.y,nil,last.water)
        if arrived then memory.set("navigation_blocker",nil); return true end
        if why~="replan after checkpoint movement" then return false,why end
        replan=true
        log("navigation: replan endpoint after checkpoint movement")
      end
      log("navigation: Minecraft endpoint "..tostring(last and last.x)..","..tostring(last and last.y)..","..tostring(last and last.z).." feet="..me.x..","..me.y..","..me.z.." target="..x..","..z)
      -- A long merged leg can move before a new obstacle blocks its end.
      if not progressed and not replan and (not me.onGround or distanceTo(fromX,fromZ)<=1) then return false end
    end
    return distanceTo(x,z)<=(dist or 1) and (not targetY or math.abs(me.y-targetY)<=1.2)
  end
  local t = tick + (timeout or 600)
  local function recover()
    if not groundY and tick < t then return surveyRouteTo(x, z, dist, t) end
    return false
  end
  local bestDist, lastProgress = distanceTo(x, z), tick
  local planning = 0
  local waypoint = nil
  local function grounded()
    if not groundY then return true end
    if waterStep and blocks.name(0,0,0)=="water" and me.y>=groundY-0.2 and me.y<=groundY+1.2 then return true end
    if not me.onGround then return false end
    if math.abs(me.y-groundY) <= 0.2 then return true end
    local ground = blocks.name(0,0,0)
    if ground and ground:match("_slab$") and groundY == navigationFeetY() and
        math.abs(me.y-math.floor(me.y)-0.5)<0.05 then return true end
    local offset = math.floor(groundY)-math.floor(me.y)
    local support = blocks.name(0,offset-1,0)
    return me.y >= groundY and me.y < groundY+1 and blocks.name(0,offset,0) == "snow" and
      support and support ~= "water" and support ~= "lava" and not passableName(support)
  end
  while distanceTo(x, z) > (dist or 1) or not grounded() do
    if me.onGround then
      local beforeX,beforeY,beforeZ=me.x,me.y,me.z
      jobs.checkpoint({phase = "moving", target = {x = x, z = z}})
      if groundY and ((me.x-beforeX)^2+(me.z-beforeZ)^2>1 or math.abs(me.y-beforeY)>0.5) then
        -- A recovery/defense checkpoint may have walked away from this node's
        -- corridor. Let the enclosing Minecraft path restart at the real feet.
        return false,"replan after checkpoint movement"
      end
    end
    if tick >= t then return false end
    local d = distanceTo(x, z)
    if d < bestDist - 0.3 then
      bestDist, lastProgress = d, tick
    end
    local collided = me.blocked
    if me.blocked and not clearPathObstruction(t) then return false end
    if tick - lastProgress > 10 then planning = 40 end
    if tick - lastProgress > 60 then return recover() end
    local floorBlock=blocks.name(0,0,0)
    if groundY and gateCell and me.onGround and math.abs(me.y-groundY)<=0.2 then
      -- Only cross the open gate observed on this exact vanilla path leg.
      -- Keep its entry/exit nodes separate and recheck state after checkpoints.
      local gx,gz=math.floor(gateCell.x),math.floor(gateCell.z)
      if math.abs(me.x-gateCell.x)>1.3 or math.abs(me.z-gateCell.z)>1.3 or
          math.abs(x-gateCell.x)>1.01 or math.abs(z-gateCell.z)>1.01 then return false end
      local gate=inspectBlock(gx,gateCell.gateY,gz)
      local tx,tz,ty=math.floor(x),math.floor(z),math.floor(groundY)
      local support,body,head=inspectBlock(tx,ty-1,tz),inspectBlock(tx,ty,tz),inspectBlock(tx,ty+1,tz)
      if tick>=t then return false end
      if not gate or not gate.block:match("_fence_gate$") or gate.open~=true or
          not support or passableName(support.block) or support.block=="water" or support.block=="lava" or
          support.block:match("_fence$") or support.block:match("_wall$") or support.block:match("_fence_gate$") or
          not body or (not passableName(body.block) and not (tx==gx and tz==gz and ty==gateCell.gateY)) or
          not head or not passableName(head.block) then return false end
      lookAt(x,me.y+EYE_HEIGHT,z)
      move(math.min(1,d*2),0)
    elseif groundY and (waterStep or floorBlock=="water") then
      -- Only a vanilla-verified shallow-water node can enter water. Leave it
      -- through normal movement/jump inputs; never change the irrigation.
      lookAt(x,me.y+EYE_HEIGHT,z)
      move(math.min(1,d*2),0)
      if groundY>me.y+0.2 then jump() end
    elseif groundY and me.onGround and (floorBlock == "dirt_path" or floorBlock == "farmland" or
        (floorBlock and floorBlock:match("_slab$"))) and groundY > me.y + 0.2 and
        groundY - me.y <= 1.2 and d <= 1.5 then
      local wasBlocked=me.blocked
      local tx, tz = math.floor(x), math.floor(z)
      local cellY=math.ceil(groundY)
      local support, body, head = inspectBlock(tx, cellY - 1, tz), inspectBlock(tx, cellY, tz), inspectBlock(tx, cellY + 1, tz)
      if tick>=t or not support or not body or not head or support.block == "water" or support.block == "lava" or
          passableName(support.block) or not passableName(body.block) or not passableName(head.block) then return false end
      -- Pressing against a narrow opening (an open door panel leaves about
      -- 0.01 block of side clearance) cancels forward motion, and the distant
      -- node centre then corrects sideways error only slowly. After a collision,
      -- aim at the node's centre line just ahead so one input re-centres the body.
      local aimX, aimZ = x, z
      if collided then
        local ox, oz = x - me.x, z - me.z
        if math.abs(ox) >= math.abs(oz) then
          aimX = me.x + (ox > 0 and 1 or -1) * math.min(math.abs(ox), BLOCKED_STEP_LOOKAHEAD)
        else
          aimZ = me.z + (oz > 0 and 1 or -1) * math.min(math.abs(oz), BLOCKED_STEP_LOOKAHEAD)
        end
      end
      lookAt(aimX, me.y + EYE_HEIGHT, aimZ)
      move(1, 0)
      if groundY-me.y>0.6 or (body.block=="snow" and (wasBlocked or me.blocked)) then
        local currentTop=inspectBlock(math.floor(me.x),math.ceil(me.y)+2,math.floor(me.z))
        local targetTop=body.block=="snow" and inspectBlock(tx,cellY+2,tz) or head
        if tick>=t or not currentTop or not targetTop or not passableName(currentTop.block) or not passableName(targetTop.block) then return false end
        jump()
      end
    elseif groundY and me.y > groundY + 0.2 and me.y <= groundY + 3 then
      lookAt(x, me.y + EYE_HEIGHT, z)
      move(math.min(1, d * 2), 0)
    elseif planning > 0 and not (math.floor(x) == math.floor(me.x) and math.floor(z) == math.floor(me.z)) then
      planning = planning - 1
      local moved
      moved, waypoint = stepAlong(x, z, waypoint)
      if not moved then return recover() end
    elseif walkTo(x, z, dist) and not groundY then
      break
    end
    coroutine.yield()
  end
  return true
end

-- Yielding: break the block at (x, y, z). Leaves in the line of sight are
-- broken first. True once the block is gone; false if it can't be targeted
-- (out of reach or hidden behind something else) or takes too long.
function mineAt(x, y, z, timeout, block, aimY, ray)
  if aimY and (type(aimY)~='number' or aimY<=y or aimY>=y+1) then return false end
  local t = tick + (timeout or 600)
  local aimed, off = false, 0
  local original = block or blocks.name(x - math.floor(me.x), y - math.floor(me.y), z - math.floor(me.z))
  while tick < t do
    local present = blocks.name(x - math.floor(me.x), y - math.floor(me.y), z - math.floor(me.z))
    if present == "air" or (block and present and present ~= block) then return not ray or aimed end
    if not original then original = present end
    local name = block or present
    local height = aimY and aimY-y or name == "snow" and 0.0625 or 0.5
    if ray then lookAt(ray.x, ray.y, ray.z) else lookAt(x + 0.5, y + height, z + 0.5) end
    if lookingAt(x, y, z) then
      aimed, off = true, 0
      mine()
    elseif aimed then
      -- It was in sight and now something else is: it's broken.
      off = off + 1
      if off >= 3 then
        local found = regionBlocks(x, y, z, x, y, z)
        return found ~= nil and (not found[1] or found[1].block ~= original)
      end
    elseif not ray and me.look and clearable(me.look.block) then
      off = 0
      mine()
    else
      off = off + 1
      if off >= 20 then
        log(string.format("mineAt %d %d %d: can't target it (looking at %s)", x, y, z,
          me.look and (me.look.block .. " " .. me.look.x .. " " .. me.look.y .. " " .. me.look.z) or "nothing"))
        return false
      end
    end
    coroutine.yield()
  end
  return false
end

-- Yielding: walk over nearby dropped items until none are left in radius.
-- With a source {x, z}, the radius is measured from that broken block rather
-- than from where the folk stood: a block's drop can be pushed out of a
-- neighbouring collision box several blocks away from the working position.
function collectDrops(radius, timeout, wanted, source)
  local t = tick + (timeout or 200)
  local limit = radius or 6
  waitTicks(10)
  while tick < t do
    local best, bestDist = nil, math.huge
    for _, d in ipairs(drops) do
      local dist = distanceTo(d.x, d.z)
      local within = source and math.sqrt((d.x - source.x) ^ 2 + (d.z - source.z) ^ 2) or dist
      if within <= limit and dist <= bestDist and (not wanted or wanted[d.item]) then best, bestDist = d, dist end
    end
    if not best then return true end
    local dx, dy, dz = math.floor(best.x) - math.floor(me.x), math.floor(best.y) - math.floor(me.y), math.floor(best.z) - math.floor(me.z)
    if best.y > me.y + 1.5 and best.y < me.y + 3.5 then
      -- A dropped post component can settle on a nearby ledge above a
      -- recessed path. Horizontal arrival alone cannot collect it.
      if bestDist < 1.5 and me.onGround then
        jump()
        waitTicks(6)
      else
        -- The item may sit on an unclimbable block. Reach an adjacent
        -- supported cell through Minecraft's pathfinder, then jump into
        -- vanilla pickup reach instead of repeatedly targeting its solid cell.
        goTo(best.x,best.z,1.2,math.max(1,t-tick))
      end
    elseif best.y < me.y - 0.5 and standable(dx, dy, dz) then
      goTo(math.floor(best.x) + 0.5, math.floor(best.z) + 0.5, 0.15,
        math.max(1, t - tick), math.floor(best.y))
    else
      local reached=goTo(best.x,best.z,0.35,math.max(1,t-tick))
      -- A drop on protected crops may be collected from the neighbouring
      -- cell using vanilla pickup reach, without pathing into the field.
      local x,z=math.floor(best.x),math.floor(best.z)
      if not reached and navigationFarm and x>=navigationFarm.x0 and x<=navigationFarm.x1 and
          z>=navigationFarm.z0 and z<=navigationFarm.z1 and tick<t then
        goTo(best.x,best.z,1.2,math.max(1,t-tick))
        waitTicks(2)
      end
    end
    coroutine.yield()
  end
  return false
end

-- Yielding: climb one block by jumping and placing a block (matching
-- pattern, from the hotbar) underneath. Returns the placed block's position
-- (x, y, z) if we ended up one higher, nil otherwise.
function pillarStep(pattern, selected, custody)
  local slot=selected
  if not slot then if pattern then slot=hotbarSlot(pattern) else slot=pillarSlot() end end
  if not slot then log("pillar: nothing to place in the hotbar") return nil end
  if clearable(blocks.name(0, 2, 0)) then
    mineAt(math.floor(me.x), math.floor(me.y) + 2, math.floor(me.z), 100)
  end
  if blocks.solid(0, 2, 0) then log("pillar: blocked overhead") return nil end
  local x0, y0, z0 = math.floor(me.x), math.floor(me.y + 0.01), math.floor(me.z)
  -- Jump from the middle of the block so the body doesn't clip the
  -- neighbouring columns (leaves overhead there stop the jump).
  if not waitUntil(function()
    local dx, dz = x0 + 0.5 - me.x, z0 + 0.5 - me.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d < 0.05 and me.vx * me.vx + me.vz * me.vz < 0.0001 then return true end
    lookAt(x0 + 0.5, me.y + EYE_HEIGHT, z0 + 0.5)
    if d >= 0.05 then move(math.min(0.3, d), 0) end
    return false
  end, 40) then return nil end
  if not waitUntil(function()
    look(me.yaw, 90)
    selectSlot(slot)
    return me.onGround
  end, 20) then
    log("pillar: not on the ground")
    return nil
  end
  y0 = math.floor(me.y + 0.01)
  if blocks.solid(0, 2, 0) then return nil end
  if not waitUntil(function()
    look(me.yaw, 90)
    selectSlot(slot)
    -- Keep pressing jump until we're actually off the ground; a single
    -- press can land on a tick where the jump doesn't take.
    if me.onGround and me.y < y0 + 0.3 then jump() end
    return me.y >= y0 + 1.05
  end, 30) then
    log("pillar: jump didn't get high enough")
    return nil
  end
  local material = blocks.name(0, -1, 0)
  for _, stack in ipairs(inventory) do if stack.slot == slot then material = stack.item end end
  local intent={op="temporary",x=x0,y=y0,z=z0,block=material}
  if custody then
    if not custody(intent) then return nil end
  else jobs.intent(intent) end
  use()
  local ok = waitUntil(function()
    look(me.yaw, 90)
    return me.onGround and math.floor(me.y + 0.01) == y0 + 1
  end, 20)
  if not ok then
    jobs.intent(nil)
    log(string.format("pillar: block not placed (y %.2f from %d, look %s)",
      me.y, y0, tostring(me.look and me.look.block)))
    return nil
  end
  if blocks.name(0, -1, 0) ~= material then jobs.intent(nil); return nil end
  jobs.confirmTemporary(x0, y0, z0, material)
  jobs.checkpoint({phase = "pillar"})
  return x0, y0, z0, material
end

-- Yielding: come back down a pillar by mining the blocks we placed under our
-- feet. Only ever mines a block listed in `placed` ("x,y,z" keys); anything
-- else under us (natural ground, or we slipped off the pillar) stops it, so
-- this can't dig a hole.
function pillarDown(placed, removed)
  local top = nil
  for key in pairs(placed) do
    local x, y, z = key:match("(-?%d+),(-?%d+),(-?%d+)")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if distanceTo(x + 0.5, z + 0.5) < 1.5 and (not top or y > top.y) then
      top = {x = x, y = y, z = z}
    end
  end
  if top and distanceTo(top.x+0.5,top.z+0.5)>=0.15 and
      not goTo(top.x+0.5,top.z+0.5,0.15,200) then return false end
  if top and not waitUntil(function()
    local d = distanceTo(top.x + 0.5, top.z + 0.5)
    if d < 0.05 and me.vx * me.vx + me.vz * me.vz < 0.0001 and me.onGround then return true end
    lookAt(top.x + 0.5, me.y + EYE_HEIGHT, top.z + 0.5)
    if d >= 0.05 then move(math.min(0.3, d), 0) else move(0,0) end
    return false
  end, 60) then
    log("pillar descent: cannot centre above "..top.x..","..top.y..","..top.z.." from "..me.x..","..me.y..","..me.z)
    return false
  end
  for _ = 1, 64 do
    local x, y, z = math.floor(me.x), math.floor(me.y + 0.01) - 1, math.floor(me.z)
    local key=x..","..y..","..z
    local owned=placed[key]
    if not owned then return true end
    local block=type(owned)=="table" and owned.block or nil
    if not mineAt(x,y,z,200,block,nil,block and {x=x+.5,y=y+.5,z=z+.5}) then
      log("pillar descent: cannot mine owned block "..x..","..y..","..z)
      return false
    end
    if not waitUntil(function() return me.onGround and me.y <= y + 0.01 end, 40) then
      log("pillar descent: did not settle after "..x..","..y..","..z.."; feet="..me.y)
      return false
    end
    placed[key] = nil
    if removed then removed(key) else jobs.forgetTemporary(key) end
    jobs.checkpoint({phase = "descending"})
  end
  return true
end

-- Cheap filler for climbing; never the logs we're gathering.
PILLAR_BLOCKS = {"^dirt$", "^cobblestone$", "^cobbled_deepslate$", "^netherrack$"}

-- Yielding: a usable pillar material, moving carried supplies into the
-- hotbar before resorting to digging up more ground.
function pillarSlot()
  for _, p in ipairs(PILLAR_BLOCKS) do
    local slot = hotbarSlot(p)
    if slot then return slot, p end
  end
  if toHotbar then
    for _, p in ipairs(PILLAR_BLOCKS) do
      local slot = toHotbar(p)
      if slot then return slot, p end
    end
  end
  return nil
end

-- Yielding: dig up to n dirt/grass blocks from the ground 2-3 blocks away
-- (never under our own feet). Returns the pits as world {x, y, z}.
function digDirt(n)
  local pits = {}
  local fx, fy, fz = math.floor(me.x), math.floor(me.y + 0.01), math.floor(me.z)
  for dx = -3, 3 do
    for dz = -3, 3 do
      if #pits >= n then break end
      if math.max(math.abs(dx), math.abs(dz)) >= 2 then
        local name = blocks.name(dx, -1, dz)
        if (name == "grass_block" or name == "dirt") and passable(dx, 0, dz) then
          if mineAt(fx + dx, fy - 1, fz + dz, 100) then
            table.insert(pits, {x = fx + dx, y = fy - 1, z = fz + dz})
            jobs.confirmExcavation(fx + dx, fy - 1, fz + dz)
            jobs.checkpoint({phase = "digging"})
          end
        end
      end
    end
  end
  collectDrops(4)
  return pits
end

-- Yielding: put dirt back into pits we dug, so the ground is left as found.
function refillPits(pits)
  for _, p in ipairs(pits) do
    local found = regionBlocks(p.x, p.y, p.z, p.x, p.y, p.z)
    if not found then return false end
    if found[1] and found[1].block ~= "snow" then
      jobs.forgetExcavation(p.x .. "," .. p.y .. "," .. p.z)
      goto continuePit
    end
    do
      local replacement=p.replacement or "dirt"
      local site=Site.new()
      if not site:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+3,p.z+2) then return false end
      jobs.intent({kind="restore excavated surface",x=p.x,y=p.y,z=p.z})
      local placed=placeAt(site,p.x,p.y,p.z,"^"..replacement.."$")
      if not placed then
        for feet=p.y,p.y+2 do
          if placeFurniture(site,p.x,p.y,p.z,"^"..replacement.."$",feet) then placed=true; break end
        end
      end
      jobs.intent(nil)
      if not placed then return false end
      jobs.forgetExcavation(p.x..","..p.y..","..p.z)
      jobs.checkpoint({phase="restoring road surface"})
      goto continuePit
    end
    ::continuePit::
  end
  return true
end

local function columnLogs(x, y, z, placed)
  local logs = {}
  for _, b in ipairs(findBlocks("*_log", 24) or {}) do
    if math.abs(b.x - x) <= 1 and math.abs(b.z - z) <= 1 and b.y >= y and
        not placed[b.x .. "," .. b.y .. "," .. b.z] then
      table.insert(logs, b)
    end
  end
  table.sort(logs, function(a, b) return a.y < b.y end)
  return logs
end

-- Yielding: chop the tree whose lowest log is at (x, y, z): every log of the
-- trunk (handles 2x2 trunks), bottom up. Pillars up next to the trunk to
-- reach the top and comes back down. Returns how many logs were gained.
function chopTree(x, y, z, tree)
  local before = countItem("_log$")
  if not goTo(x + 0.5, z + 0.5, 1.8) then return 0 end
  local climbed = 0
  local placed = {}
  local pits = {}
  for _ = 1, 40 do
    local logs = columnLogs(x, y, z, placed)
    if #logs == 0 then break end
    local broke, above = 0, 0
    for _, b in ipairs(logs) do
      if eyeDistance(b.x + 0.5, b.y + 0.5, b.z + 0.5) <= REACH then
        equip("axe")
        if (tree and treeHarvest.companionCut(tree,b)) or (not tree and mineAt(b.x,b.y,b.z)) then broke = broke + 1 end
      elseif b.y > me.y then
        above = above + 1
      end
    end
    log(string.format("chopTree pass: %d logs, broke %d, above %d, feet %.1f", #logs, broke, above, me.y))
    if above > 0 and broke == 0 then
      if climbed >= 24 then break end
      if not pillarSlot() and #pits == 0 then pits = digDirt(4) end
      local px, py, pz = pillarStep()
      if not px then break end
      placed[px .. "," .. py .. "," .. pz] = true
      climbed = climbed + 1
    elseif broke == 0 then
      break
    end
  end
  if climbed > 0 then pillarDown(placed) end
  -- Walking to one part of the drop cloud must not exclude the opposite part.
  local pickupOrigin={x=x+0.5,z=z+0.5}
  collectDrops(4,nil,nil,pickupOrigin)
  if #pits > 0 then refillPits(pits) end
  log("chopTree: climbed " .. climbed .. ", gained " .. (countItem("_log$") - before))
  collectDrops(6,nil,nil,pickupOrigin)
  return countItem("_log$") - before
end

-- Tools ---------------------------------------------------------------

local TIERS = {"netherite", "diamond", "iron", "stone", "golden", "wooden"}

-- Tool upkeep keeps working tools and shared spares only in these tiers.
-- Diamond, netherite and golden tools are left where people put them.
tools = {kinds = {"axe", "pickaxe", "hoe", "shovel"}, wornUses = 16, wornFraction = 0.10, spares = 1,
  upkeepTiers = {iron = true, stone = true, wooden = true}}

-- Carried tool metadata by slot, as last reported by inspectInventory.
local carriedMeta = {}

-- Tier and kind of a tool item name ("iron_pickaxe" -> "iron", "pickaxe").
function tools.parse(item)
  local tier, kind = (item or ""):match("^([%a]+)_([%a]+)$")
  if not tier then return nil end
  for _, t in ipairs(TIERS) do
    if t == tier then return tier, kind end
  end
  return nil
end

-- "healthy", "worn", "custom" or "unknown" for an observed stack. Unknown
-- unless the observation reports numeric durability and a custom flag.
function tools.condition(meta)
  if type(meta) ~= "table" or type(meta.damage) ~= "number" or type(meta.maxDamage) ~= "number" or
      meta.maxDamage <= 0 or type(meta.custom) ~= "boolean" then return "unknown" end
  if meta.custom then return "custom" end
  local left = meta.maxDamage - meta.damage
  if left <= tools.wornUses or left <= meta.maxDamage * tools.wornFraction then return "worn" end
  return "healthy"
end

-- Inside a task: refresh carried tool metadata. False when the runtime
-- cannot report it; carried tools are then unknown, never assumed healthy.
function tools.observe()
  carriedMeta = {}
  if not query.inventory then return false, "carried tool inspection needs the updated native runtime" end
  local seen, reason = inspectInventory()
  if not seen or type(seen.items) ~= "table" then return false, reason or "carried inventory is unavailable" end
  for _, s in ipairs(seen.items) do
    if type(s.slot) == "number" and type(s.item) == "string" then
      carriedMeta[s.slot] = {item = s.item:gsub("^minecraft:", ""), count = s.count,
        damage = s.damage, maxDamage = s.maxDamage, custom = s.custom,nutrition=s.nutrition}
    end
  end
  return true
end

-- Observed metadata for a carried stack, only while it describes that
-- slot's current item and count.
function tools.carried(stack)
  local meta = stack and carriedMeta[stack.slot]
  if meta and meta.item == stack.item and (meta.count == nil or meta.count == stack.count) then return meta end
  return nil
end

function tools.carriedCondition(stack)
  return tools.condition(tools.carried(stack))
end

local CONDITION_RANK = {healthy = 1, unknown = 2, worn = 3, custom = 4}

-- The best tool of a kind ("axe", "pickaxe", ...) we carry, as an inventory
-- entry, or nil. Observed healthy plain tools come first, then unobserved
-- ones; worn and custom tools are chosen only when nothing else is carried.
function bestTool(kind)
  local best, bestRank
  for _, tier in ipairs(TIERS) do
    local name = tier .. "_" .. kind
    for _, s in ipairs(inventory) do
      if s.item == name then
        local rank = CONDITION_RANK[tools.carriedCondition(s)]
        if not best or rank < bestRank then best, bestRank = s, rank end
      end
    end
  end
  return best
end

-- Hold the best tool of a kind if it's on the hotbar. True if holding one.
function equip(kind)
  local t = bestTool(kind)
  if t and t.slot < 9 then
    selectSlot(t.slot)
    return true
  end
  return false
end

-- A storage approach shares one absolute deadline across doorway and chest
-- legs. Ongoing checkpoint recovery is allowed to finish, but cannot start
-- another walk after the caller's allowance has expired.
local function approachLeg(x,z,dist,timeout,groundY,deadline)
  if deadline then
    if tick>=deadline then return false end
    timeout=math.min(timeout or 600,deadline-tick)
  end
  return goTo(x,z,dist,timeout,groundY)
end

function approachBuilding(x, z, deadline)
  local registry=memory.get("settlement")
  if registry then
    local target,current
    for _,building in pairs(registry.buildings or {}) do
      local p=building.footprint
      if p and building.entrance and not building.pastureRequest then
        if x>=p.x0 and x<=p.x1 and z>=p.z0 and z<=p.z1 then target=building end
        if me.x>=p.x0 and me.x<p.x1+1 and me.z>=p.z0 and me.z<p.z1+1 then current=building end
      end
    end
    local function insideDoor(building)
      local p=goalSkills.insideDoor(building)
      local ok=approachLeg(p.x+0.5,p.z+0.5,0.2,400,nil,deadline)
      if not ok then log(string.format("storage doorway: cannot reach %d %d from %.2f %.2f %.2f",p.x,p.z,me.x,me.y,me.z)) end
      return ok
    end
    if current and current~=target then
      local e=current.entrance
      if not insideDoor(current) then return false end
      if not approachLeg(e.x+0.5,e.z+0.5,0.2,600,nil,deadline) then log("storage doorway: cannot leave the building"); return false end
    end
    if target and target~=current then
      local e=target.entrance
      if not approachLeg(e.x+0.5,e.z+0.5,0.2,600,nil,deadline) then log("storage doorway: cannot reach the outside entrance"); return false end
      if not insideDoor(target) then return false end
    end
  end
  return true
end

function approachContainer(x, y, z, budget)
  if not budget then
    local job=memory.get("__job")
    if job and job.kind=="request" then
      for _,r in ipairs(memory.get("requests") or {}) do
        if r.id==job.payload.id and r.kind=="wood" then budget=600;break end
      end
    end
  end
  local deadline=budget and tick+budget
  if not approachBuilding(x, z, deadline) then return false end
  if not approachLeg(x + 0.5, z + 0.5, 2.5,nil,nil,deadline) then
    log(string.format("storage: cannot approach chest %d %d %d from %.2f %.2f %.2f",x,y,z,me.x,me.y,me.z))
    return false
  end
  local function aim()
    if deadline and tick>=deadline then return false end
    local height=0.5
    return waitUntil(function()
      if deadline and tick>=deadline then return false end
      -- A side label or upper chest can hide the centre. Aim below it inside
      -- the SAME requested block, retaining the original eight-tick budget.
      local hit=me.look
      if hit and hit.x and hit.z and ((hit.x==x and hit.z==z and hit.y==y+1) or
          (hit.y==y and math.abs(hit.x-x)+math.abs(hit.z-z)==1 and (hit.block or ""):match("_wall_sign$"))) then height=0.15 end
      lookAt(x + 0.5, y + height, z + 0.5)
      return lookingAt(x, y, z) and me.container ~= nil
    end, deadline and math.min(8,deadline-tick) or 8)
  end
  if aim() then return true end
  for _, d in ipairs(DIRS) do
    if deadline and tick>=deadline then return false end
    local dx, dy, dz = x + d[1] - math.floor(me.x), y - navigationFeetY(), z + d[2] - math.floor(me.z)
    -- Upper chests can be used from a grounded cell one level below.
    if not standable(dx,dy,dz) and standable(dx,dy-1,dz) then dy=dy-1 end
    local groundY=navigationFeetY()+dy
    if standable(dx, dy, dz) and
        approachLeg(x + d[1] + 0.5, z + d[2] + 0.5, 0.15,400,nil,deadline) and
        approachLeg(x + d[1] + 0.5, z + d[2] + 0.5, 0.15,100,groundY,deadline) and aim() then
      return true
    end
  end
  log(string.format("can't reach the container at %d %d %d", x, y, z))
  return false
end

function withdrawFrom(x, y, z, pattern)
  if not approachContainer(x, y, z) then return false end
  local names = {}
  for _, s in ipairs(me.container) do
    if s.item:match(pattern) then names[s.item] = true end
  end
  for name in pairs(names) do
    lookAt(x + 0.5, y + 0.5, z + 0.5)
    withdraw(name)
    coroutine.yield()
  end
  waitTicks(2)
  return countItem(pattern) > 0
end

-- The crafting table to use: remembered, else the nearest one found.
function findCraftingTable()
  local t = memory.get("crafting_table")
  if t then
    local seen=inspectBlock(t.x,t.y,t.z)
    if not seen or seen.block=="crafting_table" then return t end
  end
  local found = findBlocks("crafting_table", 24)
  if found and found[1] then
    t = {x = found[1].x, y = found[1].y, z = found[1].z}
    memory.set("crafting_table", t)
    return t
  end
  return nil
end

-- A nearby table can be sealed behind a wall. Try other actually observed
-- tables when the preferred one cannot be approached, keeping the successful
-- station for the rest of the batch rather than repeating the failed trip.
function approachCraftingTable(preferred)
  local function reach(t)
    if t and approachBuilding(t.x,t.z) and goTo(t.x+0.5,t.z+0.5,2.5,nil,nil,t.y) then
      memory.set("crafting_table",t)
      return t
    end
  end
  local reached=reach(preferred)
  if reached then return reached end
  for _,t in ipairs(findBlocks("crafting_table",24) or {}) do
    if not preferred or t.x~=preferred.x or t.y~=preferred.y or t.z~=preferred.z then
      reached=reach({x=t.x,y=t.y,z=t.z})
      if reached then return reached end
    end
  end
end

-- Yielding: craft `name` until we carry at least `count`. Try inventory crafting
-- before approaching a table, so 2x2 prerequisites need no workstation. False if
-- crafting stops making progress (missing ingredients or no table).
function craftItem(name, count)
  if countItem("^" .. name .. "$") >= (count or 1) then return true end
  local t, approached = nil, false
  for _ = 1, 16 do
    local have = countItem("^" .. name .. "$")
    if have >= (count or 1) then return true end
    craft(name)
    if not waitUntil(function() return countItem("^" .. name .. "$") > have end, 6) then
      if not approached then
        t = findCraftingTable()
        local startX,startZ=me.x,me.z
        t=t and approachCraftingTable(t)
        if t then
          approached = true
          if math.sqrt((t.x+0.5-startX)^2+(t.z+0.5-startZ)^2)>2.5 then
            local metrics=memory.get("crafting_metrics") or {workstationVisits=0}
            metrics.workstationVisits=metrics.workstationVisits+1
            memory.set("crafting_metrics",metrics)
          end
        else return false end
      else
        log("crafting " .. name .. " was not confirmed; held planks=" .. countItem("_planks$") ..
          "; table=" .. tostring(t and (t.x .. "," .. t.y .. "," .. t.z)) ..
          "; feet=" .. me.x .. "," .. me.y .. "," .. me.z)
        return false
      end
    end
  end
  return countItem("^" .. name .. "$") >= (count or 1)
end

-- Yielding: make sure we carry a usable axe: take one observed healthy axe
-- from the chest, else craft a wooden axe from logs at the crafting table.
-- A worn axe is kept in use when no replacement is available.
function ensureAxe(chest)
  tools.observe()
  local carried = bestTool("axe")
  local condition = carried and tools.carriedCondition(carried)
  if condition == "healthy" or condition == "unknown" then return true end
  if not withdraw or not craft then return carried ~= nil end
  if tools.fetchHealthy and tools.fetchHealthy("axe") then
    tools.retire("axe")
    return true
  end
  if chest and tools.withdrawHealthy(chest, "axe") then
    log("took an axe from the chest")
    tools.retire("axe")
    return true
  end
  local logName = nil
  for _, s in ipairs(inventory) do
    if s.item:match("_log$") and not s.item:match("^stripped") then logName = s.item break end
  end
  if logName then
    local planks = logName:gsub("_log$", "_planks")
    if craftItem(planks, 5) and craftItem("stick", 2) and craftItem("wooden_axe", countItem("^wooden_axe$") + 1) then
      log("crafted a wooden axe")
      tools.retire("axe")
      return true
    end
  end
  log("couldn't make an axe")
  return carried ~= nil and condition == "worn"
end

-- Yielding: put items matching pattern (default: everything) into the
-- container at (x, y, z). True if the folk ends up holding none of them.
function depositInto(x, y, z, pattern)
  if not approachContainer(x, y, z) then return false end
  local names = {}
  for _, s in ipairs(inventory) do
    if not pattern or s.item:match(pattern) then names[s.item] = true end
  end
  for name in pairs(names) do
    lookAt(x + 0.5, y + 0.5, z + 0.5)
    deposit(name)
    coroutine.yield()
  end
  waitTicks(2)
  return countItem(pattern or ".") == 0
end

storage = {}
storage.categories = {"wood", "stone", "food", "tools", "metals", "inbox"}
storage.labels = {wood = "Wood", stone = "Stone & Building", food = "Food & Seeds",
  tools = "Tools", metals = "Ores & Metals", inbox="Drop Off"}
storage.metalRecipes={raw_iron="iron_ingot",raw_copper="copper_ingot",raw_gold="gold_ingot",
  iron_ore="iron_ingot",copper_ore="copper_ingot",gold_ore="gold_ingot",
  deepslate_iron_ore="iron_ingot",deepslate_copper_ore="copper_ingot",deepslate_gold_ore="gold_ingot"}
local woodKinds={oak=true,spruce=true,birch=true,jungle=true,acacia=true,dark_oak=true,
  mangrove=true,cherry=true,bamboo=true,crimson=true,warped=true}
local SURVIVAL_FOOD={"cooked_beef","cooked_porkchop","cooked_mutton","cooked_chicken","bread","baked_potato","carrot"}

function storage.category(item)
  for _,meal in ipairs(SURVIVAL_FOOD) do if item==meal then return "food" end end
  if ({granite=true,diorite=true,andesite=true,tuff=true,calcite=true,moss_block=true,moss_carpet=true,
      clay_ball=true,flint=true,snowball=true,chest=true,furnace=true,obsidian=true})[item] then return "stone" end
  if item:match("_axe$") or item:match("_pickaxe$") or item:match("_hoe$") or
      item:match("_shovel$") or item:match("_sword$") or item == "shears" or
      item == "bow" or item == "fishing_rod" or item == "compass" or item == "clock" then return "tools" end
  if item:match("_ingot$") or item:match("_nugget$") or item:match("_ore$") or
      item:match("^raw_") or item == "coal" or item == "charcoal" or
      item == "diamond" or item == "emerald" or item == "redstone" or item == "lapis_lazuli" then return "metals" end
  if item == "wheat" or item=="sugar_cane" or item:find("seed", 1, true) or item == "bread" or
      item:find("carrot", 1, true) or item:find("potato", 1, true) or
      item:find("beetroot", 1, true) or item:find("apple", 1, true) or
      item:find("berries", 1, true) then return "food" end
  local woodPart=item:match("^(.-)_slab$") or item:match("^(.-)_fence$") or item:match("^(.-)_fence_gate$") or item:match("^(.-)_stairs$")
  if woodPart and woodKinds[woodPart] then return "wood" end
  if item:match("_log$") or item:match("_wood$") or item:match("_planks$") or
      item:match("_sapling$") or item:match("_door$") or item:match("_sign$") or
      item == "stick" then return "wood" end
  if item:find("stone", 1, true) or item:find("deepslate", 1, true) or
      item:find("brick", 1, true) or item:find("sand", 1, true) or
      item:find("glass", 1, true) or item == "dirt" or item == "gravel" or
      item == "torch" then return "stone" end
end

function storage.categoryFromText(text)
  text = text:lower()
  local function word(pattern) return text:match("%f[%a]"..pattern.."%f[%A]") end
  if text:find("unsorted",1,true) or text:find("drop off",1,true) or text:find("drop-off",1,true) then return "inbox" end
  if word("food") or word("seeds?") then return "food" end
  if word("tools?") then return "tools" end
  if word("metals?") or word("ores?") or word("iron") then return "metals" end
  if word("stone") then return "stone" end
  if word("wood") or word("logs?") then return "wood" end
  return nil
end

function storage.register(category, chest)
  assert(storage.labels[category], "unknown storage category")
  local registry = memory.get("storage") or {}
  local key = chest.x .. "," .. chest.y .. "," .. chest.z
  for _, list in pairs(registry) do
    for i = #list, 1, -1 do
      local c = list[i]
      if c.x .. "," .. c.y .. "," .. c.z == key then table.remove(list, i) end
    end
  end
  registry[category] = registry[category] or {}
  assert(#registry[category] < 16, "too many chests in storage category")
  registry[category][#registry[category] + 1] = {x = chest.x, y = chest.y, z = chest.z}
  memory.set("storage", registry)
  memory.set("storage_labeled", nil)
end

function storage.chests(category)
  local list = (memory.get("storage") or {})[category] or {}
  if category == "wood" and #list == 0 then
    local chest = memory.get("chest")
    if chest then list = {chest} end
  end
  table.sort(list, function(a, b) return distanceTo(a.x, a.z) < distanceTo(b.x, b.z) end)
  return list
end

-- Yielding: discover ordinary category signs attached to an observed chest.
-- Never infer sharing from proximity/contents or copy another bot's memory.
-- Ambiguous attachments, personal/custom labels and unreadable cells are left
-- alone. Existing registrations remain authoritative.
function storage.discoverLabels()
  local signs=findBlocks("*_wall_sign",24,memory.get("storage_label_cursor"))
  if not signs then return false,"I couldn't inspect nearby storage labels" end
  local function key(s) return s.x..","..s.y..","..s.z end
  local found=0
  for i,sign in ipairs(signs) do
    if i>32 then break end
    local view=inspectBlock(sign.x,sign.y,sign.z)
    local category,conflict=nil,false
    for _,side in ipairs({view and view.front or {},view and view.back or {}}) do
      local lines={}
      for _,line in ipairs(side) do if line~="" then lines[#lines+1]=line end end
      local text=table.concat(lines," "):lower():gsub("%s+"," "):match("^%s*(.-)%s*$")
      local matched=false
      for key,label in pairs(storage.labels) do
        if text==label:lower() then
          matched=true
          if category and category~=key then conflict=true end
          category=key
        end
      end
      if text~="" and not matched then conflict=true end
    end
    if category and not conflict and view.block and view.block:match("_wall_sign$") then
      -- Wall-sign facing points AWAY from its support. Neighbouring walls,
      -- doors and other chests cannot change which face it is attached to.
      -- An older/unreadable observation without facing is unknown, not shared.
      local d=({north={0,1},south={0,-1},east={-1,0},west={1,0}})[view.facing]
      local chest=d and {x=sign.x+d[1],y=sign.y,z=sign.z+d[2]}
      local seen=chest and inspectBlock(chest.x,chest.y,chest.z)
      if seen and seen.block=="chest" and type(seen.items)=="table" then
        local known=false
        for _,kind in ipairs(storage.categories) do
          for _,registered in ipairs(storage.chests(kind)) do
            if registered.x==chest.x and registered.y==chest.y and registered.z==chest.z then known=true end
          end
        end
        if not known then storage.register(category,chest);found=found+1 end
      end
    end
    memory.set("storage_label_cursor",key(sign))
    jobs.checkpoint({phase="finding labeled shared storage",inspected=i})
  end
  return found>0
end

function farmPlots()
  local plots={}
  local main=memory.get("farm")
  if main then plots[#plots+1]=main end
  for _,key in ipairs({"farm_plots","observed_farms"}) do
    for _,plot in ipairs(memory.get(key) or {}) do plots[#plots+1]=plot end
  end
  return plots
end

-- Read existing crops before forestry/base work. Observed wheat rows contain
-- no unknown gaps, roads or irrigation. No crop is changed by this survey.
function storage.discoverFarms()
  if memory.get("village_farm_observed") then return end
  local wheat=findBlockBatch("wheat",24,64)
  if not wheat then return false,"nearby crops could not be observed" end
  local rows={}
  local known=farmPlots()
  for i,crop in ipairs(wheat) do
    if i>64 then break end
    local soil=inspectBlock(crop.x,crop.y-1,crop.z)
    local registered=false
    for _,plot in ipairs(known) do
      if crop.y==plot.floorY+1 and crop.x>=plot.x0 and crop.x<=plot.x1 and crop.z>=plot.z0 and crop.z<=plot.z1 then registered=true end
    end
    if soil and soil.block=="farmland" and not registered then
      local key=crop.y..","..crop.z
      rows[key]=rows[key] or {y=crop.y,z=crop.z,x={}}
      rows[key].x[#rows[key].x+1]=crop.x
    end
  end
  local plots=memory.get("observed_farms") or {}
  for _,row in pairs(rows) do
    table.sort(row.x)
    local current
    for _,x in ipairs(row.x) do
      if current and x==current.x1+1 then current.x1=x
      elseif #plots<16 then
        current={x0=x,x1=x,z0=row.z,z1=row.z,floorY=row.y-1,state="observed",observed=true}
        plots[#plots+1]=current
      end
    end
  end
  local patch
  if not memory.get("sugar_cane_patch") then
    local cane=findBlockBatch("sugar_cane",24,64)
    if not cane then return false,"nearby cane could not be observed" end
    if cane then
      local roots={}
      for i,cell in ipairs(cane) do
        if i>64 then break end
        local below=inspectBlock(cell.x,cell.y-1,cell.z)
        if below and below.block~="sugar_cane" and below.block~="air" then
          roots[#roots+1]={x=cell.x,y=cell.y,z=cell.z}
        end
      end
      if #roots>0 then patch={cells=roots,observed=true} end
    end
  end
  memory.set("observed_farms",plots)
  if patch then memory.set("sugar_cane_patch",patch) end
  memory.set("village_farm_observed",tick)
  return true
end

function storage.registerShared(chest, label)
  local list=memory.get("shared_storage") or {}
  for _,c in ipairs(list) do
    if c.x==chest.x and c.y==chest.y and c.z==chest.z then return end
  end
  assert(#list<16,"too many shared supply chests")
  list[#list+1]={x=chest.x,y=chest.y,z=chest.z,label=label}
  memory.set("shared_storage",list)
end

local function stockKey(c) return c.x..","..c.y..","..c.z end

function storage.sources(category, views)
  local list,seen={},{}
  for _,group in ipairs({storage.chests(category),memory.get("shared_storage") or {}}) do
    for _,c in ipairs(group) do
      local key=stockKey(c)
      if not seen[key] then list[#list+1]=c; seen[key]=true end
    end
  end
  table.sort(list,function(a,b)
    if views then
      local seenA,seenB=views[stockKey(a)]~=nil,views[stockKey(b)]~=nil
      if seenA~=seenB then return seenA end
    end
    return distanceTo(a.x,a.z)<distanceTo(b.x,b.z)
  end)
  return list
end

-- Reuse actual container reads only inside one coroutine's read-only base
-- planning pass. Execution and other coroutines always inspect afresh; this
-- transient view is neither a remembered inventory nor a source of capacity
-- confirmations. A failed/cancelled coroutine cannot lend its views to work.
local stockSurvey
local function ownedSurvey()
  return stockSurvey and stockSurvey.owner==coroutine.running() and stockSurvey
end
function storage.beginStockSurvey()
  stockSurvey={owner=coroutine.running(),views={}}
end
function storage.endStockSurvey()
  if ownedSurvey() then stockSurvey=nil end
end
function storage.invalidateStockSurvey()
  -- A double chest can have more than one block anchor. Any transfer drops
  -- every old view, rather than guessing which aliases share its contents.
  if stockSurvey then stockSurvey.views={} end
end
local function stockView(category,chest,noWalk)
  local survey=ownedSurvey()
  local key=stockKey(chest)
  if survey and survey.views[key] then return survey.views[key] end
  if eyeDistance(chest.x+0.5,chest.y+0.5,chest.z+0.5)>23 and
      (noWalk or not approachContainer(chest.x,chest.y,chest.z)) then return nil,"cannot reach "..storage.labels[category].." storage" end
  local seen,reason=inspectBlock(chest.x,chest.y,chest.z)
  if not seen or not seen.items then return nil,reason or storage.labels[category].." storage is missing" end
  storage.observeCapacity(category,chest,seen)
  if survey then survey.views[key]=seen end
  return seen
end

-- Ordinary-only surveys exclude custom stock; unknown metadata stays unknown.
function storage.stock(category, pattern, enough, ordinary)
  local total,unknown,unobserved = 0,false,nil
  local survey=enough and ownedSurvey()
  for _,chest in ipairs(storage.sources(category,survey and survey.views)) do
    local seen, reason = stockView(category,chest,unobserved~=nil)
    if not seen then
      if not survey then return nil,reason end
      -- A failed read cannot settle a shortage. Count any remaining local
      -- evidence before giving up, without starting another walk.
      unobserved=unobserved or reason
    end
    for _, stack in ipairs(seen and seen.items or {}) do
      if stack.item:match(pattern) then
        if not ordinary or stack.custom==false then total=total+stack.count
        elseif stack.custom==nil then unknown=true end
      end
    end
    jobs.checkpoint({phase = "checking storage", category = category})
    if enough and total>=enough then return total end
  end
  if unobserved then return nil,unobserved end
  if unknown then return nil,"shared item metadata is incomplete" end
  return total
end

function storage.transfer(chest, item, direction, count, slot, fromSlot,requirePlain)
  if count <= 0 then return 0 end
  if not approachContainer(chest.x, chest.y, chest.z) then return 0, "cannot reach storage" end
  local moved = 0
  while moved < count do
    local result, error = interactBlock("transfer", chest.x, chest.y, chest.z,
      {item = item, direction = direction, count = math.min(64, count - moved), slot = slot, fromSlot=fromSlot,requirePlain=requirePlain})
    if not result then return moved, error end
    moved = moved + result.moved
    if direction=="deposit" and result.moved==0 then storage.requestCapacity(chest) end
    if result.moved == 0 then break end
    jobs.checkpoint({phase = "transferring supplies", item = item, moved = moved})
  end
  if direction=="deposit" and moved>0 then storage.afterDeposit(chest,moved) end
  return moved
end

function storage.fetch(category, pattern, count)
  if count ~= nil and count <= 0 then return true end
  for _, chest in ipairs(storage.sources(category)) do
    if count == nil then
      if withdrawFrom(chest.x, chest.y, chest.z, pattern) then return true end
    else
      if eyeDistance(chest.x + 0.5, chest.y + 0.5, chest.z + 0.5) > 23 then approachContainer(chest.x, chest.y, chest.z) end
      local seen = inspectBlock(chest.x, chest.y, chest.z)
      local names = {}
      for _, stack in ipairs(seen and seen.items or {}) do
        if stack.item:match(pattern) then names[stack.item] = true end
      end
      for item in pairs(names) do
        local moved = storage.transfer(chest, item, "withdraw", count)
        count = count - moved
        if count <= 0 then return true end
      end
    end
  end
  return false
end

-- Deposits into the category's registered chests first, including a newly
-- placed chest whose label is still pending. Only when every registered
-- chest refuses does it ask storage.expand for more capacity. Each item's
-- request, and the total, is capped at the carried amount, so a multi-item
-- pattern never reports a chest with room as full.
-- Ordinary mode rechecks metadata and guards each exact source slot in Java.
function storage.put(category, pattern, count, ordinary)
  if count ~= nil and count <= 0 then return true end
  local stacks,available=inventory,countItem(pattern)
  if ordinary then
    stacks,available=ordinaryItems(pattern)
    if not stacks then return false,available end
  end
  if available==0 then return true end
  count=math.min(count or available,available)
  local names = {}
  for _, stack in ipairs(stacks) do if stack.item:match(pattern) and stack.count>0 then names[stack.item] = true end end
  local function deposit()
    local targets=storage.chests(category)
    local bulk=((memory.get("settlement") or {}).buildings or {}).bulk_store
    if category=="stone" and bulk and bulk.state=="complete" and not names.torch then
      local preferred=names.furnace and "workshop" or "bulk_store"
      table.sort(targets,function(a,b)
        local ap,bp=storage.capacityGroup(a)==preferred,storage.capacityGroup(b)==preferred
        if ap~=bp then return ap end
        return distanceTo(a.x,a.z)<distanceTo(b.x,b.z)
      end)
    end
    for _, chest in ipairs(targets) do
      for item in pairs(names) do
        repeat
          local source,wanted=nil,math.min(count,countItem("^"..item.."$"))
          if ordinary then
            local rows,why=ordinaryItems("^"..item.."$")
            if not rows then return false,why end
            source=rows[1]
            if not source then return false,"ordinary carried supplies changed" end
            wanted=math.min(count,source.count)
          end
          if wanted<=0 then break end
          local moved,why=storage.transfer(chest,item,"deposit",wanted,nil,source and source.slot,ordinary)
          count=count-moved
          if ordinary and why and why~="cannot reach storage" then return false,why end
          if not ordinary or moved==0 then break end
        until count<=0
        if count <= 0 then return true end
      end
    end
    return false
  end
  local deposited,why=deposit()
  if deposited then return true end
  if why then return false,why end
  if not storage.expand then return false end
  local ok, reason = storage.expand(category)
  if not ok then return false, reason end
  return deposit()
end

function storage.requestCapacity(target)
  local pending=memory.get("storage_capacity_needed") or {}
  local sources=memory.get("storage_capacity_sources") or {}
  for _,category in ipairs(storage.categories) do
    for _,chest in ipairs(storage.chests(category)) do
      if chest.x==target.x and chest.y==target.y and chest.z==target.z then pending[category]=true; sources[category]=target end
    end
  end
  memory.set("storage_capacity_needed",pending)
  memory.set("storage_capacity_sources",sources)
end

-- A successful fallback can settle pressure at the SAME work location.
-- Re-observe only when that group has a pending capacity request; moving
-- supplies to another building does not establish spare room at the source.
function storage.afterDeposit(target,moved)
  if moved==0 then storage.requestCapacity(target);return end
  local needed=memory.get("storage_capacity_needed") or {}
  local sources=memory.get("storage_capacity_sources") or {}
  for _,category in ipairs(storage.categories) do
    local source=sources[category]
    local group=source and storage.capacityPool(category,source)
    if needed[category] and group and group~="unhoused" and group==storage.capacityPool(category,target) then
      local seen=inspectBlock(target.x,target.y,target.z)
      if seen and (seen.block=="chest" or seen.block=="trapped_chest") then storage.observeCapacity(category,target,seen) end
    end
  end
end

-- Capacity belongs to a work location. Free space in a distant house must
-- not hide a full workshop chest or repeatedly send supplies across the base.
function storage.capacityGroup(chest)
  for id,entry in pairs((memory.get("settlement") or {}).buildings or {}) do
    local p=entry.plan or entry.footprint
    if p and chest.x>=p.x0 and chest.x<=p.x1 and chest.z>=p.z0 and chest.z<=p.z1 then return id end
  end
  return "unhoused"
end

-- Overflow is assigned only to an existing shared storage building. A
-- player's house, or a merely planned/unknown structure, is never a fallback.
function storage.sharedCapacityBuilding(id,entry)
  return entry and entry.plan and (entry.state=="complete" or entry.state=="existing") and
    (id=="storage_shed" or entry.requestedKind=="storage" or entry.purpose=="shared storage shed")
end

-- Physical locations stay distinct. Only a confirmed capacity placement can
-- link their storage for ONE category; an ordinary remote deposit cannot.
function storage.capacityPoolGroup(category,original)
  local edges=(memory.get("storage_overflow") or {})[category] or {}
  local buildings=(memory.get("settlement") or {}).buildings or {}
  local group,seen=original,{}
  for _=1,#storage.chests(category)+1 do
    if seen[group] then return original end
    seen[group]=true
    local target=edges[group]
    if not target then return group end
    if group=="unhoused" or not buildings[group] or not storage.sharedCapacityBuilding(target,buildings[target]) then return original end
    group=target
  end
  return original
end

function storage.capacityPool(category,chest)
  return storage.capacityPoolGroup(category,storage.capacityGroup(chest))
end

-- Called only after resolvePlacement verifies an empty chest and exactly one
-- consumed carried chest. Legacy/local placements have no overflow assignment.
function storage.recordCapacityOverflow(pending)
  local from=pending.overflowFrom
  local registry=memory.get("settlement") or {}
  if not from or from=="unhoused" or from==pending.building or
      not (registry.buildings or {})[from] or not storage.sharedCapacityBuilding(pending.building,(registry.buildings or {})[pending.building]) then return end
  local overflow=memory.get("storage_overflow") or {}
  overflow[pending.category]=overflow[pending.category] or {}
  overflow[pending.category][from]=pending.building
  memory.set("storage_overflow",overflow)
end

-- Exhaust safe local space before trying the nearest completed shared store.
-- Navigation/site/placement checks remain with the existing capacity executor.
function storage.expansionBuildings(category,chests)
  local source=(memory.get("storage_capacity_sources") or {})[category]
  local group=source and storage.capacityPool(category,source)
  local candidates,priority={},{}
  for id,entry in pairs(settlement.get().buildings) do
    local shared=storage.sharedCapacityBuilding(id,entry)
    local managed=shared or ({home=true,workshop=true,storage_shed=true,bulk_store=true})[id]
    local localSite=not group or group=="unhoused" or storage.capacityPoolGroup(category,id)==group
    if entry.plan and (entry.state=="complete" or entry.state=="existing") and managed and (localSite or shared) then
      candidates[#candidates+1]=entry
      priority[entry]=localSite and 0 or 1
    end
  end
  table.sort(candidates,function(a,b)
    if priority[a]~=priority[b] then return priority[a]<priority[b] end
    local function distance(e) return (e.plan.x0-chests[1].x)^2+(e.plan.z0-chests[1].z)^2 end
    local da,db=distance(a),distance(b)
    if da~=db then return da<db end
    return a.id<b.id
  end)
  return candidates,group
end

function storage.observeCapacity(category,chest,seen)
  if not seen.containerSlots or not seen.items then return end
  local chests=storage.chests(category)
  local owned=false
  for _,c in ipairs(chests) do if c.x==chest.x and c.y==chest.y and c.z==chest.z then owned=true end end
  if not owned then return end
  storage.capacityObserved=storage.capacityObserved or {}
  local usage=storage.capacityObserved
  local full=#seen.items>=seen.containerSlots-1
  if full and category=="inbox" then
    -- Recognized loot can be sorted out of the Drop Off; only unknown items need capacity.
    for _,stack in ipairs(seen.items) do if storage.category(stack.item) then full=false end end
  end
  usage[chest.x..","..chest.y..","..chest.z]={tick=tick,full=full}
  local groups={}
  for _,c in ipairs(chests) do
    local key=storage.capacityPool(category,c)
    groups[key]=groups[key] or {full=true,observed=true,source=c}
    local observed=usage[c.x..","..c.y..","..c.z]
    if not observed or observed.tick>tick or tick-observed.tick>600 then groups[key].observed=false
    elseif not observed.full then groups[key].full=false end
  end
  local pending=memory.get("storage_capacity_needed") or {}
  local sources=memory.get("storage_capacity_sources") or {}
  local allObserved,full=true,nil
  for _,group in pairs(groups) do
    allObserved=allObserved and group.observed
    if group.observed and group.full then full=group.source end
  end
  if full then pending[category]=true; sources[category]=full
  elseif allObserved or (sources[category] and storage.capacityPool(category,sources[category])~="unhoused" and
      groups[storage.capacityPool(category,sources[category])] and not groups[storage.capacityPool(category,sources[category])].full) then
    -- One freshly observed spare chest disproves full capacity for its own
    -- group, even when an unrelated building remains unobserved.
    pending[category]=nil; sources[category]=nil
  end
  memory.set("storage_capacity_needed",pending)
  memory.set("storage_capacity_sources",sources)
end

-- The category storage.expand should work on next: the active expansion,
-- unless it is an unplaced plan cooling down after a failure; then the
-- first category needing capacity that is neither cooling down nor held by
-- an unresolved placement.
function storage.pendingCategory()
  if memory.get("storage_balance") then return "stone" end
  local function cooling(category) return storage.surveyCooling and storage.surveyCooling(category) end
  local active=memory.get("storage_expansion")
  if active and (active.phase~="planned" or not cooling(active.category)) then return active.category end
  local pending=memory.get("storage_capacity_needed") or {}
  local unresolved=memory.get("storage_expansion_unresolved") or {}
  for _,category in ipairs(storage.categories) do
    if pending[category] and not unresolved[category] and not cooling(category) and
        not (active and active.category==category) then return category end
  end
  return active and active.category
end

function storage.workshopReserved(item,observed)
  local batch=goalSkills.reserveState("metal_batch",observed)
  if not batch then return 0 end
  local reserve=0
  if item==batch.input then reserve=math.max(reserve,batch.inputRemaining or 0) end
  if item==batch.fuel then reserve=math.max(reserve,batch.fuelRemaining or 0) end
  if item==batch.output then reserve=math.max(reserve,batch.collected or 0) end
  if batch.startup and item==batch.output then
    reserve=reserve+storage.requestedOutstanding(item,true,nil,nil,observed)
  end
  return reserve
end

function storage.keep(item,exceptRequest,exceptTool,observed)
  if storage.workshopReserved(item,observed)>0 then return true end
  if item=="cobblestone" and goalSkills.reserveState("surface_stone_batch",observed) then return true end
  if item == "dirt" or item == "torch" or item == "wheat_seeds" then return true end
  if storage.requestedOutstanding(item,false,exceptRequest,exceptTool,observed)>0 then return true end
  for _, kind in ipairs({"axe", "pickaxe", "hoe", "shovel", "sword"}) do
    local best = bestTool(kind)
    if best and best.item == item then return true end
  end
  return false
end

function storage.requestedOutstanding(item,includeIngredients,exceptRequest,exceptTool,observed)
  local outstanding=jobs.toolReserved(item,exceptTool,observed)
  for _,request in ipairs(goalSkills.reserveRequests(item,observed)) do
    if exceptRequest==nil or request.id~=exceptRequest then
    if exceptTool~='request:'..tostring(request.id) and (request.status=='queued' or request.status=='working' or request.status=='blocked' or request.status=='parked') then
      outstanding=outstanding+(((request.toolPreparation or {}).reserve or {})[item] or 0)
    end
    if (request.kind=="pasture" or request.kind=="portal" or request.kind=="structure") and (request.status=="queued" or request.status=="working" or request.status=="blocked" or request.status=="parked") then
      local held=(request.materials or {})[item]
      if held then outstanding=outstanding+(held.baseline or 0)+math.min(math.max(0,held.needed-(held.used or 0)),math.max(0,countItem("^"..item.."$")-(held.baseline or 0))) end
      if includeIngredients then outstanding=outstanding+(((request.materialCraft or {}).ingredientReserve or {})[item] or 0) end
    end
    if request.kind=="wood" and (request.status=="queued" or request.status=="working" or request.status=="blocked") then
      local work=request.wood or {}
      outstanding=outstanding+((work.original or {})[item] or 0)+
        math.max(0,((work.yield or {})[item] or 0)-((work.stored or {})[item] or 0))
    end
    if request.kind=="mine_ore" and (request.status=="queued" or request.status=="working" or request.status=="blocked") then
      local held=math.max(0,((request.yield or {})[item] or 0)-((request.stored or {})[item] or 0))+
        ((request.original or {})[item] or 0)+((request.preexisting or {})[item] or 0)
      if request.active and (request.active.baseline or {})[item]~=nil then held=math.max(held,countItem("^"..item.."$")) end
      outstanding=outstanding+held
    end
    if request.kind=="place_chests" and item=="chest" and (request.status=="queued" or request.status=="working" or request.status=="blocked") then
      outstanding=outstanding+math.max(0,request.count-(request.chestConsumed or 0))
    end
    if request.kind=="craft" and (request.status=="queued" or request.status=="working" or request.status=="blocked") then
      for _,output in ipairs(request.outputs or {}) do
        if not output.unsupported then
          if output.item==item then outstanding=outstanding+output.count-(output.delivered or 0) end
          if includeIngredients and (output.delivered or 0)<output.count then
            outstanding=outstanding+((output.ingredientReserve or {})[item] or 0)
          end
        end
      end
    end
    end
  end
  return outstanding
end

function storage.reserved(item,exceptRequest,exceptTool,observed)
  local reserve = storage.keep(item,exceptRequest,exceptTool,observed) and 1 or 0
  if item==goalSkills.reserveState("survival_weapon",observed) then reserve=math.max(reserve,1) end
  local meals=goalSkills.reserveState("survival_food",observed)
  if type(meals)=="table" then reserve=math.max(reserve,meals[item] or 0)
  elseif item==meals then reserve=math.max(reserve,8) end
  local cane=goalSkills.reserveState("sugar_cane_harvest",observed)
  if item=="sugar_cane" and cane then reserve=math.max(reserve,cane.beforeHave+cane.expected-cane.stored) end
  for _,post in ipairs(goalSkills.reservePosts(item,observed)) do
    local recovery=post.relocation and post.relocation.recovery
    if recovery then
      if item=="torch" then reserve=math.max(reserve,recovery.torch)
      elseif item==post.fence then reserve=math.max(reserve,recovery.fence) end
    end
  end
  local shifting=goalSkills.reserveState("storage_balance",observed)
  if shifting and shifting.item==item then reserve=math.max(reserve,shifting.collected-shifting.stored) end
  local expansion=goalSkills.reserveState("storage_expansion",observed)
  if expansion and expansion.phase~="placed" and item=="chest" then reserve=math.max(reserve,1) end
  if item=="cobblestone" and goalSkills.reserveState("surface_stone_batch",observed) then reserve=countItem("^cobblestone$") end
  if item == "dirt" or item == "wheat_seeds" then reserve = 8
  elseif item == "torch" then reserve = math.max(reserve,4) end
  return math.max(reserve,storage.requestedOutstanding(item,false,exceptRequest,exceptTool,observed),storage.workshopReserved(item,observed))
end

-- Furnace receipts stay registered with the furnace policy. Shared storage
-- operations live here within the existing four-file source limits.
function storage.metalTransfer(operation,target,item,direction,count,slot,fromSlot)
  local ok,reason=jobs.resolveTransfer()
  if not ok then return 0,reason end
  local batch=assert(memory.get("metal_batch"))
  local delivered=0
  if batch.requestId then
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.id==batch.requestId then delivered=request.delivered or 0 end
    end
  end
  return jobs.transfer("metal",target,item,direction,count,slot,
    {operation=operation,remaining=batch.remaining,collected=batch.collected or 0,
      inputRemaining=batch.inputRemaining or 0,fuelRemaining=batch.fuelRemaining or 0,delivered=delivered},fromSlot,true)
end

function storage.smeltAvailable(item)
  local observed,reason=tools.observe()
  if not observed then return nil,reason end
  local plain=mining.plainCount(item)
  if plain==nil then return nil,"carried metal metadata is unavailable" end
  return math.max(0,plain-storage.requestedOutstanding(item,true))
end

function storage.plainSmeltStack(item)
  for _,stack in ipairs(inventory) do
    local meta=tools.carried(stack)
    if stack.item==item and stack.count>0 and meta and meta.custom==false then return stack end
  end
end

-- Deliver only ordinary cane, through the existing harvest receipt. A
-- reload re-enters with the confirmed stored count, never the earlier amount.
function storage.depositCane(target,wanted)
  local total=0
  for _=1,#inventory do
    if total>=wanted then break end
    local observed,why=tools.observe()
    if not observed then return total,why end
    local stack=storage.plainSmeltStack("sugar_cane")
    if not stack then return total,"cannot identify ordinary harvested cane for delivery; preserving custom items" end
    local batch=memory.get("sugar_cane_harvest")
    if not batch then return total,"the cane harvest receipt is unavailable" end
    local moved,error=jobs.transfer("cane_yield",target,"sugar_cane","deposit",math.min(wanted-total,stack.count),nil,{stored=batch.stored},stack.slot)
    total=total+moved
    if error then return total,error end
    if moved==0 then break end
  end
  return total
end

function storage.depositMetal(operation,target,item,count,slot)
  local total=0
  for _=1,#inventory do
    if total>=count then break end
    local available,reason=storage.smeltAvailable(item)
    if available==nil then return total,reason end
    local chosen=storage.plainSmeltStack(item)
    if not chosen or available<=0 then break end
    local moved,why=storage.metalTransfer(operation,target,item,"deposit",math.min(count-total,available,chosen.count),slot,chosen.slot)
    total=total+moved
    if why or moved==0 then return total,why end
  end
  return total
end

-- Existing furnace output is not this request's newly smelted delivery.
-- Persist its exact storage obligation BEFORE the existing owned transfer.
function storage.startMetalOutput(furnace,output)
  if not output.item:match("_ingot$") or output.custom~=false or
      type(output.count)~="number" or output.count<=0 then
    return nil,"the furnace has custom or unverified output; I left it in place"
  end
  local batch={furnace=furnace,output=output.item,remaining=output.count,
    collected=0,inputRemaining=0,fuelRemaining=0,startup=true}
  memory.set("metal_batch",batch)
  return batch
end

function storage.checkMetalFuel(furnace)
  local seen,reason=inspectBlock(furnace.x,furnace.y,furnace.z)
  if not seen then return nil,reason or "cannot inspect furnace fuel" end
  local fuel
  for _,stack in ipairs(seen.items or {}) do if stack.slot==1 then fuel=stack end end
  if fuel and fuel.custom~=false then return nil,"the furnace has custom or unverified fuel; I left it in place" end
  return seen,nil,fuel
end

-- An ordinary incompatible fuel stack must burn naturally before a refill can
-- enter its slot. Keep the owned input/transfer receipt while yielding.
function storage.metalHeatSufficient(seen,count)
  local cook=(seen.cookTotalTicks or 0)>0 and seen.cookTotalTicks or 200
  local progress=0
  for _,stack in ipairs(seen.items or {}) do
    if stack.slot==0 then progress=seen.cookTicks or 0 end
  end
  return (seen.burnTicks or 0)+(seen.storedFuelTicks or 0)>=count*cook-progress
end

function storage.fuelMetalBatch(furnace)
  local batch=assert(memory.get("metal_batch"))
  local deadline=tick+300*batch.remaining+200
  while tick<deadline do
    local seen,reason,fuel=storage.checkMetalFuel(furnace)
    if not seen then return false,reason end
    if storage.metalHeatSufficient(seen,batch.remaining) then
      batch.fuelRemaining=0
      memory.set("metal_batch",batch)
      return true
    end
    if fuel and fuel.item~=batch.fuel then
      for _,stack in ipairs(seen.items or {}) do
        if stack.slot==2 and stack.item==batch.output and stack.custom==false and stack.count>=batch.remaining then
          batch.fuelRemaining=0
          memory.set("metal_batch",batch)
          return true
        end
      end
    end
    if not fuel or fuel.item==batch.fuel then
      local available,why=storage.smeltAvailable(batch.fuel)
      if available==nil then return false,why end
      storage.fetchSmeltInput({batch.fuel},math.max(0,batch.fuelRemaining-available),storage.category(batch.fuel))
      if batch.fuel:match("_planks$") then
        local ready,error=storage.prepareWoodFuel(batch.fuel,batch.fuelRemaining)
        if not ready then return false,error end
      end
      local _,error=storage.depositMetal("fuel",furnace,batch.fuel,batch.fuelRemaining,1)
      batch=memory.get("metal_batch")
      if error or batch.fuelRemaining>0 then return false,error or "cannot fuel the metal batch; input remains in the furnace" end
      return true
    end
    if (seen.burnTicks or 0)<=0 and (seen.storedFuelTicks or 0)<=0 then
      return false,"the furnace fuel slot contains unusable fuel; input remains in the furnace"
    end
    waitTicks(20)
    jobs.checkpoint({phase="waiting for the metal fuel slot",furnace=furnace})
  end
  return false,"the metal fuel slot remains occupied; the pending batch is preserved"
end

-- A known carried batch needs no global absence proof from remote storage.
function storage.carriedSmeltInput(names)
  for _,name in ipairs(names) do
    if countItem("^"..name.."$")>0 then
      local available,why=storage.smeltAvailable(name)
      if available==nil then return nil,nil,why end
      if available>0 then return name,math.min(8,available) end
    end
  end
end

-- Choose from actual authorized source observations, not a complete village
-- census. An unreadable source cannot veto usable stock in a different chest.
function storage.fetchSmeltInput(names,limit,category)
  limit=math.min(8,limit or 8)
  if limit<=0 then return end
  local allowed,unknown,protected={},false,false
  for _,name in ipairs(names) do allowed[name]=true end
  local sources=storage.sources(category or "metals")
  if #sources==0 then return nil,nil,category and ("no shared "..category.." storage is known") or "no shared smelting storage is known","input_unavailable" end
  for _,chest in ipairs(sources) do
    local reachable=eyeDistance(chest.x+0.5,chest.y+0.5,chest.z+0.5)<=23 or
      approachContainer(chest.x,chest.y,chest.z)
    local seen=reachable and inspectBlock(chest.x,chest.y,chest.z)
    if not seen or type(seen.items)~="table" then unknown=true else
      for _,stack in ipairs(seen.items) do
        if allowed[stack.item] and type(stack.count)=="number" and stack.count>0 then
          if type(stack.custom)~="boolean" or type(stack.slot)~="number" then unknown=true
          elseif stack.custom then protected=true
          else
            local moved=storage.transfer(chest,stack.item,"withdraw",math.min(limit,stack.count),stack.slot,nil,true)
            if moved>0 then return stack.item,moved end
            unknown=true -- Observed supplies did not move; never report absence.
          end
        end
      end
    end
    jobs.checkpoint({phase="checking supplied smelting inputs"})
  end
  if unknown then return nil,nil,category and ("cannot inspect or retrieve all shared "..category.." supplies") or "cannot inspect or retrieve all shared smelting materials","input_unavailable" end
  if protected then return nil,nil,category and ("only protected "..category.." supplies were observed; I left them in place") or "only protected supplied metal was observed; I left it in place","input_unavailable" end
  return nil,nil,nil,"input_unavailable"
end

-- Prepare only ordinary wood fuel, preserving named stock and other accepted
-- work. Conversion uses the live recipe and existing filtered recipe executor,
-- never the generic craft action that may consume a named log.
function storage.prepareWoodFuel(fuel,count)
  local function fetch(item,wanted)
    local have,why=storage.smeltAvailable(item)
    if have==nil then return nil,why end
    if wanted>8 then return have,"wood fuel needs a larger material batch" end
    for _=1,8 do
      if have>=wanted then return have end
      local before=crafting.plainCount(item)
      local _,moved,reason=storage.fetchSmeltInput({item},wanted-have,"wood")
      if not moved or moved<=0 then return have,reason end
      local after,error=storage.smeltAvailable(item)
      if after==nil then return nil,error end
      -- Filling the retained floor is real ordinary transfer progress even
      -- while none of it may be burned yet. The existing eight-pass cap stays.
      if after<=have and (crafting.plainCount(item) or -1)<=(before or 0) then return have,"the fetched wood is not available as ordinary unreserved fuel" end
      have=after
      jobs.checkpoint({phase="preparing ordinary wood fuel",item=item})
    end
    return have
  end
  local have,why=fetch(fuel,count)
  if have==nil then return false,why end
  if have>=count then return true end
  local logItem=fuel:gsub("_planks$","_log")
  local logs,error=storage.smeltAvailable(logItem)
  if logs==nil then return false,error end
  local observation,reason=lookupRecipe(fuel,{logItem})
  if not observation or observation.complete==false or observation.remainders_reported~=true then
    return false,reason or "cannot inspect the wood fuel recipe"
  end
  local plan,reason=crafting.choose(observation,count-have,{[logItem]=logs},fuel,true)
  if not plan or plan.incomplete then return false,reason or "cannot plan ordinary wood fuel" end
  local wanted=logs
  for _,missing in ipairs(plan.missing) do
    if not missing.accepted[logItem] then return false,"need different ordinary ingredients for wood fuel" end
    wanted=wanted+missing.count
  end
  logs,error=fetch(logItem,wanted)
  if logs==nil then return false,error end
  plan,reason=crafting.choose(observation,count-have,{[logItem]=logs},fuel,true)
  if not plan or plan.incomplete or #plan.missing>0 then
    return false,error or reason or "need ordinary unreserved wood or coal for smelting"
  end
  if (plan.use[logItem] or 0)>8 then return false,"wood fuel needs a larger material batch" end
  local ok,why=crafting.make(fuel,countItem("^"..fuel.."$")+plan.batches*plan.output_count,plan,{})
  if not ok then return false,why end
  local available,why=storage.smeltAvailable(fuel)
  if available==nil then return false,why end
  return available>=count,available<count and "need ordinary unreserved wood fuel" or nil
end

function storage.census(ordinaryOnly)
  local supplies,unavailable,seen={},{},{}
  for _,category in ipairs(storage.categories) do
    for _,chest in ipairs(storage.sources(category)) do
      local key=chest.x..","..chest.y..","..chest.z
      if not seen[key] then
        seen[key]=true
        local view
        if eyeDistance(chest.x+0.5,chest.y+0.5,chest.z+0.5)<=23 or approachContainer(chest.x,chest.y,chest.z) then
          view=inspectBlock(chest.x,chest.y,chest.z)
        end
        if view and view.items then
          for _,stack in ipairs(view.items) do
            if ordinaryOnly and type(stack.custom)~='boolean' then unavailable[#unavailable+1]=chest.label or storage.labels[category] end
            if not ordinaryOnly or stack.custom==false then
            local entry=supplies[stack.item] or {count=0,chests={}}
            supplies[stack.item]=entry
            entry.count=entry.count+stack.count
            local listed
            for _,c in ipairs(entry.chests) do if c.key==key then listed=c end end
            if listed then listed.count=listed.count+stack.count
            else entry.chests[#entry.chests+1]={key=key,x=chest.x,y=chest.y,z=chest.z,count=stack.count} end
            end
          end
        else
          unavailable[#unavailable+1]=chest.label or storage.labels[category]
        end
        jobs.checkpoint({phase="checking shared supplies"})
      end
    end
  end
  return supplies,unavailable
end

function storage.sortInventory()
  local groups = {}
  for _, stack in ipairs(inventory) do
    local category = storage.category(stack.item)
    if category then
      groups[category]=groups[category] or {}
      groups[category][stack.item]=true
    end
  end
  while next(groups) do
    local category,nearest
    for candidate in pairs(groups) do
      local chest=storage.chests(candidate)[1]
      local distance=chest and distanceTo(chest.x,chest.z) or math.huge
      if not category or distance<nearest or distance==nearest and candidate<category then category,nearest=candidate,distance end
    end
    local names={}
    for item in pairs(groups[category]) do names[#names+1]=item end
    table.sort(names)
    for _,item in ipairs(names) do
      if category=="tools" and tools and tools.parse then
        local _,kind=tools.parse(item)
        if kind and countItem("^"..item.."$")>storage.reserved(item) then
          local ok,reason=tools.retire(kind)
          if not ok then return false,reason end
        end
      end
      local surplus = countItem("^" .. item .. "$") - storage.reserved(item)
      if surplus > 0 and not storage.put(category, "^" .. item .. "$", surplus) then
        return false, storage.labels[category] .. " storage is missing, full or unreachable"
      end
    end
    groups[category]=nil
  end
  return true
end

-- A positive lower bound can offer useful work even when a remote chest is
-- unknown. Count only observed ordinary inputs after other-request custody;
-- this observation does not walk, withdraw or replace the full census.
local function availableSmeltStock(enough)
  local totals,unknown,unseen,inventoryKnown={},false,{},true
  local function add(stack,meta,carried)
    if storage.metalRecipes[stack.item] and type(stack.count)=="number" and stack.count>0 then
      if not meta or type(meta.custom)~="boolean" or type(stack.slot)~="number" then
        unknown=true;if carried then inventoryKnown=false end
      elseif not meta.custom then totals[stack.item]=(totals[stack.item] or 0)+stack.count end
    end
  end
  local function available()
    local n=0
    for item,count in pairs(totals) do n=n+math.max(0,count-storage.requestedOutstanding(item,true)) end
    return n
  end
  if tools.observe() then
    for _,stack in ipairs(inventory) do add(stack,tools.carried(stack),true) end
  else unknown=true;inventoryKnown=false end
  if available()>=enough then return available() end
  local sources=storage.sources("metals")
  local survey=ownedSurvey()
  if #sources==0 then unknown=true end
  for _,chest in ipairs(sources) do
    local key=stockKey(chest)
    local seen=survey and survey.views[key] or inspectBlock(chest.x,chest.y,chest.z)
    if not seen or type(seen.items)~="table" then
      unknown=true;unseen[#unseen+1]=key
    else for _,stack in ipairs(seen.items) do add(stack,stack) end end
    if available()>=enough then return available() end
  end
  local furnace=memory.get("furnace")
  if furnace then
    local seen=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not seen or type(seen.items)~="table" then unknown=true else
      for _,stack in ipairs(seen.items) do if stack.slot==0 then add(stack,stack) end end
    end
  end
  local n=available()
  if n>=enough or not unknown then return n end
  table.sort(unseen)
  -- This is a current incomplete-observation identity, never an inventory
  -- total or a claim that a remote chest exists/is reachable. Reuse the
  -- ordinary smelting executor to inspect it only when inventory is known.
  return nil,"some smelting supplies are unobserved",inventoryKnown and #unseen>0 and table.concat(unseen,";") or nil
end

function storage.smeltableStock(enough)
  if enough then return availableSmeltStock(enough) end
  local total=0
  for _,stack in ipairs(inventory) do if storage.metalRecipes[stack.item] then total=total+stack.count end end
  for _,chest in ipairs(storage.sources("metals")) do
    local seen,reason=inspectBlock(chest.x,chest.y,chest.z)
    if not seen or not seen.items then return nil,reason or "metal storage is unavailable" end
    for _,stack in ipairs(seen.items) do if storage.metalRecipes[stack.item] then total=total+stack.count end end
  end
  local furnace=memory.get("furnace")
  if furnace then
    local seen,reason=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not seen then return nil,reason end
    for _,stack in ipairs(seen.items or {}) do
      if stack.slot==0 and storage.metalRecipes[stack.item] then total=total+stack.count end
    end
  end
  return total
end

function storage.sortDropOff()
  local ok,reason=storage.sortInventory()
  if not ok then return false,reason end
  local movedStacks,movedItems=0,0
  local beforeRoutes=(memory.get("navigation_metrics") or {}).surveys or 0
  for _,chest in ipairs(storage.chests("inbox")) do
    local seen
    seen,reason=inspectBlock(chest.x,chest.y,chest.z)
    if not seen or not seen.items then return false,reason or "drop-off chest is unavailable" end
    local names={}
    for _,stack in ipairs(seen.items) do if storage.category(stack.item) then names[stack.item]=true end end
    local ordered={}
    for item in pairs(names) do ordered[#ordered+1]=item end
    table.sort(ordered)
    for _,item in ipairs(ordered) do
      local category=storage.category(item)
      if #storage.chests(category)==0 then return false,"need "..storage.labels[category].." storage for drop-off items" end
      local moved
      moved,reason=storage.transfer(chest,item,"withdraw",64)
      if moved==0 then return false,reason or "cannot take items from the drop-off chest" end
      movedStacks=movedStacks+1
      movedItems=movedItems+moved
      jobs.checkpoint({phase="sorting drop-off",item=item})
      if movedStacks>=8 or #inventory>=32 then break end
    end
    if movedStacks>=8 or #inventory>=32 then break end
  end
  ok,reason=storage.sortInventory()
  if not ok then return false,reason end
  if movedStacks>0 then
    local metrics=memory.get("dropoff_metrics") or {batches=0,items=0,withdrawals=0}
    metrics.batches,metrics.items,metrics.withdrawals=metrics.batches+1,metrics.items+movedItems,metrics.withdrawals+movedStacks
    metrics.lastItems,metrics.lastWithdrawals=movedItems,movedStacks
    metrics.lastRouteSurveys=((memory.get("navigation_metrics") or {}).surveys or 0)-beforeRoutes
    memory.set("dropoff_metrics",metrics)
  end
  return true
end

function ensureSticks(count)
  if countItem("^stick$") >= count then return true end
  storage.fetch("wood", "^stick$", count - countItem("^stick$"))
  if countItem("^stick$") >= count then return true end
  local planks = math.ceil((count - countItem("^stick$")) / 4) * 2
  if countItem("_planks$") < planks then storage.fetch("wood", "_planks$", planks - countItem("_planks$")) end
  if countItem("_planks$") < planks then
    local logs = math.ceil((planks - countItem("_planks$")) / 4)
    if countItem("_log$") < logs then storage.fetch("wood", "_log$", logs - countItem("_log$")) end
    for _, stack in ipairs(inventory) do
      if stack.item:match("_log$") then
        local item = stack.item:gsub("_log$", "_planks")
        local batches = math.min(stack.count, math.ceil((planks - countItem("_planks$")) / 4))
        craftItem(item, countItem("^" .. item .. "$") + batches * 4)
        if countItem("_planks$") >= planks then break end
      end
    end
  end
  return craftItem("stick", count)
end

-- Tool upkeep ---------------------------------------------------------
-- Durability comes from inspectInventory and container inspection; the
-- per-tick inventory snapshot only has item names and counts. Tools are
-- fetched by observed container slot and stored by placing the chosen stack
-- in the lowest carried slot of its item, because deposits take the lowest
-- matching slot first. Worn and custom tools are stored, never consumed.

local TOOL_COSTS = {axe = 3, pickaxe = 3, hoe = 2, shovel = 1, sword = 2}
local UPKEEP_RANK = {iron = 1, stone = 2, wooden = 3}

local function toolKind(item)
  local _, kind = tools.parse(item)
  return kind
end

local function stackAt(slot)
  for _, s in ipairs(inventory) do
    if s.slot == slot then return s end
  end
  return nil
end

-- Healthy plain carried copies of a kind, excluding `except`, as a list.
local function healthyCarried(kind, except, upkeepOnly)
  local list = {}
  for _, s in ipairs(inventory) do
    local tier, k = tools.parse(s.item)
    if k == kind and s ~= except and (not except or s.slot ~= except.slot) and
        (not upkeepOnly or tools.upkeepTiers[tier]) and tools.carriedCondition(s) == "healthy" then
      list[#list + 1] = s
    end
  end
  return list
end

-- Yielding: inspect a container, approaching it first when out of reach.
local function toolChestView(chest)
  if eyeDistance(chest.x + 0.5, chest.y + 0.5, chest.z + 0.5) > 23 and
      not approachContainer(chest.x, chest.y, chest.z) then return nil, "cannot reach Tools storage" end
  local seen, reason = inspectBlock(chest.x, chest.y, chest.z)
  if not seen or type(seen.items) ~= "table" then return nil, reason or "Tools storage is missing" end
  return seen
end

function tools.requestsPending()
  for _, request in ipairs(memory.get("requests") or {}) do
    if request.status == "queued" or request.status == "working" or request.status == "blocked" then return true end
  end
  return false
end

-- Shared iron stays available for human requests and owned metal batches.
function tools.ironAllowed()
  return not tools.requestsPending() and storage.workshopReserved("iron_ingot") == 0
end

-- Yielding: healthy plain spares of each kind in categorized Tools storage.
-- Nil when storage is missing, unreadable or lacks durability metadata.
function tools.storedSpareCounts()
  local chests = storage.chests("tools")
  if #chests == 0 then return nil, "need Tools storage for spare tools" end
  local counts = {}
  for _, chest in ipairs(chests) do
    local seen, reason = toolChestView(chest)
    if not seen then return nil, reason end
    storage.observeCapacity("tools",chest,seen)
    for _, stack in ipairs(seen.items) do
      local tier, kind = tools.parse(stack.item)
      if TOOL_COSTS[kind or ""] and tools.upkeepTiers[tier] then
        local condition = tools.condition(stack)
        if condition == "unknown" then return nil, "stored tool durability is unavailable" end
        if condition == "healthy" and stack.damage==0 then counts[kind] = (counts[kind] or 0) + (stack.count or 1) end
      end
    end
  end
  return counts
end

-- Yielding: take one observed healthy plain tool of a kind from a chest by
-- its container slot. Default upkeep leaves valuable tiers stored; a task
-- may supply the observed required tiers. Worn/custom tools always stay.
function tools.withdrawHealthy(chest, kind, allowItem, tiers)
  local seen, reason = toolChestView(chest)
  if not seen then return false, reason end
  local pick, pickRank
  for _, stack in ipairs(seen.items) do
    local tier, k = tools.parse(stack.item)
    if k == kind and (tiers or tools.upkeepTiers)[tier] and type(stack.slot) == "number" and tools.condition(stack) == "healthy" and
        (not allowItem or allowItem(stack.item)) then
      local rank = (UPKEEP_RANK[tier] or (tier=="diamond" and 4 or 5)) * 100000 + stack.damage
      if not pick or rank < pickRank then pick, pickRank = stack, rank end
    end
  end
  if not pick then return false, "no healthy " .. kind .. " is stored" end
  tools.observe()
  local before = #healthyCarried(kind)
  local moved, error = storage.transfer(chest, pick.item, "withdraw", 1, pick.slot)
  if moved ~= 1 then return false, error or ("cannot take the stored " .. kind) end
  waitTicks(2)
  tools.observe()
  if #healthyCarried(kind) <= before then return false, "the withdrawn " .. kind .. " was not the observed healthy tool" end
  return true
end

function tools.fetchHealthy(kind, allowItem, tiers)
  local reason
  for _, chest in ipairs(storage.sources("tools")) do
    local ok
    ok, reason = tools.withdrawHealthy(chest, kind, allowItem, tiers)
    if ok then return true end
  end
  return false, reason
end

-- Yielding: store one exact carried slot. Recheck its observed identity after
-- navigating; the server never substitutes another matching tool stack.
function tools.depositSlot(chest, slot, expected)
  tools.observe()
  local target = stackAt(slot)
  expected=expected or (target and tools.carried(target))
  if not expected or tools.condition(expected)=="unknown" then return false,"cannot confirm which tool stack to store" end
  if not approachContainer(chest.x,chest.y,chest.z) then return false,"cannot reach Tools storage" end
  tools.observe()
  target=stackAt(slot)
  local meta=target and tools.carried(target)
  if not meta or meta.item~=expected.item or meta.damage~=expected.damage or meta.custom~=expected.custom or meta.count~=expected.count then
    return false,"tool slot changed while approaching storage"
  end
  local result,error=interactBlock("transfer",chest.x,chest.y,chest.z,
    {item=expected.item,direction="deposit",count=1,fromSlot=slot})
  if not result or result.moved~=1 then
    if result and result.moved==0 then storage.requestCapacity(chest) end
    return false,error or "Tools storage is full or unreachable"
  end
  waitTicks(2)
  tools.observe()
  return true
end

-- Yielding: put the healthy working tool on the hotbar ahead of any worn
-- or custom copy of its kind, so hotbar lookups select it.
function tools.arrange(kind)
  tools.observe()
  local work = bestTool(kind)
  if not work or tools.carriedCondition(work) ~= "healthy" then return end
  local target
  for _, s in ipairs(inventory) do
    if s.slot < 9 and s.slot ~= work.slot and toolKind(s.item) == kind and
        tools.carriedCondition(s) ~= "healthy" and (not target or s.slot < target) then target = s.slot end
  end
  if not target and work.slot >= 9 then
    local used = {}
    for _, s in ipairs(inventory) do used[s.slot] = true end
    for i = 0, 8 do
      if not used[i] then target = i break end
    end
  end
  if target and (work.slot >= 9 or target < work.slot) then
    swapSlots(work.slot, target)
    waitTicks(2)
    tools.observe()
  end
end

-- Yielding: store worn and custom copies of a kind in Tools storage once a
-- healthy working copy is carried. They are preserved, not discarded.
function tools.retire(kind,wornOnly)
  local ok, reason = true, nil
  for _ = 1, 6 do
    tools.observe()
    local work = bestTool(kind)
    if not work or tools.carriedCondition(work) ~= "healthy" then break end
    local victim
    for _, s in ipairs(inventory) do
      local condition = tools.carriedCondition(s)
      if s.slot ~= work.slot and toolKind(s.item) == kind and (condition == "worn" or not wornOnly and condition == "custom") then
        victim = s
        break
      end
    end
    if not victim then break end
    local expected=tools.carried(victim)
    local stored = false
    for _, chest in ipairs(storage.chests("tools")) do
      stored, reason = tools.depositSlot(chest, victim.slot,expected)
      if stored then break end
    end
    if not stored then
      ok, reason = false, reason or "need Tools storage for retired tools"
      break
    end
  end
  tools.arrange(kind)
  return ok, reason
end

-- Yielding: craft one new tool of a kind, trying tiers in `order`. Returns
-- the crafted item name, or nil and the missing supplies.
function tools.craftFresh(kind, order, required)
  assert(TOOL_COSTS[kind], "unsupported tool kind")
  for _,tier in ipairs(order) do
    if tier~='iron' or required or tools.ironAllowed() then
      local name=tier..'_'..kind
      local ok,why=goalSkills.craftOrdinaryTool(name)
      if ok then return name end
      local _,pending=jobs.toolPreparation()
      if pending then return nil,why end
    end
  end
  return nil, "cannot craft a replacement "..kind
end

-- Yielding: make sure a usable working tool of a kind is carried. A missing,
-- worn or custom tool is replaced by an observed healthy stored tool, else a
-- newly crafted one; the old copy is then stored. A worn tool stays in use
-- when nothing can replace it. Without durability metadata a carried tool
-- is accepted as before.
function ensureTool(kind)
  goalSkills.settleToolPreparation()
  tools.observe()
  local carried = bestTool(kind)
  local condition = carried and tools.carriedCondition(carried)
  if condition == "healthy" then tools.retire(kind,true); return true end
  if condition == "unknown" then return true end
  local ok, reason = tools.fetchHealthy(kind)
  if not ok then
    local made
    made, reason = tools.craftFresh(kind, {"iron", "stone", "wooden"})
    ok = made ~= nil
  end
  if ok then
    local stored, why = tools.retire(kind)
    if not stored then log("tools: kept the replaced " .. kind .. " carried: " .. tostring(why)) end
    return true
  end
  if condition == "worn" then
    log("tools: still using a worn " .. carried.item .. ": " .. tostring(reason))
    return true
  end
  return false, reason
end

-- Yielding: store one undamaged plain spare of a kind, using a carried extra
-- before crafting a new one. Stops once `stored` reaches the target.
function tools.stockSpare(kind, stored)
  goalSkills.settleToolPreparation()
  if stored >= tools.spares then return true end
  tools.observe()
  local work = bestTool(kind)
  if not work or tools.carriedCondition(work) ~= "healthy" then return false, "need a healthy working " .. kind .. " first" end
  local function freshestExtra()
    local pick
    local current=bestTool(kind)
    for _, s in ipairs(healthyCarried(kind,nil,true)) do
      if tools.carried(s).damage==0 and #healthyCarried(kind,s,false)>0 and
          (not pick or (pick.slot==current.slot and s.slot~=current.slot)) then pick=s end
    end
    return pick
  end
  local extra = freshestExtra()
  if not extra then
    local made, reason = tools.craftFresh(kind, {"stone", "iron", "wooden"})
    if not made then return false, reason end
    waitTicks(2)
    tools.observe()
    extra = freshestExtra()
    if not extra then return false, "the crafted spare " .. kind .. " was not confirmed" end
  end
  local reason
  local expected=tools.carried(extra)
  for _, chest in ipairs(storage.chests("tools")) do
    local ok
    ok, reason = tools.depositSlot(chest, extra.slot,expected)
    if ok then tools.arrange(kind); return true end
  end
  tools.arrange(kind)
  return false, reason or "Tools storage is full or unreachable"
end

-- Yielding: what tool upkeep would do for each kind, plus a summary for the
-- planner. Spares are skipped while human requests are pending or when
-- storage cannot be fully observed.
function tools.upkeepNeeds()
  local observed = tools.observe()
  local spares
  if observed and not tools.requestsPending() then spares = tools.storedSpareCounts() end
  local hasStorage = #storage.chests("tools") > 0
  local needs, parts = {}, {}
  for _, kind in ipairs(tools.kinds) do
    local work = bestTool(kind)
    local condition = work and tools.carriedCondition(work) or "missing"
    if condition=="unknown" then
      needs[kind]="verify carried durability"
    elseif condition == "missing" or condition == "worn" or condition == "custom" then
      needs[kind] = "replace " .. condition
    elseif condition == "healthy" then
      for _, s in ipairs(inventory) do
        local other = tools.carriedCondition(s)
        if hasStorage and s.slot ~= work.slot and toolKind(s.item) == kind and (other == "worn" or other == "custom") then
          needs[kind] = "store retired"
        end
      end
      if not needs[kind] and spares and (spares[kind] or 0) < tools.spares then needs[kind] = "spare" end
    end
    parts[#parts + 1] = kind .. " " .. condition .. " spares " .. tostring(spares and (spares[kind] or 0))
  end
  return needs, table.concat(parts, ", ")
end

-- Yielding: keep one healthy working axe, pickaxe, hoe and shovel and one
-- healthy plain spare of each in Tools storage. Checkpoints between kinds
-- so human requests preempt it; every step recomputes from observations.
function tools.upkeep()
  local failure
  for _, kind in ipairs(tools.kinds) do
    jobs.checkpoint({phase = "tool upkeep", kind = kind})
    local ok, reason = ensureTool(kind)
    local condition
    if ok then
      tools.observe()
      local work = bestTool(kind)
      condition = work and tools.carriedCondition(work)
    end
    if ok and condition ~= "healthy" then
      ok, reason = false, "need a fresh " .. kind .. " in Tools storage or supplies to craft one"
    end
    if ok and condition == "healthy" and #storage.chests("tools") > 0 then ok, reason = tools.retire(kind) end
    if ok and condition == "healthy" and not tools.requestsPending() then
      local counts
      counts, reason = tools.storedSpareCounts()
      if counts then ok, reason = tools.stockSpare(kind, counts[kind] or 0) else ok = false end
    end
    if not ok then
      failure = failure or reason
      log("tool upkeep: " .. kind .. ": " .. tostring(reason))
    end
  end
  if failure then return false, failure end
  return true
end

function makeIronPickaxe(target)
  if countItem("^iron_pickaxe$")>=target then return true end
  local needed=target-countItem("^iron_pickaxe$")
  local missing=3*needed-countItem("^iron_ingot$")
  if missing>0 then storage.fetch("metals","^iron_ingot$",missing) end
  if countItem("^iron_ingot$")<3*needed then return false,"need three iron ingots per pickaxe" end
  if not ensureSticks(2*needed) then return false,"need sticks or wood for the pickaxe" end
  local table=findCraftingTable()
  if not table or not goTo(table.x+0.5,table.z+0.5,2.5) then return false,"cannot reach a crafting table" end
  local occupied={}
  for _,stack in ipairs(inventory) do occupied[stack.slot]=true end
  if occupied[0] then
    local empty
    for slot=1,35 do if not occupied[slot] then empty=slot; break end end
    if not empty then return false,"need a free inventory slot for the pickaxe" end
    swapSlots(empty,0)
    coroutine.yield()
  end
  if not craftItem("iron_pickaxe",target) then return false,"cannot craft the iron pickaxe" end
  return true
end

-- Requested crafting is grounded in the server's recipe manager. Execution
-- needs bridge metadata for candidate membership and crafting remainders.
crafting={maxOutputs=4,maxCandidates=96,maxPlanBranches=64}

local function shortId(id)
  return (tostring(id):gsub("^minecraft:",""))
end

-- Structured outputs occasionally contain a plural registry spelling. Accept
-- it only when ordinary plural stems identify exactly one real item. Preserve
-- exact IDs first (glass, shears, oak_leaves); unknown/ambiguous names clarify.
function crafting.canonical(item)
  local id=shortId(item)
  local function valid(value) return type(value)=="string" and (value=="double_chest" or itemId(value)~=nil) end
  if valid(id) then return id end
  local found
  for _,candidate in ipairs({(id:gsub("s$","")),(id:gsub("es$","")),
      (id:gsub("ies$","y")),(id:gsub("ves$","f"))}) do
    if valid(candidate) then
      if found and found~=candidate then return nil end
      found=candidate
    end
  end
  return found
end

function crafting.label(item)
  return (shortId(item):gsub("_"," "))
end

function crafting.quantity(item,count)
  local name=crafting.label(item)
  if count==1 then return (name:match("^[aeiou]") and "an " or "a ")..name end
  if name:match("shelf$") then return count.." "..name:gsub("shelf$","shelves") end
  if name:match("s$") or name:match("x$") or name:match("[cs]h$") then return count.." "..name.."es" end
  return count.." "..name.."s"
end

-- Keep an unambiguous literal quantity attached to its requested item. The
-- model still resolves recipes, aliases and general language; this only guards
-- a provable contradiction such as 'two chests' becoming one chest.
function crafting.correctQuantities(details,text)
  if type(details)~="table" or type(details.items)~="table" then return 0 end
  text=" "..(text or ""):lower():gsub("minecraft:",""):gsub("_"," "):gsub("[^%w%s]"," "):gsub("%s+"," ").." "
  local numbers={zero=0,a=1,an=1,one=1,two=2,three=3,four=4,five=5,six=6,seven=7,eight=8,nine=9,ten=10,
    eleven=11,twelve=12,thirteen=13,fourteen=14,fifteen=15,sixteen=16,seventeen=17,eighteen=18,nineteen=19,
    twenty=20,thirty=30,forty=40,fifty=50,sixty=60}
  local merged,index={},{}
  for _,entry in ipairs(details.items) do
    local item=type(entry)=="table" and type(entry.item)=="string" and (crafting.canonical(entry.item) or shortId(entry.item))
    if item and type(entry.count)=="number" and math.tointeger(entry.count) then
      if index[item] then index[item].count=index[item].count+entry.count
      else local value={item=item,count=entry.count}; merged[#merged+1]=value; index[item]=value end
    else merged[#merged+1]=entry end
  end
  details.items=merged
  details.quantityRefusals=nil
  local adjusted=0
  for _,entry in ipairs(details.items) do
    if type(entry)=="table" and type(entry.item)=="string" and shortId(entry.item):match("^[a-z0-9_]+$") then
      local seen,expected=0,nil
      for _,label in ipairs({crafting.label(entry.item),(crafting.quantity(entry.item,2):gsub("^2 ",""))}) do
        local start=1
        while true do
          local a,b=text:find("%f[%w]"..label.."%f[%W]",start)
          if not a then break end
          seen=seen+1
          local prefix=text:sub(1,a-1)
          local last=prefix:match("(%w+)%s*$")
          local count=tonumber(last) or numbers[last]
          local tens=prefix:match("(%a+)%s+%w+%s*$")
          if count and count<10 and numbers[tens] and numbers[tens]>=20 then count=numbers[tens]+count end
          expected=count
          start=b+1
        end
      end
      if seen==1 and expected then
        if expected<1 or expected>64 then
          details.quantityRefusals=details.quantityRefusals or {}
          details.quantityRefusals[#details.quantityRefusals+1]=crafting.label(entry.item)
        elseif entry.count~=expected then entry.count=expected; adjusted=adjusted+1 end
      end
    end
  end
  return adjusted
end

function crafting.join(parts)
  if #parts<=1 then return parts[1] or "" end
  return table.concat(parts,", ",1,#parts-1).." and "..parts[#parts]
end

-- Validates model-extracted outputs against this server's item registry.
-- Returns outputs plus unrecognized names and outputs whose merged counts
-- exceed a single request.
function crafting.requested(details)
  local outputs,unknown,excessive,index={},{},{},{}
  local items=type(details)=="table" and details.items
  if type(items)~="table" then return outputs,unknown,excessive end
  if type(details.malformed)=="number" and details.malformed>0 then unknown[#unknown+1]="an unreadable item" end
  for _,entry in ipairs(items) do
    local item=type(entry)=="table" and type(entry.item)=="string" and (crafting.canonical(entry.item) or shortId(entry.item)) or nil
    local count=type(entry)=="table" and math.tointeger(entry.count) or nil
    -- A joined container is an assembly of ordinary chest items, not a
    -- fictitious registry item or a new crafting recipe.
    if item=="double_chest" and count then item,count="chest",count*2 end
    if not item or not item:match("^[a-z0-9_]+$") or item=="air" or not itemId(item) or not count or count<1 then
      unknown[#unknown+1]=item and crafting.label(item) or "an unreadable item"
    elseif count>64 then
      excessive[#excessive+1]=crafting.label(item)
    elseif index[item] then
      index[item].count=index[item].count+count
      if index[item].count>64 then excessive[#excessive+1]=crafting.label(item) end
    elseif #outputs<crafting.maxOutputs then
      outputs[#outputs+1]={item=item,count=count,delivered=0}
      index[item]=outputs[#outputs]
    else
      unknown[#unknown+1]=crafting.label(item)
    end
  end
  return outputs,unknown,excessive
end

crafting.maxSkills=16

local function skillKey(name)
  if type(name)~="string" then return nil end
  name=name:match("^%s*(.-)%s*$")
  if #name<1 or #name>48 or name:find("[^%w _%-]") then return nil end
  local key=name:lower():gsub("[_%-]"," "):gsub("%s+","_")
  if not key:find("%w") then return nil end
  return key,name
end

-- Private procedures are visible only in their owner's private conversation.
function crafting.visibleSkills(actor,privateChannel)
  local visible={}
  for _,skill in ipairs(memory.get("craft_skills") or {}) do
    if skill.scope=="shared" or privateChannel and skill.owner==actor then visible[#visible+1]=skill end
  end
  return visible
end

function crafting.findSkill(name,actor,privateChannel)
  local key=skillKey(name)
  if not key then return nil,"use a routine name of 1-48 letters, numbers, spaces, underscores or hyphens" end
  local shared
  for _,skill in ipairs(crafting.visibleSkills(actor,privateChannel)) do
    if skill.key==key then
      if skill.scope=="private" then return skill end
      shared=skill
    end
  end
  if shared then return shared end
  return nil,"I haven't learned a routine by that name"
end

-- Stage a data-only procedure. It is learned only after every output is delivered.
function crafting.newSkill(name,outputs,actor,source,privateChannel)
  local key,label=skillKey(name)
  if not key then return nil,"use a routine name of 1-48 letters, numbers, spaces, underscores or hyphens" end
  if type(actor)~="string" or #actor~=36 then return nil,"I couldn't identify who is teaching the routine" end
  local scope=privateChannel and "private" or "shared"
  local library=memory.get("craft_skills") or {}
  local previous
  for _,skill in ipairs(library) do
    if skill.key==key and skill.scope==scope and (scope=="shared" or skill.owner==actor) then
      if skill.owner~=actor then return nil,"only the player who taught that routine can replace it" end
      previous=skill
    end
  end
  if not previous and #library>=crafting.maxSkills then return nil,"my routine library is full" end
  local saved={}
  for _,output in ipairs(outputs) do saved[#saved+1]={item=output.item,count=output.count} end
  return {key=key,name=label,owner=actor,source=source,scope=scope,outputs=saved,baseVersion=previous and previous.version or 0}
end

-- Record verified completion without copying plans, coordinates or transfer state.
function crafting.completeSkill(request)
  if not request.skill or request.skillRecorded then return end
  for _,output in ipairs(request.outputs) do
    if output.unsupported or output.delivered<output.count then return "I couldn't finish the whole routine, so I haven't learned it yet." end
  end
  local spec=request.skill
  local library=memory.get("craft_skills") or {}
  local index,previous
  for i,skill in ipairs(library) do
    if skill.key==spec.key and skill.scope==spec.scope and (spec.scope=="shared" or skill.owner==spec.owner) then
      index,previous=i,skill
      break
    end
  end
  if request.learnSkill then
    if previous and previous.owner~=spec.owner or (previous and previous.version or 0)~=spec.baseVersion then
      return "The stored routine changed while I was working; I haven't replaced it."
    end
    if not previous and #library>=crafting.maxSkills then return "My routine library filled up while I was working; I haven't saved this one." end
    local record={key=spec.key,name=spec.name,owner=spec.owner,source=spec.source,scope=spec.scope,
      outputs=spec.outputs,version=spec.baseVersion+1,successes=1,lastRequest=request.id}
    library[index or #library+1]=record
    memory.set("craft_skills",library)
    request.skillRecorded=true
    return "I've learned the '"..spec.name.."' routine for next time."
  end
  if previous and previous.version==spec.version and previous.lastRequest~=request.id then
    previous.successes=(previous.successes or 0)+1
    previous.lastRequest=request.id
    memory.set("craft_skills",library)
  end
  request.skillRecorded=true
end

local function constraintKey(c)
  if type(c)~="table" then return tostring(c) end
  if c.item then return "item:"..shortId(c.item) end
  if c.tag then return "tag:"..shortId(c.tag) end
  local keys={}
  for _,value in pairs(c) do keys[#keys+1]=constraintKey(value) end
  table.sort(keys)
  return "["..table.concat(keys,"|").."]"
end

-- Reads a tag as conversation: a family path such as forge:ingots/iron keeps
-- its family ("iron ingot"), so raw materials and ingots stay distinct.
function crafting.tagLabel(tag)
  local path=tostring(tag):gsub("^[^:]*:","")
  local family,leaf=path:match("^(.*)/([^/]+)$")
  if not family then return crafting.label(path) end
  family=family:gsub("/","_"):gsub("s$","")
  return crafting.label(leaf).." "..crafting.label(family)
end

local function constraintLabel(c)
  if type(c)~="table" then return "an unknown ingredient" end
  if c.item then return crafting.label(c.item) end
  if c.tag then return "any "..crafting.tagLabel(c.tag) end
  local names={}
  for _,value in pairs(c) do names[#names+1]=constraintLabel(value) end
  table.sort(names)
  return table.concat(names," or ")
end

-- Groups a recipe's grid slots into ingredients with per-batch counts and
-- the candidate items the server confirmed each one accepts. Without that
-- confirmation an ingredient is unknown, not absent.
function crafting.ingredients(recipe,candidatesSent)
  local parts,order={},{}
  for _,slot in pairs(recipe.slots or {}) do
    if type(slot)=="table" and slot.constraint then
      local key=constraintKey(slot.constraint)
      local part=parts[key]
      if not part then
        part={label=constraintLabel(slot.constraint),per=0,accepted={},remainders={},
          unknown=candidatesSent and type(slot.candidates)~="table"}
        for _,id in ipairs(type(slot.candidates)=="table" and slot.candidates or {}) do part.accepted[shortId(id)]=true end
        if type(slot.constraint.item)=="string" then part.accepted[shortId(slot.constraint.item)]=true end
        for id,rest in pairs(type(slot.remainders)=="table" and slot.remainders or {}) do part.remainders[shortId(id)]=shortId(rest) end
        parts[key]=part
        order[#order+1]=part
      end
      part.per=part.per+1
    end
  end
  table.sort(order,function(a,b) return a.label<b.label end)
  return order
end

-- Plans batches of one fixed crafting recipe against usable quantities.
function crafting.plan(recipe,needed,available,candidatesSent,output)
  if recipe.type~="minecraft:crafting" then return nil end
  if recipe.ingredients_complete~=true or math.tointeger(recipe.output_count)==nil or recipe.output_count<1 then return nil end
  local parts=crafting.ingredients(recipe,candidatesSent)
  if #parts==0 then return nil end
  local plan={source=recipe,recipe=recipe.id,batches=math.ceil(needed/recipe.output_count),output_count=recipe.output_count,
    use={},missing={},remainders={},table=recipe.requires_crafting_table==true}
  for _,part in ipairs(parts) do
    if part.unknown then plan.incomplete=true end
    local want=part.per*plan.batches
    local names={}
    for item in pairs(part.accepted) do if item~=output then names[#names+1]=item end end
    local function free(item) return (available[item] or 0)-(plan.use[item] or 0) end
    table.sort(names,function(a,b) if free(a)~=free(b) then return free(a)>free(b) end return a<b end)
    for _,item in ipairs(names) do
      local n=math.min(math.max(0,free(item)),want)
      if n>0 then
        plan.use[item]=(plan.use[item] or 0)+n
        want=want-n
        if part.remainders[item] then plan.remainders[part.remainders[item]]=true end
      end
    end
    if want>0 then plan.missing[#plan.missing+1]={label=part.label,count=want,accepted=part.accepted} end
  end
  return plan
end

-- Chooses a satisfiable crafting recipe, preferring the one already chosen
-- for this output, or explains why none applies. The third result marks a
-- permanent capability gap rather than a temporary blocker.
function crafting.choose(observation,needed,available,output,candidatesSent,preferred)
  local recipes={}
  for _,recipe in ipairs(observation.recipes or {}) do
    if recipe.id==preferred then table.insert(recipes,1,recipe) else recipes[#recipes+1]=recipe end
  end
  local best,types,seen,unreadable=nil,{},{},false
  for _,recipe in ipairs(recipes) do
    local plan=crafting.plan(recipe,needed,available,candidatesSent,output)
    if plan and #plan.missing==0 and not plan.incomplete then return plan end
    best=best or plan
    local kind=shortId(recipe.type or "unknown")
    if kind=="crafting" then unreadable=unreadable or not plan
    elseif not seen[kind] then seen[kind]=true; types[#types+1]=(kind:gsub("_"," ")) end
  end
  if observation.complete==false then return nil,"has more recipe data than I could read",false end
  if best then return best end
  if observation.registered_item==false then return nil,"is not an item in this game",true end
  if unreadable then return nil,"has a crafting recipe whose ingredients I cannot read",true end
  if #types>0 then return nil,"is made by "..crafting.join(types)..", not at a crafting table",true end
  return nil,"has no fixed crafting recipe in this game",true
end

-- Include supplies and intermediates available through existing bounded skills.
-- Candidates are recipe probes, never claims that the material is already owned.
function crafting.candidates(available)
  local names,wood={},false
  for item,n in pairs(available) do
    if n>0 then
      names[item]=true
      if item:match("_log$") then names[(item:gsub("^stripped_",""):gsub("_log$","_planks"))]=true; wood=true end
      if item:match("_planks$") then wood=true end
    end
  end
  if wood then names.stick=true end
  if gatherCobblestone and bestTool("pickaxe") and memory.get("house") then names.cobblestone=true end
  local result={}
  for item in pairs(names) do result[#result+1]=item end
  table.sort(result,function(a,b)
    if (available[a] or 0)~=(available[b] or 0) then return (available[a] or 0)>(available[b] or 0) end
    return a<b
  end)
  return result
end

-- Yielding, read-only planning of bounded prerequisites. Each candidate
-- branch owns its supply ledger; no material is spent unless the whole chain fits.
function crafting.chain(plan,available,candidates,item,depth,visiting,search)
  depth,visiting=depth or 0,visiting or {}
  search=search or {remaining=crafting.maxPlanBranches}
  if search.remaining<=0 then return nil end
  search.remaining=search.remaining-1
  if depth>=4 or visiting[item] or plan.incomplete then return nil end
  visiting[item]=true
  local ledger,steps={},{}
  for name,n in pairs(available) do ledger[name]=n end
  for _=1,8 do
    local current=crafting.plan(plan.source,plan.batches*plan.output_count,ledger,true,item)
    if not current or current.incomplete then break end
    if #current.missing==0 then
      for name,n in pairs(current.use) do ledger[name]=(ledger[name] or 0)-n end
      ledger[item]=(ledger[item] or 0)+current.batches*current.output_count
      current.item=item
      steps[#steps+1]=current
      visiting[item]=nil
      return steps,ledger
    end
    local missing=current.missing[1]
    local probes,known={},{}
    for _,name in ipairs(candidates) do probes[#probes+1]=name; known[name]=true end
    for name in pairs(missing.accepted) do
      if not known[name] then
        if #probes>=crafting.maxCandidates then visiting[item]=nil; return nil end
        probes[#probes+1]=name; known[name]=true
      end
    end
    local advanced=false
    if missing.accepted.cobblestone and missing.count<=8 and gatherCobblestone and bestTool("pickaxe") and memory.get("house") then
      steps[#steps+1]={item="cobblestone",gather=missing.count}
      ledger.cobblestone=(ledger.cobblestone or 0)+missing.count
      advanced=true
    end
    for _,ingredient in ipairs(advanced and {} or probes) do
      if missing.accepted[ingredient] and not visiting[ingredient] then
        local observed=lookupRecipe(ingredient,probes)
        if observed and observed.complete~=false and observed.remainders_reported==true then
          local preferred=crafting.choose(observed,missing.count,ledger,ingredient,true)
          local children={}
          if preferred then children[#children+1]=preferred end
          for _,recipe in ipairs(observed.recipes or {}) do
            if not preferred or recipe.id~=preferred.recipe then
              local child=crafting.plan(recipe,missing.count,ledger,true,ingredient)
              if child then children[#children+1]=child end
            end
          end
          for _,child in ipairs(children) do
            local additions,after=crafting.chain(child,ledger,probes,ingredient,depth+1,visiting,search)
            if additions and #steps+#additions<=16 then
              for _,step in ipairs(additions) do steps[#steps+1]=step end
              ledger,advanced=after,true
              break
            end
          end
          if advanced then break end
        end
      end
    end
    if not advanced then break end
  end
  visiting[item]=nil
  return nil
end

-- Inventory slots needed before fetching: new ingredient stacks, the output
-- and each remainder type not already carried.
function crafting.slotsNeeded(item,plan)
  local wanted=countItem("^"..item.."$")>0 and 0 or 1
  for ingredient,n in pairs(plan.use) do
    local short=storage.reserved(ingredient)+n-countItem("^"..ingredient.."$")
    if short>0 then wanted=wanted+math.ceil(short/64) end
  end
  for rest in pairs(plan.remainders) do if countItem("^"..rest.."$")==0 then wanted=wanted+1 end end
  return wanted
end

local function freeSlots()
  local occupied,free={},0
  for _,stack in ipairs(inventory) do occupied[stack.slot]=true end
  for slot=0,35 do if not occupied[slot] then free=free+1 end end
  return free,occupied
end
crafting.freeSlots=freeSlots

-- Yielding: moves every carried copy of an item into the highest slots.
-- Called only while every copy is the bot's own, so crafted copies fill lower
-- slots and deposits, which take the lowest matching slot first, deliver them.
function crafting.parkOwn(item)
  for _=1,72 do
    local copies,holder={},{}
    for _,stack in ipairs(inventory) do
      holder[stack.slot]=stack.item
      if stack.item==item then copies[#copies+1]=stack.slot end
    end
    table.sort(copies)
    if #copies==0 or copies[1]>=36-#copies then return true end
    local lowest,top=copies[1],nil
    for slot=35,36-#copies,-1 do if holder[slot]~=item then top=slot; break end end
    if lowest<=8 then
      swapSlots(top,lowest)
    else
      swapSlots(lowest,8)
      waitTicks(2)
      swapSlots(top,8)
    end
    waitTicks(2)
  end
  return false
end

-- Yielding: collects one plan's ingredients from observed supplies, then
-- crafts the exact planned recipe until carrying `target`. The server may
-- consume only the planned allowance, so reserved items stay carried.
function crafting.plainCount(item)
  -- Reuse the inspected plain-stack counter. Custom copies cannot satisfy a
  -- reservation for plain working stock or reduce a required withdrawal.
  return mining.plainCount(item)
end

function crafting.make(item,target,plan,supplies,reserveInputs,ordinarySources,reserveFloor)
  local pattern="^"..item.."$"
  local function retained(ingredient)
    if reserveFloor then return reserveFloor(ingredient) end
    local n=storage.reserved(ingredient)
    if ordinarySources then n=math.max(n,storage.requestedOutstanding(ingredient,true,ordinarySources)) end
    return n
  end
  if reserveInputs then reserveInputs(plan.use) end
  if freeSlots()<crafting.slotsNeeded(item,plan) then return false,"need free inventory space" end
  local station=plan.table and findCraftingTable() or nil
  if plan.table and not station and crafting.ensureStation then station=crafting.ensureStation(supplies) end
  if plan.table and not station then return false,"need a crafting table" end
  for ingredient,n in pairs(plan.use) do
    if not tools.observe() then return false,"carried ingredient metadata is unavailable" end
    local plain=crafting.plainCount(ingredient)
    if plain==nil then return false,"carried ingredient metadata is unavailable" end
    local short=retained(ingredient)+n-plain
    local entry=supplies[ingredient]
    for _,chest in ipairs(entry and entry.chests or {}) do
      if short<=0 then break end
      if chest.count>0 then
        if ordinarySources then
          if eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)>23 and not approachContainer(chest.x,chest.y,chest.z) then
            return false,'cannot reach ordinary shared recipe ingredients'
          end
          local view,why=inspectBlock(chest.x,chest.y,chest.z)
          if not view or not view.items then return false,why or 'cannot inspect ordinary shared recipe ingredients' end
          for _,stack in ipairs(view.items) do
            if short<=0 then break end
            if stack.item==ingredient then
              if type(stack.custom)~='boolean' then return false,'ordinary recipe ingredient metadata is unavailable' end
              if stack.custom==false then
                local moved,why=storage.transfer(chest,ingredient,'withdraw',math.min(short,stack.count),stack.slot,nil,true)
                chest.count,entry.count,short=chest.count-moved,entry.count-moved,short-moved
                if why then return false,why end
              end
            end
          end
        else
        local moved=storage.transfer(chest,ingredient,"withdraw",math.min(short,chest.count))
        chest.count,entry.count,short=chest.count-moved,entry.count-moved,short-moved
        end
      end
    end
    if short>0 then return false,"cannot collect "..crafting.label(ingredient).." from shared storage" end
  end
  if plan.table and station and not approachCraftingTable(station) then return false,"cannot reach a crafting table" end
  local allowance={}
  for ingredient,n in pairs(plan.use) do allowance[ingredient]=n end
  for _=1,plan.batches do
    local have=countItem(pattern)
    if have>=target then return true end
    if not tools.observe() then return false,"carried ingredient metadata is unavailable" end
    for ingredient,n in pairs(allowance) do
      local plain=crafting.plainCount(ingredient)
      if plain==nil then return false,"carried ingredient metadata is unavailable" end
      if plain<retained(ingredient)+n then return false,"the plain ingredients do not cover the retained supplies" end
    end
    local before={}
    for ingredient in pairs(allowance) do before[ingredient]=countItem("^"..ingredient.."$") end
    local result,reason=craftRecipe(plan.recipe,item,allowance)
    if not result then return false,reason end
    if not waitUntil(function() return countItem(pattern)>have end,10) then
      return false,"crafting "..crafting.label(item).." was not confirmed"
    end
    for ingredient,count in pairs(before) do
      allowance[ingredient]=math.max(0,allowance[ingredient]-(count-countItem("^"..ingredient.."$")))
    end
    if reserveInputs then reserveInputs(allowance) end
    jobs.checkpoint({phase="crafting requested items",item=item})
  end
  if countItem(pattern)>=target then return true end
  return false,"crafting "..crafting.label(item).." stopped early"
end
-- Explicit container fixtures reuse shared supplies and the survival placer.
-- Their receipts live with the human request, separately from craft delivery.
local function requestedChestOrder(id)
  for _,request in ipairs(memory.get("requests") or {}) do if request.id==id then return request end end
end

local function saveRequestedChests(request)
  local requests=memory.get("requests") or {}
  for i,value in ipairs(requests) do if value.id==request.id then requests[i]=request; break end end
  memory.set("requests",requests)
end

local function syncRequestedChests(request)
  local saved=assert(requestedChestOrder(request.id))
  for _,field in ipairs({"chestPlan","chestBaseline","chestFetched","chestConsumed"}) do request[field]=saved[field] end
end

jobs.registerTransfer("requested_chest_supply",function(receipt,moved)
  local request=assert(requestedChestOrder(receipt.payload.id),"chest supply has no request")
  assert(receipt.direction=="withdraw" and receipt.item=="chest")
  request.chestFetched=receipt.payload.before+moved
  saveRequestedChests(request)
end)

function storage.resolveRequestedChestPlacement(pending)
  local request=assert(requestedChestOrder(pending.id),"chest placement has no request")
  local cell=assert(request.chestPlan and request.chestPlan.cells[pending.index],"chest placement has no cell")
  if cell.placed then jobs.intent(nil); return true end
  local view,reason=inspectBlock(cell.x,cell.y,cell.z)
  if not view then jobs.intent(nil); return false,reason end
  local carried=countItem("^chest$")
  local expected=pending.index%2==0 and 54 or 27
  if view.block=="chest" and view.items and #view.items==0 and view.containerSlots==expected and carried==cell.beforeHave-1 then
    cell.placed,cell.beforeHave=true,nil
    request.chestConsumed=(request.chestConsumed or 0)+1
    saveRequestedChests(request)
    jobs.intent(nil)
    return true
  end
  if view.block=="air" and carried==cell.beforeHave then
    cell.beforeHave=nil
    saveRequestedChests(request)
    jobs.intent(nil)
    return true
  end
  jobs.intent(nil)
  return false,"the chest placement's world/inventory receipt is ambiguous; preserving it without placing another"
end

local function plainChestInventory(item)
  item=item or "chest"
  local seen,reason=inspectInventory()
  if not seen or not seen.items then return nil,reason or "cannot inspect carried "..item end
  local total,all=0,0
  for _,stack in ipairs(seen.items) do
    if stack.item:gsub("^minecraft:","")==item then
      if type(stack.custom)~="boolean" then return nil,"carried "..item.." metadata is unavailable" end
      if not stack.custom then total=total+stack.count end
      all=all+stack.count
    end
  end
  return seen,nil,total,all
end

-- Yielding: withdraws ordinary finished `item` fixtures (default chests) from
-- the item's managed storage category before raw furnishing demand is
-- computed. Only plain stacks move, by exact container slot; custom items and
-- the human's mixed chests stay in place. Reservations stay in storage first.
-- Every active request receipt keeps its absolute carried target: its baseline
-- copies and any output made so far, plus a placement order's plain baseline.
-- `remaining[item]` grows by what furnishing cannot spend, so count-based
-- crafting afterwards makes only the true deficit.
--
-- The carried counts behind those floors are recorded in `furnish_stock` for
-- the furnishing `key` before anything moves. A reload mid-batch reuses them
-- while the receipts are unchanged, so chests furnishing already withdrew or
-- crafted are never mistaken for a request's own copies. Each confirmed plain
-- placement through `storage.placeFixture` retires one chest of the batch.
--
-- A storage chest that cannot be reached or read only removes its stock from
-- consideration: reservations it might hold stay on carried copies and the
-- shortfall is crafted. Missing item metadata and transfer failures still stop.
function storage.fixtures(remaining,key,item,ownedExpansion)
  item=item or "chest"
  key=key or item
  local want=remaining[item] or 0
  local s=memory.get("furnish_stock")
  if want<=0 then
    if s and s.key==key then memory.set("furnish_stock",nil) end
    return true
  end
  local seen,reason,plain,all=plainChestInventory(item)
  if not seen then return false,reason end
  -- Each mark is {baseline, still owed, plain baseline}; its target is base+owed.
  local marks,sig={},""
  for _,r in ipairs(memory.get("requests") or {}) do
    if r.status=="queued" or r.status=="working" or r.status=="blocked" then
      if r.kind=="place_chests" and item=="chest" and r.chestBaseline then
        local owed=r.count-(r.chestConsumed or 0)
        marks[#marks+1]={r.chestBaseline,owed,r.chestPlainBaseline or 0}
      end
      for _,o in ipairs(r.outputs or {}) do
        if o.item==item and o.craftTarget and not o.unsupported and (o.delivered or 0)<o.count then
          marks[#marks+1]={o.craftTarget-o.count+(o.planDelivered or 0),o.count-(o.delivered or 0)}
        end
      end
    end
  end
  for _,m in ipairs(marks) do sig=sig..m[1]..":"..m[2]..":"..tostring(m[3])..";" end
  if not (s and s.key==key and s.item==item and s.sig==sig) then
    s={key=key,item=item,sig=sig,all=all,plain=plain,left=want}
    memory.set("furnish_stock",s)
  end
  local floor,plainFloor,owned=0,0,0
  for _,m in ipairs(marks) do
    floor=math.max(floor,math.min(s.all,m[1]+m[2]))
    if m[3] then plainFloor=math.max(plainFloor,math.min(s.plain,m[3]+m[2])) end
    owned=owned+math.max(0,math.min(m[2],s.all-m[1]))
  end
  local held=math.min(plain,owned)
  local reserved=storage.reserved(item)
  local expansion=memory.get("storage_expansion")
  if ownedExpansion and item=="chest" and expansion and key==storage.capacityFixtureKey(expansion) then
    -- The expansion's own one-chest floor is available to this batch. Other
    -- requests/ingredients and workshop output keep their existing floors.
    reserved=math.max(0,reserved-1,storage.requestedOutstanding(item,true),storage.workshopReserved(item))
    local balance=memory.get("storage_balance")
    if balance and balance.item==item then reserved=math.max(reserved,balance.collected-balance.stored) end
  end
  local hold=math.max(0,reserved-held)
  local usable,moved,skipped=math.max(0,math.min(all-floor,plain-math.max(plainFloor,held))),0,0
  local category=storage.category(item)
  for _,chest in ipairs(category and (usable<want or hold>0) and storage.chests(category) or {}) do
    if usable+moved>=want and hold<=0 then break end
    local view
    if eyeDistance(chest.x+0.5,chest.y+0.5,chest.z+0.5)<=23 or approachContainer(chest.x,chest.y,chest.z) then
      view=inspectBlock(chest.x,chest.y,chest.z)
    end
    if not view or not view.items then
      skipped=skipped+1
    else
      for _,stack in ipairs(view.items) do
        if stack.item==item then
          if type(stack.custom)~="boolean" then return false,"stored "..item.." metadata is unavailable" end
          local take=0
          if not stack.custom then
            local keep=math.min(hold,stack.count)
            hold,take=hold-keep,math.max(0,math.min(want-usable-moved,stack.count-keep))
          end
          if take>0 then
            local got,error=storage.transfer(chest,item,"withdraw",take,stack.slot)
            moved=moved+got
            if error then return false,error end
          end
        end
      end
    end
  end
  local before=plain
  seen,reason,plain,all=plainChestInventory(item)
  if not seen then return false,reason end
  if plain<before+moved then return false,"stored "..item.." changed during withdrawal; preserving custom items" end
  if moved>0 then waitTicks(2) end
  -- Reservations the storage scan could not cover remain on carried copies.
  usable=math.max(0,usable+moved-hold)
  remaining[item]=want+all-usable
  log("furnishing reuses "..moved.." stored "..item.."; usable "..usable.."/"..want..", reserved "..reserved..", held "..held..
    ", receipt floor "..floor.."/plain "..plainFloor.." from "..s.all.."/"..s.plain..", kept carried "..(all-usable)..", unavailable sources "..skipped)
  return true
end

-- Yielding: a hotbar slot holding a plain carried `item` stack, swapping the
-- lowest plain stack up into a free or plain non-tool hotbar slot. Custom
-- stacks are never selected or displaced.
local function plainSlot(seen,item,usable)
  local source,used=nil,{}
  for _,stack in ipairs(seen.items) do
    used[stack.slot]=stack
    if stack.item:gsub("^minecraft:","")==item and stack.custom==false and (not usable or usable(stack)) and (not source or stack.slot<source.slot) then source=stack end
  end
  if not source then return nil,"need an ordinary "..item.."; preserving named or custom items" end
  if source.slot<9 then return source.slot end
  local target
  for slot=0,8 do if not used[slot] then target=slot; break end end
  if not target then
    for slot=8,0,-1 do
      local stack=used[slot]
      if stack and stack.custom==false and stack.maxDamage==0 then target=slot; break end
    end
  end
  if not target then return nil,"need one free hotbar slot to place the "..item.." safely" end
  swapSlots(source.slot,target)
  waitTicks(2)
  return target
end

function storage.capacityFixtureKey(pending)
  return "capacity "..pending.category.."@"..pending.x..","..pending.y..","..pending.z
end

-- Use the existing ordinary fixture allocation and receipt floors before
-- traveling to the new chest cell. Fetching never selects a custom stack.
function storage.capacityFixtures(pending)
  local key=storage.capacityFixtureKey(pending)
  local held=memory.get("furnish_stock")
  if held and held.key~=key and (held.left or 0)>0 then return nil,"earlier building work still owns its chest supplies" end
  local need={chest=1}
  local ok,why=storage.fixtures(need,key,"chest",true)
  if not ok then return nil,why end
  return need.chest
end

function storage.capacityFixtureSlot(pending)
  local seen,why,plain,total=plainChestInventory()
  if not seen then return nil,why end
  local held=memory.get("furnish_stock")
  if not held or held.key~=storage.capacityFixtureKey(pending) or total<(pending.chestTarget or math.huge) then
    return nil,"need an ordinary unreserved chest for the additional storage"
  end
  return plainSlot(seen,"chest")
end

function storage.finishCapacityFixture(pending)
  local held=memory.get("furnish_stock")
  if held and held.key==storage.capacityFixtureKey(pending) then memory.set("furnish_stock",nil) end
end

-- Yielding: places one building furniture cell. Chests come only from an
-- exact plain carried stack, so named or custom chests are never spent. A
-- placed chest retires one chest of the current `furnish_stock` batch.
function storage.placeFixture(site,cell)
  local slot
  if cell.item=="chest" then
    local seen=plainChestInventory()
    slot=seen and plainSlot(seen,"chest")
    if not slot then return false end
  end
  local placed=placeFurniture(site,cell.x,cell.y,cell.z,"^"..cell.item.."$",nil,nil,{slot=slot})
  local s=memory.get("furnish_stock")
  if placed and slot and s then
    s.left=s.left-1
    memory.set("furnish_stock",s.left>0 and s or nil)
  end
  return placed
end

-- Yielding: materials for repairing one building furniture cell with `make`
-- (the builder's absolute-count crafter). A chest uses the same receipt-safe
-- stock reuse as furnishing, so only the plain, unreserved deficit is crafted.
function storage.fixtureMaterials(cell,plan,make)
  local need={[cell.item]=1}
  if cell.item=="chest" then
    local ok,why=storage.fixtures(need,"repair "..cell.x..","..cell.y..","..cell.z)
    if not ok then return false,why end
  end
  return make(cell,plan,need[cell.item])
end

local function plainChestSlot(request)
  local seen,reason,total=plainChestInventory()
  if not seen then return nil,reason end
  if total<=request.chestPlainBaseline then return nil,"shared supplies did not provide a new ordinary chest; preserving carried custom and reserved items" end
  return plainSlot(seen,"chest")
end

local function fetchRequestedChests(request)
  local remaining=request.count-(request.chestConsumed or 0)
  local needed=remaining-math.max(0,countItem("^chest$")-request.chestBaseline)
  if needed<=0 then return true end
  local sources=storage.sources("stone")
  table.sort(sources,function(a,b) return (a.x-me.x)^2+(a.z-me.z)^2<(b.x-me.x)^2+(b.z-me.z)^2 end)
  for _,source in ipairs(sources) do
    if needed<=0 then break end
    if eyeDistance(source.x+0.5,source.y+0.5,source.z+0.5)>23 and not approachContainer(source.x,source.y,source.z) then return false,"cannot reach shared chest supplies" end
    local view,reason=inspectBlock(source.x,source.y,source.z)
    if not view or not view.items then return false,reason or "shared chest supplies are unreadable" end
    for _,stack in ipairs(view.items) do
      if stack.item=="chest" and needed>0 then
        if type(stack.custom)~="boolean" then return false,"shared chest item metadata is unavailable" end
        if not stack.custom then
          local moved,error=jobs.transfer("requested_chest_supply",source,"chest","withdraw",math.min(needed,stack.count),stack.slot,{id=request.id,before=request.chestFetched})
          syncRequestedChests(request)
          needed=needed-moved
          if error then return false,error end
        end
      end
    end
  end
  if needed>0 then return false,"need "..needed.." more existing plain chests in shared storage; no extra chests were crafted" end
  return true
end

local function requestedChestSite(request)
  local anchor=request.target
  if not anchor then return nil,"the requested chest location is unknown" end
  if not goTo(anchor.x,anchor.z,0.75,900,nil,anchor.y) then return nil,"cannot reach the requested room" end
  local x0,z0,y=math.floor(anchor.x),math.floor(anchor.z),math.floor(anchor.y)
  local site=Site.new()
  if not site:scan(x0-6,y-1,z0-6,x0+6,y+2,z0+6) then return nil,"cannot inspect the requested room" end
  local reference={x=anchor.x,z=anchor.z}
  if request.nearTable then
    local found
    for x=x0-4,x0+4 do for z=z0-4,z0+4 do
      if site:get(x,y,z)=="crafting_table" then
        local score=(x+0.5-anchor.x)^2+(z+0.5-anchor.z)^2
        if not found or score<found.score then found={x=x+0.5,z=z+0.5,score=score} end
      end
    end end
    if not found then return nil,"cannot find the crafting table in the requested room" end
    reference=found
  end
  local protected={}
  local function key(x,z) return x..","..z end
  local function empty(x,y,z)
    -- A successful Site scan stores air sparsely as nil.
    local block=site:get(x,y,z)
    return block==nil or block=="air"
  end
  for _,road in pairs(settlement.get().roads) do
    for _,node in ipairs(settlement.recordedRoadNodes(road)) do if math.abs(node.y+1-y)<=1 then protected[key(node.x,node.z)]=true end end
  end
  for _,entry in pairs(settlement.get().buildings) do
    local door=entry.entrance
    if door and math.abs(door.y-y)<=1 then
      for dx=-1,1 do for dz=-1,1 do protected[key(door.x+dx,door.z+dz)]=true end end
    end
  end
  local farms={memory.get("farm")}
  for _,farm in ipairs(memory.get("farm_plots") or {}) do farms[#farms+1]=farm end
  local function safe(x,z)
    if protected[key(x,z)] or not empty(x,y,z) or not empty(x,y+1,z) then return false end
    if (x+0.5-anchor.x)^2+(z+0.5-anchor.z)^2<2.25 then return false end
    for _,farm in ipairs(farms) do if farm and farm.floorY+1==y and x>=farm.x0 and x<=farm.x1 and z>=farm.z0 and z<=farm.z1 then return false end end
    local below=site:get(x,y-1,z)
    if not below or passableName(below) or below:match("_slab$") or below:match("_stairs$") then return false end
    for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
      local neighbor=site:get(x+d[1],y,z+d[2])
      if neighbor=="chest" or neighbor=="trapped_chest" or neighbor=="water" or neighbor=="lava" then return false end
    end
    return true
  end
  local candidates={}
  for x=x0-4,x0+4 do for z=z0-4,z0+4 do for _,d in ipairs({{1,0},{0,1}}) do
    if safe(x,z) and (request.count==1 or safe(x+d[1],z+d[2])) then
      for _,front in ipairs({1,-1}) do
        local sx=x+0.5+(request.count>1 and d[1]*0.5 or 0)-d[2]*front*2
        local sz=z+0.5+(request.count>1 and d[2]*0.5 or 0)+d[1]*front*2
        local fx,fz=math.floor(sx),math.floor(sz)
        local floor=site:get(fx,y-1,fz)
        local firstSupport=placementFrom(site,sx,y+EYE_HEIGHT,sz,x,y,z,nil,true,true)
        local secondSupport=request.count==1 or placementFrom(site,sx,y+EYE_HEIGHT,sz,x+d[1],y,z+d[2],nil,true,true)
        if floor and not passableName(floor) and not floor:match("_slab$") and not floor:match("_stairs$") and
            empty(fx,y,fz) and empty(fx,y+1,fz) and firstSupport and secondSupport then
          candidates[#candidates+1]={cells={{x=x,y=y,z=z}},stand={x=sx,y=y,z=sz},score=(x+0.5-reference.x)^2+(z+0.5-reference.z)^2}
          if request.count>1 then candidates[#candidates].cells[2]={x=x+d[1],y=y,z=z+d[2]} end
        end
      end
    end
  end end; coroutine.yield() end
  table.sort(candidates,function(a,b) return a.score<b.score end)
  local plan={cells={}}
  local used,stands={},{}
  local failedApproaches={}
  local failedCount=0
  for _,candidate in ipairs(candidates) do
    local take=math.min(#candidate.cells,request.count-#plan.cells)
    local clear=true
    for i=1,take do if used[key(candidate.cells[i].x,candidate.cells[i].z)] or stands[key(candidate.cells[i].x,candidate.cells[i].z)] then clear=false end end
    if used[key(math.floor(candidate.stand.x),math.floor(candidate.stand.z))] then clear=false end
    local approachKey=key(math.floor(candidate.stand.x),math.floor(candidate.stand.z))
    local reached=false
    if clear and not failedApproaches[approachKey] then
      reached=goTo(candidate.stand.x,candidate.stand.z,0.2,300,nil,y)
      if not reached then
        failedApproaches[approachKey]=true
        failedCount=failedCount+1
        if failedCount>=3 then return nil,"the nearby chest approaches are blocked; no chests were placed" end
      end
    end
    if reached then
      for i=1,take do
        local cell=candidate.cells[i]
        cell.stand=candidate.stand
        plan.cells[#plan.cells+1]=cell
        used[key(cell.x,cell.z)]=true
        for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do used[key(cell.x+d[1],cell.z+d[2])]=true end
      end
      stands[key(math.floor(candidate.stand.x),math.floor(candidate.stand.z))]=true
      if #plan.cells==request.count then return plan end
    end
  end
  return nil,"the requested room has insufficient empty supported chest sites with usable access"
end

function storage.placeRequestedChests(request)
  if request.chestBaseline==nil then
    local seen,reason,total=plainChestInventory()
    if not seen then return false,reason end
    request.chestBaseline=countItem("^chest$")
    request.chestPlainBaseline=total
    request.chestFetched,request.chestConsumed=0,0
    saveRequestedChests(request)
  end
  if not request.chestPlan then
    -- Prepare the whole small fixture before leaving shared storage.
    local supplied,reason=fetchRequestedChests(request)
    if not supplied then return false,reason end
    local plan,reason=requestedChestSite(request)
    if not plan then return false,reason end
    request.chestPlan=plan
    saveRequestedChests(request)
    jobs.checkpoint({phase="planning requested chests"})
  end
  local plan=request.chestPlan
  for i=1,#plan.cells do
    local cell=request.chestPlan.cells[i]
    if not cell.placed then
      local pending={kind="requested chest placement",id=request.id,index=i}
      if cell.beforeHave then
        local ok,reason=storage.resolveRequestedChestPlacement(pending)
        if not ok then return false,reason end
        syncRequestedChests(request)
        cell=request.chestPlan.cells[i]
      end
      if not cell.placed then
        local supplied,reason=fetchRequestedChests(request)
        if not supplied then return false,reason end
        local stand=cell.stand
        if not goTo(stand.x,stand.z,0.2,900,nil,stand.y) then return false,"cannot reach the chest placement's approach" end
        local slot,reason=plainChestSlot(request)
        if not slot then return false,reason end
        local site=Site.new()
        if not site:scan(cell.x-2,cell.y-1,cell.z-2,cell.x+2,cell.y+2,cell.z+2) then return false,"cannot recheck the chest cell" end
        local base,lid=site:get(cell.x,cell.y,cell.z),site:get(cell.x,cell.y+1,cell.z)
        if (base and base~="air") or (lid and lid~="air") then return false,"the chest cell or its lid clearance is occupied" end
        cell.beforeHave=countItem("^chest$")
        saveRequestedChests(request)
        jobs.intent(pending)
        placeAt(site,cell.x,cell.y,cell.z,"^chest$",{crouch=false,belowOnly=true,slot=slot})
        local ok,error=storage.resolveRequestedChestPlacement(pending)
        if not ok then return false,error end
        syncRequestedChests(request)
        cell=request.chestPlan.cells[i]
        if not cell.placed then return false,"could not place the chest from its reachable approach" end
        jobs.checkpoint({phase="placing requested chests",placed=i})
      end
    end
  end
  for i,cell in ipairs(request.chestPlan.cells) do
    local view,reason=inspectBlock(cell.x,cell.y,cell.z)
    local expected=i==request.count and i%2==1 and 27 or 54
    if not view or view.block~="chest" or view.containerSlots~=expected then return false,reason or "the chests have not joined into the requested usable container" end
  end
  if not goTo(request.target.x,request.target.z,0.75,600,nil,request.target.y) then return false,"the chests are placed, but access back to the requested room is not verified" end
  return true
end

settlement=settlement or {}

-- Nonexact building requests use observed terrain around the captured position
-- rather than eight directions at the speaker's height. One bounded scan finds
-- 7x7 windows (footprint and border) of natural ground at one height with open
-- headroom; unloaded or unknown columns never qualify. The nearest unprotected
-- windows reachable by Minecraft's PathFinder come first. settlement.reserve
-- still performs the authoritative survey.
local LevelSiteRadius,LevelSiteDrop,LevelSiteRise,LevelSiteHeadroom,LevelSitePaths=14,4,4,5,8
function settlement.levelSites(cx,cz,y,open,ground,limit,shape)
  local r=LevelSiteRadius+(shape and math.max(math.abs(shape.x0),math.abs(shape.x1),math.abs(shape.z0),math.abs(shape.z1)) or 3)
  local x0,z0,w=cx-r,cz-r,2*r+1
  local top,name,floor={},{},{}
  for bx=x0,x0+w-1,16 do
    for bz=z0,z0+w-1,16 do
      local found=regionBlocks(bx,y-LevelSiteDrop,bz,math.min(bx+15,x0+w-1),y+LevelSiteRise+LevelSiteHeadroom,math.min(bz+15,z0+w-1))
      for _,b in ipairs(found or {}) do
        local k=(b.x-x0)*w+b.z-z0
        if not open(b.block) and (top[k]==nil or b.y>top[k]) then top[k],name[k]=b.y,b.block end
      end
      coroutine.yield()
    end
  end
  for k,h in pairs(top) do
    if h<=y+LevelSiteRise and ground(name[k]) then floor[k]=h end
  end
  local function level(x,z)
    if shape and shape.origin and (x+.5-shape.origin.x)^2+(z+.5-shape.origin.z)^2>shape.range^2 then return nil end
    local h=floor[(x-x0)*w+z-z0]
    if not h then return nil end
    for dx=shape and shape.x0 or -3,shape and shape.x1 or 3 do
      for dz=shape and shape.z0 or -3,shape and shape.z1 or 3 do
        if floor[(x+dx-x0)*w+z+dz-z0]~=h then return nil end
      end
    end
    return h
  end
  -- Squared-distance buckets give nearest-first order without a large sort.
  local buckets,count={},0
  for x=cx-LevelSiteRadius,cx+LevelSiteRadius do
    for z=cz-LevelSiteRadius,cz+LevelSiteRadius do
      local h=level(x,z)
      if h then
        local d=(x-cx)*(x-cx)+(z-cz)*(z-cz)
        buckets[d]=buckets[d] or {}
        table.insert(buckets[d],{x=x,z=z,y=h,d=d})
        count=count+1
      end
    end
    coroutine.yield()
  end
  local out,paths={},0
  for d=0,2*LevelSiteRadius*LevelSiteRadius do
    for _,s in ipairs(buckets[d] or {}) do
      if #out>=(limit or 4) or paths>=LevelSitePaths then break end
      if not settlement.protected({x0=s.x+(shape and shape.x0 or -2),x1=s.x+(shape and shape.x1 or 2),z0=s.z+(shape and shape.z0 or -2),z1=s.z+(shape and shape.z1 or 2)}) then
        paths=paths+1
        local path=minecraftPath(s.x+0.5,s.z+0.5,1.5,nil,s.y+1)
        if path and path.reached then out[#out+1]=s end
      end
      coroutine.yield()
    end
  end
  log("building site survey near "..cx..","..y..","..cz..": "..count.." level windows, "..paths.." path checks, "..#out.." reachable")
  return out
end

-- A destination beyond the home survey range branches from the recorded road
-- network. The source is a lane tile of a completed road whose chain of
-- recorded sources reaches the home entrance; nearby buildings, unrecorded
-- slabs and roads starting elsewhere never qualify. The nearest candidates are
-- confirmed in the world and by Minecraft's PathFinder, and the choice is kept
-- until the road record that stores it exists.
local RoadSourceRange,RoadSourceRise,RoadSourceChecks=24,8,4
function settlement.connectedRoadSource(value,destination,home,target)
  local function connected(road,depth)
    if not road or road.state~="complete" or depth>8 then return false end
    if road.sourceRoad then return connected(value.roads[road.sourceRoad],depth+1) end
    local s=road.source
    return s~=nil and s.x==home.x and s.y==home.y and s.z==home.z
  end
  local saved=memory.get("road_source_choice")
  if saved and saved.destination==destination and saved.target.x==target.x and saved.target.y==target.y and
      saved.target.z==target.z and connected(value.roads[saved.road],0) then return saved.source,saved.road end
  local ids={}
  for id,road in pairs(value.roads) do if connected(road,0) then ids[#ids+1]=id end end
  table.sort(ids)
  local buckets,seen,count={},{},0
  for _,id in ipairs(ids) do
    local road=value.roads[id]
    -- Retained tiles from an older alignment need not touch the current lanes.
    local lanes={route=road.route,shoulder=road.shoulder,block=road.block,steps=road.steps}
    for i,n in ipairs(settlement.recordedRoadNodes(lanes)) do
      local key=n.x..","..n.y..","..n.z
      local dx,dz=n.x-target.x,n.z-target.z
      if not seen[key] and math.abs(dx)<=RoadSourceRange and math.abs(dz)<=RoadSourceRange and
          math.abs(n.y+1-target.y)<=RoadSourceRise then
        seen[key]=true
        local d=dx*dx+dz*dz
        buckets[d]=buckets[d] or {}
        table.insert(buckets[d],{node=n,road=id})
        count=count+1
      end
      if i%64==0 then coroutine.yield() end
    end
    coroutine.yield()
  end
  if count==0 then
    log("road source for "..destination..": "..#ids.." connected roads, none within the local survey range")
    return nil,"no completed road connected to home comes within the local survey range of the destination"
  end
  if distanceTo(target.x+0.5,target.z+0.5)>24 and not goTo(target.x+0.5,target.z+0.5,2,600) then
    return nil,"cannot reach the destination to choose its road connection"
  end
  local checks=0
  for d=0,2*RoadSourceRange*RoadSourceRange do
    for _,c in ipairs(buckets[d] or {}) do
      if checks>=RoadSourceChecks then break end
      checks=checks+1
      local n=c.node
      local ground,body,head=inspectBlock(n.x,n.y,n.z),inspectBlock(n.x,n.y+1,n.z),inspectBlock(n.x,n.y+2,n.z)
      local surface=ground and ground.block==n.block and (not n.block:match("_slab$") or
        ground.slabType==(n.double and "double" or "bottom") and not ground.waterlogged)
      if surface and body and head and passableName(body.block) and passableName(head.block) then
        local path=minecraftPath(n.x+0.5,n.z+0.5,1,nil,n.y+1)
        if path and path.reached then
          local source={x=n.x,y=n.y+1,z=n.z}
          memory.set("road_source_choice",{destination=destination,target=target,source=source,road=c.road})
          log("road source for "..destination..": "..c.road.." tile "..n.x..","..n.y..","..n.z.." after "..checks.." checks of "..count)
          return source,c.road
        end
      end
      coroutine.yield()
    end
    if checks>=RoadSourceChecks then break end
  end
  log("road source for "..destination..": "..checks.." of "..count.." connected road tiles checked, none observed intact and reachable")
  return nil,"no nearby tile of the road network connected to home is intact and reachable"
end

-- Levelling replaces each lower cell with dirt and raises this road's record.
-- A cell that is also a tile of another recorded road would lose that road's
-- surface and leave its record a block too high, so the whole grade, saved or
-- not yet planned, is refused before anything is saved, fetched or mined.
-- The exception is another road's recorded step one block below the floor:
-- an observed dry full slab already reaches the floor's walking height, so it
-- is kept at its height in both records, never graded. It must stay within a
-- half step of every neighbouring tile of this road once levelled. Returns
-- the blocker, or nil and the set of kept cells.
function settlement.gradeBlocker(road,floor)
  local cells,height={},{}
  local nodes=settlement.recordedRoadNodes(road)
  for _,n in ipairs(nodes) do
    if n.y<floor then cells[#cells+1]=n end
    height[n.x..","..n.z]=math.max(n.y,floor)
  end
  for _,cell in pairs(road.grade or {}) do cells[#cells+1]=cell end
  if #cells==0 then return nil,{} end
  local shared,steps,count={},{},0
  for _,other in pairs(settlement.get().roads) do if other.id~=road.id then
    for _,n in ipairs(settlement.recordedRoadNodes(other)) do
      local key=n.x..","..n.y..","..n.z
      shared[key]=other.id
      if n.double then steps[key]=true end
      count=count+1
      if count%256==0 then coroutine.yield() end
    end
    coroutine.yield()
  end end
  local kept={}
  for _,cell in ipairs(cells) do
    local key=cell.x..","..cell.y..","..cell.z
    local owner=shared[key]
    if owner and not kept[key] then
      local seen
      if steps[key] and cell.y==floor-1 and not (road.grade and road.grade[key]) then
        if distanceTo(cell.x,cell.z)>20 and not goTo(cell.x+0.5,cell.z+0.5,3,1200) then return "cannot approach the shared road step" end
        local reason
        seen,reason=inspectBlock(cell.x,cell.y,cell.z)
        if not seen then return reason end
      end
      if not seen or seen.block~=cell.block or seen.slabType~="double" or seen.waterlogged~=false then
        log("road grade for "..road.id..": "..key.." belongs to "..owner)
        return "levelling the road would replace another road's tile at "..cell.x..", "..cell.z.."; preserving it"
      end
      kept[key]=true
      height[cell.x..","..cell.z]=cell.y
    end
  end
  for _,n in ipairs(cells) do
    if floor-n.y>1 then return "the road needs more than one block of grading at "..n.x..", "..n.z end
  end
  -- A levelled neighbour becomes a full slab when it rises to a higher tile,
  -- which would leave a full block between it and the kept step.
  local function at(x,z) return height[x..","..z] end
  for key in pairs(kept) do
    local x,y,z=key:match("^(-?%d+),(-?%d+),(-?%d+)$")
    x,y,z=tonumber(x),tonumber(y),tonumber(z)
    for _,d in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do
      local nx,nz=x+d[1],z+d[2]
      local h=at(nx,nz)
      local raised=h==floor and (steps[nx..","..h..","..nz] or road.steps and road.steps[nx..","..h..","..nz])
      for _,e in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do if h==floor and at(nx+e[1],nz+e[2])==floor+1 then raised=true end end
      if h and h>y and (h>floor or raised) then
        log("road grade for "..road.id..": kept step "..key.." is a full block below "..nx..","..h..","..nz)
        return "the shared road step at "..x..", "..z.." would be a full block below this road; preserving it"
      end
    end
  end
  return nil,kept
end

-- Structural blocks are separate from wood used for doors, furniture and scaffolds.
function settlement.buildingMaterials(site,plan)
  local needed=0
  for _,cell in ipairs(houseCells(plan)) do if not site:solid(cell.x,cell.y,cell.z) then needed=needed+1 end end
  local shell=plan.material or plan.planks
  if shell~=plan.planks then
    local missing=math.max(0,needed-countItem('^'..shell..'$'))
    if missing>0 then storage.fetch(storage.category(shell),'^'..shell..'$',missing) end
    if countItem('^'..shell..'$')<needed then return false,'need '..math.max(0,needed-countItem('^'..shell..'$'))..' more shared '..shell..' for the building' end
  end
  local door=site:get(plan.doorX,plan.floorY+1,plan.doorZ)
  if not (door and door:match('_door$')) and countItem('^'..plan.door..'$')==0 then storage.fetch('wood','^'..plan.door..'$',1) end
  local makeDoor=not (door and door:match('_door$')) and countItem('^'..plan.door..'$')==0
  local planks=(shell==plan.planks and needed or 0)+(makeDoor and 6 or 0)+(countItem('^dirt$')<3 and 3 or 0)
  local missing=math.max(0,planks-countItem('^'..plan.planks..'$'))
  if missing>0 then storage.fetch('wood','^'..plan.planks..'$',missing) end
  missing=math.max(0,planks-countItem('^'..plan.planks..'$'))
  if missing>0 then
    storage.fetch('wood','^'..plan.log..'$',math.max(0,math.ceil(missing/4)-countItem('^'..plan.log..'$')))
    while countItem('^'..plan.planks..'$')<planks do
      local before=countItem('^'..plan.planks..'$')
      craftItem(plan.planks,planks)
      if countItem('^'..plan.planks..'$')<=before then return false,'need shared wood for the door and scaffolds' end
    end
  end
  if makeDoor and not craftItem(plan.door,1) then return false,'cannot craft the building door' end
  return true
end

-- Recover explicit material/location constraints from retained accepted orders too.
-- The normal action's existing item arguments carry material IDs, not a new stage.
function settlement.buildSpec(chat,details)
  local text=(chat.text or ''):lower()
  local strict=chat.target~=nil or text:match('%f[%a]here%f[%A]')~=nil
  local supported={cobblestone=true,stone=true,stone_bricks=true,bricks=true,cobbled_deepslate=true,deepslate=true,deepslate_bricks=true}
  for _,wood in ipairs({'oak','spruce','birch','jungle','acacia','dark_oak','mangrove','cherry','bamboo','crimson','warped'}) do supported[wood..'_planks']=true end
  local material
  local requested=text:match('made of%s+([%a_ ]+)')
  for _,part in ipairs({'house','home','building','shed','warehouse','storeroom','walls','roof','shell'}) do
    requested=requested or text:match('%f[%a]'..part..'%s+out of%s+([%a_ ]+)')
  end
  if requested then
    local best
    for id in pairs(supported) do
      local name=id:gsub('_',' ')
      if requested:sub(1,#name)==name and not requested:sub(#name+1,#name+1):match('[%a_]') and (not best or #name>#best) then best=name; material=id end
    end
    if not material then return nil,'I cannot build with that structural material yet; I have kept your requested material instead of substituting wood.' end
  end
  local items=type(details)=='table' and details.items or {}
  for _,entry in ipairs(items) do
    local id=type(entry)=='table' and type(entry.item)=='string' and shortId(entry.item)
    if id and supported[id] then
      if material and material~=id then return nil,'The interpreted building material disagrees with your request; no blocks were placed.' end
      material=id
    end
  end
  return {material=material,strict=strict}
end

-- Survival uses observed equipment and ordinary held-item/player interactions.
-- It runs at the same safe checkpoints as crafting and construction.
survival = {nextPoll=0,nextCare=0,pending=nil,active=false,expired={}}
local ARMOR_SLOTS={head="helmet",chest="chestplate",legs="leggings",feet="boots"}

function survival.observe(view)
  if not view or not view.ok or not view.equipment then return end
  view.at=tick
  survival.view=view
  local equipment={}
  for slot,item in pairs(view.equipment) do
    equipment[slot]={item=item.item,count=item.count,damage=item.damage,maxDamage=item.maxDamage,custom=item.custom}
  end
  memory.set("survival_state",{at=tick,health=view.health,food=view.food,equipment=equipment,
    hostileCount=#(view.hostiles or {}),dimension=view.dimension,phase=survival.phase})
end

function survival.onQuery(id,result)
  for i,expired in ipairs(survival.expired) do
    if id==expired then table.remove(survival.expired,i); return true end
  end
  if id~=survival.pending then return false end
  survival.pending=nil
  survival.observe(result)
  return true
end

function survival.poll()
  if not query.survival then return end
  if survival.pending and tick-(survival.pendingAt or tick)>=100 then
    survival.expired[#survival.expired+1]=survival.pending
    if #survival.expired>16 then table.remove(survival.expired,1) end
    survival.pending=nil
  end
  local record=memory.get("__job")
  local moving=survival.active or tasks.current() and not jobs.paused and record and
    (record.phase=="moving" or record.phase=="Minecraft pathfinding")
  -- Travel can enter a creeper's fuse range inside the ordinary one-second
  -- observation interval. Shorten only successful travel/emergency polling;
  -- leave idle cadence, the one-pending limit and failed-queue backoff intact.
  if moving and survival.pendingAt and survival.nextPoll==survival.pendingAt+20 then
    survival.nextPoll=survival.pendingAt+5
  end
  if survival.pending or tick<survival.nextPoll then return end
  -- An unavailable shared queue must not abort chat handling or task stepping.
  survival.nextPoll=tick+(moving and 5 or 20)
  local ok,id=pcall(query.survival)
  if ok then survival.pending,survival.pendingAt=id,tick
  else survival.nextPoll=tick+100; log("survival observation delayed: "..tostring(id)) end
end

function survival.refresh()
  local view,reason=inspectSurvival()
  survival.observe(view)
  return view,reason
end

local function survivalHotbar(stack)
  if stack.slot>=9 then
    -- Swapping preserves the displaced working item and all its NBT.
    swapSlots(stack.slot,8)
    waitTicks(2)
    return 8
  end
  return stack.slot
end

function survival.weapon()
  tools.observe()
  local best,score
  for _,stack in ipairs(inventory) do
    local tier,kind=tools.parse(stack.item)
    if (kind=="sword" or kind=="axe") and tools.carriedCondition(stack)=="healthy" and storage.requestedOutstanding(stack.item,true)==0 then
      local rank=({netherite=6,diamond=5,iron=4,stone=3,golden=2,wooden=1})[tier] or 0
      rank=rank+(kind=="sword" and 10 or 0)
      if not score or rank>score then best,score=stack,rank end
    end
  end
  if not best then return nil,"need a healthy sword or axe" end
  local slot=survivalHotbar(best)
  selectSlot(slot)
  waitTicks(1)
  memory.set("survival_weapon",best.item)
  return best.item
end

local function carriedFood(deficit,healing)
  local chosen,score,total,counts=nil,nil,0,{}
  for _,item in ipairs(SURVIVAL_FOOD) do
    for _,stack in ipairs(inventory) do
      local meta=tools.carried(stack)
      if stack.item==item and meta and not meta.custom and storage.requestedOutstanding(item,true)==0 and (meta.nutrition or 0)>0 then
        counts[item]=(counts[item] or 0)+stack.count
        total=total+stack.count
        if not deficit or meta.nutrition<=deficit or healing then
          local rank=deficit and math.abs(deficit-meta.nutrition) or -stack.count
          if not score or rank<score then chosen,score=stack,rank end
        end
      end
    end
  end
  return chosen,total,counts
end

function survival.eat()
  local view,reason=survival.refresh()
  if not view then return false,reason end
  if view.food>=20 then return true end
  tools.observe()
  local food,total=carriedFood(20-view.food,view.health<view.maxHealth and view.food<18)
  if not food and total>0 then return true end
  if not food then return false,"need usable food to recover" end
  local slot=survivalHotbar(food)
  selectSlot(slot); waitTicks(1)
  local used; used,reason=useHeldItem(slot,food.item)
  if not used then return false,reason end
  local before=view.food
  for _=1,45 do
    selectSlot(slot)
    coroutine.yield()
    if tick%5==0 then
      view,reason=survival.refresh()
      if not view then return false,reason end
      if not view.usingItem then
        if view.food>before then memory.set("survival_blocker",nil); return true end
        return false,"food use did not restore hunger"
      end
    end
  end
  releaseHeldItem()
  return false,"eating did not finish"
end

local function safeArmor(item)
  return item and (item.count or 0)>0 and type(item.damage)=="number" and type(item.maxDamage)=="number" and
    item.maxDamage-item.damage>math.max(tools.wornUses,item.maxDamage*tools.wornFraction)
end

local function carriedArmor(wanted)
  for _,stack in ipairs(inventory) do
    if stack.item==wanted and tools.carriedCondition(stack)=="healthy" then return stack end
  end
end

local function takeArmorBatch(chest,view,contents,wanted)
  -- We are already at this container. Stage the useful missing kit before
  -- leaving, while retaining output reservations and actual inventory capacity.
  tools.observe()
  -- Acquire this iteration's piece first. Filling the last slots with later
  -- pieces could prevent reaching the one we are currently trying to equip.
  if storage.requestedOutstanding(wanted,true)>0 then return end
  for _,stack in ipairs(contents and contents.items or {}) do
    if stack.item==wanted and tools.condition(stack)=="healthy" and not stack.custom then
      storage.transfer(chest,wanted,"withdraw",1,stack.slot)
      tools.observe()
      break
    end
  end
  if not carriedArmor(wanted) then return end
  for slot,part in pairs(ARMOR_SLOTS) do
    local worn,wanted=view.equipment[slot],"iron_"..part
    if not safeArmor(worn) and not (worn and (worn.count or 0)>0 and worn.custom) and
        storage.requestedOutstanding(wanted,true)==0 and not carriedArmor(wanted) then
      for _,stack in ipairs(contents and contents.items or {}) do
        if stack.item==wanted and tools.condition(stack)=="healthy" and not stack.custom then
          storage.transfer(chest,wanted,"withdraw",1,stack.slot)
          tools.observe()
          break
        end
      end
    end
  end
end

function survival.prepare()
  local view,reason=survival.refresh()
  if not view then return false,reason end
  local armorSource
  tools.observe()
  local carried,remaining={},{}
  for slot,part in pairs(ARMOR_SLOTS) do
    local list=carriedArmor("iron_"..part) and carried or remaining
    list[#list+1]={slot=slot,part=part}
  end
  -- Carried equipment frees its occupied inventory slot when worn. Do this
  -- first on recovery too; Lua table iteration order may differ after reload.
  for _,part in ipairs(remaining) do carried[#carried+1]=part end
  for _,entry in ipairs(carried) do
    local slot,part=entry.slot,entry.part
    local worn=view.equipment[slot]
    if not safeArmor(worn) then
      -- Never replace a custom piece or guess that unknown durability is safe.
      if worn and (worn.count or 0)>0 and worn.custom then return false,"my "..part.." needs replacement; I have kept the custom piece" end
      local wanted="iron_"..part
      if storage.requestedOutstanding(wanted,true)>0 then
        return false,"the "..part.." is reserved for an unfinished crafting delivery"
      end
      tools.observe()
      local chosen=carriedArmor(wanted)
      if not chosen then
        local sources,seen={},{}
        local function add(chest)
          local key=chest.x..","..chest.y..","..chest.z
          if not seen[key] then sources[#sources+1]=chest; seen[key]=true end
        end
        if armorSource then add(armorSource) end
        for _,category in ipairs({"tools","inbox"}) do
          for _,chest in ipairs(storage.sources(category)) do add(chest) end
        end
        for _,chest in ipairs(sources) do
          if approachContainer(chest.x,chest.y,chest.z) then
            takeArmorBatch(chest,view,inspectBlock(chest.x,chest.y,chest.z),wanted)
          end
          tools.observe()
          chosen=carriedArmor(wanted)
          if chosen then armorSource=chest; break end
        end
      end
      if not chosen then return false,"need a healthy shared "..wanted:gsub("_"," ") end
      local hotbar=survivalHotbar(chosen)
      selectSlot(hotbar); waitTicks(1)
      local used; used,reason=useHeldItem(hotbar,wanted)
      if not used then return false,reason end
      view,reason=survival.refresh()
      if not view or view.equipment[slot].item~=wanted or not safeArmor(view.equipment[slot]) then
        return false,reason or ("the "..part.." did not equip")
      end
    end
    jobs.checkpoint({phase="equipping survival armor",slot=slot})
  end
  local weapon=survival.weapon()
  if not weapon or not weapon:match("_sword$") then
    local ok; ok,reason=tools.fetchHealthy("sword",function(item) return storage.requestedOutstanding(item,true)==0 end)
    if not ok and not weapon then return false,reason or "need a healthy shared sword" end
    weapon,reason=survival.weapon()
    if not weapon then return false,reason end
  end
  tools.observe()
  local food,total,meals=carriedFood()
  if total<8 then
    for _,item in ipairs(SURVIVAL_FOOD) do
      if storage.requestedOutstanding(item,true)==0 then
        storage.fetch("food","^"..item.."$",8-total)
        tools.observe()
        food,total,meals=carriedFood()
        if total>=8 then break end
      end
    end
  end
  if total<8 then return false,"need eight meals in shared Food storage" end
  local reserved,remaining={},8
  for _,item in ipairs(SURVIVAL_FOOD) do
    local count=math.min(meals[item] or 0,remaining)
    if count>0 then reserved[item]=count; remaining=remaining-count end
  end
  memory.set("survival_food",reserved)
  weapon,reason=survival.weapon()
  if not weapon then return false,reason end
  local equipped=survival.refresh()
  if not equipped then return false,"cannot verify my equipped armor" end
  for slot in pairs(ARMOR_SLOTS) do
    if not safeArmor(equipped.equipment[slot]) then return false,"my equipped armor is incomplete or worn" end
  end
  memory.set("survival_prepared",{at=tick,weapon=weapon,food=food.item})
  memory.set("survival_blocker",nil)
  return true
end

local hostileRetry={}
local function deferHostile(enemy,health)
  hostileRetry[enemy.id]={untilAt=tick+100,health=health,hidden=not enemy.visible,
    x=enemy.x,y=enemy.y,z=enemy.z}
end

function survival.threat(view)
  if not view or tick-(view.at or 0)>60 then return nil end
  local observed={}
  for _,enemy in ipairs(view.hostiles or {}) do observed[enemy.id]=true end
  for id,blocked in pairs(hostileRetry) do
    if not observed[id] or (tick>=blocked.untilAt and not blocked.hidden) then hostileRetry[id]=nil end
  end
  for _,enemy in ipairs(view.hostiles or {}) do
    local blocked=hostileRetry[enemy.id]
    local passive=enemy.neutral or enemy.type=="enderman" or enemy.type=="zombified_piglin" or enemy.type=="piglin"
    -- A sealed, stationary target is not a fresh emergency every five seconds.
    -- Reconsider when it moves, becomes visible or actually damages us. Keep
    -- the short retry for visible threats and forget entities no longer observed.
    local unchangedHidden=blocked and blocked.hidden and not enemy.visible and
      (enemy.x-blocked.x)^2+(enemy.y-blocked.y)^2+(enemy.z-blocked.z)^2<=4
    local cooling=blocked and (tick<blocked.untilAt or unchangedHidden) and
      view.health>=blocked.health and not (enemy.visible and (enemy.distance<=3 or blocked.hidden))
    if not cooling and (enemy.target==me.id or (enemy.visible and enemy.distance<=6 and not passive)) then return enemy end
  end
end

function survival.needsSupplies()
  if not memory.get("survival_prepared") then return false end
  local food=memory.get("survival_food")
  local total=0
  if type(food)=="table" then
    for _,stack in ipairs(inventory) do
      local meta=tools.carried(stack)
      if food[stack.item] and meta and not meta.custom and (meta.nutrition or 0)>0 and
          storage.requestedOutstanding(stack.item,true)==0 then total=total+stack.count end
    end
  elseif type(food)=="string" then total=countItem("^"..food.."$") end
  if total<4 then return true end
  local weapon=memory.get("survival_weapon")
  local healthy=false
  for _,stack in ipairs(inventory) do
    if stack.item==weapon and tools.carriedCondition(stack)=="healthy" then healthy=true end
  end
  if not healthy then return true end
  local view=survival.view
  if view and tick-view.at<=60 then
    for slot in pairs(ARMOR_SLOTS) do if not safeArmor(view.equipment[slot]) then return true end end
  end
  return false
end

local function retreatFrom(enemy,deadline)
  local dx,dz=me.x-enemy.x,me.z-enemy.z
  local length=math.max(0.1,math.sqrt(dx*dx+dz*dz))
  if length<0.5 then dx,dz,length=1,0,1 end
  for _,side in ipairs({0,4,-4}) do
    if tick>=deadline then return false,"the retreat search ran out of time" end
    local x,z=me.x+dx/length*8-dz/length*side,me.z+dz/length*8+dx/length*side
    if goTo(x,z,1,math.min(120,deadline-tick)) then return true end
  end
  return false
end

-- Retreat still uses ordinary walking. A pursuing melee mob can catch the
-- player during a leg, so take an available charged defensive swing at safe
-- movement checkpoints instead of fleeing with a healthy sword unused.
function survival.counterstrike()
  local view=survival.view
  if not view or tick-(view.at or 0)>20 or (view.attackCharge or 0)<0.9 then return end
  local enemy=survival.threat(view)
  if not enemy or not enemy.visible or enemy.distance>2.5 or enemy.attackable==false or enemy.type=="creeper" then return end
  if not survival.weapon() then return end
  lookAt(enemy.x,enemy.y+1,enemy.z)
  local hit=attackHostile(enemy.id)
  if hit and hit.performed then
    memory.set("survival_attacks",(memory.get("survival_attacks") or 0)+1)
    -- Polling refreshes the real vanilla cooldown; do not reuse a stale charge.
    view.attackCharge=0
  end
end

function survival.needsCare()
  local view=survival.view
  return view and tick-(view.at or 0)<=60 and tick>=survival.nextCare and view.food<18 and
    (view.food<=16 or view.health<view.maxHealth)
end

function survival.guard()
  if not query.survival then return end
  if survival.active then survival.counterstrike(); return end
  -- Coming, following or waiting does not disable immediate self-preservation.
  -- The guard retains the requested mode and yields back to its existing job.
  local view=survival.view
  local enemy=survival.threat(view)
  local record=memory.get("__job")
  -- Finish owned scaffolds and excavations before defensive travel can leave them.
  if record and (next(record.temporary or {}) or next(record.excavations or {})) then return end
  if not enemy and not survival.needsCare() then return end
  if not enemy then memory.set("survival_care_attempts",(memory.get("survival_care_attempts") or 0)+1) end
  survival.active=true
  local deadline=tick+600
  while tick<deadline do
    view=survival.refresh()
    if not view then break end
    enemy=survival.threat(view)
    jobs.checkpoint({phase=enemy and "responding to a hostile mob" or "recovering food and health"})
    if enemy then
      local nearby=0
      for _,mob in ipairs(view.hostiles or {}) do
        if mob.distance<=8 and (mob.target==me.id or (mob.visible and not mob.neutral)) then nearby=nearby+1 end
      end
      local ranged=enemy.type=="skeleton" or enemy.type=="witch"
      local dangerous=view.health<=8 or view.food<=6 or enemy.attackable==false or enemy.type=="creeper" or ranged or nearby>2
      local weapon=not dangerous and survival.weapon()
      if dangerous or not weapon then
        survival.phase="retreating from "..enemy.type
        status(survival.phase)
        memory.set("survival_retreats",(memory.get("survival_retreats") or 0)+1)
        local escaped,why=retreatFrom(enemy,deadline)
        if not escaped then
          memory.set("survival_blocker",{reason=why or "a hostile mob is nearby and I cannot find a safe retreat",at=tick})
          deferHostile(enemy,view.health)
          status("blocked: "..(why or "no safe walking retreat from the hostile mob"))
          break
        end
        local after=survival.refresh()
        local stillNearby,observedEnemy=false,nil
        for _,mob in ipairs(after and after.hostiles or {}) do
          if mob.id==enemy.id then
            observedEnemy=mob
            stillNearby=mob.visible and (mob.distance<=6 or ranged and mob.target==me.id)
            break
          end
        end
        if not stillNearby then
          deferHostile(observedEnemy or enemy,after and after.health or view.health)
          break
        end
      elseif enemy.distance>2.5 or not enemy.visible then
        survival.phase="moving into reach of "..enemy.type:gsub("_"," ")
        local reached=goTo(enemy.x,enemy.z,2.3,100,nil,enemy.y)
        local after=reached and survival.refresh()
        local stillHidden=false
        for _,mob in ipairs(after and after.hostiles or {}) do
          if mob.id==enemy.id and not mob.visible then stillHidden=true; break end
        end
        if not reached or stillHidden then
          memory.set("survival_blocker",{reason="no reachable melee approach to the hostile mob",at=tick})
          retreatFrom(enemy,deadline)
          deferHostile(enemy,view.health)
          break
        end
      else
        survival.phase="defending against "..enemy.type
        lookAt(enemy.x,enemy.y+1,enemy.z)
        local hit,reason=attackHostile(enemy.id)
        if hit and hit.performed then memory.set("survival_attacks",(memory.get("survival_attacks") or 0)+1) end
        if not hit then
          memory.set("survival_blocker",{reason=reason,at=tick})
          retreatFrom(enemy,deadline)
          deferHostile(enemy,view.health)
          break
        end
        waitTicks(3)
      end
    else
      -- Natural regeneration continues while the real job proceeds. A checkpoint
      -- never waits hundreds of ticks for healing or repeatedly asks for absent food.
      survival.nextCare=tick+100
      if view.food<=16 or (view.health<view.maxHealth and view.food<18) then
        survival.phase="eating to recover"
        local ok,reason=survival.eat()
        if not ok then memory.set("survival_blocker",{reason=reason,at=tick}) end
      else memory.set("survival_blocker",nil) end
      break
    end
  end
  survival.phase=nil
  survival.active=false
end

-- This transient protection helper stays with the mining skills: build.lua is
-- already close to its existing source-size limit. The normal build chunk
-- subsequently fills the same settlement table; no extra module is loaded.
settlement=settlement or {}
local PROTECTION_ROWS_PER_YIELD=96
local function protectionOverlap(a,b,margin)
  return a.x0<=b.x1+margin and a.x1>=b.x0-margin and a.z0<=b.z1+margin and a.z1>=b.z0-margin
end
local function eachProtectionRow(route,fallback,visit)
  for row in (route or ""):gmatch("[^;]+") do
    local x,y,z,block=row:match("^(-?%d+),(-?%d+),(-?%d+),?([%w_]*)$")
    assert(x and y and z,"invalid road tile")
    visit(tonumber(x),tonumber(y),tonumber(z),block~="" and block or assert(fallback))
  end
end

-- A transient per-survey lookup. Decode each road once, preserving the
-- inherited building/road/cane/farm margins and except semantics. Plain data
-- only; never persist it. Refresh when beginning another survey or operation.
function settlement.protection(registry,except,bounds)
  registry=registry or settlement.get()
  local lookup={kind="protection",registry=registry,except=except,margin=except and 0 or 1,
    bounds=bounds,buildings={},roads={},cane={},farms={}}
  for id,entry in pairs(registry.buildings) do
    if id~=except then lookup.buildings[#lookup.buildings+1]=assert(entry.footprint,"building has no footprint") end
  end
  local m,rows=lookup.margin,0
  local function keep(x,_,z)
    if not bounds or (x>=bounds.x0-m and x<=bounds.x1+m and z>=bounds.z0-m and z<=bounds.z1+m) then
      local column=lookup.roads[x]
      if not column then column={};lookup.roads[x]=column end
      column[z]=true
    end
    rows=rows+1
    if rows%PROTECTION_ROWS_PER_YIELD==0 and coroutine.isyieldable() then coroutine.yield() end
  end
  for _,road in pairs(registry.roads) do
    eachProtectionRow(road.route,road.block,keep)
    eachProtectionRow(road.shoulder,road.block,keep)
    eachProtectionRow(road.retained,road.block,keep)
  end
  local cane=memory.get("sugar_cane_patch")
  for _,cell in ipairs(cane and cane.cells or {}) do lookup.cane[#lookup.cane+1]={x=cell.x,z=cell.z} end
  for _,farm in ipairs(farmPlots()) do lookup.farms[#lookup.farms+1]=farm end
  return lookup
end

function settlement.protectedBy(lookup,plan)
  local b=lookup.bounds
  if (b and (plan.x0<b.x0 or plan.x1>b.x1 or plan.z0<b.z0 or plan.z1>b.z1)) or
      math.floor(plan.x0)~=plan.x0 or math.floor(plan.x1)~=plan.x1 or
      math.floor(plan.z0)~=plan.z0 or math.floor(plan.z1)~=plan.z1 then
    return settlement.protected(plan,lookup.except,lookup.registry)
  end
  for _,footprint in ipairs(lookup.buildings) do if protectionOverlap(plan,footprint,2) then return true end end
  local m,roads=lookup.margin,lookup.roads
  for x=plan.x0-m,plan.x1+m do
    local column=roads[x]
    if column then for z=plan.z0-m,plan.z1+m do if column[z] then return true end end end
  end
  for _,cell in ipairs(lookup.cane) do
    if cell.x>=plan.x0-1 and cell.x<=plan.x1+1 and cell.z>=plan.z0-1 and cell.z<=plan.z1+1 then return true end
  end
  for _,farm in ipairs(lookup.farms) do if protectionOverlap(plan,farm,2) then return true end end
  return false
end

local MINING_NEIGHBORS={{0,-1,0},{0,1,0},{0,0,-1},{0,0,1},{-1,0,0},{1,0,0}}

-- Exposed-resource mining at a known place. The bot removes ore or obsidian it
-- can see from a supported standing cell, with a tool the server accepts for
-- their drops. It never tunnels, excavates other blocks, places scaffolds or
-- mines beneath itself. Tool, drop, ore-tag and neighbour facts come from the
-- server's block observation; the names below only map request words to the
-- forge ore kinds that observation reports.
mining = mining or {}
mining.radius, mining.below, mining.above = 8, 4, 5
mining.defaultBatch = 8
mining.maxInspections = 12
mining.kinds = {raw_iron="iron",iron_ore="iron",deepslate_iron_ore="iron",
  raw_copper="copper",copper_ore="copper",deepslate_copper_ore="copper",
  raw_gold="gold",gold_ore="gold",deepslate_gold_ore="gold",nether_gold_ore="gold",gold_nugget="gold",
  coal="coal",coal_ore="coal",deepslate_coal_ore="coal",
  diamond="diamond",diamond_ore="diamond",deepslate_diamond_ore="diamond",
  emerald="emerald",emerald_ore="emerald",deepslate_emerald_ore="emerald",
  lapis_lazuli="lapis",lapis_ore="lapis",deepslate_lapis_ore="lapis",
  redstone="redstone",redstone_ore="redstone",deepslate_redstone_ore="redstone",
  quartz="quartz",nether_quartz_ore="quartz",ancient_debris="netherite_scrap",netherite_scrap="netherite_scrap",obsidian="obsidian"}

-- An ore block item counts mined blocks; a drop item counts collected items.
function mining.unit(item)
  return (item:match("_ore$") or item=="ancient_debris") and "blocks" or "items"
end

local FLUID_NAMES={water=true,lava=true,flowing_water=true,flowing_lava=true,bubble_column=true}

local function openCell(name) return name==nil or name=="air" or name=="cave_air" end

local function oreName(name) return name~=nil and (name:match("_ore$")~=nil or name=="ancient_debris" or name=="obsidian") end

function mining.resource(seen)
  return type(seen)=="table" and (seen.ore==true or seen.block=="obsidian")
end

local function inside(site,x,y,z)
  local b=site.bounds
  return b and x>=b[1] and x<=b[4] and y>=b[2] and y<=b[5] and z>=b[3] and z<=b[6]
end

-- Whether a server observation of an ore block matches the request.
function mining.matches(request,seen)
  if not mining.resource(seen) then return false end
  if request.unit=="blocks" then
    if seen.block==request.item then return true end
    for _,kind in ipairs(seen.oreKinds or {}) do if kind==request.family then return true end end
    return false
  end
  for _,drop in ipairs(seen.oreDrops or {}) do if drop==request.item then return true end end
  return false
end

-- Why removing an observed ore is unsafe, or nil. Fluids, a falling block
-- above, attached/partial neighbours and containers all stay untouched.
function mining.hazard(seen)
  if seen.fluidAdjacent~=false then return "fluid beside it" end
  if seen.fallingAbove~=false then return "a falling block above it" end
  if seen.neighborsStable~=true then return "attached or non-solid blocks beside it" end
  return nil
end

local function clearSight(site,ex,ey,ez,x,y,z,height)
  for step=1,32 do
    local t=step/32
    local rx=math.floor(ex+(x+0.5-ex)*t)
    local ry=math.floor(ey+(y+height-ey)*t)
    local rz=math.floor(ez+(z+0.5-ez)*t)
    if rx==x and ry==y and rz==z then return true end
    if not inside(site,rx,ry,rz) or not openCell(site:get(rx,ry,rz)) then return false end
  end
  return false
end

-- Standing cells whose sight line was traced between yields inside a task.
local SPOT_CHECKS_PER_YIELD=8
local ORE_AIM_HEIGHTS={0.5,0.1,0.9}

-- The protection lookup for a scanned site: an existing lookup is reused,
-- otherwise one is built from the registry (or current settlement) for the
-- site's columns, decoding each recorded road once.
function mining.protection(site,registry)
  if type(registry)=="table" and registry.kind=="protection" then return registry end
  local b=site.bounds
  return settlement.protection(registry,nil,b and {x0=b[1],z0=b[3],x1=b[4],z1=b[6]})
end

-- Supported standing cells in reach and clear sight of an ore, nearest
-- first. The support is never the ore itself, and no body cell touches fluid.
-- `registry` is a settlement registry or a lookup from mining.protection.
-- Inside a task it yields after bounded batches of sight checks.
function mining.spots(site,x,y,z,registry,pickup)
  local spots={}
  local protection=mining.protection(site,registry)
  local checks=0
  for dx=-2,2 do for dz=-2,2 do for dy=-2,1 do
    local sx,sy,sz=x+dx,y+dy,z+dz
    local support=site:get(sx,sy-1,sz)
    if inside(site,sx,sy-1,sz) and inside(site,sx,sy+2,sz) and openCell(site:get(sx,sy,sz)) and openCell(site:get(sx,sy+1,sz)) and
        not openCell(support) and not FLUID_NAMES[support] and not passableName(support) and not support:match("_fence$") and
        not support:match("_wall$") and not support:match("_fence_gate$") and not (sx==x and sy-1==y and sz==z) then
      local wet=false
      for _,d in ipairs(MINING_NEIGHBORS) do
        if FLUID_NAMES[site:get(sx+d[1],sy+d[2],sz+d[3]) or ""] or FLUID_NAMES[site:get(sx+d[1],sy+1+d[2],sz+d[3]) or ""] then wet=true end
      end
      local ex,ey,ez=sx+0.5,sy+EYE_HEIGHT,sz+0.5
      if not wet then
        checks=checks+1
        local height,reach
        for _,h in ipairs(ORE_AIM_HEIGHTS) do
          local distance=math.sqrt((ex-x-0.5)^2+(ey-y-h)^2+(ez-z-0.5)^2)
          if distance<=REACH-0.3 and (pickup or clearSight(site,ex,ey,ez,x,y,z,h)) then
            height,reach=h,distance;break
          end
          if pickup then break end -- pickup keeps its original centre reach
        end
        if height and not settlement.protectedBy(protection,{x0=sx,x1=sx,z0=sz,z1=sz}) then
          spots[#spots+1]={x=sx,y=sy,z=sz,aimY=y+height,score=reach+0.25*math.abs(dy)}
        end
        if checks%SPOT_CHECKS_PER_YIELD==0 and coroutine.isyieldable() then coroutine.yield() end
      end
    end
  end end end
  table.sort(spots,function(a,b) return a.score<b.score end)
  return spots
end

-- Yielding: exposed ore cells around a known place that have a protected-
-- state-free standing cell, nearest to the bot first, with survey counts.
-- Protection is read once per survey from the current settlement.
function mining.survey(target)
  local cx,cy,cz=math.floor(target.x),math.floor(target.y),math.floor(target.z)
  local r=mining.radius
  local site=Site.new()
  status("surveying exposed ore at the mine")
  if not site:scan(cx-r,cy-mining.below,cz-r,cx+r,cy+mining.above,cz+r) then return nil,"the mine area is unloaded or unavailable" end
  local protection=mining.protection(site,settlement.get())
  local found,counts={},{ores=0,exposed=0,protected=0,unreachable=0}
  local seen,scanned=0,0
  for key,name in pairs(site.cells) do
    scanned=scanned+1
    if scanned%512==0 then coroutine.yield() end
    if oreName(name) then
      counts.ores=counts.ores+1
      local x,y,z=key:match("^(-?%d+),(-?%d+),(-?%d+)$")
      x,y,z=tonumber(x),tonumber(y),tonumber(z)
      local exposed=false
      for _,d in ipairs(MINING_NEIGHBORS) do
        if inside(site,x+d[1],y+d[2],z+d[3]) and openCell(site:get(x+d[1],y+d[2],z+d[3])) then exposed=true end
      end
      if exposed then
        counts.exposed=counts.exposed+1
        if settlement.protectedBy(protection,{x0=x,x1=x,z0=z,z1=z}) then counts.protected=counts.protected+1
        else
          local spots=mining.spots(site,x,y,z,protection)
          if #spots==0 then counts.unreachable=counts.unreachable+1
          else found[#found+1]={x=x,y=y,z=z,block=name,spots=spots,distance=(x+0.5-me.x)^2+(y+0.5-me.y)^2+(z+0.5-me.z)^2} end
        end
        seen=seen+1
        if seen%4==0 then coroutine.yield() end
      end
    end
  end
  table.sort(found,function(a,b) return a.distance<b.distance end)
  return found,counts,site
end

-- Following existing passages. Selection uses observed, supported standing
-- cells connected by single-block steps; buried ore never chooses a destination.
-- Walking uses normal navigation, including its existing vegetation handling.
mining.explore={hops=6,range=40,depth=24,spacing=5,tries=2,memory=24,frontiers=2}

function mining.inDomain(target,x,y,z)
  return (x-target.x)^2+(z-target.z)^2<=mining.explore.range^2 and
    math.abs(y-math.floor(target.y+0.5))<=mining.explore.depth
end

local EXPLORE_DIRS={{1,0},{-1,0},{0,1},{0,-1}}
local UNSAFE_SUPPORT={farmland=true,magma_block=true,campfire=true,soul_campfire=true,cactus=true,
  pointed_dripstone=true,powder_snow=true,scaffolding=true}

local function harmfulName(name)
  return name~=nil and (FLUID_NAMES[name] or name:find("lava",1,true)~=nil or name:find("fire",1,true)~=nil or
    name=="magma_block" or name=="powder_snow" or name=="cactus" or name=="sweet_berry_bush" or
    name=="wither_rose" or name=="pointed_dripstone")
end

local function bodyClear(site,x,y,z)
  if not inside(site,x,y,z) then return false end
  local name=site:get(x,y,z)
  if openCell(name) then return true end
  return passableName(name) and not harmfulName(name) and not name:find("door",1,true)
end

-- Whether an observed cell is a dry supported standing cell. Unscanned cells,
-- fluids, fire, farmland, containers and fence-like supports never qualify.
function mining.standable(site,x,y,z)
  if not inside(site,x,y-1,z) or not bodyClear(site,x,y,z) or not bodyClear(site,x,y+1,z) then return false end
  local support=site:get(x,y-1,z)
  if openCell(support) or passableName(support) or harmfulName(support) or UNSAFE_SUPPORT[support] or
      support:match("_fence$") or support:match("_wall$") or support:match("_fence_gate$") or support:match("_bed$") or
      support:find("chest",1,true) or support:find("barrel",1,true) or support:find("shulker",1,true) then return false end
  for _,d in ipairs(MINING_NEIGHBORS) do
    if harmfulName(site:get(x+d[1],y+d[2],z+d[3])) or harmfulName(site:get(x+d[1],y+1+d[2],z+d[3])) then return false end
  end
  return true
end

-- Yielding: standing cells connected to the bot's own observed cell through
-- level walks and single-block steps up or down, keyed "x,y,z" with the walk
-- length. Openings across fluid, gaps or solid walls are never connected.
function mining.reachable(site,domain)
  local reach,queue,head={},{},1
  local function add(x,y,z,steps)
    if domain and not mining.inDomain(domain,x+0.5,y,z+0.5) then return end
    local key=x..","..y..","..z
    if reach[key] then return end
    reach[key]={x=x,y=y,z=z,steps=steps}
    queue[#queue+1]=reach[key]
  end
  local fx,fy,fz=math.floor(me.x),math.floor(me.y+0.5),math.floor(me.z)
  if mining.standable(site,fx,fy,fz) then add(fx,fy,fz,0)
  else
    for _,dy in ipairs({0,-1,1}) do for dx=-1,1 do for dz=-1,1 do
      if mining.standable(site,fx+dx,fy+dy,fz+dz) then add(fx+dx,fy+dy,fz+dz,1) end
    end end end
  end
  while head<=#queue do
    local c=queue[head]
    head=head+1
    for _,d in ipairs(EXPLORE_DIRS) do
      local nx,nz=c.x+d[1],c.z+d[2]
      if mining.standable(site,nx,c.y,nz) then add(nx,c.y,nz,c.steps+1)
      elseif mining.standable(site,nx,c.y+1,nz) and bodyClear(site,c.x,c.y+2,c.z) then add(nx,c.y+1,nz,c.steps+1)
      elseif mining.standable(site,nx,c.y-1,nz) and bodyClear(site,nx,c.y+1,nz) then add(nx,c.y-1,nz,c.steps+1) end
    end
    -- Each expansion checks up to twelve neighbourhoods; stay well inside
    -- the per-tick instruction budget in large open caves.
    if head%12==0 then coroutine.yield() end
  end
  return reach
end

local function exploreDistance(a,b)
  return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2)
end

-- Connected standing cells at the edge of the observed box, where the passage
-- continues into unobserved space. A tight descending stair can reveal a new
-- lower survey layer without being five blocks from the last survey centre.
-- Prefer that new lower coverage; otherwise retain ordinary spacing/ranking.
function mining.frontiers(site,reach,explore,target,registry,walkOnly)
  local b=site.bounds
  local list={}
  local protection=mining.protection(site,registry)
  local tx,ty,tz=math.floor(target.x),math.floor(target.y+0.5),math.floor(target.z)
  local lowest=ty
  for _,v in ipairs(explore.visited or {}) do lowest=math.min(lowest,v.y) end
  local checked=0
  for key,c in pairs(reach) do
    checked=checked+1
    if checked%48==0 then coroutine.yield() end
    local edge=c.x<=b[1]+1 or c.x>=b[4]-1 or c.z<=b[3]+1 or c.z>=b[6]-1 or c.y-1<=b[2]+1 or c.y+1>=b[5]-1
    local far=math.sqrt((c.x-tx)^2+(c.z-tz)^2)
    if edge and far<=mining.explore.range and math.abs(c.y-ty)<=mining.explore.depth then
      local nearest=math.huge
      for _,v in ipairs(explore.visited or {}) do nearest=math.min(nearest,exploreDistance(c,v)) end
      local lower=math.max(0,lowest-c.y)
      local rejected=nearest<mining.explore.spacing and lower==0
      for _,v in ipairs(explore.blocked or {}) do if exploreDistance(c,v)<=2 then rejected=true end end
      if not rejected and (walkOnly or not settlement.protectedBy(protection,{x0=c.x,x1=c.x,z0=c.z,z1=c.z})) then
        list[#list+1]={x=c.x,y=c.y,z=c.z,steps=c.steps,key=key,lower=lower,score=math.min(nearest,32)+0.5*math.max(0,ty-c.y)}
      end
    end
  end
  table.sort(list,function(p,q)
    if p.lower~=q.lower then return p.lower>q.lower end
    if p.score~=q.score then return p.score>q.score end
    if p.steps~=q.steps then return p.steps<q.steps end
    return p.key<q.key
  end)
  return list
end

local TOOL_RANK={wooden=1,stone=2,iron=3,diamond=4,netherite=5,golden=6}

-- This access selector sees only nearby visible natural stone. Buried ore
-- never ranks a face or supplies a destination; the original mine domain stays.
local PROSPECT_STONE={stone=true,deepslate=true,granite=true,diorite=true,andesite=true,tuff=true}
mining.prospectTools={"wooden_pickaxe","stone_pickaxe","iron_pickaxe","diamond_pickaxe","netherite_pickaxe","golden_pickaxe"}
local function stableMineName(name)
  return name and (PROSPECT_STONE[name] or name=="bedrock" or oreName(name))
end
local function prospectAir(name) return name=="air" or name=="cave_air" or name=="void_air" end

local function prospectSafe(get,point,target)
  local fy=math.floor(me.y+0.5)
  if not me.onGround or math.abs(me.y-fy)>0.2 or point.y<fy or point.y>fy+1 or not PROSPECT_STONE[point.block] then return false end
  if not mining.inDomain(target,point.x+0.5,point.y,point.z+0.5) or not mining.inDomain(target,me.x,me.y,me.z) then return false end
  if eyeDistance(point.x+0.5,point.aimY or point.y+0.5,point.z+0.5)>REACH-0.3 then return false end
  local fx,fz=math.floor(me.x),math.floor(me.z)
  if not prospectAir(get(fx,fy,fz)) or not prospectAir(get(fx,fy+1,fz)) or not stableMineName(get(fx,fy-1,fz)) then return false end
  local present=get(point.x,point.y,point.z)
  if present~=point.block and not prospectAir(present) then return false end
  for _,d in ipairs(MINING_NEIGHBORS) do
    local beside=get(point.x+d[1],point.y+d[2],point.z+d[3])
    if not prospectAir(beside) and not stableMineName(beside) then return false end
    for dy=0,1 do
      local body=get(fx+d[1],fy+dy+d[2],fz+d[3])
      if body==nil or harmfulName(body) then return false end
    end
  end
  return true
end

function mining.prospectSpot(site,target,attempted)
  if type(site)~="table" or type(site.get)~="function" or type(site.bounds)~="table" then return end
  local rejected={}
  for _,key in ipairs(attempted or {}) do rejected[key]=true end
  local protection=mining.protection(site,settlement.get())
  local fx,fy,fz=math.floor(me.x),math.floor(me.y+0.5),math.floor(me.z)
  if settlement.protectedBy(protection,{x0=fx,x1=fx,z0=fz,z1=fz}) then return end
  local list,checked={},0
  local function get(x,y,z)
    if not inside(site,x,y,z) then return nil end
    return site:get(x,y,z) or "air" -- completed region scans omit known air
  end
  for x=fx-3,fx+3 do for y=fy,fy+1 do for z=fz-3,fz+3 do
    local block=site:get(x,y,z)
    local key=x..","..y..","..z
    if PROSPECT_STONE[block] and not rejected[key] and not settlement.protectedBy(protection,{x0=x,x1=x,z0=z,z1=z}) then
      for _,height in ipairs(ORE_AIM_HEIGHTS) do
        local point={x=x,y=y,z=z,block=block,key=key,aimY=y+height}
        if prospectSafe(get,point,target) and clearSight(site,me.x,me.y+EYE_HEIGHT,me.z,x,y,z,height) then
          point.score=eyeDistance(x+0.5,point.aimY,z+0.5)
          list[#list+1]=point;break
        end
      end
      checked=checked+1
      if checked%8==0 and coroutine.isyieldable() then coroutine.yield() end
    end
  end end end
  table.sort(list,function(a,b) if a.score~=b.score then return a.score<b.score end;return a.key<b.key end)
  return list[1]
end

local function prospectLive(point,target,protection)
  if settlement.protectedBy(protection,{x0=point.x,x1=point.x,z0=point.z,z1=point.z}) then return false,"the mine face is protected" end
  local function get(x,y,z) return blocks.name(x-math.floor(me.x),y-math.floor(me.y),z-math.floor(me.z)) end
  if not prospectSafe(get,point,target) then return false,"the visible mine face is no longer safe" end
  return true
end

function mining.prospectReady(point,target,site)
  if type(site)~="table" or type(site.bounds)~="table" then return false,"the mine-face observation is unavailable" end
  if not inside(site,point.x,point.y,point.z) then return false,"the mine face is outside the observed site" end
  return prospectLive(point,target,mining.protection(site,settlement.get()))
end

-- Compare only protection inputs, without repeatedly decoding/yielding through
-- every recorded road during an uninterrupted swing. This snapshot is local
-- to one block; a changed input still rebuilds and revalidates before mining.
local function prospectProtectionInputs(registry)
  local out={}
  local function add(value) if value==nil then value=false end;out[#out+1]=value end
  local function keys(map)
    local ids={};for id in pairs(map) do ids[#ids+1]=id end;table.sort(ids);add(#ids);return ids
  end
  local function rect(p) add(p.x0);add(p.x1);add(p.z0);add(p.z1) end
  for _,id in ipairs(keys(registry.buildings)) do add(id);rect(registry.buildings[id].footprint) end
  for _,id in ipairs(keys(registry.roads)) do
    local road=registry.roads[id]
    add(id);add(road.route);add(road.shoulder);add(road.retained);add(road.block)
  end
  local cane=memory.get("sugar_cane_patch")
  local cells=cane and cane.cells or {};add(#cells)
  for _,cell in ipairs(cells) do add(cell.x);add(cell.z) end
  local farms=farmPlots();add(#farms)
  for _,farm in ipairs(farms) do rect(farm) end
  return out
end

local function sameProspectProtection(a,b)
  if #a~=#b then return false end
  for i,value in ipairs(a) do if value~=b[i] then return false end end
  return true
end

function mining.openProspect(point,target,site)
  local ready,reason=mining.prospectReady(point,target,site)
  if not ready then return false,reason end
  local protection,inputs
  local function refresh(registry)
    local before=prospectProtectionInputs(registry)
    local lookup=mining.protection(site,registry)
    if not sameProspectProtection(before,prospectProtectionInputs(settlement.get())) then
      return false,"the mine's protected areas changed during inspection"
    end
    protection,inputs=lookup,before
    return true
  end
  ready,reason=refresh(settlement.get())
  if not ready then return false,reason end
  local function validate(checkpoint)
    if checkpoint then
      local registry=settlement.get()
      if not sameProspectProtection(inputs,prospectProtectionInputs(registry)) then
        local fresh,why=refresh(registry);if not fresh then return false,why end
      end
    end
    return prospectLive(point,target,protection)
  end
  local safe,why=validate(true)
  if not safe then return false,why end
  return mining.breakBlock(point.x,point.y,point.z,point.block,300,mining.prospectTools,point.aimY,"opening a visible mine face",validate)
end

-- A sight line alone does not provide pickup access through a short window.
-- Predict only this ore cell becoming air, then require a connected standing
-- cell covering the drop cell's ordinary horizontal/vertical pickup envelope.
-- This is conservative voxel connectivity; real collection still walks normally.
function mining.pickupApproach(site,ore,domain)
  if type(site)~="table" or not inside(site,ore.x,ore.y,ore.z) then return false end
  if domain and not mining.inDomain(domain,ore.x+0.5,ore.y,ore.z+0.5) then return false end
  local floor=ore.y-1
  while inside(site,ore.x,floor,ore.z) and openCell(site:get(ore.x,floor,ore.z)) do floor=floor-1 end
  if not inside(site,ore.x,floor,ore.z) or not stableMineName(site:get(ore.x,floor,ore.z)) then return false end
  local after={bounds=site.bounds}
  function after:get(x,y,z)
    if x==ore.x and y==ore.y and z==ore.z then return nil end
    return site:get(x,y,z)
  end
  local reach=mining.reachable(after,domain)
  local spots=mining.spots(after,ore.x,ore.y,ore.z,settlement.get(),true)
  for _,spot in ipairs(spots) do
    if reach[spot.x..","..spot.y..","..spot.z] and
        (not domain or mining.inDomain(domain,spot.x+0.5,spot.y,spot.z+0.5)) and
        math.abs(spot.x-ore.x)<=1 and math.abs(spot.z-ore.z)<=1 and
        floor+1>=spot.y and floor+1<=spot.y+1 then return true end
  end
  return false
end

-- A carried healthy plain tool the server accepts for the ore, lowest
-- adequate tier first. Worn, custom and unobserved stacks are never used.
function mining.carriedTool(harvest)
  tools.observe()
  local allowed={}
  for _,item in ipairs(harvest or {}) do allowed[item]=true end
  local best,rank
  for _,stack in ipairs(inventory) do
    if allowed[stack.item] and tools.carriedCondition(stack)=="healthy" and storage.requestedOutstanding(stack.item,true)==0 then
      local tier=tools.parse(stack.item)
      local value=TOOL_RANK[tier] or 9
      if not best or value<rank then best,rank=stack,value end
    end
  end
  return best
end

function mining.toolLabel(harvest)
  local names={}
  for _,item in ipairs(harvest or {}) do names[#names+1]=crafting.label(item) end
  if #names==0 then return "suitable tool" end
  if #names==1 then return names[1] end
  return table.concat(names,", ",1,#names-1).." or "..names[#names]
end

-- Yielding: carry an accepted tool, taking an observed healthy plain one
-- from Tools storage, else (only when allowed) crafting a required adequate
-- tier from unreserved plain supplies. Valuable shared tiers are fetched only when no
-- upkeep tier can harvest the observed resource. Custom/worn tools stay put.
function mining.prepareTool(harvest,mayCraft)
  return goalSkills.prepareMiningTool(harvest,mayCraft)
end

-- Yielding: hold an exact carried tool stack on the hotbar and confirm it.
function mining.hold(stack)
  local slot=stack.slot
  if slot>=9 then
    local used={}
    for _,s in ipairs(inventory) do used[s.slot]=true end
    local target=8
    for i=0,8 do if not used[i] then target=i; break end end
    swapSlots(slot,target)
    waitTicks(2)
    slot=target
  end
  selectSlot(slot)
  waitTicks(2)
  tools.observe()
  for _,s in ipairs(inventory) do
    if s.slot==slot then return me.slot==slot and s.item==stack.item and tools.carriedCondition(s)=="healthy" and storage.requestedOutstanding(s.item,true)==0,slot end
  end
  return false
end

-- Yielding: break one in-sight block with survival timing. Nothing else in
-- the line of sight is cleared; an obstructed target is left alone.
function mining.breakBlock(x,y,z,block,timeout,harvest,aimY,phase,validate)
  aimY=aimY or y+0.5
  if type(aimY)~="number" or aimY<=y or aimY>=y+1 then return false,"the ore aiming point is invalid" end
  local deadline=tick+(timeout or 300)
  local off=0
  local nextCheck=tick
  local tool=mining.carriedTool(harvest)
  if not tool then return false,"the correct unreserved tool is no longer available" end
  local held,selected=mining.hold(tool)
  if not held then return false,"the mining tool is no longer on the hotbar" end
  local allowed={}
  for _,item in ipairs(harvest or {}) do allowed[item]=true end
  while tick<deadline do
    if tick>=nextCheck then
      jobs.checkpoint({phase=phase or "mining exposed ore",target={x=x,y=y,z=z}})
      if validate then local safe,why=validate(true);if not safe then return false,why end end
      if eyeDistance(x+0.5,aimY,z+0.5)>REACH then return false,"I moved out of mining reach" end
      local current
      for _,stack in ipairs(inventory) do if stack.slot==selected then current=stack; break end end
      -- Reuse the observed tool while this block is being broken. Re-querying
      -- and waiting to select it every ten ticks releases the mining input,
      -- which vanilla correctly treats as cancelling all breaking progress.
      -- A defensive action/reload/changed stack still forces fresh inspection.
      if me.slot~=selected or not current or not allowed[current.item] or
          tools.carriedCondition(current)~="healthy" or storage.requestedOutstanding(current.item,true)>0 then
        tool=mining.carriedTool(harvest)
        if not tool then return false,"the correct unreserved tool is no longer available" end
        held,selected=mining.hold(tool)
        if not held then return false,"the mining tool is no longer on the hotbar" end
      end
      nextCheck=tick+10
    end
    -- A checkpoint or the previous tick can move us onto this block. Retain
    -- the approach's floor refusal immediately before every resumed swing.
    if x==math.floor(me.x) and z==math.floor(me.z) and y<me.y then
      return false,"the target now supports my feet"
    end
    selectSlot(selected)
    if validate then local safe,why=validate(false);if not safe then return false,why end end
    local present=blocks.name(x-math.floor(me.x),y-math.floor(me.y),z-math.floor(me.z))
    if present~=nil and present~=block then return true end
    lookAt(x+0.5,aimY,z+0.5)
    if lookingAt(x,y,z) then
      off=0
      mine()
    else
      off=off+1
      if off>=20 then return false,"the ore is not in clear sight" end
    end
    coroutine.yield()
  end
  return false,"the ore did not break in time"
end

-- Count plain carried loot using inspected metadata. Unknown metadata remains
-- unknown instead of being attributed to the new mining receipt.
function mining.plainCount(item)
  local total=0
  for _,stack in ipairs(inventory) do
    if stack.item==item then
      local meta=tools.carried(stack)
      if not meta or type(meta.custom)~="boolean" then return nil end
      if not meta.custom then total=total+stack.count end
    end
  end
  return total
end

-- Yielding: a broken bottom ore can leave its drop beneath a one-block
-- overhang. The item cell is then too short for a player; reach an observed
-- neighbouring standing cell within vanilla pickup reach instead of repeatedly
-- asking the pathfinder to enter the collision. Never remove the overhang.
function mining.collect(active,wanted)
  if collectDrops(4,30,wanted,{x=active.x+0.5,z=active.z+0.5}) then return true end
  local site=Site.new()
  if not site:scan(active.x-4,active.y-3,active.z-4,active.x+4,active.y+4,active.z+4) then return false end
  local deadline=tick+240
  -- Item pickup has no ray/line-of-sight requirement. All standing-cell,
  -- collision, fluid and protected-site checks remain the same as mining.
  local spots=mining.spots(site,active.x,active.y,active.z,settlement.get(),true)
  for _,spot in ipairs(spots) do
    if tick>=deadline then break end
    local close=false
    for _,drop in ipairs(drops) do
      if wanted[drop.item] and (drop.x-active.x-0.5)^2+(drop.z-active.z-0.5)^2<=16 and
          -- Vanilla pickup intersects expanded bounding boxes, not a sphere.
          -- Stay inside its horizontal reach (player .3 + inflate1 + item .125).
          math.abs(drop.x-spot.x-0.5)<=1.4 and math.abs(drop.z-spot.z-0.5)<=1.4 and
          drop.y>=spot.y-0.5 and drop.y<=spot.y+2.3 then close=true; break end
    end
    if close and goTo(spot.x+0.5,spot.z+0.5,0.15,math.max(1,deadline-tick),nil,spot.y) then
      waitTicks(6)
      local remaining=false
      for _,drop in ipairs(drops) do
        if wanted[drop.item] and (drop.x-active.x-0.5)^2+(drop.z-active.z-0.5)^2<=16 then remaining=true end
      end
      if not remaining then return true end
    end
  end
  return false
end

-- A requested pasture owns one observed site, ordinary materials and an airlock.
-- Animal observation is not an ownership grant: named/tethered animals and known
-- human structures are excluded, and every movement is vanilla walking/tempting.
pasture={}
local function pastureOrder(id)
  for _,r in ipairs(memory.get('requests') or {}) do if r.id==id and r.kind=='pasture' then return r end end
end
pasture.order=pastureOrder
local function pastureSave(r) pasture.save(r) end
local function pastureAir(n)
  return n==nil or n=='air' or n=='snow' or n=='grass' or n=='fern' or n=='tall_grass' or n=='large_fern'
end
local function pastureGround(n) return n=='grass_block' or n=='dirt' or n=='podzol' end
local function pastureInside(p,a,airlock)
  if math.abs(a.y-p.y)>1.2 then return false end
  if a.x>p.x-2.7 and a.x<p.x+3.7 and a.z>p.z-2.7 and a.z<p.z+3.7 then return true end
  return airlock and a.x>p.x-1.7 and a.x<p.x+2.7 and a.z>p.z-7.7 and a.z<p.z-2.7
end
pasture.inside=pastureInside
function pasture.stopHolding()
  local held=memory.get('pasture_luring')
  if held then selectSlot(held.park);memory.set('pasture_luring',nil) end
end
local function pastureHold(r,food)
  local seen,why=inspectInventory()
  if not seen then return false,why end
  local slot;slot,why=plainSlot(seen,food)
  if not slot then return false,why end
  local park
  for i=0,8 do
    local feed=false
    for _,s in ipairs(inventory) do if s.slot==i and (s.item=='wheat' or s.item=='wheat_seeds') then feed=true end end
    if not feed then park=i;break end
  end
  if park==nil then return false,'need a non-feed hotbar slot before safely leading animals' end
  memory.set('pasture_luring',{id=r.id,park=park,food=food})
  selectSlot(slot);waitTicks(1)
  return true
end
function pasture.plan(r)
  if r.pasture then return true end
  local anchor=r.target
  -- Retain the requested base as the anchor. A crowded base does not prove
  -- nearby surface land is unavailable. Observe finite neighboring surface
  -- areas with the same terrain/path checks; only full pen-sized windows
  -- inside the original base's native-distance bound spend path queries.
  local centers={{x=math.floor(anchor.x),z=math.floor(anchor.z)}}
  if not r.exact then
    for _,d in ipairs({{-16,0},{0,-16},{16,0},{0,16},{-32,0},{0,-32},{32,0},{0,32},{-32,-32},{32,-32},{32,32},{-32,32}}) do
      centers[#centers+1]={x=math.floor(anchor.x)+d[1],z=math.floor(anchor.z)+d[2]}
    end
  end
  r.siteSurvey={}
  for _,center in ipairs(centers) do
  local sites
  if r.exact then sites={{x=math.floor(anchor.x),z=math.floor(anchor.z),y=math.floor(anchor.y)-1}}
  else sites=settlement.levelSites(center.x,center.z,math.floor(anchor.y)-1,pastureAir,pastureGround,8,{x0=-4,x1=6,z0=-9,z1=4,origin=anchor,range=48}) end
  r.siteSurvey[#r.siteSurvey+1]={x=center.x,y=math.floor(anchor.y)-1,z=center.z,candidateWindows=#sites}
  pastureSave(r)
  for _,s in ipairs(sites) do
    local footprint={x0=s.x-4,x1=s.x+6,z0=s.z-9,z1=s.z+4,y0=s.y,y1=s.y+3}
    if not settlement.protected(footprint) then
      local site=Site.new()
      if site:scan(footprint.x0,s.y,footprint.z0,footprint.x1,s.y+3,footprint.z1) then
        local safe=true
        for x=footprint.x0,footprint.x1 do for z=footprint.z0,footprint.z1 do
          if not pastureGround(site:get(x,s.y,z)) then safe=false end
          for y=s.y+1,s.y+3 do if not pastureAir(site:get(x,y,z)) then safe=false end end
        end end
        if safe then
          local p={x=s.x,z=s.z,y=s.y+1,footprint=footprint,cells={},animals={},feed={wheat=0,wheat_seeds=0},innerGroup={},outerGroup={}}
          local supplies=storage.census(true)
          local species,score
          for item,stock in pairs(supplies or {}) do
            local wood=item:match('^(.-)_planks$') or item:match('^(.-)_log$')
            if wood and ({oak=true,spruce=true,birch=true,jungle=true,acacia=true,dark_oak=true,mangrove=true,cherry=true})[wood] then
              local n=stock.count*(item:match('_log$') and 4 or 1)
              if not score or n>score then species,score=wood,n end
            end
          end
          if not species then return false,'need ordinary shared wood for the pasture fences and gates' end
          p.wood=species
          local function cell(x,z,item) p.cells[#p.cells+1]={x=x,y=p.y,z=z,item=item} end
          for x=p.x-3,p.x+3 do for z=p.z-3,p.z+3 do
            if (x==p.x-3 or x==p.x+3 or z==p.z-3 or z==p.z+3) and not (math.abs(x-p.x)<=1 and z==p.z-3) then cell(x,z,species..'_fence') end
          end end
          for z=p.z-8,p.z-4 do cell(p.x-2,z,species..'_fence');cell(p.x+2,z,species..'_fence') end
          cell(p.x+5,p.z-4,'chest');p.chest=#p.cells
          for _,barrier in ipairs({'inner','outer'}) do
            local list=p[barrier..'Group']
            for dx=-1,1 do
              cell(p.x+dx,p.z-(barrier=='inner' and 3 or 8),species..'_fence_gate')
              p.cells[#p.cells].barrier=barrier;list[#list+1]=#p.cells
              if dx==0 then p[barrier]=#p.cells end
            end
          end
          r.pasture=p;r.materials={}
          local occupied={x0=p.x-3,x1=p.x+5,z0=p.z-8,z1=p.z+3,y0=s.y,y1=s.y+3}
          local entry={id='pasture_'..r.id,purpose='shared cow, sheep and chicken pasture',state='planned',footprint=footprint,
            entrance={x=p.x,y=p.y,z=p.z-9},pastureRequest=r.id}
          entry.footprint=occupied
          local registry=settlement.get();registry.buildings[entry.id]=entry;memory.set('settlement',registry)
          r.buildingId=entry.id;pastureSave(r)
          return true
        end
      end
    end
    coroutine.yield()
  end
  end
  return false,'need a reachable level grassy site with room for the pen, safe airlock and feed chest, clear of existing builds and crops'
end
function pasture.remaining(r)
  local wants={wheat=10,wheat_seeds=10}
  for _,c in ipairs(r.pasture.cells) do wants[c.item]=(wants[c.item] or 0)+1 end
  return wants
end
function pasture.resolvePlacement(pending)
  local r=pastureOrder(pending.id)
  local c=r and r.pasture and r.pasture.cells[pending.index]
  if not c then return false,'the pasture placement has no matching accepted request' end
  if c.placed then jobs.intent(nil);return true end
  local view,why=inspectBlock(c.x,c.y,c.z)
  local now=tools.observe() and crafting.plainCount(c.item)
  if not view or now==nil then return false,why or 'pasture placement observation unavailable' end
  if view.block==c.item and now==pending.before-1 then
    c.placed=true;r.materials[c.item].used=(r.materials[c.item].used or 0)+1
    pastureSave(r);jobs.intent(nil);return true
  end
  if pastureAir(view.block) and now==pending.before then jobs.intent(nil);return true end
  return false,'the pasture placement changed before confirmation; keeping its material receipt without placing another'
end
local function pastureGate(r,index,open,attempt)
  local p=r.pasture
  local target=p[index==p.inner and 'innerGroup' or 'outerGroup'] or {index}
  local peers=p[index==p.inner and 'outerGroup' or 'innerGroup'] or {index==p.inner and p.outer or p.inner}
  local closedPeers={}
  if open then
    for _,otherIndex in ipairs(peers) do
      local other=p.cells[otherIndex];local peer=inspectBlock(other.x,other.y,other.z)
      if not peer or peer.block~=other.item or peer.open~=false then return false,'the other airlock barrier must be confirmed closed first' end
      closedPeers[#closedPeers+1]={x=other.x,y=other.y,z=other.z,block=other.item}
    end
  end
  for _,gateIndex in ipairs(target) do
  local c=p.cells[gateIndex];local g,why=inspectBlock(c.x,c.y,c.z)
  if not g or g.block~=c.item then return false,why or 'the owned pasture gate changed' end
  if g.open~=open then
  local changed=false
  for _,d in ipairs({{.5,.5},{.1,.5},{.9,.5},{.5,.1},{.5,.9}}) do
    lookAt(c.x+d[1],c.y+.7,c.z+d[2]);coroutine.yield()
    if lookingAt(c.x,c.y,c.z) then
      local result;result,why=interactBlock('setGate',c.x,c.y,c.z,{block=c.item,open=open,closedPeers=open and closedPeers or nil})
      if result and result.open==open then changed=true;break end
      if not open and why=='the gate opening is occupied' and (attempt or 0)<6 then
        waitTicks(10);return pastureGate(r,index,open,(attempt or 0)+1)
      end
      return false,why or 'the pasture gate did not reach its requested state'
    end
  end
  if not changed then return false,'cannot see the owned pasture gate from a safe standing position' end
  end
  end
  return true
end
pasture.gate=pastureGate
function pasture.exit(r,attempt)
  pasture.stopHolding()
  local p=r.pasture
  if pastureInside(p,{x=me.x,y=me.y,z=me.z},false) then
    local ok,why=pastureGate(r,p.outer,false);if not ok then return false,why end
    ok,why=pastureGate(r,p.inner,true);if not ok then return false,why end
    if not goTo(p.x+.5,p.z-3.5,.2,600,nil,p.y) then return false,'cannot walk into the secure pasture airlock' end
  end
  if pastureInside(p,{x=me.x,y=me.y,z=me.z},true) then
    if not goTo(p.x+.5,p.z-3.5,.2,300,nil,p.y) then return false,'cannot reach a safe inner-gate standing position' end
    local cleared,why=pasture.clearAirlock(r,attempt or 0)
    if not cleared then return false,why end
    if cleared=='returned to pen' then return pasture.exit(pastureOrder(r.id),(attempt or 0)+1) end
    local ok;ok,why=pastureGate(r,p.inner,false);if not ok then return false,why end
    if not goTo(p.x+.5,p.z-5.5,.2,300,nil,p.y) then return false,'cannot reach the outer airlock gate safely' end
    ok,why=pastureGate(r,p.outer,true);if not ok then return false,why end
    if not goTo(p.x+.5,p.z-9.5,.25,600,nil,p.y) then return false,'cannot walk out through the pasture entrance' end
  end
  if not goTo(p.x+.5,p.z-9.5,.25,600,nil,p.y) then return false,'cannot reach the pasture entrance safely' end
  local inner=inspectBlock(p.cells[p.inner].x,p.y,p.cells[p.inner].z)
  if not inner or inner.open~=false then return false,'the inner pasture gate is open beyond the closed outer gate' end
  return pastureGate(r,p.outer,false)
end
function pasture.build(r)
  local p=r.pasture
  for i,c in ipairs(p.cells) do
    local view,why=inspectBlock(c.x,c.y,c.z)
    if not view then return false,why end
    if c.placed then
      if view.block~=c.item then return false,'a confirmed pasture block changed; preserving the site instead of rebuilding a human edit' end
    else
      if not pastureAir(view.block) then return false,'the pasture site became occupied before placement' end
      local m=r.materials[c.item]
      if not tools.observe() or (crafting.plainCount(c.item) or 0)<m.baseline+1 then return false,'the ordinary pasture materials are no longer carried' end
      local spots={{c.x,c.z-1},{c.x,c.z+1}}
      if c.barrier=='outer' then spots={{c.x,c.z+1}} end
      if not c.item:match('_fence_gate$') then spots[#spots+1]={c.x-1,c.z};spots[#spots+1]={c.x+1,c.z} end
      table.sort(spots,function(a,b) return distanceTo(a[1]+.5,a[2]+.5)<distanceTo(b[1]+.5,b[2]+.5) end)
      local placed=false
      for _,s in ipairs(spots) do
        if goTo(s[1]+.5,s[2]+.5,.2,600,nil,p.y) then
          local site=Site.new()
          if site:scan(c.x-2,c.y-1,c.z-2,c.x+2,c.y+2,c.z+2) then
            local seen=inspectInventory();local slot=seen and plainSlot(seen,c.item)
            if not slot then return false,'need an ordinary unreserved pasture fixture' end
            if not tools.observe() then return false,'cannot verify the ordinary pasture fixture before placement' end
            local before=crafting.plainCount(c.item)
            local pending={kind='pasture placement',id=r.id,index=i,before=before}
            jobs.intent(pending)
            placeAt(site,c.x,c.y,c.z,'^'..c.item..'$',{slot=slot,belowOnly=true,crouch=false})
            local ok;ok,why=pasture.resolvePlacement(pending)
            if not ok then return false,why end
            r=pastureOrder(r.id);p=r.pasture;c=p.cells[i]
            if c.placed then placed=true;break end
          end
        end
      end
      if not placed then return false,'cannot reach a safe placement face for the pasture fence or gate' end
    end
    if c.item:match('_fence_gate$') then
      local g=inspectBlock(c.x,c.y,c.z)
      if g.facing~='north' and g.facing~='south' then return false,'the placed gate does not face the pasture access path' end
      -- No animals are led until both gates exist. Open the inner gate while
      -- finishing construction so the builder cannot become trapped inside.
      local lastOuter=(p.outerGroup or {p.outer})[#(p.outerGroup or {p.outer})]
      if c.barrier=='inner' and not p.cells[lastOuter].placed and g.open==false then
        lookAt(c.x+.5,c.y+.7,c.z+.5);waitTicks(1)
        local opened,reason=interactBlock('setGate',c.x,c.y,c.z,{block=c.item,open=true})
        if not opened then return false,reason end
      end
    end
    jobs.checkpoint({phase='building the pasture enclosure',cell=i})
  end
  local ok,why=pasture.exit(r);if not ok then return false,why end
  p.enclosed=true;pastureSave(r)
  local registry=settlement.get();registry.buildings[r.buildingId].state='shell';memory.set('settlement',registry)
  return true
end
function pasture.verify(r)
  local p=r.pasture
  for _,c in ipairs(p.cells) do
    local v=inspectBlock(c.x,c.y,c.z)
    if not c.placed or not v or v.block~=c.item then return false,'the pasture boundary or feed chest is no longer complete' end
    if c.item:match('_fence_gate$') and v.open~=false then return false,'a pasture gate is still open' end
  end
  return true
end
jobs.registerTransfer('pasture_material',function(receipt,moved)
  local r=assert(pastureOrder(receipt.payload.id),'missing pasture material request')
  local m=assert(r.materials[receipt.item],'unexpected pasture material')
  if receipt.direction=='deposit' then
    r.pasture.feed[receipt.item]=receipt.payload.stored+moved
    m.used=receipt.payload.used+moved
  else m.fetched=receipt.payload.fetched+moved end
  pastureSave(r)
end)
function pasture.storeFeed(r,all)
  for _,item in ipairs({'wheat','wheat_seeds'}) do
    local m=r.materials[item]
    local goal=all and 10 or 8
    local need=math.max(0,goal-(r.pasture.feed[item] or 0))
    while need>0 do
      local seen,why=inspectInventory();if not seen then return false,why end
      local source
      for _,s in ipairs(seen.items) do if s.item==item and s.custom==false then source=s;break end end
      if not tools.observe() or not source or (crafting.plainCount(item) or 0)<m.baseline+need then return false,'need the retained plain pasture feed before filling its chest' end
      local moved;moved,why=jobs.transfer('pasture_material',r.pasture.cells[r.pasture.chest],item,'deposit',math.min(need,source.count),nil,
        {id=r.id,stored=r.pasture.feed[item] or 0,used=m.used or 0},source.slot,true)
      r=pastureOrder(r.id);m=r.materials[item];need=math.max(0,goal-(r.pasture.feed[item] or 0))
      if moved==0 or why or memory.get('__transfer') then return false,why or 'the pasture feed chest is full or unreachable' end
    end
  end
  return true
end
local function pastureProtected(r,a)
  return a.named or a.leashed or a.passenger or a.baby or a.inLove or
    settlement.protected({x0=math.floor(a.x),x1=math.floor(a.x),z0=math.floor(a.z),z1=math.floor(a.z)},r.buildingId)
end
function pasture.observe(r)
  local v,why=inspectLivestock()
  if not v then return nil,why end
  if v.truncated then return nil,'too many nearby animals to safely distinguish the following group' end
  return v
end
local function pastureFind(v,uuid)
  for _,a in ipairs(v.animals) do if a.uuid==uuid then return a end end
end
local function pastureCandidate(r,kind,surveyed)
  local p=r.pasture
  p.search=p.search or {};p.search[kind]=p.search[kind] or {next=1,observed={}}
  local search=p.search[kind]
  local points={{-8,0},{0,-8},{8,0},{0,8},{-16,0},{0,-16},{16,0},{0,16}}
  local arrived
  while true do
    local v,why=pasture.observe(r);if not v then return nil,nil,why end
    -- One complete livestock observation covers all three species. Reuse only
    -- actual empty arrivals from this gather invocation, never failed paths,
    -- unknown observations or a checkpoint that displaced the actor.
    if arrived and me.onGround and (me.x-arrived.x)^2+(me.z-arrived.z)^2<=.5^2 and math.abs(me.y-arrived.y)<=.2 then
      local eligible={}
      for _,a in ipairs(v.animals) do
        if a.visible and not pastureProtected(r,a) and not pastureInside(p,a,true) then eligible[a.type]=true end
      end
      for _,other in ipairs({'cow','sheep','chicken'}) do
        if not eligible[other] then surveyed[other][arrived.index]={x=me.x,y=me.y,z=me.z} end
      end
    end
    arrived=nil
    for _,a in ipairs(v.animals) do
      if a.type==kind and a.visible and not pastureProtected(r,a) and not pastureInside(p,a,true) then return a,v end
    end
    local point=points[search.next]
    if not point then return nil,v,'no safely reachable free-roaming '..kind..' was seen during the retained local surface search',true end
    local x,z=p.x+point[1]+.5,p.z+point[2]+.5
    local seen=surveyed[kind][search.next]
    if seen then
      search.observed[#search.observed+1]={x=seen.x,y=seen.y,z=seen.z}
    else
      local path=minecraftPath(x,z,1,nil,p.y)
      if path and path.reached and goTo(x,z,.5,600,nil,p.y) then
        search.observed[#search.observed+1]={x=me.x,y=me.y,z=me.z}
        arrived={index=search.next,x=x,y=me.y,z=z}
      end
    end
    search.next=search.next+1;pastureSave(r)
    jobs.checkpoint({phase='looking for a free-roaming '..kind,checked=search.next-1})
  end
end
local function pastureHoldSafe(r,food)
  local v,why=pasture.observe(r);if not v then return false,why end
  if #v.animals>6 then return false,'too many nearby animals to lead a modest group safely' end
  for _,a in ipairs(v.animals) do
    if a.distance<12 and pastureProtected(r,a) then
      return false,'a protected animal is too close to lead this group without disturbing it'
    end
  end
  return pastureHold(r,food)
end
local function pastureWalkWith(r,x,z,uuid,inside)
  local limit=tick+1200
  local path,reason=minecraftPath(x,z,.3,memory.get('farm'),r.pasture.y)
  if not path or not path.reached then return false,reason or 'the animal approach has no complete walking passage' end
  for _,node in ipairs(path.nodes or {}) do if node.water then return false,'the animal approach needs a dry walking passage' end end
  local cursor=1
  while tick<limit do
    local v,why=pasture.observe(r);if not v then return false,why end
    local a=pastureFind(v,uuid)
    if not a or pastureProtected(r,a) then return false,'the selected animal is no longer visible in the safe following group' end
    for _,other in ipairs(v.animals) do
      if other.distance<12 and pastureProtected(r,other) then return false,'a protected animal entered the following group' end
    end
    if inside=='airlock' and pastureInside(r.pasture,a,true) and a.z>r.pasture.z-6.4 and a.z<r.pasture.z-3.1 then return true end
    if inside=='pen' and pastureInside(r.pasture,a,false) and a.z>r.pasture.z-.5 then return true end
    local d=math.sqrt((me.x-a.x)^2+(me.z-a.z)^2)
    if not inside and distanceTo(x,z)<=.3 and d<=8 then return true end
    if d>8 then waitTicks(10)
    elseif distanceTo(x,z)>.3 then
      local nodes=path.nodes or {}
      while nodes[cursor] and distanceTo(nodes[cursor].x,nodes[cursor].z)<=.25 and math.abs(me.y-nodes[cursor].y)<=.2 do cursor=cursor+1 end
      local node=nodes[cursor] or {x=x,z=z,y=r.pasture.y}
      if tick>=limit then break end
      if not goTo(node.x,node.z,.2,math.min(120,limit-tick),nil,node.y) then return false,'the observed animal passage became blocked while walking' end
      cursor=cursor+1
    else waitTicks(10) end
    jobs.checkpoint({phase='leading a pasture animal',animal=uuid})
  end
  return false,'the animal stopped following before reaching the secure enclosure'
end
function pasture.clearAirlock(r,attempt)
  local p=r.pasture
  local v,why=pasture.observe(r);if not v then return false,why end
  local stranded={}
  for _,a in ipairs(v.animals) do
    if pastureInside(p,a,true) and a.z<p.z-.5 then stranded[#stranded+1]=a end
  end
  if #stranded==0 then return true end
  if attempt>=2 then return false,'animals are still by the inner gates; keeping the outer barrier closed' end
  local ok;ok,why=pastureGate(r,p.outer,false);if not ok then return false,why end
  for _,a in ipairs(stranded) do if pastureProtected(r,a) then return false,'a protected animal is in the airlock; keeping its outer gates closed' end end
  ok,why=pastureGate(r,p.inner,true);if not ok then return false,why end
  for _,a in ipairs(stranded) do
    ok,why=pastureHoldSafe(r,a.type=='chicken' and 'wheat_seeds' or 'wheat')
    if ok then ok,why=pastureWalkWith(r,p.x+.5,p.z+2.5,a.uuid,'pen') end
    pasture.stopHolding();if not ok then return false,why end
  end
  waitTicks(2)
  return 'returned to pen'
end
function pasture.gather(r)
  local p=r.pasture
  local exhausted={}
  local surveyed={cow={},sheep={},chicken={}}
  local observed,why=pasture.observe(r);if not observed then return false,why end
  local present,count={},0
  for _,a in ipairs(observed.animals) do if pastureInside(p,a,true) then
    count=count+1
    if not pastureProtected(r,a) then present[a.type]=true;p.animals[a.uuid]={type=a.type} end
  end end
  if count>6 then return false,'the pasture already has its modest population; not gathering more animals' end
  for _,kind in ipairs({'cow','sheep','chicken'}) do
    for _,a in ipairs(observed.animals) do
      if pastureInside(p,a,true) and not pastureProtected(r,a) then present[a.type]=true;p.animals[a.uuid]={type=a.type} end
    end
    if not present[kind] then
      local candidate,finished
      candidate,observed,why,finished=pastureCandidate(r,kind,surveyed)
      if not candidate then
        if not finished then return false,why end
        exhausted[kind]=why
      else
      p.target=candidate.uuid;pastureSave(r)
      if not goTo(candidate.x,candidate.z,3,600,nil,candidate.y) then return false,'the observed '..kind..' has no safe walking approach' end
      local food=kind=='chicken' and 'wheat_seeds' or 'wheat'
      local ok;ok,why=pastureHoldSafe(r,food);if not ok then return false,why end
      ok,why=pastureWalkWith(r,p.x+.5,p.z-9.5,candidate.uuid)
      if not ok then pasture.stopHolding();return false,why end
      ok,why=pastureGate(r,p.outer,true)
      if ok then ok,why=pastureWalkWith(r,p.x+.5,p.z-3.5,candidate.uuid,'airlock') end
      if not ok then pasture.stopHolding();return false,why end
      ok,why=pastureGate(r,p.outer,false);if not ok then return false,why end
      ok,why=pastureGate(r,p.inner,true);if not ok then return false,why end
      ok,why=pastureHoldSafe(r,food);if not ok then return false,why end
      ok,why=pastureWalkWith(r,p.x+.5,p.z+2.5,candidate.uuid,'pen')
      pasture.stopHolding();if not ok then return false,why end
      ok,why=pasture.exit(r);if not ok then return false,why end
      observed,why=pasture.observe(r);if not observed then return false,why end
      local acquired=pastureFind(observed,candidate.uuid)
      if not acquired or not pastureInside(p,acquired,true) then return false,'the led animal has not remained inside the closed pasture' end
      p.animals[candidate.uuid]={type=kind};p.target=nil;pastureSave(r)
      surveyed={cow={},sheep={},chicken={}} -- following changed the observed group
      present[kind]=true;count=count+1
      if count>=6 and not (present.cow and present.sheep and present.chicken) then return false,'the secure pasture is at its modest population limit' end
      end
    end
  end
  observed,why=pasture.observe(r);if not observed then return false,why end
  present={};count=0
  for _,a in ipairs(observed.animals) do if pastureInside(p,a,true) then
    if not pastureProtected(r,a) then present[a.type]=true end
    count=count+1
  end end
  if not (present.cow and present.sheep and present.chicken) or count>6 then
    if count<=6 then for _,kind in ipairs({'cow','sheep','chicken'}) do if not present[kind] and exhausted[kind] then return false,exhausted[kind] end end end
    return false,'all three species are not yet retained in the secure pasture'
  end
  return pasture.verify(r)
end
function pasture.run(r)
  pasture.stopHolding()
  jobs.plan({pasture=true})
  if not query.livestock then return false,'the updated livestock and gate bridge is not installed' end
  local ok,why=jobs.resolveTransfer();if not ok then return false,why end
  ok,why=pasture.plan(r);if not ok then return false,why end
  r=pastureOrder(r.id)
  ok,why=pasture.prepare(r);if not ok then return false,why end
  r=pastureOrder(r.id)
  if not r.pasture.enclosed then ok,why=pasture.build(r);if not ok then return false,why end end
  r=pastureOrder(r.id)
  ok,why=pasture.exit(r);if not ok then return false,why end
  ok,why=pasture.verify(r);if not ok then return false,why end
  local built=settlement.get();local entry=built.buildings[r.buildingId]
  if r.pasture.enclosed and entry and entry.pastureRequest==r.id and entry.state=='planned' then
    entry.state='shell';memory.set('settlement',built)
  end
  ok,why=pasture.storeFeed(r,false);if not ok then return false,why end
  r=pastureOrder(r.id)
  ok,why=pasture.gather(r);pasture.stopHolding();if not ok then return false,why end
  r=pastureOrder(r.id)
  ok,why=pasture.storeFeed(r,true);if not ok then return false,why end
  r=pastureOrder(r.id)
  local c=r.pasture.cells[r.pasture.chest];local seen=inspectBlock(c.x,c.y,c.z)
  local feed={}
  for _,s in ipairs(seen and seen.items or {}) do if s.custom==false then feed[s.item]=(feed[s.item] or 0)+s.count end end
  if (feed.wheat or 0)<8 or (feed.wheat_seeds or 0)<8 then return false,'the pasture feed supply is not confirmed in its chest' end
  r.pasture.complete=true;pastureSave(r)
  local registry=settlement.get();registry.buildings[r.buildingId].state='complete';memory.set('settlement',registry)
  return true
end

-- A requested new frame uses only observed empty land and ordinary supplies.
-- Existing portals/structures are never adopted, mined or relit by this job.
portal={}
local function portalOrder(id)
  for _,r in ipairs(memory.get('requests') or {}) do if r.id==id and r.kind=='portal' then return r end end
end
local function portalAir(n) return n==nil or n=='air' or n=='cave_air' or n=='void_air' end
local function portalCover(n) return portalAir(n) or n=='snow' or n=='grass' or n=='fern' or n=='tall_grass' or n=='large_fern' or n=='dead_bush' end
local function portalGround(n)
  return n=='grass_block' or n=='dirt' or n=='stone' or n=='cobblestone' or n=='deepslate' or n=='podzol'
end
function portal.plan(r)
  if r.portal then return true end
  local a=r.target
  local sites=r.exact and {{x=math.floor(a.x),y=math.floor(a.y)-1,z=math.floor(a.z)}} or
    settlement.levelSites(math.floor(a.x),math.floor(a.z),math.floor(a.y)-1,portalCover,portalGround,8,
      {x0=-2,x1=5,z0=-3,z1=3,origin=a,range=48})
  for _,s in ipairs(sites) do
    local area={x0=s.x-2,x1=s.x+5,z0=s.z-3,z1=s.z+3,y0=s.y,y1=s.y+6}
    if not settlement.protected(area) then
      local map=Site.new();local safe=map:scan(area.x0,s.y,area.z0,area.x1,s.y+6,area.z1)
      if safe then
        for x=area.x0,area.x1 do for z=area.z0,area.z1 do
          if not portalGround(map:get(x,s.y,z)) then safe=false end
          for y=s.y+1,s.y+6 do if not portalCover(map:get(x,y,z)) then safe=false end end
        end end
      end
      if safe then
        local p={x=s.x,y=s.y+1,z=s.z,footprint=area,cells={}}
        local function cell(x,y) p.cells[#p.cells+1]={x=p.x+x,y=p.y+y,z=p.z,item='obsidian'} end
        for x=0,3 do cell(x,0) end
        for y=1,3 do cell(0,y);cell(3,y) end
        for x=0,3 do cell(x,4) end
        r.portal=p;r.materials={};r.buildingId='portal_'..r.id
        local registry=settlement.get()
        registry.buildings[r.buildingId]={id=r.buildingId,purpose='shared Nether portal',state='planned',
          footprint=area,entrance={x=p.x+1,y=p.y,z=p.z-2},portalRequest=r.id}
        memory.set('settlement',registry);portal.save(r);return true
      end
    end
    coroutine.yield()
  end
  return false,'need an observed clear, supported portal site with room on both sides, away from crops, roads and existing builds'
end
function portal.resolvePlacement(pending)
  local r=portalOrder(pending.id)
  local c=r and r.portal and r.portal.cells[pending.index]
  if not c then return false,'the portal placement has no matching accepted request' end
  if c.placed then jobs.intent(nil);return true end
  local v,why=inspectBlock(c.x,c.y,c.z)
  local now=tools.observe() and crafting.plainCount('obsidian')
  if not v or now==nil then return false,why or 'portal placement observation unavailable' end
  if v.block=='obsidian' and now==pending.before-1 then
    c.placed=true;r.materials.obsidian.used=r.materials.obsidian.used+1
    portal.save(r);jobs.intent(nil);return true
  end
  if type(v.block)=='string' and portalCover(v.block) and now==pending.before then jobs.intent(nil);return true end
  return false,'the portal placement changed before confirmation; retaining its receipt without placing another block'
end
jobs.registerTransfer('portal_material',function(receipt,moved)
  local r=assert(portalOrder(receipt.payload.id),'missing portal material request')
  assert(receipt.direction=='withdraw','unexpected portal material direction')
  local m=assert(r.materials[receipt.item],'unexpected portal material')
  m.fetched=receipt.payload.fetched+moved;portal.save(r)
end)
function portal.verify(r)
  local p=r.portal
  for _,c in ipairs(p.cells) do
    local v=inspectBlock(c.x,c.y,c.z)
    if not c.placed or not v or v.block~='obsidian' then return false,'the confirmed portal frame changed; preserving the site instead of rebuilding an edit' end
  end
  for x=1,2 do for y=1,3 do
    local v=inspectBlock(p.x+x,p.y+y,p.z)
    if not v or v.block~='nether_portal' then return false,'the portal is not confirmed lit' end
  end end
  return true
end
function portal.build(r)
  local p=r.portal
  if settlement.protected(p.footprint,r.buildingId) then return false,'the portal site now overlaps protected work' end
  for i,c in ipairs(p.cells) do
    local v,why=inspectBlock(c.x,c.y,c.z)
    if not v then return false,why or 'cannot inspect the portal frame cell' end
    if c.placed then
      if v.block~='obsidian' then return false,'a confirmed portal block changed; preserving the edit' end
    else
      if type(v.block)~='string' or not portalCover(v.block) then return false,'the portal site became occupied before placement' end
      local m=r.materials.obsidian
      if not tools.observe() or (crafting.plainCount('obsidian') or 0)<m.baseline+1 then return false,'need more ordinary unreserved obsidian' end
      local placed=false
      for _,dz in ipairs({-1.5,2.5}) do
        if goTo(c.x+.5,p.z+dz,.15,600,nil,p.y) then
          local pillar,can={},true
          local height=math.max(0,c.y-p.y-1)
          if height>0 then
            for y=p.y,p.y+height+2 do
              local v=inspectBlock(math.floor(me.x),y,math.floor(me.z))
              if not v or type(v.block)~='string' or not portalCover(v.block) then can=false;break end
            end
          end
          if can then for h=1,height do
            local seen=inspectInventory();local slot=seen and plainSlot(seen,'dirt')
            if not slot then can=false;break end
            local x,y,z=pillarStep('^dirt$',slot)
            if not x then can=false;break end
            pillar[x..','..y..','..z]=true
          end end
          local map=Site.new()
          if can and map:scan(c.x-2,c.y-1,c.z-2,c.x+2,c.y+2,c.z+2) then
            local seen=inspectInventory();local slot=seen and plainSlot(seen,'obsidian')
            if not slot or not tools.observe() then return false,'cannot select ordinary portal material safely' end
            local pending={kind='portal placement',id=r.id,index=i,before=crafting.plainCount('obsidian')}
            jobs.intent(pending)
            placeAt(map,c.x,c.y,c.z,'^obsidian$',{slot=slot,crouch=false})
            local ok;ok,why=portal.resolvePlacement(pending)
            sneak(false)
            if not ok then return false,why end
            r=portalOrder(r.id);p=r.portal;c=p.cells[i]
            if c.placed then placed=true end
          end
          if not pillarDown(pillar) then return false,'the owned portal scaffold still needs recovery' end
          if height>0 then collectDrops(3) end
          if placed then break end
        end
      end
      if not placed then return false,'cannot reach a safe visible face for the portal frame' end
    end
    jobs.checkpoint({phase='building the requested portal frame',cell=i})
  end
  p.framed=true;portal.save(r);return true
end
function portal.light(r)
  if portal.verify(r) then r.portal.lit=true;portal.save(r);return true end
  local p=r.portal
  for x=1,2 do for y=1,3 do
    local v=inspectBlock(p.x+x,p.y+y,p.z)
    if not v or type(v.block)~='string' or not portalAir(v.block) then return false,'the portal opening changed; leaving it untouched' end
  end end
  if storage.requestedOutstanding('flint_and_steel',true,r.id)>0 then return false,'the ignition tool is reserved for other work' end
  if not goTo(p.x+1.5,p.z-1.5,.15,600,nil,p.y) then return false,'cannot reach the safe portal approach' end
  local seen=inspectInventory();local slot=seen and plainSlot(seen,'flint_and_steel',function(s) return type(s.damage)=='number' and type(s.maxDamage)=='number' and s.maxDamage-s.damage>=2 end)
  if not slot then return false,'need an ordinary usable flint and steel' end
  seen=inspectInventory();local tool
  for _,s in ipairs(seen and seen.items or {}) do if s.slot==slot then tool=s end end
  if not tool or tool.item~='flint_and_steel' or tool.custom~=false or not tool.maxDamage or not tool.damage or tool.maxDamage-tool.damage<2 then return false,'need a usable ordinary ignition tool; preserving custom or exhausted tools' end
  jobs.checkpoint({phase='lighting the requested portal'})
  if not waitUntil(function()
    selectSlot(slot);lookAt(p.x+1.5,p.y+.99,p.z+.5)
    return lookingAt(p.x+1,p.y,p.z) and me.look.face==1
  end,40) then return false,'cannot see the portal bottom frame safely' end
  use();waitTicks(3)
  local ok,why=portal.verify(r)
  if not ok then return false,why end
  p.lit=true;portal.save(r);return true
end
function portal.run(r)
  jobs.plan({portal=true})
  local scene,why=inspectSurvival()
  if not scene or scene.dimension~='minecraft:overworld' then return false,why or 'portal construction needs the known Overworld worksite' end
  local ok;ok,why=jobs.resolveTransfer();if not ok then return false,why end
  ok,why=portal.plan(r);if not ok then return false,why end
  r=portalOrder(r.id)
  ok,why=portal.prepare(r);if not ok then return false,why end
  r=portalOrder(r.id)
  ok,why=portal.build(r);if not ok then return false,why end
  r=portalOrder(r.id)
  ok,why=portal.light(r);if not ok then return false,why end
  if not goTo(r.portal.x+1.5,r.portal.z-1.5,.15,600,nil,r.portal.y) then return false,'the lit portal still needs a verified safe approach' end
  return portal.verify(portalOrder(r.id))
end
