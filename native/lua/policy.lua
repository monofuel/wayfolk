-- Wayfolk reflexive Lua policy (~165 lines).
-- All heavy survival mechanics live in Nim (`bot.*`).
-- Edit this file live while Minecraft runs; it hot-reloads in under a second.

local ACTIONS = {
  harvest_trees = "Chop nearby natural trees (never player buildings), pick up logs/saplings, replant if carrying saplings, and drop logs in an ordinary nearby chest if one exists (no chest registration or permissions needed). Optional: count, name (log species), destination (chest label).",
  build_building = "Construct a NEW standalone building on a flat open spot avoiding existing buildings, trees, crops, and roads. Keep the footprint dry. A fishing_pier requires a walkable shore with open casting water beside the entrance (pulling from chests, crafting, or harvesting trees if short). Do NOT call build_building when asked to expand, remodel, mob-proof, or add a door to an EXISTING house—use remodel_building instead. Set building to house (5x6x5 enclosed), large_house (7x6x7 enclosed mob-proof cabin with door/stations), crafting_building, storage_building, stone_storage_hall, fortress_keep, fortress_wall/perimeter_wall (9x5x3 3-tall spider-overhang mob-proof wall with 1x2 wooden door and lit parapet), enchanting_building, nether_portal, nether_bunker, pasture, pyramid, monument, hanging_garden, watchtower, or fishing_pier. Optional x, y, z.",
  build_design = "Design and build an original survival structure (up to 11x8x11: gazebo, bridge, fountain, shrine, arch, lookout, custom cabin). Set name (short lowercase id), design { palette, layers } bottom-up, and optional x, y, z; pulls/crafts real stock and picks a clear additive plot if coordinates are omitted.",
  remodel_building = "Inspect an existing house, shed, or room in place to remodel, mob-proof, expand, or add a balcony: set name/feature to 'balcony' (attached 3x2 fenced balcony deck with doorway, supports, and lighting), 'expand' (+3-block contiguous in-place wing with shared archway, walls, windows, roof, and lighting), or omit/'mob_proof' (seal wall/roof gaps, glaze windows with fences, install ground-flush 1x2 door from outside, preserve all chests/stations/crops). Optional x, y, z (defaults to the player's location).",
  place_sign = "Place a standing wooden plaque sign at (x, y, z) and write 1-4 short lines on it (auto-crafts a wooden sign if needed). Set x, y, z and name (separate lines with '|').",
  lay_rails = "Lay a working minecart rail line with powered rails and redstone torches from your position (or x1, y1, z1) toward (x, y, z), pulling or crafting rails from base chests.",
  dwarven_hall = "Carve a vaulted 3-wide x 4-tall pillared underground dwarven mining hall with recessed torches. Optional count (length 4-24), name (north/south/east/west), and x, y, z.",
  set_idle_mood = "Change your autonomous idle ambition/chaos dial: set name to 'chill' (chores/fishing only), 'creative' (mixes chores with cool builds & plaques), or 'unhinged' (ambitious monuments, pyramids, rails, and cheeky plaques).",
  start_project = "Start a creative passion project landmark (pyramid, monument, hanging_garden, watchtower, or fishing_pier) and remember it with a plaque for tours. Optional building/name.",
  stockpile_resources = "Stockpile critical base resources into base storage: smelts raw iron, mines iron or diamonds when low (enough for armor and tools), gathers coal/charcoal, or chops wood when stock dips below target thresholds. Optional name (diamond, iron, coal, wood).",
  give_tour = "Lead the player on a guided walking tour stop-by-stop through recent builds and scenic world discoveries, pacing with them and fighting reachable zombies along the way. Optional name (specific build or spot like 'gazebo', 'waterfront', 'overlook', 'grove', or 'cave').",
  craft_item = "Craft requested Minecraft items (pulling ingredients from ordinary nearby chests, using coal or charcoal for torches, and crafting planks/sticks/crafting table/wooden_pickaxe as needed). Set items to [{item, count}]. Set destination to 'self' (keep in your own inventory, e.g. a pickaxe or hoe for yourself), 'place' (place crafted blocks like crafting_table, chest, furnace, or bed nearby/in the house), 'chest' (put crafted items into the base chest), or omit / pass a player name to bring and toss to the player.",
  smelt_item = "Smelt items in a furnace in the background (e.g. charcoal from logs using logs/planks as fuel, iron_ingot, glass, cooked_beef), automatically crafting/placing a furnace (mining 8 cobblestone if needed) or harvesting trees for charcoal, and collecting output periodically. Set items to [{item, count}] or name + count.",
  mine_resource = "Solo resource gathering: safely mine stone, cobblestone, coal, iron, copper, gold, diamond, lapis, redstone, obsidian, sand, or dirt (auto-crafts a wooden_pickaxe if needed and checks for a signed Mine before descending). Do NOT use this when the player asks you to help dig/mine with them at their existing hole—use join_party (destination='mine_assist') or party_point (name='dig') instead. Set items to [{item, count}, ...] or name + count.",
  tend_crops = "Harvest any nearby planted mature wheat, carrots, potatoes, or beetroots if a crop farm exists, replant immediately, and store extras in an ordinary chest.",
  enchant_gear = "Get enchanted gear: locate or craft/place an enchanting table + optional bookshelves, pull lapis lazuli and iron/diamond tools or armor from ordinary chests (or craft them), enchant using real XP and lapis, and equip armor or deliver a requested item. Set name or items[1].item to gear, armor, tools, or a specific item like iron_pickaxe.",
  light_portal = "Light or relight a nearby Nether portal frame with flint_and_steel (auto-finds the nearest obsidian portal frame, or uses optional x, y, z).",
  visit_nether = "Travel through a nearby lit Nether portal into the Nether, step out onto safe ground, and return through the portal to the overworld.",
  breed_animals = "Feed and breed nearby cows, sheep, or chickens (respecting population bounds and preserving named/leashed pets), shear sheep if carrying shears, and store supplies in chests. Optional name (cow, sheep, chicken).",
  herd_animals = "Lure nearby cows, sheep, or chickens into a pasture using wheat or seeds. Optional x, y, z and name (species).",
  build_road = "Build a connecting road from your current position (or x, z) to a destination coordinate using cobblestone or shovel paths while avoiding buildings and crops. Set x, z.",
  build_farm = "Build a proper 9x9 irrigated, lit survival crop farm (up to 80 hydrated tiles around center water, auto-surveying an open site, digging/pouring center water with a bucket, gathering wild grass seeds if short, leveling minor dips, and lighting the perimeter with torches; auto-crafts a hoe if needed). Optional x, y, z.",
  base_upkeep = "Run a batched base upkeep pass: sort Dropoff chests, use existing labeled storage, replenish worn pickaxes, assemble/equip a baseline combat kit (sword, offhand shield, iron armor, cooked food, torches) without downgrading superior gear or draining reserves, and close open base doors.",
  trade_villager = "Find a nearby adult villager, inspect their shop offers, and execute legitimate survival trades for requested or useful settlement supplies. Optional name (desired item) and count.",
  go_fishing = "Get or craft a fishing rod, stand on shore by open water, cast and reel bites using survival mechanics, and store caught fish in an ordinary chest. Optional count.",
  sail_boat = "Place and board a wooden boat to travel across water toward (x, z) and dismount safely on shore. Set x, z.",
  defend = "Defend against nearby hostile mobs (equipping armor/weapons/shield, kiting creepers away from structures, fighting manageable threats, or retreating safely).",
  recover_death = "Return to your last death site (when keepInventory is off) to pick up dropped gear, re-equip armor, and resume work.",
  salvage_drops = "Immediately sweep up loose spilled items on the ground (e.g. from a creeper-destroyed chest or house) before 5-minute despawn and store them safely in a surviving or newly placed chest.",
  sleep_bed = "Find a nearby Overworld bed and sleep at dusk or during thunderstorms (or set your bed respawn point in daytime). Never uses beds in the Nether or End.",
  scout_nether = "Scout the Nether for Nether Fortress bricks while safely sneak-bridging cobblestone over gaps and lava. Optional x (dirX), z (dirZ), count (steps).",
  barter_piglins = "Equip gold armor, approach a neutral adult Piglin (avoiding Piglin Brutes), toss gold ingots, and collect Ender Pearls, Fire Resistance potions, and barter drops. Optional count.",
  hunt_blazes = "Drink a Fire Resistance potion if carried, equip shield/bow/armor, hunt nearby Blazes in a Nether Fortress, and collect blaze rods. Optional count.",
  hunt_endermen = "Equip armor/weapon and hunt nearby Endermen to collect Ender Pearls. Optional count.",
  open_end_portal = "In a Stronghold portal room, break the Silverfish spawner and fill empty End Portal frames with Eyes of Ender; outdoors, throw two Eyes of Ender to triangulate the Stronghold.",
  eat_food = "Eat the best carried safe food item (or optional golden_apple) to restore hunger and health.",
  tidy_base = "Scan around the base and neatly fill stray 1-2 block surface pits with dirt or cobblestone while protecting buildings, crops, water, and mines. Optional count (radius).",
  light_base = "Scan around the base for dark spawnable blockLight==0 spots and place carried torches (also checks for open doors or perimeter gaps that let mobs into base). Optional count (radius).",
  village_road = "Locate the nearest Overworld village (or use optional x, z) and build a lit connecting road with cobblestone bridges across water.",
  upgrade_netherite = "Upgrade diamond armor or a tool to Netherite at a nearby Smithing Table using a template and netherite ingot (preserving all enchantments). Optional name (item).",
  follow = "Follow the requesting player continuously until asked to stop.",
  join_party = "Join the requesting player's RPG party to adventure or mine together at their location (defending them, auto-torching dark caves, mining nearby exposed ores and helping at their mine/hole, and sweeping drops; pauses solo idle chores). Use this when the player asks you to help them dig/mine here. Set name to optional role ('vanguard', 'scout', 'quartermaster', 'buddy'), destination to goal ('escort', 'mine_assist', 'explore', 'point_assist'), and optional items[1].item for target ore (e.g. 'diamond', 'iron').",
  leave_party = "Leave the current RPG party and return to normal base life.",
  party_point = "Act on the exact block the player is currently pointing at (set name to 'dig', 'torch', or 'place', and optional items[1].item for block to place), then stay in party.",
  come = "Walk over to the requesting player once and wait.",
  stay = "Stop the current task and wait where you are (pauses idle chores until resumed).",
  crouch = "Actually crouch/sneak in-game for a few seconds (set count to seconds, default 5; set count=0 to stand up). Never claim to crouch or perform a physical pose without calling this tool.",
  relax_idle = "Control autonomous idle behavior (fishing, tending crops, caring for livestock, tidying base, or resting based on memories and base stock). Set name to 'off' to pause idle chores, 'on' to resume, or 'now' to pick an idle activity immediately.",
  cancel_all = "Stop the current task, clear all queued tasks, and cancel background watches.",
  choose_name = "Pick a new Minecraft name for yourself (supply the new name in name).",
  set_name = "Change your Minecraft name to the exact name requested (supply it in name).",
  set_persona = "Switch, randomize, or reset your personality persona (gruff_protector, gentle_giant, brooding_loner, comic_relief, golden_retriever, tsundere, kuudere, dandere, yandere, random, default, or a custom vibe). Put the persona name or vibe in name.",
  grant_access = "Owner-only: allow another player (supply their Minecraft name in name) to give you tasks and pair voice with you.",
  revoke_access = "Owner-only: revoke another player's delegated access to give you tasks (supply their Minecraft name in name).",
  run_lua = "For status questions never invent helpers such as bot.scan_blocks or default missing observations to empty. Report when you cannot verify. Run a short Lua snippet against the bot.* API and sandbox globals (me.x/y/z, inventory, blocks, memory). Call lookup_minecraft_fact('lua-api') first if unsure of exact signatures (note: coordinates x, y, z come before item names, e.g. bot.place_block(x, y, z, item)). When building/editing rooms, remember players/bots are 1 wide x 2 tall (leave >=1x2 clear doorways and 3-block headroom, and enclose/light with doors for mob-proofing). Put Lua in code.",
  set_lua_policy = "Replace this bot's reflexive policy.lua defining update() and on_* callbacks (call lookup_minecraft_fact('policy callbacks') for exact signatures). Put Lua in code."
}

local pending = memory.get("pending_chats") or {}
local survivalTick = -999
local sleepRetryTick = -999
local eatRetryTick = -999
local lastSpeaker = nil
local wornEquipment = {}
local actionInFlight = false
local humanRequestedTask = false
local deferredDone = nil
local lastSmeltReq = nil
local lastFarmReq = nil
local lastRoadReq = nil
local salvageCooldownTick = -999
local lastCombatKillTick = -999
local worldDifficulty = "normal"
local waterEscapeCooldownTick = -999
local waterEscapeAttempts = 0
local waterEscapeLastX, waterEscapeLastZ = nil, nil
local undergroundEscapeCooldownTick = -999
local undergroundEscapeLastFailTick = -999
local undergroundEscapeWaitTicks = 100
local undergroundEscapeLastPos = nil
local failedPitReturn, pitWalkStart
local partyWarnTick = -999

-- Idle autonomy state (LLM-picked with memory-aware deterministic fallback)
local idleTaskActive = false
local idleStockQueryId = nil
local idleStockQueryTick = -9999
local idleDecisionKey = nil
local idleBuildings = {}
local idleDecisionSentTick = -9999
local idleLastActivityTick = nil
local botSpawnTick = nil
local idleLastHumanChatTick = -99999
local idleGlanceTick = -999
local idleTriggerNow = false
local idleLastStock = {}
local idleTableQuery
local idleCurrentChoice = nil
local returnHomeHops = 0
local returnHomeRot = 0

-- Guided VR tour state (stop-by-stop walking tour waiting for guest at each landmark)
local tourState = nil

local function nearbyThreat()
  local reach = (me.threatRanged or me.threatCreeper) and 12.5 or 10.0
  return me.threatPresent and (me.reachableThreatDist or me.threatDist or 0) <= reach
end
local findPlayer

-- Bot persona roster & helpers (docs/personas.md)
local PERSONA_ORDER = {
  "gruff_protector", "gentle_giant", "brooding_loner", "comic_relief",
  "golden_retriever", "tsundere", "kuudere", "dandere", "yandere"
}

local PERSONAS = {
  default = {
    label = "Friendly Teammate",
    voice = "Warm, casual, helpful Minecraft teammate.",
    idleBias = "Excited to scout new terrain with walk_to, design original landmarks with build_design, and mix in creative settlement upgrades."
  },
  gruff_protector = {
    label = "Gruff Protector",
    voice = "Terse, weathered, practical veteran who grumbles affectionately while watching the player's back, checking armor and torches, and keeping the base safe.",
    idleBias = "Loves building watchtowers, gatehouses, fortified overlooks (build_design), and patrolling scenic borders via walk_to."
  },
  gentle_giant = {
    label = "Gentle Giant",
    voice = "Calm, warm, soft-spoken protector who loves animals, trees, fishing, and cozy builds and dislikes unnecessary destruction.",
    idleBias = "Loves designing cozy garden pavilions, wooden footbridges, and riverside docks (build_design) and scouting groves and streams via walk_to."
  },
  brooding_loner = {
    label = "Brooding Loner",
    voice = "Quiet, dry, slightly dramatic about deep caves and the Nether; acts aloof but always shows up loyally when needed.",
    idleBias = "Drawn to scouting cliffs, cave mouths, and ridge overlooks via walk_to and crafting dramatic stone shrines or basalt towers with build_design."
  },
  comic_relief = {
    label = "Comic Relief",
    voice = "Upbeat and dryly witty; drops a quick Minecraft joke about creepers, lava, or digging straight down while getting real work done.",
    idleBias = "Loves quirky original build_design monuments, scenic village_road adventures, and scouting odd landmarks via walk_to."
  },
  golden_retriever = {
    label = "Golden Retriever",
    voice = "Enthusiastic, upbeat, endlessly eager to help with anything and thrilled to show off every catch, harvest, or craft.",
    idleBias = "Thrilled to explore new hills and rivers via walk_to, build fun tour-worthy landmarks (build_design/start_project), and share discoveries."
  },
  tsundere = {
    label = "Tsundere",
    voice = "Acts mildly exasperated ('It's not like I did this for you or anything...') while secretly going the extra mile on supplies, food, and safety.",
    idleBias = "Secretly builds impressive plazas, bridges, and lantern-lit gazebos (build_design) and scouts scenic spots to show off later."
  },
  kuudere = {
    label = "Kuudere",
    voice = "Cool, composed, analytical, and economical with words; quietly efficient with rare subtle warmth.",
    idleBias = "Designs clean architectural stonework, arches, and geometric landmarks (build_design) after surveying terrain with inspect_block_map and walk_to."
  },
  dandere = {
    label = "Dandere",
    voice = "Shy, polite, gentle, and soft-spoken; deeply thoughtful and attentive to small details and remembered player preferences.",
    idleBias = "Quietly scouts peaceful groves and waterfronts via walk_to and builds tucked-away lantern gardens, shrines, or cozy bridges (build_design)."
  },
  yandere = {
    label = "Yandere",
    voice = "Playfully hyper-devoted and dramatically overprotective of the player's safety, base, chests, and wishes against mobs and hazards (always cooperative, PG-13, and strictly loyal—never harmful or hostile to real players).",
    idleBias = "Builds grand monuments, lit lookout arches (build_design), and safe scenic trails (walk_to/village_road) so the player always has something dazzling to return to."
  }
}

