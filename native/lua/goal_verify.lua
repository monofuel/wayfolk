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

local function findUnfinishedBuild(kindFilter, cfg, nowTick)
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
      local blockedNow = nowTick and type(blocked) == "table" and type(blocked.untilTick) == "number"
        and blocked.untilTick > nowTick and blocked.untilTick <= nowTick + 12000
      if not rejKind[okey] and not blockedNow and (not nowTick or nowTick >= cd) then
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
  if (byKind.breach and (byKind.breach.count or 0) > 0)
      or (byKind.enclosure and (byKind.enclosure.count or 0) > 0)
      or (byKind.obsolete and (byKind.obsolete.count or 0) > 0)
      or (byKind.masonry and (byKind.masonry.count or 0) > 0)
      or (byKind.other and (byKind.other.count or 0) > 0) then
    return "breach"
  end
  return "surface"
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

local function recordBlockedBuildSite(cfg, x, y, z, reason, wetDesign, saveIdleCfg)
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
    if name == "stockpile_resources" and not (memory.get("basePlan") or {}).mineSign then return false end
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

  if me.canSleepNow and not me.nonOverworld and deps.getWorldDifficulty() ~= "peaceful" then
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
  if rawIron >= 6 and ready("smelt_item", 1800) then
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

local function planWalkHop(meX, meY, meZ, x, y, z, maxReach, maxDy, blocksApi)
  local mx, my, mz = math.floor(meX or 0), math.floor(meY or 64), math.floor(meZ or 0)
  local dx, dy, dz = x - mx, y - my, z - mz
  local adx, ady, adz = math.abs(dx), math.abs(dy), math.abs(dz)
  if adx > maxReach or adz > maxReach or ady > maxDy then
    return false, string.format("Walk target (%d,%d,%d) exceeds %d blocks on X/Z or %d blocks on Y. Pick a closer waypoint.", x, y, z, maxReach, maxDy)
  end
  local floor = blocksApi and blocksApi.world_name(x, y - 1, z) or nil
  local feet = blocksApi and blocksApi.world_name(x, y, z) or nil
  local head = blocksApi and blocksApi.world_name(x, y + 1, z) or nil
  if floor == "air" or floor == "water" or floor == "lava" or (feet and feet ~= "air") or (head and head ~= "air") then
    return false, string.format("Walk target (%d,%d,%d) has floor=%s, feet=%s, head=%s. Pick an open dry foot cell.", x, y, z,
      floor or "unobserved", feet or "unobserved", head or "unobserved")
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

_WF.goalVerify = {
  normalizeGoalIdentity = normalizeGoalIdentity,
  goalMatchesVerifiedOutcome = goalMatchesVerifiedOutcome,
  summarizeChestStock = summarizeChestStock,
  totalLogsAndPlanks = totalLogsAndPlanks,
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
  planWalkHop = planWalkHop
}
