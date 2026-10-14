-- Default folk policy: work out what the last speaker wants, then do it.
-- Edit this file while the game runs; it reloads within a second.

local INTENTS = {
  follow = "keep walking after the speaker wherever they go",
  come = "walk over to the speaker once, then wait there",
  stay = "stop and wait where you are",
  gather_wood = "go chop trees right now and bring the wood back to the chest",
  build_house = "build a house (around the crafting table and chest)",
  build_farm = "start a small wheat farm beside the house",
  maintain_base = "maintain the shared base, organize storage and keep supplies stocked",
  craft_torches = "make, craft or supply more torches because the speaker needs some",
  use_chest = "the speaker is pointing out or naming a chest to use, " ..
    "like 'this chest is for wood' or 'put it in this chest'",
  idle = "no request, just chatting",
}

local mode = memory.get("mode") or "idle"
local speaker = memory.get("speaker")
local spokeAt = memory.get("spoke_at") or -math.huge
local firstUpdate = true

local function setMode(m, text)
  mode = m
  memory.set("mode", m)
  status(text)
end

-- Yielding: the chest the speaker means: the one they're looking at, or the
-- nearest chest within 8 blocks of them.
local function findChest(p)
  if p.look and p.look.block:find("chest") then return p.look end
  local best, bestDist = nil, 8
  for _, c in ipairs(findBlocks("chest", 24) or {}) do
    local dx, dz = c.x + 0.5 - p.x, c.z + 0.5 - p.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d <= bestDist then best, bestDist = c, d end
  end
  return best
end

local function rememberChest(p, category)
  local c = p and findChest(p)
  if not c then
    reply("You couldn't tell which chest they mean; ask them to stand next to it.")
    return false
  end
  category = category or "wood"
  storage.register(category, c)
  if category == "wood" then memory.set("chest", {x = c.x, y = c.y, z = c.z}) end
  reply("You will use the chest at " .. c.x .. " " .. c.y .. " " .. c.z ..
    " for " .. storage.labels[category] .. ". Confirm briefly.")
  return true
end

local WOOD_PER_TRIP = 16
local SKIP_TICKS = 20 * 60 * 5

-- Trees that couldn't be chopped, by "x,z", with the tick to retry after.
local skipped = {}

local function pickTree(logs)
  local best = nil
  for _, b in ipairs(logs) do
    local key = b.x .. "," .. b.z
    if (skipped[key] or 0) < tick then
      if not best then
        best = b
      elseif b.x == best.x and b.z == best.z and b.y < best.y then
        best = b
      end
    end
  end
  if best then
    for _, b in ipairs(logs) do
      if b.x == best.x and b.z == best.z and b.y < best.y then best = b end
    end
  end
  return best
end

-- Yielding: chop trees until holding `target` logs. False if no tree is
-- reachable from here.
local function chopRound(target)
  for _ = 1, 12 do
    if countItem("_log$") >= target then return true end
    local tree = pickTree(findBlocks("*_log", 24) or {})
    if not tree then return countItem("_log$") > 0 end
    if chopTree(tree.x, tree.y, tree.z) == 0 then
      skipped[tree.x .. "," .. tree.z] = tick + SKIP_TICKS
      log("skipping tree at " .. tree.x .. " " .. tree.z)
    end
  end
  return true
end

local function storeLogs(chest)
  local held = countItem("_log$")
  if held == 0 then return 0 end
  depositInto(chest.x, chest.y, chest.z, "_log$")
  local stored = held - countItem("_log$")
  memory.set("logs_stored", (memory.get("logs_stored") or 0) + stored)
  log("stored " .. stored .. " logs (" .. memory.get("logs_stored") .. " total)")
  return stored
end

-- Yielding: the wood job. Runs until cancelled: chop a load, store it, and
-- wander off to find more trees when the area is cleared.
local function woodJob(p)
  local chest = memory.get("chest")
  if not chest and p then
    local c = findChest(p)
    if c then
      chest = {x = c.x, y = c.y, z = c.z}
      memory.set("chest", chest)
    end
  end
  if not chest then
    reply("You don't know which chest to use; ask them to point one out.")
    memory.set("job", nil)
    return false
  end
  jobs.plan({chest = chest})
  local misses = 0
  while true do
    ensureAxe(chest)
    local found = chopRound(WOOD_PER_TRIP)
    storeLogs(chest)
    if found then
      misses = 0
    else
      misses = misses + 1
      if misses > 3 then
        log("no reachable trees left nearby, resting")
        waitTicks(20 * 60)
        misses = 0
      else
        local angle = math.random() * 2 * math.pi
        log("looking for trees further out")
        goTo(chest.x + math.cos(angle) * 20, chest.z + math.sin(angle) * 20, 2, 400)
      end
    end
    waitTicks(5)
  end
