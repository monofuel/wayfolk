-- Building under survival rules: a site map from region scans, placing a
-- block by aiming at a visible face of a neighbour (like a player), and
-- building a blueprint ({x, y, z, item} cells) from a set of standing spots.

local FACE_NORMAL = {
  [0] = {0, -1, 0}, [1] = {0, 1, 0}, [2] = {0, 0, -1},
  [3] = {0, 0, 1}, [4] = {-1, 0, 0}, [5] = {1, 0, 0},
}

-- Neighbour offsets, with the face of that neighbour pointing back at the
-- target cell.
local SUPPORTS = {
  {0, -1, 0, 1}, {0, 1, 0, 0}, {0, 0, -1, 3},
  {0, 0, 1, 2}, {-1, 0, 0, 5}, {1, 0, 0, 4},
}

local PLACE_EYE_HEIGHT = 1.27

-- Site map: block names by position, kept current as we change things.
Site = {}
Site.__index = Site

function Site.new()
  return setmetatable({cells = {}}, Site)
end

local function replaceableSite(name)
  return not name or name == "air" or name == "snow" or name == "grass" or
    name == "tall_grass" or name == "fern" or name == "large_fern" or name == "dead_bush"
end

function Site:get(x, y, z)
  return self.cells[x .. "," .. y .. "," .. z]
end

function Site:set(x, y, z, name)
  self.cells[x .. "," .. y .. "," .. z] = name
end

function Site:solid(x, y, z)
  local n = self:get(x, y, z)
  return n ~= nil and not passableName(n)
end

-- Yielding: (re)scan a box into the map. False if a query timed out.
function Site:scan(x1, y1, z1, x2, y2, z2)
  self.bounds = {x1, y1, z1, x2, y2, z2}
  for bx = x1, x2, 16 do
    for by = y1, y2, 16 do
      for bz = z1, z2, 16 do
        local ex, ey, ez = math.min(bx + 15, x2), math.min(by + 15, y2), math.min(bz + 15, z2)
        local r = regionBlocks(bx, by, bz, ex, ey, ez)
        if not r then return false end
        for x = bx, ex do
          for y = by, ey do
            for z = bz, ez do self:set(x, y, z, nil) end
          end
        end
        for _, b in ipairs(r) do self:set(b.x, b.y, b.z, b.block) end
      end
    end
  end
  return true
end

-- Hotbar slot holding an item matching pattern, swapping it up from the
-- main inventory if needed. Yielding when it swaps.
function toHotbar(pattern, keep)
  local slot = hotbarSlot(pattern)
  if slot then return slot end
  local from = nil
  for _, s in ipairs(inventory) do
    if s.slot >= 9 and s.item:match(pattern) then from = s.slot break end
  end
  if not from then return nil end
  local used = {}
  for _, s in ipairs(inventory) do used[s.slot] = s end
  local to = nil
  for i = 0, 8 do
    if not used[i] then to = i break end
  end
  if not to then
    for i = 8, 0, -1 do
      local s = used[i]
      if not (s.item:match("_axe$") or (keep and s.item:match(keep))) then to = i break end
    end
  end
  if not to then return nil end
  swapSlots(from, to)
  waitTicks(2)
  return hotbarSlot(pattern)
end

local function eyeAt(feetX, feetY, feetZ)
  return feetX, feetY + PLACE_EYE_HEIGHT, feetZ
end

local function visibleSupport(site, ex, ey, ez, px, py, pz, nx, ny, nz)
  local p = {math.floor(ex), math.floor(ey), math.floor(ez)}
  local origin, delta = {ex, ey, ez}, {px - ex, py - ey, pz - ez}
  local step, nextT, stride = {}, {}, {}
  for i = 1, 3 do
    step[i] = delta[i] > 0 and 1 or -1
    stride[i] = delta[i] == 0 and math.huge or math.abs(1 / delta[i])
    nextT[i] = delta[i] == 0 and math.huge or
      (p[i] + (step[i] > 0 and 1 or 0) - origin[i]) / delta[i]
  end
  while true do
    if p[1] == nx and p[2] == ny and p[3] == nz then return true end
    if site:solid(p[1], p[2], p[3]) then return false end
    local t = math.min(nextT[1], nextT[2], nextT[3])
    if t >= 1 - 0.00001 then return true end
    for i = 1, 3 do
      if nextT[i] <= t + 0.00001 then
        p[i] = p[i] + step[i]
        nextT[i] = nextT[i] + stride[i]
      end
    end
  end
end

-- The support and aim point for placing at (x, y, z) from an eye position,
-- or nil when no visible face of a solid neighbour is in reach.
function placementFrom(site, ex, ey, ez, x, y, z, after, visible, belowOnly)
  for i, s in ipairs(SUPPORTS) do
    local nx, ny, nz, face = x + s[1], y + s[2], z + s[3], s[4]
    if i > (after or 0) and (not belowOnly or i==1) and site:solid(nx, ny, nz) then
      local px, py, pz = x + 0.5 + s[1] * 0.5, y + 0.5 + s[2] * 0.5, z + 0.5 + s[3] * 0.5
      local n = FACE_NORMAL[face]
      local dx, dy, dz = ex - px, ey - py, ez - pz
      if dx * n[1] + dy * n[2] + dz * n[3] > 0.05 and
          math.sqrt(dx * dx + dy * dy + dz * dz) <= REACH - 0.25 and
          (not visible or visibleSupport(site, ex, ey, ez, px, py, pz, nx, ny, nz)) then
        return nx, ny, nz, face, px, py, pz, i
      end
    end
  end
  return nil
end

-- Would a folk standing with feet at (fx, fy, fz) overlap block (x, y, z)?
function bodyOverlaps(fx, fy, fz, x, y, z)
  return x < fx + 0.3 and x + 1 > fx - 0.3 and z < fz + 0.3 and z + 1 > fz - 0.3 and
    y < fy + 1.8 and y + 1 > fy
end

-- Yielding: place an item matching pattern at (x, y, z) from where we
-- stand. True once the block is there.
function placeAt(site, x, y, z, pattern, options)
  if site:solid(x, y, z) then return true end
  local slot = toHotbar(pattern, "^dirt$")
  if not slot then return false end
  local crouch=not options or options.crouch~=false
  local eyeHeight=crouch and PLACE_EYE_HEIGHT or EYE_HEIGHT
  sneak(crouch)
  coroutine.yield()
  if bodyOverlaps(me.x, me.y, me.z, x, y, z) then return false end
  local vegetation=site:get(x,y,z)
  if vegetation=="tall_grass" or vegetation=="large_fern" then
    sneak(false)
    if not mineAt(x,y,z,100,vegetation) then return false end
    site:set(x,y,z,nil)
    sneak(crouch)
    coroutine.yield()
  end
  if site:get(x, y, z) == "snow" then
    local dx, dz = me.x - x - 0.5, me.z - z - 0.5
    local ax, az, behind = x + 0.5, z + 0.5, nil
    if math.abs(dx) >= math.abs(dz) then
      ax = dx < 0 and x + 0.99 or x + 0.01
      behind = function(hit) return dx < 0 and hit.x > x or dx >= 0 and hit.x < x end
    else
      az = dz < 0 and z + 0.99 or z + 0.01
      behind = function(hit) return dz < 0 and hit.z > z or dz >= 0 and hit.z < z end
    end
    sneak(crouch)
    lookAt(ax, y + 0.2, az, eyeHeight)
    coroutine.yield()
    local thin = me.look and behind(me.look)
    if not thin then
      sneak(false)
      coroutine.yield()
      if not mineAt(x, y, z, 60, "snow") then return false end
      local seen = regionBlocks(x, y, z, x, y, z)
      if not seen or (seen[1] and seen[1].block == "snow") then return false end
      site:set(x, y, z, seen[1] and seen[1].block or nil)
      if seen[1] then return seen[1].block:match(pattern) ~= nil end
      sneak(crouch)
      coroutine.yield()
    end
  end
  local ex, ey, ez = me.x,me.y+eyeHeight,me.z
  local belowOnly=pattern:find("_slab",1,true)~=nil or options and options.belowOnly
  local nx, ny, nz, face, px, py, pz, support = placementFrom(site, ex, ey, ez, x, y, z,nil,nil,belowOnly)
  if not nx then return false end
  local aimed = false
  while nx and not aimed do
    for _, offset in ipairs({{0, 0}, {0.25, 0}, {-0.25, 0}, {0, 0.25}, {0, -0.25}}) do
      local ax, ay, az = px, py, pz
      if face <= 1 then
        ax, az = px + offset[1], pz + offset[2]
      elseif face <= 3 then
        ax, ay = px + offset[1], py + offset[2]
      else
        az, ay = pz + offset[1], py + offset[2]
      end
      if visibleSupport(site, ex, ey, ez, ax, ay, az, nx, ny, nz) then
        sneak(crouch)
        selectSlot(slot)
        lookAt(ax, ay, az, eyeHeight)
        coroutine.yield()
        if waitUntil(function()
          sneak(crouch)
          selectSlot(slot)
          lookAt(ax, ay, az, eyeHeight)
          local l = me.look
          return l ~= nil and ((l.x == nx and l.y == ny and l.z == nz and l.face == face) or
            (l.x == x and l.y == y and l.z == z and replaceableSite(l.block)))
        end, 5) then
          aimed = true
          break
        end
      end
    end
    if not aimed then
      sneak(crouch)
      coroutine.yield()
      nx, ny, nz, face, px, py, pz, support = placementFrom(site, ex, ey, ez, x, y, z, support,nil,belowOnly)
    end
  end
  if not aimed then return false end
  sneak(crouch)
  use()
  coroutine.yield()
  local placedName
  local placed = waitUntil(function()
    sneak(crouch)
    lookAt(x + 0.5, y + 0.5, z + 0.5, eyeHeight)
    placedName = blocks.name(x - math.floor(me.x), y - math.floor(me.y), z - math.floor(me.z))
    if placedName and placedName:match(pattern) then return true end
    if lookingAt(x, y, z) and me.look.block:match(pattern) then
      placedName = me.look.block
      return true
    end
    return false
  end, 6)
  if not placed then
    local result = regionBlocks(x, y, z, x, y, z)
    if result and result[1] and result[1].block:match(pattern) then
      placedName, placed = result[1].block, true
    end
  end
  if placed then
    site:set(x, y, z, placedName)
    jobs.checkpoint({phase = "building", placed = {x = x, y = y, z = z, block = placedName}})
  end
  return placed
end

-- Standing spots: {x, z, h} where h is how many pillar blocks to stand on
-- above the ground at floorY.

local function spotKey(spot)
  return spot.x .. "," .. spot.z .. "," .. spot.h
end

local function spotScore(site, spot, floorY, cells, failed, scaffoldCount)
  if spot.h > scaffoldCount then return 0 end
  for y = floorY + 1, floorY + 2 + spot.h do
    if site:solid(spot.x, y, spot.z) then return 0 end
  end
  local fx, fy, fz = spot.x + 0.5, floorY + 1 + spot.h, spot.z + 0.5
  local ex, ey, ez = eyeAt(fx, fy, fz)
  local n = 0
  local r2 = (REACH + 1) * (REACH + 1)
  for i, c in ipairs(cells) do
    if i % 16 == 0 then coroutine.yield() end
    local dx, dy, dz = c.x + 0.5 - ex, c.y + 0.5 - ey, c.z + 0.5 - ez
    if dx * dx + dy * dy + dz * dz <= r2 and not site:solid(c.x, c.y, c.z) and not failed[spotKey(spot) .. ":" .. c.x .. "," .. c.y .. "," .. c.z] and
        not bodyOverlaps(fx, fy, fz, c.x, c.y, c.z) and
        placementFrom(site, ex, ey, ez, c.x, c.y, c.z, nil, true) then
      n = n + 1
    end
  end
  return n
end

