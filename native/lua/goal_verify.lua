-- Autonomous goal identity normalization and outcome verification (#128).
-- Loaded into each fresh sandboxed Lua state before policy.lua.

_WF = _WF or {}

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

-- #205: drop expired backoffs and cap auxiliary counter tables inside idle cfg.
local function pruneIdleMemory(cfg, nowTick)
  if type(cfg) ~= "table" or type(nowTick) ~= "number" then return end
  if type(cfg.failedUntil) == "table" then
    for k, v in pairs(cfg.failedUntil) do
      if type(v) ~= "number" or v <= nowTick then cfg.failedUntil[k] = nil end
    end
  end
  for _, tname in ipairs({ "resumeStalls", "unreachableCounts", "blockedSiteHits" }) do
    if type(cfg[tname]) == "table" then
      local keys = {}
      for k in pairs(cfg[tname]) do keys[#keys + 1] = k end
      if #keys > 24 then
        table.sort(keys)
        for i = 1, #keys - 24 do cfg[tname][keys[i]] = nil end
      end
    end
  end
end

-- #246: clear stale pre-restart lockouts so a server tick reset never wedges escape/cooldowns.
local function prunePreRestartLockouts(cfg, tickNow, memoryApi, saveIdleCfg)
  local idlePruned, memPruned = 0, 0
  if type(cfg) == "table" then
    if type(cfg.lastRun) == "table" then
      for k, v in pairs(cfg.lastRun) do
        if type(v) ~= "number" or v > tickNow then
          cfg.lastRun[k] = nil
          idlePruned = idlePruned + 1
        end
      end
    end
    if type(cfg.failedUntil) == "table" then
      for k, v in pairs(cfg.failedUntil) do
        if type(v) ~= "number" or v > tickNow + 24000 or
            (v > tickNow + 6000 and (cfg.savedTick or math.huge) > tickNow) then
          cfg.failedUntil[k] = nil
          idlePruned = idlePruned + 1
        end
      end
    end
    if idlePruned > 0 and type(saveIdleCfg) == "function" then
      saveIdleCfg(cfg)
    end
  end
  if type(memoryApi) == "table" and type(memoryApi.get) == "function"
      and type(memoryApi.set) == "function" then
    local su = memoryApi.get("stuck_escape_until")
    if su ~= nil and (type(su) ~= "number" or su > tickNow + 600) then
      memoryApi.set("stuck_escape_until", nil)
      memPruned = memPruned + 1
    end
    local pu = memoryApi.get("pit_escape_pause_until")
    if pu ~= nil and (type(pu) ~= "number" or pu > tickNow + 24000) then
      memoryApi.set("pit_escape_pause_until", nil)
      memPruned = memPruned + 1
    end
  end
  return idlePruned + memPruned
end

-- #205: prune rejected_sites so orphaned ascii entries and oversized builtin lists stay bounded.
local function pruneRejectedSites(rejected, activeUnfinished)
  if type(rejected) ~= "table" then return false end
  local changed = false
  local activeSet = {}
  if type(activeUnfinished) == "table" then
    for _, ub in ipairs(activeUnfinished) do
      if ub.kind and ub.x and ub.y and ub.z then
        activeSet[ub.kind] = activeSet[ub.kind] or {}
        activeSet[ub.kind][string.format("%d,%d,%d", ub.x, ub.y, ub.z)] = true
      end
    end
  end
  local hasActive = type(activeUnfinished) == "table" and #activeUnfinished > 0
  local asciiTotal = 0
  for kind, sites in pairs(rejected) do
    if tostring(kind):find("^ascii:") and type(sites) == "table" then
      for _ in pairs(sites) do asciiTotal = asciiTotal + 1 end
    end
  end
  for kind, sites in pairs(rejected) do
    if type(sites) ~= "table" then
      rejected[kind] = nil
      changed = true
    elseif tostring(kind):find("^ascii:") then
      if hasActive or asciiTotal > 16 then
        for okey in pairs(sites) do
          if not (activeSet[kind] and activeSet[kind][okey]) then
            sites[okey] = nil
            changed = true
          end
        end
        if next(sites) == nil then
          rejected[kind] = nil
          changed = true
        end
      end
    else
      local ks = {}
      for k in pairs(sites) do ks[#ks + 1] = k end
      if #ks > 32 then
        table.sort(ks)
        for i = 1, #ks - 32 do sites[ks[i]] = nil end
        changed = true
      end
    end
  end
  return changed
end

local function findUnfinishedBuild(kindFilter, cfg, nowTick, holdDistant)
  if type(bot.unfinished_builds) ~= "function" then return nil end
  local okU, list = pcall(bot.unfinished_builds)
  if not okU or type(list) ~= "table" then return nil end
  local rejected = memory.get("rejected_sites") or {}
  if pruneRejectedSites(rejected, list) then pcall(memory.set, "rejected_sites", rejected) end
  local failedUntil = (type(cfg) == "table" and cfg.failedUntil) or {}
  local rx = me.x or (type(cfg) == "table" and type(cfg.home) == "table" and cfg.home.x) or 0
  local rz = me.z or (type(cfg) == "table" and type(cfg.home) == "table" and cfg.home.z) or 0
  -- #176: dusk/night/storm holds never resume builds distant from home.
  local holdHome = holdDistant == true and type(cfg) == "table"
    and type(cfg.home) == "table" and cfg.home.x and cfg.home.z
  if holdHome then
    local mdx, mdz = (me.x or cfg.home.x) - cfg.home.x, (me.z or cfg.home.z) - cfg.home.z
    if mdx * mdx + mdz * mdz > 22 * 22 then return nil end
  end
  local best, bestD2 = nil, nil
  for _, ub in ipairs(list) do
    if (not kindFilter or ub.kind == kindFilter) and ub.kind and ub.x and ub.y and ub.z
        and ub.kind ~= "custom" and ub.kind ~= "remodel" and (ub.additive or not tostring(ub.kind):find("^ascii:")) then
      local okey = string.format("%d,%d,%d", ub.x, ub.y, ub.z)
      local rkey = string.format("%s/%d,%d,%d", ub.kind, ub.x, ub.y, ub.z)
      local rejKind = rejected[ub.kind] or {}
      local cd = math.max(failedUntil["resume:" .. rkey] or 0, failedUntil["resume:" .. tostring(ub.site)] or 0)
      local blocked = type(cfg) == "table" and type(cfg.blockedBuildSites) == "table" and cfg.blockedBuildSites[okey]
      local blockedNow = nowTick and type(blocked) == "table" and type(blocked.untilTick) == "number"
        and blocked.untilTick > nowTick and blocked.untilTick <= nowTick + 28800
      local held = false
      if holdHome then
        local bdx, bdz = ub.x - cfg.home.x, ub.z - cfg.home.z
        held = bdx * bdx + bdz * bdz > 22 * 22
      end
      if not held and not rejKind[okey] and not blockedNow and (not nowTick or nowTick >= cd) then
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
  if byKind.lighting and (byKind.lighting.count or 0) > 0 then
    local ls = tostring(byKind.lighting.summary or "")
    if ls:find("dark covered floor", 1, true) or ls:find("dark yard cavity", 1, true) then
      return "yard"
    end
  end
  if (byKind.breach and (byKind.breach.count or 0) > 0)
      or (byKind.enclosure and (byKind.enclosure.count or 0) > 0)
      or (byKind.obsolete and (byKind.obsolete.count or 0) > 0)
      or (byKind.masonry and (byKind.masonry.count or 0) > 0)
      or (byKind.other and (byKind.other.count or 0) > 0) then
    return "breach"
  end
  return "surface"
end

local WALK_PASSABLE = {
  air = true, cave_air = true, snow = true, snow_layer = true, grass = true,
  short_grass = true, tall_grass = true, fern = true, large_fern = true,
  dead_bush = true, torch = true, wall_torch = true, soul_torch = true,
  soul_wall_torch = true, redstone_torch = true, redstone_wall_torch = true,
  rail = true, powered_rail = true, detector_rail = true, activator_rail = true,
  dandelion = true, poppy = true, blue_orchid = true, allium = true,
  azure_bluet = true, oxeye_daisy = true, cornflower = true,
  lily_of_the_valley = true, pink_petals = true, wheat = true, carrots = true,
  potatoes = true, beetroots = true, moss_carpet = true
}
local PASSABLE_SUFFIXES = { "_carpet", "_pressure_plate", "_button", "_sign", "_wall_sign", "_sapling" }
local BAD_WALK_FLOOR = {
  water = true, flowing_water = true, lava = true, flowing_lava = true,
  fire = true, soul_fire = true, cactus = true, magma_block = true,
  sweet_berry_bush = true, cobweb = true, powder_snow = true, vine = true,
  ladder = true, scaffolding = true
}
local BAD_FLOOR_SUFFIXES = { "_fence", "_wall", "_fence_gate" }

local function isWalkPassable(name)
  if not name then return false end
  if WALK_PASSABLE[name] then return true end
  for _, suffix in ipairs(PASSABLE_SUFFIXES) do
    if name:sub(-#suffix) == suffix then return true end
  end
  return false
end

local function isBadWalkFloor(name)
  if not name or name == "" or name == "void_air" then return true end
  if isWalkPassable(name) then return true end
  if BAD_WALK_FLOOR[name] then return true end
  for _, suffix in ipairs(BAD_FLOOR_SUFFIXES) do
    if name:sub(-#suffix) == suffix then return true end
  end
  return false
end

local function pruneBlockedBuildSites(cfg)
  if type(cfg.blockedBuildSites) ~= "table" then cfg.blockedBuildSites = {} end
  local keys = {}
  for k, entry in pairs(cfg.blockedBuildSites) do
    if type(entry) ~= "table" or type(entry.untilTick) ~= "number"
        or tick >= entry.untilTick or entry.untilTick > tick + 28800 then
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

local function recordBlockedBuildSite(cfg, x, y, z, reason, wetDesign, saveIdleCfg)
  if not (x and y and z) then return end
  local bx, by, bz = math.floor(tonumber(x) or 0), math.floor(tonumber(y) or 0), math.floor(tonumber(z) or 0)
  pruneBlockedBuildSites(cfg)
  local key = string.format("%d,%d,%d", bx, by, bz)
  if type(cfg.blockedSiteHits) ~= "table" then cfg.blockedSiteHits = {} end
  local hits = (cfg.blockedSiteHits[key] or 0) + 1
  cfg.blockedSiteHits[key] = hits
  local hitCount = 0
  for _ in pairs(cfg.blockedSiteHits) do hitCount = hitCount + 1 end
  if hitCount > 16 then
    local ranked = {}
    for k, v in pairs(cfg.blockedSiteHits) do ranked[#ranked + 1] = { k = k, hits = v } end
    table.sort(ranked, function(a, b) return a.hits < b.hits end)
    for i = 1, hitCount - 16 do cfg.blockedSiteHits[ranked[i].k] = nil end
  end
  local ttl = 4800
  if hits >= 3 then ttl = 24000 elseif hits == 2 then ttl = 12000 end
  cfg.blockedBuildSites[key] = {
    x = bx, y = by, z = bz,
    untilTick = tick + ttl,
    reason = tostring(reason or "occupied"):sub(1, 340),
    wetDesign = wetDesign
  }
  if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
end

local function blockedBuildSitesHint(cfg)
  pruneBlockedBuildSites(cfg)
  local coords = {}
  for _, entry in pairs(cfg.blockedBuildSites) do
    local reason = ""
    if entry.wetDesign then
      reason = " — water in the footprint; move this design to dry ground"
    else
      local rlow = tostring(entry.reason or ""):lower()
      if rlow:find("unreachable", 1, true) or rlow:find("couldn't reach", 1, true) then
        reason = " — unreachable"
      elseif rlow:find("collides with", 1, true) or rlow:find("too close to a completed build", 1, true) then
        reason = " — collides with completed build"
      elseif rlow:find("no valid support face", 1, true) or rlow:find("block was not placed", 1, true)
          or rlow:find("no clear ground for sign", 1, true) then
        reason = " — no valid support"
      elseif rlow:find("keep rail clear", 1, true) or rlow:find("clear at", 1, true) then
        -- #222: rail/path clearance refusals tag their own reason.
        reason = " — rail/path clearance"
      elseif rlow:find("blocks the design", 1, true) then
        -- #222: an existing block inside the footprint tags its own reason.
        reason = " — existing block in footprint"
      end
    end
    coords[#coords + 1] = string.format("(%d,%d,%d)%s", entry.x, entry.y, entry.z, reason)
  end
  if #coords == 0 then return "" end
  table.sort(coords)
  return " Avoid recently blocked/occupied build sites (pick a fresh surveyed clear plot): " .. table.concat(coords, ", ") .. "."
end

-- #211: refuse place targets that were recently recorded as unreachable.
local function blockedUnreachableTarget(cfg, x, y, z, nowTick)
  if type(cfg) ~= "table" then return nil end
  pruneBlockedBuildSites(cfg)
  local bx, by, bz = math.floor(tonumber(x) or 0), math.floor(tonumber(y) or 0), math.floor(tonumber(z) or 0)
  local entry = type(cfg.blockedBuildSites) == "table"
    and cfg.blockedBuildSites[string.format("%d,%d,%d", bx, by, bz)] or nil
  if entry and (nowTick or 0) < (entry.untilTick or 0) then
    local rlow = tostring(entry.reason or ""):lower()
    if rlow:find("unreachable", 1, true) or rlow:find("couldn't reach", 1, true) then
      return string.format("Target (%d,%d,%d) was recently unreachable; walk closer by a safe route or pick a different reachable coordinate.", bx, by, bz)
    elseif rlow:find("no valid support face", 1, true) or rlow:find("block was not placed", 1, true)
        or rlow:find("no clear ground for sign", 1, true) then
      return string.format("Target (%d,%d,%d) recently failed placement (%s); pick a supported open coordinate.", bx, by, bz, tostring(entry.reason))
    end
  end
  -- #231: an active unreachable site right next door also refuses the target, so
  -- place_sign/build_design cannot bypass it at an adjacent coordinate.
  if type(cfg.blockedBuildSites) == "table" then
    for _, e in pairs(cfg.blockedBuildSites) do
      if type(e) == "table" and (nowTick or 0) < (e.untilTick or 0) then
        local rlow = tostring(e.reason or ""):lower()
        if (rlow:find("unreachable", 1, true) or rlow:find("couldn't reach", 1, true))
            and math.abs((e.y or 0) - by) <= 1
            and math.max(math.abs((e.x or 0) - bx), math.abs((e.z or 0) - bz)) <= 2 then
          return string.format("Target (%d,%d,%d) is right next to recently unreachable (%d,%d,%d); walk closer by a safe route or pick a different reachable coordinate.", bx, by, bz, e.x, e.y, e.z)
        end
      end
    end
  end
  return nil
end

-- #211: record unreachable place_block/place_sign failures as blocked sites with a short backoff.
local function recordUnreachablePlaceFailure(cfg, kind, message, tickNow, saveIdleCfg)
  if type(cfg) ~= "table" then return false end
  local msg = tostring(message or "")
  if kind == "tkPlaceSign" and msg:find("Couldn't reach", 1, true) then
    local sx, sy, sz = msg:match("%((-?%d+), ?(-?%d+), ?(-?%d+)%)")
    if sx and sy and sz then
      recordBlockedBuildSite(cfg, sx, sy, sz, "unreachable", nil, nil)
    end
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.place_sign = math.max(cfg.failedUntil.place_sign or 0, (tickNow or 0) + 600)
    if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
    return true
  elseif kind == "tkPlaceSign" and msg:find("no clear open spot with overhead headroom", 1, true) then
    -- #220: server-refused sign placement for lack of ground headroom backs off place_sign.
    local sx, sy, sz = msg:match("%((-?%d+), ?(-?%d+), ?(-?%d+)%)")
    if not sx then sx, sy, sz = msg:match("(-?%d+),%s*(-?%d+),%s*(-?%d+)") end
    if sx and sy and sz then
      recordBlockedBuildSite(cfg, sx, sy, sz, "no clear ground for sign", nil, nil)
    end
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.place_sign = math.max(cfg.failedUntil.place_sign or 0, (tickNow or 0) + 400)
    if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
    return true
  elseif kind == "tkPlaceSign" and (msg:find("not enough planks or logs", 1, true)
      or msg:find("Couldn't craft a plaque sign", 1, true)
      or msg:find("Couldn't reach crafting table", 1, true)) then
    -- #221/#284: sign plaque supply or craft failures back off place_sign without blocking the site.
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.place_sign = math.max(cfg.failedUntil.place_sign or 0, (tickNow or 0) + 600)
    if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
    return true
  elseif kind == "tkPlace" and msg:find("Cannot reach", 1, true) then
    local sx, sy, sz = msg:match("x:%s*(-?%d+),%s*y:%s*(-?%d+),%s*z:%s*(-?%d+)")
    if not sx then sx, sy, sz = msg:match("%((-?%d+), ?(-?%d+), ?(-?%d+)%)") end
    if sx and sy and sz then
      recordBlockedBuildSite(cfg, sx, sy, sz, "unreachable", nil, nil)
    end
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 600)
    if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
    return true
  elseif kind == "tkPlace" and (msg:find("no valid support face", 1, true)
      or msg:find("block was not placed", 1, true)) then
    -- #215/#216: server-refused placements (no support face / block was not placed) back off place_block.
    local reason = msg:find("no valid support face", 1, true) and "no valid support face" or "block was not placed"
    local sx, sy, sz = msg:match("x=(-?%d+),%s*y=(-?%d+),%s*z=(-?%d+)")
    if not sx then sx, sy, sz = msg:match("at (-?%d+), ?(-?%d+), ?(-?%d+)") end
    if sx and sy and sz then
      recordBlockedBuildSite(cfg, sx, sy, sz, reason, nil, nil)
    end
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 400)
    if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
    return true
  elseif kind == "tkMine" and msg:find("Refused to break protected block", 1, true) then
    -- #216: server-refused protected-block breaks back off break_block briefly.
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.break_block = math.max(cfg.failedUntil.break_block or 0, (tickNow or 0) + 600)
    if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
    return true
  end
  return false
end

-- #242: unified tkMineResource failure backoffs shared by the idle and background completion paths.
local function applyMineResourceFailureBackoff(cfg, message, tick)
  if type(cfg) ~= "table" or type(message) ~= "string" then return false end
  local function backoff(key, delay)
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil[key] = math.max(cfg.failedUntil[key] or 0, (tick or 0) + delay)
  end
  local applied = false
  if message:find("End of open marked stairs", 1, true) then
    backoff("stockpile_resources", 3600)
    applied = true
  elseif message:find("return stairs are obstructed", 1, true) then
    backoff("stockpile_resources", 3600)
    applied = true
  elseif message:find("Returned without", 1, true) then
    backoff("stockpile_resources", 2400)
    applied = true
  elseif message:find("mine entrance is unreachable", 1, true)
      or message:find("reach the remembered mine entrance", 1, true)
      or message:find("mine marker is no longer visible", 1, true)
      or message:find("No surveyed dry walk back", 1, true) then
    backoff("stockpile_resources", 1200)
    applied = true
  elseif message:find("craft torches before mining", 1, true) then
    backoff("stockpile_resources", 600)
    applied = true
  elseif message:find("No safe storage space", 1, true) then
    backoff("stockpile_resources", 6000)
    backoff("storage_full", 12000)
    applied = true
  end
  return applied
end

local function isSiteBlockReason(msg)
  local low = tostring(msg or ""):lower()
  -- Blueprint schema errors are never site obstructions (#158).
  if low:find("headroom", 1, true) or low:find("footprint must fit", 1, true) then return false end
  return low:find("flat, clear spot", 1, true) ~= nil
    or low:find("solid footing", 1, true) ~= nil
    or low:find("couldn't reach", 1, true) ~= nil
    or low:find("occupied", 1, true) ~= nil
    or low:find("blocks the design", 1, true) ~= nil
    or low:find("blocked", 1, true) ~= nil
    or low:find("overlap", 1, true) ~= nil
    or low:find("protected", 1, true) ~= nil
    or low:find("not clear", 1, true) ~= nil
    or low:find("authored entrance", 1, true) ~= nil
    or low:find("clear at", 1, true) ~= nil
    or low:find("exposed landing edge", 1, true) ~= nil
    or low:find("too close to a completed build", 1, true) ~= nil
    or low:find("collides with", 1, true) ~= nil
    or low:find("unable to walk the entrance route", 1, true) ~= nil
    or low:find("no verified street from home", 1, true) ~= nil
end

local function applyGoalProjectUpdate(cfg, args, idleLastStock)
  if not (args and args.project) then return end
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
  local cleanPlan = tostring(args.project or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 320)
  if cleanPlan ~= "" then
    cfg.selfPlan = cleanPlan
    cfg.activeIntent = newId ~= "" and newId or cleanPlan:sub(1, 64)
  end
end

local function pickFallbackIdle(stock, deps)
  local cfg = deps.getIdleCfg()
  local function ready(name, cooldown)
    if name == "stockpile_resources" and (not (memory.get("basePlan") or {}).mineSign or (cfg.failedUntil.storage_full or 0) > tick) then return false end
    if name == "tend_crops" and not (memory.get("basePlan") or {}).farmBed and not deps.idleBuilt("farm_9x9") then return false end
    if name == "start_project" and not deps.nextLandmark() then return false end
    local prev = cfg.lastRun[name]
    return tick >= (cfg.failedUntil[name] or 0) and (prev == nil or tick - prev >= cooldown)
  end

  local defectState = getBaseDefectsState()
  local hasDefects = (defectState.count or 0) > 0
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
    if bk.yard and nearHome and bot.count("dirt") > 0 and ready("tidy_base", 1200) then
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
    if bk.lighting and not tostring(bk.lighting.summary or ""):find("dark covered floor", 1, true)
        and bot.count("torch") > 0 and ready("light_base", 1200) then
      return "light_base", { count = 14 }
    end
    local needsReaudit = (bk.breach and bk.breach.repaired) or (bk.enclosure and bk.enclosure.repaired)
      or (bk.obsolete and bk.obsolete.repaired)
    if wantsAudit and nearHome and ready("tidy_base", needsReaudit and 40 or 6000) then
      return "tidy_base", { mode = "breach" }
    end
    if bk.yard and bot.count("dirt") == 0 and (stock.dirt or 0) > 0 and ready("base_upkeep", 1200) then
      return "base_upkeep", {}
    end
  end

  if (me.canSleepNow or (type(deps.isDuskOrStorm) == "function" and deps.isDuskOrStorm())) and not me.nonOverworld and deps.getWorldDifficulty() ~= "peaceful" then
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

  local wornEquipment = deps.getWornEquipment()
  local diamArmorCount, ironArmorCount = 0, 0
  for _, slotKey in ipairs({ "head", "chest", "legs", "feet" }) do
    local it = wornEquipment[slotKey]
    if type(it) == "string" and it ~= "" then
      if it:find("^diamond_") or it:find("^netherite_") then
        diamArmorCount = diamArmorCount + 1
        ironArmorCount = ironArmorCount + 1
      elseif it:find("^iron_") then
        ironArmorCount = ironArmorCount + 1
      end
    end
  end

  local hasIronOrBetterWep = (bot.count("netherite_sword") + bot.count("diamond_sword") + bot.count("iron_sword")
    + bot.count("netherite_axe") + bot.count("diamond_axe")) > 0
  local hasDiamondPick = (bot.count("diamond_pickaxe") + bot.count("netherite_pickaxe")) > 0
  local hasShield = me.hasShieldOffhand or (bot.count("shield") > 0)
  local ironIngotTotal = bot.count("iron_ingot") + (stock.iron_ingot or 0)
  local needsKitUpgrade = ((not hasIronOrBetterWep) and ironIngotTotal >= 2)
    or ((not hasShield) and ironIngotTotal >= 1)
    or ((not hasDiamondPick) and diamonds >= 3)
    or (diamArmorCount < 4 and diamonds >= 6)
    or (ironArmorCount < 4 and ironIngotTotal >= 12)
  if needsKitUpgrade and ready("base_upkeep", 1200) then
    return "base_upkeep", {}
  end

  local cobbleAvail = bot.count("cobblestone") + (stock.cobblestone or 0) + bot.count("stone_bricks") + (stock.stone_bricks or 0)
  if (not hasDefects) and ready("build_building", 4800) then
    for _, kind in ipairs({"stone_storage_hall", "watchtower"}) do
      if deps.idleBuildReady(kind, cobbleAvail, logs, planks) then
        return "build_building", { building = kind }
      end
    end
  end

  local hasIronPick = (bot.count("iron_pickaxe") + bot.count("diamond_pickaxe") + bot.count("netherite_pickaxe")
    + (stock.iron_pickaxe or 0) + (stock.diamond_pickaxe or 0) + (stock.netherite_pickaxe or 0)) > 0
  if rawIron >= 6 and (coalTotal > 0 or logs > 0 or planks >= 2) and ready("smelt_item", 1800) then
    return "smelt_item", { name = "iron_ingot", count = math.min(16, rawIron) }
  end
  if (hasIronPick or ironIngotTotal >= 3) and (ironTotal >= 10) and diamonds < 16 and ready("stockpile_resources", 4800) then
    return "stockpile_resources", { name = "diamond" }
  end
  if (ironTotal < 32 or diamonds < 24 or coalTotal < 16) and ready("stockpile_resources", 4800) then
    return "stockpile_resources", {}
  end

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
    if me.onGround and (not me.nonOverworld) and (not deps.nearbyThreat())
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

  if ready("tend_crops", 3600) then return "tend_crops", {} end
  if ready("breed_animals", 1800) then return "breed_animals", {} end
  if bot.count("torch") > 0 and ready("light_base", 6000) then return "light_base", { count = 14 } end
  if logs < 32 and planks < 64 and ready("harvest_trees", 9600) then return "harvest_trees", { count = 6 } end
  if ready("base_upkeep", 7200) then return "base_upkeep", {} end
  return "rest", {}
end

local function coordSignHint(mx, my, mz, tx, ty, tz, maxReach, maxDy)
  local hint = string.format(" You are at (%d,%d,%d).", mx, my, mz)
  local flipX = math.abs(tx - mx) > maxReach * 2 and math.abs(tx + mx) <= maxReach and math.abs(mx) >= 20 and math.abs(tx + mx) < math.abs(mx)
  local flipZ = math.abs(tz - mz) > maxReach * 2 and math.abs(tz + mz) <= maxReach and math.abs(mz) >= 20 and math.abs(tz + mz) < math.abs(mz)
  -- #220: also flip an axis whose mirrored target lands within reach even when the
  -- raw distance does not exceed 2*maxReach (e.g. X off by 58 with maxReach 64).
  if flipX or flipZ then
    if not flipX and tx * mx < 0
        and math.abs(tx + mx) <= math.min(maxReach, math.floor(math.abs(tx - mx) / 2)) then
      flipX = true
    end
    if not flipZ and tz * mz < 0
        and math.abs(tz + mz) <= math.min(maxReach, math.floor(math.abs(tz - mz) / 2)) then
      flipZ = true
    end
  end
  if flipX or flipZ then
    local sx = flipX and -tx or tx
    local sz = flipZ and -tz or tz
    hint = hint .. string.format(" Check +/- sign on X/Z (your X=%d, Z=%d). Did you mean (%d,%d,%d)?", mx, mz, sx, ty, sz)
  elseif maxReach and maxReach <= 24 then
    -- #226: name the exact allowed origin box so the model can pick a clear plot.
    if maxDy then
      hint = hint .. string.format(" Allowed X=%d..%d, Y=%d..%d, Z=%d..%d, or walk_to closer first.",
        mx - maxReach, mx + maxReach, my - maxDy, my + maxDy, mz - maxReach, mz + maxReach)
    else
      hint = hint .. string.format(" Allowed X=%d..%d, Z=%d..%d, or walk_to closer first.",
        mx - maxReach, mx + maxReach, mz - maxReach, mz + maxReach)
    end
    -- #270: give a concrete clamped walk_to waypoint instead of only the allowed box.
    local wx = math.max(mx - 48, math.min(mx + 48, tx))
    local wy = math.max(my - 12, math.min(my + 12, ty))
    local wz = math.max(mz - 48, math.min(mz + 48, tz))
    hint = hint .. string.format(" Walk closer first: walk_to (%d,%d,%d).", wx, wy, wz)
  end
  return hint
end

local function planWalkHop(meX, meY, meZ, x, y, z, maxReach, maxDy, blocksApi)
  local mx, my, mz = math.floor(meX or 0), math.floor(meY or 64), math.floor(meZ or 0)
  local dx, dy, dz = x - mx, y - my, z - mz
  local adx, ady, adz = math.abs(dx), math.abs(dy), math.abs(dz)
  if adx > maxReach or adz > maxReach or ady > maxDy then
    local hint = coordSignHint(mx, my, mz, x, y, z, maxReach)
    if not hint:find("Did you mean", 1, true) then
      local step = math.max(1, maxReach - 8)
      local wx = mx + math.max(-step, math.min(step, dx))
      local wy = my + math.max(-maxDy, math.min(maxDy, dy))
      local wz = mz + math.max(-step, math.min(step, dz))
      hint = hint .. string.format(" Try an intermediate waypoint around (%d,%d,%d).", wx, wy, wz)
    end
    return false, string.format("Walk target (%d,%d,%d) exceeds %d blocks on X/Z or %d blocks on Y. Pick a closer waypoint.", x, y, z, maxReach, maxDy)
      .. hint
  end
  local floor = blocksApi and blocksApi.world_name(x, y - 1, z) or nil
  local feet = blocksApi and blocksApi.world_name(x, y, z) or nil
  local head = blocksApi and blocksApi.world_name(x, y + 1, z) or nil
  if (floor and isBadWalkFloor(floor)) or (feet and not isWalkPassable(feet)) or (head and not isWalkPassable(head)) then
    local msg = string.format("Walk target (%d,%d,%d) has floor=%s, feet=%s, head=%s. Pick an open dry foot cell.", x, y, z,
      floor or "unobserved", feet or "unobserved", head or "unobserved")
    local above = blocksApi and blocksApi.world_name(x, y + 2, z) or nil
    if feet and not isWalkPassable(feet) and not isBadWalkFloor(feet)
        and (head == nil or isWalkPassable(head))
        and (above == nil or isWalkPassable(above)) then
      msg = msg .. string.format(" Try (%d,%d,%d) above %s.", x, y + 1, z, feet)
    elseif blocksApi then
      -- #223: no lift-off option; point at a nearby open dry foot cell instead.
      for _, d in ipairs({ {1,0,0}, {-1,0,0}, {0,0,1}, {0,0,-1}, {0,2,0}, {1,1,0}, {-1,1,0}, {0,1,1}, {0,1,-1}, {1,-1,0}, {-1,-1,0}, {0,-1,1}, {0,-1,-1} }) do
        local nx, ny, nz = x + d[1], y + d[2], z + d[3]
        local nf = blocksApi.world_name(nx, ny - 1, nz)
        local nfeet = blocksApi.world_name(nx, ny, nz)
        local nhead = blocksApi.world_name(nx, ny + 1, nz)
        if nf ~= nil and not isBadWalkFloor(nf)
            and nfeet ~= nil and isWalkPassable(nfeet)
            and nhead ~= nil and isWalkPassable(nhead) then
          msg = msg .. string.format(" Open dry foot cell nearby: (%d,%d,%d).", nx, ny, nz)
          break
        end
      end
    end
    return false, msg
  end
  local dist = math.sqrt(dx * dx + dz * dz)
  if dist > 24.0 then
    local hop = 24.0
    local tx = (meX or 0) + dx * (hop / dist)
    local tz = (meZ or 0) + dz * (hop / dist)
    return true, tx, -999, tz, 2.0
  end
  return true, x + 0.5, y, z + 0.5, (floor and feet and head) and 0.5 or 1.0
end

local function parseMiniJson(str)
  local pos, len = 1, #str
  local function skipWs()
    while pos <= len do
      local b = str:byte(pos)
      if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
    end
  end
  local parseValue
  local function parseString()
    if str:byte(pos) ~= 34 then return nil, "expected string" end
    pos = pos + 1
    local out = {}
    while pos <= len do
      local c = str:sub(pos, pos)
      if c == '"' then pos = pos + 1; return table.concat(out) end
      if c == "\\" then
        pos = pos + 1
        local esc = str:sub(pos, pos)
        if esc == '"' or esc == "\\" or esc == "/" then out[#out + 1] = esc
        elseif esc == "n" then out[#out + 1] = "\n"
        elseif esc == "r" then out[#out + 1] = "\r"
        elseif esc == "t" then out[#out + 1] = "\t"
        else return nil, "unsupported escape" end
        pos = pos + 1
      else
        out[#out + 1] = c
        pos = pos + 1
      end
    end
    return nil, "unterminated string"
  end
  local function parseArray()
    pos = pos + 1
    local arr = {}
    skipWs()
    if str:sub(pos, pos) == "]" then pos = pos + 1; return arr end
    while pos <= len do
      local v, err = parseValue()
      if err then return nil, err end
      arr[#arr + 1] = v
      skipWs()
      local ch = str:sub(pos, pos)
      if ch == "," then pos = pos + 1; skipWs()
      elseif ch == "]" then pos = pos + 1; return arr
      else return nil, "expected ',' or ']'" end
    end
    return nil, "unterminated array"
  end
  local function parseObject()
    pos = pos + 1
    local obj = {}
    skipWs()
    if str:sub(pos, pos) == "}" then pos = pos + 1; return obj end
    while pos <= len do
      local k, kerr = parseString()
      if kerr then return nil, kerr end
      skipWs()
      if str:sub(pos, pos) ~= ":" then return nil, "expected ':'" end
      pos = pos + 1
      skipWs()
      local v, verr = parseValue()
      if verr then return nil, verr end
      obj[k] = v
      skipWs()
      local ch = str:sub(pos, pos)
      if ch == "," then pos = pos + 1; skipWs()
      elseif ch == "}" then pos = pos + 1; return obj
      else return nil, "expected ',' or '}'" end
    end
    return nil, "unterminated object"
  end
  parseValue = function()
    skipWs()
    if pos > len then return nil, "unexpected end of json" end
    local ch = str:sub(pos, pos)
    if ch == '"' then return parseString()
    elseif ch == "{" then return parseObject()
    elseif ch == "[" then return parseArray()
    elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
    elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
    elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
    else
      local num = str:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", pos)
      if num and #num > 0 then pos = pos + #num; return tonumber(num) end
      return nil, "unexpected json token"
    end
  end
  local val, err = parseValue()
  if err then return nil, err end
  skipWs()
  if pos <= len then return nil, "trailing json characters" end
  return val, nil
end

local TORCH_ITEMS = { torch = true, soul_torch = true, redstone_torch = true }
local NON_TORCH_FRAGMENTS = {
  "_slab", "_stairs", "_carpet", "_trapdoor", "_door", "_bed", "_banner",
  "_sign", "_pane", "_rail", "_button", "_pressure_plate",
  "chest", "iron_bars", "chain", "ladder", "flower_pot",
  "_leaves", "_fence_gate", "_sapling", "_tulip", "_vine"
}
-- #219: blocks that never support a torch on top, matched exactly (never as substrings,
-- since grass_block, packed_ice and blue_ice ARE valid torch supports).
local NON_TORCH_EXACT = {
  dirt_path = true, farmland = true, snow = true, snow_layer = true, ice = true, rail = true,
  frosted_ice = true, grass = true, short_grass = true, tall_grass = true,
  fern = true, large_fern = true, dead_bush = true, vine = true, sugar_cane = true,
  wheat = true, carrots = true, potatoes = true, beetroots = true, scaffolding = true,
  anvil = true, chipped_anvil = true, damaged_anvil = true, composter = true,
  hopper = true, cauldron = true, water_cauldron = true, lava_cauldron = true,
  powder_snow_cauldron = true, lily_pad = true, azalea = true, flowering_azalea = true,
  poppy = true, dandelion = true, cornflower = true, oxeye_daisy = true,
  lily_of_the_valley = true, pink_petals = true, sweet_berry_bush = true,
  cobweb = true, cactus = true, bamboo = true, glow_lichen = true
}
local function isTorchTopSupport(b)
  if type(b) ~= "string" or b == "" then return false end
  if b:match("air$") or b == "water" or b == "lava" or b:match("torch$") or b:match("lantern$") or b:match("campfire$") then return false end
  -- #278: glass variants cannot support a torch on top in MC 1.20.1.
  if b == "glass" or b == "tinted_glass" or b:sub(-14) == "_stained_glass" then return false end
  if NON_TORCH_EXACT[b] then return false end
  for _, frag in ipairs(NON_TORCH_FRAGMENTS) do
    if b:find(frag, 1, true) then return false end
  end
  return true
end
local function isTorchWallSupport(b)
  if not isTorchTopSupport(b) then return false end
  return not (b:find("glass", 1, true) or b:find("_fence", 1, true) or b:match("_wall$"))
end
local LANTERN_ITEMS = { lantern = true, soul_lantern = true }
local LANTERN_CEILING_BLOCKERS = {
  snow = true, snow_layer = true, grass = true, short_grass = true,
  tall_grass = true, fern = true, large_fern = true, dead_bush = true, vine = true,
}
local LANTERN_CEILING_SUFFIXES = { "_carpet", "_pressure_plate", "_button", "rail", "_banner", "_sign" }
-- #278: non-hanging block shapes that can never hang a lantern from above.
local LANTERN_CEILING_BAD_FRAGMENTS = {
  "_leaves", "_bed", "_door", "_fence_gate", "chest", "flower_pot",
  "ladder", "_pane", "_sapling", "_tulip", "_vine"
}
local function isLanternCeilingSupport(name)
  if type(name) ~= "string" or name == "" then return false end
  if name:match("air$") or name == "water" or name == "lava" then return false end
  if LANTERN_CEILING_BLOCKERS[name] or TORCH_ITEMS[name] or LANTERN_ITEMS[name] then return false end
  -- #278: crops/paths/cauldrons/etc. and campfires cannot hang a lantern.
  if NON_TORCH_EXACT[name] or name:match("campfire$") then return false end
  if name == "glass" or name == "tinted_glass" or name:sub(-14) == "_stained_glass" then return false end
  for _, frag in ipairs(LANTERN_CEILING_BAD_FRAGMENTS) do
    if name:find(frag, 1, true) then return false end
  end
  for _, suffix in ipairs(LANTERN_CEILING_SUFFIXES) do
    if name:sub(-#suffix) == suffix then return false end
  end
  return true
end
local DISALLOWED_FLUID_PALETTE = {
  water = true, flowing_water = true, lava = true, flowing_lava = true,
  water_bucket = true, lava_bucket = true, bucket = true, powder_snow_bucket = true
}

local function normalizeBuildDesign(raw)
  local design = raw
  if type(design) == "string" then
    local trimmed = design:match("^%s*(.-)%s*$") or ""
    trimmed = trimmed:gsub("^```[%w_-]*%s*\n?", ""):gsub("\n?```%s*$", ""):match("^%s*(.-)%s*$") or ""
    if trimmed == "" then
      return nil, "rejected: build_design design JSON string was empty; pass design { palette, layers }."
    end
    local parsed, err = parseMiniJson(trimmed)
    if type(parsed) ~= "table" then
      return nil, "rejected: build_design design JSON could not be parsed (" .. tostring(err or "invalid") .. "); pass a design object with palette and layers."
    end
    design = parsed
  end
  if type(design) ~= "table" then
    return nil, "rejected: build_design requires a design object with non-empty palette and layers."
  end
  local rawPal = design.palette
  local pal = {}
  if type(rawPal) == "table" then
    if #rawPal > 0 then
      for _, entry in ipairs(rawPal) do
        if type(entry) == "table" and type(entry.symbol) == "string" and type(entry.item) == "string" then
          local sym = entry.symbol:match("^%s*(.-)%s*$")
          local item = entry.item:match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
          if sym ~= "" and item ~= "" then pal[sym] = item end
        end
      end
    else
      for k, v in pairs(rawPal) do
        if type(k) == "string" and type(v) == "string" then
          local sym = k:match("^%s*(.-)%s*$")
          local item = v:match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
          if sym ~= "" and item ~= "" then pal[sym] = item end
        end
      end
    end
  end
  if next(pal) == nil then
    return nil, "rejected: build_design design.palette is missing or empty; map symbols to exact block item IDs."
  end
  -- #227: fluids are never placeable in a design; reject before layer/lantern checks.
  local palKeys = {}
  for sym in pairs(pal) do palKeys[#palKeys + 1] = sym end
  table.sort(palKeys)
  for _, sym in ipairs(palKeys) do
    if DISALLOWED_FLUID_PALETTE[pal[sym]] then
      return nil, string.format("rejected: build_design palette symbol '%s' uses '%s' (fluids cannot be placed in build_design—not even via buckets; leave a well/fountain basin open with '.' or use solid blocks like cobblestone, planks, glass, or stairs instead).", sym, pal[sym])
    end
  end
  local rawLayers = design.layers
  local layers = {}
  if type(rawLayers) == "table" then
    for _, layer in ipairs(rawLayers) do
      if type(layer) == "string" and layer ~= "" then
        layers[#layers + 1] = layer
      elseif type(layer) == "table" and #layer > 0 then
        local rows = {}
        for _, row in ipairs(layer) do
          if type(row) == "string" and row ~= "" then rows[#rows + 1] = row end
        end
        if #rows > 0 then layers[#layers + 1] = table.concat(rows, "/") end
      end
    end
  end
  if #layers == 0 then
    return nil, "rejected: build_design design.layers is missing or empty; provide bottom-up ASCII layers."
  end
  if #layers >= 2 then
    local grid = {}
    for ly, lstr in ipairs(layers) do
      local rows = {}
      for row in tostring(lstr):gmatch("[^/\r\n]+") do
        rows[#rows + 1] = row:match("^%s*(.-)%s*$")
      end
      grid[ly] = rows
    end
    local function cellItem(ly, rz, cx)
      local rows = grid[ly]
      local row = rows and rows[rz]
      if not row or cx < 1 or cx > #row then return "" end
      local ch = row:sub(cx, cx)
      if ch == "." or ch == " " then return "" end
      return pal[ch] or ""
    end
    local function findNearbyBlueprintLightSpot(ly, rz, cx, isLantern)
      local offsets = { {0,-1}, {0,1}, {-1,0}, {1,0}, {-1,-1}, {-1,1}, {1,-1}, {1,1}, {0,-2}, {0,2}, {-2,0}, {2,0} }
      for _, off in ipairs(offsets) do
        local nr, nc = rz + off[1], cx + off[2]
        if nr >= 1 and nr <= #grid[ly] and nc >= 1 and nc <= #grid[ly][nr] then
          if cellItem(ly, nr, nc) == "" then
            local below = cellItem(ly - 1, nr, nc)
            if isTorchTopSupport(below) then
              return nr, nc, "above " .. below
            end
            if isLantern then
              local above = cellItem(ly + 1, nr, nc)
              if isLanternCeilingSupport(above) then
                return nr, nc, "under " .. above
              end
            else
              for _, nb in ipairs({ cellItem(ly, nr, nc-1), cellItem(ly, nr, nc+1),
                  cellItem(ly, nr-1, nc), cellItem(ly, nr+1, nc) }) do
                if isTorchWallSupport(nb) then
                  return nr, nc, "next to " .. nb
                end
              end
            end
          end
        end
      end
      return nil
    end
    local firstLightErr, extraLights = nil, {}
    for ly = 2, #grid do
      for rz, row in ipairs(grid[ly]) do
        for cx = 1, #row do
          local item = cellItem(ly, rz, cx)
          if TORCH_ITEMS[item] then
            local below = cellItem(ly - 1, rz, cx)
            local okSup = isTorchTopSupport(below)
              or isTorchWallSupport(cellItem(ly, rz, cx - 1))
              or isTorchWallSupport(cellItem(ly, rz, cx + 1))
              or isTorchWallSupport(cellItem(ly, rz - 1, cx))
              or isTorchWallSupport(cellItem(ly, rz + 1, cx))
            if not okSup then
              local belowLabel = below ~= "" and below or "air"
              local above = cellItem(ly + 1, rz, cx)
              local ceilingHint = isTorchWallSupport(above) and " Or use lantern to hang from the solid block above." or ""
              local errText = string.format(
                "rejected: build_design puts %s on layer %d over %s (row %d, col %d) with no adjacent solid wall; place torches on full blocks/fences or against a solid wall (never on slabs, stairs, or air).%s (or replace it with '.' if unneeded).",
                item, ly, belowLabel, rz, cx, ceilingHint)
              if LANTERN_ITEMS[below] or TORCH_ITEMS[below] then
                errText = errText .. " Cannot stack lights on top of " .. belowLabel .. "."
              end
              local nr, nc, how = findNearbyBlueprintLightSpot(ly, rz, cx, false)
              if nr then
                errText = errText .. string.format(" Supported cell on layer %d nearby: row %d col %d (%s).", ly, nr, nc, how)
              end
              -- #223: keep the first violation as the main error; list later ones compactly.
              if not firstLightErr then
                firstLightErr = errText
              elseif #extraLights < 8 then
                local hint = nr and string.format(" (try row %d col %d)", nr, nc) or ""
                extraLights[#extraLights + 1] = string.format("%s at layer %d row %d col %d%s", item, ly, rz, cx, hint)
              end
            end
          elseif LANTERN_ITEMS[item] then
            local belowItem = cellItem(ly - 1, rz, cx)
            local aboveItem = cellItem(ly + 1, rz, cx)
            local okSup = isTorchTopSupport(belowItem) or isLanternCeilingSupport(aboveItem)
            if not okSup then
              local belowLbl = belowItem ~= "" and belowItem or "air"
              local aboveLbl = aboveItem ~= "" and aboveItem or "air"
              local sideWall
              for _, nb in ipairs({ cellItem(ly, rz, cx - 1), cellItem(ly, rz, cx + 1),
                  cellItem(ly, rz - 1, cx), cellItem(ly, rz + 1, cx) }) do
                if isTorchWallSupport(nb) then
                  sideWall = nb
                  break
                end
              end
              local errText
              if ly == #grid then
                errText = string.format(
                  "rejected: build_design puts %s on layer %d in midair (row %d, col %d; layer %d=%s, top layer — no ceiling above); put a roof block at layer %d row %d col %d and hang the lantern beneath it at layer %d row %d col %d, or put a solid block below at layer %d row %d col %d, or replace it with '.'.",
                  item, ly, rz, cx, ly - 1, belowLbl, ly, rz, cx, ly - 1, rz, cx, ly - 1, rz, cx)
              else
                errText = string.format(
                  "rejected: build_design puts %s on layer %d in midair (row %d, col %d; layer %d=%s, layer %d=%s); put a solid block directly below at layer %d row %d col %d, or a ceiling block directly above at layer %d row %d col %d. (or replace it with '.' if unneeded).",
                  item, ly, rz, cx, ly - 1, belowLbl, ly + 1, aboveLbl, ly - 1, rz, cx, ly + 1, rz, cx)
              end
              if LANTERN_ITEMS[belowItem] or TORCH_ITEMS[belowItem] then
                errText = errText .. " Cannot stack lights on top of " .. belowLbl .. "."
              end
              if LANTERN_ITEMS[aboveItem] or TORCH_ITEMS[aboveItem] then
                errText = errText .. " Cannot hang a lantern from another " .. aboveLbl .. "."
              end
              if sideWall then
                errText = errText .. " Lanterns cannot attach to side walls — use torch next to " .. sideWall .. " instead."
              end
              local nr, nc, how = findNearbyBlueprintLightSpot(ly, rz, cx, true)
              if nr then
                errText = errText .. string.format(" Supported cell on layer %d nearby: row %d col %d (%s).", ly, nr, nc, how)
              end
              -- #223: keep the first violation as the main error; list later ones compactly.
              if not firstLightErr then
                firstLightErr = errText
              elseif #extraLights < 8 then
                local hint = nr and string.format(" (try row %d col %d)", nr, nc) or ""
                extraLights[#extraLights + 1] = string.format("%s at layer %d row %d col %d%s", item, ly, rz, cx, hint)
              end
            end
          end
        end
      end
    end
    -- #223: report every unsupported light in one rejection instead of one per turn.
    if firstLightErr then
      if #extraLights > 0 then
        return nil, firstLightErr .. " Also unsupported in this blueprint: " .. table.concat(extraLights, "; ") .. "."
      end
      return nil, firstLightErr
    end
  end
  return { palette = pal, layers = layers }, nil
end

local PROTECTED_BLOCKS = {
  chest = true, trapped_chest = true, ender_chest = true, barrel = true, shulker_box = true,
  nether_portal = true, end_portal = true, end_portal_frame = true, obsidian = true,
  crafting_table = true, furnace = true, blast_furnace = true, smoker = true, enchanting_table = true,
  anvil = true, chipped_anvil = true, damaged_anvil = true, smithing_table = true, stonecutter = true,
  grindstone = true, loom = true, cartography_table = true, brewing_stand = true, beacon = true,
  lectern = true, jukebox = true, bell = true, spawner = true, respawn_anchor = true
}

local FORBIDDEN_PLACE_ITEMS = {
  air = true, cave_air = true, void_air = true, water = true, lava = true,
  bedrock = true, tnt = true, fire = true, soul_fire = true, end_crystal = true, respawn_anchor = true
}

local REPLACEABLE_PLACE_CELLS = {
  air = true, cave_air = true, snow = true, snow_layer = true, grass = true, short_grass = true,
  tall_grass = true, fern = true, large_fern = true, dead_bush = true, vine = true, water = true
}

local function isDryOpenCell(name) return name ~= nil and REPLACEABLE_PLACE_CELLS[name] == true and name ~= "water" end

-- #231: cells that must never count as solid ground when scanning downward for support.
local function isPlaceReplaceable(name)
  return name ~= nil and (REPLACEABLE_PLACE_CELLS[name] == true or name == "lava")
end

local function isProtectedBlockName(name)
  if type(name) ~= "string" or name == "" then return false end
  local low = name:lower():gsub("^minecraft:", "")
  if PROTECTED_BLOCKS[low] then return true end
  return low:sub(-12) == "_shulker_box" or low:sub(-5) == "_sign" or low:sub(-13) == "_hanging_sign" or low:sub(-4) == "_bed"
end

local carriedPlaceableSummary -- forward decl; defined after the PLACEABLE_DECOR tables below

-- #264: the bot's own feet and head cells must never be suggested as placement targets.
local function isSelfBodyCell(nx, ny, nz, mx, my, mz)
  if mx == nil or my == nil or mz == nil then return false end
  local bx, by, bz = math.floor(mx), math.floor(my), math.floor(mz)
  return nx == bx and nz == bz and (ny == by or ny == by + 1)
end

-- #256: module-level nearby-support scan; skips cells recorded unreachable in cfg.
local function findNearbyPlaceSupportAt(tx, ty, tz, mode, blocksApi, cfg, tickNow, mx, my, mz)
  if not (blocksApi and type(blocksApi.world_name) == "function") then return "" end
  for _, d in ipairs({ {1,0,0}, {-1,0,0}, {0,0,1}, {0,0,-1}, {1,-1,0}, {-1,-1,0}, {0,-1,1}, {0,-1,-1}, {1,1,0}, {-1,1,0}, {0,1,1}, {0,1,-1}, {2,0,0}, {-2,0,0}, {0,0,2}, {0,0,-2} }) do
    local nx, ny, nz = tx + d[1], ty + d[2], tz + d[3]
    if not (mode == "solid" and isSelfBodyCell(nx, ny, nz, mx, my, mz))
        and isDryOpenCell(blocksApi.world_name(nx, ny, nz)) then
      local belowB = blocksApi.world_name(nx, ny - 1, nz)
      local ok
      if mode == "torch" then
        ok = isTorchTopSupport(belowB)
          or isTorchWallSupport(blocksApi.world_name(nx + 1, ny, nz))
          or isTorchWallSupport(blocksApi.world_name(nx - 1, ny, nz))
          or isTorchWallSupport(blocksApi.world_name(nx, ny, nz + 1))
          or isTorchWallSupport(blocksApi.world_name(nx, ny, nz - 1))
      elseif mode == "lantern" then
        ok = isTorchTopSupport(belowB)
          or isLanternCeilingSupport(blocksApi.world_name(nx, ny + 1, nz))
      else
        ok = belowB ~= nil and not isPlaceReplaceable(belowB)
      end
      if ok and not (cfg and blockedUnreachableTarget(cfg, nx, ny, nz, tickNow)) then
        return " Open supported cell nearby: (" .. nx .. "," .. ny .. "," .. nz .. ")."
      end
    end
  end
  return ""
end

local function validateFreePlaceBlock(meX, meY, meZ, rawItem, x, y, z, blocksApi, botApi, invTbl)
  local item = tostring(rawItem or ""):match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
  if item == "" or not item:match("^[a-z0-9_]+$") or FORBIDDEN_PLACE_ITEMS[item] then
    return false, "rejected: place_block requires a safe placeable block item ID in name."
  end
  if item:sub(-5) == "_sign" or item:sub(-13) == "_hanging_sign" then
    return false, "rejected: place_block creates a blank uneditable sign; use place_sign with name=\"<text>\" and x, y, z instead (or label_chest to label a chest)."
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
    return false, "rejected: place_block requires exact coordinates x, y, z."
  end
  local tx, ty, tz = math.floor(x), math.floor(y), math.floor(z)
  local mx, my, mz = math.floor(meX or 0), math.floor(meY or 64), math.floor(meZ or 0)
  local function missingPlaceErr()
    if botApi and type(botApi.count) == "function" and (botApi.count(item) or 0) <= 0 then
      local summary = carriedPlaceableSummary(invTbl)
      local carryHint = summary ~= "" and (" Carried placeable blocks: " .. summary .. ".") or ""
      return string.format("rejected: not carrying %s to place at (%d,%d,%d); craft/gather it first or place a carried block.%s", item, tx, ty, tz, carryHint)
    end
    return nil
  end
  if math.abs(tx - mx) > 24 or math.abs(tz - mz) > 24 or math.abs(ty - my) > 10 then
    local miss = missingPlaceErr()
    if miss then return false, miss end
    return false, string.format("rejected: place_block target (%d,%d,%d) is too far (keep within 24 blocks X/Z and 10 blocks Y).", tx, ty, tz)
      .. coordSignHint(mx, my, mz, tx, ty, tz, 24, 10)
  end
  local function findNearbyPlaceSupport(mode) return findNearbyPlaceSupportAt(tx, ty, tz, mode, blocksApi, nil, nil, mx, my, mz) end
  if blocksApi and type(blocksApi.world_name) == "function" then
    local existing = blocksApi.world_name(tx, ty, tz)
    if existing and isProtectedBlockName(existing) then
      local signHint = (existing:sub(-5) == "_sign" or existing:sub(-13) == "_hanging_sign")
        and " A sign already exists there; pick a different open cell or choose another task."
        or " Pick a different open air cell instead of overwriting protected blocks."
      local hintMode = LANTERN_ITEMS[item] and "lantern" or (TORCH_ITEMS[item] and "torch" or "solid")
      return false, string.format("rejected: cannot replace protected block %s at (%d,%d,%d).", existing, tx, ty, tz) .. signHint .. findNearbyPlaceSupport(hintMode)
    end
    if existing and not REPLACEABLE_PLACE_CELLS[existing] then
      -- #219: a torch/lantern already occupies the cell; never stack another light on top.
      if (TORCH_ITEMS[item] or LANTERN_ITEMS[item])
          and (existing:match("torch$") or existing:match("lantern$")) then
        return false, string.format("rejected: target (%d,%d,%d) is already occupied by %s; a light is already there — pick an unlit open spot 4-6 blocks away.", tx, ty, tz, existing)
      end
      local above = blocksApi.world_name(tx, ty + 1, tz)
      local aboveHint = ""
      local solidItem = not (TORCH_ITEMS[item] or LANTERN_ITEMS[item])
      if isTorchTopSupport(existing) and (above == "air" or above == "cave_air")
          and not (solidItem and isSelfBodyCell(tx, ty + 1, tz, mx, my, mz)) then
        aboveHint = string.format(" (%d,%d,%d) above it is air.", tx, ty + 1, tz)
      end
      -- #214/#219: when no above-hint applies, suggest an open adjacent cell (including two up).
      -- #232: also scan stepped-up cardinal neighbors so wall/structure hits get a concrete hint.
      if aboveHint == "" then
        if TORCH_ITEMS[item] or LANTERN_ITEMS[item] then
          aboveHint = findNearbyPlaceSupport(LANTERN_ITEMS[item] and "lantern" or "torch")
        end
        if aboveHint == "" then
          for _, d in ipairs({ {1,0,0}, {-1,0,0}, {0,0,1}, {0,0,-1}, {0,2,0}, {1,1,0}, {-1,1,0}, {0,1,1}, {0,1,-1} }) do
            local nx, ny, nz = tx + d[1], ty + d[2], tz + d[3]
            if not (solidItem and isSelfBodyCell(nx, ny, nz, mx, my, mz)) then
              local nb = blocksApi.world_name(nx, ny, nz)
              if isDryOpenCell(nb) then
                aboveHint = string.format(" Open adjacent cell: (%d,%d,%d).", nx, ny, nz)
                break
              end
            end
          end
        end
      end
      return false, string.format("rejected: target (%d,%d,%d) is already occupied by %s; pick an open cell.%s", tx, ty, tz, existing, aboveHint)
    end
  end
  local miss = missingPlaceErr()
  if miss then return false, miss end
  if blocksApi and type(blocksApi.world_name) == "function" then
    local dirs = { {0,-1,0}, {0,1,0}, {-1,0,0}, {1,0,0}, {0,0,-1}, {0,0,1} }
    local allObserved, hasSupport = true, false
    for _, d in ipairs(dirs) do
      local nb = blocksApi.world_name(tx + d[1], ty + d[2], tz + d[3])
      if nb == nil then
        allObserved = false
      elseif not isPlaceReplaceable(nb) then
        -- #232: replaceable foliage (grass, fern, snow...) is not a valid support face.
        hasSupport = true
      end
    end
    if allObserved and not hasSupport then
      local msg = string.format("rejected: target (%d,%d,%d) floats in mid-air with no adjacent solid support.", tx, ty, tz)
      local foundGround = false
      for dy = 1, 8 do
        local gb = blocksApi.world_name(tx, ty - dy, tz)
        -- #231: replaceable foliage (grass, fern, snow...) is not solid ground.
        if gb ~= nil and not isPlaceReplaceable(gb) then
          foundGround = true
          local above = blocksApi.world_name(tx, ty - dy + 1, tz)
          if isDryOpenCell(above) then
            msg = msg .. string.format(" Solid ground below is %s at (%d,%d,%d); try (%d,%d,%d).", gb, tx, ty - dy, tz, tx, ty - dy + 1, tz)
          end
          break
        end
      end
      -- #220: no solid ground within 8 blocks below; anchor the hint to the bot's own Y.
      if not foundGround then
        msg = msg .. string.format(" You are at (%d,%d,%d); pick a cell resting on solid ground near Y=%d.", mx, my, mz, my)
        -- #270: also suggest a nearby supported cell when one exists.
        msg = msg .. findNearbyPlaceSupport(LANTERN_ITEMS[item] and "lantern" or (TORCH_ITEMS[item] and "torch" or "solid"))
      end
      return false, msg
    end
    if TORCH_ITEMS[item] then
      local below = blocksApi.world_name(tx, ty - 1, tz)
      local sides = { {-1,0,0}, {1,0,0}, {0,0,-1}, {0,0,1} }
      local allSidesObserved, wallSupport = true, false
      for _, d in ipairs(sides) do
        local nb = blocksApi.world_name(tx + d[1], ty + d[2], tz + d[3])
        if nb == nil then
          allSidesObserved = false
        elseif isTorchWallSupport(nb) then
          wallSupport = true
        end
      end
      if below ~= nil and allSidesObserved
          and not isTorchTopSupport(below) and not wallSupport then
        return false, string.format("rejected: cannot place %s at (%d,%d,%d) — below is %s with no adjacent solid wall; place torches on full blocks/fences/walls or against a solid wall.", item, tx, ty, tz, below) .. findNearbyPlaceSupport("torch")
      end
    elseif LANTERN_ITEMS[item] then
      local below = blocksApi.world_name(tx, ty - 1, tz)
      local above = blocksApi.world_name(tx, ty + 1, tz)
      if below ~= nil and above ~= nil
          and not isTorchTopSupport(below) and not isLanternCeilingSupport(above) then
        return false, string.format("rejected: cannot place %s at (%d,%d,%d) — neither below (%s) nor above (%s) can support a lantern; place on a solid block or hanging beneath a ceiling.", item, tx, ty, tz, below, above) .. findNearbyPlaceSupport("lantern")
      end
    end
  end
  return true, item, tx, ty, tz
end

local PLACEABLE_DECOR_EXACT = {
  lantern = true, soul_lantern = true, torch = true, soul_torch = true, campfire = true, soul_campfire = true,
  flower_pot = true, cobblestone = true, stone_bricks = true, stone = true, glass = true, glass_pane = true,
  bookshelf = true, hay_block = true, moss_block = true, moss_carpet = true, chain = true, bell = true,
  copper_block = true, cut_copper = true, glowstone = true, sea_lantern = true, ladder = true,
  iron_bars = true, scaffolding = true, poppy = true, dandelion = true, cornflower = true,
  azure_bluet = true, oxeye_daisy = true, lily_of_the_valley = true, pink_petals = true,
  azalea = true, flowering_azalea = true, painting = true, item_frame = true, glow_item_frame = true,
  rail = true, powered_rail = true
}

local PLACEABLE_DECOR_SUFFIXES = {
  "_planks", "_log", "_wood", "_stairs", "_slab", "_fence", "_fence_gate", "_wall",
  "_door", "_trapdoor", "_wool", "_carpet", "_banner", "_sign", "_hanging_sign",
  "_stained_glass", "_stained_glass_pane", "_terracotta", "_concrete", "_bricks", "_tulip"
}

local function hasPlaceableBlockInInventory(invTbl)
  if type(invTbl) ~= "table" then return false end
  for _, slot in ipairs(invTbl) do
    local item = type(slot) == "table" and type(slot.item) == "string" and slot.item:lower() or ""
    if item ~= "" and (slot.count or 0) > 0 then
      if PLACEABLE_DECOR_EXACT[item] then return true end
      for _, suf in ipairs(PLACEABLE_DECOR_SUFFIXES) do
        if #item > #suf and item:sub(-#suf) == suf then return true end
      end
    end
  end
  return false
end

carriedPlaceableSummary = function(invTbl)
  local tbl = type(invTbl) == "table" and invTbl or inventory
  if type(tbl) ~= "table" then return "" end
  local counts, order = {}, {}
  for _, slot in ipairs(tbl) do
    local item = type(slot) == "table" and type(slot.item) == "string" and slot.item:lower() or ""
    if item ~= "" and (slot.count or 0) > 0 then
      local placeable = PLACEABLE_DECOR_EXACT[item]
      if not placeable then
        for _, suf in ipairs(PLACEABLE_DECOR_SUFFIXES) do
          if #item > #suf and item:sub(-#suf) == suf then placeable = true; break end
        end
      end
      if placeable then
        if not counts[item] then order[#order + 1] = item end
        counts[item] = (counts[item] or 0) + slot.count
      end
    end
  end
  table.sort(order, function(a, b)
    if counts[a] ~= counts[b] then return counts[a] > counts[b] end
    return a < b
  end)
  local parts = {}
  for i = 1, math.min(8, #order) do
    parts[#parts + 1] = string.format("%s(%d)", order[i], counts[order[i]])
  end
  return table.concat(parts, ", ")
end

local PROTECTED_BREAK_EXTRA = {
  air = true, cave_air = true, void_air = true, water = true, lava = true,
  bedrock = true, barrier = true, command_block = true, chain_command_block = true,
  repeating_command_block = true, structure_block = true,
  torch = true, wall_torch = true, soul_torch = true, soul_wall_torch = true,
  redstone_torch = true, redstone_wall_torch = true, lantern = true, soul_lantern = true,
  campfire = true, soul_campfire = true, glowstone = true, sea_lantern = true,
  ladder = true, bookshelf = true, farmland = true, wheat = true, carrots = true,
  potatoes = true, beetroots = true, glass = true, glass_pane = true, tinted_glass = true,
  iron_bars = true, chain = true, stone_bricks = true, mossy_stone_bricks = true,
  cracked_stone_bricks = true, chiseled_stone_bricks = true, deepslate_bricks = true,
  deepslate_tiles = true, bricks = true, mud_bricks = true, nether_bricks = true,
  copper_block = true, cut_copper = true, exposed_copper = true, weathered_copper = true,
  oxidized_copper = true, flower_pot = true, painting = true, item_frame = true,
  glow_item_frame = true, rail = true, powered_rail = true, detector_rail = true, activator_rail = true
}

local PROTECTED_BREAK_SUFFIXES = {
  "_door", "_trapdoor", "_fence_gate", "_fence", "_wall", "_stairs", "_slab",
  "_planks", "_bricks", "_copper", "_banner", "_carpet", "_stained_glass", "_stained_glass_pane"
}

local function isProtectedBreakName(name)
  if type(name) ~= "string" or name == "" then return false end
  local low = name:lower():gsub("^minecraft:", "")
  if isProtectedBlockName(low) or PROTECTED_BREAK_EXTRA[low] then return true end
  for _, suf in ipairs(PROTECTED_BREAK_SUFFIXES) do
    if #low > #suf and low:sub(-#suf) == suf then return true end
  end
  return false
end

local function validateFreeBreakBlock(meX, meY, meZ, x, y, z, blocksApi, nearStructure)
  if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
    return false, "rejected: break_block requires exact target coordinates x, y, z."
  end
  local tx, ty, tz = math.floor(x), math.floor(y), math.floor(z)
  local mx, my, mz = math.floor(meX or 0), math.floor(meY or 64), math.floor(meZ or 0)
  if math.abs(tx - mx) > 24 or math.abs(tz - mz) > 24 or math.abs(ty - my) > 10 then
    return false, string.format("rejected: break_block target (%d,%d,%d) is too far (keep within 24 blocks X/Z and 10 blocks Y).", tx, ty, tz)
      .. coordSignHint(mx, my, mz, tx, ty, tz, 24, 10)
  end
  if blocksApi and type(blocksApi.world_name) == "function" then
    local existing = blocksApi.world_name(tx, ty, tz)
    local low = existing and tostring(existing):lower():gsub("^minecraft:", "") or ""
    if low == "air" or low == "cave_air" or low == "void_air" then
      return false, string.format("rejected: target (%d,%d,%d) is already %s — nothing to break; pick a solid block coordinate.", tx, ty, tz, low)
    end
    if existing and (isProtectedBreakName(existing)
        or (nearStructure and (existing == "cobblestone" or existing == "cobbled_deepslate"))) then
      return false, string.format("rejected: cannot break protected block %s at (%d,%d,%d).", existing, tx, ty, tz)
    end
  end
  return true, tx, ty, tz
end

local function validateFreeDropItem(rawItem, rawCount, botApi, maxCount)
  local item = tostring(rawItem or ""):match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
  if item == "" or not item:match("^[a-z0-9_]+$") then
    return false, "rejected: drop_item requires an exact Minecraft item ID in name."
  end
  local qty = tonumber(rawCount) or 1
  if qty <= 0 then qty = 1 end
  qty = math.min(maxCount or 64, math.floor(qty))
  if botApi and type(botApi.count) == "function" and botApi.count(item) <= 0 then
    return false, string.format("rejected: not carrying %s to drop.", item)
  end
  return true, item, qty
end

local HAZARDOUS_USE_ITEMS = {
  flint_and_steel = true, lava_bucket = true, fire_charge = true, tnt = true,
  tnt_minecart = true, end_crystal = true, respawn_anchor = true, water_bucket = true,
  powder_snow_bucket = true, pufferfish_bucket = true, splash_potion = true,
  lingering_potion = true, ender_pearl = true, chorus_fruit = true
}

local SAFE_INTERACT_EXACT = {
  lever = true, bell = true, note_block = true, campfire = true, soul_campfire = true,
  jukebox = true, composter = true, lectern = true, cauldron = true
}

local SAFE_USE_ITEMS = {
  hand = true, bone_meal = true, shears = true, brush = true,
  glow_ink_sac = true, ink_sac = true, honeycomb = true, name_tag = true
}

local function isHazardousUseItem(name)
  if type(name) ~= "string" then return false end
  local low = name:match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
  return HAZARDOUS_USE_ITEMS[low] == true
end

local function isSafeInteractBlock(name)
  if type(name) ~= "string" or name == "" then return false end
  local low = name:match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
  if SAFE_INTERACT_EXACT[low] then return true end
  return low:sub(-7) == "_button" or low:sub(-5) == "_door" or
    low:sub(-11) == "_fence_gate" or low:sub(-9) == "_trapdoor"
end

local function validateFreeUseHeld(meX, meY, meZ, rawItem, x, y, z, blocksApi, botApi)
  local item = tostring(rawItem or ""):match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
  if item == "" then item = "hand" end
  if isHazardousUseItem(item) then
    return false, string.format("rejected: use_held refused hazardous item %s.", item)
  end
  if not item:match("^[a-z0-9_]+$") or (not SAFE_USE_ITEMS[item] and item:sub(-4) ~= "_dye") then
    return false, string.format("rejected: use_held only supports safe items (bone_meal, shears, brush, dye, honeycomb, glow_ink_sac, or bare hand), not %s.", item)
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
    return false, "rejected: use_held requires exact target coordinates x, y, z."
  end
  local tx, ty, tz = math.floor(x), math.floor(y), math.floor(z)
  local mx, my, mz = math.floor(meX or 0), math.floor(meY or 64), math.floor(meZ or 0)
  if item ~= "hand" and botApi and type(botApi.count) == "function" and (botApi.count(item) or 0) <= 0 then
    return false, string.format("rejected: not carrying %s to use at (%d,%d,%d).", item, tx, ty, tz)
  end
  if math.abs(tx - mx) > 24 or math.abs(tz - mz) > 24 or math.abs(ty - my) > 10 then
    return false, string.format("rejected: use_held target (%d,%d,%d) is too far (keep within 24 blocks X/Z and 10 blocks Y).", tx, ty, tz)
      .. coordSignHint(mx, my, mz, tx, ty, tz, 24, 10)
  end
  if item == "hand" and blocksApi and type(blocksApi.world_name) == "function" then
    local existing = blocksApi.world_name(tx, ty, tz)
    if existing and not isSafeInteractBlock(existing) then
      return false, string.format("rejected: %s at (%d,%d,%d) is not a safe interactive block (lever, button, door, gate, trapdoor, bell, note_block, campfire).", existing, tx, ty, tz)
    end
  end
  return true, item, tx, ty, tz
end

local function canOfferUseHeld(invTbl, nearHome)
  if nearHome then return true end
  if type(invTbl) ~= "table" then return false end
  for _, slot in ipairs(invTbl) do
    local item = type(slot) == "table" and type(slot.item) == "string" and slot.item:lower():gsub("^minecraft:", "") or ""
    if item ~= "" and (slot.count or 0) > 0 and (SAFE_USE_ITEMS[item] or item:sub(-4) == "_dye") then
      return true
    end
  end
  return false
end

local function canOfferPlaceSign(opts)
  opts = opts or {}
  if type(opts.botApi) ~= "table" or type(opts.botApi.place_sign) ~= "function" then return false end
  if opts.isNight and not opts.safeAtLitBase then return false end
  if ((opts.planks or 0) + (opts.logs or 0) * 4) >= 6 then return true end
  local inv = opts.inventory
  if type(inv) == "table" then
    for _, slot in ipairs(inv) do
      local item = type(slot) == "table" and type(slot.item) == "string" and slot.item:lower() or ""
      if item:sub(-5) == "_sign" and (slot.count or 0) > 0 then return true end
    end
  end
  local stock = opts.stock
  if type(stock) == "table" then
    for k, v in pairs(stock) do
      if type(k) == "string" and k:sub(-5) == "_sign" and (tonumber(v) or 0) > 0 then return true end
    end
  end
  return false
end

local function validateIdlePlaceSign(meX, meY, meZ, args, blocksApi, botApi, cfg, tickNow)
  args = args or {}
  if type(botApi) ~= "table" or type(botApi.place_sign) ~= "function" then
    return false, "rejected: place_sign API is unavailable right now."
  end
  -- #245: scan horizontal and diagonal cells (dy in {-1,0,1}) for a dry open cell
  -- with solid support below, so signs over oak_sign at Y-1 get a usable hint.
  local function findNearbySignCell(cx, cy, cz)
    for _, d in ipairs({ {1,0,0}, {-1,0,0}, {0,0,1}, {0,0,-1},
        {1,-1,0}, {-1,-1,0}, {0,-1,1}, {0,-1,-1},
        {1,1,0}, {-1,1,0}, {0,1,1}, {0,1,-1},
        {2,0,0}, {-2,0,0}, {0,0,2}, {0,0,-2},
        {3,0,0}, {-3,0,0}, {0,0,3}, {0,0,-3} }) do
      local nx, ny, nz = cx + d[1], cy + d[2], cz + d[3]
      if isDryOpenCell(blocksApi.world_name(nx, ny, nz))
          and isTorchTopSupport(blocksApi.world_name(nx, ny - 1, nz))
          and not (cfg and blockedUnreachableTarget(cfg, nx, ny, nz, tickNow)) then
        return string.format(" Open supported cell nearby: (%d,%d,%d).", nx, ny, nz)
      end
    end
    return ""
  end
  local sx = math.floor(tonumber(args.x) or math.floor(meX or 0))
  local sy = math.floor(tonumber(args.y) or math.floor(meY or 64))
  local sz = math.floor(tonumber(args.z) or math.floor(meZ or 0))
  local mx, my, mz = math.floor(meX or 0), math.floor(meY or 64), math.floor(meZ or 0)
  local dx, dz = sx - mx, sz - mz
  if dx * dx + dz * dz > 16 * 16 then
    return false, string.format("rejected: place_sign target (%d,%d,%d) is more than 16 blocks away; pick a nearby spot.", sx, sy, sz)
      .. coordSignHint(mx, my, mz, sx, sy, sz, 16)
  end
  if blocksApi and type(blocksApi.world_name) == "function" then
    local existing = blocksApi.world_name(sx, sy, sz)
    if existing and isProtectedBlockName(existing) then
      local signHint = (existing:sub(-5) == "_sign" or existing:sub(-13) == "_hanging_sign")
        and (" A sign already exists there; pick a different open cell or choose another task."
          .. findNearbySignCell(sx, sy, sz))
        or " Pick a different open air cell instead of overwriting protected blocks."
      return false, string.format("rejected: cannot replace protected block %s at (%d,%d,%d).", existing, sx, sy, sz) .. signHint
    end
    if existing and existing ~= "air" and existing ~= "cave_air"
        and existing ~= "snow" and existing ~= "snow_layer" then
      local reject = string.format("rejected: target (%d,%d,%d) is occupied by %s; pick an open cell.", sx, sy, sz, existing)
      local fallbackHint = ""
      for _, d in ipairs({ {0,1,0}, {1,0,0}, {-1,0,0}, {0,0,1}, {0,0,-1}, {0,2,0} }) do
        local nx, ny, nz = sx + d[1], sy + d[2], sz + d[3]
        local neighbor = blocksApi.world_name(nx, ny, nz)
        if isDryOpenCell(neighbor) then
          if fallbackHint == "" then
            fallbackHint = string.format(" Open adjacent cell: (%d,%d,%d).", nx, ny, nz)
          end
          local nbBelow = blocksApi.world_name(nx, ny - 1, nz)
          if nbBelow == nil or isTorchTopSupport(nbBelow) then
            reject = reject .. string.format(" Open adjacent cell: (%d,%d,%d).", nx, ny, nz)
            fallbackHint = nil
            break
          end
        end
      end
      if fallbackHint then
        reject = reject .. fallbackHint
      end
      return false, reject
    end
    -- #220: signs need solid ground support; refuse cells floating over air/non-support.
    local below = blocksApi.world_name(sx, sy - 1, sz)
    if below ~= nil and not isTorchTopSupport(below) then
      local groundHint = ""
      if below == "air" or below == "cave_air" then
        for dy = 2, 8 do
          local gb = blocksApi.world_name(sx, sy - dy, sz)
          if gb ~= nil and isTorchTopSupport(gb) then
            local ga = blocksApi.world_name(sx, sy - dy + 1, sz)
            -- #231: dry open cells (grass, snow, ...) count as standable ground.
            if isDryOpenCell(ga) then
              if not (cfg and blockedUnreachableTarget(cfg, sx, sy - dy + 1, sz, tickNow)) then
                groundHint = string.format(" Solid ground below is %s at (%d,%d,%d); try (%d,%d,%d).",
                  gb, sx, sy - dy, sz, sx, sy - dy + 1, sz)
              else
                groundHint = findNearbySignCell(sx, sy - dy + 1, sz)
              end
              break
            end
          end
        end
        if groundHint == "" then
          groundHint = string.format(" You are at (%d,%d,%d); pick solid ground near Y=%d.", mx, my, mz, my)
        end
      elseif below ~= "air" and below ~= "cave_air" then
        -- #225/#245: e.g. wall_torch or oak_sign below; suggest a nearby dry open
        -- cell with solid support, scanning dy in {-1,0,1}.
        groundHint = findNearbySignCell(sx, sy, sz)
      end
      return false, string.format("rejected: cannot place sign at (%d,%d,%d) over %s; pick an open cell resting on solid ground.", sx, sy, sz, below) .. groundHint
    end
  end
  local raw = tostring(args.name or args.code or ""):gsub("^[|%s]+", ""):gsub("[|%s]+$", "")
  if raw == "" then
    return false, "rejected: place_sign requires 1-4 short plaque lines in name (separate with '|')."
  end
  local lowRaw = raw:lower():gsub("^minecraft:", "")
  if lowRaw == "hand" or lowRaw == "none" or lowRaw == "null" or lowRaw == "air"
      or lowRaw == "sign" or lowRaw == "plaque" or lowRaw == "text"
      or lowRaw:sub(-5) == "_sign" or lowRaw:sub(-13) == "_hanging_sign" then
    return false, string.format("rejected: place_sign name cannot be a placeholder ('%s'); write 1-4 short real plaque lines (e.g. 'Harbor Pier|Est. Day 5').", raw)
  end
  local lines, count = {}, 0
  for part in (raw .. "|"):gmatch("([^|]*)|") do
    local line = part:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 15)
    if line ~= "" and count < 4 then
      count = count + 1
      lines[count] = line
    end
  end
  if count == 0 then
    return false, "rejected: place_sign plaque lines are empty; give 1-4 short lines (<= 15 chars each)."
  end
  while count < 4 do count = count + 1; lines[count] = "" end
  return true, sx, sy, sz, lines[1], lines[2], lines[3], lines[4]
end

-- #213: forward declaration so dispatchIdlePlaceSign can prune occupied place cells.
local pruneOccupiedPlaceCells

-- #283: forward declaration so replaceFarWalkHintAtNight can reuse nightWalkGuard's
-- dawn message without mutating the real cfg (it gets a shallow { home = cfg.home } copy).
local nightWalkGuard

-- #283: at dusk/night, replace an out-of-leash "Walk closer first" hint with the dawn
-- guard message so the bot is not sent on a walk nightWalkGuard would refuse. Returns the
-- original message unchanged when it is daytime, the hint is absent, the target is within
-- the night leash, or nightWalkGuard has no dawn message to offer.
local function replaceFarWalkHintAtNight(msg, me, tx, ty, tz, cfg, tickNow, duskOrStorm)
  local duskOrNight = duskOrStorm or (type(me) == "table" and (me.canSleepNow or me.isThundering) and not me.nonOverworld)
  if not duskOrNight or type(msg) ~= "string" then return msg end
  local idx = msg:find(" Walk closer first", 1, true)
  if not idx or type(tx) ~= "number" or type(tz) ~= "number" then return msg end
  local dawn = nightWalkGuard(me and me.x, me and me.z, tx, tonumber(ty) or (me and me.y) or 64, tz, { home = cfg and cfg.home }, tickNow, true)
  if not dawn then return msg end
  -- #292: strip the trailing ", or walk_to closer first." so the dawn guard does not
  -- inherit a stale walk-to suggestion before "Wait for dawn...".
  local prefix = msg:sub(1, idx - 1):gsub(", or walk_to closer first%.$", ".")
  return prefix .. " " .. dawn
end

-- #294: repeated ascii no-flat-spot build_design failures back off build_design itself.
local function recordNoFlatSpotFailure(cfg, building, tickNow, saveIdleCfg)
  if type(cfg) ~= "table" then return false end
  if not tostring(building):find("^ascii:") then return false end
  local nf = cfg.noFlatSpotFails
  if nf and (tickNow or 0) - (nf.lastTick or 0) <= 2400 then
    nf.count = (nf.count or 0) + 1
  else
    nf = { count = 1, lastTick = tickNow or 0 }
    cfg.noFlatSpotFails = nf
  end
  nf.lastTick = tickNow or 0
  if nf.count >= 2 then
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.build_design = math.max(cfg.failedUntil.build_design or 0, (tickNow or 0) + 600)
  end
  if type(saveIdleCfg) == "function" then saveIdleCfg(cfg) end
  return nf.count >= 2
end

-- #211: place_sign idle dispatch that also refuses recently unreachable targets.
local function dispatchIdlePlaceSign(me, args, blocksApi, botApi, cfg, tickNow, saveIdleCfg, logFn, isDuskOrNight)
  local okS, a, b, c, d, e, f, g =
    validateIdlePlaceSign(me.x, me.y, me.z, args, blocksApi, botApi, cfg, tickNow)
  if not okS then
    -- #283: at dusk/night, swap an out-of-leash Walk-closer hint for the dawn guard.
    a = replaceFarWalkHintAtNight(a, me, tonumber(args and args.x), tonumber(args and args.y), tonumber(args and args.z), cfg, tickNow, isDuskOrNight)
    -- #213: repeated occupied place_sign cells back off place_sign and record the cell.
    if a and tostring(a):find("is occupied by", 1, true) and args and args.x and args.y and args.z then
      pruneOccupiedPlaceCells(cfg, tickNow)
      local occKey = string.format("%d,%d,%d", math.floor(args.x), math.floor(args.y), math.floor(args.z))
      local prevOcc = cfg.occupiedPlaceCells and cfg.occupiedPlaceCells[occKey] or nil
      if prevOcc and (tickNow or 0) < (prevOcc.untilTick or 0) then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.place_sign = math.max(cfg.failedUntil.place_sign or 0, (tickNow or 0) + 400)
      end
      cfg.occupiedPlaceCells[occKey] = {
        untilTick = (tickNow or 0) + 2400,
        block = tostring(a):match("is occupied by ([%w_]+)") or "block"
      }
    end
    -- #292/#294: repeated far-range or placeholder place_sign rejections back off place_sign itself.
    if a and (tostring(a):find("is more than 16 blocks away", 1, true)
        or tostring(a):find("cannot be a placeholder", 1, true)) then
      local ff = cfg.farSignFails
      if ff and (tickNow or 0) - (ff.lastTick or 0) <= 2400 then
        ff.count = (ff.count or 0) + 1
      else
        ff = { count = 1, lastTick = tickNow or 0 }
        cfg.farSignFails = ff
      end
      ff.lastTick = tickNow or 0
      if ff.count >= 2 then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.place_sign = math.max(cfg.failedUntil.place_sign or 0, (tickNow or 0) + 600)
      end
    end
    cfg.lastFailure = a
    saveIdleCfg(cfg)
    logFn("idle: " .. tostring(a))
    return false
  end
  local blk = blockedUnreachableTarget(cfg, a, b, c, tickNow)
  if blk then
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.place_sign = math.max(cfg.failedUntil.place_sign or 0, (tickNow or 0) + 400)
    cfg.lastFailure = blk
    saveIdleCfg(cfg)
    logFn("idle: " .. blk)
    return false
  end
  cfg.farSignFails = nil -- #292: clear far-sign backoff once a placement passes.
  botApi.place_sign(a, b, c, d, e, f, g)
  return true
end

local function canOfferBuildRoad(opts)
  opts = opts or {}
  if opts.isNight then return false end
  if opts.nonOverworld then return false end
  if type(opts.botApi) ~= "table" or type(opts.botApi.build_road) ~= "function" then return false end
  -- #202: road_review.nim aborts on unpaved tiles without a CARRIED shovel,
  -- so require one; chest stock and slabs no longer count as paving.
  if type(opts.inventory) == "table" then
    local hasShovel = false
    for _, slot in ipairs(opts.inventory) do
      local item = type(slot) == "table" and type(slot.item) == "string" and slot.item:lower() or ""
      if item:sub(-7) == "_shovel" and (slot.count or 0) > 0 then
        hasShovel = true
        break
      end
    end
    if not hasShovel then return false end
  end
  if ((opts.cobbleTotal or 0) + (opts.stoneBricksTotal or 0)) >= 12 then return true end
  return (opts.planks or 0) >= 16
end

local function validateIdleBuildRoad(meX, meZ, args)
  args = args or {}
  local x1, z1 = math.floor(meX or 0), math.floor(meZ or 0)
  local x2 = math.floor(tonumber(args.x) or x1)
  local z2 = math.floor(tonumber(args.z) or z1)
  local dx, dz = x2 - x1, z2 - z1
  local dist = math.sqrt(dx * dx + dz * dz)
  if dist < 4 then
    return false, string.format("rejected: build_road destination (%d,%d) is under 4 blocks from your position (%d,%d); pick a target 4-32 blocks away.", x2, z2, x1, z1)
  end
  if dist > 32 then
    x2 = x1 + math.floor(dx * 32 / dist + 0.5)
    z2 = z1 + math.floor(dz * 32 / dist + 0.5)
  end
  return true, x1, z1, x2, z2
end

local function nextPostTaskActivityTick(tickNow, quietDelayTicks, lastHumanChatTick, cfg, ok, finishedChoice, health, hasThreat)
  if not ok or finishedChoice == "rest" then return tickNow end
  if (health or 20) < 16 or hasThreat then return tickNow end
  if tickNow - (lastHumanChatTick or -9999) < 1200 then return tickNow end
  local waitTicks = math.max(10, quietDelayTicks or 1200)
  local hasPlan = type(cfg) == "table" and type(cfg.selfPlan) == "string" and cfg.selfPlan ~= ""
  local turnaround = hasPlan and 40 or 80
  if waitTicks <= turnaround then return tickNow end
  return tickNow - (waitTicks - turnaround)
end

pruneOccupiedPlaceCells = function(cfg, tickNow)
  if type(cfg.occupiedPlaceCells) ~= "table" then cfg.occupiedPlaceCells = {}; return end
  local count = 0
  for k, v in pairs(cfg.occupiedPlaceCells) do
    if type(v) ~= "table" or tickNow >= (v.untilTick or 0) then
      cfg.occupiedPlaceCells[k] = nil
    else
      count = count + 1
    end
  end
  while count > 24 do
    local oldestK, oldestT = nil, math.huge
    for k, v in pairs(cfg.occupiedPlaceCells) do
      if (v.untilTick or 0) < oldestT then oldestK, oldestT = k, (v.untilTick or 0) end
    end
    if not oldestK then break end
    cfg.occupiedPlaceCells[oldestK] = nil
    count = count - 1
  end
end

local function recordOccupiedPlaceCell(cfg, x, y, z, blk, tickNow)
  pruneOccupiedPlaceCells(cfg, tickNow)
  cfg.occupiedPlaceCells[string.format("%d,%d,%d", x, y, z)] = {
    block = tostring(blk or "solid"),
    untilTick = tickNow + 6000
  }
end

local function dispatchIdleDesignOrFree(choice, args, cfg, me, blocksApi, botApi, tickNow, saveIdleCfg, logFn, duskOrStorm)
  if choice == "place_block" then
    if type(botApi.place_block) ~= "function" then
      cfg.lastFailure = "rejected: place_block API is unavailable right now."
      saveIdleCfg(cfg); return true, false
    end
    if type(args.x) == "number" and type(args.y) == "number" and type(args.z) == "number" then
      local ctx_, cty, ctz = math.floor(args.x), math.floor(args.y), math.floor(args.z)
      local preBlk = blockedUnreachableTarget(cfg, ctx_, cty, ctz, tickNow)
      if preBlk then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 400)
        cfg.lastFailure = preBlk; saveIdleCfg(cfg); logFn("idle: " .. preBlk); return true, false
      end
      local obsPre = blocksApi and type(blocksApi.world_name) == "function" and blocksApi.world_name(ctx_, cty, ctz) or nil
      if obsPre == nil and type(cfg.occupiedPlaceCells) == "table" then
        local occEntry = cfg.occupiedPlaceCells[string.format("%d,%d,%d", ctx_, cty, ctz)]
        if type(occEntry) == "table" and tickNow < (occEntry.untilTick or 0) then
          local itemLow = tostring(args.name or ""):match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
          local hintMode = LANTERN_ITEMS[itemLow] and "lantern" or (TORCH_ITEMS[itemLow] and "torch" or "solid")
          local nearHint = findNearbyPlaceSupportAt(ctx_, cty, ctz, hintMode, blocksApi, cfg, tickNow, me.x, me.y, me.z)
          if nearHint == "" then nearHint = " Walk closer to survey open cells nearby before placing." end
          occEntry.hits = (occEntry.hits or 0) + 1
          if occEntry.hits >= 2 then
            cfg.failedUntil = cfg.failedUntil or {}
            cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 400)
          end
          cfg.lastFailure = string.format("rejected: target (%d,%d,%d) was already occupied/placed as %s; pick a different open cell (check Y coordinate).",
            ctx_, cty, ctz, tostring(occEntry.block or "solid")) .. nearHint
          saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
        end
      end
    end
    local okP, itemOrErr, px, py, pz = validateFreePlaceBlock(me.x, me.y, me.z, args.name, args.x, args.y, args.z, blocksApi, botApi)
    if not okP then
      local occBlk = tostring(itemOrErr or ""):match("is already occupied by ([%w_]+);")
      if occBlk and type(args.x) == "number" and type(args.y) == "number" and type(args.z) == "number" then
        local occKeyObs = string.format("%d,%d,%d", math.floor(args.x), math.floor(args.y), math.floor(args.z))
        local prevOcc = type(cfg.occupiedPlaceCells) == "table" and cfg.occupiedPlaceCells[occKeyObs] or nil
        if type(prevOcc) == "table" and (tickNow or 0) < (prevOcc.untilTick or 0) then
          cfg.failedUntil = cfg.failedUntil or {}
          cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 400)
        end
        recordOccupiedPlaceCell(cfg, math.floor(args.x), math.floor(args.y), math.floor(args.z), occBlk, tickNow)
      end
      itemOrErr = replaceFarWalkHintAtNight(itemOrErr, me, args.x, args.y, args.z, cfg, tickNow, duskOrStorm)
      cfg.lastFailure = itemOrErr; saveIdleCfg(cfg); logFn("idle: " .. itemOrErr); return true, false
    end
    local blk = blockedUnreachableTarget(cfg, px, py, pz, tickNow)
    if blk then
      cfg.failedUntil = cfg.failedUntil or {}
      cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 400)
      cfg.lastFailure = blk
      saveIdleCfg(cfg)
      logFn("idle: " .. blk)
      return true, false
    end
    pruneOccupiedPlaceCells(cfg, tickNow)
    local occKey = string.format("%d,%d,%d", px, py, pz)
    local obs = blocksApi and type(blocksApi.world_name) == "function" and blocksApi.world_name(px, py, pz) or nil
    if obs ~= nil then
      cfg.occupiedPlaceCells[occKey] = nil
    elseif cfg.occupiedPlaceCells[occKey] then
      local occEntry2 = cfg.occupiedPlaceCells[occKey]
      local itemLow2 = tostring(args.name or ""):match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
      local hintMode2 = LANTERN_ITEMS[itemLow2] and "lantern" or (TORCH_ITEMS[itemLow2] and "torch" or "solid")
      local nearHint2 = findNearbyPlaceSupportAt(px, py, pz, hintMode2, blocksApi, cfg, tickNow, me.x, me.y, me.z)
      if nearHint2 == "" then nearHint2 = " Walk closer to survey open cells nearby before placing." end
      occEntry2.hits = (occEntry2.hits or 0) + 1
      if occEntry2.hits >= 2 then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.place_block = math.max(cfg.failedUntil.place_block or 0, (tickNow or 0) + 400)
      end
      cfg.lastFailure = string.format("rejected: target (%d,%d,%d) was already occupied/placed as %s; pick a different open cell (check Y coordinate).",
        px, py, pz, tostring(occEntry2.block or "solid")) .. nearHint2
      saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
    end
    local pOk, pErr = botApi.place_block(px, py, pz, itemOrErr)
    if pOk == false then
      cfg.lastFailure = "rejected: " .. tostring(pErr or "placement blocked")
      saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
    end
    recordOccupiedPlaceCell(cfg, px, py, pz, itemOrErr, tickNow)
    saveIdleCfg(cfg)
    return true, true
  elseif choice == "break_block" then
    if type(botApi.mine_block) ~= "function" then
      cfg.lastFailure = "rejected: break_block API is unavailable right now."
      saveIdleCfg(cfg); return true, false
    end
    local okB, bxOrErr, by, bz = validateFreeBreakBlock(me.x, me.y, me.z, args.x, args.y, args.z, blocksApi, me.nearStructure)
    if not okB then
      if tostring(bxOrErr or ""):find("cannot break protected block", 1, true) then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.break_block = math.max(cfg.failedUntil.break_block or 0, (tickNow or 0) + 400)
      end
      cfg.lastFailure = bxOrErr; saveIdleCfg(cfg); logFn("idle: " .. bxOrErr); return true, false
    end
    local mOk, mErr = botApi.mine_block(bxOrErr, by, bz, true)
    if mOk == false then
      cfg.lastFailure = "rejected: " .. tostring(mErr or "protected block")
      saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
    end
    if type(cfg.occupiedPlaceCells) == "table" then
      cfg.occupiedPlaceCells[string.format("%d,%d,%d", bxOrErr, by, bz)] = nil
      saveIdleCfg(cfg)
    end
    return true, true
  elseif choice == "drop_item" then
    if type(botApi.drop_item) ~= "function" then
      cfg.lastFailure = "rejected: drop_item API is unavailable right now."
      saveIdleCfg(cfg); return true, false
    end
    local dropKey = tostring(args.name or ""):match("^%s*(.-)%s*$"):lower():gsub("^minecraft:", "")
    local maxDrop = (dropKey == "wheat_seeds" or dropKey == "beetroot_seeds" or dropKey == "rotten_flesh") and 64 or 16
    local okD, itemOrErr, qty = validateFreeDropItem(args.name, args.count, botApi, maxDrop)
    if not okD then
      cfg.lastFailure = itemOrErr; saveIdleCfg(cfg); logFn("idle: " .. itemOrErr); return true, false
    end
    local curCount = type(botApi.count) == "function" and (tonumber(botApi.count(itemOrErr)) or 0) or nil
    local lastTick = tonumber(cfg.lastDropTick) or -999999
    if cfg.lastDropItem == itemOrErr and (tickNow - lastTick) <= 600
        and curCount ~= nil and cfg.lastDropBefore ~= nil and curCount >= cfg.lastDropBefore then
      cfg.failedUntil = cfg.failedUntil or {}
      cfg.failedUntil.drop_item = math.max(cfg.failedUntil.drop_item or 0, tickNow + 1200)
      cfg.dropStreak = 0
      cfg.lastFailure = string.format(
        "rejected: dropped %s was picked right back up (still carrying %d); walk away before dropping, craft surplus, or build a storage annex instead.",
        itemOrErr, curCount)
      saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
    end
    local streak = ((tickNow - lastTick) <= 600) and ((tonumber(cfg.dropStreak) or 0) + 1) or 1
    cfg.dropStreak = streak
    cfg.lastDropTick = tickNow
    cfg.lastDropItem = itemOrErr
    cfg.lastDropBefore = curCount
    if streak >= 3 then
      cfg.failedUntil = cfg.failedUntil or {}
      cfg.failedUntil.drop_item = math.max(cfg.failedUntil.drop_item or 0, tickNow + 1200)
    end
    saveIdleCfg(cfg)
    botApi.drop_item(itemOrErr, qty)
    return true, true
  elseif choice == "use_held" then
    if type(botApi.use_item_at) ~= "function" then
      cfg.lastFailure = "rejected: use_held API is unavailable right now."
      saveIdleCfg(cfg); return true, false
    end
    local okU, itemOrErr, ux, uy, uz = validateFreeUseHeld(me.x, me.y, me.z, args.name, args.x, args.y, args.z, blocksApi, botApi)
    if not okU then
      itemOrErr = replaceFarWalkHintAtNight(itemOrErr, me, args.x, args.y, args.z, cfg, tickNow, duskOrStorm)
      cfg.lastFailure = itemOrErr; saveIdleCfg(cfg); logFn("idle: " .. itemOrErr); return true, false
    end
    local uOk, uErr = botApi.use_item_at(ux, uy, uz, itemOrErr, true)
    if uOk == false then
      cfg.lastFailure = "rejected: " .. tostring(uErr or "interaction blocked")
      saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
    end
    return true, true
  elseif choice == "build_design" then
    if type(botApi.build_ascii) ~= "function" then
      cfg.lastFailure = "rejected: build_design API is unavailable right now."
      saveIdleCfg(cfg); return true, false
    end
    local designObj, designErr = normalizeBuildDesign(args.design)
    if not designObj then
      local lastReject = cfg.lastDesignRejectTick or 0
      local streak = ((tickNow or 0) - lastReject <= 600) and ((tonumber(cfg.designRejectStreak) or 0) + 1) or 1
      cfg.designRejectStreak = streak
      cfg.lastDesignRejectTick = tickNow or 0
      if streak >= 3 then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.build_design = math.max(cfg.failedUntil.build_design or 0, (tickNow or 0) + 400)
        cfg.designRejectStreak = 0
        designErr = designErr .. " Repeated blueprint validation errors — take a non-build step (craft, gather, walk_to, or place_block) before retrying build_design."
      end
      cfg.lastFailure = designErr; saveIdleCfg(cfg); logFn("idle: " .. designErr); return true, false
    end
    cfg.designRejectStreak = 0
    local design = tostring(args.name or ""):match("^%s*(.-)%s*$"):lower():gsub(" ", "_"):gsub("^ascii:", "")
    if design == "" then
      cfg.lastFailure = "rejected: build_design requires a short lowercase design name alongside design { palette, layers }."
      saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
    end
    if tickNow < (cfg.failedUntil["design:" .. design] or 0) then
      -- #292: repeated supply-cooldown hits back off build_design itself.
      local df = cfg.designSupplyFails
      if df and (tickNow or 0) - (df.lastTick or 0) <= 2400 then
        df.count = (df.count or 0) + 1
      else
        df = { count = 1, lastTick = tickNow or 0 }
        cfg.designSupplyFails = df
      end
      df.lastTick = tickNow or 0
      cfg.lastFailure = string.format("Design ascii:%s recently lacked materials; try a smaller decorative build or alternate blocks currently in stock.", design)
      if df.count >= 2 then
        cfg.failedUntil = cfg.failedUntil or {}
        cfg.failedUntil.build_design = math.max(cfg.failedUntil.build_design or 0, (tickNow or 0) + 400)
        cfg.lastFailure = cfg.lastFailure .. " Switching off build_design briefly — craft/gather supplies or pick another task first."
      end
      saveIdleCfg(cfg); logFn("idle: waiting for supplies for ascii:" .. design); return true, false
    end
    cfg.designSupplyFails = nil -- #292: reset the supply-fail streak once the cooldown passes.
    pruneBlockedBuildSites(cfg)
    local useExplicit = (args.x and args.y and args.z) ~= nil
    if useExplicit then
      local x, y, z = math.floor(args.x), math.floor(args.y), math.floor(args.z)
      local siteKey = string.format("%d,%d,%d", x, y, z)
      local blocked = cfg.blockedBuildSites[siteKey]
        or cfg.blockedBuildSites[string.format("%d,%d,%d", x, y-1, z)]
        or cfg.blockedBuildSites[string.format("%d,%d,%d", x, y+1, z)]
      if not blocked then
        for _, entry in pairs(cfg.blockedBuildSites) do
          local near = math.abs(entry.y-y) <= 1
              and math.max(math.abs(entry.x-x), math.abs(entry.z-z)) <= 2
          if near and tickNow < (entry.untilTick or 0) then
            local rlow = tostring(entry.reason or ""):lower()
            if entry.wetDesign == "ascii:" .. design
                or rlow:find("unreachable", 1, true)
                or rlow:find("couldn't reach", 1, true) then
              blocked = entry; break
            end
            -- #236/#293: road/clearance, blocks-the-design, and completed-build blocks also catch a 1-block nudge.
            local cheb = math.max(math.abs(entry.x-x), math.abs(entry.z-z))
            if cheb <= 1 and ((rlow:find("keep ", 1, true) and rlow:find(" clear at ", 1, true))
                or rlow:find("blocks the design", 1, true)
                or rlow:find("too close to a completed build", 1, true)) then
              blocked = entry; break
            end
          end
        end
      end
      if blocked and tickNow < blocked.untilTick then
        blocked.rejectCount = (blocked.rejectCount or 0) + 1
        if blocked.rejectCount >= 2 then
          blocked.untilTick = math.max(blocked.untilTick or 0, tickNow + 9600)
          useExplicit = false
          cfg.lastDesignSite = nil
          saveIdleCfg(cfg)
          logFn("idle: falling back to automatic plot selection after repeated blocked site " .. siteKey)
        else
          cfg.lastFailure = string.format("Build site (%d,%d,%d) is blocked/occupied (%s); pick a different surveyed clear plot or omit x/y/z for automatic plot selection.",
            blocked.x, blocked.y, blocked.z, tostring(blocked.reason or "occupied"))
          saveIdleCfg(cfg)
          logFn("idle: rejected build_design at blocked site " .. siteKey)
          return true, false
        end
      else
        cfg.lastDesignSite = { x = x, y = y, z = z }
        saveIdleCfg(cfg)
      end
    else
      cfg.lastDesignSite = nil
    end
    -- #278: align with nightWalkGuard's duskOrNight window so dusk build_design is leashed too.
    if (me.canSleepNow or duskOrStorm == true or me.isThundering == true) and not me.nonOverworld and type(cfg.home) == "table" and cfg.home.x and cfg.home.z then
      local checkX, checkZ
      if useExplicit then
        checkX, checkZ = math.floor(args.x), math.floor(args.z)
      else
        checkX, checkZ = me.x or cfg.home.x, me.z or cfg.home.z
      end
      local dx, dz = checkX - cfg.home.x, checkZ - cfg.home.z
      if dx * dx + dz * dz > 22 * 22 then
        local hx, hy, hz = math.floor(cfg.home.x), math.floor(cfg.home.y or 64), math.floor(cfg.home.z)
        local base = string.format("Wait for dawn before building farther than 22 blocks from home (%d,%d,%d) (stay within X=%d..%d, Z=%d..%d or rest).", hx, hy, hz, hx - 15, hx + 15, hz - 15, hz + 15)
        -- #274: append sign-flip hint for explicit coordinates, or walk-home hint + backoff for auto-plot.
        if useExplicit then
          local signHint = coordSignHint(hx, hy, hz, math.floor(args.x), math.floor(args.y or hy), math.floor(args.z), 64):match(" Check %+/%- sign.*") or ""
          cfg.lastFailure = base .. signHint
          -- #286: track repeated explicit out-of-leash rejections; back off build_design on the 2nd.
          if signHint == "" then
            local prevTick = tonumber(cfg.nightBuildFailTick) or -999999
            cfg.nightBuildFails = ((tickNow - prevTick) <= 2400) and ((tonumber(cfg.nightBuildFails) or 0) + 1) or 1
            cfg.nightBuildFailTick = tickNow
            if cfg.nightBuildFails >= 2 then
              cfg.failedUntil = cfg.failedUntil or {}
              cfg.failedUntil.build_design = math.max(cfg.failedUntil.build_design or 0, (tickNow or 0) + 600)
            end
          end
        else
          local mx, my, mz = math.floor(me.x or hx), math.floor(me.y or hy), math.floor(me.z or hz)
          local wx = math.max(mx - 48, math.min(mx + 48, hx))
          local wy = math.max(my - 12, math.min(my + 12, hy))
          local wz = math.max(mz - 48, math.min(mz + 48, hz))
          cfg.lastFailure = base .. string.format(" Walk home first: walk_to (%d,%d,%d).", wx, wy, wz)
          cfg.failedUntil = cfg.failedUntil or {}
          cfg.failedUntil.build_design = math.max(cfg.failedUntil.build_design or 0, (tickNow or 0) + 400)
        end
        saveIdleCfg(cfg); logFn("idle: " .. cfg.lastFailure); return true, false
      end
    end
    local ok, reason
    if useExplicit then
      ok, reason = botApi.build_ascii(args.name, designObj.palette, designObj.layers, args.x, args.y, args.z, true)
    else
      ok, reason = botApi.build_ascii(args.name, designObj.palette, designObj.layers, true)
    end
    if not ok then
      if useExplicit and isSiteBlockReason(reason) then
        recordBlockedBuildSite(cfg, args.x, args.y, args.z, reason, nil, saveIdleCfg)
      end
      cfg.lastFailure = reason; saveIdleCfg(cfg); return true, false
    end
    return true, true
  end
  return false, false
end

local function dispatchChatDesignOrFree(choice, args, busy, me, blocksApi, botApi, getIdleCfg, saveIdleCfg, sayFn)
  if choice == "place_block" then
    local wantItem = args.name or (args.items and args.items[1] and args.items[1].item)
    local okP, itemOrErr, px, py, pz = validateFreePlaceBlock(me.x, me.y, me.z, wantItem, args.x, args.y, args.z, blocksApi, botApi)
    if not okP then
      sayFn("Couldn't place that block: " .. tostring(itemOrErr):gsub("^rejected:%s*", ""))
      return true, false
    elseif busy then
      botApi.queue({ action = "place_block", x = px, y = py, z = pz, item = itemOrErr }, "place " .. itemOrErr:gsub("_", " "))
      sayFn("Queued placing " .. itemOrErr:gsub("_", " ") .. " right after this.")
      return true, false
    end
    local pOk, pErr = botApi.place_block(px, py, pz, itemOrErr)
    if pOk == false then
      sayFn("Couldn't place " .. itemOrErr:gsub("_", " ") .. ": " .. tostring(pErr or "placement blocked"))
      return true, false
    end
    sayFn("Placing " .. itemOrErr:gsub("_", " ") .. " at " .. tostring(px) .. ", " .. tostring(py) .. ", " .. tostring(pz) .. ".")
    return true, true
  elseif choice == "break_block" then
    local okB, bxOrErr, by, bz = validateFreeBreakBlock(me.x, me.y, me.z, args.x, args.y, args.z, blocksApi, me.nearStructure)
    if not okB then
      sayFn("I won't break that block: " .. tostring(bxOrErr):gsub("^rejected:%s*", ""))
      return true, false
    elseif busy then
      botApi.queue({ action = "break_block", x = bxOrErr, y = by, z = bz }, "break block")
      sayFn("Queued clearing that block right after this.")
      return true, false
    end
    local mOk, mErr = botApi.mine_block(bxOrErr, by, bz, true)
    if mOk == false then
      sayFn("I won't break that block: " .. tostring(mErr or "protected block"))
      return true, false
    end
    sayFn("Clearing the block at " .. tostring(bxOrErr) .. ", " .. tostring(by) .. ", " .. tostring(bz) .. ".")
    return true, true
  elseif choice == "drop_item" then
    local wantItem = args.name or (args.items and args.items[1] and args.items[1].item)
    local wantCount = args.count or (args.items and args.items[1] and args.items[1].count) or 1
    local okD, itemOrErr, qty = validateFreeDropItem(wantItem, wantCount, botApi, 64)
    if not okD then
      sayFn("Couldn't drop that item: " .. tostring(itemOrErr):gsub("^rejected:%s*", ""))
      return true, false
    elseif busy then
      botApi.queue({ action = "drop_item", item = itemOrErr, count = qty }, "drop " .. tostring(qty) .. " " .. itemOrErr:gsub("_", " "))
      sayFn("Queued tossing " .. tostring(qty) .. " " .. itemOrErr:gsub("_", " ") .. " right after this.")
      return true, false
    end
    botApi.drop_item(itemOrErr, qty)
    sayFn("Tossing " .. tostring(qty) .. " " .. itemOrErr:gsub("_", " ") .. " for you.")
    return true, true
  elseif choice == "use_held" then
    local wantItem = args.name or (args.items and args.items[1] and args.items[1].item) or "hand"
    local okU, itemOrErr, ux, uy, uz = validateFreeUseHeld(me.x, me.y, me.z, wantItem, args.x, args.y, args.z, blocksApi, botApi)
    if not okU then
      sayFn("I can't do that interaction: " .. tostring(itemOrErr):gsub("^rejected:%s*", ""))
      return true, false
    elseif busy then
      botApi.queue({ action = "use_held", x = ux, y = uy, z = uz, item = itemOrErr }, "interact at " .. tostring(ux) .. "," .. tostring(uy) .. "," .. tostring(uz))
      sayFn("Queued that interaction right after this.")
      return true, false
    end
    local uOk, uErr = botApi.use_item_at(ux, uy, uz, itemOrErr, true)
    if uOk == false then
      sayFn("I can't do that interaction: " .. tostring(uErr or "interaction blocked"))
      return true, false
    end
    sayFn(itemOrErr == "hand" and ("Interacting with the block at " .. tostring(ux) .. ", " .. tostring(uy) .. ", " .. tostring(uz) .. ".")
      or ("Using " .. itemOrErr:gsub("_", " ") .. " at " .. tostring(ux) .. ", " .. tostring(uy) .. ", " .. tostring(uz) .. "."))
    return true, true
  elseif choice == "build_design" then
    local designName = tostring(args.name or "custom_build")
    local label = designName:gsub("_", " ")
    local designObj, designErr = normalizeBuildDesign(args.design)
    if type(botApi.build_ascii) ~= "function" or not designObj then
      sayFn("Couldn't start " .. label .. ": " .. tostring(designErr or "invalid design"))
      return true, false
    elseif busy then
      local payload = { action = "build_ascii", name = designName, palette = designObj.palette, layers = designObj.layers }
      if args.x and args.y and args.z then payload.x, payload.y, payload.z = args.x, args.y, args.z end
      botApi.queue(payload, "build " .. label)
      sayFn("Added building " .. label .. " to my queue right after this.")
      return true, false
    end
    local ok, reason
    if args.x and args.y and args.z then
      ok, reason = botApi.build_ascii(designName, designObj.palette, designObj.layers, args.x, args.y, args.z, true)
    else
      ok, reason = botApi.build_ascii(designName, designObj.palette, designObj.layers, true)
    end
    if not ok then
      sayFn("Couldn't start " .. label .. ": " .. tostring(reason or "invalid design"))
      return true, false
    end
    local cfg = getIdleCfg()
    cfg.lastDesignSite = (args.x and args.y and args.z) and { x = math.floor(args.x), y = math.floor(args.y), z = math.floor(args.z) } or nil
    saveIdleCfg(cfg)
    sayFn("Starting on my " .. label .. " design now.")
    return true, true
  end
  return false, false
end

local function buildIdleStockAndCompleted(stock, botApi, msDone, cfg, counts, rodAvail, idleBuiltFn)
  local carriedLogs, carriedPlanks = botApi.count("*_log"), botApi.count("*_planks")
  local carriedBread, carriedWheat = botApi.count("bread"), botApi.count("wheat")
  local sharedBread, sharedWheat = stock.bread or 0, stock.wheat or 0
  local stoneTotal = botApi.count("stone") + (stock.stone or 0)
  local carriedSticks = botApi.count("stick") or 0
  local sticksTotal = carriedSticks + (stock.stick or 0)
  local stockParts = {
    string.format("logs=%d(hand=%d)", counts.logs, carriedLogs),
    string.format("planks=%d(hand=%d)", counts.planks, carriedPlanks),
    string.format("cobble=%d", counts.cobble),
    string.format("stone=%d", stoneTotal),
    string.format("stone_bricks=%d", counts.stoneBricks),
    string.format("iron=%d", counts.iron),
    string.format("coal=%d", counts.coal),
    string.format("torches=%d", counts.torches),
    string.format("bread=%d(shared=%d,hand=%d)", counts.bread, sharedBread, carriedBread),
    string.format("wheat=%d(shared=%d,hand=%d)", carriedWheat + sharedWheat, sharedWheat, carriedWheat)
  }
  if sticksTotal > 0 then
    table.insert(stockParts, 3, string.format("sticks=%d(hand=%d)", sticksTotal, carriedSticks))
  end
  if counts.rawIron > 0 then stockParts[#stockParts + 1] = string.format("raw_iron=%d", counts.rawIron) end
  if counts.copper > 0 or counts.rawCopper > 0 or counts.copperBlocks > 0
      or (not idleBuiltFn("pyramid")) or (not idleBuiltFn("monument")) then
    stockParts[#stockParts + 1] = string.format("copper_ingots=%d(raw_copper=%d,copper_blocks=%d)",
      counts.copper, counts.rawCopper, counts.copperBlocks)
  end
  if counts.diamond > 0 then stockParts[#stockParts + 1] = string.format("diamonds=%d", counts.diamond) end
  if counts.obsidian > 0 then stockParts[#stockParts + 1] = string.format("obsidian=%d", counts.obsidian) end
  if counts.gold > 0 or counts.rawGold > 0 then
    stockParts[#stockParts + 1] = string.format("gold=%d(raw_gold=%d)", counts.gold, counts.rawGold)
  end
  if counts.redstone > 0 then stockParts[#stockParts + 1] = string.format("redstone=%d", counts.redstone) end
  if counts.string > 0 then stockParts[#stockParts + 1] = string.format("string=%d", counts.string) end
  if counts.fish > 0 then stockParts[#stockParts + 1] = string.format("fish=%d", counts.fish) end
  if rodAvail == "yes" then stockParts[#stockParts + 1] = "fishing_rod=ready" end
  local completedSeen, completedAll = {}, {}
  for _, m in ipairs(msDone) do
    if not completedSeen[m] then completedSeen[m] = true; completedAll[#completedAll + 1] = m end
  end
  if type(cfg.completedProjects) == "table" then
    for _, cp in ipairs(cfg.completedProjects) do
      local cstr = tostring(cp)
      if cstr ~= "" and not completedSeen[cstr] then completedSeen[cstr] = true; completedAll[#completedAll + 1] = cstr end
    end
  end
  return stockParts, completedAll
end

local function storageOverflowHint(cfg, nowTick, inventory)
  if not (type(cfg) == "table" and type(cfg.failedUntil) == "table"
      and (cfg.failedUntil.storage_full or 0) > (nowTick or 0)) then return nil end
  if not (type(inventory) == "table" and #inventory >= 30) then return nil end
  local function isGear(item)
    return item:find("_sword$") or item:find("_axe$")
      or item:find("_pickaxe$") or item:find("_shovel$")
      or item:find("_hoe$") or item:find("_helmet$")
      or item:find("_chestplate$") or item:find("_leggings$")
      or item:find("_boots$") or item:find("_bed$")
      or item == "shield" or item == "torch" or item == "wall_torch"
      or item == "redstone_torch" or item == "water_bucket" or item == "crafting_table"
  end
  local counts = {}
  for _, slot in ipairs(inventory) do
    local item = type(slot) == "table" and type(slot.item) == "string" and slot.item:lower() or ""
    if item ~= "" and not isGear(item) then
      counts[item] = (counts[item] or 0) + (slot.count or 0)
    end
  end
  local ranked = {}
  for name, count in pairs(counts) do ranked[#ranked + 1] = { name = name, count = count } end
  table.sort(ranked, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.name < b.name
  end)
  local top = {}
  for i = 1, math.min(2, #ranked) do
    top[#top + 1] = string.format("%s x%d", ranked[i].name, ranked[i].count)
  end
  local topStr = table.concat(top, ", ")
  return string.format("shared storage is full (%d slots carried%s): build_design a small storage annex with chests, craft_item carried surplus into useful blocks/tools, or drop_item excess renewable clutter (paper/sugar_cane/wheat_seeds) to free slots",
    #inventory, topStr ~= "" and ("; top surplus: " .. topStr) or "")
end

-- #202: at dusk/night, refuse walk_to targets farther than 22 blocks from home
-- than the bot currently is; two failures within 2400 ticks back off walk_to.
nightWalkGuard = function(meX, meZ, tx, ty, tz, cfg, tickNow, duskOrNight)
  if not duskOrNight or type(cfg) ~= "table" or type(cfg.home) ~= "table"
      or not cfg.home.x or not cfg.home.z then return nil end
  local tdx, tdz = tx - cfg.home.x, tz - cfg.home.z
  local cdx, cdz = (meX or cfg.home.x) - cfg.home.x, (meZ or cfg.home.z) - cfg.home.z
  if (tdx * tdx + tdz * tdz) > 22 * 22 and (tdx * tdx + tdz * tdz) > (cdx * cdx + cdz * cdz) then
    local prevTick = tonumber(cfg.nightWalkFailTick) or -999999
    cfg.nightWalkFails = ((tickNow - prevTick) <= 2400) and ((tonumber(cfg.nightWalkFails) or 0) + 1) or 1
    cfg.nightWalkFailTick = tickNow
    if cfg.nightWalkFails >= 2 then
      cfg.failedUntil = cfg.failedUntil or {}
      cfg.failedUntil.walk_to = math.max(cfg.failedUntil.walk_to or 0, tickNow + 1200)
    end
    -- #215: keep the dawn prefix but add target distance and concrete safe home bounds.
    -- #229: ceil the distance so rejected targets always print >= 23 blocks away, and hint the
    -- inscribed safe square (15^2+15^2 <= 22^2) so every coordinate inside it is guaranteed to pass.
    local hx, hy, hz = math.floor(cfg.home.x), math.floor(cfg.home.y or 64), math.floor(cfg.home.z)
    local dist = math.ceil(math.sqrt(tdx * tdx + tdz * tdz))
    local base = string.format("Wait for dawn before walking farther than 22 blocks from home (%d,%d,%d) (target (%d,%d,%d) is %d blocks away; stay within X=%d..%d, Z=%d..%d or rest).",
      hx, hy, hz, math.floor(tx), math.floor(ty or hy), math.floor(tz), dist, hx - 15, hx + 15, hz - 15, hz + 15)
    -- #274: append sign-flip hint when the target looks like a mirrored coordinate.
    local signHint = coordSignHint(hx, hy, hz, math.floor(tx), math.floor(ty or hy), math.floor(tz), 64):match(" Check %+/%- sign.*") or ""
    return base .. signHint
  end
  return nil
end

-- #204: stockpile_resources is only worth offering when some stockpile is short.
local function canOfferStockpile(opts)
  opts = opts or {}
  if not opts.hasMineSign or opts.storageFull then return false end
  if (opts.iron or 0) < 32 or (opts.diamonds or 0) < 24 or (opts.coal or 0) < 24 or (opts.cobble or 0) < 64 then
    return true
  end
  return (not opts.holdWood) and (not opts.woodOnCooldown) and (opts.logs or 0) < 24 and (opts.planks or 0) < 48
end

-- #207: smelt_item is only worth offering when the bot has fuel and something to smelt.
local function canOfferSmelt(opts)
  opts = opts or {}
  local hasFuel = (opts.coal or 0) > 0 or (opts.logs or 0) > 0 or (opts.planks or 0) >= 2
  if not hasFuel then return false end
  local needsItem = (opts.rawIron or 0) >= 4 or (opts.rawCopper or 0) >= 4 or (opts.rawGold or 0) >= 4 or (opts.sand or 0) >= 4 or (opts.clayBall or 0) >= 4 or (opts.rawFood or 0) >= 2
  local needsCharcoal = (opts.coal or 0) < 48 and (opts.logs or 0) >= 2
  local needsStone = (opts.cobble or 0) > 0 and (opts.stone or 0) < 128
  return needsItem or needsCharcoal or needsStone
end

-- #208: auto-stash only on true inventory overflow, never while storage_full is active.
local function shouldAutoStashOverflow(cfg, nowTick, inventory)
  if type(cfg) ~= "table" or type(inventory) ~= "table" or #inventory < 34 then return false end
  if type(cfg.failedUntil) == "table" and (cfg.failedUntil.storage_full or 0) > (nowTick or 0) then return false end
  local upkeepBlocked = (type(cfg.failedUntil) == "table" and cfg.failedUntil.base_upkeep) or 0
  local upkeepLast = type(cfg.lastRun) == "table" and cfg.lastRun.base_upkeep or nil
  return (nowTick or 0) >= upkeepBlocked and (upkeepLast == nil or (nowTick or 0) - upkeepLast >= 1200)
end

-- #208: stockpile_resources dispatch extracted from policy.lua so the idle offer path stays thin.
local function dispatchIdleStockpile(args, cfg, botApi, tickNow, stock, holdWood, saveIdleCfg, dispatchIdleChoice)
  local want = tostring(args.name or ""):lower():gsub("%s+", "_")
  local cobbleTotal = botApi.count("cobblestone") + (stock.cobblestone or 0)
  local diamonds = botApi.count("diamond") + (stock.diamond or 0)
  local rawIron = botApi.count("raw_iron") + (stock.raw_iron or 0)
  local ironIngots = botApi.count("iron_ingot") + (stock.iron_ingot or 0)
  local coalTotal = botApi.count("coal") + (stock.coal or 0) + botApi.count("charcoal") + (stock.charcoal or 0)
  local logs, planks = totalLogsAndPlanks(stock)
  local hasIronPick = (botApi.count("iron_pickaxe") + botApi.count("diamond_pickaxe") + botApi.count("netherite_pickaxe")
    + (stock.iron_pickaxe or 0) + (stock.diamond_pickaxe or 0) + (stock.netherite_pickaxe or 0)) > 0
  local canMineDiamond = hasIronPick or ironIngots >= 3
  if want == "diamond" or want == "diamonds" then
    if canMineDiamond then
      botApi.mine_resource("diamond", 6)
    elseif rawIron >= 3 then
      botApi.smelt("iron_ingot", math.min(16, rawIron))
    else
      botApi.mine_resource("iron", 12)
    end
    return true, false
  elseif want == "iron" then
    if rawIron >= 6 then
      botApi.smelt("iron_ingot", math.min(16, rawIron))
    else
      botApi.mine_resource("iron", 12)
    end
    return true, false
  elseif want == "coal" or want == "charcoal" then
    botApi.mine_resource("coal", 16)
    return true, false
  elseif want == "cobblestone" or want == "stone" then
    botApi.mine_resource("cobblestone", math.max(8, math.min(32, tonumber(args.count) or 16)), true)
    return true, false
  elseif want == "wood" or want == "logs" then
    if holdWood then
      cfg.lastFailure = "Wait for dawn before chopping outdoor trees; choose an indoor craft, smelt, upkeep, or underground mining (iron/coal/cobblestone/diamond) task."
      saveIdleCfg(cfg)
      return false, false
    elseif tickNow < (cfg.failedUntil.harvest_trees or 0) then
      cfg.lastFailure = "No reachable natural trees found recently; walk toward woods or pick an ore/cobblestone/build task."
      saveIdleCfg(cfg)
      return false, false
    elseif logs >= 24 or planks >= 48 then
      cfg.lastFailure = string.format("Wood stockpile already stocked (logs=%d, planks=%d); pick iron, diamond, coal, cobblestone, or a build task.", logs, planks)
      saveIdleCfg(cfg)
      return false, false
    else
      return dispatchIdleChoice("harvest_trees", {count=6}), true
    end
  elseif rawIron >= 6 and ironIngots < 32 then
    botApi.smelt("iron_ingot", math.min(16, rawIron))
    return true, false
  elseif canMineDiamond and (ironIngots + rawIron) >= 10 and diamonds < 16 then
    -- Don't hoard 48 iron forever before ever touching diamonds: once we have an iron pickaxe (or ingots
    -- to craft one) and solid iron reserves, push straight into the Diamond Age!
    botApi.mine_resource("diamond", 6)
    return true, false
  elseif (ironIngots + rawIron) < 32 then
    botApi.mine_resource("iron", 12)
    return true, false
  elseif diamonds < 24 then
    if canMineDiamond then
      botApi.mine_resource("diamond", 6)
    elseif rawIron >= 3 then
      botApi.smelt("iron_ingot", math.min(16, rawIron))
    else
      botApi.mine_resource("iron", 12)
    end
    return true, false
  elseif coalTotal < 24 then
    botApi.mine_resource("coal", 16)
    return true, false
  elseif logs < 24 and planks < 48 and tickNow >= (cfg.failedUntil.harvest_trees or 0) and not holdWood then
    return dispatchIdleChoice("harvest_trees", {count=6}), true
  elseif cobbleTotal < 64 then
    botApi.mine_resource("cobblestone", 16, true)
    return true, false
  else
    cfg.lastFailure = "Ore, coal, wood, and cobblestone stockpiles are already full; pick a building, crafting, or exploration task."
    saveIdleCfg(cfg)
    return false, false
  end
end

-- #210: normalize a requested smelt input/output name to the furnace output item,
-- matching native/bot/smelting.nim normalizeSmeltTarget.
local smeltInputMap = {
  iron = "iron_ingot", iron_ingots = "iron_ingot", raw_iron = "iron_ingot",
  iron_ore = "iron_ingot", deepslate_iron_ore = "iron_ingot",
  gold = "gold_ingot", gold_ingots = "gold_ingot", raw_gold = "gold_ingot",
  gold_ore = "gold_ingot", deepslate_gold_ore = "gold_ingot",
  copper = "copper_ingot", copper_ingots = "copper_ingot", raw_copper = "copper_ingot",
  copper_ore = "copper_ingot", deepslate_copper_ore = "copper_ingot",
  sand = "glass", red_sand = "glass",
  cobblestone = "stone", cobble = "stone",
  clay_ball = "brick", bricks = "brick",
  netherrack = "nether_brick",
  steak = "cooked_beef", beef = "cooked_beef", raw_beef = "cooked_beef",
  pork = "cooked_porkchop", porkchop = "cooked_porkchop", raw_porkchop = "cooked_porkchop",
  chicken = "cooked_chicken", raw_chicken = "cooked_chicken",
  mutton = "cooked_mutton", raw_mutton = "cooked_mutton",
  cod = "cooked_cod", raw_cod = "cooked_cod",
  salmon = "cooked_salmon", raw_salmon = "cooked_salmon",
  rabbit = "cooked_rabbit", raw_rabbit = "cooked_rabbit",
  potato = "baked_potato", potatoes = "baked_potato",
  kelp = "dried_kelp",
  cactus = "green_dye",
  wet_sponge = "sponge",
  ancient_debris = "netherite_scrap", scrap = "netherite_scrap",
  log = "charcoal", logs = "charcoal", wood = "charcoal"
}

local function normalizeSmeltItem(raw)
  local s = tostring(raw or ""):lower():gsub("^%s*(.-)%s*$", "%1")
  s = s:gsub("^minecraft:", ""):gsub("%s+", "_")
  local mapped = smeltInputMap[s]
  if mapped then return mapped end
  if s:match("_log$") then return "charcoal" end
  return s
end

-- #210: smelt_item dispatch extracted from policy.lua so raw inputs normalize before smelting.
local function dispatchIdleSmelt(args, cfg, botApi, tickNow, stock, saveIdleCfg, logFn)
  args = args or {}
  stock = stock or {}
  local item = normalizeSmeltItem((args.items and args.items[1] and args.items[1].item) or args.name or "charcoal")
  local count = math.min((args.items and args.items[1] and args.items[1].count) or args.count or 8, 16)
  local smeltable = {
    charcoal = true, iron_ingot = true, gold_ingot = true, copper_ingot = true,
    glass = true, stone = true, smooth_stone = true, brick = true, nether_brick = true,
    cooked_beef = true, cooked_porkchop = true, cooked_mutton = true, cooked_chicken = true,
    cooked_cod = true, cooked_salmon = true, cooked_rabbit = true, baked_potato = true,
    dried_kelp = true, terracotta = true, green_dye = true, sponge = true,
    netherite_scrap = true
  }
  local coalTotal = botApi.count("coal") + (stock.coal or 0) + botApi.count("charcoal") + (stock.charcoal or 0)
  local stoneTotal = botApi.count("stone") + (stock.stone or 0)
  if not smeltable[item] then
    -- #216: name the prerequisite smelt/craft step for crafted blocks that have no furnace recipe.
    local hint
    if item == "stone_bricks" or item:find("^stone_brick_") then
      hint = "smelt stone first (from cobblestone), then use craft_item for " .. item .. "."
    elseif item == "copper_block" or item == "iron_block" or item == "gold_block" then
      hint = "smelt the ingot first (copper_ingot/iron_ingot/gold_ingot), then use craft_item for " .. item .. "."
    else
      hint = "use craft_item instead."
    end
    cfg.lastWork = "smelt_item rejected: " .. item .. " has no furnace recipe; " .. hint
    cfg.lastFailure = cfg.lastWork
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.smelt_item = tickNow + 1200
    saveIdleCfg(cfg)
    logFn("idle: " .. cfg.lastWork)
    return false
  elseif item == "charcoal" and coalTotal >= 48 then
    cfg.lastWork = "Coal/charcoal stock is sufficient (" .. tostring(coalTotal) .. "). Choose a different material or project."
    cfg.lastFailure = cfg.lastWork
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.smelt_item = tickNow + 600
    saveIdleCfg(cfg)
    logFn("idle: skipped smelting charcoal (already have " .. tostring(coalTotal) .. " coal/charcoal)")
    return false
  elseif item == "stone" and stoneTotal >= 128 then
    cfg.lastWork = "Stone stock is sufficient (" .. tostring(stoneTotal) .. "). Craft from existing stone, smelt copper_ingot/iron_ingot/gold_ingot, or start a new project."
    cfg.lastFailure = cfg.lastWork
    cfg.failedUntil = cfg.failedUntil or {}
    cfg.failedUntil.smelt_item = tickNow + 600
    saveIdleCfg(cfg)
    logFn("idle: skipped smelting stone (already have " .. tostring(stoneTotal) .. " stone)")
    return false
  else
    botApi.smelt(item, count)
    return true
  end
end

-- #265: cap surplus crafting of stock-sufficient items (planks/torch/stone_bricks/stick).
-- Returns the cap message when the item's total stock reaches its threshold, else nil.
local function craftStockCapMsg(item, botApi, stock, planksTotal)
  local low = tostring(item or ""):lower()
  stock = stock or {}
  local function total(name)
    local c = (botApi and type(botApi.count) == "function") and botApi.count(name) or 0
    return c + (stock[name] or 0)
  end
  if (low == "planks" or low:find("_planks$")) and (planksTotal or 0) >= 64 then
    return "Plank stock is sufficient (" .. planksTotal .. "). Use existing supplies."
  end
  if low == "torch" then
    local t = total("torch")
    if t >= 64 then
      return "Torch stock is sufficient (" .. t .. "). Use existing torches or choose a new settlement project."
    end
  elseif low == "stone_bricks" then
    local b = total("stone_bricks")
    if b >= 128 then
      return "Stone brick stock is sufficient (" .. b .. "). Use existing bricks or choose a new settlement project."
    end
  elseif low == "stick" then
    local s = total("stick")
    if s >= 32 then
      return "Stick stock is sufficient (" .. s .. "). Smelt charcoal or mine coal for torches, or choose another project."
    end
  end
  return nil
end

_WF.goalVerify = {
  normalizeGoalIdentity = normalizeGoalIdentity,
  goalMatchesVerifiedOutcome = goalMatchesVerifiedOutcome,
  summarizeChestStock = summarizeChestStock,
  totalLogsAndPlanks = totalLogsAndPlanks,
  craftStockCapMsg = craftStockCapMsg,
  canFishNow = canFishNow,
  findUnfinishedBuild = findUnfinishedBuild,
  getBaseDefectsState = getBaseDefectsState,
  hasActiveBaseDefects = hasActiveBaseDefects,
  saveBaseDefectsState = saveBaseDefectsState,
  clearBaseDefectKinds = clearBaseDefectKinds,
  preferredDefectTidyMode = preferredDefectTidyMode,
  pruneBlockedBuildSites = pruneBlockedBuildSites,
  recordBlockedBuildSite = recordBlockedBuildSite,
  blockedBuildSitesHint = blockedBuildSitesHint,
  isSiteBlockReason = isSiteBlockReason,
  applyGoalProjectUpdate = applyGoalProjectUpdate,
  pickFallbackIdle = pickFallbackIdle,
  planWalkHop = planWalkHop,
  normalizeBuildDesign = normalizeBuildDesign,
  isProtectedBlockName = isProtectedBlockName,
  isProtectedBreakName = isProtectedBreakName,
  isHazardousUseItem = isHazardousUseItem,
  isSafeInteractBlock = isSafeInteractBlock,
  validateFreePlaceBlock = validateFreePlaceBlock,
  validateFreeBreakBlock = validateFreeBreakBlock,
  validateFreeDropItem = validateFreeDropItem,
  validateFreeUseHeld = validateFreeUseHeld,
  hasPlaceableBlockInInventory = hasPlaceableBlockInInventory,
  canOfferUseHeld = canOfferUseHeld,
  canOfferPlaceSign = canOfferPlaceSign,
  validateIdlePlaceSign = validateIdlePlaceSign,
  storageOverflowHint = storageOverflowHint,
  canOfferBuildRoad = canOfferBuildRoad,
  validateIdleBuildRoad = validateIdleBuildRoad,
  nightWalkGuard = nightWalkGuard,
  canOfferStockpile = canOfferStockpile,
  canOfferSmelt = canOfferSmelt,
  shouldAutoStashOverflow = shouldAutoStashOverflow,
  dispatchIdleStockpile = dispatchIdleStockpile,
  normalizeSmeltItem = normalizeSmeltItem,
  dispatchIdleSmelt = dispatchIdleSmelt,
  blockedUnreachableTarget = blockedUnreachableTarget,
  recordUnreachablePlaceFailure = recordUnreachablePlaceFailure,
  applyMineResourceFailureBackoff = applyMineResourceFailureBackoff,
  dispatchIdlePlaceSign = dispatchIdlePlaceSign,
  recordNoFlatSpotFailure = recordNoFlatSpotFailure,
  pruneIdleMemory = pruneIdleMemory,
  prunePreRestartLockouts = prunePreRestartLockouts,
  pruneRejectedSites = pruneRejectedSites,
  nextPostTaskActivityTick = nextPostTaskActivityTick,
  dispatchIdleDesignOrFree = dispatchIdleDesignOrFree,
  dispatchChatDesignOrFree = dispatchChatDesignOrFree,
  buildIdleStockAndCompleted = buildIdleStockAndCompleted
}
