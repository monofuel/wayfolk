## Regression tests for #129-#134 underground stranding tracking, LLM recovery escalation, halt/alert, and safe escape clearance.

import
  std/[os],
  ../lua53,
  ./lua_test_helper

const HarnessLua = """
local recorded = {}
local function rec(name, ...)
  recorded[#recorded + 1] = { fn = name, args = { ... } }
end

tick = 100
me = {
  name = "Racha", x = 0, y = 64, z = 0, health = 20, onGround = true,
  hasShieldOffhand = true, shieldBlocking = false, threatPresent = false,
  threatCreeper = false, threatCreeperSwelling = false, threatRanged = false,
  threatCount = 0, canSleepNow = false, nonOverworld = false, nearStructure = false,
  inFire = false, inWater = false, headInWater = false, inLava = false, nearLava = false,
  inPit = false, hasValuableDrop = false, dropCount = 0
}
players = {}
inventory = {}
blocks = {
  name = function() return "air" end,
  world_solid = function() return false end,
  world_name = function(x, y, z) return y <= -9 and "deepslate" or "air" end
}

local memStore = {}
memory = {
  get = function(k) return memStore[k] end,
  set = function(k, v) memStore[k] = v end,
  append = function(k, v)
    memStore[k] = memStore[k] or {}
    memStore[k][#memStore[k] + 1] = v
  end
}

chat = { say = function(msg) rec("chat.say", msg) end, reply = function(to, msg) rec("chat.reply", to, msg) end }
say = function(msg) rec("say", msg) end
reply = function(...) rec("reply", ...) end
whisper = function(to, msg) rec("whisper", to, msg) end
world = { query = function(kind, payload, radius) rec("world.query", kind, payload, radius); return 1 end }
query = { survival = function() end, eatFood = function() end, craftIngredients = function() return 1 end }
ownership = { authority = function() return "owner" end, owner = function() return "Monofuel" end, change = function() return true, "" end }
agentPending = function() return false end
log = function() end

bot = {
  task = function() return { active = false, kind = "tkNone", status = "idle", ok = false, suspended = false } end,
  jobs = function() return {} end,
  queued = function() return {} end,
  queue = function(payload, label) rec("queue", payload, label) end,
  count = function(name)
    if name == "cobbled_deepslate" then return 201 end
    if name == "iron_pickaxe" then return 4 end
    if name == "torch" then return 60 end
    if name == "bread" then return 8 end
    return 0
  end,
  goto_pos = function(...) rec("goto_pos", ...) end,
  stop = function() rec("stop") end,
  sleep_bed = function() rec("sleep_bed") end,
  escape_underground = function() rec("escape_underground") end,
  extinguish = function() rec("extinguish") end,
  mine_resource = function() error("unexpected mining") end,
  escape_pit = function() error("unexpected pit excavation") end
}

_TEST_RECORDED = recorded
_TEST_CLEAR = function()
  for i = #recorded, 1, -1 do recorded[i] = nil end
end
"""

