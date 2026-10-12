-- Core runtime loaded before skills.lua: tasks (coroutines stepped once per
-- tick), waiting helpers, and world-query plumbing. Policies drive a task by
-- calling tasks.step() from update().

tasks = {}
local current = nil

-- Starts a task, replacing any running one. fn runs as a coroutine: it can
-- set actions for the current tick and coroutine.yield() to wait a tick.
function task(name, fn, ...)
  local args = table.pack(...)
  current = {
    name = name,
    co = coroutine.create(function() return fn(table.unpack(args, 1, args.n)) end),
  }
  status(name)
  log("task started: " .. name)
end

function tasks.current()
  return current and current.name
end

function tasks.cancel()
  if current then log("task cancelled: " .. current.name) end
  current = nil
  status("")
end

-- Advances the running task by one tick. Calls on_task_done(name, ok, result)
-- when it finishes or fails.
function tasks.step()
  if not current then return end
  local c = current
  resetBudget(c.co)
  local ok, result = coroutine.resume(c.co)
  if not ok or coroutine.status(c.co) == "dead" then
    if current == c then
      current = nil
      status("")
    end
    local success = ok and result ~= false
    log("task " .. (success and "done" or "failed") .. ": " .. c.name ..
      ((not ok) and (": " .. tostring(result)) or ""))
    if on_task_done then on_task_done(c.name, success, result) end
  end
end

-- Inside a task: wait n ticks.
function waitTicks(n)
  local t = tick + n
  while tick < t do coroutine.yield() end
end

-- Inside a task: wait until fn() is true. False on timeout (ticks).
function waitUntil(fn, timeout)
  local t = tick + (timeout or 200)
  while not fn() do
    if tick >= t then return false end
    coroutine.yield()
  end
  return true
end

-- World queries. Results arrive a tick or two later through on_query.
local queryResults = {}

function on_query(id, results)
  queryResults[id] = results
end

-- Inside a task: blocks matching name ("oak_log", "*_log") within radius,
-- nearest first, as {x, y, z} tables. Nil on timeout.
function findBlocks(name, radius)
  local id = query.findBlocks(name, radius or 16)
  if not waitUntil(function() return queryResults[id] end, 40) then return nil end
  local r = queryResults[id]
  queryResults[id] = nil
  return r
end

function countItem(pattern)
  local n = 0
  for _, s in ipairs(inventory) do
    if s.item:match(pattern) then n = n + s.count end
  end
  return n
end

-- Inside a task: every non-air block in a box (at most 16 per side) as
-- {x, y, z, block} tables. Nil on timeout.
function regionBlocks(x1, y1, z1, x2, y2, z2)
  local id = query.region(x1, y1, z1, x2, y2, z2)
  if not waitUntil(function() return queryResults[id] end, 40) then return nil end
  local r = queryResults[id]
  queryResults[id] = nil
  return r
end
