-- Wayfolk reflexive Lua policy.
-- Heavy survival mechanics live in Nim (`bot.*`); shared catalogs, VR social/tours,
-- underground stranding recovery, and goal verifiers load from sibling `native/lua/` modules.
-- Edit any file in the Lua bundle live while Minecraft runs; it hot-reloads transactionally.

local ACTIONS = _WF.catalog.ACTIONS
local IDLE_ACTIONS = _WF.catalog.IDLE_ACTIONS
local PERSONA_ORDER = _WF.catalog.PERSONA_ORDER
local PERSONAS = _WF.catalog.PERSONAS
local CREATIVE_IDEAS = _WF.catalog.CREATIVE_IDEAS
local normalizePersonaKey = _WF.catalog.normalizePersonaKey
local pickRandomPersonaId = _WF.catalog.pickRandomPersonaId
local getPersona = _WF.catalog.getPersona
local setPersona = _WF.catalog.setPersona
local personaPromptBlock = _WF.catalog.personaPromptBlock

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
local lastTimeOfDay = nil

local function nearbyThreat()
  local reach = (me.threatRanged or me.threatCreeper) and 12.5 or 10.0
  return me.threatPresent and (me.reachableThreatDist or me.threatDist or 0) <= reach
end
local findPlayer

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

-- Guided VR tours, landmark persistence, sightseeing commentary, and quick VR commands (vr_social.lua)
local getLandmarks = _WF.vrSocial.getLandmarks
local saveLandmark = _WF.vrSocial.saveLandmark
local splitSignLines = _WF.vrSocial.splitSignLines
local defaultPartyRole = _WF.vrSocial.defaultPartyRole
local vrMod = _WF.vrSocial.init({
  getIdleCfg = getIdleCfg,
  saveIdleCfg = saveIdleCfg,
  nearbyThreat = nearbyThreat,
  findPlayer = function(name) return findPlayer(name) end,
  getWorldDifficulty = function() return worldDifficulty end,
  getLastSpeaker = function() return lastSpeaker end,
  getIdleStock = function() return idleLastStock end,
  setTaskFlags = function(idleActive, humanReq)
    idleTaskActive = idleActive
    humanRequestedTask = humanReq
  end
})
local isTourActive = vrMod.isTourActive
local clearTour = vrMod.clearTour
local maybeCommentNearbySight = vrMod.maybeCommentNearbySight
local startGuidedTour = vrMod.startGuidedTour
local stopGuidedTour = vrMod.stopGuidedTour
local stepGuidedTour = vrMod.stepGuidedTour
local tryQuickVrCommand = vrMod.tryQuickVrCommand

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