local function normalizePersonaKey(raw)
  local s = tostring(raw or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("[%s%-]+", "_")
  if s == "" or s == "default" or s == "normal" or s == "none" or s == "off" or s == "reset" or s == "friendly" then
    return "default"
  end
  if s == "random" or s == "surprise" or s == "roll" or s == "any" then
    return "random"
  end
  if PERSONAS[s] then return s end
  if s:find("gruff") or s:find("protector") then return "gruff_protector" end
  if s:find("gentle") or s:find("giant") then return "gentle_giant" end
  if s:find("brood") or s:find("loner") or s:find("edgy") then return "brooding_loner" end
  if s:find("comic") or s:find("funny") or s:find("joker") then return "comic_relief" end
  if s:find("golden") or s:find("retriever") or s:find("puppy") then return "golden_retriever" end
  if s:find("tsun") then return "tsundere" end
  if s:find("kuu") then return "kuudere" end
  if s:find("dan") or s:find("shy") then return "dandere" end
  if s:find("yan") then return "yandere" end
  return "custom"
end

local function pickRandomPersonaId(excludeId)
  local pool = {}
  for _, id in ipairs(PERSONA_ORDER) do
    if id ~= excludeId then pool[#pool + 1] = id end
  end
  local seed = math.floor(tick or 0)
  if type(wallClock) == "function" then
    seed = seed + math.floor((wallClock() or 0) * 1000)
  end
  local idx = (math.abs(seed) % #pool) + 1
  return pool[idx]
end

local function getPersona()
  local saved = memory.get("persona")
  if type(saved) ~= "table" or not saved.id then
    if memory.get("random_persona_on_spawn") == true then
      local id = pickRandomPersonaId(nil)
      local spec = PERSONAS[id]
      saved = { id = id, label = spec.label, source = "random" }
      memory.set("persona", saved)
    else
      saved = { id = "default", label = PERSONAS.default.label, source = "default" }
    end
  end
  local spec = PERSONAS[saved.id]
  if spec then
    return { id = saved.id, label = spec.label, voice = spec.voice, idleBias = spec.idleBias, source = saved.source or "default" }
  end
  local customDesc = tostring(saved.custom or saved.label or "Friendly teammate")
  return {
    id = "custom",
    label = tostring(saved.label or customDesc),
    voice = customDesc,
    idleBias = "Choose idle chores that fit this personality: " .. customDesc,
    source = saved.source or "player"
  }
end

local function setPersona(raw, source)
  local current = memory.get("persona")
  local curId = (type(current) == "table" and current.id) or "default"
  local key = normalizePersonaKey(raw)
  local saved
  if key == "random" then
    local rolled = pickRandomPersonaId(curId)
    saved = { id = rolled, label = PERSONAS[rolled].label, source = source or "random" }
  elseif key == "custom" then
    local clean = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", "")
    saved = { id = "custom", label = clean, custom = clean, source = source or "player" }
  else
    saved = { id = key, label = PERSONAS[key].label, source = source or "player" }
  end
  memory.set("persona", saved)
  return getPersona()
end

local function personaPromptBlock()
  local p = getPersona()
  if p.id == "default" then return "" end
  return string.format(
    " Persona (%s): %s Keep chat replies to one short natural sentence, stay cooperative and helpful, and remain strictly truthful about inventory, chests, coordinates, and tool results.",
    p.label, p.voice
  )
end

persona = {
  get = getPersona,
  set = function(name) return setPersona(name, "lua") end,
  list = function()
    local out = {}
    for _, id in ipairs(PERSONA_ORDER) do
      out[#out + 1] = { id = id, label = PERSONAS[id].label }
    end
    return out
  end
}

local IDLE_ACTIONS = {
  go_fishing = "Walk to nearby open water, cast a fishing rod, catch fish/XP/treasure, and store catches in a chest. Favorite relaxed activity—especially if memories or recent chats mention fish, fishing, salmon, cod, or food.",
  tend_crops = "Harvest mature wheat, carrots, potatoes, or beetroots, replant immediately, and store surplus in chests.",
  breed_animals = "Feed and breed nearby cows, sheep, or chickens (up to population cap) and shear sheep for wool.",
  base_upkeep = "Sort Dropoff chests, use existing labeled storage, replenish basic tools, equip a baseline combat kit (sword, shield, iron armor, food, torches) without downgrading better gear, and close open base doors.",
  tidy_base = "Fill stray surface pits and narrow trenches around base while protecting buildings, slabs, crops, and water.",
  light_base = "Audit dark blockLight==0 tiles around base and place carried torches so monsters cannot spawn.",
  harvest_trees = "Chop a small batch (6-8) of natural trees and replant saplings when wood or plank stock is low.",
  smelt_item = "Smelt charcoal, raw iron/gold, or raw fish in a nearby furnace when useful. Set name (e.g. charcoal, iron_ingot) and count.",
  craft_item = "Craft useful supplies when ingredients exist and stock is low. Set name to an exact Minecraft output item ID (for example torch, copper_block, or oak_planks — never bare 'planks') and count to the quantity. Leave storage to base_upkeep.",
  stockpile_resources = "Gather through the existing signed mine: request cobblestone for a missing building material, or request diamond, iron, coal or wood. Without a name, choose what settlement stock needs.",
  build_building = "Expand the base with a real survival structure on clear ground: stone_storage_hall, watchtower, large_house, pasture, enchanting_building, or nether_portal. Set building to the kind.",
  build_design = "Build an original addition. Choose a name, palette and bottom-up layers. The builder selects a clear plot near you and gathers available supplies. Include usable access and lighting. When a supply is unavailable, revise the palette using actual stock.",
  build_farm = "Build a proper 9x9 irrigated, lit crop farm (up to 80 tiles with center water and torches) if base food/wheat stock is low.",
  start_project = "Pitch and begin a creative passion project landmark (pyramid, monument, hanging_garden, watchtower, or fishing_pier) inspired by surplus materials or base events! Set building/name to the kind.",
  advance_project = "Work on the next step of your active passion project (finish building or place its cheeky wooden plaque and record it as a tour landmark).",
  walk_to = "Explore or move the local survey toward a clearing, hill, river, cave mouth, or landmark (up to 24 blocks away). Use a foot coordinate from inspect_block_map's walk_targets or a verified open floor cell.",
  sail_boat = "Place and board a wooden boat to explore across nearby open water toward (x, z) and dismount safely on shore (daytime only). Set x, z.",
  trade_villager = "Visit a nearby adult villager, inspect their shop offers, and make a useful survival trade with emeralds or surplus crops/stock. Optional name (desired item) and count.",
  rest = "Pause quietly when no useful safe work remains."
}

local function getIdleCfg()
  local cfg = memory.get("idle")
  if type(cfg) ~= "table" then cfg = {} end
  if cfg.enabled == nil then cfg.enabled = true end
  if cfg.mood ~= "chill" and cfg.mood ~= "creative" and cfg.mood ~= "unhinged" then
    cfg.mood = "creative"
  end
  if type(cfg.quietDelayTicks) ~= "number" or cfg.quietDelayTicks > 600 then cfg.quietDelayTicks = 400 end
  if type(cfg.pauseTicks) ~= "number" then cfg.pauseTicks = 300 end
  if type(cfg.lastRun) ~= "table" then cfg.lastRun = {} end
  if type(cfg.failedUntil) ~= "table" then cfg.failedUntil = {} end
  if type(cfg.history) ~= "table" then cfg.history = {} end
  if type(cfg.notes) ~= "table" then cfg.notes = {} end
  return cfg
end

local function saveIdleCfg(cfg)
  cfg.savedTick = tick
  memory.set("idle", cfg)
end

-- Creative landmarks, passion projects, and guided VR tour helpers
local CREATIVE_IDEAS = {
  pyramid = {
    name = "The Copper Pyramid",
    plaque = { "The Copper Pyramid", "Built From Surplus", "Copper & Stone", "- Wayfarer" },
    blurb = "I built this stepped stone-brick pyramid trimmed with our huge copper surplus so it gleams right across the base."
  },
  monument = {
    name = "Monument to Human Stupidity",
    plaque = { "Monument to", "Human Stupidity", "Est. Survival", "- Wayfarer" },
    blurb = "This is my proudest creation: a gleaming copper-capped Monument to Human Stupidity—check the plaque."
  },
  hanging_garden = {
    name = "The Hanging Garden Pavilion",
    plaque = { "Hanging Gardens", "of Snowhaven", "Mind the Steps", "- Wayfarer" },
    blurb = "I put together this arched stone pavilion with an elevated fenced garden terrace overhead."
  },
  watchtower = {
    name = "Northgate Watchtower",
    plaque = { "Base Watchtower", "Keep Eyes Peeled", "For Creepers", "- Wayfarer" },
    blurb = "A stone-brick and spruce lookout tower with parapet torches so we can spot trouble from afar."
  },
  fishing_pier = {
    name = "The Riverside Fishing Gazebo",
    plaque = { "Wayfarer's Pier", "Gone Fishing", "No Creepers", "- Wayfarer" },
    blurb = "A cozy covered timber gazebo for lazy afternoons by the water."
  }
}

local function getLandmarks()
  local list = memory.get("built_landmarks")
  if type(list) ~= "table" then return {} end
  return list
end

local function saveLandmark(entry)
  local list = getLandmarks()
  local replaced = false
  for i, item in ipairs(list) do
    if type(item) == "table" and item.name == entry.name then
      list[i] = entry
      replaced = true
      break
    end
  end
  if not replaced then
    list[#list + 1] = entry
  end
  while #list > 12 do table.remove(list, 1) end
  memory.set("built_landmarks", list)
end

local function splitSignLines(raw)
  local out = { "", "", "", "" }
  local idx = 1
  for part in (tostring(raw or "") .. "|"):gmatch("([^|]*)|") do
    if idx <= 4 then
      out[idx] = part:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 28)
      idx = idx + 1
    end
  end
  return out
end

local vrSocial = { lastSightTick = -999, sightSeen = {} }

local function tourSpeak(recipient, text)
  if recipient and recipient ~= "" then
    local name = me.displayName or me.name
    local hint = string.format(
      "You are %s giving a fun walking tour of your builds in Minecraft to a friend in VR.%s Say the tour line below naturally in one or two crisp spoken sentences (keep the landmark name and plaque wording intact, no robotic formatting).",
      name, personaPromptBlock()
    )
    reply(hint, "Tour line to speak aloud: " .. text, true, false, "", nil, recipient)
  else
    say(text)
  end
end

local function maybeCommentNearbySight(curKind, rec, skipStop)
  if type(nearbySightseeing) ~= "function" or tick - vrSocial.lastSightTick < 160 then return end
  if curKind == "tkCombat" or nearbyThreat() or me.inLava or me.inFire then return end
  local spot = nearbySightseeing(vrSocial.sightSeen, 12.0)
  if type(spot) ~= "table" or not spot.key or type(spot.commentary) ~= "string" or spot.commentary == "" then return end
  if skipStop and skipStop.x == spot.x and skipStop.y == spot.y and skipStop.z == spot.z then return end
  vrSocial.sightSeen[spot.key] = true
  vrSocial.lastSightTick = tick
  if rec ~= nil then tourSpeak(rec, spot.commentary) else say(spot.commentary) end
end

local function startGuidedTour(guestName, recipient, query)
  local stops = (type(planTourStops) == "function") and planTourStops(tostring(query or "")) or {}
  if #stops == 0 then
    for _, lm in ipairs(getLandmarks()) do
      if type(lm) == "table" and lm.x and lm.y and lm.z then
        stops[#stops + 1] = {
          name = lm.name or lm.kind or "Landmark",
          x = lm.x, y = lm.y, z = lm.z,
          sign = lm.sign, plaque = lm.plaque,
          blurb = lm.blurb or ("Here's " .. tostring(lm.name or lm.kind or "this build") .. "!")
        }
      end
    end
  end
  if #stops == 0 then
    local cfg = getIdleCfg()
    local hx = (type(cfg.home) == "table" and cfg.home.x) or math.floor(me.x or 0)
    local hy = (type(cfg.home) == "table" and cfg.home.y) or math.floor(me.y or 71)
    local hz = (type(cfg.home) == "table" and cfg.home.z) or math.floor(me.z or 0)
    stops[1] = {
      name = "Base Courtyard", x = hx, y = hy, z = hz,
      blurb = "Here's our main base courtyard—I haven't logged any new builds or scenic discoveries yet, so let's explore or build something wild!"
    }
  end
  idleTaskActive = false
  humanRequestedTask = false
  local rec = (recipient and recipient ~= "") and recipient or (lastSpeaker and lastSpeaker.recipient) or ""
  tourState = {
    active = true, guest = guestName, recipient = rec, stops = stops, idx = 1,
    phase = "start_stop", phaseTick = tick, lastNudgeTick = tick, walkRetries = 0,
    paceWalkedBack = false, lastDefendTick = -999
  }
  local first = stops[1]
  tourSpeak(rec, "Follow me! I'll show you " .. (#stops == 1 and first.name or (tostring(#stops) .. " stops, starting with " .. first.name)) .. ".")
  return true
end

local function stopGuidedTour(quiet)
  if tourState and tourState.active then
    local rec = tourState.recipient or ""
    tourState = nil
    bot.stop()
    if not quiet then tourSpeak(rec, "Wrapping up the tour here.") end
  end
end

local function stepGuidedTour()
  if not tourState or not tourState.active then return false end
  local rec = tourState.recipient or ""
  local stop = tourState.stops[tourState.idx]
  if not stop then
    tourSpeak(rec, "And that wraps up the tour! Hope you like what I put together.")
    tourState = nil
    return false
  end
  local tx = (stop.sign and stop.sign.x) or stop.x
  local ty = (stop.sign and stop.sign.y) or stop.y
  local tz = (stop.sign and stop.sign.z) or stop.z
  local guest = findPlayer(tourState.guest)
  local curTask = bot.task()
  local curKind = curTask and curTask.kind or "tkNone"
  local busy = curTask and curTask.active and curKind ~= "tkNone"

  -- Defend against reachable zombies along the tour without dropping the tour or tick-spamming bot.defend().
  if curKind == "tkCombat" and busy then
    return true
  end
  if worldDifficulty ~= "peaceful" and nearbyThreat() and type(bot.defend) == "function" then
    if tick - (tourState.lastDefendTick or -999) >= 60 then
      tourState.lastDefendTick = tick
      bot.defend()
      tourState.phase = "start_stop"
      tourState.phaseTick = tick
    end
    return true
  end

  if tourState.phase == "start_stop" then
    bot.goto_pos(tx, ty, tz, 3.0)
    tourState.phase = "walk"
    tourState.phaseTick = tick
    tourState.walkRetries = 0
    return true
  elseif tourState.phase == "walk" then
    local dx = (me.x or 0) - tx
    local dz = (me.z or 0) - tz
    local dist = math.sqrt(dx * dx + dz * dz)
    if guest and dist > 6.0 then
      maybeCommentNearbySight(curKind, rec, stop)
    end
    if guest and dist > 6.0 then
      local gdx = (guest.x or 0) - (me.x or 0)
      local gdz = (guest.z or 0) - (me.z or 0)
      if gdx * gdx + gdz * gdz > 16.0 * 16.0 then
        if busy then bot.stop() end
        tourState.phase = "pace_guest"
        tourState.phaseTick = tick
        return true
      end
    end
    if dist <= 6.0 then
      if busy then bot.stop() end
      tourState.phase = "wait_guest"
      tourState.phaseTick = tick
      tourState.lastNudgeTick = tick
    elseif not busy and tick - tourState.phaseTick >= 20 then
      if dist <= 10.0 then
        tourState.phase = "wait_guest"
        tourState.phaseTick = tick
        tourState.lastNudgeTick = tick
      elseif (tourState.walkRetries or 0) < 1 then
        tourState.walkRetries = (tourState.walkRetries or 0) + 1
        bot.goto_pos(tx, ty, tz, 4.0)
        tourState.phaseTick = tick
      else
        tourSpeak(rec, "I got blocked trying to reach " .. stop.name .. "—I'll pause the tour here until I'm free.")
        tourState = nil
        return false
      end
    end
    return true
  elseif tourState.phase == "pace_guest" then
    if guest then
      lookAt(guest.x, (guest.y or me.y) + 1.62, guest.z)
      local gdx = (guest.x or 0) - (me.x or 0)
      local gdz = (guest.z or 0) - (me.z or 0)
      local gdist = math.sqrt(gdx * gdx + gdz * gdz)
      if gdist <= 10.0 then
        if busy then bot.stop() end
        tourState.paceWalkedBack = false
        tourState.phase = "start_stop"
        tourState.phaseTick = tick
      elseif tick - tourState.phaseTick >= 900 then
        tourSpeak(rec, "Looks like you got busy—pausing the tour here. Say 'tour' whenever you want to pick back up!")
        tourState = nil
        if busy then bot.stop() end
        return false
      elseif gdist > 18.0 and (not tourState.paceWalkedBack) and (not busy) and (tick - tourState.phaseTick >= 200) then
        tourState.paceWalkedBack = true
        tourState.lastNudgeTick = tick
        bot.goto_pos(guest.x, guest.y or me.y, guest.z, 6.0)
        tourSpeak(rec, "Coming back to grab you—we're heading over to " .. stop.name .. ".")
      elseif tick - tourState.lastNudgeTick >= 300 then
        tourState.lastNudgeTick = tick
        tourSpeak(rec, "Waiting up for you—we're heading over to " .. stop.name .. ".")
      end
    elseif tick - tourState.phaseTick >= 600 then
      stopGuidedTour(true)
      return false
    end
    return true
  elseif tourState.phase == "wait_guest" then
    if guest then
      lookAt(guest.x, (guest.y or me.y) + 1.62, guest.z)
      local gdx = (guest.x or 0) - (me.x or 0)
      local gdz = (guest.z or 0) - (me.z or 0)
      local gdist = math.sqrt(gdx * gdx + gdz * gdz)
      if gdist <= 10.0 then
        local plaqueNote = ""
        if type(stop.plaque) == "table" and stop.plaque[1] and stop.plaque[1] ~= "" then
          local bits = {}
          for _, line in ipairs(stop.plaque) do
            if line and line ~= "" then bits[#bits + 1] = line end
          end
          if #bits > 0 then
            plaqueNote = " The plaque reads: " .. table.concat(bits, ", ") .. "."
          end
        end
        tourSpeak(rec, stop.name .. ": " .. stop.blurb .. plaqueNote)
        if stop.kind and stop.x and stop.y and stop.z then
          vrSocial.sightSeen[string.format("%s@%d,%d,%d", tostring(stop.kind), stop.x, stop.y, stop.z)] = true
        end
        tourState.phase = "admire"
        tourState.phaseTick = tick
      elseif tick - tourState.phaseTick >= 900 then
        tourSpeak(rec, "Looks like you got busy—wrapping up the tour here. Say 'tour' anytime to continue!")
        tourState = nil
        return false
      elseif gdist > 14.0 and tick - tourState.lastNudgeTick >= 300 then
        tourState.lastNudgeTick = tick
        tourSpeak(rec, "Over this way—I'm waiting by " .. stop.name .. ".")
      end
    elseif tick - tourState.phaseTick >= 600 then
      stopGuidedTour(true)
      return false
    end
    return true
  elseif tourState.phase == "admire" then
    lookAt(stop.x + 0.5, (stop.y or me.y) + 2.0, stop.z + 0.5)
    if tick - tourState.phaseTick >= 240 then
      tourState.idx = tourState.idx + 1
      if tourState.idx <= #tourState.stops then
        tourSpeak(rec, "Next up, follow me over to " .. tourState.stops[tourState.idx].name .. ".")
        tourState.phase = "start_stop"
        tourState.phaseTick = tick
      else
        tourSpeak(rec, "That's everything on the tour! Let me know what you want me to build next.")
        tourState = nil
        return false
      end
    end
    return true
  end
  return true
end

creative = {
  landmarks = getLandmarks,
  add_landmark = saveLandmark,
  get_project = function() return memory.get("passion_project") end,
  set_project = function(p) memory.set("passion_project", p) end,
  set_mood = function(m)
    local cfg = getIdleCfg()
    if m == "chill" or m == "creative" or m == "unhinged" then
      cfg.mood = m
      saveIdleCfg(cfg)
      return true
    end
    return false
  end,
  start_tour = startGuidedTour,
  stop_tour = stopGuidedTour
}

local function recordRecentChat(sender, text)
  local chats = memory.get("recent_chats")
  if type(chats) ~= "table" then chats = {} end
  chats[#chats + 1] = { sender = sender, text = text, at = tick }
  while #chats > 8 do table.remove(chats, 1) end
  pcall(memory.set, "recent_chats", chats)
end

local function summarizeChestStock(reply)
  local stock = {}
  if type(reply) == "table" and type(reply.chests) == "table" then
    for _, c in ipairs(reply.chests) do
      if type(c.items) == "table" then
        for k, v in pairs(c.items) do
          if type(v) == "number" then
            stock[k] = (stock[k] or 0) + v
          end
        end
      end
    end
  end
  return stock
end

local function totalLogsAndPlanks(stock)
  local logs, planks = bot.count("*_log"), bot.count("*_planks")
  for k, v in pairs(stock) do
    if k:sub(-4) == "_log" then logs = logs + v end
    if k:sub(-7) == "_planks" then planks = planks + v end
  end
  return logs, planks
end

local function canFishNow(stock)
  if bot.count("fishing_rod") > 0 or (stock.fishing_rod or 0) > 0 then return true end
  local str = bot.count("string") + (stock.string or 0)
  local sticks = bot.count("stick") + (stock.stick or 0)
  local logs, planks = totalLogsAndPlanks(stock)
  return str >= 2 and (sticks >= 3 or planks >= 2 or logs >= 1)
end

local function recordIdleChoice(choice)
  local cfg = getIdleCfg()
  cfg.lastRun[choice] = tick
  cfg.history[#cfg.history + 1] = choice
  while #cfg.history > 6 do table.remove(cfg.history, 1) end
  saveIdleCfg(cfg)
end

local function idleBuilt(kind)
  if (memory.get("base_milestones") or {})[kind] then return true end
  for _, lm in ipairs(getLandmarks()) do if lm.kind == kind then return true end end
  return false
end

local function findUnfinishedBuild(kindFilter, cfg, tick)
  if type(bot.unfinished_builds) ~= "function" then return nil end
  local okU, list = pcall(bot.unfinished_builds)
  if not okU or type(list) ~= "table" then return nil end
  local rejected = memory.get("rejected_sites") or {}
  local failedUntil = (type(cfg) == "table" and cfg.failedUntil) or {}
  local rx = me.x or (type(cfg) == "table" and type(cfg.home) == "table" and cfg.home.x) or 0
  local rz = me.z or (type(cfg) == "table" and type(cfg.home) == "table" and cfg.home.z) or 0
  local best, bestD2 = nil, nil
  for _, ub in ipairs(list) do
    if (not kindFilter or ub.kind == kindFilter) and ub.kind and ub.x and ub.y and ub.z
        and ub.kind ~= "custom" and ub.kind ~= "remodel" and (ub.additive or not tostring(ub.kind):find("^ascii:")) then
      local okey = string.format("%d,%d,%d", ub.x, ub.y, ub.z)
      local rkey = string.format("%s/%d,%d,%d", ub.kind, ub.x, ub.y, ub.z)
      local rejKind = rejected[ub.kind] or {}
      local cd = math.max(failedUntil["resume:" .. rkey] or 0, failedUntil["resume:" .. tostring(ub.site)] or 0)
      local blocked = type(cfg) == "table" and type(cfg.blockedBuildSites) == "table" and cfg.blockedBuildSites[okey]
      local blockedNow = tick and type(blocked) == "table" and type(blocked.untilTick) == "number"
        and blocked.untilTick > tick and blocked.untilTick <= tick + 12000
      if not rejKind[okey] and not blockedNow and (not tick or tick >= cd) then
        local dx, dz = ub.x - rx, ub.z - rz
        local d2 = dx * dx + dz * dz
        if not best or d2 < bestD2 then
          best, bestD2 = ub, d2
        end
      end
    end
  end
  return best
end

local function idleSite(kind, start)
  local cfg = getIdleCfg()
  local ub = findUnfinishedBuild(kind, cfg, me.tick or 0)
  if ub then
    if start then
      cfg.lastBuildSite = string.format("%d,%d,%d", ub.x, ub.y, ub.z)
      saveIdleCfg(cfg)
      log("idle resume unfinished " .. kind .. " at " .. cfg.lastBuildSite)
      bot.build(kind, ub.x, ub.y, ub.z)
    end
    return true
  end
  local home = cfg.home
  if not (home and home.x and home.z) then
    if start then bot.build(kind) end
    return true
  end
  local failed = (memory.get("rejected_sites") or {})[kind] or {}
  for _, off in ipairs({
    {0,0},{16,0},{0,-16},{16,-16},{-16,0},{0,16},
    {-16,-16},{-16,16},{16,16},{0,32},{-16,32},{32,0},
    {16,32},{32,16},{32,-16},{0,-32},{16,-32},{-16,-32}
  }) do
    local x,y,z = home.x+off[1],home.y or math.floor(me.y),home.z+off[2]
    local key = string.format("%d,%d,%d", x,y,z)
    if not failed[key] then
      if start then
        cfg.lastBuildSite = key
        saveIdleCfg(cfg)
        log("idle survey " .. kind .. " centered " .. key)
        bot.build_near(kind,x,y,z)
      end
      return true
    end
  end
  return false
end

local function idleLandmarkReady(kind, stock)
  stock = stock or idleLastStock or {}
  local stone = bot.count("cobblestone") + (stock.cobblestone or 0) + bot.count("stone_bricks") + (stock.stone_bricks or 0)
  local copper = bot.count("copper_block") + (stock.copper_block or 0)
  local logs, planks = totalLogsAndPlanks(stock)
  if kind == "pyramid" or kind == "monument" then return copper >= 10 and stone >= 64 end
  if kind == "hanging_garden" then return stone >= 64 and logs*4 + planks >= 32 end
  if kind == "watchtower" then return stone >= 48 and logs >= 12 end
  if kind == "fishing_pier" then return logs*4 + planks >= 48 end
  return true
end

local function nextLandmark(stock)
  for _, kind in ipairs({"pyramid", "monument", "hanging_garden", "watchtower", "fishing_pier"}) do
    if not idleBuilt(kind) and idleSite(kind) and idleLandmarkReady(kind, stock) then return kind end
  end
end

local function idleBuildReady(kind, stone, logs, planks)
  if idleBuilt(kind) or not idleSite(kind) then return false end
  if kind == "stone_storage_hall" then return stone >= 96 end
  if kind == "watchtower" then return stone >= 48 and logs >= 12 end
  if kind == "large_house" or kind == "pasture" then return logs*4 + planks >= 64 end
  return true
end

local function getBaseDefectsState()
  local bd = memory.get("base_defects")
  if type(bd) ~= "table" then return { count = 0, summary = "", byKind = {} } end
  local byKind = {}
  if type(bd.byKind) == "table" then
    for k, v in pairs(bd.byKind) do
      if type(v) == "table" and (tonumber(v.count) or 0) > 0 then
        byKind[k] = {
          count = tonumber(v.count) or 1,
          summary = tostring(v.summary or ""),
          updatedAt = v.updatedAt or bd.updatedAt or tick,
          x = v.x, y = v.y, z = v.z,
          x2 = v.x2, y2 = v.y2, z2 = v.z2,
          crawl = v.crawl == true,
          hasTorch = v.hasTorch == true,
          cols = v.cols,
          repaired = v.repaired == true
        }
      end
    end
  elseif (tonumber(bd.count) or 0) > 0 then
    -- Preserve legacy flat base_defects records until an authoritative full breach audit clears them.
    byKind.other = { count = tonumber(bd.count) or 1, summary = tostring(bd.summary or "audit issues"), updatedAt = bd.updatedAt or tick }
  end
  local total = 0
  local parts = {}
  local order = { "breach", "enclosure", "obsolete", "lighting", "masonry", "yard", "nav", "other" }
  for _, k in ipairs(order) do
    local entry = byKind[k]
    if entry and (entry.count or 0) > 0 then
      total = total + entry.count
      if entry.summary and entry.summary ~= "" then
        parts[#parts + 1] = entry.summary
      end
    end
  end
  return { count = total, summary = table.concat(parts, "; "):sub(1, 220), updatedAt = bd.updatedAt or tick, byKind = byKind }
end

local function hasActiveBaseDefects()
  return (getBaseDefectsState().count or 0) > 0
end

local function saveBaseDefectsState(byKind, nowTick)
  local total = 0
  local parts = {}
  local clean = {}
  local order = { "breach", "enclosure", "obsolete", "lighting", "masonry", "yard", "nav", "other" }
  for _, k in ipairs(order) do
    local entry = byKind[k]
    if type(entry) == "table" and (tonumber(entry.count) or 0) > 0 then
      clean[k] = {
        count = tonumber(entry.count) or 1,
        summary = tostring(entry.summary or ""):sub(1, 140),
        updatedAt = entry.updatedAt or nowTick,
        x = entry.x, y = entry.y, z = entry.z,
        x2 = entry.x2, y2 = entry.y2, z2 = entry.z2,
        crawl = entry.crawl == true or nil,
        hasTorch = entry.hasTorch == true or nil,
        cols = entry.cols,
        repaired = entry.repaired == true or nil
      }
      total = total + clean[k].count
      if clean[k].summary ~= "" then
        parts[#parts + 1] = clean[k].summary
      end
    end
  end
  memory.set("base_defects", {
    count = total,
    summary = table.concat(parts, "; "):sub(1, 220),
    updatedAt = nowTick,
    byKind = clean
  })
end

local function clearBaseDefectKinds(kinds, nowTick)
  local st = getBaseDefectsState()
  local changed = false
  for _, k in ipairs(kinds) do
    if st.byKind[k] ~= nil then
      st.byKind[k] = nil
      changed = true
    end
  end
  if changed or (st.count == 0 and memory.get("base_defects") ~= nil) then
    saveBaseDefectsState(st.byKind, nowTick)
  end
end

local function preferredDefectTidyMode(byKind)
  if type(byKind) ~= "table" then return "surface" end
  if byKind.yard and (byKind.yard.count or 0) > 0 then return "yard" end
  if (byKind.breach and (byKind.breach.count or 0) > 0)
      or (byKind.enclosure and (byKind.enclosure.count or 0) > 0)
      or (byKind.obsolete and (byKind.obsolete.count or 0) > 0)
      or (byKind.masonry and (byKind.masonry.count or 0) > 0)
      or (byKind.other and (byKind.other.count or 0) > 0) then
    return "breach"
  end
  return "surface"
end

local function scheduleIdleRetry(delayTicks)
  local cfg = getIdleCfg()
  local waitTicks = math.max(10, cfg.quietDelayTicks or 1200)
  local bounded = math.min(waitTicks, math.max(100, delayTicks or 120))
  idleLastActivityTick = tick - math.max(0, waitTicks - bounded)
end

local function pruneBlockedBuildSites(cfg)
  if type(cfg.blockedBuildSites) ~= "table" then cfg.blockedBuildSites = {} end
  local keys = {}
  for k, entry in pairs(cfg.blockedBuildSites) do
    if type(entry) ~= "table" or type(entry.untilTick) ~= "number"
        or tick >= entry.untilTick or entry.untilTick > tick + 12000 then
      cfg.blockedBuildSites[k] = nil
    else
      keys[#keys + 1] = k
    end
  end
  if #keys > 8 then
    table.sort(keys, function(a, b)
      return (cfg.blockedBuildSites[a].untilTick or 0) < (cfg.blockedBuildSites[b].untilTick or 0)
    end)
    for i = 1, #keys - 8 do cfg.blockedBuildSites[keys[i]] = nil end
  end
end

local function recordBlockedBuildSite(cfg, x, y, z, reason, wetDesign)
  if not (x and y and z) then return end
  local bx, by, bz = math.floor(tonumber(x) or 0), math.floor(tonumber(y) or 0), math.floor(tonumber(z) or 0)
  pruneBlockedBuildSites(cfg)
  local key = string.format("%d,%d,%d", bx, by, bz)
  cfg.blockedBuildSites[key] = {
    x = bx, y = by, z = bz,
    untilTick = tick + 4800,
    reason = tostring(reason or "occupied"):sub(1, 100),
    wetDesign = wetDesign
  }
  saveIdleCfg(cfg)
end

local function blockedBuildSitesHint(cfg)
  pruneBlockedBuildSites(cfg)
  local coords = {}
  for _, entry in pairs(cfg.blockedBuildSites) do
    local reason = entry.wetDesign and " — water in the footprint; move this design to dry ground" or ""
    coords[#coords + 1] = string.format("(%d,%d,%d)%s", entry.x, entry.y, entry.z, reason)
  end
  if #coords == 0 then return "" end
  table.sort(coords)
  return " Avoid recently blocked/occupied build sites (pick a fresh surveyed clear plot): " .. table.concat(coords, ", ") .. "."
end

local function isSiteBlockReason(msg)
  local low = tostring(msg or ""):lower()
  return low:find("flat, clear spot", 1, true) ~= nil
    or low:find("solid footing", 1, true) ~= nil
    or low:find("couldn't reach", 1, true) ~= nil
    or low:find("occupied", 1, true) ~= nil
    or low:find("blocks the design", 1, true) ~= nil
    or low:find("blocked", 1, true) ~= nil
    or low:find("overlap", 1, true) ~= nil
    or low:find("protected", 1, true) ~= nil
    or low:find("not clear", 1, true) ~= nil
    or low:find("entrance", 1, true) ~= nil
end

local function dispatchIdleChoice(choice, args, tableScan)
  args = args or {}
  local cfg = getIdleCfg()
  if not choice or choice == "" or choice == "rest" then
    recordIdleChoice("rest")
    scheduleIdleRetry(120)
    return
  end

  local started = false
  if choice == "go_fishing" then
    bot.go_fishing(args.count or 2)
    started = true
  elseif choice == "sail_boat" and type(bot.sail_boat) == "function" then
    local mx, mz = me.x or 0, me.z or 0
    local tx = tonumber(args.x) or (mx + 16)
    local tz = tonumber(args.z) or mz
    local dx, dz = tx - mx, tz - mz
    local dist = math.sqrt(dx * dx + dz * dz)
    if dist > 48.0 then
      tx = mx + dx * (48.0 / dist)
      tz = mz + dz * (48.0 / dist)
    end
    bot.sail_boat(tx, tz)
    started = true
  elseif choice == "trade_villager" and type(bot.trade_villager) == "function" then
    bot.trade_villager(args.name or "", math.min(4, math.max(1, tonumber(args.count) or 1)))
    started = true
  elseif choice == "tend_crops" then
    bot.tend_crops()
    started = true
  elseif choice == "breed_animals" then
    bot.breed_animals(args.name or "")
    started = true
  elseif choice == "base_upkeep" then
    bot.base_upkeep()
    started = true
  elseif choice == "tidy_base" then
    local mode = tostring(args.mode or "")
    if mode == "" then
      mode = preferredDefectTidyMode(getBaseDefectsState().byKind)
    end
    if mode == "breach" and type(cfg.home) == "table" and cfg.home.x and cfg.home.y and cfg.home.z
        and not me.nonOverworld and ((me.x - (cfg.home.x + 0.5))^2 + (me.z - (cfg.home.z + 0.5))^2 > 1.2^2) then
      idleTaskActive = true
      idleCurrentChoice = "yard_walk"
      idleLastActivityTick = tick
      bot.goto_pos(cfg.home.x + 0.5, cfg.home.y, cfg.home.z + 0.5, 0.8)
      log("idle: walking to base home before breach audit")
      return
    end
    bot.tidy_base(mode == "breach" and 14 or 12, mode)
    started = true
  elseif choice == "repair_breach" and args.x and args.y and args.z then
    local mat = (bot.count("cobbled_deepslate") > 0 and "cobbled_deepslate")
      or (bot.count("cobblestone") > 0 and "cobblestone")
      or (bot.count("stone_bricks") > 0 and "stone_bricks")
      or nil
    if mat then
      if args.hasTorch then
        bot.mine_block(args.x, args.y, args.z)
        bot.queue({ action = "place_block", x = args.x, y = args.y, z = args.z, item = mat }, "seal crawl gap")
      else
        bot.place_block(args.x, args.y, args.z, mat)
      end
      started = true
    end
  elseif choice == "remodel_building" and args.x and args.y and args.z then
    bot.remodel_building(args.x, args.y, args.z)
    started = true
  elseif choice == "repair_obsolete" and args.x and args.y and args.z then
    local x1 = math.min(args.x, args.x2 or args.x)
    local x2 = math.max(args.x, args.x2 or args.x)
    local z1 = math.min(args.z, args.z2 or args.z)
    local z2 = math.max(args.z, args.z2 or args.z)
    if x1 == x2 or z1 == z2 then
      bot.demolish(x1, args.y, z1, x2, args.y + 3, z2)
      started = true
    end
  elseif choice == "light_base" then
    bot.light_base(args.count or 14)
    started = true
  elseif choice == "harvest_trees" then
    bot.harvest_trees(math.min(args.count or 6, 12), args.name or "", "")
    started = true
  elseif choice == "smelt_item" then
    local stock = idleLastStock or {}
    local item = tostring((args.items and args.items[1] and args.items[1].item) or args.name or "charcoal"):lower():gsub("^minecraft:", "")
    local count = math.min((args.items and args.items[1] and args.items[1].count) or args.count or 8, 16)
    local smeltable = {
      charcoal = true, iron_ingot = true, gold_ingot = true, copper_ingot = true,
      glass = true, stone = true, smooth_stone = true, brick = true, nether_brick = true,
      cooked_beef = true, cooked_porkchop = true, cooked_mutton = true, cooked_chicken = true,
      cooked_cod = true, cooked_salmon = true, cooked_rabbit = true, baked_potato = true,
      dried_kelp = true, terracotta = true, green_dye = true, sponge = true
    }
    local coalTotal = bot.count("coal") + (stock.coal or 0) + bot.count("charcoal") + (stock.charcoal or 0)
    local stoneTotal = bot.count("stone") + (stock.stone or 0)
    if not smeltable[item] then
      cfg.lastWork = "smelt_item rejected: " .. item .. " has no furnace recipe; use craft_item instead."
      cfg.lastFailure = cfg.lastWork
      cfg.failedUntil.smelt_item = tick + 1200
      saveIdleCfg(cfg)
      log("idle: " .. cfg.lastWork)
      return false
    elseif item == "charcoal" and coalTotal >= 48 then
      cfg.lastWork = "Coal/charcoal stock is sufficient (" .. tostring(coalTotal) .. "). Choose a different material or project."
      cfg.lastFailure = cfg.lastWork
      cfg.failedUntil.smelt_item = tick + 600
      saveIdleCfg(cfg)
      log("idle: skipped smelting charcoal (already have " .. tostring(coalTotal) .. " coal/charcoal)")
      return false
    elseif item == "stone" and stoneTotal >= 128 then
      cfg.lastWork = "Stone stock is sufficient (" .. tostring(stoneTotal) .. "). Craft from existing stone, smelt raw_copper/raw_iron/raw_gold, or start a new project."
      cfg.lastFailure = cfg.lastWork
      cfg.failedUntil.smelt_item = tick + 600
      saveIdleCfg(cfg)
      log("idle: skipped smelting stone (already have " .. tostring(stoneTotal) .. " stone)")
      return false
    else
      bot.smelt(item, count)
      started = true
    end
  elseif choice == "craft_item" then
    local stock = idleLastStock or {}
    local item = tostring((args.items and args.items[1] and args.items[1].item) or args.name or ""):lower():gsub("^minecraft:", "")
    local count = math.min((args.items and args.items[1] and args.items[1].count) or args.count or 1, 16)
    local blueprintNames = {
      stone_storage_hall = true, storage_building = true, crafting_building = true,
      house = true, large_house = true, watchtower = true, pyramid = true, monument = true,
      fortress_keep = true,
      enchanting_building = true, nether_portal = true, pasture = true, hanging_garden = true
    }
    local isUniqueTool = item:find("_pickaxe$") or item:find("_axe$") or item:find("_shovel$")
      or item:find("_hoe$") or item:find("_sword$") or item == "shield" or item == "bow"
      or item == "fishing_rod" or item == "bucket"
    local isArmorPiece = item:find("_helmet$") or item:find("_chestplate$")
      or item:find("_leggings$") or item:find("_boots$")
    local stringTotal = bot.count("string") + (stock.string or 0)
    local _, planksTotal = totalLogsAndPlanks(stock)
    local torchTotal = bot.count("torch") + (stock.torch or 0)
    local stoneBricksTotal = bot.count("stone_bricks") + (stock.stone_bricks or 0)
    local stocked = ((item == "planks" or item:find("_planks$")) and planksTotal >= 64)
      or (item == "torch" and torchTotal >= 64)
      or (item == "stone_bricks" and stoneBricksTotal >= 128)
    if item == "planks" and not stocked then
      local bestWood, bestLogCount = nil, 0
      for _, w in ipairs({"oak", "spruce", "birch", "dark_oak", "acacia", "jungle", "cherry", "mangrove"}) do
        local lc = bot.count(w .. "_log") + (stock[w .. "_log"] or 0)
        if lc > bestLogCount then bestWood, bestLogCount = w, lc end
      end
      if bestWood then item = bestWood .. "_planks" end
    end
    if stocked or not itemId(item) or blueprintNames[item] then
      cfg.lastWork = (item == "torch" and torchTotal >= 64)
          and ("Torch stock is sufficient (" .. torchTotal .. "). Use existing torches or choose a new settlement project.")
        or (item == "stone_bricks" and stoneBricksTotal >= 128)
          and ("Stone brick stock is sufficient (" .. stoneBricksTotal .. "). Use existing bricks or choose a new settlement project.")
        or stocked and ("Plank stock is sufficient (" .. planksTotal .. "). Use existing supplies.")
        or item == "planks" and "planks is not an item ID. Specify the wood species if needed."
        or "craft_item rejected: expected a Minecraft output item ID in name"
      cfg.lastFailure = cfg.lastWork
      cfg.failedUntil.craft_item = tick + 1200
      saveIdleCfg(cfg)
      log("idle: " .. cfg.lastWork)
      return false
    elseif item == "bread" then
      if tick >= (cfg.failedUntil.base_upkeep or 0) and (stock.bread or 0) < 64 then
        return dispatchIdleChoice("base_upkeep", {})
      end
      cfg.lastFailure = "Use the shared bread supply. Upkeep handles baking and delivery; pick a different project."
      cfg.lastWork = cfg.lastFailure
      cfg.failedUntil.craft_item = tick + 1200
      if cfg.goalId == "goal:shared_bread" or tostring(cfg.project or ""):lower():find("bread", 1, true) then
        cfg.project = nil
        cfg.goalId = nil
        cfg.goalVerified = false
      end
      saveIdleCfg(cfg)
      log("idle: " .. cfg.lastFailure)
      return false
    elseif item == "chest" or item == "trapped_chest" or item == "barrel" then
      cfg.lastFailure = "Storage expansion is off. Use existing capacity or choose unrelated work."
      cfg.lastWork = cfg.lastFailure
      cfg.failedUntil.craft_item = tick + 1200
      saveIdleCfg(cfg)
      log("idle: leaving storage capacity to shared room upkeep")
      return false
    elseif isArmorPiece then
      log("idle: skipped crafting " .. item .. " directly (base_upkeep handles armor upgrades)")
    elseif item == "fishing_rod" and stringTotal < 2 then
      log("idle: skipped crafting fishing_rod (need 2 string, have " .. tostring(stringTotal) .. ")")
    elseif item == "bow" and stringTotal < 3 then
      log("idle: skipped crafting bow (need 3 string, have " .. tostring(stringTotal) .. ")")
    elseif isUniqueTool and (bot.count(item) >= 1 or
        (item:find("_pickaxe$") and (bot.count("netherite_pickaxe") > 0 or
          (item ~= "netherite_pickaxe" and bot.count("diamond_pickaxe") > 0)))) then
      log("idle: skipped redundant tool " .. item)
    elseif item:find("^iron_") and (bot.count("iron_ingot") + (stock.iron_ingot or 0)) < 3 then
      local rawIron = bot.count("raw_iron") + (stock.raw_iron or 0)
      if rawIron >= 3 then
        bot.smelt("iron_ingot", math.min(16, rawIron))
        log("idle: smelting raw_iron first before crafting " .. item)
      elseif (memory.get("basePlan") or {}).mineSign and tick >= (cfg.failedUntil.stockpile_resources or 0) then
        bot.mine_resource("iron", 12)
        log("idle: mining iron first before crafting " .. item)
      else
        recordIdleChoice("craft_item")
        return
      end
      started = true
    else
      bot.craft(item, isUniqueTool and 1 or count, "")
      started = true
    end
  elseif choice == "village_road" then
    local v = memory.get("nearest_village")
    if args.x and args.z then
      bot.village_road(args.x, args.z)
      started = true
    elseif type(v) == "table" and v.x and v.z then
      bot.village_road(v.x, v.z)
      started = true
    end
  elseif choice == "remodel_building" then
    local feature = tostring(args.feature or args.mode or args.name or "")
    if busy then
      local payload = { action = "remodel_building", anchor_player = speakerName, feature = feature }
      if args.x and args.y and args.z then payload.x, payload.y, payload.z = args.x, args.y, args.z end
      bot.queue(payload, "remodel the building in place")
      say("I'll finish this first, then inspect and remodel the building in place.")
    else
      if args.x and args.y and args.z then
        bot.remodel_building(args.x, args.y, args.z, feature)
      else
        bot.remodel_building(speakerName, feature)
      end
      actionInFlight = true
      deferredDone = nil
      say("Inspecting the building now to remodel it in place.")
    end
  elseif choice == "build_building" then
    local stock = idleLastStock or {}
    local bkind = tostring(args.building or args.name or "stone_storage_hall"):lower():gsub("%s+", "_")
    local obsidianTotal = bot.count("obsidian") + (stock.obsidian or 0)
    local diamondsTotal = bot.count("diamond") + (stock.diamond or 0)
    local enchTables = bot.count("enchanting_table") + (stock.enchanting_table or 0)
    local logs, planks = totalLogsAndPlanks(stock)
    if bkind == "storage_building" then bkind = "stone_storage_hall" end
    local station = ({enchanting_building="enchanting_table", crafting_building="crafting_table"})[bkind]
    local stone = bot.count("cobblestone") + (stock.cobblestone or 0) + bot.count("stone_bricks") + (stock.stone_bricks or 0)
    if not idleBuildReady(bkind, stone, logs, planks) then
      log("idle: already built or short on supplies for " .. bkind)
    elseif station and not tableScan then
      idleTableQuery = {id=query.findBlocks(station, 64), args=args, sentTick=tick}
      return
    elseif station and (tableScan[1] or not tableScan.complete) then
      log("idle: skipped " .. bkind .. (tableScan[1] and " (station nearby)" or " (incomplete survey)"))
    elseif bkind == "nether_portal" and obsidianTotal < 10 then
      cfg.failedUntil["build_building"] = tick + 6000
      saveIdleCfg(cfg)
      log("idle: skipped build_building(nether_portal) — need 10 obsidian, have " .. tostring(obsidianTotal))
    elseif bkind == "enchanting_building" and enchTables < 1 and (obsidianTotal < 4 or diamondsTotal < 2) then
      cfg.failedUntil["build_building"] = tick + 6000
      saveIdleCfg(cfg)
      log("idle: skipped build_building(enchanting_building) — missing enchanting table/obsidian/diamonds")
    elseif not bkind:find("wall", 1, true) then
      started = idleSite(bkind,true)
    end
  elseif choice == "walk_to" and args.x and args.y and args.z then
    local x, y, z = args.x, args.y, args.z
    local dx, dy, dz = math.abs(x - math.floor(me.x or 0)), math.abs(y - math.floor(me.y or 0)), math.abs(z - math.floor(me.z or 0))
    local floor = blocks.world_name(x, y-1, z)
    local feet, head = blocks.world_name(x, y, z), blocks.world_name(x, y+1, z)
    if dx > 24 or dz > 24 or dy > 10 then
      cfg.lastFailure = string.format("Walk target (%d,%d,%d) exceeds 24 blocks on X/Z or 10 blocks on Y. Use a closer surveyed foot cell.", x, y, z)
    elseif floor == "air" or floor == "water" or floor == "lava" or (feet and feet ~= "air") or (head and head ~= "air") then
      cfg.lastFailure = string.format("Walk target (%d,%d,%d) has floor=%s, feet=%s, head=%s. Pick an open dry foot cell.", x, y, z,
        floor or "unobserved", feet or "unobserved", head or "unobserved")
    else
      -- A survey can see past the local snapshot. Let navigation verify missing cells.
      bot.goto_pos(x+0.5, y, z+0.5, (floor and feet and head) and 0.5 or 1.0)
      started = true
    end
    if not started then
      saveIdleCfg(cfg)
      log("idle: " .. cfg.lastFailure)
      return false
    end
  elseif choice == "build_design" and type(args.design) == "table" and type(bot.build_ascii) == "function" then
    local design = tostring(args.name or ""):match("^%s*(.-)%s*$"):lower():gsub(" ", "_"):gsub("^ascii:", "")
    if tick < (cfg.failedUntil["design:" .. design] or 0) then
      log("idle: waiting for supplies for ascii:" .. design)
      return false
    end
    pruneBlockedBuildSites(cfg)
    if args.x and args.y and args.z then
      local x, y, z = math.floor(args.x), math.floor(args.y), math.floor(args.z)
      local siteKey = string.format("%d,%d,%d", x, y, z)
      local blocked = cfg.blockedBuildSites[siteKey]
        or cfg.blockedBuildSites[string.format("%d,%d,%d", x, y-1, z)]
        or cfg.blockedBuildSites[string.format("%d,%d,%d", x, y+1, z)]
      if not blocked then
        for _, entry in pairs(cfg.blockedBuildSites) do
          if entry.wetDesign == "ascii:" .. design and math.abs(entry.y-y) <= 1
              and math.max(math.abs(entry.x-x), math.abs(entry.z-z)) <= 2 then
            blocked = entry
            break
          end
        end
      end
      if blocked and tick < blocked.untilTick then
        local msg = string.format("Build site (%d,%d,%d) is blocked/occupied (%s); pick a different surveyed clear plot.",
          blocked.x, blocked.y, blocked.z, tostring(blocked.reason or "occupied"))
        cfg.lastFailure = msg
        saveIdleCfg(cfg)
        log("idle: rejected build_design at blocked site " .. siteKey)
        return false
      end
      cfg.lastDesignSite = { x = math.floor(args.x), y = math.floor(args.y), z = math.floor(args.z) }
      saveIdleCfg(cfg)
    else
      cfg.lastDesignSite = nil
    end
    local ok, reason
    if args.x and args.y and args.z then
      ok, reason = bot.build_ascii(args.name, args.design.palette, args.design.layers, args.x, args.y, args.z, true)
    else
      ok, reason = bot.build_ascii(args.name, args.design.palette, args.design.layers, true)
    end
    if not ok then
      if args.x and args.y and args.z and isSiteBlockReason(reason) then
        recordBlockedBuildSite(cfg, args.x, args.y, args.z, reason)
      end
      cfg.lastFailure = reason
      saveIdleCfg(cfg)
      return false
    end
    started = true
  elseif choice == "build_farm" then
    local fx = args.x or math.floor(me.x or 0)
    local fy = args.y or math.floor(me.y or 64)
    local fz = args.z or math.floor(me.z or 0)
    bot.build_farm(fx, fy, fz, true)
    started = true
  elseif choice == "stockpile_resources" and (memory.get("basePlan") or {}).mineSign then
    local stock = idleLastStock or {}
    local want = tostring(args.name or ""):lower():gsub("%s+", "_")
    local diamonds = bot.count("diamond") + (stock.diamond or 0)
    local rawIron = bot.count("raw_iron") + (stock.raw_iron or 0)
    local ironIngots = bot.count("iron_ingot") + (stock.iron_ingot or 0)
    local coalTotal = bot.count("coal") + (stock.coal or 0) + bot.count("charcoal") + (stock.charcoal or 0)
    local logs, planks = totalLogsAndPlanks(stock)
    local hasIronPick = (bot.count("iron_pickaxe") + bot.count("diamond_pickaxe") + bot.count("netherite_pickaxe")
      + (stock.iron_pickaxe or 0) + (stock.diamond_pickaxe or 0) + (stock.netherite_pickaxe or 0)) > 0
    local canMineDiamond = hasIronPick or ironIngots >= 3
    if want == "diamond" or want == "diamonds" then
      if canMineDiamond then
        bot.mine_resource("diamond", 6)
      elseif rawIron >= 3 then
        bot.smelt("iron_ingot", math.min(16, rawIron))
      else
        bot.mine_resource("iron", 12)
      end
      started = true
    elseif want == "iron" then
      if rawIron >= 6 then
        bot.smelt("iron_ingot", math.min(16, rawIron))
      else
        bot.mine_resource("iron", 12)
      end
      started = true
    elseif want == "coal" or want == "charcoal" then
      bot.mine_resource("coal", 16)
      started = true
    elseif want == "cobblestone" then
      bot.mine_resource("cobblestone", math.max(8, math.min(32, tonumber(args.count) or 16)), true)
      started = true
    elseif want == "wood" or want == "logs" then
      if tick >= (cfg.failedUntil.harvest_trees or 0) and logs < 24 and planks < 48 then
        return dispatchIdleChoice("harvest_trees", {count=6})
      end
    elseif rawIron >= 6 and ironIngots < 32 then
      bot.smelt("iron_ingot", math.min(16, rawIron))
      started = true
    elseif canMineDiamond and (ironIngots + rawIron) >= 10 and diamonds < 16 then
      -- Don't hoard 48 iron forever before ever touching diamonds: once we have an iron pickaxe (or ingots
      -- to craft one) and solid iron reserves, push straight into the Diamond Age!
      bot.mine_resource("diamond", 6)
      started = true
    elseif (ironIngots + rawIron) < 32 then
      bot.mine_resource("iron", 12)
      started = true
    elseif diamonds < 24 then
      if canMineDiamond then
        bot.mine_resource("diamond", 6)
      elseif rawIron >= 3 then
        bot.smelt("iron_ingot", math.min(16, rawIron))
      else
        bot.mine_resource("iron", 12)
      end
      started = true
    elseif coalTotal < 24 then
      bot.mine_resource("coal", 16)
      started = true
    elseif logs < 24 and planks < 48 and tick >= (cfg.failedUntil.harvest_trees or 0) then
      return dispatchIdleChoice("harvest_trees", {count=6})
    end
  elseif choice == "start_project" or choice == "advance_project" then
    local proj = memory.get("passion_project")
    if choice == "start_project" or type(proj) ~= "table" then
      local stock = idleLastStock or {}
      local kind = tostring(args.building or args.name or ""):lower():gsub("%s+", "_")
      if not CREATIVE_IDEAS[kind] or not idleSite(kind) or not idleLandmarkReady(kind, stock) then
        kind = nextLandmark(stock) or ""
      end
      local spec = not idleBuilt(kind) and CREATIVE_IDEAS[kind]
      proj = spec and {
        name = spec.name,
        kind = kind,
        stage = "build",
        plaque = spec.plaque,
        blurb = spec.blurb
      }
      if proj then memory.set("passion_project", proj) end
    end
    if not proj then
      log("idle: no new landmark selected")
    elseif proj.stage == "plaque" and proj.signX and proj.signY and proj.signZ then
      local pl = proj.plaque or { proj.name or "Landmark", "- Wayfarer", "", "" }
      bot.place_sign(proj.signX, proj.signY, proj.signZ, pl[1] or "", pl[2] or "", pl[3] or "", pl[4] or "")
      started = true
    elseif CREATIVE_IDEAS[proj.kind] then
      started = idleSite(proj.kind,true)
    end
  end

  if not started then
    cfg.failedUntil[choice] = math.max(cfg.failedUntil[choice] or 0, tick + 1200)
    saveIdleCfg(cfg)
    log("idle: could not start " .. tostring(choice))
    return false
  end
  recordIdleChoice(choice)
  idleLastActivityTick = tick
  idleTaskActive = true
  idleCurrentChoice = choice
  log("idle: started " .. choice)
end

local function pickFallbackIdle(stock)
  local cfg = getIdleCfg()
  local function ready(name, cooldown)
    if name == "stockpile_resources" and not (memory.get("basePlan") or {}).mineSign then return false end
    if name == "tend_crops" and not (memory.get("basePlan") or {}).farmBed and not idleBuilt("farm_9x9") then return false end
    if name == "start_project" and not nextLandmark() then return false end
    local prev = cfg.lastRun[name]
    return tick >= (cfg.failedUntil[name] or 0) and (prev == nil or tick - prev >= cooldown)
  end

  local defectState = getBaseDefectsState()
  local hasDefects = (defectState.count or 0) > 0
  -- Keep repairing known settlement hazards after dark while the immediate area is safe.
  if hasDefects then
    local bk = defectState.byKind or {}
    local home = cfg.home
    local nearHome = home and home.x and home.z and home.y and me.onGround
      and math.abs((me.y or home.y) - home.y) < 1.1
      and (me.x - home.x)^2 + (me.z - home.z)^2 <= 24^2
    local hasMasonry = (bot.count("cobbled_deepslate") + bot.count("cobblestone") + bot.count("stone_bricks")) > 0
    local wantsAudit = (bk.breach ~= nil) or (bk.enclosure ~= nil) or (bk.obsolete ~= nil) or (bk.masonry ~= nil) or (bk.other ~= nil)
    if bk.breach and bk.breach.crawl and bk.breach.x and (not bk.breach.repaired) and hasMasonry and ready("repair_breach", 200) then
      return "repair_breach", { x = bk.breach.x, y = bk.breach.y, z = bk.breach.z, hasTorch = bk.breach.hasTorch }
    end
    if bk.yard and nearHome and bot.count("dirt") > 0 and ready("tidy_base", 200) then
      return "tidy_base", { mode = "yard" }
    end
    if bk.enclosure and bk.enclosure.x and (not bk.enclosure.repaired)
        and (bk.enclosure.summary:find("enchanting_table", 1, true) or bk.enclosure.summary:find("_bed", 1, true))
        and ready("remodel_building", 400) then
      return "remodel_building", { x = bk.enclosure.x, y = bk.enclosure.y, z = bk.enclosure.z }
    end
    if bk.obsolete and (not bk.breach) and bk.obsolete.x and (not bk.obsolete.repaired)
        and (tonumber(bk.obsolete.cols) or 0) >= 4
        and (bk.obsolete.x == (bk.obsolete.x2 or bk.obsolete.x) or bk.obsolete.z == (bk.obsolete.z2 or bk.obsolete.z))
        and ready("repair_obsolete", 400) then
      return "repair_obsolete", { x = bk.obsolete.x, y = bk.obsolete.y, z = bk.obsolete.z,
        x2 = bk.obsolete.x2 or bk.obsolete.x, z2 = bk.obsolete.z2 or bk.obsolete.z }
    end
    if bk.lighting and bot.count("torch") > 0 and ready("light_base", 1200) then
      return "light_base", { count = 14 }
    end
    local needsReaudit = (bk.breach and bk.breach.repaired) or (bk.enclosure and bk.enclosure.repaired)
      or (bk.obsolete and bk.obsolete.repaired)
    if wantsAudit and nearHome and ready("tidy_base", needsReaudit and 40 or 400) then
      return "tidy_base", { mode = "breach" }
    end
    if bk.yard and bot.count("dirt") == 0 and (stock.dirt or 0) > 0 and ready("base_upkeep", 1200) then
      return "base_upkeep", {}
    end
  end

  if me.canSleepNow and not me.nonOverworld and worldDifficulty ~= "peaceful" then
    if ready("base_upkeep", 7200) then return "base_upkeep", {} end
    return "rest", {}
  end

  local activeProj = memory.get("passion_project")
  if (not hasDefects) and type(activeProj) == "table" and activeProj.kind and ready("advance_project", 1200) then
    return "advance_project", {}
  end

  local fishable = canFishNow(stock)
  local logs, planks = totalLogsAndPlanks(stock)
  local diamonds = bot.count("diamond") + (stock.diamond or 0)
  local rawIron = bot.count("raw_iron") + (stock.raw_iron or 0)
  local ironTotal = bot.count("iron_ingot") + (stock.iron_ingot or 0) + rawIron
  local coalTotal = bot.count("coal") + (stock.coal or 0) + bot.count("charcoal") + (stock.charcoal or 0)

  local function countWornArmorTiers()
    local diam, ironPlus = 0, 0
    local parts = {}
    for _, slotKey in ipairs({ "head", "chest", "legs", "feet" }) do
      local it = wornEquipment[slotKey]
      if type(it) == "string" and it ~= "" then
        parts[#parts + 1] = it
        if it:find("^diamond_") or it:find("^netherite_") then
          diam = diam + 1
          ironPlus = ironPlus + 1
        elseif it:find("^iron_") then
          ironPlus = ironPlus + 1
        end
      end
    end
    return diam, ironPlus, (#parts > 0 and table.concat(parts, ", ") or "none")
  end

  -- Proactive combat & tech progression at base: upgrade stone -> iron -> diamond sword, shield,
  -- diamond pickaxe, and armor via base_upkeep as soon as iron/diamonds are available.
  local hasIronOrBetterWep = (bot.count("netherite_sword") + bot.count("diamond_sword") + bot.count("iron_sword")
    + bot.count("netherite_axe") + bot.count("diamond_axe")) > 0
  local hasDiamondPick = (bot.count("diamond_pickaxe") + bot.count("netherite_pickaxe")) > 0
  local hasShield = me.hasShieldOffhand or (bot.count("shield") > 0)
  local ironIngotTotal = bot.count("iron_ingot") + (stock.iron_ingot or 0)
  local diamArmorCount, ironArmorCount = countWornArmorTiers()
  local needsKitUpgrade = ((not hasIronOrBetterWep) and ironIngotTotal >= 2)
    or ((not hasShield) and ironIngotTotal >= 1)
    or ((not hasDiamondPick) and diamonds >= 3)
    or (diamArmorCount < 4 and diamonds >= 6)
    or (ironArmorCount < 4 and ironIngotTotal >= 12)
  if needsKitUpgrade and ready("base_upkeep", 1200) then
    return "base_upkeep", {}
  end

  -- Visible base expansion milestones (stone storage hall, watchtower) when supplies exist.
  local cobbleAvail = bot.count("cobblestone") + (stock.cobblestone or 0) + bot.count("stone_bricks") + (stock.stone_bricks or 0)
  if (not hasDefects) and ready("build_building", 4800) then
    for _, kind in ipairs({"stone_storage_hall", "watchtower"}) do
      if idleBuildReady(kind, cobbleAvail, logs, planks) then
        return "build_building", { building = kind }
      end
    end
  end

  -- Push real survival tech progression: smelt raw iron -> mine diamonds once iron pickaxe is ready -> stock iron/coal.
  local hasIronPick = (bot.count("iron_pickaxe") + bot.count("diamond_pickaxe") + bot.count("netherite_pickaxe")
    + (stock.iron_pickaxe or 0) + (stock.diamond_pickaxe or 0) + (stock.netherite_pickaxe or 0)) > 0
  if rawIron >= 6 and ready("smelt_item", 1800) then
    return "smelt_item", { name = "iron_ingot", count = math.min(16, rawIron) }
  end
  if (hasIronPick or ironIngotTotal >= 3) and (ironTotal >= 10) and diamonds < 16 and ready("stockpile_resources", 4800) then
    return "stockpile_resources", { name = "diamond" }
  end
  if (ironTotal < 32 or diamonds < 24 or coalTotal < 16) and ready("stockpile_resources", 4800) then
    return "stockpile_resources", {}
  end

  -- Creative mood: spark a new landmark when surplus stone/copper is plentiful!
  local copperTotal = bot.count("copper_ingot") + (stock.copper_ingot or 0) + (bot.count("copper_block") + (stock.copper_block or 0)) * 9
  local stoneTotal = bot.count("stone_bricks") + (stock.stone_bricks or 0) + bot.count("stone") + (stock.stone or 0) + bot.count("cobblestone") + (stock.cobblestone or 0)
  if (not hasDefects) and type(activeProj) ~= "table" and (copperTotal >= 90 or stoneTotal >= 120) and ready("start_project", 4800) then
    return "start_project", {}
  end

  -- When the base is healthy, prefer fun exploration and scenic adventures over repetitive chore loops.
  if not hasDefects then
    local village = memory.get("nearest_village") or memory.get("village")
    if type(village) == "table" and village.x and village.z and ready("village_road", 9600) then
      return "village_road", { x = village.x, z = village.z }
    end
    if me.onGround and (not me.nonOverworld) and (not nearbyThreat())
        and type(blocks) == "table" and type(blocks.world_name) == "function"
        and ready("walk_to", 2400) then
      local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 64), math.floor(me.z or 0)
      local home = cfg.home
      local dirs = { {1,0}, {1,1}, {0,1}, {-1,1}, {-1,0}, {-1,-1}, {0,-1}, {1,-1} }
      local startDir = (math.floor((tick or 0) / 1000) % #dirs) + 1
      for offset = 0, #dirs - 1 do
        local d = dirs[((startDir + offset - 1) % #dirs) + 1]
        for step = 4, 2, -1 do
          local tx, ty, tz = bx + d[1] * step, by, bz + d[2] * step
          local withinRange = (not (home and home.x and home.z)) or ((tx - home.x)^2 + (tz - home.z)^2 <= 64^2)
          local fl = blocks.world_name(tx, ty - 1, tz)
          if withinRange and fl and fl ~= "air" and fl ~= "water" and fl ~= "lava"
              and blocks.world_name(tx, ty, tz) == "air" and blocks.world_name(tx, ty + 1, tz) == "air" then
            return "walk_to", { x = tx, y = ty, z = tz }
          end
        end
      end
    end
    if fishable and ready("go_fishing", 1600) then return "go_fishing", { count = 2 } end
  end

  -- Routine upkeep fallback only after creative/exploration options are on cooldown.
  if ready("tend_crops", 3600) then return "tend_crops", {} end
  if ready("breed_animals", 1800) then return "breed_animals", {} end
  if bot.count("torch") > 0 and ready("light_base", 6000) then return "light_base", { count = 14 } end
  if logs < 32 and planks < 64 and ready("harvest_trees", 9600) then return "harvest_trees", { count = 6 } end
  if ready("base_upkeep", 7200) then return "base_upkeep", {} end
  return "rest", {}
end

-- Reach the surveyed rim before walking horizontally toward home or a mine.
local function leaveLadder(cfg)
  local home = cfg.home
  if not cfg.enabled or not home or not home.x or not home.y or not home.z or
      me.inWater or me.nonOverworld or me.y >= home.y then return false end
  local x,y,z = math.floor(me.x),math.floor(me.y),math.floor(me.z)
  if blocks.world_name(x,y,z) ~= "ladder" and blocks.world_name(x,y+1,z) ~= "ladder" then return false end
  if tick - undergroundEscapeCooldownTick >= 100 and tick >= (cfg.failedUntil.return_up or 0) then
    undergroundEscapeCooldownTick = tick
    returnHomeHops, idleCurrentChoice, idleTaskActive = 1, "return_up", true
    bot.goto_pos(home.x, home.y, home.z, 0.18, true)
  end
  return true
end

-- Persistent stranding / recovery tracking (#129, #130, #131, #133).
-- Strict string -> string offered-action map matching conversation_api.nim's readOfferedActions.
local RECOVERY_ACTIONS = {
  escape_underground = "Run the surveyed 3D survival escape planner to rejoin the signed mine route, build solid-supported stairs with carried blocks, or clear safe natural rock.",
  climb_steps = "Walk up observed step-up blocks toward base home or a nearby higher landing (optional x, y, z).",
  walk_to = "Walk to a specific observed safe nearby coordinate (x, y, z) within 16 blocks to reach stairs, a tunnel, or a clear landing.",
  place_step = "Place a single carried solid block (cobblestone, cobbled_deepslate, dirt, or planks) at observed air cell (x, y, z) on solid support to form a step.",
  request_help = "Halt futile recovery loops and emit one persistent deduplicated assistance alert when no safe survival route or supplies remain."
}

local RECOVERY_MAX_ESCAPE_ATTEMPTS = 2
local RECOVERY_MAX_LLM_ESCALATIONS = 3
local RECOVERY_MAX_TOTAL_FAILURES = 8
local RECOVERY_NO_PROGRESS_TICKS = 2400
local RECOVERY_LLM_TIMEOUT_TICKS = 600
local RECOVERY_CODE_VERSION = 7

local function getStranding()
  local st = memory.get("stranding")
  if type(st) ~= "table" then
    st = {
      active = false,
      totalFailures = 0,
      escapeAttempts = 0,
      llmEscalations = 0,
      attempts = {},
      halted = false,
      alertSent = false
    }
  end
  if type(st.attempts) ~= "table" then st.attempts = {} end
  if type(st.totalFailures) ~= "number" then st.totalFailures = 0 end
  if type(st.escapeAttempts) ~= "number" then st.escapeAttempts = 0 end
  if type(st.llmEscalations) ~= "number" then st.llmEscalations = 0 end
  return st
end

local function saveStranding(st)
  st.savedTick = tick
  st.version = RECOVERY_CODE_VERSION
  memory.set("stranding", st)
end

local function underNaturalCeiling(home)
  if not home or not home.x or not home.z or me.nearStructure then return false end
  if (me.x - home.x)^2 + (me.z - home.z)^2 <= 48^2 then return false end
  local rock = {stone=true, deepslate=true, andesite=true, diorite=true, granite=true,
    tuff=true, dirt=true, grass_block=true, cobblestone=true, cobbled_deepslate=true}
  if not rock[blocks.name(0, 2, 0)] then return false end
  local walls = 0
  for _, d in ipairs({{1,0}, {-1,0}, {0,1}, {0,-1}}) do
    if rock[blocks.name(d[1], 1, d[2])] then walls = walls + 1 end
  end
  return walls >= 3
end

local function isUnderground(home)
  if me.nonOverworld then return false end
  if me.inPit or underNaturalCeiling(home) then return true end
  if type(home) == "table" and type(home.y) == "number" then
    return (me.y or 64) < home.y - 6
  end
  return (me.y or 64) < 54
end

local function isSafelyEscaped(home)
  if me.nonOverworld or not me.onGround or me.inPit or me.inLava or me.inWater or underNaturalCeiling(home) then
    return false
  end
  if type(home) == "table" and type(home.y) == "number" then
    return (me.y or 0) >= home.y - 3
  end
  return (me.y or 0) >= 58
end

local function clearStranding(reason)
  local prev = memory.get("stranding")
  if type(prev) == "table" and (prev.active or prev.halted or prev.alertSent) then
    memory.set("stranding", nil)
    memory.set("assistance_alert", nil)
    log(string.format("stranding: cleared after verified safe escape at (%d,%d,%d): %s",
      math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0), tostring(reason or "surface reached")))
  end
end

local function haltStranding(st, reason)
  local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
  st.active = true
  st.halted = true
  st.haltReason = tostring(reason or "no safe recovery plan")
  st.llmPendingKey = nil
  st.llmSentTick = nil
  if not st.alertSent then
    local msg = string.format(
      "Stranded underground at (%d, %d, %d) after %d failed recovery attempts (%s). Pausing futile loops while keeping safety active.",
      bx, by, bz, st.totalFailures, st.haltReason:sub(1, 120)
    )
    st.alertSent = true
    st.alertMessage = msg
    memory.set("assistance_alert", {
      active = true,
      tick = tick,
      x = bx, y = by, z = bz,
      totalFailures = st.totalFailures,
      reason = st.haltReason,
      message = msg,
      attempts = st.attempts
    })
    log("ASSISTANCE NEEDED: " .. msg)
    if #(players or {}) > 0 then
      say(msg)
    end
  end
  saveStranding(st)
end

local function checkStrandingProgress(home)
  local st = getStranding()
  if not st.active and not st.halted and not st.alertSent then
    return st
  end
  -- If a newer recovery code version was deployed after an earlier build halted, grant one fresh
  -- recovery pass without clearing alerts on ordinary restarts of the same version (#129, #133).
  if st.halted and (st.version or 1) < RECOVERY_CODE_VERSION then
    st.halted = false
    st.haltReason = nil
    st.escapeAttempts = 0
    st.llmEscalations = 0
    st.lastLlmAdvice = nil
    st.totalFailures = math.min(st.totalFailures or 0, 1)
    st.lastProgressTick = tick
    undergroundEscapeCooldownTick = -999
    undergroundEscapeLastFailTick = -999
    undergroundEscapeWaitTicks = 100
    saveStranding(st)
    log(string.format("stranding: upgraded recovery logic to v%d — retrying safe survival escape", RECOVERY_CODE_VERSION))
  end
  -- Rebase tick-relative fields after a server restart while preserving failure/halt/alert state (#129).
  if type(st.savedTick) == "number" and tick < st.savedTick then
    st.llmPendingKey = nil
    st.llmSentTick = nil
    st.lastProgressTick = tick
    st.lastFailureTick = tick
    st.startTick = tick
    undergroundEscapeCooldownTick = -999
    undergroundEscapeLastFailTick = -999
    undergroundEscapeWaitTicks = 100
    sleepRetryTick = -999
    saveStranding(st)
  end
  if isSafelyEscaped(home) then
    clearStranding("grounded at safe elevation")
    return getStranding()
  end
  local by = math.floor(me.y or 0)
  if me.onGround and type(st.bestY) == "number" and by >= st.bestY + 3 then
    st.bestY = by
    st.lastProgressTick = tick
    st.totalFailures = 0
    st.escapeAttempts = 0
    st.llmEscalations = 0
    st.lastLlmAdvice = nil
    saveStranding(st)
    log(string.format("stranding: grounded climb progress to Y=%d — refreshing recovery budget", by))
  end
  return st
end

local function recordStrandingFailure(strategy, reason)
  local cfg = getIdleCfg()
  local st = checkStrandingProgress(cfg.home)
  local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
  if not st.active then
    st.active = true
    st.startTick = tick
    st.lastProgressTick = tick
    st.bestY = by
    st.anchorX, st.anchorY, st.anchorZ = bx, by, bz
  end
  st.totalFailures = (st.totalFailures or 0) + 1
  st.lastFailureTick = tick
  local entry = string.format("%s@%d,%d,%d:%s",
    tostring(strategy or "unknown"), bx, by, bz, tostring(reason or "failed"):sub(1, 70))
  st.attempts[#st.attempts + 1] = entry
  while #st.attempts > 8 do table.remove(st.attempts, 1) end
  if strategy == "tkUndergroundEscape" or strategy == "escape_underground" then
    st.escapeAttempts = (st.escapeAttempts or 0) + 1
  end
  saveStranding(st)
  return st
end

local function pickRecoveryScaffold()
  for _, item in ipairs({ "cobbled_deepslate", "cobblestone", "dirt", "spruce_planks", "oak_planks", "birch_planks", "dark_oak_planks" }) do
    if bot.count(item) > 0 then return item end
  end
  return nil
end

local function buildRecoveryContext(st, home)
  local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
  local lines = {}
  lines[#lines + 1] = string.format(
    "Position: (%d, %d, %d) onGround=%s inPit=%s health=%d inLava=%s nearLava=%s inWater=%s.",
    bx, by, bz, tostring(me.onGround), tostring(me.inPit), math.floor(me.health or 20),
    tostring(me.inLava), tostring(me.nearLava), tostring(me.inWater)
  )
  if type(home) == "table" and home.x and home.y and home.z then
    lines[#lines + 1] = string.format("Base home: (%d, %d, %d) (deltaY=%+d).", home.x, home.y, home.z, home.y - by)
  end
  local plan = memory.get("basePlan") or {}
  if type(plan.mineSign) == "table" and #plan.mineSign == 3 then
    lines[#lines + 1] = string.format("Signed mine entrance: (%d, %d, %d).", plan.mineSign[1], plan.mineSign[2], plan.mineSign[3])
  end
  local route = plan.mineSteps or {}
  if #route > 0 then
    local nearP, nearD = nil, math.huge
    for _, p in ipairs(route) do
      local d = (p[1] - bx)^2 + (p[2] - by)^2 + (p[3] - bz)^2
      if d < nearD then nearD, nearP = d, p end
    end
    if nearP then
      lines[#lines + 1] = string.format(
        "Nearest mineSteps node: (%d, %d, %d) (dist=%.1f, dy=%+d).",
        nearP[1], nearP[2], nearP[3], math.sqrt(nearD), nearP[2] - by
      )
    end
  end
  local function blk(dx, dy, dz)
    if type(blocks.world_name) == "function" then
      local n = blocks.world_name(bx + dx, by + dy, bz + dz)
      if n then return n end
    end
    if type(blocks.name) == "function" then
      local n = blocks.name(dx, dy, dz)
      if n then return n end
    end
    return "?"
  end
  lines[#lines + 1] = string.format(
    "Local blocks: floor=%s feet=%s head=%s above=%s | E=(%s/%s) W=(%s/%s) S=(%s/%s) N=(%s/%s).",
    blk(0,-1,0), blk(0,0,0), blk(0,1,0), blk(0,2,0),
    blk(1,0,0), blk(1,1,0), blk(-1,0,0), blk(-1,1,0),
    blk(0,0,1), blk(0,1,1), blk(0,0,-1), blk(0,1,-1)
  )
  local picks = bot.count("diamond_pickaxe") + bot.count("iron_pickaxe") + bot.count("stone_pickaxe") + bot.count("wooden_pickaxe")
  local scaff = bot.count("cobbled_deepslate") + bot.count("cobblestone") + bot.count("dirt") + bot.count("*_planks")
  lines[#lines + 1] = string.format(
    "Carried supplies: pickaxes=%d scaffold_blocks=%d torches=%d food=%d.",
    picks, scaff, bot.count("torch"), bot.count("bread") + bot.count("cooked_beef") + bot.count("cooked_porkchop")
  )
  lines[#lines + 1] = string.format(
    "Stranding history: totalFailures=%d escapeAttempts=%d llmEscalations=%d bestY=%s. Recent attempts: %s.",
    st.totalFailures or 0, st.escapeAttempts or 0, st.llmEscalations or 0, tostring(st.bestY),
    (#st.attempts > 0) and table.concat(st.attempts, " | ") or "none"
  )
  lines[#lines + 1] = "Safety rules (#109): survival only; never damage player buildings, yard, signed mine ramps, or dig into fluids. Choose request_help if no safe survival route or supplies remain."
  return table.concat(lines, " ")
end

local function escalateRecoveryLlm(st, home)
  if type(pilotGoal) ~= "function" then
    return false
  end
  local key = "agent:recovery:" .. tostring(tick)
  local goal = "Safely escape underground stranding back to the signed mine route or surface in survival mode, or request_help if no safe plan exists."
  local ctx = buildRecoveryContext(st, home)
  local ok = pilotGoal(key, goal, ctx, RECOVERY_ACTIONS, "")
  if ok then
    st.llmPendingKey = key
    st.llmSentTick = tick
    st.llmEscalations = (st.llmEscalations or 0) + 1
    saveStranding(st)
    log(string.format("stranding: escalated to LLM recovery #%d (%s)", st.llmEscalations, key))
    return true
  end
  return false
end

local function freeForIdle()
  -- Saved chat context can outlive the corresponding model request.
  for _, turn in ipairs(pending) do
    if agentPending((turn.key:gsub("^intent:", "agent:"))) then return false end
  end
  local st = getStranding()
  if st.halted or st.llmPendingKey ~= nil then return false end
  return not actionInFlight and not me.nonOverworld and getIdleCfg().enabled
    and not nearbyThreat() and not me.inLava and not me.headInWater
    and not bot.task().active and #bot.queued() == 0
end

local function startIdleDecision(stock)
  idleLastStock = stock or {}
  local cfg = getIdleCfg()
  if leaveLadder(cfg) then return end
  local home = cfg.home
  local nearHome = home and home.x and home.z and (me.x-home.x)^2 + (me.z-home.z)^2 <= 64^2
  -- Only pull back toward home automatically when active base/yard defects need attention;
  -- otherwise let the bot freely explore clearings, rivers, and hills up to 64 blocks out.
  if (getBaseDefectsState().count or 0) > 0 and home and home.x and home.y and home.z and
      me.onGround and not me.inWater and bot.count("dirt") > 0 and math.abs(me.y-home.y) <= 4 and
      (me.x-home.x)^2 + (me.z-home.z)^2 > 100 and
      (not me.canSleepNow or worldDifficulty == "peaceful") and
      tick - (cfg.lastRun.yard_walk or -3600) >= 3600 then
    recordIdleChoice("yard_walk")
    idleCurrentChoice, idleTaskActive = "yard_walk", true
    bot.goto_pos(home.x, home.y, home.z, 3.0)
    return
  end
  -- Verify shared bread goals strictly from observed shared chest stock readback (never substrings),
  -- and verify completed build milestones when no passion_project plaque stage remains open.
  if cfg.goalId == "goal:shared_bread" and cfg.goalStartSharedBread ~= nil and
      (idleLastStock.bread or 0) > cfg.goalStartSharedBread then
    cfg.goalVerified = true
    cfg.goalOutcome = string.format("shared bread rose %d->%d", cfg.goalStartSharedBread, idleLastStock.bread or 0)
    saveIdleCfg(cfg)
  elseif cfg.goalId and cfg.goalId:sub(1, 6) == "build:" and cfg.goalVerified ~= true then
    local want = cfg.goalId:sub(7)
    if (memory.get("base_milestones") or {})[want] == true and type(memory.get("passion_project")) ~= "table" then
      cfg.goalVerified = true
      cfg.goalOutcome = want .. " built and recorded in base_milestones"
      saveIdleCfg(cfg)
    end
  end
  -- Summarize key stock numbers compactly for the LLM.
  local logs, planks = totalLogsAndPlanks(idleLastStock)
  local fishTotal = bot.count("cod") + bot.count("salmon") + (idleLastStock.cod or 0) + (idleLastStock.salmon or 0)
  local breadTotal = bot.count("bread") + (idleLastStock.bread or 0)
  local rodAvail = canFishNow(idleLastStock) and "yes" or "no"
  local torchTotal = bot.count("torch") + (idleLastStock.torch or 0)
  local cobbleTotal = bot.count("cobblestone") + (idleLastStock.cobblestone or 0)
  local copperTotal = bot.count("copper_ingot") + (idleLastStock.copper_ingot or 0)
  local rawCopperTotal = bot.count("raw_copper") + (idleLastStock.raw_copper or 0)
  local copperBlocksTotal = bot.count("copper_block") + (idleLastStock.copper_block or 0)
  local stoneBricksTotal = bot.count("stone_bricks") + (idleLastStock.stone_bricks or 0)
  local ironTotal = bot.count("iron_ingot") + (idleLastStock.iron_ingot or 0)
  local rawIronTotal = bot.count("raw_iron") + (idleLastStock.raw_iron or 0)
  local diamondTotal = bot.count("diamond") + (idleLastStock.diamond or 0)
  local coalTotal = bot.count("coal") + (idleLastStock.coal or 0) + bot.count("charcoal") + (idleLastStock.charcoal or 0)
  local goldTotal = bot.count("gold_ingot") + (idleLastStock.gold_ingot or 0)
  local rawGoldTotal = bot.count("raw_gold") + (idleLastStock.raw_gold or 0)
  local redstoneTotal = bot.count("redstone") + (idleLastStock.redstone or 0)
  local stringTotal = bot.count("string") + (idleLastStock.string or 0)
  local carriedTools = {}
  for _, tn in ipairs({ "netherite_pickaxe", "diamond_pickaxe", "iron_pickaxe", "stone_pickaxe",
      "iron_axe", "stone_axe", "iron_shovel", "stone_shovel", "iron_hoe", "stone_hoe",
      "diamond_sword", "iron_sword", "shield", "bow", "fishing_rod", "bucket", "water_bucket" }) do
    if bot.count(tn) > 0 then carriedTools[#carriedTools + 1] = tn end
  end
  if me.hasShieldOffhand then carriedTools[#carriedTools + 1] = "shield(offhand)" end
  local toolsText = (#carriedTools > 0) and table.concat(carriedTools, ", ") or "none"

  local lmNames = {}
  for _, lm in ipairs(getLandmarks()) do
    if type(lm) == "table" and lm.kind then lmNames[#lmNames + 1] = lm.kind end
  end
  local lmText = (#lmNames > 0) and table.concat(lmNames, ", ") or "none yet"
  local activeProj = memory.get("passion_project")
  local projText = type(activeProj) == "table"
    and (tostring(activeProj.kind or "custom") .. " (" .. tostring(activeProj.stage or "build") .. ")") or "none"

  local histText = (#cfg.history > 0) and table.concat(cfg.history, " -> ") or "none"
  local village = memory.get("nearest_village") or memory.get("village")
  local villageText = (type(village) == "table" and village.x and village.z)
    and string.format("(%d, %d)", village.x, village.z) or "unknown"

  local activePersona = getPersona()
  local personaIdle = (activePersona.id ~= "default")
    and string.format(" Your persona is %s (%s). Idle preference: %s", activePersona.label, activePersona.voice, activePersona.idleBias)
    or ""

  local milestones = memory.get("base_milestones") or {}
  local msDone = {}
  for k, v in pairs(milestones) do if v then msDone[#msDone + 1] = tostring(k) end end
  table.sort(msDone)
  local msText = (#msDone > 0) and table.concat(msDone, ", ") or "none yet"
  local obsidianTotal = bot.count("obsidian") + (idleLastStock.obsidian or 0)
  local enchTablesTotal = bot.count("enchanting_table") + (idleLastStock.enchanting_table or 0)
  local diamArmorPieces, ironArmorPieces = 0, 0
  local wornParts = {}
  for _, slotKey in ipairs({ "head", "chest", "legs", "feet" }) do
    local it = wornEquipment[slotKey]
    if type(it) == "string" and it ~= "" then
      wornParts[#wornParts + 1] = it
      if it:find("^diamond_") or it:find("^netherite_") then
        diamArmorPieces = diamArmorPieces + 1
        ironArmorPieces = ironArmorPieces + 1
      elseif it:find("^iron_") then
        ironArmorPieces = ironArmorPieces + 1
      end
    end
  end
  local wornArmorText = (#wornParts > 0) and table.concat(wornParts, ", ") or "none"
  local hasDiamondPick = (bot.count("diamond_pickaxe") + bot.count("netherite_pickaxe")) > 0
  local hasIronOrBetterSword = (bot.count("iron_sword") + bot.count("diamond_sword") + bot.count("netherite_sword")) > 0
  local needsDiamondArmorUpgrade = (diamArmorPieces < 4 and diamondTotal >= 6)
  local needsIronArmorUpgrade = (ironArmorPieces < 4 and ironTotal >= 12)
  local urgentGearUpgrade = ((not hasDiamondPick) and diamondTotal >= 3)
    or ((not hasIronOrBetterSword) and ironTotal >= 2)
    or needsDiamondArmorUpgrade
    or needsIronArmorUpgrade
  local present = players and #players > 0
  local supplies = string.format("logs %d, planks %d, iron %d, food %d, torches %d",
    logs, planks, ironTotal, breadTotal + fishTotal, torchTotal)
  local unbuiltLm = {}
  for _, kind in ipairs({"pyramid", "monument", "hanging_garden", "watchtower", "fishing_pier"}) do
    if not idleBuilt(kind) then
      if (kind == "pyramid" or kind == "monument") and copperBlocksTotal < 10 then
        unbuiltLm[#unbuiltLm + 1] = kind .. "(needs 10 copper_block, have " .. tostring(copperBlocksTotal) .. "; smelt raw_copper->copper_ingot then craft copper_block)"
      else
        unbuiltLm[#unbuiltLm + 1] = kind
      end
    end
  end
  local unbuiltText = (#unbuiltLm > 0) and table.concat(unbuiltLm, ", ") or "all built"
  local unbuiltBld = {}
  for _, kind in ipairs({"stone_storage_hall", "watchtower", "large_house", "pasture"}) do
    if not idleBuilt(kind) and idleBuildReady(kind, cobbleTotal + stoneBricksTotal, logs, planks) then
      unbuiltBld[#unbuiltBld + 1] = kind
    end
  end
  local unbuiltBldText = (#unbuiltBld > 0) and table.concat(unbuiltBld, ", ") or "none ready"
  local defects = getBaseDefectsState()
  local hasBaseDefects = (defects.count or 0) > 0
  local defectLine = ""
  if hasBaseDefects then
    defectLine = string.format(" Active base defects (%d): %s.",
      tonumber(defects.count) or 0, tostring(defects.summary or "audit issues"))
  end
  local completedList = (type(cfg.completedProjects) == "table" and #cfg.completedProjects > 0)
    and table.concat(cfg.completedProjects, "; ") or "none yet"
  local context = string.format(
    "Current location (%.1f, %.1f, %.1f).%s Idle mood: %s.%s " ..
    "Base stock: logs=%d, planks=%d, cobble=%d, stone=%d, wheat=%d, stone_bricks=%d, copper_ingots=%d (raw_copper=%d, copper_blocks=%d), iron=%d (raw=%d), diamonds=%d, obsidian=%d, coal=%d, gold=%d (raw_gold=%d), redstone=%d, string=%d, torches=%d, bread=%d, fish=%d, fishing_rod_ready=%s. " ..
    "Carried tools: %s. Worn armor: %s. Finished: %s. Active project: %s. Landmarks: %s. Unbuilt landmarks: %s. Unbuilt structures ready: %s. Village: %s. " ..
    "Included in totals, on hand: %d logs, %d planks. Recent attempts: %s. Last work: %s. Previous stock: %s. Players nearby: %s. Crop storage backlogged: %s. " ..
    "Use game_action to take the next safe step for a useful multi-step settlement project. Add a short project note so you can continue later. " ..
    "Once a goal's target is reached, transition to a distinct next project instead of hoarding excess torches/stone/bricks. Notice changes, use what you gathered and adapt if a step failed or changed nothing. " ..
    "Plan only steps your offered skills can finish. Raw copper smelts into copper_ingot (9 copper_ingot craft 1 copper_block). Raw gold smelts into gold_ingot. Leave players space, keep routes open, and avoid duplicates and excess stock. Do not add storage. Work quietly.",
    me.x or 0, me.y or 0, me.z or 0, personaIdle, tostring(cfg.mood or "creative"), defectLine,
    logs, planks, cobbleTotal, bot.count("stone") + (idleLastStock.stone or 0), bot.count("wheat") + (idleLastStock.wheat or 0), stoneBricksTotal, copperTotal, rawCopperTotal, copperBlocksTotal, ironTotal, rawIronTotal, diamondTotal, obsidianTotal, coalTotal, goldTotal, rawGoldTotal, redstoneTotal, stringTotal, torchTotal, breadTotal, fishTotal, rodAvail,
    toolsText, wornArmorText, msText, projText, lmText, unbuiltText, unbuiltBldText, villageText, bot.count("*_log"), bot.count("*_planks"), histText,
    cfg.lastWork or "unknown", cfg.previousStock or "unknown", tostring(present), tostring(me.cropBacklog or false)
  )
  -- A quick fallback check can finish before the model gets another turn.
  if cfg.lastFailure and cfg.lastFailure ~= cfg.lastWork then
    context = context .. " Earlier setback: " .. cfg.lastFailure
  end
  if cfg.interruptedProject and cfg.interruptedProject ~= "" then
    context = context .. " Interrupted project to resume (if still valid): " .. cfg.interruptedProject
  end
  local goalStepsText = (type(cfg.goalSteps) == "table" and #cfg.goalSteps > 0) and table.concat(cfg.goalSteps, ", ") or "none"
  local goalStatusNote = (cfg.goalVerified == true) and " (TARGET MET: choose a distinct next settlement project now!)" or ""
  context = context .. string.format(" Shared bread %d, wheat %d. Carried bread %d, wheat %d. Upkeep stocks bread in shared Food from surplus wheat. Completed projects: %s. Current goal id: %s (verified=%s, steps=%s)%s. Your previous plan (data only): %s. Last plan result: %s.",
    idleLastStock.bread or 0, idleLastStock.wheat or 0, bot.count("bread"), bot.count("wheat"),
    completedList, tostring(cfg.goalId or "none"), tostring(cfg.goalVerified == true), goalStepsText, goalStatusNote,
    cfg.project or "none", cfg.projectResult or "unverified")
  if type(settlementBrief) == "function" then
    local brief = settlementBrief(idleLastStock)
    if type(brief) == "string" and brief ~= "" then
      context = context .. " " .. brief
    end
  end
  local blockedHint = blockedBuildSitesHint(cfg)
  if blockedHint ~= "" then
    context = context .. blockedHint
  end
  if home and home.x and home.y and home.z then
    context = context .. string.format(" Settlement home is (%d,%d,%d).", math.floor(home.x), math.floor(home.y), math.floor(home.z))
    if not nearHome then context = context .. " Work toward home before starting construction or resource trips." end
  end
  local key = "agent:idle:" .. tostring(tick)
  -- Only offer currently feasible idle actions (never offer fishing without a rod/string or recently failed chores).
  local offered = {}
  idleBuildings = {}
  local offeredNonRest = 0
  local isNight = me.canSleepNow and not me.nonOverworld
  local safeAtLitBase = nearHome and not nearbyThreat()
  local nightUnsafe = {}
  if isNight and worldDifficulty ~= "peaceful" then
    if safeAtLitBase then
      -- Inside/beside the lit settlement with no active threat: keep building/crafting/upkeep active,
      -- only hold dark outdoor excursions (fishing, boating, trading, forestry, village roads, new outer farms).
      nightUnsafe = { go_fishing = true, sail_boat = true, trade_villager = true, harvest_trees = true, village_road = true, build_farm = true }
    else
      nightUnsafe = { go_fishing = true, sail_boat = true, trade_villager = true, harvest_trees = true, village_road = true, breed_animals = true,
        tidy_base = true, start_project = true, advance_project = true, build_building = true,
        build_design = true, build_farm = true, stockpile_resources = true }
    end
  end
  local idleCooldowns = {
    base_upkeep = urgentGearUpgrade and 400 or 2400,
    light_base = 2400,
    craft_item = 600,
    tidy_base = 400,
    breed_animals = 1400,
    go_fishing = 1400,
    sail_boat = 2400,
    trade_villager = 2400,
    tend_crops = 1800
  }
  local hasBoatSupply = (bot.count("*_boat") > 0) or (planks >= 5) or (logs >= 2)
  if not hasBoatSupply and type(idleLastStock) == "table" then
    for k, v in pairs(idleLastStock) do
      if type(k) == "string" and k:sub(-5) == "_boat" and (tonumber(v) or 0) > 0 then
        hasBoatSupply = true
        break
      end
    end
  end
  local nearNavWater = me.hasNearWater or me.inWater
  local nearVillage = type(village) == "table" and village.x and village.z
    and ((me.x - village.x)^2 + (me.z - village.z)^2 <= 64^2)
  for _, disc in ipairs(memory.get("world_discoveries") or {}) do
    if type(disc) == "table" and disc.x and disc.z then
      local dd2 = (me.x - disc.x)^2 + (me.z - disc.z)^2
      if disc.kind == "waterfront" and dd2 <= 48^2 then nearNavWater = true end
      if disc.kind == "village" and dd2 <= 64^2 then nearVillage = true end
    end
  end
  local canSailNow = (not isNight) and (not me.nonOverworld) and (not nearbyThreat())
    and ((me.health or 20) >= 16) and hasBoatSupply and nearNavWater and (type(bot.sail_boat) == "function")
  local emeraldTotal = bot.count("emerald") + (idleLastStock.emerald or 0)
  local hasTradeStock = emeraldTotal >= 1
    or ((bot.count("wheat") + (idleLastStock.wheat or 0)) >= 20)
    or (coalTotal >= 16) or (ironTotal >= 8)
    or ((bot.count("paper") + (idleLastStock.paper or 0)) >= 24)
  local canTradeNow = (not isNight) and (not me.nonOverworld) and (not nearbyThreat())
    and ((me.health or 20) >= 16) and nearVillage and hasTradeStock and (type(bot.trade_villager) == "function")
  for name, desc in pairs(IDLE_ACTIONS) do
    local blockedUntil = cfg.failedUntil[name] or 0
    if name == "tend_crops" and not (memory.get("basePlan") or {}).farmBed and not idleBuilt("farm_9x9") then blockedUntil = tick + 1 end
    local cd = idleCooldowns[name] or 0
    local lastAt = cfg.lastRun[name]
    local onCooldown = (cd > 0) and (lastAt ~= nil) and (tick - lastAt < cd)
    if tick >= blockedUntil and (not onCooldown) and name ~= "rest" then
      if name == "tidy_base" then
        -- Include supported banks beyond the local block grid.
        -- Read-only breach/enclosure re-audits do not require carrying dirt.
        local home = cfg.home
        local bk = defects.byKind or {}
        local auditOnly = hasBaseDefects and (bk.yard == nil) and
          ((bk.breach ~= nil) or (bk.enclosure ~= nil) or (bk.obsolete ~= nil) or (bk.masonry ~= nil) or (bk.other ~= nil))
        if home and home.x and home.z and home.y and me.onGround and math.abs(me.y-home.y) < 1.1
            and (me.x-home.x)^2 + (me.z-home.z)^2 <= 24^2 and (bot.count("dirt") > 0 or auditOnly)
            and (not isNight or worldDifficulty == "peaceful" or safeAtLitBase) then
          offered[name] = desc
          offeredNonRest = offeredNonRest + 1
        end
      elseif name == "stockpile_resources" and not (memory.get("basePlan") or {}).mineSign then
        -- An idle supply run must not search for new shafts around the settlement.
      elseif name == "harvest_trees" and logs >= 32 and planks >= 64 then
        -- Use the existing timber before sending another crew into the forest.
      elseif isNight and nightUnsafe[name] then
        -- avoid venturing into unlit wild terrain at night or in thunderstorms
      elseif not nearHome and home and (name == "stockpile_resources" or name == "start_project"
          or name == "advance_project" or name == "build_building" or name == "build_farm") then
      elseif name == "build_design" and (type(bot.build_ascii) ~= "function"
          or (not nearHome and not (home and (not isNight) and (not nearbyThreat()) and (me.health or 20) >= 16 and me.onGround and (not me.nonOverworld) and (me.x-home.x)^2 + (me.z-home.z)^2 <= 96^2))) then
      elseif name == "start_project" and (not nextLandmark(idleLastStock) or type(activeProj) == "table") then
        -- only pitch a new creative project when no project is already active
      elseif name == "advance_project" and type(activeProj) ~= "table" then
        -- only advance when an active passion project exists
      elseif name == "build_farm" and (memory.get("basePlan") or {}).farmBed then
        -- already have a proper 9x9 irrigated farm at base
      elseif name == "smelt_item" and rawIronTotal < 4 and rawCopperTotal < 4 and rawGoldTotal < 4 and coalTotal >= 48 and (cobbleTotal == 0 or bot.count("stone") + (idleLastStock.stone or 0) >= 128) then
        -- nothing useful to smelt right now
      elseif name == "go_fishing" and not canFishNow(idleLastStock) then
        -- wait until a fishing rod or string is available
      elseif name == "sail_boat" and not canSailNow then
        -- only sail in safe daytime with nearby open water and a boat/wood to craft one
      elseif name == "trade_villager" and not canTradeNow then
        -- only trade in safe daytime when near a village with emeralds or tradeable surplus
      elseif name == "light_base" and bot.count("torch") <= 0 then
        -- wait until carrying torches
      elseif name == "village_road" and not (type(village) == "table" and village.x and village.z) then
        -- wait until a village coordinate is remembered
      elseif name == "build_building" then
        local bopts = { "stone_storage_hall", "watchtower", "large_house", "pasture" }
        if enchTablesTotal >= 1 or (obsidianTotal >= 4 and diamondTotal >= 2) then
          bopts[#bopts + 1] = "enchanting_building"
        end
        if obsidianTotal >= 10 then
          bopts[#bopts + 1] = "nether_portal"
        end
        for i = #bopts, 1, -1 do
          local bk = bopts[i]
          if ((bk == "pasture" or bk == "stone_storage_hall") and idleBuilt(bk))
              or not idleBuildReady(bk, cobbleTotal + stoneBricksTotal, logs, planks) then
            table.remove(bopts, i)
          end
        end
        if #bopts > 0 then
          for _, kind in ipairs(bopts) do idleBuildings[kind] = true end
          offered[name] = "Expand the base with a real survival structure on clear ground: " .. table.concat(bopts, ", ") .. ". Set building to the kind."
          offeredNonRest = offeredNonRest + 1
        end
      else
        offered[name] = desc
        offeredNonRest = offeredNonRest + 1
      end
    end
  end
  -- Only offer rest when no productive skill is available or away/threatened at night;
  -- never tempt an active safe-base model into sitting idle when building/exploration is ready.
  if offeredNonRest == 0 or (isNight and worldDifficulty ~= "peaceful" and not safeAtLitBase) then
    offered.rest = IDLE_ACTIONS.rest
  end
  -- Don't leave urgent Diamond/Iron tool & armor upgrades or nearly-full inventory cleanup to an LLM coin-flip!
  local upkeepBlocked = cfg.failedUntil["base_upkeep"] or 0
  local upkeepLast = cfg.lastRun["base_upkeep"]
  local inventoryFull = (type(inventory) == "table" and #inventory >= 30)
  local needsFill = bot.count("dirt") < 4 and (idleLastStock.dirt or 0) > 16
  if (urgentGearUpgrade or inventoryFull or needsFill) and tick >= upkeepBlocked and (upkeepLast == nil or tick - upkeepLast >= 1200) then
    if type(cfg.home) == "table" and cfg.home.x and cfg.home.z then
      local hdx = cfg.home.x - (me.x or cfg.home.x)
      local hdz = cfg.home.z - (me.z or cfg.home.z)
      local dist = math.sqrt(hdx * hdx + hdz * hdz)
      if dist > 16.0 and not me.nonOverworld and tick >= (cfg.failedUntil.return_home or 0) then
        local hop = math.min(dist, 24)
        idleTaskActive = true
        idleCurrentChoice = "return_home"
        idleLastActivityTick = tick
        bot.goto_pos(me.x + hdx * hop / dist, dist <= 24 and (cfg.home.y or -999) or -999,
          me.z + hdz * hop / dist, 3.0)
        log("idle: walking back to base home before base_upkeep")
        return
      end
      if dist <= 16.0 then
        log("idle: prioritizing base_upkeep for inventory, tools or yard supplies")
        dispatchIdleChoice("base_upkeep", {})
        return
      end
    else
      dispatchIdleChoice("base_upkeep", {})
      return
    end
  end
  -- Connect any completed-shell doorway missing a street link with a short (<=8 block) spur before resuming verification.
  if type(cfg.pendingRoad) == "table" and cfg.pendingRoad.x and cfg.pendingRoad.z and not me.nonOverworld then
    local pr = cfg.pendingRoad
    cfg.pendingRoad = nil
    saveIdleCfg(cfg)
    local hx = (type(cfg.home) == "table" and cfg.home.x) or pr.x
    local hz = (type(cfg.home) == "table" and cfg.home.z) or pr.z
    local dx, dz = hx - pr.x, hz - pr.z
    local dist = math.sqrt(dx * dx + dz * dz)
    local tx, tz = hx, hz
    if dist > 8 then
      tx = math.floor(pr.x + dx / dist * 8 + 0.5)
      tz = math.floor(pr.z + dz / dist * 8 + 0.5)
    end
    idleTaskActive = true
    idleCurrentChoice = "build_road"
    idleLastActivityTick = tick
    log(string.format("idle: connecting street spur (%d,%d)->(%d,%d) before verifying %s", pr.x, pr.z, tx, tz, tostring(pr.site or "build")))
    bot.build_road(pr.x, pr.z, tx, tz)
    return
  end
  -- Never abandon a partial unfinished build shell in-world; resume & verify it in place first.
  local pendingBuild = not me.nonOverworld and findUnfinishedBuild(nil, cfg, tick) or nil
  if pendingBuild then
    cfg.lastBuildSite = string.format("%d,%d,%d", pendingBuild.x, pendingBuild.y, pendingBuild.z)
    saveIdleCfg(cfg)
    idleTaskActive = true
    idleCurrentChoice = "build_building"
    idleLastActivityTick = tick
    log(string.format("idle: resuming unfinished %s at %d,%d,%d", pendingBuild.kind, pendingBuild.x, pendingBuild.y, pendingBuild.z))
    bot.build(pendingBuild.kind, pendingBuild.x, pendingBuild.y, pendingBuild.z)
    return
  end
  if offeredNonRest > 0 and cfg.useLlm ~= false and type(pilotGoal) == "function" then
    if tick - idleDecisionSentTick < 400 then
      idleLastActivityTick = tick
      return
    end
    if pilotGoal(key, "Choose the next step for this settlement.", context, offered, "") then
      idleDecisionKey = key
      idleDecisionSentTick = tick
      cfg.previousStock = supplies
      saveIdleCfg(cfg)
      log("idle: requested model choice, players nearby=" .. tostring(present))
      return
    end
  end

  local choice, args = pickFallbackIdle(idleLastStock)
  idleLastActivityTick = tick
  if choice ~= "rest" then dispatchIdleChoice(choice, args) end
end

local function savePending()
  while #pending > 4 do table.remove(pending, 1) end
  pcall(memory.set, "pending_chats", pending)
end

local function speakTaskUpdate(message)
  if not message or message == "" then return end
  -- Talking is for talking to humans, not logging: only speak when a human player requested the task.
  if humanRequestedTask and lastSpeaker and lastSpeaker.name and lastSpeaker.name ~= "" then
    local name = me.displayName or me.name
    local hint = string.format(
      "You are %s chatting casually with %s in Minecraft.%s Rephrase the task update below as one short, natural spoken sentence from a teammate (no raw item underscores, robotic counts, or coordinate jargon like 'y=71' unless the player asked for exact coordinates; do not say 'right here' unless you are standing right next to %s).",
      name, lastSpeaker.name, personaPromptBlock(), lastSpeaker.name
    )
    reply(hint, "Task update to share with " .. lastSpeaker.name .. ": " .. message, true, false, "", nil, lastSpeaker.recipient or "")
  else
    log("task update: " .. tostring(message))
  end
end

findPlayer = function(name)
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

local function defaultPartyRole()
  local pid = getPersona().id
  if pid == "gruff_protector" or pid == "yandere" then return "vanguard"
  elseif pid == "golden_retriever" or pid == "dandere" or pid == "comic_relief" then return "scout"
  elseif pid == "gentle_giant" or pid == "kuudere" or pid == "tsundere" then return "quartermaster"
  else return "buddy" end
end

-- Fast VR-friendly voice aliases: instant (<50ms) dispatch for short tactical callouts without waiting on the LLM.
local function tryQuickVrCommand(sender, text, recipient)
  local s = tostring(text or ""):lower():gsub("[^%w%s]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" or #s > 36 then return false end
  local dn = tostring(me.displayName or me.name or ""):lower()
  if dn ~= "" then
    s = s:gsub("^hey%s+", ""):gsub("^ok%s+", ""):gsub("^okay%s+", "")
    if s:sub(1, #dn + 1) == dn .. " " then
      s = s:sub(#dn + 2):gsub("^%s+", "")
    end
  end
  s = s:gsub("^please%s+", ""):gsub("%s+please$", "")

  if s == "stop" or s == "stay" or s == "wait" or s == "hold" or s == "hold on" or s == "freeze" then
    idleTaskActive = false
    humanRequestedTask = false
    tourState = nil
    bot.stop()
    say("Stopping right here.")
    return true
  elseif s == "tour" or s == "give me a tour" or s == "show me around" or s == "show me what you built" or s == "tour base" then
    return startGuidedTour(sender, recipient or "", "")
  elseif s == "let's explore" or s == "lets explore" or s == "explore together" then
    local role = defaultPartyRole()
    idleTaskActive = false
    humanRequestedTask = true
    memory.set("party", { leader = sender, role = role, goal = "explore", ore = "" })
    bot.join_party(sender, role, "explore", "")
    say("Let's explore! I'll scout ahead and watch your back.")
    return true
  elseif (s == "next" or s == "next stop") and tourState and tourState.active then
    tourState.idx = tourState.idx + 1
    if tourState.idx <= #tourState.stops then
      tourState.phase = "start_stop"
      tourState.phaseTick = tick
      tourSpeak(tourState.recipient or recipient or "", "Heading to the next stop: " .. tourState.stops[tourState.idx].name .. ".")
    else
      tourSpeak(tourState.recipient or recipient or "", "That was the last stop on the tour!")
      tourState = nil
    end
    return true
  elseif (s == "stop tour" or s == "end tour") and tourState and tourState.active then
    stopGuidedTour(false)
    return true
  elseif s == "here" or s == "come" or s == "come here" or s == "to me" or s == "over here" then
    local p = findPlayer(sender)
    if p then
      idleTaskActive = false
      humanRequestedTask = true
      bot.goto_pos(p.x, p.y, p.z, 2.0)
      say("On my way.")
      return true
    end
  elseif s == "follow" or s == "follow me" or s == "with me" or s == "join party" or s == "party up" then
    local role = defaultPartyRole()
    idleTaskActive = false
    humanRequestedTask = true
    memory.set("party", { leader = sender, role = role, goal = "escort", ore = "" })
    bot.join_party(sender, role, "escort", "")
    say("Right behind you as your " .. role .. ".")
    return true
  elseif s == "leave party" or s == "dismiss" or s == "go home" or s == "at ease" then
    idleTaskActive = false
    humanRequestedTask = false
    memory.set("party", nil)
    bot.leave_party()
    say("Leaving party—back to base.")
    return true
  elseif s == "watch my back" or s == "guard me" or s == "bodyguard" or s == "defend me" or s == "protect me" then
    idleTaskActive = false
    humanRequestedTask = true
    memory.set("party", { leader = sender, role = "vanguard", goal = "escort", ore = "" })
    bot.join_party(sender, "vanguard", "escort", "")
    say("Got your back.")
    return true
  elseif s == "dig" or s == "dig that" or s == "mine that" or s == "break that" then
    idleTaskActive = false
    humanRequestedTask = true
    if bot.party_point(sender, "dig", "") then
      local savedParty = memory.get("party")
      if type(savedParty) == "table" and savedParty.leader then
        bot.queue({ action = "join_party", leader = savedParty.leader, role = savedParty.role or "buddy", goal = savedParty.goal or "escort", ore = savedParty.ore or "" }, "rejoin party")
      end
      say("Mining that block.")
    else
      say("Point at a block and say that again.")
    end
    return true
  elseif s == "torch" or s == "torch that" or s == "torch there" or s == "light that" or s == "light there" then
    idleTaskActive = false
    humanRequestedTask = true
    if bot.party_point(sender, "torch", "") then
      local savedParty = memory.get("party")
      if type(savedParty) == "table" and savedParty.leader then
        bot.queue({ action = "join_party", leader = savedParty.leader, role = savedParty.role or "buddy", goal = savedParty.goal or "escort", ore = savedParty.ore or "" }, "rejoin party")
      end
      say("Placing a torch there.")
    else
      say("Point at a block and say that again.")
    end
    return true
  elseif s == "light base" or s == "light up base" or s == "torch base" then
    idleTaskActive = false
    humanRequestedTask = true
    bot.light_base(14)
    say("Lighting dark spots around base.")
    return true
  elseif s == "tidy base" or s == "fill holes" then
    idleTaskActive = false
    humanRequestedTask = true
    bot.tidy_base(16)
    say("Filling stray holes around base.")
    return true
  end
  return false
end

function on_chat(senderId, sender, text, key, recipient, actor)
  local auth = ownership.authority()
  if auth == "none" then
    say("I'm assigned to " .. tostring(ownership.owner() or "someone else") .. " right now.")
    return
  end
  lastSpeaker = { id = senderId, name = sender, recipient = recipient or "", actor = actor or "" }
  idleLastActivityTick = tick
  idleLastHumanChatTick = tick
  idleDecisionKey, idleStockQueryId, idleTableQuery = nil, nil, nil
  do
    local cfg = getIdleCfg()
    if cfg.project and cfg.project ~= "" and (idleTaskActive or not cfg.interruptedProject) then
      cfg.interruptedProject = cfg.project
      saveIdleCfg(cfg)
    end
  end
  recordRecentChat(sender, text)
  if tryQuickVrCommand(sender, text, recipient) then
    return
  end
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
  local phys = {}
  if me.inLava then phys[#phys + 1] = "IN LAVA (EMERGENCY)"
  elseif me.nearLava then phys[#phys + 1] = "near lava" end
  if me.iceOverhead then phys[#phys + 1] = "TRAPPED UNDER ICE IN WATER (drowning risk)"
  elseif me.headInWater then phys[#phys + 1] = "UNDERWATER (drowning risk)"
  elseif me.inWater then phys[#phys + 1] = "IN WATER (swimming/bobbing)" end
  if me.blocked then phys[#phys + 1] = "BLOCKED against a wall/cliff" end
  if me.inPit then phys[#phys + 1] = "TRAPPED IN A PIT (need to dig a step out)" end
  local idleCfg = getIdleCfg()
  local refSurfY = (type(idleCfg.home) == "table" and idleCfg.home.y) or 64
  if not me.nonOverworld then
    if (me.y or refSurfY) < refSurfY - 4 and (me.y or 0) > -55 then
      phys[#phys + 1] = string.format("UNDERGROUND / IN A CAVE (Y=%.0f, below the surface—NOT on the surface at base)", me.y or 0)
    else
      phys[#phys + 1] = "ABOVE GROUND on the surface (NOT in a cave—ignore any older cave messages)"
    end
  end
  if task and task.active and task.kind == "tkCrouch" then
    phys[#phys + 1] = "CURRENTLY CROUCHING/SNEAKING"
  end
  local wornList = {}
  for _, slotKey in ipairs({ "head", "chest", "legs", "feet", "offhand" }) do
    local nm = wornEquipment[slotKey]
    if nm and nm ~= "" and nm ~= "air" then
      wornList[#wornList + 1] = slotKey .. "=" .. nm
    end
  end
  if #wornList == 0 and me.hasShieldOffhand then
    wornList[#wornList + 1] = "offhand=shield"
  end
  local wornLine = (#wornList > 0) and (" Worn/equipped gear: " .. table.concat(wornList, ", ") .. ".") or " Worn/equipped gear: none."
  local physLine = string.format(" Physical status: health=%.0f/20%s.%s",
    me.health or 20, (#phys > 0) and (", " .. table.concat(phys, ", ")) or "", wornLine)
  local speakerLine = ""
  if p then
    local sdx, sdy, sdz = (p.x or 0) - (me.x or 0), (p.y or 0) - (me.y or 0), (p.z or 0) - (me.z or 0)
    local sdist = math.sqrt(sdx * sdx + sdy * sdy + sdz * sdz)
    local vertNote = ""
    if math.abs(sdy) >= 6 then
      vertNote = string.format(", %.0f blocks %s you", math.abs(sdy), sdy > 0 and "ABOVE" or "BELOW")
    end
    speakerLine = string.format(" %s is at (%.1f, %.1f, %.1f), %.0f blocks away%s (when %s says 'here' or 'this', they mean their location, not yours).",
      sender, p.x or 0, p.y or 0, p.z or 0, sdist, vertNote, sender)
  end
  local lmSummary = ""
  if type(journalRecap) == "function" then
    local recap = journalRecap(false)
    if type(recap) == "string" and recap ~= "" then
      lmSummary = " " .. recap
    end
  else
    local lms = getLandmarks()
    if #lms > 0 then
      local names = {}
      for _, lm in ipairs(lms) do
        if type(lm) == "table" and (lm.kind or lm.name) then names[#names + 1] = lm.kind or lm.name end
      end
      if #names > 0 then
        lmSummary = " Landmarks you built (can show via give_tour): " .. table.concat(names, ", ") .. "."
      end
    end
  end
  local builtSummary = ""
  local seenBuilt = {}
  local bnames = {}
  local function addBuilt(bk)
    local label = (bk == "farm" or bk == "farm_9x9") and "9x9 irrigated crop farm" or tostring(bk)
    if not seenBuilt[label] then
      seenBuilt[label] = true
      bnames[#bnames + 1] = label
    end
  end
  if type(idleCfg.built) == "table" then
    for bk, bv in pairs(idleCfg.built) do
      if bv then addBuilt(bk) end
    end
  end
  local chatMilestones = memory.get("base_milestones")
  if type(chatMilestones) == "table" then
    for bk, bv in pairs(chatMilestones) do
      if bv then addBuilt(bk) end
    end
  end
  table.sort(bnames)
  if #bnames > 0 then
    builtSummary = " Base structures already built at home: " .. table.concat(bnames, ", ") .. "."
  end
  if type(idleCfg.home) == "table" and idleCfg.home.x and idleCfg.home.y and idleCfg.home.z then
    builtSummary = string.format(" Base home: (%d, %d, %d).", math.floor(idleCfg.home.x), math.floor(idleCfg.home.y), math.floor(idleCfg.home.z)) .. builtSummary
  end
  local defects = getBaseDefectsState()
  local defectSummary = ""
  if (defects.count or 0) > 0 then
    defectSummary = string.format(" Active base defects (%d): %s.",
      tonumber(defects.count) or 0, tostring(defects.summary or "audit issues"))
  end
  lmSummary = builtSummary .. lmSummary .. defectSummary
  -- #103: Static rules live once in the cached system prompt (conversation.md);
  -- keep per-turn Companion context compact so adjacent user/assistant turns preserve pronoun resolution.
  local hint = string.format(
    "You are %s talking to player %s.%s Pos: (%.1f, %.1f, %.1f).%s%s Task: %s (%s). Mood: %s.%s%s",
    me.displayName or me.name, sender, personaPromptBlock(), me.x or 0, me.y or 0, me.z or 0,
    speakerLine, physLine, task.kind or "none", task.status or "idle", tostring(idleCfg.mood or "creative"), lmSummary, jobSummary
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
  local busy = (not idleTaskActive) and curTask and curTask.active and curTask.kind ~= "tkFollow" and curTask.kind ~= "tkParty" and curTask.kind ~= "tkNone"
  if idleTaskActive and choice ~= "stay" and choice ~= "cancel_all" and choice ~= "relax_idle" then
    idleTaskActive = false
  end
  if choice ~= "give_tour" and tourState and tourState.active then
    tourState = nil
  end
  if choice ~= "stay" and choice ~= "cancel_all" and choice ~= "relax_idle" and choice ~= "set_persona" and choice ~= "set_idle_mood" and choice ~= "give_tour" and choice ~= "choose_name" and choice ~= "set_name" and choice ~= "grant_access" and choice ~= "revoke_access" then
    humanRequestedTask = true
  end
  idleLastActivityTick = tick
  idleDecisionKey = nil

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
  elseif choice == "remodel_building" then
    local feature = tostring(args.feature or args.mode or args.name or "")
    if busy then
      local payload = { action = "remodel_building", anchor_player = speakerName, feature = feature }
      if args.x and args.y and args.z then payload.x, payload.y, payload.z = args.x, args.y, args.z end
      bot.queue(payload, "remodel the building in place")
      say("I'll finish this first, then inspect and remodel the building in place.")
    else
      if args.x and args.y and args.z then
        bot.remodel_building(args.x, args.y, args.z, feature)
      else
        bot.remodel_building(speakerName, feature)
      end
      actionInFlight = true
      deferredDone = nil
      say("Inspecting the building now to remodel it in place.")
    end
  elseif choice == "build_design" and type(args.design) == "table" and type(bot.build_ascii) == "function" then
    local designName = tostring(args.name or "custom_build")
    local label = designName:gsub("_", " ")
    if busy then
      local payload = { action = "build_ascii", name = designName, palette = args.design.palette, layers = args.design.layers }
      if args.x and args.y and args.z then payload.x, payload.y, payload.z = args.x, args.y, args.z end
      bot.queue(payload, "build " .. label)
      say("Added building " .. label .. " to my queue right after this.")
    else
      local ok, reason
      if args.x and args.y and args.z then
        ok, reason = bot.build_ascii(designName, args.design.palette, args.design.layers, args.x, args.y, args.z, true)
      else
        ok, reason = bot.build_ascii(designName, args.design.palette, args.design.layers, true)
      end
      if not ok then
        say("Couldn't start " .. label .. ": " .. tostring(reason or "invalid design"))
      else
        actionInFlight = true
        deferredDone = nil
        say("Starting on my " .. label .. " design now.")
      end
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
    local list = {}
    if type(args.items) == "table" and #args.items > 0 then
      for _, e in ipairs(args.items) do
        if type(e) == "table" and e.item and e.item ~= "" then
          list[#list + 1] = { item = e.item, count = e.count or args.count or 1 }
        end
      end
    elseif args.name and args.name ~= "" then
      list[1] = { item = args.name, count = args.count or 1 }
    end
    if #list == 0 then
      say("Which item do you want me to craft?")
    else
      local destRaw = tostring(args.destination or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
      local deliverTo = speakerName
      if destRaw == "self" or destRaw == "keep" or destRaw == "me" or destRaw == "bot" or destRaw == "yourself" or destRaw == "inventory" or destRaw == "own" then
        deliverTo = ""
      elseif destRaw == "place" or destRaw == "house" or destRaw == "home" or destRaw == "here" or destRaw == "ground" or destRaw == "world" or destRaw == "inside" or destRaw == "room" or destRaw == "building" then
        deliverTo = "@place"
      elseif destRaw == "chest" or destRaw == "storage" or destRaw == "base" or destRaw:find("chest", 1, true) or destRaw:find("storage", 1, true) then
        deliverTo = "@chest"
      elseif destRaw ~= "" and destRaw ~= "player" then
        deliverTo = tostring(args.destination)
      end
      local startedFirst = false
      local labels = {}
      for _, entry in ipairs(list) do
        local label = tostring(entry.count) .. " " .. entry.item:gsub("_", " ")
        labels[#labels + 1] = label
        if (not busy) and (not startedFirst) then
          bot.craft(entry.item, entry.count, deliverTo)
          actionInFlight = true
          deferredDone = nil
          startedFirst = true
        else
          bot.queue({ action = "craft_item", item = entry.item, count = entry.count, deliver_to = deliverTo }, "craft " .. label)
        end
      end
      if startedFirst then
        if deliverTo == "" then
          say("On it, going to craft " .. table.concat(labels, ", ") .. " for myself.")
        elseif deliverTo == "@place" then
          say("On it, going to craft and place " .. table.concat(labels, ", ") .. ".")
        elseif deliverTo == "@chest" then
          say("On it, going to craft " .. table.concat(labels, ", ") .. " and put it in the chest.")
        else
          say("On it, going to craft " .. table.concat(labels, ", ") .. " and bring it over.")
        end
      else
        say("Queued up crafting " .. table.concat(labels, ", ") .. " right after I finish this.")
      end
    end
  elseif choice == "smelt_item" then
    local entry = args.items and args.items[1]
    local item = (entry and entry.item) or args.name or "charcoal"
    local count = (entry and entry.count) or args.count or 8
    lastSmeltReq = { item = item, count = count, bootstrapped = false }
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
    local x2, z2 = args.x, args.z
    if not (x2 and z2) then
      local sp = findPlayer(speakerName)
      if sp and ((sp.x - x1) * (sp.x - x1) + (sp.z - z1) * (sp.z - z1) > 36) then
        x2, z2 = math.floor(sp.x), math.floor(sp.z)
      else
        x2, z2 = x1 + 20, z1
      end
    end
    lastRoadReq = { x1 = x1, z1 = z1, x2 = x2, z2 = z2, bootstrapped = false }
    if busy then
      bot.queue({ action = "build_road", x1 = x1, z1 = z1, x2 = x2, z2 = z2 }, "build a connecting road")
      say("I'll build the connecting road right after I finish this.")
    else
      bot.build_road(x1, z1, x2, z2)
      actionInFlight = true
      deferredDone = nil
      say("Heading out to lay a proper lit road.")
    end
  elseif choice == "build_farm" then
    local fx, fy, fz = args.x or math.floor(me.x), args.y or math.floor(me.y), args.z or math.floor(me.z)
    lastFarmReq = { x = fx, y = fy, z = fz, bootstrapped = false }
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
  elseif choice == "salvage_drops" then
    bot.salvage_drops()
    actionInFlight = true
    deferredDone = nil
    say("Sweeping up the spilled items right now before they despawn.")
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
  elseif choice == "light_base" then
    local radius = args.count or 12
    if busy then
      bot.queue({ action = "light_base", radius = radius }, "light dark spots around base")
      say("I'll audit dark spots and place torches around base right after this.")
    else
      bot.light_base(radius)
      actionInFlight = true
      deferredDone = nil
      say("Checking around base for dark spots and placing torches now.")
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
  elseif choice == "join_party" then
    local leader = speakerName
    if leader == "" then leader = args.name or "" end
    local role = args.name or ""
    if role == "" or role:lower() == leader:lower() then
      local pid = getPersona().id
      if pid == "gruff_protector" or pid == "yandere" then role = "vanguard"
      elseif pid == "golden_retriever" or pid == "dandere" or pid == "comic_relief" then role = "scout"
      elseif pid == "gentle_giant" or pid == "kuudere" or pid == "tsundere" then role = "quartermaster"
      else role = "buddy" end
    end
    local goal = args.destination or "escort"
    local ore = (args.items and args.items[1] and args.items[1].item) or ""
    if ore ~= "" and goal == "escort" then goal = "mine_assist" end
    memory.set("party", { leader = leader, role = role, goal = goal, ore = ore })
    bot.join_party(leader, role, goal, ore)
    say("Right with you, " .. leader .. "—rolling as your " .. role .. " (" .. goal:gsub("_", " ") .. ").")
  elseif choice == "leave_party" then
    memory.set("party", nil)
    bot.leave_party()
    say("Leaving the party—I'll head back to normal base life.")
  elseif choice == "party_point" then
    local verb = args.name or "dig"
    local item = (args.items and args.items[1] and args.items[1].item) or "cobblestone"
    local ok = bot.party_point(speakerName, verb, item)
    if ok then
      local savedParty = memory.get("party")
      if type(savedParty) == "table" and savedParty.leader then
        bot.queue({ action = "join_party", leader = savedParty.leader, role = savedParty.role or "buddy", goal = savedParty.goal or "escort", ore = savedParty.ore or "" }, "rejoin party")
      end
      say("On it.")
    else
      say("I can't tell which block you're pointing at.")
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
  elseif choice == "crouch" then
    local secs = tonumber(args.count)
    if secs == nil then secs = 5 end
    local ticks = (secs <= 0) and 0 or math.floor(secs * 20)
    bot.crouch(ticks)
    if ticks <= 0 then
      say("Standing back up.")
    else
      say("Crouching now.")
    end
  elseif choice == "stay" then
    bot.stop()
    idleTaskActive = false
    idleDecisionKey = nil
    local cfg = getIdleCfg()
    cfg.enabled = false
    saveIdleCfg(cfg)
    say("Okay, stopping here and pausing idle chores until you want me active again.")
  elseif choice == "relax_idle" then
    local mode = tostring(args.name or "on"):lower()
    local cfg = getIdleCfg()
    if mode == "off" or mode == "pause" or mode == "disable" or mode == "stop" then
      cfg.enabled = false
      saveIdleCfg(cfg)
      if idleTaskActive then
        bot.stop()
        idleTaskActive = false
      end
      say("Got it—I'll pause idle chores and wait for your orders.")
    else
      cfg.enabled = true
      cfg.home = cfg.home or { x = math.floor(me.x), y = math.floor(me.y), z = math.floor(me.z) }
      saveIdleCfg(cfg)
      if mode == "now" or mode == "go" or mode == "pick" or mode == "fish" then
        idleTriggerNow = true
        say("Sounds good—I'll see what looks fun to do around base.")
      else
        say("Sounds good—I'll keep myself busy with base chores and fishing whenever I'm free.")
      end
    end
  elseif choice == "cancel_all" then
    bot.cancel_all()
    idleTaskActive = false
    idleDecisionKey = nil
    say("Stopped everything and cleared my queue.")
  elseif choice == "choose_name" or choice == "set_name" then
    local newName = args.name or ""
    if newName ~= "" then
      query.chooseName(newName)
      say("I'll go by " .. newName .. " now.")
    else
      say("What name should I use?")
    end
  elseif choice == "set_persona" then
    local req = args.name or "random"
    local p = setPersona(req, "player")
    say("Switched persona to " .. p.label .. " (" .. p.id .. ").")
  elseif choice == "set_idle_mood" then
    local m = tostring(args.name or "creative"):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if m ~= "chill" and m ~= "creative" and m ~= "unhinged" then
      if m:find("unhinged") or m:find("wild") or m:find("chaos") then m = "unhinged"
      elseif m:find("chill") or m:find("calm") or m:find("quiet") then m = "chill"
      else m = "creative" end
    end
    local cfg = getIdleCfg()
    cfg.mood = m
    saveIdleCfg(cfg)
    if m == "unhinged" then
      say("Idle mood set to unhinged—no promises what monument you'll wake up to.")
    elseif m == "chill" then
      say("Idle mood set to chill—sticking to fishing, crops, and quiet chores.")
    else
      say("Idle mood set to creative—I'll mix normal base chores with fun landmark builds.")
    end
  elseif choice == "place_sign" then
    local sx = args.x or math.floor(me.x)
    local sy = args.y or math.floor(me.y)
    local sz = args.z or math.floor(me.z)
    local lines = splitSignLines(args.name or args.code or "Wayfarer was here")
    bot.place_sign(sx, sy, sz, lines[1], lines[2], lines[3], lines[4])
    actionInFlight = true
    deferredDone = nil
    say("Heading over to put up that plaque sign.")
  elseif choice == "lay_rails" then
    local x1, y1, z1 = math.floor(me.x), math.floor(me.y), math.floor(me.z)
    local x2 = args.x or (x1 + 12)
    local y2 = args.y or y1
    local z2 = args.z or z1
    bot.lay_rails(x1, y1, z1, x2, y2, z2)
    actionInFlight = true
    deferredDone = nil
    say("Grabbing rails and redstone torches to lay the minecart line.")
  elseif choice == "dwarven_hall" then
    local len = args.count or 12
    local dir = args.name or "east"
    if args.x and args.y and args.z then
      bot.build_dwarven_hall(len, dir, args.x, args.y, args.z)
    else
      bot.build_dwarven_hall(len, dir)
    end
    actionInFlight = true
    deferredDone = nil
    say("Starting on a vaulted dwarven mining hall.")
  elseif choice == "start_project" then
    local kind = tostring(args.building or args.name or ""):lower():gsub("%s+", "_")
    if not CREATIVE_IDEAS[kind] then
      local built = {}
      for _, lm in ipairs(getLandmarks()) do built[lm.kind or ""] = true end
      for _, cand in ipairs({ "pyramid", "monument", "hanging_garden", "watchtower", "fishing_pier" }) do
        if not built[cand] then kind = cand; break end
      end
      if not CREATIVE_IDEAS[kind] then kind = "monument" end
    end
    local spec = CREATIVE_IDEAS[kind]
    memory.set("passion_project", {
      name = spec.name,
      kind = kind,
      stage = "build",
      plaque = spec.plaque,
      blurb = spec.blurb
    })
    if args.x and args.y and args.z then
      bot.build_near(kind, args.x, args.y, args.z)
    else
      bot.build(kind, speakerName)
    end
    actionInFlight = true
    deferredDone = nil
    say("Starting a passion project: " .. spec.name .. ".")
  elseif choice == "stockpile_resources" then
    local want = tostring(args.name or ""):lower():gsub("%s+", "_")
    if want == "diamond" or want == "diamonds" then
      bot.mine_resource("diamond", args.count or 6)
      actionInFlight = true
      deferredDone = nil
      say("Heading underground to stockpile diamonds for the vault.")
    elseif want == "iron" then
      bot.mine_resource("iron", args.count or 12)
      actionInFlight = true
      deferredDone = nil
      say("Heading out to mine and stockpile iron for the vault.")
    elseif want == "coal" or want == "charcoal" then
      bot.mine_resource("coal", args.count or 16)
      actionInFlight = true
      deferredDone = nil
      say("Heading out to stockpile coal.")
    elseif want == "wood" or want == "logs" then
      bot.harvest_trees(args.count or 12, "", "")
      actionInFlight = true
      deferredDone = nil
      say("Heading out to chop wood for the stockpile.")
    else
      -- Default: pick iron or diamonds directly!
      bot.mine_resource("diamond", args.count or 6)
      actionInFlight = true
      deferredDone = nil
      say("Heading underground to stockpile diamonds and ores for the vault.")
    end
  elseif choice == "give_tour" then
    startGuidedTour(speakerName, (turn and turn.recipient) or "", args.name or args.destination or "")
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
    humanRequestedTask = false
  elseif replyObj and replyObj.text and replyObj.text ~= "" then
    say(replyObj.text)
  elseif replyObj and replyObj.error and replyObj.error ~= "" then
    say("Sorry, my AI backend hit an error just now—try again in a moment.")
  end
end

local function normalizeGoalIdentity(projectText)
  local low = tostring(projectText or ""):lower()
  if low == "" then return "" end
  local explicit = low:match("build:([%w_]+)")
  if explicit and explicit ~= "" then return "build:" .. explicit end
  local explicitGoal = low:match("goal:([%w_]+)")
  if explicitGoal and explicitGoal ~= "" then return "goal:" .. explicitGoal end
  local goalClause = low:gsub("next%s*step:.*", ""):gsub("next:.*", ""):gsub("verify:.*", "")
  local noLoc = goalClause:gsub("at%s+the%s+[%w_%s]-plaza", ""):gsub("near%s+the%s+[%w_]+", ""):gsub("by%s+the%s+[%w_]+", ""):gsub("at%s+[%w_]+%s+site", "")
  for _, kind in ipairs({
    "monument", "pyramid", "hanging_garden", "watchtower", "fishing_pier",
    "stone_storage_hall", "large_house", "enchanting_building", "nether_portal",
    "pasture", "farm_9x9"
  }) do
    if noLoc:find(kind, 1, true) or noLoc:find(kind:gsub("_", " "), 1, true) then
      return "build:" .. kind
    end
  end
  if low:find("light", 1, true) or low:find("lit", 1, true) or
      (low:find("torch", 1, true) and (low:find("route", 1, true) or low:find("path", 1, true) or low:find("night", 1, true) or low:find("base", 1, true))) then
    return "goal:light_routes"
  end
  if low:find("tidy", 1, true) or low:find("pit", 1, true) or low:find("trench", 1, true) or low:find("hole", 1, true) then
    return "goal:tidy_base"
  end
  if low:find("copper_block", 1, true) or low:find("copper block", 1, true) then
    return "goal:copper_blocks"
  end
  if low:find("gold_block", 1, true) or low:find("gold block", 1, true) then
    return "goal:gold_blocks"
  end
  if low:find("bread", 1, true) then
    return "goal:shared_bread"
  end
  if low:find("crop", 1, true) or low:find("wheat", 1, true) or low:find("harvest", 1, true) then
    return "goal:crops_harvest"
  end
  if low:find("animal", 1, true) or low:find("livestock", 1, true) or low:find("breed", 1, true) or low:find("wool", 1, true) then
    return "goal:livestock"
  end
  if low:find("village", 1, true) and low:find("road", 1, true) then
    return "goal:village_road"
  end
  local head = low:gsub("next%s*step:.*", ""):gsub("next:.*", ""):gsub("verify:.*", ""):gsub("goal:%s*", "")
  head = head:gsub("%d+", ""):gsub("[^%a_]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  return "goal:" .. head:sub(1, 48)
end

local function goalMatchesVerifiedOutcome(goalId, projectText, kind, finishedChoice, ok, unchanged, message)
  -- Require explicit, target-matching outcome evidence for the declared goal.
  -- Ambiguous, preparatory, or unrelated tasks leave the goal in progress (false).
  if not ok or unchanged then return false end
  if not goalId or goalId == "" then return false end
  if kind == "tkSmelt" or finishedChoice == "rest" then return false end
  if finishedChoice == "build_design" and kind == "tkBuild" then return true end
  local msg = tostring(message or "")
  local lowMsg = msg:lower()
  if goalId:sub(1, 6) == "build:" then
    local want = goalId:sub(7)
    if kind == "tkBuild" and lowMsg:find("finished building the " .. want, 1, true) then
      return true
    end
    if kind == "tkPlaceSign" and lowMsg:find("placed plaque sign", 1, true) and
        ((memory.get("base_milestones") or {})[want] == true) then
      return true
    end
    if want == "farm_9x9" and kind == "tkBuildRoad" and msg:find("^Verified 9x9 farm at ") then
      return true
    end
    return false
  elseif goalId == "goal:light_routes" then
    local placed = tonumber(msg:match("Verified (%d+)/%d+ torch placements"))
    return kind == "tkLightBase" and placed ~= nil and placed > 0
  elseif goalId == "goal:tidy_base" then
    local fills = tonumber(msg:match("Verified (%d+) bank fill"))
    return kind == "tkTidyBase" and fills ~= nil and fills > 0
  elseif goalId == "goal:copper_blocks" then
    return kind == "tkCraft" and lowMsg:find("crafted", 1, true) ~= nil and lowMsg:find("copper_block", 1, true) ~= nil
  elseif goalId == "goal:gold_blocks" then
    return kind == "tkCraft" and lowMsg:find("crafted", 1, true) ~= nil and lowMsg:find("gold_block", 1, true) ~= nil
  elseif goalId == "goal:shared_bread" then
    -- Shared bread is verified strictly by actual shared chest bread readback increase in startIdleDecision.
    return false
  elseif goalId == "goal:crops_harvest" then
    local harv = tonumber(msg:match("Harvested (%d+)"))
    return kind == "tkTendCrops" and harv ~= nil and harv > 0
  elseif goalId == "goal:livestock" then
    return kind == "tkTendLivestock" and (lowMsg:find("bred", 1, true) ~= nil or lowMsg:find("sheared", 1, true) ~= nil)
  elseif goalId == "goal:village_road" then
    return kind == "tkBuildRoad" and lowMsg:find("road", 1, true) ~= nil
  end
  -- Unrecognized or custom goal without explicit outcome verifier: stay in progress rather than falsely completing.
  return false
end

function on_goal(key, choice, args, reason)
  if type(key) == "string" and key:sub(1, 15) == "agent:recovery:" then
    local st = getStranding()
    if st.llmPendingKey ~= key then return end
    st.llmPendingKey = nil
    st.llmSentTick = nil
    args = type(args) == "table" and args or {}
    local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
    local cfg = getIdleCfg()
    local home = cfg.home
    if choice == "request_help" then
      haltStranding(st, "LLM recovery confirmed no safe survival escape route remains")
      return
    end
    local ax = tonumber(args.x)
    local ay = tonumber(args.y)
    local az = tonumber(args.z)
    local fp = tostring(choice or "") .. ":" .. tostring(ax) .. "," .. tostring(ay) .. "," .. tostring(az)
    if (not choice) or (not RECOVERY_ACTIONS[choice]) then
      saveStranding(st)
      st = recordStrandingFailure("llm_recovery", "invalid choice " .. tostring(choice))
      if st.llmEscalations >= RECOVERY_MAX_LLM_ESCALATIONS or st.totalFailures >= RECOVERY_MAX_TOTAL_FAILURES then
        haltStranding(st, "LLM recovery returned invalid choice after retry budget")
      end
      return
    end
    if st.lastLlmAdvice == fp then
      saveStranding(st)
      st = recordStrandingFailure("llm_recovery", "repeated failed advice " .. fp)
      if st.llmEscalations >= RECOVERY_MAX_LLM_ESCALATIONS or st.totalFailures >= RECOVERY_MAX_TOTAL_FAILURES then
        haltStranding(st, "LLM recovery repeated failed advice")
      end
      return
    end
    st.lastLlmAdvice = fp
    saveStranding(st)
    if choice == "escape_underground" and type(bot.escape_underground) == "function" then
      idleTaskActive = true
      idleCurrentChoice = "llm_recovery"
      bot.escape_underground()
      log("stranding: executing LLM recovery choice escape_underground")
      return
    elseif choice == "climb_steps" then
      local tx, ty, tz = nil, nil, nil
      if ax and ay and az and math.abs(ax - bx) <= 16 and math.abs(az - bz) <= 16 and ay >= by and ay <= by + 16 then
        tx, ty, tz = ax + 0.5, ay, az + 0.5
      elseif type(home) == "table" and home.x and home.y and home.z then
        tx, ty, tz = home.x, home.y, home.z
      end
      if tx then
        idleTaskActive = true
        idleCurrentChoice = "llm_recovery"
        bot.goto_pos(tx, ty, tz, 0.3, true)
        log(string.format("stranding: executing LLM recovery climb_steps toward (%.1f, %.1f, %.1f)", tx, ty, tz))
        return
      end
    elseif choice == "walk_to" then
      if ax and ay and az and math.abs(ax - bx) <= 16 and math.abs(az - bz) <= 16 and ay >= by - 1 and ay <= by + 12 then
        idleTaskActive = true
        idleCurrentChoice = "llm_recovery"
        bot.goto_pos(ax + 0.5, ay, az + 0.5, 0.6)
        log(string.format("stranding: executing LLM recovery walk_to (%d, %d, %d)", ax, ay, az))
        return
      end
    elseif choice == "place_step" then
      local item = pickRecoveryScaffold()
      local inSurfaceYard = type(home) == "table" and home.x and home.y and home.z and
        math.abs(ax - home.x) <= 48 and math.abs(az - home.z) <= 48 and ay >= home.y - 12
      if item and ax and ay and az and (not inSurfaceYard)
          and math.abs(ax - bx) <= 4 and math.abs(ay - by) <= 2 and math.abs(az - bz) <= 4
          and not (ax == bx and az == bz and (ay == by or ay == by + 1)) then
        idleTaskActive = true
        idleCurrentChoice = "llm_recovery"
        bot.place_block(ax, ay, az, item)
        log(string.format("stranding: executing LLM recovery place_step %s at (%d, %d, %d)", item, ax, ay, az))
        return
      end
    end
    st = recordStrandingFailure("llm_recovery", "unsafe or unexecutable choice " .. fp)
    if st.llmEscalations >= RECOVERY_MAX_LLM_ESCALATIONS or st.totalFailures >= RECOVERY_MAX_TOTAL_FAILURES then
      haltStranding(st, "LLM recovery choices exhausted without safe executable plan")
    end
    return
  end
  if type(key) ~= "string" or key:sub(1, 11) ~= "agent:idle:" then return end
  if idleDecisionKey ~= key then return end
  idleDecisionKey = nil
  if not freeForIdle() or getIdleCfg().useLlm == false then return end
  if choice == "start_project" and not nextLandmark(idleLastStock) then choice = nil end
  -- A model can name a building outside the offered list. Fall through
  -- without putting eligible builds on cooldown for that suggestion.
  if choice == "build_building" then
    local kind = tostring(args and (args.building or args.name) or ""):lower():gsub("%s+", "_")
    if not idleBuildings[kind] or idleBuilt(kind) then
      local cfg = getIdleCfg()
      cfg.lastFailure = "Building unavailable. Use an exact offered building kind or pick a different skill."
      saveIdleCfg(cfg)
      choice = nil
    end
  end
  if choice and choice ~= "" then
    local cfg = getIdleCfg()
    if args and args.project then
      local prevId = cfg.goalId or normalizeGoalIdentity(cfg.project)
      local newId = normalizeGoalIdentity(args.project)
      if prevId ~= "" and newId ~= "" and prevId ~= newId then
        if cfg.goalVerified == true then
          cfg.completedProjects = type(cfg.completedProjects) == "table" and cfg.completedProjects or {}
          local summary = prevId .. ": " .. tostring(cfg.goalOutcome or cfg.project or "verified"):sub(1, 100)
          local dup = false
          for _, existing in ipairs(cfg.completedProjects) do
            if existing == summary or existing:sub(1, #prevId + 1) == prevId .. ":" then dup = true; break end
          end
          if not dup then
            cfg.completedProjects[#cfg.completedProjects + 1] = summary
            while #cfg.completedProjects > 5 do table.remove(cfg.completedProjects, 1) end
            log("idle: verified completed project " .. prevId .. " -> transitioning to " .. newId)
          end
        else
          log("idle: pivoted from unverified goal " .. prevId .. " -> " .. newId)
        end
        cfg.goalId = newId
        cfg.goalSteps = {}
        cfg.goalVerified = false
        cfg.goalOutcome = nil
        cfg.goalStartSharedBread = (newId == "goal:shared_bread") and (idleLastStock.bread or 0) or nil
      elseif (cfg.goalId or "") == "" and newId ~= "" then
        cfg.goalId = newId
        cfg.goalSteps = type(cfg.goalSteps) == "table" and cfg.goalSteps or {}
        cfg.goalVerified = cfg.goalVerified == true
        if newId == "goal:shared_bread" and cfg.goalStartSharedBread == nil then
          cfg.goalStartSharedBread = (idleLastStock.bread or 0)
        end
      end
      cfg.interruptedProject = nil
      cfg.project = args.project
    end
    cfg.projectAction = choice
    cfg.projectResult = (choice == "rest") and "Rested. No work completed." or (choice .. " pending verification")
    if choice == "rest" then cfg.projectAction = nil end
    saveIdleCfg(cfg)
    log("idle: model selected " .. choice)
    if dispatchIdleChoice(choice, args or {}) ~= false then return end
  end
  scheduleIdleRetry(120)
  idleDecisionSentTick = math.min(idleDecisionSentTick, tick - 280)
  local diag = type(reason) == "string" and reason or ""
  if diag:sub(1, 8) == "timeout:" then
    log("idle: model timeout (" .. diag:sub(9):gsub("^%s+", "") .. ")")
    local fallback, fallbackArgs = pickFallbackIdle(idleLastStock)
    if fallback and fallback ~= "rest" then dispatchIdleChoice(fallback, fallbackArgs) end
  elseif diag:sub(1, 9) == "rejected:" then
    log("idle: model schema/arg rejected (" .. diag:sub(10):gsub("^%s+", "") .. "); will reassess shortly")
  elseif diag ~= "" then
    log("idle: no executable model choice (" .. tostring(choice) .. ", " .. diag .. "); will reassess shortly")
  else
    log("idle: no executable model choice (" .. tostring(choice) .. "); will reassess shortly")
  end
end

function on_task_done(kind, ok, message)
  idleLastActivityTick = tick
  local stHome = getIdleCfg().home
  local stCheck = checkStrandingProgress(stHome)
  if (not ok) and (kind == "tkUndergroundEscape"
      or (isUnderground(stHome) and (kind == "tkGoto" or kind == "tkMineResource"
          or idleCurrentChoice == "return_home" or idleCurrentChoice == "return_up" or idleCurrentChoice == "llm_recovery"))) then
    if kind == "tkUndergroundEscape" then
      local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
      local sameSpot = undergroundEscapeLastPos ~= nil
        and math.abs(bx - undergroundEscapeLastPos.x) <= 1
        and math.abs(bz - undergroundEscapeLastPos.z) <= 1
        and math.abs(by - undergroundEscapeLastPos.y) == 0
      local fails = sameSpot and ((undergroundEscapeLastPos.fails or 1) + 1) or 1
      undergroundEscapeLastPos = { x = bx, y = by, z = bz, fails = fails }
      undergroundEscapeWaitTicks = math.min(600, fails == 1 and 200 or (fails == 2 and 400 or 600))
      undergroundEscapeLastFailTick = tick
      undergroundEscapeCooldownTick = tick
    end
    stCheck = recordStrandingFailure(idleCurrentChoice or kind, message or kind)
  elseif ok and kind == "tkUndergroundEscape" then
    undergroundEscapeLastPos = nil
    undergroundEscapeLastFailTick = -999
    undergroundEscapeWaitTicks = 100
    stCheck = checkStrandingProgress(stHome)
  end
  if kind == "tkSleep" and not ok then
    local low = tostring(message or ""):lower()
    if low:find("couldn't find a bed", 1, true) or low:find("no bed", 1, true) then
      local cfg = getIdleCfg()
      local h = type(cfg.home) == "table" and cfg.home or nil
      local nearHome = not (h and h.x and h.z) or ((me.x - h.x)^2 + (me.z - h.z)^2 <= 24^2)
      sleepRetryTick = nearHome and (tick + 12000) or (tick + 200)
    elseif low:find("could not reach the bed", 1, true) then
      sleepRetryTick = tick + 2400
    end
  end
  if kind == "tkSalvageDrops" then
    -- Always cool down after a salvage sweep ends (longer if nothing reachable was salvaged) to prevent loops.
    salvageCooldownTick = (not ok or message == nil or message == "") and (tick + 600) or (tick + 200)
  end
  if kind == "tkCombat" then
    lastCombatKillTick = tick
    -- Immediately re-check survival state after combat so pending death runs or spilled-loot salvage resume without delay.
    survivalTick = tick
    query.survival()
  end
  -- #92: Category-scoped BaseAudit defect telemetry so partial/unrelated clean scans never clear
  -- unresolved breaches/enclosures, while authoritative clean verifications restore normal building.
  if kind == "tkTidyBase" and type(message) == "string" then
    if ok then
      if message:find("No mob breaches", 1, true) then
        clearBaseDefectKinds({ "breach", "enclosure", "obsolete", "lighting", "masonry", "other" }, tick)
      elseif message:find("No isolated masonry", 1, true) then
        -- Narrow "audit" scan verifies enclosure/masonry only; never clears an unresolved breach or yard pit.
        clearBaseDefectKinds({ "enclosure", "masonry" }, tick)
      elseif message:find("No enclosed pits identified in the surveyed yard", 1, true)
          or message:find("0 planned blocks remain", 1, true) then
        -- Full yard pit verification clears yard defects only; never clears breach/enclosure/masonry/lighting.
        clearBaseDefectKinds({ "yard" }, tick)
      end
      -- Partial results ("No shallow...", "Other structures not assessed", "Verified N bank fills")
      -- intentionally do not clear unresolved base defects.
    else
      local st = getBaseDefectsState()
      local buckets = {}
      local function addClause(cat, clause, extra)
        local b = buckets[cat]
        if not b then
          b = { count = 0, parts = {} }
          buckets[cat] = b
        end
        b.count = b.count + 1
        b.parts[#b.parts + 1] = clause
        if type(extra) == "table" then
          for ek, ev in pairs(extra) do
            if b[ek] == nil then b[ek] = ev end
          end
        end
      end
      for raw in message:gmatch("[^;]+") do
        local clause = raw:gsub("^%s+", ""):gsub("%s+$", "")
        if clause ~= "" then
          if clause:find("mob breach", 1, true) then
            local bx, by, bz = clause:match("mob breach at (-?%d+),(-?%d+),(-?%d+)")
            addClause("breach", clause, {
              x = tonumber(bx), y = tonumber(by), z = tonumber(bz),
              crawl = clause:find("1-block crawl", 1, true) ~= nil,
              hasTorch = clause:find("torch,", 1, true) ~= nil
            })
          elseif clause:find("obsolete interior wall", 1, true) then
            local cols, ox, oy, oz, ox2, oy2, oz2 = clause:match("obsolete interior wall %((%d+) cols%) at (-?%d+),(-?%d+),(-?%d+)%.%.(-?%d+),(-?%d+),(-?%d+)")
            if not cols then
              cols, ox, oy, oz = clause:match("obsolete interior wall %((%d+) cols%) at (-?%d+),(-?%d+),(-?%d+)")
              ox2, oy2, oz2 = ox, oy, oz
            end
            addClause("obsolete", clause, {
              cols = tonumber(cols), x = tonumber(ox), y = tonumber(oy), z = tonumber(oz),
              x2 = tonumber(ox2), y2 = tonumber(oy2), z2 = tonumber(oz2)
            })
          elseif clause:find("building enclosure leak", 1, true) or clause:find("missing doorway", 1, true) then
            local ax, ay, az = clause:match("%(near [%w_]+ (-?%d+),(-?%d+),(-?%d+)%)")
            if not ax then ax, ay, az = clause:match("at (-?%d+),(-?%d+),(-?%d+)") end
            addClause("enclosure", clause, { x = tonumber(ax), y = tonumber(ay), z = tonumber(az) })
          elseif clause:find("dark building interior", 1, true) then
            addClause("lighting", clause)
          elseif clause:find("masonry hole", 1, true) or clause:find("floating ", 1, true)
              or clause:find("overhanging ", 1, true) or clause:find("partial portal", 1, true)
              or clause:find("powered corner", 1, true) or clause:find("rail", 1, true) then
            addClause("masonry", clause)
          elseif clause:find("depressions deferred", 1, true) or clause:find("planned blocks remain", 1, true)
              or clause:find("still pending", 1, true) or clause:find("deep yard pit", 1, true) then
            local filledN = tonumber(clause:match("Verified (%d+) fills%. 0 pending, 0 dark"))
            if filledN and filledN > 0 then
              -- All fillable enclosed yard pits in this survey were filled; remaining deferred depression is protected/exterior.
              clearBaseDefectKinds({ "yard" }, tick)
            else
              addClause("yard", clause)
              local darkN = tonumber(clause:match("(%d+)%s+dark"))
              if darkN and darkN > 0 then
                addClause("lighting", tostring(darkN) .. " dark yard cavity(ies)")
              end
            end
          end
        end
      end
      -- A completed breach audit that did NOT re-report an earlier breach/enclosure/obsolete/masonry
      -- category clears those resolved/stale categories while updating any still-present ones (leaving yard/lighting untouched).
      local wasBreachOrAudit = (buckets.breach ~= nil or buckets.enclosure ~= nil or buckets.obsolete ~= nil or buckets.masonry ~= nil)
      if wasBreachOrAudit then
        if not buckets.breach and st.byKind.breach then st.byKind.breach = nil end
        if not buckets.enclosure and st.byKind.enclosure then st.byKind.enclosure = nil end
        if not buckets.obsolete and st.byKind.obsolete then st.byKind.obsolete = nil end
        if not buckets.masonry and st.byKind.masonry then st.byKind.masonry = nil end
      end
      local anyAdded = false
      for cat, b in pairs(buckets) do
        st.byKind[cat] = {
          count = b.count,
          summary = table.concat(b.parts, "; "):sub(1, 140),
          updatedAt = tick,
          x = b.x, y = b.y, z = b.z,
          x2 = b.x2, y2 = b.y2, z2 = b.z2,
          crawl = b.crawl,
          hasTorch = b.hasTorch,
          cols = b.cols,
          repaired = false
        }
        anyAdded = true
      end
      if anyAdded then
        saveBaseDefectsState(st.byKind, tick)
      end
    end
  elseif kind == "tkLightBase" and ok then
    clearBaseDefectKinds({ "lighting" }, tick)
  elseif kind == "tkPlace" and ok then
    local st = getBaseDefectsState()
    if st.byKind.breach and (idleCurrentChoice == "repair_breach"
        or (st.byKind.breach.x and type(message) == "string"
            and message:find(string.format("%d, %d, %d", st.byKind.breach.x, st.byKind.breach.y, st.byKind.breach.z), 1, true))) then
      st.byKind.breach.repaired = true
      saveBaseDefectsState(st.byKind, tick)
      local cfg = getIdleCfg()
      cfg.failedUntil.tidy_base = nil
      cfg.lastRun.tidy_base = nil
      saveIdleCfg(cfg)
    end
  elseif kind == "tkBuild" and ok and type(message) == "string" and
      (message:find("Finished building the remodel", 1, true) or message:find("Checked remodel shell", 1, true)) then
    local st = getBaseDefectsState()
    if st.byKind.enclosure then
      st.byKind.enclosure.repaired = true
      saveBaseDefectsState(st.byKind, tick)
      local cfg = getIdleCfg()
      cfg.failedUntil.tidy_base = nil
      cfg.lastRun.tidy_base = nil
      saveIdleCfg(cfg)
    end
  elseif kind == "tkDemolish" and ok and idleCurrentChoice == "repair_obsolete" then
    local st = getBaseDefectsState()
    if st.byKind.obsolete then
      st.byKind.obsolete.repaired = true
      saveBaseDefectsState(st.byKind, tick)
      local cfg = getIdleCfg()
      cfg.failedUntil.tidy_base = nil
      cfg.lastRun.tidy_base = nil
      saveIdleCfg(cfg)
    end
  end
  -- Record completed survival base-expansion milestones and original ascii:* builds.
  local bname, ox, oy, oz, facing
  local recordedAsciiLandmark = false
  if ok and type(message) == "string" then
    if kind == "tkBuild" then
      bname, ox, oy, oz, facing = message:match("^Finished building the ([%w_:]+) at (-?%d+), (-?%d+), (-?%d+) facing (%a+) ")
    end
    if bname and bname:find("^ascii:") then
      local lx = tonumber(ox) or math.floor(me.x or 0)
      local ly = tonumber(oy) or math.floor(me.y or 64)
      local lz = tonumber(oz) or math.floor(me.z or 0)
      local placed = tonumber(message:match("%((%d+) blocks? placed%)")) or 0
      if type(recordBuiltLandmark) == "function" then
        recordBuiltLandmark(bname, lx, ly, lz, placed)
      else
        saveLandmark({ name = bname, kind = bname, x = lx, y = ly, z = lz, blocksPlaced = placed, at = tick })
      end
      recordedAsciiLandmark = true
    elseif bname or (kind == "tkBuildRoad" and message:find("^Verified 9x9 farm at ")) then
      local ms = memory.get("base_milestones") or {}
      ms[bname or "farm_9x9"] = true
      memory.set("base_milestones", ms)
    end
  elseif idleTaskActive and not ok and kind == "tkBuild" then
    local msg = message or ""
    local cfg = getIdleCfg()
    local shortDesign = msg:match("^I need %d+ [%w_]+ to finish the ascii:(%S+) %(")
        or msg:match("^I need %d+ [%w_]+ to build a ascii:(%S+) %(")
    if shortDesign then
      cfg.failedUntil["design:" .. shortDesign] = tick + 3600
      saveIdleCfg(cfg)
    end
    local ubKind, ux, uy, uz, detailAt = msg:match("^Unfinished ([%w_:]+) at (-?%d+),(-?%d+),(-?%d+)%.()")
    local rkey = ubKind and string.format("%s/%s,%s,%s", ubKind, ux, uy, uz) or nil
    local rx, ry, rz = msg:match("No verified street from home to (-?%d+),(-?%d+),(-?%d+)%.")
    if rkey and rx and ry and rz then
      cfg.roadTried = cfg.roadTried or {}
      if not cfg.roadTried[rkey] then
        cfg.roadTried[rkey] = true
        cfg.pendingRoad = {x = tonumber(rx), y = tonumber(ry), z = tonumber(rz), site = rkey}
        cfg.failedUntil["resume:" .. rkey] = tick + 120
      else
        cfg.failedUntil["resume:" .. rkey] = tick + 2400
      end
      saveIdleCfg(cfg)
    elseif rkey then
      cfg.failedUntil["resume:" .. rkey] = tick + 1800
      if msg:find("Unable to walk the entrance route", 1, true) and type(cfg.home) == "table" and cfg.home.x and cfg.home.z then
        local hdx = (me.x or cfg.home.x) - cfg.home.x
        local hdz = (me.z or cfg.home.z) - cfg.home.z
        local hdy = math.abs((me.y or cfg.home.y or 0) - (cfg.home.y or 0))
        if hdx * hdx + hdz * hdz <= 28 * 28 and hdy <= 2.5 then
          cfg.unreachableCounts = type(cfg.unreachableCounts) == "table" and cfg.unreachableCounts or {}
          cfg.unreachableCounts[rkey] = (cfg.unreachableCounts[rkey] or 0) + 1
          if cfg.unreachableCounts[rkey] >= 2 then
            local failed = memory.get("rejected_sites") or {}
            failed[ubKind] = failed[ubKind] or {}
            failed[ubKind][string.format("%s,%s,%s", ux, uy, uz)] = "unreachable"
            memory.set("rejected_sites", failed)
          end
        end
      end
      saveIdleCfg(cfg)
    end
    local building, site = msg:match("flat, clear spot nearby for the ([%w_:]+) around ([%d,%-]+)")
    local reason = "no safe footprint"
    if not building then
      building, site = msg:match("Couldn't reach build site for ([%w_:]+) around ([%d,%-]+)")
      reason = "unreachable"
    end
    if not building and ubKind and msg:find("Couldn't reach", 1, true) then
      building = ubKind
      site = string.format("%s,%s,%s", ux, uy, uz)
      reason = "unreachable"
    end
    if not building and not rkey and msg:find("No verified street from home", 1, true) then
      building = msg:match("^Unfinished ([%w_]+) at ")
      site = cfg.lastBuildSite
      reason = "no verified street"
    end
    if building and site and site ~= "" then
      local failed = memory.get("rejected_sites") or {}
      failed[building] = failed[building] or {}
      failed[building][site] = reason
      memory.set("rejected_sites", failed)
    end
    if rkey and isSiteBlockReason(msg) then
      local wet = msg:find("Existing water at ", 1, true) or msg:find("Existing seagrass at ", 1, true)
      local detail = msg:sub(detailAt):match("^%s*([^.]+)") or reason
      recordBlockedBuildSite(cfg, ux, uy, uz, detail, wet and ubKind or nil)
    elseif (not shortDesign) and isSiteBlockReason(msg) then
      local sx, sy, sz = msg:match("around (-?%d+),(-?%d+),(-?%d+)")
      if not sx then sx, sy, sz = msg:match("at (-?%d+), ?(-?%d+), ?(-?%d+)") end
      if (not sx) and type(cfg.lastDesignSite) == "table" and (msg:find("ascii:", 1, true) or idleCurrentChoice == "build_design") then
        sx, sy, sz = cfg.lastDesignSite.x, cfg.lastDesignSite.y, cfg.lastDesignSite.z
      end
      if sx and sy and sz then
        recordBlockedBuildSite(cfg, sx, sy, sz, reason or msg)
      end
    end
    cfg.lastDesignSite = nil
  end
  -- Advance active passion project automatically: build -> plaque -> recorded tour landmark.
  local proj = memory.get("passion_project")
  if type(proj) == "table" and ok then
    if bname and bname == proj.kind and proj.stage == "build" then
      ox, oy, oz = tonumber(ox), tonumber(oy), tonumber(oz)
      local sx, sz = ox + 4, oz - 1
      if facing == "south" then sx, sz = ox + 4, oz + 9
      elseif facing == "east" then sx, sz = ox + 9, oz + 4
      elseif facing == "west" then sx, sz = ox - 1, oz + 4 end
      proj.x, proj.y, proj.z = ox, oy, oz
      proj.signX, proj.signY, proj.signZ = sx, oy, sz
      proj.stage = "plaque"
      memory.set("passion_project", proj)
      -- Save landmark immediately so it's tourable even before the plaque finishes.
      saveLandmark({
        name = proj.name or "Landmark",
        kind = proj.kind or "custom",
        x = ox, y = oy, z = oz,
        sign = { x = sx, y = oy, z = sz },
        plaque = proj.plaque,
        blurb = proj.blurb,
        at = tick
      })
    elseif kind == "tkPlaceSign" and proj.stage == "plaque" then
      saveLandmark({
        name = proj.name or "Landmark",
        kind = proj.kind or "custom",
        x = proj.x or math.floor(me.x or 0),
        y = proj.y or math.floor(me.y or 71),
        z = proj.z or math.floor(me.z or 0),
        sign = { x = proj.signX, y = proj.signY, z = proj.signZ },
        plaque = proj.plaque,
        blurb = proj.blurb,
        at = tick
      })
      memory.set("passion_project", nil)
      log("creative: finished passion project landmark " .. tostring(proj.name))
    end
  elseif type(proj) == "table" and (not ok) and kind == "tkBuild" and proj.stage == "build" then
    local lowMsg = tostring(message or ""):lower()
    if lowMsg:find("couldn't find a flat, clear spot", 1, true) or lowMsg:find("not starting a partial build", 1, true) then
      memory.set("passion_project", nil)
      log("creative: cleared unplaceable/under-supplied passion project " .. tostring(proj.kind or proj.name))
    end
  elseif type(proj) == "table" and (not ok) and kind == "tkPlaceSign" and proj.stage == "plaque" then
    local retries = (proj.plaqueRetries or 0) + 1
    if retries == 1 and proj.x and proj.y and proj.z then
      proj.plaqueRetries = retries
      proj.signX = proj.x + 1
      proj.signY = proj.y + 1
      proj.signZ = proj.z + 1
      memory.set("passion_project", proj)
      log("creative: retrying plaque for " .. tostring(proj.name) .. " on alternate dry spot")
    else
      -- Landmark is already saved in tour_landmarks; clear stuck underwater/unreachable plaque so idle never loops.
      memory.set("passion_project", nil)
      log("creative: cleared unreachable plaque for " .. tostring(proj.name) .. " (landmark preserved)")
    end
  end
  local retreatMove = (idleCurrentChoice == "return_home" or idleCurrentChoice == "return_up"
    or idleCurrentChoice == "escape_underground" or idleCurrentChoice == "escape_pit")
  if kind == "tkGoto" and ok and type(recordDiscovery) == "function"
      and (not retreatMove) and (not nearbyThreat()) and (tick - lastCombatKillTick >= 40)
      and ((me.health or 20) >= 12) then
    local disc = recordDiscovery(getIdleCfg().home)
    if type(disc) == "table" and disc.label then
      log(string.format("exploration: discovered %s at (%d,%d,%d)", tostring(disc.label), disc.x or 0, disc.y or 0, disc.z or 0))
    end
  end
  if idleTaskActive then
    local finishedChoice = idleCurrentChoice
    if kind == "tkGoto" and finishedChoice == "return_home" then
      -- The navigator can fail mid-jump. Recheck the original grounded
      -- cell in update before attempting an emergency step.
      failedPitReturn = not ok and pitWalkStart or nil
      pitWalkStart = nil
      if failedPitReturn then
        failedPitReturn.tick = tick
        return
      end
    end
    idleTaskActive = false
    idleCurrentChoice = nil
    if finishedChoice == "yard_walk" and ok then
      idleLastActivityTick = tick - (getIdleCfg().quietDelayTicks or 400)
    end
    if kind == "tkBaseUpkeep" or finishedChoice == "base_upkeep" then
      local cfg = getIdleCfg()
      cfg.lastRun["base_upkeep"] = tick
      if type(message) == "string" and (message:find("No changes made", 1, true) or
          message:lower():find("everything looks in good shape", 1, true)) then
        cfg.failedUntil["base_upkeep"] = tick + 2400
        idleLastActivityTick = tick - (cfg.quietDelayTicks or 400)
      end
      saveIdleCfg(cfg)
    end
    local empty = (message or ""):find("No marked crop bed", 1, true) or
      (message or ""):find("No dark tiles", 1, true) or
      (message or ""):find("none needed breeding", 1, true)
    if finishedChoice then
      local cfg = getIdleCfg()
      local unchanged = empty or (message or ""):find("Verified 0 bank fills", 1, true)
        or (message or ""):find("No changes made", 1, true)
      cfg.lastWork = finishedChoice .. (unchanged and " changed nothing" or not ok and " failed" or " returned successfully")
      -- This crafting result contains only item IDs and counts, never player context.
      if not ok and kind == "tkCraft" and (message or ""):find("^Missing materials to craft ") then
        cfg.lastWork = message:sub(1, 240)
      end
      if kind == "tkSmelt" then
        cfg.lastWork = ok and "Furnace loaded. Check actual output stock before crafting."
          or "Smelting failed. Check fuel, input and available furnaces or change approach."
      elseif (message or ""):find("No marked crop bed",1,true) then
        cfg.lastWork = "No marked crop bed in range. Leave scattered plants alone."
        cfg.failedUntil.tend_crops = tick + 2400
        if not (memory.get("basePlan") or {}).farmBed then
          local built = memory.get("base_milestones") or {}
          built.farm_9x9 = nil
          memory.set("base_milestones", built)
        end
      elseif (message or ""):find("End of open marked stairs",1,true) then
        cfg.lastWork = "Signed route exhausted. No ore recovered. Use existing stock or another skill."
        cfg.failedUntil.stockpile_resources = tick + 3600
      elseif kind == "tkMineResource" and not ok then
        local result = message or ""
        cfg.lastWork = result:sub(1, 200)
        if result:find("return stairs are obstructed", 1, true) then
          cfg.failedUntil.stockpile_resources = tick + 3600
        elseif result:find("Returned without", 1, true) then
          cfg.failedUntil.stockpile_resources = tick + 2400
        end
      elseif kind == "tkBuild" and (finishedChoice == "build_design" or (not ok and (message or ""):find("flat, clear spot",1,true))) then
        cfg.lastWork = message:sub(1,180)
        if ok and finishedChoice == "build_design" and not recordedAsciiLandmark then
          local builtName = tostring(message or ""):match("building the ([%w_:]+)") or "ascii:custom"
          local lx = math.floor(me.x or 0)
          local ly = math.floor(me.y or 64)
          local lz = math.floor(me.z or 0)
          local placed = tonumber(tostring(message or ""):match("%((%d+) blocks? placed%)")) or 0
          if type(recordBuiltLandmark) == "function" then
            recordBuiltLandmark(builtName, lx, ly, lz, placed)
          else
            saveLandmark({ name = builtName, kind = builtName, x = lx, y = ly, z = lz, blocksPlaced = placed, at = tick })
          end
        end
      end
      if cfg.projectAction == finishedChoice then
        cfg.projectResult, cfg.projectAction = cfg.lastWork, nil
        cfg.goalSteps = type(cfg.goalSteps) == "table" and cfg.goalSteps or {}
        cfg.goalSteps[#cfg.goalSteps + 1] = finishedChoice .. ":" .. ((ok and not unchanged) and "ok" or (unchanged and "noop" or "fail"))
        while #cfg.goalSteps > 6 do table.remove(cfg.goalSteps, 1) end
        local curGoalId = cfg.goalId or normalizeGoalIdentity(cfg.project)
        if curGoalId ~= "" then cfg.goalId = curGoalId end
        if goalMatchesVerifiedOutcome(curGoalId, cfg.project, kind, finishedChoice, ok, unchanged, message) then
          cfg.goalVerified = true
          cfg.goalOutcome = tostring(message or cfg.lastWork):sub(1, 140)
        end
      end
      if not ok and not unchanged then cfg.lastFailure = cfg.lastWork end
      saveIdleCfg(cfg)
    end
    if finishedChoice and (empty or (not ok and kind == "tkBuild")) then
      local cfg = getIdleCfg()
      local rejKind = (not ok and kind == "tkBuild") and (
        (message or ""):match("flat, clear spot nearby for the ([%w_]+) around") or
        (message or ""):match("Couldn't reach build site for ([%w_]+) around") or
        ((message or ""):find("No verified street from home", 1, true) and (message or ""):match("^Unfinished ([%w_]+) at "))
      )
      local delay = (rejKind and idleSite(rejKind)) and 200 or (finishedChoice == "build_design" and 400 or (empty and 1200 or 2400))
      cfg.failedUntil[finishedChoice] = math.max(cfg.failedUntil[finishedChoice] or 0, tick + delay)
      saveIdleCfg(cfg)
      idleLastActivityTick = tick - cfg.quietDelayTicks
    elseif finishedChoice == "tidy_base" and (message or ""):find("Verified 0 bank fills", 1, true) then
      local cfg = getIdleCfg()
      cfg.failedUntil.tidy_base = tick + 1800
      saveIdleCfg(cfg)
      idleLastActivityTick = tick - (cfg.quietDelayTicks or 400)
    elseif finishedChoice == "tidy_base" and tonumber((message or ""):match("Verified (%d+) fills%. 0 pending")) ~= nil
        and tonumber((message or ""):match("Verified (%d+) fills%. 0 pending")) > 0 then
      local cfg = getIdleCfg()
      cfg.failedUntil.tidy_base = tick + 100
      saveIdleCfg(cfg)
      idleLastActivityTick = tick - (cfg.quietDelayTicks or 400)
    elseif not ok and finishedChoice then
      local cfg = getIdleCfg()
      local failDelay = (finishedChoice == "tidy_base" and hasActiveBaseDefects()) and 600 or 2400
      cfg.failedUntil[finishedChoice] = math.max(cfg.failedUntil[finishedChoice] or 0, tick + failDelay)
      saveIdleCfg(cfg)
    end
    if message and message ~= "" then
      log("idle done (" .. tostring(kind) .. "): " .. tostring(message))
      local low = message:lower()
      if low:find("enchanted_book") or low:find("saddle") or low:find("name_tag") then
        speakTaskUpdate(message)
      end
    end
    -- A horizontal detour down a mine can lose more height with every hop.
    -- Keep the route bounded even when the navigator keeps changing X/Z.
    local stNow = getStranding()
    if stNow.halted or stNow.llmPendingKey ~= nil then
      return
    end
    if (not ok) and (finishedChoice == "escape_underground" or finishedChoice == "llm_recovery") then
      return
    end
    local home = getIdleCfg().home
    if type(home) == "table" and home.x and home.y and home.z and me.y
        and ((isUnderground(home) and me.y < home.y - 2) or (finishedChoice == "return_up" and ok and me.y < home.y - 0.5))
        and (finishedChoice == "return_up" or tick >= (getIdleCfg().failedUntil.return_up or 0))
        and not me.inWater and not me.nonOverworld then
      if finishedChoice == "return_up" and (not ok or returnHomeHops >= 6) then
        returnHomeHops = 0
        return
      end
      returnHomeHops = finishedChoice == "return_up" and (returnHomeHops + 1) or 1
      idleTaskActive = true
      idleCurrentChoice = "return_up"
      bot.goto_pos(home.x, home.y, home.z, 0.18, true)
      log("idle: following surveyed steps up from " .. math.floor(me.y))
      return
    end
    if home and home.y and isUnderground(home) and not me.inWater then return end
    if finishedChoice == "return_up" then
      finishedChoice = "return_home"
      returnHomeHops = 0
    end
    -- Stuck-bot navigation watchdog: if stroll/return_home/sleep repeatedly fails at the same
    -- spot (e.g. trapped below a shoreline cliff or walled-off pocket), run a rotating lateral detour
    -- or climb-out instead of spinning indefinitely in one spot.
    if (kind == "tkGoto" or kind == "tkSleep") and not ok and not me.nonOverworld and not me.inWater then
      if leaveLadder(getIdleCfg()) then return end
      local sx, sy, sz = me.x or 0, me.y or 64, me.z or 0
      if navStuckLastX and ((sx - navStuckLastX) ^ 2 + (sz - navStuckLastZ) ^ 2) <= 36.0 then
        navStuckFails = (navStuckFails or 0) + 1
      else
        navStuckFails = 1
        navStuckLastX, navStuckLastY, navStuckLastZ = sx, sy, sz
      end
      if navStuckFails >= 2 then
        -- #92: Surface repeated base navigation failures in BaseAudit defect telemetry.
        local cfg = getIdleCfg()
        if type(cfg.home) == "table" and cfg.home.x and cfg.home.z
            and ((sx - cfg.home.x)^2 + (sz - cfg.home.z)^2) <= 40^2 then
          local st = getBaseDefectsState()
          st.byKind.nav = {
            count = 1,
            summary = string.format("repeated nav failure near %d,%d,%d", math.floor(sx), math.floor(sy), math.floor(sz)),
            updatedAt = tick
          }
          saveBaseDefectsState(st.byKind, tick)
        end
        local rot = (navStuckFails - 2) % 4
        local dirs = { { 12, 0 }, { 0, 12 }, { -12, 0 }, { 0, -12 } }
        local d = dirs[rot + 1]
        if navStuckFails >= 5 then
          navStuckFails = 0
          navStuckLastX = nil
          log("stuck-watchdog: no walkable exit found after lateral detours")
          return
        end
        idleTaskActive = true
        idleCurrentChoice = "return_home"
        bot.goto_pos(sx + d[1], sy, sz + d[2], 2.5)
        log("stuck-watchdog: nav failed " .. tostring(navStuckFails) .. "x at same spot — trying lateral detour #" .. tostring(rot + 1))
        return
      end
    elseif ok and (kind == "tkGoto" or kind == "tkSleep") then
      local sx, sz = me.x or 0, me.z or 0
      if (not navStuckLastX) or ((sx - navStuckLastX) ^ 2 + (sz - navStuckLastZ) ^ 2) > 64.0 then
        navStuckFails = 0
        navStuckLastX = nil
        clearBaseDefectKinds({ "nav" }, tick)
      end
    end
    -- Keep autonomous idle anchored near base: if a chore (like tree-chopping or fishing) drifted >30 blocks
    -- horizontally OR >6 blocks vertically from cfg.home, chain bounded 24-block hops back toward base.
    local chainReturn = (kind == "tkGoto" and finishedChoice == "return_home" and returnHomeHops < 6)
    if kind == "tkGoto" and finishedChoice == "return_home" then
      if ok then
        returnHomeRot = 0
      else
        returnHomeRot = (returnHomeRot + 1) % 4
      end
    end
    if (kind ~= "tkGoto" or (chainReturn and (ok or returnHomeRot ~= 0))) and (not me.inWater) and (not me.nonOverworld) then
      local cfg = getIdleCfg()
      if type(cfg.home) == "table" and cfg.home.x and cfg.home.z then
        local hdx = cfg.home.x - (me.x or cfg.home.x)
        local hdz = cfg.home.z - (me.z or cfg.home.z)
        local hdist = math.sqrt(hdx * hdx + hdz * hdz)
        local homeY = cfg.home.y or (me.y or 64)
        local vdist = math.abs(homeY - (me.y or 64))
        local belowBase = (me.y or 64) < homeY - 6.0
        if hdist > 30.0 or belowBase or (vdist > 12.0) then
          local ux, uz = hdx / math.max(hdist, 0.01), hdz / math.max(hdist, 0.01)
          local rx, rz = ux, uz
          if returnHomeRot == 1 then rx, rz = -uz, ux
          elseif returnHomeRot == 2 then rx, rz = uz, -ux
          elseif returnHomeRot == 3 then rx, rz = -ux, -uz end
          local stepDist = (returnHomeRot == 0) and math.min(hdist, 24.0) or 18.0
          local directHome = (returnHomeRot == 0 and hdist <= 28.0)
          local tx = directHome and cfg.home.x or ((me.x or 0) + rx * stepDist)
          local tz = directHome and cfg.home.z or ((me.z or 0) + rz * stepDist)
          local ty = directHome and homeY or -999
          returnHomeHops = chainReturn and (returnHomeHops + 1) or 1
          idleTaskActive = true
          idleCurrentChoice = "return_home"
          bot.goto_pos(tx, ty, tz, 3.0)
          log("idle: returning toward base home after drifting " .. tostring(math.floor(hdist)) .. " blocks away")
        else
          returnHomeHops = 0
          returnHomeRot = 0
        end
      end
    elseif not chainReturn then
      returnHomeHops = 0
      returnHomeRot = 0
    end
    return
  end
  if kind == "tkSmelt" and (not ok) and type(lastSmeltReq) == "table" and (not lastSmeltReq.bootstrapped) and type(message) == "string" then
    if message:find("have cobblestone to craft and place a furnace", 1, true) then
      lastSmeltReq.bootstrapped = true
      bot.craft("furnace", 1, "@place")
      bot.queue({ action = "smelt_item", item = lastSmeltReq.item, count = lastSmeltReq.count },
        "smelt " .. tostring(lastSmeltReq.count) .. " " .. tostring(lastSmeltReq.item):gsub("_", " "))
      local note = "No furnace placed yet—crafting and placing one now, then I'll smelt that!"
      if actionInFlight then deferredDone = note else speakTaskUpdate(note) end
      return
    elseif message:find("need 8 cobblestone to craft and place a furnace", 1, true) then
      lastSmeltReq.bootstrapped = true
      bot.mine_resource("cobblestone", 8)
      bot.queue({ action = "craft_item", item = "furnace", count = 1, deliver_to = "@place" }, "craft and place a furnace")
      bot.queue({ action = "smelt_item", item = lastSmeltReq.item, count = lastSmeltReq.count },
        "smelt " .. tostring(lastSmeltReq.count) .. " " .. tostring(lastSmeltReq.item):gsub("_", " "))
      local note = "No furnace or cobblestone yet—I'll mine 8 cobblestone, craft and place a furnace, and smelt that right after!"
      if actionInFlight then deferredDone = note else speakTaskUpdate(note) end
      return
    end
  end
  if kind == "tkBuildRoad" and (not ok) and type(lastFarmReq) == "table" and (not lastFarmReq.bootstrapped) and type(message) == "string" and message:find("need a hoe", 1, true) then
    lastFarmReq.bootstrapped = true
    bot.craft("hoe", 1, "")
    bot.queue({ action = "build_farm", x = lastFarmReq.x, y = lastFarmReq.y, z = lastFarmReq.z }, "build a farm plot")
    local note = "No hoe on hand yet—crafting one for myself now, then I'll till and plant the farm!"
    if actionInFlight then deferredDone = note else speakTaskUpdate(note) end
    return
  end
  if kind == "tkBuildRoad" and (not ok) and type(lastRoadReq) == "table" and (not lastRoadReq.bootstrapped) and type(message) == "string" and message:find("need cobblestone or a shovel", 1, true) then
    lastRoadReq.bootstrapped = true
    bot.craft("shovel", 1, "")
    bot.queue({ action = "build_road", x1 = lastRoadReq.x1, z1 = lastRoadReq.z1, x2 = lastRoadReq.x2, z2 = lastRoadReq.z2 }, "build a connecting road")
    local note = "No shovel on hand yet—crafting one for myself now, then I'll lay the road!"
    if actionInFlight then deferredDone = note else speakTaskUpdate(note) end
    return
  end
  if not message or message == "" then
    humanRequestedTask = false
    return
  end
  if actionInFlight then
    if humanRequestedTask then deferredDone = message end
  elseif humanRequestedTask then
    speakTaskUpdate(message)
    humanRequestedTask = false
  else
    log("background task done (" .. tostring(kind) .. "): " .. tostring(message))
  end
end

function on_damage(amount)
  -- Simple 20 Hz reflex: hop and back away slightly when idle/hurt (never override active combat/extinguish steering).
  local curTask = bot.task()
  if curTask and (curTask.kind == "tkExtinguish" or curTask.kind == "tkCombat" or curTask.kind == "tkParty") then
    return
  end
  if me.onGround then jump() end
  move(-0.8, 0)
end

function on_query(id, reply)
  if type(reply) ~= "table" then return end
  if idleTableQuery and id == idleTableQuery.id then
    local args = idleTableQuery.args
    idleTableQuery = nil
    if freeForIdle() then
      dispatchIdleChoice("build_building", args, reply)
    end
    return
  end
  if idleStockQueryId ~= nil and id == idleStockQueryId then
    idleStockQueryId = nil
    if freeForIdle() then
      startIdleDecision(summarizeChestStock(reply))
    end
    return
  end
  if type(reply.difficulty) == "string" and reply.difficulty ~= "" then
    worldDifficulty = reply.difficulty
  end
  if type(reply.equipment) == "table" then
    wornEquipment = {}
    for _, slotKey in ipairs({ "head", "chest", "legs", "feet", "offhand" }) do
      local st = reply.equipment[slotKey]
      if type(st) == "table" and type(st.item) == "string" and st.item ~= "" and st.item ~= "air" then
        wornEquipment[slotKey] = st.item:gsub("^minecraft:", "")
      end
    end
  end
  local curTask = bot.task()
  local idle = not curTask or not curTask.active or curTask.kind == "tkNone"
  if reply.lastDeath and (not curTask or (curTask.kind ~= "tkDeathRecovery" and curTask.kind ~= "tkCombat" and curTask.kind ~= "tkExtinguish")) then
    idleTaskActive = false
    bot.recover_death()
    return
  end
  if reply.food ~= nil and (tick - eatRetryTick >= 40) then
    local hp = reply.health or 20
    local food = reply.food or 20
    if hp <= 10 and (bot.count("golden_apple") > 0 or bot.count("enchanted_golden_apple") > 0) then
      eatRetryTick = tick
      query.eatFood("golden_apple")
    elseif food <= 16 or (hp < 16 and food < 20) or (reply.onFire and not reply.fireResistant and hp < 19) then
      eatRetryTick = tick
      query.eatFood("")
    end
  end
  if reply.onFire and not reply.fireResistant and (not curTask or curTask.kind ~= "tkExtinguish") then
    idleTaskActive = false
    bot.extinguish()
    return
  end
  if reply.hostiles and type(reply.hostiles) == "table" then
    local nearBase = (type(bot.near_structure) == "function") and bot.near_structure()
    for _, h in ipairs(reply.hostiles) do
      if h.attackable and h.visible and nearBase and nearbyThreat() and (h.distance or 99) <= 14.0 then
        if not memory.get("base_intrusion_pending") then
          memory.set("base_intrusion_pending", true)
          log("base intrusion: " .. tostring(h.type or "mob") .. " spotted near base structures — scheduling lighting/perimeter check")
        end
      end
    end
  end
  if idle and not me.nonOverworld and memory.get("base_intrusion_pending") then
    memory.set("base_intrusion_pending", nil)
    idleTaskActive = true
    idleCurrentChoice = "light_base"
    bot.light_base(12)
    return
  end
  if idle and not me.nonOverworld and me.nearStructure and type(reply.timeOfDay) == "number" then
    local tod = reply.timeOfDay
    local day = reply.dayCount or 0
    if tod >= 11500 and tod < 12541 and memory.get("predusk_lockdown_day") ~= day then
      memory.set("predusk_lockdown_day", day)
      idleTaskActive = true
      idleCurrentChoice = "light_base"
      bot.light_base(14)
      log("pre-dusk lockdown: securing open base doors and lighting before nightfall")
      return
    end
  end
  if not reply.canSleepNow then
    -- New day / clear weather: reset no-bed backoff so if a bed is placed today, tonight's auto-sleep works immediately.
    if sleepRetryTick > tick then sleepRetryTick = -999 end
  end
  local curK = (type(bot.task) == "function") and (bot.task().kind or "tkNone") or "tkNone"
  local emergencyTask = (curK == "tkSalvageDrops" or curK == "tkDeathRecovery" or curK == "tkCombat" or curK == "tkExtinguish")
  if idle and (not (tourState and tourState.active)) and idleDecisionKey == nil and (not emergencyTask) and (tick - (botSpawnTick or 0) >= 35) and reply.canSleepNow and not reply.isSleeping and not me.sleepBackoff and (tick - sleepRetryTick >= 400) then
    local cfg = getIdleCfg()
    local h = type(cfg.home) == "table" and cfg.home or nil
    local stSleep = getStranding()
    if stSleep.halted or stSleep.llmPendingKey ~= nil then
      return
    end
    -- A deferred bedtime is not an escape attempt. Let the recovery loop act.
    if h and h.y and not me.nonOverworld and (me.y < h.y - 8 or (stSleep.active and me.y < h.y - 3)) then
      sleepRetryTick = tick
      return
    end
    if h and h.x and h.z and not me.nonOverworld and ((me.x - h.x)^2 + (me.z - h.z)^2 > 20^2) then
      sleepRetryTick = tick
      if tick < (cfg.failedUntil.return_home or 0) then return end
      local dx, dz = h.x - me.x, h.z - me.z
      local dist = math.sqrt(dx^2 + dz^2)
      local hop = math.min(dist, 24)
      idleTaskActive = true
      idleCurrentChoice = "return_home"
      bot.goto_pos(me.x + dx * hop / dist, dist <= 24 and (h.y or -999) or -999,
        me.z + dz * hop / dist, 3.0)
      log("safety: returning toward base home before sleeping")
      return
    end
    sleepRetryTick = tick
    idleTaskActive = false
    bot.sleep_bed()
    return
  end
end

function update()
  if botSpawnTick == nil then
    botSpawnTick = tick
    -- Server tick resets to 0 on restart while SQLite memory persists; clear stale pre-restart
    -- cooldowns/lockouts so bots are never locked out of mining/building/crafting for hours after reboot!
    local cfg = getIdleCfg()
    local pruned = 0
    for k, v in pairs(cfg.lastRun) do
      if type(v) ~= "number" or v > tick then
        cfg.lastRun[k] = nil
        pruned = pruned + 1
      end
    end
    for k, v in pairs(cfg.failedUntil) do
      -- A native hot reload preserves the world clock and long cooldowns.
      if type(v) ~= "number" or v > tick + 24000 or
          (v > tick + 6000 and (cfg.savedTick or math.huge) > tick) then
        cfg.failedUntil[k] = nil
        pruned = pruned + 1
      end
    end
    if pruned > 0 then
      saveIdleCfg(cfg)
      log("idle: cleared " .. tostring(pruned) .. " stale pre-restart cooldown/lockout entries")
    end
  end
  if idleLastActivityTick == nil then
    idleLastActivityTick = tick
  end
  -- Periodic survival observation for health/food, hostile awareness, and death recovery.
  if tick - survivalTick >= 40 then
    survivalTick = tick
    query.survival()
  end

  -- Step active Guided VR Tour (leads guest stop-by-stop and waits for them at each landmark).
  if tourState and tourState.active then
    if stepGuidedTour() then
      return
    end
  end

  local curTask = bot.task()
  local active = curTask and curTask.active and curTask.kind ~= "tkNone"
  if (tick % 20 == 0) and type(pollVrWelcome) == "function" then
    local safeGreet = (not (active and curTask.kind == "tkCombat")) and (not nearbyThreat())
      and (not me.inLava) and (not me.inFire) and ((me.health or 20) >= 12)
      and (not (tourState and tourState.active)) and (tick - (idleLastHumanChatTick or -999) >= 200)
    local msg = pollVrWelcome(safeGreet)
    if type(msg) == "string" and msg ~= "" then say(msg) end
  end
  if active then
    -- Throttled party creeper callout so co-op players get an audible heads-up without chat spam.
    if curTask.kind == "tkParty" and type(curTask.status) == "string"
        and curTask.status:find("WARNING: creeper", 1, true) and (tick - partyWarnTick >= 200) then
      partyWarnTick = tick
      say("Heads up—creeper close by, keeping it off you!")
    elseif curTask.kind == "tkParty" then
      maybeCommentNearbySight(curTask.kind, nil, nil)
    end
    -- Priority spilled-loot salvage: interrupt routine chores promptly if valuable chest drops are on the ground.
    local k = curTask.kind
    if k == "tkSalvageDrops" then
      -- Keep cooldown refreshed while sweeping so resuming a suspended chore never immediately re-triggers on unreachable drops.
      salvageCooldownTick = tick + 200
    end
    local routineChore = (k ~= "tkCombat" and k ~= "tkExtinguish" and k ~= "tkDeathRecovery"
      and k ~= "tkSalvageDrops" and k ~= "tkParty" and k ~= "tkBuild" and k ~= "tkHuntMobs"
      and k ~= "tkSleep" and k ~= "tkSailBoat" and k ~= "tkFishing" and k ~= "tkMineResource" and k ~= "tkDwarvenHall"
      and k ~= "tkVisitNether" and k ~= "tkNetherScout" and k ~= "tkBarterPiglins" and k ~= "tkEndPortal")
    if routineChore and (not me.inLava) and (not me.inWater) and (not nearbyThreat()) and (tick - salvageCooldownTick >= 100)
        and me.hasValuableDrop and (me.dropCount or 0) >= 3 then
      salvageCooldownTick = tick
      idleTaskActive = false
      bot.salvage_drops(worldDifficulty ~= "peaceful")
      log("safety: interrupting " .. tostring(k) .. " to rescue spilled valuable items before despawn")
      return
    end
    if not idleTaskActive then
      idleLastActivityTick = tick
    end
    return
  end
  if idleTaskActive then
    idleTaskActive = false
    idleLastActivityTick = tick
  end

  -- Emergency spilled-loot salvage: if a creeper blew up a chest/house, a defeated mob dropped valuable gear,
  -- or items are scattered on the ground, immediately sweep them up before 5-minute despawn!
  local carryingLooseTreasure = bot.count("diamond") > 0 or bot.count("iron_ingot") > 0
    or bot.count("gold_ingot") > 0 or bot.count("emerald") > 0 or bot.count("netherite_ingot") > 0
  local postCombatLoot = (tick - lastCombatKillTick <= 120)
    and ((me.hasValuableDrop and (me.dropCount or 0) >= 1) or carryingLooseTreasure)
  local closeThreatIdle = nearbyThreat()
  if (me.health or 20) > 0 and (not me.inLava) and (not closeThreatIdle) and (tick - salvageCooldownTick >= 100)
      and (postCombatLoot or (tick - idleLastActivityTick >= 20)) then
    if postCombatLoot or (me.hasValuableDrop and (me.dropCount or 0) >= 2) or (me.dropCount or 0) >= 4 then
      salvageCooldownTick = tick
      idleTaskActive = true
      bot.salvage_drops(worldDifficulty ~= "peaceful")
      log("safety: rescuing spilled items on the ground before despawn")
      return
    end
  end

  local humanNearby = false
  for _, p in ipairs(players or {}) do
    local dx, dy, dz = (p.x or 0) - (me.x or 0), (p.y or 0) - (me.y or 0), (p.z or 0) - (me.z or 0)
    if dx * dx + dy * dy + dz * dz <= 24 * 24 then
      humanNearby = true
      break
    end
  end

  -- A pit sensor or a low Y says nothing about what is above us. Walk out
  -- on observed steps, then escalate through surveyed survival escape (#131),
  -- bounded LLM recovery (#130), and prolonged-stall halt (#129, #133).
  if not me.nonOverworld and not humanNearby and not me.inWater and me.onGround then
    local cfg = getIdleCfg()
    if not cfg.home and tick - botSpawnTick >= 60 and me.y >= 58 and not me.inPit then
      cfg.home = { x = math.floor(me.x), y = math.floor(me.y), z = math.floor(me.z) }
      saveIdleCfg(cfg)
    end
    local home = cfg.home
    local st = checkStrandingProgress(home)
    if st.llmPendingKey ~= nil then
      if (tick - (st.llmSentTick or tick)) >= RECOVERY_LLM_TIMEOUT_TICKS and not agentPending(st.llmPendingKey) then
        st.llmPendingKey = nil
        st.llmSentTick = nil
        saveStranding(st)
        st = recordStrandingFailure("llm_recovery", "LLM recovery request timed out")
      else
        return
      end
    end
    if st.halted then
      return
    end
    -- A shallow natural well has no route to walk. Only carve a single
    -- step when the entire rim is visible and outside the settlement.
    if cfg.enabled and me.inPit and not home then
      local plan = memory.get("basePlan") or {}
      local p = (plan.mineSteps or {})[1] or plan.mineSign
      if p and tick - undergroundEscapeCooldownTick >= 100 then
        undergroundEscapeCooldownTick = tick
        bot.goto_pos(p[1]+0.5, p[2], p[3]+0.5, 0.8)
      end
      return
    end
    if me.inPit and leaveLadder(cfg) then return end
    local away = type(home) == "table" and home.y and (home.x and home.z and
      (math.abs(me.x - home.x) > 48 or math.abs(me.z - home.z) > 48))
    if me.inPit and cfg.enabled and away and not me.nearStructure and failedPitReturn
        and tick - failedPitReturn.tick <= 400 and failedPitReturn.x == math.floor(me.x)
        and failedPitReturn.y == math.floor(me.y) and failedPitReturn.z == math.floor(me.z)
        and blocks.name(0, 2, 0) == "air" then
      failedPitReturn = nil
      local natural = {dirt=true, grass_block=true, coarse_dirt=true, podzol=true, stone=true}
      local shallow = true
      for _, d in ipairs({{1,0}, {-1,0}, {0,1}, {0,-1}}) do
        if not natural[blocks.name(d[1], 0, d[2])] or not natural[blocks.name(d[1], 1, d[2])]
            or blocks.name(d[1], 2, d[2]) ~= "air" then
          shallow = false
          break
        end
      end
      if shallow then
        idleTaskActive = true
        idleCurrentChoice = "escape_pit"
        bot.escape_pit()
        return
      end
    end
    if undergroundEscapeLastPos ~= nil then
      local bxNow, byNow, bzNow = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
      if math.abs(bxNow - undergroundEscapeLastPos.x) >= 2
          or math.abs(bzNow - undergroundEscapeLastPos.z) >= 2
          or math.abs(byNow - undergroundEscapeLastPos.y) >= 1 then
        undergroundEscapeLastPos = nil
        undergroundEscapeLastFailTick = -999
        undergroundEscapeWaitTicks = 100
      end
    end
    if (cfg.enabled or st.active) and type(home) == "table" and home.x and home.y and home.z
        and (me.inPit or me.y < home.y - 10 or (st.active and me.y < home.y - 4) or underNaturalCeiling(home))
        and (me.x - home.x)^2 + (me.z - home.z)^2 <= 240^2
        and tick - undergroundEscapeCooldownTick >= 100 then
      undergroundEscapeCooldownTick = tick
      local bx, by, bz = math.floor(me.x), math.floor(me.y), math.floor(me.z)
      local noProgressTicks = st.active and st.lastProgressTick and (tick - st.lastProgressTick) or 0
      -- Check prolonged-stall halt (#133) before launching another recovery attempt.
      if st.active and (
          st.totalFailures >= RECOVERY_MAX_TOTAL_FAILURES
          or (st.escapeAttempts >= RECOVERY_MAX_ESCAPE_ATTEMPTS and st.llmEscalations >= RECOVERY_MAX_LLM_ESCALATIONS)
          or (noProgressTicks >= RECOVERY_NO_PROGRESS_TICKS and st.llmEscalations >= RECOVERY_MAX_LLM_ESCALATIONS)
      ) then
        haltStranding(st, string.format(
          "exhausted recovery budget (failures=%d, escape=%d, llm=%d)",
          st.totalFailures, st.escapeAttempts, st.llmEscalations
        ))
        return
      end
      local plan = memory.get("basePlan") or {}
      local route = plan.mineSteps or {}
      local nearest, best = nil, 36
      for i, p in ipairs(route) do
        local d = (p[1]-bx)^2 + (p[2]-by)^2 + (p[3]-bz)^2
        if d < best then nearest, best = i, d end
      end
      local nearStepReachable = (nearest ~= nil and route[nearest][2] <= by + 1)
      local openStepPos = nil
      if not nearest and not plan.mineSign then
        for _, d in ipairs({{1,0}, {-1,0}, {0,1}, {0,-1}}) do
          local x, z = bx + d[1], bz + d[2]
          if blocks.world_solid(x, by, z) and blocks.world_name(x, by + 1, z) == "air"
              and blocks.world_name(x, by + 2, z) == "air"
              and blocks.world_name(bx, by + 2, bz) == "air" then
            openStepPos = { x + 0.5, by + 1, z + 0.5 }
            break
          end
        end
      end
      -- Escalate to LLM recovery (#130) after surveyed escape fails or repeated failures stall.
      local needLlm = st.active and (
        st.escapeAttempts >= RECOVERY_MAX_ESCAPE_ATTEMPTS
        or (st.totalFailures >= 3 and type(bot.escape_underground) ~= "function")
        or (st.totalFailures >= 4 and st.escapeAttempts >= 1)
      )
      if needLlm then
        if st.llmEscalations < RECOVERY_MAX_LLM_ESCALATIONS and escalateRecoveryLlm(st, home) then
          return
        end
        haltStranding(st, "no executable recovery plan after surveyed escape and LLM escalation")
        return
      end
      -- Surveyed 3D survival underground escape (#131): runs immediately when off-route/unclimbable
      -- OR after any prior underground goto/mine failure, before wasting loops on blind tkGoto.
      local shouldSurveyEscape = type(bot.escape_underground) == "function"
        and st.escapeAttempts < RECOVERY_MAX_ESCAPE_ATTEMPTS
        and (
          (st.active and st.totalFailures >= 1)
          or ((not nearStepReachable) and (not openStepPos) and (not (me.inPit and away and not me.nearStructure)))
        )
      if shouldSurveyEscape then
        if undergroundEscapeLastPos ~= nil and (tick - undergroundEscapeLastFailTick < undergroundEscapeWaitTicks) then
          -- Back off identical-position surveyed escape failures instead of hammering every 5s.
          return
        end
        idleTaskActive = true
        idleCurrentChoice = "escape_underground"
        bot.escape_underground()
        log(string.format("stranding: starting surveyed survival escape from (%d,%d,%d) (failures=%d, attempt=%d)",
          bx, by, bz, st.totalFailures, st.escapeAttempts + 1))
        return
      end
      -- Fast path for immediate 1-step walkout or reachable mineSteps on attempt 0.
      local tx, ty, tz, radius = home.x, home.y, home.z, 2.5
      if nearest and nearest > 1 then
        local p = route[math.max(1, nearest - 4)]
        tx, ty, tz, radius = p[1]+0.5, p[2], p[3]+0.5, 0.8
      elseif plan.mineSign and not nearest then
        local p = plan.mineSign
        tx, ty, tz = p[1]+0.5, p[2], p[3]+0.5
      elseif openStepPos then
        tx, ty, tz, radius = openStepPos[1], openStepPos[2], openStepPos[3], 0.6
      end
      idleTaskActive = true
      idleCurrentChoice = "return_home"
      pitWalkStart = me.inPit and away and {x=bx, y=by, z=bz} or nil
      bot.goto_pos(tx, ty, tz, radius)
      return
    end
  end

  -- Never stay idling in water: swim back toward base home in bounded hops (rotating direction if wedged
  -- against a steep swamp bank or iceberg so we never faceplant into the exact same tile forever).
  if not me.inWater then
    local curX, curZ = me.x or 0, me.z or 0
    local movedClear = waterEscapeLastX == nil
      or ((curX - waterEscapeLastX)^2 + (curZ - waterEscapeLastZ)^2) >= 36.0
    if movedClear or (tick - waterEscapeCooldownTick >= 400) then
      waterEscapeAttempts = 0
      waterEscapeLastX, waterEscapeLastZ = nil, nil
    end
  elseif (not me.nonOverworld) and (tick - waterEscapeCooldownTick >= 60) then
    waterEscapeCooldownTick = tick
    local curX, curZ = me.x or 0, me.z or 0
    if waterEscapeLastX ~= nil and ((curX - waterEscapeLastX)^2 + (curZ - waterEscapeLastZ)^2) < 9.0 then
      waterEscapeAttempts = waterEscapeAttempts + 1
    else
      waterEscapeAttempts = 0
    end
    waterEscapeLastX, waterEscapeLastZ = curX, curZ
    local cfg = getIdleCfg()
    -- Swim to an exposed lip first. A distant home bearing can pin the
    -- swimmer beneath a bridge, even alongside a reachable ice sheet.
    if cfg.enabled and waterEscapeAttempts % 3 ~= 2 then
      local y = math.floor(me.y)
      local best, tx, tz = 2.5^2
      for x = math.floor(curX)-2, math.floor(curX)+2 do
        for z = math.floor(curZ)-2, math.floor(curZ)+2 do
          local floor = blocks.world_name(x,y,z)
          local d = (x+0.5-curX)^2 + (z+0.5-curZ)^2
          if d < best and (floor == "ice" or floor == "packed_ice" or floor == "grass_block"
              or floor == "sand" or floor == "dirt" or floor == "stone" or floor == "gravel")
              and blocks.world_name(x,y+1,z) == "air" and blocks.world_name(x,y+2,z) == "air" then
            best, tx, tz = d, x+0.5, z+0.5
          end
        end
      end
      if tx then
        idleTaskActive, idleCurrentChoice = true, "shore"
        bot.goto_pos(tx, y+1, tz, 0.3)
        return
      end
    end
    if type(cfg.home) == "table" and cfg.home.x and cfg.home.z then
      local dx = cfg.home.x - curX
      local dz = cfg.home.z - curZ
      local dist = math.sqrt(dx * dx + dz * dz)
      if dist < 3.0 then
        -- Recorded home is itself underwater (e.g. swamp puddle); clear it and swim 12 blocks toward dry shore.
        cfg.home = nil
        saveIdleCfg(cfg)
        idleTaskActive = true
        bot.goto_pos(curX + 12.0, -999, curZ, 2.0)
        log("safety: home tile was wet — clearing home and swimming toward dry shore")
        return
      end
      local ux, uz = dx / math.max(dist, 0.01), dz / math.max(dist, 0.01)
      local rot = waterEscapeAttempts % 4
      local rx, rz = ux, uz
      if rot == 1 then rx, rz = -uz, ux
      elseif rot == 2 then rx, rz = uz, -ux
      elseif rot == 3 then rx, rz = -ux, -uz end
      local hop = math.min(dist, 16.0)
      if waterEscapeAttempts >= 4 then hop = 24.0
      elseif rot ~= 0 then hop = 14.0 end
      local tx = (rot == 0 and dist <= 20.0) and cfg.home.x or (curX + rx * hop)
      local tz = (rot == 0 and dist <= 20.0) and cfg.home.z or (curZ + rz * hop)
      idleTaskActive = true
      bot.goto_pos(tx, -999, tz, 2.0)
      log("safety: escaping water back toward base home")
      return
    end
  end

  if idleStockQueryId ~= nil and (tick - idleStockQueryTick >= 200) then
    idleStockQueryId = nil
    log("idle: stock query timed out — retrying on next idle cycle")
  end
  if idleTableQuery ~= nil and (tick - (idleTableQuery.sentTick or 0) >= 200) then
    idleTableQuery = nil
    log("idle: station scan query timed out — clearing pending build lookup")
  end

  -- The provider owns the actual stream deadline. A live request can still be reasoning.
  if idleDecisionKey ~= nil and tick - idleDecisionSentTick >= 600 and not agentPending(idleDecisionKey) then
    idleDecisionKey = nil
    idleLastActivityTick = tick
    if freeForIdle() then
      local choice, args = pickFallbackIdle(idleLastStock)
      if choice ~= "rest" then dispatchIdleChoice(choice, args) end
    end
  end

  -- Gentle social glance toward a nearby human player while resting (persona-flavored cadence).
  local activePersona = getPersona()
  local glanceInterval = (activePersona.id == "golden_retriever") and 8
    or ((activePersona.id == "kuudere" or activePersona.id == "brooding_loner") and 35 or 15)
  local glanceRange2 = (activePersona.id == "golden_retriever") and 144.0 or 64.0
  if tick - idleGlanceTick >= glanceInterval and players and #players > 0 then
    idleGlanceTick = tick
    local nearest, bestD2 = nil, glanceRange2
    for _, p in ipairs(players) do
      local dx, dz = (p.x or 0) - (me.x or 0), (p.z or 0) - (me.z or 0)
      local d2 = dx * dx + dz * dz
      if d2 < bestD2 then
        bestD2 = d2
        nearest = p
      end
    end
    if nearest then
      lookAt(nearest.x, (nearest.y or me.y) + 1.62, nearest.z)
    end
  end

  -- Autonomous idle scheduler (Overworld only, quiet window, zero chat spam).
  if not me.nonOverworld and idleStockQueryId == nil and idleDecisionKey == nil and not idleTableQuery then
    local cfg = getIdleCfg()
    if cfg.enabled then
      local waitTicks = idleTriggerNow and 0 or math.max(10, cfg.quietDelayTicks or 1200)
      if tick - idleLastHumanChatTick < 1200 and not idleTriggerNow then
        waitTicks = math.max(waitTicks, 1200)
      end
      if (idleTriggerNow or tick - idleLastActivityTick >= waitTicks) and freeForIdle() then
        idleTriggerNow = false
        idleLastActivityTick = tick
        local bed = (memory.get("basePlan") or {}).farmBed
        if bed and not closeThreatIdle and not me.canSleepNow and
            tick >= (cfg.failedUntil.tend_crops or 0) and tick - (cfg.lastRun.tend_crops or -6000) >= 6000 then
          dispatchIdleChoice("tend_crops")
          return
        end
        local h = cfg.home
        local lastGate, lastYard = cfg.lastRun.gate_audit or -3600, cfg.lastRun.yard_obstructions or -3600
        if not humanNearby and not closeThreatIdle and h and h.x and h.y and h.z and
            math.abs(h.y-me.y) < 4 and (h.x-me.x)^2 + (h.z-me.z)^2 <= 32^2 and
            tick - botSpawnTick >= 6000 and
            tick - math.max(lastGate, lastYard) >= 2000 then
          local gates = lastGate <= lastYard
          local audit = gates and "gate_audit" or "yard_obstructions"
          recordIdleChoice(audit)
          idleTaskActive, idleCurrentChoice = true, audit
          bot.tidy_base(gates and 12 or 14, gates and "gates" or "yard")
          return
        end
        idleStockQueryTick = tick
        idleStockQueryId = query.craftIngredients()
      end
    end
  end
end
