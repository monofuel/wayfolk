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

function distanceTo(x, z)
  local dx, dz = x - me.x, z - me.z
  return math.sqrt(dx * dx + dz * dz)
end

function eyeDistance(x, y, z)
  local dx, dy, dz = x - me.x, y - (me.y + EYE_HEIGHT), z - me.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function findPlayer(id)
  for _, p in ipairs(players) do
    if p.id == id then return p end
  end
  return nil
end

function nearestPlayer()
  local best, bestDist = nil, math.huge
  for _, p in ipairs(players) do
    local d = distanceTo(p.x, p.z)
    if d < bestDist then best, bestDist = p, d end
  end
  return best, bestDist
end

function faceTowards(p)
  lookAt(p.x, p.y + EYE_HEIGHT, p.z)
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

-- Keeps within dist blocks of a player and faces them. False if they are gone.
function follow(id, dist)
  local p = findPlayer(id)
  if not p then return false end
  walkTo(p.x, p.z, dist or 3)
  faceTowards(p)
  return true
end

function stay()
end

-- Glances somewhere new every few seconds.
function lookAround()
  if tick % 100 == 0 then
    look(me.yaw + math.random(-60, 60), math.random(-10, 10))
  end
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
function openDoorAhead()
  if tick - doorAt < 20 then return false end
  local yaw = math.rad(me.yaw)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  for _,d in ipairs({{dx,dz},{0,0}}) do
    local n=navigationBlock(d[1],0,d[2])
    if n and n:match("_door$") then
      local x,y,z=math.floor(me.x)+d[1],navigationFeetY(),math.floor(me.z)+d[2]
      local seen=inspectBlock(x,y,z)
      if not seen or seen.open~=false then return false end
      for _,offset in ipairs({{0.5,0.5},{0.9,0.5},{0.1,0.5},{0.5,0.9},{0.5,0.1}}) do
        lookAt(x+offset[1],y+0.5,z+offset[2])
        coroutine.yield()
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

function goTo(x, z, dist, timeout, groundY, targetY, waterStep)
  local record = memory.get("__job")
  navigationFarm = record and record.plan and (record.plan.road or record.plan.quarry or record.plan.sugarCane) and memory.get("farm") or nil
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
      jobs.checkpoint({phase="Minecraft pathfinding",target={x=x,z=z}})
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
      local started,legs,index=tick,0,1
      while index<=#nodes do
        local last=index
        if index<#nodes and math.abs(me.y-nodes[index].y)<=0.2 then
          local a,b=nodes[index],nodes[index+1]
          local dx,dz=b.x-a.x,b.z-a.z
          if a.y==b.y and a.water==b.water and math.abs(dx)+math.abs(dz)==1 then
            while last<#nodes do
              local p,q=nodes[last],nodes[last+1]
              if q.y~=a.y or q.water~=a.water or q.x-p.x~=dx or q.z-p.z~=dz then break end
              last=last+1
            end
          end
        end
        local node=nodes[last]
        if tick>=deadline then return false end
        if distanceTo(node.x,node.z)>0.18 or math.abs(me.y-node.y)>0.2 then
          status("walking a Minecraft path")
          if not goTo(node.x,node.z,0.2,math.min(180,deadline-tick),node.y,nil,node.water) then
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
      if last and distanceTo(x,z)<=(dist or 1)+1 then
        local arrived=goTo(x,z,dist,math.max(1,deadline-tick),last.y,nil,last.water)
        if arrived then memory.set("navigation_blocker",nil) end
        return arrived
      end
      log("navigation: Minecraft endpoint "..tostring(last and last.x)..","..tostring(last and last.y)..","..tostring(last and last.z).." feet="..me.x..","..me.y..","..me.z.." target="..x..","..z)
      if not progressed then return false end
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
    if me.onGround then jobs.checkpoint({phase = "moving", target = {x = x, z = z}}) end
    if tick >= t then return false end
    local d = distanceTo(x, z)
    if d < bestDist - 0.3 then
      bestDist, lastProgress = d, tick
    end
    local collided = me.blocked
    if me.blocked then
      local bx, by, bz = clearableAhead()
      if bx then mineAt(bx, by, bz, 100) end
      openDoorAhead()
    end
    if tick - lastProgress > 10 then planning = 40 end
    if tick - lastProgress > 60 then return recover() end
    local floorBlock=blocks.name(0,0,0)
    if groundY and (waterStep or floorBlock=="water") then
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
      if not support or not body or not head or support.block == "water" or support.block == "lava" or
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
        if not currentTop or not targetTop or not passableName(currentTop.block) or not passableName(targetTop.block) then return false end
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

