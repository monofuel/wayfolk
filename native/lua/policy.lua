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
  build_structure = "build the requested small geometric pyramid, platform or wall from its exact material and dimensions; preserve that structure goal rather than substituting a house, loose blocks or a different chore",
  build_storage = "build a NEW storage shed with labeled chests and lighting at the speaker's captured location and connect its road; this constructs a storage building rather than rebuilding the old house",
  build_road = "build, finish, widen or repair the road/path connecting the shared base to a named existing building or farm, including a connection already recorded complete; inspect its actual surface and verify the walking lanes as part of that requested road work, not another building or farm chore",
  build_farm = "build and plant a NEW small wheat farm at the speaker's requested location and connect its road",
  build_portal = "build and light a NEW shared Nether portal from real ordinary obsidian and ignition supplies at the requested safe site; this constructs a frame and verifies its safe approach, not travel through it",
  visit_nether = "explicitly visit the Nether and return to the departure; reuse a verified shared portal or prepare one, enter naturally, find supported exit ground and return through the arrival portal",
  build_pasture = "build a secure fenced communal pasture with a two-gate entrance, a feed chest and room for a modest group of cows, sheep and chickens; lead observed free-roaming animals through ordinary movement and food, preserving named, tethered and protected animals; completion needs all three species actually enclosed, not empty pens or breeding",
  maintain_base = "tend existing farms: harvest mature wheat and upper sugar-cane blocks, preserve cane roots and water, replant wheat and collect/store the yield; organize storage and keep the base supplied",
  prepare_survival = "retrieve and EQUIP existing shared iron armor, hold a healthy shared weapon and carry food for hostile-mob survival; this equips the bot rather than crafting or delivering a new set",
  craft_torches = "make, craft or supply more torches; only when the speaker asks for torches",
  smelt_iron = "smelt raw iron or iron ore ALREADY in shared supplies into iron ingots and store them in the Metals & Fuel chest; it processes existing inputs and never mines, digs or gathers ore",
  mine_ore = "mine the requested fresh ore drops with real tools and store them; preserve a stated mine, coordinates or HERE and its existing bounded site; without a stated place, discover safe resources through bounded observed passages/access from the bot's current area, without asking the human to find them; never choose destinations from buried ore, substitute smelting/crafting or change the requested resource/count",
  craft_iron_pickaxe = "craft one iron pickaxe for the speaker using existing shared iron ingots and sticks, then put it in Tools storage",
  craft_items = "supply requested quantities of items, tools or blocks by crafting their real recipes from shared materials and delivering to shared storage; the default way to fulfill requests for items",
  place_chests = "physically place existing plain chests at the captured requested location, joining adjacent pairs into double chests; use shared existing supplies, not a crafting-only delivery or a storage building",
  plant_sugar_cane = "plant supplied sugar cane beside existing nearby water on suitable dirt or sand; this only plants cane already in shared supplies, and cannot find or gather wild cane",
  use_chest = "the speaker is pointing out or naming a chest to use, " ..
    "like 'this chest is for wood' or 'put it in this chest'",
  designate_storage = "assign a named storage purpose to an EXISTING container identified by the speaker; this neither creates nor supplies items",
  status = "a question asking only for information, such as completed work, supplies, crops, locations, remembered facts or Minecraft knowledge like recipes; it is answered by reading and never starts a job. A polite request for the bot to find, gather, get, make or do something is an action, not status; requires a question, not a statement about the human's own activity",
  activity = "a question about current work, accepted queued requests or completed work",
  unsupported_request = "a physical game task none of the offered actions can fulfill, such as finding wild sugar cane or tunneling and exploring underground for ore; do not substitute a different chore or item",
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
local function woodJob(p,requested)
  local chest = memory.get("chest") or storage.chests("wood")[1]
  if not chest or #storage.chests("tools")==0 then
    storage.discoverLabels()
    chest=chest or storage.chests("wood")[1]
  end
  if not chest and p and not requested then
    local c = findChest(p)
    if c then
      chest = {x = c.x, y = c.y, z = c.z}
      memory.set("chest", chest)
    end
  end
  if not chest then
    if not requested then memory.set("job", nil) end
    return false,"I couldn't find usable shared Wood storage nearby"
  end
  memory.set("chest",chest)
  jobs.plan({chest = chest})
  local misses = 0
  while true do
    if not ensureAxe(chest) then return false,"I need a usable axe from shared supplies before felling trees" end
    local pass = beginWoodPass()
    forestry.finishCut()
    if not forestry.pendingCut() then forestry.prepare() end
    local found,supply = chopRound(countItem("_log$") + WOOD_PER_TRIP, pass, chest)
    local held=countItem("_log$")
    local stored=storeLogs(chest)
    if requested and held>0 and stored==0 then return false,"I couldn't store the collected logs in Wood storage" end
    forestry.stow()
    memory.set("wood_pass", nil)
    if found then
      misses = 0
    else
      if requested then return false,supply or "I couldn't find another safe reachable tree to harvest" end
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

-- Already collected background output needs its actual destination, not an
-- unrelated whole-base stock census. Request-owned batches keep their route.
local function metalDelivery()
  if memory.get("storage_balance") then return end
  local b=memory.get("metal_batch")
  if type(b)=="table" and not b.requestId and b.remaining==0 and (b.inputRemaining or 0)==0 and
      type(b.collected)=="number" and b.collected>0 and type(b.output)=="string" and type(b.furnace)=="table" and
      type(b.furnace.x)=="number" and type(b.furnace.y)=="number" and type(b.furnace.z)=="number" then
    return table.concat({b.furnace.x,b.furnace.y,b.furnace.z,b.output,b.collected},",")
  end
end

-- How much charcoal the workshop fuel floor still needs (0 when met,
-- unobserved, without a furnace or while a metal batch owns the furnace).
local function fuelWanted(coal, charcoal, logs)
  if coal == nil or charcoal == nil or logs < 4 or memory.get("metal_batch") then return 0 end
  local workshop = ((memory.get("settlement") or {}).buildings or {}).workshop
  if not memory.get("furnace") and not (workshop and workshop.state == "complete") then return 0 end
  return math.max(0, math.min(8, ((memory.get("stock_targets") or {}).fuel or 8) - coal - charcoal))
end

local function foodReserveMet(item)
  local target=tonumber((memory.get("stock_targets") or {})[item]) or 128
  if target<=0 then return true end
  local reserved=math.max(storage.reserved(item),storage.requestedOutstanding(item,true))
  local needed=target+reserved
  local stock=storage.stock("food","^"..item.."$",needed,true)
  return stock~=nil and stock>=needed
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
  local wheatMet=foodReserveMet("wheat")
  local caneMet=cane and cane.upper>0 and foodReserveMet("sugar_cane") or false
  if cane and cane.upper>0 and caneReady and not caneMet then options.harvest_cane="harvest only upper sugar-cane blocks, leave every root growing, collect and store the yield" end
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
  local foodBlocked=(memory.get("storage_capacity_needed") or {}).food
  if (mature > 0 and not foodBlocked and not wheatMet) or (empty > 0 and countItem("^wheat_seeds$") + (seeds or 0) > 0) then
    options.farm = (foodBlocked or wheatMet) and "replant empty farm cells; leave mature wheat growing until more food is needed and can be stored" or
      "harvest mature wheat, replant and store the surplus"
  end
  if options.farm and (seeds or 0) < (targets.seeds or 8) then
    options.farm = options.farm .. "; replenish the shared seed reserve toward " .. (targets.seeds or 8)
  end
  local expansion = memory.get("farm_expansion")
  local expanding = farm ~= nil and expansion ~= nil and expansion.state == "reserved"
  if expanding or (not foodBlocked and not wheatMet and farmExpansionDue(farm) and empty == 0 and seeds and seeds + countItem("^wheat_seeds$") >= (targets.seeds or 8)+8+3) then
    options.expand_farm = "enlarge the fully planted wheat farm by up to two rows on open sides using shared seeds; " ..
      "preserve roads, buildings, water, torches and other plants"
  end
  local toolNeeds, toolSummary = tools.upkeepNeeds()
  if survival.needsSupplies() then
    options.survival_supplies="replenish carried food and replace worn survival equipment from healthy shared supplies, preserving custom gear"
  end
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
  local smeltable,_,unseenMetal=storage.smeltableStock(1)
  local smeltProbe=not memory.get("metal_batch") and smeltable==nil and memory.get("furnace") and unseenMetal or nil
  if memory.get("metal_batch") or ((smeltable and smeltable>0 or smeltProbe) and memory.get("furnace")) then
    options.smelt_metals=smeltProbe and "check currently unobserved registered shared metal storage; smelt only actual ordinary unreserved inputs found, in bounded batches, and store the ingots" or
      "smelt supplied raw iron, copper or gold in bounded furnace batches, then store the ingots"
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
    "; food reserve met: wheat="..tostring(wheatMet)..", cane="..tostring(caneMet)..
    "; mature wheat: " .. mature .. "; empty farm cells: " .. empty ..
    "; cane upper blocks: "..tostring(cane and cane.upper)..
    "; farm size: " .. (farm and ((farm.x1 - farm.x0 + 1) .. "x" .. (farm.z1 - farm.z0 + 1)) or "none") ..
    "; farm extension in progress: " .. tostring(expanding) ..
    "; labels done: " .. tostring(memory.get("storage_labeled")) ..
    "; axe: " .. tostring(bestTool("axe") ~= nil) .. "; hoe: " .. tostring(bestTool("hoe") ~= nil) ..
    "; tools: " .. toolSummary .. "; managed storage containers: " .. table.concat(storageCounts,",") ..
    "; carried supplies: " .. table.concat(carried, ",") .. "; drop-off sortable items: "..tostring(inbox and inbox.known)..
    "; drop-off unrecognized items: "..tostring(inbox and inbox.unknown).."; observed usable metal input lower bound: "..tostring(smeltable)..
    "; pending metal batch: "..tostring(memory.get("metal_batch")~=nil)..
    "; pending charcoal batch: "..tostring(memory.get("charcoal_batch")~=nil).."; fuel floor shortfall: "..fuelNeed..
    "; owed saplings: "..owedSaplings.."; blocked replant debt: "..blockedStumps..
    (blockedReason and (" ("..blockedReason..")") or "").."; building upkeep due: "..tostring(upkeepDue).."; buildings: " .. settlement.summary()
  local resources = state
  local blockers = blockedChores()
  local cooling = false
  local delivery=metalDelivery()
  for choice, blocked in pairs(blockers) do
    -- An empty/failed exploratory input scan is retried on its own observed
    -- source set, not because an unrelated crop or plank count changed.
    local same=blocked.delivery and blocked.delivery==delivery or not blocked.delivery and
      (blocked.smeltProbe and blocked.smeltProbe==smeltProbe or not blocked.smeltProbe and blocked.state==resources)
    if options[choice] and same then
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
  local plan = {key = key, resources = resources, cooling = cooling,smeltProbe=smeltProbe,delivery=delivery}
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
  elseif choice == "farm" then ok, reason = maintainAllFarms(not foodReserveMet("wheat"))
  elseif choice == "harvest_cane" then
    if not memory.get("sugar_cane_harvest") and foodReserveMet("sugar_cane") then return true,nil,"not_needed" end
    ok, reason = maintainSugarCane()
    local receipt=memory.get("sugar_cane_harvest")
    if not ok and receipt then receipt.retryAt=tick+1200; memory.set("sugar_cane_harvest",receipt) end
  elseif choice == "expand_farm" then
    local pending=memory.get("farm_expansion")
    if not (pending and pending.state=="reserved") and foodReserveMet("wheat") then return true,nil,"not_needed" end
    ok, reason = expandFarm((targets.seeds or 8)+8)
  elseif choice == "tools" then ok, reason = tools.upkeep()
  elseif choice == "survival_supplies" then ok, reason = survival.prepare()
  elseif choice=="drop_off" then ok,reason=settlement.setupDropOff()
  elseif choice=="sort_drop_off" then ok,reason=storage.sortDropOff()
  elseif choice=="smelt_metals" then
    local completed,code
    ok,reason,completed,code=smeltSuppliedMetals()
    if ok and completed==0 then ok,reason=false,"no ordinary supplied metal was found in the shared storage I inspected" end
    return ok,reason,code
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

-- Leaving a mine before base work; defined with the mining requests below.
local mineReturn = {}

local function observeBaseWork()
  local delivery=metalDelivery()
  if delivery then
    local blockers=blockedChores()
    local b=blockers.smelt_metals
    if b and b.delivery==delivery and b.tick>tick then b.tick=tick;memory.set("homestead_blocked",blockers) end
    if not b or b.delivery~=delivery or tick-b.tick>=6000 then
      memory.set("homestead_plan",{choice="smelt_metals",resources="owned metal delivery "..delivery,delivery=delivery})
      return 0,"smelt_metals"
    end
  end
  storage.beginStockSurvey()
  local logs,reason=storage.stock("wood","_log$",(memory.get("stock_targets") or {}).logs or 64)
  local choice
  if logs~=nil then choice,reason=chooseHomestead(logs) end
  storage.endStockSurvey()
  return logs,choice,reason
end

local function homesteadJob()
  while memory.get("job") == "homestead" do
    -- Surface storage is reached from the mine exit, not straight up from a
    -- passage. A blocked return keeps its own reason instead of a storage one.
    local ok, reason = mineReturn.run()
    if ok then ok, reason = setupStorage(memory.get("house")) end
    if ok then
      local logs, choice, error = observeBaseWork()
      if logs == nil then ok, reason = false, error
      else
        reason=error
        local outcome
        if choice == nil then ok = false
        else
          memory.set("active_chore",choice)
          if choice~="wait" then log("upkeep: "..choice) end
          jobs.checkpoint({phase="starting base chore",chore=choice})
          ok, reason,outcome = runChore(choice, logs)
          local metrics=memory.get("upkeep_metrics") or {completed=0,blocked=0,waits=0}
          if choice=="wait" or outcome=="not_needed" then metrics.waits=metrics.waits+1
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
          local plan=memory.get("homestead_plan") or {}
          blockers[choice] = {choice = choice, state = plan.resources, tick = tick, reason = reason,
            smeltProbe=outcome=="input_unavailable" and plan.smeltProbe or nil,
            delivery=choice=="smelt_metals" and plan.delivery or nil}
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
    name="the requested name change",survival="equipping armor and preparing a weapon and food",
    portal=request.tripRequested and "visiting the Nether and returning" or "building and lighting the requested Nether portal",wood="gathering wood and replanting trees",pasture="building and stocking the cow, sheep and chicken pasture",
    structure="building the requested geometric structure",
    mine_ore="mining "..crafting.label(request.item or "ore").." at "..(request.placeName or "the requested place")})[request.kind] or "the requested work"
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
      (request.chestFetched or 0)>0 or request.buildingId or request.structurePlan or request.craftTarget or (request.minedBlocks or 0)>0 or request.active then return true end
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
  for i, value in ipairs(requests) do if value.id == request.id then
    if request.status=="blocked" and type(request.retryAt)=="number" and type(wallClock)=="function" then
      if value.status=="blocked" and value.retryAt==request.retryAt and value.retryClockTick==value.retryAt and type(value.retryClock)=="number" then
        request.retryClock=value.retryClock
      else request.retryClock=wallClock()+math.max(0,request.retryAt-tick)/20 end
      request.retryClockTick=request.retryAt
    else request.retryClock,request.retryClockTick=nil,nil end
    requests[i] = request; break
  end end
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
pasture.save=saveRequest
portal.save=saveRequest

jobs.registerTransfer("wood_delivery",function(receipt,moved)
  assert(receipt.direction=="deposit" and receipt.item:match("_log$"))
  local request=assert(loadRequest(receipt.payload.id),"missing wood request")
  assert(request.kind=="wood" and request.wood,"wood transfer does not match the request")
  request.wood.stored[receipt.item]=receipt.payload.stored+moved
  if moved>0 then request.destination=receipt.target end
  saveRequest(request)
end)

-- Mined-ore deliveries record the absolute stored count from the receipt's
-- saved baseline, so a replayed confirmation never counts a transfer twice.
jobs.registerTransfer("mining_delivery",function(receipt,moved)
  assert(receipt.direction=="deposit")
  local request=loadRequest(receipt.payload.id)
  assert(request and request.kind=="mine_ore" and receipt.item==receipt.payload.item,"the pending mining delivery has no remembered request")
  request.stored=request.stored or {}
  request.stored[receipt.item]=receipt.payload.stored+moved
  if moved>0 then
    request.destinations=request.destinations or {}
    request.destinations[receipt.item]={x=receipt.target.x,y=receipt.target.y,z=receipt.target.z}
  end
  saveRequest(request)
end)

