-- Thin Client Autopilot policy sharing the exact same Nim `bot.*` engine as server companions.
-- Instant manual takeover (F8) pauses/stops the active Nim task immediately.

local active = false
local goalTurn = nil
local survivalTick = -999

local function current() return memory.get("autopilot") end
local function save(r) memory.set("autopilot", r) end

local function phase(r, state, detail)
  r.phase = state
  r.detail = detail
  save(r)
end

local PILOT_ACTIONS = {
  harvest_trees = "Chop nearby natural trees, pick up logs/saplings, replant, and deposit in an ordinary chest. Optional: count, name (log species), destination (chest label).",
  build_building = "Construct a survival building on open ground (house, crafting_building, storage_building, enchanting_building, nether_portal, or pasture). Optional x, y, z.",
  craft_item = "Craft requested Minecraft items (pulling ingredients from ordinary chests and crafting planks/sticks/table as needed). Set items to [{item, count}] or name + count.",
  smelt_item = "Smelt items in a nearby furnace (e.g. charcoal, iron_ingot, glass, cooked_beef). Set items to [{item, count}] or name + count.",
  mine_resource = "Safely mine stone, cobblestone, coal, iron, copper, gold, diamond, lapis, redstone, obsidian, sand, or dirt. Set items to [{item, count}, ...] or name + count.",
  tend_crops = "Harvest nearby mature wheat, carrots, potatoes, or beetroots, replant immediately, and store extras in an ordinary chest.",
  enchant_gear = "Locate or craft/place an enchanting table + bookshelves, pull lapis and iron/diamond gear, and enchant using real XP and lapis. Set name to gear, armor, tools, or an item.",
  light_portal = "Light or relight a nearby Nether portal frame with flint_and_steel. Optional x, y, z.",
  visit_nether = "Travel through a nearby lit Nether portal, step out onto safe ground, and return to the overworld.",
  breed_animals = "Feed and breed nearby cows, sheep, or chickens below the population cap (preserving pets) and shear sheep if carrying shears. Optional name (species).",
  herd_animals = "Lure nearby cows, sheep, or chickens into a pasture using wheat or seeds. Optional x, y, z and name (species).",
  build_road = "Build a connecting road toward (x, z) using cobblestone or shovel paths while avoiding buildings and crops.",
  build_farm = "Build a proper 9x9 irrigated, lit survival crop farm plot (up to 80 hydrated tiles around center water, auto-digging/watering center, gathering wild grass seeds, and placing perimeter torches). Optional x, y, z.",
  base_upkeep = "Run a batched base upkeep pass: label unlabeled category chests with signs, expand full storage chests, and replenish low tool stock.",
  trade_villager = "Inspect a nearby adult villager's offers and complete legitimate survival trades. Optional name (item) and count.",
  go_fishing = "Get or craft a fishing rod, cast in open water, reel bites, and store caught fish in an ordinary chest. Optional count.",
  sail_boat = "Place and board a wooden boat to travel across water toward (x, z) and dismount safely on shore.",
  defend = "Defend against nearby hostile mobs or tactically retreat when low on health or outnumbered.",
  recover_death = "Return to your last death site (when keepInventory is off) to pick up dropped gear and re-equip armor.",
  sleep_bed = "Find a nearby Overworld bed and sleep at dusk or during thunderstorms (never in Nether or End).",
  walk = "Walk to the pointed block or to explicit (x, y, z) coordinates.",
  cancel_all = "Stop the current task, clear all queued tasks, and cancel background watches."
}

local function submitGoal(r)
  local context = "Carried items: "
  for _, s in ipairs(inventory or {}) do
    context = context .. s.count .. " " .. s.item .. "; "
  end
  local notes = memory.get("autopilot_notes") or {}
  if #notes > 0 then
    context = context .. "Player notes: " .. table.concat(notes, " | ") .. "; "
  end
  r.key = "agent:pilot:" .. r.id
  phase(r, "planning", "Interpreting your goal...")
  if type(decide) == "function" then
    if decide(r.key) then goalTurn = r.key end
  elseif pilotGoal(r.key, r.goal, context, PILOT_ACTIONS) then
    goalTurn = r.key
  else
    phase(r, "blocked", "Model queue could not accept this goal.")
  end
end