const VerifyLua = """
local function assertLastCall(expectedFn, checkArgs)
  local found = nil
  for i = #_TEST_RECORDED, 1, -1 do
    if _TEST_RECORDED[i].fn == expectedFn then
      found = _TEST_RECORDED[i]
      break
    end
  end
  assert(found ~= nil, "expected bot." .. expectedFn .. " to be called")
  if checkArgs then checkArgs(found.args) end
end

-- A. Softmax replay: (-18, 1, -327), mineSteps (-18, 6, -321) at d^2=61 >= 36, mineSign (-19, 56, -327).
--    Must immediately dispatch escape_underground instead of blind goto_pos(mineSign)!
me.x, me.y, me.z = -17.7, 1.0, -326.9
memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 } })
memory.set("basePlan", { mineSign = { -19, 56, -327 }, mineSteps = { { -19, 56, -327 }, { -18, 6, -321 } } })
_TEST_CLEAR()
tick = tick + 200
update()
assertLastCall("escape_underground")
on_task_done("tkUndergroundEscape", true, "Climbed mine route to surface (-19,64,-327)")
me.y = 64.0
tick = tick + 10
update()
assert(memory.get("stranding") == nil, "#129 stranding must stay clean after Softmax escape")

-- B. Snowhaven replay: (-159, -8, 13), overhead mineSteps (-160, -3, 11), night sleep-return loop,
--    persistent failure tracking across restart, bounded LLM recovery independent of idle.enabled,
--    strict string->string offered-action schema, zero fallthrough, timeout, halt + single alert,
--    emergency safety active while halted, and clearance ONLY on verified safe escape!
memory.set("stranding", nil)
memory.set("assistance_alert", nil)
me.x, me.y, me.z = -159.3, -8.0, 12.6
memory.set("idle", { enabled = true, home = { x = -3, y = 71, z = 6 } })
memory.set("basePlan", { mineSign = { -38, 69, 10 }, mineSteps = { { -38, 69, 10 }, { -160, -3, 11 } } })

-- Nighttime survival query while underground must NEVER launch blind goto_pos(home) or sleep_bed!
_TEST_CLEAR()
tick = tick + 500
on_query(1, { canSleepNow = true, isSleeping = false, health = 20, food = 20 })
for _, e in ipairs(_TEST_RECORDED) do
  assert(e.fn ~= "goto_pos" and e.fn ~= "sleep_bed", "#133 sleep-return must not loop underground")
end

-- First two surveyed escape failures persist in memory.get("stranding").
_TEST_CLEAR()
tick = tick + 200
update()
assertLastCall("escape_underground")
on_task_done("tkUndergroundEscape", false, "Could not place escape step.")
local st1 = memory.get("stranding")
assert(type(st1) == "table" and st1.active and st1.totalFailures == 1 and st1.escapeAttempts == 1, "#129 failure 1 persisted")

for _ = 1, 8 do
  tick = tick + 1200
  on_query(1, { canSleepNow = true, isSleeping = false, health = 20, food = 20 })
end
local afterNight = memory.get("stranding")
assert(afterNight.totalFailures == 1 and not afterNight.halted, "deferred sleep must not consume recovery attempts")

-- Simulate server restart (tick resets below savedTick) AND disable idle chores (idle.enabled = false)!
tick = 200
memory.set("idle", { enabled = false, home = { x = -3, y = 71, z = 6 } })
_TEST_CLEAR()
update()
assertLastCall("escape_underground")
on_task_done("tkUndergroundEscape", false, "No safe escape path.")
local st2 = memory.get("stranding")
assert(st2.totalFailures == 2 and st2.escapeAttempts == 2, "#129 failure count must survive restart")

-- Now escalate to LLM recovery (#130) EVEN THOUGH idle.enabled == false!
local recCalls = 0
local capturedKey, capturedCtx, capturedOffered
pilotGoal = function(key, goal, context, offered, actor)
  recCalls = recCalls + 1
  capturedKey, capturedCtx, capturedOffered = key, context, offered
  assert(key:sub(1, 15) == "agent:recovery:", "#130 key must start with agent:recovery:")
  assert(actor == "", "#130 actor must be empty")
  local nOffers = 0
  for k, v in pairs(offered) do
    assert(type(k) == "string" and type(v) == "string" and #v > 0, "#130 offered map must be string->string")
    nOffers = nOffers + 1
  end
  assert(nOffers >= 4 and offered.escape_underground and offered.request_help, "#130 expected core recovery actions")
  assert(context:find("-160, -8, 12", 1, true), "#130 context must include coordinates: " .. context)
  assert(context:find("-160, -3, 11", 1, true), "#130 context must include nearest mineSteps")
  assert(context:find("scaffold_blocks=", 1, true), "#130 context must include carried supplies")
  return true
end

_TEST_CLEAR()
tick = tick + 200
update()
assert(recCalls == 1, "#130 must escalate to LLM recovery independent of idle.enabled")
for _, e in ipairs(_TEST_RECORDED) do
  assert(e.fn ~= "goto_pos" and e.fn ~= "escape_underground", "#130 must return immediately with zero fallthrough")
end

-- While llmPendingKey is active, subsequent update() and nighttime on_query() MUST NOT fall through!
_TEST_CLEAR()
tick = tick + 200
update()
on_query(2, { canSleepNow = true, isSleeping = false, health = 20, food = 20 })
assert(#_TEST_RECORDED == 0, "#130 pending LLM recovery must block fallthrough and sleep-return")

-- Timeout after 600 ticks clears llmPendingKey and records timeout failure.
tick = tick + 650
update()
assert(recCalls == 2, "#130 timed-out LLM recovery retries cleanly within bounded budget")

-- Valid LLM recovery choice dispatches safely; repeating identical advice is rejected!
_TEST_CLEAR()
on_goal(capturedKey, "walk_to", { x = -160, y = -8, z = 13 })
assertLastCall("goto_pos", function(a) assert(a[1] == -159.5 and a[2] == -8 and a[3] == 13.5) end)
on_task_done("tkGoto", false, "blocked")

-- 3rd (final) LLM escalation: verify repeated identical advice is rejected before halting!
_TEST_CLEAR()
tick = tick + 200
update()
assert(recCalls == 3, "#130 3rd bounded LLM escalation")
local alertSays = 0
local oldSay2 = say
players = { { id = 7, name = "Monofuel", x = 0, y = 71, z = 0 } }
say = function(msg)
  if tostring(msg):find("Stranded underground", 1, true) then alertSays = alertSays + 1 end
end
on_goal(capturedKey, "walk_to", { x = -160, y = -8, z = 13 })
assert(#_TEST_RECORDED == 0, "#130 repeated identical failed LLM advice must be rejected")
assert(alertSays == 1, "#133 must emit exactly ONE assistance alert on budget exhaustion")
local stHalt = memory.get("stranding")
local alertDoc = memory.get("assistance_alert")
assert(stHalt and stHalt.halted and stHalt.alertSent and alertDoc and alertDoc.active, "#133 halt & alert persisted")

-- Halted bot stops ALL futile loops across restarts & nights, never re-emits alert,
-- yet keeps emergency safety (onFire -> extinguish) and human commands active!
players = {}
tick = 50
_TEST_CLEAR()
update()
on_query(3, { canSleepNow = true, isSleeping = false, health = 20, food = 20 })
assert(#_TEST_RECORDED == 0 and alertSays == 1, "#133 halted bot must stop futile loops and never spam alert")
tick = tick + 2401
update()
assertLastCall("escape_underground")
assert(not memory.get("stranding").halted and memory.get("stranding").alertSent,
  "a halted gallery should get a bounded native resurvey without repeating its alert")
on_query(4, { onFire = true, fireResistant = false, health = 18, food = 20 })
assertLastCall("extinguish")
say = oldSay2

-- Partial climb (still underground at Y=-4) MUST NOT clear stranding/alert!
me.y = -4.0
tick = tick + 200
update()
assert(memory.get("stranding") ~= nil and memory.get("assistance_alert") ~= nil, "#129/#133 partial climb must not clear")

-- Verified safe escape (grounded at surface Y=71) clears BOTH stranding and assistance_alert!
me.x, me.y, me.z, me.onGround = -3.0, 71.0, 6.0, true
tick = tick + 200
update()
assert(memory.get("stranding") == nil and memory.get("assistance_alert") == nil, "#129/#133 verified safe escape must clear all stranding state")

-- The cave under the workshop remains underground even near a structure at Y67.
me.x, me.y, me.z, me.nearStructure = -10.3, 67, 4.17, true
memory.set("idle", { enabled = true, home = { x = 0, y = 71, z = 10 } })
blocks.name = function(dx, dy, dz) return dy == 2 and "stone" or "air" end
_TEST_CLEAR()
tick = tick + 200
on_query(5, { canSleepNow = true, timeOfDay = 12000, health = 20, food = 20 })
assert(#_TEST_RECORDED == 0, "under-yard cave must not trigger a dusk lighting or shelter trip")
update()
assertLastCall("escape_underground")

-- Snowhaven Y=67 false positive: a walled surface courtyard near home must NOT
-- strand, while a real deep cave with the same walled profile still does.
memory.set("stranding", nil)
memory.set("assistance_alert", nil)
me.x, me.y, me.z, me.nearStructure = 0, 67, 0, false
memory.set("idle", { enabled = true, home = { x = 100, y = 70, z = 100 } })
blocks.name = function(dx, dy, dz) return (dy == 1 or dy == 2) and "stone" or "air" end
_TEST_CLEAR()
tick = tick + 200
update()
assert(memory.get("stranding") == nil, "Y=67 walled courtyard near home must not trigger false stranding")
for _, e in ipairs(_TEST_RECORDED) do
  assert(e.fn ~= "escape_underground", "surface courtyard must not dispatch underground escape")
end

-- A real deep cave at Y=50 with the same walls is still underground stranding.
memory.set("stranding", nil)
me.x, me.y, me.z = 0, 50, 0
_TEST_CLEAR()
tick = tick + 200
update()
assertLastCall("escape_underground")

-- Phase 9: surface pit at Y=home.y-1 with mineSign must step out via goto_pos, not escape_underground.
memory.set("stranding", nil)
memory.set("assistance_alert", nil)
me.x, me.y, me.z = 0.5, 63, 0.5
me.inPit = true
me.nearStructure = false
memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 } })
memory.set("basePlan", { mineSign = { 5, 64, 5 } })
blocks.world_solid = function(x, y, z) return y == 63 and x == 1 and z == 0 end
blocks.world_name = function(x, y, z) return "air" end
_TEST_CLEAR()
tick = tick + 200
update()
assertLastCall("goto_pos")
for _, e in ipairs(_TEST_RECORDED) do
  assert(e.fn ~= "escape_underground", "surface pit must not dispatch underground escape")
end

-- Deep underground at Y=50 with mineSign still dispatches escape_underground (Phase 9 fix must not regress).
memory.set("stranding", nil)
me.x, me.y, me.z = 0.5, 50, 0.5
me.inPit = false
memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 } })
memory.set("basePlan", { mineSign = { 5, 64, 5 } })
blocks.world_solid = function() return false end
blocks.world_name = function(x, y, z) return y <= -9 and "deepslate" or "air" end
_TEST_CLEAR()
tick = tick + 200
update()
assertLastCall("escape_underground")
pilotGoal = nil

-- Phase 10: #150 stuck-watchdog dead-end escalates to the 3D escape planner, bounded by a 600-tick cooldown.
me.x, me.y, me.z = 40.5, 70.0, 0.5
me.nonOverworld, me.inWater, me.inPit, me.nearStructure = false, false, false, false
blocks.world_solid = function() return false end
blocks.world_name = function() return "air" end
pilotGoal = nil
memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 71, z = 10 } })
on_task_done("tkUndergroundEscape", true, "done")
memory.set("stranding", nil)
memory.set("stuck_escape_until", nil)
memory.set("assistance_alert", nil)
for k = 1, 34 do inventory[k] = { item = "cobblestone", count = 64 } end
_TEST_CLEAR()
tick = tick + 100
update()
on_query(1, {})
on_task_done("tkGoto", false, "dead end")
local idleCfg = memory.get("idle")
if type(idleCfg) == "table" and type(idleCfg.failedUntil) == "table" then
  idleCfg.failedUntil = {}
end
tick = tick + 100
update()
on_query(1, {})
for i = 1, 4 do
  on_task_done("tkGoto", false, "dead end")
end
local escapes = 0
for _, e in ipairs(_TEST_RECORDED) do
  if e.fn == "escape_underground" then escapes = escapes + 1 end
end
assert(escapes == 1, "5 stuck failures must escalate to escape_underground once, got " .. escapes)
assert(memory.get("stuck_escape_until") ~= nil, "escape cooldown must be recorded")

-- A second burst within the 600-tick cooldown must NOT spam escape_underground.
on_task_done("tkUndergroundEscape", true, "done")
idleCfg = memory.get("idle")
if type(idleCfg) == "table" and type(idleCfg.failedUntil) == "table" then
  idleCfg.failedUntil = {}
end
_TEST_CLEAR()
tick = tick + 100
update()
on_query(1, {})
on_task_done("tkGoto", false, "dead end")
idleCfg = memory.get("idle")
if type(idleCfg) == "table" and type(idleCfg.failedUntil) == "table" then
  idleCfg.failedUntil = {}
end
tick = tick + 100
update()
on_query(1, {})
for i = 1, 4 do
  on_task_done("tkGoto", false, "dead end")
end
escapes = 0
for _, e in ipairs(_TEST_RECORDED) do
  if e.fn == "escape_underground" then escapes = escapes + 1 end
end
assert(escapes == 0, "cooldown must suppress a second escape, got " .. escapes)

-- Phase 11 (#152): idle build_design blocked-site rejection must pass saveIdleCfg without nil-call error
do
  local cfg = { failedUntil = {}, blockedBuildSites = {} }
  local saved = 0
  local fakeBot = {
    build_ascii = function() return false, "site is occupied" end
  }
  local handled, started = _WF.goalVerify.dispatchIdleDesignOrFree(
    "build_design",
    {
      name = "garden_arch",
      x = 10, y = 70, z = 12,
      design = { palette = { C = "cobblestone" }, layers = { { "C" } } }
    },
    cfg,
    me,
    blocks,
    fakeBot,
    tick,
    function() saved = saved + 1 end,
    function() end
  )
  assert(handled == true and started == false, "blocked build_design must be handled and not started")
  assert(saved >= 2, "saveIdleCfg must run on both site record and failure persist, got " .. tostring(saved))
  assert(cfg.blockedBuildSites["10,70,12"] ~= nil and cfg.blockedBuildSites["10,70,12"].reason == "site is occupied",
    "blocked build site must be recorded in cfg.blockedBuildSites")
  assert(cfg.lastFailure == "site is occupied", "cfg.lastFailure must preserve rejection reason")
end

-- Phase 12 (#153): 3 identical Expected failures on an unfinished build must retire it via rejected_sites
do
  for k = 1, #inventory do inventory[k] = nil end
  local oldUnf = bot.unfinished_builds
  local oldBuild = bot.build
  local oldCraftQ = query.craftIngredients
  bot.unfinished_builds = function()
    return { { kind = "ascii:stone_well_shelter", x = 8, y = 65, z = -346, additive = true } }
  end
  bot.build = function() return true end
  query.craftIngredients = function() return 1 end
  memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 70, z = 0 }, failedUntil = {} })
  memory.set("rejected_sites", nil)
  me.x, me.y, me.z = 0.5, 70.0, 0.5
  me.inWater, me.nonOverworld, me.task = false, false, nil
  me.canSleepNow = false
  on_query(999, { difficulty = "normal", timeOfDay = 6000, canSleepNow = false, isThundering = false })
  local errMsg = "Unfinished ascii:stone_well_shelter at 8,65,-346. Expected iron_door at 10,66,-342, found air."
  for i = 1, 3 do
    tick = tick + 2000
    update()
    on_query(1, {})
    on_task_done("tkBuild", false, errMsg)
    local rej = memory.get("rejected_sites") or {}
    if i < 3 then
      assert(not (rej["ascii:stone_well_shelter"] and rej["ascii:stone_well_shelter"]["8,65,-346"]),
        "must not reject before 3 identical stall failures")
    else
      assert(rej["ascii:stone_well_shelter"] and rej["ascii:stone_well_shelter"]["8,65,-346"] == "stalled_defect",
        "3 identical Expected failures must mark unfinished build as stalled_defect")
    end
  end
  bot.unfinished_builds, bot.build, query.craftIngredients = oldUnf, oldBuild, oldCraftQ
end

-- Phase 13 (#154): unstartable advance_project must not be offered, and stale lastFailure must not poison on_goal rejectStreak
do
  for k = 1, #inventory do inventory[k] = nil end
  local oldPilot = pilotGoal
  local oldCraftQ = query.craftIngredients
  local capturedOffered = nil
  local capturedKey = nil
  pilotGoal = function(key, goal, ctx, offered)
    capturedKey = key
    capturedOffered = offered
    return true
  end
  query.craftIngredients = function() return 1 end
  me.x, me.y, me.z = 0.5, 70.0, 0.5
  me.onGround, me.inWater, me.nonOverworld, me.canSleepNow, me.threatPresent = true, false, false, false, false
  -- Exhaust all 18 idleSite offsets for monument around (0,70,0)
  local rejMon = {}
  for _, off in ipairs({
    {0,0},{16,0},{0,-16},{16,-16},{-16,0},{0,16},
    {-16,-16},{-16,16},{16,16},{0,32},{-16,32},{32,0},
    {16,32},{32,16},{32,-16},{0,-32},{16,-32},{-16,-32}
  }) do
    rejMon[string.format("%d,%d,%d", off[1], 70, off[2])] = "occupied"
  end
  memory.set("rejected_sites", { monument = rejMon })
  memory.set("passion_project", { kind = "monument", name = "Monument", stage = "build" })
  memory.set("idle", {
    enabled = true, quietDelayTicks = 10, home = { x = 0, y = 70, z = 0 },
    failedUntil = {}, lastFailure = "The footprint must fit within 24 blocks on X/Z."
  })
  tick = tick + 2000
  update()
  on_query(1, {})
  assert(capturedOffered ~= nil and capturedOffered.advance_project == nil,
    "advance_project with all candidate sites rejected must NOT be offered")
  -- Even if a model returns advance_project directly, stale lastFailure must not trigger rejectStreak
  on_goal(capturedKey, "advance_project", {})
  local cfgAfter = memory.get("idle") or {}
  assert((cfgAfter.rejectStreak or 0) == 0,
    "stale lastFailure from an earlier action must not bump rejectStreak on a different choice")
  memory.set("passion_project", nil)
  memory.set("rejected_sites", nil)
  pilotGoal, query.craftIngredients = oldPilot, oldCraftQ
end

-- Phase 14 (#155): dusk suppresses outward chores and rejects outward walk_to > 22 blocks from home
do
  for k = 1, #inventory do inventory[k] = nil end
  local oldPilot = pilotGoal
  local oldCraftQ = query.craftIngredients
  local oldWorldName = blocks.world_name
  local oldGoto = bot.goto_pos
  local capturedOffered, capturedCtx, capturedKey = nil, nil, nil
  local gotoCalls = 0
  pilotGoal = function(key, goal, ctx, offered)
    capturedKey, capturedCtx, capturedOffered = key, ctx, offered
    return true
  end
  query.craftIngredients = function() return 1 end
  blocks.world_name = function(x, y, z) return y <= 69 and "grass_block" or "air" end
  bot.goto_pos = function(...) gotoCalls = gotoCalls + 1; return true end
  me.x, me.y, me.z = 18.5, 70.0, 0.5
  me.onGround, me.inWater, me.nonOverworld, me.canSleepNow, me.threatPresent, me.isThundering = true, false, false, false, false, false
  memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 70, z = 0 }, failedUntil = {} })
  on_query(999, { difficulty = "normal", timeOfDay = 11800, canSleepNow = false, isThundering = false })
  tick = tick + 2000
  update()
  on_query(1, {})
  assert(capturedOffered ~= nil, "dusk idle decision must run pilotGoal")
  assert(capturedOffered.harvest_trees == nil and capturedOffered.build_road == nil and capturedOffered.go_fishing == nil,
    "dusk must suppress outward chores (harvest_trees/build_road/go_fishing)")
  assert(capturedCtx and capturedCtx:find("stay within 22 blocks", 1, true), "dusk context must include stay-near-home hint")
  on_goal(capturedKey, "walk_to", { x = 40, y = 70, z = 0 })
  local cfgAfter = memory.get("idle") or {}
  assert(gotoCalls == 0, "outward walk_to during dusk must NOT call bot.goto_pos")
  assert(cfgAfter.lastFailure and cfgAfter.lastFailure:find("Wait for dawn", 1, true),
    "outward walk_to during dusk must record Wait for dawn failure")
  tick = tick + 2000
  update()
  on_query(1, {})
  on_goal(capturedKey, "walk_to", { x = 10, y = 70, z = 0 })
  assert(gotoCalls == 1, "homeward/in-base walk_to during dusk must call bot.goto_pos")
  on_query(999, { difficulty = "normal", timeOfDay = 6000, canSleepNow = false, isThundering = false })
  pilotGoal, query.craftIngredients, blocks.world_name, bot.goto_pos = oldPilot, oldCraftQ, oldWorldName, oldGoto
end

-- Phase 15 (#158): blueprint headroom/schema errors must not blacklist clear build sites
do
  assert(_WF.goalVerify.isSiteBlockReason("Leave two full blocks of headroom at the entrance and through to the floor under the roof.") == false,
    "headroom blueprint schema error must NOT be treated as a site obstruction")
  assert(_WF.goalVerify.isSiteBlockReason("No dry, clear approach to an authored entrance.") == true,
    "authored entrance approach error must be treated as a site obstruction")
  assert(_WF.goalVerify.isSiteBlockReason("Missing terrain around the authored entrance.") == true,
    "missing terrain around authored entrance must be treated as a site obstruction")
  local cfg = { failedUntil = {}, blockedBuildSites = {} }
  local fakeBot = {
    build_ascii = function() return false, "Leave two full blocks of headroom at the entrance and through to the floor under the roof." end
  }
  local handled, started = _WF.goalVerify.dispatchIdleDesignOrFree(
    "build_design",
    {
      name = "stone_courtyard_well",
      x = 13, y = 71, z = 10,
      design = { palette = { C = "cobblestone" }, layers = { { "C" } } }
    },
    cfg,
    me,
    blocks,
    fakeBot,
    tick,
    function() end,
    function() end
  )
  assert(handled == true and started == false, "headroom-failing build_design must be handled and not started")
  assert(cfg.blockedBuildSites["13,71,10"] == nil,
    "headroom blueprint schema error must NOT poison cfg.blockedBuildSites for the clear plot")
end

-- Phase 16 (#159): dusk/night homeward walk_to >24 blocks from home must take a safe 24-block hop,
-- while an outward walk_to farther from home than the bot still gets rejected.
do
  for k = 1, #inventory do inventory[k] = nil end
  local oldPilot = pilotGoal
  local oldCraftQ = query.craftIngredients
  local oldWorldName = blocks.world_name
  local oldName = blocks.name
  local oldGoto = bot.goto_pos
  local capturedKey = nil
  local gotoCalls = 0
  pilotGoal = function(key, goal, ctx, offered)
    capturedKey = key
    return true
  end
  query.craftIngredients = function() return 1 end
  blocks.world_name = function(x, y, z) return y <= 69 and "grass_block" or "air" end
  blocks.name = function() return "air" end
  bot.goto_pos = function(...) gotoCalls = gotoCalls + 1; return true end
  me.x, me.y, me.z = 3.5, 64.0, -36.5
  me.onGround, me.inWater, me.nonOverworld, me.canSleepNow, me.threatPresent, me.isThundering = true, false, false, false, false, false
  me.inPit = false
  memory.set("stranding", nil)
  memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = -18, y = 70, z = 33 }, failedUntil = { return_home = tick + 99999 } })
  on_query(999, { difficulty = "normal", timeOfDay = 11800, canSleepNow = false, isThundering = false })
  update()
  tick = tick + 2000
  update()
  on_query(1, {})
  assert(capturedKey ~= nil, "dusk idle decision must run pilotGoal")
  on_goal(capturedKey, "walk_to", { x = -24, y = 70, z = -22 })
  assert(gotoCalls == 1, "homeward walk_to at dusk must take a 24-block hop via bot.goto_pos")
  local cfgAfter = memory.get("idle") or {}
  assert(cfgAfter.lastFailure == nil, "homeward walk_to at dusk must not record a failure")
  update()
  tick = tick + 2000
  update()
  on_query(1, {})
  on_goal(capturedKey, "walk_to", { x = 30, y = 64, z = -60 })
  assert(gotoCalls == 1, "outward walk_to at dusk must NOT call bot.goto_pos")
  cfgAfter = memory.get("idle") or {}
  assert(cfgAfter.lastFailure and cfgAfter.lastFailure:find("Wait for dawn", 1, true),
    "outward walk_to at dusk must record Wait for dawn failure")
  on_query(999, { difficulty = "normal", timeOfDay = 6000, canSleepNow = false, isThundering = false })
  pilotGoal, query.craftIngredients, blocks.world_name, bot.goto_pos = oldPilot, oldCraftQ, oldWorldName, oldGoto
  blocks.name = oldName
end

-- Phase 17 (#160): seed-overflow pack suppresses tend_crops/build_farm, hints 64-drop,
-- skips non-valuable full-pack salvage, and allows 64-drop for wheat_seeds (clamping diamond to 16).
do
  local oldPilot = pilotGoal
  local oldCraftQ = query.craftIngredients
  local oldName = blocks.name
  local oldCount = bot.count
  local oldSalvage = bot.salvage_drops
  local capturedOffered, capturedCtx = nil, nil
  local salvageCalls = 0
  pilotGoal = function(key, goal, ctx, offered)
    capturedCtx, capturedOffered = ctx, offered
    return true
  end
  query.craftIngredients = function() return 1 end
  blocks.name = function() return "air" end
  bot.count = function(name)
    if name == "wheat_seeds" then return 320 end
    return oldCount(name)
  end
  bot.salvage_drops = function(...) salvageCalls = salvageCalls + 1 end
  for k = 1, #inventory do inventory[k] = nil end
  for i = 1, 32 do
    inventory[i] = { item = i <= 5 and "wheat_seeds" or "cobblestone", count = 64 }
  end
  me.x, me.y, me.z = 0.5, 70.0, 0.5
  me.onGround, me.inWater, me.inPit, me.nonOverworld, me.canSleepNow, me.threatPresent, me.isThundering = true, false, false, false, false, false, false
  me.dropCount, me.hasValuableDrop = 6, false
  memory.set("stranding", nil)
  memory.set("basePlan", { farmBed = { 4, 70, 4 } })
  memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 70, z = 0 }, failedUntil = {} })
  update()
  tick = tick + 2000
  update()
  on_query(1, {})
  assert(salvageCalls == 0, "non-valuable salvage_drops must be skipped when pack is full")
  assert(capturedOffered ~= nil, "seed-overflow idle decision must run pilotGoal")
  assert(capturedOffered.tend_crops == nil and capturedOffered.build_farm == nil,
    "seed-overflow pack must suppress tend_crops and build_farm")
  assert(capturedCtx and capturedCtx:find("drop_item(name='wheat_seeds', count=64)", 1, true),
    "seed-overflow pack must hint drop_item(name='wheat_seeds', count=64)")
  local dropped = {}
  local fakeBot = {
    count = function() return 320 end,
    drop_item = function(item, qty) dropped[item] = qty end
  }
  local h1, ok1 = _WF.goalVerify.dispatchIdleDesignOrFree("drop_item", { name = "wheat_seeds", count = 64 }, { failedUntil = {} }, me, blocks, fakeBot, tick, function() end, function() end)
  local h2, ok2 = _WF.goalVerify.dispatchIdleDesignOrFree("drop_item", { name = "diamond", count = 64 }, { failedUntil = {} }, me, blocks, fakeBot, tick, function() end, function() end)
  assert(h1 and ok1 and dropped.wheat_seeds == 64, "wheat_seeds idle drop_item must allow up to 64")
  assert(h2 and ok2 and dropped.diamond == 16, "diamond idle drop_item must remain clamped to 16")
  for k = 1, #inventory do inventory[k] = nil end
  me.dropCount, me.hasValuableDrop = 0, false
  pilotGoal, query.craftIngredients, blocks.name, bot.count, bot.salvage_drops = oldPilot, oldCraftQ, oldName, oldCount, oldSalvage
end

-- Phase 18 (#161): out-of-range walk_to / place_block / break_block / use_held echo bot coords
-- and X/Z sign-flip hint, and dusk outward walk_to echoes home coords.
do
  local okW, errW = _WF.goalVerify.planWalkHop(-29, 65, -345, -15, 65, 330, 64, 16, blocks)
  assert(okW == false and errW:find("You are at (-29,65,-345)", 1, true) and errW:find("Check +/- sign on X/Z (your X=-29, Z=-345)", 1, true),
    "planWalkHop sign-flipped Z must echo bot coords and +/- sign hint: " .. tostring(errW))
  local cfgP = { failedUntil = {} }
  local meP = { x = -33.5, y = 65.0, z = -345.5, nearStructure = false }
  local fakeBotP = { count = function() return 10 end, place_block = function() end, mine_block = function() return true end, use_item_at = function() end }
  local hP, okP = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "torch", x = -33, y = 65, z = 345 }, cfgP, meP, blocks, fakeBotP, tick, function() end, function() end)
  assert(hP and not okP and cfgP.lastFailure and cfgP.lastFailure:find("Check +/- sign on X/Z (your X=-34, Z=-346)", 1, true),
    "place_block sign-flipped Z must include +/- sign hint: " .. tostring(cfgP.lastFailure))
  local hB, okB = _WF.goalVerify.dispatchIdleDesignOrFree("break_block", { x = -33, y = 65, z = 345 }, cfgP, meP, blocks, fakeBotP, tick, function() end, function() end)
  assert(hB and not okB and cfgP.lastFailure and cfgP.lastFailure:find("Check +/- sign on X/Z (your X=-34, Z=-346)", 1, true),
    "break_block sign-flipped Z must include +/- sign hint: " .. tostring(cfgP.lastFailure))
  local hU, okU = _WF.goalVerify.dispatchIdleDesignOrFree("use_held", { name = "hand", x = -33, y = 65, z = 345 }, cfgP, meP, blocks, fakeBotP, tick, function() end, function() end)
  assert(hU and not okU and cfgP.lastFailure and cfgP.lastFailure:find("Check +/- sign on X/Z (your X=-34, Z=-346)", 1, true),
    "use_held sign-flipped Z must include +/- sign hint: " .. tostring(cfgP.lastFailure))
end

-- Phase 19 (#163): water escape must find a distant climbable shore lip via the widened
-- +-10 scan instead of falling through to blind homeward ty=-999 hops into a river cliff.
do
  local oldWorldName = blocks.world_name
  blocks.world_name = function(x, y, z)
    if y == 62 and x == 7 and z == 0 then return "grass_block" end
    if y == 62 then return "water" end
    return "air"
  end
  me.x, me.y, me.z = 0.5, 62.5, 0.5
  me.inWater, me.nonOverworld, me.onGround = true, false, false
  memory.set("idle", { enabled = true, home = { x = -20, y = 64, z = -20 } })
  memory.set("stranding", nil)
  _TEST_CLEAR()
  tick = tick + 200
  update()
  local found = false
  for i = #_TEST_RECORDED, 1, -1 do
    local r = _TEST_RECORDED[i]
    if r.fn == "goto_pos" then
      found = true
      assert(r.args[1] == 7.5 and r.args[2] == 63 and r.args[3] == 0.5,
        "water escape must target the distant grass_block lip (7.5,63,0.5), got "
          .. tostring(r.args[1]) .. "," .. tostring(r.args[2]) .. "," .. tostring(r.args[3]))
      break
    end
  end
  assert(found, "water escape must call bot.goto_pos toward the shore lip, not blind homeward ty=-999")
  blocks.world_name = oldWorldName
end

-- Phase 20 (#165): occupied place_block hints air above, caches cell across out-of-sight retries,
-- yields to live air observation, and clears on break_block.
do
  local cfg20 = { failedUntil = {} }
  local me20 = { x = 10.5, y = 71.0, z = 4.5, nearStructure = false }
  local placedCalls = 0
  local fakeBot20 = {
    count = function() return 16 end,
    place_block = function() placedCalls = placedCalls + 1; return true end,
    mine_block = function() return true end
  }
  local blocksOcc = {
    world_name = function(x, y, z)
      if x == 10 and y == 72 and z == 4 then return "cobblestone" end
      if x == 10 and y == 73 and z == 4 then return "air" end
      return "stone"
    end
  }
  local h1, ok1 = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "cobblestone", x = 10, y = 72, z = 4 }, cfg20, me20, blocksOcc, fakeBot20, tick, function() end, function() end)
  assert(h1 and not ok1 and cfg20.lastFailure:find("(10,73,4) above it is air.", 1, true),
    "occupied rejection must hint air cell above: " .. tostring(cfg20.lastFailure))
  assert(placedCalls == 0, "occupied rejection must not call place_block")

  local blocksFar = { world_name = function() return nil end }
  local h2, ok2 = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "cobblestone", x = 10, y = 72, z = 4 }, cfg20, me20, blocksFar, fakeBot20, tick + 100, function() end, function() end)
  assert(h2 and not ok2 and cfg20.lastFailure:find("was already occupied/placed as cobblestone", 1, true),
    "out-of-sight retry of occupied cell must reject from cache: " .. tostring(cfg20.lastFailure))
  assert(placedCalls == 0, "cached occupied cell must not call place_block out of sight")

  local blocksAir = {
    world_name = function(x, y, z)
      if x == 10 and y == 72 and z == 4 then return "air" end
      return "stone"
    end
  }
  local h3, ok3 = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "cobblestone", x = 10, y = 72, z = 4 }, cfg20, me20, blocksAir, fakeBot20, tick + 200, function() end, function() end)
  assert(h3 and ok3 and placedCalls == 1, "live air observation must override cache and allow place_block")

  local h4, ok4 = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "cobblestone", x = 10, y = 72, z = 4 }, cfg20, me20, blocksFar, fakeBot20, tick + 300, function() end, function() end)
  assert(h4 and not ok4 and placedCalls == 1, "post-placement out-of-sight retry must be rejected by cache")

  local h5, ok5 = _WF.goalVerify.dispatchIdleDesignOrFree("break_block", { x = 10, y = 72, z = 4 }, cfg20, me20, blocksFar, fakeBot20, tick + 400, function() end, function() end)
  assert(h5 and ok5, "break_block must succeed out of sight on non-protected cell")
  local h6, ok6 = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "cobblestone", x = 10, y = 72, z = 4 }, cfg20, me20, blocksFar, fakeBot20, tick + 500, function() end, function() end)
  assert(h6 and ok6 and placedCalls == 2, "break_block must clear occupied cache so out-of-sight place_block succeeds again")
end

-- Phase 21 (#166): not-carrying place_block rejection lists carried placeable blocks
-- (top 8 by count) and omits non-placeable tools/food; falls back to global inventory.
do
  local me21 = { x = 10.5, y = 71.0, z = 4.5, nearStructure = false }
  local placedCalls21 = 0
  local fakeBot21 = {
    count = function() return 0 end,
    place_block = function() placedCalls21 = placedCalls21 + 1; return true end
  }
  local blocksAir21 = { world_name = function() return "air" end }
  local inv21 = {
    { item = "cobblestone", count = 64 },
    { item = "spruce_planks", count = 16 },
    { item = "iron_pickaxe", count = 1 },
    { item = "bread", count = 8 }
  }
  local okV, errV = _WF.goalVerify.validateFreePlaceBlock(10.5, 71.0, 4.5, "spruce_fence", 10, 72, 4, blocksAir21, fakeBot21, inv21)
  assert(okV == false and errV:find("Carried placeable blocks: cobblestone(64), spruce_planks(16).", 1, true),
    "not-carrying rejection must list carried placeable blocks: " .. tostring(errV))
  assert(not errV:find("iron_pickaxe", 1, true) and not errV:find("bread", 1, true),
    "not-carrying rejection must omit non-placeable tools/food: " .. tostring(errV))
  assert(placedCalls21 == 0, "not-carrying rejection must not call place_block")

  local oldInv21 = inventory
  inventory = { { item = "cobblestone", count = 8 }, { item = "spruce_fence", count = 3 } }
  local cfg21 = { failedUntil = {} }
  local h21, ok21 = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "glass", x = 10, y = 72, z = 4 }, cfg21, me21, blocksAir21, fakeBot21, tick, function() end, function() end)
  inventory = oldInv21
  assert(h21 and not ok21 and cfg21.lastFailure:find("Carried placeable blocks: cobblestone(8), spruce_fence(3).", 1, true),
    "not-carrying rejection must fall back to global inventory summary: " .. tostring(cfg21.lastFailure))
  assert(placedCalls21 == 0, "global-inventory fallback must not call place_block")
end

-- Phase 22 (#167): occupied place_block cells reject with the occupied reason even when
-- the bot carries nothing; only a genuinely open cell falls through to "not carrying".
do
  local me22 = { x = 10.5, y = 71.0, z = 4.5, nearStructure = false }
  local placedCalls22 = 0
  local fakeBot22 = {
    count = function() return 0 end,
    place_block = function() placedCalls22 = placedCalls22 + 1; return true end
  }

  -- Live-occupied cell: world_name sees cobblestone at the target.
  local blocksOcc22 = {
    world_name = function(x, y, z)
      if x == 10 and y == 72 and z == 4 then return "cobblestone" end
      if x == 10 and y == 73 and z == 4 then return "air" end
      return "stone"
    end
  }
  local cfg22 = { failedUntil = {} }
  local hA, okA = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "spruce_fence", x = 10, y = 72, z = 4 }, cfg22, me22, blocksOcc22, fakeBot22, tick, function() end, function() end)
  assert(hA and not okA and cfg22.lastFailure:find("is already occupied by cobblestone", 1, true),
    "live-occupied cell must reject with occupied reason, not not-carrying: " .. tostring(cfg22.lastFailure))
  assert(not cfg22.lastFailure:find("not carrying", 1, true),
    "live-occupied rejection must not ask the bot to craft materials: " .. tostring(cfg22.lastFailure))
  assert(placedCalls22 == 0, "occupied rejection must not call place_block")

  -- #214: occupied cell with solid above suggests an open horizontal neighbor.
  local blocksSide22 = {
    world_name = function(x, y, z)
      if x == 10 and y == 72 and z == 4 then return "cobblestone" end
      if x == 10 and y == 73 and z == 4 then return "cobblestone" end
      if x == 11 and y == 72 and z == 4 then return "air" end
      return "stone"
    end
  }
  local okSide, msgSide = _WF.goalVerify.validateFreePlaceBlock(me22.x, me22.y, me22.z, "spruce_fence", 10, 72, 4, blocksSide22, fakeBot22)
  assert(not okSide and msgSide:find("Open adjacent cell: (11,72,4).", 1, true),
    "occupied cell with solid above must suggest open horizontal neighbor: " .. tostring(msgSide))

  -- Out-of-sight cached-occupied cell: world_name returns nil, cache entry is active.
  local blocksFar22 = { world_name = function() return nil end }
  local cfg22b = {
    failedUntil = {},
    occupiedPlaceCells = { ["10,72,4"] = { block = "spruce_fence", untilTick = tick + 5000 } }
  }
  local hB, okB = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "spruce_fence", x = 10, y = 72, z = 4 }, cfg22b, me22, blocksFar22, fakeBot22, tick, function() end, function() end)
  assert(hB and not okB and cfg22b.lastFailure:find("was already occupied/placed as spruce_fence", 1, true),
    "cached-occupied cell must reject with occupied reason, not not-carrying: " .. tostring(cfg22b.lastFailure))
  assert(not cfg22b.lastFailure:find("not carrying", 1, true),
    "cached-occupied rejection must not ask the bot to craft materials: " .. tostring(cfg22b.lastFailure))
  assert(placedCalls22 == 0, "cached occupied cell must not call place_block")

  -- Open air cell with nothing carried still rejects with "not carrying".
  local blocksAir22 = {
    world_name = function(x, y, z)
      if x == 10 and y == 72 and z == 4 then return "air" end
      return "stone"
    end
  }
  local cfg22c = { failedUntil = {} }
  local hC, okC = _WF.goalVerify.dispatchIdleDesignOrFree("place_block", { name = "spruce_fence", x = 10, y = 72, z = 4 }, cfg22c, me22, blocksAir22, fakeBot22, tick, function() end, function() end)
  assert(hC and not okC and cfg22c.lastFailure:find("not carrying spruce_fence", 1, true),
    "open air cell with no carried item must reject with not-carrying: " .. tostring(cfg22c.lastFailure))
  assert(placedCalls22 == 0, "open-cell not-carrying rejection must not call place_block")
end

-- Phase 23 (#168): normalizeBuildDesign rejects unsupported torches on slabs/stairs/air
-- (Softmax stone_courtyard_well replay) while accepting full blocks, fences, wall-torches, and ground layer.
do
  local badWell, errWell = _WF.goalVerify.normalizeBuildDesign({
    palette = { C = "cobblestone", S = "oak_slab", T = "torch" },
    layers = { "CCC/C.C/CCC", "S.S/.../S.S", "T../.../..." }
  })
  assert(badWell == nil and errWell and errWell:find("puts torch on layer 3 over oak_slab", 1, true),
    "torch on oak_slab with air sides must be rejected: " .. tostring(errWell))

  local okCobble, errCobble = _WF.goalVerify.normalizeBuildDesign({
    palette = { C = "cobblestone", T = "torch" },
    layers = { "CCC", ".T." }
  })
  assert(okCobble ~= nil, "torch directly on cobblestone must be accepted: " .. tostring(errCobble))

  local badFloat, errFloat = _WF.goalVerify.normalizeBuildDesign({
    palette = { C = "cobblestone", T = "torch" },
    layers = { "C.C", ".T." }
  })
  assert(badFloat == nil and errFloat and errFloat:find("over air", 1, true),
    "floating torch over air with no solid wall must be rejected: " .. tostring(errFloat))

  local okFence, errFence = _WF.goalVerify.normalizeBuildDesign({
    palette = { F = "spruce_fence", T = "torch" },
    layers = { "F..", "T.." }
  })
  assert(okFence ~= nil, "torch atop spruce_fence must be accepted: " .. tostring(errFence))

  local okWall, errWall = _WF.goalVerify.normalizeBuildDesign({
    palette = { C = "cobblestone", T = "torch" },
    layers = { "C..", "CT." }
  })
  assert(okWall ~= nil, "wall-mounted torch beside cobblestone must be accepted: " .. tostring(errWall))

  local okGround, errGround = _WF.goalVerify.normalizeBuildDesign({
    palette = { T = "torch" },
    layers = { "T.." }
  })
  assert(okGround ~= nil, "ground-layer torch must be accepted: " .. tostring(errGround))
end

-- Phase 24 (#171): passable walk_targets/planWalkHop checks and escalating blocked build-site backoff.
do
  local oldWorldName = blocks.world_name
  local function hop(floor, feet)
    blocks.world_name = function(x, y, z)
      if y == 63 then return floor end
      if y == 64 then return feet end
      return "air"
    end
    return _WF.goalVerify.planWalkHop(0, 64, 0, 1, 64, 0, 64, 4, blocks)
  end
  assert(hop("grass_block", "snow") == true, "planWalkHop must accept snow feet")
  assert(hop("grass_block", "wall_torch") == true, "planWalkHop must accept wall_torch feet")
  local okFern, errFern = hop("fern", "air")
  assert(okFern == false and errFern:find("floor=fern", 1, true),
    "planWalkHop must reject fern floor: " .. tostring(errFern))
  local okWTF, errWTF = hop("wall_torch", "air")
  assert(okWTF == false and errWTF:find("floor=wall_torch", 1, true),
    "planWalkHop must reject wall_torch floor: " .. tostring(errWTF))
  local okCob, errCob = hop("grass_block", "cobblestone")
  assert(okCob == false and errCob:find("feet=cobblestone", 1, true),
    "planWalkHop must reject cobblestone feet: " .. tostring(errCob))
  blocks.world_name = oldWorldName

  local cfgEsc = { blockedBuildSites = {} }
  tick = 1000
  _WF.goalVerify.recordBlockedBuildSite(cfgEsc, 10, 64, 10, "occupied", nil, nil)
  assert(cfgEsc.blockedBuildSites["10,64,10"].untilTick == 5800, "first hit must use 4800 TTL")
  tick = 6000
  _WF.goalVerify.recordBlockedBuildSite(cfgEsc, 10, 64, 10, "occupied", nil, nil)
  assert(cfgEsc.blockedBuildSites["10,64,10"].untilTick == 18000,
    "second hit after expiry must escalate to 12000 TTL")
  tick = 19000
  _WF.goalVerify.recordBlockedBuildSite(cfgEsc, 10, 64, 10, "occupied", nil, nil)
  assert(cfgEsc.blockedBuildSites["10,64,10"].untilTick == 43000,
    "third hit after expiry must escalate to 24000 TTL")

  local cfgB = { failedUntil = {}, blockedBuildSites = {} }
  local fakeBotB = { build_ascii = function() return false, "site is occupied" end }
  local h1, s1 = _WF.goalVerify.dispatchIdleDesignOrFree(
    "build_design",
    { name = "garden_arch", x = 10, y = 70, z = 12, design = { palette = { C = "cobblestone" }, layers = { { "C" } } } },
    cfgB, me, blocks, fakeBotB, tick, function() end, function() end)
  assert(h1 == true and s1 == false, "first build at a site must be handled")
  local h2, s2 = _WF.goalVerify.dispatchIdleDesignOrFree(
    "build_design",
    { name = "kiln_shed", x = 10, y = 70, z = 12, design = { palette = { S = "cobblestone" }, layers = { { "S" } } } },
    cfgB, me, blocks, fakeBotB, tick, function() end, function() end)
  assert(h2 == true and s2 == false, "repeat build at a blocked site must be rejected")
  assert(cfgB.lastFailure and cfgB.lastFailure:find("omit x/y/z", 1, true),
    "blocked-site rejection must mention omit x/y/z: " .. tostring(cfgB.lastFailure))
end

-- Phase 25 (#173): site-block reasons, walk_to step-up hint, and build_road current-pos rejection.
do
  assert(_WF.goalVerify.isSiteBlockReason("Keep spruce_slab clear at -5,70,-1.") == true,
    "Keep <block> clear at <pos> must be a site block reason")
  assert(_WF.goalVerify.isSiteBlockReason("Keep existing stone clear at 3,64,5.") == true,
    "Keep existing <block> clear at <pos> must be a site block reason")
  assert(_WF.goalVerify.isSiteBlockReason("Exposed landing edge at -10,71,-2.") == true,
    "Exposed landing edge must be a site block reason")
  assert(_WF.goalVerify.isSiteBlockReason("Build too close to a completed build.") == true,
    "too close to a completed build must be a site block reason")
  assert(_WF.goalVerify.isSiteBlockReason("Design collides with existing wall.") == true,
    "collides with must be a site block reason")

  blocks.world_name = function(x, y, z)
    if y == 70 then return "dirt" end
    if y == 71 then return "grass_block" end
    return "air"
  end
  local okW, errW = _WF.goalVerify.planWalkHop(-10, 71, -2, -10, 71, -2, 64, 4, blocks)
  assert(okW == false and errW:find("Try (-10,72,-2) above grass_block.", 1, true),
    "planWalkHop must suggest stepping up above a solid walkable foot: " .. tostring(errW))

  local okR, errR = _WF.goalVerify.validateIdleBuildRoad(-10, -1, { x = -10, z = -2 })
  assert(okR == false and errR:find("under 4 blocks", 1, true)
    and errR:find("(-10,-1)", 1, true) and errR:find("4-32", 1, true),
    "build_road rejection must name current position and 4-32 range: " .. tostring(errR))
end
"""

proc main() =
  var L = newstate()
  doAssert L != nil
  defer: L.close()
  L.openlibs()
  let harnessErr = L.load(HarnessLua, "harness")
  doAssert harnessErr == "", "harness failed: " & harnessErr
  let luaDir = currentSourcePath().parentDir().parentDir() / "lua"
  let policyErr = L.loadPolicyBundle(luaDir)
  doAssert policyErr == "", "Lua policy bundle load failed: " & policyErr
  let verifyErr = L.load(VerifyLua, "verify_stranding")
  doAssert verifyErr == "", "stranding recovery verify failed: " & verifyErr
  echo "PASS stranding_recovery (#129-#134 Softmax & Snowhaven underground replays)"

main()
