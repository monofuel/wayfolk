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
  local slot = options and options.slot or toHotbar(pattern, "^dirt$")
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
  local item = "^" .. (plan.material or plan.planks) .. "$"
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

function maintainFarm(plan,deferStorage,harvest)
  if not plan then return false, "need a remembered farm" end
  jobs.plan(plan)
  local harvested, planted = 0, 0
  for x = plan.x0, plan.x1 do
    for z = plan.z0, plan.z1 do
      local y = plan.floorY + 1
      local crop, error = inspectBlock(x, y, z)
      if not crop then return false, error end
      -- Keep replanting empty cells, but do not add to a harvest that the
      -- existing transfer path has already proved unable to put away.
      if harvest~=false and crop.block == "wheat" and crop.age == crop.maxAge and not (memory.get("storage_capacity_needed") or {}).food then
        if not goTo(x + 0.5, z + 0.5, 0.25) then return false, "cannot reach mature wheat" end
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
          if not goTo(x + 0.5, z + 0.5, 0.25) then return false, "cannot reach farm cell" end
          if crop.block == "snow" and not mineAt(x, y, z, 100, "snow") then return false, "cannot plant through snow" end
          if soil.block ~= "farmland" then
            local ok, reason = ensureTool("hoe")
            if not ok then return false, reason end
            if not goTo(x + 0.5, z + 0.5, 0.25) or
                not useOnTop(x, plan.floorY, z, "_hoe$", plan.floorY, "farmland") then return false, "cannot prepare farm soil" end
          end
          if not useOnTop(x, plan.floorY, z, "^wheat_seeds$", y, "wheat") then return false, "cannot replant farm cell" end
          planted = planted + 1
        end
      end
      jobs.checkpoint({phase = "maintaining farm", x = x, z = z, harvested = harvested, planted = planted})
    end
  end
  if deferStorage then return true end
  if not storage.put("food", "^wheat$",nil,true) then return false, "cannot store harvested wheat" end
  local surplus = countItem("^wheat_seeds$") - 8
  if surplus > 0 and not storage.put("food", "^wheat_seeds$", surplus) then return false, "cannot store surplus seeds" end
  return true
end

function maintainAllFarms(harvest)
  for _,plot in ipairs(farmPlots()) do
    if plot.state~="reserved" then
      local ok,why=maintainFarm(plot,true,harvest)
      if not ok then return false,why end
    end
  end
  if not storage.put("food","^wheat$",nil,true) then return false,"cannot store harvested wheat" end
  local surplus=countItem("^wheat_seeds$")-8
  if surplus>0 and not storage.put("food","^wheat_seeds$",surplus) then return false,"cannot store surplus seeds" end
  return true
end

local function labelLines(category)
  if category=="stone" then return {"Stone &","Building","",""} end
  if category=="food" then return {"Food &","Seeds","",""} end
  if category=="metals" then return {"Ores &","Metals","",""} end
  return {storage.labels[category],"","",""}
end

local function signMatches(seen,lines)
  for _,side in ipairs({seen.front or {},seen.back or {}}) do
    local same=true
    for i=1,4 do if side[i]~=lines[i] then same=false end end
    if same then return true end
  end
  return false
end

