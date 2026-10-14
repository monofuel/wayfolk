-- Core runtime loaded before skills.lua: tasks (coroutines stepped once per
-- tick), waiting helpers, and world-query plumbing. Policies drive a task by
-- calling tasks.step() from update().

tasks = {}
local current = nil
jobs = {resumers = {}, paused = false}

local function jobRecord()
  return memory.get("__job")
end

function jobs.register(kind, resume)
  jobs.resumers[kind] = resume
end

function jobs.start(kind, payload)
  local resume = assert(jobs.resumers[kind], "unregistered job: " .. kind)
  local record = jobRecord()
  local previous = record
  if not record or record.kind ~= kind then
    record = {schema = 1, id = me.name .. ":" .. tick, kind = kind, payload = payload or {}, plan = payload or {},
      phase = "starting", progress = {}, temporary = {}, excavations = {}}
    if not previous then memory.set("__job", record) end
  end
  task(kind, function()
    if previous and previous.kind ~= kind then jobs.reconcile(previous) end
    memory.set("__job", record)
    jobs.reconcile(record)
    local result = resume(record.payload, record.progress)
    if result ~= false then jobs.reconcile(jobRecord()) end
    return result
  end)
  current.job = true
end

function jobs.plan(plan)
  if not current or not current.job then return end
  local record = jobRecord()
  record.plan = plan
  memory.set("__job", record)
end

function jobs.checkpoint(progress)
  if not current or not current.job then return end
  local record = jobRecord()
  if not record then return end
  if progress then record.progress = progress; record.phase = progress.phase or record.phase end
  record.position = {x = me.x, y = me.y, z = me.z}
  memory.set("__job", record)
  if reloadRequested and not record.pending and me.onGround then
    jobs.paused = true
    coroutine.yield()
    jobs.paused = false
  end
  if not record.pending and me.onGround and jobs.shouldInterrupt and jobs.shouldInterrupt(current.name) then
    current.interrupted = true
    jobs.paused = true
    coroutine.yield()
  end
end

function jobs.intent(intent)
  if not current or not current.job then return end
  local record = jobRecord()
  record.pending = intent
  memory.set("__job", record)
end

function jobs.confirmTemporary(x, y, z, block)
  if not current or not current.job then return end
  local record = jobRecord()
  record.temporary[x .. "," .. y .. "," .. z] = {x = x, y = y, z = z, block = block}
  record.pending = nil
  memory.set("__job", record)
end

function jobs.confirmExcavation(x, y, z, replacement)
  if not current or not current.job then return end
  local record = jobRecord()
  record.excavations[x .. "," .. y .. "," .. z] = {x = x, y = y, z = z, replacement = replacement}
  record.pending = nil
  memory.set("__job", record)
end

function jobs.forgetTemporary(key)
  if not current or not current.job then return end
  local record = jobRecord()
  record.temporary[key] = nil
  record.pending = nil
  memory.set("__job", record)
end

function jobs.forgetExcavation(key)
  if not current or not current.job then return end
  local record = jobRecord()
  record.excavations[key] = nil
  record.pending = nil
  memory.set("__job", record)
end

function jobs.reconcile(record)
  assert(record.schema == 1, "unsupported job checkpoint schema")
  assert(not record.pending, "job has an unconfirmed action; refusing to invent ownership")
  local temporary = {}
  for key, b in pairs(record.temporary) do
    local found = regionBlocks(b.x, b.y, b.z, b.x, b.y, b.z)
    if found == nil then error("could not reconcile temporary blocks") end
    if found[1] and found[1].block == b.block then temporary[key] = true
    else jobs.forgetTemporary(key) end
  end
  if next(temporary) and not pillarDown(temporary) then error("could not descend owned pillar") end
  for key in pairs(temporary) do
    local b = record.temporary[key]
    if not goTo(b.x + 0.5, b.z + 0.5, 2.5, 200) then error("could not reach owned temporary block") end
    local found = regionBlocks(b.x, b.y, b.z, b.x, b.y, b.z)
    if found == nil then error("could not inspect owned temporary block") end
    if found[1] and found[1].block == b.block and not mineAt(b.x, b.y, b.z, 200) then
      error("could not remove owned temporary block")
    end
    jobs.forgetTemporary(key)
  end
  local pits = {}
  for _, b in pairs(record.excavations) do pits[#pits + 1] = b end
  if not refillPits(pits) then error("could not refill owned excavations") end
end

function reload_ready()
  return not current or jobs.paused
end

function reload_abort()
  reloadRequested = false
  jobs.paused = false
end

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

function tasks.interrupted()
  return current and current.interrupted or false
end

function jobs.suspend()
  assert(tasks.interrupted(), "job is not at an interruption checkpoint")
  memory.set("background_job", jobRecord())
  tasks.cancel()
  jobs.paused = false
end

function tasks.cancel()
  if current then log("task cancelled: " .. current.name) end
  current = nil
  jobs.paused = false
  status("")
end

-- Advances the running task by one tick. Calls on_task_done(name, ok, result)
-- when it finishes or fails.
function tasks.step()
  if not current or jobs.paused then return end
  local c = current
  resetBudget(c.co)
  local ok, result = coroutine.resume(c.co)
  if not ok or coroutine.status(c.co) == "dead" then
    if current == c then
      current = nil
      status("")
    end
    local success = ok and result ~= false
    if c.job and success then memory.set("__job", nil) end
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
  if not waitUntil(function() return queryResults[id] ~= nil end, 40) then return nil end
  local r = queryResults[id]
  queryResults[id] = nil
  return r or nil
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
  if not waitUntil(function() return queryResults[id] ~= nil end, 40) then return nil end
  local r = queryResults[id]
  queryResults[id] = nil
  return r or nil
end

local function worldResult(id)
  if not waitUntil(function() return queryResults[id] ~= nil end, 40) then return nil, "world request timed out" end
  local result = queryResults[id]
  queryResults[id] = nil
  if type(result) ~= "table" or result.ok == nil then return nil, "world interaction needs the updated Java bridge" end
  if not result.ok then return nil, result.error or "world interaction failed" end
  return result
end

function inspectBlock(x, y, z)
  if not query.inspect then return nil, "block inspection needs the updated native runtime" end
  return worldResult(query.inspect(x, y, z))
end

function interactBlock(action, x, y, z, details)
  if not query.interact then return nil, "block interaction needs the updated native runtime" end
  local request = details or {}
  request.action, request.x, request.y, request.z = action, x, y, z
  return worldResult(query.interact(request))
end
