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
function goalSkills.cooking(observed,available)
  local selected,input,best
  for _,recipe in ipairs(observed.recipes or {}) do
    if recipe.type=='minecraft:smelting' and recipe.ingredients_complete and recipe.output_count==1 and
        type(recipe.cooking_ticks)=='number' and recipe.cooking_ticks>0 then
      local parts=crafting.ingredients(recipe,true)
      if #parts==1 and not parts[1].unknown then
        for item in pairs(parts[1].accepted) do
          local score=(available[item] or 0)*10+(item:match('^raw_') and 1 or 0)
          if not best or score>best or score==best and item<input then selected,input,best=recipe,item,score end
        end
      end
    end
  end
  return selected,input
end

function goalSkills.recipePlan(item,needed,available)
  local candidates=crafting.candidates(available)
  local observed,why=lookupRecipe(item,candidates)
  if not observed then return nil,nil,why end
  local plan,why,permanent=crafting.choose(observed,needed,available,item,#candidates>0)
  if not plan then return nil,nil,why,permanent end
  local steps,after=crafting.chain(plan,available,candidates,item)
  return steps,after,not steps and 'missing ingredients for '..crafting.label(item) or nil,false,plan
end

-- A bounded geometric outcome, shared by companion and client hosts. Geometry
-- is data from the accepted goal; acquisition and checkpoint publication are
-- host callbacks. Existing blocks are never cleared to make a site fit.
function goalSkills.geometry(spec)
  if type(spec)~='table' then return nil,'missing structure dimensions' end
  local w,h,d=spec.width,spec.height,spec.depth
  for _,v in ipairs({w,h,d}) do if type(v)~='number' or math.tointeger(v)==nil or v<1 then return nil,'invalid structure dimensions' end end
  if not w or not h or not d or w>9 or d>9 or h>5 then return nil,'structure exceeds the bounded building size' end
  if spec.shape=='pyramid' then
    if w~=d or w%2~=1 or h>(w+1)/2 then return nil,'a stepped pyramid needs an odd square base and a fitting height' end
  elseif spec.shape=='platform' then
    if h~=1 then return nil,'a platform is one block high' end
  elseif spec.shape=='wall' then
    if w~=1 and d~=1 then return nil,'a wall needs a one-block thickness' end
  else return nil,'unsupported structure shape' end
  local cells={}
  for y=0,h-1 do
    local inset=spec.shape=='pyramid' and y or 0
    for x=inset,w-1-inset do for z=inset,d-1-inset do cells[#cells+1]={x=x,y=y,z=z} end end
  end
  return cells
end

function goalSkills.plainSlot(item)
  local view,why=inspectInventory()
  if not view then return nil,why end
  local chosen,occupied
  occupied={}
  for _,s in ipairs(view.items or {}) do
    occupied[s.slot]=s
    if s.item==item and s.custom==false and (not chosen or s.slot<chosen.slot) then chosen=s end
  end
  if not chosen then return nil,'need ordinary '..crafting.label(item) end
  if chosen.slot>=9 then
    local target
    for slot=0,8 do if not occupied[slot] then target=slot;break end end
    if not target then for slot=0,8 do if occupied[slot].custom==false then target=slot;break end end end
    if not target then return nil,'the hotbar contains only protected custom items' end
    swapSlots(chosen.slot,target);waitTicks(2)
    view,why=inspectInventory()
    if not view then return nil,why end
    for _,s in ipairs(view.items or {}) do if s.slot==target and s.item==item and s.custom==false then return target end end
    return nil,'the ordinary item swap was not confirmed'
  end
  return chosen.slot
end

local GOAL_GROUND={grass_block=true,dirt=true,coarse_dirt=true,podzol=true,rooted_dirt=true,mycelium=true,moss_block=true,mud=true,
  stone=true,deepslate=true,granite=true,diorite=true,andesite=true,tuff=true}
function goalSkills.structure(request,persist,provide)
  local relative,why=goalSkills.geometry(request.structure)
  if not relative then return false,why end
  local material=request.material
  if type(material)~='string' or not material:match('^[a-z0-9_]+$') then return false,'missing exact building material' end
  local definition,why=lookupRecipe(material)
  if not definition or definition.building_block~=true then return false,why or 'the requested material is not a stable full building block' end
  local function count()
    local seen,why=inspectInventory()
    if not seen then return nil,why end
    local n=0
    for _,s in ipairs(seen.items or {}) do if s.item==material and s.custom==false then n=n+s.count end end
    return n
  end
  if not request.structurePlan then
    local p=request.target or request.origin or me
    local w,h,d=request.structure.width,request.structure.height,request.structure.depth
    local plan
    for _,offset in ipairs({{4,0},{-4,0},{0,4},{0,-4}}) do
      local x,y,z=math.floor(p.x)+offset[1]-math.floor(w/2),math.floor(p.y),math.floor(p.z)+offset[2]-math.floor(d/2)
      local site=Site.new()
      local safe=site:scan(x-1,y-1,z-1,x+w,y+h+1,z+d)
      local protection=mining.protection(site,settlement.get())
      for dx=-1,w do for dz=-1,d do
        local ground=site:get(x+dx,y-1,z+dz)
        local natural=GOAL_GROUND[ground or '']
        if not mining.standable(site,x+dx,y,z+dz) or
            not natural or settlement.protectedBy(protection,{x0=x+dx,x1=x+dx,z0=z+dz,z1=z+dz}) then safe=false end
      end end
      for _,c in ipairs(relative) do if site:get(x+c.x,y+c.y,z+c.z) then safe=false end end
      if safe then
        local cells,spots={},{}
        for _,c in ipairs(relative) do cells[#cells+1]={x=x+c.x,y=y+c.y,z=z+c.z} end
        for dx=-1,w do for dz=-1,d do
          if dx==-1 or dx==w or dz==-1 or dz==d then spots[#spots+1]={x=x+dx+.5,y=y,z=z+dz+.5} end
        end end
        plan={cells=cells,spots=spots,bounds=site.bounds,placed=0};break
      end
      coroutine.yield()
    end
    if not plan then return false,'no nearby empty supported unprotected footprint fits the requested structure' end
    request.structurePlan=plan;persist(request)
  end
  local plan=request.structurePlan
  -- Settle a previously sent placement before fetching more material: an
  -- extra withdrawal would invalidate its before/after custody comparison.
  for _,c in ipairs(plan.cells) do
    if c.before then
      local have=count()
      local seen=inspectBlock(c.x,c.y,c.z)
      if not seen or not have then return false,'the unfinished placement cannot be observed' end
      if seen.block==material and have==c.before-1 then
        c.placed,c.before=true,nil;plan.placed=plan.placed+1;persist(request)
      elseif seen.block=='air' and have==c.before then c.before=nil;persist(request)
      else return false,'the unfinished placement changed; its material receipt is retained' end
    end
  end
  local supplied,why=provide(material,#plan.cells-plan.placed)
  if not supplied then return false,why end
  local site=Site.new()
  if not site:scan(table.unpack(plan.bounds)) then return false,'the building site is unavailable' end
  for _,c in ipairs(plan.cells) do
    if not c.placed then
      local have,why=count()
      if not have then return false,why end
      local seen=inspectBlock(c.x,c.y,c.z)
      if not seen then return false,'the next structure cell is unavailable' end
      if c.before then
        if seen.block==material and have==c.before-1 then
          c.placed,c.before=true,nil;plan.placed=plan.placed+1;persist(request)
        elseif seen.block=='air' and have==c.before then c.before=nil;persist(request)
        else return false,'the unfinished placement changed; its material receipt is retained' end
      end
      if not c.placed then
        if seen.block~='air' then return false,'the planned structure cell is now occupied' end
        local spots={}
        -- Confirmed lower layers can become ordinary one-step walking
        -- supports. Do not assume an unreached ledge or synthesize scaffolds.
        local b=plan.bounds
        for y=b[2]+1,b[5]-1 do
          for x=b[1],b[4] do for z=b[3],b[6] do
            if mining.standable(site,x,y,z) and not bodyOverlaps(x+.5,y,z+.5,c.x,c.y,c.z) and
                placementFrom(site,x+.5,y+1.27,z+.5,c.x,c.y,c.z) then spots[#spots+1]={x=x+.5,y=y,z=z+.5} end
          end end
          coroutine.yield()
        end
        table.sort(spots,function(a,b) return (a.x-me.x)^2+(a.y-me.y)^2+(a.z-me.z)^2<(b.x-me.x)^2+(b.y-me.y)^2+(b.z-me.z)^2 end)
        local reached=false
        for _,s in ipairs(spots) do
          if goTo(s.x,s.z,.2,180,nil,s.y) then reached=true;break end
        end
        if not reached then return false,'no supported reachable placement face for the next structure block' end
        local slot,why=goalSkills.plainSlot(material)
        if not slot then return false,why end
        c.before=count();persist(request)
        local ok=placeAt(site,c.x,c.y,c.z,'^'..material..'$',{slot=slot})
        local observed=inspectBlock(c.x,c.y,c.z)
        local after=count()
        if not ok or not observed or observed.block~=material or after~=c.before-1 then
          return false,'Minecraft has not confirmed the next structure block and its material consumption'
        end
        c.placed,c.before=true,nil;plan.placed=plan.placed+1;persist(request)
        jobs.checkpoint({phase='building requested '..request.structure.shape,placed=plan.placed,total=#plan.cells})
      end
      site:set(c.x,c.y,c.z,material)
    end
  end
  for _,c in ipairs(plan.cells) do
    local observed=inspectBlock(c.x,c.y,c.z)
    if not observed or observed.block~=material then return false,'the finished structure has a missing or changed block' end
  end
  return true
end

-- Extract only visible matching blocks using the existing tool, sight, hazard,
-- path and pickup skills. The host supplies the resource-identity predicate;
-- clients cannot claim to have inspected server-only loot tables.
function goalSkills.extract(request,step,persist,match,prepare)
  step.harvested=step.harvested or 0
  local function plain()
    if not tools.observe() then return nil end
    return mining.plainCount(step.item)
  end
  local function oldDrops()
    if not dropsComplete then return true end
    for _,drop in ipairs(drops) do if drop.item==step.item then return true end end
    return false
  end
  for _=1,step.count+1 do
    if step.harvested>=step.count then return true end
    local active=step.cut
    if not active then
      local selected
      local rejected
      for _,pattern in ipairs(step.patterns or {'*'..step.item..'_ore'}) do
        for _,p in ipairs(findBlocks(pattern,12) or {}) do
          if mining.inDomain(request.origin or request.target,p.x+.5,p.y,p.z+.5) then
            local seen=inspectBlock(p.x,p.y,p.z)
            if seen and match(seen) then
              local why=mining.hazard(seen)
              if not why then
                local prepared,reason=prepare(seen.harvestTools)
                if not prepared then return false,reason end
                local site=Site.new()
                if site:scan(p.x-4,p.y-3,p.z-4,p.x+4,p.y+4,p.z+4) then
                  for i,spot in ipairs(mining.spots(site,p.x,p.y,p.z,settlement.get())) do
                    if i>6 then break end
                    if goTo(spot.x+.5,spot.z+.5,.2,180,nil,spot.y) then
                      local fresh=inspectBlock(p.x,p.y,p.z)
                      if fresh and fresh.block==seen.block and match(fresh) and not mining.hazard(fresh) then
                        selected={x=p.x,y=p.y,z=p.z,block=seen.block,harvest=fresh.harvestTools,aimY=spot.aimY};break
                      end
                    end
                  end
                end
              else rejected=why end
            end
          end
          if selected then break end
        end
        if selected then break end
      end
      if not selected then return false,rejected or 'no visible safely reachable source of '..crafting.label(step.item)..' was found in the received nearby world' end
      if oldDrops() then return false,'existing loose '..crafting.label(step.item)..' makes fresh mining yield ambiguous; no new block was broken' end
      selected.before=plain()
      if selected.before==nil then return false,'ordinary mining inventory metadata is unavailable' end
      local tool=mining.carriedTool(selected.harvest)
      local meta=tool and tools.carried(tool)
      if not meta then return false,'the required mining tool cannot be observed' end
      selected.tool,selected.damage=tool.item,meta.damage
      selected.stage='breaking';step.cut=selected;persist(request);active=selected
    end
    if active.stage=='breaking' then
      local seen=inspectBlock(active.x,active.y,active.z)
      if not seen then return false,'the retained mining block is unavailable' end
      if seen.block==active.block then
        if not match(seen) or mining.hazard(seen) then return false,'the retained mining block is no longer safe' end
        local ok,why=mining.breakBlock(active.x,active.y,active.z,active.block,300,active.harvest,active.aimY,'mining requested resource')
        if not ok then return false,why end
      elseif seen.block~='air' and seen.block~='cave_air' then return false,'the retained mining block changed before its break was confirmed' end
      local view=inspectInventory()
      local worn=false
      for _,s in ipairs(view and view.items or {}) do if s.item==active.tool and s.custom==false and s.damage>active.damage then worn=true end end
      if not worn then return false,'the missing block has no confirmed tool-use receipt; preserving the request without claiming extraction' end
      active.stage='pickup';step.breaks=(step.breaks or 0)+1;persist(request)
    end
    mining.collect(active,{[step.item]=true})
    local after=plain()
    if not after or after<=active.before then return false,'the last mined drop has not reached ordinary inventory; its pickup receipt is retained' end
    step.harvested=step.harvested+after-active.before
    step.cut=nil;persist(request)
    jobs.checkpoint({phase='collecting requested resource',item=step.item,confirmed=step.harvested})
  end
  return step.harvested>=step.count,'the bounded resource attempt did not supply the requested amount'
end

function goalSkills.structureSupplies(request,item,needed,persist,load)
  local ok,why=jobs.resolveTransfer()
  if not ok then return false,why end
  local saved=load(request.id)
  request.materials=saved.materials
  local m=request.materials[item]
  if not tools.observe() then return false,'ordinary building inventory is unavailable' end
  local have=mining.plainCount(item)
  if have==nil then return false,'ordinary building inventory is unknown' end
  local deficit=m.baseline+needed-have
  if deficit<=0 then return true end
  storage.discoverLabels()
  for _,source in ipairs(storage.sources(storage.category(item) or 'stone')) do
    if deficit<=0 then break end
    if eyeDistance(source.x+.5,source.y+.5,source.z+.5)>23 and not approachContainer(source.x,source.y,source.z) then
      return false,'the shared building supplies are unreachable'
    end
    local view,why=inspectBlock(source.x,source.y,source.z)
    if not view or not view.items then return false,why or 'shared building supplies cannot be inspected' end
    for _,s in ipairs(view.items) do
      if deficit>0 and s.item==item and s.custom==false then
        local moved,why=jobs.transfer('goal_structure_supply',source,item,'withdraw',math.min(deficit,s.count),s.slot,
          {id=request.id,before=m.fetched or 0},nil,true)
        request.materials=load(request.id).materials;m=request.materials[item]
        deficit=deficit-moved
        if why or memory.get('__transfer') then return false,why or 'the building supply transfer is still pending' end
      end
    end
  end
  return deficit<=0,deficit>0 and ('need '..deficit..' more ordinary '..crafting.label(item)..' in usable shared storage') or nil
end