local function signText(seen)
  local parts={}
  for _,side in ipairs({seen.front or {},seen.back or {}}) do
    for _,line in ipairs(side) do if line~="" then parts[#parts+1]=line end end
  end
  return table.concat(parts," ")
end

-- A player-written sign that names the chest's own category is its label.
local function manualLabel(seen,category)
  local text=signText(seen)
  return text~="" and storage.categoryFromText(text)==category
end

-- Keep pending labels only for currently registered chest/category pairs.
function storage.labelQueue()
  local queue=memory.get("storage_label_retry") or {}
  local registered={}
  for _,category in ipairs(storage.categories) do
    for _,c in ipairs(storage.chests(category)) do registered[c.x..","..c.y..","..c.z]=category end
  end
  local changed=false
  for key,entry in pairs(queue) do
    if registered[key]~=entry.category then queue[key]=nil; changed=true end
  end
  if changed then memory.set("storage_label_retry",queue) end
  return queue
end

function storage.queueLabel(category,chest,reason)
  local queue=storage.labelQueue()
  queue[chest.x..","..chest.y..","..chest.z]={x=chest.x,y=chest.y,z=chest.z,category=category,reason=reason,tick=tick}
  memory.set("storage_label_retry",queue)
  memory.set("storage_labeled",nil)
end

local function labelDone(chest)
  local queue=memory.get("storage_label_retry")
  local key=chest.x..","..chest.y..","..chest.z
  if queue and queue[key] then
    queue[key]=nil
    memory.set("storage_label_retry",queue)
  end
end

-- Yielding: label one chest on a side that is clear or already carries its
-- label. A side taken by a player's block or sign is left alone and another
-- side is chosen. The third result marks failures local to this chest.
local function labelChest(category,chest,species,plans)
  local signItem=species.."_sign"
  local x,y,z=chest.x,chest.y,chest.z
  if eyeDistance(x+0.5,y+0.5,z+0.5)>20 and not approachContainer(x,y,z) then
    return false,"cannot reach the chest to inspect its label"
  end
  local key=x..","..y..","..z
  local lines=labelLines(category)
  local blocked
  for _=1,2 do
    local site=Site.new()
    if not site:scan(x-2,y-2,z-2,x+2,y+2,z+2) then return false,"cannot survey chest label" end
    if site:get(x,y,z)~="chest" then return false,"labeled chest is missing",true end
    local p=plans[key]
    if not p then
      local sides={{0,1,3},{-1,0,4},{0,-1,2},{1,0,5}}
      table.sort(sides,function(a,b) return distanceTo(x+a[1],z+a[2])<distanceTo(x+b[1],z+b[2]) end)
      for _,d in ipairs(sides) do
        local sx,sz=x+d[1],z+d[2]
        local block=site:get(sx,y,sz)
        local usable=not block or block=="air" or block=="snow"
        if block and block:match("_wall_sign$") then
          local seen=inspectBlock(sx,y,sz)
          usable=seen and (signMatches(seen,lines) or manualLabel(seen,category))
        end
        local standY=site:solid(sx,y-1,sz) and y or y-1
        if usable and site:solid(sx,standY-1,sz) and passableName(site:get(sx,standY,sz) or "air") and
            passableName(site:get(sx,standY+1,sz) or "air") then
          p={x=sx,y=y,z=sz,dx=d[1],dz=d[2],face=d[3],standY=standY}
          plans[key]=p
          memory.set("storage_signs",plans)
          break
        end
      end
    end
    if not p then return false,"no accessible chest side for a label",true end
    if not goTo(p.x+0.5,p.z+0.5,0.2,600,nil,p.standY) then return false,"cannot reach chest label",true end
    local seen,reason=inspectBlock(p.x,p.y,p.z)
    if not seen then return false,reason end
    if seen.block=="snow" then
      jobs.intent({kind="clear chest label snow",x=p.x,y=p.y,z=p.z})
      local cleared=mineAt(p.x,p.y,p.z,100,"snow")
      jobs.intent(nil)
      if not cleared then return false,"cannot clear snow at the chest label",true end
      seen,reason=inspectBlock(p.x,p.y,p.z)
      if not seen then return false,reason end
    end
    blocked=nil
    if not seen.block:match("_wall_sign$") then
      if seen.block~="air" then blocked="chest label site is occupied"
      else
        if countItem("^"..signItem.."$")==0 then
          storage.fetch("wood","^"..signItem.."$",1)
          if countItem("^"..signItem.."$")==0 then
            storage.fetch("wood","^"..species.."_planks$",math.max(0,6-countItem("^"..species.."_planks$")))
            if countItem("^"..species.."_planks$")<6 then
              storage.fetch("wood","^"..species.."_log$",2)
              if not craftItem(species.."_planks",6) then return false,"need wood for chest signs" end
            end
            if not ensureSticks(1) or not craftItem(signItem,1) then return false,"cannot craft chest signs" end
          end
        end
        if not goTo(p.x+0.5,p.z+0.5,0.2,600,nil,p.standY) then return false,"cannot return to chest label",true end
        local slot=toHotbar("^"..signItem.."$")
        if not slot then return false,"chest sign is unavailable" end
        jobs.intent({kind="chest side sign",x=p.x,y=p.y,z=p.z})
        sneak(true)
        coroutine.yield()
        if not waitUntil(function()
          sneak(true); selectSlot(slot)
          lookAt(x+0.5+p.dx*0.44,y+0.55,z+0.5+p.dz*0.44,PLACE_EYE_HEIGHT)
          return lookingAt(x,y,z) and me.look.face==p.face
        end,20) then jobs.intent(nil); return false,"cannot aim at chest side",true end
        use(); coroutine.yield(); sneak(false)
        seen=inspectBlock(p.x,p.y,p.z)
        jobs.intent(nil)
        if not seen or seen.block~=species.."_wall_sign" then return false,"side sign placement was not confirmed",true end
      end
    end
    if not blocked and not signMatches(seen,lines) and not manualLabel(seen,category) then
      if signText(seen)~="" then blocked="chest label was changed by a player"
      else
        if not waitUntil(function()
          lookAt(p.x+0.5-p.dx*0.4375,y+0.5,p.z+0.5-p.dz*0.4375)
          return lookingAt(p.x,p.y,p.z)
        end,20) then return false,"cannot aim at chest sign",true end
        local result
        result,reason=interactBlock("sign",p.x,p.y,p.z,{lines=lines})
        if not result then return false,reason end
      end
    end
    if not blocked then
      local above=inspectBlock(x,y+1,z)
      if above and above.block:match("_sign$") and not above.block:match("_wall_sign$") and signMatches(above,lines) then
        jobs.intent({kind="remove old chest label",x=x,y=y+1,z=z})
        if not mineAt(x,y+1,z,100,above.block) then jobs.intent(nil); return false,"cannot remove old chest label",true end
        jobs.intent(nil)
        collectDrops(2,80)
      end
      jobs.checkpoint({phase="labeling storage",category=category})
      return true
    end
    plans[key]=nil
    memory.set("storage_signs",plans)
  end
  return false,blocked,true
end

-- Label registered chests; retry local failures, stop on missing materials.
function labelStorage(house,only)
  local queue=storage.labelQueue()
  if not only and next(queue)==nil and memory.get("storage_labeled") and memory.get("storage_label_style")=="wall" then return true end
  local species=(house or {}).wood or "oak"
  local plans=memory.get("storage_signs") or {}
  local failed
  for _,category in ipairs(storage.categories) do
    local chests=storage.chests(category)
    if only then chests=category==only.category and {only} or {} end
    for _,chest in ipairs(chests) do
      local ok,reason,local_=labelChest(category,chest,species,plans)
      if ok then labelDone(chest)
      else
        storage.queueLabel(category,chest,reason)
        if not local_ then return false,reason end
        failed=failed or reason
      end
    end
  end
  if failed then return false,failed end
  if not only then
    memory.set("storage_labeled",true)
    memory.set("storage_label_style","wall")
  end
  return true
end

local STORAGE_SURVEY_COOLDOWN=6000
local STORAGE_SITE_ATTEMPTS=3
local STORAGE_SIDES={{1,0},{-1,0},{0,1},{0,-1}}

-- True while a failed capacity survey for the category is cooling down.
function storage.surveyCooling(category)
  local blocked=(memory.get("storage_expansion_blocked") or {})[category]
  return blocked~=nil and blocked.tick<=tick and tick-blocked.tick<STORAGE_SURVEY_COOLDOWN
end

local function surveyBlocked(category,reason)
  local blocked=memory.get("storage_expansion_blocked") or {}
  blocked[category]=reason and {tick=tick,reason=reason} or nil
  memory.set("storage_expansion_blocked",blocked)
end

-- Managed cells a new chest must never take, even while their block is
-- missing: building furniture and stations, both Drop Off halves and every
-- registered or shared chest. Values name the expected block.
local function storageReservedCells()
  local cells={}
  local function add(c,item) if c and c.x and c.y and c.z then cells[c.x..","..c.y..","..c.z]=item end end
  for _,entry in pairs(settlement.get().buildings) do
    for _,cell in ipairs(entry.furniture or {}) do add(cell,cell.item or "furniture") end
  end
  add(memory.get("crafting_table"),"crafting_table"); add(memory.get("furnace"),"furnace")
  local dropOff=memory.get("drop_off")
  if dropOff then
    add(dropOff,"chest")
    if dropOff.x2 then add({x=dropOff.x2,y=dropOff.y,z=dropOff.z},"chest") end
  end
  for _,category in ipairs(storage.categories) do
    for _,chest in ipairs(storage.chests(category)) do add(chest,"chest") end
  end
  for _,chest in ipairs(memory.get("shared_storage") or {}) do add(chest,"chest") end
  return cells
end

local function openStorageCell(site,p,reserved,x,y,z)
  return x>p.x0 and x<p.x1 and z>p.z0 and z<p.z1 and not reserved[x..","..y..","..z] and
    not site:get(x,y,z) and not site:get(x,y+1,z) and site:solid(x,y-1,z)
end

-- Checks a chest cell inside building plan p against the scanned site.
-- Preserve standing/furniture access and refuse horizontally joining chests.
local function storageSiteCheck(site,p,reserved,x,y,z,floor,prefer,groundY)
  local here=site:get(x,y,z)
  if here and here~="snow" then return nil,"new storage site is occupied" end
  if reserved[x..","..y..","..z] then return nil,"new storage site belongs to managed furniture" end
  if site:get(x,y+1,z) then return nil,"new chest needs clear space above" end
  if not site:solid(x,y-1,z) or (floor and site:get(x,y-1,z)~=floor) then return nil,"new storage floor changed" end
  local stand
  groundY=groundY or y
  for _,d in ipairs(STORAGE_SIDES) do
    local nx,nz=x+d[1],z+d[2]
    local block,managed=site:get(nx,y,nz),reserved[nx..","..y..","..nz]
    if block=="chest" or block=="trapped_chest" or managed=="chest" then return nil,"new chest would join neighbouring storage" end
    if managed then
      local access=false
      for _,e in ipairs(STORAGE_SIDES) do
        local ax,az=nx+e[1],nz+e[2]
        if not (ax==x and az==z) and openStorageCell(site,p,reserved,ax,y,az) then access=true end
      end
      if not access then return nil,"new chest would block access to managed furniture" end
    elseif openStorageCell(site,p,reserved,nx,groundY,nz) then
      if not stand or (prefer and nx==prefer.x and nz==prefer.z) then stand={x=nx,y=groundY,z=nz} end
    end
  end
  if not stand then return nil,"new storage site has no clear standing space" end
  return stand
end

local function releaseStorageSite(pending,reason)
  local needed=memory.get("storage_capacity_needed") or {}
  needed[pending.category]=true
  memory.set("storage_capacity_needed",needed)
  memory.set("storage_expansion",nil)
  log("storage: released planned "..pending.category.." capacity at "..pending.x..","..pending.y..","..pending.z..": "..reason)
end

-- Release and cool down sites after bounded transient failures.
local function storageSiteAttempt(pending,reason)
  pending.attempts=(pending.attempts or 0)+1
  if pending.attempts>=STORAGE_SITE_ATTEMPTS then
    releaseStorageSite(pending,reason)
    surveyBlocked(pending.category,reason)
  else memory.set("storage_expansion",pending) end
  return false,reason
end

local function holdUnresolvedStorage(pending,reason)
  local held=memory.get("storage_expansion_unresolved") or {}
  pending.reason=reason
  held[pending.category]=pending
  memory.set("storage_expansion_unresolved",held)
  memory.set("storage_expansion",nil)
  log("storage: "..reason)
end

-- Adopt confirmed owned placement; registry/furniture updates are idempotent.
local function adoptStorage(pending,view)
  storage.register(pending.category,pending)
  storage.finishCapacityFixture(pending)
  storage.recordCapacityOverflow(pending)
  storage.observeCapacity(pending.category,pending,view)
  local registry=settlement.get()
  local entry=registry.buildings[pending.building]
  if entry then
    entry.furniture=entry.furniture or {}
    local listed=false
    for _,cell in ipairs(entry.furniture) do
      if cell.x==pending.x and cell.y==pending.y and cell.z==pending.z then listed=true end
    end
    if not listed then
      entry.furniture[#entry.furniture+1]={x=pending.x,y=pending.y,z=pending.z,item="chest",category=pending.category}
    end
    memory.set("settlement",registry)
  end
  storage.queueLabel(pending.category,pending,"new storage needs a label")
  surveyBlocked(pending.category,nil)
  pending.phase,pending.beforeChests,pending.attempts="placed",nil,nil
  memory.set("storage_expansion",pending)
end

-- Confirm empty single-chest placement plus exactly one consumed chest.
-- Untouched plans retry; ambiguous outcomes remain unregistered and retained.
function storage.resolvePlacement()
  local pending=memory.get("storage_expansion")
  if not pending or pending.phase~="placing" then return true end
  if pending.schema~=1 or type(pending.beforeChests)~="number" then
    holdUnresolvedStorage(pending,"unsupported storage placement receipt")
    return true
  end
  local view,reason=inspectBlock(pending.x,pending.y,pending.z)
  if not view then return false,reason or "cannot inspect the storage placement" end
  local carried=countItem("^chest$")
  if view.block=="chest" and carried==pending.beforeChests-1 and view.items and #view.items==0 and
      view.containerSlots==27 and #storage.chests(pending.category)<16 then
    adoptStorage(pending,view)
  elseif replaceableSite(view.block) and carried==pending.beforeChests then
    pending.phase,pending.beforeChests="planned",nil
    memory.set("storage_expansion",pending)
  else
    holdUnresolvedStorage(pending,"storage placement at "..pending.x..","..pending.y..","..pending.z..
      " is ambiguous ("..tostring(view.block)..", "..carried.." chests carried, "..pending.beforeChests..
      " before); preserving it unregistered")
  end
  return true
end

-- Close placed capacity; failed labels remain queued independently.
local function finishPlacedStorage(pending)
  local ok,reason=labelStorage(memory.get("house") or {wood="oak"},pending)
  if ok and pending.labelsComplete and next(storage.labelQueue())==nil then memory.set("storage_labeled",true) end
  local needed=memory.get("storage_capacity_needed") or {}
  needed[pending.category]=nil
  memory.set("storage_capacity_needed",needed)
  memory.set("storage_expansion",nil)
  if ok then log("storage: added labeled "..pending.category.." capacity at "..pending.x..","..pending.y..","..pending.z)
  else log("storage: added "..pending.category.." capacity; its label waits for a retry: "..tostring(reason)) end
end

-- Yielding: survey managed buildings for a chest cell and record the plan.
local function planStorageSite(category,chests)
  local home=memory.get("house")
  if not memory.get("settlement") and not (home and home.x0 and home.x1 and home.z0 and home.z1 and home.floorY) then
    return nil,"need a surveyed managed building for storage expansion"
  end
  local buildings,group=storage.expansionBuildings(category,chests)
  local reserved=storageReservedCells()
  for _,entry in ipairs(buildings) do
    local p=entry.plan
    local ix,iz=p.doorX*2-entry.entrance.x,p.doorZ*2-entry.entrance.z
    if goTo(ix+0.5,iz+0.5,0.3,600,nil,entry.entrance.y) then
      local site=Site.new()
      if site:scan(p.x0,p.floorY,p.z0,p.x1,p.floorY+3,p.z1) then
        local cells={}
        for x=p.x0+1,p.x1-1 do for z=p.z0+1,p.z1-1 do
          if (x==p.x0+1 or x==p.x1-1 or z==p.z0+1 or z==p.z1-1) and
              x~=p.doorX and z~=p.doorZ then cells[#cells+1]={x=x,z=z,y=p.floorY+1} end
        end end
        -- One upper tier over registered single chests preserves floor space.
        for _,chest in ipairs(chests) do
          if chest.y==p.floorY+1 and inside(p,chest.x,chest.z) and chest.x~=p.doorX and chest.z~=p.doorZ then
            cells[#cells+1]={x=chest.x,y=chest.y+1,z=chest.z,raised=true}
          end
        end
        table.sort(cells,function(a,b)
          if (a.raised or false)~=(b.raised or false) then return not a.raised end
          return distanceTo(a.x,a.z)<distanceTo(b.x,b.z)
        end)
        for _,cell in ipairs(cells) do
          local x,y,z=cell.x,cell.y,cell.z
          local lower=cell.raised and inspectBlock(x,y-1,z)
          local eligible=not cell.raised or lower and lower.block=="chest" and lower.containerSlots==27 and lower.items
          local stand=eligible and storageSiteCheck(site,p,reserved,x,y,z,cell.raised and "chest",nil,cell.raised and y-1)
          if stand then
            local pending={schema=1,category=category,building=entry.id,x=x,y=y,z=z,stand=stand,
              floor=site:get(x,y-1,z),raised=cell.raised,phase="planned",labelsComplete=memory.get("storage_labeled")}
            if group and group~="unhoused" and storage.capacityPoolGroup(category,entry.id)~=group then pending.overflowFrom=group end
            memory.set("storage_expansion",pending)
            surveyBlocked(category,nil)
            return pending
          end
        end
      end
    end
  end
  return nil,"no safe storage space inside managed buildings"
end

-- Add capacity to full managed storage, retaining placement/label custody.
-- Release obsolete plans and replan an obstructed site at most once.
function storage.expand(category,replanned)
  local balancing=memory.get("storage_balance")
  if category=="stone" and balancing then return storage.balanceBuildingMaterials(balancing.source) end
  if not storage.labels[category] then return false,"unsupported storage expansion" end
  local resolved,reason=storage.resolvePlacement()
  if not resolved then return false,reason end
  local pending=memory.get("storage_expansion")
  if pending and pending.phase=="placed" then
    finishPlacedStorage(pending)
    if pending.category==category then return true end
    pending=nil
  end
  local held=(memory.get("storage_expansion_unresolved") or {})[category]
  if held then return false,held.reason end
  if pending and pending.category~=category then
    releaseStorageSite(pending,"another category needs capacity first")
    pending=nil
  end
  local chests=storage.chests(category)
  if #chests==0 or (not pending and #chests>=16) then return false,"need managed storage with room in its registry" end
  local needed=memory.get("storage_capacity_needed") or {}
  if not pending then
    if storage.surveyCooling(category) then return false,memory.get("storage_expansion_blocked")[category].reason end
    local source=(memory.get("storage_capacity_sources") or {})[category]
    local group=source and storage.capacityPool(category,source)
    for _,chest in ipairs(chests) do
      if not group or group==storage.capacityPool(category,chest) then
      if not approachContainer(chest.x,chest.y,chest.z) then return false,"cannot inspect storage capacity safely" end
      local view=inspectBlock(chest.x,chest.y,chest.z)
      if not view or view.block~="chest" or not view.items or not view.containerSlots then
        return false,"storage capacity observation is incomplete"
      end
      local sortable=false
      if category=="inbox" then
        for _,stack in ipairs(view.items) do if storage.category(stack.item) then sortable=true end end
      end
      if #view.items<view.containerSlots-1 or sortable then
        needed[category]=nil; memory.set("storage_capacity_needed",needed)
        if sortable then return false,"sort recognized Drop Off loot before adding capacity" end
        return true
      end
      end
    end
    local bulk=((memory.get("settlement") or {}).buildings or {}).bulk_store
    if category=="stone" and source and bulk and bulk.state=="complete" and group~="bulk_store" then
      return storage.balanceBuildingMaterials(source)
    end
    pending,reason=planStorageSite(category,chests)
    if not pending then
      surveyBlocked(category,reason)
      return false,reason
    end
  end
  local entry=settlement.get().buildings[pending.building]
  if not entry or not entry.plan then
    releaseStorageSite(pending,"its building is no longer managed")
    if replanned then return false,"new storage site is no longer managed" end
    return storage.expand(category,true)
  end
  local plan=entry.plan
  local function recheck(prefer)
    if pending.overflowFrom and not storage.sharedCapacityBuilding(pending.building,settlement.get().buildings[pending.building]) then return nil,"the shared overflow building is no longer available",true end
    local site=Site.new()
    if pending.raised then
      local registered=false
      for _,c in ipairs(storage.chests(category)) do
        if c.x==pending.x and c.y==pending.y-1 and c.z==pending.z then registered=true end
      end
      local lower=registered and inspectBlock(pending.x,pending.y-1,pending.z)
      if not lower or lower.block~="chest" or lower.containerSlots~=27 or not lower.items then return nil,"storage support changed",true end
    end
    if not site:scan(pending.x-2,pending.raised and pending.y-2 or pending.y-1,pending.z-2,pending.x+2,pending.y+2,pending.z+2) then
      return nil,"cannot recheck storage site"
    end
    local stand,why=storageSiteCheck(site,plan,storageReservedCells(),pending.x,pending.y,pending.z,pending.floor,prefer,pending.raised and pending.y-1)
    if not stand then return nil,why,true end
    return site,stand
  end
  local site,stand,obstructed=recheck(pending.stand)
  if obstructed then
    releaseStorageSite(pending,stand)
    if replanned then return false,stand end
    return storage.expand(category,true)
  end
  if not site then return false,stand end
  local wanted,materialError=storage.capacityFixtures(pending)
  if not wanted then return false,materialError end
  pending.chestTarget=wanted
  memory.set("storage_expansion",pending)
  if countItem("^chest$")<wanted then
    local species=(memory.get("house") or {}).wood or "oak"
    local planks=species.."_planks"
    local wanted=8+storage.reserved(planks)
    storage.fetch("wood","^"..planks.."$",math.max(0,wanted-countItem("^"..planks.."$")))
    if countItem("^"..planks.."$")<wanted then
      storage.fetch("wood","^"..species.."_log$",math.ceil((wanted-countItem("^"..planks.."$"))/4))
      if not craftUpTo(planks,wanted) then
        surveyBlocked(category,"need wood to expand storage")
        return false,"need wood to expand storage"
      end
    end
    if not craftItem("chest",pending.chestTarget) then
      surveyBlocked(category,"cannot craft storage capacity")
      return false,"cannot craft storage capacity"
    end
  end
  if not goTo(stand.x+0.5,stand.z+0.5,0.2,600) or not goTo(stand.x+0.5,stand.z+0.5,0.2,100,stand.y or pending.y) then
    return storageSiteAttempt(pending,"cannot reach new storage site")
  end
  local here
  site,here,obstructed=recheck(stand)
  if obstructed then
    releaseStorageSite(pending,here)
    if replanned then return false,here end
    return storage.expand(category,true)
  end
  if not site then return false,here end
  if here.x~=stand.x or here.z~=stand.z then return storageSiteAttempt(pending,"storage standing space changed") end
  local slot,slotError=storage.capacityFixtureSlot(pending)
  if not slot then return false,slotError end
  pending.schema,pending.stand,pending.phase,pending.beforeChests=1,stand,"placing",countItem("^chest$")
  memory.set("storage_expansion",pending)
  jobs.intent({kind="storage expansion placement",x=pending.x,y=pending.y,z=pending.z})
  placeAt(site,pending.x,pending.y,pending.z,"^chest$",{crouch=true,belowOnly=true,slot=slot})
  resolved,reason=storage.resolvePlacement()
  if resolved then jobs.intent(nil) end
  if not resolved then return false,reason end
  pending=memory.get("storage_expansion")
  if not pending then return false,"additional storage placement is unresolved" end
  if pending.phase~="placed" then return storageSiteAttempt(pending,"cannot place additional storage") end
  jobs.checkpoint({phase="expanding storage",category=category})
  finishPlacedStorage(pending)
  return true
end

jobs.registerTransfer("storage_balance",function(receipt,moved)
  local batch=assert(memory.get("storage_balance"),"storage movement has no receipt")
  assert(batch.item==receipt.item)
  if receipt.direction=="withdraw" then batch.collected=receipt.payload.before+moved
  else batch.stored=receipt.payload.before+moved end
  memory.set("storage_balance",batch)
end)

-- Yielding: free two stacks in a pressured workshop in one bounded trip to
-- the new bulk store. Only ordinary shared building materials move; exact
-- verified transfers preserve the contents through interruption and reload.
function storage.balanceBuildingMaterials(source)
  local batch=memory.get("storage_balance")
  if not batch then
    local target
    for _,chest in ipairs(storage.chests("stone")) do
      if storage.capacityGroup(chest)=="bulk_store" then target=chest; break end
    end
    if not target then return false,"the bulk store has no registered materials chest" end
    if not approachContainer(source.x,source.y,source.z) then return false,"cannot reach the pressured materials chest" end
    local seen=inspectBlock(source.x,source.y,source.z)
    if not seen or not seen.items then return false,"cannot observe the materials to move" end
    local counts,custom={},{}
    for _,stack in ipairs(seen.items) do
      counts[stack.item]=(counts[stack.item] or 0)+stack.count
      if stack.custom then custom[stack.item]=true end
    end
    local item,quantity
    for name,count in pairs(counts) do
      if storage.category(name)=="stone" and not custom[name] and countItem("^"..name.."$")==0 and
          storage.reserved(name)==0 and (not quantity or count>quantity) then item,quantity=name,count end
    end
    if not item then return false,"no unreserved ordinary building-material batch can move safely" end
    batch={schema=1,source=source,target=target,item=item,count=math.min(128,quantity),collected=0,stored=0}
    memory.set("storage_balance",batch)
  end
  local ok,why=jobs.resolveTransfer()
  if not ok then return false,why end
  batch=memory.get("storage_balance")
  while batch.collected<batch.count do
    if not approachContainer(batch.source.x,batch.source.y,batch.source.z) then return false,"cannot collect the shared materials batch" end
    local moved,why=jobs.transfer("storage_balance",batch.source,batch.item,"withdraw",batch.count-batch.collected,nil,{before=batch.collected})
    if moved==0 then return false,why or "the source materials changed" end
    batch=memory.get("storage_balance")
  end
  while batch.stored<batch.collected do
    if not approachContainer(batch.target.x,batch.target.y,batch.target.z) then return false,"cannot reach the bulk storage chest" end
    local moved,why=jobs.transfer("storage_balance",batch.target,batch.item,"deposit",batch.collected-batch.stored,nil,{before=batch.stored})
    if moved==0 then return false,why or "the bulk materials chest is full" end
    batch=memory.get("storage_balance")
  end
  memory.set("storage_last_balance",batch)
  memory.set("storage_balance",nil)
  return true
end

local function approachFurnace(furnace)
  if eyeDistance(furnace.x + 0.5, furnace.y + 0.5, furnace.z + 0.5) <= 23 then return true end
  return approachContainer(furnace.x, furnace.y, furnace.z)
end

function ensureFurnace(house)
  local furnace = memory.get("furnace")
  if furnace then
    local reached = approachFurnace(furnace)
    local seen = inspectBlock(furnace.x, furnace.y, furnace.z)
    if seen and seen.block == "furnace" then return furnace end
    if not seen and not reached then return nil, "cannot reach the remembered furnace" end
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

local function furnaceFuelUnits(item)
  local units=({coal=8,charcoal=8,stick=0.5,lava_bucket=100,blaze_rod=12})[item]
  if item:match("_planks$") or item:match("_log$") or item:match("_wood$") then return 1.5 end
  return units
end

jobs.registerTransfer("charcoal",function(receipt,moved)
  local batch=assert(memory.get("charcoal_batch"),"charcoal transfer has no batch")
  local p=receipt.payload
  if p.operation=="load" then
    assert(receipt.item==batch.input and receipt.direction=="deposit")
    batch.remaining=p.remaining+moved
    batch.inputRemaining=p.inputRemaining-moved
  elseif p.operation=="fuel" then
    assert(receipt.item==(batch.fuel or "stick") and receipt.direction=="deposit")
    batch.fuelRemaining=p.fuelRemaining-moved
  elseif p.operation=="collect" then
    assert(receipt.item=="charcoal" and receipt.direction=="withdraw")
    batch.remaining=p.remaining-moved
  else error("unknown charcoal transfer operation") end
  memory.set("charcoal_batch",batch)
end)

local function charcoalTransfer(operation,target,item,direction,count,slot)
  local ok,reason=jobs.resolveTransfer()
  if not ok then return 0,reason end
  local batch=assert(memory.get("charcoal_batch"))
  return jobs.transfer("charcoal",target,item,direction,count,slot,
    {operation=operation,remaining=batch.remaining,inputRemaining=batch.inputRemaining or 0,fuelRemaining=batch.fuelRemaining or 0})
end

local function charcoalFuelNeeded(seen,count,started)
  local output,storedFuel=0,0
  local fuelStack
  for _,stack in ipairs(seen.items or {}) do
    if stack.slot==2 and stack.item=="charcoal" then output=stack.count end
    if stack.slot==1 then
      fuelStack=stack
      storedFuel=(furnaceFuelUnits(stack.item) or 0)*200*stack.count
    end
  end
  local cookTotal=(seen.cookTotalTicks or 0)>0 and seen.cookTotalTicks or 200
  storedFuel=seen.storedFuelTicks or storedFuel
  local progress=started and (seen.cookTicks or 0) or 0
  local needed=math.max(0,(count-math.min(count,started and output or 0))*cookTotal-progress)
  return math.ceil(math.max(0,needed-(seen.burnTicks or 0)-storedFuel)/100),fuelStack
end

local function smeltCharcoalBatch(count, house)
  local resolved,transferError=jobs.resolveTransfer()
  if not resolved then return false,transferError end
  if memory.get("metal_batch") then return false,"the furnace is finishing a supplied metal batch" end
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
    count = math.min(count, available,8)
    if not approachFurnace(furnace) then return false,"cannot reach the furnace" end
    local fresh=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not fresh then return false,"cannot inspect furnace fuel" end
    for _,stack in ipairs(fresh.items or {}) do
      if stack.slot==0 or stack.slot==2 then return false,"the furnace changed while collecting charcoal materials" end
    end
    local fuelRemaining=charcoalFuelNeeded(fresh,count,false)
    local fuel="stick"
    if fuelRemaining>0 and not ensureSticks(fuelRemaining) then return false, "need wooden furnace fuel" end
    count=math.min(count,countItem("^"..input.."$"))
    if count==0 then return false,"need logs to make charcoal" end
    batch = {remaining = 0,inputRemaining=count,furnace=furnace,input=input,fuel=fuel,fuelRemaining=fuelRemaining}
    memory.set("charcoal_batch", batch)
  end
  if batch.furnace.x ~= furnace.x or batch.furnace.y ~= furnace.y or batch.furnace.z ~= furnace.z then
    return false, "charcoal batch belongs to a different furnace"
  end
  if (batch.inputRemaining or 0)>0 then
    local moved,reason=charcoalTransfer("load",furnace,batch.input,"deposit",batch.inputRemaining,0)
    batch=memory.get("charcoal_batch")
    if reason or moved==0 or batch.inputRemaining>0 then return false,reason or "cannot load furnace" end
  end
  local fuelDeadline=tick+300*batch.remaining+200
  while tick<fuelDeadline do
    local current=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not current then return false,"cannot inspect the charcoal fuel" end
    for _,stack in ipairs(current.items or {}) do
      if stack.slot==0 and stack.item~=batch.input then return false,"the furnace input changed during charcoal smelting" end
      if stack.slot==2 and stack.item~="charcoal" then return false,"the furnace output changed during charcoal smelting" end
    end
    local needed,fuelStack=charcoalFuelNeeded(current,batch.remaining,true)
    batch.fuel,batch.fuelRemaining="stick",needed
    memory.set("charcoal_batch",batch)
    if needed==0 then break end
    if not fuelStack or fuelStack.item=="stick" then
      if not ensureSticks(needed) then return false,"need wooden furnace fuel" end
      local _,reason=charcoalTransfer("fuel",furnace,"stick","deposit",needed,1)
      batch=memory.get("charcoal_batch")
      if reason or batch.fuelRemaining>0 then return false,reason or "cannot fuel furnace; batch remains in the furnace" end
      break
    end
    waitTicks(20)
    jobs.checkpoint({phase="waiting for the charcoal fuel slot",furnace=furnace})
  end
  if (batch.fuelRemaining or 0)>0 then return false,"the charcoal fuel slot remains occupied" end
  local deadline = tick + 300 * batch.remaining + 200
  while tick < deadline do
    local output
    output, error = inspectBlock(furnace.x, furnace.y, furnace.z)
    if not output then return false, error end
    for _, stack in ipairs(output.items or {}) do
      if stack.slot == 2 and stack.item == "charcoal" then
        local _,reason=charcoalTransfer("collect",furnace,"charcoal","withdraw",math.min(batch.remaining,stack.count),2)
        batch=memory.get("charcoal_batch")
        if reason then return false,reason end
      end
    end
    if batch.remaining <= 0 then memory.set("charcoal_batch", nil); return true end
    waitTicks(20)
    jobs.checkpoint({phase = "smelting charcoal", furnace = furnace})
  end
  return false, "charcoal smelting did not finish"
end

function finishCharcoal(house)
  local ok,reason=jobs.resolveTransfer()
  if not ok then return false,reason end
  local batch=memory.get("charcoal_batch")
  if not batch then return true end
  if batch.remaining<=0 and (batch.inputRemaining or 0)<=0 then memory.set("charcoal_batch",nil); return true end
  return smeltCharcoalBatch(0,house or memory.get("house"))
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

jobs.registerTransfer("metal",function(receipt,moved)
  local batch=assert(memory.get("metal_batch"),"metal transfer has no batch")
  local p=receipt.payload
  if p.operation=="load" then
    assert(receipt.item==batch.input and receipt.direction=="deposit")
    batch.remaining=p.remaining+moved
    batch.inputRemaining=p.inputRemaining-moved
  elseif p.operation=="fuel" then
    assert(receipt.item==batch.fuel and receipt.direction=="deposit")
    batch.fuelRemaining=p.fuelRemaining-moved
  elseif p.operation=="collect" then
    assert(receipt.item==batch.output and receipt.direction=="withdraw")
    batch.remaining=p.remaining-moved
    batch.collected=p.collected+moved
  elseif p.operation=="store" then
    assert(receipt.item==batch.output and receipt.direction=="deposit")
    batch.collected=p.collected-moved
    if batch.requestId then
      local requests=memory.get("requests") or {}
      for _,request in ipairs(requests) do
        if request.id==batch.requestId then
          request.delivered=p.delivered+moved
          if moved>0 then request.destination=receipt.target end
        end
      end
      memory.set("requests",requests)
    end
  else error("unknown metal transfer operation") end
  memory.set("metal_batch",batch)
end)

local metalTransfer=storage.metalTransfer
local carriedMetal=storage.smeltAvailable
local metalDeposit=storage.depositMetal

function smeltSuppliedMetals(wantedOutput, requestId,n)
  n=goalSkills.smeltLimit(n);if not n then return false,"invalid limit" end
  local resolved,transferError=jobs.resolveTransfer()
  if not resolved then return false,transferError end
  if wantedOutput and wantedOutput~="iron_ingot" and wantedOutput~="copper_ingot" and wantedOutput~="gold_ingot" then
    return false,"unsupported supplied metal"
  end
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
      batch,reason=storage.startMetalOutput(furnace,output)
      if not batch then return false,reason end
    end
    if not batch then
      if existingFuel and existingFuel.custom~=false then return false,"the furnace has custom or unverified fuel; I left it in place" end
      local item,amount
      if input then
        if not storage.metalRecipes[input.item] then return false,"the furnace is already processing another material" end
        if wantedOutput and storage.metalRecipes[input.item]~=wantedOutput then
          return false,"the furnace is processing a different metal"
        end
        item,amount=input.item,math.min(8,input.count)
      else
        local names={}
        for name,outputName in pairs(storage.metalRecipes) do
          if not wantedOutput or outputName==wantedOutput then names[#names+1]=name end
        end
        table.sort(names)
        local carriedItem,carriedAmount,why=storage.carriedSmeltInput(names)
        if why then return false,why end
        item,amount=carriedItem,carriedAmount
        if not item then
          local why,code
          item,amount,why,code=storage.fetchSmeltInput(names,n)
          if why then return false,why,nil,code end
          if not item then return true,nil,0,code end
          local available,why=carriedMetal(item)
          if available==nil then return false,why end
          amount=math.min(amount,available)
          if amount==0 then return false,"need unreserved plain supplied smelting materials" end
        end
      end
      amount=math.min(n,amount)
      local fuel,fuelCount
      if storage.metalHeatSufficient(seen,amount) then
        fuel,fuelCount=existingFuel and existingFuel.item or "coal",0
      elseif existingFuel then
        local units=furnaceFuelUnits(existingFuel.item)
        if units and units*existingFuel.count>=amount then fuel,fuelCount=existingFuel.item,0 end
      end
      if not fuel then
        for _,name in ipairs({"coal","charcoal"}) do
          local wanted=math.ceil(amount/8)
          local available,why=carriedMetal(name)
          if available==nil then return false,why end
          storage.fetchSmeltInput({name},math.max(0,wanted-available))
          available,why=carriedMetal(name)
          if available==nil then return false,why end
          if available>=wanted then fuel,fuelCount=name,wanted;break end
        end
      end
      if not fuel then
        fuel=(memory.get("house").wood or "oak").."_planks"
        fuelCount=math.ceil(amount/1.5)
        local ready,why=storage.prepareWoodFuel(fuel,fuelCount)
        if not ready then return false,why end
      end
      batch={furnace=furnace,input=item,output=storage.metalRecipes[item],remaining=input and amount or 0,
        inputRemaining=input and 0 or amount,fuel=fuel,fuelRemaining=fuelCount,collected=0}
      memory.set("metal_batch",batch)
    end
  end
  if batch.furnace.x~=furnace.x or batch.furnace.y~=furnace.y or batch.furnace.z~=furnace.z then
    return false,"the pending metal batch belongs to another furnace"
  end
  if requestId and not batch.startup and batch.output==wantedOutput and not batch.requestId then
    batch.requestId=requestId
    memory.set("metal_batch",batch)
  end
  if (batch.inputRemaining or 0)>0 then
    local checked,why=storage.checkMetalFuel(furnace)
    if not checked then return false,why end
    local available,why=carriedMetal(batch.input)
    if available==nil then return false,why end
    if available==0 then
      storage.fetch("metals","^"..batch.input.."$",math.min(8,batch.inputRemaining))
    end
    local moved,error=metalDeposit("load",furnace,batch.input,math.min(8,batch.inputRemaining),0)
    batch=memory.get("metal_batch")
    if error or moved==0 or batch.inputRemaining>0 then return false,error or "need unreserved plain metal to finish loading the pending batch" end
  end
  local function storeCollected()
    if not batch.collected then
      batch.collected=batch.remaining==0 and countItem("^"..batch.output.."$") or 0
      memory.set("metal_batch",batch)
    end
    local function storeAt(chest)
      if batch.collected>0 then
        local _,error=metalDeposit("store",chest,batch.output,batch.collected)
        batch=memory.get("metal_batch")
        if error and memory.get("__transfer") then return false end
      end
      return true
    end
    for _,chest in ipairs(storage.chests("metals")) do
      if not storeAt(chest) then return false end
    end
    if batch.collected>0 and storage.expand("metals") then
      for _,chest in ipairs(storage.chests("metals")) do
        if not storeAt(chest) then return false end
      end
    end
    return batch.collected==0
  end
  if not storeCollected() then return false,"cannot store smelted metal ingots" end
  if (batch.fuelRemaining or 0)>0 then
    local fueled,why=storage.fuelMetalBatch(furnace)
    batch=memory.get("metal_batch")
    if not fueled then return false,why end
  end
  local deadline=tick+300*batch.remaining+200
  while tick<deadline do
    local seen
    seen,reason=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not seen then return false,reason end
    for _,stack in ipairs(seen.items or {}) do
      if stack.slot==0 and not batch.startup and stack.item~=batch.input then return false,"the furnace input changed during metal smelting" end
      if stack.slot==2 then
        if stack.item~=batch.output then return false,"the furnace output changed during metal smelting" end
        local moved,error=metalTransfer("collect",furnace,batch.output,"withdraw",math.min(stack.count,batch.remaining),2)
        batch=memory.get("metal_batch")
        if error then return false,error end
        if moved==0 and batch.collected>0 and not storeCollected() then
          return false,"cannot store smelted metal ingots"
        end
      end
    end
    if batch.remaining<=0 then
      if not storeCollected() then return false,"cannot store smelted metal ingots" end
      memory.set("metal_batch",nil)
      return true,nil,1
    end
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

settlement = settlement or {}

local function decodeRoadNodes(route, fallback)
  local nodes = {}
  for row in (route or ""):gmatch("[^;]+") do
    local x, y, z, block = row:match("^(-?%d+),(-?%d+),(-?%d+),?([%w_]*)$")
    assert(x and y and z, "invalid road tile")
    nodes[#nodes + 1] = {x = tonumber(x), y = tonumber(y), z = tonumber(z),
      block = block ~= "" and block or assert(fallback)}
  end
  return nodes
end

local function roadNodes(road)
  local nodes=decodeRoadNodes(road.route,road.block)
  for _,node in ipairs(decodeRoadNodes(road.shoulder,road.block)) do nodes[#nodes+1]=node end
  for _,node in ipairs(decodeRoadNodes(road.retained,road.block)) do nodes[#nodes+1]=node end
  for _,node in ipairs(nodes) do node.double=road.steps and road.steps[node.x..","..node.y..","..node.z] or nil end
  return nodes
end

function settlement.recordedRoadNodes(road) return roadNodes(road) end

local function roadForDestination(value,destination)
  for _,road in pairs(value.roads) do if road.destination==destination then return road end end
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
    if home and type(home.x0)=="number" and type(home.x1)=="number" and type(home.z0)=="number" and
        type(home.z1)=="number" and type(home.floorY)=="number" then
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
    for _,node in ipairs(roadNodes(road)) do
      local x,z=node.x,node.z
      if x >= plan.x0 - margin and x <= plan.x1 + margin and z >= plan.z0 - margin and z <= plan.z1 + margin then return true end
    end
  end
  local cane=memory.get("sugar_cane_patch")
  for _,cell in ipairs(cane and cane.cells or {}) do
    if cell.x>=plan.x0-1 and cell.x<=plan.x1+1 and cell.z>=plan.z0-1 and cell.z<=plan.z1+1 then return true end
  end
  for _,farm in ipairs(farmPlots()) do if overlaps(plan,farm,2) then return true end end
  return false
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
    collectDrops(6,200,{cobblestone=true})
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
  for _,sign in pairs(memory.get("storage_signs") or {}) do
    if sign.x and sign.y and sign.z then expected[sign.x..","..sign.y..","..sign.z]="_wall_sign$" end
  end
  for x = plan.x0 - 1, plan.x1 + 1 do
    for z = plan.z0 - 1, plan.z1 + 1 do
      local outside = x < plan.x0 or x > plan.x1 or z < plan.z0 or z > plan.z1
      local floor = site:get(x, plan.floorY, z)
      local bordering=outside and borderingRoads[x .. "," .. plan.floorY .. "," .. z] == floor
      if outside and floor=="dirt_path" then bordering=true end
      if outside and floor and floor:match("_slab$") then
        local seen=inspectBlock(x,plan.floorY,z)
        bordering=seen and seen.slabType=="bottom" and seen.waterlogged==false
      end
      if not naturalFloor(floor) and not bordering then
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
  if settlement.protected(plan) then return nil, "building footprint overlaps a protected home or farm" end
  local site, reason = settlement.survey(plan)
  if not site then return nil, reason end
  local entry = buildingEntry(id, purpose, plan, "planned")
  saveBuilding(entry)
  jobs.checkpoint({phase = "planning building", building = id})
  return entry
end

function settlement.findSite(id, purpose, anchor, material)
  local existing = settlement.get().buildings[id]
  if existing then return existing end
  local home = memory.get("house")
  if not home then return nil, "need a remembered home before choosing a building site" end
  local cx, cz = anchor and math.floor(anchor.x) or math.floor((home.x0 + home.x1) / 2), anchor and math.floor(anchor.z) or math.floor((home.z0 + home.z1) / 2)
  local floorY=anchor and math.ceil(anchor.y)-1 or home.floorY
  local lastReason
  local sites={}
  if anchor and anchor.strict==false then
    sites=settlement.levelSites(cx,cz,floorY,replaceableSite,naturalFloor)
    lastReason="no reachable, unprotected level ground was observed nearby"
  else
    for _, radius in ipairs(anchor and {0} or {10,14,18}) do
      for _, offset in ipairs(anchor and {{-1, 0}} or {{-1, 0}, {0, -1}, {1, 0}, {0, 1}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}}) do
        sites[#sites+1]={x=cx+radius*offset[1],z=cz+radius*offset[2],dx=offset[1],dz=offset[2]}
      end
    end
  end
  for _,s in ipairs(sites) do
    local x, z = s.x, s.z
    if distanceTo(x, z) <= 20 then
      local dx,dz=s.dx or x-cx,s.dz or z-cz
      if math.abs(dz)>math.abs(dx) then dx=0 end
      local door = dx < 0 and "east" or dx > 0 and "west" or dz < 0 and "south" or dz > 0 and "north" or "east"
      for _, dy in ipairs(s.y and {s.y-floorY} or {0, -1, 1}) do
        local plan = housePlan(x - 2, z - 2, x + 2, z + 2, floorY + dy, home.wood or "oak", door)
        plan.material=material
        local entry,reason = settlement.reserve(id, purpose, plan)
        if entry then return entry end
        lastReason=reason
        jobs.checkpoint({phase = "surveying building sites", building = id, x = x, z = z})
        -- Protected candidates fail without a world query; spread them over ticks.
        coroutine.yield()
      end
    end
  end
  return nil, "no clear, level building site found: "..tostring(lastReason or "the nearby sites are outside observation range")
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
  ok, reason = settlement.buildingMaterials(site, entry.plan)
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
    if entry.entrance then
    entries[#entries + 1] = id .. ": " .. (entry.purpose or id) .. ", " .. (entry.state or "unknown") ..
      ", entrance " .. entry.entrance.x .. "," .. entry.entrance.y .. "," .. entry.entrance.z
    end
  end
  for id, road in pairs(settlement.get().roads) do
    entries[#entries + 1] = "road to " .. (road.destination or id) .. ": " .. (road.surface or "boardwalk") ..
      ", " .. (road.state or "unknown") .. ", " .. (road.progress or 0) .. " tiles verified" ..
      (road.width==2 and ", both lanes walked" or ", needs widening to two lanes")
  end
  for _,plot in ipairs(memory.get("farm_plots") or {}) do
    if plot.requested then entries[#entries+1]=plot.id..": requested wheat farm, "..plot.state end
  end
  table.sort(entries)
  return table.concat(entries, "; ")
end

local function furnishMaterials(cell, plan, wanted)
  wanted=wanted or 1
  if countItem("^" .. cell.item .. "$") >= wanted then return true end
  if cell.item == "furnace" then
    storage.fetch("stone", "^furnace$", 1)
    if countItem("^furnace$") > 0 then return true end
    storage.fetch("stone", "^cobblestone$", math.max(0, 8 - countItem("^cobblestone$")))
    if not craftItem("furnace", 1) then return false, "need eight cobblestone for the workshop furnace" end
  elseif cell.item == "torch" then
    storage.fetch("stone", "^torch$", 1)
    return makeTorches(1)
  else
    local needed = (cell.item == "chest" and 8 or 4)*(wanted-countItem("^"..cell.item.."$"))
    storage.fetch("wood", "^" .. plan.planks .. "$", math.max(0, needed - countItem("^" .. plan.planks .. "$")))
    if countItem("^" .. plan.planks .. "$") < needed then
      storage.fetch("wood", "^" .. plan.log .. "$", math.ceil((needed - countItem("^" .. plan.planks .. "$")) / 4))
      if not craftItem(plan.planks, needed) then return false, "need shared wood for building furniture "..cell.item..
        "; carried planks="..countItem("^"..plan.planks.."$")..", doors="..countItem("^"..plan.door.."$")..", chests="..countItem("^chest$") end
    end
    if not craftItem(cell.item, wanted) then return false, "cannot craft " .. cell.item end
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
    elseif entry.id=="bulk_store" then
      entry.furniture={
        {x=plan.x0+1,y=y,z=plan.z0+1,item="chest",category="stone"},
        {x=plan.x1-1,y=y,z=plan.z0+1,item="chest",category="stone"},
        {x=plan.x0+1,y=y,z=plan.z1-1,item="chest",category="stone"},
        {x=plan.x1-1,y=y,z=plan.z1-1,item="chest",category="wood"},
        {x=math.floor((plan.x0+plan.x1)/2),y=y,z=math.floor((plan.z0+plan.z1)/2),item="torch"},
      }
    elseif entry.requestedKind=="house" then
      entry.furniture={
        {x=plan.x0+1,y=y,z=plan.z0+1,item="crafting_table"},
        {x=plan.x1-1,y=y,z=plan.z0+1,item="chest",category="wood"},
        {x=plan.x0+1,y=y,z=plan.z1-1,item="torch"},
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
  local remaining={}
  for _,cell in ipairs(entry.furniture) do
    local seen=inspectBlock(cell.x,cell.y,cell.z)
    if not seen then return false,"cannot inspect building furniture supplies" end
    if seen.block~=cell.item then remaining[cell.item]=(remaining[cell.item] or 0)+1 end
  end
  local ok,why=storage.fixtures(remaining,entry.id)
  if not ok then return false,why end
  local planks=math.max(0,(remaining.chest or 0)-countItem("^chest$"))*8+
    math.max(0,(remaining.crafting_table or 0)-countItem("^crafting_table$"))*4
  local signItem=((memory.get("house") or {}).wood or "oak").."_sign"
  local signNeed=0
  local signs=memory.get("storage_signs") or {}
  for _,cell in ipairs(entry.furniture) do
    if cell.category then
      local p=signs[cell.x..","..cell.y..","..cell.z]
      local seen=p and inspectBlock(p.x,p.y,p.z)
      if not seen or not (signMatches(seen,labelLines(cell.category)) or manualLabel(seen,cell.category)) then signNeed=signNeed+1 end
    end
  end
  if signNeed>countItem("^"..signItem.."$") then storage.fetch("wood","^"..signItem.."$",signNeed-countItem("^"..signItem.."$")) end
  local signBatches=math.ceil(math.max(0,signNeed-countItem("^"..signItem.."$"))/3)
  planks=planks+signBatches*6+2*math.ceil(math.max(0,signBatches-countItem("^stick$"))/4)
  if planks>countItem("^"..plan.planks.."$") then
    storage.fetch("wood","^"..plan.planks.."$",planks-countItem("^"..plan.planks.."$"))
    if countItem("^"..plan.planks.."$")<planks then
      storage.fetch("wood","^"..plan.log.."$",math.ceil((planks-countItem("^"..plan.planks.."$"))/4))
      if not craftUpTo(plan.planks,planks) then return false,"need wood for the remaining building furniture" end
    end
  end
  if signBatches>0 and not ensureSticks(signBatches) then return false,"need sticks for the building's chest labels" end
  if (remaining.crafting_table or 0)>0 then
    if not craftItem("crafting_table",1) then return false,"cannot prepare the workshop table" end
    local reached,reason=enterBuilding(entry)
    if not reached then return false,reason end
    for _,cell in ipairs(entry.furniture) do
      if cell.item=="crafting_table" then
        local site=Site.new()
        if not scanSite(site,plan) or not placeFurniture(site,cell.x,cell.y,cell.z,"^crafting_table$") then return false,"cannot place the workshop table before crafting its furniture" end
        memory.set("crafting_table",{x=cell.x,y=cell.y,z=cell.z})
        remaining.crafting_table=0
      end
    end
  end
  for _,item in ipairs({"crafting_table","furnace","torch","chest"}) do
    if (remaining[item] or 0)>countItem("^"..item.."$") then
      local ok,reason=furnishMaterials({item=item},plan,remaining[item])
      if not ok then return false,reason end
    end
  end
  if signNeed>countItem("^"..signItem.."$") and not craftItem(signItem,signNeed) then return false,"cannot prepare the building's chest labels" end
  log("furnishing batch ready: "..(remaining.chest or 0).." chests, "..signNeed.." labels")
  -- Fetching supplies may leave a remote building outside observation range.
  local reached, reason = enterBuilding(entry)
  if not reached then return false, reason end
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
      if not scanSite(site, plan) or not storage.placeFixture(site,cell) then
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
    elseif cell.item == "crafting_table" and not entry.requestedKind then memory.set("crafting_table", {x = cell.x, y = cell.y, z = cell.z}) end
    jobs.checkpoint({phase = "furnishing building", building = entry.id, item = cell.item})
  end
  for _, cell in ipairs(entry.furniture) do
    if cell.category then
      local ok, reason = labelStorage(memory.get("house"), cell)
      if not ok then return false, reason end
    end
  end
  return true
end

function settlement.work(id, anchor, kind, material)
  local purpose = kind=="house" and "requested house" or id == "workshop" and "communal workshop" or id=="bulk_store" and "bulk building-material store" or "shared storage shed"
  if anchor and not settlement.get().buildings[id] and distanceTo(anchor.x,anchor.z)>4 then
    status("walking to the requested storage site")
    if not goTo(anchor.x,anchor.z,3,1200) then return false,"cannot reach the requested building area" end
  end
  local entry, reason = settlement.findSite(id, purpose, anchor, material)
  if not entry then return false, reason end
  if material and (entry.plan.material or entry.plan.planks)~=material then return false,"the existing building plan uses a different material; its placed work was preserved" end
  if anchor then entry.requestedStorage=true; entry.requestedKind=kind or "storage"; saveBuilding(entry) end
  local reached,why=enterBuilding(entry)
  if not reached then return false,why end
  local ok
  ok, reason = settlement.buildShell(entry)
  if ok then ok, reason = settlement.furnish(entry) end
  if ok then
    if entry.state ~= "complete" then log("building complete: " .. entry.id) end
    entry.state, entry.blocker = "complete", nil
    if id=="bulk_store" then surveyBlocked("stone",nil) end
  else entry.blocker = reason end
  saveBuilding(entry)
  return ok, reason
end

-- A requested plot uses the captured site and the existing planting skill.
-- Its reservation remains separate from the original and expanded fields.
function settlement.requestedFarm(id,anchor)
  local plots=memory.get("farm_plots") or {}
  local plan
  for _,plot in ipairs(plots) do if plot.id==id then plan=plot end end
  if not plan then
    local x,z=math.floor(anchor.x),math.floor(anchor.z)
    plan={id=id,x0=x-1,x1=x+1,z0=z-1,z1=z+1,floorY=math.ceil(anchor.y)-1,state="reserved",requested=true}
    if settlement.protected(plan) then return false,"the requested farm site overlaps an existing building, field or road" end
    if not goTo(anchor.x,anchor.z,2,1200) then return false,"cannot reach the requested farm site" end
    local site=Site.new()
    if not site:scan(plan.x0,plan.floorY,plan.z0,plan.x1,plan.floorY+2,plan.z1) then return false,"cannot inspect the requested farm site" end
    for cx=plan.x0,plan.x1 do for cz=plan.z0,plan.z1 do
      local soil=site:get(cx,plan.floorY,cz)
      if (soil~="grass_block" and soil~="dirt" and soil~="farmland") or not replaceableSite(site:get(cx,plan.floorY+1,cz)) or
          not replaceableSite(site:get(cx,plan.floorY+2,cz)) then return false,"the requested farm needs clear, level soil; preserving the occupied cell" end
    end end
    plots[#plots+1]=plan
    memory.set("farm_plots",plots)
    jobs.checkpoint({phase="reserved requested farm",farm=id})
  end
  if plan.state=="complete" then return true end
  local ready,reason=ensureTool("hoe")
  if not ready then return false,reason end
  local missing=0
  for x=plan.x0,plan.x1 do for z=plan.z0,plan.z1 do
    if x~=math.floor((plan.x0+plan.x1)/2) or z~=math.floor((plan.z0+plan.z1)/2) then
      local crop=inspectBlock(x,plan.floorY+1,z)
      if not crop then return false,"cannot inspect the requested field" end
      if crop.block~="wheat" then missing=missing+1 end
    end
  end end
  storage.fetch("food","^wheat_seeds$",math.max(0,missing-countItem("^wheat_seeds$")))
  if countItem("^wheat_seeds$")<missing then return false,"need "..missing.." wheat seeds to plant the requested farm" end
  if not makeTorches(1) then return false,"need a torch to light the requested farm" end
  if not goTo((plan.x0+plan.x1)/2+0.5,(plan.z0+plan.z1)/2+0.5,2,1200) then return false,"cannot return to the requested field" end
  for x=plan.x0,plan.x1 do for z=plan.z0,plan.z1 do
    local crop=inspectBlock(x,plan.floorY+1,z)
    if not crop then return false,"cannot inspect the requested field" end
    if crop.block=="grass" or crop.block=="fern" or crop.block=="tall_grass" or crop.block=="large_fern" or crop.block=="snow" then
      if not goTo(x+0.5,z+0.5,2,600) or not mineAt(x,plan.floorY+1,z,100,crop.block) then return false,"cannot clear vegetation at the requested field" end
    elseif crop.block~="air" and crop.block~="wheat" and crop.block~="torch" then return false,"the requested field changed; preserving its contents" end
  end end
  if not beginFarm(plan) then return false,"cannot finish planting the requested field" end
  for x=plan.x0,plan.x1 do for z=plan.z0,plan.z1 do
    local seen=inspectBlock(x,plan.floorY+1,z)
    local center=x==math.floor((plan.x0+plan.x1)/2) and z==math.floor((plan.z0+plan.z1)/2)
    if not seen or seen.block~=(center and "torch" or "wheat") then return false,"the requested field is not fully planted and lit" end
  end end
  plan.state="complete"
  for i,plot in ipairs(plots) do if plot.id==id then plots[i]=plan end end
  memory.set("farm_plots",plots)
  return true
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
  for _,plot in ipairs(memory.get("farm_plots") or {}) do
    if plot.requested and plot.state=="complete" then endpoints[plot.id]={x=math.floor((plot.x0+plot.x1)/2),y=plot.floorY+1,z=plot.z0-1} end
  end
  if farm then
    local road=roadForDestination(settlement.get(),"farm")
    endpoints.farm=road and road.widthPlan==2 and road.target or
      {x=farm.x0-1,y=farm.floorY+1,z=math.floor((farm.z0+farm.z1)/2)}
  end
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
    local road = roadForDestination(settlement.get(),destination)
    if road and road.state == "building" and (road.progress or 0) > 0 then return destination end
  end
  for _, destination in ipairs(ids) do
    local endpoint = endpoints[destination]
    local road = roadForDestination(settlement.get(),destination)
    if not road or road.state ~= "complete" or road.width~=2 then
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
  local cane=memory.get("sugar_cane_patch")
  for _,cell in ipairs(cane and cane.cells or {}) do
    if cell.x==x and cell.z==z then return true end
  end
  local farm = protection.farm
  for _,plot in ipairs(memory.get("farm_plots") or {}) do
    if x>=plot.x0 and x<=plot.x1 and z>=plot.z0 and z<=plot.z1 then return true end
  end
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

local function roadClearance(block)
  return replaceableSite(block) or block=="wall_torch" or block and block:match("_wall_sign$")~=nil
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

local function encodeRoadNodes(nodes)
  local rows={}
  for _,n in ipairs(nodes) do rows[#rows+1]=n.x..","..n.y..","..n.z..","..n.block end
  return table.concat(rows,";")
end

function settlement.planWideRoad(road)
  if road.widthPlan==2 or road.width==2 then return true end
  local original=decodeRoadNodes(road.route,road.block)
  if #original==0 then return false,"cannot widen an empty road" end
  local floor=road.source.y-1
  local lowFloor=math.min(road.source.y,road.target.y)-2
  local highFloor=math.max(road.source.y,road.target.y)
  local targets={road.target}
  if road.destination=="farm" then
    local farm=memory.get("farm")
    if farm then
      targets[#targets+1]={x=math.floor((farm.x0+farm.x1)/2),y=farm.floorY+1,z=farm.z1+1}
      targets[#targets+1]={x=math.floor((farm.x0+farm.x1)/2),y=farm.floorY+1,z=farm.z0-1}
      targets[#targets+1]={x=farm.x1+1,y=farm.floorY+1,z=math.floor((farm.z0+farm.z1)/2)}
    end
  end
  local x0,x1,z0,z1=road.source.x,road.source.x,road.source.z,road.source.z
  for _,n in ipairs(original) do
    x0,x1,z0,z1=math.min(x0,n.x),math.max(x1,n.x),math.min(z0,n.z),math.max(z1,n.z)
  end
  for _,n in ipairs(targets) do
    x0,x1,z0,z1=math.min(x0,n.x),math.max(x1,n.x),math.min(z0,n.z),math.max(z1,n.z)
  end
  x0,x1,z0,z1=x0-3,x1+3,z0-3,z1+3
  if x1-x0>31 or z1-z0>31 then return false,"wider road exceeds the local survey range" end
  if not goTo(road.source.x+0.5,road.source.z+0.5,0.2,600) then return false,"cannot reach the road starting point" end
  local site=Site.new()
  if not site:scan(x0,lowFloor-3,z0,x1,highFloor+2,z1) then return false,"cannot survey the wider road" end
  local surveyRadius=math.max(distanceTo(x0,z0),distanceTo(x1,z0),distanceTo(x0,z1),distanceTo(x1,z1))
  if surveyRadius>23 then
    local middle=original[math.ceil(#original/2)]
    if not goTo(middle.x+0.5,middle.z+0.5,0.2,600) then return false,"cannot reach the road survey midpoint" end
  end
  local value=settlement.get()
  local protection={buildings=value.buildings,farm=memory.get("farm")}
  local existing,sharedBottom,sharedDouble={},{},{}
  for _,r in pairs(value.roads) do
    for _,n in ipairs(roadNodes(r)) do
      if site:get(n.x,n.y,n.z)==n.block then
        local key=n.x..","..n.y..","..n.z
        existing[key]=n.block
        if r.id~=road.id then
          if n.double then sharedDouble[key]=true else sharedBottom[key]=true end
        end
      end
    end
  end
  for _,p in ipairs(value.streetlights or {}) do
    if p.state=="complete" and site:get(p.x,p.y,p.z)==p.fence and site:get(p.x,p.y+1,p.z)=="torch" then
      site:set(p.x,p.y,p.z,nil)
      site:set(p.x,p.y+1,p.z,nil)
    end
  end
  if road.raised then
    for _,n in ipairs(original) do
      if n.block:match("_slab$") and site:get(n.x,n.y+1,n.z)==n.block:gsub("_slab$","_planks") then
        site:set(n.x,n.y+1,n.z,nil)
      end
    end
  end
  for x=x0,x1 do
    for z=z0,z1 do
      local key=x..","..floor..","..z
      if site:get(x,floor,z)==road.block and road.block:match("_slab$") and
          not roadProtected(x,z,protection) then
        local seen=inspectBlock(x,floor,z)
        if seen and seen.block==road.block and seen.slabType=="bottom" and seen.waterlogged==false then
          existing[key]=road.block
        else
          existing[key]=nil
        end
      end
    end
    coroutine.yield()
    jobs.checkpoint({phase="checking existing road surfaces",road=road.id})
  end
  local function cell(x,z)
    if x<x0 or x>x1 or z<z0 or z>z1 or roadProtected(x,z,protection) then return nil end
    -- Find the actual supported surface at either endpoint's elevation. A new
    -- upper terrace is valid ground even before it contains a recorded road.
    for y=highFloor,lowFloor,-1 do
      local key=x..","..y..","..z
      local ground=site:get(x,y,z)
      local head=site:get(x,y+2,z)
      local block=existing[key] or road.block
      if not existing[key] and road.surface=="dirt_path" then block=pathSoil(ground) and "dirt_path" or ground end
      if (not road.raised or y<=floor or existing[key]) and block and (naturalFloor(ground) or ground=="dirt_path" or existing[key]) and
          roadClearance(site:get(x,y+1,z)) and roadClearance(head) and
          recessibleGround(site,x,y,z) then return {x=x,y=y,z=z,block=block,double=sharedDouble[key] or road.steps and road.steps[key]} end
    end
    return nil
  end
  local lastBlocked
  local function square(x,z,dx,dz)
    local nodes={}
    for _,d in ipairs({{0,0},{dx,0},{0,dz},{dx,dz}}) do
      local n=cell(x+d[1],z+d[2])
      if not n then lastBlocked=(x+d[1])..","..(z+d[2]); return nil end
      nodes[#nodes+1]=n
    end
    for _,lower in ipairs(nodes) do
      if lower.block:match("_slab$") and not lower.double and sharedBottom[lower.x..","..lower.y..","..lower.z] then
        for _,upper in ipairs(nodes) do
          if upper.y==lower.y+1 and math.abs(upper.x-lower.x)+math.abs(upper.z-lower.z)==1 then return nil end
        end
      end
    end
    return nodes
  end
  local best
  local originalBlockers={}
  local function consider(route,target,dx,dz)
    local centers,tiles,seen={},{},{}
    for _,n in ipairs(route) do
      local cells=square(n.x,n.z,dx,dz)
      if not cells then
        if route==original then originalBlockers[#originalBlockers+1]=dx..","..dz.." at "..tostring(lastBlocked) end
        return
      end
      centers[#centers+1]=cells[1]
      for _,p in ipairs(cells) do
        local key=p.x..","..p.y..","..p.z
        if not seen[key] then seen[key]=true; tiles[#tiles+1]=p end
      end
    end
    local cost=#centers
    for _,n in ipairs(tiles) do
      if site:get(n.x,n.y,n.z)~=n.block then cost=cost+2 end
    end
    if not best or cost<best.cost then best={route=centers,target=target,tiles=tiles,dx=dx,dz=dz,cost=cost} end
  end
  for _,d in ipairs({{-1,1},{-1,-1},{1,1},{1,-1}}) do consider(original,road.target,d[1],d[2]); coroutine.yield() end
  if not best then
    for _,target in ipairs(targets) do
      for _,d in ipairs({{-1,1},{-1,-1},{1,1},{1,-1}}) do
        local terrain={}
        for x=x0,x1 do
          for z=z0,z1 do
            local surface=cell(x,z)
            if surface and (square(x,z,d[1],d[2]) or x==target.x and z==target.z or x==road.source.x and z==road.source.z) then
              terrain[#terrain+1]={x=x,y=surface.y,z=z,block=surface.block,
                preferred=existing[x..","..surface.y..","..z]~=nil}
            else
              for y=lowFloor+1,highFloor+2 do terrain[#terrain+1]={x=x,y=y,z=z,block="bedrock"} end
            end
          end
          coroutine.yield()
        end
        local planned=planRoute({{x0,lowFloor,z0},{x1,highFloor+2,z1}},terrain,
          {road.source.x,road.source.y,road.source.z},target.x+0.5,target.z+0.5,0.2,0)
        if planned and #planned.steps<=128 then
          local route={}
          for _,n in ipairs(planned.steps) do if n.x~=target.x or n.z~=target.z then route[#route+1]=n end end
          consider(route,target,d[1],d[2])
        end
        coroutine.yield()
      end
    end
  end
  if not best then
    log("road widening blocked: "..road.id.."; "..table.concat(originalBlockers,"; "))
    return false,"no supported two-wide corridor preserves buildings and farmland"
  end
  local centerKeys={}
  for _,n in ipairs(best.route) do centerKeys[n.x..","..n.y..","..n.z]=true end
  local shoulder,retained={},decodeRoadNodes(road.retained,road.block)
  for _,n in ipairs(best.tiles) do if not centerKeys[n.x..","..n.y..","..n.z] then shoulder[#shoulder+1]=n end end
  for _,n in ipairs(original) do
    local key=n.x..","..n.y..","..n.z
    if existing[key] and not centerKeys[key] then retained[#retained+1]=n end
  end
  road.route,road.shoulder,road.retained=encodeRoadNodes(best.route),encodeRoadNodes(shoulder),encodeRoadNodes(retained)
  road.target,road.offset,road.widthPlan=best.target,{x=best.dx,z=best.dz},2
  road.state,road.progress="widening",0
  saveRoad(road)
  jobs.checkpoint({phase="planning wider road",road=road.id})
  return true
end

local function roadOccupied(value)
  local occupied={}
  for _,r in pairs(value.roads) do
    for _,n in ipairs(roadNodes(r)) do occupied[n.x..","..n.z]=true end
    for _,endpoint in ipairs({r.source or false,r.target or false}) do
      if endpoint then occupied[endpoint.x..","..endpoint.z]=true end
    end
  end
  for _,endpoint in pairs(settlement.endpoints()) do occupied[endpoint.x..","..endpoint.z]=true end
  return occupied
end

local function relocateRoadLights(road)
  local value=settlement.get()
  local occupied=roadOccupied(value)
  for index,p in ipairs(value.streetlights or {}) do
    if occupied[p.x..","..p.z] or p.relocation then
      if not p.relocation then
        if p.state~="complete" then return false,"cannot move an unconfirmed roadside post" end
        local old=inspectBlock(p.x,p.y,p.z)
        local torch=inspectBlock(p.x,p.y+1,p.z)
        if not old or old.block~=p.fence or not torch or torch.block~="torch" then return false,"owned roadside post has changed" end
        local site=Site.new()
        if not site:scan(p.x-3,p.y-3,p.z-3,p.x+3,p.y+2,p.z+3) then return false,"cannot survey a replacement torch post" end
        local chosen
        for radius=1,3 do
          for _,d in ipairs({{-radius,0},{radius,0},{0,-radius},{0,radius}}) do
            local x,z=p.x+d[1],p.z+d[2]
            local free=not occupied[x..","..z] and not roadProtected(x,z)
            for _,other in ipairs(value.streetlights) do
              if other~=p and (other.x==x and other.z==z or other.relocation and other.relocation.x==x and other.relocation.z==z) then free=false end
            end
            if free and naturalFloor(site:get(x,p.y-1,z)) and
                replaceableSite(site:get(x,p.y,z)) and replaceableSite(site:get(x,p.y+1,z)) and
                replaceableSite(site:get(x,p.y+2,z)) and recessibleGround(site,x,p.y-1,z) then
              chosen={x=x,y=p.y,z=z}; break
            end
          end
          if chosen then break end
        end
        if not chosen then return false,"no clear supported place beside the wider road for its torch post" end
        p.relocation=chosen
        memory.set("settlement",value)
        jobs.checkpoint({phase="planning torch post relocation",road=road.id,post=index})
      end
      local next=p.relocation
      local site=Site.new()
      if not site:scan(next.x-2,next.y-1,next.z-2,next.x+2,next.y+2,next.z+2) then return false,"replacement torch site is unavailable" end
      if site:get(next.x,next.y,next.z)~=p.fence then
        storage.fetch("wood","^"..p.fence.."$",math.max(0,1-countItem("^"..p.fence.."$")))
        if countItem("^"..p.fence.."$")==0 then
          local planks=p.fence:gsub("_fence$","_planks")
          storage.fetch("wood","^"..planks.."$",math.max(0,4-countItem("^"..planks.."$")))
          if countItem("^"..planks.."$")<4 then
            storage.fetch("wood","^"..planks:gsub("_planks$","_log").."$",1)
            if not craftUpTo(planks,4) then return false,"need wood to move the roadside post" end
          end
          if not ensureSticks(2) or not craftUpTo(p.fence,1) then return false,"cannot craft a replacement roadside post" end
        end
        local allowed=function(x,z) return not roadProtected(x,z) and not occupied[x..","..z] end
        if not replaceableSite(site:get(next.x,next.y,next.z)) or
            not placeFurniture(site,next.x,next.y,next.z,"^"..p.fence.."$",next.y,allowed) then return false,"cannot place the replacement torch post" end
      end
      next.fencePlaced=true
      memory.set("settlement",value)
      jobs.checkpoint({phase="placing replacement torch post",road=road.id,post=index})
      if site:get(next.x,next.y+1,next.z)~="torch" then
        storage.fetch("stone","^torch$",math.max(0,1-countItem("^torch$")))
        local ok,reason=makeTorches(1)
        if not ok then return false,reason end
        local allowed=function(x,z) return not roadProtected(x,z) and not occupied[x..","..z] end
        if not replaceableSite(site:get(next.x,next.y+1,next.z)) or
            not placeFurniture(site,next.x,next.y+1,next.z,"^torch$",next.y,allowed,{crouch=false}) then return false,"cannot light the replacement torch post" end
      end
      local torch=inspectBlock(next.x,next.y+1,next.z)
      local fence=inspectBlock(next.x,next.y,next.z)
      if not torch or torch.block~="torch" or not fence or fence.block~=p.fence then return false,"replacement road lighting was not confirmed" end
      next.lit=true
      memory.set("settlement",value)
      jobs.checkpoint({phase="recovering old torch post",road=road.id,post=index})
      local oldFence=inspectBlock(p.x,p.y,p.z)
      local oldTorch=inspectBlock(p.x,p.y+1,p.z)
      if not oldFence or not oldTorch then return false,"old torch post is unavailable" end
      if not next.recovery then
        if oldFence.block~=p.fence and oldFence.block~="air" or oldTorch.block~="torch" and oldTorch.block~="air" then
          return false,"the old torch post changed during recovery"
        end
        -- A legacy checkpoint may already have removed a component without
        -- retaining its inventory observation. Keep that uncertainty explicit;
        -- never claim those materials were recovered or invent their quantity.
        next.recovery={torch=countItem("^torch$")+(oldTorch.block=="torch" and 1 or 0),
          fence=countItem("^"..p.fence.."$")+(oldFence.block==p.fence and 1 or 0),
          unknownTorch=oldTorch.block=="air" and 1 or 0,unknownFence=oldFence.block=="air" and 1 or 0}
        memory.set("settlement",value)
      end
      if next.recovery.remainingTorch~=nil then
        -- A completed failed attempt records only the unconfirmed components.
        -- Other legitimate jobs may use/deposit the old carried stock before
        -- retry. Rebase that stock once, retaining confirmed recovery progress.
        next.recovery.torch=countItem("^torch$")+next.recovery.remainingTorch
        next.recovery.fence=countItem("^"..p.fence.."$")+next.recovery.remainingFence
        next.recovery.remainingTorch,next.recovery.remainingFence=nil,nil
        memory.set("settlement",value)
      end
      if oldFence.block==p.fence then
        local ok,reason=ensureTool("axe")
        if not ok then return false,reason end
      end
      if not goTo(p.x+0.5,p.z+0.5,2.2,400) then return false,"cannot reach the old torch post for recovery" end
      for _,cell in ipairs({{y=p.y+1,block="torch"},{y=p.y,block=p.fence}}) do
        local seen=inspectBlock(p.x,cell.y,p.z)
        if not seen then return false,"old torch post is unavailable" end
        if seen.block~="air" then
          if seen.block~=cell.block then return false,"old torch post was changed during relocation" end
          if cell.block==p.fence then
            tools.observe()
            local work=bestTool("axe")
            if not work then return false,"need an axe to recover the old torch post" end
            local slot=work.slot
            if slot>=9 then swapSlots(slot,8); waitTicks(2); slot=8 end
            selectSlot(slot); waitTicks(2)
          end
          jobs.intent({kind="recovering owned torch post",x=p.x,y=cell.y,z=p.z})
          local removed=false
          local oldSite=Site.new()
          if not oldSite:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+2,p.z+2) then jobs.intent(nil); return false,"cannot survey old torch recovery" end
          for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
            local x,z=p.x+d[1],p.z+d[2]
            if not roadProtected(x,z) and oldSite:solid(x,p.y-1,z) and
                replaceableSite(oldSite:get(x,p.y,z)) and replaceableSite(oldSite:get(x,p.y+1,z)) and
                goTo(x+0.5,z+0.5,0.2,300) and mineAt(p.x,cell.y,p.z,200,cell.block) then removed=true; break end
          end
          if not removed then jobs.intent(nil); return false,"cannot recover the old torch post" end
          jobs.intent(nil)
        end
      end
      -- The torch pops inside the fence's taller collision box and vanilla
      -- can push it about four blocks from the post, past the working cell.
      local dropZone=6
      collectDrops(dropZone,120,{torch=true,[p.fence]=true},{x=p.x+0.5,z=p.z+0.5})
      local recovery=next.recovery
      local missingTorch=math.max(0,recovery.torch-countItem("^torch$"))
      local missingFence=math.max(0,recovery.fence-countItem("^"..p.fence.."$"))
      if missingTorch>0 or missingFence>0 or (recovery.unknownTorch or 0)>0 or (recovery.unknownFence or 0)>0 then
        if not recovery.failedAt or recovery.failedAt>tick then recovery.failedAt=tick end
        recovery.remainingTorch,recovery.remainingFence=math.min(1,missingTorch),math.min(1,missingFence)
        memory.set("settlement",value)
        if tick-recovery.failedAt<6000 then return false,"old torch-post materials still need recovery" end
        -- Revisit the source before treating absent observations as unavailable.
        -- Another player can pick up a drop, or it can despawn while interrupted.
        -- Return control with a retained issue instead of chasing an old carried
        -- total forever; neither inventory nor the conservation checks change.
        if not goTo(p.x+0.5,p.z+0.5,2.2,400) then return false,"cannot inspect the old torch-post recovery site" end
        waitTicks(2)
        for _,drop in ipairs(drops) do
          if (drop.item=="torch" or drop.item==p.fence) and (drop.x-p.x-0.5)^2+(drop.z-p.z-0.5)^2<=dropZone^2 then
            return false,"old torch-post drops still need recovery"
          end
        end
        local base=inspectBlock(p.x,p.y,p.z)
        local top=inspectBlock(p.x,p.y+1,p.z)
        if not base or not top or base.block~="air" or top.block~="air" then return false,"cannot confirm the old torch post is clear" end
        missingTorch=math.max(0,recovery.torch-countItem("^torch$"))
        missingFence=math.max(0,recovery.fence-countItem("^"..p.fence.."$"))
      end
      if missingTorch>0 or missingFence>0 or (recovery.unknownTorch or 0)>0 or (recovery.unknownFence or 0)>0 then
        local unconfirmedTorch=math.min(1,math.max(recovery.unknownTorch or 0,missingTorch))
        local unconfirmedFence=math.min(1,math.max(recovery.unknownFence or 0,missingFence))
        p.unconfirmedTorch=(p.unconfirmedTorch or 0)+unconfirmedTorch
        p.unconfirmedFence=(p.unconfirmedFence or 0)+unconfirmedFence
        p.recoveryIssue={at=tick,torchShortfall=unconfirmedTorch,fenceShortfall=unconfirmedFence,
          reason="old post materials could not all be confirmed; missing drops were not replaced"}
        log("road lighting: old post materials remain unconfirmed; torch shortfall="..unconfirmedTorch.." fence shortfall="..unconfirmedFence)
      end
      p.x,p.y,p.z=next.x,next.y,next.z
      p.relocation,p.state=nil,"complete"
      memory.set("settlement",value)
      jobs.checkpoint({phase="relocated torch post",road=road.id,post=index})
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

function settlement.planRoad(destination, repair)
  local value = settlement.get()
  local endpoints = settlement.endpoints()
  local source, target = endpoints.home, endpoints[destination]
  if not source or not target then return nil, "road endpoints are not remembered" end
  local remembered=roadForDestination(value,destination)
  if remembered and not repair then return remembered end
  local sourceRoad
  if repair then source,sourceRoad=repair.source or source,repair.sourceRoad
  elseif math.abs(source.x-target.x)>24 or math.abs(source.z-target.z)>24 or math.abs(source.y-target.y)>8 then
    source,sourceRoad=settlement.connectedRoadSource(value,destination,source,target)
    if not source then return nil,sourceRoad end
  end
  local id = roadId(destination, source, target)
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
  local own={}
  if repair then for _,node in ipairs(roadNodes(repair)) do own[node.x..","..node.y..","..node.z]=true end end
  for _, road in pairs(value.roads) do
    for i, node in ipairs(roadNodes(road)) do
      if i <= (road.progress or 0) and site:get(node.x, node.y, node.z) == node.block then
        existing[node.x .. "," .. node.y .. "," .. node.z] = node.block
        if road.id~=id then own[node.x..","..node.y..","..node.z]=nil end
      end
    end
  end
  for key,name in pairs(site.cells) do
    if name:match("_slab$") or name=="dirt_path" then
      local x,y,z=key:match("(-?%d+),(-?%d+),(-?%d+)")
      x,y,z=tonumber(x),tonumber(y),tonumber(z)
      if not roadProtected(x,z) then
        local seen=inspectBlock(x,y,z)
        if seen and (name=="dirt_path" or seen.slabType=="bottom" and seen.waterlogged==false) then existing[key]=name end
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
  local label = value.buildings[destination] and value.buildings[destination].purpose or "the wheat farm"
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
            if not naturalFloor(support) or not roadClearance(body) or not roadClearance(head) or
                not roadClearance(site:get(x, y + 2, z)) then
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
    terrain[#terrain + 1] = {x = tonumber(x), y = tonumber(y), z = tonumber(z), block = block,preferred=existing[key]~=nil and not own[key]}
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
    route = table.concat(encoded, ";"), block = block, progress = 0, state = "planned",networkRouting=2,sourceRoad=sourceRoad}
  if repair then
    road.previousRoute,road.previousShoulder,road.previousRetained=repair.route,repair.shoulder,repair.retained
  end
  saveRoad(road)
  jobs.checkpoint({phase = "planning road", road = id})
  return road
end

local function recessRoadTile(site,node,raised)
  local above=site:get(node.x,node.y+1,node.z) or "air"
  local old=node.block:gsub("_slab$","_planks")
  if site:get(node.x,node.y,node.z)==node.block and roadClearance(above) and above~="snow" then return true end
  if not roadClearance(above) and not (raised and above==old) then
    return false,"road has an unexpected "..above.." above "..node.x..","..node.y..","..node.z
  end
  if raised and above==old then
    local ok,reason=ensureTool("axe")
    if not ok then return false,reason end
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
      for h=0,2 do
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
    local fresh,reason=inspectBlock(node.x,node.y+1,node.z)
    if not fresh then return false,reason end
    if fresh.block~=old and not replaceableSite(fresh.block) then return false,"the raised road changed; preserving the new block" end
    above=fresh.block
  end
  if raised and above==old then
    local slot=toHotbar("_axe$")
    if not slot then return false,"need an axe to recover the raised road" end
    selectSlot(slot)
    waitTicks(2)
    jobs.intent({kind="remove raised road",x=node.x,y=node.y+1,z=node.z})
    local removed=mineAt(node.x,node.y+1,node.z,200,old)
    jobs.intent(nil)
    if not removed then return false,"cannot remove the recorded raised road tile" end
    above="air"
  elseif above=="snow" then
    if not mineAt(node.x,node.y+1,node.z,100,"snow") then return false,"cannot clear target road snow" end
    above="air"
  end
  local ground,reason=inspectBlock(node.x,node.y,node.z)
  if not ground then return false,reason end
  if ground.block~=node.block then
    if ground.block~="air" and ground.block~="snow" then
      if not naturalFloor(ground.block) and ground.block~="dirt_path" then return false,"road replacement would remove an unexpected block" end
      local tool=(pathSoil(ground.block) or ground.block=="dirt_path" or ground.block=="gravel" or ground.block=="sand" or ground.block=="snow_block") and "shovel" or "pickaxe"
      local toolSlot=toHotbar("_"..tool.."$")
      if not toolSlot then return false,"need a usable "..tool.." for the road ground" end
      selectSlot(toolSlot)
      waitTicks(2)
      jobs.intent({kind="replace road ground",x=node.x,y=node.y,z=node.z})
      if not mineAt(node.x,node.y,node.z,200,ground.block) then jobs.intent(nil); return false,"cannot open the recorded road floor at "..node.x..","..node.y..","..node.z end
      local opened=inspectBlock(node.x,node.y,node.z)
      if not opened or opened.block~="air" then jobs.intent(nil); return false,"road floor opening was not confirmed" end
    end
    jobs.confirmExcavation(node.x,node.y,node.z,node.block)
    jobs.intent({kind="restore road surface",x=node.x,y=node.y,z=node.z})
    site:set(node.x,node.y,node.z,nil)
    site:set(node.x,node.y+1,node.z,above~="air" and above or nil)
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

-- Keep equal-height endpoints level instead of following shallow terrain dips.
-- Old lower slabs are recovered and their owned floor cells restored first.
local function restoreRoadFloor(site,cell,blockName)
        local ok,reason=ensureTool("axe")
        if not ok then return false,reason end
        local reached=false
        for _,d in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do
          if not roadProtected(cell.x+d[1],cell.z+d[2]) and goTo(cell.x+d[1]+0.5,cell.z+d[2]+0.5,0.2,600) and
              not bodyOverlaps(me.x,me.y,me.z,cell.x,cell.y,cell.z) then reached=true; break end
        end
        if not reached then return false,"cannot safely stand beside the road grading site" end
        local slot=toHotbar("_axe$")
        if not slot then return false,"need an axe to recover the lower road slabs" end
        selectSlot(slot)
        waitTicks(2)
        jobs.intent({kind="replace road ground",x=cell.x,y=cell.y,z=cell.z})
        if not mineAt(cell.x,cell.y,cell.z,200,blockName) then jobs.intent(nil); return false,"cannot recover a lower road slab" end
        jobs.confirmExcavation(cell.x,cell.y,cell.z,"dirt")
        site:set(cell.x,cell.y,cell.z,nil)
        if not placeAt(site,cell.x,cell.y,cell.z,"^dirt$") and
            not refillPits({{x=cell.x,y=cell.y,z=cell.z,replacement="dirt"}}) then return false,"cannot restore the owned road floor" end
        jobs.forgetExcavation(cell.x..","..cell.y..","..cell.z)
        jobs.intent(nil)
        collectDrops(3,120)
  return true
end

local function retireRoadSpur(road)
  if not road.previousRoute or road.spurRetired then return true end
  local keep={}
  for _,current in pairs(settlement.get().roads) do
    for _,node in ipairs(roadNodes(current)) do keep[node.x..","..node.y..","..node.z]=true end
  end
  road.retired=road.retired or {}
  local previous={route=road.previousRoute,shoulder=road.previousShoulder,retained=road.previousRetained,block=road.block}
  local needed=0
  for _,node in ipairs(roadNodes(previous)) do
    local key=node.x..","..node.y..","..node.z
    if not keep[key] and not road.retired[key] and not roadProtected(node.x,node.z) then needed=needed+1 end
  end
  if countItem("^dirt$")<needed then storage.fetch("stone","^dirt$",needed-countItem("^dirt$")) end
  for _,node in ipairs(roadNodes(previous)) do
    local key=node.x..","..node.y..","..node.z
    if not keep[key] and not road.retired[key] and not roadProtected(node.x,node.z) then
      local site=Site.new()
      if not site:scan(node.x-2,node.y-1,node.z-2,node.x+2,node.y+3,node.z+2) then return false,"cannot inspect the redundant road spur" end
      if site:get(node.x,node.y,node.z)==node.block then
        if countItem("^dirt$")==0 then storage.fetch("stone","^dirt$",8) end
        if countItem("^dirt$")==0 then return false,"need dirt to restore the redundant road's ground" end
        local ok,reason=restoreRoadFloor(site,node,node.block)
        if not ok then return false,reason end
      end
      road.retired[key]=true
      saveRoad(road)
      jobs.checkpoint({phase="recovering the redundant road spur",road=road.id})
    end
  end
  road.spurRetired=true
  saveRoad(road)
  return true
end

function settlement.levelRoad(road)
  if road.levelled or road.source.y~=road.target.y or not road.block:match("_slab$") then return true end
  local floor=road.source.y-1
  local blocked,kept=settlement.gradeBlocker(road,floor)
  if blocked then return false,blocked end
  if not road.grade then
    road.grade={}
    for _,node in ipairs(roadNodes(road)) do
      local key=node.x..","..node.y..","..node.z
      if node.y<floor and not kept[key] then
        road.grade[key]={x=node.x,y=node.y,z=node.z}
      end
    end
    saveRoad(road)
  end
  local needed=0
  for _,cell in pairs(road.grade) do if not cell.done then needed=needed+1 end end
  if countItem("^dirt$")<needed then storage.fetch("stone","^dirt$",needed-countItem("^dirt$")) end
  if countItem("^dirt$")<needed then return false,"need "..needed.." dirt to level the road" end
  for _,cell in pairs(road.grade) do
    if not cell.done then
      local site=Site.new()
      if not site:scan(cell.x-2,cell.y-1,cell.z-2,cell.x+2,cell.y+3,cell.z+2) then return false,"cannot inspect the road grading site" end
      local block=site:get(cell.x,cell.y,cell.z)
      if block==road.block then
        local ok,reason=restoreRoadFloor(site,cell,road.block)
        if not ok then return false,reason end
      elseif block and not naturalFloor(block) then return false,"the lower road cell changed; preserving it" end
      cell.done=true
      saveRoad(road)
      jobs.checkpoint({phase="levelling the connecting road",road=road.id})
    end
  end
  for _,field in ipairs({"route","shoulder","retained"}) do
    local nodes=decodeRoadNodes(road[field],road.block)
    for _,node in ipairs(nodes) do if not kept[node.x..","..node.y..","..node.z] then node.y=math.max(node.y,floor) end end
    road[field]=encodeRoadNodes(nodes)
  end
  road.levelled,road.progress=true,0
  saveRoad(road)
  return true
end

-- Complete a persisted full slab between the lower and upper half-height
-- walking surfaces. A confirmed double slab survives retries without spending
-- another item; only the actual top-face survival click performs placement.
local function completeRoadStep(node)
  if distanceTo(node.x,node.z)>20 and not goTo(node.x+0.5,node.z+0.5,3,1200) then
    return false,"cannot approach the road half-step"
  end
  local seen,reason=inspectBlock(node.x,node.y,node.z)
  if not seen then return false,reason end
  if seen.block~=node.block or seen.waterlogged then return false,"the road step changed" end
  if seen.slabType=="double" then return true end
  if seen.slabType~="bottom" then return false,"the road step needs a lower slab" end
  local reached=false
  for _,d in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do
    if not roadProtected(node.x+d[1],node.z+d[2]) and goTo(node.x+d[1]+0.5,node.z+d[2]+0.5,0.2,400) and
        not bodyOverlaps(me.x,me.y,me.z,node.x,node.y,node.z) then reached=true; break end
  end
  if not reached then return false,"cannot stand beside the road half-step" end
  local slot=toHotbar("^"..node.block.."$")
  if slot==nil then return false,"need another slab for the road half-step" end
  sneak(true)
  coroutine.yield()
  if not waitUntil(function()
    selectSlot(slot)
    lookAt(node.x+0.5,node.y+0.49,node.z+0.5,PLACE_EYE_HEIGHT)
    return lookingAt(node.x,node.y,node.z) and me.look.face==1
  end,30) then sneak(false); return false,"cannot reach the top of the road half-step" end
  seen,reason=inspectBlock(node.x,node.y,node.z)
  if not seen then sneak(false); return false,reason end
  if seen.block==node.block and seen.slabType=="double" then sneak(false); return true end
  if seen.block~=node.block or seen.slabType~="bottom" or seen.waterlogged then sneak(false); return false,"the road half-step changed before placement" end
  jobs.intent({kind="complete road half-step",x=node.x,y=node.y,z=node.z})
  use()
  waitTicks(2)
  seen,reason=inspectBlock(node.x,node.y,node.z)
  jobs.intent(nil)
  sneak(false)
  if not seen or seen.block~=node.block or seen.slabType~="double" then return false,reason or "the road half-step was not confirmed" end
  jobs.checkpoint({phase="finishing road half-steps"})
  return true
end

function settlement.buildRoad(destination,repairNetwork)
  if not destination then return true end
  local road, reason = settlement.planRoad(destination)
  if not road then return false, reason end
  jobs.plan({road=road.id})
  local wide
  wide,reason=settlement.planWideRoad(road)
  if not wide then return false,reason end
  wide,reason=relocateRoadLights(road)
  if not wide then return false,reason end
  wide,reason=settlement.levelRoad(road)
  if not wide then return false,reason end
  if repairNetwork and road.networkRouting~=2 then
    local previous=road
    road,reason=settlement.planRoad(destination,previous)
    if not road then return false,reason end
    wide,reason=settlement.planWideRoad(road)
    if not wide then return false,reason end
    wide,reason=settlement.levelRoad(road)
    if not wide then return false,reason end
  end
  if not road.endpointPaved then
    local shoulder=decodeRoadNodes(road.shoulder,road.block)
    local found=false
    for _,node in ipairs(roadNodes(road)) do if node.x==road.target.x and node.z==road.target.z then found=true; break end end
    if not found then shoulder[#shoulder+1]={x=road.target.x,y=road.target.y-1,z=road.target.z,block=road.block} end
    road.shoulder,road.endpointPaved=encodeRoadNodes(shoulder),true
    saveRoad(road)
  end
  if not road.stepsPlanned and road.state~="complete" then
    local shared,byPosition={},{}
    road.steps=road.steps or {}
    for _,other in pairs(settlement.get().roads) do if other.id~=road.id then
      for _,node in ipairs(roadNodes(other)) do
        local key=node.x..","..node.y..","..node.z
        shared[key]=true
        if node.double then road.steps[key]=true end
      end
    end end
    local nodes=roadNodes(road)
    for _,node in ipairs(nodes) do byPosition[node.x..","..node.z]=node end
    for _,node in ipairs(nodes) do if node.block:match("_slab$") then
      for _,d in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do
        local next=byPosition[(node.x+d[1])..","..(node.z+d[2])]
        if next and next.y==node.y+1 and not node.double then
          local key=node.x..","..node.y..","..node.z
          if shared[key] then
            road.widthPlan=nil
            saveRoad(road)
            return false,"replanning the height change to preserve the shared road surface"
          end
          road.steps[key]=true
        end
      end
    end end
    road.stepsPlanned=true
    saveRoad(road)
  end
  local nodes = roadNodes(road)
  local protectedSteps={}
  for _,other in pairs(settlement.get().roads) do if other.id~=road.id then
    for _,node in ipairs(roadNodes(other)) do if node.double then protectedSteps[node.x..","..node.y..","..node.z]=true end end
  end end
  local distantStep=false
  for _,node in ipairs(nodes) do if node.double and distanceTo(node.x,node.z)>20 then distantStep=true; break end end
  if distantStep then
    local route=decodeRoadNodes(road.route,road.block)
    local middle=route[math.ceil(#route/2)]
    if not middle or not goTo(middle.x+0.5,middle.z+0.5,1,1200) then return false,"cannot approach the road step survey" end
  end
  local needed = 0
  local needsShovel = false
  for _, node in ipairs(nodes) do
    local observed=regionBlocks(node.x,node.y,node.z,node.x,node.y,node.z)
    if not observed then return false,"road terrain is unavailable" end
    local seen={block=observed[1] and observed[1].block or "air"}
    if node.double and seen.block==node.block then
      local state,reason=inspectBlock(node.x,node.y,node.z)
      if not state then return false,reason end
      if state.slabType=="bottom" and protectedSteps[node.x..","..node.y..","..node.z] then return false,"a shared road step changed; preserving its surface"
      elseif state.slabType=="bottom" then needed=needed+1
      elseif state.slabType~="double" or state.waterlogged then return false,"a planned half-step has changed" end
    elseif seen.block ~= node.block then
      if node.block == "dirt_path" then
        if not pathSoil(seen.block) then return false, "planned path soil has changed" end
        needsShovel = true
      elseif node.block == road.block and node.block:match("_slab$") then
        if not replaceableSite(seen.block) and not naturalFloor(seen.block) and seen.block~="dirt_path" then return false, "planned road cell is occupied" end
        needed = needed + (node.double and 2 or 1)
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
    log("road supply batch: "..#nodes.." cells, "..needed.." missing slabs, "..countItem("^"..road.block.."$").." carried")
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
      if node.double and not protectedSteps[node.x..","..node.y..","..node.z] then
        ok,reason=completeRoadStep(node)
        if not ok then return false,reason end
      end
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
  local expected={}
  for _,node in ipairs(nodes) do expected[node.x..","..node.z]=node end
  for _, node in ipairs(decodeRoadNodes(road.route,road.block)) do
    for _,d in ipairs({{0,0},{road.offset.x,0},{0,road.offset.z},{road.offset.x,road.offset.z}}) do
      local x,z=node.x+d[1],node.z+d[2]
      local surface=expected[x..","..z]
      local seen = surface and inspectBlock(x,surface.y,z)
      local feet=surface and surface.y+(surface.block:match("_slab$") and not surface.double and 0.5 or 1)
      local wrongSlab=surface and surface.block:match("_slab$") and seen and
        (seen.slabType~=(surface.double and "double" or "bottom") or seen.waterlogged)
      if not surface or not seen or seen.block ~= surface.block or wrongSlab or not goTo(x+0.5,z+0.5,0.2,200,feet) then
        log("road walk failed at "..x..","..tostring(surface and surface.y)..","..z.." feet="..me.x..","..me.y..","..me.z.." observed="..tostring(seen and seen.block))
        return false, "both road lanes are not continuously walkable"
      end
      jobs.checkpoint({phase = "walking both road lanes", road = road.id})
    end
  end
  if not goTo(road.target.x + 0.5, road.target.z + 0.5, 0.2, 200, road.target.y) then return false, "cannot reach the road destination" end
  wide,reason=retireRoadSpur(road)
  if not wide then return false,reason end
  road.state = "complete"
  road.width=2
  road.raised=nil
  saveRoad(road)
  log("road complete: "..road.id..", both lanes walked")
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
  jobs.plan({road=id})
  value.streetlights=value.streetlights or {}
  local occupied=roadOccupied(value)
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
          if distanceTo(node.x+0.5,node.z+0.5)>20 and not goTo(node.x+0.5,node.z+0.5,3,1200,nil,node.y+1) then
            return false,"cannot reach the road to survey its lighting"
          end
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
    if distanceTo(p.x+0.5,p.z+0.5)>20 and not goTo(p.x+0.5,p.z+0.5,3,1200,nil,p.y) then
      return false,"cannot reach the roadside lights to inspect their supplies"
    end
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
  for _,k in ipairs(road.lights) do
    local p=value.streetlights[k]
    if distanceTo(p.x+0.5,p.z+0.5)>20 and not goTo(p.x+0.5,p.z+0.5,3,1200,nil,p.y) then
      return false,"cannot reach the roadside lighting site"
    end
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

-- Observe only the remembered planted roots and their two possible upper
-- blocks. Missing observations are blockers, never proof of an empty patch.
function inspectSugarCane(plan)
  if not plan or not plan.cells then return {roots=0,upper=0,stalks={}} end
  if #plan.cells>16 then return nil,"the remembered cane patch is too large" end
  local result={roots=0,upper=0,stalks={}}
  for _,cell in ipairs(plan.cells) do
    local root=inspectBlock(cell.x,cell.y,cell.z)
    if not root then return nil,"cannot inspect the planted cane root" end
    local upper=0
    if root.block=="sugar_cane" then
      result.roots=result.roots+1
      for height=1,2 do
        local seen=inspectBlock(cell.x,cell.y+height,cell.z)
        if not seen then return nil,"cannot inspect the upper cane" end
        if seen.block~="sugar_cane" then break end
        upper=upper+1
      end
    end
    result.upper=result.upper+upper
    result.stalks[#result.stalks+1]={cell=cell,upper=upper,root=root.block=="sugar_cane"}
  end
  return result
end

jobs.registerTransfer("cane_yield",function(receipt,moved)
  local batch=assert(memory.get("sugar_cane_harvest"),"cane delivery has no harvest receipt")
  assert(receipt.item=="sugar_cane" and receipt.direction=="deposit")
  batch.stored=receipt.payload.stored+moved
  memory.set("sugar_cane_harvest",batch)
end)

local function approachCane(cell,requireUpper)
  local site=Site.new()
  if not site:scan(cell.x-2,cell.y-1,cell.z-2,cell.x+2,cell.y+2,cell.z+2) then return false end
  local spots={}
  local roots={}
  for _,root in ipairs((memory.get("sugar_cane_patch") or {}).cells or {}) do roots[root.x..","..root.z]=true end
  for dx=-2,2 do for dz=-2,2 do
    local x,z=cell.x+dx,cell.z+dz
    local floor=site:get(x,cell.y-1,z)
    local crop=false
    for _,plot in ipairs(farmPlots()) do if x>=plot.x0 and x<=plot.x1 and z>=plot.z0 and z<=plot.z1 then crop=true; break end end
    if not crop and not roots[x..","..z] and dx*dx+dz*dz>0 and floor~="water" and floor~="lava" and site:solid(x,cell.y-1,z) and
        passableName(site:get(x,cell.y,z) or "air") and passableName(site:get(x,cell.y+1,z) or "air") then
      spots[#spots+1]={x=x,z=z,reach=dx*dx+dz*dz}
    end
  end end
  table.sort(spots,function(a,b) if a.reach~=b.reach then return a.reach<b.reach end; return distanceTo(a.x+0.5,a.z+0.5)<distanceTo(b.x+0.5,b.z+0.5) end)
  for i=1,#spots do
    local s=spots[i]
    if goTo(s.x+0.5,s.z+0.5,0.2) and eyeDistance(cell.x+0.5,cell.y+1.5,cell.z+0.5)<=REACH and
        (not requireUpper or waitUntil(function() lookAt(cell.x+0.5,cell.y+1.5,cell.z+0.5); return lookingAt(cell.x,cell.y+1,cell.z) end,20)) then return true end
  end
  return false
end

-- Yielding: harvest above each recorded root, collect the actual drops and
-- deliver only that harvest through confirmed, resumable container transfers.
function maintainSugarCane()
  local batch=memory.get("sugar_cane_harvest")
  local patch=memory.get("sugar_cane_patch")
  local first=batch and batch.cells[batch.cursor] or not batch and patch and patch.cells and patch.cells[1]
  if first and distanceTo(first.x+0.5,first.z+0.5)>20 then
    jobs.plan({sugarCane=true})
    if not goTo(first.x+0.5,first.z+0.5,3,1200) then return false,"cannot reach the planted cane to inspect it" end
  end
  if not batch then
    local plan=memory.get("sugar_cane_patch")
    local seen,why=inspectSugarCane(plan)
    if not seen then return false,why end
    if seen.upper==0 then return true end
    local cells={}
    for _,stalk in ipairs(seen.stalks) do if stalk.root then cells[#cells+1]=stalk.cell end end
    batch={schema=1,cells=cells,missingRoots=#plan.cells-#cells,cursor=1,expected=0,stored=0,beforeHave=countItem("^sugar_cane$"),phase="harvesting"}
    memory.set("sugar_cane_harvest",batch)
  end
  if batch.schema~=1 or #batch.cells>16 then return false,"unsupported cane harvest receipt" end
  jobs.plan({sugarCane=true})
  while batch.cursor<=#batch.cells do
    local cell=batch.cells[batch.cursor]
    local root=inspectBlock(cell.x,cell.y,cell.z)
    if not root then return false,"cannot inspect the recorded cane root" end
    if root.block~="sugar_cane" then return false,"the recorded cane root is missing; preserving the site" end
    if not batch.cut then
      local seen,why=inspectSugarCane({cells={cell}})
      if not seen then return false,why end
      if seen.upper>0 then
        batch.cut={upper=seen.upper,phase="cutting"}
        memory.set("sugar_cane_harvest",batch)
      else
        batch.cursor=batch.cursor+1
        memory.set("sugar_cane_harvest",batch)
      end
    end
    if batch.cut then
      local pendingUpper=inspectBlock(cell.x,cell.y+1,cell.z)
      if not pendingUpper then return false,"cannot inspect the cane harvest checkpoint" end
      if not approachCane(cell,batch.cut.phase=="cutting" and pendingUpper.block=="sugar_cane") then return false,"cannot safely reach the cane harvest" end
      if batch.cut.phase=="cutting" then
        local upper=inspectBlock(cell.x,cell.y+1,cell.z)
        if not upper then return false,"cannot inspect the cane being harvested" end
        if upper.block=="sugar_cane" then
          -- Never clear another crop or the root to get a ray onto this block.
          local untilTick=tick+60
          while tick<untilTick do
            local seen=inspectBlock(cell.x,cell.y+1,cell.z)
            if not seen then return false,"cannot confirm the upper cane" end
            if seen.block~="sugar_cane" then break end
            lookAt(cell.x+0.5,cell.y+1.5,cell.z+0.5)
            if lookingAt(cell.x,cell.y+1,cell.z) then mine() end
            coroutine.yield()
          end
        end
        waitTicks(2)
        local after=inspectSugarCane({cells={cell}})
        if not after or after.roots~=1 or after.upper~=0 then return false,"cannot confirm upper-cane harvest with its root intact" end
        batch.expected=batch.expected+batch.cut.upper
        batch.cut.phase="collecting"
        memory.set("sugar_cane_harvest",batch)
        jobs.checkpoint({phase="collecting harvested sugar cane",expected=batch.expected})
      end
      local required=batch.beforeHave+batch.expected-batch.stored-(batch.unrecovered or 0)
      if countItem("^sugar_cane$")<required then collectDrops(8,400,{sugar_cane=true}) end
      if countItem("^sugar_cane$")<required then
        local positions={}
        for _,drop in ipairs(drops) do if drop.item=="sugar_cane" then positions[#positions+1]=string.format("%.2f,%.2f,%.2f",drop.x,drop.y,drop.z) end end
        log("cane pickup: carried="..countItem("^sugar_cane$").." required="..required.." feet="..me.x..","..me.y..","..me.z.." drops="..table.concat(positions,";"))
        if not batch.pickupFailedAt or batch.pickupFailedAt>tick then batch.pickupFailedAt=tick end
        local missing=math.max(0,required-countItem("^sugar_cane$"))
        if #positions==0 and missing>0 and tick-batch.pickupFailedAt>=6000 then
          batch.unrecovered=(batch.unrecovered or 0)+missing
          log("cane harvest: "..missing.." missing items remain unaccounted for after five minutes; delivering only actual recovered yield")
        else
          memory.set("sugar_cane_harvest",batch)
          return false,"the harvested cane has not all been picked up"
        end
      end
      batch.cursor=batch.cursor+1
      batch.cut=nil
      batch.pickupFailedAt=nil
      memory.set("sugar_cane_harvest",batch)
      jobs.checkpoint({phase="harvesting sugar cane",nextRoot=batch.cursor})
    end
  end
  batch.phase="storing"
  memory.set("sugar_cane_harvest",batch)
  local settled,why=jobs.resolveTransfer()
  if not settled then return false,why end
  batch=memory.get("sugar_cane_harvest")
  for attempt=1,2 do
    for _,chest in ipairs(storage.chests("food")) do
      local wanted=batch.expected-(batch.unrecovered or 0)-batch.stored
      if wanted>0 then
        if countItem("^sugar_cane$")<batch.beforeHave+wanted then return false,"the carried cane disagrees with its harvest receipt" end
        if approachContainer(chest.x,chest.y,chest.z) then
          local moved,error=storage.depositCane(chest,wanted)
          if error then return false,error end
          batch=memory.get("sugar_cane_harvest")
        end
      end
    end
    if batch.stored==batch.expected-(batch.unrecovered or 0) then break end
    if attempt==1 then
      local ok,error=storage.expand("food")
      if not ok then return false,error end
    end
  end
  if batch.stored~=batch.expected-(batch.unrecovered or 0) then return false,"cannot confirm the stored cane yield" end
  local first=batch.cells[1]
  if first and eyeDistance(first.x+0.5,first.y+0.5,first.z+0.5)>20 and not goTo(first.x+0.5,first.z+0.5,3,1200,nil,first.y) then return false,"cannot return to confirm the planted cane roots" end
  local roots,why=inspectSugarCane({cells=batch.cells})
  if not roots or roots.roots~=#batch.cells then return false,why or "a harvested root is missing" end
  batch.finished=tick
  if (batch.unrecovered or 0)>0 then
    memory.set("sugar_cane_last_loss",{expected=batch.expected,stored=batch.stored,unrecovered=batch.unrecovered,finished=tick})
    memory.set("sugar_cane_unrecovered_total",(memory.get("sugar_cane_unrecovered_total") or 0)+batch.unrecovered)
  end
  memory.set("sugar_cane_last_harvest",batch)
  memory.set("sugar_cane_harvest",nil)
  if (batch.unrecovered or 0)>0 then
    return false,"stored "..batch.stored.." recovered cane; "..batch.unrecovered.." harvested cane remains unaccounted for"
  end
  return true
end

local function caneSoil(name)
  return name=="grass_block" or name=="dirt" or name=="coarse_dirt" or name=="podzol" or
    name=="rooted_dirt" or name=="mud" or name=="sand" or name=="red_sand"
end

function planSugarCane()
  local existing=memory.get("sugar_cane_patch")
  if existing then return existing end
  local waters=findBlocks("water",16)
  if not waters then return nil,"cannot survey nearby water" end
  local occupied=roadOccupied(settlement.get())
  local home=memory.get("house")
  for _,water in ipairs(waters) do
    if not home or math.abs(water.y-home.floorY)<=1 then
      local site=Site.new()
      if not site:scan(water.x-2,water.y-1,water.z-2,water.x+2,water.y+3,water.z+2) then
        return nil,"cannot inspect the waterside planting site"
      end
      local cells={}
      for _,d in ipairs({{1,0},{0,1},{0,-1},{-1,0}}) do
        local x,z=water.x+d[1],water.z+d[2]
        if not occupied[x..","..z] and not roadProtected(x,z) and
            caneSoil(site:get(x,water.y,z)) and replaceableSite(site:get(x,water.y+1,z)) and
            replaceableSite(site:get(x,water.y+2,z)) and replaceableSite(site:get(x,water.y+3,z)) then
          cells[#cells+1]={x=x,y=water.y+1,z=z}
        end
      end
      if #cells>0 then
        local plan={water=water,cells=cells,state="planned"}
        memory.set("sugar_cane_patch",plan)
        jobs.checkpoint({phase="planning sugar cane"})
        return plan
      end
    end
  end
  return nil,"need clear dirt or sand beside nearby water"
end

function plantSugarCane(plan,count)
  jobs.plan({sugarCane=true})
  local planted=0
  for i=1,count do
    local cell=plan.cells[i]
    local seen,reason=inspectBlock(cell.x,cell.y,cell.z)
    if not seen then return false,reason end
    if seen.block~="sugar_cane" then
      if not replaceableSite(seen.block) then return false,"sugar-cane planting cell is occupied" end
      local ground=inspectBlock(cell.x,cell.y-1,cell.z)
      local water=inspectBlock(plan.water.x,plan.water.y,plan.water.z)
      if not ground or not caneSoil(ground.block) or not water or water.block~="water" then
        return false,"the sugar cane needs suitable ground beside water"
      end
      if countItem("^sugar_cane$")==0 then return false,"need sugar cane to plant" end
      local site=Site.new()
      if not site:scan(cell.x-2,cell.y-2,cell.z-2,cell.x+2,cell.y+2,cell.z+2) then
        return false,"cannot inspect sugar-cane planting ground"
      end
      local spots={{cell.x+1,cell.z},{cell.x-1,cell.z},{cell.x,cell.z+1},{cell.x,cell.z-1}}
      table.sort(spots,function(a,b) return distanceTo(a[1]+0.5,a[2]+0.5)<distanceTo(b[1]+0.5,b[2]+0.5) end)
      local placed=false
      for _,spot in ipairs(spots) do
        if not roadProtected(spot[1],spot[2]) and site:solid(spot[1],cell.y-1,spot[2]) and
            replaceableSite(site:get(spot[1],cell.y,spot[2])) and
            replaceableSite(site:get(spot[1],cell.y+1,spot[2])) and
            goTo(spot[1]+0.5,spot[2]+0.5,0.2) then
          if placeAt(site,cell.x,cell.y,cell.z,"^sugar_cane$",{belowOnly=true,crouch=false}) then
            placed=true
            break
          end
        end
      end
      local actual=inspectBlock(cell.x,cell.y,cell.z)
      if not placed or not actual or actual.block~="sugar_cane" then return false,"sugar-cane planting was not confirmed" end
    end
    planted=planted+1
    jobs.checkpoint({phase="planting sugar cane",planted=planted})
  end
  plan.state="planted"
  memory.set("sugar_cane_patch",plan)
  return true,nil,planted
end

-- Farm enlargement. The remembered farm stays one rectangle so every reader
-- (upkeep, protection, roads, navigation masking, inspect_farm) sees the
-- enlarged bounds; inspect_farm observes at most 8x8 cells.
local FARM_MAX_SIDE=8
local FARM_GROWTH=2
local FARM_MIN_GROWTH=3

local function farmSoil(name)
  return name=="grass_block" or name=="dirt" or name=="farmland"
end

-- Cells the farm must leave alone: road tiles, entrances, endpoints and torch
-- posts, a walkway around each building, the cane patch and its water, and
-- the shoulders of roads that may still be widened.
local function farmClaims(exceptPlot)
  local value=settlement.get()
  local claimed=roadOccupied(value)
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
    for _,plot in ipairs(memory.get("farm_plots") or {}) do
      if plot.id~=exceptPlot and x>=plot.x0 and x<=plot.x1 and z>=plot.z0 and z<=plot.z1 then return true end
    end
    for _,building in pairs(value.buildings) do
      if overlaps({x0=x,x1=x,z0=z,z1=z},building.footprint,1) then return true end
    end
    return false
  end
end

function farmGrowable(farm)
  return farm~=nil and (farm.x1-farm.x0+1<FARM_MAX_SIDE or farm.z1-farm.z0+1<FARM_MAX_SIDE)
end

local function farmFootprintKey(farm)
  return table.concat({farm.x0,farm.x1,farm.z0,farm.z1,farm.floorY},",")
end

-- Structural failures wait independently of changing crop/stock counts.
-- A different farm footprint can be surveyed immediately. Reset clocks on
-- cold startup without letting a future timestamp suppress work forever.
function farmExpansionDue(farm)
  if not farmGrowable(farm) then return false end
  local area=0
  for _,plot in ipairs(farmPlots()) do area=area+(plot.x1-plot.x0+1)*(plot.z1-plot.z0+1) end
  if area>=((memory.get("stock_targets") or {}).farm_area or 24) then return false end
  local blocked=memory.get("farm_expansion_blocked")
  if not blocked or blocked.farm~=farmFootprintKey(farm) then return true end
  if blocked.tick>tick then
    blocked.tick=tick
    memory.set("farm_expansion_blocked",blocked)
  end
  return tick-blocked.tick>=6000
end

-- A cramped original plot can stay intact while a second small plot uses
-- nearby clear soil. Prefer existing irrigation; immediately plant dry soil
-- rather than requiring an invented water source or moving the human's paths.
local function additionalFarm(site,claimed,seeds,y,x0,x1,z0,z1)
  if seeds<9 or #(memory.get("farm_plots") or {})>=1 then return nil end
  jobs.checkpoint({phase="surveying a second farm plot"})
  local best
  for x=x0,x1-2 do
    for z=z0,z1-2 do
      local okay,wet=true,0
      for cx=x,x+2 do for cz=z,z+2 do
        local top=site:get(cx,y+1,cz)
        if claimed(cx,cz) or not farmSoil(site:get(cx,y,cz)) or
            (top and top~="grass" and top~="fern" and top~="snow") or site:get(cx,y+2,cz) then okay=false end
        for _,plot in ipairs(farmPlots()) do
          if cx>=plot.x0 and cx<=plot.x1 and cz>=plot.z0 and cz<=plot.z1 then okay=false end
        end
        local watered=false
        for dx=-4,4 do for dz=-4,4 do
          if site:get(cx+dx,y,cz+dz)=="water" then watered=true end
        end end
        if watered then wet=wet+1 end
      end end
      local distance=(x+1.5-me.x)^2+(z+1.5-me.z)^2
      if okay and (not best or wet>best.wet or wet==best.wet and distance<best.distance) then
        best={x0=x,x1=x+2,z0=z,z1=z+2,floorY=y,wet=wet,distance=distance}
      end
      coroutine.yield()
    end
    coroutine.yield()
  end
  if not best then return nil end
  best.id="second_plot"; best.state="reserved"
  local cells={}
  for x=best.x0,best.x1 do for z=best.z0,best.z1 do cells[#cells+1]={x=x,z=z} end end
  local plan={schema=1,state="reserved",floorY=y,cells=cells,extra=best.id,irrigated=best.wet==9}
  memory.set("farm_plots",{best})
  memory.set("farm_expansion",plan)
  memory.set("farm_expansion_blocked",nil)
  log("farm: reserved a second nine-cell plot at "..best.x0..","..y..","..best.z0.."; hydrated "..best.wet.."/9")
  jobs.checkpoint({phase="reserved second farm plot",cells=9})
  return plan
end

-- Yielding: survey around the remembered farm and reserve a larger rectangle
-- before changing any block. Every added cell is observed tillable soil with
-- open air, thin snow or grass above, outside claimed ground; a standing torch
-- may stay inside the rectangle untouched, like the farm's own torch. An
-- irrigated farm grows only into cells hydrated by water already present; no
-- water is placed. At most `seeds` cells are added, so the reservation can be
-- planted.
function planFarmExpansion(seeds)
  local pending=memory.get("farm_expansion")
  if pending and pending.state=="reserved" then return pending end
  local farm=memory.get("farm")
  if not farm then return nil,"need a remembered farm" end
  if not farmGrowable(farm) then return nil,"the farm already fills its observed area" end
  if seeds<FARM_MIN_GROWTH then return nil,"need at least "..FARM_MIN_GROWTH.." wheat seeds to enlarge the farm" end
  local y=farm.floorY
  local torchX=farm.torchX or math.floor((farm.x0+farm.x1)/2)
  local torchZ=farm.torchZ or math.floor((farm.z0+farm.z1)/2)
  if not goTo(torchX+0.5,torchZ+0.5,3,600) then return nil,"cannot reach the farm to survey it" end
  local reach=FARM_GROWTH+4
  local x0,x1,z0,z1=farm.x0-reach,farm.x1+reach,farm.z0-reach,farm.z1+reach
  local site=Site.new()
  if not site:scan(x0,y,z0,x1,y+2,z1) then return nil,"cannot survey around the farm" end
  local water={}
  for x=x0,x1 do
    for z=z0,z1 do
      if site:get(x,y,z)=="water" or site:get(x,y+1,z)=="water" then water[x..","..z]=true end
    end
  end
  local function hydrated(x,z)
    for dx=-4,4 do for dz=-4,4 do if water[(x+dx)..","..(z+dz)] then return true end end end
    return false
  end
  local irrigated=false
  for x=farm.x0,farm.x1 do for z=farm.z0,farm.z1 do irrigated=irrigated or hydrated(x,z) end end
  coroutine.yield()
  local claimed=farmClaims()
  local open,wet={},{}
  for x=farm.x0-FARM_GROWTH,farm.x1+FARM_GROWTH do
    for z=farm.z0-FARM_GROWTH,farm.z1+FARM_GROWTH do
      local key=x..","..z
      wet[key]=hydrated(x,z)
      if not claimed(x,z) then
        if site:get(x,y+1,z)=="torch" then open[key]="torch"
        elseif farmSoil(site:get(x,y,z)) and replaceableSite(site:get(x,y+1,z)) and
            replaceableSite(site:get(x,y+2,z)) and (wet[key] or not irrigated) then open[key]="soil" end
      end
    end
    coroutine.yield()
  end
  local best,largest
  for w=0,FARM_GROWTH do
    for e=0,FARM_GROWTH do
      for n=0,FARM_GROWTH do
        for s=0,FARM_GROWTH do
          local rect={x0=farm.x0-w,x1=farm.x1+e,z0=farm.z0-n,z1=farm.z1+s}
          if rect.x1-rect.x0+1<=FARM_MAX_SIDE and rect.z1-rect.z0+1<=FARM_MAX_SIDE then
            local added,hydratedCells,ok=0,0,true
            for x=rect.x0,rect.x1 do
              for z=rect.z0,rect.z1 do
                if ok and (x<farm.x0 or x>farm.x1 or z<farm.z0 or z>farm.z1) then
                  if open[x..","..z]=="soil" then
                    added=added+1
                    if wet[x..","..z] then hydratedCells=hydratedCells+1 end
                  elseif not open[x..","..z] then ok=false end
                end
              end
            end
            if ok and added>=FARM_MIN_GROWTH then
              largest=math.max(largest or 0,added)
              if added<=seeds and (not best or added>best.added or
                  added==best.added and hydratedCells>best.hydrated) then
                best={rect=rect,added=added,hydrated=hydratedCells}
              end
            end
          end
        end
      end
      coroutine.yield()
    end
  end
  if not best then
    if largest then return nil,"need more wheat seeds to plant a farm extension" end
    local extra=additionalFarm(site,claimed,seeds,y,x0,x1,z0,z1)
    if extra then return extra end
    memory.set("farm_expansion_blocked",{farm=farmFootprintKey(farm),tick=tick,reason="no safe open soil beside the farm"})
    return nil,"no safe open soil beside the farm"
  end
  local cells={}
  for x=best.rect.x0,best.rect.x1 do
    for z=best.rect.z0,best.rect.z1 do
      if (x<farm.x0 or x>farm.x1 or z<farm.z0 or z>farm.z1) and open[x..","..z]=="soil" then cells[#cells+1]={x=x,z=z} end
    end
  end
  local enlarged={}
  for k,v in pairs(farm) do enlarged[k]=v end
  enlarged.x0,enlarged.x1,enlarged.z0,enlarged.z1=best.rect.x0,best.rect.x1,best.rect.z0,best.rect.z1
  if site:get(torchX,y+1,torchZ)=="torch" then enlarged.torchX,enlarged.torchZ=torchX,torchZ end
  local plan={schema=1,state="reserved",floorY=y,cells=cells,irrigated=irrigated,
    previous={x0=farm.x0,x1=farm.x1,z0=farm.z0,z1=farm.z1}}
  memory.set("farm_expansion",plan)
  memory.set("farm_expansion_blocked",nil)
  memory.set("farm",enlarged)
  log("farm: reserved "..#cells.." cells to enlarge the farm to "..
    (best.rect.x1-best.rect.x0+1).."x"..(best.rect.z1-best.rect.z0+1))
  jobs.checkpoint({phase="reserved farm extension",cells=#cells})
  return plan
end

-- Yielding: enlarge the remembered farm and plant the new cells. Each crop is
-- confirmed from the world. Safe to rerun: planted cells are kept, and cells
-- something else has since occupied are left alone.
function expandFarm(seedReserve)
  local pending=memory.get("farm_expansion")
  if not pending or pending.state~="reserved" then
    if (memory.get("storage_capacity_needed") or {}).food then return false,"need usable food storage before expanding the farm" end
    local ok,reason=ensureTool("hoe")
    if not ok then return false,reason end
  end
  local stored,reason=storage.stock("food","^wheat_seeds$")
  if stored==nil then return false,reason or "cannot inspect shared seeds" end
  local plan
  plan,reason=planFarmExpansion(math.max(0,stored+countItem("^wheat_seeds$")-(seedReserve or 0)))
  if not plan then return false,reason end
  jobs.plan(memory.get("farm"))
  local y=plan.floorY
  local claimed=farmClaims(plan.extra)
  local todo,confirmed={},0
  for _,cell in ipairs(plan.cells) do
    if not cell.skipped then
      local crop,error=inspectBlock(cell.x,y+1,cell.z)
      if not crop then return false,error end
      if crop.block=="wheat" then confirmed=confirmed+1
      else
        local soil
        soil,error=inspectBlock(cell.x,y,cell.z)
        if not soil then return false,error end
        if replaceableSite(crop.block) and farmSoil(soil.block) and not claimed(cell.x,cell.z) then
          todo[#todo+1]={x=cell.x,z=cell.z,crop=crop.block,soil=soil.block}
        else
          cell.skipped=true
          memory.set("farm_expansion",plan)
          log("farm: leaving occupied extension cell "..cell.x..","..cell.z.." alone")
        end
      end
    end
  end
  local tilling=false
  for _,t in ipairs(todo) do tilling=tilling or t.soil~="farmland" end
  if tilling then
    local ok
    ok,reason=ensureTool("hoe")
    if not ok then return false,reason end
  end
  local wanted=math.min(stored+countItem("^wheat_seeds$"),#todo+8)
  if countItem("^wheat_seeds$")<wanted then storage.fetch("food","^wheat_seeds$",wanted-countItem("^wheat_seeds$")) end
  local planted=0
  for _,t in ipairs(todo) do
    local x,z=t.x,t.z
    if countItem("^wheat_seeds$")==0 then return false,"need wheat seeds to finish the farm extension" end
    if t.crop~="air" and t.crop~="snow" then
      if not goTo(x+0.5,z+0.5,2,300) or not mineAt(x,y+1,z,100,t.crop) then return false,"cannot clear the farm extension" end
    end
    if not goTo(x+0.5,z+0.5,0.25) then return false,"cannot reach the farm extension" end
    if t.crop=="snow" and not mineAt(x,y+1,z,100,"snow") then return false,"cannot clear snow from the farm extension" end
    if t.soil~="farmland" and not useOnTop(x,y,z,"_hoe$",y,"farmland") then return false,"cannot till the farm extension" end
    if not useOnTop(x,y,z,"^wheat_seeds$",y+1,"wheat") then return false,"cannot plant the farm extension" end
    local seen=inspectBlock(x,y+1,z)
    if not seen or seen.block~="wheat" then return false,"farm extension planting was not confirmed" end
    planted=planted+1
    confirmed=confirmed+1
    jobs.checkpoint({phase="enlarging farm",x=x,z=z,planted=planted})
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
  local surplus=countItem("^wheat_seeds$")-8
  if surplus>0 and not storage.put("food","^wheat_seeds$",surplus) then return false,"cannot store surplus seeds" end
  return true
end

-- Yielding: restore only the workshop's registered table cell. Unknown or
-- occupied cells are preserved; materials and recipes come from shared supplies.
function crafting.ensureStation(supplies,followingPlan)
  local registry=memory.get("settlement") or {}
  local workshop=(registry.buildings or {}).workshop
  local cell
  for _,furniture in ipairs(workshop and workshop.furniture or {}) do
    if furniture.item=="crafting_table" then cell=furniture; break end
  end
  if not cell then return nil end
  local seen=inspectBlock(cell.x,cell.y,cell.z)
  if not seen or (seen.block~="air" and seen.block~="snow" and seen.block~="crafting_table") then return nil end
  if seen.block~="crafting_table" then
    local reserved=storage.reserved("crafting_table")
    local available={}
    for item,entry in pairs(supplies) do available[item]=entry.count end
    for _,stack in ipairs(inventory) do available[stack.item]=(available[stack.item] or 0)+stack.count end
    for item,n in pairs(available) do available[item]=math.max(0,n-storage.reserved(item)) end
    local candidates=crafting.candidates(available)
    local chain,after={},available
    if countItem("^crafting_table$")<=reserved then
      if #candidates==0 or #candidates>crafting.maxCandidates then return nil end
      local observation=lookupRecipe("crafting_table",candidates)
      if not observation or observation.complete==false or observation.remainders_reported~=true then return nil end
      local plan=crafting.choose(observation,1,available,"crafting_table",true)
      if plan then chain,after=crafting.chain(plan,available,candidates,"crafting_table") else chain=nil end
      if not chain then return nil end
    end
    after.crafting_table=(after.crafting_table or 0)-1
    if followingPlan and not crafting.chain(followingPlan,after,candidates,followingPlan.item) then return nil end
    for _,step in ipairs(chain) do
      if step.table then return nil end
      if not crafting.make(step.item,countItem("^"..step.item.."$")+step.batches*step.output_count,step,supplies) then return nil end
    end
    local entrance=workshop.entrance
    if entrance and not goTo(entrance.x+0.5,entrance.z+0.5,1.2) then return nil end
    if not goTo(cell.x+0.5,cell.z+0.5,1.8) then return nil end
    local site=Site.new()
    if not site:scan(cell.x-1,cell.y-1,cell.z-1,cell.x+1,cell.y+1,cell.z+1) then return nil end
    if not placeAt(site,cell.x,cell.y,cell.z,"^crafting_table$") then return nil end
    seen=inspectBlock(cell.x,cell.y,cell.z)
    if not seen or seen.block~="crafting_table" then return nil end
  end
  memory.set("crafting_table",{x=cell.x,y=cell.y,z=cell.z})
  jobs.checkpoint({phase="restored workshop crafting table"})
  return cell
end

-- Sustainable wood ----------------------------------------------------
-- Only rooted, natural-looking trees outside protected settlement buffers
-- are cut, and only while the bot carries the saplings to replant them.
-- Each chopped stump is replanted with a matching sapling through a
-- survival placement. A stump that could not be replanted stays owed; one
-- the world now occupies stays blocked until a same-species sapling is
-- observed at a safe replacement cell nearby. Debt is never waived.

forestry = {maxRecords = 32, replaceRadius = 4, scavengeTicks = 600, recentTicks = 6000}

local TREE_SOIL = {grass_block = true, dirt = true, podzol = true, coarse_dirt = true,
  rooted_dirt = true, mud = true, moss_block = true}
local BUILT = {"_planks$", "_door$", "_stairs$", "_slab$", "_fence", "glass", "bricks", "_wall$",
  "torch", "lantern", "chest", "barrel", "crafting_table", "furnace", "_sign$", "ladder", "trapdoor",
  "wool", "_bed$", "_wood$", "^stripped_", "concrete", "cobblestone", "polished_", "smooth_",
  "banner", "_carpet$", "rail", "campfire", "anvil", "bookshelf", "hay_block"}
local RETRY_TICKS = 1200
local RETRY_CAP = 24000

local function builtBlock(name)
  if not name or name == "moss_carpet" then return false end
  for _, pattern in ipairs(BUILT) do
    if name:find(pattern) then return true end
  end
  return false
end

function forestry.species(name)
  if not name or name:match("^stripped_") then return nil end
  return name:match("^(.+)_log$")
end

function forestry.sapling(species)
  if species == "mangrove" then return "mangrove_propagule" end
  return species .. "_sapling"
end

local function saplingItem(item)
  return item ~= nil and (item:match("_sapling$") ~= nil or item == "mangrove_propagule")
end

local function carriedSaplings()
  return countItem("_sapling$") + countItem("^mangrove_propagule$")
end

local function treeLeaves(species, name)
  if not name or not name:match("_leaves$") then return false end
  return name == species .. "_leaves" or
    (species == "oak" and (name == "azalea_leaves" or name == "flowering_azalea_leaves"))
end

local function protectedCell(x, z)
  return settlement.protected({x0 = x, x1 = x, z0 = z, z1 = z})
end

local function unpaid(r)
  return r.state == "owed" or r.state == "blocked"
end

-- Unpaid debt that may be attempted now. Failed attempts back off so a
-- distant or blocked stump is not walked to on every chore.
local function payable(r)
  return unpaid(r) and (not r.retryAt or r.retryAt <= tick or r.retryAt - tick > RETRY_CAP)
end

local function backoff(tries)
  return tick + math.min(RETRY_CAP, RETRY_TICKS * (1 << math.min(tries or 0, 5)))
end

function forestry.records()
  return memory.get("planted_trees") or {}
end

-- Remember one stump as planted, owed, blocked or replaced, replacing any
-- older record for the same cell and keeping when it was felled. `extra`
-- adds fields such as the replacement cell `to`, `tries` and `retryAt`.
-- Never evict unpaid debt or this pass's replanting history.
function forestry.remember(cell, species, pass, state, reason, attempts, extra)
  local records = forestry.records()
  local felled
  for i = #records, 1, -1 do
    local r = records[i]
    if r.x == cell.x and r.y == cell.y and r.z == cell.z then
      felled = felled or r.felled
      table.remove(records, i)
    end
  end
  local record = {x = cell.x, y = cell.y, z = cell.z, species = species,
    pass = pass, tick = tick, state = state, reason = reason, attempts = attempts, felled = felled}
  for k, v in pairs(extra or {}) do record[k] = v end
  records[#records + 1] = record
  while #records > forestry.maxRecords do
    local drop
    for i, r in ipairs(records) do
      if not unpaid(r) and r.pass ~= pass then drop = i; break end
    end
    assert(drop,"replant history is full; settle existing debt before cutting more trees")
    table.remove(records, drop)
  end
  memory.set("planted_trees", records)
end

-- Payable saplings by item name. Blocked stumps waiting out a retry delay
-- are excluded; forestry.debt reports them.
function forestry.owed()
  local owed = {}
  for _, r in ipairs(forestry.records()) do
    if payable(r) then
      local item = forestry.sapling(r.species)
      owed[item] = (owed[item] or 0) + 1
    end
  end
  return owed
end

-- Unpaid stumps: payable count, waiting count and the first waiting reason.
function forestry.debt()
  local due, waiting, reason = 0, 0, nil
  for _, r in ipairs(forestry.records()) do
    if payable(r) then due = due + 1
    elseif unpaid(r) then
      waiting = waiting + 1
      reason = reason or r.reason
    end
  end
  return due, waiting, reason
end

-- Add `n` to this pass's sapling ledger field and its running total.
-- Fields: felled, gathered, planted, replaced.
function forestry.tally(pass, field, n)
  if not n or n <= 0 then return end
  local ledger = memory.get("forestry_ledger") or {}
  pass = tostring(pass)
  if ledger.pass ~= pass then ledger = {pass = pass, total = ledger.total or {}} end
  ledger[field] = (ledger[field] or 0) + n
  ledger.total[field] = (ledger.total[field] or 0) + n
  ledger.at = tick
  memory.set("forestry_ledger", ledger)
end

-- Saplings an inspected tree's stump needs: dark oak replants its whole
-- 2x2, other species one corner.
function forestry.need(tree)
  return tree.species == "dark_oak" and #tree.cells or 1, forestry.sapling(tree.species)
end

-- Yielding: verify the log column at (x, y, z) is a rooted natural tree that
-- may be cut. Returns {x, y, z, species, cells, height} or nil and a reason.
function forestry.inspect(x, y, z, pass)
  local site = Site.new()
  if not site:scan(x - 3, y - 3, z - 3, x + 4, y + 12, z + 4) then return nil, "tree survey is unavailable" end
  local name = site:get(x, y, z)
  local species = forestry.species(name)
  if not species then return nil, "not an unstripped log" end
  while y > site.bounds[2] + 1 and site:get(x, y - 1, z) == name do y = y - 1 end
  if site:get(x, y - 1, z) == name then return nil, "trunk base is out of view" end
  local around = {}
  for dx = -1, 1 do
    for dz = -1, 1 do
      if (dx ~= 0 or dz ~= 0) and site:get(x + dx, y, z + dz) == name then around[#around + 1] = {dx, dz} end
    end
  end
  local cells = {{x = x, y = y, z = z}}
  if #around == 3 then
    local sx, sz = 0, 0
    for _, d in ipairs(around) do sx, sz = sx + d[1], sz + d[2] end
    local ox, oz = sx > 0 and 1 or -1, sz > 0 and 1 or -1
    if math.abs(sx) ~= 2 or math.abs(sz) ~= 2 or site:get(x + ox, y, z + oz) ~= name then
      return nil, "neighbouring logs look built"
    end
    cells = {{x = math.min(x, x + ox), y = y, z = math.min(z, z + oz)}, {x = math.max(x, x + ox), y = y, z = math.min(z, z + oz)},
      {x = math.min(x, x + ox), y = y, z = math.max(z, z + oz)}, {x = math.max(x, x + ox), y = y, z = math.max(z, z + oz)}}
  elseif #around > 0 then
    return nil, "neighbouring logs look built"
  end
  local locked,new=0,0
  local recorded={}
  for _,r in ipairs(forestry.records()) do
    recorded[r.x..","..r.y..","..r.z]=true
    if unpaid(r) or r.pass==pass then locked=locked+1 end
  end
  for _,c in ipairs(cells) do if not recorded[c.x..","..c.y..","..c.z] then new=new+1 end end
  if locked+new>forestry.maxRecords then return nil,"settle existing replant debt before cutting more trees" end
  local footprint = {}
  for _, c in ipairs(cells) do footprint[c.x .. "," .. c.z] = true end
  for _, c in ipairs(cells) do
    coroutine.yield()
    if not TREE_SOIL[site:get(c.x, y - 1, c.z) or "air"] then return nil, "trunk is not rooted in soil" end
    if site:get(c.x, y + 1, c.z) ~= name then return nil, "trunk is too short" end
    if protectedCell(c.x, c.z) then return nil, "tree is inside a protected building, road, farm or crop buffer" end
    for _, r in ipairs(forestry.records()) do
      local at = r.state == "replaced" and r.to or r
      if pass and r.pass == pass and (r.state == "planted" or r.state == "replaced") and
          at.x == c.x and at.y == y and at.z == c.z then
        return nil, "tree grew from a sapling planted on this pass", true
      end
    end
    for dx = -1, 1 do
      for dz = -1, 1 do
        local nx, nz = c.x + dx, c.z + dz
        if not footprint[nx .. "," .. nz] then
          for h = 0, 2 do
            local n = site:get(nx, y + h, nz)
            if (h <= 1 and n and n:match("_log$")) or ((dx == 0 or dz == 0) and builtBlock(n)) then
              return nil, "trunk adjoins built or foreign blocks"
            end
          end
        end
      end
    end
  end
  local height = 0
  while site:get(x, y + height, z) == name do height = height + 1 end
  if height < 3 then return nil, "trunk is too short" end
  local leaves = 0
  for _, block in pairs(site.cells) do
    if treeLeaves(species, block) then leaves = leaves + 1 end
  end
  coroutine.yield()
  if leaves < 4 then return nil, "no living canopy" end
  return {x = x, y = y, z = z, species = species, cells = cells, height = height}
end

local function occupiedByPlayer(cell)
  for _, p in ipairs(players or {}) do
    if math.floor(p.x) == cell.x and math.floor(p.z) == cell.z and math.abs(p.y - cell.y) < 2 then return true end
  end
  return false
end

-- Yielding: plant one sapling at a cell. Returns ok, reason, whether a
-- failure is worth retrying at this cell, and whether a sapling was placed
-- now (false when the matching sapling was already there).
local function plantSapling(cell, species)
  local sapling = forestry.sapling(species)
  if eyeDistance(cell.x + 0.5, cell.y + 0.5, cell.z + 0.5) > 20 and
      not goTo(cell.x + 0.5, cell.z + 0.5, 3, 600) then return false, "cannot reach the stump", true end
  local seen, reason = inspectBlock(cell.x, cell.y, cell.z)
  if not seen then return false, reason, true end
  if seen.block == sapling then return true, nil, false, false end
  if not replaceableSite(seen.block) then return false, "stump is occupied by " .. seen.block, false end
  local soil = inspectBlock(cell.x, cell.y - 1, cell.z)
  if not soil then return false, "cannot inspect the stump soil", true end
  if not TREE_SOIL[soil.block] then return false, "stump soil cannot hold a sapling", false end
  if protectedCell(cell.x, cell.z) then return false, "stump is inside a protected buffer", false end
  if occupiedByPlayer(cell) then return false, "someone is standing on the stump", true end
  if countItem("^" .. sapling .. "$") == 0 then return false, "need " .. sapling, true end
  local site = Site.new()
  if not site:scan(cell.x - 2, cell.y - 2, cell.z - 2, cell.x + 2, cell.y + 2, cell.z + 2) then
    return false, "cannot survey the stump", true
  end
  local spots = {{cell.x + 1, cell.z}, {cell.x - 1, cell.z}, {cell.x, cell.z + 1}, {cell.x, cell.z - 1}}
  table.sort(spots, function(a, b) return distanceTo(a[1] + 0.5, a[2] + 0.5) < distanceTo(b[1] + 0.5, b[2] + 0.5) end)
  local placed = false
  for _, spot in ipairs(spots) do
    local ground = site:get(spot[1], cell.y - 1, spot[2])
    if site:solid(spot[1], cell.y - 1, spot[2]) and ground ~= "farmland" and
        passableName(site:get(spot[1], cell.y, spot[2]) or "air") and
        passableName(site:get(spot[1], cell.y + 1, spot[2]) or "air") and
        goTo(spot[1] + 0.5, spot[2] + 0.5, 0.2, 300) then
      jobs.intent({kind = "plant sapling", x = cell.x, y = cell.y, z = cell.z})
      placed = placeAt(site, cell.x, cell.y, cell.z, "^" .. sapling .. "$", {belowOnly = true, crouch = false})
      jobs.intent(nil)
      if placed then break end
    end
  end
  local actual = inspectBlock(cell.x, cell.y, cell.z)
  if not placed or not actual or actual.block ~= sapling then return false, "sapling placement was not confirmed", true end
  return true, nil, false, true
end

-- Yielding: replant a chopped tree's stump. Dark oak needs its full 2x2;
-- other species regrow from one corner. Safe stumps without a sapling
-- become owed; stumps the world occupies become blocked.
function forestry.replant(tree, pass)
  local cells = tree.species == "dark_oak" and tree.cells or {tree.cells[1]}
  local planted, reason = 0, nil
  for _, cell in ipairs(cells) do
    local ok, why, retry, fresh = plantSapling(cell, tree.species)
    if ok then
      planted = planted + 1
      if fresh then forestry.tally(pass, "planted", 1) end
      forestry.remember(cell, tree.species, pass, "planted", nil, nil, {felled = tree.felled or tick})
      jobs.checkpoint({phase = "replanting a tree", x = cell.x, z = cell.z})
    else
      reason = why
      forestry.remember(cell, tree.species, pass, retry and "owed" or "blocked", why, nil, {felled = tree.felled or tick})
    end
  end
  return planted == #cells, reason
end

-- The tree being felled, persisted as `forestry_cut` before its first log
-- is broken: the inspected root, cells, height, species, pass, carried log
-- and sapling baselines and a phase ("cutting", then "replanting"). A reload
-- or interruption resumes this exact tree before any other is chosen.
function forestry.pendingCut()
  return memory.get("forestry_cut")
end

-- Yielding: whether the recorded trunk cells still hold the tree's logs:
-- "clear", "standing" (untouched) or "partial"; nil if unobservable.
local function trunkState(cut)
  local x0, z0, x1, z1 = cut.x, cut.z, cut.x, cut.z
  local trunk = {}
  for _, c in ipairs(cut.cells) do
    x0, z0, x1, z1 = math.min(x0, c.x), math.min(z0, c.z), math.max(x1, c.x), math.max(z1, c.z)
    trunk[c.x .. "," .. c.z] = true
  end
  local found = regionBlocks(x0, cut.y, z0, x1, cut.y + cut.height - 1, z1)
  if not found then return nil end
  local name = cut.species .. "_log"
  local left = 0
  for _, b in ipairs(found) do
    if b.block == name and trunk[b.x .. "," .. b.z] then
      left = left + 1
    end
  end
  if left == 0 then return "clear", left end
  if cut.trunkLogs and left == cut.trunkLogs then return "standing", left end
  return "partial", left
end

-- Yielding: finish the recorded cut. Chops whatever remains of that trunk
-- and collects its drops, confirms its cells hold no logs, accounts the
-- felling once and replants through forestry.replant, whose failures become
-- debt. An untouched tree that could not be cut drops the receipt. Returns
-- logs gained since the cut began, the blocker or replant shortfall, whether
-- the cut is still pending and whether the tree was felled.
function forestry.finishCut()
  local cut = memory.get("forestry_cut")
  if not cut then return 0, nil, false, false end
  if cut.phase == "cutting" then
    chopTree(cut.x, cut.y, cut.z)
    local state = trunkState(cut)
    if state == "standing" then
      memory.set("forestry_cut", nil)
      return 0, "could not fell the tree", false, false
    end
    if state ~= "clear" then
      return math.max(0, countItem("_log$") - cut.logs),
        state and "the tree at " .. cut.x .. " " .. cut.z .. " is only partly felled" or "cannot confirm the felled trunk",
        true, false
    end
    forestry.tally(cut.pass, "felled", 1)
    forestry.tally(cut.pass, "gathered", carriedSaplings() - cut.saplings)
    cut.phase, cut.felled = "replanting", tick
    memory.set("forestry_cut", cut)
  end
  local ok, reason = forestry.replant(cut, cut.pass)
  memory.set("forestry_cut", nil)
  return math.max(0, countItem("_log$") - cut.logs), (not ok) and reason or nil, false, true
end

-- Yielding: fell an inspected tree only while carrying every sapling its
-- stump needs, then replant it. Returns logs gained, the blocker, whether
-- the blocker is missing sapling supplies, whether the cut is still pending
-- and whether the tree was felled.
function forestry.fell(tree, pass)
  local need, item = forestry.need(tree)
  if countItem("^" .. item .. "$") < need then
    return 0, "need " .. need .. " " .. item .. " carried to replant before felling", true, false, false
  end
  local cut = {x = tree.x, y = tree.y, z = tree.z, species = tree.species, cells = tree.cells,
    height = tree.height, pass = pass, logs = countItem("_log$"), saplings = carriedSaplings(), phase = "cutting"}
  local state, expected = trunkState(cut)
  if not state or state == "clear" then return 0, "the inspected trunk is unavailable or already gone", false, false, false end
  cut.trunkLogs = expected
  memory.set("forestry_cut", cut)
  local gained, reason, pending, felled = forestry.finishCut()
  return gained, reason, false, pending, felled
end

-- Yielding: turn this pass's missing saplings back into debt (another chop
-- can break a sapling in its line of sight).
function forestry.audit(pass)
  for _, r in ipairs(forestry.records()) do
    local at = r.state == "replaced" and r.to or r
    if r.pass == pass and (r.state == "planted" or r.state == "replaced") and
        eyeDistance(at.x + 0.5, at.y + 0.5, at.z + 0.5) <= 23 then
      local seen = inspectBlock(at.x, at.y, at.z)
      if seen and seen.block ~= forestry.sapling(r.species) and replaceableSite(seen.block) then
        if r.state == "planted" then forestry.remember(r, r.species, pass, "owed", "sapling disappeared")
        else
          forestry.remember(r, r.species, pass, "blocked", "replacement sapling disappeared", r.attempts,
            {cause = r.reason, to = r.to})
        end
      end
    end
  end
end

-- Whether a surveyed cell can take a new sapling: natural soil, open air
-- above, spacing from trunks, saplings and built blocks, outside protected
-- buffers and away from players.
local function replacementSafe(site, x, y, z)
  local here = site:get(x, y, z)
  if not TREE_SOIL[site:get(x, y - 1, z) or "air"] then return false end
  if here ~= nil and here ~= "air" and here ~= "grass" and here ~= "fern" then return false end
  for h = 1, 4 do
    if not replaceableSite(site:get(x, y + h, z)) then return false end
  end
  for dx = -1, 1 do
    for dz = -1, 1 do
      for h = 0, 1 do
        local n = site:get(x + dx, y + h, z + dz)
        if n and (n:match("_log$") or saplingItem(n) or builtBlock(n) or
            n == "water" or n == "lava" or n == "farmland" or n == "sugar_cane") then return false end
      end
    end
  end
  if math.floor(me.x) == x and math.floor(me.z) == z then return false end
  return not occupiedByPlayer({x = x, y = y, z = z}) and not protectedCell(x, z)
end

-- Yielding: the nearest safe cell within forestry.replaceRadius of a blocked
-- stump, or nil and why. Cells already recorded as stumps or replacements
-- are never reused.
local function replacementSite(r)
  local radius = forestry.replaceRadius
  local site = Site.new()
  if not site:scan(r.x - radius - 1, r.y - 3, r.z - radius - 1, r.x + radius + 1, r.y + 6, r.z + radius + 1) then
    return nil, "cannot survey around the blocked stump"
  end
  local taken = {}
  for _, o in ipairs(forestry.records()) do
    taken[o.x .. "," .. o.z] = true
    if o.to then taken[o.to.x .. "," .. o.to.z] = true end
  end
  local candidates = {}
  for x = r.x - radius, r.x + radius do
    for z = r.z - radius, r.z + radius do
      local d = (x - r.x) ^ 2 + (z - r.z) ^ 2
      if d > 0 and d <= radius * radius and not taken[x .. "," .. z] then
        candidates[#candidates + 1] = {x = x, z = z, d = d}
      end
    end
  end
  table.sort(candidates, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.x ~= b.x then return a.x < b.x end
    return a.z < b.z
  end)
  for i, c in ipairs(candidates) do
    for y = r.y + 1, r.y - 1, -1 do
      if replacementSafe(site, c.x, y, c.z) then return {x = c.x, y = y, z = c.z} end
    end
    if i % 4 == 0 then coroutine.yield() end
  end
  return nil, "no safe replacement site within " .. radius .. " blocks"
end

-- Yielding: pay a stump the world now occupies by planting the same species
-- at a safe cell nearby. The chosen cell is persisted before placement, so a
-- resumed attempt inspects it instead of planting elsewhere. The record
-- keeps the original stump and becomes `replaced` only once a sapling is
-- observed at the replacement cell.
local function replaceStump(r, pass, blocked)
  local origin = {x = r.x, y = r.y, z = r.z}
  local tries = (r.tries or 0) + 1
  blocked = blocked or r.cause or r.reason or "stump is unavailable"
  local function wait(reason, to)
    forestry.remember(origin, r.species, r.pass, "blocked", reason, r.attempts,
      {cause = blocked, tries = tries, to = to, retryAt = backoff(tries)})
    return false, reason
  end
  if r.species == "dark_oak" then return wait(blocked .. "; dark oak only regrows from its own 2x2") end
  local to = r.to
  if not to then
    local why
    to, why = replacementSite(r)
    if not to then return wait(blocked .. "; " .. why) end
    forestry.remember(origin, r.species, r.pass, "blocked", blocked, r.attempts, {cause = blocked, tries = r.tries, to = to})
  end
  local ok, why, retry, fresh = plantSapling(to, r.species)
  if not ok then return wait(blocked .. "; replacement at " .. to.x .. " " .. to.y .. " " .. to.z .. ": " .. why, retry and to or nil) end
  if fresh then forestry.tally(pass, "planted", 1) end
  forestry.tally(pass, "replaced", 1)
  forestry.remember(origin, r.species, pass, "replaced", blocked, nil, {cause = blocked, to = to})
  log("replanted blocked stump " .. r.x .. " " .. r.y .. " " .. r.z .. " at " .. to.x .. " " .. to.y .. " " .. to.z)
  jobs.checkpoint({phase = "replacing a blocked stump", x = to.x, z = to.z})
  return true
end

-- Yielding: pay one unpaid stump, at its own cell or through a replacement.
local function payStump(r, pass)
  local why, retry
  if not r.to then
    local cell = {x = r.x, y = r.y, z = r.z}
    local ok, fresh
    ok, why, retry, fresh = plantSapling(cell, r.species)
    if ok then
      if fresh then forestry.tally(pass, "planted", 1) end
      forestry.remember(cell, r.species, pass, "planted")
      jobs.checkpoint({phase = "replanting a tree", x = cell.x, z = cell.z})
      return true
    end
    if retry then
      local attempts = math.min(65535, (r.attempts or 0) + 1)
      forestry.remember(cell, r.species, r.pass, r.state, why, attempts,
        {tries = r.tries, retryAt = backoff(attempts)})
      return false, why
    end
  end
  return replaceStump(r, pass, why)
end

-- Yielding: pay up to `limit` payable stumps with carried saplings. One
-- blocked stump does not stop the others. True when a stump was paid or
-- nothing failed.
function forestry.settle(pass, limit)
  local due = {}
  for _, r in ipairs(forestry.records()) do
    if payable(r) then due[#due + 1] = r end
  end
  local settled, attempted, reason = 0, 0, nil
  for _, r in ipairs(due) do
    if attempted >= (limit or 4) then break end
    if countItem("^" .. forestry.sapling(r.species) .. "$") > 0 then
      attempted = attempted + 1
      local ok, why = payStump(r, pass or r.pass)
      if ok then settled = settled + 1 else reason = why end
      jobs.checkpoint({phase = "settling owed saplings", settled = settled})
    end
  end
  return settled > 0 or reason == nil, reason
end

-- Whether carried saplings fall short of payable debt or of `wanted`
-- ({item = count}).
function forestry.short(wanted)
  for item, n in pairs(forestry.owed()) do
    if countItem("^" .. item .. "$") < n then return true end
  end
  for item, n in pairs(wanted or {}) do
    if countItem("^" .. item .. "$") < n then return true end
  end
  return false
end

-- Yielding: pick up natural sapling drops near up to three stumps felled
-- in the last forestry.recentTicks within 32 blocks. While saplings are
-- short, waits up to `wait` ticks in total for leaves to decay. Returns how
-- many saplings were gathered.
function forestry.scavenge(pass, wait, wanted)
  local sites = {}
  for _, r in ipairs(forestry.records()) do
    if r.felled and r.felled <= tick and tick - r.felled <= forestry.recentTicks and
        distanceTo(r.x + 0.5, r.z + 0.5) <= 32 then
      local near = false
      for _, s in ipairs(sites) do
        if math.abs(s.x - r.x) <= 6 and math.abs(s.z - r.z) <= 6 then near = true end
      end
      if not near then sites[#sites + 1] = {x = r.x, z = r.z} end
    end
  end
  table.sort(sites, function(a, b) return distanceTo(a.x + 0.5, a.z + 0.5) < distanceTo(b.x + 0.5, b.z + 0.5) end)
  local function nearestDrop(s)
    local target, best = nil, 64
    for _, d in ipairs(drops) do
      local dx, dz = d.x - s.x - 0.5, d.z - s.z - 0.5
      if saplingItem(d.item) and dx * dx + dz * dz <= best then target, best = d, dx * dx + dz * dz end
    end
    return target
  end
  local receipt=memory.get("forestry_scavenge")
  if not receipt or receipt.pass~=pass then receipt={pass=pass,last=carriedSaplings()}; memory.set("forestry_scavenge",receipt) end
  local gathered, last = 0, receipt.last
  local function recordPickup()
    local now=carriedSaplings()
    if now>last then
      gathered=gathered+now-last
      forestry.tally(pass,"gathered",now-last)
    end
    last=now; receipt.last=now; memory.set("forestry_scavenge",receipt)
  end
  recordPickup()
  local deadline = tick + (wait or 0)
  for i = 1, math.min(3, #sites) do
    local s = sites[i]
    -- Drops are visible within 16 blocks; skip a nearby empty site unless waiting.
    local visible = distanceTo(s.x + 0.5, s.z + 0.5) <= 12
    if (wait or 0) > 0 or not visible or nearestDrop(s) then
      if distanceTo(s.x + 0.5, s.z + 0.5) > 4 then goTo(s.x + 0.5, s.z + 0.5, 3, 300) end
    end
    recordPickup()
    for _ = 1, 8 + math.floor((wait or 0) / 40) do
      local target = nearestDrop(s)
      if target then
        goTo(target.x, target.z, 0.75, 100)
        waitTicks(5)
      elseif tick < deadline and forestry.short(wanted) then
        waitTicks(40)
      else
        break
      end
      recordPickup()
      jobs.checkpoint({phase = "gathering saplings", gathered = gathered})
    end
  end
  memory.set("forestry_scavenge",nil)
  return gathered
end

-- Yielding: carry a bounded assortment of saplings from categorized wood
-- storage, preferring owed species, then the base's planned wood, then
-- recently felled species. Returns how many are carried.
function forestry.prepare(limit)
  limit = limit or 12
  local owed = forestry.owed()
  local house = memory.get("house")
  local base = house and house.wood and forestry.sapling(house.wood)
  local recent = {}
  for _, r in ipairs(forestry.records()) do recent[forestry.sapling(r.species)] = true end
  local stocked = {}
  for _, chest in ipairs(storage.chests("wood")) do
    if eyeDistance(chest.x + 0.5, chest.y + 0.5, chest.z + 0.5) > 23 then approachContainer(chest.x, chest.y, chest.z) end
    local seen = inspectBlock(chest.x, chest.y, chest.z)
    for _, stack in ipairs(seen and seen.items or {}) do
      if saplingItem(stack.item) then
        stocked[stack.item] = (stocked[stack.item] or 0) + stack.count
      end
    end
  end
  local items = {}
  for item in pairs(stocked) do items[#items + 1] = item end
  local function rank(item)
    return (owed[item] or 0) * 4 + (item == base and 2 or 0) + (recent[item] and 1 or 0)
  end
  table.sort(items, function(a, b)
    if rank(a) ~= rank(b) then return rank(a) > rank(b) end
    return a < b
  end)
  local carried = 0
  for _, item in ipairs(items) do
    local have = countItem("^" .. item .. "$")
    local want = math.min(stocked[item], math.max(4, owed[item] or 0)) - have
    want = math.min(want, limit - carried - have)
    if want > 0 then
      for _, chest in ipairs(storage.chests("wood")) do
        if want > 0 then want = want - storage.transfer(chest, item, "withdraw", want) end
      end
    end
    carried = carried + countItem("^" .. item .. "$")
    if carried >= limit then break end
  end
  return carried
end

-- Yielding: put carried saplings back into wood storage.
function forestry.stow()
  local ok = storage.put("wood", "_sapling$")
  return storage.put("wood", "^mangrove_propagule$") and ok
end

-- Managed building upkeep ---------------------------------------------
-- Completed bot buildings are compared with an observed baseline. The first
-- inspection records which blueprint cells, door halves and furniture are
-- actually present and repairs nothing. Later inspections repair only cells
-- that were observed present and are now missing, unless a human edit covers
-- the cell. Native code records human break/place events inside managed
-- footprints under `building_edits`; Lua reads that record and never evicts
-- it. Pre-existing openings, human changes, foreign blocks and the human's
-- house are left alone. Plans and entrances never change. Large unexplained
-- loss, or more human edits than the record can hold, leaves the building
-- awaiting human review while the other managed buildings stay maintained.

local MAINTAINED = {"home", "storage_shed", "workshop", "bulk_store"}
local function maintainedIds()
  local ids={table.unpack(MAINTAINED)}
  for id,entry in pairs(settlement.get().buildings) do
    if entry.requestedStorage then ids[#ids+1]=id end
  end
  return ids
end
local MAINTENANCE_INTERVAL = 24000
local MAX_MISSING = 32
local REPAIRS_PER_PASS = 16
local MAX_BASELINE_CELLS = 1024
local MAX_BASELINE_FURNITURE = 64
local SURVEY_SAMPLE = 16

local function maintenanceState()
  local state = memory.get("building_maintenance") or {}
  state.inspected, state.pending, state.review = state.inspected or {}, state.pending or {}, state.review or {}
  return state
end

local function maintainedEntry(id, entry)
  if not entry or entry.observed or not entry.plan or not entry.entrance then return false end
  if id == "home" then return entry.state == "existing" and memory.get("house") ~= nil end
  return entry.state == "complete"
end

local function cellKey(cell)
  return cell.x .. "," .. cell.y .. "," .. cell.z
end

local function planSignature(plan)
  return table.concat({plan.x0, plan.z0, plan.x1, plan.z1, plan.floorY, plan.height,
    plan.planks, plan.door, plan.doorX, plan.doorZ}, ",")..(plan.material and (","..plan.material) or "")
end

-- Human edits recorded natively: cell key -> "building|action|actor index",
-- plus per-building overflow counts. Read-only from Lua except when a
-- building's current state is explicitly accepted.
local function humanEdits()
  local value = memory.get("building_edits") or {}
  return value.cells or {}, value.overflow or {}, value.actors or {}
end

local function doorEdited(plan, edits)
  return edits[plan.doorX .. "," .. (plan.floorY + 1) .. "," .. plan.doorZ] ~= nil or
    edits[plan.doorX .. "," .. (plan.floorY + 2) .. "," .. plan.doorZ] ~= nil
end

local function baselineFor(entry)
  local baseline = (memory.get("building_baseline") or {})[entry.id]
  if baseline and baseline.plan == planSignature(entry.plan) then return baseline end
  return nil, baseline ~= nil
end

-- Registered furniture spots of a building: its recorded furniture, the
-- labeled chests and the remembered stations standing inside it.
local function buildingFurniture(entry)
  local plan = entry.plan
  local furniture, known = {}, {}
  local function add(cell)
    local key = cellKey(cell)
    if not known[key] then furniture[#furniture + 1] = cell; known[key] = true end
  end
  for _, cell in ipairs(entry.furniture or {}) do add(cell) end
  for _, category in ipairs(storage.categories) do
    for _, chest in ipairs(storage.chests(category)) do
      if chest.y == plan.floorY + 1 and inside(plan, chest.x, chest.z) then
        add({x = chest.x, y = chest.y, z = chest.z, item = "chest", category = category})
      end
    end
  end
  for _, kind in ipairs({"crafting_table", "furnace"}) do
    local cell = memory.get(kind)
    if cell and cell.y == plan.floorY + 1 and inside(plan, cell.x, cell.z) then add({x = cell.x, y = cell.y, z = cell.z, item = kind}) end
  end
  return furniture
end

-- Classify the scanned building against its baseline and human edits.
-- `cells`, `door` and `furniture` are the repairs; the counts describe what
-- is preserved. Without a baseline nothing is repairable and `observed`
-- describes the baseline this observation would record.
local function observeBuilding(entry, site, baseline, edits)
  local plan = entry.plan
  local blueprint = houseCells(plan)
  local known = baseline and baseline.cells or ""
  local report = {site = site, baseline = baseline ~= nil, cells = {}, furniture = {}, door = false,
    total = #blueprint, present = 0, openings = 0, human = 0, foreign = 0, unclaimed = 0,
    observed = {}, observedFurniture = {}, doorPresent = false, doorEdited = false}
  for i, cell in ipairs(blueprint) do
    local name = site:get(cell.x, cell.y, cell.z)
    local present = not replaceableSite(name) and (cell.floor or name:match(cell.item) ~= nil)
    if present then
      report.present = report.present + 1
      report.observed[i] = edits[cellKey(cell)] == nil
    elseif not replaceableSite(name) then report.foreign = report.foreign + 1
    elseif edits[cellKey(cell)] then report.human = report.human + 1
    elseif known:sub(i, i) == "1" then report.cells[#report.cells + 1] = cell
    else report.openings = report.openings + 1 end
  end
  local lower, upper = site:get(plan.doorX, plan.floorY + 1, plan.doorZ), site:get(plan.doorX, plan.floorY + 2, plan.doorZ)
  report.doorEdited = doorEdited(plan, edits)
  if lower == plan.door and upper == plan.door then report.doorPresent = true
  elseif replaceableSite(lower) and replaceableSite(upper) then
    if report.doorEdited then report.human = report.human + 2
    elseif baseline and baseline.door then report.door = true
    else report.openings = report.openings + 2 end
  else report.foreign = report.foreign + 1 end
  local spots = baseline and baseline.furniture or {}
  for _, cell in ipairs(buildingFurniture(entry)) do
    local key = cellKey(cell)
    local name = site:get(cell.x, cell.y, cell.z)
    if name == cell.item then
      if not edits[key] then report.observedFurniture[key] = cell.item end
    elseif not replaceableSite(name) then report.foreign = report.foreign + 1
    elseif edits[key] then report.human = report.human + 1
    elseif spots[key] == cell.item then report.furniture[#report.furniture + 1] = cell
    else report.unclaimed = report.unclaimed + 1 end
  end
  return report
end

-- Merge an observation into the baseline. Cells and furniture confirmed
-- present without a human edit become known; known cells stay known.
local function saveBaseline(entry, report, baseline)
  local old = baseline and baseline.cells or ""
  local bits = {}
  for i = 1, report.total do bits[i] = (old:sub(i, i) == "1" or report.observed[i]) and "1" or "0" end
  local furniture, count = {}, 0
  for key, item in pairs(baseline and baseline.furniture or {}) do furniture[key] = item; count = count + 1 end
  for key, item in pairs(report.observedFurniture) do
    if furniture[key] then furniture[key] = item
    elseif count < MAX_BASELINE_FURNITURE then furniture[key] = item; count = count + 1 end
  end
  local all = memory.get("building_baseline") or {}
  all[entry.id] = {plan = planSignature(entry.plan), cells = table.concat(bits), furniture = furniture,
    door = (baseline and baseline.door) or (report.doorPresent and not report.doorEdited),
    since = baseline and baseline.since or tick, verified = tick}
  memory.set("building_baseline", all)
end

-- The reason a building must wait for human review, or nil.
local function reviewReason(entry, report, overflow)
  if (overflow[entry.id] or 0) > 0 then
    return "more human edits than the maintenance record can hold; accept the current building state after review"
  end
  if report.total > MAX_BASELINE_CELLS then return "the building is too large for automatic maintenance" end
  local missing = #report.cells + (report.door and 2 or 0)
  if missing > MAX_MISSING then
    return missing .. " previously observed blocks are missing without recorded human edits"
  end
end

local function setReview(id, reason)
  local state = maintenanceState()
  local previous = state.review[id]
  if reason and (not previous or previous.reason ~= reason) then
    log("maintenance: " .. id .. " needs review: " .. reason)
  elseif not reason and previous then
    log("maintenance: " .. id .. " no longer needs review")
  end
  state.review[id] = reason and {reason = reason, tick = previous and previous.reason == reason and previous.tick or tick} or nil
  memory.set("building_maintenance", state)
end

-- The managed building that needs attention next: one with recorded
-- repairs, else one whose last inspection is overdue. Nil when none.
-- A building awaiting review is only rechecked on the normal interval.
function settlement.maintenanceDue()
  local state = maintenanceState()
  local buildings = settlement.get().buildings
  local due
  for _, id in ipairs(maintainedIds()) do
    if maintainedEntry(id, buildings[id]) then
      if state.pending[id] and not state.review[id] then return id end
      local last = state.inspected[id]
      if not due and (not last or last > tick or tick - last >= MAINTENANCE_INTERVAL) then due = id end
    end
  end
  return due
end

-- Yielding and read-only: scan a building and classify it against its
-- baseline and human edits. Returns the report, or nil and a reason.
function settlement.inspectBuilding(entry)
  local site = Site.new()
  if not scanSite(site, entry.plan) then return nil, "building survey is unavailable" end
  local edits = humanEdits()
  return observeBuilding(entry, site, baselineFor(entry), edits)
end

-- Yielding: record the observed baseline of one managed building without
-- repairing anything. Keeps an existing baseline unless `force`.
function settlement.captureBaseline(id, force)
  local entry = settlement.get().buildings[id]
  if not maintainedEntry(id, entry) then return false, "not a maintained building: " .. tostring(id) end
  local baseline = baselineFor(entry)
  if baseline and not force then return true end
  local site = Site.new()
  if not scanSite(site, entry.plan) then return false, "building survey is unavailable" end
  local edits = humanEdits()
  local report = observeBuilding(entry, site, nil, edits)
  if report.total > MAX_BASELINE_CELLS then return false, "the building is too large for automatic maintenance" end
  saveBaseline(entry, report, nil)
  log("maintenance: recorded the baseline of " .. entry.purpose .. ": " .. report.present .. " of " ..
    report.total .. " blueprint cells present, " .. report.openings .. " openings kept")
  return true
end

-- Yielding: accept a reviewed building as it stands now. Records a fresh
-- baseline, then forgets its human edit records and review blocker.
function settlement.acceptBuildingState(id)
  local ok, reason = settlement.captureBaseline(id, true)
  if not ok then return false, reason end
  local value = memory.get("building_edits")
  if value then
    for key, edit in pairs(value.cells or {}) do
      if edit:match("^([^|]*)") == id then value.cells[key] = nil end
    end
    if value.overflow then value.overflow[id] = nil end
    memory.set("building_edits", value)
  end
  setReview(id, nil)
  local state = maintenanceState()
  state.pending[id] = nil
  memory.set("building_maintenance", state)
  return true
end

-- Non-yielding summary of baselines, review blockers, pending repairs and
-- recorded human edits, per managed building.
function settlement.maintenanceStatus()
  local state = maintenanceState()
  local edits, overflow = humanEdits()
  local result = {}
  for _, id in ipairs(maintainedIds()) do
    local entry = settlement.get().buildings[id]
    if entry then
      local baseline, stale = nil, false
      if entry.plan then baseline, stale = baselineFor(entry) end
      local count = 0
      for _, edit in pairs(edits) do if edit:match("^([^|]*)") == id then count = count + 1 end end
      result[#result + 1] = {id = id, purpose = entry.purpose, state = entry.state, maintained = maintainedEntry(id, entry),
        baseline = baseline ~= nil, staleBaseline = stale or false, review = state.review[id] and state.review[id].reason,
        pending = state.pending[id], inspected = state.inspected[id], humanEdits = count, overflow = overflow[id] or 0}
    end
  end
  return result
end

-- Yielding and read-only for the world: inspect every managed building
-- without moving, crafting, repairing or recording a baseline. The bounded
-- report is returned and kept in `building_survey` memory.
function settlement.surveyBuildings()
  local buildings = {}
  for _, status in ipairs(settlement.maintenanceStatus()) do
    local entry = settlement.get().buildings[status.id]
    if status.maintained then
      local report, reason = settlement.inspectBuilding(entry)
      if report then
        local sample = {}
        for i = 1, math.min(#report.cells, SURVEY_SAMPLE) do
          local cell = report.cells[i]
          sample[i] = cellKey(cell)
        end
        local furniture = {}
        for i = 1, math.min(#report.furniture, SURVEY_SAMPLE) do
          local cell = report.furniture[i]
          furniture[i] = cell.item .. "@" .. cellKey(cell)
        end
        local _, overflow = humanEdits()
        status.wouldRepair = report.baseline and #report.cells + (report.door and 2 or 0) + #report.furniture or 0
        status.wouldReview = report.baseline and reviewReason(entry, report, overflow) or nil
        status.missingCells, status.missingCellSample, status.missingFurniture = #report.cells, sample, furniture
        status.door = report.door and "missing" or report.doorPresent and "present" or "not repaired"
        status.present, status.total, status.openings = report.present, report.total, report.openings
        status.humanProtected, status.foreign, status.unclaimedFurniture = report.human, report.foreign, report.unclaimed
      else status.error = reason end
    end
    buildings[#buildings + 1] = status
  end
  local survey = {tick = tick, buildings = buildings}
  memory.set("building_survey", survey)
  return survey
end

jobs.register("building_survey", function()
  return settlement.surveyBuildings() ~= nil
end)

local function leaveOtherBuilding(target)
  for id, building in pairs(settlement.get().buildings) do
    local p, e = building.footprint, building.entrance
    if id ~= target.id and p and e and me.x >= p.x0 and me.x < p.x1 + 1 and me.z >= p.z0 and me.z < p.z1 + 1 then
      local ix = e.x < p.x0 and p.x0 + 1 or e.x > p.x1 and p.x1 - 1 or e.x
      local iz = e.z < p.z0 and p.z0 + 1 or e.z > p.z1 and p.z1 - 1 or e.z
      return goTo(ix + 0.5, iz + 0.5, 0.3, 400) and goTo(e.x + 0.5, e.z + 0.5, 0.3, 600)
    end
  end
  return true
end

local function repairMaterials(plan, cells, door, furniture)
  local high = false
  for _, cell in ipairs(cells) do if cell.y > plan.floorY + 2 then high = true end end
  local labels = 0
  for _, cell in ipairs(furniture or {}) do
    if cell.item == "chest" and cell.category then labels = labels + 1 end
  end
  local sign = plan.planks:gsub("_planks$", "_sign")
  if labels > countItem("^" .. sign .. "$") then
    storage.fetch("wood", "^" .. sign .. "$", labels - countItem("^" .. sign .. "$"))
  end
  local makeDoor = door and countItem("^" .. plan.door .. "$") == 0
  local shell=plan.material or plan.planks
  if shell~=plan.planks then
    local missing=math.max(0,#cells-countItem("^"..shell.."$"))
    if missing>0 then storage.fetch(storage.category(shell),"^"..shell.."$",missing) end
    if countItem("^"..shell.."$")<#cells then return false,"need shared "..shell.." for the repair" end
  end
  local planks = (shell==plan.planks and #cells or 0) + (makeDoor and 6 or 0) + ((high and countItem("^dirt$") < 3) and 3 or 0)
  -- Leave storage with the wood for this repair pass's missing furniture,
  -- instead of repeatedly leaving a cramped workshop between placements.
  for _, cell in ipairs(furniture or {}) do
    if countItem("^" .. cell.item .. "$") == 0 then
      if cell.item == "chest" then planks = planks + 8
      elseif cell.item == "crafting_table" then planks = planks + 4 end
    end
  end
  planks = math.min(planks, 64)
  local missing = math.max(0, planks - countItem("^" .. plan.planks .. "$"))
  if missing > 0 then storage.fetch("wood", "^" .. plan.planks .. "$", missing) end
  missing = math.max(0, planks - countItem("^" .. plan.planks .. "$"))
  if missing > 0 then
    storage.fetch("wood", "^" .. plan.log .. "$", math.max(0, math.ceil(missing / 4) - countItem("^" .. plan.log .. "$")))
    if not craftUpTo(plan.planks, planks) then return false, "need " .. plan.planks .. " to repair the building" end
  end
  if makeDoor and not craftUpTo(plan.door, 1) then return false, "cannot craft a replacement door" end
  return true
end

local function dropOffCell(cell)
  local plan = memory.get("drop_off")
  return plan and cell.y == plan.y and cell.z == plan.z and (cell.x == plan.x or cell.x == plan.x2)
end

-- Yielding: inspect one managed building and repair a bounded number of
-- known cells, its door and registered furniture in place. The first pass
-- over a building only records its baseline.
function settlement.maintain(id)
  local state = maintenanceState()
  id = id or settlement.maintenanceDue()
  if not id then return true end
  local entry = settlement.get().buildings[id]
  if not maintainedEntry(id, entry) then
    state.pending[id] = nil
    memory.set("building_maintenance", state)
    return true
  end
  jobs.plan({maintenance = id})
  local entrance = entry.entrance
  if not leaveOtherBuilding(entry) then return false, "cannot leave the current building" end
  if not inside(entry.plan, math.floor(me.x), math.floor(me.z)) and
      distanceTo(entrance.x + 0.5, entrance.z + 0.5) > 6 and
      not goTo(entrance.x + 0.5, entrance.z + 0.5, 2, 800) then
    return false, "cannot reach " .. entry.purpose
  end
  local function finish(summary)
    state = maintenanceState()
    if summary then state.pending[id] = summary
    else state.pending[id], state.inspected[id] = nil, tick end
    memory.set("building_maintenance", state)
  end
  local baseline, stale = baselineFor(entry)
  if not baseline then
    if stale then log("maintenance: the plan of " .. entry.purpose .. " changed; recording a new baseline") end
    local ok, reason = settlement.captureBaseline(id, true)
    if not ok then
      setReview(id, reason)
      finish(nil)
      return true
    end
    finish(nil)
    return true
  end
  local report, reason = settlement.inspectBuilding(entry)
  if not report then return false, reason end
  local _, overflow = humanEdits()
  local blocker = reviewReason(entry, report, overflow)
  setReview(id, blocker)
  if blocker then
    finish(nil)
    return true
  end
  local plan = entry.plan
  local carriedPlanks = countItem("^" .. plan.planks .. "$")
  local materialCells = {}
  for i = 1, math.min(#report.cells, REPAIRS_PER_PASS) do materialCells[i] = report.cells[i] end
  local materialsReady
  materialsReady, reason = repairMaterials(plan, materialCells, report.door, report.furniture)
  if not materialsReady then return false, reason end
  if #report.cells > 0 or report.door then
    local cells = {}
    for i = 1, math.min(#report.cells, REPAIRS_PER_PASS) do cells[i] = report.cells[i] end
    finish({cells = #report.cells, door = report.door, furniture = #report.furniture})
    local ok
    ok, reason = enterBuilding(entry)
    if not ok then return false, reason end
    status("repairing " .. entry.purpose)
    local site = report.site
    if not scanSite(site, plan) then return false, "building survey is unavailable" end
    -- Human edits can arrive while the bot gathers materials and walks in.
    local edits = humanEdits()
    local targets = {}
    for _, cell in ipairs(cells) do
      local name = site:get(cell.x, cell.y, cell.z)
      if not edits[cellKey(cell)] and replaceableSite(name) then targets[#targets + 1] = cell
      elseif not edits[cellKey(cell)] and not (name or ""):match(cell.item) then
        return false, "a missing building cell changed before repair"
      end
    end
    if #targets > 0 and not buildBlueprint(site, targets, houseSpots(site, plan), plan.floorY) then
      return false, "cannot reach the missing building cells"
    end
    if report.door and not doorEdited(plan, humanEdits()) and not placeDoor(site, plan) then return false, "cannot rehang the building door" end
    jobs.checkpoint({phase = "repaired building shell", building = id})
  end
  for _, cell in ipairs(report.furniture) do
    local seen
    seen, reason = inspectBlock(cell.x, cell.y, cell.z)
    if not seen then return false, reason end
    local edits = humanEdits()
    if seen.block ~= cell.item and replaceableSite(seen.block) and not edits[cellKey(cell)] then
      finish({cells = 0, door = false, furniture = #report.furniture})
      local ok, preserved
      if cell.item == "chest" and dropOffCell(cell) then
        ok, reason = settlement.setupDropOff()
      else
        ok, reason = storage.fixtureMaterials(cell, plan, furnishMaterials)
        if ok then ok, reason = enterBuilding(entry) end
        if ok then
          local site = Site.new()
          if not scanSite(site, plan) then
            ok, reason = false, "cannot replace " .. cell.item .. " in " .. entry.purpose
          elseif humanEdits()[cellKey(cell)] then
            preserved = true
          elseif not storage.placeFixture(site, cell) then
            ok, reason = false, "cannot replace " .. cell.item .. " in " .. entry.purpose
          end
        end
      end
      if not ok then return false, reason end
      if not preserved then
        seen, reason = inspectBlock(cell.x, cell.y, cell.z)
        if not seen or seen.block ~= cell.item then return false, reason or "replacement furniture was not confirmed" end
        if cell.item == "chest" then
          memory.set("storage_labeled", nil)
          if cell.category then
            local labeled,why=labelStorage({wood=plan.planks:gsub("_planks$","")},cell)
            if not labeled then log("maintenance: chest is usable; its queued label waits: " .. tostring(why)) end
          end
        elseif cell.item == "furnace" then memory.set("furnace", {x = cell.x, y = cell.y, z = cell.z})
        elseif cell.item == "crafting_table" then memory.set("crafting_table", {x = cell.x, y = cell.y, z = cell.z}) end
      end
      jobs.checkpoint({phase = "replaced building furniture", building = id, item = cell.item})
    end
  end
  local spare = countItem("^" .. plan.planks .. "$") - carriedPlanks
  if spare > 0 then storage.put("wood", "^" .. plan.planks .. "$", spare) end
  report, reason = settlement.inspectBuilding(entry)
  if not report then return false, reason end
  if #report.cells > 0 or report.door or #report.furniture > 0 then
    finish({cells = #report.cells, door = report.door, furniture = #report.furniture})
    return true
  end
  saveBaseline(entry, report, baseline)
  if report.foreign > 0 or report.openings > 0 or report.human > 0 or report.unclaimed > 0 then
    log("maintenance: " .. entry.purpose .. " keeps " .. report.foreign .. " player blocks, " .. report.openings ..
      " original openings, " .. report.human .. " human-edited cells and " .. report.unclaimed .. " empty furniture spots")
  end
  finish(nil)
  return true
end

