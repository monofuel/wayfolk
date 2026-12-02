-- Core runtime loaded before skills.lua: tasks (coroutines stepped once per
-- tick), waiting helpers, and world-query plumbing. Policies drive a task by
-- calling tasks.step() from update().

-- Shared geometry/player lookups read the current snapshot at call time.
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

tasks = {}
local current = nil
jobs = {resumers = {}, transfers = {}, paused = false}

local function jobRecord()
  return memory.get("__job")
end

function jobs.register(kind, resume)
  jobs.resumers[kind] = resume
end

-- A checkpoint resumes only the same work: the same kind and, for payloads
-- naming a remembered item such as a request, the same id. Different work
-- first settles the previous checkpoint's owned blocks and receipts.
function jobs.start(kind, payload)
  local resume = assert(jobs.resumers[kind], "unregistered job: " .. kind)
  local record = jobRecord()
  local previous = record
  local same = record and record.kind == kind and
    (payload and payload.id) == (record.payload and record.payload.id)
  if not same then
    record = {schema = 1, id = me.name .. ":" .. tick, kind = kind, payload = payload or {}, plan = payload or {},
      phase = "starting", progress = {}, temporary = {}, excavations = {}}
    if not previous then memory.set("__job", record) end
  end
  task(kind, function()
    local owner = current
    if previous and not same then jobs.reconcile(previous) end
    memory.set("__job", record)
    jobs.reconcile(record)
    -- Domain work can finish before yielding recovery of its owned blocks or
    -- receipts. Restore that completion, not another invocation of the work.
    if record.completion then return record.completion.result end
    local result = resume(record.payload, record.progress)
    if result ~= false then
      local finished = jobRecord()
      if current ~= owner or not finished or finished.id ~= record.id then return result end
      finished.completion = {result = result}
      memory.set("__job", finished)
      jobs.reconcile(finished)
    end
    return result
  end)
  current.job = true
  current.payload = record.payload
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
  if progress and not (survival and survival.active) then record.progress = progress; record.phase = progress.phase or record.phase end
  record.position = {x = me.x, y = me.y, z = me.z}
  memory.set("__job", record)
  -- Finish immediate self-preservation before parking the enclosing job.
  -- The coordinator retains its normal bounded wait/rejection; a reload must
  -- not discard an active retreat and resume ordinary work into that threat.
  if reloadRequested and not record.pending and me.onGround and not (survival and survival.active) then
    jobs.paused = true
    coroutine.yield()
    jobs.paused = false
  end
  if not record.pending and me.onGround and jobs.shouldInterrupt and jobs.shouldInterrupt(current.name) then
    current.interrupted = true
    jobs.paused = true
    coroutine.yield()
  end
  if not record.pending and me.onGround and survival then survival.guard() end
end

function jobs.intent(intent)
  if not current or not current.job then return end
  local record = jobRecord()
  record.pending = intent
  memory.set("__job", record)
end

function jobs.registerTransfer(kind, confirm)
  jobs.transfers[kind]=confirm
end

local function confirmTransfer(receipt,moved)
  assert(moved>=0 and moved<=receipt.count,"invalid confirmed container transfer")
  local confirm=assert(jobs.transfers[receipt.handler],"unknown container transfer handler")
  receipt.confirmed=moved
  memory.set("__transfer",receipt)
  local ok,error=pcall(confirm,receipt,moved)
  if not ok then return false,error end
  memory.set("__transfer",nil)
  local record=jobRecord()
  if record and record.pending and record.pending.kind=="container transfer" then
    record.pending=nil
    memory.set("__job",record)
  end
  return true
end

local function blockedTransfer(receipt,reason)
  receipt.error,receipt.retryAt=reason,tick+600
  memory.set("__transfer",receipt)
  return false,reason
end

function jobs.resolveTransfer()
  local receipt=memory.get("__transfer")
  if not receipt then return true end
  if receipt.retryAt and receipt.retryAt>tick then return false,receipt.error end
  if receipt.schema~=1 or not jobs.transfers[receipt.handler] then return blockedTransfer(receipt,"unsupported container transfer receipt") end
  local current=countItem("^"..receipt.item.."$")
  local moved=receipt.confirmed
  if moved==nil then moved=receipt.direction=="deposit" and receipt.beforeHave-current or current-receipt.beforeHave end
  if moved<0 or moved>receipt.count then return blockedTransfer(receipt,"carried items disagree with the pending transfer") end
  if moved>0 and receipt.confirmed==nil then
    local seen,reason=inspectBlock(receipt.target.x,receipt.target.y,receipt.target.z)
    if not seen then return blockedTransfer(receipt,reason) end
    if seen.block~="chest" and seen.block~="trapped_chest" and seen.block~="furnace" then
      return blockedTransfer(receipt,"the pending transfer's container has changed")
    end
  end
  local confirmed,error=confirmTransfer(receipt,moved)
  if not confirmed then return blockedTransfer(receipt,error) end
  return true,moved
