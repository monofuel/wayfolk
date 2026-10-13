-- Default folk policy: work out what the last speaker wants, then do it.
-- Edit this file while the game runs; it reloads within a second.

local INTENTS = {
  follow = "keep walking after the speaker wherever they go",
  come = "walk over to the speaker once, then wait there",
  stay = "stop and wait where you are",
  gather_wood = "go chop trees right now and bring the wood back to the chest",
  build_house = "build a house (around the crafting table and chest)",
  build_farm = "start a small wheat farm beside the house",
  use_chest = "the speaker is pointing out or naming a chest to use, " ..
    "like 'this chest is for wood' or 'put it in this chest'",
  idle = "no request, just chatting",
}

local mode = memory.get("mode") or "idle"
local speaker = memory.get("speaker")
local spokeAt = memory.get("spoke_at") or -math.huge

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

local function rememberChest(p)
  local c = p and findChest(p)
  if not c then
    reply("You couldn't tell which chest they mean; ask them to stand next to it.")
    return false
  end
  memory.set("chest", {x = c.x, y = c.y, z = c.z})
  reply("You will use the chest at " .. c.x .. " " .. c.y .. " " .. c.z ..
    " for storing things. Confirm briefly.")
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

jobs.register("house", houseJob)
jobs.register("wood", function(payload) return woodJob(payload.x and payload or nil) end)
jobs.register("farm", farmJob)
jobs.register("cleanup", function() return true end)

function on_chat(senderId, senderName, text)
  speaker = senderId
  spokeAt = tick
  memory.set("speaker", speaker)
  memory.set("spoke_at", spokeAt)
  if decide("intent", "Decide what the speaker is asking " .. me.name .. " to do.",
      INTENTS, "Chat: <" .. senderName .. "> " .. text) then
    memory.set("decision_speaker", speaker)
  end
end

function on_decision(key, choice)
  if key ~= "intent" then return end
  if choice == "idle" then
    reply()
    return
  end
  log("intent: " .. choice)
  local requestedBy = memory.get("decision_speaker") or speaker
  local p = requestedBy and findPlayer(requestedBy)
  speaker = requestedBy
  memory.set("speaker", speaker)
  if choice == "use_chest" then
    task("finding the chest", rememberChest, p)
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
  setMode("idle", "")
end

function update()
  if not tasks.current() then
    if memory.get("job") == "wood" then
      jobs.start("wood")
    elseif memory.get("job") == "house" then
      jobs.start("house")
    elseif memory.get("job") == "farm" then
      jobs.start("farm")
    elseif memory.get("__job") and not memory.get("cleanup_blocked") then
      jobs.start("cleanup")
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
