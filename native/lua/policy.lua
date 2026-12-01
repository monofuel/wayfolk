-- Default folk policy: work out what the last speaker wants, then do it.
-- Edit this file while the game runs; it reloads within a second.

local INTENTS = {
  remember_fact = "remember, save, correct, update or replace a fact/location for later, including 'X is now Y, not Z'; corrections update in place, never forget_fact",
  forget_fact = "ONLY explicitly forget/delete/remove a taught fact with no replacement; corrections, updates or 'now Y not Z' are remember_fact instead",
  recall_memory = "recall something the player previously taught you, without changing it",
  learn_craft_skill = "learn or replace a named reusable crafting routine/kit with named outputs, and perform it once to verify it; this is task automation rather than a factual memory",
  run_craft_skill = "perform/repeat a previously learned named crafting routine or kit",
  list_craft_skills = "list the reusable crafting routines or skills you have learned",
  choose_name = "ask the bot to invent/choose its own NEW personal name; generate a different name, never copy its current name or a leading address",
  set_name = "the human explicitly assigns a particular new name to the bot, such as 'call yourself Alder'; copy that assigned name, never infer it from a leading address or the human's own name",
  follow = "keep walking after the speaker wherever they go",
  come = "walk over to the speaker once, then wait there",
  stay = "pause or stop working, rest, and remain where you are until asked to resume",
  gather_wood = "go chop trees right now and bring the wood back to the chest",
  build_house = "build a NEW house at the speaker's requested location and connect it to the base with a usable road",
  build_storage = "build a NEW storage shed with labeled chests and lighting at the speaker's captured location and connect its road; this constructs a storage building rather than rebuilding the old house",
  build_road = "build a road/path connecting the shared base to an existing building that needs a connection; this does not plant crops or build another building",
  build_farm = "build and plant a NEW small wheat farm at the speaker's requested location and connect its road",
  maintain_base = "tend existing farms: harvest mature wheat and upper sugar-cane blocks, preserve cane roots and water, replant wheat and collect/store the yield; organize storage and keep the base supplied",
  craft_torches = "make, craft or supply more torches; only when the speaker asks for torches",
  smelt_iron = "smelt raw iron or iron ore ALREADY in shared supplies into iron ingots and store them in the Metals & Fuel chest; it processes existing inputs and never mines, digs or gathers ore",
  craft_iron_pickaxe = "craft one iron pickaxe for the speaker using existing shared iron ingots and sticks, then put it in Tools storage",
  craft_items = "supply requested quantities of items, tools or blocks by crafting their real recipes from shared materials and delivering to shared storage; the default way to fulfill requests for items",
  place_chests = "physically place existing plain chests at the captured requested location, joining adjacent pairs into double chests; use shared existing supplies, not a crafting-only delivery or a storage building",
  plant_sugar_cane = "plant supplied sugar cane beside existing nearby water on suitable dirt or sand; this only plants cane already in shared supplies, and cannot find or gather wild cane",
  use_chest = "the speaker is pointing out or naming a chest to use, " ..
    "like 'this chest is for wood' or 'put it in this chest'",
  designate_storage = "assign a named storage purpose to an EXISTING container identified by the speaker; this neither creates nor supplies items",
  status = "a question asking only for information, such as completed work, supplies, crops, locations, remembered facts or Minecraft knowledge like recipes; it is answered by reading and never starts a job. A polite request for the bot to find, gather, get, make or do something is an action, not status; requires a question, not a statement about the human's own activity",
  activity = "a question about current work, accepted queued requests or completed work",
  unsupported_request = "a physical game task none of the offered actions can fulfill, such as finding sugar cane or mining ore underground; do not substitute a different chore or item",
  grant_commands = "the speaker allows another named player to give you tasks or commands; name is that player's Minecraft name",
  revoke_commands = "the speaker stops allowing a named player to give you tasks or commands; name is that player's Minecraft name",
  idle = "ordinary conversation, greetings, jokes, songs or playful remarks; no action request or question about actual work",
}

-- Owned bots take tasks from their owner and the players the owner allows.
-- Native code classifies the authenticated sender UUID of the chat being
-- handled; without the native API every bot behaves as unowned.
local READ_ONLY_CHOICES = {idle=true, status=true, activity=true, recall_memory=true, list_craft_skills=true}
local OWNER_ONLY_CHOICES = {grant_commands=true, revoke_commands=true, choose_name=true, set_name=true}

local function authority(actor)
  if not ownership then return "unowned" end
  return ownership.authority(type(actor)=="string" and actor or nil)
end

local function botOwner()
  return ownership and ownership.owner() or nil
end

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

local WOOD_PER_TRIP = 64
local SKIP_TICKS = 20 * 60 * 5

-- Trees that couldn't be chopped or failed verification, by "x,z", with the
-- tick to retry after.
local skipped = {}
-- Columns that regrew from this pass's saplings, by "x,z", with that pass.
local regrowth = {}

