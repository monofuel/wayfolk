-- Underground stranding tracking (#129), bounded LLM recovery (#130), and stall halt/alert (#133).
-- Loaded into each fresh sandboxed Lua state before policy.lua.

_WF = _WF or {}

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
local RECOVERY_CODE_VERSION = 8
local RESURVEY_DELAY_TICKS = 2400

local function initStrandingRecovery(deps)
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
    if not home or not home.x or not home.z or not blocks or type(blocks.name) ~= "function" then return false end
    local rock = {stone=true, deepslate=true, andesite=true, diorite=true, granite=true,
      tuff=true, dirt=true, grass_block=true, cobblestone=true, cobbled_deepslate=true}
    if (me.x - home.x)^2 + (me.z - home.z)^2 <= 48^2 then
      -- An idle actor several blocks below the yard can be under a broad cave
      -- roof even though the structure above makes nearStructure true.
      if type(home.y) ~= "number" or me.y >= home.y - 3 then return false end
      local covered = 0
      for dx = -1, 1 do
        for dz = -1, 1 do
          if rock[blocks.name(dx, 2, dz)] or rock[blocks.name(dx, 3, dz)] then
            covered = covered + 1
          end
        end
      end
      return covered >= 6
    end
    if me.nearStructure then return false end
    if not rock[blocks.name(0, 2, 0)] then return false end
    local walls = 0
    for _, d in ipairs({{1,0}, {-1,0}, {0,1}, {0,-1}}) do
      if rock[blocks.name(d[1], 1, d[2])] then walls = walls + 1 end
    end
    -- A surface courtyard or hillside near home is not underground stranding,
    -- even when walls make it look like a buried room.
    if type(home) == "table" and type(home.y) == "number" and me.y >= home.y - 3 then return false end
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
    st.retryAfter = tick + RESURVEY_DELAY_TICKS
    st.llmPendingKey = nil
    st.llmSentTick = nil
    if not st.alertSent then
      local msg = string.format(
        "Stranded underground at (%d, %d, %d) after %d failed recovery attempts (%s). Pausing until the next bounded terrain survey.",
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
    if st.halted and ((st.version or 1) < RECOVERY_CODE_VERSION
        or ((st.retryAfter or tick) <= tick and st.retryAfter ~= nil and not me.nonOverworld
          and me.onGround and not me.inWater and not me.inLava and type(bot.escape_underground) == "function")) then
      st.halted = false
      st.haltReason = nil
      st.escapeAttempts = 0
      st.llmEscalations = 0
      st.lastLlmAdvice = nil
      st.totalFailures = math.min(st.totalFailures or 0, 1)
      st.lastProgressTick = tick
      st.retryAfter = nil
      st.bestY = math.floor(me.y or 0)
      deps.resetTimers(false)
      saveStranding(st)
      log("stranding: retrying a bounded terrain survey from current footing")
    end
    -- Rebase tick-relative fields after a server restart while preserving failure/halt/alert state (#129).
    if type(st.savedTick) == "number" and tick < st.savedTick then
      st.llmPendingKey = nil
      st.llmSentTick = nil
      st.lastProgressTick = tick
      st.lastFailureTick = tick
      st.startTick = tick
      if st.halted then st.retryAfter = tick + RESURVEY_DELAY_TICKS end
      deps.resetTimers(true)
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
    local cfg = deps.getIdleCfg()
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

  local function handleRecoveryGoal(key, choice, args, setIdleTask)
    local st = getStranding()
    if st.llmPendingKey ~= key then return end
    st.llmPendingKey = nil
    st.llmSentTick = nil
    args = type(args) == "table" and args or {}
    local bx, by, bz = math.floor(me.x or 0), math.floor(me.y or 0), math.floor(me.z or 0)
    local cfg = deps.getIdleCfg()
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
      setIdleTask("llm_recovery")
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
        setIdleTask("llm_recovery")
        bot.goto_pos(tx, ty, tz, 0.3, true)
        log(string.format("stranding: executing LLM recovery climb_steps toward (%.1f, %.1f, %.1f)", tx, ty, tz))
        return
      end
    elseif choice == "walk_to" then
      if ax and ay and az and math.abs(ax - bx) <= 16 and math.abs(az - bz) <= 16 and ay >= by - 1 and ay <= by + 12 then
        setIdleTask("llm_recovery")
        bot.goto_pos(ax + 0.5, ay, az + 0.5, 0.6)
        log(string.format("stranding: executing LLM recovery walk_to (%d, %d, %d)", ax, ay, az))
        return
      end
    elseif choice == "place_step" then
      local item = pickRecoveryScaffold()
      local inSurfaceYard = ax and ay and az and type(home) == "table" and home.x and home.y and home.z and
        math.abs(ax - home.x) <= 48 and math.abs(az - home.z) <= 48 and ay >= home.y - 12
      if item and ax and ay and az and (not inSurfaceYard)
          and math.abs(ax - bx) <= 4 and math.abs(ay - by) <= 2 and math.abs(az - bz) <= 4
          and not (ax == bx and az == bz and (ay == by or ay == by + 1)) then
        setIdleTask("llm_recovery")
        bot.place_block(ax, ay, az, item)
        log(string.format("stranding: executing LLM recovery place_step %s at (%d, %d, %d)", item, ax, ay, az))
        return
      end
    end
    st = recordStrandingFailure("llm_recovery", "unsafe or unexecutable choice " .. fp)
    if st.llmEscalations >= RECOVERY_MAX_LLM_ESCALATIONS or st.totalFailures >= RECOVERY_MAX_TOTAL_FAILURES then
      haltStranding(st, "LLM recovery choices exhausted without safe executable plan")
    end
  end

  return {
    getStranding = getStranding,
    saveStranding = saveStranding,
    underNaturalCeiling = underNaturalCeiling,
    isUnderground = isUnderground,
    isSafelyEscaped = isSafelyEscaped,
    clearStranding = clearStranding,
    haltStranding = haltStranding,
    checkStrandingProgress = checkStrandingProgress,
    recordStrandingFailure = recordStrandingFailure,
    pickRecoveryScaffold = pickRecoveryScaffold,
    buildRecoveryContext = buildRecoveryContext,
    escalateRecoveryLlm = escalateRecoveryLlm,
    handleRecoveryGoal = handleRecoveryGoal
  }
end

_WF.stranding = {
  RECOVERY_ACTIONS = RECOVERY_ACTIONS,
  RECOVERY_MAX_ESCAPE_ATTEMPTS = RECOVERY_MAX_ESCAPE_ATTEMPTS,
  RECOVERY_MAX_LLM_ESCALATIONS = RECOVERY_MAX_LLM_ESCALATIONS,
  RECOVERY_MAX_TOTAL_FAILURES = RECOVERY_MAX_TOTAL_FAILURES,
  RECOVERY_NO_PROGRESS_TICKS = RECOVERY_NO_PROGRESS_TICKS,
  RECOVERY_LLM_TIMEOUT_TICKS = RECOVERY_LLM_TIMEOUT_TICKS,
  RECOVERY_CODE_VERSION = RECOVERY_CODE_VERSION,
  init = initStrandingRecovery
}
