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

-- Spend the enclosing movement allowance on clearing and opening in order.
function clearPathObstruction(deadline)
  local x,y,z=clearableAhead()
  if x then mineAt(x,y,z,math.min(100,deadline-tick)) end
  if tick>=deadline then return false end
  openDoorAhead(deadline)
  return tick<deadline
end

tasks = {}
local current = nil
jobs = {resumers = {}, transfers = {}, paused = false, exactStackTransfer = query.exactReady}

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
  current.jobId = record.id
end

function jobs.plan(plan)
  if not current or not current.job then return end
  local record = jobRecord()
  plan.toolPreparation = plan.toolPreparation or (record.plan or {}).toolPreparation
  plan.trade = plan.trade or (record.plan or {}).trade
  plan.treeScaffold = plan.treeScaffold or (record.plan or {}).treeScaffold
  record.plan = plan
  memory.set("__job", record)
end

-- Tool prerequisites belong to the accepted request, or to the enclosing
-- autonomous job. An interrupted recipe must not release its future inputs.
function jobs.toolPreparation(value,write)
  if not current then return nil end
  local record=current.job and jobRecord()
  local requestId=goalSkills.requestId(record)
  if requestId then
    local requests=memory.get('requests') or {}
    for _,r in ipairs(requests) do
      if r.id==requestId then
        if write then r.toolPreparation=value;memory.set('requests',requests) end
        return 'request:'..r.id,r.toolPreparation,r
      end
    end
    return nil
  end
  if record then
    record.plan=record.plan or {}
    if write then record.plan.toolPreparation=value;memory.set('__job',record) end
    return 'job:'..record.id,record.plan.toolPreparation
  end
  if write then current.toolPreparation=value end
  return 'task',current.toolPreparation
end

function jobs.toolReserved(item,exceptOwner,observed)
  local count,seen=0,{}
  for _,key in ipairs({'__job','background_job'}) do
    local record=goalSkills.reserveState(key,observed)
    if record and record.kind~='request' and not seen[record.id] then
      seen[record.id]=true
      if exceptOwner~='job:'..record.id then
        count=count+((((record.plan or {}).toolPreparation or {}).reserve or {})[item] or 0)
        local trade=(record.plan or {}).trade
        if trade then count=count+math.max((trade.reserve or {})[item] or 0,(trade.funds or {})[item] or 0)+
          ((trade.holding and trade.holding.item==item) and trade.holding.count or 0) end
      end
    end
  end
  if current and not current.job and exceptOwner~='task' then
    count=count+(((current.toolPreparation or {}).reserve or {})[item] or 0)
  end
  return count
end

function jobs.checkpoint(progress)
  if not current or not current.job then return end
  local record = jobRecord()
  if not record then return end
  if progress and not (survival and survival.active) then record.progress = progress; record.phase = progress.phase or record.phase end
  record.position = {x = me.x, y = me.y, z = me.z}
  memory.set("__job", record)
  -- Don't pause during survival work.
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
  local exact=(receipt.payload or {}).exactStack
  if exact and jobs.exactStackTransfer then
    if not waitUntil(jobs.exactStackTransfer,40) then return false,"waiting for the exact food receipt and fresh inventory" end
    receipt=memory.get("__transfer")
  end
  if receipt.retryAt and receipt.retryAt>tick then return false,receipt.error end
  if receipt.schema~=1 or not jobs.transfers[receipt.handler] then return blockedTransfer(receipt,"unsupported container transfer receipt") end
  local pattern="^"..receipt.item.."$"
  local current=countItem(pattern)
  local moved=receipt.confirmed
  if moved==nil then moved=receipt.direction=="deposit" and receipt.beforeHave-current or current-receipt.beforeHave end
  if moved<0 or moved>receipt.count or (receipt.exactMoved and moved~=receipt.exactMoved) then
    return blockedTransfer(receipt,"carried items disagree with the pending transfer")
  end
  if moved>0 and receipt.confirmed==nil then
    local p=receipt.target
    local seen,reason=inspectBlock(p.x,p.y,p.z,exact and (p.storageId or ""))
    if not seen then return blockedTransfer(receipt,reason) end
    if seen.block~="chest" and seen.block~="trapped_chest" and seen.block~="furnace" then
      return blockedTransfer(receipt,"the pending transfer's container has changed")
    end
    local why=jobs.checkRecovery and jobs.checkRecovery(receipt,moved,seen)
    if why then return blockedTransfer(receipt,why) end
    if exact and countItem(pattern)~=current then
      return blockedTransfer(receipt,"carried food changed during reconciliation")
    end
  end
  local confirmed,error=confirmTransfer(receipt,moved)
  if not confirmed then return blockedTransfer(receipt,error) end
  return true,moved
end

function jobs.transfer(handler,target,item,direction,count,slot,payload,fromSlot,requirePlain,verify)
  if count<=0 then return 0 end
  assert(direction=="deposit" or direction=="withdraw","invalid container transfer direction")
  assert(jobs.transfers[handler],"unregistered container transfer handler")
  local resolved,reason=jobs.resolveTransfer()
  if not resolved then return 0,reason end
  if not approachContainer(target.x,target.y,target.z) then return 0,"cannot reach storage" end
  if verify then
    local ok,why=verify()
    if not ok then return 0,why end
  end
  local receipt={schema=1,handler=handler,target=target,item=item,direction=direction,
    count=math.min(64,count),slot=slot,fromSlot=fromSlot,requirePlain=requirePlain,payload=payload or {},
    beforeHave=payload and payload.beforeHave or countItem("^"..item.."$")}
  receipt.exactMoved=receipt.payload.exactStack and false
  memory.set("__transfer",receipt)
  jobs.intent({kind="container transfer"})
  local result,error=interactBlock("transfer",target.x,target.y,target.z,
    {item=item,direction=direction,count=receipt.count,slot=slot,fromSlot=fromSlot,requirePlain=requirePlain,exactStack=payload and payload.exactStack})
  if not result then
    local ok,moved=jobs.resolveTransfer()
    if not ok then return 0,moved end
    if moved>0 then return moved end
    return 0,error
  end
  if receipt.payload.exactStack then receipt=memory.get("__transfer") end
  local confirmed,error=confirmTransfer(receipt,result.moved)
  if not confirmed then
    blockedTransfer(receipt,error)
    return 0,error
  end
  if not receipt.payload.exactStack and direction=="deposit" and storage and storage.afterDeposit then storage.afterDeposit(target,result.moved) end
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

function jobs.removeOwnedTemporary(b,strict,beforeSwing)
  local function remove()
    local found=regionBlocks(b.x,b.y,b.z,b.x,b.y,b.z)
    if not found then return false end
    if strict and found[1] and found[1].block~=b.block then return true end
    if not found[1] or not temporaryMatches(b,found[1].block) then return true end
    local aim=strict and {x=b.x+.5,y=b.y+.5,z=b.z+.5} or nil
    return eyeDistance(b.x+0.5,b.y+0.5,b.z+0.5)<=REACH and
      mineAt(b.x,b.y,b.z,200,strict and found[1].block or nil,nil,aim,beforeSwing)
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
  if (record.plan or {}).treeScaffold then
    local ok,reason=treeHarvest.cleanScaffold()
    assert(ok,reason)
    record=jobRecord()
  end
  if (record.plan or {}).trade then
    local ok,reason=trading.reconcile(record,current and current.jobId~=record.id)
    assert(ok,reason);record=jobRecord() or record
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
    if found[1] and temporaryMatches(b,found[1].block) and not jobs.removeOwnedTemporary(b) then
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
  if pending and pending.kind=='villager trade' then
    assert(trading and type(trading.reconcile)=='function','the pending trade has no compatible handler')
  end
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
    local ended=jobRecord()
    if c.job and not success and ended and ended.id==c.jobId and ended.kind=='trade' then
      local s=(ended.plan or {}).trade
      -- Retire a cancelled, fully settled trade without reporting goal success.
      if s and s.cancelled and s.complete and s.stored==s.acquired and not s.pending and
          (not s.holding or s.holding.count==0) and not ended.pending and not memory.get('__transfer') then memory.set('__job',nil) end
    end
    log("task " .. (success and "done" or "failed") .. ": " .. c.name ..
      ((not ok) and (": " .. tostring(result)) or ""))
    if on_task_done then on_task_done(c.name, success, result, c.payload) end
  end
end