-- Yielding: the nearest verified natural tree among found logs, checking at
-- most six unskipped columns per call. Returns forestry.inspect's tree.
-- Columns in `unsupplied` lacked carried saplings earlier this round.
local function pickTree(logs, pass, unsupplied)
  local columns, order = {}, {}
  for _, b in ipairs(logs) do
    local key = b.x .. "," .. b.z
    local c = columns[key]
    if not c then
      columns[key] = {x = b.x, y = b.y, z = b.z}
      order[#order + 1] = key
    elseif b.y < c.y then c.y = b.y end
  end
  local checked = 0
  for _, key in ipairs(order) do
    if (skipped[key] or 0) < tick and (not pass or regrowth[key] ~= pass) and not (unsupplied and unsupplied[key]) then
      if checked >= 6 then return nil end
      checked = checked + 1
      local c = columns[key]
      local tree, reason, grown = forestry.inspect(c.x, c.y, c.z, pass)
      if tree then return tree end
      if grown then regrowth[key] = pass else skipped[key] = tick + SKIP_TICKS end
      log("skipping logs at " .. c.x .. " " .. c.y .. " " .. c.z .. ": " .. tostring(reason))
    end
  end
  return nil
end

-- A wood pass groups one trip's replanting so regrowth from this trip is not
-- cut again on the same trip, including after a reload. A pending cut keeps
-- its original pass, even across a clock reset.
local function beginWoodPass()
  local pass = memory.get("wood_pass")
  local cut = forestry.pendingCut()
  if cut then
    if not pass or pass.id ~= cut.pass or pass.at > tick then
      pass = {id = cut.pass, at = tick}
      memory.set("wood_pass", pass)
    end
  elseif not pass or pass.at > tick or tick - pass.at > 12000 then
    pass = {id = me.name .. ":" .. tick, at = tick}
    memory.set("wood_pass", pass)
  end
  return pass.id
end

-- Yielding: chop verified trees until carrying `goal` logs or no safe tree is
-- reachable, felling only trees whose replant saplings are carried and
-- replanting each stump. Sapling drops are gathered at recent stumps. True
-- if the goal was reached or any log was gained; false if no tree could be
-- chopped, with the sapling supply blocker when that prevented felling.
local function chopRound(goal, pass, anchor)
  local gained, moves, supply = false, 0, nil
  local unsupplied, wanted = {}, {}
  if forestry.pendingCut() then
    local got, reason, pending, felled = forestry.finishCut()
    if pending then return false, reason end
    gained = got > 0 or felled
  end
  forestry.scavenge(pass, 0)
  for _ = 1, 32 do
    if countItem("_log$") >= goal then break end
    local logs = findBlocks("*_log", 24) or {}
    local tree = pickTree(logs, pass, unsupplied)
    if not tree then
      -- Protected building logs can dominate a short result too. A sparse
      -- result is local evidence, so try the same bounded nearby vantages
      -- instead of treating it as proof there are no reachable trees.
      if moves >= 2 then break end
      moves = moves + 1
      local cx, cz = 0, 0
      for _, b in ipairs(logs) do cx, cz = cx + b.x / #logs, cz + b.z / #logs end
      local dx, dz = me.x - cx, me.z - cz
      local d = math.max(0.001, math.sqrt(dx * dx + dz * dz))
      local tx, tz = me.x + dx / d * 12, me.z + dz / d * 12
      if #logs == 0 or d <= 0.001 then
        local origin = anchor or me
        tx, tz = origin.x + (moves == 1 and -16 or 0), origin.z + (moves == 2 and -16 or 0)
      end
      if anchor then
        local ax, az = tx - anchor.x, tz - anchor.z
        local ad = math.sqrt(ax * ax + az * az)
        if ad > 20 then tx, tz = anchor.x + ax / ad * 20, anchor.z + az / ad * 20 end
      end
      log("looking past built or protected logs for trees")
      if not goTo(tx, tz, 2, 400) then
        log("the next bounded wood-search vantage is not reachable")
        break
      end
    else
      local key = tree.x .. "," .. tree.z
      local need, item = forestry.need(tree)
      wanted[item] = math.max(wanted[item] or 0, need)
      local _, reason, short, pending, felled = forestry.fell(tree, pass)
      if short then
        unsupplied[key], supply = true, reason
        log("not felling tree at " .. tree.x .. " " .. tree.z .. ": " .. reason)
      elseif pending then
        supply = reason
        log("leaving a pending cut: " .. reason)
        break
      elseif not felled then
        skipped[key] = tick + SKIP_TICKS
        log("skipping tree at " .. tree.x .. " " .. tree.z)
      else
        gained = true
        if reason then log("replanting owed at " .. tree.x .. " " .. tree.z .. ": " .. tostring(reason)) end
      end
    end
    jobs.checkpoint({phase = "gathering wood", logs = countItem("_log$")})
  end
  forestry.audit(pass)
  if forestry.short(wanted) then forestry.scavenge(pass, forestry.scavengeTicks, wanted) end
  forestry.settle(pass, 4)
  local ledger = memory.get("forestry_ledger") or {}
  if ledger.pass == tostring(pass) then
    log("wood pass saplings: felled " .. (ledger.felled or 0) .. ", gathered " .. (ledger.gathered or 0) ..
      ", planted " .. (ledger.planted or 0) .. ", replaced " .. (ledger.replaced or 0))
  end
  return gained or countItem("_log$") >= goal, supply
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
    local pass = beginWoodPass()
    forestry.finishCut()
    if not forestry.pendingCut() then forestry.prepare() end
    local found = chopRound(countItem("_log$") + WOOD_PER_TRIP, pass, chest)
    storeLogs(chest)
    forestry.stow()
    memory.set("wood_pass", nil)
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

-- How much charcoal the workshop fuel floor still needs (0 when met,
-- unobserved, without a furnace or while a metal batch owns the furnace).
local function fuelWanted(coal, charcoal, logs)
  if coal == nil or charcoal == nil or logs < 4 or memory.get("metal_batch") then return 0 end
  local workshop = ((memory.get("settlement") or {}).buildings or {}).workshop
  if not memory.get("furnace") and not (workshop and workshop.state == "complete") then return 0 end
  return math.max(0, math.min(8, ((memory.get("stock_targets") or {}).fuel or 8) - coal - charcoal))
end

local function chooseHomestead(logs)
  if memory.get("storage_balance") then return "storage_capacity" end
  local caneReceipt=memory.get("sugar_cane_harvest")
  local caneReady=not caneReceipt or not caneReceipt.retryAt or tick>=caneReceipt.retryAt or caneReceipt.retryAt>tick+1200
  if caneReceipt and caneReady then return "harvest_cane" end
  settlement.get()
  local targets = memory.get("stock_targets") or {logs = 64, planks = 32, seeds = 8, torches = 32}
  local options = {}
  local carried = {}
  for _, stack in ipairs(inventory) do
    if storage.category(stack.item) and countItem("^"..stack.item.."$")>storage.reserved(stack.item) then
      options.organize = "sort carried supplies into the categorized shared chests"
      carried[#carried + 1] = stack.item .. ":" .. stack.count
    end
  end
  table.sort(carried)
  local planks = storage.stock("wood", "_planks$",targets.planks or 32)
  local torches = storage.stock("stone", "^torch$",targets.torches or 32)
  local cobble = storage.stock("stone", "^cobblestone$",8)
  local fuel = storage.stock("metals", "coal$",targets.fuel or 8)
  local charcoal = 0
  local seeds = storage.stock("food", "^wheat_seeds$",targets.seeds or 8)
  local mature, empty = 0, 0
  local farm = memory.get("farm")
  local cane=inspectSugarCane(memory.get("sugar_cane_patch"))
  if cane and cane.upper>0 and caneReady then options.harvest_cane="harvest only upper sugar-cane blocks, leave every root growing, collect and store the yield" end
  for _,plot in ipairs(farmPlots()) do
    if plot.state~="reserved" then
    for x = plot.x0, plot.x1 do
      for z = plot.z0, plot.z1 do
        local crop, error = inspectBlock(x, plot.floorY + 1, z)
        if not crop then return nil, error end
        if crop.block == "wheat" and crop.age == crop.maxAge then mature = mature + 1
        elseif crop.block == "air" or crop.block == "snow" then empty = empty + 1 end
      end
    end
    end
  end
  memory.set("base_facts", "Observed shared supply lower bounds: " .. logs .. " logs, " .. tostring(planks) ..
    " planks and " .. tostring(torches) .. " stored torches. " .. mature .. " mature wheat crops; " ..
    empty .. " empty farm cells. Sugar cane: "..(cane and (cane.roots.." planted roots, "..cane.upper.." harvestable upper blocks") or "not observable")..".")
  if not memory.get("storage_labeled") or memory.get("storage_label_style")~="wall" or next(storage.labelQueue())~=nil then
    options.labels = "attach readable signs directly to the sides of categorized storage chests"
  end
  if mature > 0 or (empty > 0 and countItem("^wheat_seeds$") + (seeds or 0) > 0) then options.farm = "harvest mature wheat, replant and store the surplus" end
  if options.farm and (seeds or 0) < (targets.seeds or 8) then
    options.farm = options.farm .. "; replenish the shared seed reserve toward " .. (targets.seeds or 8)
  end
  local expansion = memory.get("farm_expansion")
  local expanding = farm ~= nil and expansion ~= nil and expansion.state == "reserved"
  if expanding or (farmExpansionDue(farm) and empty == 0 and seeds and seeds + countItem("^wheat_seeds$") >= (targets.seeds or 8)+8+3) then
    options.expand_farm = "enlarge the fully planted wheat farm by up to two rows on open sides using shared seeds; " ..
      "preserve roads, buildings, water, torches and other plants"
  end
  local toolNeeds, toolSummary = tools.upkeepNeeds()
  if not bestTool("axe") or not bestTool("hoe") or next(toolNeeds) then
    options.tools = "replace missing or worn working tools and keep one fresh spare axe, pickaxe, hoe and shovel in Tools storage"
  end
  if planks and planks < (targets.planks or 32) and logs > 0 then options.planks = "craft a modest reserve of planks for the shared base" end
  if torches and torches < (targets.torches or 32) and ((fuel or 0) + (charcoal or 0) > 0 or
      (logs > 0 and (memory.get("furnace") or (cobble or 0) >= 8))) then options.torches = "make torches from shared fuel or smelt charcoal, then store the surplus" end
  if logs < (targets.logs or 64) then options.wood = "gather wood from natural trees in one trip, replant each stump and store it; stop at the stock target" end
  local owedSaplings = 0
  local _, blockedStumps, blockedReason = forestry.debt()
  for item, owed in pairs(forestry.owed()) do
    owedSaplings = owedSaplings + owed
    if not options.replant and countItem("^" .. item .. "$") + (storage.stock("wood", "^" .. item .. "$") or 0) > 0 then
      options.replant = "replant owed saplings at earlier tree stumps from shared saplings"
    end
  end
  local fuelNeed = fuelWanted(fuel, charcoal, logs)
  if fuelNeed > 0 then
    options.fuel = "smelt a modest charcoal reserve for the workshop furnace from shared logs; stop at the fuel target"
  end
  local upkeepDue = settlement.maintenanceDue()
  if upkeepDue then
    options.maintain_buildings = "inspect the completed " .. settlement.get().buildings[upkeepDue].purpose ..
      " and repair missing wall, floor, door or furniture blocks in place; keep player changes"
  end
  local buildings = settlement.get().buildings
  local stonePressure=(memory.get("storage_capacity_sources") or {}).stone
  if buildings.bulk_store and buildings.bulk_store.state~="complete" or
      (stonePressure and not buildings.bulk_store and logs*4+(planks or 0)>=120) then
    options.bulk_store="build and furnish one bulk materials store to relieve the full worksite chests; preserve homes, crops and paths"
  end
  if memory.get("charcoal_batch") then options.finish_charcoal="finish the owned charcoal batch already in the furnace; collect and store the fuel" end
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
    options.roads = "build or widen the connection to " .. road .. " into two clear walking lanes; preserve houses and farmland, and move owned torch posts beside it"
  end
  local lighting=settlement.pendingLighting()
  if lighting then options.road_lights="add spaced wooden fence torch posts beside the completed paths, keeping entrances and the walking route clear" end
  if storage.pendingCategory() then options.storage_capacity="add safely placed labeled capacity for full managed storage, preserving contents and building access" end
  if memory.get("wood_pass") or forestry.pendingCut() then options.wood = "finish the interrupted wood trip, replanting and stowing its remaining supplies" end
  local storageCounts={}
  for _,category in ipairs(storage.categories) do storageCounts[#storageCounts+1]=category..":"..#storage.chests(category) end
  local state = "Shared logs: " .. logs .. "; target: " .. (targets.logs or 64) ..
    "; shared planks: " .. tostring(planks) .. "; shared torches: " .. tostring(torches) ..
    "; shared fuel: " .. tostring((fuel or 0) + (charcoal or 0)) .. "; shared cobble: " .. tostring(cobble) .. "; shared seeds: " .. tostring(seeds) ..
    "; seed reserve target: " .. (targets.seeds or 8) ..
    "; pending quarry pickup: "..tostring(memory.get("surface_stone_batch") and
      memory.get("surface_stone_batch").goal-countItem("^cobblestone$"))..
    "; mature wheat: " .. mature .. "; empty farm cells: " .. empty ..
    "; cane upper blocks: "..tostring(cane and cane.upper)..
    "; farm size: " .. (farm and ((farm.x1 - farm.x0 + 1) .. "x" .. (farm.z1 - farm.z0 + 1)) or "none") ..
    "; farm extension in progress: " .. tostring(expanding) ..
    "; labels done: " .. tostring(memory.get("storage_labeled")) ..
    "; axe: " .. tostring(bestTool("axe") ~= nil) .. "; hoe: " .. tostring(bestTool("hoe") ~= nil) ..
    "; tools: " .. toolSummary .. "; managed storage containers: " .. table.concat(storageCounts,",") ..
    "; carried supplies: " .. table.concat(carried, ",") .. "; drop-off sortable items: "..tostring(inbox and inbox.known)..
    "; drop-off unrecognized items: "..tostring(inbox and inbox.unknown).."; supplied metal smelting inputs: "..tostring(smeltable)..
    "; pending metal batch: "..tostring(memory.get("metal_batch")~=nil)..
    "; pending charcoal batch: "..tostring(memory.get("charcoal_batch")~=nil).."; fuel floor shortfall: "..fuelNeed..
    "; owed saplings: "..owedSaplings.."; blocked replant debt: "..blockedStumps..
    (blockedReason and (" ("..blockedReason..")") or "").."; building upkeep due: "..tostring(upkeepDue).."; buildings: " .. settlement.summary()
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
  local plan = {key = key, state = state, resources = resources, cooling = cooling}
  if (memory.get("wood_pass") or forestry.pendingCut()) and options.wood then
    plan.choice = "wood"
    memory.set("homestead_plan", plan)
    return "wood"
  end
  if expanding and options.expand_farm then
    plan.choice = "expand_farm"
    memory.set("homestead_plan", plan)
    return "expand_farm"
  end
  for _,urgent in ipairs({"storage_capacity","bulk_store","harvest_cane","expand_farm"}) do
    if options[urgent] then
      plan.choice=urgent
      memory.set("homestead_plan",plan)
      return urgent
    end
  end
  local only = next(options)
  if next(options, only) == nil then
    plan.choice = only
    memory.set("homestead_plan", plan)
    return only
  end
  memory.set("homestead_plan", plan)
  if not decide(key, "Plan the next useful job around the shared Minecraft base. " ..
      "Use the observed stocks and available skills. Organize carried supplies before gathering; " ..
      "Finish an owned furnace batch before starting unrelated construction. "..
      "gather only when below the target. Prioritize full worksite storage, its needed bulk-store construction, mature cane and productive farm growth when offered. " ..
      "Choose wait when there is no useful work.", options, state) then
    return nil, "could not request a background plan"
  end
  local deadline = tick + decisionTimeoutTicks()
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

-- Yielding: keep a modest coal and charcoal floor for the workshop furnace.
-- Finishes an owned charcoal batch first, never takes a furnace that holds
-- a pending metal batch, and confirms the stored output.
local function stockFuel()
  if memory.get("metal_batch") then return false, "the furnace is reserved for a pending metal batch" end
  local house = memory.get("house")
  if memory.get("charcoal_batch") then
    local ok, reason = finishCharcoal(house)
    if not ok then return false, reason end
  end
  local function deposit()
    local spare = countItem("^charcoal$") - storage.reserved("charcoal")
    if spare <= 0 then return true end
    local before = storage.stock("metals", "^charcoal$")
    if before == nil or not storage.put("metals", "^charcoal$", spare) then return false end
    local after = storage.stock("metals", "^charcoal$")
    return after ~= nil and after >= before + spare
  end
  if not deposit() then return false, "cannot confirm the stored charcoal" end
  local coal, why = storage.stock("metals", "^coal$")
  local charcoal = storage.stock("metals", "^charcoal$")
  if coal == nil or charcoal == nil then return false, why or "cannot inspect fuel storage" end
  local wanted = math.min(8, ((memory.get("stock_targets") or {}).fuel or 8) - coal - charcoal)
  if wanted <= 0 then return true end
  local ok, reason = makeCharcoal(wanted, house)
  if not ok then return false, reason end
  if not deposit() then return false, "cannot confirm the stored charcoal" end
  return true
end

-- Yielding: run one homestead chore. `logs` is the observed shared log stock.
local function runChore(choice, logs)
  local targets = memory.get("stock_targets") or {logs = 64}
  local ok, reason = true, nil
  if choice == "organize" then ok, reason = storage.sortInventory()
  elseif choice == "labels" then ok, reason = labelStorage(memory.get("house"))
  elseif choice == "farm" then ok, reason = maintainAllFarms()
  elseif choice == "harvest_cane" then
    ok, reason = maintainSugarCane()
    local receipt=memory.get("sugar_cane_harvest")
    if not ok and receipt then receipt.retryAt=tick+1200; memory.set("sugar_cane_harvest",receipt) end
  elseif choice == "expand_farm" then ok, reason = expandFarm((targets.seeds or 8)+8)
  elseif choice == "tools" then ok, reason = tools.upkeep()
  elseif choice=="drop_off" then ok,reason=settlement.setupDropOff()
  elseif choice=="sort_drop_off" then ok,reason=storage.sortDropOff()
  elseif choice=="smelt_metals" then ok,reason=smeltSuppliedMetals()
  elseif choice=="storage_capacity" then ok,reason=storage.expand(storage.pendingCategory())
  elseif choice=="finish_charcoal" then
    ok,reason=finishCharcoal(memory.get("house"))
    if ok then ok=storage.put("metals","^charcoal$") end
    if not ok and not reason then reason="cannot store completed charcoal" end
  elseif choice == "fuel" then ok, reason = stockFuel()
  elseif choice == "maintain_buildings" then ok, reason = settlement.maintain()
  elseif choice == "replant" then
    for item, owed in pairs(forestry.owed()) do
      if countItem("^" .. item .. "$") < owed then storage.fetch("wood", "^" .. item .. "$", owed - countItem("^" .. item .. "$")) end
    end
    ok, reason = forestry.settle(beginWoodPass(), 8)
    if not forestry.stow() and ok then ok, reason = false, "cannot store spare saplings" end
    memory.set("wood_pass", nil)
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
    -- One trip toward the whole bounded deficit, then one deposit.
    local deficit = math.min(64, (targets.logs or 64) - logs)
    if forestry.pendingCut() then
      -- Finish the exact tree a reload or interruption left mid-cut before
      -- fetching saplings, choosing another tree or trusting the target.
      local ready,why=ensureTool("axe")
      if not ready then return false,why end
      beginWoodPass()
      local _, blocker, pending = forestry.finishCut()
      if pending then return false, blocker end
    end
    if deficit > 0 then
      local wood = storage.chests("wood")[1]
      local ready,why=ensureTool("axe")
      if not ready then return false,why end
      local pass = beginWoodPass()
      forestry.prepare()
      local found, supply = chopRound(deficit, pass, wood)
      ok = storage.put("wood", "_log$") and forestry.stow() and found
      memory.set("wood_pass", nil)
      if not ok then reason = (not found and supply) or "no safe reachable trees or wood storage right now" end
    elseif memory.get("wood_pass") then
      -- A reload may commit immediately after the log deposit, or a resumed
      -- cut may finish once the target is met. Finish replant, deposit and
      -- stow cleanup without cutting another tree or leaving a permanently
      -- pending pass.
      ok, reason = forestry.settle(memory.get("wood_pass").id, 8)
      if ok and not storage.put("wood", "_log$") then ok, reason = false, "cannot store the felled logs" end
      if ok and not forestry.stow() then ok, reason = false, "cannot store spare saplings" end
      if ok then memory.set("wood_pass", nil) end
    end
  elseif choice == "workshop" or choice == "storage_shed" or choice=="bulk_store" then
    ok, reason = settlement.work(choice)
  elseif choice == "roads" then
    settlement.recessRoads()
    ok, reason = settlement.buildRoad(settlement.pendingRoad())
  elseif choice=="road_lights" then ok,reason=settlement.lightRoad(settlement.pendingLighting())
  end
  return ok, reason
end

local function homesteadJob()
  while memory.get("job") == "homestead" do
    local ok, reason = setupStorage(memory.get("house"))
    if ok then
      local logs, error = storage.stock("wood", "_log$",(memory.get("stock_targets") or {}).logs or 64)
      if logs == nil then ok, reason = false, error
      else
        local choice
        choice, reason = chooseHomestead(logs)
        if choice == nil then ok = false
        else
          memory.set("active_chore",choice)
          if choice~="wait" then log("upkeep: "..choice) end
          jobs.checkpoint({phase="starting base chore",chore=choice})
          ok, reason = runChore(choice, logs)
          local metrics=memory.get("upkeep_metrics") or {completed=0,blocked=0,waits=0}
          if choice=="wait" then metrics.waits=metrics.waits+1
          elseif ok then metrics.completed=metrics.completed+1
          else metrics.blocked=metrics.blocked+1 end
          metrics.lastChoice,metrics.lastTick=choice,tick
          memory.set("upkeep_metrics",metrics)
          memory.set("last_chore",choice)
          memory.set("active_chore",nil)
          if ok and choice~="wait" then
            local blocked=blockedChores()
            blocked[choice]=nil
            memory.set("homestead_blocked",blocked)
          end
        end
        if not ok and choice then
          local blockers = blockedChores()
          blockers[choice] = {choice = choice, state = (memory.get("homestead_plan") or {}).resources, tick = tick, reason = reason}
          memory.set("homestead_blocked", blockers)
        end
      end
    end
    local last=memory.get("last_chore")
    memory.set("homestead_status", last=="wait" and (memory.get("homestead_reported") or "waiting for crops or useful work") or
      (ok and "base chore finished; checking again shortly" or reason))
    if not ok and memory.get("homestead_reported") ~= reason then
      log("homestead chore blocked: " .. tostring(reason))
      memory.set("homestead_reported", reason)
    elseif ok and last~="wait" then memory.set("homestead_reported", nil) end
    jobs.checkpoint({phase = "resting", status = memory.get("homestead_status")})
    for _ = 1, (ok and last~="wait" and 1 or 5) do
      waitTicks(20)
      jobs.checkpoint({phase = "resting", status = memory.get("homestead_status")})
    end
  end
end

-- Entry points for the homestead's individual chores, used by tests and
-- development tools to exercise the same code the planner runs.
upkeep = {
  run = function(choice)
    local logs, reason = storage.stock("wood", "_log$")
    if logs == nil then return false, reason end
    return runChore(choice, logs)
  end,
  chopRound = chopRound,
  fuelWanted = function()
    return fuelWanted(storage.stock("metals", "^coal$"), storage.stock("metals", "^charcoal$"),
      storage.stock("wood", "_log$") or 0)
  end,
}

-- Owner and legacy requests run before delegate requests. Requests from a
-- player whose permission was removed stay recorded but are not started.
local function requestRank(request)
  if type(request.actor)~="string" or request.actor=="" then return 0 end
  local level=authority(request.actor)
  if level=="none" then return nil end
  return level=="delegate" and 1 or 0
end

local function readyRequest()
  local requests=memory.get("requests") or {}
  local function ready(request)
    return request.status=="queued" or request.status=="working" or
      (request.status=="blocked" and (request.retryAt or 0)<=tick)
  end
  local ranks={}
  for i,request in ipairs(requests) do ranks[i]=requestRank(request) end
  for rank=0,1 do
    for i,request in ipairs(requests) do
      if ranks[i]==rank and (request.kind=="iron_pickaxe" or request.kind=="sugar_cane" or request.kind=="craft") and ready(request) then return request end
    end
    for i,request in ipairs(requests) do
      if ranks[i]==rank and ready(request) then return request end
    end
  end
end

-- A short description of what a remembered request asked for.
local function requestLabel(request)
  if request.outputs then
    local outputs={}
    for _,output in ipairs(request.outputs) do outputs[#outputs+1]=crafting.quantity(output.item,output.count) end
    return crafting.join(outputs)
  end
  return ({road="the connecting road",house_building="the requested house and its road",
    storage_building="the requested storage building and its road",farm_building="the requested farm and its road",
    smelt_iron="the requested iron",iron_pickaxe="the requested iron pickaxe",torches="the requested torches",
    name="the requested name change"})[request.kind] or "the requested work"
end

local MAX_ACTIVE_REQUESTS=8

local function requestActive(request)
  return request.status=="queued" or request.status=="working" or request.status=="blocked"
end

-- A parked request that started or delivered anything is unfinished history:
-- its delivered counts, recipe and carried-output receipts describe accepted
-- work and are kept apart from the active queue and from finished records.
local function stoppedWithProgress(request)
  if request.status~="parked" then return false end
  if request.parkedFrom=="working" or (request.delivered or 0)>0 or (request.chestConsumed or 0)>0 or
      (request.chestFetched or 0)>0 or request.buildingId or request.craftTarget then return true end
  for _,output in ipairs(request.outputs or {}) do
    if (output.delivered or 0)>0 or output.craftTarget or (output.carriedAtStop or 0)>0 then return true end
  end
  return false
end

-- Requests a pending transfer or a current/suspended job still refers to.
local function referencedRequests()
  local ids={}
  local transfer=memory.get("__transfer")
  if transfer and transfer.payload and transfer.payload.id then ids[transfer.payload.id]=true end
  for _,key in ipairs({"__job","background_job"}) do
    local job=memory.get(key)
    if job and job.kind=="request" and job.payload and job.payload.id then ids[job.payload.id]=true end
  end
  return ids
end

-- Stopped craft work no longer reserves its outstanding outputs. Record what
-- the bot was carrying beyond its own copies, so those crafted items are
-- accounted for when they return to ordinary inventory and storage.
local function reconcileStoppedCraft(request)
  for _,output in ipairs(request.outputs or {}) do
    if output.craftTarget and not output.unsupported then
      local own=output.craftTarget-output.count+(output.planDelivered or 0)
      output.carriedAtStop=math.max(0,countItem("^"..output.item.."$")-own)
      log("stopped request "..request.id.." "..output.item..": delivered "..tostring(output.delivered or 0).."/"..
        output.count..", carried crafted "..output.carriedAtStop)
    end
  end
end

-- Requests whose actor lost permission are set aside when work is next
-- dispatched after the change is saved, with a notice on their original
-- route. The request currently running finishes normally. Parked records keep
-- their outputs and receipts but no longer count as active work or reserve
-- supplies. They are never resumed automatically.
local function parkUnauthorizedRequests()
  -- Unsaved revocations already stop requests from starting; parking waits
  -- until the change is durable, so a failed write leaves them queued.
  if not ownership or not ownership.settled or not ownership.settled() then return end
  local requests=memory.get("requests") or {}
  local job=memory.get("__job")
  local running=tasks.current()=="request" and job and job.kind=="request" and job.payload and job.payload.id
  local parked={}
  for _,request in ipairs(requests) do
    if requestActive(request) and request.id~=running and requestRank(request)==nil then
      request.parkedFrom,request.status,request.parkedAt=request.status,"parked",tick
      if request.kind=="craft" then reconcileStoppedCraft(request) end
      parked[#parked+1]=request
    end
  end
  if #parked==0 then return end
  memory.set("requests",requests)
  local gaps=memory.get("capability_requests") or {}
  for _,gap in ipairs(gaps) do
    for _,request in ipairs(parked) do if gap.requestId==request.id then gap.status="parked" end end
  end
  if #gaps>0 then memory.set("capability_requests",gaps) end
  local owner=botOwner() or "my owner"
  for _,request in ipairs(parked) do
    log("parked request "..request.id.." from "..tostring(request.sender)..": permission removed")
    local text=request.sender..", "..owner.." no longer lets me take your requests, so "..
      (stoppedWithProgress(request) and ("I've stopped working on "..requestLabel(request)..".") or
        ("I won't start "..requestLabel(request).."."))
    if notifyRequester then notifyRequester(request.id,text) end
  end
end

-- True when a delegate's message would override movement the owner asked for.
local function ownerHoldsMovement()
  if mode=="idle" or authority()~="delegate" then return false end
  local route=memory.get("movement_request")
  return route~=nil and authority(route.actor)=="owner"
end

local function saveRequest(request)
  if request.status=="done" or request.status=="unsupported" or request.status=="rejected" or request.status=="cancelled" then
    request.finishedAt=request.finishedAt or tick
  end
  local requests = memory.get("requests") or {}
  if request.status=="done" then
    request.error,request.notice,request.retryAt,request.blockedAt=nil,nil,nil,nil
    if not request.completionOrder then
      -- Uptime ticks restart with the server. This counter is saved alongside
      -- the requests, and records completion rather than acceptance order.
      local sequence=memory.get("request_completion_sequence") or 0
      for _,value in ipairs(requests) do sequence=math.max(sequence,value.completionOrder or 0) end
      request.completionOrder=sequence+1
      memory.set("request_completion_sequence",request.completionOrder)
    end
  end
  for i, value in ipairs(requests) do if value.id == request.id then requests[i] = request; break end end
  memory.set("requests", requests)
  local gaps=memory.get("capability_requests") or {}
  local changed=false
  for _,gap in ipairs(gaps) do
    if gap.requestId==request.id then gap.status=request.status; changed=true end
  end
  if changed then memory.set("capability_requests",gaps) end
end

jobs.registerTransfer("request_delivery",function(receipt,moved)
  assert(receipt.direction=="deposit")
  for _,request in ipairs(memory.get("requests") or {}) do
    if request.id==receipt.payload.id then
      if request.kind=="craft" then
        local output=request.outputs[receipt.payload.output]
        assert(output and output.item==receipt.item,"delivery item disagrees with request")
        output.delivered=receipt.payload.delivered+moved
        if moved>0 then output.destination=receipt.target end
        saveRequest(request)
        return
      end
      assert((request.kind=="torches" and receipt.item=="torch") or
        (request.kind=="iron_pickaxe" and receipt.item=="iron_pickaxe"),"delivery item disagrees with request")
      request.delivered=receipt.payload.delivered+moved
      if moved>0 then request.destination=receipt.target end
      saveRequest(request)
      return
    end
  end
  error("the pending delivery has no remembered request")
end)

local function loadRequest(id)
  for _,value in ipairs(memory.get("requests") or {}) do if value.id==id then return value end end
end

local BRIDGE_NOTICE="I need the updated Wayfolk mod installed before I can craft requested items"
local FULL_INVENTORY={["need free inventory space"]=true,["no inventory space for the crafted items"]=true}
local CRAFT_NOTICES={
  ["no inventory space for the crafted items"]="I need more free inventory space first",
  ["need a crafting table"]="I need a crafting table nearby",
  ["cannot reach a crafting table"]="I can't reach the crafting table",
  ["need free inventory space"]="I need more free inventory space first",
}

local function owned(output)
  if output.count==1 then return crafting.label(output.item) end
  return crafting.quantity(output.item,output.count)
end

-- Ordinary-language progress for the requester, built only from recorded
-- outputs, missing ingredients and known blockers.
local function craftNotice(request)
  local places,order,pending={},{},{}
  for _,output in ipairs(request.outputs) do
    local remaining=crafting.quantity(output.item,output.count-(output.delivered or 0))
    if output.unsupported then
      pending[#pending+1]="I can't craft "..crafting.label(output.item).." yet: it "..output.unsupported
    elseif (output.delivered or 0)>=output.count then
      local d=output.destination
      local place=storage.labels[storage.category(output.item) or "inbox"].." chest at "..d.x..", "..d.y..", "..d.z
      if not places[place] then places[place]={}; order[#order+1]=place end
      table.insert(places[place],owned(output))
    elseif output.missing then
      local parts={}
      for _,missing in ipairs(output.missing) do parts[#parts+1]=missing.label.." ×"..missing.count end
      pending[#pending+1]="for "..remaining.." I still need "..crafting.join(parts)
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

local function deliverCrafted(request,index,limit)
  local output=request.outputs[index]
  local category=storage.category(output.item) or "inbox"
  local reason
  local goal=output.delivered+limit
  for _,chest in ipairs(storage.chests(category)) do
    if output.delivered<goal then
      local _,error=jobs.transfer("request_delivery",chest,output.item,"deposit",goal-output.delivered,nil,
        {id=request.id,output=index,delivered=output.delivered})
      request=loadRequest(request.id)
      output=request.outputs[index]
      if error then reason=error end
      if memory.get("__transfer") then break end
    end
  end
  if output.delivered<goal then
    output.blocked=reason or storage.labels[category].." storage is missing, full or unreachable"
    output.notice="the "..storage.labels[category].." chest is missing, full or out of reach"
  end
  return request
end

-- Yielding: chooses a satisfiable plan for `needed` more of one output, or
-- records why it cannot be crafted now.
local function planCraft(request,output,needed,supplies)
  local names,available,candidates={},{},{}
  for _,stack in ipairs(inventory) do names[stack.item]=true end
  for item in pairs(supplies) do names[item]=true end
  names[output.item]=nil
  for item in pairs(names) do
    available[item]=math.max(0,countItem("^"..item.."$")-storage.reserved(item))+(supplies[item] and supplies[item].count or 0)
  end
  candidates=crafting.candidates(available)
  if not names.cobblestone and bestTool("pickaxe") and memory.get("house") then candidates[#candidates+1]="cobblestone" end
  local truncated=#candidates>crafting.maxCandidates
  for i=#candidates,crafting.maxCandidates+1,-1 do candidates[i]=nil end
  local observation,why=lookupRecipe(output.item,candidates)
  if not observation then
    output.blocked=why or "recipe data is unavailable"
    output.notice=BRIDGE_NOTICE
    return nil
  end
  if #candidates>0 and observation.remainders_reported~=true then
    output.blocked="the bridge did not report recipe candidates and crafting remainders"
    output.notice=BRIDGE_NOTICE
    return nil
  end
  local plan,unsupported,permanent=crafting.choose(observation,needed,available,output.item,#candidates>0,output.recipe)
  if not plan then
    if permanent then output.unsupported=unsupported else output.blocked=unsupported end
  elseif plan.incomplete or (#plan.missing>0 and (truncated or request.unavailable)) then
    output.blocked="incomplete supply or recipe observation"
    output.notice=request.unavailable and "I couldn't check "..request.unavailable..", so I don't know yet whether we have the ingredients"
      or "I couldn't confirm which of our supplies fit the recipe"
  elseif plan.table and not findCraftingTable() then
    plan.item=output.item
    if not crafting.ensureStation(supplies,plan) then output.blocked="need a crafting table"; output.notice=CRAFT_NOTICES[output.blocked]; return nil end
    return planCraft(request,output,needed,supplies)
  elseif #plan.missing>0 then
    local chain=crafting.chain(plan,available,candidates,output.item)
    if chain and #chain>1 then
      for index=1,#chain-1 do
        local step=chain[index]
        local ok,why
        if step.gather then ok,why=gatherCobblestone(step.gather)
        else
          local target=countItem("^"..step.item.."$")+step.batches*step.output_count
          ok,why=crafting.make(step.item,target,step,supplies)
        end
        if not ok then output.blocked=why; output.notice=CRAFT_NOTICES[why]; return nil end
      end
      return planCraft(request,output,needed,supplies)
    end
    output.missing=plan.missing
    output.blocked="missing ingredients"
  else
    return plan,available
  end
end

-- Yielding: craft and deliver each requested output from the live recipe
-- manager and observed shared supplies. Absolute carried targets and delivery
-- receipts keep retries, reloads and restarts from making extra items.
local function craftRequestJob(request)
  local resolved,reason=jobs.resolveTransfer()
  request=loadRequest(request.id)
  if not resolved then
    request.status,request.error,request.retryAt,request.blockedAt="blocked",reason,tick+600,tick
    saveRequest(request)
    return true
  end
  local supplies
  for index=1,#request.outputs do
    local output=request.outputs[index]
    output.missing,output.notice,output.blocked=nil,nil,nil
    if not output.unsupported and output.delivered<output.count then
      local pattern="^"..output.item.."$"
      if not output.craftTarget then
        output.craftTarget=countItem(pattern)+output.count-output.delivered
        output.planDelivered=output.delivered
        saveRequest(request)
      end
      local own=output.craftTarget-output.count+output.planDelivered
      for _=1,output.count+1 do
        local target=output.craftTarget-(output.delivered-output.planDelivered)
        local before,delivered=countItem(pattern),output.delivered
        local needed=target-before
        if needed>0 then
          if not supplies then
            local unavailable
            supplies,unavailable=storage.census()
            local labels,seen={},{}
            for _,label in ipairs(unavailable) do if not seen[label] then seen[label]=true; labels[#labels+1]="the "..label.." chest" end end
            request.unavailable=#labels>0 and crafting.join(labels) or nil
          end
          local plan,available=planCraft(request,output,needed,supplies)
          if plan then
            -- Prerequisite gathering can equip this tool again. Protect the
            -- working copies after preparation, immediately before crafting.
            if countItem(pattern)<=own and not crafting.parkOwn(output.item) then
              output.blocked="cannot set aside the bot's own "..crafting.label(output.item)
              break
            end
            local round=needed
            while round>plan.output_count and crafting.freeSlots()<crafting.slotsNeeded(output.item,plan) do
              round=math.max(plan.output_count,math.ceil(round/2))
              local smaller=crafting.choose({ok=true,complete=true,remainders_reported=true,recipes={plan.source}},
                round,available,output.item,true,plan.recipe)
              if not smaller or #smaller.missing>0 then break end
              plan=smaller
            end
            output.recipe=plan.recipe
            saveRequest(request)
            local ok,why=crafting.make(output.item,before+round,plan,supplies)
            if not ok then
              output.blocked=why
              output.notice=CRAFT_NOTICES[why]
            end
          end
          saveRequest(request)
        end
        local deliverable=math.min(output.count-output.delivered,countItem(pattern)-own)
        if deliverable>0 and not output.unsupported then
          local craftBlocker,craftNotice=output.blocked,output.notice
          output.blocked,output.notice=nil,nil
          request=deliverCrafted(request,index,deliverable)
          output=request.outputs[index]
          if not output.blocked and not (FULL_INVENTORY[craftBlocker] and output.delivered>delivered) then
            output.blocked,output.notice=craftBlocker,craftNotice
          end
          saveRequest(request)
        end
        if output.delivered>=output.count or output.blocked or output.missing or output.unsupported then break end
        if countItem(pattern)==before and output.delivered==delivered then break end
      end
    end
  end
  local finished,delivered,blocker=true,false,nil
  for _,output in ipairs(request.outputs) do
    if not output.unsupported and output.delivered<output.count then
      finished=false
      blocker=blocker or output.blocked
    end
    if output.delivered>0 then delivered=true end
    if output.unsupported and not output.gapRecorded then
      output.gapRecorded=true
      local gaps=memory.get("capability_requests") or {}
      if #gaps>=16 then table.remove(gaps,1) end
      gaps[#gaps+1]={id="craft:"..request.id..":"..output.item,sender=request.sender,
        text=request.source and request.source.text or "craft "..output.item,item=output.item,status="missing",tick=tick}
      memory.set("capability_requests",gaps)
      log("capability gap: cannot craft "..output.item.." because it "..output.unsupported)
    end
  end
  if finished then
    request.status,request.error=delivered and "done" or "unsupported",nil
    request.skillNotice=crafting.completeSkill(request)
  else
    request.status,request.error,request.retryAt,request.blockedAt="blocked",blocker or "unfinished",tick+6000,tick
    log("craft request blocked: "..tostring(request.error))
  end
  local notice=craftNotice(request)
  if request.skillNotice then notice=notice.." "..request.skillNotice end
  if notice~=request.notice then
    request.notice=notice
    say(request.sender..", "..notice)
  end
  saveRequest(request)
  return true
end

local function requestJob(payload)
  local request
  for _, value in ipairs(memory.get("requests") or {}) do if value.id == payload.id then request = value; break end end
  if not request or request.status == "done" or request.status=="parked" then return true end
  request.status = "working"
  request.error,request.retryAt,request.blockedAt=nil,nil,nil
  saveRequest(request)
  if request.kind=="place_chests" then
    local ok,reason=storage.placeRequestedChests(request)
    if ok then
      request.status,request.error,request.phase="done",nil,"placed"
      local cell=request.chestPlan.cells[1]
      say(request.sender..", the "..(request.count==2 and "double chest" or crafting.quantity("chest",request.count))..
        " is placed and accessible at "..cell.x..", "..cell.y..", "..cell.z..".")
    else
      request.status,request.error,request.retryAt,request.blockedAt="blocked",reason,tick+600,tick
      local notice="I haven't placed those chests yet: "..tostring(reason).."."
      if notice~=request.notice then request.notice=notice; say(request.sender..", "..notice) end
      log("requested chest placement blocked: "..tostring(reason))
    end
    saveRequest(request)
    return true
  end
  if request.kind=="name" then
    local result,reason=chooseOwnName(request.name)
    if result then
      memory.set("display_name",result.name)
      request.status,request.chosenName="done",result.name
      say("Call me "..result.name..".")
    else
      request.status,request.error="rejected",reason
      log("name change refused: "..tostring(reason))
      local friendly=reason=="that name belongs to a whitelisted human player" or reason=="that player name is already in use"
      say(friendly and "That name already belongs to another player; I'll keep my current name." or "I couldn't change my name just now.")
    end
    saveRequest(request)
    return true
  end
  if request.kind=="craft" then return craftRequestJob(request) end
  if request.kind=="road" then
    local ok,reason=settlement.buildRoad(request.destination,request.repairNetwork)
    if ok then
      request.status,request.error="done",nil
      local b=settlement.get().buildings[request.destination]
      say("The road to "..(b and b.purpose or "the farm").." is ready.")
    else
      request.status,request.error,request.retryAt,request.blockedAt="blocked",reason or "the road is unfinished",tick+600,tick
      local notice="The road is unfinished: "..request.error..". I'll keep its progress and retry."
      if request.notice~=notice then request.notice=notice; say(request.sender..", "..notice) end
    end
    saveRequest(request)
    return true
  end
  if request.kind=="storage_building" or request.kind=="house_building" or request.kind=="farm_building" then
    local kind=request.kind=="house_building" and "house" or request.kind=="farm_building" and "farm" or "storage"
    request.buildingId=request.buildingId or "requested_"..(kind=="storage" and "store" or kind).."_"..request.id
    saveRequest(request)
    local ok,reason
    if kind~="farm" and request.siteStrict==nil and request.phase~="connecting road" then
      local spec
      spec,reason=settlement.buildSpec({text=request.source and request.source.text or "",target=request.locationSource=="explicit coordinates" and request.target or nil})
      if spec then request.material,request.siteStrict=spec.material,spec.strict; saveRequest(request) end
    end
    local anchor={x=request.target.x,y=request.target.y,z=request.target.z,strict=request.siteStrict~=false}
    if reason then ok=false
    elseif request.phase=="connecting road" then ok=true
    elseif kind=="farm" then ok,reason=settlement.requestedFarm(request.buildingId,request.target)
    else ok,reason=settlement.work(request.buildingId,anchor,kind,request.material) end
    if ok then
      request.phase="connecting road"
      saveRequest(request)
      jobs.checkpoint({phase="connecting the requested "..kind,building=request.buildingId})
      ok,reason=settlement.buildRoad(request.buildingId)
    end
    if ok then
      request.status,request.error="done",nil
      request.phase="complete"
      local p=settlement.endpoints()[request.buildingId]
      request.notice="the "..kind.." and its road are ready at "..p.x..", "..p.y..", "..p.z.."."
      say(request.sender..", "..request.notice)
    else
      request.status,request.error,request.retryAt,request.blockedAt="blocked",reason or "the "..kind.." is unfinished",tick+600,tick
      local notice="The "..kind.." request is unfinished: "..request.error..". I'll keep its progress and retry."
      if request.notice~=notice then request.notice=notice; say(request.sender..", "..notice) end
      log(kind.." request blocked: "..request.error)
    end
    saveRequest(request)
    return true
  end
  if request.kind=="sugar_cane" then
    local plan,reason=request.canePlan,nil
    if not plan then
      plan,reason=planSugarCane()
      if plan then request.canePlan=plan; saveRequest(request) end
    end
    local ok=plan~=nil
    if ok then
      local missing=0
      for i=1,request.count or #plan.cells do
        local c=plan.cells[i]
        local seen=inspectBlock(c.x,c.y,c.z)
        if not seen then ok,reason=false,"cannot inspect the sugar-cane patch"; break end
        if seen.block~="sugar_cane" then missing=missing+1 end
      end
      if ok and missing>countItem("^sugar_cane$") then
        storage.fetch("food","^sugar_cane$",missing-countItem("^sugar_cane$"))
        if missing>countItem("^sugar_cane$") then storage.fetch("inbox","^sugar_cane$",missing-countItem("^sugar_cane$")) end
      end
      if ok and not request.count then
        request.count=math.min(#plan.cells,#plan.cells-missing+countItem("^sugar_cane$"))
        if request.count==0 then request.count=nil; ok,reason=false,"need sugar cane in shared storage" end
        saveRequest(request)
      end
      if ok then
        local planted
        ok,reason,planted=plantSugarCane(plan,request.count)
        if ok then request.planted=planted end
      end
    end
    if ok then
      request.status,request.error="done",nil
      local c=plan.cells[1]
      say(request.sender..", the sugar cane is planted by the water at "..c.x..", "..c.y..", "..c.z..".")
    else
      request.status,request.error,request.retryAt,request.blockedAt="blocked",reason,tick+6000,tick
      log("sugar-cane request blocked: "..tostring(reason))
      if reason and reason:find("need sugar cane",1,true) then
        say(request.sender..", I need sugar cane in a shared chest before I can plant it.")
      elseif reason and (reason:find("water",1,true) or reason:find("ground",1,true)) then
        say(request.sender..", I need a clear patch of dirt or sand next to water.")
      else
        say(request.sender..", I haven't managed to plant the sugar cane yet. I'll try again shortly.")
      end
    end
    saveRequest(request)
    return true
  end
  if request.kind=="iron_pickaxe" then
    local delivered=request.delivered or 0
    if not request.craftTarget then
      request.craftTarget=countItem("^iron_pickaxe$")+request.count-delivered
      saveRequest(request)
    end
    local ok,reason=true,nil
    if delivered<request.count then ok,reason=makeIronPickaxe(request.craftTarget) end
    if ok then
      for _,chest in ipairs(storage.chests("tools")) do
        if delivered<request.count then
          local moved,error=jobs.transfer("request_delivery",chest,"iron_pickaxe","deposit",request.count-delivered,nil,
            {id=request.id,delivered=delivered})
          delivered=delivered+moved
          request.delivered=delivered
          if moved>0 then request.destination=chest end
          saveRequest(request)
          if error then reason=error end
          if memory.get("__transfer") then break end
        end
      end
      ok=delivered>=request.count
      if not ok and not reason then reason="Tools storage is missing, full or unreachable" end
    end
    if ok then
      request.status,request.error="done",nil
      say(request.sender..", your iron pickaxe is in the Tools chest at "..
        request.destination.x..", "..request.destination.y..", "..request.destination.z..".")
    else
      request.status,request.error,request.retryAt,request.blockedAt="blocked",reason,tick+6000,tick
      log("pickaxe request blocked: "..tostring(reason))
      if reason and reason:find("need three iron",1,true) then
        say(request.sender..", I need three iron ingots to make your pickaxe.")
      elseif reason and reason:find("need sticks",1,true) then
        say(request.sender..", I need some sticks or wood to make your pickaxe.")
      else
        say(request.sender..", I haven't finished your pickaxe yet. I'll try again shortly.")
      end
    end
    saveRequest(request)
    return true
  end
  if request.kind=="smelt_iron" then
    local ok,reason
    for _=1,64 do
      local nextRequest=readyRequest()
      if not memory.get("metal_batch") and not memory.get("charcoal_batch") and
          nextRequest and nextRequest.id~=request.id then return true end
      if memory.get("charcoal_batch") then
        ok,reason=finishCharcoal(memory.get("house"))
        if not ok then break end
      end
      local batchCount
      ok,reason,batchCount=smeltSuppliedMetals("iron_ingot",request.id)
      for _,value in ipairs(memory.get("requests") or {}) do if value.id==request.id then request=value; break end end
      if not ok or batchCount==0 then break end
      jobs.checkpoint({phase="smelting requested iron",delivered=request.delivered or 0})
      ok,reason=false,"more supplied iron remains for the next trip"
    end
    if ok then
      request.status,request.error="done",nil
      if (request.delivered or 0)>0 then
        local destination=request.destination
        say(request.sender..", I smelted "..request.delivered.." iron ingots. They're in the Metals & Fuel chest at "..
          destination.x..", "..destination.y..", "..destination.z..".")
      else
        say(request.sender..", I couldn't find any raw iron or iron ore in our shared supplies to smelt.")
      end
    else
      request.status,request.error,request.retryAt,request.blockedAt="blocked",reason,tick+6000,tick
      log("iron request blocked: "..tostring(reason))
      if reason and reason:find("fuel",1,true) then
        say(request.sender..", I need more coal or wood to finish smelting the iron.")
      else
        say(request.sender..", I haven't finished the iron yet. I'll try again shortly.")
      end
    end
    saveRequest(request)
    return true
  end
  if request.kind~="torches" then
    request.status,request.error="unsupported","unknown request kind: "..tostring(request.kind)
    log("refusing request "..tostring(request.id)..": "..request.error)
    saveRequest(request)
    return true
  end
  local ok, reason = makeTorches(request.count - (request.delivered or 0) + 4)
  if ok then
    local delivered = request.delivered or 0
    for _, chest in ipairs(storage.chests("stone")) do
      if delivered < request.count then
        local moved, error = jobs.transfer("request_delivery",chest,"torch","deposit",request.count-delivered,nil,
          {id=request.id,delivered=delivered})
        delivered = delivered + moved
        request.delivered = delivered
        request.destination = chest
        saveRequest(request)
        if error then reason = error end
        if memory.get("__transfer") then break end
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
    log("torch request blocked: " .. tostring(reason))
    if reason and (reason:find("need",1,true) or reason:find("fuel",1,true)) then
      say(request.sender .. ", I need more wood or fuel before I can finish those torches.")
    else
      say(request.sender .. ", I haven't finished those torches yet. I'll try again shortly.")
    end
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

-- Player movement uses the same yielding, surveyed navigation as work jobs.
-- Retain the player identity in the checkpoint so a reload cannot strand it.
jobs.register("approach_player", function(payload)
  for attempt=1,4 do
    local target=findPlayer(payload.id)
    if not target then status("waiting for the requested player to return"); return false end
    if distanceTo(target.x,target.z)<=3 and math.abs(me.y-target.y)<=1.2 then faceTowards(target); return true end
    status("finding a path to "..target.name)
    local reached=goTo(target.x,target.z,2.5,1200,nil,target.y)
    target=findPlayer(payload.id)
    if target and distanceTo(target.x,target.z)<=3 and math.abs(me.y-target.y)<=1.2 then faceTowards(target); return true end
    if not reached then
      memory.set("movement_blocker","no supported route to the requested player")
      return false
    end
  end
  memory.set("movement_blocker","the player moved beyond the planned destination")
  return false
end)

local CLARIFICATION_SECONDS = 60 * 10
-- Tolerated backward wall-clock adjustment before an age is untrustworthy.
local CLOCK_SKEW_SECONDS = 60
local MAX_CLARIFICATIONS = 4

-- Whether two chat records share one authoritative speaker and channel. The
-- server-supplied UUID is authoritative; names only identify legacy records.
local function sameScope(a,b)
  if (a.recipient or "")~=(b.recipient or "") then return false end
  if (a.actor or "")~="" or (b.actor or "")~="" then return (a.actor or "")==(b.actor or "") end
  return a.sender==b.sender
end

-- Conversation, status, memory and movement leave an open question open.
local CONTINUING_EXEMPT={idle=true,status=true,activity=true,remember_fact=true,forget_fact=true,recall_memory=true,
  come=true,follow=true,stay=true,list_craft_skills=true}

-- Whether choosing an action answers the open question. The answer must keep
-- the action the question was about, unless the question was what item the
-- speaker meant, whose answer can change the action (craft vs place).
local function continues(origin,choice)
  return origin~=nil and not CONTINUING_EXEMPT[choice] and (origin.choice==choice or origin.reinterpret==true)
end

-- The complete human request: an earlier unfinished request plus the answer
-- to the bot's question about it, or just the message itself. With a choice,
-- earlier text counts only when that choice continues the earlier request, so
-- words from an unrelated earlier request never authorize a different action.
local function requestText(chat,choice)
  if not chat then return "" end
  local origin=chat.followUp
  if origin and (choice==nil or continues(origin,choice)) then return origin.text.."\n"..(chat.text or "") end
  return chat.text or ""
end

local function hasWord(text,word) return text:match("%f[%a]"..word.."%f[%A]")~=nil end

-- Speaker-relative location words; their meaning comes from the captured
-- speaker snapshot, never from a remembered or nearby place.
local function deictic(text)
  text=text:lower()
  if hasWord(text,"here") then return true end
  for _,noun in ipairs({"spot","place","location","room","area","position"}) do
    if text:match("%f[%a]this%s+"..noun.."%f[%A]") then return true end
  end
  return false
end

-- Resources that exist in the world only as ore, words asking to process
-- materials already obtained or to use existing supplies, and nouns that make
-- a mineral name an item (an iron pickaxe is not iron to gather).
local MINERALS={ore=true,ores=true,iron=true,gold=true,copper=true,coal=true,diamond=true,diamonds=true,
  redstone=true,lapis=true,emerald=true,emeralds=true,quartz=true,debris=true,netherite=true}
local PROCESSING={smelt=true,smelts=true,smelted=true,smelting=true,cook=true,cooking=true,furnace=true,
  ingot=true,ingots=true,melt=true,refine=true,process=true,processing=true}
local SUPPLIES={chest=true,chests=true,storage=true,stored=true,supplies=true,supplied=true,inventory=true}
local MINERAL_ITEMS={pickaxe=true,pick=true,axe=true,shovel=true,sword=true,hoe=true,tool=true,tools=true,
  helmet=true,chestplate=true,leggings=true,boots=true,armor=true,armour=true,block=true,blocks=true,
  bars=true,door=true,doors=true,trapdoor=true,nugget=true,nuggets=true,golem=true}

-- Extracting resources from the world. "mine" is also a noun ("the mine")
-- and a pronoun ("that's mine"); only the verb asks for mining. Gathering,
-- collecting or finding ore always extracts it; another mineral name counts
-- unless the request is about processing it or taking it from existing supplies.
local function miningRequested(chat,choice)
  local text=" "..requestText(chat,choice):lower():gsub("[^%a]"," ").." "
  for _,verb in ipairs({"mining","dig","digging","excavate","excavating","quarry","quarrying"}) do
    if hasWord(text,verb) then return true end
  end
  for before in text:gmatch("(%a*)%s+mine%f[%A]") do
    if not ({the=true,our=true,a=true,this=true,that=true,my=true,your=true,his=true,her=true,their=true,
        its=true,is=true,was=true,are=true,s=true,old=true,new=true})[before] then return true end
  end
  local words={}
  for word in text:gmatch("%a+") do words[#words+1]=word end
  local acquiring,ore,resource,existing=false,false,false,false
  for i,word in ipairs(words) do
    if PROCESSING[word] or SUPPLIES[word] then existing=true end
    if word=="find" or word=="gather" or word=="gathering" or word=="collect" or word=="collecting" or word=="obtain" then acquiring=true end
    if word=="ore" or word=="ores" then ore=true end
    if MINERALS[word] and not MINERAL_ITEMS[words[i+1] or ""] then resource=true end
  end
  return acquiring and (ore or (resource and not existing))
end

-- Smelting supplied inputs, crafting items or answering a question does not mine anything. Only
-- cobblestone has a supported gathering path (the bounded surface quarry).
local function miningSubstituted(chat,choice,details)
  if not miningRequested(chat,choice) then return false end
  if choice=="smelt_iron" then return true end
  -- A routed factual question keeps its reading answer; only a request the
  -- route sent to the action stage cannot become one.
  if choice=="status" then return chat.stage=="action" end
  if choice~="craft_items" then return false end
  for _,entry in ipairs(type(details)=="table" and type(details.items)=="table" and details.items or {}) do
    if type(entry)~="table" or type(entry.item)~="string" or entry.item:gsub("^minecraft:","")~="cobblestone" then return true end
  end
  return false
end

-- Retains an accepted request that cannot start until the speaker answers a
-- question. The next task message from the same speaker and channel is
-- interpreted together with it through the normal route and action stages.
local function askClarification(chat,question,silent,reinterpret)
  if chat then
    local list=memory.get("clarifications") or {}
    for i=#list,1,-1 do if sameScope(list[i],chat) then table.remove(list,i) end end
    while #list>=MAX_CLARIFICATIONS do table.remove(list,1) end
    local origin=chat.followUp or {}
    local chain={}
    for _,key in ipairs(origin.messageKeys or {}) do chain[#chain+1]=key end
    if chat.messageKey and #chain<8 then chain[#chain+1]=chat.messageKey end
    list[#list+1]={key=origin.key or chat.key,messageKey=origin.messageKey or chat.messageKey,messageKeys=chain,
      text=requestText(chat):sub(-1024),question=question,askedAt=tick,
      askedClock=type(wallClock)=="function" and wallClock() or nil,at=origin.at or chat.at,
      sender=chat.sender,senderId=chat.senderId,actor=chat.actor,recipient=chat.recipient,
      observed=origin.observed or chat.observed,target=chat.target or origin.target,
      targetError=chat.target==nil and (chat.targetError or origin.targetError) or nil,category=chat.category or origin.category,
      choice=chat.choice,reinterpret=reinterpret or nil}
    memory.set("clarifications",list)
  end
  if not silent then say(question) end
end

-- Whether a question is still open. Wall-clock age survives server restarts;
-- uptime ticks restart at zero, so an entry without a wall-clock time whose
-- tick lies in the future came from an earlier uptime and has unknown age.
local function clarificationOpen(entry)
  local now=type(wallClock)=="function" and wallClock() or nil
  if now and type(entry.askedClock)=="number" then
    local age=now-entry.askedClock
    return age>=-CLOCK_SKEW_SECONDS and age<=CLARIFICATION_SECONDS
  end
  local age=tick-(entry.askedAt or tick)
  return age>=0 and age<=CLARIFICATION_SECONDS*20
end

-- Attaches the speaker's open clarification to a newly received message.
local function openClarification(chat)
  local list=memory.get("clarifications") or {}
  local kept,found={},nil
  for _,entry in ipairs(list) do
    if clarificationOpen(entry) then
      kept[#kept+1]=entry
      if sameScope(entry,chat) then found=entry end
    end
  end
  if #kept~=#list then memory.set("clarifications",kept) end
  return found
end

-- An accepted action answering the open question continues the earlier
-- request exactly once. Any other message is handled on its own and leaves
-- the question open.
local function continueClarification(chat,choice)
  local origin=chat and chat.followUp
  if not origin then return end
  if not continues(origin,choice) then chat.followUp=nil; return end
  local list=memory.get("clarifications") or {}
  for i=#list,1,-1 do
    if list[i].key==origin.key and sameScope(list[i],chat) then table.remove(list,i) end
  end
  memory.set("clarifications",list)
  local chats=memory.get("pending_chats") or {}
  for i=#chats,1,-1 do if chats[i].key==origin.key and chats[i].suspended then table.remove(chats,i) end end
  memory.set("pending_chats",chats)
  -- The latest message's own HERE or coordinates win; otherwise the place
  -- captured with the original request still applies.
  if chat.target==nil and not chat.targetError and not deictic(chat.text or "") then
    chat.observed=origin.observed or chat.observed
    chat.target,chat.targetError=origin.target,origin.targetError
  end
  chat.category=chat.category or origin.category
  chat.continues={key=origin.key,messageKey=origin.messageKey,messageKeys=origin.messageKeys,text=origin.text,question=origin.question}
end

-- Request receipt metadata, including the original message a clarification
-- answer continued.
local function requestSource(chat,extra)
  if not chat then return nil end
  local source={key=chat.key,messageKey=chat.messageKey,text=requestText(chat):sub(-512),at=chat.at,continues=chat.continues}
  for key,value in pairs(extra or {}) do source[key]=value end
  return source
end

-- Location for a physical request: explicit coordinates, the speaker's
-- captured HERE, or a named place resolved only from player-taught memories.
-- An unknown or ambiguous name returns a question instead of a nearby guess.
local function requestedPlace(chat,details)
  if not chat then return nil end
  if chat.target then return chat.target,"explicit coordinates" end
  local name=type(details)=="table" and type(details.name)=="string" and details.name:match("^%s*(.-)%s*$") or ""
  if name~="" and not deictic(requestText(chat)) then
    name=name:sub(1,128)
    local place,reason
    if type(recallLocation)=="function" then place,reason=recallLocation(name,chat.actor or "",(chat.recipient or "")~="") end
    if type(place)=="table" then return {x=place.x,y=place.y,z=place.z},"remembered place "..tostring(place.key) end
    return nil,nil,reason=="ambiguous" and ("I know more than one place matching "..name..". Which one should I use, or what are its coordinates?") or
      (reason=="pending" or reason=="unavailable") and ("I can't read my remembered places right now, so I don't know where "..name..
        " is. Please stand there and say here, or give its coordinates.") or
      reason=="no coordinates" and ("I remember "..name.." but not its coordinates. Please stand there and say here, or give its coordinates.") or
      ("I don't have a remembered location for "..name..". Please stand there and say here, or give its coordinates.")
  end
  if chat.observed then return chat.observed,"captured speaker position" end
  return nil
end

local function memoryActionAllowed(chat,choice)
  if choice~="remember_fact" and choice~="forget_fact" and choice~="recall_memory" then return true end
  local text=(chat and chat.text or ""):lower()
  local words=choice=="forget_fact" and {"forget","delete","remove"} or
    choice=="recall_memory" and {"remember","recall","taught","saved","know"} or
    {"remember","save","note","correct","update","replace","instead","now"}
  for _,word in ipairs(words) do if text:match("%f[%a]"..word.."%f[%A]") then return true end end
  return false
end

local function movementActionAllowed(chat,choice)
  if choice~="come" and choice~="follow" and choice~="stay" then return true end
  local text=requestText(chat,choice):lower()
  -- Location words do not request an approach: stop/wait can also be "here".
  local movementWords={come={"come","join","meet","approach"},
    follow={"follow","with","after","accompany"},stay={"stay","wait","stop","hold","pause"}}
  for _,word in ipairs(movementWords[choice]) do if text:match("%f[%a]"..word.."%f[%A]") then return true end end
  for action,words in pairs(movementWords) do
    if action~=choice then for _,word in ipairs(words) do
      if text:match("%f[%a]"..word.."%f[%A]") then return false end
    end end
  end
  -- Movement takes no destination; stated coordinates without a movement
  -- word describe a place ("it's at 30 70 -12"), not the speaker.
  if chat.target or chat.targetError then return false end
  -- Reject clear contradictions without requiring every movement request to
  -- use a fixed phrase ("head this way", "walk to me", "take a break", ...).
  for _,word in ipairs({"craft","crafting","make","build","smelt","tend","harvest","plant","organize","remember"}) do
    if text:match("%f[%a]"..word.."%f[%A]") then return false end
  end
  return true
end

local function wantsCraftRoutine(chat,choice)
  local text=requestText(chat,choice):lower()
  for _,word in ipairs({"routine","routines","skill","skills","learn","learned","teach"}) do
    if text:match("%f[%a]"..word.."%f[%A]") then return true end
  end
  for _,skill in ipairs(crafting.visibleSkills(chat and chat.actor,chat and chat.recipient and chat.recipient~="")) do
    if text:find(skill.name:lower(),1,true) then return true end
  end
  return false
end

local function routineActionAllowed(chat,choice)
  if not wantsCraftRoutine(chat,choice) then return false end
  local text=requestText(chat,choice):lower()
  local function word(value) return text:match("%f[%a]"..value.."%f[%A]")~=nil end
  local learning=word("learn") or word("teach")
  local listing=word("list") or word("show") or word("what") or word("which") or word("know")
  if choice=="learn_craft_skill" then return learning end
  if choice=="list_craft_skills" then return listing and not learning end
  if choice=="run_craft_skill" then
    return not learning and not listing and #crafting.visibleSkills(chat and chat.actor,chat and chat.recipient and chat.recipient~="")>0
  end
  return true
end

local function plantingActionAllowed(chat)
  local text=requestText(chat,"plant_sugar_cane"):lower()
  if not text:find("cane",1,true) then return false end
  for _,verb in ipairs({"plant","planting","replant","replanting","sow","sowing","grow"}) do
    if text:match("%f[%a]"..verb.."%f[%A]") then return true end
  end
  return false
end

local function woodGatheringAllowed(chat)
  local text=requestText(chat,"gather_wood"):lower()
  for _,resource in ipairs({"wood","log","logs","tree","trees","timber","lumber"}) do
    if text:match("%f[%a]"..resource.."%f[%A]") then return true end
  end
  return false
end

local function constructionRequested(chat,choice)
  local text=requestText(chat,choice):lower()
  for _,verb in ipairs({"build","construct","erect","make","create","add"}) do
    local _,finish=text:find("%f[%a]"..verb.."%f[%A]")
    if finish then
      local object=text:sub(finish+1)
      -- Delivery destinations do not change an item request into construction.
      -- Keep arbitrary adjectives/recipients ('build me a cozy house') intact.
      for _,preposition in ipairs({"for","in","into","to"}) do
        object=object:gsub("%f[%a]"..preposition.."%f[%A].*$","")
      end
      for _,structure in ipairs({"building","house","home","shelter","cabin","cottage","hut","shed","warehouse","storeroom","farm","field","garden"}) do
        if object:match("%f[%a]"..structure.."%f[%A]") then return true end
      end
      if (verb=="build" or verb=="construct" or verb=="erect") and object:match("%f[%a]storage%f[%A]") and
          not object:match("%f[%a]chests?%f[%A]") then return true end
    end
  end
  return false
end

local function delegationActionAllowed(chat)
  if not botOwner() then return false end
  local text=(chat and chat.text or ""):lower()
  for _,word in ipairs({"allow","let","permit","permission","trust","revoke","obey","listen","authorize","authorise",
      "orders","commands","tasks","requests"}) do
    if text:match("%f[%a]"..word.."%f[%A]") then return true end
  end
  return false
end

-- A statement, not a question, telling the bot to allow or stop taking tasks
-- from someone. Only the permission actions are offered for it.
local function delegationRequested(chat)
  if not delegationActionAllowed(chat) then return false end
  local text=(chat and chat.text or ""):lower()
  if text:find("?",1,true) then return false end
  local noun=false
  for _,word in ipairs({"tasks?","orders?","commands?","requests?","instructions?","permission"}) do
    if text:match("%f[%a]"..word.."%f[%A]") then noun=true end
  end
  if not noun then return false end
  for _,pattern in ipairs({"%f[%a]let%f[%A].-%f[%a]give%f[%A]","%f[%a]allow%f[%A]","%f[%a]permit%f[%A]","%f[%a]authori[sz]e%f[%A]",
      "%f[%a]revoke%f[%A]","%f[%a]trust%f[%A]","%f[%a]listen%f[%A]","%f[%a]obey%f[%A]","%f[%a]stop%f[%A].-%f[%a]from%f[%A]"}) do
    if text:match(pattern) then return true end
  end
  return false
end

local function chestPlacementRequested(chat,choice)
  local text=requestText(chat,choice):lower()
  return (text:match("%f[%a]chests?%f[%A]")~=nil) and
    (text:match("%f[%a]place%f[%A]")~=nil or text:match("%f[%a]position%f[%A]")~=nil or text:match("%f[%a]install%f[%A]")~=nil or
      (text:match("%f[%a]put%f[%A]")~=nil and (text:match("%f[%a]here%f[%A]") or text:match("%f[%a]beside%f[%A]") or text:match("%f[%a]by%f[%A]") or text:match("%f[%a]side%f[%A]"))))
end

local function classifyChat(chat)
  local feedback=chat.validationError and ("\nPrevious answer rejected: "..chat.validationError..
    ". Answer the original request using only an offered action; preserve all requested outputs and quantities.") or ""
  local origin=chat.followUp
  local earlier=origin and ("\nOpen question: the bot asked "..chat.sender.." \""..origin.question..
    "\" about their earlier unfinished request: \""..origin.text.."\". A reply answering or correcting that question asks the bot to continue that task; "..
    "a separate question or remark does not.") or ""
  if chat.stage~="action" then
    return decide(chat.key:gsub("^intent:","chat_route:"),
      "Classify the human's message, not the bot's background work. Chat includes greetings, thanks, praise, capability discussions, jokes, discoveries and descriptions of the human's own activity. "..
      "Activity asks only what the bot is doing NOW, whether it is busy, or what work is currently queued. Status asks about completed work, delivery history, shared supplies, growing crops, locations, remembered facts or factual Minecraft knowledge such as recipes, ore levels or update history. Questions about capabilities are conversation, not a current-work question or a command to start that work. Task explicitly asks the bot to act, including remembering/correcting/forgetting a fact or learning, using or listing reusable crafting routines. "..
      "Polite questions asking you to come, meet the speaker, follow, stop, craft, build or harvest are task requests, not casual conversation. "..
      "Direct commands to work, move, wait or stop working are tasks even without 'please', 'you' or a question mark; the implied subject of a command is the bot. "..
      "A report of what the human is doing never asks the bot to do it. Classify an information question as status even when the player also describes what they plan to do. Task requires the BOT to perform the requested action, not merely a player wanting to act.",
      {chat="ordinary conversation, greetings, thanks, praise, capability discussions or reports of the human's activity",
        activity="a question specifically about what the bot is doing now or its currently queued work",
        status="a factual question about completed work/deliveries, supplies, crops, locations or Minecraft knowledge",
        task="a request or command for the bot to act, wait, stop working, change a memory, or learn/use/list reusable routines"},
      "The bot is "..(me.displayName or me.name)..earlier..feedback.."\n<"..chat.sender.."> "..chat.text)
  end
  local actions={}
  for key,value in pairs(INTENTS) do if key~="idle" and key~="activity" and key~="use_chest" and key~="craft_torches" and key~="craft_iron_pickaxe" then actions[key]=value end end
  if chestPlacementRequested(chat,"craft_items") then actions.craft_items=nil end
  if not plantingActionAllowed(chat) then actions.plant_sugar_cane=nil end
  if not woodGatheringAllowed(chat) then actions.gather_wood=nil end
  if miningRequested(chat,"smelt_iron") then actions.smelt_iron,actions.status=nil,nil end
  for _,build in ipairs({"build_house","build_storage","build_farm"}) do
    if not constructionRequested(chat,build) then actions[build]=nil end
  end
  local looked=chat.observed and chat.observed.look
  if not chat.category or not (looked and looked.block and looked.block:find("chest",1,true)) then actions.designate_storage=nil end
  for _,action in ipairs({"remember_fact","forget_fact","recall_memory"}) do
    if not memoryActionAllowed(chat,action) then actions[action]=nil end
  end
  for _,action in ipairs({"come","follow","stay"}) do
    if not movementActionAllowed(chat,action) then actions[action]=nil end
  end
  for _,action in ipairs({"learn_craft_skill","run_craft_skill","list_craft_skills"}) do
    if not routineActionAllowed(chat,action) then actions[action]=nil end
  end
  if not delegationActionAllowed(chat) then actions.grant_commands,actions.revoke_commands=nil,nil end
  if delegationRequested(chat) then
    for key in pairs(actions) do
      if key~="grant_commands" and key~="revoke_commands" and key~="unsupported_request" then actions[key]=nil end
    end
  end
  local routines={}
  for _,skill in ipairs(crafting.visibleSkills(chat.actor,chat.recipient and chat.recipient~="")) do routines[#routines+1]=skill.name end
  local routineInstructions=""
  if actions.learn_craft_skill or actions.run_craft_skill then
    routineInstructions="For learn_craft_skill and run_craft_skill, put the requested routine name in name. "..
      "For learn_craft_skill, always list every requested output and quantity in items; learning performs its first run. "..
      "Remembering a fact is not learning a crafting procedure. "
  end
  local destinations=settlement.summary()
  local canePatch=memory.get("sugar_cane_patch")
  local crops="Remembered farm plots: "..#farmPlots().."; remembered cane root locations: "..
    tostring(canePatch and canePatch.cells and #canePatch.cells or "unknown")..". Current plants and maturity require inspection."
  for _,request in ipairs(memory.get("requests") or {}) do
    if request.buildingId and request.status~="done" and (not request.recipient or request.recipient=="" or request.actor==chat.actor) then
      destinations=destinations.."; "..request.buildingId..": requested construction, "..request.status..", includes its road"
    end
  end
  return decide(chat.key, "Interpret the original human request for "..(me.displayName or me.name).." using one offered action and its arguments. "..
    "Greetings do not change an action request. unsupported_request means no offered action can do the requested task; never substitute a related chore. A question asking only for information uses status. "..
    "Movement: come approaches the speaker once; follow keeps accompanying them; stay pauses work, rests and remains in place. "..
    "maintain_base tends or harvests an existing farm; build_farm creates a new farm. Planting supplied cane cannot find wild cane. "..
    "For build_road, name is the destination ID from Known destinations; use Recent construction for references to the building just made. Leave name empty if ambiguous. "..
    "For set_name, name is explicitly assigned by the human. For choose_name, invent a DIFFERENT name from the current name '"..(me.displayName or me.name).."'. A leading address is not an assigned name. Personal names use 1-16 ASCII letters/digits/underscore. "..
    routineInstructions..
    "A request for quantities of obtainable items means supply those items through crafting and shared storage by default; it need not explicitly say craft. An item request does not request a storage designation or a new building. "..
    "Ordinary item production, including kits, uses craft_items; it requires no learned routine. For craft_items, items MUST contain every requested output as {item=exact Minecraft Java item ID,count=requested quantity}. "..
    "Physical chest placement uses place_chests, not crafting-only delivery. A double chest is two ordinary chest blocks joined side by side; double_chest is not a real inventory item. "..
    "Use 1 only when no quantity was given. Map nicknames to real IDs, such as watch to clock. Preserve all outputs in a multi-item request, including blocks, signs and tools. "..
    "Argument contract AFTER selecting the action: "..
    "craft_items: items contains all output IDs/counts. "..
    "place_chests: items MUST contain {item='chest',count=number of regular chest blocks to place}. For one double chest return items=[{item='chest',count=2}]. An empty items array is INVALID for place_chests. "..
    "build_house/build_storage: items contains the explicitly requested structural block ID,count=1, or [] when material was unspecified. This is a shell material, not loose delivered items. "..
    "Other actions: items=[]. Never put quantities in name; name carries only the selected action's named argument, such as the other player's name for grant_commands/revoke_commands. "..
    "For place_chests, build_house, build_storage and build_farm, put a remembered named place the human refers to, such as the mine entrance, in name; leave name empty for here, this spot or coordinates. "..
    "Mining, digging or gathering ore gathers it from the world; smelting only processes raw iron already supplied, so smelt_iron or crafting never fulfills a mining request. ",
    actions, "Learned routines available to this speaker: "..table.concat(routines,", ")..
      "\n"..crops.."\nKnown destinations: "..destinations.."\nRecent construction: "..
      tostring((memory.get("recent_construction") or {})[chat.actor or chat.sender] or memory.get("last_public_construction"))..feedback..
      (origin and ("\nEarlier unfinished request from <"..chat.sender..">: "..origin.text.."\nYou asked: "..origin.question..
        "\nLatest reply: <"..chat.sender.."> "..chat.text.."\nInterpret the earlier request as completed or corrected by the latest reply. "..
        "If the latest reply instead asks for a different task, interpret that task.") or ("\nChat: <" .. chat.sender .. "> " .. chat.text)),
    {items=crafting.maxOutputs,name=true})
end

local function explicitBuildTarget(text)
  local number="([+%-]?%d+%.?%d*)"
  local normalized=text:lower():gsub("coordinates?%s*:?%s*","")
  local function axis(name) return normalized:match("%f[%a]"..name.."%f[%A]%s*[:=]?%s*"..number) end
  local x,y,z=axis("x"),axis("y"),axis("z")
  local a,b
  if x or y or z then
    if not x or not y or not z then return nil,"I need all three labeled coordinates: X Y Z." end
    a,b=1,#normalized
  else a,b,x,y,z=normalized:find(number.."[%s,]+"..number.."[%s,]+"..number) end
  if not a then
    for _,preposition in ipairs({"at","near","on"}) do
      if normalized:match("%f[%a]"..preposition.."%s+%(?%s*[+%-]?%d") then return nil,"I need three coordinates: X Y Z." end
    end
    return nil
  end
  if normalized:sub(b+1,b+1):match("[%w_%.]") then return nil,"I couldn't read those three coordinates." end
  x,y,z=tonumber(x),tonumber(y),tonumber(z)
  if math.abs(x)>30000000 or math.abs(z)>30000000 or y< -63 or y>319 then
    return nil,"Those coordinates are outside the buildable world bounds."
  end
  return {x=x,y=y,z=z}
end

function on_chat(senderId, senderName, text, messageKey, recipient, actor)
  speaker = senderId
  spokeAt = tick
  memory.set("speaker", speaker)
  memory.set("spoke_at", spokeAt)
  memory.set("storage_designation", storage.categoryFromText(text))
  local chats = memory.get("pending_chats") or {}
  if messageKey and messageKey ~= "" then
    for _, chat in ipairs(chats) do
      if chat.messageKey == messageKey then if not chat.suspended then classifyChat(chat) end; return end
    end
  end
  local active=0
  for _,chat in ipairs(chats) do if not chat.suspended then active=active+1 end end
  if active >= 8 then say("I'm still catching up on requests; please give me a moment."); return end
  -- Failed, unaccepted messages remain available for recovery without blocking
  -- new conversation. Bound that history separately from the eight active slots.
  if #chats>=16 then
    for i,chat in ipairs(chats) do if chat.suspended then
      local at=chat.observed
      log("retired unaccepted interpretation "..chat.key.." sender="..chat.sender..
        " actor="..tostring(chat.actor).." recipient="..tostring(chat.recipient)..
        " observed="..(at and (at.x..","..at.y..","..at.z) or "unavailable").." text="..string.format("%q",chat.text))
      table.remove(chats,i)
      break
    end end
  end
  local sequence = (memory.get("chat_sequence") or 0) + 1
  memory.set("chat_sequence", sequence)
  local key = "intent:" .. sequence
  local target,targetError=explicitBuildTarget(text)
  local observed
  for _,player in ipairs(players) do
    if player.id==senderId then
      observed={x=player.x,y=player.y,z=player.z,look=player.look,at=tick}
      break
    end
  end
  local insertAt=#chats+1
  for i,chat in ipairs(chats) do if chat.suspended then insertAt=i; break end end
  local record={key = key, senderId = senderId, sender = senderName, text = text, at = tick,receivedAt=tick,
    category = storage.categoryFromText(text), messageKey = messageKey,recipient=recipient,actor=actor,observed=observed,target=target,targetError=targetError}
  local open=openClarification(record)
  if open then
    record.followUp={key=open.key,messageKey=open.messageKey,messageKeys=open.messageKeys,text=open.text,question=open.question,
      observed=open.observed,target=open.target,targetError=open.targetError,category=open.category,at=open.at,
      choice=open.choice,reinterpret=open.reinterpret}
  end
  table.insert(chats,insertAt,record)
  memory.set("pending_chats", chats)
  if classifyChat(chats[insertAt]) then
    memory.set("decision_speaker", speaker)
  end
end

-- Queues a human request and links any remembered capability gap for the
-- same message. False when the queue is full.
local function enqueueRequest(chat,request)
  local requests = memory.get("requests") or {}
  -- Only active work occupies the queue. Stopped work with progress stays
  -- recorded with its receipts; finished and never-started parked records
  -- share the remaining room and leave first when it is needed.
  local active,history=0,0
  for _,request in ipairs(requests) do
    if requestActive(request) then active=active+1 elseif stoppedWithProgress(request) then history=history+1 end
  end
  if active >= MAX_ACTIVE_REQUESTS then say("My request queue is full; please give me a moment."); return false end
  local held=referencedRequests()
  local function evict(match)
    local i=1
    while #requests-history>=MAX_ACTIVE_REQUESTS and i<=#requests do
      if match(requests[i]) and not held[requests[i].id] then table.remove(requests, i) else i=i+1 end
    end
  end
  -- Keep recent completion receipts for factual follow-ups; old ones go first.
  evict(function(request)
    local state=request.status
    return state=="done" or state=="unsupported" or state=="rejected" or state=="cancelled"
  end)
  evict(function(request) return request.status=="parked" and not stoppedWithProgress(request) end)
  local sequence = (memory.get("request_sequence") or 0) + 1
  memory.set("request_sequence", sequence)
  request.id,request.status,request.sender,request.delivered=sequence,"queued",chat and chat.sender or "monofuel",0
  request.recipient=chat and chat.recipient or nil
  request.actor=chat and chat.actor or nil
  requests[#requests + 1] = request
  memory.set("requests", requests)
  if mode~="idle" and not ownerHoldsMovement() then tasks.cancel(); setMode("idle","preparing the newly requested work") end
  if chat then
    local gaps=memory.get("capability_requests") or {}
    local changed=false
    for _,gap in ipairs(gaps) do
      if gap.status=="missing" and gap.sender==chat.sender and gap.text:lower()==requestText(chat):lower() then
        gap.status,gap.requestId="queued",sequence
        changed=true
      end
    end
    if changed then memory.set("capability_requests",gaps) end
  end
  return true
end

local function rejectInterpretation(chat,reason,validation)
  chat.at=tick
  chat.validationError=validation and reason or nil
  local counter=validation and "invalidAnswers" or "providerFailures"
  chat[counter]=(chat[counter] or 0)+1
  chat.retryAt=tick+(validation and 20 or 600)
  if not validation and not chat.retryNotice then
    say(chat.sender..", I couldn't read that request just now. I'll try again shortly.",chat.key)
    chat.retryNotice=true
  end
  if chat[counter]>=3 then
    chat.suspended=true
    chat.retryAt=nil
    if not chat.failureNotice then
      local question=validation and chat.missingOutputs and (chat.sender..", I couldn't identify the crafting outputs. Which items and quantities should I use?")
      if question then askClarification(chat,question,true,true) end
      say(not validation and (chat.sender..", I couldn't get an answer for that request. I haven't started it.") or
        question or "I couldn't turn that request into a valid task. I haven't started it.",chat.key)
      chat.failureNotice=true
    end
  end
  local chats=memory.get("pending_chats") or {}
  for i,value in ipairs(chats) do if value.key==chat.key then chats[i]=chat; break end end
  memory.set("pending_chats",chats)
  if chat[counter]==1 or chat[counter]==3 then
    log("request interpretation rejected: "..reason..(chat.suspended and "; retained without further automatic retries" or "; retry scheduled"))
  end
end

local function activityReply(chat)
  local function visible(record)
    return not record.recipient or record.recipient=="" or record.recipient==chat.recipient
  end
  local job=memory.get("__job")
  local currentId=job and job.kind=="request" and job.payload and job.payload.id
  local current,blocked,queued=nil,nil,0
  for _,request in ipairs(memory.get("requests") or {}) do
    if visible(request) then
      if request.id==currentId and request.status=="done" then currentId=nil
      elseif request.id==currentId then current=request
      elseif request.status=="queued" or request.status=="working" then queued=queued+1 end
      if request.status=="blocked" then blocked=request end
    end
  end
  local pending=0
  for _,message in ipairs(memory.get("pending_chats") or {}) do
    if message.key~=chat.key and not message.suspended and visible(message) then pending=pending+1 end
  end
  local chores={farm="tending the wheat farm",harvest_cane="harvesting and storing mature sugar cane",plant_cane="planting sugar cane",
    expand_farm="expanding the wheat farm",wood="gathering wood and replanting trees",replant="replanting trees",
    tools="preparing fresh tools",planks="preparing shared planks",torches="preparing shared torches",fuel="making charcoal",
    finish_charcoal="finishing a charcoal batch",smelt_metals="smelting shared metals",sort_drop_off="sorting the drop-off chest",
    maintain_buildings="checking and repairing our buildings",storage_capacity="adding labeled storage capacity",
    labels="labeling our storage",bulk_store="building the bulk materials store",workshop="working on the workshop",
    storage_shed="working on the storage shed",drop_off="preparing the drop-off chest",stone="gathering stone",
    roads="working on our roads",road_lights="lighting our roads"}
  local parts={}
  if mode=="stay" then parts[1]="I'm waiting here."
  elseif mode=="come" or mode=="follow" then parts[1]=mode=="come" and "I'm meeting the player who asked me." or "I'm following the player who asked me."
  elseif current then parts[1]="I'm working on "..requestLabel(current).."."
  elseif currentId then parts[1]="I'm working on a private request."
  elseif job and job.kind=="homestead" then
    local chore=memory.get("active_chore")
    parts[1]=chore and chore~="wait" and ("I'm "..(chores[chore] or "tending the base")..".") or
      (job.phase=="resting" and "I'm waiting for the next useful base chore." or "I'm checking our base supplies.")
  elseif job then parts[1]="I'm "..(chores[job.kind] or "finishing the current work").."."
  else parts[1]=mode=="stay" and "I'm waiting here." or "I'm not working on anything right now." end
  if queued>0 then parts[#parts+1]="I have "..queued..(queued==1 and " request queued." or " requests queued.") end
  if pending>0 then parts[#parts+1]="I'm still interpreting "..pending..(pending==1 and " message; it isn't accepted yet." or " messages; they aren't accepted yet.") end
  if blocked and blocked~=current then parts[#parts+1]="I haven't finished "..requestLabel(blocked).." yet." end
  for _,entry in ipairs(memory.get("clarifications") or {}) do
    if sameScope(entry,chat) and clarificationOpen(entry) then parts[#parts+1]="I'm waiting for your answer before starting your earlier request."; break end
  end
  -- Completion is announced by the request job once. History questions use
  -- the existing factual read path instead of being appended to routine status.
  say(table.concat(parts," "),chat.key)
end

function on_decision(key, choice, details)
  if choice=="designate_storage" then choice="use_chest" end
  local rejected=type(details)=="table" and details.validation_error or nil
  local providerError=type(details)=="table" and details.provider_error or nil
  if settlement.roadDecision(key, choice) then return end
  if key:match("^chat_route:") then
    local chats=memory.get("pending_chats") or {}
    for _,chat in ipairs(chats) do
      if chat.key==key:gsub("^chat_route:","intent:") then
        if chat.stage=="action" then return end
        if choice=="task" then
          chat.stage,chat.at="action",tick
          chat.validationError,chat.retryAt=nil,nil
          chat.invalidAnswers,chat.providerFailures,chat.retryNotice,chat.missingOutputs=nil,nil,nil,nil
          memory.set("pending_chats",chats)
          classifyChat(chat)
        else
          on_decision(chat.key,choice=="chat" and "idle" or choice=="status" and "status" or choice=="activity" and "activity" or "",details)
        end
        return
      end
    end
    return
  end
  if (key:match("^intent:") or key=="intent") and choice~="" and not INTENTS[choice] then
    log("unsupported intent result; retaining message for retry")
    rejected="the selected action is not offered: "..choice
    choice=""
  end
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
        chat.missingOutputs=nil
        local text=(chat.text or ""):lower()
        local looked=chat.observed and chat.observed.look
        if choice=="use_chest" and (not chat.category or not (looked and looked.block and looked.block:find("chest",1,true)) or
            (type(details)=="table" and type(details.items)=="table" and #details.items>0)) then
          rejected="storage designation needs a captured existing chest AND an explicit category, without crafting outputs; supplying items uses craft_items"
          choice=""
        end
        if choice=="craft_items" and chestPlacementRequested(chat,choice) then
          rejected="the player requested physical chest placement, not crafting-only delivery; use place_chests"
          choice=""
        end
        if (choice=="build_house" or choice=="build_storage" or choice=="build_farm") and not constructionRequested(chat,choice) then
          rejected="building actions add a physical structure; no structure was requested, so return the actual requested operation and arguments"
          choice=""
        end
        if choice=="build_house" and not text:match("%f[%a]house%f[%A]") and not text:match("%f[%a]home%f[%A]") and
            (text:match("%f[%a]storage%f[%A]") or text:match("%f[%a]warehouse%f[%A]") or text:match("%f[%a]storeroom%f[%A]")) then
          log("building type correction: requested storage uses the storage builder, not the original house")
          choice="build_storage"
        end
        if not movementActionAllowed(chat,choice) then
          log("movement action does not match the human request; retaining it for reclassification")
          rejected="the movement action contradicts the original request"
          choice=""
        end
        if not memoryActionAllowed(chat,choice) then
          log("memory action does not match the human request; retaining it for reclassification")
          rejected="the requested task is not a factual memory change"
          choice=""
        end
        if choice=="plant_sugar_cane" and not plantingActionAllowed(chat) then
          rejected="the request did not ask to plant cane; harvesting or tending the existing farm uses maintain_base"
          choice=""
        end
        if miningSubstituted(chat,choice,details) then
          rejected="the human asked to mine or dig resources from the world; smelt_iron only processes raw iron already supplied and crafting does not mine ore. If no offered action mines it, use unsupported_request"
          choice=""
        end
        -- An answer to an open question continues that request; only an
        -- actual question can be read instead while the request waits.
        if choice=="status" and chat.stage=="action" and chat.followUp and not (chat.text or ""):find("?",1,true) then
          rejected="the latest reply is not a question; it answers the open question about the earlier request, so continue that request with its own action"
          choice=""
        end
        if choice=="gather_wood" and not woodGatheringAllowed(chat) then
          rejected="gather_wood collects only shared logs from trees; it cannot gather another requested resource"
          choice=""
        end
        if (choice=="learn_craft_skill" or choice=="run_craft_skill" or choice=="list_craft_skills") and not routineActionAllowed(chat,choice) then
          log("routine action does not match the human request; retaining it for reclassification")
          rejected="no named routine was requested; ordinary item production uses craft_items"
          choice=""
        end
        if (choice=="craft_items" or choice=="learn_craft_skill" or choice=="place_chests") and type(details)=="table" and
            ((details.malformed or 0)>0 or type(details.items)~="table" or #details.items==0) then
          chat.missingOutputs=true
          chat.choice=choice
          rejected="requested outputs must be item/count entries in items, not text in name"
          choice=""
        end
        -- Keyed speech resolves its original public/private recipient from this
        -- pending record, so deliver before retiring the accepted interpretation.
        if choice=="activity" then activityReply(chat) end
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
    if chat then rejectInterpretation(chat,rejected or providerError or "the decision request did not return an interpretation",rejected~=nil) end
    return
  end
  if not READ_ONLY_CHOICES[choice] then
    local level=authority()
    if level=="none" or (level=="delegate" and OWNER_ONLY_CHOICES[choice]) then
      local owner=botOwner()
      log("declined "..choice.." from "..(chat and chat.sender or "unknown")..": "..level.." authority")
      if OWNER_ONLY_CHOICES[choice] then
        say("Only "..(owner or "my owner").." can change that.")
      else
        say((chat and chat.sender..", " or "").."I take tasks from "..(owner or "my owner")..
          " and the players they allow. I'm happy to chat or answer questions.")
      end
      return
    end
  end
  if choice=="grant_commands" or choice=="revoke_commands" then
    local name=type(details)=="table" and type(details.name)=="string" and details.name or ""
    if not ownership or name=="" then say("Which player do you mean?"); return end
    local ok,message,target,pending=ownership.change(choice=="grant_commands" and "grant" or "revoke",name)
    local route=memory.get("movement_request")
    if ok and choice=="revoke_commands" and target~="" and route and route.actor==target and mode~="idle" then
      tasks.cancel()
      setMode("idle","resuming work after a removed player's movement request")
    end
    -- A pending change is answered by native code once it is durably saved.
    if not pending then say(message) end
    return
  end
  if chat then chat.choice=choice end
  continueClarification(chat,choice)
  if choice == "idle" then
    -- Only dispatcher-accepted, unfinished requests from this speaker and
    -- channel may be mentioned as planned work.
    local accepted={}
    for _,request in ipairs(memory.get("requests") or {}) do
      if chat and request.status~="done" and sameScope(request,chat) and #accepted<4 then
        accepted[#accepted+1]="\""..tostring(request.source and request.source.text or request.kind):gsub("%s+"," "):sub(-160).."\" ("..tostring(request.status)..")"
      end
    end
    reply("Respond naturally to this conversation. If it is a joke or playful chant, join the fun. " ..
      "Do not give a task update, make a new plan, or invent work you are doing. This message started or changed no work. "..
      (#accepted>0 and ("Accepted unfinished requests from this player: "..table.concat(accepted,"; ")..". Mention no other work as planned.") or
        "This player has no accepted unfinished requests; promise no work."),chat and chat.text,false)
    return
  end
  if choice=="activity" then return end
  if choice=="place_chests" then
    crafting.correctQuantities(details,requestText(chat))
    local outputs,unknown,excessive=crafting.requested(details)
    if #outputs~=1 or outputs[1].item~="chest" or #unknown>0 or #excessive>0 then
      askClarification(chat,"Which quantity of ordinary chests should I place? One double chest uses two.",false,true)
      return
    end
    local target,locationSource,placeQuestion=requestedPlace(chat,details)
    if placeQuestion then askClarification(chat,placeQuestion); return end
    if not target then askClarification(chat,"I couldn't capture that chest location; please give its coordinates."); return end
    for _,existing in ipairs(memory.get("requests") or {}) do
      if existing.kind=="place_chests" and existing.actor==chat.actor and existing.recipient==chat.recipient and
          existing.status~="done" and existing.target and (existing.target.x-target.x)^2+(existing.target.z-target.z)^2<4 then
        say("I'm continuing the existing chest placement request.")
        return
      end
    end
    local text=requestText(chat):lower()
    local order={kind="place_chests",count=outputs[1].count,target={x=target.x,y=target.y,z=target.z},
      nearTable=text:find("crafting table",1,true)~=nil,locationSource=locationSource,
      source=requestSource(chat,{observed=chat.observed})}
    if enqueueRequest(chat,order) then say("I'll use our existing chests and place "..(order.count==2 and "a double chest" or crafting.quantity("chest",order.count)).." in the requested spot.") end
    return
  end
  if choice=="status" then
    reply("Answer using focused read tools: inspect_storage for stored supplies, inspect_farm for growing crops, "..
      "and inspect_self for current work and completed request/delivery history. Keep stored wheat separate from mature plants. "..
      "Use recall_memory for facts players explicitly taught you; a named place is known only from a recalled location, otherwise say you don't know it, never substituting a nearby building. Use lookup_recipe for crafting or smelting recipes and lookup_minecraft_fact for other version-specific Minecraft knowledge. "..
      "Do not turn the question into a new job or repeat technical diagnostics.",chat and chat.text,false,true)
    return
  end
  if choice=="remember_fact" or choice=="forget_fact" or choice=="recall_memory" then
    local access=choice=="remember_fact" and "remember" or choice=="forget_fact" and "forget" or ""
    local location=" The speaker is offline or outside the current player snapshot; their position and looked-at block are unavailable. Ask for coordinates if needed."
    local observed=chat and chat.observed
    if observed then
      location=" Observed speaker position when this message arrived: "..observed.x..", "..observed.y..", "..observed.z.."."
      if observed.look then
        location=location.." Their looked-at block: "..observed.look.block.." at "..observed.look.x..", "..observed.look.y..", "..observed.look.z.."."
      else location=location.." No looked-at block was observed." end
    end
    local operation=access=="remember" and "Save or correct the requested fact using remember_fact. Corrections update the existing key in place; never delete first. " or
      access=="forget" and "Delete only the explicitly requested fact using forget_fact; do not delete a fact being corrected or replaced. " or
      "Only recall facts; this message grants no memory changes. "
    reply(operation.."Use recall_memory to find an existing key before correcting or forgetting. "..
      "Only confirm what the tool actually persisted. For 'this location/chest', use the speaker observation below. "..
      "When the fact names where the speaker is (here, this place, this is our X), set here=true; the server attaches the captured speaker position. "..
      "inspect_self observes your own position, never the speaker's. Do not invent missing coordinates. "..
      "Do not create a physical job or change storage designations."..location,chat and chat.text,false,true,access,observed)
    return
  end
  if choice=="unsupported_request" then
    if not chat then log("unsupported request has no remembered message"); return end
    local gaps=memory.get("capability_requests") or {}
    local duplicate=false
    local text=requestText(chat)
    local mining=miningRequested(chat)
    for _,gap in ipairs(gaps) do
      if gap.sender==chat.sender and gap.text:lower()==text:lower() and gap.status=="missing" then duplicate=true end
    end
    if not duplicate then
      if #gaps>=16 then table.remove(gaps,1) end
      gaps[#gaps+1]={id=chat.key,sender=chat.sender,text=text,status="missing",tick=tick,actor=chat.actor,recipient=chat.recipient,
        capability=mining and "mining" or nil,continues=chat.continues}
      memory.set("capability_requests",gaps)
      log("capability gap requested by "..chat.sender..": "..text)
    end
    say(mining and (chat.sender..", I can't mine ore underground yet; I can only quarry exposed surface stone. "..
      "I've noted the mining request. If raw iron is put in our shared storage, I can smelt it.") or
      (chat.sender..", I don't know how to do that yet."))
    return
  end
  if choice=="build_road" then
    local registry=settlement.get()
    local destination=type(details)=="table" and details.name
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.buildingId==destination and request.status~="done" then
        say("That building job already includes its road. I'm continuing it."); return
      end
    end
    if not destination or not settlement.endpoints()[destination] then askClarification(chat,"Which remembered building or farm should the road reach?"); return end
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.kind=="road" and request.destination==destination and request.status~="done" then
        say("I'm already working on that road; I'll continue the same connection."); return
      end
    end
    if not enqueueRequest(chat,{kind="road",destination=destination,source=requestSource(chat)}) then return end
    say("I'll connect "..(registry.buildings[destination] and registry.buildings[destination].purpose or "the requested farm").." to the existing road network.")
    return
  end
  if choice=="build_storage" or choice=="build_house" or choice=="build_farm" then
    local kind=choice=="build_house" and "house" or choice=="build_farm" and "farm" or "storage"
    local requestKind=kind=="storage" and "storage_building" or kind.."_building"
    local spec,materialError={strict=true},nil
    if kind~="farm" then spec,materialError=settlement.buildSpec({text=requestText(chat),target=chat and chat.target},details) end
    if materialError then askClarification(chat,materialError); return end
    if chat and chat.targetError then askClarification(chat,chat.targetError); return end
    local target,locationSource,placeQuestion=requestedPlace(chat,details)
    if placeQuestion then askClarification(chat,placeQuestion); return end
    if not target then
      askClarification(chat,"I need the location for the "..kind.."; I couldn't observe where you were when you asked.")
      return
    end
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.kind==requestKind and request.sender==chat.sender and request.status~="done" and request.target and
          (request.target.x-target.x)^2+(request.target.z-target.z)^2<=16 then
        if request.status=="blocked" then request.retryAt=tick; saveRequest(request) end
        say("I'm already working on that "..kind.." and its road; I'll continue the same job.")
        return
      end
    end
    local order={kind=requestKind,target={x=target.x,y=target.y,z=target.z},material=spec.material,siteStrict=spec.strict,locationSource=locationSource,
        source=requestSource(chat,{recoveredFrom=chat.recoveredFrom})}
    if not enqueueRequest(chat,order) then return end
    order.buildingId="requested_"..(kind=="storage" and "store" or kind).."_"..order.id
    saveRequest(order)
    local recent=memory.get("recent_construction") or {}
    recent[chat.actor or chat.sender]=order.buildingId
    memory.set("recent_construction",recent)
    if not chat.recipient or chat.recipient=="" then memory.set("last_public_construction",order.buildingId) end
    say("I'll build the "..kind..(chat.target and (" at "..target.x..", "..target.y..", "..target.z) or " here").." and connect it to our paths.")
    return
  end
  local typed=type(details)=="table" and type(details.items)=="table" and details.items or {}
  local specialized=choice=="craft_torches" and "torch" or choice=="craft_iron_pickaxe" and "iron_pickaxe" or nil
  local torchCount
  for _,entry in ipairs(specialized and typed or {}) do
    if type(entry)~="table" or entry.item~=specialized then
      log("typed items disagree with "..choice.."; treating the request as craft_items")
      choice=specialized and "craft_items" or choice
      break
    end
    torchCount=math.tointeger(entry.count)
  end
  if choice=="choose_name" or choice=="set_name" then
    local name=type(details)=="table" and details.name
    if type(name)~="string" or #name<1 or #name>16 or not name:match("^[A-Za-z0-9_]+$") then
      say("Names need 1-16 letters, numbers or underscores.")
      return
    end
    if not enqueueRequest(chat,{kind="name",name=name}) then return end
    return
  end
  if choice=="list_craft_skills" then
    local names={}
    for _,skill in ipairs(crafting.visibleSkills(chat and chat.actor,chat and chat.recipient and chat.recipient~="")) do names[#names+1]=skill.name end
    say(#names>0 and "I've learned these crafting routines: "..crafting.join(names).."." or "I haven't learned a named crafting routine yet.")
    return
  end
  local selectedSkill,learning
  if choice=="run_craft_skill" then
    local reason
    selectedSkill,reason=crafting.findSkill(details and details.name,chat and chat.actor,chat and chat.recipient and chat.recipient~="")
    if not selectedSkill then say(reason.."."); return end
    details={items=selectedSkill.outputs}
    choice="craft_items"
  elseif choice=="learn_craft_skill" then learning=true end
  if choice=="craft_items" or learning then
    crafting.correctQuantities(details,requestText(chat))
    if type(details)=="table" and details.quantityRefusals and #details.quantityRefusals>0 then
      askClarification(chat,"I can take at most 64 of each item in one request. How many "..crafting.join(details.quantityRefusals).." should I make?")
      return
    end
    local outputs,unknown,excessive=crafting.requested(details)
    if #excessive>0 then
      askClarification(chat,(chat and chat.sender or "monofuel")..", I can take at most 64 of each item in one request; how many "..
        crafting.join(excessive).." should I make?")
      return
    end
    if #unknown>0 or #outputs==0 then
      log("craft request needs clarification: "..requestText(chat)..
        (#unknown>0 and " (unrecognized: "..table.concat(unknown,", ")..")" or ""))
      local sender=chat and chat.sender or "monofuel"
      if #unknown>0 then
        askClarification(chat,sender..", I couldn't match "..crafting.join(unknown).." to a Minecraft item. Which item should I craft?",false,true)
      else
        askClarification(chat,sender..", which item should I craft?",false,true)
      end
      return
    end
    if learning then
      local reason
      selectedSkill,reason=crafting.newSkill(details.name,outputs,chat and chat.actor,chat and chat.sender,
        chat and chat.recipient and chat.recipient~="")
      if not selectedSkill then say(reason.."."); return end
    end
    local names,places,seen={},{},{}
    for _,output in ipairs(outputs) do
      names[#names+1]=crafting.quantity(output.item,output.count)
      local place=storage.labels[storage.category(output.item) or "inbox"]
      if not seen[place] then seen[place]=true; places[#places+1]="the "..place.." chest" end
    end
    if not enqueueRequest(chat,{kind="craft",outputs=outputs,skill=selectedSkill,learnSkill=learning,source=requestSource(chat)}) then return end
    say("I'll craft "..crafting.join(names).." from our shared supplies and put "..
      (#outputs==1 and outputs[1].count==1 and "it" or "them").." in "..crafting.join(places)..".")
    return
  end
  if choice == "craft_torches" or choice=="smelt_iron" or choice=="craft_iron_pickaxe" or choice=="plant_sugar_cane" then
    local kind=choice=="smelt_iron" and "smelt_iron" or choice=="craft_iron_pickaxe" and "iron_pickaxe" or choice=="plant_sugar_cane" and "sugar_cane" or "torches"
    if not enqueueRequest(chat,{kind = kind,source=requestSource(chat),
        count = kind=="iron_pickaxe" and 1 or kind=="torches" and math.max(1, math.min(64, torchCount or tonumber(chat and chat.text:match("(%d+)") or "16") or 16)) or nil}) then
      return
    end
    if choice=="smelt_iron" then
      say("I'll smelt the supplied iron and put the ingots in the Metals & Fuel chest.")
    elseif choice=="craft_iron_pickaxe" then
      say("I'll make you an iron pickaxe and put it in the Tools chest.")
    elseif choice=="plant_sugar_cane" then
      say("I'll plant a small sugar-cane patch beside the water.")
    else
      say("I'll make more torches and put them in the Stone & Building chest.")
    end
    return
  end
  log("intent: " .. choice)
  if ownerHoldsMovement() and (choice=="maintain_base" or choice=="build_house" or choice=="build_farm" or
      choice=="gather_wood" or choice=="follow" or choice=="come" or choice=="stay") then
    say("I'm keeping to "..(botOwner() or "my owner").."'s instruction for now.")
    return
  end
  local requestedBy = memory.get("decision_speaker") or speaker
  local p = requestedBy and findPlayer(requestedBy)
  speaker = requestedBy
  memory.set("speaker", speaker)
  if choice == "use_chest" then
    local c=chat and chat.observed and chat.observed.look
    if not c or not chat.category then say("Point at the chest and tell me its storage category."); return end
    storage.register(chat.category,c)
    if chat.category=="wood" then memory.set("chest",{x=c.x,y=c.y,z=c.z}) end
    say("I'll use that chest for "..storage.labels[chat.category]..".")
  elseif choice == "maintain_base" then
    memory.set("job", "homestead")
    setMode("idle", "maintaining shared storage and supplies")
    jobs.start("homestead")
    say("I'll tend the existing farms and keep our shared base supplied.")
  elseif choice == "build_house" then
    memory.set("job", "house")
    memory.set("house_tries", nil)
    jobs.start("house")
    say("I'll work on the house and report any actual material or site problem.")
  elseif choice == "build_farm" then
    memory.set("job", "farm")
    jobs.start("farm")
    say("I'll prepare and plant the farm beside the house.")
  elseif choice == "gather_wood" then
    memory.set("job", "wood")
    jobs.start("wood", p)
    say("I'll gather wood, replant the trees and store the logs.")
  else
    tasks.cancel()
    memory.set("job", nil)
    memory.set("background_job", nil)
    memory.set("active_chore",nil)
    memory.set("movement_blocker",nil)
    memory.set("movement_attempts",nil)
    memory.set("movement_retry",nil)
    memory.set("movement_speaker",speaker)
    memory.set("movement_request",{recipient=chat and chat.recipient,actor=chat and chat.actor,sender=chat and chat.sender})
    local who = p and p.name or "them"
    if choice == "follow" then
      setMode("follow", "following " .. who)
      say("I'll follow " .. who .. ".")
    elseif choice == "come" then
      setMode("come", "walking over to " .. who)
      say("I'm finding a path over to " .. who .. ".")
    elseif choice == "stay" then
      setMode("stay", "waiting where I am")
      say("I'll wait right here.")
    end
  end
end

function on_task_done(name, ok)
  if name == "approach_player" then
    if ok then
      memory.set("movement_blocker",nil)
      memory.set("movement_attempts",nil)
      memory.set("movement_retry",nil)
      if mode=="come" then setMode("stay","waiting beside the requested player") end
    else
      local attempts=(memory.get("movement_attempts") or 0)+1
      memory.set("movement_attempts",attempts)
      memory.set("movement_retry",tick+100)
      if attempts>=3 then
        setMode("stay",memory.get("movement_blocker") or "no supported path to the requested player")
        say("I couldn't find a supported walking path to you. I've stopped trying; please meet me somewhere reachable.")
      end
      status(memory.get("movement_blocker") or "could not reach the requested player")
    end
    return
  end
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
      if request.status=="done" then request.error,request.notice,request.retryAt,request.blockedAt=nil,nil,nil,nil end
      if request.kind=="smelt_iron" then request.count=nil end
      if request.status == "blocked" and (request.blockedAt or 0) > tick then request.retryAt, request.blockedAt = tick + 600, tick end
    end
    if #requests > 0 then memory.set("requests", requests) end
    local receipt=memory.get("__transfer")
    if receipt and receipt.retryAt and receipt.retryAt>tick then
      receipt.retryAt=nil
      memory.set("__transfer",receipt)
    end
  end
  local chats = memory.get("pending_chats") or {}
  local changed = false
  for _, chat in ipairs(chats) do
    local received=chat.receivedAt or chat.at
    if received>tick then received=tick; chat.receivedAt=tick; changed=true end
    -- Only a message already routed as a task is a request. An unrouted one
    -- may be a question, whose answer arrives through the factual reply path.
    if not chat.suspended and not chat.waitingNotice and chat.stage=="action" and tick-received>=200 then
      say(chat.sender..", I'm still working out your request; I haven't started it yet.",chat.key)
      chat.waitingNotice=true
      changed=true
    end
    if not chat.suspended and ((chat.retryAt and chat.retryAt<=tick) or (not chat.retryAt and (chat.at>tick or tick-chat.at>=600))) then
      classifyChat(chat)
      chat.at, changed = tick, true
      chat.retryAt=nil
    end
  end
  if changed then memory.set("pending_chats", chats) end
  local transfer=memory.get("__transfer")
  local canWork=not transfer or not transfer.retryAt or transfer.retryAt<=tick
  parkUnauthorizedRequests()
  if canWork and tasks.interrupted() then
    jobs.suspend()
    local request = readyRequest()
    if request then memory.set("active_chore",nil); jobs.start("request", {id = request.id}) end
  elseif canWork and not tasks.current() and mode == "idle" and readyRequest() then
    local background = memory.get("__job")
    if background and (background.kind=="homestead" or background.kind=="wood" or background.kind=="house" or background.kind=="farm") then memory.set("background_job", background) end
    memory.set("active_chore",nil)
    jobs.start("request", {id = readyRequest().id})
  end
  if canWork and not tasks.current() then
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
  local targetSpeaker=(mode=="come" or mode=="follow") and memory.get("movement_speaker") or speaker
  local p = targetSpeaker and findPlayer(targetSpeaker)
  if (mode == "follow" or mode == "come") and p then
    local near=distanceTo(p.x,p.z)<=3 and math.abs(me.y-p.y)<=1.2
    if not near and tick >= (memory.get("movement_retry") or 0) then
      local route=memory.get("movement_request") or {}
      jobs.start("approach_player",{id=p.id,recipient=route.recipient,actor=route.actor,sender=route.sender})
    elseif near then
      if mode=="come" then setMode("stay","waiting beside "..p.name) end
      faceTowards(p)
    end
  elseif mode == "stay" then
    if p then faceTowards(p) end
  elseif p and tick - spokeAt < 20 * 60 then
    faceTowards(p)
  else
    lookAround()
  end
end