end

function jobs.transfer(handler,target,item,direction,count,slot,payload,fromSlot,requirePlain)
  if count<=0 then return 0 end
  assert(direction=="deposit" or direction=="withdraw","invalid container transfer direction")
  assert(jobs.transfers[handler],"unregistered container transfer handler")
  local resolved,reason=jobs.resolveTransfer()
  if not resolved then return 0,reason end
  if not approachContainer(target.x,target.y,target.z) then return 0,"cannot reach storage" end
  local receipt={schema=1,handler=handler,target=target,item=item,direction=direction,
    count=math.min(64,count),slot=slot,fromSlot=fromSlot,requirePlain=requirePlain,payload=payload or {},beforeHave=countItem("^"..item.."$")}
  memory.set("__transfer",receipt)
  jobs.intent({kind="container transfer"})
  local result,error=interactBlock("transfer",target.x,target.y,target.z,
    {item=item,direction=direction,count=receipt.count,slot=slot,fromSlot=fromSlot,requirePlain=requirePlain})
  if not result then
    local ok,moved=jobs.resolveTransfer()
    if not ok then return 0,moved end
    if moved>0 then return moved end
    return 0,error
  end
  local confirmed,error=confirmTransfer(receipt,result.moved)
  if not confirmed then
    blockedTransfer(receipt,error)
    return 0,error
  end
  if direction=="deposit" and storage and storage.afterDeposit then storage.afterDeposit(target,result.moved) end
  return result.moved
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

-- Yielding: remove an owned block from a supported position in actual
-- eye reach. Horizontal proximity alone is insufficient on a steep bank.
local function temporaryMatches(b, block)
  return block==b.block or (b.block=="dirt" and block=="grass_block")
end

