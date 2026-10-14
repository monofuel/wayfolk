-- Skills shared by every policy. Non-yielding skills set this tick's actions
-- and return; yielding skills (goTo, mineAt, chopTree, ...) must run inside a
-- task and return true/false when done.

EYE_HEIGHT = 1.62
REACH = 4.5

local navigationFarm = nil

local function navigationFeetY()
  local ground=blocks.name(0,0,0)
  if me.onGround and (ground == "dirt_path" or ground == "farmland" or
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
  sprint(dist > 8)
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

-- A closed door one step ahead gets opened (right click), at most once a
-- second so we don't flap it shut again.
local doorAt = -math.huge
function openDoorAhead()
  if tick - doorAt < 20 then return false end
  local yaw = math.rad(me.yaw)
  local dx = math.floor(-math.sin(yaw) + 0.5)
  local dz = math.floor(math.cos(yaw) + 0.5)
  local n = navigationBlock(dx, 0, dz)
  if not (n and n:find("_door", 1, true)) then return false end
  doorAt = tick
  local x, y, z = math.floor(me.x) + dx, navigationFeetY(), math.floor(me.z) + dz
  lookAt(x + 0.5, y + 0.5, z + 0.5)
  coroutine.yield()
  local l = me.look
  if l and l.x == x and l.z == z and math.abs(l.y - y) <= 1 and
      l.block:find("_door", 1, true) then use() end
  coroutine.yield()
  return true
end

-- Local path planning over the 9x5x9 block view around the feet.

local PLANTS = {"grass", "fern", "flower", "tulip", "orchid", "allium",
  "bluet", "daisy", "poppy", "dandelion", "sapling", "vine", "bush",
  "wheat", "carrots", "potatoes", "beetroots", "_stem"}

-- Can a body move through a block with this name? Air, thin snow, small plants.
function passableName(n)
  if n == nil then return false end
  if n == "air" or n == "snow" or n == "torch" or n == "wall_torch" or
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
  if waypoint.y > navigationFeetY() and me.onGround then jump() end
  return true, waypoint
end

-- Yielding: walk to (x, z) until within dist. Walks straight while that
-- makes progress; when stuck, breaks leaves/snow in the way and follows a
-- planned route (stairs, around obstacles). False on timeout.
function surveyRouteTo(x, z, dist, deadline)
  if distanceTo(x, z) <= (dist or 1) then return true end
  if not planRoute or math.abs(x - me.x) > 24 or math.abs(z - me.z) > 24 then return false end
  local x0 = math.floor((me.x + x) / 2) - 16
  local z0 = math.floor((me.z + z) / 2) - 16
  local y0 = math.floor(me.y) - 3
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
  for _, step in ipairs(route.steps) do
    if tick >= deadline then return false end
    for _, b in ipairs(step.clear) do
      local name = blocks.name(b[1] - math.floor(me.x), b[2] - math.floor(me.y), b[3] - math.floor(me.z))
      if name ~= "air" and not mineAt(b[1], b[2], b[3], 100) then return false end
    end
    if not goTo(step.x + 0.5, step.z + 0.5, 0.15,
        math.min(160, deadline - tick), step.y) then return false end
  end
  return goTo(x, z, dist, math.max(1, deadline - tick), route.steps[#route.steps].y)
end

function goTo(x, z, dist, timeout, groundY)
  local record = memory.get("__job")
  navigationFarm = record and record.plan and (record.plan.road or record.plan.quarry) and memory.get("farm") or nil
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
    if me.blocked then
      local bx, by, bz = clearableAhead()
      if bx then mineAt(bx, by, bz, 100) end
      openDoorAhead()
    end
    if tick - lastProgress > 20 then planning = 60 end
    if tick - lastProgress > 100 then return recover() end
    local floorBlock=blocks.name(0,0,0)
    if groundY and me.onGround and (floorBlock == "dirt_path" or floorBlock == "farmland" or
        (floorBlock and floorBlock:match("_slab$"))) and groundY > me.y + 0.2 and
        groundY - me.y <= 1.2 and d <= 1.5 then
      local wasBlocked=me.blocked
      local tx, tz = math.floor(x), math.floor(z)
      local cellY=math.ceil(groundY)
      local support, body, head = inspectBlock(tx, cellY - 1, tz), inspectBlock(tx, cellY, tz), inspectBlock(tx, cellY + 1, tz)
      if not support or not body or not head or support.block == "water" or support.block == "lava" or
          passableName(support.block) or not passableName(body.block) or not passableName(head.block) then return false end
      lookAt(x, me.y + EYE_HEIGHT, z)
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
function collectDrops(radius, timeout)
  local t = tick + (timeout or 200)
  waitTicks(10)
  while tick < t do
    local best, bestDist = nil, radius or 6
    for _, d in ipairs(drops) do
      local dist = distanceTo(d.x, d.z)
      if dist <= bestDist then best, bestDist = d, dist end
    end
    if not best then return true end
    local dx, dy, dz = math.floor(best.x) - math.floor(me.x), math.floor(best.y) - math.floor(me.y), math.floor(best.z) - math.floor(me.z)
    if best.y < me.y - 0.5 and standable(dx, dy, dz) then
      goTo(math.floor(best.x) + 0.5, math.floor(best.z) + 0.5, 0.15,
        math.max(1, t - tick), math.floor(best.y))
    else
      goTo(best.x, best.z, 0.75, math.max(1, t - tick))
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
  if top and not waitUntil(function()
    local d = distanceTo(top.x + 0.5, top.z + 0.5)
    if d < 0.05 and me.vx * me.vx + me.vz * me.vz < 0.0001 and me.onGround then return true end
    lookAt(top.x + 0.5, me.y + EYE_HEIGHT, top.z + 0.5)
    if d >= 0.05 then move(math.min(0.3, d), 0) end
    return false
  end, 60) then return false end
  for _ = 1, 64 do
    local x, y, z = math.floor(me.x), math.floor(me.y + 0.01) - 1, math.floor(me.z)
    if not placed[x .. "," .. y .. "," .. z] then return true end
    if not mineAt(x, y, z, 200) then return false end
    if not waitUntil(function() return me.onGround and me.y <= y + 0.01 end, 40) then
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

-- Hotbar slot holding something we can pillar with, or nil.
function pillarSlot()
  for _, p in ipairs(PILLAR_BLOCKS) do
    local slot = hotbarSlot(p)
    if slot then return slot, p end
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
    if p.replacement then
      local site=Site.new()
      if not site:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+3,p.z+2) then return false end
      jobs.intent({kind="restore road surface",x=p.x,y=p.y,z=p.z})
      local placed=placeFurniture(site,p.x,p.y,p.z,"^"..p.replacement.."$",p.y+1)
      jobs.intent(nil)
      if not placed then return false end
      jobs.forgetExcavation(p.x..","..p.y..","..p.z)
      jobs.checkpoint({phase="restoring road surface"})
      goto continuePit
    end
    local slot = hotbarSlot("^dirt$")
    if not slot then return false end
    goTo(p.x + 0.5, p.z + 0.5, 2.5, 200)
    -- Aim at the top face of the block under the pit; using it places dirt
    -- in the pit.
    if waitUntil(function()
      selectSlot(slot)
      lookAt(p.x + 0.5, p.y, p.z + 0.5)
      return lookingAt(p.x, p.y - 1, p.z)
    end, 30) then
      use()
      coroutine.yield()
      local result = regionBlocks(p.x, p.y, p.z, p.x, p.y, p.z)
      if result and result[1] and result[1].block == "dirt" then
        jobs.forgetExcavation(p.x .. "," .. p.y .. "," .. p.z)
        jobs.checkpoint({phase = "refilling"})
      else return false end
    else return false end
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

-- The best tool of a kind ("axe", "pickaxe", ...) we carry, as an inventory
-- entry, or nil.
function bestTool(kind)
  for _, tier in ipairs(TIERS) do
    local name = tier .. "_" .. kind
    for _, s in ipairs(inventory) do
      if s.item == name then return s end
    end
  end
  return nil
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
function approachContainer(x, y, z)
  if not goTo(x + 0.5, z + 0.5, 2.5) then return false end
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
  if t then return t end
  local found = findBlocks("crafting_table", 24)
  if found and found[1] then
    t = {x = found[1].x, y = found[1].y, z = found[1].z}
    memory.set("crafting_table", t)
    return t
  end
  return nil
end

-- Yielding: craft `name` until we carry at least `count`. Stands by a
-- crafting table first when one is known (needed for 3x3 recipes). False if
-- crafting stops making progress (missing ingredients or no table).
function craftItem(name, count)
  local t = findCraftingTable()
  if t then goTo(t.x + 0.5, t.z + 0.5, 2.5) end
  for _ = 1, 16 do
    local have = countItem("^" .. name .. "$")
    if have >= (count or 1) then return true end
    craft(name)
    if not waitUntil(function() return countItem("^" .. name .. "$") > have end, 6) then
      log("crafting " .. name .. " was not confirmed; held planks=" .. countItem("_planks$") ..
        "; table=" .. tostring(t and (t.x .. "," .. t.y .. "," .. t.z)) ..
        "; feet=" .. me.x .. "," .. me.y .. "," .. me.z)
      return false
    end
  end
  return countItem("^" .. name .. "$") >= (count or 1)
end

-- Yielding: make sure we carry an axe: take one from the chest, else craft
-- a wooden axe from logs at the crafting table. True if we have one.
function ensureAxe(chest)
  if bestTool("axe") then return true end
  if not withdraw or not craft then return false end
  if chest and withdrawFrom(chest.x, chest.y, chest.z, "_axe$") and bestTool("axe") then
    log("took an axe from the chest")
    return true
  end
  local logName = nil
  for _, s in ipairs(inventory) do
    if s.item:match("_log$") and not s.item:match("^stripped") then logName = s.item break end
  end
  if not logName then return false end
  local planks = logName:gsub("_log$", "_planks")
  if craftItem(planks, 5) and craftItem("stick", 2) and craftItem("wooden_axe", 1) then
    log("crafted a wooden axe")
    return true
  end
  log("couldn't make an axe")
  return false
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
  if item:match("_axe$") or item:match("_pickaxe$") or item:match("_hoe$") or
      item:match("_shovel$") or item:match("_sword$") or item == "shears" or
      item == "bow" or item == "fishing_rod" then return "tools" end
  if item:match("_ingot$") or item:match("_nugget$") or item:match("_ore$") or
      item:match("^raw_") or item == "coal" or item == "charcoal" or
      item == "diamond" or item == "emerald" or item == "redstone" or item == "lapis_lazuli" then return "metals" end
  if item == "wheat" or item:find("seed", 1, true) or item == "bread" or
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
  if text:find("unsorted",1,true) or text:find("drop off",1,true) or text:find("drop-off",1,true) then return "inbox" end
  if text:find("food", 1, true) or text:find("seed", 1, true) or text:find("farm", 1, true) then return "food" end
  if text:find("tool", 1, true) then return "tools" end
  if text:find("metal", 1, true) or text:match("%f[%a]ores?%f[%A]") or text:find("iron", 1, true) then return "metals" end
  if text:find("stone", 1, true) or text:find("building", 1, true) then return "stone" end
  if text:find("wood", 1, true) or text:find("log", 1, true) then return "wood" end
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

function storage.stock(category, pattern)
  local total = 0
  for _, chest in ipairs(storage.chests(category)) do
    if eyeDistance(chest.x + 0.5, chest.y + 0.5, chest.z + 0.5) > 23 and
        not approachContainer(chest.x, chest.y, chest.z) then return nil, "cannot reach " .. storage.labels[category] .. " storage" end
    local seen, reason = inspectBlock(chest.x, chest.y, chest.z)
    if not seen or not seen.items then return nil, reason or storage.labels[category] .. " storage is missing" end
    for _, stack in ipairs(seen.items) do
      if stack.item:match(pattern) then total = total + stack.count end
    end
    jobs.checkpoint({phase = "checking storage", category = category})
  end
  return total
end

function storage.transfer(chest, item, direction, count, slot)
  if count <= 0 then return 0 end
  if not approachContainer(chest.x, chest.y, chest.z) then return 0, "cannot reach storage" end
  local moved = 0
  while moved < count do
    local result, error = interactBlock("transfer", chest.x, chest.y, chest.z,
      {item = item, direction = direction, count = math.min(64, count - moved), slot = slot})
    if not result then return moved, error end
    moved = moved + result.moved
    if result.moved == 0 then break end
    jobs.checkpoint({phase = "transferring supplies", item = item, moved = moved})
  end
  return moved
end

function storage.fetch(category, pattern, count)
  if count ~= nil and count <= 0 then return true end
  for _, chest in ipairs(storage.chests(category)) do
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

function storage.put(category, pattern, count)
  if count ~= nil and count <= 0 then return true end
  if countItem(pattern) == 0 then return true end
  count = count or countItem(pattern)
  local names = {}
  for _, stack in ipairs(inventory) do if stack.item:match(pattern) then names[stack.item] = true end end
  for _, chest in ipairs(storage.chests(category)) do
    for item in pairs(names) do
      local moved = storage.transfer(chest, item, "deposit", count)
      count = count - moved
      if count <= 0 then return true end
    end
  end
  return false
end

function storage.keep(item)
  if item=="cobblestone" and memory.get("surface_stone_batch") then return true end
  if item == "dirt" or item == "torch" or item == "wheat_seeds" then return true end
  for _, kind in ipairs({"axe", "pickaxe", "hoe", "shovel", "sword"}) do
    local best = bestTool(kind)
    if best and best.item == item then return true end
  end
  return false
end

function storage.sortInventory()
  local names = {}
  for _, stack in ipairs(inventory) do
    local category = storage.category(stack.item)
    if category then names[stack.item] = category end
  end
  for item, category in pairs(names) do
    local reserve = storage.keep(item) and 1 or 0
    if item=="cobblestone" and memory.get("surface_stone_batch") then reserve=countItem("^cobblestone$") end
    if item == "dirt" or item == "wheat_seeds" then reserve = 8
    elseif item == "torch" then reserve = 4 end
    local surplus = countItem("^" .. item .. "$") - reserve
    if surplus > 0 and not storage.put(category, "^" .. item .. "$", surplus) then
      return false, storage.labels[category] .. " storage is missing, full or unreachable"
    end
  end
  return true
end

function storage.inboxState()
  local known,unknown=0,0
  for _,chest in ipairs(storage.chests("inbox")) do
    local seen,reason=inspectBlock(chest.x,chest.y,chest.z)
    if not seen or not seen.items then return nil,reason or "drop-off chest is unavailable" end
    for _,stack in ipairs(seen.items) do
      if storage.category(stack.item) then known=known+stack.count else unknown=unknown+stack.count end
    end
  end
  return {known=known,unknown=unknown}
end

function storage.smeltableStock()
  local total=0
  for _,stack in ipairs(inventory) do if storage.metalRecipes[stack.item] then total=total+stack.count end end
  for _,chest in ipairs(storage.chests("metals")) do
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
  local movedStacks=0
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
      ok,reason=storage.sortInventory()
      if not ok then return false,reason end
      movedStacks=movedStacks+1
      jobs.checkpoint({phase="sorting drop-off",item=item})
      if movedStacks>=8 then return true end
    end
  end
  return true
end

function ensureSticks(count)
  if countItem("^stick$") >= count then return true end
  storage.fetch("wood", "^stick$", count - countItem("^stick$"))
  if countItem("^stick$") >= count then return true end
  if countItem("_planks$") < 2 then storage.fetch("wood", "_planks$", 2) end
  if countItem("_planks$") < 2 then
    if countItem("_log$") == 0 then storage.fetch("wood", "_log$", 1) end
    for _, stack in ipairs(inventory) do
      if stack.item:match("_log$") then craftItem(stack.item:gsub("_log$", "_planks"), 4); break end
    end
  end
  return craftItem("stick", count)
end

function ensureTool(kind)
  if bestTool(kind) then return true end
  for _, tier in ipairs(TIERS) do
    if storage.fetch("tools", "^" .. tier .. "_" .. kind .. "$", 1) then return true end
  end
  local costs = {axe = 3, pickaxe = 3, hoe = 2, shovel = 1, sword = 2}
  local cost = assert(costs[kind], "unsupported tool kind")
  if not ensureSticks(kind == "sword" and 1 or 2) then return false, "need wood or sticks for tools" end
  for _, material in ipairs({{tier = "iron", item = "iron_ingot", category = "metals"},
      {tier = "stone", item = "cobblestone", category = "stone"}}) do
    local have = countItem("^" .. material.item .. "$")
    if have < cost then storage.fetch(material.category, "^" .. material.item .. "$", cost - have) end
    if countItem("^" .. material.item .. "$") >= cost and craftItem(material.tier .. "_" .. kind, 1) then return true end
  end
  if countItem("_planks$") < cost then
    storage.fetch("wood", "_planks$", cost)
    if countItem("_planks$") < cost then
      storage.fetch("wood", "_log$", 1)
      for _, stack in ipairs(inventory) do
        if stack.item:match("_log$") then craftItem(stack.item:gsub("_log$", "_planks"), 4); break end
      end
    end
  end
  if craftItem("wooden_" .. kind, 1) then return true end
  return false, "cannot craft a replacement " .. kind
end