-- Persistent stranding / recovery tracking (#129, #130, #131, #133) from stranding_recovery.lua
local RECOVERY_ACTIONS = _WF.stranding.RECOVERY_ACTIONS
local RECOVERY_MAX_ESCAPE_ATTEMPTS = _WF.stranding.RECOVERY_MAX_ESCAPE_ATTEMPTS
local RECOVERY_MAX_LLM_ESCALATIONS = _WF.stranding.RECOVERY_MAX_LLM_ESCALATIONS
local RECOVERY_MAX_TOTAL_FAILURES = _WF.stranding.RECOVERY_MAX_TOTAL_FAILURES
local RECOVERY_NO_PROGRESS_TICKS = _WF.stranding.RECOVERY_NO_PROGRESS_TICKS
local RECOVERY_LLM_TIMEOUT_TICKS = _WF.stranding.RECOVERY_LLM_TIMEOUT_TICKS
local RECOVERY_CODE_VERSION = _WF.stranding.RECOVERY_CODE_VERSION
local srMod = _WF.stranding.init({
  getIdleCfg = getIdleCfg,
  resetTimers = function(includeSleep)
    undergroundEscapeCooldownTick = -999
    undergroundEscapeLastFailTick = -999
    undergroundEscapeWaitTicks = 100
    if includeSleep then sleepRetryTick = -999 end
  end
})
local getStranding = srMod.getStranding
local saveStranding = srMod.saveStranding
local underNaturalCeiling = srMod.underNaturalCeiling
local isUnderground = srMod.isUnderground
local isSafelyEscaped = srMod.isSafelyEscaped
local clearStranding = srMod.clearStranding
local haltStranding = srMod.haltStranding
local checkStrandingProgress = srMod.checkStrandingProgress
local recordStrandingFailure = srMod.recordStrandingFailure
local pickRecoveryScaffold = srMod.pickRecoveryScaffold
local buildRecoveryContext = srMod.buildRecoveryContext
local escalateRecoveryLlm = srMod.escalateRecoveryLlm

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
  local isLateAfternoon = (not me.nonOverworld) and (worldDifficulty ~= "peaceful")
    and type(lastTimeOfDay) == "number" and lastTimeOfDay >= 11400 and lastTimeOfDay < 12541
  local canSailNow = (not isNight) and (not isLateAfternoon) and (not me.nonOverworld) and (not nearbyThreat())
    and ((me.health or 20) >= 16) and hasBoatSupply and nearNavWater and (type(bot.sail_boat) == "function")
  local emeraldTotal = bot.count("emerald") + (idleLastStock.emerald or 0)
  local hasTradeStock = emeraldTotal >= 1
    or ((bot.count("wheat") + (idleLastStock.wheat or 0)) >= 20)
    or (coalTotal >= 16) or (ironTotal >= 8)
    or ((bot.count("paper") + (idleLastStock.paper or 0)) >= 24)
  local canTradeNow = (not isNight) and (not isLateAfternoon) and (not me.nonOverworld) and (not nearbyThreat())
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
  local creativeCtx = (type(vrMod.creativeBuildContext) == "function") and vrMod.creativeBuildContext(sender, text) or ""
  lmSummary = builtSummary .. lmSummary .. defectSummary .. creativeCtx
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
  if choice ~= "give_tour" and isTourActive() then
    clearTour()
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

local normalizeGoalIdentity = _WF.goalVerify.normalizeGoalIdentity
local goalMatchesVerifiedOutcome = _WF.goalVerify.goalMatchesVerifiedOutcome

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
  if type(vrMod.recordTaskAdventure) == "function" then
    vrMod.recordTaskAdventure(kind, ok, message, idleCurrentChoice, getIdleCfg().home, lastCombatKillTick)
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
  if type(reply.timeOfDay) == "number" then lastTimeOfDay = reply.timeOfDay end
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
  local curTaskObj = (type(bot.task) == "function") and bot.task() or nil
  local curK = (curTaskObj and curTaskObj.kind) or "tkNone"
  local curActive = (curTaskObj and curTaskObj.active == true) or false
  if idle and type(vrMod.shouldReturnBeforeDusk) == "function" and type(reply.timeOfDay) == "number" then
    local cfg = getIdleCfg()
    local h = type(cfg.home) == "table" and cfg.home or nil
    if vrMod.shouldReturnBeforeDusk(reply.timeOfDay, h, curK, curActive) and tick >= (cfg.failedUntil.return_home or 0) then
      local dx, dz = h.x - me.x, h.z - me.z
      local dist = math.sqrt(dx * dx + dz * dz)
      local hop = math.min(dist, 24)
      idleTaskActive = true
      idleCurrentChoice = "return_home"
      bot.goto_pos(me.x + dx * hop / dist, dist <= 24 and (h.y or -999) or -999, me.z + dz * hop / dist, 3.0)
      log("safety: heading home before dusk")
      return
    end
  end
  local emergencyTask = (curK == "tkSalvageDrops" or curK == "tkDeathRecovery" or curK == "tkCombat" or curK == "tkExtinguish")
  if idle and (not isTourActive()) and idleDecisionKey == nil and (not emergencyTask) and (tick - (botSpawnTick or 0) >= 35) and reply.canSleepNow and not reply.isSleeping and not me.sleepBackoff and (tick - sleepRetryTick >= 400) then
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
  if isTourActive() then
    if stepGuidedTour() then
      return
    end
  end

  local curTask = bot.task()
  local active = curTask and curTask.active and curTask.kind ~= "tkNone"
  if (tick % 20 == 0) and type(pollVrWelcome) == "function" then
    local safeGreet = (not (active and curTask.kind == "tkCombat")) and (not nearbyThreat())
      and (not me.inLava) and (not me.inFire) and ((me.health or 20) >= 12)
      and (not isTourActive()) and (tick - (idleLastHumanChatTick or -999) >= 200)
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