function lookingAt(x, y, z)
  local l = me.look
  return l ~= nil and l.x == x and l.y == y and l.z == z
end

-- Blocks a folk may break to get at something behind them: leaves and
-- plants.
local CLEARABLE = {"leaves", "grass", "fern", "flower", "tulip", "orchid",
  "allium", "bluet", "daisy", "poppy", "dandelion", "bush", "sapling", "vine",
  "snow"}

function clearable(name)
  if name == nil or name == "grass_block" then return false end
  for _, part in ipairs(CLEARABLE) do
    if name:find(part, 1, true) then return true end
  end
  return false
end

-- Yielding: break the block at (x, y, z). Leaves in the line of sight are
-- broken first. True once the block is gone; false if it can't be targeted
-- (out of reach or hidden behind something else) or takes too long.
function mineAt(x, y, z, timeout, block)
  local t = tick + (timeout or 600)
  local aimed, off = false, 0
  local original = block or blocks.name(x - math.floor(me.x), y - math.floor(me.y), z - math.floor(me.z))
  while tick < t do
    local present = blocks.name(x - math.floor(me.x), y - math.floor(me.y), z - math.floor(me.z))
    if present == "air" or (block and present and present ~= block) then return true end
    if not original then original = present end
    local name = block or present
    local height = name == "snow" and 0.0625 or 0.5
    lookAt(x + 0.5, y + height, z + 0.5)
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
    elseif me.look and clearable(me.look.block) then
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

-- Hotbar slot (0-8) holding an item matching pattern, or nil.
function hotbarSlot(pattern)
  for _, s in ipairs(inventory) do
    if s.slot < 9 and s.item:match(pattern) then return s.slot end
  end
  return nil
end

-- Yielding: climb one block by jumping and placing a block (matching
-- pattern, from the hotbar) underneath. Returns the placed block's position
-- (x, y, z) if we ended up one higher, nil otherwise.
function pillarStep(pattern)
  local slot
  if pattern then slot=hotbarSlot(pattern) else slot=pillarSlot() end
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
  jobs.intent({op = "temporary", x = x0, y = y0, z = z0, block = material})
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
function pillarDown(placed)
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
    if not placed[x .. "," .. y .. "," .. z] then return true end
    if not mineAt(x, y, z, 200) then
      log("pillar descent: cannot mine owned block "..x..","..y..","..z)
      return false
    end
    if not waitUntil(function() return me.onGround and me.y <= y + 0.01 end, 40) then
      log("pillar descent: did not settle after "..x..","..y..","..z.."; feet="..me.y)
      return false
    end
    placed[x .. "," .. y .. "," .. z] = nil
    jobs.forgetTemporary(x .. "," .. y .. "," .. z)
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
function chopTree(x, y, z)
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
        if mineAt(b.x, b.y, b.z) then broke = broke + 1 end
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
  collectDrops(4)
  if #pits > 0 then refillPits(pits) end
  log("chopTree: climbed " .. climbed .. ", gained " .. (countItem("_log$") - before))
  collectDrops(6)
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
        damage = s.damage, maxDamage = s.maxDamage, custom = s.custom}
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