-- Yielding: mine our own pillar back down and forget it in the site map.
function comeDown(site, pillar)
  if not next(pillar) then return end
  local keys = {}
  for k in pairs(pillar) do keys[#keys + 1] = k end
  pillarDown(pillar)
  for _, k in ipairs(keys) do
    if not pillar[k] then site.cells[k] = nil end
  end
  collectDrops(3)
end

local function nextLayer(site, cells)
  local lowest = math.huge
  local layer = {}
  for _, c in ipairs(cells) do
    if not site:solid(c.x, c.y, c.z) then
      if c.y < lowest then lowest, layer = c.y, {} end
      if c.y == lowest then layer[#layer + 1] = c end
    end
  end
  return layer
end

local function walkSite(site, x, z, floorY)
  local sx, sz = math.floor(me.x), math.floor(me.z)
  local tx, tz = math.floor(x), math.floor(z)
  local function key(cx, cz) return cx .. "," .. cz end
  local function open(cx, cz)
    return site:solid(cx, floorY, cz) and
      passableName(site:get(cx, floorY + 1, cz) or "air") and
      passableName(site:get(cx, floorY + 2, cz) or "air")
  end
  if not open(tx, tz) then return false end
  local start = {x = sx, z = sz}
  local prev = {[key(sx, sz)] = false}
  local queue, head, goal = {start}, 1, nil
  while head <= #queue do
    local c = queue[head]
    head = head + 1
    if c.x == tx and c.z == tz then goal = c break end
    for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
      local nx, nz = c.x + d[1], c.z + d[2]
      local k = key(nx, nz)
      if prev[k] == nil and open(nx, nz) then
        prev[k] = c
        queue[#queue + 1] = {x = nx, z = nz}
      end
    end
  end
  if not goal then return false end
  local path = {}
  while goal ~= start do
    path[#path + 1] = goal
    goal = prev[key(goal.x, goal.z)]
  end
  for i = #path, 1, -1 do
    local p = path[i]
    if not goTo(p.x + 0.5, p.z + 0.5, 0.15, 100, floorY + 1) then return false end
  end
  return goTo(x, z, 0.15, 100, floorY + 1)
end

-- Yielding: build every cell of a blueprint, choosing standing spots as
-- needed. Pillars (dirt) are taken down again. True when complete.
function buildBlueprint(site, cells, spots, floorY)
  local pillar = {}
  local current = nil
  local failed = {}
  local unreachable = {}
  for _ = 1, 200 do
    local progress = true
    while progress do
      progress = false
      for _, c in ipairs(nextLayer(site, cells)) do
        local key = (current and spotKey(current) or "") .. ":" .. c.x .. "," .. c.y .. "," .. c.z
        if not site:solid(c.x, c.y, c.z) and not failed[key] then
          local ex, ey, ez = eyeAt(me.x, me.y, me.z)
          if not bodyOverlaps(me.x, me.y, me.z, c.x, c.y, c.z) and
              placementFrom(site, ex, ey, ez, c.x, c.y, c.z) then
            if placeAt(site, c.x, c.y, c.z, c.item) then
              progress = true
              failed = {}
              break
            end
            failed[key] = true
            if not toHotbar(c.item, "^dirt$") then
              log("build: out of " .. c.item)
              comeDown(site, pillar)
              return false
            end
          end
        end
      end
    end
    if site.bounds then
      local previous = site.cells
      site.cells = {}
      if not site:scan(table.unpack(site.bounds)) then
        comeDown(site, pillar)
        return false
      end
      local changed = false
      for k, v in pairs(previous) do if site.cells[k] ~= v then changed = true break end end
      if not changed then
        for k, v in pairs(site.cells) do if previous[k] ~= v then changed = true break end end
      end
      if changed then failed, unreachable = {}, {} end
    end
    local left = 0
    for _, c in ipairs(cells) do
      if not site:solid(c.x, c.y, c.z) then left = left + 1 end
    end
    log("build: choosing a spot for " .. left .. " blocks")
    if left == 0 then
      comeDown(site, pillar)
      return true
    end
    jobs.checkpoint({phase = "choosing building position", remaining = left})
    local best, bestScore = nil, 0
    local scaffoldCount=countItem("^dirt$")+countItem("_planks$")
    for _ in pairs(pillar) do scaffoldCount=scaffoldCount+1 end
    for _, spot in ipairs(spots) do
      coroutine.yield()
      if spot ~= current and not unreachable[spotKey(spot)] then
        local score = spotScore(site, spot, floorY, nextLayer(site, cells), failed, scaffoldCount)
        if score > bestScore then best, bestScore = spot, score end
      end
    end
    if not best then
      log("build: stuck with " .. left .. " blocks left")
      for _, c in ipairs(nextLayer(site, cells)) do
        log(string.format("build: unplaced %d %d %d", c.x, c.y, c.z))
      end
      comeDown(site, pillar)
      return false
    end
    log(string.format("build: moving to %d %d, pillar %d, score %d", best.x, best.z, best.h, bestScore))
    comeDown(site, pillar)
    if not walkSite(site, best.x + 0.5, best.z + 0.5, floorY) then
      log(string.format("build: can't reach spot %d %d from %.2f %.2f %.2f, ground %s", best.x, best.z, me.x, me.y, me.z, tostring(blocks.name(0, -1, 0))))
      unreachable[spotKey(best)] = true
    else
      for _ = 1, best.h do
        local scaffoldPattern=countItem("^dirt$") > 0 and "^dirt$" or "_planks$"
        if toHotbar(scaffoldPattern) == nil then unreachable[spotKey(best)]=true; break end
        local px, py, pz, material = pillarStep(scaffoldPattern)
        if not px then unreachable[spotKey(best)] = true break end
        pillar[px .. "," .. py .. "," .. pz] = true
        site:set(px, py, pz, material)
      end
      current = best
    end
  end
  return false
end

-- A house -------------------------------------------------------------

-- A plan for a box house: outer footprint x0..x1, z0..z1 standing on the
-- ground at floorY, walls `height` blocks high, a flat roof, and a door in
-- the middle of one wall ("west", "east", "north" or "south").
function housePlan(x0, z0, x1, z1, floorY, wood, door)
  local plan = {x0 = x0, z0 = z0, x1 = x1, z1 = z1, floorY = floorY, height = 3,
    planks = wood .. "_planks", door = wood .. "_door", log = wood .. "_log"}
  local mx, mz = math.floor((x0 + x1) / 2), math.floor((z0 + z1) / 2)
  local doors = {west = {x0, mz}, east = {x1, mz}, north = {mx, z0}, south = {mx, z1}}
  local d = doors[door or "west"]
  plan.doorX, plan.doorZ = d[1], d[2]
  return plan
end

local function inside(plan, x, z)
  return x > plan.x0 and x < plan.x1 and z > plan.z0 and z < plan.z1
end

local function onEdge(plan, x, z)
  return x >= plan.x0 and x <= plan.x1 and z >= plan.z0 and z <= plan.z1 and
    not inside(plan, x, z)
end

local function isDoor(plan, x, y, z)
  return x == plan.doorX and z == plan.doorZ and
    (y == plan.floorY + 1 or y == plan.floorY + 2)
end

-- Blueprint cells, in build order: floor gaps, walls bottom-up, roof.
function houseCells(plan)
  local cells = {}
  local item = "^" .. plan.planks .. "$"
  local y0 = plan.floorY
  for x = plan.x0, plan.x1 do
    for z = plan.z0, plan.z1 do
      cells[#cells + 1] = {x = x, y = y0, z = z, item = item, floor = true}
    end
  end
  for y = y0 + 1, y0 + plan.height do
    for x = plan.x0, plan.x1 do
      for z = plan.z0, plan.z1 do
        if onEdge(plan, x, z) and not isDoor(plan, x, y, z) then
          cells[#cells + 1] = {x = x, y = y, z = z, item = item}
        end
      end
    end
  end
  for x = plan.x0, plan.x1 do
    for z = plan.z0, plan.z1 do
      cells[#cells + 1] = {x = x, y = y0 + plan.height + 1, z = z, item = item}
    end
  end
  return cells
end

-- Standing spots inside the house, at ground level and on 1-2 block pillars.
function houseSpots(site, plan)
  local spots = {}
  for h = 0, 2 do
    for x = plan.x0 - 1, plan.x1 + 1 do
      for z = plan.z0 - 1, plan.z1 + 1 do
        local free = not onEdge(plan, x, z) and site:solid(x, plan.floorY, z)
        for y = plan.floorY + 1, plan.floorY + 2 + h do
          if site:solid(x, y, z) and not (h > 0 and y <= plan.floorY + h and
              site:get(x, y, z) == "dirt") then
            free = false
          end
        end
        if free then spots[#spots + 1] = {x = x, z = z, h = h} end
      end
    end
  end
  return spots
end

local function scanSite(site, plan)
  return site:scan(plan.x0 - 2, plan.floorY - 1, plan.z0 - 2,
    plan.x1 + 2, plan.floorY + plan.height + 4, plan.z1 + 2)
end

-- Is this one of the blocks we keep (things already in the house)?
local function keeper(name)
  return name:find("chest", 1, true) or name == "crafting_table" or
    name:find("furnace", 1, true) or name:find("_planks", 1, true) or
    name:find("_door", 1, true)
end

-- Yielding: clear the footprint and a 2-block margin: whole trees, leaves,
-- plants, and any lumps inside the house. False if something
-- couldn't be cleared.
function clearSite(site, plan)
  local unclearable = {}
  for _ = 1, 30 do
    if not scanSite(site, plan) then return false end
    local logs, todo = {}, {}
    for key, name in pairs(site.cells) do
      local x, y, z = key:match("(-?%d+),(-?%d+),(-?%d+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if y > plan.floorY and name ~= "snow" and not unclearable[key] then
        if name:match("_log$") then
          local col = x .. "," .. z
          if not logs[col] or logs[col].y > y then logs[col] = {x = x, y = y, z = z} end
        elseif clearable(name) and name ~= "grass_block" and y <= plan.floorY + plan.height + 2 then
          todo[#todo + 1] = {x = x, y = y, z = z, block = name}
        elseif x >= plan.x0 and x <= plan.x1 and z >= plan.z0 and z <= plan.z1 and
            y <= plan.floorY + plan.height + 1 and not keeper(name) then
          todo[#todo + 1] = {x = x, y = y, z = z, block = name}
        end
      end
    end
    local tree = nil
    for _, l in pairs(logs) do
      if not tree or distanceTo(l.x + 0.5, l.z + 0.5) < distanceTo(tree.x + 0.5, tree.z + 0.5) then
        tree = l
      end
    end
    if tree then
      status("clearing a tree off the house site")
      if chopTree(tree.x, tree.y, tree.z) == 0 then
        unclearable[tree.x .. "," .. tree.y .. "," .. tree.z] = true
        log("clearSite: can't chop the tree at " .. tree.x .. " " .. tree.z)
      end
    elseif #todo == 0 then
      for k in pairs(unclearable) do
        local x, _, z = k:match("(-?%d+),(-?%d+),(-?%d+)")
        x, z = tonumber(x), tonumber(z)
        if x >= plan.x0 and x <= plan.x1 and z >= plan.z0 and z <= plan.z1 then return false end
      end
      return true
    else
      status("clearing the house site")
      table.sort(todo, function(a, b)
        local da, db = distanceTo(a.x + 0.5, a.z + 0.5), distanceTo(b.x + 0.5, b.z + 0.5)
        if math.abs(da - db) > 0.5 then return da < db end
        return a.y > b.y
      end)
      local cleared = 0
      for i = 1, math.min(#todo, 12) do
        local b = todo[i]
        if distanceTo(b.x + 0.5, b.z + 0.5) > 3 then
          goTo(b.x + 0.5, b.z + 0.5, 2.5, 200)
        end
        if mineAt(b.x, b.y, b.z, 200, b.block) then
          cleared = cleared + 1
        else
          unclearable[b.x .. "," .. b.y .. "," .. b.z] = true
          if b.x >= plan.x0 and b.x <= plan.x1 and b.z >= plan.z0 and b.z <= plan.z1 then
            log("clearSite: can't clear " .. b.x .. " " .. b.y .. " " .. b.z)
          end
        end
      end
      collectDrops(6)
    end
  end
  return false
end

-- Yielding: craft until carrying `count` of an item (craftItem stops after
-- 16 batches). False when it stops making progress.
local function craftUpTo(name, count)
  while countItem("^" .. name .. "$") < count do
    local before = countItem("^" .. name .. "$")
    craftItem(name, count)
    if countItem("^" .. name .. "$") <= before then return false end
  end
  return true
end

-- Yielding: get planks and a door for what's left to build, from logs in
-- the chest. False if there isn't enough wood.
function gatherHouseMaterials(site, plan, chest)
  local need = 0
  for _, c in ipairs(houseCells(plan)) do
    if not site:solid(c.x, c.y, c.z) then need = need + 1 end
  end
  local doorPresent = (site:get(plan.doorX, plan.floorY + 1, plan.doorZ) or ""):find("_door", 1, true)
  local wantDoor = (doorPresent or countItem("^" .. plan.door .. "$") > 0) and 0 or 1
  local planksWanted = need + wantDoor * 6 + (countItem("^dirt$") < 3 and 3 or 0)
  local missing = planksWanted - countItem("^" .. plan.planks .. "$")
  status("getting wood for the house (" .. need .. " blocks to place)")
  if missing > 0 and chest then
    -- Make room: saplings and seeds go in the chest.
    depositInto(chest.x, chest.y, chest.z, "_sapling$")
    depositInto(chest.x, chest.y, chest.z, "seeds$")
    if countItem("^" .. plan.log .. "$") * 4 < missing then
      withdrawFrom(chest.x, chest.y, chest.z, "^" .. plan.log .. "$")
    end
  end
  if missing > 0 then
    craftUpTo(plan.planks, planksWanted)
  end
  if wantDoor > 0 then
    craftUpTo(plan.door, 1)
  end
  if chest and countItem("^" .. plan.log .. "$") > 0 then
    depositInto(chest.x, chest.y, chest.z, "^" .. plan.log .. "$")
  end
  if countItem("^" .. plan.planks .. "$") < need then
    log("house: only " .. countItem("^" .. plan.planks .. "$") .. " of " .. need .. " planks")
    return false
  end
  return true
end

-- Yielding: hang the door from inside the house, on the floor block.
function placeDoor(site, plan)
  local y = plan.floorY + 1
  local cur = site:get(plan.doorX, y, plan.doorZ) or ""
  if cur:find("_door", 1, true) then return true end
  local dx = plan.doorX == plan.x0 and 1 or plan.doorX == plan.x1 and -1 or 0
  local dz = plan.doorZ == plan.z0 and 1 or plan.doorZ == plan.z1 and -1 or 0
  -- Stand two blocks in, facing the doorway.
  local sx, sz = plan.doorX + dx * 2, plan.doorZ + dz * 2
  if not walkSite(site, sx + 0.5, sz + 0.5, plan.floorY) then return false end
  if not placeAt(site, plan.doorX, y, plan.doorZ, "^" .. plan.door .. "$") then
    return false
  end
  site:set(plan.doorX, y + 1, plan.doorZ, site:get(plan.doorX, y, plan.doorZ))
  return true
end

-- Yielding: the whole job. Clear, gather, build, hang the door. Safe to
-- rerun; it picks up wherever the world is.
function buildHouse(plan, chest)
  local site = Site.new()
  log("house: clearing")
  if not clearSite(site, plan) then
    log("house: couldn't clear the site")
    return false
  end
  log("house: materials")
  if not gatherHouseMaterials(site, plan, chest) then return false end
  status("building the house")
  -- Get inside through the doorway before the walls go up around us.
  local cx, cz = math.floor((plan.x0 + plan.x1) / 2), math.floor((plan.z0 + plan.z1) / 2)
  if not inside(plan, math.floor(me.x), math.floor(me.z)) then
    local dx = plan.doorX == plan.x0 and 1 or plan.doorX == plan.x1 and -1 or 0
    local dz = plan.doorZ == plan.z0 and 1 or plan.doorZ == plan.z1 and -1 or 0
    goTo(plan.doorX + 0.5 - dx * 2, plan.doorZ + 0.5 - dz * 2, 0.6, 400)
    goTo(plan.doorX + 0.5 + dx * 2, plan.doorZ + 0.5 + dz * 2, 0.6, 400)
  end
  if not scanSite(site, plan) then return false end
  log("house: building")
  local ok = buildBlueprint(site, houseCells(plan), houseSpots(site, plan), plan.floorY)
  if not ok then
    log("house: blueprint unfinished")
    return false
  end
  status("hanging the door")
  if not placeDoor(site, plan) then
    log("house: couldn't place the door")
    return false
  end
  log("house: done")
  return true
end

local function useOnTop(x, y, z, item, resultY, expected)
  local slot = toHotbar(item)
  if not slot then return false end
  if not waitUntil(function()
    selectSlot(slot)
    lookAt(x + 0.5, y + 0.9, z + 0.5)
    return lookingAt(x, y, z) and me.look.face == 1
  end, 20) then
    local hit = me.look
    log("planting aim failed: target " .. x .. "," .. y .. "," .. z .. " feet " .. me.x .. "," .. me.y .. "," .. me.z ..
      " hit " .. (hit and (hit.x .. "," .. hit.y .. "," .. hit.z .. " " .. hit.block .. " face " .. hit.face) or "none"))
    return false
  end
  use()
  coroutine.yield()
  local used = waitUntil(function()
    return blocks.name(x - math.floor(me.x), resultY - math.floor(me.y), z - math.floor(me.z)) == expected
  end, 10)
  if not used then log("planting confirmation failed: " .. tostring(blocks.name(x - math.floor(me.x), resultY - math.floor(me.y), z - math.floor(me.z)))) end
  return used
end

function beginFarm(plan)
  jobs.plan(plan)
  local y = plan.floorY
  local torchX = plan.torchX or math.floor((plan.x0 + plan.x1) / 2)
  local torchZ = plan.torchZ or math.floor((plan.z0 + plan.z1) / 2)
  if not goTo(torchX + 0.5, torchZ + 0.5, 2, 600) then return false end
  local site = Site.new()
  if not site:scan(plan.x0 - 1, y, plan.z0 - 1, plan.x1 + 1, y + 2, plan.z1 + 1) then return false end
  if site:get(torchX, y + 1, torchZ) ~= "torch" and
      not placeAt(site, torchX, y + 1, torchZ, "^torch$") then return false end
  local planted = 0
  for x = plan.x0, plan.x1 do
    for z = plan.z0, plan.z1 do
      if not (x == torchX and z == torchZ) then
        if site:get(x, y + 1, z) == "wheat" then
          planted = planted + 1
        elseif countItem("^wheat_seeds$") > 0 then
          local ground = site:get(x, y, z)
          if ground == "grass_block" or ground == "dirt" or ground == "farmland" then
            if not goTo(x + 0.5, z + 0.5, 2, 300) then return false end
            if site:get(x, y + 1, z) == "snow" and not mineAt(x, y + 1, z, 100, "snow") then return false end
            if ground ~= "farmland" and not useOnTop(x, y, z, "_hoe$", y, "farmland") then return false end
            if not useOnTop(x, y, z, "^wheat_seeds$", y + 1, "wheat") then return false end
            site:set(x, y, z, "farmland")
            site:set(x, y + 1, z, "wheat")
            planted = planted + 1
            jobs.checkpoint({phase = "planting", planted = planted})
          end
        end
      end
    end
  end
  memory.set("farm_planted", planted)
  log("farm: " .. planted .. " wheat crops planted")
  return planted > 0
end

function placeFurniture(site, x, y, z, pattern, feetY, allowed, options)
  feetY = feetY or y
  local spots = {{x, z + 1}, {x - 1, z}, {x, z - 1}, {x + 1, z}}
  table.sort(spots, function(a, b) return distanceTo(a[1], a[2]) < distanceTo(b[1], b[2]) end)
  for _, spot in ipairs(spots) do
    local sx, sz = spot[1], spot[2]
    if (not allowed or allowed(sx, sz)) and site:solid(sx, feetY - 1, sz) and passableName(site:get(sx, feetY, sz) or "air") and
        passableName(site:get(sx, feetY + 1, sz) or "air") and
        goTo(sx + 0.5, sz + 0.5, 0.2, 400) and goTo(sx + 0.5, sz + 0.5, 0.2, 100, feetY) then
      jobs.intent({kind = "furniture placement", x = x, y = y, z = z})
      local placed = placeAt(site, x, y, z, pattern, options)
      jobs.intent(nil)
      if placed then return true end
    end
  end
  return false
end

function setupStorage(house)
  if not house or house.x1 - house.x0 < 6 or house.z1 - house.z0 < 6 then
    return false, "need a house with room for shared storage"
  end
  local wood = storage.chests("wood")[1]
  if not wood then return false, "need a designated wood chest" end
  if #((memory.get("storage") or {}).wood or {}) == 0 then storage.register("wood", wood) end
  local y = house.floorY + 1
  local plan = {
    {category = "food", x = house.x0 + 2, z = house.z0 + 1},
    {category = "tools", x = house.x1 - 2, z = house.z0 + 1},
    {category = "stone", x = house.x1 - 1, z = math.floor((house.z0 + house.z1) / 2)},
    {category = "metals", x = house.x1 - 2, z = house.z1 - 1},
  }
  for _, cell in ipairs(plan) do
    if #storage.chests(cell.category) == 0 then
      local site = Site.new()
      if not goTo(cell.x + 0.5, cell.z + 0.5, 2.5, 400) or
          not site:scan(house.x0, house.floorY, house.z0, house.x1, y + 1, house.z1) then
        return false, "cannot reach storage site"
      end
      if site:get(cell.x, y, cell.z) ~= nil then return false, "storage site is occupied" end
      if site:get(cell.x, y + 1, cell.z) ~= nil then return false, "storage chest needs clear space above it" end
      if countItem("^chest$") == 0 then
        local species = house.wood or "oak"
        if countItem("^" .. species .. "_planks$") < 8 then
          if countItem("^" .. species .. "_log$") == 0 and
              not storage.fetch("wood", "^" .. species .. "_log$", 2) then return false, "need wood for storage chests" end
          if not craftItem(species .. "_planks", 8) then return false, "cannot craft chest planks" end
        end
        if not craftItem("chest", 1) then return false, "cannot craft a chest" end
      end
      if not placeFurniture(site, cell.x, y, cell.z, "^chest$") then return false, "cannot place storage chest" end
      local observed = regionBlocks(cell.x, y, cell.z, cell.x, y, cell.z)
      if not observed or not observed[1] or observed[1].block ~= "chest" then return false, "storage placement was not confirmed" end
      storage.register(cell.category, {x = cell.x, y = y, z = cell.z})
      jobs.intent(nil)
      log("storage: " .. storage.labels[cell.category] .. " at " .. cell.x .. " " .. y .. " " .. cell.z)
      jobs.checkpoint({phase = "setting up storage", category = cell.category})
    end
  end
  return true
end

function maintainFarm(plan)
  if not plan then return false, "need a remembered farm" end
  jobs.plan(plan)
  local harvested, planted = 0, 0
  for x = plan.x0, plan.x1 do
    for z = plan.z0, plan.z1 do
      local y = plan.floorY + 1
      local crop, error = inspectBlock(x, y, z)
      if not crop then return false, error end
      if crop.block == "wheat" and crop.age == crop.maxAge then
        if not goTo(x + 0.5, z + 0.5, 2, 300) then return false, "cannot reach mature wheat" end
        if not waitUntil(function() lookAt(x + 0.5, y + 0.45, z + 0.5); return lookingAt(x, y, z) end, 20) then
          return false, "cannot aim at mature wheat"
        end
        local result
        result, error = interactBlock("harvest", x, y, z)
        if not result then return false, error end
        harvested = harvested + result.harvested
        memory.set("farm_harvested", (memory.get("farm_harvested") or 0) + result.harvested)
        collectDrops(3, 160)
        crop = inspectBlock(x, y, z)
        if not crop then return false, "cannot confirm harvest" end
      end
      if crop.block == "air" or crop.block == "snow" then
        local soil = inspectBlock(x, plan.floorY, z)
        if soil and (soil.block == "farmland" or soil.block == "grass_block" or soil.block == "dirt") then
          if countItem("^wheat_seeds$") == 0 then storage.fetch("food", "^wheat_seeds$", 8) end
          if countItem("^wheat_seeds$") == 0 then return false, "need seeds to replant the farm" end
          if not goTo(x + 0.5, z + 0.5, 0.25, 300) then return false, "cannot reach farm cell" end
          if crop.block == "snow" and not mineAt(x, y, z, 100, "snow") then return false, "cannot plant through snow" end
          if soil.block ~= "farmland" then
            local ok, reason = ensureTool("hoe")
            if not ok then return false, reason end
            if not goTo(x + 0.5, z + 0.5, 0.25, 300) or
                not useOnTop(x, plan.floorY, z, "_hoe$", plan.floorY, "farmland") then return false, "cannot prepare farm soil" end
          end
          if not useOnTop(x, plan.floorY, z, "^wheat_seeds$", y, "wheat") then return false, "cannot replant farm cell" end
          planted = planted + 1
        end
      end
      jobs.checkpoint({phase = "maintaining farm", x = x, z = z, harvested = harvested, planted = planted})
    end
  end
  if not storage.put("food", "^wheat$") then return false, "cannot store harvested wheat" end
  local surplus = countItem("^wheat_seeds$") - 8
  if surplus > 0 and not storage.put("food", "^wheat_seeds$", surplus) then return false, "cannot store surplus seeds" end
  return true
end

function labelStorage(house)
  if memory.get("storage_labeled") then return true end
  local species = house.wood or "oak"
  local signItem = species .. "_sign"
  for _, category in ipairs(storage.categories) do
    for _, chest in ipairs(storage.chests(category)) do
      local x, y, z = chest.x, chest.y + 1, chest.z
      local seen, error = inspectBlock(x, y, z)
      if not seen then return false, error end
      if seen.block == "air" then
        if countItem("^" .. signItem .. "$") == 0 then
          if countItem("^" .. species .. "_planks$") < 6 then
            storage.fetch("wood", "^" .. species .. "_planks$", 6)
            if countItem("^" .. species .. "_planks$") < 6 then
              storage.fetch("wood", "^" .. species .. "_log$", 2)
              if not craftItem(species .. "_planks", 6) then return false, "need wood for chest signs" end
            end
          end
          if not ensureSticks(1) or not craftItem(signItem, 1) then return false, "cannot craft chest signs" end
        end
        local site = Site.new()
        if not site:scan(x - 2, y - 2, z - 2, x + 2, y + 1, z + 2) or
            not goTo(x + 0.5, z + 0.5, 2, 300) or
            not placeFurniture(site, x, y, z, "^" .. species .. "_.*sign$", chest.y) then return false, "cannot place chest sign" end
      elseif not seen.block:match("_sign$") then return false, "space above chest at " .. x .. "," .. y .. "," .. z .. " is occupied by " .. seen.block end
      local function aim()
        return waitUntil(function() lookAt(x + 0.5, y + 0.4, z + 0.5); return lookingAt(x, y, z) end, 10)
      end
      local aimed = eyeDistance(x + 0.5, y + 0.4, z + 0.5) < REACH and aim()
      if not aimed then
        local site = Site.new()
        if site:scan(x - 2, y - 2, z - 2, x + 2, y + 1, z + 2) then
          for _, offset in ipairs({{0, 1}, {-1, 0}, {0, -1}, {1, 0}}) do
            local sx, sz = x + offset[1], z + offset[2]
            if site:solid(sx, chest.y - 1, sz) and passableName(site:get(sx, chest.y, sz) or "air") and
                passableName(site:get(sx, chest.y + 1, sz) or "air") and goTo(sx + 0.5, sz + 0.5, 0.2, 600) and aim() then
              aimed = true
              break
            end
          end
        end
      end
      if not aimed then
        return false, "cannot aim at chest sign"
      end
      local lines = {storage.labels[category], "", "", ""}
      if category == "stone" then lines = {"Stone &", "Building", "", ""}
      elseif category == "food" then lines = {"Food &", "Seeds", "", ""}
      elseif category == "metals" then lines = {"Ores &", "Metals", "", ""} end
      local result
      result, error = interactBlock("sign", x, y, z, {lines = lines})
      if not result then return false, error end
      jobs.checkpoint({phase = "labeling storage", category = category})
    end
  end
  memory.set("storage_labeled", true)
  return true
end

function ensureFurnace(house)
  local furnace = memory.get("furnace")
  if furnace then
    local seen = inspectBlock(furnace.x, furnace.y, furnace.z)
    if seen and seen.block == "furnace" then return furnace end
    return nil, "remembered furnace is missing or unavailable"
  end
  local workshop = settlement.get().buildings.workshop
  local sitePlan = workshop and (workshop.state == "shell" or workshop.state == "complete") and workshop.plan or house
  if not sitePlan then return nil, "need a base site for a furnace" end
  furnace = {x = math.floor((sitePlan.x0 + sitePlan.x1) / 2), y = sitePlan.floorY + 1, z = sitePlan.z0 + 1}
  local seen, error = inspectBlock(furnace.x, furnace.y, furnace.z)
  if not seen then return nil, error end
  if seen.block ~= "air" then return nil, "furnace site is occupied" end
  if countItem("^furnace$") == 0 then
    if countItem("^cobblestone$") < 8 then storage.fetch("stone", "^cobblestone$", 8 - countItem("^cobblestone$")) end
    if not craftItem("furnace", 1) then return nil, "need eight cobblestone for a furnace" end
  end
  local site = Site.new()
  if not site:scan(furnace.x - 2, sitePlan.floorY, furnace.z - 2, furnace.x + 2, furnace.y + 1, furnace.z + 2) or
      not placeFurniture(site, furnace.x, furnace.y, furnace.z, "^furnace$") then return nil, "cannot place furnace" end
  memory.set("furnace", furnace)
  jobs.checkpoint({phase = "setting up furnace"})
  return furnace
end

local function smeltCharcoalBatch(count, house)
  local furnace, error = ensureFurnace(house)
  if not furnace then return false, error end
  local seen = inspectBlock(furnace.x, furnace.y, furnace.z)
  if not seen then return false, "cannot inspect furnace" end
  local batch = memory.get("charcoal_batch")
  if not batch then
    for _, stack in ipairs(seen.items or {}) do
      if stack.slot == 2 and stack.item == "charcoal" then
        local moved = storage.transfer(furnace, "charcoal", "withdraw", math.min(count, stack.count), 2)
        count = count - moved
        if count <= 0 then return true end
      elseif stack.slot == 2 then return false, "furnace has other output to collect"
      elseif stack.slot == 0 then return false, "furnace is already smelting community supplies" end
    end
    if countItem("_log$") < count then storage.fetch("wood", "_log$", count - countItem("_log$")) end
    if countItem("_log$") < count then return false, "need logs to make charcoal" end
    local input, available = nil, 0
    for _, stack in ipairs(inventory) do
      if stack.item:match("_log$") and countItem("^" .. stack.item .. "$") > available then
        input, available = stack.item, countItem("^" .. stack.item .. "$")
      end
    end
    count = math.min(count, available)
    if not ensureSticks(2 * count) then return false, "need wooden furnace fuel" end
    jobs.intent({kind = "charcoal batch", furnace = furnace, count = count})
    local moved
    moved, error = storage.transfer(furnace, input, "deposit", count, 0)
    if moved == 0 then jobs.intent(nil); return false, error or "cannot load furnace" end
    batch = {remaining = moved, furnace = furnace, input = input}
    memory.set("charcoal_batch", batch)
    local fueled
    fueled, error = storage.transfer(furnace, "stick", "deposit", 2 * moved, 1)
    jobs.intent(nil)
    if fueled == 0 then return false, error or "cannot fuel furnace; batch remains in the furnace" end
  end
  if batch.furnace.x ~= furnace.x or batch.furnace.y ~= furnace.y or batch.furnace.z ~= furnace.z then
    return false, "charcoal batch belongs to a different furnace"
  end
  local deadline = tick + 300 * batch.remaining + 200
  while tick < deadline do
    local output
    output, error = inspectBlock(furnace.x, furnace.y, furnace.z)
    if not output then return false, error end
    for _, stack in ipairs(output.items or {}) do
      if stack.slot == 2 and stack.item == "charcoal" then
        jobs.intent({kind = "collect charcoal", count = batch.remaining})
        local moved = storage.transfer(furnace, "charcoal", "withdraw", math.min(batch.remaining, stack.count), 2)
        batch.remaining = batch.remaining - moved
        memory.set("charcoal_batch", batch)
        jobs.intent(nil)
      end
    end
    if batch.remaining <= 0 then memory.set("charcoal_batch", nil); return true end
    waitTicks(20)
    jobs.checkpoint({phase = "smelting charcoal", furnace = furnace})
  end
  return false, "charcoal smelting did not finish"
end

function makeCharcoal(count, house)
  local before = countItem("^charcoal$")
  for _ = 1, 36 do
    local needed = count - (countItem("^charcoal$") - before)
    if needed <= 0 then return true end
    local previous = countItem("^charcoal$")
    local ok, error = smeltCharcoalBatch(needed, house)
    if not ok then return false, error end
    if countItem("^charcoal$") <= previous then return false, "charcoal smelting made no progress" end
  end
  return false, "charcoal requires too many separate batches"
end

function smeltSuppliedMetals()
  if memory.get("charcoal_batch") then return false,"the furnace is finishing a charcoal batch" end
  local furnace,reason=ensureFurnace(memory.get("house"))
  if not furnace then return false,reason end
  local batch=memory.get("metal_batch")
  if not batch then
    local seen=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not seen then return false,"cannot inspect the workshop furnace" end
    local input,output,existingFuel
    for _,stack in ipairs(seen.items or {}) do
      if stack.slot==0 then input=stack elseif stack.slot==1 then existingFuel=stack elseif stack.slot==2 then output=stack end
    end
    if output then
      if not output.item:match("_ingot$") then return false,"the furnace has another job's output" end
      storage.transfer(furnace,output.item,"withdraw",output.count,2)
      if not storage.put("metals","_ingot$") then return false,"cannot store existing furnace output" end
    end
    local item,amount
    if input then
      if not storage.metalRecipes[input.item] then return false,"the furnace is already processing another material" end
      item,amount=input.item,math.min(8,input.count)
    else
      local names={}
      for name in pairs(storage.metalRecipes) do names[#names+1]=name end
      table.sort(names)
      for _,name in ipairs(names) do
        local stored=storage.stock("metals","^"..name.."$")
        if stored==nil then return false,"cannot inspect shared smelting materials" end
        if countItem("^"..name.."$")+stored>0 then item=name; break end
      end
      if not item then return true end
      storage.fetch("metals","^"..item.."$",math.max(0,8-countItem("^"..item.."$")))
      amount=math.min(8,countItem("^"..item.."$"))
      if amount==0 then return false,"cannot fetch supplied smelting materials" end
    end
    local fuel,fuelCount
    if existingFuel then
      local units=({coal=8,charcoal=8,stick=0.5,lava_bucket=100,blaze_rod=12})[existingFuel.item]
      if existingFuel.item:match("_planks$") or existingFuel.item:match("_log$") or existingFuel.item:match("_wood$") then units=1.5 end
      if units and units*existingFuel.count>=amount then fuel,fuelCount=existingFuel.item,0 end
    end
    if not fuel then
      for _,name in ipairs({"coal","charcoal"}) do
        local wanted=math.ceil(amount/8)
        storage.fetch("metals","^"..name.."$",math.max(0,wanted-countItem("^"..name.."$")))
        if countItem("^"..name.."$")>=wanted then fuel,fuelCount=name,wanted; break end
      end
    end
    if not fuel then
      fuel=(memory.get("house").wood or "oak").."_planks"
      fuelCount=math.ceil(amount/1.5)
      storage.fetch("wood","^"..fuel.."$",math.max(0,fuelCount-countItem("^"..fuel.."$")))
      if countItem("^"..fuel.."$")<fuelCount then
        storage.fetch("wood","^"..fuel:gsub("_planks$","_log").."$",math.ceil((fuelCount-countItem("^"..fuel.."$"))/4))
        if not craftUpTo(fuel,fuelCount) then return false,"need coal, charcoal or wood to smelt supplied metals" end
      end
    end
    batch={furnace=furnace,input=item,output=storage.metalRecipes[item],remaining=amount,fuel=fuel,fuelRemaining=fuelCount}
    jobs.intent({kind="load supplied smelting batch",input=item})
    if not input then
      batch.remaining=storage.transfer(furnace,item,"deposit",amount,0)
      if batch.remaining==0 then jobs.intent(nil); return false,"cannot load supplied metals into the furnace" end
    end
    memory.set("metal_batch",batch)
    jobs.intent(nil)
  end
  if batch.furnace.x~=furnace.x or batch.furnace.y~=furnace.y or batch.furnace.z~=furnace.z then
    return false,"the pending metal batch belongs to another furnace"
  end
  if (batch.fuelRemaining or 0)>0 then
    storage.fetch(storage.category(batch.fuel),"^"..batch.fuel.."$",math.max(0,batch.fuelRemaining-countItem("^"..batch.fuel.."$")))
    jobs.intent({kind="fuel supplied metal batch",item=batch.fuel})
    local moved=storage.transfer(furnace,batch.fuel,"deposit",math.min(batch.fuelRemaining,countItem("^"..batch.fuel.."$")),1)
    batch.fuelRemaining=batch.fuelRemaining-moved
    memory.set("metal_batch",batch)
    jobs.intent(nil)
    if batch.fuelRemaining>0 then return false,"cannot fuel the metal batch; input remains in the furnace" end
  end
  local deadline=tick+300*batch.remaining+200
  while tick<deadline do
    local seen
    seen,reason=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not seen then return false,reason end
    for _,stack in ipairs(seen.items or {}) do
      if stack.slot==0 and stack.item~=batch.input then return false,"the furnace input changed during metal smelting" end
      if stack.slot==2 then
        if stack.item~=batch.output then return false,"the furnace output changed during metal smelting" end
        jobs.intent({kind="collect supplied smelting output",item=batch.output})
        local moved=storage.transfer(furnace,batch.output,"withdraw",math.min(stack.count,batch.remaining),2)
        batch.remaining=batch.remaining-moved
        memory.set("metal_batch",batch)
        jobs.intent(nil)
        if not storage.put("metals","^"..batch.output.."$") then return false,"cannot store smelted metal ingots" end
      end
    end
    if batch.remaining<=0 then memory.set("metal_batch",nil); return true end
    waitTicks(20)
    jobs.checkpoint({phase="smelting supplied metals",remaining=batch.remaining})
  end
  return false,"metal smelting did not finish; the pending batch is preserved"
end

function makeTorches(count)
  if countItem("^torch$") >= count then return true end
  local batches = math.ceil((count - countItem("^torch$")) / 4)
  local fuel = countItem("^coal$") + countItem("^charcoal$")
  if fuel < batches then storage.fetch("metals", "^coal$", batches - fuel) end
  fuel = countItem("^coal$") + countItem("^charcoal$")
  if fuel < batches then storage.fetch("metals", "^charcoal$", batches - fuel) end
  fuel = countItem("^coal$") + countItem("^charcoal$")
  if fuel < batches then
    local ok, error = makeCharcoal(batches - fuel, memory.get("house"))
    if not ok then return false, error end
  end
  if not ensureSticks(batches) then return false, "need sticks for torches" end
  if not craftItem("torch", math.min(count, 64)) or (count > 64 and not craftItem("torch", count)) then return false, "cannot craft torches" end
  return true
end

settlement = {}

local function roadNodes(road)
  local nodes = {}
  for row in (road.route or ""):gmatch("[^;]+") do
    local x, y, z, block = row:match("^(-?%d+),(-?%d+),(-?%d+),?([%w_]*)$")
    assert(x and y and z, "invalid road tile")
    nodes[#nodes + 1] = {x = tonumber(x), y = tonumber(y), z = tonumber(z),
      block = block ~= "" and block or road.block}
  end
  return nodes
end

local function buildingEntry(id, purpose, plan, state)
  local dx = plan.doorX == plan.x0 and -1 or plan.doorX == plan.x1 and 1 or 0
  local dz = plan.doorZ == plan.z0 and -1 or plan.doorZ == plan.z1 and 1 or 0
  return {id = id, purpose = purpose, plan = plan, state = state,
    footprint = {x0 = plan.x0, x1 = plan.x1, z0 = plan.z0, z1 = plan.z1,
      y0 = plan.floorY, y1 = plan.floorY + plan.height + 1},
    entrance = {x = plan.doorX + dx, y = plan.floorY + 1, z = plan.doorZ + dz}}
end

function settlement.get()
  local value = memory.get("settlement") or {schema = 1, buildings = {}, roads = {}}
  assert(value.schema == 1, "unsupported settlement memory schema")
  if not value.buildings.home then
    local home = memory.get("house")
    if home then
      value.buildings.home = buildingEntry("home", "Wayfarer's house",
        housePlan(home.x0, home.z0, home.x1, home.z1, home.floorY, home.wood or "oak", home.door), "existing")
      memory.set("settlement", value)
    end
  end
  return value
end

local function saveBuilding(entry)
  local value = settlement.get()
  value.buildings[entry.id] = entry
  memory.set("settlement", value)
end

local function overlaps(a, b, margin)
  return a.x0 <= b.x1 + margin and a.x1 >= b.x0 - margin and
    a.z0 <= b.z1 + margin and a.z1 >= b.z0 - margin
end

function settlement.protected(plan, except, registry)
  registry = registry or settlement.get()
  for id, entry in pairs(registry.buildings) do
    if id ~= except and overlaps(plan, entry.footprint, 2) then return true end
  end
  for _, road in pairs(registry.roads) do
    local margin = except and 0 or 1
    for x, y, z in (road.route or ""):gmatch("(-?%d+),(-?%d+),(-?%d+)") do
      x, z = tonumber(x), tonumber(z)
      if x >= plan.x0 - margin and x <= plan.x1 + margin and z >= plan.z0 - margin and z <= plan.z1 + margin then return true end
    end
  end
  local farm = memory.get("farm")
  return farm ~= nil and overlaps(plan, farm, 2)
end

local function naturalFloor(name)
  return name == "grass_block" or name == "dirt" or name == "stone" or
    name == "sand" or name == "gravel" or name == "podzol" or name == "snow_block"
end

local function quarryCellSafe(site, x, y, z, registry)
  if site:get(x,y,z) ~= "stone" or not naturalFloor(site:get(x,y-1,z)) or
      not replaceableSite(site:get(x,y+1,z)) or not replaceableSite(site:get(x,y+2,z)) or
      settlement.protected({x0=x,x1=x,z0=z,z1=z}, nil, registry) then return false end
  for _, d in ipairs(SUPPORTS) do
    local block = site:get(x+d[1],y+d[2],z+d[3])
    if block == "water" or block == "lava" or block == "sand" or block == "gravel" then return false end
  end
  return true
end

local function collectQuarryDrops(cells)
  for _,cell in ipairs(cells) do
    if not goTo(cell.x+0.5,cell.z+0.5,2.5,240) then return false end
    local above=inspectBlock(cell.x,cell.y+1,cell.z)
    if not above then return false end
    if above.block=="snow" and not mineAt(cell.x,cell.y+1,cell.z,100,"snow") then return false end
    if not goTo(cell.x+0.5,cell.z+0.5,0.15,240,cell.y+1) then return false end
    collectDrops(3,120)
  end
  return true
end

function gatherCobblestone(count)
  jobs.plan({quarry=true,target=count})
  local batch=memory.get("surface_stone_batch")
  if batch then
    if not collectQuarryDrops(batch.cells) then return false,"cannot reach the pending stone pickup" end
    if countItem("^cobblestone$")>=batch.goal then memory.set("surface_stone_batch",nil); return true end
    if #batch.cells>=batch.limit then return false,"mined stone is still awaiting collection; no additional ground will be opened" end
  else
    collectDrops(3,80)
    if countItem("^cobblestone$") >= count then return true end
  end
  local ok, reason = ensureTool("pickaxe")
  if not ok then return false, reason end
  local needed = math.min(8, count - countItem("^cobblestone$"))
  if countItem("^dirt$") < needed then storage.fetch("stone", "^dirt$", needed - countItem("^dirt$")) end
  local limit = math.min(needed, countItem("^dirt$"))
  if batch then limit=batch.limit
  elseif limit == 0 then return false, "need dirt to restore the stone gathering site"
  else
    batch={goal=countItem("^cobblestone$")+limit,limit=limit,cells={}}
    memory.set("surface_stone_batch",batch)
  end
  local home = memory.get("house")
  if not home then return false, "need a remembered base for local stone gathering" end
  local x0, z0 = math.floor((home.x0+home.x1)/2)-16, math.floor((home.z0+home.z1)/2)-16
  local y = home.floorY
  local site = Site.new()
  status("surveying exposed stone near the base")
  if not site:scan(x0,y-1,z0,x0+31,y+3,z0+31) then return false, "local stone terrain is unavailable" end
  local registry = settlement.get()
  local candidates = {}
  for x = x0+1, x0+30 do
    for z = z0+1, z0+30 do
      if quarryCellSafe(site,x,y,z,registry) then
        local cell={x=x,y=y,z=z,distance=(x+0.5-me.x)^2+(z+0.5-me.z)^2}
        local position=#candidates+1
        for i,value in ipairs(candidates) do if cell.distance < value.distance then position=i; break end end
        if position <= 24 then
          table.insert(candidates,position,cell)
          if #candidates > 24 then table.remove(candidates) end
        end
      end
    end
    coroutine.yield()
  end
  local mined = #batch.cells
  local reachable=0
  for i=1,math.min(24,#candidates) do
    local cell = candidates[i]
    if mined >= limit or countItem("^cobblestone$") >= batch.goal then break end
    local localSite = Site.new()
    if not localSite:scan(cell.x-2,y-1,cell.z-2,cell.x+2,y+3,cell.z+2) then return false, "stone gathering site is unavailable" end
    local currentRegistry = settlement.get()
    if quarryCellSafe(localSite,cell.x,y,cell.z,currentRegistry) then
      local spots={{cell.x-1,cell.z},{cell.x+1,cell.z},{cell.x,cell.z-1},{cell.x,cell.z+1}}
      table.sort(spots,function(a,b) return distanceTo(a[1]+0.5,a[2]+0.5) < distanceTo(b[1]+0.5,b[2]+0.5) end)
      local positioned = false
      for _, spot in ipairs(spots) do
        local sx,sz=spot[1],spot[2]
        local ground=localSite:get(sx,y,sz)
        if naturalFloor(ground) and ground ~= "sand" and ground ~= "gravel" and
            replaceableSite(localSite:get(sx,y+1,sz)) and replaceableSite(localSite:get(sx,y+2,sz)) and
            not settlement.protected({x0=sx,x1=sx,z0=sz,z1=sz},nil,currentRegistry) and
            goTo(sx+0.5,sz+0.5,0.2,400) and goTo(sx+0.5,sz+0.5,0.2,100,y+1) then
          positioned = true
          break
        end
      end
      if positioned then
        reachable=reachable+1
        if not localSite:scan(cell.x-1,y-1,cell.z-1,cell.x+1,y+3,cell.z+1) or
            not quarryCellSafe(localSite,cell.x,y,cell.z,settlement.get()) then return false, "stone site changed before mining" end
        local tool
        ok,reason=ensureTool("pickaxe")
        if not ok then return false,reason end
        tool=bestTool("pickaxe")
        local slot=tool and toHotbar("^"..tool.item.."$")
        if slot == nil then return false,"cannot equip the stone gathering tool" end
        selectSlot(slot)
        coroutine.yield()
        status("gathering cobblestone and restoring the ground")
        jobs.intent({kind="mine surface stone",x=cell.x,y=y,z=cell.z})
        mineAt(cell.x,y,cell.z,160,"stone")
        local seen
        seen,reason=inspectBlock(cell.x,y,cell.z)
        if not seen then return false,reason end
        if seen.block == "air" or seen.block == "snow" then
          jobs.confirmExcavation(cell.x,y,cell.z)
          mined = mined+1
          batch.cells[#batch.cells+1]={x=cell.x,y=y,z=cell.z}
          memory.set("surface_stone_batch",batch)
          memory.set("surface_stone_mined",(memory.get("surface_stone_mined") or 0)+1)
          jobs.intent({kind="restore surface stone floor",x=cell.x,y=y,z=cell.z})
          localSite:set(cell.x,y,cell.z,seen.block)
          if not placeAt(localSite,cell.x,y,cell.z,"^dirt$") and not refillPits({cell}) then
            jobs.intent(nil)
            error("cannot restore the owned stone excavation")
          end
          jobs.forgetExcavation(cell.x..","..y..","..cell.z)
          if not collectQuarryDrops({cell}) then return false,"cannot collect stone from the restored quarry cell" end
          jobs.checkpoint({phase="collecting cobblestone",mined=mined})
        else
          jobs.intent(nil)
          log("stone: target did not open at "..cell.x..","..y..","..cell.z.."; saw "..seen.block..
            "; selected slot "..me.slot.."; feet "..me.x..","..me.y..","..me.z)
        end
      end
    end
    coroutine.yield()
  end
  if countItem("^cobblestone$")<batch.goal then collectQuarryDrops(batch.cells) end
  if countItem("^cobblestone$")>=batch.goal then memory.set("surface_stone_batch",nil); return true end
  if mined>=limit then
    local items={}
    for _,d in ipairs(drops) do
      if d.item=="cobblestone" then items[#items+1]=d.count.." at "..d.x..","..d.y..","..d.z end
    end
    return false,"awaiting mined cobblestone: held "..countItem("^cobblestone$").."/"..batch.goal..
      "; feet "..me.x..","..me.y..","..me.z.."; drops "..table.concat(items,";")
  end
  return false,"no reachable exposed stone with safe restorable ground was found ("..#candidates.." candidates, "..reachable.." reachable, "..mined.." mined)"
end

function settlement.survey(plan, entry)
  if settlement.protected(plan, entry and entry.id) then return nil, "building footprint overlaps a protected home or farm" end
  local site = Site.new()
  if not scanSite(site, plan) then return nil, "building site is unloaded or unavailable" end
  local expected = {}
  local borderingRoads = {}
  if entry then
    for _, road in pairs(settlement.get().roads) do
      for i, node in ipairs(roadNodes(road)) do
        if i <= (road.progress or 0) then borderingRoads[node.x .. "," .. node.y .. "," .. node.z] = node.block end
      end
    end
  end
  for _, cell in ipairs(houseCells(plan)) do
    if not cell.floor then expected[cell.x .. "," .. cell.y .. "," .. cell.z] = cell.item end
  end
  expected[plan.doorX .. "," .. (plan.floorY + 1) .. "," .. plan.doorZ] = "^" .. plan.door .. "$"
  expected[plan.doorX .. "," .. (plan.floorY + 2) .. "," .. plan.doorZ] = "^" .. plan.door .. "$"
  for _, cell in ipairs(entry and entry.furniture or {}) do
    expected[cell.x .. "," .. cell.y .. "," .. cell.z] = "^" .. cell.item .. "$"
    if cell.category then expected[cell.x .. "," .. (cell.y + 1) .. "," .. cell.z] = "_sign$" end
  end
  for x = plan.x0 - 1, plan.x1 + 1 do
    for z = plan.z0 - 1, plan.z1 + 1 do
      local outside = x < plan.x0 or x > plan.x1 or z < plan.z0 or z > plan.z1
      local floor = site:get(x, plan.floorY, z)
      if not naturalFloor(floor) and not (outside and borderingRoads[x .. "," .. plan.floorY .. "," .. z] == floor) then
        return nil, "building needs level, supported natural ground"
      end
      for y = plan.floorY + 1, plan.floorY + plan.height + 2 do
        local name = site:get(x, y, z)
        local key = x .. "," .. y .. "," .. z
        local pattern = entry and entry.state ~= "planned" and expected[key]
        if not replaceableSite(name) and not (pattern and name:match(pattern)) and not (outside and borderingRoads[key] == name) then
          return nil, "building site contains an existing block (" .. name .. ") at " .. x .. ", " .. y .. ", " .. z
        end
      end
      coroutine.yield()
    end
  end
  return site
end

function settlement.reserve(id, purpose, plan)
  local value = settlement.get()
  if value.buildings[id] then return value.buildings[id] end
  local count = 0
  for _ in pairs(value.buildings) do count = count + 1 end
  if count >= 8 then return nil, "settlement building registry is full" end
  if settlement.protected(plan) then return nil, "building footprint overlaps a protected home or farm" end
  local site, reason = settlement.survey(plan)
  if not site then return nil, reason end
  local entry = buildingEntry(id, purpose, plan, "planned")
  saveBuilding(entry)
  jobs.checkpoint({phase = "planning building", building = id})
  return entry
end

function settlement.findSite(id, purpose)
  local existing = settlement.get().buildings[id]
  if existing then return existing end
  local home = memory.get("house")
  if not home then return nil, "need a remembered home before choosing a building site" end
  local cx, cz = math.floor((home.x0 + home.x1) / 2), math.floor((home.z0 + home.z1) / 2)
  for _, radius in ipairs({10, 14, 18}) do
    for _, offset in ipairs({{-1, 0}, {0, -1}, {1, 0}, {0, 1}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}}) do
      local x, z = cx + radius * offset[1], cz + radius * offset[2]
      if distanceTo(x, z) <= 20 then
        local door = offset[1] < 0 and "east" or offset[1] > 0 and "west" or offset[2] < 0 and "south" or "north"
        for _, dy in ipairs({0, -1, 1}) do
          local plan = housePlan(x - 2, z - 2, x + 2, z + 2, home.floorY + dy, home.wood or "oak", door)
          local entry = settlement.reserve(id, purpose, plan)
          if entry then return entry end
          jobs.checkpoint({phase = "surveying building sites", building = id, x = x, z = z})
        end
      end
    end
  end
  return nil, "no clear, level nearby building site found"
end

local function buildingMaterials(site, plan)
  local needed = 0
  for _, cell in ipairs(houseCells(plan)) do
    if not site:solid(cell.x, cell.y, cell.z) then needed = needed + 1 end
  end
  local door = site:get(plan.doorX, plan.floorY + 1, plan.doorZ)
  local makeDoor = not (door and door:match("_door$")) and countItem("^" .. plan.door .. "$") == 0
  local planks = needed + (makeDoor and 6 or 0) + (countItem("^dirt$") < 3 and 3 or 0)
  local missing = math.max(0, planks - countItem("^" .. plan.planks .. "$"))
  if missing > 0 then storage.fetch("wood", "^" .. plan.planks .. "$", missing) end
  missing = math.max(0, planks - countItem("^" .. plan.planks .. "$"))
  if missing > 0 then
    storage.fetch("wood", "^" .. plan.log .. "$", math.max(0, math.ceil(missing / 4) - countItem("^" .. plan.log .. "$")))
    if not craftUpTo(plan.planks, planks) then return false, "need more shared wood for the building" end
  end
  if makeDoor and not craftUpTo(plan.door, 1) then return false, "cannot craft the building door" end
  return true
end

local function verifyBuilding(site, plan)
  if not scanSite(site, plan) then return false end
  for _, cell in ipairs(houseCells(plan)) do
    local name = site:get(cell.x, cell.y, cell.z)
    if not name or (cell.floor and not naturalFloor(name)) or (not cell.floor and not name:match(cell.item)) then return false end
  end
  for y = plan.floorY + 1, plan.floorY + 2 do
    if site:get(plan.doorX, y, plan.doorZ) ~= plan.door then return false end
  end
  return true
end

local function enterBuilding(entry)
  local entrance = entry.entrance
  if not inside(entry.plan, math.floor(me.x), math.floor(me.z)) and
      not goTo(entrance.x + 0.5, entrance.z + 0.5, 0.3, 600) then
    return false, "cannot reach the building entrance"
  end
  local ix = entry.plan.doorX * 2 - entrance.x
  local iz = entry.plan.doorZ * 2 - entrance.z
  if not goTo(ix + 0.5, iz + 0.5, 0.3, 200, entry.plan.floorY + 1) then
    return false, "cannot enter the building site"
  end
  return true
end

function settlement.buildShell(entry)
  local site, reason = settlement.survey(entry.plan, entry)
  if not site then return false, reason end
  if entry.state == "shell" or entry.state == "complete" then
    return verifyBuilding(site, entry.plan), "building shell has changed"
  end
  local ok
  ok, reason = buildingMaterials(site, entry.plan)
  if not ok then return false, reason end
  site, reason = settlement.survey(entry.plan, entry)
  if not site then return false, reason end
  ok, reason = enterBuilding(entry)
  if not ok then return false, reason end
  entry.state = "building"
  saveBuilding(entry)
  jobs.plan({building = entry.id})
  status("building " .. entry.purpose)
  if not buildBlueprint(site, houseCells(entry.plan), houseSpots(site, entry.plan), entry.plan.floorY) or
      not placeDoor(site, entry.plan) then return false, "building shell is unfinished" end
  if not verifyBuilding(site, entry.plan) then return false, "building shell could not be verified" end
  entry.state = "shell"
  saveBuilding(entry)
  jobs.checkpoint({phase = "building shell finished", building = entry.id})
  return true
end

function settlement.summary()
  local entries = {}
  for id, entry in pairs(settlement.get().buildings) do
    entries[#entries + 1] = id .. ": " .. entry.purpose .. ", " .. entry.state ..
      ", entrance " .. entry.entrance.x .. "," .. entry.entrance.y .. "," .. entry.entrance.z
  end
  for _, road in pairs(settlement.get().roads) do
    entries[#entries + 1] = "road to " .. road.destination .. ": " .. (road.surface or "boardwalk") ..
      ", " .. road.state .. ", " .. (road.progress or 0) .. " tiles verified"
  end
  table.sort(entries)
  return table.concat(entries, "; ")
end

local function furnishMaterials(cell, plan)
  if countItem("^" .. cell.item .. "$") > 0 then return true end
  if cell.item == "furnace" then
    storage.fetch("stone", "^furnace$", 1)
    if countItem("^furnace$") > 0 then return true end
    storage.fetch("stone", "^cobblestone$", math.max(0, 8 - countItem("^cobblestone$")))
    if not craftItem("furnace", 1) then return false, "need eight cobblestone for the workshop furnace" end
  elseif cell.item == "torch" then
    storage.fetch("stone", "^torch$", 1)
    return makeTorches(1)
  else
    local needed = cell.item == "chest" and 8 or 4
    storage.fetch("wood", "^" .. plan.planks .. "$", math.max(0, needed - countItem("^" .. plan.planks .. "$")))
    if countItem("^" .. plan.planks .. "$") < needed then
      storage.fetch("wood", "^" .. plan.log .. "$", math.ceil((needed - countItem("^" .. plan.planks .. "$")) / 4))
      if not craftItem(plan.planks, needed) then return false, "need shared wood for building furniture" end
    end
    if not craftItem(cell.item, 1) then return false, "cannot craft " .. cell.item end
  end
  return true
end

function settlement.furnish(entry)
  local plan = entry.plan
  local y = plan.floorY + 1
  if not entry.furniture then
    if entry.id == "workshop" then
      entry.furniture = {
        {x = plan.x0 + 1, y = y, z = plan.z0 + 1, item = "crafting_table"},
        {x = plan.x1 - 1, y = y, z = plan.z0 + 1, item = "chest", category = "stone"},
        {x = plan.x1 - 1, y = y, z = plan.z1 - 1, item = "chest", category = "metals"},
        {x = plan.x0 + 1, y = y, z = plan.z1 - 1, item = "torch"},
        {x = math.floor((plan.x0 + plan.x1) / 2), y = y, z = plan.z0 + 1, item = "furnace"},
      }
    else
      entry.furniture = {
        {x = plan.x0 + 1, y = y, z = plan.z0 + 1, item = "chest", category = "wood"},
        {x = plan.x1 - 1, y = y, z = plan.z0 + 1, item = "chest", category = "stone"},
        {x = plan.x0 + 1, y = y, z = plan.z1 - 1, item = "torch"},
      }
    end
    saveBuilding(entry)
  end
  for _, cell in ipairs(entry.furniture) do
    local seen, reason = inspectBlock(cell.x, cell.y, cell.z)
    if not seen then return false, reason end
    if seen.block ~= cell.item then
      if not replaceableSite(seen.block) then return false, "building furniture site is occupied" end
      local ok
      ok, reason = furnishMaterials(cell, plan)
      if not ok then return false, reason end
      ok, reason = enterBuilding(entry)
      if not ok then return false, reason end
      local site = Site.new()
      if not scanSite(site, plan) or not placeFurniture(site, cell.x, cell.y, cell.z, "^" .. cell.item .. "$") then
        return false, "cannot place " .. cell.item .. " in " .. entry.purpose
      end
      seen, reason = inspectBlock(cell.x, cell.y, cell.z)
      if not seen or seen.block ~= cell.item then return false, reason or "building furniture was not confirmed" end
    end
    if cell.category then
      local registered = false
      for _, chest in ipairs(storage.chests(cell.category)) do
        if chest.x == cell.x and chest.y == cell.y and chest.z == cell.z then registered = true end
      end
      if not registered then storage.register(cell.category, {x = cell.x, y = cell.y, z = cell.z}) end
    elseif cell.item == "furnace" then memory.set("furnace", {x = cell.x, y = cell.y, z = cell.z})
    elseif cell.item == "crafting_table" then memory.set("crafting_table", {x = cell.x, y = cell.y, z = cell.z}) end
    jobs.checkpoint({phase = "furnishing building", building = entry.id, item = cell.item})
  end
  local ok, reason = labelStorage(memory.get("house"))
  if not ok then return false, reason end
  return true
end

function settlement.work(id)
  local purpose = id == "workshop" and "communal workshop" or "shared storage shed"
  local entry, reason = settlement.findSite(id, purpose)
  if not entry then return false, reason end
  local ok
  ok, reason = settlement.buildShell(entry)
  if ok then ok, reason = settlement.furnish(entry) end
  if ok then
    if entry.state ~= "complete" then say("The " .. entry.purpose .. " is ready at " .. entry.entrance.x .. ", " .. entry.entrance.y .. ", " .. entry.entrance.z .. ".") end
    entry.state, entry.blocker = "complete", nil
  else entry.blocker = reason end
  saveBuilding(entry)
  return ok, reason
end

function settlement.setupDropOff()
  local entry=settlement.get().buildings.storage_shed
  if not entry or entry.state~="complete" then return false,"need a completed storage shed for the drop-off chest" end
  local p=entry.plan
  local plan=memory.get("drop_off")
  if not plan then
    plan={x=p.x0+2,x2=p.x0+3,y=p.floorY+1,z=p.z1-1}
    if plan.x2>=p.x1 then return false,"storage shed needs space for a double chest" end
    for x=plan.x,plan.x2 do
      local target=inspectBlock(x,plan.y,plan.z)
      local above=inspectBlock(x,plan.y+1,plan.z)
      if not target or not above or not replaceableSite(target.block) or not replaceableSite(above.block) then
        return false,"drop-off chest site is occupied"
      end
    end
    memory.set("drop_off",plan)
  end
  local missing=0
  for x=plan.x,plan.x2 do
    local seen=inspectBlock(x,plan.y,plan.z)
    if not seen then return false,"cannot inspect the drop-off chest site" end
    if seen.block~="chest" then
      if not replaceableSite(seen.block) then return false,"drop-off chest site has changed" end
      missing=missing+1
    end
  end
  if countItem("^chest$")<missing then
    local species=p.planks:gsub("_planks$","")
    local wanted=8*(missing-countItem("^chest$"))
    storage.fetch("wood","^"..species.."_planks$",math.max(0,wanted-countItem("^"..species.."_planks$")))
    if countItem("^"..species.."_planks$")<wanted then
      storage.fetch("wood","^"..species.."_log$",math.ceil((wanted-countItem("^"..species.."_planks$"))/4))
      if not craftUpTo(species.."_planks",wanted) then return false,"need wood for the double drop-off chest" end
    end
    if not craftItem("chest",missing) then return false,"cannot craft the drop-off chests" end
  end
  for x=plan.x,plan.x2 do
    local site=Site.new()
    if not site:scan(x-1,plan.y-1,plan.z-2,x+1,plan.y+2,plan.z+1) then return false,"drop-off chest site is unavailable" end
    if site:get(x,plan.y,plan.z)~="chest" then
      if not goTo(x+0.5,plan.z-0.5,0.2,400) or not goTo(x+0.5,plan.z-0.5,0.2,100,plan.y) then
        return false,"cannot reach the front of the drop-off chest"
      end
      jobs.intent({kind="place drop-off chest",x=x,y=plan.y,z=plan.z})
      local placed=placeAt(site,x,plan.y,plan.z,"^chest$",{crouch=false,belowOnly=true})
      jobs.intent(nil)
      if not placed then return false,"cannot place the double drop-off chest" end
    end
    jobs.checkpoint({phase="building drop-off chest",x=x})
  end
  if #storage.chests("inbox")==0 then
    storage.register("inbox",{x=plan.x,y=plan.y,z=plan.z})
    entry.furniture[#entry.furniture+1]={x=plan.x,y=plan.y,z=plan.z,item="chest",category="inbox"}
    entry.furniture[#entry.furniture+1]={x=plan.x2,y=plan.y,z=plan.z,item="chest"}
    saveBuilding(entry)
  end
  local ok,reason=labelStorage(memory.get("house"))
  if not ok then return false,reason end
  plan.state="complete"
  memory.set("drop_off",plan)
  return true
end

local function architectural(name)
  return name and (name:match("_planks$") or name:match("_log$") or name:match("_door$") or
    name:match("_stairs$") or name:match("_slab$") or name:match("_fence$") or
    name:find("glass", 1, true) or name:find("bricks", 1, true))
end

function settlement.rememberHome(player)
  if not player then return nil, "need a player beside the house" end
  local px, py, pz = math.floor(player.x), math.floor(player.y), math.floor(player.z)
  local site = Site.new()
  if not site:scan(px - 7, py - 2, pz - 7, px + 8, py + 6, pz + 8) then return nil, "house survey is unavailable" end
  local door, best = nil, math.huge
  for key, name in pairs(site.cells) do
    if name:match("_door$") then
      local x, y, z = key:match("(-?%d+),(-?%d+),(-?%d+)")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      local distance = (x + 0.5 - player.x)^2 + (z + 0.5 - player.z)^2
      if site:get(x, y - 1, z) ~= name and math.abs(y - py) <= 2 and distance < best and distance <= 64 then
        door, best = {x = x, y = y, z = z}, distance
      end
    end
  end
  if not door then return nil, "could not find a nearby house door" end
  local queue, seen, head = {door}, {}, 1
  local bounds = {x0 = door.x, x1 = door.x, z0 = door.z, z1 = door.z, top = door.y}
  while head <= #queue do
    local cell = queue[head]
    head = head + 1
    local key = cell.x .. "," .. cell.y .. "," .. cell.z
    if not seen[key] and architectural(site:get(cell.x, cell.y, cell.z)) then
      seen[key] = true
      bounds.x0, bounds.x1 = math.min(bounds.x0, cell.x), math.max(bounds.x1, cell.x)
      bounds.z0, bounds.z1 = math.min(bounds.z0, cell.z), math.max(bounds.z1, cell.z)
      bounds.top = math.max(bounds.top, cell.y)
      if cell.x <= px - 7 or cell.x >= px + 8 or cell.z <= pz - 7 or cell.z >= pz + 8 or cell.y >= py + 6 then
        return nil, "house extends beyond the survey; stand nearer its doorway"
      end
      for _, offset in ipairs({{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}}) do
        local nextCell = {x = cell.x + offset[1], y = cell.y + offset[2], z = cell.z + offset[3]}
        if nextCell.y >= door.y then queue[#queue + 1] = nextCell end
      end
    end
    if head % 32 == 0 then coroutine.yield() end
  end
  if bounds.x1 - bounds.x0 < 2 or bounds.z1 - bounds.z0 < 2 then return nil, "door does not identify a complete house footprint" end
  local facing = door.x == bounds.x0 and "west" or door.x == bounds.x1 and "east" or
    door.z == bounds.z0 and "north" or door.z == bounds.z1 and "south"
  if not facing then return nil, "could not identify the outside of the house door" end
  local wood = site:get(door.x, door.y, door.z):gsub("_door$", "")
  local plan = housePlan(bounds.x0, bounds.z0, bounds.x1, bounds.z1, door.y - 1, wood, facing)
  plan.doorX, plan.doorZ, plan.height = door.x, door.z, math.max(1, bounds.top - door.y)
  local entry = buildingEntry("human_home", player.name .. "'s house", plan, "existing")
  entry.observed = true
  local e = entry.entrance
  if not site:solid(e.x, e.y - 1, e.z) or not passableName(site:get(e.x, e.y, e.z) or "air") or
      not passableName(site:get(e.x, e.y + 1, e.z) or "air") then return nil, "house entrance is not supported and clear" end
  if settlement.protected(plan, "human_home") then return nil, "house survey overlaps an already protected site" end
  saveBuilding(entry)
  jobs.checkpoint({phase = "remembering the human house"})
  return entry
end

function settlement.endpoints()
  local endpoints = {}
  for id, building in pairs(settlement.get().buildings) do
    if building.entrance and (building.state == "existing" or building.state == "shell" or building.state == "complete") then
      endpoints[id] = building.entrance
    end
  end
  local farm = memory.get("farm")
  if farm then endpoints.farm = {x = farm.x0 - 1, y = farm.floorY + 1, z = math.floor((farm.z0 + farm.z1) / 2)} end
  return endpoints
end

local function roadId(destination, source, target)
  return "home:" .. destination .. ":" .. source.x .. "," .. source.y .. "," .. source.z .. ":" .. target.x .. "," .. target.y .. "," .. target.z
end

function settlement.pendingRoad()
  local endpoints = settlement.endpoints()
  if not endpoints.home then return nil end
  local ids = {}
  for id in pairs(endpoints) do if id ~= "home" then ids[#ids + 1] = id end end
  table.sort(ids)
  for _, destination in ipairs(ids) do
    local road = settlement.get().roads[roadId(destination, endpoints.home, endpoints[destination])]
    if road and road.state == "building" and (road.progress or 0) > 0 then return destination end
  end
  for _, destination in ipairs(ids) do
    local endpoint = endpoints[destination]
    local road = settlement.get().roads[roadId(destination, endpoints.home, endpoint)]
    if not road or road.state ~= "complete" then
      return destination
    end
  end
end

local function roadProtected(x, z, protection)
  protection = protection or {buildings = settlement.get().buildings, farm = memory.get("farm")}
  for _, building in pairs(protection.buildings) do
    local p = building.footprint
    if x >= p.x0 and x <= p.x1 and z >= p.z0 and z <= p.z1 then return true end
  end
  local farm = protection.farm
  return farm and x >= farm.x0 and x <= farm.x1 and z >= farm.z0 and z <= farm.z1
end

local function saveRoad(road)
  local value = settlement.get()
  value.roads[road.id] = road
  memory.set("settlement", value)
end

function settlement.recessRoads()
  local value=settlement.get()
  local changed=false
  for _,road in pairs(value.roads) do
    local nodes=roadNodes(road)
    local converted=false
    local encoded={}
    for _,node in ipairs(nodes) do
      if node.block:match("_planks$") then
        node.y=node.y-1
        node.block=node.block:gsub("_planks$","_slab")
        converted=true
      end
      encoded[#encoded+1]=node.x..","..node.y..","..node.z..","..node.block
    end
    if converted then
      road.route=table.concat(encoded,";")
      road.block=road.block:gsub("_planks$","_slab")
      road.raised=true
      road.recessed=true
      road.state="renovating"
      road.progress=0
      changed=true
    end
  end
  if changed then memory.set("settlement",value) end
end

function settlement.needsRecessing()
  for _,road in pairs(settlement.get().roads or {}) do
    for _,node in ipairs(roadNodes(road)) do
      if node.block:match("_planks$") then return true end
    end
  end
  return false
end

local function pathSoil(block)
  return block == "grass_block" or block == "dirt" or block == "podzol"
end

local function recessibleGround(site,x,y,z)
  local supported=false
  for depth=1,3 do
    local below=site:get(x,y-depth,z)
    if not below or passableName(below) or below=="water" or below=="lava" then return false end
    if below~="sand" and below~="gravel" then supported=true; break end
  end
  if not supported then return false end
  for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
    for h=0,1 do
      local n=site:get(x+d[1],y+h,z+d[2])
      if n=="water" or n=="lava" then return false end
    end
  end
  return true
end

function settlement.roadDecision(key, choice)
  if not key:match("^road_surface:") then return false end
  local plan = memory.get("road_surface_plan")
  if plan and plan.key == key then
    if choice ~= "" and plan.options[choice] then plan.choice = choice
    else plan.error = "road surface model request failed" end
    memory.set("road_surface_plan", plan)
  end
  return true
end

local function chooseRoadSurface(id, label, observations)
  local previous = memory.get("road_surface_plan")
  if previous and previous.id == id and previous.choice and observations.options[previous.choice] then return previous.choice end
  local sequence = (memory.get("road_surface_sequence") or 0) + 1
  local key = "road_surface:" .. sequence
  memory.set("road_surface_sequence", sequence)
  memory.set("road_surface_plan", {id = id, key = key, options = observations.options})
  status("choosing the path surface to " .. label)
  local logs, error = storage.stock("wood", "_log$")
  if logs == nil then return nil, error end
  local planks
  planks, error = storage.stock("wood", "_planks$")
  if planks == nil then return nil, error end
  local state = "Connection to " .. label .. "; surveyed usable soil cells: " .. observations.soil ..
    "; snowy cells: " .. observations.snow .. "; other natural surface cells: " .. observations.other ..
    "; shared logs: " .. logs .. "; shared planks: " .. planks .. "; carried planks: " .. countItem("_planks$") ..
    "; shovel: " .. tostring(bestTool("shovel") ~= nil) .. "; existing routes: " .. settlement.summary()
  if not decide(key, "Choose a practical surface for this connecting path using terrain, snow and available supplies. " ..
      "Preserve usable existing connections. Wooden paths replace ground with bottom-half slabs so snow cannot collect on them; dirt paths use a shovel on soil " ..
      "and need snow cleared at each tile. Other natural ground can remain as walking sections. Choose only an offered surface.",
      observations.options, state) then return nil, "road surface planner is unavailable" end
  local deadline = tick + 800
  while tick < deadline do
    local plan = memory.get("road_surface_plan")
    if plan and plan.key == key then
      if plan.choice then return plan.choice end
      if plan.error then return nil, plan.error end
    end
    jobs.checkpoint({phase = "choosing road surface", road = id})
    waitTicks(20)
  end
  return nil, "road surface planner timed out"
end

function settlement.planRoad(destination)
  local value = settlement.get()
  local count = 0
  for _ in pairs(value.roads) do count = count + 1 end
  local endpoints = settlement.endpoints()
  local source, target = endpoints.home, endpoints[destination]
  if not source or not target then return nil, "road endpoints are not remembered" end
  local id = roadId(destination, source, target)
  if value.roads[id] then return value.roads[id] end
  if count >= 8 then return nil, "road registry is full" end
  if math.abs(source.x - target.x) > 24 or math.abs(source.z - target.z) > 24 or math.abs(source.y - target.y) > 8 then
    return nil, "road endpoints exceed the local survey range"
  end
  if not goTo(source.x + 0.5, source.z + 0.5, 0.2, 600) then return nil, "cannot reach the road starting point" end
  local marginX = math.min(5, math.floor((31 - math.abs(source.x - target.x)) / 2))
  local marginZ = math.min(5, math.floor((31 - math.abs(source.z - target.z)) / 2))
  local x0, x1 = math.min(source.x, target.x) - marginX, math.max(source.x, target.x) + marginX
  local z0, z1 = math.min(source.z, target.z) - marginZ, math.max(source.z, target.z) + marginZ
  local y1=math.max(source.y,target.y)+4
  local y0=math.max(math.min(source.y,target.y)-4,y1-15)
  local site = Site.new()
  if not site:scan(x0, y0, z0, x1, y1, z1) then return nil, "road terrain is unavailable" end
  local existing = {}
  for _, road in pairs(value.roads) do
    for i, node in ipairs(roadNodes(road)) do
      if i <= (road.progress or 0) and site:get(node.x, node.y, node.z) == node.block then
        existing[node.x .. "," .. node.y .. "," .. node.z] = node.block
      end
    end
  end
  local terrainCells = {}
  local copied = 0
  for key, block in pairs(site.cells) do
    terrainCells[key] = block
    copied = copied + 1
    if copied % 128 == 0 then coroutine.yield() end
  end
  local protection = {buildings = value.buildings, farm = memory.get("farm")}
  local label = destination == "farm" and "the wheat farm" or value.buildings[destination].purpose
  local observations = {soil = 0, snow = 0, other = 0, options = {boardwalk = "replace the ground with recessed bottom-half wooden slabs, avoiding raised walls and snow accumulation"}}
  for x = x0, x1 do
    for z = z0, z1 do
      if not roadProtected(x, z, protection) then
        for y = y0 + 1, y1 - 2 do
          local support = site:get(x, y - 1, z)
          if naturalFloor(support) and replaceableSite(site:get(x, y, z)) and replaceableSite(site:get(x, y + 1, z)) then
            if pathSoil(support) then observations.soil = observations.soil + 1 else observations.other = observations.other + 1 end
            if site:get(x, y, z) == "snow" then observations.snow = observations.snow + 1 end
          end
        end
      end
    end
    coroutine.yield()
  end
  if observations.soil > 0 then observations.options.dirt_path = "flatten soil with a shovel into a dirt path, preserving existing roads and natural stone/gravel sections" end
  local surface, reason = chooseRoadSurface(id, label, observations)
  if not surface then return nil, reason end
  local block = surface == "boardwalk" and (memory.get("house").wood or "oak") .. "_slab" or "dirt_path"
  for x = x0, x1 do
    for z = z0, z1 do
      if roadProtected(x, z, protection) then
        for y = y0, y1 do terrainCells[x .. "," .. y .. "," .. z] = "bedrock" end
      elseif (x ~= source.x or z ~= source.z) and (x ~= target.x or z ~= target.z) then
        for y = y0 + 1, y1 - 2 do
        local support = site:get(x, y - 1, z)
        local body, head = site:get(x, y, z) or "air", site:get(x, y + 1, z) or "air"
        if support and not passableName(support) and support ~= "water" and support ~= "lava" and passableName(body) and passableName(head) then
          local known = existing[x .. "," .. (y - 1) .. "," .. z]
          if not known then
            if not naturalFloor(support) or not replaceableSite(body) or not replaceableSite(head) or
                not replaceableSite(site:get(x, y + 2, z)) then
              for by = y, y1 do terrainCells[x .. "," .. by .. "," .. z] = "bedrock" end
            elseif surface == "boardwalk" then
              if recessibleGround(site,x,y-1,z) then terrainCells[x..","..(y-1)..","..z]=block
              else for by=y,y1 do terrainCells[x..","..by..","..z]="bedrock" end end
            end
          end
        end
        end
      end
    end
    coroutine.yield()
  end
  local terrain = {}
  for key, block in pairs(terrainCells) do
    local x, y, z = key:match("(-?%d+),(-?%d+),(-?%d+)")
    terrain[#terrain + 1] = {x = tonumber(x), y = tonumber(y), z = tonumber(z), block = block}
    if #terrain % 128 == 0 then coroutine.yield() end
  end
  coroutine.yield()
  local route = planRoute({{x0,y0,z0},{x1,y1,z1}}, terrain,
    {source.x,source.y,source.z}, target.x + 0.5, target.z + 0.5, 0.2, 0)
  if not route or #route.steps > 128 then return nil, "no short supported road route preserves the buildings and farm" end
  local encoded = {}
  for _, step in ipairs(route.steps) do
    if step.x ~= target.x or step.z ~= target.z then
      local key = step.x .. "," .. (step.y - 1) .. "," .. step.z
      local expected = existing[key] or block
      if not existing[key] and surface == "dirt_path" then
        local support = site:get(step.x, step.y - 1, step.z)
        expected = pathSoil(support) and "dirt_path" or support
      end
      if not expected then return nil, "road route has unknown support" end
      encoded[#encoded + 1] = key .. "," .. expected
    end
  end
  local road = {id = id, source = source, target = target, destination = destination, recessed=true,
    label = label, surface = surface,
    route = table.concat(encoded, ";"), block = block, progress = 0, state = "planned"}
  saveRoad(road)
  jobs.checkpoint({phase = "planning road", road = id})
  return road
end

local function recessRoadTile(site,node,raised)
  local above=site:get(node.x,node.y+1,node.z) or "air"
  local old=node.block:gsub("_slab$","_planks")
  if site:get(node.x,node.y,node.z)==node.block and above=="air" then return true end
  if not replaceableSite(above) and not (raised and above==old) then
    return false,"road has an unexpected block above it"
  end
  if not recessibleGround(site,node.x,node.y,node.z) then return false,"road replacement needs dry support and no adjacent fluid" end
  local floor=site:get(node.x,node.y,node.z)
  if floor~=node.block and floor and floor~="snow" then
    local tool=(pathSoil(floor) or floor=="dirt_path" or floor=="gravel" or floor=="sand" or floor=="snow_block") and "shovel" or "pickaxe"
    local ok,reason=ensureTool(tool)
    if not ok then return false,reason end
  end
  local spots={{node.x-1,node.z},{node.x+1,node.z},{node.x,node.z-1},{node.x,node.z+1}}
  table.sort(spots,function(a,b) return distanceTo(a[1]+0.5,a[2]+0.5)<distanceTo(b[1]+0.5,b[2]+0.5) end)
  local reached=false
  for _,spot in ipairs(spots) do
    if not roadProtected(spot[1],spot[2]) then
      for h=1,2 do
        local y=node.y+h
        if site:solid(spot[1],y-1,spot[2]) and passableName(site:get(spot[1],y,spot[2]) or "air") and
            passableName(site:get(spot[1],y+1,spot[2]) or "air") and
            goTo(spot[1]+0.5,spot[2]+0.5,0.2,400) and goTo(spot[1]+0.5,spot[2]+0.5,0.2,120,y) then
          reached=true; break
        end
      end
    end
    if reached then break end
  end
  if not reached then return false,"cannot reach a safe standing spot beside road "..node.x..","..node.y..","..node.z.."; feet "..me.x..","..me.y..","..me.z end
  if raised and above==old then
    toHotbar("_axe$")
    jobs.intent({kind="remove raised road",x=node.x,y=node.y+1,z=node.z})
    local removed=mineAt(node.x,node.y+1,node.z,200,old)
    jobs.intent(nil)
    if not removed then return false,"cannot remove the recorded raised road tile" end
  elseif above=="snow" then
    if not mineAt(node.x,node.y+1,node.z,100,"snow") then return false,"cannot clear target road snow" end
  end
  local ground,reason=inspectBlock(node.x,node.y,node.z)
  if not ground then return false,reason end
  if ground.block~=node.block then
    if ground.block~="air" and ground.block~="snow" then
      if not naturalFloor(ground.block) and ground.block~="dirt_path" then return false,"road replacement would remove an unexpected block" end
      local tool=(pathSoil(ground.block) or ground.block=="dirt_path" or ground.block=="gravel" or ground.block=="sand" or ground.block=="snow_block") and "shovel" or "pickaxe"
      toHotbar("_"..tool.."$")
      jobs.intent({kind="replace road ground",x=node.x,y=node.y,z=node.z})
      if not mineAt(node.x,node.y,node.z,200,ground.block) then jobs.intent(nil); return false,"cannot open the recorded road floor" end
      local opened=inspectBlock(node.x,node.y,node.z)
      if not opened or opened.block~="air" then jobs.intent(nil); return false,"road floor opening was not confirmed" end
    end
    jobs.confirmExcavation(node.x,node.y,node.z,node.block)
    jobs.intent({kind="restore road surface",x=node.x,y=node.y,z=node.z})
    site:set(node.x,node.y,node.z,nil)
    site:set(node.x,node.y+1,node.z,nil)
    if not placeAt(site,node.x,node.y,node.z,"^"..node.block.."$") then
      jobs.intent(nil)
      if not refillPits({{x=node.x,y=node.y,z=node.z,replacement=node.block}}) then return false,"cannot restore the owned road opening" end
    end
    jobs.forgetExcavation(node.x..","..node.y..","..node.z)
    jobs.intent(nil)
    collectDrops(3,120)
  end
  return true
end

local function flattenRoadTile(site, node)
  local protection = {buildings = settlement.get().buildings, farm = memory.get("farm")}
  local spots = {{node.x - 1, node.z}, {node.x + 1, node.z}, {node.x, node.z - 1}, {node.x, node.z + 1}}
  table.sort(spots, function(a,b) return distanceTo(a[1] + 0.5, a[2] + 0.5) < distanceTo(b[1] + 0.5, b[2] + 0.5) end)
  for _, spot in ipairs(spots) do
    local sx, sz = spot[1], spot[2]
    if not roadProtected(sx, sz, protection) and site:solid(sx, node.y, sz) and
        replaceableSite(site:get(sx, node.y + 1, sz)) and replaceableSite(site:get(sx, node.y + 2, sz)) and
        goTo(sx + 0.5, sz + 0.5, 0.2, 400) then
      for attempt = 1, 3 do
        local ground = inspectBlock(node.x, node.y, node.z)
        local above = inspectBlock(node.x, node.y + 1, node.z)
        if not ground or not above then return false end
        if ground.block == "dirt_path" then return true end
        if not pathSoil(ground.block) or not replaceableSite(above.block) then return false end
        jobs.intent({kind = "flattening road soil", x = node.x, y = node.y, z = node.z})
        local cleared = above.block == "air" or mineAt(node.x, node.y + 1, node.z, 60, above.block)
        local flattened = cleared and useOnTop(node.x, node.y, node.z, "_shovel$", node.y, "dirt_path")
        jobs.intent(nil)
        if flattened then return true end
        coroutine.yield()
      end
    end
  end
  return false
end

function settlement.buildRoad(destination)
  if not destination then return true end
  local road, reason = settlement.planRoad(destination)
  if not road then return false, reason end
  local nodes = roadNodes(road)
  local needed = 0
  local needsShovel = false
  for _, node in ipairs(nodes) do
    local seen
    seen, reason = inspectBlock(node.x, node.y, node.z)
    if not seen then return false, reason end
    if seen.block ~= node.block then
      if node.block == "dirt_path" then
        if not pathSoil(seen.block) then return false, "planned path soil has changed" end
        needsShovel = true
      elseif node.block == road.block and node.block:match("_slab$") then
        if not replaceableSite(seen.block) and not naturalFloor(seen.block) and seen.block~="dirt_path" then return false, "planned road cell is occupied" end
        needed = needed + 1
      else return false, "existing road or natural support has changed" end
    end
  end
  if needsShovel then
    local ok
    ok, reason = ensureTool("shovel")
    if not ok then return false, reason end
  end
  if needed > countItem("^" .. road.block .. "$") then storage.fetch("wood", "^" .. road.block .. "$", needed - countItem("^" .. road.block .. "$")) end
  if needed > countItem("^" .. road.block .. "$") then
    local planks=road.block:gsub("_slab$","_planks")
    local plankCount=3*math.ceil((needed-countItem("^"..road.block.."$"))/6)
    storage.fetch("wood","^"..planks.."$",math.max(0,plankCount-countItem("^"..planks.."$")))
    if countItem("^"..planks.."$")<plankCount then
      storage.fetch("wood","^"..planks:gsub("_planks$","_log").."$",math.ceil((plankCount-countItem("^"..planks.."$"))/4))
      if not craftUpTo(planks,plankCount) then return false,"need more wood for road slabs" end
    end
    if not craftUpTo(road.block, needed) then return false, "need more wood for the road" end
  end
  road.state = "building"
  saveRoad(road)
  jobs.plan({road = road.id})
  for i, node in ipairs(nodes) do
    if roadProtected(node.x, node.z) then return false, "road now intersects a protected building or farm" end
    local site = Site.new()
    if not site:scan(node.x - 2, node.y - 3, node.z - 2, node.x + 2, node.y + 3, node.z + 2) then return false, "road site is unavailable" end
    local seen = site:get(node.x, node.y, node.z)
    if node.block:match("_slab$") then
      local ok
      ok,reason=recessRoadTile(site,node,road.raised)
      if not ok then return false,reason end
    elseif seen ~= node.block then
      if node.block == "dirt_path" then
        if not pathSoil(seen) or not replaceableSite(site:get(node.x, node.y + 1, node.z)) or
            not replaceableSite(site:get(node.x, node.y + 2, node.z)) then return false, "path soil or headroom has changed" end
        local ok
        ok, reason = ensureTool("shovel")
        if not ok then return false, reason end
        status("making the dirt path to " .. (road.label or destination))
        if not flattenRoadTile(site, node) then return false, "cannot flatten a road tile" end
      elseif node.block:match("_planks$") then
      if not replaceableSite(seen) or not naturalFloor(site:get(node.x, node.y - 1, node.z)) or
          not replaceableSite(site:get(node.x, node.y + 1, node.z)) or not replaceableSite(site:get(node.x, node.y + 2, node.z)) then
        return false, "road ground or headroom has changed"
      end
      status("building the path to " .. (road.label or destination))
      local protection = {buildings = settlement.get().buildings, farm = memory.get("farm")}
      local allowed = function(x, z) return not roadProtected(x, z, protection) end
      if not placeFurniture(site, node.x, node.y, node.z, "^" .. node.block .. "$", node.y, allowed) and
          not placeFurniture(site, node.x, node.y, node.z, "^" .. node.block .. "$", node.y + 1, allowed) then return false, "cannot place a road tile" end
      else return false, "road support has changed" end
    end
    road.progress = i
    saveRoad(road)
    jobs.checkpoint({phase = "building road", road = road.id, tile = i})
  end
  if not goTo(road.source.x + 0.5, road.source.z + 0.5, 0.2, 600) then return false, "cannot verify the road from its starting point" end
  for _, node in ipairs(nodes) do
    local seen = inspectBlock(node.x, node.y, node.z)
    local feet=node.y+(node.block:match("_slab$") and 0.5 or 1)
    if not seen or seen.block ~= node.block or not goTo(node.x + 0.5, node.z + 0.5, 0.2, 200, feet) then
      return false, "road is not continuously walkable"
    end
    jobs.checkpoint({phase = "walking the road", road = road.id})
  end
  if not goTo(road.target.x + 0.5, road.target.z + 0.5, 0.2, 200, road.target.y) then return false, "cannot reach the road destination" end
  road.state = "complete"
  road.raised=nil
  saveRoad(road)
  say("The path to " .. (road.label or destination) .. " is ready.")
  return true
end

function settlement.pendingLighting()
  local value=settlement.get()
  local ids={}
  for id,road in pairs(value.roads or {}) do
    if road.state~="complete" then return nil end
    if not road.lit then ids[#ids+1]=id end
  end
  table.sort(ids)
  return ids[1]
end

function settlement.lightRoad(id)
  local value=settlement.get()
  local road=value.roads[id]
  if not road or road.state~="complete" then return false,"need a completed road before adding lights" end
  value.streetlights=value.streetlights or {}
  local occupied={}
  for _,r in pairs(value.roads) do
    for _,n in ipairs(roadNodes(r)) do occupied[n.x..","..n.z]=true end
  end
  for _,endpoint in pairs(settlement.endpoints()) do occupied[endpoint.x..","..endpoint.z]=true end
  if not road.lights then
    road.lights={}
    local nodes=roadNodes(road)
    for i,node in ipairs(nodes) do
      if i==1 or i%6==0 or i==#nodes then
        local chosen
        for k,post in ipairs(value.streetlights) do
          if (post.x-node.x)^2+(post.z-node.z)^2<=25 then chosen=k; break end
        end
        if not chosen then
          local site=Site.new()
          if not site:scan(node.x-2,node.y,node.z-2,node.x+2,node.y+3,node.z+2) then return false,"cannot survey road lighting" end
          for _,d in ipairs({{0,1},{0,-1},{1,0},{-1,0}}) do
            local x,z=node.x+d[1],node.z+d[2]
            if not occupied[x..","..z] and not roadProtected(x,z) and
                naturalFloor(site:get(x,node.y,z)) and replaceableSite(site:get(x,node.y+1,z)) and
                replaceableSite(site:get(x,node.y+2,z)) and replaceableSite(site:get(x,node.y+3,z)) then
              if #value.streetlights>=32 then return false,"road lighting registry is full" end
              value.streetlights[#value.streetlights+1]={x=x,y=node.y+1,z=z,fence=(memory.get("house").wood or "oak").."_fence"}
              chosen=#value.streetlights
              break
            end
          end
        end
        if chosen then
          local duplicate=false
          for _,k in ipairs(road.lights) do if k==chosen then duplicate=true end end
          if not duplicate then road.lights[#road.lights+1]=chosen end
        end
      end
    end
    memory.set("settlement",value)
    jobs.checkpoint({phase="planning road lights",road=id})
  end
  if #road.lights==0 then return false,"no unobstructed roadside site for torch posts" end
  local fence=(memory.get("house").wood or "oak").."_fence"
  local missing=0
  for _,k in ipairs(road.lights) do
    local p=value.streetlights[k]
    local seen=inspectBlock(p.x,p.y,p.z)
    if not seen then return false,"cannot inspect a torch post" end
    if seen.block~=p.fence then missing=missing+1 end
  end
  storage.fetch("wood","^"..fence.."$",math.max(0,missing-countItem("^"..fence.."$")))
  if countItem("^"..fence.."$")<missing then
    local batches=math.ceil((missing-countItem("^"..fence.."$"))/3)
    if not ensureSticks(2*batches) then return false,"need sticks for torch posts" end
    local planks=fence:gsub("_fence$","_planks")
    local wanted=4*batches
    storage.fetch("wood","^"..planks.."$",math.max(0,wanted-countItem("^"..planks.."$")))
    if countItem("^"..planks.."$")<wanted then
      storage.fetch("wood","^"..planks:gsub("_planks$","_log").."$",math.ceil((wanted-countItem("^"..planks.."$"))/4))
      if not craftUpTo(planks,wanted) then return false,"need wood for torch posts" end
    end
    if not craftUpTo(fence,missing) then return false,"cannot craft torch posts" end
  end
  local wanted=#road.lights+4
  storage.fetch("stone","^torch$",math.max(0,wanted-countItem("^torch$")))
  local ok,reason=makeTorches(wanted)
  if not ok then return false,reason end
  jobs.plan({road=id})
  for _,k in ipairs(road.lights) do
    local p=value.streetlights[k]
    local site=Site.new()
    if not site:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+2,p.z+2) then return false,"torch post site is unavailable" end
    local allowed=function(x,z)
      return not roadProtected(x,z) and not occupied[x..","..z] and naturalFloor(site:get(x,p.y-1,z))
    end
    if site:get(p.x,p.y,p.z)~=p.fence then
      if not replaceableSite(site:get(p.x,p.y,p.z)) or
          not placeFurniture(site,p.x,p.y,p.z,"^"..p.fence.."$",p.y,allowed) then return false,"cannot place a roadside torch post" end
    end
    if site:get(p.x,p.y+1,p.z)~="torch" then
      if not replaceableSite(site:get(p.x,p.y+1,p.z)) or
          not placeFurniture(site,p.x,p.y+1,p.z,"^torch$",p.y,allowed,{crouch=false}) then return false,"cannot light a roadside torch post" end
    end
    local seen=inspectBlock(p.x,p.y+1,p.z)
    if not seen or seen.block~="torch" then return false,"road lighting was not confirmed" end
    p.state="complete"
    memory.set("settlement",value)
    jobs.checkpoint({phase="lighting road",road=id,post=k})
  end
  road.lit=true
  memory.set("settlement",value)
  return true
end