local function removeOwnedTemporary(b)
  local function remove()
    local found=regionBlocks(b.x,b.y,b.z,b.x,b.y,b.z)
    if not found then return false end
    if not found[1] or not temporaryMatches(b,found[1].block) then return true end
    return eyeDistance(b.x+0.5,b.y+0.5,b.z+0.5)<=REACH and mineAt(b.x,b.y,b.z,200)
  end
  if remove() then return true end
  local found=regionBlocks(b.x-2,b.y-1,b.z-2,b.x+2,b.y+4,b.z+2)
  if not found then return false end
  local cells={}
  for _,c in ipairs(found) do cells[c.x..","..c.y..","..c.z]=c.block end
  local function at(x,y,z) return cells[x..","..y..","..z] or "air" end
  local function clearRay(x,y,z)
    for step=1,24 do
      local t=step/24
      local rx=math.floor(x+0.5+(b.x-x)*t)
      local ry=math.floor(y+EYE_HEIGHT+(b.y+0.5-y-EYE_HEIGHT)*t)
      local rz=math.floor(z+0.5+(b.z-z)*t)
      if rx==b.x and ry==b.y and rz==b.z then return true end
      if not passableName(at(rx,ry,rz)) then return false end
    end
    return true
  end
  local spots={}
  for dx=-2,2 do for dz=-2,2 do for dy=0,3 do
    local x,y,z=b.x+dx,b.y+dy,b.z+dz
    local support=at(x,y-1,z)
    local eye=dy+EYE_HEIGHT-0.5
    if dx*dx+dz*dz+eye*eye<=(REACH-0.15)^2 and
        support~="water" and support~="lava" and not support:match("_fence$") and
        not support:match("_wall$") and not support:match("_fence_gate$") and
        not passableName(support) and passableName(at(x,y,z)) and passableName(at(x,y+1,z)) and clearRay(x,y,z) then
      spots[#spots+1]={x=x,y=y,z=z,score=(x+0.5-me.x)^2+(z+0.5-me.z)^2+4*(y-me.y)^2}
    end
  end end; coroutine.yield() end
  table.sort(spots,function(a,b) return a.score<b.score end)
  for i=1,math.min(3,#spots) do
    local s=spots[i]
    if goTo(s.x+0.5,s.z+0.5,0.2,400) and
        waitUntil(function() return me.onGround and math.abs(me.y-s.y)<0.2 end,40) and remove() then return true end
  end
  return false
end

function jobs.reconcile(record, depth)
  assert(record.schema == 1, "unsupported job checkpoint schema")
  if memory.get("__transfer") then
    local ok,reason=jobs.resolveTransfer()
    assert(ok,reason)
    record=jobRecord() or record
  end
  if record.pending and record.pending.kind=="storage expansion placement" and storage and storage.resolvePlacement then
    -- The storage receipt records the intended cell and carried chests, so
    -- it can settle this action without assuming ownership of the cell.
    local ok,reason=storage.resolvePlacement()
    assert(ok,reason)
    jobs.intent(nil)
    record=jobRecord() or record
  end
  if record.pending and record.pending.kind=="requested chest placement" and storage and storage.resolveRequestedChestPlacement then
    local ok,reason=storage.resolveRequestedChestPlacement(record.pending)
    if not ok then log("requested chest placement held: "..tostring(reason)) end
    record=jobRecord() or record
  end
  if record.pending and record.pending.kind=="pasture placement" then
    local ok,reason=pasture.resolvePlacement(record.pending)
    assert(ok,reason)
    record=jobRecord() or record
  end
  if record.pending and record.pending.kind=='portal placement' then
    local ok,reason=portal.resolvePlacement(record.pending)
    assert(ok,reason);record=jobRecord() or record
  end
  assert(not record.pending, "job has an unconfirmed action; refusing to invent ownership")
  local temporary = {}
  for key, b in pairs(record.temporary) do
    local found = regionBlocks(b.x, b.y, b.z, b.x, b.y, b.z)
    if found == nil then error("could not reconcile temporary blocks") end
    if found[1] and temporaryMatches(b,found[1].block) then temporary[key] = true
    else jobs.forgetTemporary(key) end
  end
  if next(temporary) and not pillarDown(temporary) then error("could not descend owned pillar") end
  for key in pairs(temporary) do
    local b = record.temporary[key]
    if not goTo(b.x + 0.5, b.z + 0.5, 2.5, 200) then error("could not reach owned temporary block") end
    local found = regionBlocks(b.x, b.y, b.z, b.x, b.y, b.z)
    if found == nil then error("could not inspect owned temporary block") end
    if found[1] and temporaryMatches(b,found[1].block) and not removeOwnedTemporary(b) then
      error("could not remove owned temporary block")
    end
    jobs.forgetTemporary(key)
  end
  local pits = {}
  for _, b in pairs(record.excavations) do pits[#pits + 1] = b end
  if not refillPits(pits) then error("could not refill owned excavations") end
  -- Walking during recovery can itself need an owned climbing block. Finish
  -- those records too before a different job replaces the old checkpoint.
  local fresh=jobRecord()
  if fresh and fresh.id==record.id and next(fresh.temporary) then
    assert((depth or 0)<3,"temporary cleanup still needs a supported route")
    jobs.reconcile(fresh,(depth or 0)+1)
  end
end

function reload_ready()
  return not current or jobs.paused
end

function reload_validate()
  local pending=(memory.get("__job") or {}).pending
  if pending and pending.kind=='portal placement' then
    assert(portal and type(portal.resolvePlacement)=='function','the pending portal placement has no compatible handler')
  end
  if pending and pending.kind=="pasture placement" then
    assert(pasture and type(pasture.resolvePlacement)=="function","the pending pasture placement has no compatible handler")
  end
  if pending and pending.kind=="requested chest placement" then
    assert(storage and type(storage.resolveRequestedChestPlacement)=="function",
      "the pending requested chest placement has no compatible handler")
  end
  local receipt=memory.get("__transfer")
  if receipt then
    assert(receipt.schema==1 and type(jobs.transfers[receipt.handler])=="function",
      "the pending container transfer has no compatible handler")
  end
  local placement=memory.get("storage_expansion")
  if placement and placement.phase=="placing" then
    assert(placement.schema==1 and storage and type(storage.resolvePlacement)=="function",
      "the pending storage placement has no compatible handler")
  end
  return true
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
  if pasture then pasture.stopHolding() end
  if survival then survival.active=false; survival.phase=nil end
  current = nil
  jobs.paused = false
  status("")
end

-- Advances the running task by one tick. Calls on_task_done(name, ok, result,
-- payload) when it finishes or fails; payload is the job's saved payload.
function tasks.step()
  if not current or jobs.paused then return end
  local c = current
  -- A hook failure shares the caller's depleted budget. Keep the failed
  -- coroutine and its payload until the NEXT normal tick instead of clearing
  -- current and losing the outcome before on_task_done can persist it.
  -- If the hook also interrupted assignment below, a dead coroutine is the
  -- conservative recovery marker. No budget is renewed here.
  if c.failure or coroutine.status(c.co)=="dead" then
    if survival then survival.active=false;survival.phase=nil end
    local reason=c.failure or "task completion was interrupted"
    log("task failed: "..c.name..": "..tostring(reason))
    if on_task_done then on_task_done(c.name,false,reason,c.payload) end
    if current==c then current=nil;status("") end
    return
  end
  resetBudget(c.co)
  local ok, result = coroutine.resume(c.co)
  if not ok and current==c then
    c.failure=result
    return
  end
  if not ok or coroutine.status(c.co) == "dead" then
    if survival then survival.active=false; survival.phase=nil end
    if current == c then
      current = nil
      status("")
    end
    local success = ok and result ~= false
    if c.job and success then memory.set("__job", nil) end
    log("task " .. (success and "done" or "failed") .. ": " .. c.name ..
      ((not ok) and (": " .. tostring(result)) or ""))
    if on_task_done then on_task_done(c.name, success, result, c.payload) end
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
  if survival and survival.onQuery(id,results) then return end
  queryResults[id] = results
end

-- Inside a task: blocks matching name ("oak_log", "*_log") within radius,
-- nearest first by default, as {x, y, z} tables. Optional observed "x,y,z"
-- cursor resumes the bounded current result set; the query centre stays here.
-- Nil on timeout.
function findBlocks(name, radius, after)
  local id = query.findBlocks(name, radius or 16, after)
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

-- Fresh ordinary carried stacks, retaining exact slots for guarded transfer.
-- Missing metadata is uncertainty, never permission to move a named item.
function ordinaryItems(pattern)
  local seen,reason=inspectInventory()
  if not seen or not seen.items then return nil,reason or "carried inventory is unavailable" end
  local rows,total={},0
  for _,s in ipairs(seen.items) do
    if s.item:match(pattern) then
      if type(s.custom)~="boolean" or type(s.slot)~="number" then return nil,"carried item metadata is unavailable" end
      if not s.custom and s.count>0 then rows[#rows+1]=s;total=total+s.count end
    end
  end
  return rows,total
end

function lookingAt(x, y, z)
  local l = me.look
  return l ~= nil and l.x == x and l.y == y and l.z == z
end

-- Hotbar slot (0-8) holding an item matching pattern, or nil.
function hotbarSlot(pattern)
  for _, s in ipairs(inventory) do
    if s.slot < 9 and s.item:match(pattern) then return s.slot end
  end
  return nil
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

function minecraftPath(x,z,radius,avoid,targetY)
  if not query.path then return nil,"Minecraft pathfinding needs the updated bridge" end
  return worldResult(query.path({x=x,z=z,radius=radius,avoid=avoid,targetY=targetY}))
end

function inspectInventory()
  return worldResult(query.inventory())
end

function inspectSurvival()
  if not query.survival then return nil,"survival observations need the updated native bridge" end
  return worldResult(query.survival())
end

function inspectLivestock()
  if not query.livestock then return nil,"livestock observations need the updated server" end
  return worldResult(query.livestock())
end

function useHeldItem(slot,item)
  if not query.useHeld then return nil,"held item use needs the updated native bridge" end
  return worldResult(query.useHeld({slot=slot,item=item}))
end

function releaseHeldItem()
  if not query.useHeld then return nil,"held item use needs the updated native bridge" end
  return worldResult(query.useHeld({release=true}))
end

function attackHostile(id)
  if not query.attackEntity then return nil,"hostile melee needs the updated native bridge" end
  return worldResult(query.attackEntity(id))
end

function chooseOwnName(name)
  if not query.chooseName then return nil,"name changes need the updated native runtime" end
  return worldResult(query.chooseName(name))
end

function interactBlock(action, x, y, z, details)
  if not query.interact then return nil, "block interaction needs the updated native runtime" end
  if action=="transfer" and storage and storage.invalidateStockSurvey then storage.invalidateStockSurvey() end
  local request = details or {}
  request.action, request.x, request.y, request.z = action, x, y, z
  return worldResult(query.interact(request))
end

-- Inside a task: fixed recipes for an exact item from the server's recipe
-- manager. Candidates ask which observed items each ingredient accepts and
-- what crafting would leave behind.
function lookupRecipe(item, candidates)
  if not query.recipe then return nil, "recipe lookup needs the updated native runtime" end
  if candidates and #candidates > 0 then
    return worldResult(query.recipe({item = item, candidates = candidates}))
  end
  return worldResult(query.recipe({item = item}))
end

-- Inside a task: one batch of an exact crafting recipe, consuming only the
-- allowed carried items.
function craftRecipe(recipe, output, use)
  if not query.craft then return nil, "recipe crafting needs the updated native runtime" end
  return worldResult(query.craft({recipe = recipe, output = output, use = use}))
end

-- Shared goal preparation: a read-only recipe chain over a real or explicitly
-- hypothetical supply ledger. Callers must acquire/verify shortages before
-- executing it; the ledger is never an inventory grant.
goalSkills = goalSkills or {}
function goalSkills.recipePlan(item,needed,available)
  local candidates=crafting.candidates(available)
  local observed,why=lookupRecipe(item,candidates)
  if not observed then return nil,nil,why end
  local plan,why,permanent=crafting.choose(observed,needed,available,item,#candidates>0)
  if not plan then return nil,nil,why,permanent end
  local steps,after=crafting.chain(plan,available,candidates,item)
  return steps,after,not steps and 'missing ingredients for '..crafting.label(item) or nil
end
