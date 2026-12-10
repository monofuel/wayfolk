-- Wayfolk reflexive Lua policy (~165 lines).
-- All heavy survival mechanics live in Nim (`bot.*`).
-- Edit this file live while Minecraft runs; it hot-reloads in under a second.

local ACTIONS = {
  harvest_trees = "Chop nearby natural trees (never player buildings), pick up logs/saplings, replant if carrying saplings, and drop logs in an ordinary nearby chest if one exists (no chest registration or permissions needed). Optional: count, name (log species), destination (chest label).",
  build_building = "Construct a survival building on a flat open spot avoiding existing buildings, trees, and water (pulling from ordinary chests, crafting, or harvesting trees if short). Set building to house, crafting_building, storage_building, enchanting_building, nether_portal, nether_bunker, or pasture. Optional x, y, z.",
  craft_item = "Craft requested Minecraft items (pulling ingredients from ordinary nearby chests, using coal or charcoal for torches, and crafting planks/sticks/crafting table as needed, then bringing it to the player). Set items to [{item, count}].",
  smelt_item = "Smelt items in a nearby furnace in the background (e.g. charcoal, iron_ingot, glass, cooked_beef), pulling materials/fuel from ordinary chests or harvesting trees for charcoal, and collecting output periodically. Set items to [{item, count}] or name + count.",
  mine_resource = "Safely mine stone, cobblestone, coal, iron, copper, gold, diamond, lapis, redstone, obsidian, sand, or dirt (digging a safe lit staircase and branch mine down to ore depth if none is exposed on the surface, avoiding lava, water, and player buildings). Set items to [{item, count}, ...] or name + count.",
  tend_crops = "Harvest nearby mature wheat, carrots, potatoes, or beetroots, replant immediately, store extras in an ordinary chest, and keep checking the farm periodically.",
  enchant_gear = "Get enchanted gear: locate or craft/place an enchanting table + optional bookshelves, pull lapis lazuli and iron/diamond tools or armor from ordinary chests (or craft them), enchant using real XP and lapis, and equip armor or deliver a requested item. Set name or items[1].item to gear, armor, tools, or a specific item like iron_pickaxe.",
  light_portal = "Light or relight a nearby Nether portal frame with flint_and_steel (auto-finds the nearest obsidian portal frame, or uses optional x, y, z).",
  visit_nether = "Travel through a nearby lit Nether portal into the Nether, step out onto safe ground, and return through the portal to the overworld.",
  breed_animals = "Feed and breed nearby cows, sheep, or chickens (respecting population bounds and preserving named/leashed pets), shear sheep if carrying shears, and store supplies in chests. Optional name (cow, sheep, chicken).",
  herd_animals = "Lure nearby cows, sheep, or chickens into a pasture using wheat or seeds. Optional x, y, z and name (species).",
  build_road = "Build a connecting road from your current position (or x, z) to a destination coordinate using cobblestone or shovel paths while avoiding buildings and crops. Set x, z.",
  build_farm = "Build a 5x5 irrigated survival crop farm plot (tilling farmland with a hoe and planting seeds). Optional x, y, z.",
  base_upkeep = "Run a batched base upkeep pass: label unlabeled category chests with signs (preserving existing player signs), expand full storage chests, and replenish low tool stock.",
  trade_villager = "Find a nearby adult villager, inspect their shop offers, and execute legitimate survival trades for requested or useful settlement supplies. Optional name (desired item) and count.",
  go_fishing = "Get or craft a fishing rod, stand on shore by open water, cast and reel bites using survival mechanics, and store caught fish in an ordinary chest. Optional count.",
  sail_boat = "Place and board a wooden boat to travel across water toward (x, z) and dismount safely on shore. Set x, z.",
  defend = "Defend against nearby hostile mobs (equipping armor/weapons/shield, kiting creepers away from structures, fighting manageable threats, or retreating safely).",
  recover_death = "Return to your last death site (when keepInventory is off) to pick up dropped gear, re-equip armor, and resume work.",
  sleep_bed = "Find a nearby Overworld bed and sleep at dusk or during thunderstorms (or set your bed respawn point in daytime). Never uses beds in the Nether or End.",
  scout_nether = "Scout the Nether for Nether Fortress bricks while safely sneak-bridging cobblestone over gaps and lava. Optional x (dirX), z (dirZ), count (steps).",
  barter_piglins = "Equip gold armor, approach a neutral adult Piglin (avoiding Piglin Brutes), toss gold ingots, and collect Ender Pearls, Fire Resistance potions, and barter drops. Optional count.",
  hunt_blazes = "Drink a Fire Resistance potion if carried, equip shield/bow/armor, hunt nearby Blazes in a Nether Fortress, and collect blaze rods. Optional count.",
  hunt_endermen = "Equip armor/weapon and hunt nearby Endermen to collect Ender Pearls. Optional count.",
  open_end_portal = "In a Stronghold portal room, break the Silverfish spawner and fill empty End Portal frames with Eyes of Ender; outdoors, throw two Eyes of Ender to triangulate the Stronghold.",
  eat_food = "Eat the best carried safe food item (or optional golden_apple) to restore hunger and health.",
  tidy_base = "Scan around the base and neatly fill stray 1-2 block surface pits with dirt or cobblestone while protecting buildings, crops, water, and mines. Optional count (radius).",
  village_road = "Locate the nearest Overworld village (or use optional x, z) and build a lit connecting road with cobblestone bridges across water.",
  upgrade_netherite = "Upgrade diamond armor or a tool to Netherite at a nearby Smithing Table using a template and netherite ingot (preserving all enchantments). Optional name (item).",
  follow = "Follow the requesting player continuously until asked to stop.",
  come = "Walk over to the requesting player once and wait.",
  stay = "Stop the current task and wait where you are.",
  cancel_all = "Stop the current task, clear all queued tasks, and cancel background watches.",
  choose_name = "Pick a new Minecraft name for yourself (supply the new name in name).",
  set_name = "Change your Minecraft name to the exact name requested (supply it in name).",
  grant_access = "Owner-only: allow another player (supply their Minecraft name in name) to give you tasks and pair voice with you.",
  revoke_access = "Owner-only: revoke another player's delegated access to give you tasks (supply their Minecraft name in name).",
  run_lua = "Run a short Lua snippet against the bot.* API and sandbox globals (me.x/y/z, inventory, blocks, memory). Call lookup_minecraft_fact('lua-api') first if unsure of exact signatures (note: coordinates x, y, z come before item names, e.g. bot.place_block(x, y, z, item)). Put Lua in code.",
  set_lua_policy = "Replace this bot's reflexive policy.lua defining update() and on_* callbacks (call lookup_minecraft_fact('policy callbacks') for exact signatures). Put Lua in code."
}

