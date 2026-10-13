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

-- Site map: block names by position, kept current as we change things.
Site = {}
Site.__index = Site

function Site.new()
  return setmetatable({cells = {}}, Site)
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
  return feetX, feetY + EYE_HEIGHT, feetZ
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
function placementFrom(site, ex, ey, ez, x, y, z, after, visible)
  for i, s in ipairs(SUPPORTS) do
    local nx, ny, nz, face = x + s[1], y + s[2], z + s[3], s[4]
    if i > (after or 0) and site:solid(nx, ny, nz) then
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
function placeAt(site, x, y, z, pattern)
  if site:solid(x, y, z) then return true end
  if bodyOverlaps(me.x, me.y, me.z, x, y, z) then return false end
  local ex, ey, ez = eyeAt(me.x, me.y, me.z)
  local nx, ny, nz, face, px, py, pz, support = placementFrom(site, ex, ey, ez, x, y, z)
  if not nx then return false end
  local slot = toHotbar(pattern, "^dirt$")
  if not slot then return false end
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
      if visibleSupport(site, ex, ey, ez, ax, ay, az, nx, ny, nz) and waitUntil(function()
        selectSlot(slot)
        lookAt(ax, ay, az)
        local l = me.look
        return l ~= nil and ((l.x == nx and l.y == ny and l.z == nz and l.face == face) or
          (l.x == x and l.y == y and l.z == z and l.block == "snow"))
      end, 5) then
        aimed = true
        break
      end
    end
    if not aimed then
      coroutine.yield()
      nx, ny, nz, face, px, py, pz, support = placementFrom(site, ex, ey, ez, x, y, z, support)
    end
  end
  if not aimed then return false end
  sneak()
  use()
  coroutine.yield()
  local placedName
  local placed = waitUntil(function()
    lookAt(x + 0.5, y + 0.5, z + 0.5)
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

local function spotScore(site, spot, floorY, cells, failed)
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
    local best, bestScore = nil, 0
    for _, spot in ipairs(spots) do
      coroutine.yield()
      if spot ~= current and not unreachable[spotKey(spot)] then
        local score = spotScore(site, spot, floorY, nextLayer(site, cells), failed)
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
        toHotbar("^dirt$")
        local px, py, pz = pillarStep()
        if not px then unreachable[spotKey(best)] = true break end
        pillar[px .. "," .. py .. "," .. pz] = true
        site:set(px, py, pz, "dirt")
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
  local planksWanted = need + wantDoor * 6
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
  end, 20) then return false end
  use()
  coroutine.yield()
  return waitUntil(function()
    return blocks.name(x - math.floor(me.x), resultY - math.floor(me.y), z - math.floor(me.z)) == expected
  end, 10)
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