-- The isolated program gets a receipt for each call. Only these trusted
-- routines can inspect Minecraft or turn a validated call into an action.
function remoteRuntime(runRequest, loadRequest)
  local key = "__remote_batch"
  local function save(batch) memory.set(key, batch) end

  local function wood(step, batch)
    if not batch.request then
      local id = (memory.get("request_sequence") or 0) + 1
      memory.set("request_sequence", id)
      memory.set("requests", {{id=id, kind="wood", status="queued", exactWood=step}})
      batch.request = id
      save(batch)
    end
    runRequest({id=batch.request})
    local request = assert(loadRequest(batch.request))
    local count = ((request.wood or {}).stored or {})[step.item] or 0
    return {skill=step.skill, item=step.item, count=count, destination="wood",
      ok=request.status=="done" and count==step.count, reason=request.error}
  end

  local function walk(step)
    local inRange = distanceTo(step.x, step.z)<=24 and math.abs(me.y-step.y)<=12
    local reached = inRange and goTo(step.x, step.z, 0.7, 600, nil, step.y)
    local arrived = reached and me.onGround and distanceTo(step.x, step.z)<=0.7 and math.abs(me.y-step.y)<=0.6
    return {skill=step.skill, ok=not not arrived,
      reason=(not arrived) and (inRange and "no safe walking route to the requested position" or "walking leg exceeds the local range") or nil}
  end

  local function observe()
    local known=not not tools.observe()
    local view={skill="observe",ok=true,onGround=me.onGround,health=me.health,inventoryKnown=known,
      position={x=me.x,y=me.y,z=me.z},look=me.look}
    if known then
      view.inventory={}
      for _,stack in ipairs(inventory) do
        local meta=tools.carried(stack)
        view.inventory[#view.inventory+1]={item=stack.item,count=stack.count,slot=stack.slot,custom=meta and meta.custom}
      end
    end
    return view
  end

  local function execute(step,batch)
    jobs.checkpoint({phase=step.skill})
    if step.skill=="gather_wood" then return wood(step,batch) end
    local work=({craft=goalSkills.remoteCraft,mine=goalSkills.remoteMine,build_structure=goalSkills.remoteStructure})[step.skill]
    if work then return work(step,batch,runRequest,loadRequest,save) end
    if step.skill=="walk_to" then return walk(step) end
    if step.skill=="observe" then return observe() end
    if step.skill=="say" then
      -- Mark intent before the side effect. A restored intent never resends.
      if batch.speaking then return {skill="say",ok=false,reason="chat delivery was not confirmed"} end
      batch.speaking=true;save(batch)
      local sent=remoteSay(step.text,batch.event and batch.event.recipient,batch.event~=nil)
      return {skill="say",ok=not not sent,reason=not sent and "chat is rate limited or unavailable" or nil}
    end
    error("unrecognized remote skill")
  end

  jobs.register("remote", function(payload)
    local batch = assert(memory.get(key))
    assert(batch.id==payload.id)
    if batch.cancel then return true end
    -- Keep older admitted plans resumable across a policy reload.
    while batch.steps and batch.next<=#batch.steps do
      local receipt=batch.results[batch.next] or execute(batch.steps[batch.next],batch)
      batch.results[batch.next]=receipt
      if not receipt.ok then batch.blocked=receipt.reason or "the requested outcome was not confirmed";save(batch);return true end
      batch.next=batch.next+1
      batch.request,batch.speaking=nil,nil
      save(batch)
      memory.set("requests", nil)
    end
    while batch.code do
      local pending=batch.pending or remoteNext(batch.code,batch.history)
      if pending.done then
        batch.blocked=pending.reason~="" and pending.reason or nil
        save(batch)
        return true
      end
      batch.pending=pending;save(batch)
      local receipt=execute(pending.step,batch)
      batch.history[#batch.history+1]={call=pending.call,receipt=receipt}
      batch.pending,batch.speaking=nil,nil
      if batch.keepRequest or jobRecord().pending or memory.get("__transfer") or forestry.pendingCut() then
        batch.blocked=receipt.reason or "retained physical custody must be settled before continuing"
        save(batch)
        return true
      end
      batch.request=nil;save(batch)
      memory.set("requests",nil)
      coroutine.yield()
    end
    return true
  end)

  function remoteFinished(ok, result, payload)
    local batch = memory.get(key)
    if not batch or batch.id~=payload.id then return end
    if batch.request then
      local request=loadRequest(batch.request)
      local step=batch.pending and batch.pending.step or batch.steps and batch.steps[batch.next]
      if request and step and not batch.results[batch.next] then
        batch.results[batch.next]=goalSkills.remotePartial(step,request)
      end
    end
    if not ok then
      batch.state, batch.blocked="blocked", tostring(result):sub(1,400)
    elseif batch.cancel then
      batch.state="cancelled"
      if forestry.pendingCut() then batch.blocked="an unfinished tree is retained for operator recovery" end
    else
      batch.state=batch.blocked and "blocked" or "done"
    end
    if not batch.keepRequest and not jobRecord() and not memory.get("__transfer") then memory.set("requests",nil) end
    batch.event=nil
    save(batch)
  end

  function remoteUpdate(lease)
    local batch = memory.get(key)
    if not batch or batch.lease~=lease or batch.state~="running" then return end
    survival.poll()
    local cancel = batch.cancel or tick>=batch.deadline
    if cancel and not batch.cleaning then
      tasks.cancel()
      batch.cancel, batch.cleaning = true, true
      save(batch)
    end
    if not tasks.current() then jobs.start("remote",{id=batch.id}) end
    tasks.step()
  end

  function remoteControl(op, lease, payload)
    local batch = memory.get(key)
    if op=="submit" then
      if (batch and batch.state=="running") or tasks.current() or jobRecord() or memory.get("__transfer") or
          memory.get("background_job") or forestry.pendingCut() or #(memory.get("requests") or {})>0 then
        return {error="this bot has retained work or custody; resolve it before starting another job"}
      end
      batch={id=payload.id,lease=lease,code=payload.code,pending=payload.pending,steps=payload.steps,history={},event=payload.event,
        next=1,results={},state="running",deadline=tick+12000}
      save(batch)
    elseif not batch or batch.id~=payload.id or batch.lease~=lease then
      return {error="this job has no active execution checkpoint"}
    elseif op=="cancel" and batch.state=="running" then
      batch.cancel=true
      save(batch)
    end
    local results={}
    for _,entry in ipairs(batch.history or {}) do results[#results+1]=entry.receipt end
    for _,receipt in ipairs(batch.results) do results[#results+1]=receipt end
    return {id=batch.id,state=batch.state,results=results,reason=batch.blocked}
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

local queryResults = {}

function on_query(id, results)
  if survival and survival.onQuery(id,results) then return end
  queryResults[id] = results
end

local function awaitQuery(id,exact)
  if exact then return waitUntil(exact,40) and exact(id) or nil end
  if not waitUntil(function() return queryResults[id]~=nil end,40) then return nil end
  local result=queryResults[id]
  queryResults[id]=nil
  return result
end

-- Nearest matching blocks; an observed "x,y,z" cursor continues the same search.
function findBlocks(name, radius, after)
  return awaitQuery(query.findBlocks(name, radius or 16, after)) or nil
end

-- Survey bounded pages; failure leaves the result unknown.
function findBlockBatch(name,radius,limit)
  limit=math.floor(math.max(0,math.min(64,limit or 16)))
  local found,seen,after={},{},nil
  for _=1,math.ceil(limit/16) do
    local page=findBlocks(name,radius,after)
    if not page then return nil end
    for _,p in ipairs(page) do
      local key=p.x..","..p.y..","..p.z
      if seen[key] then return found end
      seen[key]=true;found[#found+1]=p;after=key
      if #found>=limit then return found end
    end
    if #page<16 then return found end
  end
  return found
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

-- Resolve the next forestry action against the actual game ray. Another
-- authorized log in this tree can be a better first cut than the preferred
-- block. Keep the aim point that produced the hit, including when it was
-- aimed through that log toward another. Never accept a foreign log by name.
treeHarvest = {}

function treeHarvest.emptyHotbarSlot(stacks)
  if type(stacks)~="table" then return nil end
  local occupied={}
  for _,stack in ipairs(stacks) do
    if type(stack.slot)~="number" then return nil end
    occupied[stack.slot]=true
  end
  for slot=0,8 do if not occupied[slot] then return slot end end
end

local function handClear(slot)
  if me.slot~=slot then return false end
  for _,stack in ipairs(inventory) do if stack.slot==slot then return false end end
  return true
end

local HAND_CHANGED="the selected hand did not stay empty"
local function holdTreeHand(ownedSupport)
  local seen,why=inspectInventory()
  if not seen then return nil,why end
  local slot=treeHarvest.emptyHotbarSlot(seen.items)
  if not slot then return nil,"need an empty hotbar slot to cut this tree by hand" end
  selectSlot(slot);waitTicks(1)
  if not handClear(slot) then return nil,HAND_CHANGED end
  return function(x,y,z)
    if not handClear(slot) then return false,HAND_CHANGED end
    if not me.onGround or (not ownedSupport and x==math.floor(me.x) and z==math.floor(me.z) and y<me.y) or
        settlement.protected({x0=x,x1=x,z0=z,z1=z}) then
      return false,"the observed hand-cut position or tree cell is no longer safe"
    end
    return true
  end
end

-- A rooted trunk is a single column or a complete 2x2 footprint. A reader
-- returns air for an observed empty cell and nil for an unobserved cell.
function treeHarvest.roots(x,y,z,item,read)
  local near={}
  for dx=-1,1 do for dz=-1,1 do
    if dx~=0 or dz~=0 then
      local block=read(x+dx,y,z+dz)
      if not block then return nil,'The neighbouring trunk cells could not be observed.' end
      if block==item then near[#near+1]={dx,dz}
      elseif block:match('_log$') then return nil,'neighbouring logs look built' end
    end
  end end
  if #near==0 then return {{x=x,y=y,z=z}} end
  if #near~=3 then return nil,'neighbouring logs look built' end
  local sx,sz=0,0
  for _,cell in ipairs(near) do sx,sz=sx+cell[1],sz+cell[2] end
  if math.abs(sx)~=2 or math.abs(sz)~=2 then return nil,'neighbouring logs look built' end
  local x0,z0=math.min(x,x+sx//2),math.min(z,z+sz//2)
  return {{x=x0,y=y,z=z0},{x=x0+1,y=y,z=z0},{x=x0,y=y,z=z0+1},{x=x0+1,y=y,z=z0+1}}
end

function treeHarvest.nearRoots(tree,x,z,radius)
  if not tree.cells then return math.abs(x-tree.x)<=radius and math.abs(z-tree.z)<=radius end
  for _,root in ipairs(tree.cells) do
    if math.abs(x-root.x)<=radius and math.abs(z-root.z)<=radius then return true end
  end
  return false
end

function treeHarvest.aim(target, accepts)
  for _, height in ipairs({.5,.15,.85}) do
    local point = {x=target.x+.5,y=target.y+height,z=target.z+.5}
    lookAt(point.x,point.y,point.z)
    coroutine.yield()
    local hit=me.look
    if hit and accepts(hit) then return hit,point end
  end
end

function treeHarvest.crownLeaf(tree,item,hit)
  local top=tree.top or tree.y+(tree.height or tree.logs or 1)-1
  return hit.block==item:gsub('_log$','_leaves') and treeHarvest.nearRoots(tree,hit.x,hit.z,3) and hit.y>=tree.y+2 and hit.y<=top+2
end

function treeHarvest.trunkLog(tree,item,hit)
  local top=tree.top or tree.y+(tree.height or tree.logs or 1)-1
  if hit.block~=item or hit.y<tree.y or hit.y>top then return false end
  if not tree.cells then return hit.x==tree.x and hit.z==tree.z end
  for _,root in ipairs(tree.cells) do
    if hit.x==root.x and hit.z==root.z and hit.y<=(root.top or top) then return true end
  end
  return false
end

-- Prepare an exact cut while leaving the action receipt to the calling host.
-- A leaf only becomes a cut target when it actually blocks this trunk's ray.
function treeHarvest.cutRay(tree,item,target,beforeSwing)
  for _=1,7 do
    local hit,aim=treeHarvest.aim(target,function(candidate)
      return treeHarvest.trunkLog(tree,item,candidate) or treeHarvest.crownLeaf(tree,item,candidate)
    end)
    if not hit or hit.block==item then return hit,aim end
    local ok,why=mineAt(hit.x,hit.y,hit.z,100,hit.block,nil,aim,beforeSwing)
    if not ok then return nil,nil,why or 'The leaves in front of this trunk could not be cleared.' end
  end
  return nil,nil,'The leaves in front of this trunk could not be cleared.'
end

local function cutCompanionTree(tree,target)
  local item=tree.species.."_log"
  local beforeSwing,why
  if tree.hand then
    beforeSwing,why=holdTreeHand()
    if not beforeSwing then return false,why end
  end
  local hit,aim,blocked=treeHarvest.cutRay(tree,item,target,beforeSwing)
  if not hit then return false,blocked end
  return mineAt(hit.x,hit.y,hit.z,240,item,nil,aim,beforeSwing)
end

function treeHarvest.companionCut(tree,target)
  local ok,why=cutCompanionTree(tree,target)
  -- A pickup can fill the selected slot while aiming. Reobserve the hand
  -- and ray once; neither the occupied slot nor a stale ray may swing.
  if not ok and why==HAND_CHANGED then return cutCompanionTree(tree,target) end
  return ok,why
end

-- Consider the reached feet first, then nearby dry standing cells. The caller
-- still walks to a candidate and verifies the live ray before editing a block.
function treeHarvest.stands(tree, from)
  local x,z=tree.x,tree.z
  local y=math.floor(from.y+.05)
  local site=Site.new()
  if not site:scan(x-3,y-5,z-3,x+3,y+5,z+3) then return {} end
  local spots={}
  for dx=-2,2 do for dz=-2,2 do for dy=-3,3 do
    local sx,sy,sz=x+dx,y+dy,z+dz
    if not treeHarvest.nearRoots(tree,sx,sz,0) and mining.standable(site,sx,sy,sz) then
      spots[#spots+1]={x=sx+.5,y=sy,z=sz+.5,
        score=(sx+.5-from.x)^2+(sy-from.y)^2+(sz+.5-from.z)^2}
    end
  end end end
  table.sort(spots,function(a,b) return a.score<b.score end)
  return spots
end

-- A recipe hand cut must start within supported reach of the whole trunk.
-- Use the shared standing cells to avoid starting a cut that needs excavation
-- or emergency scaffolding partway through.
function treeHarvest.approachByHand(tree)
  local function reaches(feet)
    for _,root in ipairs(tree.cells) do
      local horizontal=(root.x+.5-feet.x)^2+(root.z+.5-feet.z)^2
      for _,dy in ipairs({0,tree.height-1}) do
        local vertical=tree.y+dy+.5-feet.y-EYE_HEIGHT
        if horizontal+vertical^2>(REACH-.2)^2 then return false end
      end
    end
    return true
  end
  for _,spot in ipairs(treeHarvest.stands(tree,me)) do
    if reaches(spot) then
      if goTo(spot.x,spot.z,.2,600,nil,spot.y) and me.onGround and reaches(me) then return true end
      break
    end
  end
  return false,"there is no reachable supported position to cut the whole trunk by hand"
end

function treeHarvest.lift(tree,feet,top,maxLift)
  for height=0,maxLift do
    local dx,dz=tree.x+.5-feet.x,tree.z+.5-feet.z
    local dy=top+.5-feet.y-EYE_HEIGHT-height
    if dx*dx+dy*dy+dz*dz<=(REACH-.2)^2 then return height end
  end
end

treeHarvest.maxLift=4
local SCAFFOLD_SOIL={dirt=true,grass_block=true,coarse_dirt=true,rooted_dirt=true,podzol=true,mycelium=true}

local function scaffoldCellAllowed(x,y,z)
  if settlement.protected({x0=x,x1=x,z0=z,z1=z}) then return false end
  for _,p in ipairs(players or {}) do
    if (p.x-x-.5)^2+(p.z-z-.5)^2<1 and math.abs(p.y-y)<2 then return false end
  end
  return true
end

local function scaffoldKey(p) return p.x..','..p.y..','..p.z end

local function saveScaffold(work,pending)
  local job=assert(jobRecord())
  job.plan.treeScaffold=work
  job.pending=pending
  memory.set('__job',job)
end

local function dirtCount()
  if tools.observe() then return crafting.plainCount('dirt') end
end

local function dirtSpare(work,count)
  return count-math.max(work.retain,storage.requestedOutstanding('dirt',true),storage.workshopReserved('dirt'))
end

-- These receipts describe individual edits. A changed or unreadable block
-- cannot turn into an owned placement, restored cut, or reusable dirt.
local function settleScaffold(work)
  local p=jobRecord().pending
  if not p then return true end
  local seen=inspectBlock(p.x,p.y,p.z)
  if not seen then return false,'the pending tree scaffold cell cannot be observed' end
  local key=scaffoldKey(p)
  if p.kind=='tree soil borrow' then
    if seen.block=='air' then work.borrowed[key]=p
    elseif seen.block~='dirt' then return false,'the borrowed soil cell changed during the cut' end
  elseif p.kind=='tree dirt placement' or p.kind=='tree soil return' then
    local n=dirtCount()
    if seen.block=='dirt' and n==p.before-1 then
      if p.kind=='tree dirt placement' then work.owned[key]=p else work.borrowed[key]=nil end
    elseif seen.block~='air' or n~=p.before then
      return false,'the dirt edit disagrees with its recorded cell or carried count'
    end
  else
    return false,'another action is unsettled beside the tree scaffold'
  end
  saveScaffold(work)
  return true
end

local function clearScaffoldShaft(x,y,z,height,log)
  local site=Site.new()
  if not site:scan(x-1,y,z-1,x+1,y+height,z+1) then return false end
  for dy=0,height do
    if site:get(x,y+dy,z) then return false end
    for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
      local block=site:get(x+d[1],y+dy,z+d[2])
      if block and not SCAFFOLD_SOIL[block] and block~='stone' and block~='deepslate' and block~=log then return false end
    end
  end
  return true
end

local function scaffoldStand(stand,lift,log)
  local x,y,z=math.floor(stand.x),stand.y,math.floor(stand.z)
  if not scaffoldCellAllowed(x,y,z) then return false end
  local support=inspectBlock(x,y-1,z)
  if not support or not SCAFFOLD_SOIL[support.block] or support.fluidAdjacent~=false or support.fallingAbove then return false end
  return clearScaffoldShaft(x,y,z,lift+2,log) and support.block
end

local function soilMound(tree,p)
  if treeHarvest.nearRoots(tree,p.x,p.z,1) or not scaffoldCellAllowed(p.x,p.y,p.z) or
      (math.floor(me.x)==p.x and math.floor(me.z)==p.z) then return false end
  local seen=inspectBlock(p.x,p.y,p.z)
  local top=inspectBlock(p.x,p.y+1,p.z)
  local support=inspectBlock(p.x,p.y-1,p.z)
  return seen and seen.block=='dirt' and seen.visible==true and seen.requiresTool==false and not mining.hazard(seen) and
    top and top.block=='air' and support and support.fluidAdjacent==false and
    (SCAFFOLD_SOIL[support.block] or support.block=='stone' or support.block=='deepslate')
end

local function borrowScaffoldSoil(tree,work)
  local p=work.stand
  local found=regionBlocks(math.floor(p.x)-3,p.y,math.floor(p.z)-3,math.floor(p.x)+3,p.y,math.floor(p.z)+3)
  if not found then return false,'nearby soil cannot be observed' end
  table.sort(found,function(a,b) return distanceTo(a.x+.5,a.z+.5)<distanceTo(b.x+.5,b.z+.5) end)
  for _,cell in ipairs(found) do
    local n=dirtCount()
    if not n then return false,'ordinary dirt inventory cannot be observed' end
    if dirtSpare(work,n)>=work.lift then return true end
    if cell.block=='dirt' and #work.mounds<work.lift and soilMound(tree,cell) and
        eyeDistance(cell.x+.5,cell.y+.5,cell.z+.5)<=REACH then
      if dropsComplete~=true then return false,'the loose items near the soil cannot be verified' end
      local aim={x=cell.x+.5,y=cell.y+.5,z=cell.z+.5}
      for _,drop in ipairs(drops) do
        if drop.item=='dirt' and (drop.x-aim.x)^2+(drop.z-aim.z)^2<=9 then
          return false,'loose dirt near the proposed cut cannot be distinguished from borrowed soil'
        end
      end
      local guard,why=holdTreeHand()
      if not guard then return false,why end
      local action={kind='tree soil borrow',x=cell.x,y=cell.y,z=cell.z,block='dirt'}
      work.mounds[#work.mounds+1]=scaffoldKey(action)
      saveScaffold(work,action)
      local cut,blocked=mineAt(cell.x,cell.y,cell.z,120,'dirt',nil,aim,function(x,y,z)
        if not scaffoldCellAllowed(x,y,z) then return false,'the prospective soil cut is now protected or occupied' end
        return guard(x,y,z)
      end)
      local settled,reason=settleScaffold(work)
      if not settled then return false,reason end
      if not cut then return false,blocked or 'the selected exposed dirt did not break safely' end
      collectDrops(3,100,{dirt=true},aim)
      if dirtCount()~=n+1 then return false,'the exact borrowed dirt drop was not confirmed in carried stock' end
      jobs.checkpoint({phase='borrowing dirt beside the selected tree'})
    end
  end
  local n=dirtCount()
  if n and dirtSpare(work,n)>=work.lift then return true end
  return false,'there is not enough ordinary unreserved dirt or safely borrowable exposed soil for this crown'
end

function treeHarvest.prepareScaffold(tree)
  local record=jobRecord()
  local id=record and record.kind=='request' and record.payload.id
  local prefix=id and ('request:'..id..':craft-timber:')
  if not prefix or type(tree.pass)~='string' or tree.pass:sub(1,#prefix)~=prefix or record.pending then
    return nil,'the retained hand cut needs its own active request to place a scaffold'
  end
  local deadline=tick+600
  -- Prefer a short walk and the least lift. Every candidate keeps the crown
  -- within the same bound as the client adapter.
  local candidates={}
  for _,stand in ipairs(treeHarvest.stands(tree,me)) do
    local lift=0
    for _,root in ipairs(tree.cells) do
      local need=treeHarvest.lift(root,stand,tree.y+tree.height-1,treeHarvest.maxLift)
      if not need then lift=nil;break end
      lift=math.max(lift,need)
    end
    if lift and lift>0 and math.abs(stand.y-tree.y)<=1 then
      candidates[#candidates+1]={stand=stand,lift=lift}
    end
  end
  table.sort(candidates,function(a,b)
    return a.lift<b.lift or (a.lift==b.lift and a.stand.score<b.stand.score)
  end)
  for _,candidate in ipairs(candidates) do
    local p,lift=candidate.stand,candidate.lift
    local log=tree.species..'_log'
    if tick>=deadline then break end
    local ground=scaffoldStand(p,lift,log)
    if ground and goTo(p.x,p.z,.2,deadline-tick,nil,p.y) and me.onGround and math.abs(me.y-p.y)<.05 then
      local n=dirtCount()
      if not n then return nil,'ordinary dirt inventory cannot be observed' end
      local work={stand=p,lift=lift,log=log,ground=ground,owned={},borrowed={},mounds={},
        retain=math.min(n,storage.reserved('dirt'))}
      saveScaffold(work)
      if dirtSpare(work,n)<lift then
        local ok,why=borrowScaffoldSoil(tree,work)
        if not ok then return nil,why end
      end
      if not goTo(p.x,p.z,.2,180,nil,p.y) or not me.onGround or math.abs(me.y-p.y)>.05 or scaffoldStand(p,lift,log)~=ground then
        return nil,'the retained scaffold approach or its ground changed'
      end
      return work
    end
  end
  return nil,'no reachable dry natural soil column has room for a bounded dirt pillar beside this tree'
end

local function ordinaryDirtSlot(slot)
  for _,s in ipairs(inventory) do
    if s.slot==slot and s.item=='dirt' then
      local meta=tools.carried(s)
      return meta and meta.custom==false
    end
  end
end

function treeHarvest.raiseScaffold(work)
  local p=work.stand
  local x,z=math.floor(p.x),math.floor(p.z)
  for y=p.y,p.y+work.lift-1 do
    if not clearScaffoldShaft(x,y,z,3,work.log) then
      return false,'the next pillar cell is no longer clear and dry'
    end
    local slot,why=goalSkills.plainSlot('dirt')
    local n=slot and dirtCount()
    if not n or dirtSpare(work,n)<1 then return false,why or 'the dirt for this pillar is no longer available' end
    local placed=pillarStep('^dirt$',slot,function(intent)
      local hit=me.look
      local count=crafting.plainCount('dirt')
      local live=blocks.name(x-math.floor(me.x),y-math.floor(me.y),z-math.floor(me.z))
      local support=y==p.y and work.ground or work.owned[x..','..(y-1)..','..z] and 'dirt'
      if intent.x~=x or intent.y~=y or intent.z~=z or not hit or hit.x~=x or hit.y~=y-1 or hit.z~=z or hit.face~=1 or
          hit.block~=support or live~='air' or not scaffoldCellAllowed(x,y,z) or not count or count~=n or
          dirtSpare(work,count)<1 or not ordinaryDirtSlot(slot) then return false end
      intent.kind='tree dirt placement';intent.before=n;saveScaffold(work,intent)
      return true
    end)
    local ok,blocked=settleScaffold(work)
    if not ok then return false,blocked end
    if not placed or not work.owned[x..','..y..','..z] then return false,'the next dirt placement was not confirmed' end
    jobs.checkpoint({phase='climbing the owned tree scaffold'})
  end
  return true
end

function treeHarvest.cleanScaffold()
  local record=jobRecord()
  local work=record and (record.plan or {}).treeScaffold
  if not work then return true end
  local ok,why=settleScaffold(work)
  if not ok then return false,why end
  local top={}
  for key,p in pairs(work.owned) do
    local seen=inspectBlock(p.x,p.y,p.z)
    if not seen or (seen.block~='air' and seen.block~='dirt') then
      return false,'an owned pillar cell cannot be verified; it was left untouched'
    end
    if seen.block=='air' then work.owned[key]=nil
    else top[#top+1]={key=key,cell=p} end
  end
  saveScaffold(work)
  if next(work.owned) then
    local function removed(key) work.owned[key]=nil;saveScaffold(work) end
    local ok,why=pillarDown(work.owned,removed,function() return holdTreeHand(true) end)
    if not ok then return false,why or 'cannot descend the retained tree pillar safely' end
    table.sort(top,function(a,b) return a.cell.y>b.cell.y end)
    for _,entry in ipairs(top) do
      if work.owned[entry.key] then
        local cut,blocked=holdTreeHand(true)
        if not cut then return false,blocked end
        if not jobs.removeOwnedTemporary(entry.cell,true,cut) then return false,'cannot reach the remaining owned dirt' end
        removed(entry.key)
      end
    end
  end
  if #work.mounds>0 then collectDrops(4,140,{dirt=true},work.stand) end
  for key,p in pairs(work.borrowed) do
    local seen=inspectBlock(p.x,p.y,p.z)
    if not seen or (seen.block~='air' and seen.block~='dirt') then return false,'the borrowed soil cell changed before restoration' end
    if seen.block=='air' then
      local slot,blocked=goalSkills.plainSlot('dirt')
      local n=slot and dirtCount()
      if not n or dirtSpare(work,n)<1 then return false,blocked or 'the borrowed soil still needs its recovered ordinary dirt' end
      local site=Site.new()
      if not site:scan(p.x-2,p.y-1,p.z-2,p.x+2,p.y+2,p.z+2) then return false,'cannot survey the borrowed soil cell' end
      saveScaffold(work,{kind='tree soil return',x=p.x,y=p.y,z=p.z,before=n})
      placeAt(site,p.x,p.y,p.z,'^dirt$',{slot=slot,belowOnly=true,verify=function()
        local current=inspectBlock(p.x,p.y,p.z)
        local count=dirtCount()
        return current and current.block=='air' and scaffoldCellAllowed(p.x,p.y,p.z) and
          count==n and dirtSpare(work,count)>0 and ordinaryDirtSlot(slot)
      end})
      ok,why=settleScaffold(work)
      if not ok then return false,why end
      if work.borrowed[key] then return false,'the borrowed soil placement was not confirmed' end
    else work.borrowed[key]=nil;saveScaffold(work) end
  end
  saveScaffold(nil)
  return true
end

-- Vanilla ItemEntity collision width is 0.25 blocks. A log resting with
-- its center above air can still overlap a leaf in the next column.
function treeHarvest.dropFootprint(x,z)
  local cells={}
  for bx=math.floor(x-.125),math.floor(x+.125) do
    for bz=math.floor(z-.125),math.floor(z+.125) do
      cells[#cells+1]={x=bx,z=bz}
    end
  end
  return cells
end

-- Hotbar slot (0-8) holding an item matching pattern, or nil.
function hotbarSlot(pattern)
  for _, s in ipairs(inventory) do
    if s.slot < 9 and s.item:match(pattern) then return s.slot end
  end
  return nil
end

function regionBlocks(x1, y1, z1, x2, y2, z2)
  return awaitQuery(query.region(x1, y1, z1, x2, y2, z2)) or nil
end

local function worldResult(id,exact)
  local result=awaitQuery(id,exact)
  if result==nil then return nil,"world request timed out" end
  if type(result) ~= "table" or result.ok == nil then return nil, "world interaction needs the updated Java bridge" end
  if not result.ok then return nil, result.error or "world interaction failed" end
  return result
end

function inspectBlock(x,y,z,id)
  if not query.inspect then return nil,"block inspection unavailable" end
  return worldResult(query.inspect(x,y,z,id))
end

function minecraftPath(x,z,radius,avoid,targetY,avoidSupport)
  if not query.path then return nil,"Minecraft pathfinding needs the updated bridge" end
  return worldResult(query.path({x=x,z=z,radius=radius,avoid=avoid,targetY=targetY,avoidSupport=avoidSupport}))
end

function inspectInventory()
  return worldResult(query.inventory())
end

local function sameTableCell(a,b)
  return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end

-- An unreadable table is still a navigation hint. A confirmed replacement
-- invalidates only the matching remembered cell.
local function observeCraftingTable(t)
  local seen=inspectBlock(t.x,t.y,t.z)
  if not seen then return nil end
  if seen.block=="crafting_table" then return true end
  if sameTableCell(memory.get("crafting_table"),t) then memory.set("crafting_table",nil) end
  return false
end

function findCraftingTable()
  local remembered=memory.get("crafting_table")
  local observed
  if remembered then
    observed=observeCraftingTable(remembered)
    if observed then return remembered end
  end
  local found=findBlocks("crafting_table",24)
  if found and found[1] then
    local t={x=found[1].x,y=found[1].y,z=found[1].z}
    memory.set("crafting_table",t)
    return t
  end
  if observed==nil then return remembered end
end

-- Arrival alone does not establish that the table survived the approach.
-- Try other observed stations through the same existing walking bounds.
function approachCraftingTable(preferred,travelBudget)
  local function reach(t)
    if not t or observeCraftingTable(t)==false then return nil end
    if not approachBuilding(t.x,t.z) or not goTo(t.x+.5,t.z+.5,2.5,travelBudget and travelBudget(t),nil,t.y) then return nil end
    if not observeCraftingTable(t) then return nil end
    memory.set("crafting_table",t)
    return t
  end
  local reached=reach(preferred)
  if reached then return reached end
  for _,t in ipairs(findBlocks("crafting_table",24) or {}) do
    if not sameTableCell(t,preferred) then
      reached=reach({x=t.x,y=t.y,z=t.z})
      if reached then return reached end
    end
  end
end

function inspectSurvival()
  if not query.survival then return nil,"survival observations need the updated native bridge" end
  return worldResult(query.survival())
end

function inspectLivestock()
  if not query.livestock then return nil,"livestock observations need the updated server" end
  return worldResult(query.livestock())
end

function inspectVillagers()
  if not query.villagers then return nil,"villager observations need the updated server" end
  return worldResult(query.villagers())
end

-- An explicit reached-NPC interaction: opens/closes a vanilla shop, but never
-- pays or buys. Re-observe prices/availability before any later transaction.
function inspectVillagerOffers(id,uuid)
  if not query.villagerOffers then return nil,"trader interactions need the updated server" end
  return worldResult(query.villagerOffers(id,uuid))
end

function tradeVillager(plan)
  if not query.villagerTrade then return nil,"trading needs the updated server" end
  return worldResult(query.villagerTrade(plan))
end

trading = {}

-- Pure preparation, never a shopping goal: the caller supplies the useful
-- output and maximum price and retains the resulting operation on its job.
-- Fresh menu execution checks every observed price and exact source again.
function trading.prepare(trader,offer,seen,wanted,maxCosts,operation,owner)
  if not trader or type(trader.id)~='number' or type(trader.uuid)~='string' or
      not offer or offer.out_of_stock~=false or not offer.cost or not offer.cost_b or
      type(offer.cost.count)~='number' or offer.cost.count<1 or
      not seen or type(seen.items)~='table' or
      not wanted or not maxCosts or type(operation)~='string' or #operation<1 or #operation>128 then
    return nil,'need current trader, stock, useful output and a bounded price plan'
  end
  local output=offer.result
  if not output or output.custom~=false or output.item~=wanted.item or
      type(output.count)~='number' or output.count<1 or output.count%1~=0 or
      type(wanted.count)~='number' or wanted.count<output.count then
    return nil,'this offer does not provide the retained useful output'
  end
  local costs={offer.cost,offer.cost_b}
  local required,plain,used,sources,occupied={},{},{},{},{}
  for _,cost in ipairs(costs) do
    if not cost or type(cost.count)~='number' or cost.count<0 or cost.count>64 or cost.count%1~=0 then
      return nil,'the observed payment is incomplete'
    end
    if cost.count>0 then
      local item=cost.item and cost.item:match('^minecraft:(.+)$')
      if not item or cost.custom~=false then return nil,'only observed ordinary payment stock is supported' end
      required[item]=(required[item] or 0)+cost.count
    end
  end
  for _,stack in ipairs(seen.items) do
    occupied[stack.slot]=true
    if required[stack.item] then
      if type(stack.custom)~='boolean' then return nil,'payment item metadata is unknown' end
      if not stack.custom then plain[stack.item]=(plain[stack.item] or 0)+stack.count end
    end
  end
  for item,count in pairs(required) do
    if type(maxCosts[item])~='number' or count>maxCosts[item] then return nil,'the offer exceeds the retained price limit' end
    local reserve=math.max(storage.reserved(item,nil,owner),storage.requestedOutstanding(item,true,nil,owner))
    if (plain[item] or 0)-count<reserve then return nil,'the payment would spend supplies reserved for other work' end
  end
  for _,cost in ipairs(costs) do
    if cost.count>0 then
      local item=cost.item:sub(11)
      local source
      for _,stack in ipairs(seen.items) do
        if stack.item==item and stack.custom==false and not used[stack.slot] and stack.count>=cost.count then source=stack;break end
      end
      if not source then return nil,'the payment needs a supported plain source slot' end
      used[source.slot]=true;sources[#sources+1]={slot=source.slot,count_before=source.count}
    end
  end
  local free
  for slot=0,35 do if not occupied[slot] then free=slot;break end end
  if not free then return nil,'need one empty carried slot for the purchased output' end
  return {operation=operation,id=trader.id,uuid=trader.uuid,offer=offer.index,
    cost=offer.cost,cost_b=offer.cost_b,result=output,sources=sources,output_slot=free}
end

local function saveTrade(record,state)
  local fresh=jobRecord()
  assert(fresh and fresh.id==record.id,'trade custody belongs to a different job')
  fresh.plan=fresh.plan or {};fresh.plan.trade=state
  if state.pending then fresh.pending={kind='villager trade'}
  elseif fresh.pending and fresh.pending.kind=='villager trade' then fresh.pending=nil end
  memory.set('__job',fresh)
  local background=memory.get('background_job')
  if background and background.id==record.id then
    background.plan=background.plan or {};background.plan.trade=state
    if state.pending then background.pending={kind='villager trade'}
    elseif background.pending and background.pending.kind=='villager trade' then background.pending=nil end
    memory.set('background_job',background)
  end
  memory.set('trade_status',{job=record.id,item=state.goal.item,count=state.goal.count,acquired=state.acquired,
    stored=state.stored,paid=state.paid,cancelled=state.cancelled,complete=state.complete,
    lastReceipt=state.lastReceipt,lastDelivery=state.lastDelivery,blocker=state.blocker,retryClock=state.retryClock})
end

local function resolveTrade(plan,cancel)
  if not query.villagerTradeResolve then return nil,'trade recovery needs the updated server' end
  return worldResult(query.villagerTradeResolve(plan,cancel==true))
end

local function applyTrade(record,s,result)
  local p=assert(s.pending)
  assert(result.operation==p.operation,'the trade result belongs to another operation')
  if not result.cancelled then
    assert(result.received and result.received.item==p.result.item and result.received.count==p.result.count and
      result.paid.item==p.cost.item and result.paid.count==p.cost.count and
      result.paid_b.item==p.cost_b.item and result.paid_b.count==p.cost_b.count and
      result.uses_after==result.uses_before+1,'the observed trade receipt disagrees with its plan')
    assert(not s.holding or s.holding.count==0,'the previous trade output is still in custody')
    s.acquired=s.acquired+result.received.count
    s.holding={item=p.result.item:sub(11),count=result.received.count,slot=p.output_slot}
    s.operation={plan=p,result=result,storedBefore=s.stored}
    s.paid=s.paid or {}
    for i,cost in ipairs({result.paid,result.paid_b}) do
      if cost.count>0 then
        local item=cost.item:sub(11);s.paid[item]=(s.paid[item] or 0)+cost.count
        local used=math.min((s.funds or {})[item] or 0,cost.count)
        if used>0 then
          s.funds[item]=s.funds[item]-used
          local slots=s.fundSlots[item];local source=tostring(p.sources[i].slot)
          local n=math.min(slots[source] or 0,used)
          slots[source]=math.max(0,(slots[source] or 0)-n);used=used-n
          for slot,owned in pairs(slots) do local spent=math.min(owned,used);slots[slot]=owned-spent;used=used-spent end
          assert(used==0,'the owned currency shares changed')
        end
      end
    end
  end
  s.lastOperation=p.operation;s.lastReceipt=result;s.pending=nil;s.reserve={}
  record.pending=nil;saveTrade(record,s)
end

-- Reconcile only the same retained operation. A retiring/cancelled job can
-- tombstone an unexecuted operation, but never starts a replacement purchase.
function trading.reconcile(record,retiring)
  local s=(record.plan or {}).trade
  if not s then return true end
  if retiring and not s.cancelled and not s.complete then
    local background=memory.get('background_job')
    if background and background.id~=record.id then return false,'the paused trade still owns its background checkpoint' end
    if not background then memory.set('background_job',record) end
  end
  if s.funding and s.funding.moved~=nil then
    local ok,why=trading.finishFunding(record,s);if not ok then return false,why end
  elseif retiring then s.funding=nil;saveTrade(record,s) end
  if s.pending then
    if s.retryClock and s.retryClock>wallClock() then return false,s.blocker end
    local result,why=resolveTrade(s.pending,retiring or s.cancelled)
    if not result then s.blocker=why;s.retryClock=wallClock()+60;saveTrade(record,s);return false,why end
    if result.not_recorded then
      result,why=tradeVillager(s.pending)
      if not result then
        local cancelled,reason=resolveTrade(s.pending,true)
        if not cancelled then s.blocker=reason or why;s.retryClock=wallClock()+60;saveTrade(record,s);return false,s.blocker end
        applyTrade(record,s,cancelled)
        s.blocker=why;s.retryClock=wallClock()+60;saveTrade(record,s)
        return false,why
      end
    end
    applyTrade(record,s,result)
  end
  if retiring then
    local ok,why=trading.deliver(record,s);if not ok then return false,why end
    ok,why=trading.returnFunds(record,assert((jobRecord().plan or {}).trade))
    if ok then
      s=assert(jobRecord().plan.trade)
      if s.cancelled or s.stored>=s.goal.count then s.complete=true;saveTrade(record,s) end
    end
    return ok,why
  end
  return true
end

-- Mark synchronously at the existing owned checkpoint. Resolution is ordered
-- behind admitted work; stopping the coroutine does not discard its receipt.
function trading.cancel()
  local record=jobRecord();local s=record and (record.plan or {}).trade
  if s then s.cancelled=true;saveTrade(record,s) end
end

jobs.registerTransfer('trade_funds',function(receipt,moved)
  local record=assert(jobRecord());local s=assert(record.plan.trade);local p=receipt.payload
  assert(record.id==p.job and receipt.item=='emerald','the owned currency receipt changed')
  s.funds=s.funds or {};s.fundSlots=s.fundSlots or {emerald={}}
  if receipt.direction=='withdraw' then
    assert(s.funding and s.funding.id==p.operation,'the currency acquisition changed')
    s.funds.emerald=p.before+moved;s.funding.moved=moved
  else
    assert(p.before>=moved and (s.funds.emerald==p.before or s.funds.emerald==p.before-moved),'the returned currency changed')
    s.funds.emerald=p.before-moved;s.fundSlots.emerald[tostring(receipt.fromSlot)]=p.slotBefore-moved
  end
  saveTrade(record,s)
end)

function trading.finishFunding(record,s)
  local funding=s.funding;if not funding or funding.moved==nil then return true end
  local seen,why=inspectInventory();if not seen then return false,why end
  local gained,total={},0
  for _,stack in ipairs(seen.items or {}) do
    if stack.item=='emerald' and stack.custom==false then
      local delta=stack.count-(funding.slots[tostring(stack.slot)] or 0)
      if delta>0 then gained[tostring(stack.slot)]=delta;total=total+delta end
    end
  end
  if total~=funding.moved then return false,'the withdrawn currency needs inventory reconciliation' end
  s.fundSlots=s.fundSlots or {};s.fundSlots.emerald=s.fundSlots.emerald or {}
  for slot,n in pairs(gained) do s.fundSlots.emerald[slot]=(s.fundSlots.emerald[slot] or 0)+n end
  s.funding=nil;saveTrade(record,s);return true
end

function trading.fetchCurrency(record,s,needed)
  for i,chest in ipairs(storage.chests('metals')) do
    if i>4 then break end
    if not s.funding then
      local seen,why=inspectInventory();if not seen then return false,why end
      local slots={};for _,stack in ipairs(seen.items or {}) do if stack.item=='emerald' and stack.custom==false then slots[tostring(stack.slot)]=stack.count end end
      if eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)>23 and not approachContainer(chest.x,chest.y,chest.z) then return false,'cannot reach shared Metals currency storage' end
      local stock;stock,why=inspectBlock(chest.x,chest.y,chest.z)
      if not stock then return false,why end
      local source;for _,stack in ipairs(stock.items or {}) do if stack.item=='emerald' and stack.custom==false then source=stack;break end end
      if source then
        s.fundSequence=(s.fundSequence or 0)+1
        s.funding={id=record.id..':fund:'..s.fundSequence,target=chest,slot=source.slot,count=math.min(needed,source.count),slots=slots}
        saveTrade(record,s)
      end
    end
    if s.funding then
      local f=s.funding
      if f.moved==nil then
        local _,why=jobs.transfer('trade_funds',f.target,'emerald','withdraw',f.count,f.slot,
          {job=record.id,operation=f.id,before=(s.funds or {}).emerald or 0},nil,true)
        s=assert(jobRecord().plan.trade)
        if s.funding.moved==nil then return false,why or 'shared currency withdrawal is unsettled' end
      end
      local moved=s.funding.moved
      local ok,why=trading.finishFunding(record,s);if not ok then return false,why end
      needed=needed-moved;if needed<=0 then return true end
    end
  end
  return false,'need more ordinary unreserved emeralds in reachable shared Metals storage'
end

function trading.returnFunds(record,s)
  if ((s.funds or {}).emerald or 0)==0 then return true end
  for i,chest in ipairs(storage.chests('metals')) do
    if i>4 then break end
    for slot,owned in pairs(s.fundSlots.emerald) do
      if owned>0 and s.funds.emerald>0 then
        local seen,why=inspectInventory();if not seen then return false,why end
        local source;for _,stack in ipairs(seen.items or {}) do if stack.slot==tonumber(slot) then source=stack end end
        if not source or source.item~='emerald' or source.custom~=false or source.count<owned then return false,'the unspent shared currency needs reconciliation' end
        local _,why=jobs.transfer('trade_funds',chest,'emerald','deposit',math.min(owned,s.funds.emerald),nil,
          {job=record.id,before=s.funds.emerald,slotBefore=owned},tonumber(slot),true)
        s=assert(jobRecord().plan.trade)
        if why then return false,why end
      end
    end
    if s.funds.emerald==0 then return true end
    storage.requestCapacity(chest)
  end
  return false,'need reachable Metals storage for the unspent shared currency'
end

jobs.registerTransfer('villager_trade',function(receipt,moved)
  local record=assert(jobRecord());local s=assert((record.plan or {}).trade)
  assert(record.id==receipt.payload.job and s.operation.plan.operation==receipt.payload.operation and
    receipt.direction=='deposit' and receipt.item==s.holding.item,'trade delivery custody changed')
  local stored=receipt.payload.storedBefore+moved
  assert(stored<=s.acquired and s.stored<=stored,'trade delivery quantity changed')
  s.stored=stored
  s.holding.count=s.operation.result.received.count-(s.stored-s.operation.storedBefore)
  s.lastDelivery={target=receipt.target,item=receipt.item,moved=moved,operation=receipt.payload.operation}
  saveTrade(record,s)
end)

function trading.deliver(record,s)
  if not s.holding or s.holding.count==0 then return true end
  local settled,why=jobs.resolveTransfer();if not settled then return false,why end
  s=assert((jobRecord().plan or {}).trade)
  if not s.holding or s.holding.count==0 then return true end
  local targets=storage.chests(s.goal.category or storage.category(s.holding.item) or 'inbox')
  for i=1,math.min(4,#targets) do
    local chest=targets[i]
    local seen;seen,why=inspectInventory();if not seen then return false,why end
    local source
    for _,stack in ipairs(seen.items or {}) do if stack.slot==s.holding.slot then source=stack end end
    if not source or source.custom~=false or source.item~=s.holding.item or source.count<s.holding.count then
      return false,'the purchased output changed before shared storage'
    end
    local moved;moved,why=jobs.transfer('villager_trade',chest,s.holding.item,'deposit',s.holding.count,nil,
      {job=record.id,operation=s.operation.plan.operation,storedBefore=s.stored},s.holding.slot,true)
    s=assert((jobRecord().plan or {}).trade)
    if s.holding.count==0 then return true end
    if moved==0 then storage.requestCapacity(chest) end
    if why and why~='cannot reach storage' then return false,why end
  end
  return false,why or 'need reachable shared storage with room for the purchased output'
end

local function emptyTradeHand()
  local seen,why=inspectInventory();if not seen then return nil,why end
  local occupied={};for _,stack in ipairs(seen.items or {}) do occupied[stack.slot]=stack end
  for slot=0,8 do if not occupied[slot] then selectSlot(slot);waitTicks(1);return seen end end
  if memory.get('__transfer') then return nil,'the current inventory transfer must settle before opening a shop' end
  local free
  for slot=9,35 do if not occupied[slot] then free=slot;break end end
  if not free then return nil,'need one free carried slot before opening a shop' end
  local record=jobRecord();local state=record and (record.plan or {}).trade
  for slot=0,8 do
    local stack=occupied[slot]
    local funded=state and ((state.fundSlots or {})[stack.item] or {})[tostring(slot)] or 0
    local held=state and state.holding and state.holding.count>0 and state.holding.slot==slot
    if stack.custom==false and funded==0 and not held and storage.requestedOutstanding(stack.item,true)==0 then
      -- Same inventory action as tool preparation: park the whole ordinary
      -- stack, without touching custom slots or another operation's sources.
      swapSlots(free,slot);waitTicks(2)
      local after;after,why=inspectInventory();if not after then return nil,why end
      local parked
      for _,current in ipairs(after.items or {}) do
        if current.slot==slot then return nil,'the hand-clearing swap did not leave an empty hotbar slot' end
        if current.slot==free then parked=current end
      end
      if not parked or parked.item~=stack.item or parked.count~=stack.count or parked.custom~=false or parked.damage~=stack.damage then
        return nil,'the parked ordinary stack changed during the inventory swap'
      end
      selectSlot(slot);waitTicks(1);return after
    end
  end
  return nil,'no ordinary hotbar stack can be parked without disturbing protected supplies'
end

-- One bounded autonomous work segment, on the existing job/checkpoint system.
-- The original useful output survives search, stock waits and partial storage.
local function tradeWork(goal)
  local record=assert(jobRecord(),'trading needs an owned resumable job')
  local s=(record.plan or {}).trade
  if not s or s.complete then
    assert(goal and type(goal.count)=='number' and goal.count>=1 and goal.count<=64 and goal.count%1==0 and
      type(goal.maxCosts)=='table' and (goal.item or goal.tools),'trade goal needs a useful bounded output and price limits')
    s={goal=goal,acquired=0,stored=0,sequence=s and s.sequence or 0,
      fundSequence=s and s.fundSequence or 0,paid={},reserve={}};saveTrade(record,s)
  end
  local ok,why=trading.reconcile(record,false);if not ok then return false,why end
  s=assert((jobRecord().plan or {}).trade)
  if s.funding then
    ok,why=trading.fetchCurrency(record,s,s.funding.count);if not ok then return false,why end
    s=assert(jobRecord().plan.trade)
  end
  ok,why=trading.deliver(record,s);if not ok then return false,why end
  s=assert((jobRecord().plan or {}).trade)
  if s.cancelled then
    ok,why=trading.returnFunds(record,s);if not ok then return false,why end
    s=assert(jobRecord().plan.trade);s.complete=true;saveTrade(record,s);return false,'trade cancelled; purchased output and unspent currency are stored'
  end
  if s.retryClock and s.retryClock>wallClock() then
    if s.retryClock>wallClock()+300 then s.retryClock=wallClock()+300;saveTrade(record,s) end
    return false,s.blocker
  end
  s.retryClock=nil
  for _=1,8 do
    if s.stored>=s.goal.count then
      ok,why=trading.returnFunds(record,s);if not ok then return false,why end
      s=assert(jobRecord().plan.trade);s.complete=true;s.retryClock=nil;saveTrade(record,s);return true
    end
    jobs.checkpoint({phase='finding a useful reachable trade'})
    local view;view,why=inspectVillagers();if not view then return false,why end
    local selected,shop
    for _,v in ipairs(view.villagers or {}) do
      if not v.baby and not v.busy and not v.named and goTo(v.x,v.z,2.5,240,nil,v.y) then
        local hand;hand,why=emptyTradeHand()
        if hand then
          local offers;offers,why=inspectVillagerOffers(v.id,v.uuid)
          if offers then
            for _,offer in ipairs(offers.offers or {}) do
              local item=offer.result and offer.result.item:match('^minecraft:(.+)$')
              local kind=item and item:match('_([^_]+)$')
              local useful=s.goal.item and item==s.goal.item or not s.goal.item and kind and s.goal.tools[kind]
              if useful and not offer.out_of_stock and offer.result.count<=s.goal.count-s.acquired then
                local seen;seen,why=inspectInventory()
                local limits={}
                for item,cap in pairs(s.goal.maxCosts) do limits[item]=math.min(cap,((s.goal.budget or {})[item] or cap*s.goal.count)-(s.paid[item] or 0)) end
                local plan
                if seen then plan,why=trading.prepare(v,offer,seen,{item=offer.result.item,count=s.goal.count-s.acquired},limits,
                  record.id..':trade:'..(s.sequence+1),'job:'..record.id) end
                if not plan and seen and offer.cost.item=='minecraft:emerald' and offer.cost.custom==false and offer.cost_b.count==0 and
                    offer.cost.count<=(limits.emerald or 0) and offer.result.custom==false then
                  local plain=0;for _,stack in ipairs(seen.items or {}) do if stack.item=='emerald' and stack.custom==false then plain=plain+stack.count end end
                  local reserve=math.max(storage.reserved('emerald',nil,'job:'..record.id),storage.requestedOutstanding('emerald',true,nil,'job:'..record.id))
                  local missing=offer.cost.count+reserve-plain
                  if missing>0 then
                    s.goal.item=s.goal.item or item;s.goal.tools=nil;saveTrade(record,s)
                    local funded;funded,why=trading.fetchCurrency(record,s,missing);s=assert(jobRecord().plan.trade)
                    if funded and not s.cancelled and goTo(v.x,v.z,2.5,240,nil,v.y) and emptyTradeHand() then
                      local current;current,why=inspectVillagerOffers(v.id,v.uuid)
                      for _,fresh in ipairs(current and current.offers or {}) do
                        if fresh.index==offer.index and fresh.result.item=='minecraft:'..s.goal.item then
                          local inventory;inventory,why=inspectInventory()
                          if inventory then plan,why=trading.prepare(v,fresh,inventory,{item=fresh.result.item,count=s.goal.count-s.acquired},limits,
                            record.id..':trade:'..(s.sequence+1),'job:'..record.id) end
                        end
                      end
                    end
                  end
                end
                if plan then selected,shop=plan,v;break end
              end
            end
          end
        end
      end
      if selected then break end
      jobs.checkpoint({phase='checking observed shops'})
    end
    if not selected then
      s.blocker=why or 'no reachable observed shop currently offers the useful output within the retained budget'
      s.retryClock=wallClock()+300;s.stockChecks=(s.stockChecks or 0)+1;saveTrade(record,s)
      return false,s.blocker
    end
    if not s.goal.item then s.goal.item=selected.result.item:sub(11);s.goal.tools=nil end
    s.goal.category=s.goal.category or storage.category(s.goal.item) or 'inbox'
    if #storage.chests(s.goal.category)==0 then return false,'need registered shared storage before buying these supplies' end
    s.sequence=s.sequence+1
    if not query.villagerTradeLatest then return false,'trade receipts need the updated server' end
    local latest;latest,why=worldResult(query.villagerTradeLatest());if not latest then return false,why end
    selected.previous_operation=latest.operation
    s.pending=selected;s.trader=shop;s.reserve={}
    for _,cost in ipairs({selected.cost,selected.cost_b}) do
      if cost.count>0 then local item=cost.item:sub(11);s.reserve[item]=(s.reserve[item] or 0)+cost.count end
    end
    record.pending={kind='villager trade'};saveTrade(record,s)
    local result;result,why=tradeVillager(selected)
    if result then applyTrade(record,s,result)
    else local recovered,reason=trading.reconcile(record,false);if not recovered then return false,reason or why end end
    s=assert((jobRecord().plan or {}).trade)
    ok,why=trading.deliver(record,s);if not ok then return false,why end
    s=assert((jobRecord().plan or {}).trade)
    jobs.checkpoint({phase='trade output stored',stored=s.stored})
  end
  if s.stored>=s.goal.count then
    ok,why=trading.returnFunds(record,s);if not ok then return false,why end
    s=assert(jobRecord().plan.trade);s.complete=true;saveTrade(record,s);return true
  end
  s.blocker='the bounded trade batch is stored; the remaining goal is retained';s.retryClock=wallClock()+300;saveTrade(record,s)
  return false,s.blocker
end

jobs.register('trade',function(payload) return trading.run(payload) end)

function trading.run(goal)
  local ok,why=tradeWork(goal)
  local record=jobRecord();local s=record and (record.plan or {}).trade
  if s and not ok then
    s.blocker=why
    if not s.complete and (not s.retryClock or s.retryClock<=wallClock()) then s.retryClock=wallClock()+60 end
    saveTrade(record,s)
  end
  return ok,why
end

-- Offer upkeep a real, bounded alternative for a missing healthy shared spare.
-- Missing currency is not guessed; the normal job can withdraw only observed
-- plain shared emeralds and returns any unspent change.
function trading.upkeepGoal(needs)
  local record=jobRecord();local s=record and (record.plan or {}).trade
  if not record then return nil end
  if s and not s.complete then
    if not s.retryClock or s.retryClock<=wallClock() then return s.goal end
    return nil
  end
  if not query.villagerTradeResolve or #storage.chests('tools')==0 then return nil end
  local wanted={}
  for kind,reason in pairs(needs or {}) do
    if reason=='spare' or reason=='replace missing' or reason=='replace worn' then wanted[kind]=reason end
  end
  if not next(wanted) then return nil end
  local seen=inspectInventory();if not seen then return nil end
  local cash=0;for _,stack in ipairs(seen.items or {}) do if stack.item=='emerald' and stack.custom==false then cash=cash+stack.count end end
  cash=cash+(storage.stock('metals','^emerald$',3,true) or 0)
  if cash<=math.max(storage.reserved('emerald'),storage.requestedOutstanding('emerald',true)) then return nil end
  local view=inspectVillagers();if not view then return nil end
  for _,v in ipairs(view.villagers or {}) do
    if not v.named and not v.baby and not v.busy then
      return {id=record.id..':spare',tools=wanted,count=1,maxCosts={emerald=3},budget={emerald=3},category='tools'}
    end
  end
end

-- Only unresolved trade custody delays admission of another physical job.
-- Settled stock waits leave the rest of upkeep and conversation available.
function trading.recoveryWaiting()
  local record=jobRecord();local s=record and (record.plan or {}).trade
  if not s or not s.retryClock then return false end
  local now=wallClock();local interval=s.pending and 60 or 300
  if s.retryClock>now+interval then s.retryClock=now+interval;saveTrade(record,s) end
  return s.pending~=nil and s.retryClock>now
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
  local exact=request.exactStack and jobs.exactStackTransfer
  return worldResult(query.interact(request,exact),exact)
end

-- Fixed recipes and optional observed ingredient candidates.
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

-- Try the visible animals from this observation within one approach budget.
-- A failed, uncommitted walk can try another animal, without searching again.
function goalSkills.approachPastureAnimal(request,candidate,observed,eligible)
  local deadline=tick+600
  local remaining={}
  for _,animal in ipairs(observed.animals) do
    if eligible(animal) then remaining[animal.uuid]=true end
  end
  local blocker="the observed "..candidate.type.." has no safe walking approach"
  while candidate and tick<deadline do
    if goTo(candidate.x,candidate.z,3,deadline-tick,nil,candidate.y) then return candidate,observed end
    if request.pasture.target then return nil,nil,blocker end
    remaining[candidate.uuid]=nil
    local why
    observed,why=pasture.observe(request)
    if not observed then return nil,nil,why end
    candidate=nil
    for _,animal in ipairs(observed.animals) do
      if remaining[animal.uuid] and eligible(animal) then candidate=animal;break end
    end
  end
  return nil,observed,blocker
end
-- Goal discovery has a fixed entrance and finite observations. It does not
-- change an accepted mine's 40/24 domain or the native per-query walk bounds.
-- A resource site is chosen only after reaching it through received terrain.
goalSkills.searchRange=96
goalSkills.searchDepth=96
function goalSkills.smeltLimit(n)
  if n==nil then return 8 end
  if type(n)=='number' and math.tointeger(n) and n>=1 and n<=8 then return n end
end

-- Tagged recipes report membership only for submitted candidates. Probe
-- supported acquisition inputs too, without adding them to owned supplies.
function goalSkills.metalCandidates(available,candidates,acquire)
  local seen={}
  for _,item in ipairs(candidates) do seen[item]=true end
  for raw,ingot in pairs(storage.metalRecipes) do
    if (acquire or (available[raw] or 0)>0) and not seen[ingot] then
      candidates[#candidates+1]=ingot;seen[ingot]=true
    end
  end
  if acquire then
    local items={}
    for item in pairs(mining.kinds) do items[#items+1]=item end
    table.sort(items)
    for _,item in ipairs(items) do
      if not seen[item] then candidates[#candidates+1]=item;seen[item]=true end
    end
  end
  return candidates
end

local RESOURCE_BLOCKS={obsidian=true,ancient_debris=true}
-- One synchronous planning pass, never retained through recipe/world IO.
-- Index only possible matches; the existing reservation predicates still
-- decide every count, status and owner exception.
function goalSkills.reserveState(key,observed)
  if observed then return observed[key] end
  return memory.get(key)
end
function goalSkills.reserveRequests(item,observed)
  if observed then return observed.byItem[item] or {} end
  return memory.get('requests') or {}
end
function goalSkills.reservePosts(item,observed)
  if observed then return observed.posts[item] or {} end
  return (memory.get('settlement') or {}).streetlights or {}
end
function goalSkills.reservationSnapshot()
  local observed={byItem={},posts={}}
  for _,key in ipairs({'requests','__job','background_job','metal_batch','field_metal_batches','survival_weapon','survival_food',
      'sugar_cane_harvest','settlement','storage_balance','storage_expansion','surface_stone_batch'}) do
    observed[key]=memory.get(key)
  end
  for _,request in ipairs(observed.requests or {}) do
    local items={}
    local function fields(value)
      for item in pairs(type(value)=='table' and value or {}) do if type(item)=='string' then items[item]=true end end
    end
    if type(request.item)=='string' then items[request.item]=true end
    if request.kind=='place_chests' then items.chest=true end
    fields((request.toolPreparation or {}).reserve)
    fields(request.materials);fields((request.materialCraft or {}).ingredientReserve)
    local wood=request.wood or {}
    fields(wood.original);fields(wood.yield);fields(wood.stored)
    fields(request.original);fields(request.preexisting);fields(request.yield);fields(request.stored)
    fields((request.active or {}).baseline)
    for _,output in ipairs(request.outputs or {}) do
      if type(output.item)=='string' then items[output.item]=true end
      fields(output.ingredientReserve)
    end
    for item in pairs(items) do
      observed.byItem[item]=observed.byItem[item] or {}
      observed.byItem[item][#observed.byItem[item]+1]=request
    end
  end
  for _,post in ipairs((observed.settlement or {}).streetlights or {}) do
    if post.relocation and post.relocation.recovery then
      observed.posts.torch=observed.posts.torch or {};observed.posts.torch[#observed.posts.torch+1]=post
      if type(post.fence)=='string' and post.fence~='torch' then
        observed.posts[post.fence]=observed.posts[post.fence] or {}
        observed.posts[post.fence][#observed.posts[post.fence]+1]=post
      end
    end
  end
  return observed
end

function goalSkills.resourcePatterns(item)
  if item=='cobblestone' then return {'stone'} end
  if RESOURCE_BLOCKS[item] then return {item} end
  return {'*'..(mining.kinds[item] or item)..'_ore'}
end

-- The client knows received block/tag facts; companions additionally know
-- observed loot identities. A non-ore resource is still its actual block.
function goalSkills.resourceMatches(item,seen,requireDrops)
  if type(seen)~='table' then return false end
  if requireDrops then
    local found=false
    for _,drop in ipairs(seen.oreDrops or {}) do found=found or drop==item end
    if not found then return false end
  end
  if item=='cobblestone' then return seen.block=='stone' end
  if RESOURCE_BLOCKS[item] then return seen.block==item end
  for _,kind in ipairs(seen.oreKinds or {}) do if kind==mining.kinds[item] then return true end end
  return false
end

local RESOURCE_SEARCH_EXHAUSTED='the finite resource search is exhausted; its reached progress is retained at the starting point'

-- Acquisition is a substep of its original accepted request. The same bounded
-- discovery/extraction skills serve clients and companions; only tool and
-- movement adapters differ. No destination comes from buried ore metadata.
function goalSkills.acquireResource(request,output,raw,count,persist,key)
  key=key or 'metalAcquisition'
  local structureStone=key=='structureAcquisition'
  local a=output[key]
  if not a then
    request.materialOrigin=request.materialOrigin or {x=me.x,y=me.y,z=me.z}
    a={origin=request.materialOrigin,search={visited={},blocked={},followLevel=true},returnTo={x=me.x,y=me.y,z=me.z},
      step={item=raw,count=math.min(8,count),patterns=goalSkills.resourcePatterns(raw)}}
    output[key]=a;persist(request)
  elseif a.returned then
    if a.step.item~=raw then return false,'the retained resource work belongs to another material' end
    a.step.count=a.step.count+math.min(8,count)
    a.returned=false;a.search.workHops=0;persist(request)
  end
  local patterns=goalSkills.resourcePatterns(a.step.item)
  if table.concat(a.step.patterns or {},',')~=table.concat(patterns,',') then
    a.step.patterns=patterns;persist(request)
  end
  local exposedStone=a.step.item=='cobblestone'
  -- Preparing materials must not quarry the same accepted structure after
  -- an interruption. These are its existing exact planned cells, not a new
  -- exclusion radius or an invented claim about nearby land.
  a.reservedBlocks={}
  for _,cell in ipairs(request.portal and request.portal.cells or request.structurePlan and request.structurePlan.cells or {}) do
    a.reservedBlocks[cell.x..','..cell.y..','..cell.z]=true
  end
  if key=='stationStone' then
    for _,p in ipairs({output.station.cell,output.station.stand}) do
      a.reservedBlocks[math.floor(p.x)..','..(math.floor(p.y+.05)-1)..','..math.floor(p.z)]=true
    end
  end
  local function save() persist(request) end
  local function move(...) return goalSkills.walk(a,save,goTo,...) end
  local job=current and current.job and (jobRecord() or {}).id
  local function endTrip(exhausted)
    if not a.trip then a.trip={point={x=me.x,y=me.y,z=me.z,grounded=me.onGround},job=job};save() end
    if exhausted then a.trip.exhausted=true;save() end
    local p=a.returnTo
    if not a.trip.returned or not me.onGround or math.abs(me.y-p.y)>.2 or (me.x-p.x)^2+(me.z-p.z)^2>.3^2 then
      local ok,why=move(p.x,p.z,.3,1800,nil,p.y)
      if not ok then return false,why or 'the known resource trip return is blocked' end
    end
    a.trip.returned=true;save()
    if a.trip.exhausted then return false,RESOURCE_SEARCH_EXHAUSTED end
    return false,'the bounded resource trip ended; the same goal and reached progress are retained at base'
  end
  if a.trip and a.trip.returned and a.returning then a.trip=nil;save() end
  if a.trip then
    if a.trip.exhausted then return endTrip(true) end
    if not a.trip.returned or a.trip.job and a.trip.job==job then return endTrip() end
    local p=a.trip.point
    local ok,why=move(p.x,p.z,.3,1800,nil,p.y)
    if not ok then return false,why or 'the known resource trip re-entry is blocked' end
    a.search.workHops=0;a.trip=nil;save()
  end
  -- Prerequisite stone can use or fetch a tool without starting a nested tool recipe.
  local existingToolOnly=key=='toolAcquisition' or key=='stationStone'
  local function prepare(harvest) return mining.prepareTool(harvest,not existingToolOnly) end
  -- A tool prerequisite may have walked away from the observed ore before
  -- yielding. Settle its owned recipe/return before re-entering that approach.
  local _,pending=jobs.toolPreparation()
  if pending and not existingToolOnly then
    local ok,why=goalSkills.craftOrdinaryTool(pending.item,nil,pending.upgrade)
    if not ok then return false,why end
  end
  local function matches(seen,p,selecting)
    if exposedStone and ((selecting and seen.visible~=true) or
        settlement.protected({x0=p.x,x1=p.x,z0=p.z,z1=p.z})) then return false end
    if structureStone then
      local b=request.structurePlan.bounds
      if p.x>=b[1] and p.x<=b[4] and p.z>=b[3] and p.z<=b[6] then return false end
    end
    return goalSkills.resourceMatches(a.step.item,seen,true)
  end
  -- Static passage discovery intentionally excludes doors. A resource goal
  -- starting in a known room first uses its existing normal doorway route;
  -- protected floors are never a substitute exit or excavation site.
  if not a.returning and not a.step.mineOrigin then
    for _,building in pairs(settlement.get().buildings or {}) do
      local p,e,plan=building.footprint,building.entrance,building.plan
      if p and e and plan and plan.doorX and plan.doorZ and
          me.x>=p.x0 and me.x<p.x1+1 and me.z>=p.z0 and me.z<p.z1+1 and math.abs(me.y-e.y)<=3 then
        local inner=goalSkills.insideDoor(building)
        if not goalSkills.searchInside(a.origin,e) then return false,'the recorded building exit is outside the resource search domain' end
        -- Match approachBuilding: normal pathfinding observes the actual
        -- floor (including slabs); the walking receipt records reached feet.
        local ok,why=move(inner.x+.5,inner.z+.5,.2,400)
        if not ok then return false,why or 'the known inner doorway is unreachable' end
        ok,why=move(e.x+.5,e.z+.5,.2,600)
        if not ok then return false,why or 'the known building exit is unreachable' end
        break
      end
    end
  end
  -- Enclosing work may approach its own site again after a reload. Resume
  -- the reached source through recorded walking legs before surveying anew.
  local centre=a.step.mineOrigin
  if not a.returning and centre and (a.step.harvested or 0)<a.step.count and
      (math.abs(me.y-centre.y)>.2 or (me.x-centre.x)^2+(me.z-centre.z)^2>1) then
    local ok,why=move(centre.x,centre.z,.3,1800,nil,centre.y)
    if not ok then return false,why or 'the known resource re-entry route is blocked' end
  end
  while not a.returning do
    local ok,why,kind=goalSkills.extract(a,a.step,save,matches,prepare,move)
    if ok then a.returning=true;save();break end
    if kind~='source_missing' then return false,why end
    a.search.mineDomain=a.step.mineOrigin;save()
    local advanced,reason,state
    local dig=a.search.dig
    local committed=dig and (dig.cells or dig.pending or (dig.steps or 0)>0)
    local triedAccess=not exposedStone and (committed or (a.search.flatHops or 0)>=2)
    if triedAccess and (a.search.workHops or 0)<mining.explore.hops then
      advanced,reason=goalSkills.prospectLeg(a,a.search,save,prepare,move)
      dig=a.search.dig
      if not advanced and dig then
        -- Planned cells alone are not an issued cut. Retain every ambiguous
        -- action/opened face/reached step, but let an untouched refused plan
        -- yield to a genuinely observed open passage.
        if dig.pending or (dig.steps or 0)>0 or next(dig.opened or {}) then return false,reason end
        if dig.cells then
          local p=dig.destination
          if not p then return false,'the retained access plan has no observed destination' end
          dig.attempted=dig.attempted or {}
          dig.attempted[math.floor(p.x)..','..math.floor(p.y+.05)..','..math.floor(p.z)]=true
          dig.cells,dig.index,dig.destination,dig.stand=nil,nil,nil,nil;save()
        end
      end
    end
    if not advanced then
      advanced,reason,state=goalSkills.searchHop(a,a.search,'ore',save,move)
    end
    if not advanced then
      if reason=='segment' then return endTrip() end
      if state=='exhausted' then return endTrip(true) end
      if state=='unknown' then return false,reason end
      if not triedAccess and not exposedStone then advanced,reason=goalSkills.prospectLeg(a,a.search,save,prepare,move) end
      if reason=='segment' then return endTrip() end
      if not advanced then return false,reason or why end
    end
    jobs.checkpoint({phase='finding resources for accepted request',item=a.step.item,confirmed=a.step.harvested})
  end
  local p=a.returnTo
  local ok,why=move(p.x,p.z,.3,1800,nil,p.y)
  if not ok then return false,why or 'the known material return route is blocked' end
  a.returned=true;a.returning=nil;save()
  return true
end

function goalSkills.portalObsidian(request,needed)
  local previous=request.portalMining
  if not previous or previous.returned then
    local ready,why=mining.prepareTool({'diamond_pickaxe','netherite_pickaxe'},true)
    if not ready then
      log('portal mining preparation: '..tostring(why))
      local notice="I still need a usable diamond or netherite pickaxe to mine obsidian for the portal."
      local _,tool=jobs.toolPreparation()
      local input=tool and tool.toolAcquisition
      if why==RESOURCE_SEARCH_EXHAUSTED and input and input.step and input.step.item=='diamond' and
          input.trip and input.trip.exhausted and input.trip.returned then
        notice="The portal still needs obsidian. I couldn't find enough diamonds in the area I checked to make a pickaxe that can mine it."
      end
      return false,why or 'cannot prepare a healthy diamond or netherite pickaxe for obsidian',notice
    end
  end
  request.materialOrigin=request.materialOrigin or request.target
  local function persist()
    local work=request.portalMining
    local material=request.materials.obsidian
    if work and material then material.mined=work.step.harvested or 0 end
    portal.save(request)
  end
  return goalSkills.acquireResource(request,request,'obsidian',needed,persist,'portalMining')
end

-- Both request formats use the same confirmed, guarded storage action. Read
-- the saved absolute delivery count after each receipt, including a partial.
local function deliverOrdinary(request,index,item,limit,available,loadRequest)
  local function deliveredOutput(value) return index and value.outputs[index] or value end
  local output=deliveredOutput(request)
  local category=storage.category(item) or "inbox"
  local reason
  local goal=(output.delivered or 0)+limit
  for _,chest in ipairs(storage.chests(category)) do
    for _=1,36 do
      local delivered=output.delivered or 0
      if delivered>=goal then return request end
      local spare,why=available()
      local stack=storage.plainStack(item)
      if not stack or not spare or spare<=0 then reason=why or "cannot verify ordinary crafted output";break end
      local amount=math.min(goal-delivered,spare,stack.count)
      local moved,error=jobs.transfer("request_delivery",chest,item,"deposit",amount,nil,
        {id=request.id,output=index,delivered=delivered},stack.slot,true,function()
          local current,why=available()
          return current~=nil and current>=amount,why or "the ordinary crafted output changed"
        end)
      request=loadRequest(request.id)
      output=deliveredOutput(request)
      if error then reason=error end
      if moved==0 or memory.get("__transfer") then break end
    end
    if memory.get("__transfer") then break end
  end
  if (output.delivered or 0)<goal then
    return request,reason or storage.labels[category].." storage is missing, full or unreachable"
  end
  return request
end

function goalSkills.deliverCrafted(request,index,limit,loadRequest)
  local output=request.outputs[index]
  local item=output.item
  local floor=output.plainBaseline or output.craftTarget-output.count+output.planDelivered
  local function available()
    local plain=tools.observe() and crafting.plainCount(item)
    return plain and plain-floor or 0
  end
  local updated,reason=deliverOrdinary(request,index,item,limit,available,loadRequest)
  if reason then
    output=updated.outputs[index]
    local category=storage.category(item) or "inbox"
    output.blocked=reason
    output.notice="the "..storage.labels[category].." chest is missing, full or out of reach"
  end
  return updated
end

function goalSkills.deliverTorches(request,count,loadRequest)
  return deliverOrdinary(request,nil,"torch",count,function()
    return storage.workshopAvailable("torch")
  end,loadRequest)
end

-- Ordinary-language progress for the requester, built only from recorded
-- outputs, missing ingredients and known blockers.
function goalSkills.craftNotice(request)
  local places,order,pending={},{},{}
  for _,output in ipairs(request.outputs) do
    local remaining=crafting.quantity(output.item,output.count-(output.delivered or 0))
    if output.unsupported then
      pending[#pending+1]="I can't craft "..crafting.label(output.item).." yet: it "..output.unsupported
    elseif (output.delivered or 0)>=output.count then
      local d=output.destination
      local place=storage.labels[storage.category(output.item) or "inbox"].." chest at "..d.x..", "..d.y..", "..d.z
      if not places[place] then places[place]={}; order[#order+1]=place end
      local name=output.count==1 and crafting.label(output.item) or crafting.quantity(output.item,output.count)
      table.insert(places[place],name)
    elseif output.missing then
      local parts={}
      for _,missing in ipairs(output.missing) do parts[#parts+1]=missing.label.." ×"..missing.count end
      pending[#pending+1]="for "..remaining.." I still need "..crafting.join(parts)..
        (output.preparationBlocker and ("; preparing those ingredients stopped because "..output.preparationBlocker) or "")
    elseif output.preparationBlocker then
      pending[#pending+1]="for "..remaining.." I couldn't finish preparing the ingredients: "..output.preparationBlocker
    elseif output.notice then
      pending[#pending+1]="for "..remaining.." "..output.notice
    else
      pending[#pending+1]="I haven't finished "..remaining.." yet; I'll try again shortly"
    end
  end
  local text={}
  for _,place in ipairs(order) do
    local list=places[place]
    text[#text+1]="your "..crafting.join(list)..(#list==1 and " is" or " are").." in the "..place
  end
  for _,line in ipairs(pending) do text[#text+1]=line end
  return table.concat(text,"; ").."."
end

-- Prepare observed missing recipe inputs through owned furnace/acquisition
-- skills. They remain prerequisites of the same finished-output receipt.
function goalSkills.prepareMetalInputs(request,output,plan,supplies,persist)
  local work=output.metalPreparation
  if work and work.field then return goalSkills.fieldMetalInputs(request,output,supplies,persist) end
  local pending=memory.get('metal_batch')
  local workshop=settlement.get().buildings.workshop
  local hasStation=memory.get('furnace') or memory.get('house') or workshop and workshop.plan and
    (workshop.state=='shell' or workshop.state=='complete')
  if hasStation and not output.fieldFurnace and pending and pending.requestId and pending.requestId~=request.id then
    return false
  end
  if output.metalAcquisition and not output.metalAcquisition.returned then
    local ok,why=goalSkills.acquireResource(request,output,nil,nil,persist)
    if not ok then output.preparationBlocker=why;persist(request) end
    return ok,why
  end
  for _,part in ipairs(plan.missing or {}) do
    local choices,missing={},{}
    for raw,ingot in pairs(storage.metalRecipes) do
      if part.accepted[ingot] then
        local plain=crafting.plainCount(raw)
        if plain==nil then return false,'I could not check the carried smelting supplies' end
        local n=plain+(supplies[raw] and supplies[raw].count or 0)
        if n>0 or pending and pending.output==ingot then choices[ingot]=(choices[ingot] or 0)+n end
        if raw:match('^raw_') then missing[#missing+1]=raw end
      end
    end
    local names={}
    for ingot in pairs(choices) do names[#names+1]=ingot end
    table.sort(names,function(a,b) if choices[a]~=choices[b] then return choices[a]>choices[b] end;return a<b end)
    local ingot=names[1]
    if ingot then
      local limit=math.min(8,part.count)
      if not hasStation or output.fieldFurnace then
        local station=output.fieldFurnace
        output.metalPreparation={item=ingot,count=limit,field=true,prior=output.ingredientReserve or {},
          station=station,furnace=station and station.cell}
        persist(request)
        return goalSkills.fieldMetalInputs(request,output,supplies,persist)
      end
      output.metalPreparation={item=ingot,count=limit};persist(request)
      local ok,why,batches=smeltSuppliedMetals(ingot,nil,limit)
      if not ok then output.preparationBlocker=why;persist(request);return false,why end
      if batches and batches>0 then output.metalPreparation=nil;persist(request);return true end
      return false
    end
    table.sort(missing)
    if not missing[1] then
      for item in pairs(part.accepted) do
        if mining.kinds[item] then missing[#missing+1]=item end
      end
      table.sort(missing)
    end
    if missing[1] then
      local previous=output.metalAcquisition
      if previous and previous.returned and previous.step.item~=missing[1] then
        output.materialReceipts=output.materialReceipts or {}
        output.materialReceipts[previous.step.item]=previous
        output.metalAcquisition=nil;persist(request)
      end
      local ok,why=goalSkills.acquireResource(request,output,missing[1],part.count,persist)
      if not ok then output.preparationBlocker=why;persist(request) end
      return ok,why
    end
  end
  return false
end
local function goalPoint() return {x=me.x,y=me.y,z=me.z,grounded=me.onGround} end
local function pointKey(p) return math.floor(p.x)..','..math.floor(p.y+.05)..','..math.floor(p.z) end
local function localLeg(p,q,margin)
  -- The +/-4 snapshot also needs a support and headroom cell. A usable
  -- grounded endpoint therefore lies within three vertical cells.
  local reach=12-(margin or 0)
  return math.abs(p.x-q.x)<=reach and math.abs(p.z-q.z)<=reach and math.abs(p.y-q.y)<=3
end

-- Old companions wrote the client's cross-goal cache too. Retire that copy
-- only when an existing durable owner already retains every reached leg.
-- A unique/unconfirmed point or edge, and every actual client cache, stays.
function goalSkills.releaseDuplicateRoutes()
  if type(autopilotControl)=='function' then return false end
  local cached=memory.get('autopilot_routes')
  if type(cached)~='table' or type(cached.nodes)~='table' or type(cached.edges)~='table' then return false end
  for key in pairs(cached) do if key~='nodes' and key~='edges' then return false end end
  local function covered(work)
    local graph=type(work)=='table' and work.travel
    if type(graph)~='table' or type(graph.nodes)~='table' or type(graph.edges)~='table' then return false end
    for key,p in pairs(cached.nodes) do
      local q=graph.nodes[key]
      if type(p)~='table' or type(q)~='table' or not p.grounded or not q.grounded then return false end
      for _,axis in ipairs({'x','y','z'}) do if type(p[axis])~='number' or type(q[axis])~='number' then return false end end
      if pointKey(p)~=key or pointKey(q)~=key or math.abs(p.y-q.y)>.2 then return false end
    end
    for from,edges in pairs(cached.edges) do
      if type(edges)~='table' or type(graph.edges[from])~='table' then return false end
      for to,linked in pairs(edges) do
        if linked~=true or not cached.nodes[from] or not cached.nodes[to] or graph.edges[from][to]~=true then return false end
      end
    end
    return true
  end
  local function retained(request)
    if type(request)~='table' then return false end
    if covered(request) or covered(request.discovery) or covered(request.portalMining) or
        covered((request.toolPreparation or {}).toolAcquisition) then return true end
    for _,output in ipairs(request.outputs or {}) do if covered(output.metalAcquisition) then return true end end
    return false
  end
  for _,request in ipairs(memory.get('requests') or {}) do
    if retained(request) then memory.set('autopilot_routes',nil);return true end
  end
  for _,key in ipairs({'__job','background_job'}) do
    if retained((memory.get(key) or {}).plan) then memory.set('autopilot_routes',nil);return true end
  end
  return false
end

function goalSkills.searchInside(origin,p)
  return (p.x-origin.x)^2+(p.z-origin.z)^2<=goalSkills.searchRange^2 and math.abs(p.y-origin.y)<=goalSkills.searchDepth
end
function goalSkills.routeSupport(request,x,y,z)
  if (request.walkedSupports or {})[x..','..y..','..z] then return true end
  for _,p in pairs(request.travel and request.travel.nodes or {}) do
    if math.floor(p.x)==x and math.floor(p.y+.05)-1==y and math.floor(p.z)==z then return true end
  end
  return false
end

-- Edges are recorded only after actual successful walks. Coverage history
-- is not a linear return route: retain junctions across branch changes.
function goalSkills.walk(request,persist,walk,x,z,radius,timeout,groundY,targetY,waterStep,gateCell,_,avoidSupport)
  local deadline=tick+(timeout or 600)
  local graph=request.travel or {nodes={},edges={}};request.travel=graph
  local function remember(before)
    local after=goalPoint()
    if not me.onGround or before.grounded==false then return end
    local a,b=pointKey(before),pointKey(after)
    graph.nodes[a],graph.nodes[b]=before,after
    graph.edges[a],graph.edges[b]=graph.edges[a] or {},graph.edges[b] or {}
    if a~=b then graph.edges[a][b],graph.edges[b][a]=true,true end
    -- Client goals reuse this cross-goal route cache. Companions already
    -- persist the graph with their owning request; do not duplicate it.
    if type(autopilotControl)=='function' then memory.set('autopilot_routes',graph) end
    persist(request)
  end
  local function leg(p,r,exact)
    if tick>=deadline or not localLeg(goalPoint(),p) then return false,'the known route has an out-of-range leg' end
    local before=goalPoint()
    local ok,why=walk(p.x,p.z,r,deadline-tick,groundY,exact and p.y or nil,waterStep,gateCell,nil,avoidSupport)
    if ok and (not me.onGround or exact and math.abs(me.y-p.y)>.2 or (me.x-p.x)^2+(me.z-p.z)^2>((r or 1)+.05)^2) then
      return false,'the retained route endpoint was not actually reached'
    end
    if ok then remember(before) end
    return ok,why
  end
  local target={x=x,y=targetY or groundY or me.y,z=z}
  local exact=targetY~=nil or groundY~=nil
  if localLeg(goalPoint(),target) then
    local arrived,why=leg(target,radius,exact)
    if arrived or tick>=deadline or localLeg(goalPoint(),target) then return arrived,why end
    -- Input already in flight can move the real feet beyond the original
    -- snapshot window. Re-enter only via recorded legs, within this deadline.
  end
  local candidates={}
  for key,p in pairs(graph.nodes) do
    if localLeg(goalPoint(),p) then candidates[#candidates+1]={key=key,p=p,d=(p.x-me.x)^2+(p.y-me.y)^2+(p.z-me.z)^2} end
  end
  table.sort(candidates,function(a,b) return a.d<b.d end)
  local chosen,edgePath
  for _,start in ipairs(candidates) do
    local queue,head,parent={start.key},1,{[start.key]=false}
    while head<=#queue do
      local key=queue[head];head=head+1
      local anchor=graph.nodes[key]
      if localLeg(anchor,target) then
        local path={key};local previous=parent[key]
        while previous do table.insert(path,1,previous);previous=parent[previous] end
        -- Prefer a waypoint with room for its .25 + .05 arrival tolerance.
        -- A tighter endpoint is still usable if the actual feet fit.
        if localLeg(anchor,target,.30) then chosen=path;break end
        edgePath=edgePath or path
      end
      for neighbor in pairs(graph.edges[key] or {}) do
        if graph.nodes[neighbor] and parent[neighbor]==nil then parent[neighbor]=key;queue[#queue+1]=neighbor end
      end
      if head%32==0 then coroutine.yield() end
    end
    if chosen then break end
  end
  chosen=chosen or edgePath
  if not chosen then return false,'no actually walked route connects the retained destination' end
  local index,followExact=1,false
  while index<=#chosen do
    local last=index
    if not followExact then
      local feet=goalPoint()
      -- A route recorded during excavation can have a waypoint at every
      -- block. Let the normal pathfinder connect reachable later waypoints.
      while last<#chosen and localLeg(feet,graph.nodes[chosen[last+1]],.30) do last=last+1 end
    end
    local ok,why=leg(graph.nodes[chosen[last]],.25,true)
    if not ok and last>index and tick<deadline then
      followExact=true
      last=index
      ok,why=leg(graph.nodes[chosen[index]],.25,true)
    end
    if not ok then return false,why or 'a previously walked return leg is now blocked' end
    index=last+1
  end
  return leg(target,radius,exact)
end

-- Follow supported open passages before selecting a new resource site.
-- Only actual arrivals spend history; failed approaches remain separate.
function goalSkills.searchHop(request,search,mode,persist,move,allowBacktrack)
  move=move or goTo
  local function resumeBacktrack()
    local pending=search.backtrack
    local p=pending.point
    local ok,why=move(p.x,p.z,.3,900,nil,p.y)
    if not ok then return false,why or 'the known search return leg is blocked','blocked' end
    search.backtracked[tostring(pending.index)]=true;search.backtrack=nil;persist(request)
    return true
  end
  if search.backtrack then return resumeBacktrack() end
  if (search.workHops or 0)>=mining.explore.hops then return false,'segment','segment' end
  search.visited,search.blocked=search.visited or {},search.blocked or {}
  if #search.visited>=mining.explore.memory then return false,'the finite resource search has exhausted its reached-area budget','exhausted' end
  local center={x=math.floor(me.x),y=math.floor(me.y+.05),z=math.floor(me.z)}
  if #search.visited==0 then search.visited[1]=center;persist(request) end
  local site=Site.new()
  if not site:scan(center.x-8,center.y-4,center.z-8,center.x+8,center.y+5,center.z+8) then return false,'the next search area is unavailable','unknown' end
  local reach=mining.reachable(site)
  -- This is a local frontier selector. The wider SEARCH envelope is checked
  -- against the same immutable goal origin below; it is not a mine recenter.
  -- This selector schedules walking only. Excavation still applies its full
  -- protection checks; a safe road/room edge need not be a legal mine face.
  local options=mining.frontiers(site,reach,search,center,settlement.get(),true)
  local allowed={}
  for _,p in ipairs(options) do
    if goalSkills.searchInside(request.origin,p) and (not search.mineDomain or mining.inDomain(search.mineDomain,p.x+.5,p.y,p.z+.5)) and
        (mode~='wood' or p.y>=request.origin.y-4) then allowed[#allowed+1]=p end
  end
  table.sort(allowed,function(a,b)
    if mode~='wood' and a.y~=b.y then return a.y<b.y end
    local ad=(a.x-request.origin.x)^2+(a.z-request.origin.z)^2
    local bd=(b.x-request.origin.x)^2+(b.z-request.origin.z)^2
    if ad~=bd then return ad<bd end
    if a.x~=b.x then return a.x>b.x end
    return a.z>b.z
  end)
  if mode~='wood' and not search.followLevel and allowed[1] and allowed[1].y>=center.y and (search.flatHops or 0)>=2 then
    return false,'no lower continuation is visible from this reached area','blocked'
  end
  for i=1,math.min(mining.explore.tries,#allowed) do
    local p=allowed[i]
    local ok=move(p.x+.5,p.z+.5,.25,240,nil,p.y)
    if ok and me.onGround and math.abs(me.y-p.y)<=.2 and (me.x-p.x-.5)^2+(me.z-p.z-.5)^2<=.25^2 then
      search.visited[#search.visited+1]={x=me.x,y=me.y,z=me.z}
      search.flatHops=p.y<center.y and 0 or (search.flatHops or 0)+1
      search.workHops=(search.workHops or 0)+1;persist(request)
      return true
    end
    if #search.blocked<mining.explore.memory then search.blocked[#search.blocked+1]=p;persist(request) end
  end
  -- A reached branch end is not the whole search. Return only along
  -- their recorded walking graph back to earlier survey centers, once each;
  -- coverage history alone never establishes a shortcut through the world.
  if search.followLevel and allowBacktrack~=false then
    search.backtracked=search.backtracked or {}
    for index=#search.visited-1,1,-1 do
      if not search.backtracked[tostring(index)] then
        local p=search.visited[index]
        search.backtrack={index=index,point=p};persist(request)
        return resumeBacktrack()
      end
    end
  end
  return false,'no new supported open passage was reachable in the observed search area','blocked'
end

function goalSkills.archiveAccess(search)
  search.access=search.access or {}
  search.access[#search.access+1]=search.dig
  search.dig=nil
end

local SEARCH_STONE={stone=true,deepslate=true,granite=true,diorite=true,andesite=true,tuff=true}
local SEARCH_SOIL={grass_block=true,dirt=true,coarse_dirt=true,rooted_dirt=true,podzol=true,mycelium=true}
local function accessBlock(seen)
  return seen and (SEARCH_STONE[seen.block] or SEARCH_SOIL[seen.block] or seen.ore==true)
end
local function airBlock(seen) return seen and (seen.block=='air' or seen.block=='cave_air' or seen.block=='void_air') end

-- Reconcile one already issued access cut before any new excavation. Access
-- is not ore yield; desired resources still need the extraction receipt.
function goalSkills.resolveAccess(request,search,persist)
  local dig=search.dig
  local cut=dig and dig.pending
  if not cut then return true end
  local view,why=inspectBlock(cut.x,cut.y,cut.z)
  if not view then return false,why or 'the retained access cut is unavailable' end
  if view.block==cut.block then return false,'the retained access cut has not finished' end
  if not airBlock(view) then return false,'the retained access cut changed to another block' end
  local inventory=inspectInventory()
  local used=false
  for _,s in ipairs(inventory and inventory.items or {}) do
    if s.item==cut.tool and s.custom==false and s.damage>cut.damage then used=true end
  end
  if not used then return false,'the opened access face has no confirmed tool-use receipt' end
  dig.opened=dig.opened or {};dig.opened[#dig.opened+1]={x=cut.x,y=cut.y,z=cut.z,block=cut.block}
  dig.pending=nil;persist(request)
  collectDrops(3,40,{cobblestone=true,cobbled_deepslate=true,dirt=true},cut)
  return true
end

-- At most three actually walked stair steps form one local discovery leg.
-- Direction is chosen without ore locations; buried ore never supplies a
-- destination. Only natural adjacent cells with dry stable support qualify.
function goalSkills.prospectLeg(request,search,persist,prepare,move)
  move=move or goTo
  if (search.workHops or 0)>=mining.explore.hops then return false,'segment' end
  search.visited,search.blocked=search.visited or {},search.blocked or {}
  if #search.visited>=mining.explore.memory then return false,'the finite resource search has exhausted its reached-area budget' end
  local dig=search.dig
  if dig and dig.pending then
    local seen=inspectBlock(dig.pending.x,dig.pending.y,dig.pending.z)
    if airBlock(seen) then return goalSkills.resolveAccess(request,search,persist) end
  end
  if not dig then
    if not me.onGround or math.abs(me.y-math.floor(me.y+.05))>.2 then return false,'prospecting needs observed grounded footing' end
    dig={steps=0,opened={},attempted={}}
    search.dig=dig;persist(request)
  end
  if not dig.cells then
    local fx,fy,fz=math.floor(me.x),math.floor(me.y+.05),math.floor(me.z)
    local directions={{1,0},{0,1},{-1,0},{0,-1}}
    if dig.heading then table.insert(directions,1,dig.heading) end
    local protection=settlement.protection(settlement.get())
    for _,d in ipairs(directions) do
      local x,z=fx+d[1],fz+d[2]
      local key=x..','..(fy-1)..','..z
      local safe=not dig.attempted[key] and goalSkills.searchInside(request.origin,{x=x+.5,y=fy-1,z=z+.5}) and
        (not search.mineDomain or mining.inDomain(search.mineDomain,x+.5,fy-1,z+.5)) and
        not settlement.protectedBy(protection,{x0=x,x1=x,z0=z,z1=z})
      for _,station in pairs(request.stations or {}) do
        local p=station.position
        if p and math.abs(p.x-x)<=1 and math.abs(p.z-z)<=1 then safe=false end
      end
      local support=inspectBlock(x,fy-2,z)
      if not accessBlock(support) or mining.hazard(support) then safe=false end
      local cells={}
      for y=fy+1,fy-1,-1 do
        local view=inspectBlock(x,y,z)
        if (request.reservedBlocks or {})[x..','..y..','..z] or not view or (not airBlock(view) and not accessBlock(view)) or mining.hazard(view) or
            not airBlock(view) and goalSkills.routeSupport(request,x,y,z) then safe=false end
        cells[#cells+1]={x=x,y=y,z=z}
      end
      if safe then
        dig.cells,dig.index,dig.destination,dig.stand,dig.heading=cells,1,{x=x+.5,y=fy-1,z=z+.5},goalPoint(),d
        persist(request);break
      end
      dig.attempted[key]=true;persist(request)
    end
    if not dig.cells then return false,'no dry stable unprotected adjacent staircase fits the bounded search' end
  end
  if not move(dig.stand.x,dig.stand.z,.2,600,nil,dig.stand.y) then return false,'the retained access standing cell is no longer reachable' end
  while dig.index<=#dig.cells do
    local p=dig.cells[dig.index]
    local seen,why=inspectBlock(p.x,p.y,p.z)
    if not seen then return false,why end
    if not airBlock(seen) then
      if seen.visible~=true then return false,'the next access face is not actually visible from the reached standing cell' end
      if seen.ore==true then
        -- After a preceding cut exposes ore, let the normal visible-resource
        -- path inspect it. Never clear valuable ore merely to continue digging.
        dig.attempted[pointKey(dig.destination)]=true;dig.cells=nil;persist(request)
        return true
      end
      if not accessBlock(seen) or mining.hazard(seen) then return false,'the next natural access face is no longer safe' end
      local ok,why=prepare(seen.requiresTool and seen.harvestTools or mining.prospectTools)
      if not ok then return false,why end
      if not move(dig.stand.x,dig.stand.z,.2,600,nil,dig.stand.y) then return false,'cannot return to the prepared access face' end
      seen=inspectBlock(p.x,p.y,p.z)
      if not seen or not accessBlock(seen) or seen.ore or mining.hazard(seen) then return false,'the access face changed during preparation' end
      local tool=mining.carriedTool(seen.requiresTool and seen.harvestTools or mining.prospectTools)
      local meta=tool and tools.carried(tool)
      if not meta then return false,'the ordinary access tool cannot be confirmed' end
      if not mining.hold(tool) then return false,'the ordinary access tool is not held' end
      dig.pending={x=p.x,y=p.y,z=p.z,block=seen.block,tool=tool.item,damage=meta.damage};persist(request)
      local opened
      if SEARCH_SOIL[seen.block] then opened=mineAt(p.x,p.y,p.z,300,seen.block)
      else opened,why=mining.breakBlock(p.x,p.y,p.z,seen.block,300,seen.harvestTools,nil,'opening goal access') end
      local view=inspectBlock(p.x,p.y,p.z)
      if not airBlock(view) then return false,why or 'the natural access face did not open' end
      local resolved,why=goalSkills.resolveAccess(request,search,persist)
      if not resolved then return false,why end
      return true
    end
    dig.index=dig.index+1;persist(request)
  end
  local target=dig.destination
  local site=Site.new()
  if not site:scan(math.floor(target.x)-2,target.y-1,math.floor(target.z)-2,math.floor(target.x)+2,target.y+2,math.floor(target.z)+2) or
      not mining.standable(site,math.floor(target.x),target.y,math.floor(target.z)) then return false,'the excavated step is not safely supported' end
  if not move(target.x,target.z,.2,240,nil,target.y) or not me.onGround or math.abs(me.y-target.y)>.2 then
    return false,'the excavated step was not actually reached'
  end
  dig.steps=dig.steps+1;dig.cells=nil;persist(request)
  if dig.steps>=3 then
    search.visited[#search.visited+1]=goalPoint();search.workHops=(search.workHops or 0)+1
    goalSkills.archiveAccess(search);persist(request)
  end
  return true
end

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

-- Minimum inputs held before the future sequence begins. A later confirmed
-- recipe supplies its own output; it must not also be reserved as old stock.
function goalSkills.futureInputs(chain,index)
  local future={}
  for later=#chain,index+1,-1 do
    local step=chain[later]
    local produced=step.gather or step.batches*step.output_count
    future[step.item]=math.max(0,(future[step.item] or 0)-produced)
    for name,n in pairs(step.use or {}) do future[name]=(future[name] or 0)+n end
  end
  return future
end

function goalSkills.recipePlan(item,needed,available)
  local candidates=crafting.candidates(available)
  -- The host can acquire ordinary cobblestone even before it owns a pickaxe.
  -- Probe that real adapter against tagged recipes; this is not usable stock.
  local stone=false
  for _,name in ipairs(candidates) do if name=='cobblestone' then stone=true end end
  if not stone and #candidates<crafting.maxCandidates then candidates[#candidates+1]='cobblestone' end
  local observed,why=lookupRecipe(item,candidates)
  if not observed then return nil,nil,why end
  local plan,why,permanent=crafting.choose(observed,needed,available,item,#candidates>0)
  if not plan then return nil,nil,why,permanent end
  local steps,after=crafting.chain(plan,available,candidates,item)
  return steps,after,not steps and 'missing ingredients for '..crafting.label(item) or nil,false,plan
end

function goalSkills.settleToolPreparation()
  local _,work=jobs.toolPreparation()
  if work and not (work.toolAcquisition and not work.toolAcquisition.returned) and
      tools.observe() and (crafting.plainCount(work.item) or -1)>=work.plainTarget and
      countItem('^'..work.item..'$')>=work.target then jobs.toolPreparation(nil,true) end
end

local function finishToolSmelting(owner,work,available)
  local pending=memory.get('metal_batch')
  if pending and pending.requestId and owner~='request:'..pending.requestId then
    return false,'the furnace is finishing another request'
  end
  if not pending and (available[work.metal.item] or 0)>=work.metal.target then
    work.metal=nil;jobs.toolPreparation(work,true)
    return true
  end
  local ok,why,batches=smeltSuppliedMetals(work.metal.item,nil,work.metal.count)
  if not ok then return false,why end
  if not batches or batches<1 then return false,'the required tool metal is not yet confirmed from the furnace' end
  work.metal=nil;jobs.toolPreparation(work,true)
  return true
end

-- A recipe prerequisite uses the existing natural-tree/replant receipt. Never
-- treat a recipe probe as stock or discard a cut when the enclosing task yields.
local function returnRecipeTimber(work,persist)
  local t=work.timber;local p=t.origin
  if not p then return false,'the tool timber has no retained return origin' end
  if not me.onGround or math.abs(me.y-p.y)>.2 or (me.x-p.x)^2+(me.z-p.z)^2>.3^2 then
    local ok,why=goTo(p.x,p.z,.3,900,p.y)
    if not ok then return false,why or 'the tool timber return path is blocked' end
  end
  if not me.onGround or math.abs(me.y-p.y)>.2 or (me.x-p.x)^2+(me.z-p.z)^2>.35^2 then
    return false,'the tool timber return was not actually reached'
  end
  t.returned=true;persist(work);return true
end

-- Only the current recipe's ordinary replant stock may fund its new cut.
-- Recheck exact observed source slots; mixed carried stock cannot be placed
-- safely by the inherited item-based sapling placer.
local function toolSaplings(work,tree)
  local need,item=forestry.need(tree)
  local owner=jobs.toolPreparation()
  local function missing()
    if not tools.observe() then return nil,'replant inventory cannot be inspected' end
    local plain=crafting.plainCount(item)
    if not plain or plain~=countItem('^'..item..'$') then return nil,'protected or unknown carried saplings cannot fund this cut' end
    local held=math.max(storage.reserved(item,nil,owner),storage.requestedOutstanding(item,true,nil,owner))
    return math.max(0,held+need-plain)
  end
  local short,why=missing()
  if not short then return false,why end
  if short==0 then return true end
  for _,chest in ipairs(storage.sources('wood')) do
    if eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)>23 and not approachContainer(chest.x,chest.y,chest.z) then return false,'the shared replant saplings are unreachable' end
    local view,reason=inspectBlock(chest.x,chest.y,chest.z)
    if not view or not view.items then return false,reason or 'shared replant saplings cannot be inspected' end
    for _,stack in ipairs(view.items) do
      if stack.item==item then
        if type(stack.custom)~='boolean' or type(stack.slot)~='number' then return false,'shared replant sapling metadata is unknown' end
        if not stack.custom and stack.count>0 then
          local _,error=storage.transfer(chest,item,'withdraw',math.min(short,stack.count),stack.slot,nil,true)
          if error then return false,error end
          short,why=missing()
          if not short then return false,why end
          if short==0 then return true end
        end
      end
    end
  end
  return false,'need ordinary unreserved replant saplings in usable shared Wood storage'
end

local function finishRecipeTimber(work,persist,checkSaplings,allowHand)
  local t=work.timber
  if t.done then return returnRecipeTimber(work,persist) end
  local cut=forestry.pendingCut()
  if cut and cut.pass~=t.pass then return false,'another forestry cut is unfinished' end
  if not cut then
    for _,r in ipairs(forestry.records()) do
      if r.pass==t.pass and r.felled then t.done=true;persist(work);return returnRecipeTimber(work,persist) end
    end
  end
  local hand=cut and cut.hand
  if not hand and (not cut or cut.phase=='cutting') then
    local function usable()
      tools.observe();local axe=bestTool('axe')
      return axe and tools.carriedCondition(axe)=='healthy' and storage.requestedOutstanding(axe.item,true)==0
    end
    local axeReady=usable()
    if allowHand and not axeReady then
      local view=inspectInventory()
      hand=view and treeHarvest.emptyHotbarSlot(view.items)~=nil
    end
    if not hand then
      if not axeReady then
        local ok,why=tools.fetchHealthy('axe',function(name) return storage.requestedOutstanding(name,true)==0 end)
        if not ok then return false,why or (allowHand and
          'need a healthy unreserved ordinary axe or a confirmed empty hotbar slot' or
          'need a healthy unreserved ordinary axe to finish the tool timber') end
      end
      tools.arrange('axe')
      if not usable() then return false,'the required ordinary axe is no longer available' end
    elseif cut then
      cut.hand=true;memory.set('forestry_cut',cut)
    end
  end
  local got,why,pending,felled
  if cut then got,why,pending,felled=forestry.finishCut()
  else
    local tree;tree,why=forestry.inspect(t.x,t.y,t.z,t.pass)
    if not tree then return false,why end
    local ready;ready,why=checkSaplings(work,tree)
    if not ready then return false,why end
    local short;got,why,short,pending,felled=forestry.fell(tree,t.pass,hand)
  end
  if pending or not felled then return false,why or 'the tool-material tree is not yet confirmed felled' end
  t.done=true;persist(work)
  return returnRecipeTimber(work,persist)
end

local function carriedRecipeSaplings(_,tree)
  local need,item=forestry.need(tree)
  return (forestry.availableSaplings(item) or 0)>=need,'need ordinary unreserved saplings for this tree'
end

local function chooseRecipeTimber(item,needed,available,pass,carriedOnly)
  local seen,checked={},0
  for _,b in ipairs(findBlocks('*_log',24) or {}) do
    local key=b.x..','..b.z
    if not seen[key] and checked<6 then
      seen[key]=true;checked=checked+1
      local visible=true
      if carriedOnly then
        local block=inspectBlock(b.x,b.y,b.z)
        visible=block and block.visible==true
      end
      local tree=visible and forestry.inspect(b.x,b.y,b.z,pass)
      if tree then
        local logItem=tree.species..'_log'
        local probe={};for name,n in pairs(available) do probe[name]=n end
        local potential=carriedOnly and math.min(8,tree.height*#tree.cells) or 8
        probe[logItem]=(probe[logItem] or 0)+potential
        local chain=goalSkills.recipePlan(item,needed,probe)
        local logs=0
        for _,step in ipairs(chain or {}) do logs=logs+((step.use or {})[logItem] or 0) end
        if chain and logs>(available[logItem] or 0) and logs<=8 then
          local need,sapling=forestry.need(tree)
          local plain=crafting.plainCount(sapling)
          -- Existing placement chooses by item. Mixed/custom or reserved
          -- saplings therefore cannot fund this new prerequisite.
          if plain and plain==countItem('^'..sapling..'$') and (available[sapling] or 0)>=need and
              (not carriedOnly or carriedRecipeSaplings(nil,tree)) then
            return {pass=pass,x=tree.x,y=tree.y,z=tree.z,origin=goalPoint()},logItem,logs,sapling,need
          end
        end
      end
    end
  end
end

local function saveToolTimber(work) jobs.toolPreparation(work,true) end

local function prepareToolTimber(item,work,available,owner,allowHand)
  -- The first quarry tool needs timber before it can obtain stone.
  if item~='wooden_pickaxe' or work.timber then return false end
  if forestry.pendingCut() then return false,'another forestry cut is unfinished' end
  local axe=bestTool('axe')
  local axeSource=axe and tools.carriedCondition(axe)=='healthy' and storage.requestedOutstanding(axe.item,true)==0 or #storage.chests('tools')>0
  if not allowHand and not axeSource then return false,'need a healthy unreserved ordinary axe or known shared Tools storage to gather the tool timber' end
  local t,logItem,logs,sapling,need=chooseRecipeTimber(item,math.max(1,work.target-countItem('^'..item..'$')),
    available,owner..':tool-timber:'..tick,allowHand and not axeSource)
  if not t then return false,'need reachable natural timber and ordinary unreserved replant saplings for the basic tool' end
  work.reserve={[logItem]=logs,[sapling]=need}
  work.timber=t;saveToolTimber(work)
  return finishRecipeTimber(work,saveToolTimber,toolSaplings,allowHand)
end

function goalSkills.craftTimber(request,output,persist,needed,available)
  local function save() persist(request) end
  if output.timber then
    if output.timber.returned then return false end
  else
    if forestry.pendingCut() then return false,'another forestry cut is unfinished' end
    local t,logItem,logs=chooseRecipeTimber(output.item,needed,available,'request:'..request.id..':craft-timber:'..tick,true)
    if not t then return false end
    output.timber=t
    output.ingredientReserve=output.ingredientReserve or {}
    output.ingredientReserve[logItem]=math.max(logs,output.ingredientReserve[logItem] or 0)
    save()
  end
  return finishRecipeTimber(output,save,carriedRecipeSaplings,true)
end

-- Use the same typed, plain-slot recipe executor as requested crafting.
-- Reservations stay with the enclosing work while intermediate recipes yield.
local function acquireToolInput(request,work,item,count)
  request=request or work
  request.materialOrigin=work.materialOrigin or request.materialOrigin
  local function persist(r)
    work.materialOrigin=r.materialOrigin
    jobs.toolPreparation(work,true)
  end
  return goalSkills.acquireResource(request,work,item,count,persist,'toolAcquisition')
end

local function prepareFieldIronPick(request,work,recipe,available)
  if recipe.incomplete then return false end
  for _,part in ipairs(recipe.missing) do
    if part.accepted.iron_ingot then
      local short=part.count-(available.raw_iron or 0)
      if short>0 then
        if work.toolAcquisition then return false,'the acquired raw iron is no longer available' end
        -- Complete the lower tool before taking ownership of the iron recipe.
        local ok,why=goalSkills.prepareMiningTool({'stone_pickaxe'},true)
        if not ok then return false,why end
        work.reserve={raw_iron=part.count}
        for name,n in pairs(recipe.use) do work.reserve[name]=n end
        saveToolTimber(work)
        return acquireToolInput(request,work,'raw_iron',short)
      end
      work.reserve=recipe.use
      work.ingredientReserve=work.reserve
      work.metalPreparation={item='iron_ingot',count=part.count,field=true,prior=work.reserve}
      saveToolTimber(work)
      return true
    end
  end
  return false
end

function goalSkills.craftOrdinaryTool(item,preparedMetal,upgrade)
  goalSkills.settleToolPreparation()
  local owner,work,request=jobs.toolPreparation()
  if not owner then return false,'tool preparation needs an executing task' end
  if work and work.item~=item then return false,'another tool recipe is still unfinished' end
  local fieldMining=request and request.kind=='mine_ore' and request.autoDiscover and not memory.get('house')
  local quarryPick=item=='wooden_pickaxe' and (fieldMining or request and request.kind=='structure' and request.material=='cobblestone')
  local function retained(name,observed)
    return math.max(storage.reserved(name,nil,owner,observed),storage.requestedOutstanding(name,true,nil,owner,observed))
  end
  local supplies,unavailable,reachedStorage=storage.census(true)
  if not tools.observe() then return false,'ordinary tool ingredient metadata is unavailable' end
  local plain=crafting.plainCount(item)
  if plain==nil then return false,'ordinary tool metadata is unavailable' end
  work=work or {item=item,target=countItem('^'..item..'$')+1,plainTarget=plain+1,reserve={},upgrade=upgrade}
  local names,available={},{}
  for _,stack in ipairs(inventory) do names[stack.item]=true end
  for name in pairs(supplies) do names[name]=true end
  do
    local observed=goalSkills.reservationSnapshot()
    for name in pairs(names) do
      local n=crafting.plainCount(name)
      if n==nil then return false,'ordinary tool ingredient metadata is unavailable' end
      available[name]=math.max(0,n+(supplies[name] and supplies[name].count or 0)-retained(name,observed))
    end
  end
  if work.timber and not work.timber.returned then
    local ok,why=finishRecipeTimber(work,saveToolTimber,toolSaplings,quarryPick)
    if not ok then return false,why end
    return goalSkills.craftOrdinaryTool(item,preparedMetal,upgrade)
  end
  if work.metalPreparation then
    local function persist()
      work.reserve=work.ingredientReserve
      saveToolTimber(work)
    end
    local ok,why=goalSkills.fieldMetalInputs(request,work,supplies,persist)
    if not ok then return false,why end
    return goalSkills.craftOrdinaryTool(item,true,upgrade)
  end
  if work.metal then
    local ok,why=finishToolSmelting(owner,work,available)
    if not ok then return false,why end
    return goalSkills.craftOrdinaryTool(item,true)
  end
  local candidates=goalSkills.metalCandidates(available,crafting.candidates(available),true)
  local fieldUpgrade=item=='stone_pickaxe' and (fieldMining or request and request.kind=='craft' and not memory.get('house'))
  if fieldUpgrade and not (available.cobblestone and available.cobblestone>0) then candidates[#candidates+1]='cobblestone' end
  if #candidates>crafting.maxCandidates then return false,'too many tool ingredient alternatives to verify' end
  local observed,why=lookupRecipe(item,candidates)
  if not observed or observed.complete==false or observed.remainders_reported~=true then
    return false,why or 'the tool recipe observation is incomplete'
  end
  local needed=math.max(1,work.target-countItem('^'..item..'$'),work.plainTarget-plain)
  local recipe;recipe,why=crafting.choose(observed,needed,available,item,true)
  if not recipe then return false,why end
  local search={remaining=crafting.maxPlanBranches}
  local chain=crafting.chain(recipe,available,candidates,item,nil,nil,search)
  if not chain then
    for _,alternative in ipairs(observed.recipes or {}) do
      if alternative.id~=recipe.recipe then
        local plan=crafting.plan(alternative,needed,available,true,item)
        if plan then chain=crafting.chain(plan,available,candidates,item,nil,nil,search) end
        if chain then break end
      end
    end
  end
  if work.toolAcquisition and not work.toolAcquisition.returned then
    local acquisition=work.toolAcquisition
    local trip=acquisition.trip
    -- An Overworld portal's later supply scan can finish at a different
    -- authorized chest from an already completed, exhausted prospecting trip.
    -- Only a grounded, freshly reached storage position can settle that case.
    local safeStorage=request and request.kind=='portal' and not request.portalMining and
      not memory.get('mine_exit') and reachedStorage and me.onGround and
      math.abs(me.y-reachedStorage.y)<=.2 and distanceTo(reachedStorage.x,reachedStorage.z)<=.3
    if trip and trip.exhausted and trip.returned and safeStorage and not acquisition.returning and
        acquisition.step and not acquisition.step.cut and not acquisition.step.sourceApproach then
      if not chain then return false,RESOURCE_SEARCH_EXHAUSTED end
      acquisition.returned=true
      jobs.toolPreparation(work,true)
    else
      if chain then acquisition.returning=true;jobs.toolPreparation(work,true) end
      local ok,why=acquireToolInput(request,work)
      if not ok then return false,why end
      return goalSkills.craftOrdinaryTool(item,preparedMetal,upgrade)
    end
  end
  if not chain and not preparedMetal then
    if fieldMining and item=='iron_pickaxe' then
      local ok,why=prepareFieldIronPick(request,work,recipe,available)
      if ok then return goalSkills.craftOrdinaryTool(item,nil,upgrade) end
      if why then return false,why end
    end
    -- One bounded existing furnace batch, then re-observe the actual ingots.
    -- Do not credit its output as delivery of the enclosing mining goal.
    for _,part in ipairs(recipe.missing or {}) do
      local choices={}
      for raw,ingot in pairs(storage.metalRecipes) do
        if part.accepted[ingot] and (available[raw] or 0)>=part.count and part.count<=8 then
          choices[#choices+1]={raw=raw,item=ingot,count=part.count}
        end
      end
      table.sort(choices,function(a,b) return a.raw<b.raw end)
      if choices[1] then
        work.reserve=recipe.use;work.metal={item=choices[1].item,count=choices[1].count,target=(available[choices[1].item] or 0)+choices[1].count}
        jobs.toolPreparation(work,true)
        local ok,why=finishToolSmelting(owner,work,available)
        if not ok then return false,why end
        return goalSkills.craftOrdinaryTool(item,true)
      end
    end
  end
  if not chain then
    for _,part in ipairs(recipe.missing or {}) do
      local names={}
      for name in pairs(part.accepted) do if mining.kinds[name] then names[#names+1]=name end end
      if fieldUpgrade and part.accepted.cobblestone and mining.carriedTool(mining.prospectTools) then
        local projected={}
        for name,n in pairs(available) do projected[name]=n end
        projected.cobblestone=(projected.cobblestone or 0)+part.count
        if crafting.chain(recipe,projected,candidates,item) then names[#names+1]='cobblestone' end
      end
      table.sort(names)
      if names[1] then
        work.reserve={}
        for name,n in pairs(recipe.use) do work.reserve[name]=n end
        work.reserve[names[1]]=(work.reserve[names[1]] or 0)+part.count
        jobs.toolPreparation(work,true)
        local ok,why=acquireToolInput(request,work,names[1],part.count)
        if not ok then return false,why end
        return goalSkills.craftOrdinaryTool(item,preparedMetal,upgrade)
      end
    end
    local ok,reason=prepareToolTimber(item,work,available,owner,quarryPick)
    if ok then return goalSkills.craftOrdinaryTool(item,preparedMetal,upgrade) end
    return false,reason or (#unavailable>0 and 'some shared tool ingredients are unobserved' or 'need ordinary unreserved ingredients for '..crafting.label(item))
  end
  for _,step in ipairs(chain) do
    if step.gather and not mining.carriedTool({'wooden_pickaxe','stone_pickaxe','iron_pickaxe','diamond_pickaxe','netherite_pickaxe'}) then
      return false,'need a healthy ordinary pickaxe before gathering tool materials'
    end
  end
  for index,step in ipairs(chain) do
    local future=goalSkills.futureInputs(chain,index)
    local function reserve(remaining)
      work.reserve={}
      for name,n in pairs(future) do work.reserve[name]=n end
      for name,n in pairs(remaining) do work.reserve[name]=(work.reserve[name] or 0)+n end
      jobs.toolPreparation(work,true)
    end
    reserve(step.use or {})
    local ok
    if step.gather then ok,why=gatherCobblestone(countItem("^cobblestone$")+step.gather)
    else
      local target=countItem('^'..step.item..'$')+step.batches*step.output_count
      local function floor(name) return retained(name)+(future[name] or 0) end
      if (quarryPick or fieldMining) and step.item==item and step.table then
        ok,why=goalSkills.makeRequestRecipe(request,work,item,target,step,supplies,reserve,
          function() jobs.toolPreparation(work,true) end,floor,retained)
      else ok,why=crafting.make(step.item,target,step,supplies,reserve,true,floor) end
    end
    if not ok then return false,why end
  end
  if not tools.observe() or (crafting.plainCount(item) or -1)<work.plainTarget or countItem('^'..item..'$')<work.target then
    return false,'the new ordinary tool was not confirmed'
  end
  jobs.toolPreparation(nil,true)
  return true
end

local GOAL_GROUND={grass_block=true,dirt=true,coarse_dirt=true,podzol=true,rooted_dirt=true,mycelium=true,moss_block=true,mud=true,
  stone=true,deepslate=true,granite=true,diorite=true,andesite=true,tuff=true}

local function fieldStationGround(c,expected)
  if settlement.protected({x0=c.x,x1=c.x,z0=c.z,z1=c.z}) then return nil end
  for _,p in ipairs(players or {}) do
    if (p.x-c.x-.5)^2+(p.z-c.z-.5)^2<1 and math.abs(p.y-c.y)<2 then return nil end
  end
  local block=inspectBlock(c.x,c.y,c.z)
  local above=inspectBlock(c.x,c.y+1,c.z)
  local floor=inspectBlock(c.x,c.y-1,c.z)
  if block and block.block==(expected or 'air') and above and above.block=='air' and
      floor and GOAL_GROUND[floor.block] and floor.fluidAdjacent==false and not floor.fallingAbove then return floor.block end
end

local function findFieldStation(label,heldCell,bounds)
  local stand=goalPoint()
  if not stand.grounded or math.abs(stand.y-math.floor(stand.y+.05))>.2 then
    return nil,'a field '..label..' needs observed level ground'
  end
  local x,y,z=math.floor(stand.x),math.floor(stand.y+.05),math.floor(stand.z)
  local site=Site.new()
  if not site:scan(x-3,y-1,z-3,x+3,y+2,z+3) then return nil,'the field '..label..' surroundings are unavailable' end
  for _,d in ipairs({{2,0},{-2,0},{0,2},{0,-2}}) do
    local cell={x=x+d[1],y=y,z=z+d[2]}
    local footprint=bounds and cell.x>=bounds[1] and cell.x<=bounds[4] and cell.z>=bounds[3] and cell.z<=bounds[6]
    local floor=not footprint and not sameTableCell(heldCell,cell) and fieldStationGround(cell)
    if floor and placementFrom(site,stand.x,stand.y+1.27,stand.z,cell.x,y,cell.z,nil,true,true) then
      return {cell=cell,floor=floor,stand=stand}
    end
  end
  return nil,'there is no empty unprotected ground nearby for a field '..label
end

local function placeFieldStation(work,item,label,retained,reserve,confirm)
  local c,p=work.cell,work.stand
  if not goTo(p.x,p.z,.3,900,nil,p.y) then return false,'the retained field '..label..' approach is blocked' end
  local site=Site.new()
  if not site:scan(c.x-3,c.y-1,c.z-3,c.x+3,c.y+2,c.z+3) or fieldStationGround(c)~=work.floor or
      not placementFrom(site,me.x,me.y+1.27,me.z,c.x,c.y,c.z,nil,true,true) then
    return false,'the field '..label..' has no safe placement face from the retained approach'
  end
  local slot,why=goalSkills.plainSlot(item)
  if not slot then return false,why end
  local have=tools.observe() and crafting.plainCount(item)
  if type(have)~='number' or have<=retained(item) then return false,'no ordinary unreserved field '..label..' is confirmed' end
  work.pending={before=have};reserve({[item]=1})
  local function verify(selected)
    if fieldStationGround(c)~=work.floor or not tools.observe() or crafting.plainCount(item)~=have or have<=retained(item) then return false end
    for _,s in ipairs(inventory) do
      if s.slot==selected and s.item==item then
        local meta=tools.carried(s)
        return meta and meta.custom==false
      end
    end
    return false
  end
  local placed=placeAt(site,c.x,c.y,c.z,'^'..item..'$',{slot=slot,belowOnly=true,verify=verify})
  local seen=inspectBlock(c.x,c.y,c.z)
  local count=tools.observe() and crafting.plainCount(item)
  if placed and seen and seen.block==item and count==have-1 then return confirm() end
  return false,'the field '..label..' placement is awaiting confirmation'
end

-- An ordinary field table is one prerequisite of this accepted output. The
-- selected cell and inventory delta survive reload. It is neither a furniture
-- repair nor a claim on somebody else's table.
function goalSkills.fieldStation(request,output,supplies,available,following,persist,toolFloor)
  local work=output.fieldStation
  local holdKey=toolFloor and 'reserve' or 'ingredientReserve'
  if not work then
    local why
    local metal=output.metalPreparation
    local furnace=metal and metal.field and metal.station
    work,why=findFieldStation('table',furnace and furnace.cell,request.structurePlan and request.structurePlan.bounds)
    if not work then return false,why end
    work.prior,work.bench=output[holdKey] or {},{item='crafting_table'}
    output.fieldStation=work;persist(request)
  end
  local c,bench=work.cell,work.bench
  local item='crafting_table'
  local function retained(name)
    local base=toolFloor and toolFloor(name) or math.max(storage.reserved(name,request.id),storage.requestedOutstanding(name,true,request.id))
    return base+(work.prior[name] or 0)
  end
  local function reserve(remaining)
    local held={}
    for name,n in pairs(work.prior) do held[name]=n end
    for name,n in pairs(remaining or {}) do held[name]=(held[name] or 0)+n end
    output[holdKey]=held;persist(request)
  end
  local function confirm()
    work.position=c;work.pending=nil
    memory.set('crafting_table',c)
    reserve()
    return true
  end
  if work.position or work.pending then
    local seen=inspectBlock(c.x,c.y,c.z)
    local have=tools.observe() and crafting.plainCount(item)
    if seen and seen.block==item and (work.position or have==work.pending.before-1) then return confirm() end
    if work.position or not seen or seen.block~='air' or have~=work.pending.before then
      return false,'the retained field table cannot be confirmed'
    end
  end
  local function saveTimber() reserve(bench.ingredientReserve) end
  if bench.timber and not bench.timber.returned then
    return goalSkills.craftTimber(request,bench,saveTimber)
  end
  if fieldStationGround(c)~=work.floor then return false,'the retained field table site changed' end
  local have=tools.observe() and crafting.plainCount(item)
  if type(have)~='number' then return false,'ordinary field table inventory is unavailable' end
  if have<=retained(item) then
    local budget={}
    for name,n in pairs(available) do budget[name]=math.max(0,n-(work.prior[name] or 0)) end
    local chain,after=goalSkills.recipePlan(item,1,budget)
    if not chain then
      local ok,why=goalSkills.craftTimber(request,bench,saveTimber,1,budget)
      if ok then return true end
      return false,why or 'the field table needs four ordinary unreserved planks'
    end
    -- The held inputs were excluded from station spending. They still belong
    -- to the following recipe, including inputs fetched before a failed walk.
    for name,n in pairs(work.prior) do after[name]=(after[name] or 0)+math.min(n,available[name] or 0) end
    if not crafting.chain(following,after,crafting.candidates(after),output.item) and
        crafting.chain(following,available,crafting.candidates(available),output.item) then
      return false,'making the field table would spend materials needed for the accepted recipe'
    end
    for _,step in ipairs(chain) do
      if step.table or step.gather then return false,'the field table needs a table-free ordinary recipe' end
    end
    for index,step in ipairs(chain) do
      local future=goalSkills.futureInputs(chain,index)
      local target=countItem('^'..step.item..'$')+step.batches*step.output_count
      local ok,why=crafting.make(step.item,target,step,supplies,function(remaining)
        local need={}
        for name,n in pairs(future) do need[name]=n end
        for name,n in pairs(remaining) do need[name]=(need[name] or 0)+n end
        reserve(need)
      end,true,function(name) return retained(name)+(future[name] or 0) end,true)
      if not ok then return false,why end
    end
  end
  return placeFieldStation(work,item,'table',retained,reserve,confirm)
end

function goalSkills.fieldMetalInputs(request,output,supplies,persist)
  local work=output.metalPreparation
  local key=tostring(request.id)..':'..output.item
  local function save() persist(request) end
  local function fail(why)
    output.preparationBlocker=why;save()
    return false,why
  end
  if work.finished then
    storage.saveMetalBatch(key,nil)
    output.metalPreparation=nil;save()
    return true
  end
  local batch=storage.metalBatch(key)
  if batch and batch.owner~=request.id then return fail('the retained field batch belongs to another request') end
  if not batch then
    local why
    local station=work.station
    if not station then
      station,why=findFieldStation('furnace')
      if not station then return fail(why) end
      work.station=station;save()
    end
    local recipe
    recipe,why=storage.fieldMetalRecipe(work.item,work.count,supplies,key)
    if not recipe then return fail(why) end
    local function retained(name)
      return math.max(storage.reserved(name,request.id),storage.requestedOutstanding(name,true,request.id))+(work.prior[name] or 0)
    end
    local function reserve(remaining)
      local held={}
      for name,n in pairs(work.prior) do held[name]=n end
      for name,n in pairs(remaining or {}) do held[name]=(held[name] or 0)+n end
      output.ingredientReserve=held;save()
    end
    local function confirm()
      work.furnace=station.cell;station.pending=nil;reserve()
      return true
    end
    local function quarry(count)
      return goalSkills.acquireResource(request,work,'cobblestone',count,persist,'stationStone')
    end
    local c=station.cell
    if not work.furnace and station.pending then
      local seen=inspectBlock(c.x,c.y,c.z)
      local have=tools.observe() and crafting.plainCount('furnace')
      if seen and seen.block=='furnace' and have==station.pending.before-1 then
        confirm()
      elseif not seen or seen.block~='air' or have~=station.pending.before then
        return fail('the retained field furnace placement cannot be confirmed')
      end
    end
    if not work.furnace then
      if work.stationStone and not work.stationStone.returned then
        local ok,why=quarry(0)
        if not ok then return fail(why) end
      end
      if fieldStationGround(c)~=station.floor then return fail('the retained field furnace site changed') end
      local have=tools.observe() and crafting.plainCount('furnace')
      if type(have)~='number' then return fail('ordinary furnace inventory is unavailable') end
      if have<=retained('furnace') then
        local budget={}
        for _,s in ipairs(inventory) do
          local meta=tools.carried(s)
          if meta and meta.custom==false then budget[s.item]=(budget[s.item] or 0)+s.count end
        end
        for name,s in pairs(supplies) do budget[name]=(budget[name] or 0)+s.count end
        for name,n in pairs(budget) do budget[name]=math.max(0,n-retained(name)) end
        local chain,_,_,_,plan=goalSkills.recipePlan('furnace',1,budget)
        local step=chain and #chain==1 and chain[1]
        if not step or step.gather then
          local gap=plan and not plan.incomplete and #plan.missing==1 and plan.missing[1]
          if work.stationStone or not gap or not gap.accepted.cobblestone or gap.count>8 or not mining.carriedTool(mining.prospectTools) then
            return fail('the field furnace needs ordinary unreserved recipe materials')
          end
          reserve({cobblestone=(plan.use.cobblestone or 0)+gap.count})
          local ok,why=quarry(gap.count)
          if not ok then return fail(why) end
          return goalSkills.fieldMetalInputs(request,output,storage.census(true),persist)
        end
        local ok
        ok,why=goalSkills.makeRequestRecipe(request,output,'furnace',countItem('^furnace$')+1,step,supplies,reserve,persist,retained)
        if not ok then return fail(why) end
      end
      local ok
      ok,why=placeFieldStation(station,'furnace','furnace',retained,reserve,confirm)
      if not ok then return fail(why) end
    end
    local seen=inspectBlock(c.x,c.y,c.z)
    if fieldStationGround(c,'furnace')~=station.floor or not seen or not seen.items or #seen.items>0 or
        ((seen.burnTicks or 0)>0 and not output.fieldFurnace) then
      return fail('the retained field furnace is unavailable or already in use')
    end
    recipe,why=storage.fieldMetalRecipe(work.item,work.count,{},key)
    if not recipe then return fail(why) end
    recipe.furnace=c;recipe.floor=station.floor;recipe.owner=request.id
    storage.saveMetalBatch(key,recipe)
  end
  local ok,why=smeltSuppliedMetals(work.item,nil,work.count,key)
  if not ok then return fail(why) end
  batch=storage.metalBatch(key)
  if not batch or batch.collected<=0 or batch.remaining~=0 then return fail('field furnace output is not confirmed') end
  local held={}
  for name,n in pairs(work.prior) do held[name]=n end
  held[batch.output]=(held[batch.output] or 0)+batch.collected
  output.ingredientReserve=held
  output.fieldFurnace=work.station
  output.preparationBlocker=nil
  -- Record the released batch before removing the transfer state. Re-entry
  -- can repeat this assignment without granting another batch of ingots.
  work.finished=batch.collected;save()
  storage.saveMetalBatch(key,nil)
  output.metalPreparation=nil;save()
  return true
end

local function confirmedStructureSupply(material,have)
  return math.min(have-material.baseline,material.fetched+(material.mined or 0)-material.used)
end
function goalSkills.structure(request,persist,provide)
  local relative,why=goalSkills.geometry(request.structure)
  if not relative then return false,why end
  local material=request.material
  if type(material)~='string' or not material:match('^[a-z0-9_]+$') then return false,'missing exact building material' end
  local definition,why=lookupRecipe(material)
  if not definition or definition.building_block~=true then return false,why or 'the requested material is not a stable full building block' end
  local function count(slot)
    local seen,why=inspectInventory()
    if not seen then return nil,why end
    local n,selected=0,false
    for _,s in ipairs(seen.items or {}) do
      if s.item==material and s.custom==false then
        n=n+s.count
        if s.slot==slot then selected=true end
      end
    end
    return n,nil,selected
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
                placementFrom(site,x+.5,y+1.27,z+.5,c.x,c.y,c.z,nil,true) then spots[#spots+1]={x=x+.5,y=y,z=z+.5} end
          end end
          coroutine.yield()
        end
        table.sort(spots,function(a,b) return (a.x-me.x)^2+(a.y-me.y)^2+(a.z-me.z)^2<(b.x-me.x)^2+(b.y-me.y)^2+(b.z-me.z)^2 end)
        local reached=false
        for _,s in ipairs(spots) do
          if goTo(s.x,s.z,.2,180,nil,s.y) and
              not bodyOverlaps(me.x,me.y,me.z,c.x,c.y,c.z) and
              placementFrom(site,me.x,me.y+1.27,me.z,c.x,c.y,c.z,nil,true) then reached=true;break end
        end
        if not reached then return false,'no supported reachable placement face for the next structure block' end
        local slot,why=goalSkills.plainSlot(material)
        if not slot then return false,why end
        local before,why=count()
        if not before then return false,why end
        local options={slot=slot}
        local materials=request.materials and request.materials[material]
        if materials then
          if confirmedStructureSupply(materials,before)<=0 then return false,'the accepted structure has no verified material left to place' end
          options.verify=function()
            local actual,_,selected=count(slot)
            return actual==before and selected
          end
        end
        c.before=before;persist(request)
        local ok=placeAt(site,c.x,c.y,c.z,'^'..material..'$',options)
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
local function aimResource(x,y,z,height)
  local deadline,confirmed=tick+20,0
  while tick<deadline do
    lookAt(x+.5,height or y+.5,z+.5)
    if lookingAt(x,y,z) then
      confirmed=confirmed+1
      if confirmed>=2 then return true end
    else confirmed=0 end
    coroutine.yield()
  end
  return false
end

function goalSkills.extract(request,step,persist,match,prepare,move)
  move=move or goTo
  step.harvested=step.harvested or 0
  local function approach(p,radius,timeout,ore)
    local avoidSupport={x=ore.x,y=ore.y,z=ore.z}
    return move(p.x,p.z,radius,timeout,nil,p.y,nil,nil,nil,avoidSupport)
  end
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
      local retained=step.sourceApproach
      if retained then
        local p=retained.feet
        if math.abs(me.y-p.y)>.2 or (me.x-p.x)^2+(me.z-p.z)^2>1 then
          local ok,why=approach(p,.3,900,retained)
          if not ok then return false,why or 'the retained observed resource approach is blocked' end
        end
        local seen=inspectBlock(retained.x,retained.y,retained.z)
        if not seen then return false,'the retained observed resource is unavailable' end
        step.sourceApproach=nil;persist(request)
      end
      local selected
      local rejected
      for _,pattern in ipairs(step.patterns or {'*'..step.item..'_ore'}) do
        for _,p in ipairs(findBlocks(pattern,12) or {}) do
          if not (request.reservedBlocks or {})[p.x..','..p.y..','..p.z] and
              (not request.origin or goalSkills.searchInside(request.origin,p)) and
              (not step.mineOrigin or mining.inDomain(step.mineOrigin,p.x+.5,p.y,p.z+.5)) and
              not goalSkills.routeSupport(request,p.x,p.y,p.z) then
            local seen=inspectBlock(p.x,p.y,p.z)
            if seen and match(seen,p,true) then
              local why=mining.hazard(seen)
              if not why then
                local sourceFeet=goalPoint()
                step.sourceApproach={x=p.x,y=p.y,z=p.z,block=seen.block,feet=sourceFeet};persist(request)
                local prepared,reason=prepare(seen.harvestTools)
                if not prepared then return false,reason end
                if math.abs(me.y-sourceFeet.y)>.2 or (me.x-sourceFeet.x)^2+(me.z-sourceFeet.z)^2>1 then
                  local returned,why=approach(sourceFeet,.3,900,p)
                  if not returned then return false,why or 'the observed resource has no currently supported return route after tool preparation' end
                end
                step.sourceApproach=nil;persist(request)
                local site=Site.new()
                if site:scan(p.x-4,p.y-3,p.z-4,p.x+4,p.y+4,p.z+4) then
                  for i,spot in ipairs(mining.spots(site,p.x,p.y,p.z,settlement.get())) do
                    if i>6 then break end
                    if approach({x=spot.x+.5,y=spot.y,z=spot.z+.5},.2,180,p) and
                        not goalSkills.routeSupport(request,p.x,p.y,p.z) then
                      local fresh=inspectBlock(p.x,p.y,p.z)
                      if fresh and fresh.block==seen.block and match(fresh,p) and not mining.hazard(fresh) and
                          aimResource(p.x,p.y,p.z,spot.aimY) then
                        if not step.mineOrigin then step.mineOrigin=goalPoint();persist(request) end
                        selected={x=p.x,y=p.y,z=p.z,block=seen.block,harvest=fresh.harvestTools,aimY=spot.aimY,stand=goalPoint()};break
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
      if not selected then return false,rejected or 'no visible safely reachable source of '..crafting.label(step.item)..' was found in the received nearby world','source_missing' end
      if oldDrops() then return false,'existing loose '..crafting.label(step.item)..' makes fresh mining yield ambiguous; no new block was broken' end
      selected.before=plain()
      if selected.before==nil then return false,'ordinary mining inventory metadata is unavailable' end
      if not mining.carriedTool(selected.harvest) then return false,'the required mining tool cannot be observed' end
      selected.stage='breaking';step.cut=selected;persist(request);active=selected
    end
    if active.stage=='breaking' then
      local seen=inspectBlock(active.x,active.y,active.z)
      if not seen then return false,'the retained mining block is unavailable' end
      if seen.block==active.block then
        if (request.reservedBlocks or {})[active.x..','..active.y..','..active.z] then return false,'the retained mining block belongs to the accepted structure' end
        if goalSkills.routeSupport(request,active.x,active.y,active.z) then return false,'the retained mining block now supports an actually walked return route' end
        if not match(seen,active) or mining.hazard(seen) then return false,'the retained mining block is no longer safe' end
        local stand=active.stand
        if stand and (math.abs(me.y-stand.y)>.2 or (me.x-stand.x)^2+(me.z-stand.z)^2>.01) then
          local reached,why=approach(stand,.08,900,active)
          if not reached then return false,why or 'the retained clear mining pose is no longer reachable' end
        end
        if goalSkills.routeSupport(request,active.x,active.y,active.z) then return false,'the retained mining block now supports an actually walked return route' end
        if not aimResource(active.x,active.y,active.z,active.aimY) then
          return false,'the retained resource is no longer in clear sight; its block receipt is preserved'
        end
        local function bindTool(slot)
          local meta
          for _,stack in ipairs(inventory) do
            if stack.slot==slot then meta=tools.carried(stack);break end
          end
          if not meta or meta.count~=1 or meta.custom~=false or type(meta.damage)~='number' or type(meta.maxDamage)~='number' then
            return false,'the selected mining tool could not be confirmed'
          end
          if active.toolSlot~=slot or active.tool~=meta.item or active.damage~=meta.damage or active.maxDamage~=meta.maxDamage then
            active.toolSlot,active.tool,active.damage,active.maxDamage=slot,meta.item,meta.damage,meta.maxDamage
            persist(request)
          end
          return true
        end
        local ok,why=mining.breakBlock(active.x,active.y,active.z,active.block,300,active.harvest,active.aimY,'mining requested resource',nil,bindTool)
        if not ok then return false,why end
      elseif seen.block~='air' and seen.block~='cave_air' then return false,'the retained mining block changed before its break was confirmed' end
      local view=inspectInventory()
      local worn=false
      for _,s in ipairs(view and view.items or {}) do
        if type(active.toolSlot)=='number' and s.slot==active.toolSlot and s.item==active.tool and s.custom==false and s.count==1 and
            s.maxDamage==active.maxDamage and type(active.damage)=='number' and s.damage==active.damage+1 then
          worn=true;break
        end
      end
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
  local function shortfall()
    local have=tools.observe() and mining.plainCount(item)
    if type(have)~='number' then return nil,'ordinary building inventory is unavailable' end
    if have<m.baseline then return nil,'the original carried building stock changed' end
    return needed-confirmedStructureSupply(m,have)
  end
  local function quarry(count)
    return goalSkills.acquireResource(request,m,item,count,function(r)
      m.mined=m.structureAcquisition.step.harvested or 0
      persist(r)
    end,'structureAcquisition')
  end
  local work=m.structureAcquisition
  local exhausted=work and work.trip and work.trip.exhausted and work.trip.returned and not work.step.cut
  if work and not work.returned and not exhausted then
    local mined,why=quarry(0)
    if not mined then return false,why end
  end
  local deficit,why=shortfall()
  if not deficit then return false,why end
  if deficit<=0 then return true end
  m.supplyAt=m.supplyAt or goalPoint()
  persist(request)
  storage.discoverLabels()
  local reserved=math.max(storage.reserved(item,request.id),storage.requestedOutstanding(item,true,request.id))
  local keep,connections=math.max(0,reserved-m.baseline),{}
  for _,source in ipairs(storage.sources(storage.category(item) or 'stone')) do
    if deficit<=0 then break end
    if eyeDistance(source.x+.5,source.y+.5,source.z+.5)>23 and not approachContainer(source.x,source.y,source.z) then
      return false,'the shared building supplies are unreachable'
    end
    local view,why=inspectBlock(source.x,source.y,source.z)
    if not view or not view.items then return false,why or 'shared building supplies cannot be inspected' end
    local first,error=storage.firstStockRead(connections,source.x..','..source.y..','..source.z,view)
    if first==nil then return false,error end
    for _,s in ipairs(first and view.items or {}) do
      if s.item==item and type(s.custom)~='boolean' then return false,'building supply stack metadata is unavailable' end
      if deficit>0 and s.item==item and s.custom==false then
        local held=math.min(keep,s.count)
        keep=keep-held
        local take=math.min(deficit,s.count-held)
        if take>0 then
          local function verify()
            local current,why=inspectBlock(source.x,source.y,source.z)
            if not current or not current.items then return false,why or 'the shared building chest is unavailable' end
            local peer,old=current.chestPeer,view.chestPeer
            if (peer==nil)~=(old==nil) or peer and (peer.x~=old.x or peer.y~=old.y or peer.z~=old.z) then
              return false,'the shared building chest connection changed'
            end
            if math.max(storage.reserved(item,request.id),storage.requestedOutstanding(item,true,request.id))>reserved then
              return false,'another accepted material reservation changed'
            end
            for _,stack in ipairs(current.items) do
              if stack.slot==s.slot and stack.item==item and stack.custom==false and stack.count>=held+take then return true end
            end
            return false,'the ordinary unreserved building slot changed'
          end
          local _,why=jobs.transfer('goal_structure_supply',source,item,'withdraw',take,s.slot,
            {id=request.id,before=m.fetched},nil,true,verify)
          request.materials=load(request.id).materials;m=request.materials[item]
          if why or memory.get('__transfer') then return false,why or 'the building supply transfer is still pending' end
          deficit,why=shortfall()
          if not deficit then return false,why end
        end
      end
    end
  end
  local p=m.supplyAt
  if not goTo(p.x,p.z,.3,900,nil,p.y) then return false,'the original building supply approach is no longer reachable' end
  if deficit<=0 then return true end
  if item~='cobblestone' then return false,'need '..deficit..' more ordinary '..crafting.label(item)..' in usable shared storage' end
  if exhausted then return false,RESOURCE_SEARCH_EXHAUSTED end
  for _=1,2 do
    local mined,why=quarry(deficit)
    if not mined then return false,why end
    local remaining,why=shortfall()
    if not remaining then return false,why end
    if remaining>=deficit then return false,'the acquired cobblestone was not confirmed in ordinary inventory' end
    if remaining<=0 then return true end
    deficit=remaining
  end
  return false,'some cobblestone is ready at the building site; more exposed stone is still needed'
end
-- Explicit portal contact follows a real Minecraft path. Ordinary navigation
-- keeps treating portal membranes as unsuitable destinations; only this short
-- observed frame crossing uses normal move/jump inputs through those cells.

function goalSkills.enterPortal(f,dimension,deadline)
  if type(f)~='table' or (f.axis~='x' and f.axis~='z') or
      math.type(f.x)~='integer' or math.type(f.y)~='integer' or math.type(f.z)~='integer' or
      type(dimension)~='string' or type(deadline)~='number' or tick>=deadline then
    return false,'need an observed portal frame and remaining approach time'
  end
  local function at(u,v) return f.x+(f.axis=='x' and u or 0),f.y+v,f.z+(f.axis=='z' and u or 0) end
  local function within(x,y,z)
    local u=f.axis=='x' and x-f.x or z-f.z
    return (f.axis=='x' and z==f.z or f.axis=='z' and x==f.x) and u>=0 and u<=1 and y>=f.y and y<=f.y+2
  end
  local view,why=inspectSurvival()
  if not view or view.dimension~=dimension then return false,why or 'the portal approach dimension changed' end
  if tick>=deadline then return false,'the portal approach time expired' end
  if distanceTo(f.x+.5,f.z+.5)>6 or math.abs(me.y-f.y)>3 then return false,'need a nearby supported portal approach first' end
  local site=Site.new()
  if not site:scan(f.x-3,f.y-2,f.z-3,f.x+(f.axis=='x' and 4 or 3),f.y+4,f.z+(f.axis=='z' and 4 or 3)) then
    return false,'the portal frame observation is unavailable'
  end
  for u=0,1 do
    for v=0,2 do local x,y,z=at(u,v);if site:get(x,y,z)~='nether_portal' then return false,'the observed portal is no longer lit' end end
    for _,v in ipairs({-1,3}) do local x,y,z=at(u,v);if site:get(x,y,z)~='obsidian' then return false,'the observed portal frame changed' end end
  end
  for _,u in ipairs({-1,2}) do for v=0,2 do
    local x,y,z=at(u,v);if site:get(x,y,z)~='obsidian' then return false,'the observed portal side changed' end
  end end
  if tick>=deadline then return false,'the portal approach time expired' end
  jobs.checkpoint({phase='approaching the observed Nether portal'})
  if tick>=deadline then return false,'the portal approach time expired' end
  local path;path,why=minecraftPath(f.x+.5,f.z+.5,.2,nil,f.y)
  if not path or not path.reached then return false,why or 'no complete Minecraft path into the portal' end
  local contact=false
  for _,n in ipairs(path.nodes or {}) do
    if tick>=deadline then return false,'the portal approach time expired' end
    local nx,ny,nz=math.floor(n.x),math.floor(n.y+.01),math.floor(n.z)
    if not site:get(nx,ny-1,nz) then return false,'the portal path leaves the observed approach' end
    if site:get(nx,ny,nz)=='nether_portal' or site:get(nx,ny+1,nz)=='nether_portal' then
      if not within(nx,ny,nz) or not within(nx,ny+1,nz) then return false,'the path touches another portal or its upper edge' end
      local untilTick=math.min(deadline,tick+180)
      local lastRead=tick-5
      while distanceTo(n.x,n.z)>.2 or not me.onGround or math.abs(me.y-n.y)>.2 do
        if tick>=untilTick then return false,'the observed portal step did not finish in time' end
        local bx,by,bz=me.x,me.y,me.z
        jobs.checkpoint({phase='walking through the observed Nether portal'})
        if tick>=untilTick then return false,'the portal approach time expired' end
        if (me.x-bx)^2+(me.z-bz)^2>.2^2 or math.abs(me.y-by)>.2 then return false,'the portal path changed after a checkpoint' end
        if blocks.name(0,0,0)=='nether_portal' and within(math.floor(me.x),math.floor(me.y),math.floor(me.z)) then contact=true end
        if tick-lastRead>=5 then
          view,why=inspectSurvival();lastRead=tick
          if not view then return false,why end
          if view.dimension~=dimension then return contact,'dimension changed during portal contact' end
        end
        if tick>=untilTick then return false,'the portal approach time expired' end
        local dx,dy,dz=nx-math.floor(me.x),ny-math.floor(me.y),nz-math.floor(me.z)
        if blocks.name(dx,dy-1,dz)~='obsidian' or blocks.name(dx,dy,dz)~='nether_portal' or blocks.name(dx,dy+1,dz)~='nether_portal' then
          return false,'the portal step no longer has its observed frame and support'
        end
        lookAt(n.x,me.y+EYE_HEIGHT,n.z);move(math.min(1,distanceTo(n.x,n.z)*2),0)
        if n.y>me.y+.2 and me.onGround then jump() end
        coroutine.yield()
      end
      contact=true
    else
      local ok;ok,why=goTo(n.x,n.z,.2,math.min(180,deadline-tick),n.y)
      if not ok then return false,why or 'the ordinary portal approach is blocked' end
    end
  end
  return contact,contact and 'actual portal contact' or 'the path did not reach the observed portal'
end

-- An explicitly requested short Nether visit returns through the observed
-- arrival frame. Build-only requests never enter it. Coordinates are scoped
-- to their actual dimension; received portal cells are not hidden targets.
local function tripDimension()
  local view,why=inspectSurvival()
  return view and view.dimension,why
end
local function tripFrame()
  local cells,why=findBlocks('nether_portal',6)
  if not cells then return nil,why or 'the arrival portal observation is unavailable' end
  local lo,hi
  for _,p in ipairs(cells) do
    if not lo then lo={x=p.x,y=p.y,z=p.z};hi={x=p.x,y=p.y,z=p.z}
    else for _,k in ipairs({'x','y','z'}) do lo[k]=math.min(lo[k],p[k]);hi[k]=math.max(hi[k],p[k]) end end
  end
  if not lo or #cells~=6 or hi.y-lo.y~=2 then return nil,'need one fully observed six-cell arrival portal' end
  local axis=hi.x-lo.x==1 and hi.z==lo.z and 'x' or hi.z-lo.z==1 and hi.x==lo.x and 'z'
  if not axis then return nil,'the arrival portal orientation is ambiguous' end
  lo.axis=axis;return lo
end
local function tripExit(f)
  local site=Site.new()
  if not site:scan(f.x-2,f.y-2,f.z-2,f.x+3,f.y+2,f.z+3) then return false,'the portal exit terrain is unavailable' end
  local deadline=tick+600
  local exits=f.axis=='x' and {{f.x,f.z-1},{f.x,f.z+1},{f.x+1,f.z-1},{f.x+1,f.z+1}} or
    {{f.x-1,f.z},{f.x+1,f.z},{f.x-1,f.z+1},{f.x+1,f.z+1}}
  for _,p in ipairs(exits) do
    -- A constructed frame stands one block above its surrounding floor;
    -- a generated arrival platform may be level with the opening's feet.
    for y=f.y,f.y-1,-1 do
    if tick>=deadline then return false,'the supported portal exit time expired' end
    if mining.standable(site,p[1],y,p[2]) then
      local reached=goTo(p[1]+.5,p[2]+.5,.15,deadline-tick,nil,y)
      if reached and me.onGround and math.abs(me.y-y)<=.2 and distanceTo(p[1]+.5,p[2]+.5)<=.2 and
          blocks.name(0,0,0)~='nether_portal' then return true end
    end
    end
  end
  return false,'no observed supported exit from the portal was actually reached'
end
local function tripCross(f,from,to)
  local dim,why=tripDimension()
  if dim==to then return true end
  if dim~=from then return false,why or 'the trip dimension is not the expected portal side' end
  local ok;ok,why=goalSkills.enterPortal(f,from,tick+600)
  if not ok then return false,why end
  for _=1,120 do
    dim,why=tripDimension()
    if dim==to then return true end
    if dim~=from then return false,why or 'the portal led to an unexpected dimension' end
    jobs.checkpoint({phase='waiting for the actual portal dimension transition'})
    coroutine.yield()
  end
  return false,'no natural portal dimension transition was observed'
end
function goalSkills.portalTripPending()
  for _,r in ipairs(memory.get('requests') or {}) do
    if r.trip and not r.trip.returned and (r.trip.entered or r.trip.stage~='prepare') then return true end
  end
  return false
end
function goalSkills.visitPortal(r)
  local dim,why=tripDimension()
  if not dim then return false,why or 'the current dimension is unknown' end
  if not r.trip then
    if dim~='minecraft:overworld' then return false,'start this round trip from the observed Overworld base' end
    r.trip={stage='prepare',home=goalPoint()};portal.save(r)
  end
  local t=r.trip
  if t.stage=='prepare' then
    if dim~='minecraft:overworld' then return false,'the portal preparation dimension changed' end
    -- Reuse a completed shared portal from this bot's actual records without
    -- taking its material receipt or editing/rebuilding somebody's frame.
    for _,old in ipairs(memory.get('requests') or {}) do
      if old.id~=r.id and old.kind=='portal' and old.status=='done' and old.portal and old.portal.lit and
          distanceTo(old.portal.x,old.portal.z)<=48 and math.abs(me.y-old.portal.y)<=12 then
        local p=old.portal
        if goTo(p.x+1.5,p.z-1.5,.15,600,nil,p.y) and portal.verify(old) then
          t.entry={x=p.x+1,y=p.y+1,z=p.z,axis='x'};break
        end
      end
    end
    if not t.entry then
      local ok,notice;ok,why,notice=portal.run(r)
      if not ok then return false,why,notice end
      for _,latest in ipairs(memory.get('requests') or {}) do if latest.id==r.id then r=latest;break end end
      t=r.trip
      local p=r.portal
      t.entry={x=p.x+1,y=p.y+1,z=p.z,axis='x'}
      local registry=settlement.get();registry.buildings[r.buildingId].state='complete';memory.set('settlement',registry)
    end
    t.stage='outbound';portal.save(r)
  end
  if t.stage=='outbound' then
    if dim=='minecraft:overworld' then
      local f=t.entry
      if not goTo(f.x+.5,f.z-1.5,.15,600,nil,f.y-1) then return false,'the recorded portal approach is not reachable' end
    end
    local ok;ok,why=tripCross(t.entry,'minecraft:overworld','minecraft:the_nether')
    if not ok then return false,why end
    t.entered=true;t.stage='arrival';portal.save(r)
  end
  if t.stage=='arrival' or t.stage=='cooldown' then
    dim,why=tripDimension()
    if dim~='minecraft:the_nether' then return false,why or 'the observed Nether arrival dimension changed' end
    if not t.arrival then
      t.arrival,why=tripFrame()
      if not t.arrival then return false,why end
      portal.save(r)
    end
    local ok;ok,why=tripExit(t.arrival)
    if not ok then return false,why end
    if t.stage=='arrival' then t.remaining=320;t.stage='cooldown';portal.save(r) end
    -- Remaining actual outside ticks are durable; wall-clock jumps/reloads
    -- cannot prematurely declare vanilla cooldown complete. A partial five
    -- tick interval can only be repeated conservatively after interruption.
    while t.remaining>0 do
      jobs.checkpoint({phase='outside the portal before the requested return',remaining=t.remaining})
      dim,why=tripDimension()
      if dim~='minecraft:the_nether' or blocks.name(0,0,0)=='nether_portal' then return false,why or 'the safe outside cooldown position changed' end
      local elapsed=math.min(5,t.remaining);waitTicks(elapsed)
      t.remaining=t.remaining-elapsed;portal.save(r)
    end
    t.stage='return';portal.save(r)
  end
  if t.stage=='return' then
    local ok;ok,why=tripCross(t.arrival,'minecraft:the_nether','minecraft:overworld')
    if not ok then return false,why end
    t.stage='home';portal.save(r)
  end
  if t.stage=='home' then
    dim,why=tripDimension()
    if dim~='minecraft:overworld' then return false,why or 'the return dimension is not the Overworld' end
    local ok;ok,why=tripExit(t.entry)
    if not ok then return false,why end
    if not goTo(t.home.x,t.home.z,.3,1200,nil,t.home.y) or not me.onGround or
        math.abs(me.y-t.home.y)>.3 or distanceTo(t.home.x,t.home.z)>.35 then return false,'the final supported route back to the recorded departure is blocked' end
    t.returned=true;t.stage='complete';portal.save(r)
  end
  return t.entered==true and t.returned==true
end

local function stockKey(c) return c.x..","..c.y..","..c.z end

-- One live inventory can be observed through either lid of a joined chest.
-- Keep reading registered anchors to detect a connection changed mid-scan.
local function firstStockRead(connections,key,seen)
  local peer=seen.chestPeer and stockKey(seen.chestPeer) or key
  if (connections[key] and connections[key]~=peer) or
      (connections[peer] and connections[peer]~=key) then
    return nil,"shared chest connection changed during stock check"
  end
  local first=connections[key]==nil
  connections[key],connections[peer]=peer,key
  return first
end

local function portalHave(item)
  if item~='flint_and_steel' then return crafting.plainCount(item) end
  local v=inspectInventory();if not v or not v.items then return nil end
  local n=0
  for _,s in ipairs(v.items) do
    if s.item==item and s.custom==false and type(s.damage)=='number' and type(s.maxDamage)=='number' and s.maxDamage-s.damage>=2 then n=n+s.count end
  end
  return n
end
function goalSkills.preparePortal(r,loadRequest,planCraft,reserveCraftInputs,saveRequest)
  if not tools.observe() then return false,'cannot inspect the portal supplies' end
  local miningWork=r.portalMining
  local dig=miningWork and miningWork.search and miningWork.search.dig
  -- A verified, exhausted return can use new shared supplies without
  -- renewing the mine search or claiming its shortfall as mined output.
  local returnedExhausted=miningWork and not miningWork.returned and miningWork.trip and
    miningWork.trip.exhausted and miningWork.trip.returned and not miningWork.returning and
    miningWork.step and miningWork.step.item=='obsidian' and not miningWork.step.cut and not miningWork.step.sourceApproach and
    not (dig and dig.pending) and not r.toolPreparation and not memory.get('mine_exit') and not memory.get('__transfer')
  if miningWork and not miningWork.returned and not returnedExhausted then
    local ok,why,notice=goalSkills.portalObsidian(r,0)
    if not ok then return false,'obsidian acquisition is unfinished: '..tostring(why),notice end
    r=loadRequest(r.id)
    if not tools.observe() then return false,'cannot verify the acquired portal supplies' end
  end
  if storage.requestedOutstanding('flint_and_steel',true,r.id)>0 then return false,'the ignition tool is reserved for other work' end
  for _,item in ipairs({'obsidian','dirt','flint_and_steel'}) do
    local need=item=='obsidian' and 14 or item=='dirt' and 3 or 1
    local have=portalHave(item)
    if have==nil then return false,'ordinary portal supply metadata is unavailable' end
    local m=r.materials[item]
    if not m then
      m={needed=need,used=0,fetched=0,baseline=math.min(have,math.max(storage.reserved(item,r.id),storage.requestedOutstanding(item,true,r.id)))}
      r.materials[item]=m;saveRequest(r)
    end
    if item=='flint_and_steel' and portal.verify(r) then r.portal.lit=true;saveRequest(r);return true end
    local target=m.baseline+m.needed-m.used
    local keep=math.max(0,math.max(storage.reserved(item,r.id),storage.requestedOutstanding(item,true,r.id))-have)
    local observed,connections=true,{}
    for _,chest in ipairs(storage.sources(item=='flint_and_steel' and 'tools' or 'stone')) do
      if have>=target then break end
      local reached=eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)<=23 or approachContainer(chest.x,chest.y,chest.z)
      local v=reached and inspectBlock(chest.x,chest.y,chest.z)
      local first,why
      if v and type(v.items)=='table' then
        first,why=firstStockRead(connections,stockKey(chest),v)
        if first==nil then return false,why end
      else
        observed=false
      end
      for _,s in ipairs(first and v.items or {}) do
        if s.item==item and s.custom==false and (item~='flint_and_steel' or type(s.damage)=='number' and type(s.maxDamage)=='number' and s.maxDamage-s.damage>=2) then
          local retained=math.min(keep,s.count);keep=keep-retained
          local take=math.min(target-have,s.count-retained)
          if take>0 then
            local moved,why=jobs.transfer('portal_material',chest,item,'withdraw',take,s.slot,{id=r.id,fetched=m.fetched},nil,true)
            if why or memory.get('__transfer') then return false,why or 'the portal supply transfer is still pending' end
            r=loadRequest(r.id);m=r.materials[item]
            if not tools.observe() then return false,'cannot verify the portal supply withdrawal' end
            have=portalHave(item)
            if have==nil then return false,'ordinary portal supply metadata is unavailable' end
          end
        elseif s.item==item and type(s.custom)~='boolean' then observed=false end
      end
    end
    if have<target then
      if not observed then return false,'some known shared portal supplies are not reachable or readable right now' end
      if item=='obsidian' then
        if returnedExhausted then return false,'obsidian acquisition is unfinished: '..RESOURCE_SEARCH_EXHAUSTED end
        for _=1,2 do
          local before=have
          local ok,why,notice=goalSkills.portalObsidian(r,target-have)
          if not ok then return false,'obsidian acquisition is unfinished: '..tostring(why),notice end
          r=loadRequest(r.id);m=r.materials[item]
          if not tools.observe() then return false,'cannot verify acquired obsidian' end
          have=portalHave(item)
          if have==nil then return false,'ordinary portal supply metadata is unavailable' end
          if have>=target then break end
          if have<=before then return false,'the acquired obsidian is not confirmed in ordinary inventory' end
        end
        if have<target then return false,'the bounded obsidian work has not supplied the full portal yet' end
      elseif item=='dirt' then return false,'need '..(target-have)..' more ordinary unreserved '..item..' from reachable shared supplies'
      else
      local supplies,unavailable=storage.census(true)
      r.unavailable=#unavailable>0 and crafting.join(unavailable) or nil
      r.materialCraft={item=item,count=target-have,delivered=0};saveRequest(r)
      local output=r.materialCraft
      local plan=planCraft(r,output,target-have,supplies)
      if not plan then return false,output.blocked or output.unsupported or 'need an ordinary usable flint and steel' end
      local ok,why=crafting.make(item,countItem('^'..item..'$')+target-have,plan,supplies,
        function(remaining) reserveCraftInputs(r,output,remaining) end,r.id)
      if not ok then return false,why end
      if not tools.observe() or (portalHave(item) or 0)<target then return false,'the usable ignition tool is not confirmed' end
      r.materialCraft=nil;saveRequest(r)
      end
    end
    jobs.checkpoint({phase='preparing real portal supplies',item=item})
  end
  return true
end

-- Workshop setup shares ordinary recipes and exact-slot material selection
-- with requested crafting. A named workstation is never a spare to place.
function goalSkills.ensureFurnace(house,approach)
  local furnace=memory.get('furnace')
  if furnace then
    local reached=approach(furnace)
    local seen=inspectBlock(furnace.x,furnace.y,furnace.z)
    if seen and seen.block=='furnace' then return furnace end
    return nil,not seen and not reached and 'cannot reach the remembered furnace' or 'remembered furnace is missing or unavailable'
  end
  local registry=settlement.get()
  local workshop=registry.buildings.workshop
  local plan=workshop and (workshop.state=='shell' or workshop.state=='complete') and workshop.plan or house
  if not plan then return nil,'need a base site for a furnace' end
  local cell={x=math.floor((plan.x0+plan.x1)/2),y=plan.floorY+1,z=plan.z0+1,item='furnace'}
  local building=workshop and plan==workshop.plan and workshop or registry.buildings.home
  if building and building~=workshop then
    local p=building.plan
    if not p or p.x0~=plan.x0 or p.x1~=plan.x1 or p.z0~=plan.z0 or p.z1~=plan.z1 or p.floorY~=plan.floorY then building=nil end
  end
  if building==workshop and building then
    if not building.furniture then
      local cells,why=goalSkills.newFurniture(building)
      if not cells then return nil,why end
      building.furniture=cells;registry.buildings.workshop=building;memory.set('settlement',registry)
    end
    local planned
    for _,saved in ipairs(building.furniture) do if saved.item=='furnace' then planned=saved;break end end
    if not planned then return nil,'the workshop has no recorded furnace cell' end
    local checked=goalSkills.fixturePoint(building,planned,building.furniture)
    if not checked or checked.x~=planned.x or checked.z~=planned.z then return nil,'the recorded workshop layout obstructs its entrance; I left it unchanged' end
    cell=planned
  else
    local chosen,why=goalSkills.fixturePoint(building,cell,building and building.furniture)
    if not chosen then return nil,why end
    cell=chosen
  end
  furnace={x=cell.x,y=cell.y,z=cell.z}
  local seen,why=inspectBlock(furnace.x,furnace.y,furnace.z)
  if not seen then return nil,why end
  if seen.block~='air' then return nil,'furnace site is occupied' end
  local function retained(item) return math.max(storage.reserved(item),storage.requestedOutstanding(item,true)) end
  local function ordinary()
    if not tools.observe() then return nil,'cannot inspect ordinary furnace materials' end
    local n=crafting.plainCount('furnace')
    return n and n-retained('furnace'),n==nil and 'ordinary furnace metadata is unavailable' or nil
  end
  local free;free,why=ordinary()
  if free==nil then return nil,why end
  if free<1 then
    local supplies,unavailable=storage.census(true)
    local entry=supplies.furnace
    local keep=math.max(0,retained('furnace')-(crafting.plainCount('furnace') or 0))
    for _,chest in ipairs(entry and entry.chests or {}) do
      if free>=1 then break end
      if approachContainer(chest.x,chest.y,chest.z) then
        local view=inspectBlock(chest.x,chest.y,chest.z)
        for _,stack in ipairs(view and view.items or {}) do
          if stack.item=='furnace' and stack.custom==false then
            local held=math.min(keep,stack.count);keep=keep-held
            if stack.count>held then
              local _,error=storage.transfer(chest,'furnace','withdraw',1,stack.slot,nil,true)
              if error then return nil,error end
              free,why=ordinary();if free==nil then return nil,why end
              if free>=1 then break end
            end
          end
        end
      end
    end
    if free<1 then
      if not tools.observe() then return nil,'cannot inspect ordinary furnace ingredients' end
      local available,names={},{}
      for _,stack in ipairs(inventory) do names[stack.item]=true end
      for item in pairs(supplies) do names[item]=true end
      for item in pairs(names) do
        local plain=crafting.plainCount(item)
        if plain==nil then return nil,'ordinary furnace ingredient metadata is unavailable' end
        available[item]=math.max(0,plain+(supplies[item] and supplies[item].count or 0)-retained(item))
      end
      local candidates=crafting.candidates(available)
      if #candidates>crafting.maxCandidates then return nil,'too many furnace ingredient alternatives to verify' end
      local observation;observation,why=lookupRecipe('furnace',candidates)
      if not observation or observation.complete==false or observation.remainders_reported~=true then return nil,why or 'the furnace recipe observation is incomplete' end
      local recipe;recipe,why=crafting.choose(observation,1,available,'furnace',true)
      if not recipe or recipe.incomplete or #recipe.missing>0 then
        return nil,#unavailable>0 and 'some shared furnace ingredients are unobserved' or why or 'need ordinary unreserved materials for a furnace'
      end
      local ok;ok,why=crafting.make('furnace',countItem('^furnace$')+recipe.batches*recipe.output_count,recipe,supplies,nil,true)
      if not ok then return nil,why end
    end
  end
  free,why=ordinary();if not free or free<1 then return nil,why or 'the prepared ordinary furnace is reserved or unavailable' end
  local slot;slot,why=goalSkills.plainSlot('furnace');if not slot then return nil,why end
  local function verify(selected)
    local n=ordinary();if not n or n<1 then return false end
    for _,stack in ipairs(inventory) do
      if stack.slot==selected then
        local meta=tools.carried(stack)
        return stack.item=='furnace' and meta and meta.custom==false and stack.count>0
      end
    end
    return false
  end
  local site=Site.new()
  if not site:scan(furnace.x-2,plan.floorY,furnace.z-2,furnace.x+2,furnace.y+1,furnace.z+2) or
      not placeFurniture(site,furnace.x,furnace.y,furnace.z,'^furnace$',nil,nil,{slot=slot,verify=verify}) then return nil,'cannot safely place the ordinary furnace' end
  memory.set('furnace',furnace)
  jobs.checkpoint({phase='setting up furnace'})
  return furnace
end

-- The same exact inward waypoint is reserved by fresh furniture layouts and
-- used by navigation. This computes coordinates only; no world query/edit.
function goalSkills.insideDoor(building)
  local e,p=building.entrance,building.footprint
  return {x=e.x<p.x0 and p.x0+1 or e.x>p.x1 and p.x1-1 or e.x,
    y=e.y,z=e.z<p.z0 and p.z0+1 or e.z>p.z1 and p.z1-1 or e.z}
end
function goalSkills.fixturePoint(entry,cell,cells)
  if not entry or not entry.entrance or not entry.footprint then return cell end
  local plan,door=entry.plan,goalSkills.insideDoor(entry)
  local function free(x,z)
    if x<=plan.x0 or x>=plan.x1 or z<=plan.z0 or z>=plan.z1 or x==door.x and z==door.z then return false end
    for _,other in ipairs(cells or {}) do
      if other~=cell and other.x==x and other.z==z then return false end
    end
    return true
  end
  if free(cell.x,cell.z) then return cell end
  local mx,mz=math.floor((plan.x0+plan.x1)/2),math.floor((plan.z0+plan.z1)/2)
  local points={{plan.x0+1,plan.z0+1},{plan.x1-1,plan.z0+1},{plan.x0+1,plan.z1-1},{plan.x1-1,plan.z1-1},
    {mx,plan.z1-1},{plan.x1-1,mz},{plan.x0+1,mz},{mx,plan.z0+1},{mx,mz}}
  for _,p in ipairs(points) do
    if free(p[1],p[2]) then
      local chosen={};for k,v in pairs(cell) do chosen[k]=v end
      chosen.x,chosen.z=p[1],p[2];return chosen
    end
  end
  return nil,'the managed room has no furniture space outside its entrance'
end
function goalSkills.doorEdited(plan, edits)
  return edits[plan.doorX .. "," .. (plan.floorY + 1) .. "," .. plan.doorZ] ~= nil or
    edits[plan.doorX .. "," .. (plan.floorY + 2) .. "," .. plan.doorZ] ~= nil
end

function goalSkills.newFurniture(entry)
  local plan=entry.plan
  local y,furniture=plan.floorY+1
    if entry.id == "workshop" then
      furniture = {
        {x = plan.x0 + 1, y = y, z = plan.z0 + 1, item = "crafting_table"},
        {x = plan.x1 - 1, y = y, z = plan.z0 + 1, item = "chest", category = "stone"},
        {x = plan.x1 - 1, y = y, z = plan.z1 - 1, item = "chest", category = "metals"},
        {x = plan.x0 + 1, y = y, z = plan.z1 - 1, item = "torch"},
        {x = math.floor((plan.x0 + plan.x1) / 2), y = y, z = plan.z0 + 1, item = "furnace"},
      }
    elseif entry.id=="bulk_store" then
      furniture={
        {x=plan.x0+1,y=y,z=plan.z0+1,item="chest",category="stone"},
        {x=plan.x1-1,y=y,z=plan.z0+1,item="chest",category="stone"},
        {x=plan.x0+1,y=y,z=plan.z1-1,item="chest",category="stone"},
        {x=plan.x1-1,y=y,z=plan.z1-1,item="chest",category="wood"},
        {x=math.floor((plan.x0+plan.x1)/2),y=y,z=math.floor((plan.z0+plan.z1)/2),item="torch"},
      }
    elseif entry.requestedKind=="house" then
      furniture={
        {x=plan.x0+1,y=y,z=plan.z0+1,item="crafting_table"},
        {x=plan.x1-1,y=y,z=plan.z0+1,item="chest",category="wood"},
        {x=plan.x0+1,y=y,z=plan.z1-1,item="torch"},
      }
    else
      furniture = {
        {x = plan.x0 + 1, y = y, z = plan.z0 + 1, item = "chest", category = "wood"},
        {x = plan.x1 - 1, y = y, z = plan.z0 + 1, item = "chest", category = "stone"},
        {x = plan.x0 + 1, y = y, z = plan.z1 - 1, item = "torch"},
      }
    end
  for i,cell in ipairs(furniture) do
    local chosen,why=goalSkills.fixturePoint(entry,cell,furniture)
    if not chosen then return nil,why end
    furniture[i]=chosen
  end
  return furniture
end

-- Shared required-tool preparation; skills keeps the public adapter entry.
function goalSkills.prepareMiningTool(harvest,mayCraft,upgrading)
  goalSkills.settleToolPreparation()
  local _,pending=jobs.toolPreparation()
  if mayCraft and pending and pending.upgrade and pending.item=='wooden_pickaxe' then
    local ok,why=goalSkills.craftOrdinaryTool(pending.item,nil,true)
    if not ok then return false,why end
  end
  if mining.carriedTool(harvest) then return true end
  local allowed,kinds,order={},{},{}
  for _,item in ipairs(harvest or {}) do
    allowed[item]=true
    local tier,kind=tools.parse(item)
    if kind then
      if not kinds[kind] then kinds[kind]={}; order[#order+1]=kind end
      kinds[kind][tier]=true
    end
  end
  table.sort(order)
  local reason
  for _,kind in ipairs(order) do
    local tiers=kinds[kind]
    for tier in pairs(tiers) do if tools.upkeepTiers[tier] then tiers=tools.upkeepTiers;break end end
    local ok,why=tools.fetchHealthy(kind,function(item) return allowed[item] and storage.requestedOutstanding(item,true)==0 end,tiers)
    if ok and mining.carriedTool(harvest) then return true end
    reason=reason or why
  end
  if mayCraft then
    for _,kind in ipairs(order) do
      local tiers={}
      for _,tier in ipairs({"stone","wooden","iron"}) do if kinds[kind][tier] then tiers[#tiers+1]=tier end end
      local cheaper=false
      for tier in pairs(kinds[kind]) do if tools.upkeepTiers[tier] then cheaper=true;break end end
      if not cheaper and kinds[kind].diamond then tiers[#tiers+1]='diamond' end
      if #tiers>0 then
        local made,why=tools.craftFresh(kind,tiers,true)
        if made and mining.carriedTool(harvest) then return true end
        reason=why or reason
      end
    end
  end
  -- Only after adequate stock/recipes fail, fetch a basic tool for the
  -- stone recipe's quarry. Do not replace an already owned pending recipe.
  if not upgrading and mayCraft and kinds.pickaxe and kinds.pickaxe.stone and not mining.carriedTool(mining.prospectTools) and
      not select(2,jobs.toolPreparation()) then
    local ready,why=tools.fetchHealthy('pickaxe',function(item)
      return item=='wooden_pickaxe' and storage.requestedOutstanding(item,true)==0
    end,{wooden=true})
    if not ready then ready,why=goalSkills.craftOrdinaryTool('wooden_pickaxe',nil,true) end
    if ready then return goalSkills.prepareMiningTool(harvest,mayCraft,true) end
    reason=why or reason
  end
  return false,reason or "need a healthy "..mining.toolLabel(harvest).." to mine this ore"
end

-- Shared stock observations and staged workshop supplies.
storage = {}

function storage.furnaceFuelUnits(item)
  local units=({coal=8,charcoal=8,stick=0.5,lava_bucket=100,blaze_rod=12})[item]
  if item:match("_planks$") or item:match("_log$") or item:match("_wood$") then return 1.5 end
  return units
end

function storage.metalBatch(key)
  if not key then return memory.get("metal_batch") end
  return (memory.get("field_metal_batches") or {})[key]
end

function storage.saveMetalBatch(key,batch)
  if not key then memory.set("metal_batch",batch);return end
  local batches=memory.get("field_metal_batches") or {}
  batches[key]=batch
  memory.set("field_metal_batches",next(batches) and batches or nil)
end

local function metalHeld(batch,item)
  if not batch then return 0 end
  local n=0
  if batch.input==item then n=n+(batch.inputRemaining or 0) end
  if batch.fuel==item then n=n+(batch.fuelRemaining or 0) end
  if batch.output==item then n=n+(batch.collected or 0) end
  return n
end

function storage.fieldMetalReserved(item,exceptRequest,observed)
  local n=0
  for _,batch in pairs(goalSkills.reserveState("field_metal_batches",observed) or {}) do
    if exceptRequest~=batch.owner then n=n+metalHeld(batch,item) end
  end
  return n
end

-- Only a confirmed field furnace and its own ordinary batch participate.
-- Unexpected slots, quantities or terrain leave the retained custody intact.
local function fieldMetalView(batch)
  local c=batch.furnace
  if fieldStationGround(c,"furnace")~=batch.floor then return nil,"the retained field furnace site changed" end
  local seen,why=inspectBlock(c.x,c.y,c.z)
  if not seen or seen.block~="furnace" or not seen.items then return nil,why or "cannot inspect the retained field furnace" end
  local live,fuel=0,nil
  for _,s in ipairs(seen.items) do
    if s.custom~=false then return nil,"the field furnace contains protected or unverified items" end
    if s.slot==0 and s.item==batch.input or s.slot==2 and s.item==batch.output then
      live=live+s.count
    elseif s.slot==1 and s.item==batch.fuel and s.count<=batch.fuelCount-(batch.fuelRemaining or 0) then
      fuel=s
    else
      return nil,"the field furnace contents changed; I preserved the pending batch"
    end
  end
  if live~=batch.remaining then return nil,"the field furnace quantity changed; I preserved the pending batch" end
  return seen,nil,fuel
end

function storage.metalTransfer(operation,target,item,direction,count,slot,fromSlot,key)
  local ok,reason=jobs.resolveTransfer()
  if not ok then return 0,reason end
  local batch=assert(storage.metalBatch(key))
  local delivered=0
  if batch.requestId then
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.id==batch.requestId then delivered=request.delivered or 0 end
    end
  end
  local verify
  if key then
    verify=function()
      local seen,why=fieldMetalView(batch)
      if not seen then return nil,why end
      if direction=="deposit" and (storage.smeltAvailable(item,key) or 0)<count then
        return nil,"the required ordinary supplies are no longer free"
      end
      return seen
    end
  elseif operation=="load" or operation=="fuel" then verify=function() return storage.checkFurnaceFuel(target) end end
  return jobs.transfer("metal",target,item,direction,count,slot,
    {key=key,operation=operation,remaining=batch.remaining,collected=batch.collected or 0,
      inputRemaining=batch.inputRemaining or 0,fuelRemaining=batch.fuelRemaining or 0,delivered=delivered},fromSlot,true,verify)
end

function storage.metalRetained(item,key)
  local retained=storage.requestedOutstanding(item,true)
  if key then retained=retained-metalHeld(storage.metalBatch(key),item)+storage.workshopReserved(item) end
  return retained
end

function storage.smeltAvailable(item,key)
  local observed,reason=tools.observe()
  if not observed then return nil,reason end
  local plain=mining.plainCount(item)
  if plain==nil then return nil,"carried metal metadata is unavailable" end
  return math.max(0,plain-storage.metalRetained(item,key))
end

function storage.depositMetal(operation,target,item,count,slot,key)
  local total=0
  for _=1,#inventory do
    if total>=count then break end
    local available,reason=storage.smeltAvailable(item,key)
    if available==nil then return total,reason end
    local chosen=storage.plainStack(item)
    if not chosen or available<=0 then break end
    local moved,why=storage.metalTransfer(operation,target,item,"deposit",math.min(count-total,available,chosen.count),slot,chosen.slot,key)
    total=total+moved
    if why or moved==0 then return total,why end
  end
  return total
end

function storage.ordinaryMetalOutput(output)
  return output.item:match("_ingot$") and output.custom==false and
    type(output.count)=="number" and output.count>0
end

-- Existing furnace output is not this request's newly smelted delivery.
-- Persist its exact storage obligation BEFORE the existing owned transfer.
function storage.startMetalOutput(furnace,output)
  if not storage.ordinaryMetalOutput(output) then
    return nil,"the furnace has custom or unverified output; I left it in place"
  end
  local batch={furnace=furnace,output=output.item,remaining=output.count,
    collected=0,inputRemaining=0,fuelRemaining=0,startup=true}
  memory.set("metal_batch",batch)
  return batch
end

function storage.checkFurnaceFuel(furnace)
  local seen,reason=inspectBlock(furnace.x,furnace.y,furnace.z)
  if not seen then return nil,reason or "cannot inspect furnace fuel" end
  local fuel
  for _,stack in ipairs(seen.items or {}) do
    if stack.slot==0 and stack.custom~=false then return nil,storage.protectedFurnaceInput end
    if stack.slot==1 then fuel=stack end
  end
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

function storage.fuelMetalBatch(furnace,key)
  local batch=assert(storage.metalBatch(key))
  local deadline=tick+300*batch.remaining+200
  while tick<deadline do
    local seen,reason,fuel
    if key then seen,reason,fuel=fieldMetalView(batch)
    else seen,reason,fuel=storage.checkFurnaceFuel(furnace) end
    if not seen then return false,reason end
    if storage.metalHeatSufficient(seen,batch.remaining) then
      batch.fuelRemaining=0
      storage.saveMetalBatch(key,batch)
      return true
    end
    if fuel and fuel.item~=batch.fuel then
      for _,stack in ipairs(seen.items or {}) do
        if stack.slot==2 and stack.item==batch.output and stack.custom==false and stack.count>=batch.remaining then
          batch.fuelRemaining=0
          storage.saveMetalBatch(key,batch)
          return true
        end
      end
    end
    if not fuel or fuel.item==batch.fuel then
      local available,why=storage.smeltAvailable(batch.fuel,key)
      if available==nil then return false,why end
      if not key then storage.fetchSmeltInput({batch.fuel},math.max(0,batch.fuelRemaining-available),storage.category(batch.fuel)) end
      if not key and batch.fuel:match("_planks$") then
        local ready,error=storage.prepareWoodFuel(batch.fuel,batch.fuelRemaining)
        if not ready then return false,error end
      end
      local _,error=storage.depositMetal("fuel",furnace,batch.fuel,batch.fuelRemaining,1,key)
      batch=storage.metalBatch(key)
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
function storage.carriedSmeltInput(names,key)
  for _,name in ipairs(names) do
    if countItem("^"..name.."$")>0 then
      local available,why=storage.smeltAvailable(name,key)
      if available==nil then return nil,nil,why end
      if available>0 then return name,math.min(8,available) end
    end
  end
end

function storage.fieldMetalRecipe(output,limit,supplies,key)
  local names={}
  for item,result in pairs(storage.metalRecipes) do
    if result==output then names[#names+1]=item end
  end
  table.sort(names)
  local function available(item,count)
    local carried,why=storage.smeltAvailable(item,key)
    if carried==nil then return nil,why end
    local shared=(supplies[item] or {}).count or 0
    if carried<count and shared>0 then
      local retained=storage.metalRetained(item,key)
      local plain=mining.plainCount(item)
      local keep=math.max(0,retained-plain)
      if shared<=keep then return carried end
      local short=count-carried+keep
      local _,_,blocked=storage.fetchSmeltInput({item},math.min(short,shared),storage.category(item))
      carried,why=storage.smeltAvailable(item,key)
      if carried==nil or carried==0 and blocked then return nil,why or blocked end
    end
    return carried
  end
  local item,amount,why=storage.carriedSmeltInput(names,key)
  if item and amount<limit then
    local n=available(item,limit)
    amount=n and math.max(amount,n) or amount
  elseif not item and not why then
    for _,source in ipairs(names) do
      local n,blocked=available(source,limit)
      if n and n>0 then item,amount=source,n;break end
      if blocked then why=blocked end
    end
  end
  if not item then return nil,why or "need ordinary unreserved raw metal for the field furnace" end
  amount=math.min(limit,amount)
  local function batch(fuel,need)
    return {input=item,output=output,inputRemaining=amount,remaining=0,
      fuel=fuel,fuelCount=need,fuelRemaining=need,collected=0}
  end
  for _,fuel in ipairs({"coal","charcoal"}) do
    local need=math.ceil(amount/storage.furnaceFuelUnits(fuel))
    local n,why=available(fuel,need)
    if n==nil then return nil,why end
    if n>=need then return batch(fuel,need) end
  end
  local fuel,need,blocked=storage.fieldWoodFuel(amount,supplies,key)
  if fuel then return batch(fuel,need) end
  return nil,blocked
end

jobs.registerTransfer("metal",function(receipt,moved)
  local p=receipt.payload
  local batch=assert(storage.metalBatch(p.key),"metal transfer has no batch")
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
    assert(not p.key and receipt.item==batch.output and receipt.direction=="deposit")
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
  storage.saveMetalBatch(p.key,batch)
end)

local metalTransfer=storage.metalTransfer
local carriedMetal=storage.smeltAvailable
local metalDeposit=storage.depositMetal

function smeltSuppliedMetals(wantedOutput, requestId,n,key)
  n=goalSkills.smeltLimit(n);if not n then return false,"invalid limit" end
  local resolved,transferError=jobs.resolveTransfer()
  if not resolved then return false,transferError end
  if wantedOutput and wantedOutput~="iron_ingot" and wantedOutput~="copper_ingot" and wantedOutput~="gold_ingot" then
    return false,"unsupported supplied metal"
  end
  local batch=storage.metalBatch(key)
  local furnace,reason
  if key then
    if not batch or batch.output~=wantedOutput then return false,"the retained field batch is unavailable" end
    furnace=batch.furnace
  else
    if memory.get("charcoal_batch") then return false,"the furnace is finishing a charcoal batch" end
    furnace,reason=ensureFurnace(memory.get("house"))
  end
  if not furnace then return false,reason end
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
        if input.custom~=false then return false,storage.protectedFurnaceInput end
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
        local units=storage.furnaceFuelUnits(existingFuel.item)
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
        fuel=((memory.get("house") or {}).wood or "oak").."_planks"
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
    local checked,why
    if key then checked,why=fieldMetalView(batch)
    else checked,why=storage.checkFurnaceFuel(furnace) end
    if not checked then return false,why end
    local available,why=carriedMetal(batch.input,key)
    if available==nil then return false,why end
    if not key and available==0 then
      storage.fetch("metals","^"..batch.input.."$",math.min(8,batch.inputRemaining))
    end
    local moved,error=metalDeposit("load",furnace,batch.input,math.min(8,batch.inputRemaining),0,key)
    batch=storage.metalBatch(key)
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
  if not key and not storeCollected() then return false,"cannot store smelted metal ingots" end
  if (batch.fuelRemaining or 0)>0 then
    local fueled,why=storage.fuelMetalBatch(furnace,key)
    batch=storage.metalBatch(key)
    if not fueled then return false,why end
  end
  local deadline=tick+300*batch.remaining+200
  while tick<deadline do
    local seen
    if key then seen,reason=fieldMetalView(batch)
    else seen,reason=inspectBlock(furnace.x,furnace.y,furnace.z) end
    if not seen then return false,reason end
    for _,stack in ipairs(seen.items or {}) do
      if stack.slot==0 and not batch.startup then
        if stack.custom~=false then return false,storage.protectedFurnaceInput end
        if stack.item~=batch.input then return false,"the furnace input changed during metal smelting" end
      end
      if stack.slot==2 then
        if stack.item~=batch.output then return false,"the furnace output changed during metal smelting" end
        local moved,error=metalTransfer("collect",furnace,batch.output,"withdraw",math.min(stack.count,batch.remaining),2,nil,key)
        batch=storage.metalBatch(key)
        if error then return false,error end
        if not key and moved==0 and batch.collected>0 and not storeCollected() then
          return false,"cannot store smelted metal ingots"
        end
      end
    end
    if batch.remaining<=0 then
      if key then return true,nil,1 end
      if not storeCollected() then return false,"cannot store smelted metal ingots" end
      memory.set("metal_batch",nil)
      return true,nil,1
    end
    waitTicks(20)
    jobs.checkpoint({phase="smelting supplied metals",remaining=batch.remaining})
  end
  return false,"metal smelting did not finish; the pending batch is preserved"
end

storage.firstStockRead = firstStockRead
storage.protectedFurnaceInput = "the furnace has custom or unverified input; I left it in place"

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

-- Planning views belong to one coroutine for one pass. Execution reads afresh.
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

-- Near-only reads leave unreachable stock unknown; ordinary excludes custom items.
function storage.stock(category, pattern, enough, ordinary, nearOnly)
  local total,unknown,unobserved = 0,false,nil
  local connections={}
  local survey=enough and ownedSurvey()
  for _,chest in ipairs(storage.sources(category,survey and survey.views)) do
    local key=stockKey(chest)
    local cached=survey and survey.views[key]
    local seen, reason = stockView(category,chest,nearOnly or unobserved~=nil)
    local items
    if seen then
      local first,why=firstStockRead(connections,key,seen)
      if first==nil then return nil,why end
      if first then items=seen.items end
    else
      if not survey then return nil,reason end
      -- A failed read cannot settle a shortage. Count any remaining local
      -- evidence before giving up, without starting another walk.
      unobserved=unobserved or reason
    end
    for _, stack in ipairs(items or {}) do
      if stack.item:match(pattern) then
        if not ordinary or stack.custom==false then total=total+stack.count
        elseif stack.custom==nil then unknown=true end
      end
    end
    if not cached and (seen or not nearOnly) then
      jobs.checkpoint({phase = "checking storage", category = category})
    end
    if enough and total>=enough then return total end
  end
  if unobserved then return nil,unobserved end
  if unknown then return nil,"shared item metadata is incomplete" end
  return total
end

-- The public shed near the workshop is the home for staged building timber.
-- Do not choose a player's chest, an unbuilt shed, or a distant overflow.
function storage.worksiteWoodChest()
  local buildings=(memory.get("settlement") or {}).buildings or {}
  local shed=buildings.storage_shed
  local furnace=memory.get("furnace")
  if not storage.sharedCapacityBuilding("storage_shed",shed) or not furnace or
      not buildings.workshop or buildings.workshop.state~="complete" then return nil end
  for _,chest in ipairs(storage.chests("wood")) do
    if storage.capacityGroup(chest)=="storage_shed" and
        (chest.x-furnace.x)^2+(chest.y-furnace.y)^2+(chest.z-furnace.z)^2<=23^2 then return chest end
  end
end

local function nearWoodWorksite(chest,target)
  return (chest.x-target.x)^2+(chest.y-target.y)^2+(chest.z-target.z)^2<=23^2
end

-- Use only categorized chests actually observed during the ordinary stock
-- pass. A general ingredient grant does not authorize moving that stock.
function storage.worksiteTimberBatch(pattern,targetCount)
  local target=storage.worksiteWoodChest()
  local survey=ownedSurvey()
  if not target or not survey then return nil end
  local chests=storage.chests("wood")
  local view=survey.views[stockKey(target)]
  if not view or view.block~="chest" or not view.containerSlots or #view.items>=view.containerSlots then return nil end
  local localStock=0
  for _,chest in ipairs(chests) do
    if nearWoodWorksite(chest,target) then
      local seen=survey.views[stockKey(chest)]
      if not seen or seen.block~="chest" then return nil end
      for _,stack in ipairs(seen.items) do
        if stack.item:match(pattern) then
          if stack.custom==nil then return nil end
          if stack.custom==false then localStock=localStock+stack.count end
        end
      end
      if localStock>=targetCount then return nil end
    end
  end
  for _,chest in ipairs(chests) do
    local seen=survey.views[stockKey(chest)]
    if seen and seen.block=="chest" and not nearWoodWorksite(chest,target) then
      for _,stack in ipairs(seen.items) do
        if stack.item:match(pattern) and stack.custom==false and type(stack.slot)=="number" and
            countItem("^"..stack.item.."$")==0 and storage.reserved(stack.item)==0 and
            storage.requestedOutstanding(stack.item,true)==0 then
          return {schema=1,purpose="worksite_timber",target=target,source=chest,item=stack.item,
            slot=stack.slot,count=math.min(64,targetCount-localStock,stack.count),collected=0,stored=0}
        end
      end
    end
  end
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
  local finished
  if furnace then
    local seen=inspectBlock(furnace.x,furnace.y,furnace.z)
    if not seen or type(seen.items)~="table" then unknown=true else
      for _,stack in ipairs(seen.items) do
        if stack.slot==0 then add(stack,stack)
        elseif stack.slot==2 and seen.block=="furnace" and inventoryKnown and
            not memory.get("charcoal_batch") and storage.ordinaryMetalOutput(stack) then
          finished=stack
        end
      end
    end
  end
  local n=available()
  if n>=enough or not unknown then return n,nil,nil,finished end
  table.sort(unseen)
  -- This is a current incomplete-observation identity, never an inventory
  -- total or a claim that a remote chest exists/is reachable. Reuse the
  -- ordinary smelting executor to inspect it only when inventory is known.
  return nil,"some smelting supplies are unobserved",inventoryKnown and #unseen>0 and table.concat(unseen,";") or nil,finished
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

local function sameStorageCell(a,b)
  return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end

function storage.workshopReserve(item)
  return math.max(storage.reserved(item),storage.requestedOutstanding(item,true))
end

function storage.workshopAvailable(item)
  local observed,why=tools.observe()
  if not observed then return nil,why end
  local plain=crafting.plainCount(item)
  if plain==nil then return nil,"the ordinary workshop supplies are unverified" end
  return math.max(0,plain-storage.workshopReserve(item))
end

local function fetchWorkshopSupply(category,pattern,count)
  for _,chest in ipairs(storage.sources(category)) do
    if eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)<=23 or approachContainer(chest.x,chest.y,chest.z) then
      local seen=inspectBlock(chest.x,chest.y,chest.z)
      for _,stack in ipairs(seen and seen.items or {}) do
        if stack.item:match(pattern) and stack.custom==false and type(stack.slot)=="number" then
          if not tools.observe() then return nil,nil,"cannot inspect the carried workshop supplies" end
          local plain=crafting.plainCount(stack.item)
          if plain==nil then return nil,nil,"the ordinary carried workshop supplies are unverified" end
          local keep=math.max(0,storage.workshopReserve(stack.item)-plain)
          local take=math.min(count,stack.count-keep)
          if take>0 then
            local moved,why=storage.transfer(chest,stack.item,"withdraw",take,stack.slot,nil,true)
            if moved>0 then return stack.item,moved end
            if why then return nil,nil,why end
          end
        end
      end
    end
  end
end

local function fillWorkshopStock(category,item,wanted)
  for _=1,16 do
    local have,why=storage.workshopAvailable(item)
    if not have or have>=wanted then return have,why end
    local _,moved,reason=fetchWorkshopSupply(category,"^"..item.."$",wanted-have)
    if reason then return nil,reason end
    if not moved then return have end
  end
  return storage.workshopAvailable(item)
end

function storage.prepareCharcoalLogs(wanted)
  if not tools.observe() then return nil,nil,"cannot inspect the carried logs" end
  local item,count=nil,0
  for _,stack in ipairs(inventory) do
    if stack.item:match("_log$") then
      local plain=crafting.plainCount(stack.item)
      if plain==nil then return nil,nil,"the ordinary carried logs are unverified" end
      local usable=plain-storage.workshopReserve(stack.item)
      if usable>count then item,count=stack.item,usable end
    end
  end
  if count>0 then return item,math.min(wanted,count) end
  return fetchWorkshopSupply("wood","_log$",wanted)
end

local function prepareWorkshopWood(item,wanted,input,inputCount)
  local have,why=fillWorkshopStock("wood",item,wanted)
  if have==nil then return false,why end
  if have>=wanted then return true end
  local supplies=storage.census(true)
  have,why=storage.workshopAvailable(item)
  if have==nil then return false,why end
  if have>=wanted then return true end
  local names,available={},{}
  local function floor(ingredient)
    return storage.workshopReserve(ingredient)+(ingredient==input and inputCount or 0)
  end
  for _,stack in ipairs(inventory) do names[stack.item]=true end
  for name in pairs(supplies) do names[name]=true end
  for name in pairs(names) do
    if name:match("_planks$") or name:match("_log$") or (name=="stick" and item~="stick") then
      local plain=crafting.plainCount(name)
      if plain==nil then return false,"the ordinary wood ingredients are unverified" end
      available[name]=math.max(0,plain+(supplies[name] and supplies[name].count or 0)-floor(name))
    end
  end
  local missing="need ordinary unreserved supplies for "..crafting.label(item)
  local steps,_,reason=goalSkills.recipePlan(item,wanted-have,available)
  if not steps then return false,reason or missing end
  for i,step in ipairs(steps) do
    if step.gather then return false,missing end
    local future=goalSkills.futureInputs(steps,i)
    local target=countItem("^"..step.item.."$")+step.batches*step.output_count
    local ok,why=crafting.make(step.item,target,step,supplies,nil,true,function(item)
      return floor(item)+(future[item] or 0)
    end,item~="stick") -- Road-post preparation uses an existing workstation.
    if not ok then return false,why end
  end
  local finished,why=storage.workshopAvailable(item)
  if not finished or finished<wanted then return false,why or missing end
  return true
end

function storage.prepareWorkshopSticks(wanted,input,inputCount)
  return prepareWorkshopWood("stick",wanted,input,inputCount)
end

function storage.prepareRoadFences(item,wanted)
  if type(item)~="string" or not item:match("^[a-z0-9_]+_fence$") then return false,"invalid recorded roadside fence" end
  return prepareWorkshopWood(item,wanted)
end

-- Coal and charcoal use separate recipes. Spend only confirmed surplus of
-- each, and retain the same finite number of crafting batches as before.
function makeTorches(count)
  if not tools.observe() then return false,"cannot inspect carried torches" end
  local plain=crafting.plainCount("torch")
  if plain==nil then return false,"ordinary carried torches are unverified" end
  local batches=math.ceil((count-plain)/4)
  if batches<=0 then return true end
  if batches>32 then return false,"need a smaller torch batch" end
  local coal,why=storage.workshopAvailable("coal")
  if not coal then return false,why end
  local charcoal,reason=storage.workshopAvailable("charcoal")
  if not charcoal then return false,reason end
  if coal+charcoal<batches then
    coal,why=fillWorkshopStock("metals","coal",batches-charcoal)
    if not coal then return false,why end
  end
  if coal+charcoal<batches then
    charcoal,why=fillWorkshopStock("metals","charcoal",batches-coal)
    if not charcoal then return false,why end
  end
  if coal+charcoal<batches then
    local ok,why=makeCharcoal(batches-coal-charcoal,memory.get("house"))
    if not ok then return false,why end
    charcoal,why=storage.workshopAvailable("charcoal")
    if not charcoal or coal+charcoal<batches then return false,why or "need ordinary unreserved fuel for torches" end
  end
  local ready,why=storage.prepareWorkshopSticks(batches)
  if not ready then return false,why end
  for _,fuel in ipairs({"coal","charcoal"}) do
    local use=math.min(batches,fuel=="coal" and coal or charcoal)
    if use>0 then
      local observed,why=lookupRecipe("torch",{fuel,"stick"})
      if not observed then return false,why end
      local plan,why=crafting.choose(observed,use*4,{[fuel]=use,stick=use},"torch",true)
      if not plan or plan.incomplete or #plan.missing>0 then return false,why or "need ordinary fuel and sticks for torches" end
      local ok,why=crafting.make("torch",countItem("^torch$")+use*4,plan,{},nil,true,storage.workshopReserve)
      if not ok then return false,why end
      batches=batches-use
    end
  end
  if not tools.observe() then return false,"cannot confirm carried torches after crafting" end
  if (crafting.plainCount("torch") or 0)<count then return false,"ordinary torch crafting stopped early" end
  return true
end

function storage.prepareRoadTorches(wanted)
  if wanted<=0 then return true end
  local available,why=fillWorkshopStock("stone","torch",wanted)
  if available==nil then return false,why end
  if available>=wanted then return true end
  return makeTorches(wanted+storage.workshopReserve("torch"))
end

local function balanceChest(point)
  for _,chest in ipairs(storage.chests("stone")) do
    if sameStorageCell(chest,point) then
      if not approachContainer(chest.x,chest.y,chest.z) then return nil,"cannot reach the materials chest" end
      local seen=inspectBlock(chest.x,chest.y,chest.z)
      if seen and (seen.block=="chest" or seen.block=="trapped_chest") and seen.items then return seen end
      return nil,"cannot observe the materials chest"
    end
  end
  return nil,"the materials chest is no longer registered"
end

local function freeToBalance(item)
  local observed=goalSkills.reservationSnapshot()
  observed.storage_balance=nil
  return storage.reserved(item,nil,nil,observed)==0 and
    storage.requestedOutstanding(item,true,nil,nil,observed)==0
end

-- Free up to two stacks at the worksite using the existing durable balance.
-- Re-observe each source slot and preserve the ledger if a transfer refuses.
function storage.balanceBuildingMaterials(source)
  local settled,why=jobs.resolveTransfer()
  if not settled then return false,why end
  local batch=memory.get("storage_balance")
  if not batch then
    local target
    for _,chest in ipairs(storage.chests("stone")) do
      if storage.capacityGroup(chest)=="bulk_store" then target=chest;break end
    end
    if not target then return false,"the bulk store has no registered materials chest" end
    local seen,why=balanceChest(source)
    if not seen then return false,why end
    if sameStorageCell(source,target) or sameStorageCell(seen.chestPeer,target) then
      return false,"bulk storage must be separate from the materials chest"
    end
    local counts,protected={},{}
    for _,stack in ipairs(seen.items) do
      if stack.custom==false and type(stack.slot)=="number" then
        counts[stack.item]=(counts[stack.item] or 0)+stack.count
      else protected[stack.item]=true end
    end
    local item,quantity
    for name,count in pairs(counts) do
      if storage.category(name)=="stone" and not protected[name] and countItem("^"..name.."$")==0 and
          (not quantity or count>quantity) and freeToBalance(name) then item,quantity=name,count end
    end
    if not item then return false,"no unreserved ordinary building-material batch can move safely" end
    batch={schema=1,source=source,target=target,item=item,count=math.min(128,quantity),collected=0,stored=0}
    memory.set("storage_balance",batch)
  end

  local function held()
    return tools.observe() and crafting.plainCount(batch.item)==batch.collected-batch.stored
  end
  while batch.collected<batch.count do
    local seen,why=balanceChest(batch.source)
    if not seen then return false,why end
    if sameStorageCell(batch.source,batch.target) or sameStorageCell(seen.chestPeer,batch.target) then
      return false,"bulk storage must be separate from the materials chest"
    end
    if not held() or not freeToBalance(batch.item) then return false,"the ordinary materials are changed or reserved" end
    local stack
    for _,candidate in ipairs(seen.items) do
      if candidate.item==batch.item and candidate.custom==false and type(candidate.slot)=="number" then stack=candidate;break end
    end
    if not stack then return false,"need more ordinary material in the recorded source chest" end
    local moved,why=jobs.transfer("storage_balance",batch.source,batch.item,"withdraw",
      math.min(batch.count-batch.collected,stack.count),stack.slot,{before=batch.collected},nil,true)
    if moved==0 or memory.get("__transfer") then return false,why or "the source materials changed" end
    batch=memory.get("storage_balance")
  end

  local seen,why=balanceChest(batch.target)
  if not seen then return false,why end
  if sameStorageCell(seen.chestPeer,batch.source) then return false,"the materials chest and bulk storage are joined" end
  while batch.stored<batch.collected do
    if not held() then return false,"the carried ordinary materials do not match the balance" end
    local stack=storage.plainStack(batch.item)
    local moved,why=jobs.transfer("storage_balance",batch.target,batch.item,"deposit",
      math.min(batch.collected-batch.stored,stack.count),nil,{before=batch.stored},stack.slot,true)
    if moved==0 or memory.get("__transfer") then return false,why or "the bulk materials chest is full" end
    batch=memory.get("storage_balance")
  end
  memory.set("storage_last_balance",batch)
  memory.set("storage_balance",nil)
  return true
end

-- Stage one observed ordinary stack in the workshop's public supply shed.
-- The existing balance receipt protects the carried quantity across a park
-- or reload. Finish a partially collected batch without taking another slot.
function storage.stageWorksiteTimber(proposal)
  local ok,why=jobs.resolveTransfer()
  if not ok then return false,why end
  local batch=memory.get("storage_balance")
  if not batch and not proposal then return false,"no observed timber to stage" end
  if batch and batch.purpose~="worksite_timber" then return false,"another storage movement is active" end
  batch=batch or proposal
  if not sameStorageCell(storage.worksiteWoodChest(),batch.target) then
    if batch.collected==0 then memory.set("storage_balance",nil) end
    return false,"the worksite Wood chest changed"
  end
  if batch.collected==0 then
    local registered=false
    for _,chest in ipairs(storage.chests("wood")) do
      if sameStorageCell(chest,batch.source) then registered=true; break end
    end
    if not registered or sameStorageCell(batch.source,batch.target) or not
        approachContainer(batch.source.x,batch.source.y,batch.source.z) then return false,"cannot reach the categorized timber source" end
    local seen=inspectBlock(batch.source.x,batch.source.y,batch.source.z)
    local source
    if seen and seen.block=="chest" then
      for _,stack in ipairs(seen.items or {}) do
        if stack.slot==batch.slot and stack.item==batch.item and stack.custom==false then source=stack; break end
      end
    end
    if not source or countItem("^"..batch.item.."$")~=0 or storage.reserved(batch.item)>0 or
        storage.requestedOutstanding(batch.item,true)>0 then
      memory.set("storage_balance",nil)
      return false,"the observed ordinary timber is no longer free to move"
    end
    memory.set("storage_balance",batch)
    local moved
    moved,why=jobs.transfer("storage_balance",batch.source,batch.item,"withdraw",math.min(source.count,batch.count),
      batch.slot,{before=0},nil,true)
    if moved==0 then
      if not memory.get("__transfer") then memory.set("storage_balance",nil) end
      return false,why or "could not collect the ordinary timber"
    end
    batch=memory.get("storage_balance")
  end

  if not approachContainer(batch.target.x,batch.target.y,batch.target.z) then return false,"cannot reach the worksite Wood chest" end
  local seen=inspectBlock(batch.target.x,batch.target.y,batch.target.z)
  if not sameStorageCell(storage.worksiteWoodChest(),batch.target) or not seen or seen.block~="chest" or not seen.items then
    return false,"cannot confirm the worksite Wood chest"
  end
  while batch.stored<batch.collected do
    local slot,plain
    if not tools.observe() then return false,"cannot inspect the staged timber in inventory" end
    plain=0
    for _,stack in ipairs(inventory) do
      if stack.item==batch.item and (tools.carried(stack) or {}).custom==false then
        plain=plain+stack.count
        if not slot then slot=stack end
      end
    end
    local remaining=batch.collected-batch.stored
    if not slot or plain<remaining then return false,"cannot confirm the carried ordinary timber" end
    local moved
    moved,why=jobs.transfer("storage_balance",batch.target,batch.item,"deposit",math.min(remaining,slot.count),
      nil,{before=batch.stored},slot.slot,true)
    if moved==0 then return false,why or "the worksite Wood chest cannot accept the timber" end
    batch=memory.get("storage_balance")
  end
  memory.set("storage_last_balance",batch)
  memory.set("storage_balance",nil)
  log("storage: staged "..batch.stored.." "..batch.item.." by the workshop")
  return true
end

-- Comparison cache only: the model still receives the full observed state.
-- Keep repeated stock/building prose out of scarce durable request memory.
function storage.resourceKey(text)
  if type(text)~='string' or text:match('^snapshot:%d+:%x+$') then return text end
  local hash=0xcbf29ce484222325
  for i=1,#text do hash=(hash~text:byte(i))*0x100000001b3 end
  return ('snapshot:%d:%016x'):format(#text,hash)
end

local function compactResource(value,field)
  if type(value)=='table' and type(value[field])=='string' and #value[field]>128 then
    value[field]=storage.resourceKey(value[field]);return true
  end
end

function goalSkills.compactPlanningState()
  local plan=memory.get('homestead_plan')
  if compactResource(plan,'resources') then memory.set('homestead_plan',plan) end
  local blocked=memory.get('homestead_blocked') or {}
  local changed=compactResource(blocked,'state')
  for _,value in pairs(blocked) do
    if compactResource(value,'state') then changed=true end
  end
  if changed then memory.set('homestead_blocked',blocked) end
  goalSkills.releaseDuplicateRoutes()
end

-- Already collected background output needs its actual destination, not an
-- unrelated whole-base stock census. Request-owned batches keep their route.
function storage.metalDelivery()
  if memory.get("storage_balance") then return end
  local b=memory.get("metal_batch")
  if type(b)=="table" and not b.requestId and b.remaining==0 and (b.inputRemaining or 0)==0 and
      type(b.collected)=="number" and b.collected>0 and type(b.output)=="string" and type(b.furnace)=="table" and
      type(b.furnace.x)=="number" and type(b.furnace.y)=="number" and type(b.furnace.z)=="number" then
    return table.concat({b.furnace.x,b.furnace.y,b.furnace.z,b.output,b.collected},",")
  end
end

function storage.foodReserveMet(item,nearOnly)
  local target=tonumber((memory.get("stock_targets") or {})[item]) or 128
  if target<=0 then return true end
  local reserved=math.max(storage.reserved(item),storage.requestedOutstanding(item,true))
  local needed=target+reserved
  local stock=storage.stock("food","^"..item.."$",needed,true,nearOnly)
  return stock~=nil and stock>=needed
end

-- Keep sapling custody consistent across procurement, felling, planting and storage.
forestry = {}

function forestry.isSapling(item)
  return item ~= nil and (item:match("_sapling$") ~= nil or item == "mangrove_propagule")
end

local function saplingReserve(item,pass)
  local own
  if pass then
    local owner,work=jobs.toolPreparation()
    if work and work.timber and work.timber.pass==pass then own=owner end
  end
  return math.max(storage.reserved(item,nil,own),storage.requestedOutstanding(item,true,nil,own))
end

-- Yielding: ordinary carried saplings that are free for forestry.
function forestry.availableSaplings(item,pass)
  if countItem("^"..item.."$")==0 then return 0 end
  if not tools.observe() then return nil end
  local plain=crafting.plainCount(item)
  if plain~=nil then return math.max(0,plain-saplingReserve(item,pass)) end
end

-- Yielding: pin planting to a plain slot and recheck it after aiming.
function forestry.plantingOptions(item,pass)
  local slot,why=goalSkills.plainSlot(item)
  if not slot then return nil,why end
  return {belowOnly=true,crouch=false,slot=slot,verify=function()
    if (forestry.availableSaplings(item,pass) or 0)==0 then return false end
    for _,stack in ipairs(inventory) do
      if stack.slot==slot and stack.item==item then
        local meta=tools.carried(stack)
        return meta and meta.custom==false
      end
    end
    return false
  end}
end

-- Yielding: collect missing ordinary saplings for recorded replant debt.
function forestry.fetchOwed(owed)
  for item,debt in pairs(owed) do
    local available=forestry.availableSaplings(item)
    if available==nil then return false,"cannot verify the carried saplings" end
    local remaining=debt-available
    if remaining>0 then
      local reserve=saplingReserve(item)
      if reserve>0 then
        local stock=storage.stock("wood","^"..item.."$",remaining+reserve,true)
        if stock==nil then return false,"cannot verify shared saplings beyond the reserve" end
        remaining=math.min(remaining,math.max(0,stock-reserve))
      end
      for _,chest in ipairs(storage.sources("wood")) do
        if remaining<=0 then break end
        local reached=eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)<=23 or approachContainer(chest.x,chest.y,chest.z)
        local view=reached and inspectBlock(chest.x,chest.y,chest.z)
        for _,stack in ipairs(view and view.items or {}) do
          if remaining<=0 then break end
          if stack.item==item and stack.custom==false and type(stack.slot)=="number" then
            local moved,why=storage.transfer(chest,item,"withdraw",math.min(remaining,stack.count),stack.slot,nil,true)
            if why and why~="cannot reach storage" then return false,why end
            remaining=remaining-moved
          end
        end
      end
    end
  end
  return true
end

-- Yielding: put ordinary unreserved carried saplings back into wood storage.
function forestry.stow()
  local items={}
  for _,stack in ipairs(inventory) do
    if forestry.isSapling(stack.item) then items[stack.item]=true end
  end
  for item in pairs(items) do
    local count=forestry.availableSaplings(item)
    if count==nil or (count>0 and not storage.put("wood","^"..item.."$",count,true)) then return false end
  end
  return true
end