local pending = memory.get("pending_chats") or {}
local survivalTick = -999
local sleepRetryTick = -999
local eatRetryTick = -999
local lastSpeaker = nil
local actionInFlight = false
local deferredDone = nil

local function savePending()
  memory.set("pending_chats", pending)
end

local function speakTaskUpdate(message)
  if not message or message == "" then return end
  if lastSpeaker and lastSpeaker.name and lastSpeaker.name ~= "" then
    local name = me.displayName or me.name
    local hint = string.format(
      "You are %s chatting casually with %s in Minecraft. Rephrase the task update below as one short, natural, friendly sentence from a teammate (no raw item underscores; if the update mentions block coordinates or a facing direction for a building, include the coordinates and do not say 'right here' unless you are standing right next to %s).",
      name, lastSpeaker.name, lastSpeaker.name
    )
    reply(hint, "Task update to share with " .. lastSpeaker.name .. ": " .. message, true, false)
  else
    say(message)
  end
end

local function findPlayer(name)
  for _, p in ipairs(players or {}) do
    if p.name == name then return p end
  end
  return nil
end

local function findPendingTurn(turnKey)
  if not turnKey then return nil end
  local intentKey = turnKey:gsub("^agent:", "intent:")
  for i = #pending, 1, -1 do
    if pending[i].key == intentKey then return pending[i] end
  end
  return nil