-- Yielding: open the container at (x, y, z) and take every stack whose item
-- matches pattern. True if we now carry some.
function approachBuilding(x, z)
  local registry=memory.get("settlement")
  if registry then
    local target,current
    for _,building in pairs(registry.buildings or {}) do
      local p=building.footprint
      if p and building.entrance then
        if x>=p.x0 and x<=p.x1 and z>=p.z0 and z<=p.z1 then target=building end
        if me.x>=p.x0 and me.x<p.x1+1 and me.z>=p.z0 and me.z<p.z1+1 then current=building end
      end
    end
    local function insideDoor(building)
      local e,p=building.entrance,building.footprint
      local x=e.x<p.x0 and p.x0+1 or e.x>p.x1 and p.x1-1 or e.x
      local z=e.z<p.z0 and p.z0+1 or e.z>p.z1 and p.z1-1 or e.z
      local ok=goTo(x+0.5,z+0.5,0.2,400)
      if not ok then log(string.format("storage doorway: cannot reach %d %d from %.2f %.2f %.2f",x,z,me.x,me.y,me.z)) end
      return ok
    end
    if current and current~=target then
      local e=current.entrance
      if not insideDoor(current) then return false end
      if not goTo(e.x+0.5,e.z+0.5,0.2,600) then log("storage doorway: cannot leave the building"); return false end
    end
    if target and target~=current then
      local e=target.entrance
      if not goTo(e.x+0.5,e.z+0.5,0.2,600) then log("storage doorway: cannot reach the outside entrance"); return false end
      if not insideDoor(target) then return false end
    end
  end
  return true
end

function approachContainer(x, y, z)
  if not approachBuilding(x, z) then return false end
  if not goTo(x + 0.5, z + 0.5, 2.5) then
    log(string.format("storage: cannot approach chest %d %d %d from %.2f %.2f %.2f",x,y,z,me.x,me.y,me.z))
    return false
  end
  local function aim()
    return waitUntil(function()
      lookAt(x + 0.5, y + 0.5, z + 0.5)
      return lookingAt(x, y, z) and me.container ~= nil
    end, 8)
  end
  if aim() then return true end
  for _, d in ipairs(DIRS) do
    local dx, dy, dz = x + d[1] - math.floor(me.x), y - navigationFeetY(), z + d[2] - math.floor(me.z)
    if standable(dx, dy, dz) and
        goTo(x + d[1] + 0.5, z + d[2] + 0.5, 0.15, 400) and
        goTo(x + d[1] + 0.5, z + d[2] + 0.5, 0.15, 100, y) and aim() then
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
        local visit=t and distanceTo(t.x+0.5,t.z+0.5)>2.5
        if t and approachBuilding(t.x, t.z) and goTo(t.x + 0.5, t.z + 0.5, 2.5) then
          approached = true
          if visit then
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

function storage.category(item)
  if ({granite=true,diorite=true,andesite=true,tuff=true,calcite=true,moss_block=true,moss_carpet=true,
      clay_ball=true,flint=true,snowball=true,chest=true,furnace=true})[item] then return "stone" end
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
  local woodPart=item:match("^(.-)_slab$") or item:match("^(.-)_fence$") or item:match("^(.-)_stairs$")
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

