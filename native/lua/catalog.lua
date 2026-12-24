-- Wayfolk action catalog, creative landmark templates, and companion personas.
-- Loaded into each fresh sandboxed Lua state before policy.lua.

_WF = _WF or {}

local ACTIONS = {
  harvest_trees = "Chop nearby natural trees (never player buildings), pick up logs/saplings, replant if carrying saplings, and drop logs in an ordinary nearby chest if one exists (no chest registration or permissions needed). Optional: count, name (log species), destination (chest label).",
  build_building = "Construct a NEW standalone building on a flat open spot avoiding existing buildings, trees, crops, and roads. Keep the footprint dry. A fishing_pier requires a walkable shore with open casting water beside the entrance (pulling from chests, crafting, or harvesting trees if short). Do NOT call build_building when asked to expand, remodel, mob-proof, or add a door to an EXISTING house—use remodel_building instead. Set building to house (5x6x5 enclosed), large_house (7x6x7 enclosed mob-proof cabin with door/stations), crafting_building, storage_building, stone_storage_hall, fortress_keep, fortress_wall/perimeter_wall (9x5x3 3-tall spider-overhang mob-proof wall with 1x2 wooden door and lit parapet), enchanting_building, nether_portal, nether_bunker, pasture, pyramid, monument, hanging_garden, watchtower, or fishing_pier. Optional x, y, z.",
  build_design = "Design and build an original survival structure (up to 11x8x11: pier, bridge, campfire lounge, market stall, observatory, library nook, watchtower balcony, gazebo, shrine). Choose a fresh theme distinct from existing builds. Set name (short lowercase id), design { palette, layers } bottom-up, and optional x, y, z; pulls/crafts real stock and picks a clear additive plot if coordinates are omitted. Solid blocks only (no water/lava/buckets—leave well/fountain basins open with '.'); roofed designs need >=4 layers (L1 floor, L2-L3 open headroom, L4+ roof); support torches/lanterns on a solid block below or under a roof directly above—never float them on the top layer.",
  remodel_building = "Inspect an existing house, shed, or room in place to remodel, mob-proof, expand, or add a balcony: set name/feature to 'balcony' (attached 3x2 fenced balcony deck with doorway, supports, and lighting), 'expand' (+3-block contiguous in-place wing with shared archway, walls, windows, roof, and lighting), or omit/'mob_proof' (seal wall/roof gaps, glaze windows with fences, install ground-flush 1x2 door from outside, preserve all chests/stations/crops). Optional x, y, z (defaults to the player's location).",
  place_sign = "Place a standing wooden plaque sign at (x, y, z) and write 1-4 short lines on it (auto-crafts a wooden sign if needed). Set x, y, z and name (separate lines with '|').",
  place_block = "Place one carried block (lantern, torch, flower_pot, banner, carpet, campfire, stairs, slab, door, fence, plank, stone, etc.) at exact (x, y, z) to decorate, light, or add single details without a blueprint. Never replaces chests, barrels, signs, beds, portals, or crafting stations. Set name (block item ID) and x, y, z.",
  break_block = "Break one non-protected block (stone, dirt, gravel, leaves, snow, cobweb, stray clutter) at exact (x, y, z) to clear paths or detail terrain. Never breaks chests, barrels, signs, beds, portals, workstations, doors, perimeter walls, crops, or player structures. Set x, y, z.",
  drop_item = "Toss carried items cleanly to share/gift them with a nearby player in VR or ditch specific junk. Set name (item ID) and optional count (1-64).",
  use_held = "Interact safely with a block at exact (x, y, z): use bone_meal on crops/grass/saplings/moss, or omit name ('hand') to ring a bell, play a note block, or toggle a lever, button, door, fence gate, or trapdoor. Refuses hazardous items (flint_and_steel, lava_bucket, fire_charge, tnt). Set x, y, z and optional name.",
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

local IDLE_ACTIONS = {
  go_fishing = "Walk to nearby open water, cast a fishing rod, catch fish/XP/treasure, and store catches in a chest. Favorite relaxed activity—especially if memories or recent chats mention fish, fishing, salmon, cod, or food.",
  tend_crops = "Harvest mature wheat, carrots, potatoes, or beetroots, replant immediately, and store surplus in chests.",
  breed_animals = "Feed and breed nearby cows, sheep, or chickens (up to population cap) and shear sheep for wool.",
  base_upkeep = "Sort Dropoff chests, use existing labeled storage, replenish basic tools, equip a baseline combat kit (sword, shield, iron armor, food, torches) without downgrading better gear, and close open base doors.",
  tidy_base = "Fill stray surface pits and narrow trenches around base while protecting buildings, slabs, crops, and water.",
  light_base = "Audit dark blockLight==0 tiles around base and place carried torches so monsters cannot spawn.",
  harvest_trees = "Chop a small batch (6-8) of natural trees and replant saplings when wood or plank stock is low.",
  smelt_item = "Smelt charcoal, raw iron/gold/copper, sand (glass windows), clay balls (brick), stone, or raw food (beef, porkchop, chicken, mutton, cod, salmon) in a nearby furnace when useful. Set name (e.g. charcoal, glass, brick, cooked_beef) and count.",
  craft_item = "Craft useful supplies when ingredients exist and stock is low. Set name to an exact Minecraft output item ID (for example torch, copper_block, or oak_planks — never bare 'planks') and count to the quantity. Never craft chests/barrels directly (use build_design storage annex or leave storage to base_upkeep).",
  stockpile_resources = "Gather through the existing signed mine (cobblestone, diamond, iron, or coal — needs torches; prefer harvest_trees for wood/logs). Without a name, chooses what settlement stock needs.",
  build_building = "Expand the base with a real survival structure on clear ground: stone_storage_hall, watchtower, large_house, pasture, enchanting_building, or nether_portal. Set building to the kind.",
  build_design = "Design and build an original survival structure with warmth and character (glazed windows, garden beds, seats, lanterns, viewpoints—like a pier, bridge, campfire lounge, market stall, observatory, library nook, or lookout balcony). Choose a fresh name, palette, and bottom-up layers; use a surveyed clear plot or omit x/y/z for automatic placement. Solid blocks only (no water/lava/buckets—leave well/fountain basins open with '.'); roofed designs need >=4 layers (L1 floor, L2-L3 open headroom, L4+ roof); support torches/lanterns on a solid block below or under a roof directly above—never float them on the top layer.",
  place_block = "Add a free-form creative touch or repair detail: place one carried block (lantern, torch, flower_pot, banner, carpet, campfire, stairs, slab, door, fence, plank, stone, etc.) at exact (x, y, z) without needing a blueprint. Never replaces chests, barrels, signs, beds, portals, or crafting stations. Set name (block item ID) and x, y, z.",
  break_block = "Shape terrain or clear natural clutter: break one non-protected block (stone, dirt, gravel, leaves, snow, cobweb) at exact (x, y, z) while strictly protecting chests, barrels, signs, beds, portals, workstations, doors, perimeter walls, crops, and player structures. Set x, y, z.",
  use_held = "Bring the world to life with safe right-click interactions at exact (x, y, z): bonemeal flowers, grass, saplings, or crops with name='bone_meal', or omit name ('hand') to ring bells, play note blocks, or toggle levers, buttons, doors, fence gates, and trapdoors. Refuses hazardous items.",
  place_sign = "Place a standing wooden plaque sign near an original build_design, trailhead, or scenic overlook with 1-4 short lines (name separated by '|', optional x, y, z within 16 blocks). Auto-crafts a wooden sign if needed; never replaces protected blocks. Must rest on solid ground (not over air/torches/rails).",
  build_road = "Connect a newly built build_design structure, farm, or scenic overlook back to base with a short cobblestone/slab path. Set x, z destination (4-32 blocks from you); daytime only.",
  drop_item = "Share a carried item with a nearby player in VR or tidy your pockets cleanly. Set name (item ID) and optional count (1-16).",
  build_farm = "Build a proper 9x9 irrigated, lit crop farm (up to 80 tiles with center water and torches) if base food/wheat stock is low.",
  start_project = "Launch a signature settlement landmark (pyramid, monument, hanging_garden, watchtower, or fishing_pier) complete with a wooden plaque to show off on VR tours! Set building/name to the kind.",
  advance_project = "Work on the next step of your active passion project (finish building or place its cheeky wooden plaque and record it as a tour landmark).",
  walk_to = "Venture out and explore hills, clearings, rivers, cave mouths, villages, or scenic viewpoints (up to 64 blocks away in safe daytime; 24 blocks underground/at night). Distant surface targets step in safe hops automatically.",
  sail_boat = "Launch a wooden boat and voyage across open water toward (x, z), scouting shorelines and dismounting cleanly on land (daytime only). Set x, z.",
  trade_villager = "Visit a nearby adult villager, inspect their shop offers, and make a useful survival trade with emeralds or surplus crops/stock. Optional name (desired item) and count.",
  rest = "Pause quietly when no useful safe work remains."
}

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

_WF.catalog = {
  ACTIONS = ACTIONS,
  IDLE_ACTIONS = IDLE_ACTIONS,
  PERSONA_ORDER = PERSONA_ORDER,
  PERSONAS = PERSONAS,
  CREATIVE_IDEAS = CREATIVE_IDEAS,
  normalizePersonaKey = normalizePersonaKey,
  pickRandomPersonaId = pickRandomPersonaId,
  getPersona = getPersona,
  setPersona = setPersona,
  personaPromptBlock = personaPromptBlock
}