end

function on_chat(senderId, sender, text, key, recipient, actor)
  local auth = ownership.authority()
  if auth == "none" then
    say("I'm assigned to " .. tostring(ownership.owner() or "someone else") .. " right now.")
    return
  end
  lastSpeaker = { id = senderId, name = sender, recipient = recipient or "", actor = actor or "" }
  local intentKey = "intent:" .. key
  local agentKey = "agent:" .. key
  local p = findPlayer(sender)
  local observed = p and { x = p.x, y = p.y, z = p.z } or nil
  pending[#pending + 1] = {
    key = intentKey,
    messageKey = key,
    senderId = senderId,
    sender = sender,
    text = text,
    recipient = recipient or "",
    actor = actor or "",
    observed = observed,
    at = tick
  }
  while #pending > 8 do table.remove(pending, 1) end
  savePending()

  local task = bot.task()
  local jobs = bot.jobs() or {}
  local queued = bot.queued() or {}
  local jobSummary = ""
  if #jobs > 0 then
    local parts = {}
    for _, j in ipairs(jobs) do
      if j.kind == "crop_tend" then
        parts[#parts + 1] = "watching crops nearby"
      else
        parts[#parts + 1] = string.format("%s (%d/%d collected at %d,%d,%d)",
          j.output or j.kind, j.collected or 0, j.loaded or 0, j.x or 0, j.y or 0, j.z or 0)
      end
    end
    jobSummary = jobSummary .. " Active background jobs: " .. table.concat(parts, "; ") .. "."
  end
  if #queued > 0 then
    local qparts = {}
    for _, q in ipairs(queued) do qparts[#qparts + 1] = q.summary end
    jobSummary = jobSummary .. " Queued next: " .. table.concat(qparts, " -> ") .. "."
  end
  local hint = string.format(
    "You are %s talking to player %s. Your position is (%.1f, %.1f, %.1f). Current task: %s (%s).%s " ..
    "Ordinary Minecraft chests work without permissions. When you start a task, tell %s you are starting on it—do not say it is already finished. " ..
    "If %s asks for multiple tasks in order (for example mining then tending crops), call game_action once for each task in order—extra tasks queue automatically.",
    me.displayName or me.name, sender, me.x or 0, me.y or 0, me.z or 0,
    task.kind or "none", task.status or "idle", jobSummary, sender, sender
  )
  if not agentTurn(agentKey, intentKey, hint, ACTIONS) then
    reply(hint, text, true, false)
  end
end

function on_agent_action(turnKey, choice, args)
  args = args or {}
  local turn = findPendingTurn(turnKey)
  local speakerName = (turn and turn.sender) or (lastSpeaker and lastSpeaker.name) or ""
  if turn then
    lastSpeaker = { id = turn.senderId, name = turn.sender, recipient = turn.recipient or "", actor = turn.actor or "" }
  end
  local curTask = bot.task()
  local busy = curTask and curTask.active and curTask.kind ~= "tkFollow" and curTask.kind ~= "tkNone"

  if choice == "harvest_trees" then
    local count = args.count or (args.items and args.items[1] and args.items[1].count) or 8
    local species = (args.items and args.items[1] and args.items[1].item) or args.name or ""
    if species == "logs" or species == "wood" or species == "tree" or species == "trees" then
      species = ""
    end
    local chest = args.destination or ""
    if busy then
      bot.queue({ action = "harvest_trees", count = count, species = species, chest = chest }, "chop " .. tostring(count) .. " logs")
      say("I'll finish what I'm doing first, then go chop " .. tostring(count) .. " logs.")
    else
      bot.harvest_trees(count, species, chest)
      actionInFlight = true
      deferredDone = nil
      say("Heading out now to chop about " .. tostring(count) .. " logs.")
    end
  elseif choice == "build_building" then
    local kind = args.building or args.name or "house"
    local label = kind:gsub("_", " ")
    if busy then
      local payload = { action = "build_building", building = kind, anchor_player = speakerName }
      if args.x and args.y and args.z then payload.x, payload.y, payload.z = args.x, args.y, args.z end
      bot.queue(payload, "build a " .. label)
      say("Added building a " .. label .. " to my queue right after this.")
    else
      if args.x and args.y and args.z then
        bot.build(kind, args.x, args.y, args.z)
      else
        bot.build(kind, speakerName)
      end
      actionInFlight = true
      deferredDone = nil
      local sp = findPlayer(speakerName)
      if sp and not (args.x and args.y and args.z) then
        local dx, dz = sp.x - me.x, sp.z - me.z
        if dx * dx + dz * dz > 100 then
          say("Heading over to your spot to build the " .. label .. ".")
        else
          say("Starting on the " .. label .. " near you now.")
        end
      else
        say("Starting on the " .. label .. " now.")
      end
    end
  elseif choice == "craft_item" then
    local entry = args.items and args.items[1]
    local item = (entry and entry.item) or args.name or ""
    local count = (entry and entry.count) or args.count or 1
    if item == "" then
      say("Which item do you want me to craft?")
    elseif busy then
      bot.queue({ action = "craft_item", item = item, count = count, deliver_to = speakerName }, "craft " .. tostring(count) .. " " .. item:gsub("_", " "))
      say("Queued up crafting " .. tostring(count) .. " " .. item:gsub("_", " ") .. " right after I finish this.")
    else
      bot.craft(item, count, speakerName)
      actionInFlight = true
      deferredDone = nil
      say("On it, going to craft " .. tostring(count) .. " " .. item:gsub("_", " ") .. " and bring it over.")
    end
  elseif choice == "smelt_item" then
    local entry = args.items and args.items[1]
    local item = (entry and entry.item) or args.name or "charcoal"
    local count = (entry and entry.count) or args.count or 8
    if busy then
      bot.queue({ action = "smelt_item", item = item, count = count }, "smelt " .. tostring(count) .. " " .. item:gsub("_", " "))
      say("Queued up smelting " .. tostring(count) .. " " .. item:gsub("_", " ") .. " right after this.")
    else
      bot.smelt(item, count)
      actionInFlight = true
      deferredDone = nil
      say("On it, heading over to smelt " .. tostring(count) .. " " .. item:gsub("_", " ") .. ".")
    end
  elseif choice == "mine_resource" then
    local list = (args.items and #args.items > 0) and args.items or { { item = args.name or "cobblestone", count = args.count or 12 } }
    local started, queuedNames = nil, {}
    for idx, entry in ipairs(list) do
      local item = entry.item or "cobblestone"
      local defCount = (item:find("diamond") and 4) or (item:find("iron") and 8) or 16
      local count = entry.count or args.count or defCount
      if busy or started ~= nil then
        bot.queue({ action = "mine_resource", item = item, count = count }, "mine " .. tostring(count) .. " " .. item:gsub("_", " "))
        queuedNames[#queuedNames + 1] = tostring(count) .. " " .. item:gsub("_", " ")
      else
        bot.mine_resource(item, count)
        actionInFlight = true
        deferredDone = nil
        started = tostring(count) .. " " .. item:gsub("_", " ")
      end
    end
    if started and #queuedNames > 0 then
      say("Heading out to mine " .. started .. ", and I've queued " .. table.concat(queuedNames, ", ") .. " right after.")
    elseif started then
      say("Heading out to mine " .. started .. ".")
    elseif #queuedNames > 0 then
      say("Queued up mining " .. table.concat(queuedNames, ", ") .. " next.")
    end
  elseif choice == "tend_crops" then
    if busy then
      bot.queue({ action = "tend_crops" }, "tend the crops")
      say("I'll check and harvest the crops right after I finish this.")
    else
      bot.tend_crops()
      actionInFlight = true
      deferredDone = nil
      say("Heading over to check on the crops now.")
    end
  elseif choice == "enchant_gear" then
    local entry = args.items and args.items[1]
    local target = (entry and entry.item) or args.name or "gear"
    local deliver = ""
    if target ~= "gear" and target ~= "armor" and target ~= "tools" then
      deliver = speakerName
    end
    if busy then
      bot.queue({ action = "enchant_gear", item = target, deliver_to = deliver }, "enchant " .. target:gsub("_", " "))
      say("Queued up enchanting " .. target:gsub("_", " ") .. " right after I finish this.")
    else
      bot.enchant_gear(target, deliver)
      actionInFlight = true
      deferredDone = nil
      say("On it, getting the enchanting setup and " .. target:gsub("_", " ") .. " ready.")
    end
  elseif choice == "light_portal" then
    if args.x and args.y and args.z then
      bot.light_portal(args.x, args.y, args.z)
    else
      bot.light_portal()
    end
    actionInFlight = true
    deferredDone = nil
    say("Heading over to light the Nether portal.")
  elseif choice == "visit_nether" then
    if busy then
      bot.queue({ action = "visit_nether" }, "visit the Nether and return")
      say("I'll make a quick trip through the Nether portal right after I finish this.")
    else
      bot.visit_nether()
      actionInFlight = true
      deferredDone = nil
      say("Heading through the Nether portal—I'll be right back.")
    end
  elseif choice == "breed_animals" then
    local species = args.name or ""
    if busy then
      bot.queue({ action = "breed_animals", species = species }, "tend the livestock")
      say("I'll check and breed the farm animals right after I finish this.")
    else
      bot.breed_animals(species)
      actionInFlight = true
      deferredDone = nil
      say("Heading over to feed and care for the animals.")
    end
  elseif choice == "herd_animals" then
    local species = args.name or ""
    local hx, hy, hz = args.x or math.floor(me.x), args.y or math.floor(me.y), args.z or math.floor(me.z)
    if busy then
      bot.queue({ action = "herd_animals", x = hx, y = hy, z = hz, species = species }, "herd animals into pasture")
      say("I'll guide the animals into the pasture right after this.")
    else
      bot.herd_animals(hx, hy, hz, species)
      actionInFlight = true
      deferredDone = nil
      say("Grabbing feed to lure the animals into the pasture.")
    end
  elseif choice == "build_road" then
    local x1, z1 = math.floor(me.x), math.floor(me.z)
    local x2, z2 = args.x or (x1 + 10), args.z or z1
    if busy then
      bot.queue({ action = "build_road", x1 = x1, z1 = z1, x2 = x2, z2 = z2 }, "build a connecting road")
      say("I'll build the connecting road right after I finish this.")
    else
      bot.build_road(x1, z1, x2, z2)
      actionInFlight = true
      deferredDone = nil
      say("Heading out to lay the connecting road.")
    end
  elseif choice == "build_farm" then
    local fx, fy, fz = args.x or math.floor(me.x), args.y or math.floor(me.y), args.z or math.floor(me.z)
    if busy then
      bot.queue({ action = "build_farm", x = fx, y = fy, z = fz }, "build a farm plot")
      say("I'll build the farm plot right after I finish this.")
    else
      bot.build_farm(fx, fy, fz)
      actionInFlight = true
      deferredDone = nil
      say("Starting on the farm plot now.")
    end
  elseif choice == "base_upkeep" then
    if busy then
      bot.queue({ action = "base_upkeep" }, "do base upkeep")
      say("I'll run a base upkeep pass right after I finish this.")
    else
      bot.base_upkeep()
      actionInFlight = true
      deferredDone = nil
      say("Checking over the base chests, labels, and tools now.")
    end
  elseif choice == "trade_villager" then
    local entry = args.items and args.items[1]
    local item = (entry and entry.item) or args.name or ""
    local count = (entry and entry.count) or args.count or 1
    if busy then
      bot.queue({ action = "trade_villager", item = item, count = count }, "trade with villager")
      say("I'll go trade with the villagers right after I finish this.")
    else
      bot.trade_villager(item, count)
      actionInFlight = true
      deferredDone = nil
      say("Heading over to check the villager's trades.")
    end
  elseif choice == "go_fishing" then
    local count = args.count or 3
    if busy then
      bot.queue({ action = "go_fishing", count = count }, "go fishing")
      say("I'll head out to fish right after I finish this.")
    else
      bot.go_fishing(count)
      actionInFlight = true
      deferredDone = nil
      say("Grabbing a rod and heading to the water to fish.")
    end
  elseif choice == "sail_boat" then
    local dx, dz = args.x or (me.x + 12), args.z or me.z
    if busy then
      bot.queue({ action = "sail_boat", x = dx, z = dz }, "sail boat across water")
      say("I'll take a boat across the water right after this.")
    else
      bot.sail_boat(dx, dz)
      actionInFlight = true
      deferredDone = nil
      say("Taking a boat across the water toward " .. tostring(math.floor(dx)) .. ", " .. tostring(math.floor(dz)) .. ".")
    end
  elseif choice == "defend" then
    bot.defend()
    actionInFlight = true
    deferredDone = nil
    say("Handling the hostile mobs nearby.")
  elseif choice == "recover_death" then
    bot.recover_death()
    actionInFlight = true
    deferredDone = nil
    say("Heading back to recover my dropped gear.")
  elseif choice == "sleep_bed" then
    bot.sleep_bed()
    actionInFlight = true
    deferredDone = nil
    say("Heading to a nearby bed to rest.")
  elseif choice == "scout_nether" then
    bot.scout_nether(args.x or 1, args.z or 0, args.count or 8)
    actionInFlight = true
    deferredDone = nil
    say("Scouting the Nether and bridging safely ahead.")
  elseif choice == "barter_piglins" then
    bot.barter_piglins(args.count or 4)
    actionInFlight = true
    deferredDone = nil
    say("Putting on gold armor and heading to barter with Piglins.")
  elseif choice == "hunt_blazes" then
    bot.hunt_blazes(args.count or 6)
    actionInFlight = true
    deferredDone = nil
    say("Gearing up to hunt Blazes for blaze rods.")
  elseif choice == "hunt_endermen" then
    bot.hunt_endermen(args.count or 12)
    actionInFlight = true
    deferredDone = nil
    say("Hunting Endermen for ender pearls.")
  elseif choice == "open_end_portal" then
    bot.open_end_portal()
    actionInFlight = true
    deferredDone = nil
    say("Checking for End Portal frames or triangulating the Stronghold.")
  elseif choice == "eat_food" then
    bot.eat_food(args.name or "")
    actionInFlight = true
    deferredDone = nil
    say("Grabbing a quick bite to eat.")
  elseif choice == "tidy_base" then
    local radius = args.count or 12
    if busy then
      bot.queue({ action = "tidy_base", radius = radius }, "tidy base and fill stray holes")
      say("I'll tidy up the stray surface holes around base right after this.")
    else
      bot.tidy_base(radius)
      actionInFlight = true
      deferredDone = nil
      say("Scanning around base to fill in stray surface pits safely.")
    end
  elseif choice == "village_road" then
    if busy then
      local payload = { action = "village_road" }
      if args.x and args.z then payload.x, payload.z = args.x, args.z end
      bot.queue(payload, "build road to nearest village")
      say("I'll build the road to the nearest village right after this.")
    else
      if args.x and args.z then
        bot.village_road(args.x, args.z)
      else
        bot.village_road()
      end
      actionInFlight = true
      deferredDone = nil
      say("Locating the nearest village and laying a connecting road.")
    end
  elseif choice == "upgrade_netherite" then
    local target = (args.items and args.items[1] and args.items[1].item) or args.name or ""
    if busy then
      bot.queue({ action = "upgrade_netherite", item = target }, "upgrade gear to netherite")
      say("I'll upgrade that diamond gear to Netherite right after this.")
    else
      bot.upgrade_netherite(target)
      actionInFlight = true
      deferredDone = nil
      say("Heading to the Smithing Table to upgrade gear to Netherite.")
    end
  elseif choice == "follow" then
    local target = (args.name and args.name ~= "" and args.name) or speakerName
    if target ~= "" then
      bot.follow(target)
      say("Following you, " .. target .. ".")
    else
      say("I don't see who to follow.")
    end
  elseif choice == "come" then
    local target = (args.name and args.name ~= "" and args.name) or speakerName
    local p = findPlayer(target)
    if p then
      bot.goto_pos(p.x, p.y, p.z, 2.0)
      say("On my way.")
    else
      say("I can't see you nearby right now.")
    end
  elseif choice == "stay" then
    bot.stop()
    say("Okay, stopping here.")
  elseif choice == "cancel_all" then
    bot.cancel_all()
    say("Stopped everything and cleared my queue.")
  elseif choice == "choose_name" or choice == "set_name" then
    local newName = args.name or ""
    if newName ~= "" then
      query.chooseName(newName)
      say("I'll go by " .. newName .. " now.")
    else
      say("What name should I use?")
    end
  elseif choice == "grant_access" or choice == "revoke_access" then
    local target = args.name or ""
    if target == "" then
      say("Which player did you want to update access for?")
    else
      local action = (choice == "grant_access") and "grant" or "revoke"
      local ok, msg = ownership.change(action, target)
      if msg and msg ~= "" then say(msg)
      elseif ok then say("Saving that access update for " .. target .. ".")
      else say("Couldn't update access for " .. target .. ".") end
    end
  else
    say("I'm not sure how to do " .. tostring(choice) .. " yet.")
  end
end

function on_agent_reply(turnKey, replyObj)
  local intentKey = turnKey:gsub("^agent:", "intent:")
  for i = #pending, 1, -1 do
    if pending[i].key == intentKey then table.remove(pending, i) end
  end
  savePending()
  local earlyDone = deferredDone
  actionInFlight = false
  deferredDone = nil
  if earlyDone and earlyDone ~= "" then
    -- Task finished or hit a missing-material check before the start reply returned;
    -- share the real result naturally instead of a stale "on it" message.
    speakTaskUpdate(earlyDone)
  elseif replyObj and replyObj.text and replyObj.text ~= "" then
    say(replyObj.text)
  end
end

function on_task_done(kind, ok, message)
  if not message or message == "" then return end
  if actionInFlight then
    deferredDone = message
  else
    speakTaskUpdate(message)
  end
end

function on_damage(amount)
  -- Simple 20 Hz reflex: hop and back away slightly when hurt.
  if me.onGround then jump() end
  move(-0.8, 0)
end

function on_query(id, reply)
  if type(reply) ~= "table" then return end
  local curTask = bot.task()
  local idle = not curTask or not curTask.active or curTask.kind == "tkNone"
  if reply.lastDeath and idle then
    bot.recover_death()
    return
  end
  if reply.food ~= nil and (tick - eatRetryTick >= 40) then
    local hp = reply.health or 20
    local food = reply.food or 20
    if hp <= 10 and (bot.count("golden_apple") > 0 or bot.count("enchanted_golden_apple") > 0) then
      eatRetryTick = tick
      query.eatFood("golden_apple")
    elseif food <= 16 or (hp < 16 and food < 20) then
      eatRetryTick = tick
      query.eatFood("")
    end
  end
  if reply.hostiles and type(reply.hostiles) == "table" and idle then
    for _, h in ipairs(reply.hostiles) do
      local trig = (h.type == "creeper") and 10.0 or 7.5
      if h.attackable and (h.distance or 99) <= trig then
        bot.defend()
        return
      end
    end
  end
  if idle and reply.canSleepNow and not reply.isSleeping and (tick - sleepRetryTick >= 400) then
    sleepRetryTick = tick
    bot.sleep_bed()
    return
  end
end

function update()
  -- Periodic survival observation for health/food, hostile awareness, and death recovery.
  if tick - survivalTick >= 40 then
    survivalTick = tick
    query.survival()
  end
end