end

-- The house plan: remembered, else a 7x7 plank house centred on the
-- crafting table (and the chest beside it), door on the west wall.
local function houseSpec()
  local h = memory.get("house")
  if h then return h end
  local t = findCraftingTable()
  if not t then return nil end
  local chest = memory.get("chest")
  local cz = t.z
  if chest and chest.x == t.x and math.abs(chest.z - t.z) == 1 then
    cz = math.min(chest.z, t.z)
  end
  local wood = nil
  for _, s in ipairs(inventory) do
    if s.item:match("_log$") and not s.item:match("^stripped") then
      wood = s.item:gsub("_log$", "")
      break
    end
  end
  if not wood then
    local logs = findBlocks("*_log", 24) or {}
    wood = logs[1] and logs[1].block and logs[1].block:gsub("_log$", "") or "oak"
  end
  h = {x0 = t.x - 3, z0 = cz - 3, x1 = t.x + 3, z1 = cz + 3, floorY = t.y - 1,
    wood = wood, door = "west"}
  memory.set("house", h)
  return h
end

-- Yielding: the house job; tries a few times, then gives up and says so.
local function houseJob()
  local h = houseSpec()
  if not h then
    reply("You don't know where the crafting table is, so you can't build the house there yet.")
    memory.set("job", nil)
    return false
  end
  local plan = housePlan(h.x0, h.z0, h.x1, h.z1, h.floorY, h.wood, h.door)
  jobs.plan(plan)
  ensureAxe(memory.get("chest"))
  local ok = buildHouse(plan, memory.get("chest"))
  local tries = (memory.get("house_tries") or 0) + 1
  if ok then
    memory.set("job", nil)
    memory.set("house_tries", nil)
    say("The house is done!")
  elseif tries >= 3 then
    memory.set("job", nil)
    memory.set("house_tries", nil)
    say("I'm stuck on the house, could you take a look?")
  else
    memory.set("house_tries", tries)
    waitTicks(100)
  end
  return ok
end

local function farmJob()
  local plan = memory.get("farm")
  if not plan then
    local h = memory.get("house")
    if not h then memory.set("job", nil); return false end
    plan = {x0 = h.x1 + 2, x1 = h.x1 + 4, z0 = h.z0 + 2, z1 = h.z0 + 4, floorY = h.floorY}
    memory.set("farm", plan)
  end
  local ok = beginFarm(plan)
  memory.set("job", nil)
  if ok then say("The wheat farm is started!") else log("farm: needs seeds, a hoe, a torch and reachable soil") end
  return ok
end

local function blockedChores()
  local blocked = memory.get("homestead_blocked") or {}
  if blocked.choice then
    blocked = {[blocked.choice] = blocked}
    memory.set("homestead_blocked", blocked)
  end
  return blocked
end

