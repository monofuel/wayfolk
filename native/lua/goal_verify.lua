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

_WF.goalVerify = {
  normalizeGoalIdentity = normalizeGoalIdentity,
  goalMatchesVerifiedOutcome = goalMatchesVerifiedOutcome
}