function autopilotControl(command, payload)
  if command == "remember" then
    local notes = memory.get("autopilot_notes") or {}
    if #payload == 0 or #payload > 300 or #notes >= 20 then
      return "Use up to 20 notes of 300 characters each."
    end
    notes[#notes + 1] = payload
    memory.set("autopilot_notes", notes)
    return "ok"
  elseif command == "forget" then
    local notes = memory.get("autopilot_notes") or {}
    local n = tonumber(payload)
    if n and n >= 1 and n <= #notes and n == math.floor(n) then
      table.remove(notes, n)
      memory.set("autopilot_notes", notes)
    end
    return "ok"
  elseif command == "edit" then
    local index, text = payload:match("^(%d+)\n(.+)$")
    local notes = memory.get("autopilot_notes") or {}
    index = tonumber(index)
    if not index or not notes[index] or #text == 0 or #text > 300 then
      return "Select a note and enter up to 300 characters."
    end
    notes[index] = text
    memory.set("autopilot_notes", notes)
    return "ok"
  elseif command == "goal" then
    bot.cancel_all()
    active = true
    local seq = (memory.get("autopilot_sequence") or 0) + 1
    memory.set("autopilot_sequence", seq)
    local r = {
      id = seq,
      goal = payload,
      phase = "planning",
      detail = "Starting goal...",
      pointed = me.look and { x = me.look.x, y = me.look.y, z = me.look.z, block = me.look.block } or nil
    }
    save(r)
    submitGoal(r)
    return "ok"
  elseif command == "pause" then
    active = false
    bot.stop()
    local r = current()
    if r and r.phase ~= "cancelled" and r.phase ~= "done" then
      phase(r, "paused", payload ~= "" and payload or "Paused.")
    end
    return "ok"
  elseif command == "cancel" then
    active = false
    goalTurn = nil
    bot.cancel_all()
    local r = current()
    if r then phase(r, "cancelled", "Task cancelled.") end
    return "ok"
  elseif command == "resume" then
    local r = current()
    if not r or r.phase == "cancelled" or r.phase == "done" then
      return "No paused task to resume."
    end
    active = true
    submitGoal(r)
    return "ok"
  end
  return "Unknown command: " .. tostring(command)
end

function on_goal(key, choice, args)
  local r = current()
  if not active or not r or r.phase == "paused" or r.phase == "cancelled" then return end
  if goalTurn and key ~= goalTurn then return end
  goalTurn = nil
  args = args or {}

  if choice == "harvest_trees" or choice == "gather_wood" then
    local count = args.count or (args.items and args.items[1] and args.items[1].count) or 8
    local species = (args.items and args.items[1] and args.items[1].item) or args.name or ""
    if species == "logs" or species == "wood" or species == "tree" or species == "trees" then species = "" end
    bot.harvest_trees(count, species, args.destination or "")
    phase(r, "running", "Harvesting " .. tostring(count) .. " logs...")
  elseif choice == "build_building" or choice == "build_structure" then
    local kind = args.building or args.name or "house"
    if args.x and args.y and args.z then
      bot.build(kind, args.x, args.y, args.z)
    else
      bot.build(kind)
    end
    phase(r, "running", "Building " .. kind:gsub("_", " ") .. "...")
  elseif choice == "craft_item" or choice == "craft_items" then
    local item = (args.items and args.items[1] and args.items[1].item) or args.name or "crafting_table"
    local count = (args.items and args.items[1] and args.items[1].count) or args.count or 1
    bot.craft(item, count)
    phase(r, "running", "Crafting " .. tostring(count) .. " " .. item:gsub("_", " ") .. "...")
  elseif choice == "smelt_item" then
    local item = (args.items and args.items[1] and args.items[1].item) or args.name or "charcoal"
    local count = (args.items and args.items[1] and args.items[1].count) or args.count or 8
    bot.smelt(item, count)
    phase(r, "running", "Smelting " .. tostring(count) .. " " .. item:gsub("_", " ") .. "...")
  elseif choice == "mine_resource" then
    local list = (args.items and #args.items > 0) and args.items or { { item = args.name or "cobblestone", count = args.count or 12 } }
    for idx, entry in ipairs(list) do
      local item = entry.item or "cobblestone"
      local count = entry.count or args.count or 12
      if idx == 1 then
        bot.mine_resource(item, count)
      else
        bot.queue({ action = "mine_resource", item = item, count = count }, "mine " .. tostring(count) .. " " .. item:gsub("_", " "))
      end
    end
    phase(r, "running", "Mining " .. tostring(list[1].item or "resources"):gsub("_", " ") .. "...")
  elseif choice == "tend_crops" then
    bot.tend_crops()
    phase(r, "running", "Tending nearby crops...")
  elseif choice == "enchant_gear" then
    local target = (args.items and args.items[1] and args.items[1].item) or args.name or "gear"
    bot.enchant_gear(target, "")
    phase(r, "running", "Enchanting " .. target:gsub("_", " ") .. "...")
  elseif choice == "light_portal" then
    if args.x and args.y and args.z then bot.light_portal(args.x, args.y, args.z) else bot.light_portal() end
    phase(r, "running", "Lighting Nether portal...")
  elseif choice == "visit_nether" then
    bot.visit_nether()
    phase(r, "running", "Visiting the Nether and returning...")
  elseif choice == "breed_animals" then
    bot.breed_animals(args.name or "")
    phase(r, "running", "Tending nearby livestock...")
  elseif choice == "herd_animals" then
    local hx, hy, hz = args.x or math.floor(me.x), args.y or math.floor(me.y), args.z or math.floor(me.z)
    bot.herd_animals(hx, hy, hz, args.name or "")
    phase(r, "running", "Herding animals into pasture...")
  elseif choice == "build_road" then
    local x1, z1 = math.floor(me.x), math.floor(me.z)
    bot.build_road(x1, z1, args.x or (x1 + 10), args.z or z1)
    phase(r, "running", "Building connecting road...")
  elseif choice == "build_farm" then
    bot.build_farm(args.x or math.floor(me.x), args.y or math.floor(me.y), args.z or math.floor(me.z))
    phase(r, "running", "Building irrigated farm plot...")
  elseif choice == "base_upkeep" then
    bot.base_upkeep()
    phase(r, "running", "Running base upkeep...")
  elseif choice == "trade_villager" then
    local item = (args.items and args.items[1] and args.items[1].item) or args.name or ""
    local count = (args.items and args.items[1] and args.items[1].count) or args.count or 1
    bot.trade_villager(item, count)
    phase(r, "running", "Trading with nearby villager...")
  elseif choice == "go_fishing" then
    bot.go_fishing(args.count or 3)
    phase(r, "running", "Fishing at the water's edge...")
  elseif choice == "sail_boat" then
    bot.sail_boat(args.x or (me.x + 12), args.z or me.z)
    phase(r, "running", "Sailing boat across water...")
  elseif choice == "defend" then
    bot.defend()
    phase(r, "running", "Handling nearby hostile mobs...")
  elseif choice == "recover_death" then
    bot.recover_death()
    phase(r, "running", "Recovering dropped equipment...")
  elseif choice == "sleep_bed" then
    bot.sleep_bed()
    phase(r, "running", "Finding a nearby Overworld bed to rest...")
  elseif choice == "walk" then
    if args.x and args.y and args.z then
      bot.goto_pos(args.x, args.y, args.z, 1.5)
      phase(r, "running", "Walking to target...")
    elseif r.pointed then
      bot.goto_pos(r.pointed.x + 0.5, r.pointed.y + 1, r.pointed.z + 0.5, 1.5)
      phase(r, "running", "Walking to pointed block...")
    else
      phase(r, "blocked", "Point at a block or provide coordinates.")
    end
  elseif choice == "cancel_all" then
    active = false
    bot.cancel_all()
    phase(r, "cancelled", "Cancelled all tasks.")
  else
    phase(r, "blocked", "Could not interpret that goal.")
  end
end

on_decision = on_goal

function on_task_done(kind, ok, message)
  local r = current()
  if not r or r.phase == "paused" or r.phase == "cancelled" then return end
  local queued = bot.queued() or {}
  if #queued > 0 then
    phase(r, "running", (message and message ~= "" and (message .. " ") or "") .. "Continuing queued step...")
    return
  end
  active = false
  phase(r, ok and "done" or "blocked", message or (ok and "Done." or "Blocked."))
end

function on_query(id, reply)
  if not active or type(reply) ~= "table" then return end
  local curTask = bot.task()
  local idle = not curTask or not curTask.active or curTask.kind == "tkNone"
  if reply.lastDeath and idle then
    bot.recover_death()
    return
  end
  if reply.hostiles and type(reply.hostiles) == "table" and idle then
    for _, h in ipairs(reply.hostiles) do
      if h.attackable and (h.distance or 99) <= 8.0 then
        bot.defend()
        return
      end
    end
  end
end

function update()
  if not active then
    move(0, 0)
    return
  end
  if tick - survivalTick >= 40 then
    survivalTick = tick
    query.survival()
  end
end