function storage.registerShared(chest, label)
  local list=memory.get("shared_storage") or {}
  for _,c in ipairs(list) do
    if c.x==chest.x and c.y==chest.y and c.z==chest.z then return end
  end
  assert(#list<16,"too many shared supply chests")
  list[#list+1]={x=chest.x,y=chest.y,z=chest.z,label=label}
  memory.set("shared_storage",list)
end

function storage.sources(category)
  local list,seen={},{}
  for _,group in ipairs({storage.chests(category),memory.get("shared_storage") or {}}) do
    for _,c in ipairs(group) do
      local key=c.x..","..c.y..","..c.z
      if not seen[key] then list[#list+1]=c; seen[key]=true end
    end
  end
  table.sort(list,function(a,b) return distanceTo(a.x,a.z)<distanceTo(b.x,b.z) end)
  return list
end

function storage.stock(category, pattern, enough)
  local total = 0
  for _, chest in ipairs(storage.sources(category)) do
    if eyeDistance(chest.x + 0.5, chest.y + 0.5, chest.z + 0.5) > 23 and
        not approachContainer(chest.x, chest.y, chest.z) then return nil, "cannot reach " .. storage.labels[category] .. " storage" end
    local seen, reason = inspectBlock(chest.x, chest.y, chest.z)
    if not seen or not seen.items then return nil, reason or storage.labels[category] .. " storage is missing" end
    storage.observeCapacity(category,chest,seen)
    for _, stack in ipairs(seen.items) do
      if stack.item:match(pattern) then total = total + stack.count end
    end
    jobs.checkpoint({phase = "checking storage", category = category})
    if enough and total>=enough then return total end
  end
  return total
end

function storage.transfer(chest, item, direction, count, slot, fromSlot)
  if count <= 0 then return 0 end
  if not approachContainer(chest.x, chest.y, chest.z) then return 0, "cannot reach storage" end
  local moved = 0
  while moved < count do
    local result, error = interactBlock("transfer", chest.x, chest.y, chest.z,
      {item = item, direction = direction, count = math.min(64, count - moved), slot = slot, fromSlot=fromSlot})
    if not result then return moved, error end
    moved = moved + result.moved
    if direction=="deposit" and result.moved==0 then storage.requestCapacity(chest) end
    if result.moved == 0 then break end
    jobs.checkpoint({phase = "transferring supplies", item = item, moved = moved})
  end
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
function storage.put(category, pattern, count)
  if count ~= nil and count <= 0 then return true end
  if countItem(pattern) == 0 then return true end
  count = math.min(count or countItem(pattern), countItem(pattern))
  local names = {}
  for _, stack in ipairs(inventory) do if stack.item:match(pattern) then names[stack.item] = true end end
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
        local wanted = math.min(count, countItem("^" .. item .. "$"))
        if wanted > 0 then count = count - storage.transfer(chest, item, "deposit", wanted) end
        if count <= 0 then return true end
      end
    end
    return false
  end
  if deposit() then return true end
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

-- Capacity belongs to a work location. Free space in a distant house must
-- not hide a full workshop chest or repeatedly send supplies across the base.
function storage.capacityGroup(chest)
  for id,entry in pairs((memory.get("settlement") or {}).buildings or {}) do
    local p=entry.plan or entry.footprint
    if p and chest.x>=p.x0 and chest.x<=p.x1 and chest.z>=p.z0 and chest.z<=p.z1 then return id end
  end
  return "unhoused"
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
    local key=storage.capacityGroup(c)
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
  elseif allObserved then pending[category]=nil; sources[category]=nil end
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

function storage.workshopReserved(item)
  local batch=memory.get("metal_batch")
  if not batch then return 0 end
  local reserve=0
  if item==batch.input then reserve=math.max(reserve,batch.inputRemaining or 0) end
  if item==batch.fuel then reserve=math.max(reserve,batch.fuelRemaining or 0) end
  if item==batch.output then reserve=math.max(reserve,batch.collected or 0) end
  return reserve
end

function storage.keep(item)
  if storage.workshopReserved(item)>0 then return true end
  if item=="cobblestone" and memory.get("surface_stone_batch") then return true end
  if item == "dirt" or item == "torch" or item == "wheat_seeds" then return true end
  if storage.requestedOutstanding(item)>0 then return true end
  for _, kind in ipairs({"axe", "pickaxe", "hoe", "shovel", "sword"}) do
    local best = bestTool(kind)
    if best and best.item == item then return true end
  end
  return false
end

function storage.requestedOutstanding(item)
  local outstanding=0
  for _,request in ipairs(memory.get("requests") or {}) do
    if request.kind=="place_chests" and item=="chest" and (request.status=="queued" or request.status=="working" or request.status=="blocked") then
      outstanding=outstanding+math.max(0,request.count-(request.chestConsumed or 0))
    end
    if request.kind=="craft" and (request.status=="queued" or request.status=="working" or request.status=="blocked") then
      for _,output in ipairs(request.outputs or {}) do
        if output.item==item and not output.unsupported then outstanding=outstanding+output.count-(output.delivered or 0) end
      end
    end
  end
  return outstanding
end

function storage.reserved(item)
  local reserve = storage.keep(item) and 1 or 0
  local cane=memory.get("sugar_cane_harvest")
  if item=="sugar_cane" and cane then reserve=math.max(reserve,cane.beforeHave+cane.expected-cane.stored) end
  for _,post in ipairs((memory.get("settlement") or {}).streetlights or {}) do
    local recovery=post.relocation and post.relocation.recovery
    if recovery then
      if item=="torch" then reserve=math.max(reserve,recovery.torch)
      elseif item==post.fence then reserve=math.max(reserve,recovery.fence) end
    end
  end
  local shifting=memory.get("storage_balance")
  if shifting and shifting.item==item then reserve=math.max(reserve,shifting.collected-shifting.stored) end
  local expansion=memory.get("storage_expansion")
  if expansion and expansion.phase~="placed" and item=="chest" then reserve=math.max(reserve,1) end
  if item=="cobblestone" and memory.get("surface_stone_batch") then reserve=countItem("^cobblestone$") end
  if item == "dirt" or item == "wheat_seeds" then reserve = 8
  elseif item == "torch" then reserve = math.max(reserve,4) end
  return math.max(reserve,storage.requestedOutstanding(item),storage.workshopReserved(item))
end

function storage.census()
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
            local entry=supplies[stack.item] or {count=0,chests={}}
            supplies[stack.item]=entry
            entry.count=entry.count+stack.count
            local listed
            for _,c in ipairs(entry.chests) do if c.key==key then listed=c end end
            if listed then listed.count=listed.count+stack.count
            else entry.chests[#entry.chests+1]={key=key,x=chest.x,y=chest.y,z=chest.z,count=stack.count} end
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

function storage.inboxState()
  local known,unknown=0,0
  for _,chest in ipairs(storage.chests("inbox")) do
    local seen,reason=inspectBlock(chest.x,chest.y,chest.z)
    if not seen or not seen.items then return nil,reason or "drop-off chest is unavailable" end
    storage.observeCapacity("inbox",chest,seen)
    for _,stack in ipairs(seen.items) do
      if storage.category(stack.item) then known=known+stack.count else unknown=unknown+stack.count end
    end
  end
  return {known=known,unknown=unknown}
end

function storage.smeltableStock()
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
local TOOL_MATERIALS = {iron = {item = "iron_ingot", category = "metals"},
  stone = {item = "cobblestone", category = "stone"}}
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
-- its container slot. Worn, custom and valuable tools stay in the chest.
function tools.withdrawHealthy(chest, kind)
  local seen, reason = toolChestView(chest)
  if not seen then return false, reason end
  local pick, pickRank
  for _, stack in ipairs(seen.items) do
    local tier, k = tools.parse(stack.item)
    if k == kind and tools.upkeepTiers[tier] and type(stack.slot) == "number" and tools.condition(stack) == "healthy" then
      local rank = UPKEEP_RANK[tier] * 100000 + stack.damage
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

function tools.fetchHealthy(kind)
  local reason
  for _, chest in ipairs(storage.chests("tools")) do
    local ok
    ok, reason = tools.withdrawHealthy(chest, kind)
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
function tools.retire(kind)
  local ok, reason = true, nil
  for _ = 1, 6 do
    tools.observe()
    local work = bestTool(kind)
    if not work or tools.carriedCondition(work) ~= "healthy" then break end
    local victim
    for _, s in ipairs(inventory) do
      local condition = tools.carriedCondition(s)
      if s.slot ~= work.slot and toolKind(s.item) == kind and (condition == "worn" or condition == "custom") then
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
function tools.craftFresh(kind, order)
  local cost = assert(TOOL_COSTS[kind], "unsupported tool kind")
  if not ensureSticks(kind == "sword" and 1 or 2) then return nil, "need wood or sticks for tools" end
  for _, tier in ipairs(order) do
    local name = tier .. "_" .. kind
    local material = TOOL_MATERIALS[tier]
    if material then
      if tier ~= "iron" or tools.ironAllowed() then
        local have = countItem("^" .. material.item .. "$")
        if have < cost then storage.fetch(material.category, "^" .. material.item .. "$", cost - have) end
        if countItem("^" .. material.item .. "$") >= cost and craftItem(name, countItem("^" .. name .. "$") + 1) then return name end
      end
    else
      if countItem("_planks$") < cost then
        storage.fetch("wood", "_planks$", cost)
        if countItem("_planks$") < cost then
          storage.fetch("wood", "_log$", 1)
          for _, stack in ipairs(inventory) do
            if stack.item:match("_log$") then craftItem(stack.item:gsub("_log$", "_planks"), 4); break end
          end
        end
      end
      if craftItem(name, countItem("^" .. name .. "$") + 1) then return name end
    end
  end
  return nil, "cannot craft a replacement " .. kind
end

-- Yielding: make sure a usable working tool of a kind is carried. A missing,
-- worn or custom tool is replaced by an observed healthy stored tool, else a
-- newly crafted one; the old copy is then stored. A worn tool stays in use
-- when nothing can replace it. Without durability metadata a carried tool
-- is accepted as before.
function ensureTool(kind)
  tools.observe()
  local carried = bestTool(kind)
  local condition = carried and tools.carriedCondition(carried)
  if condition == "healthy" or condition == "unknown" then return true end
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
    local item=type(entry)=="table" and type(entry.item)=="string" and shortId(entry.item)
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
    local item=type(entry)=="table" and type(entry.item)=="string" and shortId(entry.item) or nil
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
function crafting.make(item,target,plan,supplies)
  local pattern="^"..item.."$"
  if freeSlots()<crafting.slotsNeeded(item,plan) then return false,"need free inventory space" end
  local station=plan.table and findCraftingTable() or nil
  if plan.table and not station and crafting.ensureStation then station=crafting.ensureStation(supplies) end
  if plan.table and not station then return false,"need a crafting table" end
  for ingredient,n in pairs(plan.use) do
    local short=storage.reserved(ingredient)+n-countItem("^"..ingredient.."$")
    local entry=supplies[ingredient]
    for _,chest in ipairs(entry and entry.chests or {}) do
      if short<=0 then break end
      if chest.count>0 then
        local moved=storage.transfer(chest,ingredient,"withdraw",math.min(short,chest.count))
        chest.count,entry.count,short=chest.count-moved,entry.count-moved,short-moved
      end
    end
    if short>0 then return false,"cannot collect "..crafting.label(ingredient).." from shared storage" end
  end
  if plan.table and station and not goTo(station.x+0.5,station.z+0.5,2.5) then return false,"cannot reach a crafting table" end
  local allowance={}
  for ingredient,n in pairs(plan.use) do allowance[ingredient]=n end
  for _=1,plan.batches do
    local have=countItem(pattern)
    if have>=target then return true end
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
function storage.fixtures(remaining,key,item)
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
local function plainSlot(seen,item)
  local source,used=nil,{}
  for _,stack in ipairs(seen.items) do
    used[stack.slot]=stack
    if stack.item:gsub("^minecraft:","")==item and stack.custom==false and (not source or stack.slot<source.slot) then source=stack end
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
function settlement.levelSites(cx,cz,y,open,ground,limit)
  local r=LevelSiteRadius+3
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
    local h=floor[(x-x0)*w+z-z0]
    if not h then return nil end
    for dx=-3,3 do
      for dz=-3,3 do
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
      if not settlement.protected({x0=s.x-2,x1=s.x+2,z0=s.z-2,z1=s.z+2}) then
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