-- Keep the active recipe's remaining inputs with its existing output receipt.
-- Defense must not eat/equip them across a checkpoint, interruption or reload.
local function reserveCraftInputs(request,output,remaining,future)
  output.ingredientReserve={}
  for item,count in pairs(remaining) do
    if count>0 then output.ingredientReserve[item]=count end
  end
  for item,count in pairs(future or {}) do
    if count>0 then output.ingredientReserve[item]=(output.ingredientReserve[item] or 0)+count end
  end
  saveRequest(request)
end

local BRIDGE_NOTICE="I need the updated Wayfolk mod installed before I can craft requested items"
local FULL_INVENTORY={["need free inventory space"]=true,["no inventory space for the crafted items"]=true}
local CRAFT_NOTICES={
  ["carried ingredient metadata is unavailable"]="I couldn't inspect my carried ingredients",
  ["the plain ingredients do not cover the retained supplies"]="I need more plain ingredients so I can keep the other supplies reserved",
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
      pending[#pending+1]="for "..remaining.." I still need "..crafting.join(parts)..
        (output.preparationBlocker and ("; preparing those ingredients stopped because "..output.preparationBlocker) or "")
    elseif output.preparationBlocker then
      pending[#pending+1]="for "..remaining.." I couldn't finish preparing the metal ingredients: "..output.preparationBlocker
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
  if not tools.observe() then
    output.blocked="carried ingredient metadata is unavailable"
    output.notice="I couldn't check my carried ingredients"
    return nil
  end
  local names,available,candidates={},{},{}
  for _,stack in ipairs(inventory) do names[stack.item]=true end
  for item in pairs(supplies) do names[item]=true end
  names[output.item]=nil
  for item in pairs(names) do
    local carried=crafting.plainCount(item)
    if carried==nil then
      output.blocked="carried ingredient metadata is unavailable"
      output.notice="I couldn't check my carried ingredients"
      return nil
    end
    local stored=supplies[item] and supplies[item].count or 0
    if request.kind=='pasture' then
      local reserve=math.max(storage.reserved(item,request.id),storage.requestedOutstanding(item,true,request.id))
      available[item]=math.max(0,carried+stored-reserve)
    else available[item]=math.max(0,carried-storage.reserved(item))+stored end
  end
  candidates=goalSkills.metalCandidates(available,crafting.candidates(available),request.kind=='craft')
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
    -- An unavailable first recipe (for example bamboo sticks) must not hide
    -- a satisfiable alternative's ordinary prerequisites. All alternatives
    -- share the existing bounded search allowance.
    local search={remaining=crafting.maxPlanBranches}
    local chain=crafting.chain(plan,available,candidates,output.item,nil,nil,search)
    if not chain then
      for _,recipe in ipairs(observation.recipes or {}) do
        if recipe.id~=plan.recipe then
          local alternative=crafting.plan(recipe,needed,available,true,output.item)
          local steps=alternative and crafting.chain(alternative,available,candidates,output.item,nil,nil,search)
          if steps then plan,chain=alternative,steps;break end
        end
      end
    end
    if not chain and search.remaining<=0 then
      output.blocked="prerequisite planning limit reached"
      output.notice="I couldn't finish checking the available recipes"
      return nil
    end
    if not chain and request.kind=="craft" and goalSkills.prepareMetalInputs(request,output,plan,supplies,saveRequest) then
      local refreshed=storage.census(true)
      return planCraft(request,output,needed,refreshed)
    end
    if chain and #chain>1 then
      for index=1,#chain-1 do
        local step=chain[index]
        -- Intermediates can yield to eating/defense before the final recipe.
        -- Keep its other planned ingredients held throughout the whole chain.
        local future={}
        for later=index+1,#chain do
          for item,count in pairs(chain[later].use or {}) do future[item]=(future[item] or 0)+count end
        end
        local ok,why
        if step.gather then
          reserveCraftInputs(request,output,{},future)
          ok,why=gatherCobblestone(step.gather)
        else
          local target=countItem("^"..step.item.."$")+step.batches*step.output_count
          ok,why=crafting.make(step.item,target,step,supplies,function(remaining) reserveCraftInputs(request,output,remaining,future) end,request.id)
        end
        if not ok then output.blocked=why; output.notice=CRAFT_NOTICES[why]; return nil end
      end
      return planCraft(request,output,needed,supplies)
    end
    output.missing=plan.missing
    output.blocked="missing ingredients"
  else
    return plan,available,supplies
  end
end

-- Yielding: craft and deliver each requested output from the live recipe
-- manager and observed shared supplies. Absolute carried targets and delivery
-- receipts keep retries, reloads and restarts from making extra items.
-- Use the ordinary recipe planner for pasture fixture deficits, with exact
-- ordinary-slot withdrawals and its own durable material/delivery receipts.
function pasture.prepare(request)
  if not tools.observe() then return false,"cannot inspect the carried pasture materials" end
  for item,needed in pairs(pasture.remaining(request)) do
    if not request.materials[item] then
      local plain=crafting.plainCount(item)
      if plain==nil then return false,"ordinary pasture material metadata is unavailable" end
      request.materials[item]={needed=needed,used=0,baseline=math.min(plain,math.max(storage.reserved(item,request.id),storage.requestedOutstanding(item,true,request.id))),fetched=0}
      saveRequest(request)
    end
  end
  local supplies
  for _,item in ipairs({request.pasture.wood.."_fence",request.pasture.wood.."_fence_gate","chest","wheat","wheat_seeds"}) do
    local m=request.materials[item]
    if not tools.observe() then return false,"cannot recheck the pasture materials" end
    local target=m.baseline+m.needed-m.used
    local have=crafting.plainCount(item)
    if have==nil then return false,"ordinary pasture material metadata is unavailable" end
    local keep=math.max(0,math.max(storage.reserved(item,request.id),storage.requestedOutstanding(item,true,request.id))-have)
    for _,chest in ipairs(storage.sources(storage.category(item) or 'inbox')) do
      if have>=target then break end
      local view=inspectBlock(chest.x,chest.y,chest.z)
      if view and view.items then for _,stack in ipairs(view.items) do
        if stack.item==item and stack.custom==false then
          local retained=math.min(keep,stack.count);keep=keep-retained
          local take=math.min(target-have,stack.count-retained)
          if take>0 then
            local moved,why=jobs.transfer('pasture_material',chest,item,'withdraw',take,stack.slot,{id=request.id,fetched=m.fetched or 0},nil,true)
            if why or memory.get('__transfer') then return false,why or 'pasture material withdrawal is still pending' end
            request=loadRequest(request.id);m=request.materials[item]
            if not tools.observe() then return false,'cannot verify the pasture material withdrawal' end
            have=crafting.plainCount(item)
          end
        elseif stack.item==item and type(stack.custom)~='boolean' then return false,'stored pasture material metadata is unavailable' end
      end end
    end
    if have<target then
      if item=='wheat' or item=='wheat_seeds' then return false,'need more ordinary shared '..crafting.label(item)..' for the pasture feed chest' end
      if not supplies then
        local unavailable;supplies,unavailable=storage.census(true)
        request.unavailable=#unavailable>0 and crafting.join(unavailable) or nil
      end
      request.materialCraft={item=item,count=target-have,delivered=0}
      saveRequest(request)
      local output=request.materialCraft
      local plan=planCraft(request,output,target-have,supplies)
      if not plan then return false,output.blocked or output.unsupported or 'cannot prepare the pasture fixture recipe' end
      local ok,why=crafting.make(item,countItem('^'..item..'$')+target-have,plan,supplies,
        function(remaining) reserveCraftInputs(request,output,remaining) end,request.id)
      if not ok then return false,why end
      if not tools.observe() or (crafting.plainCount(item) or 0)<target then return false,'the ordinary pasture fixture output is not confirmed' end
      request.materialCraft=nil;saveRequest(request);supplies=nil
    end
    jobs.checkpoint({phase='preparing the pasture materials',item=item})
  end
  return true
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
function portal.prepare(r)
  if not tools.observe() then return false,'cannot inspect the portal supplies' end
  if r.portalMining and not r.portalMining.returned then
    local ok,why=goalSkills.portalObsidian(r,0)
    if not ok then return false,'obsidian acquisition is unfinished: '..tostring(why) end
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
    local observed=true
    for _,chest in ipairs(storage.sources(item=='flint_and_steel' and 'tools' or 'stone')) do
      if have>=target then break end
      local reached=eyeDistance(chest.x+.5,chest.y+.5,chest.z+.5)<=23 or approachContainer(chest.x,chest.y,chest.z)
      local v=reached and inspectBlock(chest.x,chest.y,chest.z)
      if not v or type(v.items)~='table' then observed=false end
      for _,s in ipairs(v and v.items or {}) do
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
        for _=1,2 do
          local before=have
          local ok,why=goalSkills.portalObsidian(r,target-have)
          if not ok then return false,'obsidian acquisition is unfinished: '..tostring(why) end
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
    output.missing,output.notice,output.blocked,output.preparationBlocker=nil,nil,nil,nil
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
            supplies,unavailable=storage.census(request.id~=nil)
            local labels,seen={},{}
            for _,label in ipairs(unavailable) do if not seen[label] then seen[label]=true; labels[#labels+1]="the "..label.." chest" end end
            request.unavailable=#labels>0 and crafting.join(labels) or nil
          end
          local plan,available,refreshed=planCraft(request,output,needed,supplies)
          supplies=refreshed or supplies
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
            local ok,why=crafting.make(output.item,before+round,plan,supplies,function(remaining) reserveCraftInputs(request,output,remaining) end,request.id)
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

-- Mined-ore requests. Progress counts confirmed broken ore blocks or the
-- actual carried gain of their observed drops; storage counts come only from
-- transfer receipts. Nothing is inferred from an expected loot yield.
local function sortedKeys(map)
  local keys={}
  for key in pairs(map or {}) do keys[#keys+1]=key end
  table.sort(keys)
  return keys
end

local function mineProgress(request)
  if request.unit=="blocks" then return request.minedBlocks or 0 end
  return (request.yield or {})[request.item] or 0
end

local function mineOwed(request,item)
  return ((request.yield or {})[item] or 0)-((request.stored or {})[item] or 0)
end

local function minedItems(item,count)
  if item:match("_ore$") or item=="ancient_debris" or item=="diamond" or item=="emerald" or item=="gold_nugget" then
    return crafting.quantity(item,count)
  end
  return count.." "..crafting.label(item)
end

local function mineGoal(request)
  if request.unit=="blocks" then return request.count.." "..crafting.label(request.item).." block"..(request.count==1 and "" or "s") end
  return minedItems(request.item,request.count)
end

local function minedSummary(map)
  local parts={}
  for _,item in ipairs(sortedKeys(map)) do if (map[item] or 0)>0 then parts[#parts+1]=minedItems(item,map[item]) end end
  return crafting.join(parts)
end

local function minePlace(request)
  local t=request.autoDiscover and request.discovery and request.discovery.step.mineOrigin or request.target
  return (request.placeName or "the requested place").." ("..math.floor(t.x)..", "..math.floor(t.y)..", "..math.floor(t.z)..")"
end


local function oreLabel(request)
  if request.family=="netherite_scrap" then return "ancient debris" end
  if request.item=="obsidian" then return "obsidian" end
  return (request.family or crafting.label(request.item)).." ore"
end

local function otherRequestsActive(id)
  for _,request in ipairs(memory.get("requests") or {}) do
    if request.id~=id and requestActive(request) then return true end
  end
  return false
end

-- Mined items the bot no longer carries (for example after a death) are no
-- longer counted as collected; progress follows the actual items.
local function reconcileMinedCarry(request)
  if not tools.observe() then return false,"carried mining metadata is unavailable" end
  local changed=false
  for _,item in ipairs(sortedKeys(request.yield)) do
    local have=mining.plainCount(item)
    if have==nil then return false,"carried mining metadata is unavailable" end
    local old=((request.original or {})[item] or 0)+((request.preexisting or {})[item] or 0)
    if have<old then return false,"starting or pre-existing ore is no longer carried" end
    local missing=mineOwed(request,item)-(have-old)
    if missing>0 then
      request.lost=request.lost or {}
      request.lost[item]=(request.lost[item] or 0)+missing
      request.yield[item]=request.yield[item]-missing
      log("mining request "..request.id..": "..missing.." mined "..item.." are no longer carried")
      changed=true
    end
  end
  if changed then saveRequest(request) end
  return true
end

-- Yielding: settle the one ore block whose mining was recorded but whose
-- drops are not yet counted. An unbroken block leaves no progress; a broken
-- one counts once, from the carried gain over the receipt's baseline.
local function settleMinedBlock(request)
  local active=request.active
  if not active then return request,true end
  local seen,reason=inspectBlock(active.x,active.y,active.z)
  if not seen and goTo(active.x+0.5,active.z+0.5,3,1200,nil,active.y) then seen,reason=inspectBlock(active.x,active.y,active.z) end
  if not seen then return request,false,"cannot observe the ore being mined: "..tostring(reason) end
  request=loadRequest(request.id)
  active=request.active
  local preexisting=active.phase=="preexisting"
  if not preexisting and seen.block==active.block and not active.broken then
    request.active=nil
    saveRequest(request)
    return request,true
  end
  if not preexisting and not active.broken then
    active.broken=true
    saveRequest(request)
  end
  local wanted={}
  for _,item in ipairs(active.items) do wanted[item]=true end
  if distanceTo(active.x+0.5,active.z+0.5)>3 then goTo(active.x+0.5,active.z+0.5,2.5,600,nil,active.y) end
  status(preexisting and "collecting old ore before mining" or "collecting the mined ore")
  mining.collect(active,wanted)
  waitTicks(4)
  if not tools.observe() then return request,false,"carried mining metadata is unavailable" end
  request=loadRequest(request.id)
  active=request.active
  local gained,total={},0
  for _,item in ipairs(active.items) do
    local have=mining.plainCount(item)
    if have==nil then return request,false,"carried mining metadata is unavailable" end
    local count=math.max(0,have-(active.baseline[item] or 0))
    if count>0 then
      gained[item]=count
      total=total+count
    end
  end
  -- Retain the broken block's baseline across a blocked pickup/reload. A
  -- timeout cannot turn uncollected loot into completed work or lost receipts.
  for _,drop in ipairs(drops) do
    if wanted[drop.item] and (drop.x-active.x-0.5)^2+(drop.z-active.z-0.5)^2<=16 then
      return request,false,preexisting and "pre-existing drops remain on the ground" or "mined drops remain on the ground"
    end
  end
  if dropsComplete~=true then return request,false,"the nearby dropped-item observation is incomplete" end
  if preexisting then
    for item,expected in pairs(active.expected or {}) do
      if countItem("^"..item.."$")-(active.totalBaseline[item] or 0)<expected then
        return request,false,"the pre-existing ground stock has not all been confirmed in inventory"
      end
    end
    request.preexisting=request.preexisting or {}
    for item,count in pairs(gained) do request.preexisting[item]=(request.preexisting[item] or 0)+count end
    request.active=nil
    saveRequest(request)
    return request,true
  end
  if total==0 then return request,false,"the ore was broken but its drops have not been recovered" end
  for item,count in pairs(gained) do request.yield[item]=(request.yield[item] or 0)+count end
  request.minedBlocks=(request.minedBlocks or 0)+1
  request.cells=request.cells or {}
  if #request.cells>=64 then table.remove(request.cells,1) end
  request.cells[#request.cells+1]={x=active.x,y=active.y,z=active.z,block=active.block,tool=active.tool,gained=gained}
  request.active=nil
  saveRequest(request)
  log("mining request "..request.id..": mined "..active.block.." at "..active.x..","..active.y..","..active.z..
    " with "..tostring(active.tool).."; collected "..(minedSummary(gained)~="" and minedSummary(gained) or "nothing"))
  return request,true
end

-- Yielding: store every collected, undelivered mined item through receipts.
local function deliverMined(request)
  -- The active block compares carried totals with its saved baseline. Moving
  -- earlier yield before settling that receipt would invalidate the baseline
  -- and make a later real pickup look like zero gain after interruption.
  if request.active then return request,false,"the current block's collection is still unconfirmed" end
  local owed=false
  for item in pairs(request.yield or {}) do if mineOwed(request,item)>0 then owed=true;break end end
  if owed and memory.get("mine_exit") then
    local returned,why=mineReturn.run()
    request=loadRequest(request.id)
    if not returned then return request,false,why end
  end
  local reason
  for _,item in ipairs(sortedKeys(request.yield)) do
    local category=storage.category(item) or "inbox"
    local chests={}
    for _,chest in ipairs(storage.chests(category)) do chests[#chests+1]=chest end
    if category~="inbox" then for _,chest in ipairs(storage.chests("inbox")) do chests[#chests+1]=chest end end
    for _,chest in ipairs(chests) do
      for _=1,16 do
        request=loadRequest(request.id)
        if not tools.observe() then return request,false,"carried mining metadata is unavailable" end
        local stack
        for _,candidate in ipairs(inventory) do
          local meta=tools.carried(candidate)
          if candidate.item==item and meta and meta.custom==false then stack=candidate; break end
        end
        local amount=math.min(mineOwed(request,item),stack and stack.count or 0)
        if amount<=0 then break end
        status("storing mined "..crafting.label(item))
        local moved,error=jobs.transfer("mining_delivery",chest,item,"deposit",amount,nil,
          {id=request.id,item=item,stored=(request.stored or {})[item] or 0},stack.slot)
        if error then reason=error end
        if memory.get("__transfer") then return loadRequest(request.id),false,reason or "a storage transfer is still unconfirmed" end
        if moved==0 then break end
      end
    end
    request=loadRequest(request.id)
    if mineOwed(request,item)>0 and not reason then reason=storage.labels[category].." storage is missing, full or out of reach" end
  end
  request=loadRequest(request.id)
  for _,item in ipairs(sortedKeys(request.yield)) do
    if mineOwed(request,item)>0 then return request,false,reason or "storage is missing, full or out of reach" end
  end
  return request,true
end

-- Yielding: from a verified standing cell, mine one observed exposed ore
-- with a confirmed tool. The receipt is saved before the first swing.
local ORE_DROPS_INCOMPLETE="ore drop observations are incomplete"
local function mineCandidate(request,candidate,site)
  if not mining.inDomain(request.target,candidate.x+0.5,candidate.y,candidate.z+0.5) then
    return false,nil,nil,"the ore lies beyond this mine's surveyed limit"
  end
  if request.prospect and #request.prospect.opened>0 and not mining.pickupApproach(site,candidate,request.target) then
    return false,nil,nil,"I can't safely reach its drops"
  end
  local approachError
  for i=1,math.min(3,#candidate.spots) do
    local spot=candidate.spots[i]
    local ownFloor=spot.x==candidate.x and spot.z==candidate.z and spot.y>candidate.y
    if not ownFloor then status("walking to exposed "..oreLabel(request)) end
    if not ownFloor and goTo(spot.x+0.5,spot.z+0.5,0.25,600,nil,spot.y) and math.floor(me.x)==spot.x and math.floor(me.z)==spot.z and
        math.abs(me.y-spot.y)<0.3 and me.onGround then
      local seen=inspectBlock(candidate.x,candidate.y,candidate.z)
      if not seen then return false,nil,nil,nil,true end
      if mining.resource(seen) and type(seen.oreDrops)~="table" then return false,nil,nil,ORE_DROPS_INCOMPLETE end
      if not mining.matches(request,seen) or mining.hazard(seen) then return false end
      if candidate.x==math.floor(me.x) and candidate.z==math.floor(me.z) and candidate.y<me.y then return false end
      local tool=mining.carriedTool(seen.harvestTools)
      if not tool then return false,seen.harvestTools end
      if not mining.hold(tool) then return false,nil,nil,"cannot hold the mining tool" end
      local items,listed,baseline={},{},{}
      for _,item in ipairs(seen.oreDrops or {}) do if not listed[item] then listed[item]=true; items[#items+1]=item end end
      if type(seen.oreItem)=="string" and not listed[seen.oreItem] then items[#items+1]=seen.oreItem end
      for _,item in ipairs(items) do
        baseline[item]=mining.plainCount(item)
        if baseline[item]==nil then return false,nil,nil,"carried mining metadata is unavailable" end
      end
      request=loadRequest(request.id)
      request.original=request.original or {}
      for _,item in ipairs(items) do
        if request.original[item]==nil then
          request.original[item]=math.max(0,baseline[item]-mineOwed(request,item)-((request.preexisting or {})[item] or 0))
        end
      end
      saveRequest(request)
      if dropsComplete~=true then return false,nil,nil,"the nearby dropped-item observation is incomplete" end
      local wanted,oldGround,totalBaseline={},{},{}
      for _,item in ipairs(items) do wanted[item]=true; totalBaseline[item]=countItem("^"..item.."$") end
      for _,drop in ipairs(drops) do
        if wanted[drop.item] and (drop.x-candidate.x-0.5)^2+(drop.z-candidate.z-0.5)^2<=16 then
          oldGround[drop.item]=(oldGround[drop.item] or 0)+drop.count
        end
      end
      if next(oldGround) then
        request.active={phase="preexisting",x=candidate.x,y=candidate.y,z=candidate.z,block=seen.block,
          items=items,baseline=baseline,totalBaseline=totalBaseline,expected=oldGround}
        saveRequest(request)
        local settled,why
        request,settled,why=settleMinedBlock(request)
        if not settled then return false,nil,nil,"pre-existing ore collection is unconfirmed: "..tostring(why) end
        if not goTo(spot.x+0.5,spot.z+0.5,0.25,600,nil,spot.y) then
          return false,nil,nil,"I couldn't return to the safe mining position after collecting old stock"
        end
        seen=inspectBlock(candidate.x,candidate.y,candidate.z)
        if not seen then return false,nil,nil,nil,true end
        if mining.resource(seen) and type(seen.oreDrops)~="table" then return false,nil,nil,ORE_DROPS_INCOMPLETE end
        if not mining.matches(request,seen) or mining.hazard(seen) then return false end
        if not tools.observe() then return false,nil,nil,"carried mining metadata is unavailable" end
      end
      request=loadRequest(request.id)
      request.preexisting=request.preexisting or {}
      if dropsComplete~=true then return false,nil,nil,"the nearby dropped-item observation is incomplete" end
      for _,drop in ipairs(drops) do
        if wanted[drop.item] and (drop.x-candidate.x-0.5)^2+(drop.z-candidate.z-0.5)^2<=16 then
          return false,nil,nil,"old matching ore is still on the ground before mining"
        end
      end
      for _,item in ipairs(items) do
        baseline[item]=mining.plainCount(item)
        if baseline[item]==nil then return false,nil,nil,"carried mining metadata is unavailable" end
        local accounted=(request.original[item] or 0)+(request.preexisting[item] or 0)+mineOwed(request,item)
        if baseline[item]<accounted then return false,nil,nil,"the mining stock changed during the approach" end
        -- Incidental pickups before the first swing are also old stock.
        request.preexisting[item]=(request.preexisting[item] or 0)+baseline[item]-accounted
      end
      request.active={x=candidate.x,y=candidate.y,z=candidate.z,block=seen.block,items=items,baseline=baseline,tool=tool.item}
      saveRequest(request)
      status("mining "..crafting.label(seen.block))
      local broken,breakError=mining.breakBlock(candidate.x,candidate.y,candidate.z,seen.block,300,seen.harvestTools,spot.aimY)
      local after=inspectBlock(candidate.x,candidate.y,candidate.z)
      request=loadRequest(request.id)
      if after and after.block~=seen.block then
        request.active.broken=true
        saveRequest(request)
        local ok,why
        request,ok,why=settleMinedBlock(request)
        return ok,nil,why
      end
      if after then
        request.active=nil
        saveRequest(request)
      end
      if after and breakError=="the target now supports my feet" then
        -- The unchanged ore and cleared swing receipt permit another already
        -- observed standing position, within the original three-position loop.
        approachError="I couldn't regain a safe mining position"
      else
        return false,nil,nil,breakError or (not broken and "the ore could not be broken" or "the changed ore could not be confirmed")
      end
    end
  end
  return false,nil,nil,approachError
end

local function finishMineRequest(request,outcome,detail,started)
  request=loadRequest(request.id)
  local opened=math.max(0,#(request.prospect and request.prospect.opened or {})-started.opened)
  local progressed=(request.minedBlocks or 0)>started.blocks or opened>0
  local stored=minedSummary(request.stored or {})
  if outcome=="done" then
    request.status,request.error,request.noProgress="done",nil,0
    request.retryAt,request.blockedAt,request.notice,request.explore=nil,nil,nil,nil
    request.prospect=nil
    local destination=request.destinations and (request.destinations[request.item] or request.destinations[sortedKeys(request.destinations)[1]])
    local where=destination and (" in shared storage at "..destination.x..", "..destination.y..", "..destination.z) or ""
    local notice="I mined "..(request.minedBlocks or 0).." "..oreLabel(request).." block"..((request.minedBlocks or 0)==1 and "" or "s")..
      " at "..minePlace(request).." and stored "..(stored~="" and stored or "no collected drops")..where.."."
    say(request.sender..", "..notice)
    saveRequest(request)
    return true
  end
  request.noProgress=progressed and 0 or (request.noProgress or 0)+1
  request.status,request.error,request.blockedAt="blocked",detail.reason,tick
  request.retryAt=tick+(progressed and 600 or 6000*math.min(8,2^(request.noProgress-1)))
  local sofar=(request.minedBlocks or 0)>0 and ("So far I've mined "..request.minedBlocks.." "..oreLabel(request)..
    " block"..(request.minedBlocks==1 and "" or "s")..(stored~="" and (" and stored "..stored) or "")..". ") or ""
  if opened>0 then sofar="I verified "..opened.." newly opened mine access face"..(opened==1 and "" or "s")..". "..sofar end
  local notice=sofar..detail.friendly.." I'm keeping your request for "..mineGoal(request).."."
  log("mining request "..request.id.." blocked: "..tostring(detail.reason))
  if notice~=request.notice then
    request.notice=notice
    say(request.sender..", "..notice)
  end
  saveRequest(request)
  return true
end

-- Implicit-location item goals share the acquisition engine with crafting
-- and Autopilot. Explicit/legacy mine requests keep their original executor.
local function discoverMine(request,started)
  local item=request.item
  if next(request.lost or {}) then
    return finishMineRequest(request,'blocked',{reason='collected ore is no longer carried',friendly="Some collected ore is missing; I won't credit it or mine extra to hide the loss."},started)
  end
  request.original=request.original or {}
  if request.original[item]==nil then
    request.original[item]=mining.plainCount(item)
    if request.original[item]==nil then
      return finishMineRequest(request,'blocked',{reason='carried mining metadata is unavailable',friendly="I couldn't verify the starting mining supplies."},started)
    end
  end
  request.materialOrigin=request.materialOrigin or request.target
  local function persist()
    local a=request.discovery
    if a then request.minedBlocks=a.step.breaks or 0;request.yield[item]=a.step.harvested or 0 end
    saveRequest(request)
  end
  for _=1,8 do
    local a=request.discovery
    local ok,why=true,nil
    if mineProgress(request)<request.count or a and not a.returned then
      ok,why=goalSkills.acquireResource(request,request,item,math.max(0,request.count-mineProgress(request)),persist,'discovery')
      persist();a=request.discovery
    end
    if not ok then
      if a and not a.step.cut then
        local p=a.returnTo
        local back,reason=goalSkills.walk(a,persist,goTo,p.x,p.z,.3,1800,nil,p.y)
        if not back then why=tostring(why)..'; return: '..tostring(reason) end
      end
      return finishMineRequest(request,'blocked',{reason=why or 'bounded resource search stopped',friendly="I couldn't finish the safe resource search: "..tostring(why)..'.'},started)
    end
    local stored
    request,stored,why=deliverMined(request)
    if not stored then return finishMineRequest(request,'blocked',{reason=why,friendly="The mined items are retained, but I couldn't finish storing them: "..tostring(why)..'.'},started) end
    if mineProgress(request)>=request.count then return finishMineRequest(request,'done',{},started) end
  end
  return finishMineRequest(request,'blocked',{reason='bounded resource work segment ended',friendly='This bounded work segment ended; the confirmed progress is retained.'},started)
end


-- Passage exploration state lives on the request as `explore`: the current
-- survey centre (a standing cell the bot actually reached), bounded visited
-- and blocked cells, the hop count and one pending frontier approach. The
-- request's target, name and quantities are never changed by exploring.
local function mineCenter(request)
  local explore=request.explore
  if explore and explore.center then return explore.center,true end
  return request.target,false
end

-- Coverage is not a walking route once a branch has been left. New records
-- retain a stack of reached history indices. Only a complete old linear
-- history at its last reached center can migrate without inventing legs.
local function surveyRoute(request,explore)
  local visited=explore.visited or {}
  local route=explore.route
  local first=visited[1]
  local t=request.target
  if not first or not t or first.x~=math.floor(t.x) or first.y~=math.floor(t.y+0.5) or first.z~=math.floor(t.z) then return nil end
  if route and explore.pathSchema~=1 then return nil end
  if not route then
    if explore.pathSchema or #visited==0 or (explore.hops or 0)~=#visited-1 then return nil end
    local last=visited[#visited]
    local c=explore.center
    if c and (c.x~=last.x or c.y~=last.y or c.z~=last.z) or not c and #visited>1 then return nil end
    route={}
    for i,p in ipairs(visited) do
      if i>1 and math.abs(p.y-visited[i-1].y)>12 then return nil end
      route[i]=i
    end
  end
  if type(route)~="table" or #route<1 or #route>mining.explore.memory or route[1]~=1 then return nil end
  local seen={}
  for _,index in ipairs(route) do
    if not math.tointeger(index) or not visited[index] or seen[index] then return nil end
    seen[index]=true
  end
  local last=visited[route[#route]]
  local c=explore.center
  if c and (c.x~=last.x or c.y~=last.y or c.z~=last.z) or not c and #visited>1 then return nil end
  return route
end

local function surveyPoint(request,explore,route,index)
  if index==1 then return request.target end
  local p=explore.visited[route[index]]
  return {x=p.x+0.5,y=p.y,z=p.z+0.5}
end

-- These are walking observations belonging to this bot, not another mining
-- order. Keep them after a blocked survey so ordinary base work can get out.
function mineReturn.capture(request,explore,reached)
  local route=surveyRoute(request,explore)
  if not route then return false end
  local points={}
  for i=1,#route do points[i]=surveyPoint(request,explore,route,i) end
  memory.set("mine_exit",{schema=1,request=request.id,at=tick,dimension=request.dimension,
    entrance=points[1],points=points,next=reached or #points})
  request.returnedFromMine=nil
  return true
end

local function exitRequest(id)
  for _,r in ipairs(memory.get("requests") or {}) do if r.id==id then return r end end
end

local function exitCurrent(route)
  local current=memory.get("mine_exit")
  return current and current.request==route.request and current.at==route.at
end

local function exitClear(route)
  if not exitCurrent(route) then return end
  local requests=memory.get("requests") or {}
  for _,r in ipairs(requests) do if r.id==route.request then r.returnedFromMine=true end end
  memory.set("requests",requests)
  memory.set("mine_exit",nil)
end

local function exitDistance(p,target)
  return math.sqrt((p.x-target.x)^2+(p.y-target.y)^2+(p.z-target.z)^2)
end

-- A legacy blocked job has only its real accepted entrance, not breadcrumbs.
-- Observe connected ascending cells locally: a single native query cannot
-- target a floor more than twelve blocks above the bot. No buried ore chooses
-- an exit waypoint and no movement is inferred from the observation.
local function exitAscending(target,route)
  local x,y,z=math.floor(me.x),math.floor(me.y+0.5),math.floor(me.z)
  local site=Site.new()
  if not site:scan(x-mining.radius,y-mining.below,z-mining.radius,
      x+mining.radius,y+mining.above,z+mining.radius) then return nil,"I can't observe the passage back out of the mine" end
  local reach=mining.reachable(site)
  local distance=exitDistance(me,target)
  local choices={}
  for key,p in pairs(reach) do
    local point={x=p.x+0.5,y=p.y,z=p.z+0.5}
    local d=exitDistance(point,target)
    if p.y>me.y+0.5 and d<distance-0.5 then
      local blocked=false
      for _,old in ipairs(route.blocked or {}) do if exitDistance(point,old)<1 then blocked=true end end
      if not blocked then choices[#choices+1]={x=point.x,y=point.y,z=point.z,distance=d,steps=p.steps,key=key} end
    end
  end
  table.sort(choices,function(a,b)
    if a.distance~=b.distance then return a.distance<b.distance end
    if a.steps~=b.steps then return a.steps<b.steps end
    return a.key<b.key
  end)
  return choices[1],#choices==0 and "I can't find a connected ascending passage back to the mine entrance" or nil
end

function mineReturn.run()
  local route=memory.get("mine_exit")
  if not route then
    -- Compatibility with an already blocked/completed old mining job. Never
    -- unpark or replay it, and never substitute a nearby remembered building.
    local previous
    for _,r in ipairs(memory.get("requests") or {}) do
      local t=r.target
      if r.kind=="mine_ore" and (r.status=="blocked" or r.status=="done") and not r.returnedFromMine and t and
          r.dimension=="minecraft:overworld" and me.y<t.y-mining.below and
          (me.x-t.x)^2+(me.z-t.z)^2<=mining.explore.range^2 and (not previous or r.id>previous.id) then previous=r end
    end
    if not previous then return true end
    local view=survival.refresh()
    if not view then return false,"I can't confirm the mine's return dimension yet" end
    if view.dimension~=previous.dimension then return true end
    route={schema=1,request=previous.id,at=tick,dimension=previous.dimension,
      entrance={x=previous.target.x,y=previous.target.y,z=previous.target.z},legacy=true,steps=0,blocked={}}
    memory.set("mine_exit",route)
  end
  local view=survival.refresh()
  if not view then return false,"I can't confirm the mine's return dimension yet" end
  if view.dimension~=route.dimension then return true end
  local request=exitRequest(route.request)
  if memory.get("__transfer") or (request and request.active and request.status~="parked") then
    return false,"I need to finish collecting or transferring the ore before leaving the mine"
  end
  if me.onGround and distanceTo(route.entrance.x,route.entrance.z)<=0.8 and math.abs(me.y-route.entrance.y)<=0.6 then
    exitClear(route)
    return true
  end
  -- Height alone says nothing about being out of a shaft. A nearby known
  -- shared container is already home only after real supported access; a
  -- different ledge or a sealed chest must retain the useful exit route.
  if me.onGround then
    for _,category in ipairs(storage.categories) do
      for _,chest in ipairs(storage.chests(category)) do
        if math.abs(me.y-chest.y)<=1.2 and eyeDistance(chest.x+0.5,chest.y+0.5,chest.z+0.5)<=REACH then
          local reached=approachContainer(chest.x,chest.y,chest.z)
          if not exitCurrent(route) then return false,"the mine's return route changed" end
          if reached then exitClear(route);return true end
        end
      end
    end
  end
  local function walk(point)
    if not exitCurrent(route) then return false end
    jobs.checkpoint({phase="returning through the mine entrance",mine=route.request,target=point})
    if not exitCurrent(route) then return false end
    local reached=goTo(point.x,point.z,0.2,1200,nil,point.y)
    if reached and not me.onGround then waitUntil(function() return me.onGround end,20) end
    return reached and me.onGround and distanceTo(point.x,point.z)<=0.8 and math.abs(me.y-point.y)<=0.6
  end
  if not route.legacy then
    while route.next>0 do
      if not walk(route.points[route.next]) then return false,"the recorded passage back to the mine entrance is blocked" end
      route.next=route.next-1
      if not exitCurrent(route) then return false,"the mine's return route changed" end
      memory.set("mine_exit",route)
    end
  else
    while (route.steps or 0)<mining.explore.hops do
      if not route.pending and math.abs(route.entrance.y-me.y)<=12 then
        local reached=walk(route.entrance)
        if not exitCurrent(route) then return false,"the mine's return route changed" end
        if reached then exitClear(route); return true end
      end
      local point,reason=route.pending
      if not point then point,reason=exitAscending(route.entrance,route) end
      if not point then return false,reason end
      route.pending=point
      memory.set("mine_exit",route)
      local reached=walk(point)
      if not exitCurrent(route) then return false,"the mine's return route changed" end
      if not reached then
        route.blocked[#route.blocked+1]=point
        route.pending=nil
        memory.set("mine_exit",route)
        return false,"the observed ascending passage back out of the mine is blocked"
      end
      route.pending=nil
      route.steps=(route.steps or 0)+1
      memory.set("mine_exit",route)
    end
    if math.abs(route.entrance.y-me.y)>12 or not walk(route.entrance) then
      return false,"I couldn't find a walking route back to the mine entrance"
    end
  end
  exitClear(route)
  return true
end

local function exploreRemember(list,cell)
  if #list>=mining.explore.memory then table.remove(list,1) end
  list[#list+1]={x=cell.x,y=cell.y,z=cell.z}
end

-- Re-enter only through this request's actually reached passage cells. A
-- surface-to-deep shortcut can exceed the native vertical path-query bound.
-- The cursor survives interruption; a return to base starts from the entrance.
local function approachSurvey(request)
  local explore=request.explore
  if not explore or not explore.center then return request,true end
  local indices=surveyRoute(request,explore)
  if not indices then return request,false,"the recorded approach to the mine survey is unavailable" end
  local limit=#indices
  if explore.backtrack then
    if limit<2 or explore.backtrack.from~=indices[limit] or explore.backtrack.parent~=indices[limit-1] then
      return request,false,"the recorded mine junction changed"
    end
    -- An outbound cursor says nothing about a new leaf reached this segment.
    -- Grounded feet at that owned leaf can take its recorded parent leg;
    -- base/displaced re-entry still follows the reached-prefix cursor below.
    local leaf=surveyPoint(request,explore,indices,limit)
    if me.onGround and distanceTo(leaf.x,leaf.z)<=0.8 and math.abs(me.y-leaf.y)<=0.6 then return request,true end
    limit=limit-1
  end
  local center=surveyPoint(request,explore,indices,limit)
  if distanceTo(center.x,center.z)<=mining.radius-2 and math.abs(me.y-center.y)<=mining.below then return request,true end
  local route=memory.get("mine_exit")
  if route and route.request~=request.id then return request,false,"the earlier mine's return passage is still needed" end
  local cursor=request.returnedFromMine and 1 or (explore.approachNext or 1)
  cursor=math.min(cursor,limit)
  while cursor<=limit do
    local priority=readyRequest()
    if priority and priority.id~=request.id then return request,nil end
    local p=surveyPoint(request,explore,indices,cursor)
    local x,y,z=p.x,p.y,p.z
    explore.approachNext=cursor
    request.explore=explore
    saveRequest(request)
    status("following the recorded mine passage")
    jobs.checkpoint({phase="following the recorded mine passage",request=request.id,leg=cursor,target={x=x,y=y,z=z}})
    local reached=goTo(x,z,0.2,1200,nil,y)
    if reached and not me.onGround then waitUntil(function() return me.onGround end,20) end
    request=loadRequest(request.id)
    explore=request.explore
    if not explore then return request,false,"the mine's recorded approach changed" end
    local current=surveyRoute(request,explore)
    if not current or #current~=#indices or current[cursor]~=indices[cursor] then
      return request,false,"the mine's recorded approach changed"
    end
    local actual=memory.get("mine_exit")
    if actual and actual.request~=request.id then return request,false,"the mine's return route changed" end
    if not reached or not me.onGround or distanceTo(x,z)>0.8 or math.abs(me.y-y)>0.6 then
      explore.approachBlocked={leg=cursor,x=x,y=y,z=z}
      saveRequest(request)
      log("mining request "..request.id..": recorded approach leg "..cursor.." is blocked at "..x..","..y..","..z)
      return request,false,"the recorded approach to the mine survey is blocked"
    end
    cursor=cursor+1
    explore.approachNext=cursor
    explore.approachBlocked=nil
    mineReturn.capture(request,explore,cursor-1)
    saveRequest(request)
  end
  return request,true
end

-- Retained coverage may be full while its current reached route still has
-- useful parents. Those walks consume this pass's existing work allowance;
-- they neither append history nor invent a new traversal leg.
local function beginSurveyBacktrack(request,countWork)
  local explore=request.explore
  local route=explore and surveyRoute(request,explore)
  if not route or #route<2 then return request,false end
  if countWork and (explore.workHops or explore.hops or 0)+(request.prospect and request.prospect.work or 0)>=mining.explore.hops then
    return request,false
  end
  explore.route,explore.pathSchema=route,1
  explore.backtrack={from=route[#route],parent=route[#route-1],countWork=countWork}
  saveRequest(request)
  return request,true
end

-- Commit the route pop only after actual grounded arrival at the parent.
-- Re-entry above may follow a reached prefix; global coverage stays intact.
local function finishSurveyBacktrack(request)
  local explore=request.explore
  local route=surveyRoute(request,explore)
  local pending=explore.backtrack
  if not route or #route<2 or not pending or pending.from~=route[#route] or pending.parent~=route[#route-1] then
    return request,false,"the recorded mine junction changed"
  end
  local priority=readyRequest()
  if priority and priority.id~=request.id then return request,nil end
  local p=surveyPoint(request,explore,route,#route-1)
  local arrived=me.onGround and distanceTo(p.x,p.z)<=0.8 and math.abs(me.y-p.y)<=0.6
  if not arrived then
    status("returning to a recorded mine junction")
    jobs.checkpoint({phase="returning to a recorded mine junction",request=request.id,target=p})
    arrived=goTo(p.x,p.z,0.2,1200,nil,p.y)
    if arrived and not me.onGround then waitUntil(function() return me.onGround end,20) end
  end
  request=loadRequest(request.id)
  explore=request.explore
  route=surveyRoute(request,explore)
  if not route or #route<2 or route[#route]~=pending.from or route[#route-1]~=pending.parent or
      not explore.backtrack or explore.backtrack.from~=pending.from or explore.backtrack.parent~=pending.parent then
    return request,false,"the recorded mine junction changed"
  end
  if not arrived or not me.onGround or distanceTo(p.x,p.z)>0.8 or math.abs(me.y-p.y)>0.6 then
    explore.approachBlocked={leg=#route-1,x=p.x,y=p.y,z=p.z}
    saveRequest(request)
    return request,false,"the recorded passage to an earlier mine junction is blocked"
  end
  table.remove(route)
  local parent=explore.visited[route[#route]]
  explore.route,explore.pathSchema=route,1
  explore.center={x=parent.x,y=parent.y,z=parent.z}
  if pending.countWork then explore.workHops=(explore.workHops or 0)+1 end
  explore.backtrack,explore.approachBlocked=nil,nil
  explore.approachNext=#route+1
  mineReturn.capture(request,explore)
  saveRequest(request)
  log("mining request "..request.id..": returned to a recorded junction at "..parent.x..","..parent.y..","..parent.z)
  return request,true
end

-- Yielding: walk Minecraft's own path to one observed frontier cell and make
-- it the next survey centre. Failed or repeatedly interrupted approaches are
-- remembered as blocked so exploration never returns to them.
local function advanceFrontier(request,frontier)
  request=loadRequest(request.id)
  local explore=request.explore
  if #explore.visited>=mining.explore.memory then return request,false end
  if not surveyRoute(request,explore) then return request,false end
  local pending=explore.pending
  local same=pending and pending.x==frontier.x and pending.y==frontier.y and pending.z==frontier.z
  local tries=(same and pending.tries or 0)+1
  if tries>mining.explore.tries then
    exploreRemember(explore.blocked,frontier)
    explore.pending=nil
    saveRequest(request)
    log("mining request "..request.id..": passage cell "..frontier.x..","..frontier.y..","..frontier.z.." was not reached after "..(tries-1).." approaches")
    return request,false
  end
  explore.pending={x=frontier.x,y=frontier.y,z=frontier.z,tries=tries}
  saveRequest(request)
  status("following the mine passage")
  log("mining request "..request.id..": following the passage to "..frontier.x..","..frontier.y..","..frontier.z..
    " (hop "..(explore.hops+1)..")")
  jobs.checkpoint({phase="exploring the mine",request=request.id,frontier={x=frontier.x,y=frontier.y,z=frontier.z}})
  local reached=goTo(frontier.x+0.5,frontier.z+0.5,0.8,1200,nil,frontier.y) and
    distanceTo(frontier.x+0.5,frontier.z+0.5)<=1.3 and math.abs(me.y-frontier.y)<=1.2
  request=loadRequest(request.id)
  explore=request.explore
  explore.pending=nil
  if reached then
    local route=surveyRoute(request,explore)
    if not route then return request,false end
    explore.center={x=frontier.x,y=frontier.y,z=frontier.z}
    explore.hops=explore.hops+1
    explore.workHops=(explore.workHops or 0)+1
    exploreRemember(explore.visited,frontier)
    route[#route+1]=#explore.visited
    explore.route,explore.pathSchema=route,1
    mineReturn.capture(request,explore)
  else
    exploreRemember(explore.blocked,frontier)
    log("mining request "..request.id..": no walking route to passage cell "..frontier.x..","..frontier.y..","..frontier.z)
  end
  saveRequest(request)
  return request,reached
end

-- Yielding: from the current survey, choose observed frontiers and advance
-- to one. Work and retained-history limits stay separate from durable progress.
local function exploreMine(request,site,reach)
  request=loadRequest(request.id)
  local explore=request.explore or {visited={},blocked={},hops=0,workHops=0}
  if #explore.visited==0 then
    local t=request.target
    exploreRemember(explore.visited,{x=math.floor(t.x),y=math.floor(t.y+0.5),z=math.floor(t.z)})
  end
  request.explore=explore
  saveRequest(request)
  if (explore.workHops or explore.hops)+(request.prospect and request.prospect.work or 0)>=mining.explore.hops then return request,false,"segment" end
  if #explore.visited>=mining.explore.memory then return request,false,"history" end
  local frontiers=mining.frontiers(site,reach,explore,request.target,settlement.get())
  for i=1,math.min(mining.explore.frontiers,#frontiers) do
    local advanced
    request,advanced=advanceFrontier(request,frontiers[i])
    if advanced then return request,true end
  end
  return beginSurveyBacktrack(request)
end

-- One visible natural face per bounded work segment. This intent is separate
-- from ore custody: opening stone never credits requested ore or a walking leg.
local function prospectMine(request,site,mayCraft)
  request=loadRequest(request.id)
  local p=request.prospect or {attempted={},opened={},work=0}
  local point=p.active
  if not point then
    if (p.work or 0)>=1 or (p.work or 0)+(request.explore and (request.explore.workHops or request.explore.hops) or 0)>=mining.explore.hops or
        #p.attempted>=mining.explore.memory then return request,false end
    point=mining.prospectSpot(site,request.target,p.attempted)
    if not point then return request,false end
    if not mining.prospectReady(point,request.target,site) then return request,false end
  end
  local seen,why=inspectBlock(point.x,point.y,point.z)
  if not seen then return request,false,why or "cannot observe the visible mine face" end
  if not ({air=true,cave_air=true,void_air=true})[seen.block] then
    if seen.block~=point.block then return request,false,"the visible mine face changed" end
    if not mining.carriedTool(mining.prospectTools) then
      local ready,reason=mining.prepareTool(mining.prospectTools,mayCraft)
      return loadRequest(request.id),ready,reason
    end
    request=loadRequest(request.id)
    p=request.prospect or p
    if not p.active then
      p.active=point
      p.attempted[#p.attempted+1]=point.key
    end
    p.work=1
    request.prospect=p
    saveRequest(request)
    jobs.checkpoint({phase="opening a visible mine face",request=request.id,target=point})
    local opened
    opened,why=mining.openProspect(point,request.target,site)
    seen=inspectBlock(point.x,point.y,point.z)
    request=loadRequest(request.id)
    p=request.prospect
    if not seen or not ({air=true,cave_air=true,void_air=true})[seen.block] then
      return request,false,why or "the visible mine face did not open"
    end
  end
  request=loadRequest(request.id)
  p=request.prospect or p
  p.active=nil
  p.work=1
  local recorded=false
  for _,key in ipairs(p.opened) do if key==point.key then recorded=true end end
  if not recorded then p.opened[#p.opened+1]=point.key end
  request.prospect=p
  saveRequest(request)
  return request,true
end

-- Yielding: travel to the request's known place, mine exposed matching ore
-- in bounded rounds and store the actual yield. When nothing matching is
-- safely exposed, follow existing connected passages in bounded hops.
local function mineRequestJob(request)
  -- The same owned checkpoint retains its starting counts across reload;
  -- a genuinely new job takes a fresh baseline, never crediting old openings.
  local job=memory.get("__job")
  local startProgress=job and job.kind=="request" and job.payload and job.payload.id==request.id and
    type(job.plan)=="table" and job.plan.mining==request.id and job.plan.mineStart
  if type(startProgress)~="table" or type(startProgress.blocks)~="number" or not math.tointeger(startProgress.blocks) or
      startProgress.blocks<0 or type(startProgress.opened)~="number" or not math.tointeger(startProgress.opened) or startProgress.opened<0 then
    startProgress={blocks=request.minedBlocks or 0,opened=#(request.prospect and request.prospect.opened or {})}
  end
  jobs.plan({quarry=true,mining=request.id,mineStart=startProgress})
  local resolved,reason=jobs.resolveTransfer()
  request=loadRequest(request.id)
  if not resolved then
    return finishMineRequest(request,"blocked",{reason=reason or "unconfirmed transfer",
      friendly="I'm still confirming an earlier storage transfer."},startProgress)
  end
  request.yield,request.stored=request.yield or {},request.stored or {}
  saveRequest(request)
  local current=survival.refresh()
  if not current or current.dimension~="minecraft:overworld" then
    return finishMineRequest(request,"blocked",{reason="exposed mining currently needs an observed Overworld site",
      friendly="I can't verify this mine in the Overworld from my current dimension. I won't reuse its coordinates in another dimension."},startProgress)
  end
  request.dimension=current.dimension
  saveRequest(request)
  if not query.inspect then
    return finishMineRequest(request,"blocked",{reason="block inspection needs the updated native runtime",
      friendly="I need the updated Wayfolk mod installed before I can mine."},startProgress)
  end
  local ok
  request,ok,reason=settleMinedBlock(request)
  if not ok then
    return finishMineRequest(request,"blocked",{reason=reason,friendly="I couldn't get back to the ore I was mining to collect it."},startProgress)
  end
  local reconciled,why=reconcileMinedCarry(request)
  if not reconciled then return finishMineRequest(request,"blocked",{reason=why,friendly="I can't verify the carried ore yet."},startProgress) end
  if request.autoDiscover then return discoverMine(request,startProgress) end
  if request.unit=="blocks" and next(request.lost or {}) then
    return finishMineRequest(request,"blocked",{reason="collected ore is no longer carried",
      friendly="Some collected ore is missing. I won't call this complete or mine extra blocks to hide the loss."},startProgress)
  end
  local mayCraft=not otherRequestsActive(request.id)
  local outcome,detail
  local toolTrips,readRetries=0,0
  for round=1,48 do
    request=loadRequest(request.id)
    if mineProgress(request)>=request.count then outcome="done"; break end
    if round>1 then
      local nextRequest=readyRequest()
      if nextRequest and nextRequest.id~=request.id then
        -- Another request takes its turn; collected ore stays reserved and
        -- this request resumes with its receipts.
        deliverMined(request)
        return true
      end
    end
    if crafting.freeSlots()<1 then
      request=deliverMined(request)
      if crafting.freeSlots()<1 then
        outcome,detail="blocked",{reason="need free inventory space",friendly="My inventory is full, so I can't pick up more ore."}
        break
      end
    end
    local harvest=request.harvestTools or (memory.get("mining_tools") or {})[request.family]
    if harvest and not mining.carriedTool(harvest) then
      status("preparing a mining tool")
      local prepared,why=mining.prepareTool(harvest,mayCraft)
      if not prepared then
        outcome,detail="blocked",{reason=why,friendly="I need a healthy "..mining.toolLabel(harvest).." to mine the "..oreLabel(request)..
          ", and I couldn't find a usable one"..(mayCraft and " or make one" or "").." from our shared supplies."}
        break
      end
    elseif not harvest and not bestTool("pickaxe") then
      tools.fetchHealthy("pickaxe")
    end
    -- Return to the saved survey through actual legs before resuming even an
    -- interrupted frontier; neither the native vertical bound nor the domain
    -- anchor moves with the saved center.
    request,ok,reason=approachSurvey(request)
    if ok==nil then return true end -- a higher-priority accepted request runs
    if not ok then
      outcome,detail="blocked",{reason=reason,friendly="I couldn't follow the recorded passage back to the mine survey. I've kept that route and its progress."}
      break
    end
    if request.explore and request.explore.backtrack then
      request,ok,reason=finishSurveyBacktrack(request)
      if ok==nil then return true end
      if not ok then
        outcome,detail="blocked",{reason=reason,friendly="I couldn't follow the recorded passage to an earlier mine junction. I've kept its route and survey progress."}
        break
      end
    end
    -- An interrupted frontier approach resumes from its recorded survey.
    if request.explore and request.explore.pending then
      request=advanceFrontier(request,request.explore.pending)
    end
    local t,exploring=mineCenter(request)
    local tx,tz=t.x,t.z
    if exploring then tx,tz=t.x+0.5,t.z+0.5 end
    if distanceTo(tx,tz)>mining.radius-2 or math.abs(me.y-t.y)>mining.below then
      status(exploring and "returning along the mine passage" or "walking to "..minePlace(request))
      jobs.checkpoint({phase="walking to the requested mine",request=request.id})
      goTo(tx,tz,exploring and 1.5 or 2.5,2400,nil,t.y)
      if distanceTo(tx,tz)>mining.radius or math.abs(me.y-t.y)>mining.below+2 then
        if exploring then
          -- The saved passage cell is no longer walkable; resume from the
          -- entrance and never choose that cell again in this attempt.
          request=loadRequest(request.id)
          exploreRemember(request.explore.blocked,t)
          request.explore.center=nil
          saveRequest(request)
          log("mining request "..request.id..": no walking route back to passage cell "..t.x..","..t.y..","..t.z)
          goto nextRound
        end
        outcome,detail="blocked",{reason="no walking path to the mine",friendly="I couldn't find a walking path to "..minePlace(request).."."}
        break
      end
    end
    local candidates,counts,site=mining.survey(t)
    if not candidates then
      outcome,detail="blocked",{reason=counts,friendly="I couldn't observe the area around "..minePlace(request).."."}
      break
    end
    -- Away from the entrance, ore is only approached from standing cells
    -- connected to the bot through the observed passage.
    local reach
    if exploring then
      reach=mining.reachable(site,request.target)
      local kept={}
      for _,candidate in ipairs(candidates) do
        local spots={}
        for _,spot in ipairs(candidate.spots) do
          if reach[spot.x..","..spot.y..","..spot.z] then spots[#spots+1]=spot end
        end
        if #spots>0 then
          candidate.spots=spots
          kept[#kept+1]=candidate
        else counts.unreachable=counts.unreachable+1 end
      end
      candidates=kept
    end
    local mined,needed,unsafe,observed,untagged=false,nil,0,0,0
    local matching,other,unread,approachUnread,toolUnknown,dropMissing=0,0,0,0,0,0
    local actionError
    for _,candidate in ipairs(candidates) do
      if mined or needed then break end
      -- Inspect the whole bounded survey before declaring the resource absent.
      -- The slice is a yielding checkpoint, not a nearest-ore cutoff: nearby
      -- coal must not hide iron later in the same observation.
      if observed>0 and observed%mining.maxInspections==0 then
        jobs.checkpoint({phase="checking exposed ore",request=request.id,observed=observed,total=#candidates})
      end
      observed=observed+1
      local seen=inspectBlock(candidate.x,candidate.y,candidate.z)
      if not seen then unread=unread+1
      elseif seen.ore==nil then untagged=untagged+1
      elseif mining.resource(seen) and type(seen.oreDrops)~="table" then dropMissing=dropMissing+1
      elseif seen and mining.matches(request,seen) then
        matching=matching+1
        if mining.hazard(seen) then unsafe=unsafe+1
        elseif type(seen.harvestTools)=="table" and #seen.harvestTools>0 then
          request=loadRequest(request.id)
          request.harvestTools=seen.harvestTools
          saveRequest(request)
          local known=memory.get("mining_tools") or {}
          known[request.family]=seen.harvestTools
          memory.set("mining_tools",known)
          local done,missing,pickupError,miningError,readUnavailable=mineCandidate(request,candidate,site)
          mined=done
          if readUnavailable then approachUnread=approachUnread+1 else actionError=actionError or miningError end
          if miningError==ORE_DROPS_INCOMPLETE then dropMissing=dropMissing+1 end
          if type(missing)=="table" then needed=missing end
          if pickupError then
            outcome,detail="blocked",{reason=pickupError,friendly="The ore was broken, but I haven't recovered all its drops: "..pickupError.."."}
            break
          end
        else toolUnknown=toolUnknown+1 end
      elseif seen.ore then other=other+1 end
      coroutine.yield()
    end
    request=loadRequest(request.id)
    request.lastOreObservation={at=tick,clock=wallClock(),center={x=t.x,y=t.y,z=t.z},
      all_ore=counts.ores,all_exposed=counts.exposed,candidates=#candidates,attempted=observed,
      matching_blocks_observed=matching,other_blocks_observed=other,unavailable_reads=unread,
      approach_reads_unavailable=approachUnread,metadata_missing=untagged+dropMissing,tool_unconfirmed=toolUnknown,rechecks=readRetries}
    saveRequest(request)
    if outcome then break end
    if not mined then
      if needed and toolTrips<1 then
        toolTrips=toolTrips+1
      elseif needed then
        outcome,detail="blocked",{reason="need a correct mining tool",friendly="I need a healthy "..mining.toolLabel(needed).." to mine the "..
          oreLabel(request)..", and I couldn't find a usable one from our shared supplies."}
        break
      elseif unread+approachUnread>0 and readRetries<1 and not request.active then
        -- Retry only observations made before a swing. An uncertain broken
        -- block/transfer keeps its existing active receipt and is never replayed.
        readRetries=readRetries+1
        status("rechecking unavailable ore observations")
        jobs.checkpoint({phase="rechecking ore observations",request=request.id})
        waitTicks(1)
        goto nextRound
      elseif unread+approachUnread>0 then
        outcome,detail="blocked",{reason="ore observations are unavailable",
          friendly="I couldn't reliably check the exposed ore yet, so I haven't treated it as missing or mined it."}
        break
      elseif dropMissing>0 then
        outcome,detail="blocked",{reason=ORE_DROPS_INCOMPLETE,
          friendly="I couldn't verify what the exposed ore drops, so I haven't mined it or counted it as unrelated ore."}
        break
      elseif actionError then
        outcome,detail="blocked",{reason=actionError,friendly="I found exposed "..oreLabel(request)..", but "..actionError.."."}
        break
      elseif untagged>0 and untagged==observed then
        outcome,detail="blocked",{reason="ore observations need the updated Java bridge",
          friendly="I need the updated Wayfolk mod installed before I can check which tool and drops this ore needs."}
        break
      elseif untagged>0 then
        outcome,detail="blocked",{reason="some ore observations are incomplete",
          friendly="I couldn't identify all the exposed ore reliably yet."}
        break
      elseif toolUnknown>0 then
        outcome,detail="blocked",{reason="no suitable mining tool was confirmed",
          friendly="I couldn't confirm a suitable tool for the exposed "..oreLabel(request).."."}
        break
      else
        local advanced,limit
        request,advanced,limit=exploreMine(request,site,reach or mining.reachable(site,request.target))
        if not advanced then
          local accessed,accessError
          request,accessed,accessError=prospectMine(request,site,mayCraft)
          if accessed then goto nextRound end
          if accessError then
            outcome,detail="blocked",{reason=accessError,friendly="I couldn't safely open the visible mine face: "..accessError.."."}
            break
          end
          if limit=="history" then
            request,advanced=beginSurveyBacktrack(request,true)
            if advanced then goto nextRound end
          end
          local explore=request.explore or {}
          local hops,blocked=explore.hops or 0,#(explore.blocked or {})
          local left=unsafe>0 and "; I left ore beside fluid, falling blocks or attached blocks alone" or ""
          outcome,detail="blocked",{reason="no safely accessible exposed ore ("..counts.ores.." ore, "..counts.exposed.." exposed, "..
            counts.protected.." protected, "..counts.unreachable.." without a standing cell, "..unsafe.." unsafe; "..
            hops.." passage hops, "..blocked.." blocked)",
            friendly=hops>0 and ("I followed the open passages from "..minePlace(request).." to "..hops.." further spot"..
              (hops==1 and "" or "s")..", but I don't see any more exposed "..oreLabel(request)..
              " I can safely reach"..left..". I left unknown, protected or unsafe stone untouched.") or
              ("I don't see any more exposed "..oreLabel(request).." I can safely reach within "..mining.radius.." blocks of "..
              minePlace(request)..", and no open passage leads further"..left..". I left unknown, protected or unsafe stone untouched.")}
          if limit=="segment" then detail.friendly="I've finished this bounded passage survey without finding safely reachable "..oreLabel(request)..
            ". I've kept the surveyed route so a later attempt can continue from it." end
          if limit=="history" then detail.friendly="I've reached the passage history I can safely retain for this mine. I've kept its route and need a shorter approach or another exposed ore site before going farther." end
          break
        end
      end
    end
    jobs.checkpoint({phase="mining requested ore",request=request.id,mined=loadRequest(request.id).minedBlocks})
    ::nextRound::
  end
  local stored,why
  request,stored,why=deliverMined(request)
  if outcome=="done" and stored then return finishMineRequest(request,"done",nil,startProgress) end
  if outcome=="done" or (not outcome and not stored) then
    return finishMineRequest(request,"blocked",{reason=why,friendly="I couldn't store the mined items yet: "..tostring(why).."."},startProgress)
  end
  if outcome then return finishMineRequest(request,outcome,detail,startProgress) end
  -- The bounded round allowance ended with progress; the request stays
  -- working and the dispatcher resumes it.
  return true
end

-- One bounded useful harvest. The original carried plain logs and custom
-- stacks remain separate; transfers commit absolute stored counts so a reload
-- or interrupted delivery cannot cut another batch or claim the same logs twice.
local function prepareWoodSaplings()
  local count=0
  for _,chest in ipairs(storage.chests("wood")) do
    local seen=inspectBlock(chest.x,chest.y,chest.z)
    for _,stack in ipairs(seen and seen.items or {}) do
      if stack.custom==false and type(stack.slot)=="number" and
          (stack.item:match("_sapling$") or stack.item=="mangrove_propagule") then
        local have=countItem("^"..stack.item.."$")
        local want=math.min(4-have,12-count,stack.count)
        if want>0 then storage.transfer(chest,stack.item,"withdraw",want,stack.slot) end
        count=countItem("_sapling$")+countItem("^mangrove_propagule$")
        if count>=12 then break end
      end
    end
    if count>=12 then break end
  end
  return countItem("_sapling$")+countItem("^mangrove_propagule$")
end

local function woodRequestJob(request)
  local function blocked(reason)
    request=loadRequest(request.id)
    request.status,request.error,request.retryAt,request.blockedAt="blocked",reason,tick+600,tick
    local notice="Wood gathering is blocked: "..tostring(reason).."."
    if notice~=request.notice then request.notice=notice;say(notice) end
    saveRequest(request)
    return true
  end
  request.wood=request.wood or {phase="preparing",original={},yield={},stored={}}
  saveRequest(request)
  local work=request.wood
  if work.phase=="preparing" then
    jobs.checkpoint({phase="checking an axe, saplings and wood storage"})
    if #storage.chests("wood")==0 or #storage.chests("tools")==0 then storage.discoverLabels() end
    storage.discoverFarms()
    if #storage.chests("wood")==0 then return blocked("I couldn't find usable shared Wood storage nearby") end
    if not ensureAxe(storage.chests("wood")[1]) then return blocked("I need a usable axe from shared supplies") end
    if not tools.observe() then return blocked("I couldn't inspect my carried supplies") end
    for _,s in ipairs(inventory) do
      if s.item:match("_sapling$") or s.item=="mangrove_propagule" then
        local meta=tools.carried(s)
        if not meta or meta.custom~=false then return blocked("I need to keep the protected or unreadable carried saplings untouched") end
      end
    end
    local prepared=prepareWoodSaplings()
    local why
    if prepared==0 and not forestry.pendingCut() then return blocked(why or "I need plain saplings from shared supplies to replant the trees") end
    local destination
    for _,chest in ipairs(storage.chests("wood")) do
      local seen=inspectBlock(chest.x,chest.y,chest.z)
      local space=seen and seen.items and type(seen.containerSlots)=="number" and #seen.items<seen.containerSlots
      for _,s in ipairs(seen and seen.items or {}) do
        if s.item:match("_log$") and s.custom==false and s.count<(s.maxCount or s.count) then space=true end
      end
      if space and approachContainer(chest.x,chest.y,chest.z,600) then destination=chest;break end
    end
    if not destination then return blocked("the known Wood chests are full, unreadable or unreachable") end
    if not tools.observe() then return blocked("I couldn't inspect carried logs before harvesting") end
    for _,s in ipairs(inventory) do
      if s.item:match("_log$") then
        local plain=mining.plainCount(s.item)
        if plain==nil then return blocked("carried log metadata is unavailable") end
        work.original[s.item]=plain
      end
    end
    work.goal=countItem("_log$")+WOOD_PER_TRIP
    work.felledBefore=(((memory.get("forestry_ledger") or {}).total or {}).felled or 0)
    work.anchor=destination;work.phase="harvesting";work.pass=beginWoodPass()
    saveRequest(request)
  end
  if work.phase=="harvesting" then
    jobs.checkpoint({phase="harvesting and replanting trees"})
    local found,why=chopRound(work.goal,work.pass,work.anchor)
    if not tools.observe() then return blocked("carried harvest metadata is unavailable") end
    for _,s in ipairs(inventory) do
      if s.item:match("_log$") then
        local plain=mining.plainCount(s.item)
        if plain==nil then return blocked("carried harvest metadata is unavailable") end
        work.yield[s.item]=math.max(0,plain-(work.original[s.item] or 0))
      end
    end
    work.phase="delivering";saveRequest(request)
    if not found and next(work.yield)==nil then return blocked(why or "I couldn't find a safe reachable tree to harvest") end
  end
  jobs.checkpoint({phase="storing harvested logs"})
  for _,item in ipairs(sortedKeys(work.yield)) do
    local need=work.yield[item]-(work.stored[item] or 0)
    for _,chest in ipairs(storage.chests("wood")) do
      if need<=0 then break end
      local seen=inspectBlock(chest.x,chest.y,chest.z)
      local space=seen and seen.items and type(seen.containerSlots)=="number" and #seen.items<seen.containerSlots
      for _,s in ipairs(seen and seen.items or {}) do
        if s.item==item and s.custom==false and s.count<(s.maxCount or s.count) then space=true end
      end
      if space and approachContainer(chest.x,chest.y,chest.z,600) then
        if not tools.observe() then return blocked("I couldn't inspect the log stack for delivery") end
        local have=mining.plainCount(item)
        if have==nil or have-(work.original[item] or 0)<need then return blocked("the carried logs do not match the retained harvest") end
        for _,stack in ipairs(inventory) do
          local meta=tools.carried(stack)
          if need>0 and stack.item==item and meta and meta.custom==false then
            local moved,why=jobs.transfer("wood_delivery",chest,item,"deposit",math.min(need,stack.count),nil,
              {id=request.id,stored=work.stored[item] or 0},stack.slot)
            request=loadRequest(request.id);work=request.wood
            need=work.yield[item]-(work.stored[item] or 0)
            if memory.get("__transfer") then return blocked(why or "the log delivery is awaiting confirmation") end
          end
        end
      end
    end
    if need>0 then return blocked("I couldn't store all harvested logs in the known Wood chests") end
  end
  forestry.settle(work.pass,4)
  local due,waiting,why=forestry.debt()
  if due+waiting>0 or forestry.pendingCut() then return blocked(why or "the harvested trees still need replanting") end
  local delivered=0
  for _,count in pairs(work.stored) do delivered=delivered+count end
  if delivered==0 then work.phase="harvesting";saveRequest(request);return blocked("no harvested logs were confirmed in shared storage") end
  if (((memory.get("forestry_ledger") or {}).total or {}).felled or 0)<=work.felledBefore then
    work.phase="harvesting";saveRequest(request);return blocked("I haven't verified felling a new tree yet")
  end
  request.status,request.delivered,request.error,request.retryAt,request.blockedAt="done",delivered,nil,nil,nil
  local notice="I stored "..delivered.." logs in shared Wood storage and finished replanting."
  work.phase="complete";saveRequest(request);say(notice)
  return true
end

jobs.registerTransfer('goal_structure_supply',function(receipt,moved)
  local r=assert(loadRequest(receipt.payload.id),'structure supply has no accepted request')
  assert(r.kind=='structure' and receipt.direction=='withdraw' and r.materials[receipt.item])
  r.materials[receipt.item].fetched=receipt.payload.before+moved;saveRequest(r)
end)

local function requestJob(payload)
  local request
  for _, value in ipairs(memory.get("requests") or {}) do if value.id == payload.id then request = value; break end end
  if not request or request.status == "done" or request.status=="parked" then return true end
  if request.kind=="mine_ore" and request.status~="working" and request.explore then
    -- This is a new bounded work segment, not a new survey or new domain.
    request.explore.workHops=0
  end
  if request.kind=="mine_ore" and request.status~="working" and request.prospect then request.prospect.work=0 end
  request.status = "working"
  request.error,request.retryAt,request.blockedAt=nil,nil,nil
  saveRequest(request)
  if request.kind=='structure' then
    local ok,why=mineReturn.run()
    if ok then
      if not request.materials then
        if not tools.observe() then return false end
        local baseline=mining.plainCount(request.material)
        if baseline==nil then return false end
        request.materials={[request.material]={baseline=baseline,needed=0,used=0,fetched=0}};saveRequest(request)
      end
      local function persist(r)
        local plan=r.structurePlan
        if plan then r.materials[r.material].needed=#plan.cells;r.materials[r.material].used=plan.placed end
        saveRequest(r)
      end
      ok,why=goalSkills.structure(request,persist,function(item,n)
        return goalSkills.structureSupplies(request,item,n,persist,loadRequest)
      end)
    end
    request.status,request.error=ok and 'done' or 'blocked',why
    if not ok then request.retryAt,request.blockedAt=tick+600,tick end
    saveRequest(request)
    local notice=ok and ('The requested '..request.structure.shape..' is built and its actual blocks checked.') or ('The '..request.structure.shape..' is unfinished: '..tostring(why)..'.')
    if request.notice~=notice then request.notice=notice;saveRequest(request);notifyRequester(request.id,notice) end
    return true
  end
  if ({craft=true,iron_pickaxe=true,torches=true,smelt_iron=true,survival=true,wood=true,pasture=true,portal=true})[request.kind] then
    local returned,why=mineReturn.run()
    if not returned then
      request=loadRequest(request.id)
      request.status,request.error,request.blockedAt,request.retryAt="blocked",why,tick,tick+600
      local notice="I can't get back through the mine to our supplies: "..tostring(why).."."
      if notice~=request.notice then
        request.notice=notice
        if notifyRequester then notifyRequester(request.id,request.sender..", "..notice) end
      end
      saveRequest(request)
      return true
    end
  end
  if request.kind=="wood" then
    return woodRequestJob(request)
  end
  if request.kind=="mine_ore" then return mineRequestJob(request) end
  if request.kind=='portal' then
    local ok,reason=(request.tripRequested and goalSkills.visitPortal or portal.run)(request)
    request=loadRequest(request.id)
    request.status,request.error=ok and 'done' or 'blocked',reason
    if not ok then request.retryAt,request.blockedAt=tick+6000,tick end
    local p=request.portal
    local notice=ok and (request.tripRequested and 'I entered the Nether and returned through the observed portal to my departure.' or ('The Nether portal is built and lit at '..p.x..', '..p.y..', '..p.z..', with its approach checked.')) or
      ((request.tripRequested and 'The Nether visit and return is unfinished: ' or 'The portal is unfinished: ')..tostring(reason)..'.')
    if request.notice~=notice then request.notice=notice;say(request.sender..', '..notice) end
    if ok and not request.tripRequested then
      local registry=settlement.get();registry.buildings[request.buildingId].state='complete';memory.set('settlement',registry)
    end
    saveRequest(request);return true
  end
  if request.kind=="pasture" then
    local ok,reason=pasture.run(request)
    request=loadRequest(request.id)
    request.status,request.error=ok and 'done' or 'blocked',reason
    if not ok then request.retryAt,request.blockedAt=tick+6000,tick end
    local p=request.pasture
    local notice=ok and ('The fenced pasture has cows, sheep and chickens, closed gates and feed at '..p.x..', '..p.y..', '..p.z..'.') or
      ((p and p.enclosed) and 'The enclosure is built, but the pasture is unfinished: ' or 'The pasture is unfinished: ')..tostring(reason)..'.'
    if request.notice~=notice then request.notice=notice;say(request.sender..', '..notice) end
    saveRequest(request)
    return true
  end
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
  if request.kind=="survival" then
    local ok,reason=survival.prepare()
    request.status=ok and "done" or "blocked"
    request.error=reason
    if not ok then request.retryAt,request.blockedAt=tick+600,tick end
    local notice=ok and "I'm wearing the armor and carrying a healthy weapon and food." or ("I haven't finished preparing: "..tostring(reason)..".")
    if request.notice~=notice then say(request.sender..", "..notice); request.notice=notice end
    saveRequest(request)
    return true
  end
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
      elseif #storage.sources("metals")==0 then
        say(request.sender..", I need usable shared storage to check or store the iron.")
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

-- Ordered requests that may pause a running wood request at a safe checkpoint.
local PREEMPTING={craft=true,iron_pickaxe=true,sugar_cane=true}

-- The ready request that may pause the running wood request now, or nil. Only
-- the wood phases whose carried harvest is fully described by the request's
-- receipts qualify: before harvesting starts, or after the collected yield is
-- saved and before delivery. A pending cut, transfer or unconfirmed action
-- keeps the wood work running until it settles.
local function preemptingRequest()
  local job=memory.get("__job")
  local running=job and job.kind=="request" and job.payload and loadRequest(job.payload.id)
  if not running or running.kind~="wood" or not running.wood or job.pending then return nil end
  if running.wood.phase~="preparing" and running.wood.phase~="delivering" then return nil end
  -- Preparing has not yet recorded the carried-log baseline. A craft must
  -- not spend those original logs before wood's reservation exists. Empty
  -- log carry can yield now; otherwise finish accounting this load first.
  if running.wood.phase=="preparing" and countItem("_log$")>0 then return nil end
  if memory.get("__transfer") or forestry.pendingCut() then return nil end
  local nextRequest=readyRequest()
  if not nextRequest or nextRequest.id==running.id or not PREEMPTING[nextRequest.kind] then return nil end
  local nextRank,runningRank=requestRank(nextRequest),requestRank(running)
  if nextRank==nil or (runningRank~=nil and nextRank>runningRank) then return nil end
  return nextRequest
end

-- A reload removes the coroutine, not its in-flight checkpoint. Resume that
-- exact request before letting the checkpoint's safe-phase gate hand work to
-- a different id. Queue priority alone cannot settle an unfinished harvest.
local function checkpointRequest()
  local job=memory.get("__job")
  local request=job and job.kind=="request" and job.payload and loadRequest(job.payload.id)
  if request and (request.status=="working" or request.status=="queued") and requestRank(request)~=nil then return request end
end

jobs.shouldInterrupt = function(kind)
  if kind=="request" then return preemptingRequest()~=nil end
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
jobs.register("survival_watch",function() survival.guard(); return true end)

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
  redstone=true,lapis=true,emerald=true,emeralds=true,quartz=true,debris=true,netherite=true,obsidian=true}
local EXTRACTION_REQUIRED="the human asked to mine or dig resources from the world; smelt_iron only processes raw iron already supplied and crafting does not mine ore. If no offered action mines it, use unsupported_request"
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
  local words={}
  -- Keep compound nouns intact. A mine-return label is not the verb "mine";
  -- neither are mining supplies the primary action in a crafting request.
  local text=requestText(chat,choice):lower()
  local starts,ends={},{}
  for start,word,finish in text:gmatch("()(%a[%a%-]*)()") do
    words[#words+1]=word;starts[#words]=start;ends[#words]=finish
  end
  local preparing={craft=true,make=true,build=true,assemble=true,construct=true,
    smelt=true,cook=true,melt=true,refine=true,process=true}
  local extracting={mining=true,dig=true,digging=true,excavate=true,excavating=true,quarry=true,quarrying=true}
  local nominal={supplies=true,kit=true,kits=true,tools=true,equipment=true,gear=true}
  local primary,acquiring=false,false
  for i,word in ipairs(words) do
    local before=words[i-1] or ""
    local gap=i>1 and text:sub(ends[i-1],starts[i]-1) or ""
    -- A subsequent clause can ask for extraction even after an earlier craft.
    -- Purpose modifiers stay nouns in either word order (mining supplies).
    if word=="and" or word=="then" or gap:find("[,;:%.!?]") then primary=false end
    if preparing[word] then primary=true end
    local purpose=before=="for" or nominal[words[i+1] or ""]
    local action=not primary and not purpose
    if action and extracting[word] then return true end
    local after=words[i+1] or ""
    local possessive=({is=true,was=true,has=true,had=true,needs=true,looks=true,seems=true})[after] or
      (after=="s" and text:sub(ends[i],(starts[i+1] or ends[i])-1):find("'",1,true))
    if action and word=="mine" and not possessive and not ({the=true,our=true,a=true,this=true,that=true,my=true,your=true,his=true,her=true,their=true,
        its=true,is=true,was=true,are=true,s=true,old=true,new=true})[before] then return true end
    if action and (word=="find" or word=="gather" or word=="gathering" or word=="collect" or word=="collecting" or word=="obtain") then acquiring=true end
  end
  local ore,resource,existing=false,false,false
  for i,word in ipairs(words) do
    if PROCESSING[word] or SUPPLIES[word] then existing=true end
    if word=="ore" or word=="ores" then ore=true end
    if MINERALS[word] and not MINERAL_ITEMS[words[i+1] or ""] then resource=true end
  end
  return acquiring and (ore or (resource and not existing))
end

-- A question about how, where or with what to mine is answered by reading;
-- it never starts mining.
local function miningQuestion(chat)
  local text=(chat and chat.text or ""):lower()
  for _,pattern in ipairs({"%f[%a]how%s+do%f[%A]","%f[%a]how%s+does%f[%A]","%f[%a]how%s+to%f[%A]","%f[%a]how%s+can%f[%A]",
      "%f[%a]how%s+should%f[%A]","%f[%a]what%s+y?%s*levels?%f[%A]","%f[%a]what%s+tools?%f[%A]","%f[%a]which%s+tools?%f[%A]",
      "%f[%a]what%s+pickaxes?%f[%A]","%f[%a]which%s+pickaxes?%f[%A]","%f[%a]where%s+[%a']+%s+[%a]+%s+find%f[%A]",
      "%f[%a]where%s+is%f[%A]","%f[%a]where%s+are%f[%A]"}) do
    if text:match(pattern) then return true end
  end
  return false
end

-- Tunneling, digging down or exploring underground is deeper mining than the
-- exposed-ore skill; it stays an explicit capability gap.
local function deepMiningRequested(chat)
  local text=" "..requestText(chat,"mine_ore"):lower():gsub("[^%a]"," ").." "
  for _,word in ipairs({"tunnel","tunnels","tunneling","tunnelling","explore","exploring","exploration"}) do
    if hasWord(text,word) then return true end
  end
  return text:match("%f[%a]strip%s+min")~=nil or text:match("%f[%a]branch%s+min")~=nil or text:match("%f[%a]dig%s+down%f[%A]")~=nil
end

-- Validates mined ore resources or obsidian by real item IDs. Ingots are
-- processed items; unsupported non-ore blocks are not a quarry request.
local function miningArguments(chat,details)
  if miningQuestion(chat) then return "the human asked a question about mining; answer it by reading with status and start no job" end
  if deepMiningRequested(chat) then
    return "tunneling, deep or underground exploration is not offered; mine_ore only takes exposed ore at a known place, so use unsupported_request"
  end
  local entries=type(details)=="table" and type(details.items)=="table" and details.items or {}
  if (type(details)=="table" and (details.malformed or 0)>0) or #entries==0 then
    return "mine_ore needs the mined resource in items with the quantity from the original request",true
  end
  local resources,index={},{}
  for _,entry in ipairs(entries) do
    local raw=type(entry)=="table" and type(entry.item)=="string" and entry.item or ""
    local item=crafting.canonical(raw) or raw:gsub("^minecraft:","")
    local count=type(entry)=="table" and math.tointeger(entry.count) or nil
    if not count or count<1 then return "each mined resource needs a positive count" end
    if item:match("_ingot$") then
      return "mining yields raw drops such as raw_iron, never smelted ingots; return the mined drop item"
    end
    if not mining.kinds[item] or not itemId(item) then
      return "mine_ore only mines ore resources or obsidian, such as raw_iron, coal or diamond; "..crafting.label(item)..
        " is not an ore drop, so use craft_items for cobblestone or unsupported_request otherwise"
    end
    if index[item] then index[item].count=index[item].count+count
    else
      index[item]={item=item,family=mining.kinds[item],count=count}
      resources[#resources+1]=index[item]
    end
  end
  if #resources>crafting.maxOutputs then return "too many ore resources in one request" end
  details.mining=resources
  return nil
end

-- Smelting supplied inputs, crafting items or answering a question does not mine anything. Only
-- cobblestone has a supported gathering path (the bounded surface quarry).
local function miningSubstituted(chat,choice,details)
  if not miningRequested(chat,choice) then return false end
  if choice=="smelt_iron" then return true end
  -- A routed factual question keeps its reading answer; only a request the
  -- route sent to the action stage cannot become one, unless it actually
  -- asks how, where or with what to mine.
  if choice=="status" then return chat.stage=="action" and not miningQuestion(chat) end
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
local function requestedPlace(chat,details,baseSurvey)
  if not chat then return nil end
  if chat.targetError then return nil,nil,chat.targetError end
  if chat.target then return chat.target,"explicit coordinates" end
  local name=type(details)=="table" and type(details.name)=="string" and details.name:match("^%s*(.-)%s*$") or ""
  if name~="" and not deictic(requestText(chat)) then
    name=name:sub(1,128)
    local place,reason
    if type(recallLocation)=="function" then place,reason=recallLocation(name,chat.actor or "",(chat.recipient or "")~="") end
    if type(place)=="table" then return {x=place.x,y=place.y,z=place.z},"remembered place "..tostring(place.key) end
    -- A requested communal survey may use its actual recorded base. This is
    -- an anchor for protected terrain selection, never an exact placement or
    -- a substitute for an ambiguous/unreadable taught place or personal home.
    if baseSurvey and reason=='unknown' then
      local nouns={base=true,home=true,village=true,settlement=true}
      local modifiers={the=true,our=true,shared=true,communal=true,near=true,around=true,beside=true,by=true,at=true}
      local count,known=0,true
      for word in name:lower():gmatch('%w+') do
        if nouns[word] then count=count+1 elseif not modifiers[word] then known=false end
      end
      local home=memory.get('house')
      if known and count==1 and home and type(home.x0)=='number' and type(home.x1)=='number' and
          type(home.z0)=='number' and type(home.z1)=='number' and type(home.floorY)=='number' then
        return {x=(home.x0+home.x1)/2,y=home.floorY+1,z=(home.z0+home.z1)/2},'shared base survey'
      end
    end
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

-- A named site is a reference made by the human, not a coordinate or a
-- nearby building invented from the background settlement context. Explicit
-- coordinates and HERE already have their own captured, server-side target.
local function namedSiteError(chat,choice,details)
  if choice~="mine_ore" and choice~="place_chests" and choice~="build_house" and
      choice~="build_storage" and choice~="build_farm" and choice~="build_pasture" and choice~="build_portal" and choice~="visit_nether" and choice~="build_structure" then return nil end
  if chat.target or chat.targetError or deictic(requestText(chat,choice)) then return nil end
  local name=type(details)=="table" and type(details.name)=="string" and details.name or ""
  if name=="" then return nil end
  local words={}
  for word in requestText(chat,choice):lower():gmatch("%w+") do words[word]=true end
  local generic={the=true,a=true,an=true,place=true,location=true}
  local meaningful=false
  for word in name:lower():gmatch("%w+") do
    if not generic[word] then
      if not words[word] then
        return "the named site is not grounded in the human's request; name must reference the place they actually named, never coordinates or a nearby building from background context"
      end
      if word:find("%a") then meaningful=true end
    end
  end
  if not meaningful then return "name needs the human's named place; explicit coordinates belong only to the target parsed from their actual message" end
  return nil
end

-- A clear declarative fact-save instruction cannot be acknowledged as casual
-- chat without reaching the existing action/tool path. This only corrects the
-- route; it neither selects a memory mutation nor writes anything itself.
local function explicitFactSave(chat)
  local text=(chat and chat.text or ""):lower()
  local first=text:find("%f[%a]remember%s+that%s+") or text:find("%f[%a]note%s+that%s+") or
    text:find("%f[%a]save%s+the%s+fact%s+that%s+")
  if not first then return false end
  local prefix=text:sub(1,first-1)
  if prefix:find('["`\']') then return false end
  local notImperative={i=true,we=true,he=true,she=true,they=true,["do"]=true,did=true,does=true,can=true,could=true,
    would=true,should=true,["not"]=true,never=true,dont=true,cannot=true,cant=true,said=true,says=true,asked=true}
  for word in prefix:gmatch("%a+") do if notImperative[word] then return false end end
  return true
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
      if choice=='build_portal' then return object:match('%f[%a]portal%f[%A]')~=nil end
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
  if miningRequested(chat,"smelt_iron") then
    actions.smelt_iron=nil
    if not miningQuestion(chat) then actions.status=nil end
  end
  -- Let the normal intent model handle unfamiliar gathering paraphrases.
  -- Typed resources/known locations and real execution constrain this action;
  -- a verb whitelist must not hide it from otherwise supported requests.
  for _,build in ipairs({"build_house","build_storage","build_farm","build_portal"}) do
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
  if explicitFactSave(chat) then
    -- The saved object may name a mine, farm or building; it is still a
    -- factual-memory instruction, not physical work on that object.
    for key in pairs(actions) do
      if key~="remember_fact" and key~="unsupported_request" then actions[key]=nil end
    end
  end
  -- Reuse the existing bounded invalid-answer retry to repair arguments for a
  -- semantically validated action. It is still the same original chat/key;
  -- another action must not replace it while its item list is repaired.
  local requiredItems=chat.argumentChoice and actions[chat.argumentChoice]~=nil
  if requiredItems then
    local description=actions[chat.argumentChoice]
    actions={[chat.argumentChoice]=description}
    feedback=feedback.."\nThe selected action is "..chat.argumentChoice..
      ". Repair its missing item IDs and quantities from the original request; items must not be empty."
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
    "Requested construction, repairs or improvements of a particular road use build_road even if its remembered connection is complete; checking and repairing that road is not general maintain_base work. Information-only road questions still use status and do not authorize changes. For build_road, name is the destination ID from Known destinations; use Recent construction for references to the building just made. Leave name empty if ambiguous. "..
    "For set_name, name is explicitly assigned by the human. For choose_name, invent a DIFFERENT name from the current name '"..(me.displayName or me.name).."'. A leading address is not an assigned name. Personal names use 1-16 ASCII letters/digits/underscore. "..
    routineInstructions..
    "A request for quantities of obtainable items means supply those items through crafting and shared storage by default; it need not explicitly say craft. An item request does not request a storage designation or a new building. "..
    "Ordinary item production, including kits, uses craft_items; it requires no learned routine. For craft_items, items MUST contain every requested output as {item=exact Minecraft Java item ID,count=requested quantity}. "..
    "Physical chest placement uses place_chests, not crafting-only delivery. A double chest is two ordinary chest blocks joined side by side; double_chest is not a real inventory item. "..
    "Use 1 only when no quantity was given. Map nicknames to real IDs, such as watch to clock. Preserve all outputs in a multi-item request, including blocks, signs and tools. "..
    "Argument contract AFTER selecting the action: "..
    "For build_structure, items contains exactly its material with count=1; structure gives shape pyramid/platform/wall and width,height,depth. An unspecified stepped pyramid uses 5,3,5; platform uses 3,1,3; wall uses 5,3,1. Preserve explicit dimensions. Other actions use structure=null. "..
    "craft_items: items contains all output IDs/counts. "..
    "place_chests: items MUST contain {item='chest',count=number of regular chest blocks to place}. For one double chest return items=[{item='chest',count=2}]. An empty items array is INVALID for place_chests. "..
    "build_house/build_storage: items contains the explicitly requested structural block ID,count=1, or [] when material was unspecified. This is a shell material, not loose delivered items. "..
    "mine_ore: items MUST contain every requested mined resource as {item=exact raw-drop or resource-block ID,count=positive requested quantity}. An empty items array is INVALID for mine_ore, just as for craft_items and place_chests. Resources include raw_iron, coal, diamond and obsidian. Use a small batch of 8 ONLY when no quantity was given. Never use an ingot as a mined drop. Mining means actual extraction, not obtaining resources already stored. "..
    "Use items=[] only when the selected action has no item arguments under the rules above. The mine_ore, craft_items and place_chests actions require their requested items; building actions retain explicitly requested materials. Never put resources or quantities in name; name carries only the selected action's named argument, such as a place or the other player's name for grant_commands/revoke_commands. "..
    "For mine_ore, place_chests, build_house, build_storage and build_farm, name is the place NAME actually stated by the human (for example mine entrance), not its coordinates, a nearby building, or a destination copied from background context. Preserve that textual reference for the memory lookup. Leave name empty for here, this spot or explicit coordinates. "..
    "Mining, digging or gathering ore gathers it from the world; smelting only processes raw iron already supplied, so smelt_iron or crafting never fulfills a mining request. ",
    actions, "Learned routines available to this speaker: "..table.concat(routines,", ")..
      "\n"..crops.."\nKnown destinations: "..destinations.."\nRecent construction: "..
      tostring((memory.get("recent_construction") or {})[chat.actor or chat.sender] or memory.get("last_public_construction"))..feedback..
      (origin and ("\nEarlier unfinished request from <"..chat.sender..">: "..origin.text.."\nYou asked: "..origin.question..
        "\nLatest reply: <"..chat.sender.."> "..chat.text.."\nInterpret the earlier request as completed or corrected by the latest reply. "..
        "If the latest reply instead asks for a different task, interpret that task.") or ("\nChat: <" .. chat.sender .. "> " .. chat.text)),
    {items=crafting.maxOutputs,name=true,structure=true,requiredItems=requiredItems or false})
end

local function explicitBuildTarget(text,single)
  local number="([+%-]?%d+%.?%d*)"
  local normalized=text:lower():gsub("coordinates?%s*:?%s*","")
  local function numberEnd(last)
    local suffix=normalized:sub(last+1)
    return not suffix:match("^[%w_]") and not suffix:match("^%.%d")
  end
  local badAxis=false
  local function axis(name)
    local first,last,value=normalized:find("%f[%a]"..name.."%f[%A]%s*[:=]?%s*"..number)
    if first and not numberEnd(last) then badAxis=true end
    return value
  end
  local x,y,z=axis("x"),axis("y"),axis("z")
  local a,b
  if badAxis then return nil,"I couldn't read those three coordinates." end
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
  if (a>1 and normalized:sub(a-1,a-1):match("[%w_%.]")) or not numberEnd(b) then
    return nil,"I couldn't read those three coordinates."
  end
  x,y,z=tonumber(x),tonumber(y),tonumber(z)
  if math.abs(x)>30000000 or math.abs(z)>30000000 or y< -63 or y>319 then
    return nil,"Those coordinates are outside the buildable world bounds."
  end
  if single then
    local question="Which single remembered entrance should the road reach? Those coordinates identify more than one point."
    for _,name in ipairs({"x","y","z"}) do
      local first
      for value in normalized:gmatch("%f[%a]"..name.."%f[%A]%s*[:=]?%s*"..number) do
        value=tonumber(value)
        if first and first~=value then return nil,question end
        first=value
      end
    end
    for px,py,pz in normalized:gmatch(number.."[%s,]+"..number.."[%s,]+"..number) do
      if tonumber(px)~=x or tonumber(py)~=y or tonumber(pz)~=z then return nil,question end
    end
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

-- Message keys carry the persisted chat sequence, so ordering survives restarts.
local function messageSequence(chat)
  return chat and tonumber(tostring(chat.key or ""):match("^intent:(%d+)$")) or nil
end

-- A delayed interpretation of a message sent before the human's latest stop
-- must not override that stop. Its request is queued and waits instead.
local function heldByStop(chat)
  local route=memory.get("movement_request")
  -- A delegate's stop cannot outrank the owner's own instruction, even when
  -- the owner's interpretation finishes later. Reuse server-side authority.
  if chat and authority(chat.actor)=="owner" and route and authority(route.actor)~="owner" then return false end
  return mode=="stay" and route~=nil and route.stopSequence~=nil and
    (messageSequence(chat) or math.huge)<route.stopSequence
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
  if heldByStop(chat) then
    say("I'm staying here as you asked; I'll start that earlier request when you ask me to resume work.")
  elseif mode~="idle" and not ownerHoldsMovement() then tasks.cancel(); setMode("idle","preparing the newly requested work") end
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
  local feedback,question
  if chat[counter]>=3 then
    chat.suspended=true
    chat.retryAt=nil
    if not chat.failureNotice then
      -- Invalid model output does not establish that the player omitted an
      -- item or quantity. Keep the original context for a rephrased follow-up.
      question=validation and (chat.sender..(chat.stage=="action" and
        ", I couldn't reliably plan that task. I haven't started it; please rephrase it." or
        ", I couldn't understand that message reliably. Please rephrase it."))
      feedback=question or (chat.sender..", I couldn't get a usable answer from my reasoning service. Your message is saved; please try again later.")
      chat.failureNotice=true
    end
  end
  local chats=memory.get("pending_chats") or {}
  for i,value in ipairs(chats) do if value.key==chat.key then chats[i]=chat; break end end
  memory.set("pending_chats",chats)
  if question then askClarification(chat,question,true,true) end
  if feedback then say(feedback,chat.key) end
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
      if request.id==currentId and (request.status=="done" or request.status=="blocked") then currentId=nil
      elseif request.id==currentId then current=request
      elseif request.status=="queued" or request.status=="working" then queued=queued+1 end
      if request.status=="blocked" then blocked=request end
    end
  end
  local pending,unresolved=0,0
  for _,message in ipairs(memory.get("pending_chats") or {}) do
    if message.key~=chat.key and visible(message) then
      if message.suspended then unresolved=unresolved+1 else pending=pending+1 end
    end
  end
  local chores={farm="tending the wheat farm",harvest_cane="harvesting and storing mature sugar cane",plant_cane="planting sugar cane",
    expand_farm="expanding the wheat farm",wood="gathering wood and replanting trees",replant="replanting trees",
    tools="preparing fresh tools",planks="preparing shared planks",torches="preparing shared torches",fuel="making charcoal",
    finish_charcoal="finishing a charcoal batch",smelt_metals=memory.get("metal_batch") and "processing shared metals" or "checking shared metal supplies",sort_drop_off="sorting the drop-off chest",
    maintain_buildings="checking and repairing our buildings",storage_capacity="adding labeled storage capacity",
    labels="labeling our storage",bulk_store="building the bulk materials store",workshop="working on the workshop",
    storage_shed="working on the storage shed",drop_off="preparing the drop-off chest",stone="gathering stone",
    roads="working on our roads",road_lights="lighting our roads",survival_supplies="replenishing my survival supplies"}
  local parts={}
  if survival.active and survival.phase then parts[1]="I'm "..survival.phase.."."
  elseif mode=="stay" then parts[1]="I'm waiting here."
  elseif mode=="come" or mode=="follow" then parts[1]=mode=="come" and "I'm meeting the player who asked me." or "I'm following the player who asked me."
  elseif current and current.kind=="wood" then
    local phases={starting="preparing your wood request",["checking an axe, saplings and wood storage"]="checking an axe, saplings and space for logs",
      ["finding labeled shared storage"]="finding our labeled shared storage",["storing harvested logs"]="putting the collected logs in Wood storage",
      ["harvesting and replanting trees"]="looking for safe trees to harvest and replant",moving="walking between the wood work and our supplies"}
    parts[1]="I'm "..(phases[job and job.phase] or "working on the trees and their replanting").."."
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
  if unresolved>0 then parts[#parts+1]="I couldn't finish interpreting "..unresolved..(unresolved==1 and " earlier message; it hasn't started." or " earlier messages; they haven't started.") end
  if blocked and blocked~=current then parts[#parts+1]=blocked.notice or ("I haven't finished "..requestLabel(blocked).." yet.") end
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
        if choice=="chat" and explicitFactSave(chat) then
          log("casual route contradicted an explicit fact-save instruction; using the normal action path")
          choice="task"
        end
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
        chat.missingOutputs=chat.argumentChoice and true or nil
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
          rejected=EXTRACTION_REQUIRED
          choice=""
        end
        if choice=="mine_ore" then
          local error,missing
          if explicitFactSave(chat) then error="the human asked to save a fact, not mine a resource; use the memory action"
          else error,missing=miningArguments(chat,details) end
          if missing and miningRequested(chat,choice) then
            chat.argumentChoice,chat.choice,chat.missingOutputs=choice,choice,true
          end
          if error then rejected=error; choice="" end
        end
        local siteError=namedSiteError(chat,choice,details)
        if siteError then rejected=siteError; choice="" end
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
  if choice=='build_portal' or choice=='visit_nether' then
    local target,locationSource,question=requestedPlace(chat,details,true)
    if question then askClarification(chat,question);return end
    if not target then
      local home=memory.get('house')
      if home then target={x=(home.x0+home.x1)/2,y=home.floorY+1,z=(home.z0+home.z1)/2};locationSource='shared base survey' end
    end
    if not target and choice=='visit_nether' then target={x=me.x,y=me.y,z=me.z};locationSource='current observed area' end
    if not target then say('I need an observed base or a stated location before choosing a safe portal site.');return end
    for _,r in ipairs(memory.get('requests') or {}) do
      if r.kind=='portal' and not not r.tripRequested==(choice=='visit_nether') and sameScope(chat,r) and requestActive(r) then
        if not heldByStop(chat) then
          r.retryAt=tick;saveRequest(r)
          if mode~='idle' then tasks.cancel();setMode('idle','continuing the same portal request') end
        end
        say("I'm keeping the existing portal request and its progress.");return
      end
    end
    if enqueueRequest(chat,{kind='portal',tripRequested=choice=='visit_nether' or nil,target={x=target.x,y=target.y,z=target.z},exact=locationSource=='explicit coordinates',
        locationSource=locationSource,source=requestSource(chat)}) then
      say(choice=='visit_nether' and "I'll verify a usable portal, visit the Nether and return." or "I'll check the site and actual shared supplies before building and lighting the portal.")
    end
    return
  end
  if choice=="build_pasture" then
    local target,locationSource,question=requestedPlace(chat,details,true)
    if question then askClarification(chat,question);return end
    if not target then
      local home=memory.get('house')
      if home then target={x=(home.x0+home.x1)/2,y=home.floorY+1,z=(home.z0+home.z1)/2};locationSource='shared base survey' end
    end
    if not target then say('I need an observed base or a stated location before choosing a safe pasture site.');return end
    for _,r in ipairs(memory.get('requests') or {}) do
      if r.kind=='pasture' and requestActive(r) then say("I'm keeping the existing pasture request and its progress.");return end
    end
    if enqueueRequest(chat,{kind='pasture',target={x=target.x,y=target.y,z=target.z},exact=locationSource=='explicit coordinates',
        locationSource=locationSource,source=requestSource(chat)}) then
      say("I'll check a safe site and the shared materials, build the enclosure, and lead suitable cows, sheep and chickens into it.")
    end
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
    say(mining and (chat.sender..", I can gather safely exposed ore at a known mine, but I can't tunnel or explore for new deep ore yet. "..
      "I've kept the part I can't do as a mining request, rather than treating it as smelting.") or
      (chat.sender..", I don't know how to do that yet."))
    return
  end
  if choice=="prepare_survival" then
    if enqueueRequest(chat,{kind="survival",source={key=chat.key,messageKey=chat.messageKey,text=chat.text,at=chat.at}}) then
      say("I'll equip our shared armor and prepare a weapon and food.")
    end
    return
  end
  if choice=="mine_ore" then
    if not chat or type(details)~="table" or type(details.mining)~="table" then log("mining action has no validated request context"); return end
    if chat.targetError then askClarification(chat,chat.targetError); return end
    local target,locationSource,question,discover
    local named=type(details.name)=="string" and details.name~=""
    if chat.target or named or deictic(requestText(chat)) then
      target,locationSource,question=requestedPlace(chat,details)
    else
      target={x=me.x,y=me.y,z=me.z};locationSource="autonomous resource search";discover=true
    end
    if question or not target then askClarification(chat,question or "I couldn't observe the requested mine location."); return end
    local resources=details.mining or {}
    local active=0
    for _,request in ipairs(memory.get("requests") or {}) do if requestActive(request) then active=active+1 end end
    if active+#resources>MAX_ACTIVE_REQUESTS then say("My request queue is full; please let me finish the accepted work first."); return end
    local summary={}
    for _,resource in ipairs(resources) do
      local request={kind="mine_ore",item=resource.item,family=resource.family,count=resource.count,unit=mining.unit(resource.item),
        autoDiscover=discover and mining.unit(resource.item)=='items' or nil,
        target={x=target.x,y=target.y,z=target.z},placeName=named and details.name or
          (discover and 'a safely reached source' or locationSource and locationSource:match("^remembered") and "the remembered mine entrance" or "the requested site"),locationSource=locationSource,
        minedBlocks=0,yield={},stored={},source=requestSource(chat)}
      if not enqueueRequest(chat,request) then return end
      summary[#summary+1]=mineGoal(request)
    end
    say("I'll "..(discover and 'look for a safe resource site' or 'go to the requested place')..", gather "..crafting.join(summary).." with a suitable tool, and store what I collect.")
    return
  end
  if choice=="build_road" then
    local registry=settlement.get()
    local destination=type(details)=="table" and details.name
    local endpoints=settlement.endpoints()
    -- An exact known entrance can fill a missing/unrecognized destination.
    -- Preserve valid typed IDs and reject ambiguous multi-point fallbacks;
    -- never choose a nearby building from an arbitrary distance threshold.
    if chat and chat.targetError then askClarification(chat,chat.targetError); return end
    if chat and chat.target and not endpoints[destination or ""] then
      local point,pointError=explicitBuildTarget(chat.text or "",true)
      if not point and not pointError and chat.continues then point,pointError=explicitBuildTarget(chat.continues.text or "",true) end
      if pointError then askClarification(chat,pointError); return end
      destination=nil
      if point and point.x==chat.target.x and point.y==chat.target.y and point.z==chat.target.z then
        for id,p in pairs(endpoints) do
          if p.x==point.x and p.y==point.y and p.z==point.z then
            if destination then askClarification(chat,"More than one remembered destination has that entrance. Which building or farm do you mean?"); return end
            destination=id
          end
        end
      end
    end
    for _,request in ipairs(memory.get("requests") or {}) do
      local includesRoad=request.kind=="storage_building" or request.kind=="house_building" or request.kind=="farm_building"
      if includesRoad and request.buildingId==destination and request.status~="done" then
        say("That building job already includes its road. I'm continuing it."); return
      end
    end
    if not destination or not endpoints[destination] then askClarification(chat,"Which remembered building or farm should the road reach?"); return end
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.kind=="road" and request.destination==destination and request.status~="done" then
        say("I'm already working on that road; I'll continue the same connection."); return
      end
    end
    if not enqueueRequest(chat,{kind="road",destination=destination,source=requestSource(chat)}) then return end
    say("I'll connect "..(registry.buildings[destination] and registry.buildings[destination].purpose or "the requested farm").." to the existing road network.")
    return
  end
  if choice=='build_structure' then
    local cells,why=goalSkills.geometry(type(details)=='table' and details.structure)
    local outputs,unknown,excessive=crafting.requested(details)
    if not cells or #outputs~=1 or #unknown>0 or #excessive>0 then
      askClarification(chat,why or 'Which single building material and dimensions should the structure use?');return
    end
    local target,location,why=requestedPlace(chat,details)
    if not target then askClarification(chat,why or 'The requested building location could not be observed.');return end
    if enqueueRequest(chat,{kind='structure',structure=details.structure,material=outputs[1].item,target=target,source=requestSource(chat)}) then
      say('I will build the '..details.structure.width..' by '..details.structure.depth..', '..details.structure.height..'-high '..
        crafting.label(outputs[1].item)..' '..details.structure.shape..' using ordinary shared materials.')
    end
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
    if heldByStop(chat) then say("I've kept base upkeep paused while I wait here.");return end
    setMode("idle", "maintaining shared storage and supplies")
    jobs.start("homestead")
    say("I'll tend the existing farms and keep our shared base supplied.")
  elseif choice == "build_house" then
    memory.set("job", "house")
    memory.set("house_tries", nil)
    if heldByStop(chat) then say("I've kept the house work paused while I wait here.");return end
    jobs.start("house")
    say("I'll work on the house and report any actual material or site problem.")
  elseif choice == "build_farm" then
    memory.set("job", "farm")
    if heldByStop(chat) then say("I've kept the farm work paused while I wait here.");return end
    jobs.start("farm")
    say("I'll prepare and plant the farm beside the house.")
  elseif choice == "gather_wood" then
    for _,request in ipairs(memory.get("requests") or {}) do
      if request.kind=="wood" and requestActive(request) and sameScope(request,chat) then
        request.retryAt=tick;saveRequest(request)
        if heldByStop(chat) then
          say("I'm staying here as you asked; I'll continue that wood request when you ask me to resume work.")
          return
        end
        if mode=="stay" or mode=="come" or mode=="follow" then tasks.cancel();setMode("idle","continuing the existing wood request") end
        say("I'll continue the same wood request, keeping its harvested logs and replanting progress.")
        return
      end
    end
    if enqueueRequest(chat,{kind="wood",target=chat and chat.observed or p,source=requestSource(chat)}) then
      say("I'll check shared storage for an axe and replanting supplies before cutting trees.")
    end
  else
    tasks.cancel()
    memory.set("job", nil)
    memory.set("background_job", nil)
    memory.set("active_chore",nil)
    memory.set("movement_blocker",nil)
    memory.set("movement_attempts",nil)
    memory.set("movement_retry",nil)
    memory.set("movement_speaker",speaker)
    memory.set("movement_request",{recipient=chat and chat.recipient,actor=chat and chat.actor,sender=chat and chat.sender,
      stopSequence=choice=="stay" and messageSequence(chat) or nil})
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

-- Settles a request whose executor raised or failed instead of recording an
-- outcome. Its receipts, route and source stay unchanged; it becomes blocked
-- with a bounded cooldown and one plain update on its original route. The
-- detailed error stays in the developer log.
local FAILED_REQUEST_RETRY=1200
local MAX_FAILED_REQUEST_RETRY=6000

local function requestFailed(payload,reason)
  local request=payload and payload.id and loadRequest(payload.id)
  log("request "..tostring(payload and payload.id).." failed during work: "..tostring(reason))
  -- A handled blocked result, owner cancellation or already-persisted failure
  -- must not be overwritten or counted twice if completion is retried.
  if not request or (request.status~="working" and request.status~="queued") then return end
  request.failures=(request.failures or 0)+1
  request.status,request.error,request.blockedAt="blocked","the work stopped unexpectedly",tick
  local receipt=memory.get("__transfer")
  if receipt and receipt.retryAt and receipt.retryAt>tick then
    -- A held transfer receipt already gates all work until it is retried.
    request.retryAt=tick
  else
    request.retryAt=tick+math.min(MAX_FAILED_REQUEST_RETRY,FAILED_REQUEST_RETRY<<math.min(3,request.failures-1))
  end
  local notice="I couldn't continue "..requestLabel(request)..
    ", so I've paused it with its progress kept and will try again shortly."
  local changed=notice~=request.notice
  request.notice=notice
  saveRequest(request)
  if changed and notifyRequester then
    pcall(notifyRequester,request.id,(type(request.sender)=="string" and request.sender..", " or "")..notice)
  end
end

-- Whether a job checkpoint still owns world blocks or an unconfirmed action.
local function ownsWork(record)
  return record.pending~=nil or next(record.temporary or {})~=nil or next(record.excavations or {})~=nil
end

function on_task_done(name, ok, result, payload)
  if name=='request' then pasture.stopHolding() end
  if name=="survival_watch" then return end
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
  if name == "cleanup" then
    -- A failed request's owned blocks are settled; resume the saved base work.
    local background=memory.get("background_job")
    if ok and background and not memory.get("__job") then
      memory.set("background_job",nil); memory.set("__job",background); memory.set("job",background.kind)
    end
    return
  end
  if name == "request" then
    if not ok then requestFailed(payload,result) end
    local failed=not ok and memory.get("__job")
    if failed and failed.kind=="request" and ownsWork(failed) then
      -- Keep the failed checkpoint so cleanup settles its owned blocks before
      -- other work; the saved background resumes after that.
      log("keeping the failed request checkpoint for cleanup")
    else
      local background = memory.get("background_job")
      memory.set("background_job", nil)
      if background then memory.set("__job", background); memory.set("job", background.kind)
      elseif not ok then memory.set("__job", nil) end
    end
  end
  setMode("idle", "")
end

function update()
  if firstUpdate then
    -- Free the unused legacy prompt copy before startup/checkpoint writes.
    local plan=memory.get("homestead_plan")
    if plan and plan.state~=nil then plan.state=nil;memory.set("homestead_plan",plan) end
  end
  survival.poll()
  if firstUpdate then
    firstUpdate = false
    -- Reconsider only unaccepted inputs rejected by a validator that no longer
    -- applies. Other suspended inputs and every accepted deadline stay intact.
    local chats=memory.get("pending_chats") or {}
    local repaired=false
    for _,chat in ipairs(chats) do
      if chat.suspended and chat.validationError==EXTRACTION_REQUIRED and not miningRequested(chat,"craft_items") then
        chat.suspended,chat.invalidAnswers,chat.validationError,chat.failureNotice=nil,nil,nil,nil
        chat.retryAt=tick
        repaired=true
      end
    end
    if repaired then memory.set("pending_chats",chats) end
    pasture.stopHolding()
    if memory.get("job") == "homestead" and mode ~= "idle" then setMode("idle", "maintaining the shared base") end
    local requests = memory.get("requests") or {}
    for _, request in ipairs(requests) do
      if request.status=="done" then request.error,request.notice,request.retryAt,request.blockedAt=nil,nil,nil,nil end
      if request.kind=="smelt_iron" then request.count=nil end
      if request.status=="blocked" and type(request.retryAt)=="number" then
        local originalDelay=math.max(0,request.retryAt-(request.blockedAt or request.retryAt))
        if type(wallClock)=="function" then
          local now=wallClock()
          if request.retryClockTick==request.retryAt and type(request.retryClock)=="number" then
            -- Persisted Unix time survives cold restarts; uptime ticks do not.
            -- Never extend beyond the recorded backoff if the clock moves back.
            local remaining=math.min(originalDelay,math.max(0,(request.retryClock-now)*20))
            request.retryAt=tick+math.ceil(remaining)
          elseif (request.blockedAt or 0)>tick then
            -- Old unclocked data has unknown age. Retain its known interval,
            -- rather than silently replacing a long wait with thirty seconds.
            request.retryAt=tick+originalDelay
          end
          request.retryClock=now+math.max(0,request.retryAt-tick)/20
          request.retryClockTick=request.retryAt
        elseif (request.blockedAt or 0)>tick then request.retryAt=tick+originalDelay end
        if (request.blockedAt or 0)>tick then request.blockedAt=tick end
      else request.retryClock,request.retryClockTick=nil,nil end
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
  local retryChats={}
  for _, chat in ipairs(chats) do
    local received=chat.receivedAt or chat.at
    if received>tick then received=tick; chat.receivedAt=tick; changed=true end
    if not chat.suspended and ((chat.retryAt and chat.retryAt<=tick) or (not chat.retryAt and (chat.at>tick or tick-chat.at>=600))) then
      retryChats[#retryChats+1]=chat
      chat.at, changed = tick, true
      chat.retryAt=nil
    end
  end
  if changed then memory.set("pending_chats", chats) end
  for _,chat in ipairs(retryChats) do classifyChat(chat) end
  local transfer=memory.get("__transfer")
  local canWork=not transfer or not transfer.retryAt or transfer.retryAt<=tick
  parkUnauthorizedRequests()
  local nextRequest=not tasks.current() and mode=="idle" and (checkpointRequest() or readyRequest())
  if canWork and tasks.interrupted() then
    if tasks.current()=="request" then
      -- A request pausing for another keeps its own receipts in the request
      -- record and the saved background work in background_job. Its checkpoint
      -- stays current so the next job settles its owned blocks first.
      local job=memory.get("__job")
      local paused=job and job.payload and loadRequest(job.payload.id)
      if paused and paused.status=="working" then paused.status="queued"; saveRequest(paused) end
      log("pausing request "..tostring(paused and paused.id).." at a safe checkpoint for a higher-priority request")
      tasks.cancel()
    else
      jobs.suspend()
    end
    local request = readyRequest()
    if request then memory.set("active_chore",nil); jobs.start("request", {id = request.id}) end
  elseif canWork and nextRequest then
    local background = memory.get("__job")
    if background and (background.kind=="homestead" or background.kind=="wood" or background.kind=="house" or background.kind=="farm") then memory.set("background_job", background) end
    memory.set("active_chore",nil)
    jobs.start("request", {id = nextRequest.id})
  end
  if canWork and not tasks.current() then
    local movingPlayer=(mode=="come" or mode=="follow") and findPlayer(memory.get("movement_speaker") or speaker)
    local approaching=movingPlayer and (distanceTo(movingPlayer.x,movingPlayer.z)>3 or math.abs(me.y-movingPlayer.y)>1.2)
    if not approaching and not memory.get("__job") and (survival.threat(survival.view) or survival.needsCare()) then
      jobs.start("survival_watch")
    elseif memory.get("__job") and (not memory.get("job") or memory.get("__job").kind=="request") and not memory.get("cleanup_blocked") then
      jobs.start("cleanup")
    elseif mode == "idle" and not goalSkills.portalTripPending() then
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