local function chooseHomestead(logs)
  local targets = memory.get("stock_targets") or {logs = 64, planks = 32, seeds = 8, torches = 32}
  local options = {}
  local carried = {}
  for _, stack in ipairs(inventory) do
    if storage.category(stack.item) and not storage.keep(stack.item) then
      options.organize = "sort carried supplies into the categorized shared chests"
      carried[#carried + 1] = stack.item .. ":" .. stack.count
    end
  end
  table.sort(carried)
  local planks = storage.stock("wood", "_planks$")
  local torches = storage.stock("stone", "^torch$")
  local cobble = storage.stock("stone", "^cobblestone$")
  local fuel = storage.stock("metals", "^coal$")
  local charcoal = storage.stock("metals", "^charcoal$")
  local seeds = storage.stock("food", "^wheat_seeds$")
  local mature, empty = 0, 0
  local farm = memory.get("farm")
  if farm then
    for x = farm.x0, farm.x1 do
      for z = farm.z0, farm.z1 do
        local crop, error = inspectBlock(x, farm.floorY + 1, z)
        if not crop then return nil, error end
        if crop.block == "wheat" and crop.age == crop.maxAge then mature = mature + 1
        elseif crop.block == "air" or crop.block == "snow" then empty = empty + 1 end
      end
    end
  end
  memory.set("base_facts", "Observed shared supplies: " .. logs .. " logs, " .. tostring(planks) ..
    " planks and " .. tostring(torches) .. " stored torches. " .. mature .. " mature wheat crops; " ..
    empty .. " empty farm cells. Other crops have not been confirmed.")
  if not memory.get("storage_labeled") then options.labels = "craft and attach readable signs to the categorized storage chests" end
  if mature > 0 or (empty > 0 and countItem("^wheat_seeds$") + (seeds or 0) > 0) then options.farm = "harvest mature wheat, replant and store the surplus" end
  if options.farm and (seeds or 0) < (targets.seeds or 8) then
    options.farm = options.farm .. "; replenish the shared seed reserve toward " .. (targets.seeds or 8)
  end
  if not bestTool("axe") or not bestTool("hoe") then options.tools = "replace missing working tools from shared storage or craft them" end
  if planks and planks < (targets.planks or 32) and logs > 0 then options.planks = "craft a modest reserve of planks for the shared base" end
  if torches and torches < (targets.torches or 32) and ((fuel or 0) + (charcoal or 0) > 0 or
      (logs > 0 and (memory.get("furnace") or (cobble or 0) >= 8))) then options.torches = "make torches from shared fuel or smelt charcoal, then store the surplus" end
  if logs < (targets.logs or 64) then options.wood = "gather a modest load of wood and store it; stop at the stock target" end
  local buildings = settlement.get().buildings
  local inbox=storage.inboxState()
  local smeltable=storage.smeltableStock()
  if memory.get("metal_batch") or (smeltable and smeltable>0 and memory.get("furnace")) then
    options.smelt_metals="smelt supplied raw iron, copper or gold in bounded furnace batches, then store the ingots"
  end
  if inbox and inbox.known>0 then options.sort_drop_off="sort exploration loot from the Drop Off chest into labeled shared storage; keep unrecognized items in the input chest" end
  if buildings.storage_shed and buildings.storage_shed.state=="complete" and
      (not memory.get("drop_off") or memory.get("drop_off").state~="complete") then
    options.drop_off="build and label a double Drop Off chest inside the shared storage shed"
  end
  local dropOff=memory.get("drop_off")
  if dropOff and dropOff.state=="complete" and dropOff.x and dropOff.y and dropOff.z then
    memory.set("base_facts",memory.get("base_facts").." The labeled double Drop Off chest is inside the storage shed at "..
      dropOff.x..", "..dropOff.y..", "..dropOff.z.."; recognized exploration loot is sorted into shared storage.")
  end
  local needsFurnace = not memory.get("furnace") or (buildings.workshop and buildings.workshop.state ~= "complete")
  if memory.get("surface_stone_batch") or (needsFurnace and (cobble or 0) + countItem("^cobblestone$") < 8 and countItem("^dirt$") > 0) then
    options.stone = "gather up to eight exposed cobblestone near the base for a furnace; replace each opened floor tile with dirt and store the materials"
  end
  if not buildings.workshop or buildings.workshop.state ~= "complete" then
    if buildings.workshop or logs * 4 + (planks or 0) >= 100 then
      options.workshop = "build and furnish the communal crafting, smelting and storage workshop; preserve existing homes and farmland"
    end
  elseif not buildings.storage_shed or buildings.storage_shed.state ~= "complete" then
    if buildings.storage_shed or logs * 4 + (planks or 0) >= 100 then
      options.storage_shed = "add a shared storage shed with labeled building-material chests and lighting"
    end
  end
  local road = settlement.pendingRoad()
  if settlement.needsRecessing() then
    options.roads="renovate the existing raised wooden roads into recessed bottom-half slab paths"
  end
  if road and logs * 4 + (planks or 0) > 0 then
    options.roads = "choose a supported path surface and build a connection to " .. road .. "; preserve houses, farmland and existing road tiles"
  end
  local lighting=settlement.pendingLighting()
  if lighting then options.road_lights="add spaced wooden fence torch posts beside the completed paths, keeping entrances and the walking route clear" end
  local state = "Shared logs: " .. logs .. "; target: " .. (targets.logs or 64) ..
    "; shared planks: " .. tostring(planks) .. "; shared torches: " .. tostring(torches) ..
    "; shared fuel: " .. tostring((fuel or 0) + (charcoal or 0)) .. "; shared cobble: " .. tostring(cobble) .. "; shared seeds: " .. tostring(seeds) ..
    "; seed reserve target: " .. (targets.seeds or 8) ..
    "; pending quarry pickup: "..tostring(memory.get("surface_stone_batch") and
      memory.get("surface_stone_batch").goal-countItem("^cobblestone$"))..
    "; mature wheat: " .. mature .. "; empty farm cells: " .. empty ..
    "; labels done: " .. tostring(memory.get("storage_labeled")) ..
    "; axe: " .. tostring(bestTool("axe") ~= nil) .. "; hoe: " .. tostring(bestTool("hoe") ~= nil) ..
    "; carried supplies: " .. table.concat(carried, ",") .. "; drop-off sortable items: "..tostring(inbox and inbox.known)..
    "; drop-off unrecognized items: "..tostring(inbox and inbox.unknown).."; supplied metal smelting inputs: "..tostring(smeltable)..
    "; pending metal batch: "..tostring(memory.get("metal_batch")~=nil).."; buildings: " .. settlement.summary()
  local resources = state
  local blockers = blockedChores()
  local cooling = false
  for choice, blocked in pairs(blockers) do
    if options[choice] and blocked.state == resources then
      if blocked.tick > tick then blocked.tick = tick; memory.set("homestead_blocked", blockers) end
      if tick - blocked.tick < 6000 then options[choice] = nil; cooling = true end
    end
  end
  if next(options) == nil then
    options.wait = "no useful chore is available; wait for conditions to change"
  end
  state = state .. "; blocked chore cooling down: " .. tostring(cooling) .. "; last blocker: " .. tostring(memory.get("homestead_reported"))
  local previous = memory.get("homestead_plan")
  if options.wait and previous and previous.resources == resources and previous.cooling == cooling and previous.choice == "wait" then return "wait" end
  local sequence = (memory.get("plan_sequence") or 0) + 1
  memory.set("plan_sequence", sequence)
  local key = "homestead_plan:" .. sequence
  memory.set("homestead_plan", {key = key, state = state, resources = resources, cooling = cooling})
  if not decide(key, "Plan the next useful job around the shared Minecraft base. " ..
      "Use the observed stocks and available skills. Organize carried supplies before gathering; " ..
      "gather only when below the target. Choose wait when there is no useful work.", options, state) then
    return nil, "could not request a background plan"
  end
  local deadline = tick + 800
  while tick < deadline do
    local plan = memory.get("homestead_plan")
    if plan and plan.key == key and plan.error then return nil, plan.error end
    if plan and plan.key == key and plan.choice then
      if options[plan.choice] then
        log("planner: " .. plan.choice)
        return plan.choice
      end
      return nil, "planner chose a job that is no longer available"
    end
    status("planning the next base chore")
    waitTicks(20)
    jobs.checkpoint({phase = "planning", key = key})
  end
  return nil, "background planning did not return a decision"
end

local function homesteadJob()
  while memory.get("job") == "homestead" do
    local ok, reason = setupStorage(memory.get("house"))
    if ok then
      local logs, error = storage.stock("wood", "_log$")
      if logs == nil then ok, reason = false, error
      else
        local choice
        choice, reason = chooseHomestead(logs)
        local targets = memory.get("stock_targets") or {logs = 64}
        if choice == "organize" then ok, reason = storage.sortInventory()
        elseif choice == "labels" then ok, reason = labelStorage(memory.get("house"))
        elseif choice == "farm" then ok, reason = maintainFarm(memory.get("farm"))
        elseif choice == "tools" then
          ok, reason = ensureTool("axe")
          if ok then ok, reason = ensureTool("hoe") end
        elseif choice=="drop_off" then ok,reason=settlement.setupDropOff()
        elseif choice=="sort_drop_off" then ok,reason=storage.sortDropOff()
        elseif choice=="smelt_metals" then ok,reason=smeltSuppliedMetals()
        elseif choice == "stone" then
          local stored = storage.stock("stone", "^cobblestone$")
          if stored == nil then ok, reason = false, "cannot inspect building material storage"
          else
            ok, reason = gatherCobblestone(math.max(0,8-stored))
            if ok and countItem("^cobblestone$") > 0 and not storage.put("stone","^cobblestone$") then
              ok, reason = false, "cannot store gathered cobblestone"
            end
          end
        elseif choice == "planks" then
          local species = memory.get("house").wood or "oak"
          local wanted = (targets.planks or 32) - (storage.stock("wood", "_planks$") or 0)
          storage.fetch("wood", "^" .. species .. "_log$", math.ceil(wanted / 4))
          ok = craftItem(species .. "_planks", wanted) and storage.put("wood", "_planks$")
          if not ok then reason = "cannot replenish building planks" end
        elseif choice == "torches" then
          local wanted = (targets.torches or 32) - (storage.stock("stone", "^torch$") or 0)
          ok, reason = makeTorches(wanted + 4)
          if ok then ok = storage.put("stone", "^torch$", countItem("^torch$") - 4) end
          if not ok and not reason then reason = "cannot store surplus torches" end
        elseif choice == "wood" then
          ensureAxe(storage.chests("tools")[1] or storage.chests("wood")[1])
          local found = chopRound(math.min(WOOD_PER_TRIP, (targets.logs or 64) - logs))
          ok = storage.put("wood", "_log$") and found
          if not ok then reason = "cannot replenish wood right now" end
        elseif choice == "workshop" or choice == "storage_shed" then
          ok, reason = settlement.work(choice)
        elseif choice == "roads" then
          settlement.recessRoads()
          ok, reason = settlement.buildRoad(settlement.pendingRoad())
        elseif choice=="road_lights" then ok,reason=settlement.lightRoad(settlement.pendingLighting())
        elseif choice == nil then ok = false
        end
        if not ok and choice then
          local blockers = blockedChores()
          blockers[choice] = {choice = choice, state = memory.get("homestead_plan").resources, tick = tick}
          memory.set("homestead_blocked", blockers)
        end
      end
    end
    memory.set("homestead_status", ok and "base chore finished; checking again shortly" or reason)
    if not ok and memory.get("homestead_reported") ~= reason then
      say("I can't finish this chore: " .. tostring(reason))
      memory.set("homestead_reported", reason)
    elseif ok then memory.set("homestead_reported", nil) end
    jobs.checkpoint({phase = "resting", status = memory.get("homestead_status")})
    for _ = 1, 30 do
      waitTicks(20)
      jobs.checkpoint({phase = "resting", status = memory.get("homestead_status")})
    end
  end
end

local function readyRequest()
  for _, request in ipairs(memory.get("requests") or {}) do
    if request.status == "queued" or request.status == "working" or
        (request.status == "blocked" and (request.retryAt or 0) <= tick) then return request end
  end
end

local function saveRequest(request)
  local requests = memory.get("requests") or {}
  for i, value in ipairs(requests) do if value.id == request.id then requests[i] = request; break end end
  memory.set("requests", requests)
end

local function requestJob(payload)
  local request
  for _, value in ipairs(memory.get("requests") or {}) do if value.id == payload.id then request = value; break end end
  if not request or request.status == "done" then return true end
  request.status = "working"
  saveRequest(request)
  local ok, reason = makeTorches(request.count - (request.delivered or 0) + 4)
  if ok then
    local delivered = request.delivered or 0
    for _, chest in ipairs(storage.chests("stone")) do
      if delivered < request.count then
        jobs.intent({kind = "deliver request", id = request.id, delivered = delivered})
        local moved, error = storage.transfer(chest, "torch", "deposit", request.count - delivered)
        delivered = delivered + moved
        request.delivered = delivered
        request.destination = chest
        saveRequest(request)
        jobs.intent(nil)
        if error then reason = error end
      end
    end
    ok = delivered >= request.count
    if not ok and not reason then reason = "torch storage is missing, full or unreachable" end
  end
  if ok then
    request.status = "done"
    say(request.sender .. ", your " .. request.count .. " torches are in the Stone & Building chest at " ..
      request.destination.x .. ", " .. request.destination.y .. ", " .. request.destination.z .. ".")
  else
    request.status, request.error, request.retryAt, request.blockedAt = "blocked", reason, tick + 6000, tick
    say("I can't finish your torch request yet: " .. tostring(reason))
  end
  saveRequest(request)
  return true
end

jobs.shouldInterrupt = function(kind)
  if kind~="homestead" or not readyRequest() then return false end
  local batch=memory.get("surface_stone_batch")
  if batch and countItem("^cobblestone$")>=batch.goal then memory.set("surface_stone_batch",nil) end
  return true
end

jobs.register("house", houseJob)
jobs.register("wood", function(payload) return woodJob(payload.x and payload or nil) end)
jobs.register("farm", farmJob)
jobs.register("cleanup", function() return true end)
jobs.register("homestead", homesteadJob)
jobs.register("request", requestJob)

local function classifyChat(chat)
  return decide(chat.key, "If the message contains an explicit request to " .. me.name ..
    ", choose the matching action, even when it includes a greeting or other conversation. " ..
    "Only when there is no action request should observations, discoveries, greetings and conversation choose idle. " ..
    "Do not infer come or follow from someone describing a place they found. " ..
    "Do not interrupt current work unless the speaker actually asks for an action.",
    INTENTS, "Chat: <" .. chat.sender .. "> " .. chat.text)
end

function on_chat(senderId, senderName, text, messageKey)
  speaker = senderId
  spokeAt = tick
  memory.set("speaker", speaker)
  memory.set("spoke_at", spokeAt)
  memory.set("storage_designation", storage.categoryFromText(text))
  local chats = memory.get("pending_chats") or {}
  if messageKey and messageKey ~= "" then
    for _, chat in ipairs(chats) do
      if chat.messageKey == messageKey then classifyChat(chat); return end
    end
  end
  if #chats >= 8 then say("I'm still catching up on requests; please give me a moment."); return end
  local sequence = (memory.get("chat_sequence") or 0) + 1
  memory.set("chat_sequence", sequence)
  local key = "intent:" .. sequence
  chats[#chats + 1] = {key = key, senderId = senderId, sender = senderName, text = text, at = tick,
    category = storage.categoryFromText(text), messageKey = messageKey}
  memory.set("pending_chats", chats)
  if classifyChat(chats[#chats]) then
    memory.set("decision_speaker", speaker)
  end
end

function on_decision(key, choice)
  if settlement.roadDecision(key, choice) then return end
  if key:match("^homestead_plan:") then
    local plan = memory.get("homestead_plan")
    if plan and plan.key == key then
      if choice == "" then plan.error = "background model request failed" else plan.choice = choice end
      memory.set("homestead_plan", plan)
    end
    return
  end
  local chat
  if key:match("^intent:") then
    local chats = memory.get("pending_chats") or {}
    for i, value in ipairs(chats) do
      if value.key == key then
        chat = value
        if choice ~= "" then table.remove(chats, i)
        else value.at = tick end
        break
      end
    end
    memory.set("pending_chats", chats)
    if not chat then return end
    speaker = chat.senderId
    for _, player in ipairs(players) do if player.name == chat.sender then speaker = player.id; break end end
    memory.set("decision_speaker", speaker)
    memory.set("storage_designation", chat.category)
  elseif key ~= "intent" then return end
  if choice == "" then
    if chat and not chat.reported then
      chat.reported = true
      local chats = memory.get("pending_chats") or {}
      for i, value in ipairs(chats) do if value.key == key then chats[i] = chat; break end end
      memory.set("pending_chats", chats)
      say("I couldn't interpret that message yet; I'll retry when planning is available.")
    end
    return
  end
  if choice == "idle" then
    reply("This is ordinary conversation, not a new action request. Reply to what the speaker said. " ..
      "Do not claim you will travel or change jobs. Current base status: " .. tostring(memory.get("homestead_status")) ..
      " Verified observations: " .. tostring(memory.get("base_facts")) ..
      (chat and (" The message to answer is: " .. chat.text) or ""))
    return
  end
  if choice == "craft_torches" then
    local requests = memory.get("requests") or {}
    for i = #requests, 1, -1 do if requests[i].status == "done" then table.remove(requests, i) end end
    if #requests >= 8 then say("My request queue is full; please give me a moment."); return end
    local sequence = (memory.get("request_sequence") or 0) + 1
    memory.set("request_sequence", sequence)
    requests[#requests + 1] = {id = sequence, kind = "torches", status = "queued", sender = chat and chat.sender or "monofuel",
      count = math.max(1, math.min(64, tonumber(chat and chat.text:match("(%d+)") or "16") or 16)), delivered = 0}
    memory.set("requests", requests)
    say("I'll make more torches and put them in the Stone & Building chest.")
    return
  end
  log("intent: " .. choice)
  local requestedBy = memory.get("decision_speaker") or speaker
  local p = requestedBy and findPlayer(requestedBy)
  speaker = requestedBy
  memory.set("speaker", speaker)
  if choice == "use_chest" then
    task("finding the chest", rememberChest, p, memory.get("storage_designation"))
  elseif choice == "maintain_base" then
    memory.set("job", "homestead")
    setMode("idle", "maintaining shared storage and supplies")
    jobs.start("homestead")
    reply("You agreed to organize shared storage and maintain supplies around the base.")
  elseif choice == "build_house" then
    memory.set("job", "house")
    memory.set("house_tries", nil)
    jobs.start("house")
    reply("You agreed to build a house around the crafting table and chest.")
  elseif choice == "build_farm" then
    memory.set("job", "farm")
    jobs.start("farm")
    reply("You agreed to start a wheat farm beside the house.")
  elseif choice == "gather_wood" then
    memory.set("job", "wood")
    jobs.start("wood", p)
    reply("You agreed to keep chopping trees and storing the wood in the chest.")
  else
    tasks.cancel()
    memory.set("job", nil)
    memory.set("background_job", nil)
    local who = p and p.name or "them"
    if choice == "follow" then
      setMode("follow", "following " .. who)
      reply("You agreed to follow " .. who .. ".")
    elseif choice == "come" then
      setMode("come", "walking over to " .. who)
      reply("You agreed to come over to " .. who .. ".")
    elseif choice == "stay" then
      setMode("stay", "waiting where I am")
      reply("You agreed to wait right here.")
    end
  end
end

function on_task_done(name, ok)
  if name == "cleanup" and not ok then memory.set("cleanup_blocked", true) end
  if name == "cleanup" then return end
  if name == "request" then
    local background = memory.get("background_job")
    memory.set("background_job", nil)
    if background then memory.set("__job", background); memory.set("job", background.kind) end
  end
  setMode("idle", "")
end

function update()
  if firstUpdate then
    firstUpdate = false
    if memory.get("job") == "homestead" and mode ~= "idle" then setMode("idle", "maintaining the shared base") end
    local requests = memory.get("requests") or {}
    for _, request in ipairs(requests) do
      if request.status == "blocked" and (request.blockedAt or 0) > tick then request.retryAt, request.blockedAt = tick + 600, tick end
    end
    if #requests > 0 then memory.set("requests", requests) end
  end
  local chats = memory.get("pending_chats") or {}
  local changed = false
  for _, chat in ipairs(chats) do
    if chat.at > tick or tick - chat.at >= 600 then
      classifyChat(chat)
      chat.at, changed = tick, true
    end
  end
  if changed then memory.set("pending_chats", chats) end
  if tasks.interrupted() then
    jobs.suspend()
    local request = readyRequest()
    if request then jobs.start("request", {id = request.id}) end
  elseif not tasks.current() and mode == "idle" and readyRequest() then
    local background = memory.get("__job")
    if background and background.kind ~= "request" then memory.set("background_job", background) end
    jobs.start("request", {id = readyRequest().id})
  end
  if not tasks.current() then
    if memory.get("__job") and not memory.get("job") and not memory.get("cleanup_blocked") then
      jobs.start("cleanup")
    elseif mode == "idle" then
      if memory.get("job") == "wood" then
        jobs.start("wood")
      elseif memory.get("job") == "house" then
        jobs.start("house")
      elseif memory.get("job") == "farm" then
        jobs.start("farm")
      elseif memory.get("job") == "homestead" then
        jobs.start("homestead")
      elseif memory.get("__job") and not memory.get("cleanup_blocked") then
        jobs.start("cleanup")
      end
    end
  end
  if tasks.current() then
    tasks.step()
    return
  end
  local p = speaker and findPlayer(speaker)
  if mode == "follow" and p then
    follow(p.id, 3)
  elseif mode == "come" and p then
    if walkTo(p.x, p.z, 3) then setMode("idle", "") end
    faceTowards(p)
  elseif mode == "stay" then
    if p then faceTowards(p) end
  elseif p and tick - spokeAt < 20 * 60 then
    faceTowards(p)
  else
    lookAround()
  end
end
