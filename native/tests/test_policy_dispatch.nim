## Native test verifying native/lua/policy.lua cleanly loads and dispatches all core
## mob-handling, disaster-recovery, base-defense, and party-escort intents to `bot.*`
## with zero nil/signature errors.

import
  std/[os, strutils],
  ../lua53

const HarnessLua = """
local recorded = {}
local function rec(name, ...)
  local args = { ... }
  recorded[#recorded + 1] = { fn = name, args = args }
end

tick = 100
me = {
  name = "Racha",
  x = 0, y = 64, z = 0,
  health = 20,
  onGround = true,
  hasShieldOffhand = true,
  shieldBlocking = false,
  threatPresent = false,
  threatCreeper = false,
  threatCreeperSwelling = false,
  threatRanged = false,
  threatCount = 0,
  canSleepNow = false,
  nonOverworld = false,
  nearStructure = true,
  inFire = false,
  inWater = false,
  headInWater = false,
  inLava = false,
  nearLava = false,
  inPit = false,
  hasValuableDrop = false,
  dropCount = 0
}
players = { { id = 7, name = "Monofuel", x = 3, y = 64, z = 2 } }
inventory = {}
blocks = {}

local memStore = {
  pending_chats = {
    { key = "turn-test", senderId = 7, sender = "Monofuel", recipient = "Monofuel", actor = "Monofuel" }
  }
}
memory = {
  get = function(k) return memStore[k] end,
  set = function(k, v) memStore[k] = v end,
  append = function(k, v)
    memStore[k] = memStore[k] or {}
    memStore[k][#memStore[k] + 1] = v
  end
}

chat = {
  say = function(msg) rec("chat.say", msg) end,
  reply = function(to, msg) rec("chat.reply", to, msg) end
}
say = function(msg) rec("say", msg) end
reply = function(...) rec("reply", ...) end
whisper = function(to, msg) rec("whisper", to, msg) end

world = {
  query = function(kind, payload, radius)
    rec("world.query", kind, payload, radius)
    return 1
  end
}

llm = {
  decide = function(...) rec("llm.decide", ...) end,
  reply = function(...) rec("llm.reply", ...) end
}
ownership = {
  authority = function() return "owner" end,
  owner = function() return "Monofuel" end,
  change = function() return true, "" end
}

bot = {
  task = function() return { active = false, kind = "tkNone", status = "idle", ok = false, suspended = false } end,
  jobs = function() return {} end,
  queued = function() return {} end,
  queue = function(payload, label) rec("queue", payload, label) end,
  count = function(item) return 0 end,
  goto_pos = function(...) rec("goto_pos", ...) end,
  stop = function() rec("stop") end,
  crouch = function(ticks) rec("crouch", ticks) end,
  defend = function() rec("defend") end,
  salvage_drops = function() rec("salvage_drops") end,
  recover_death = function() rec("recover_death") end,
  base_upkeep = function() rec("base_upkeep") end,
  light_base = function(radius) rec("light_base", radius) end,
  tidy_base = function(...) rec("tidy_base", ...) end,
  tend_crops = function() rec("tend_crops") end,
  breed_animals = function(...) rec("breed_animals", ...) end,
  sleep_bed = function() rec("sleep_bed") end,
  build_near = function(...) rec("build_near", ...) end,
  build = function(kind, a, b, c) rec("build", kind, a, b, c) end,
  remodel_building = function(...) rec("remodel_building", ...) end,
  place_block = function(...) rec("place_block", ...) end,
  demolish = function(...) rec("demolish", ...) end,
  escape_underground = function() rec("escape_underground") end,
  extinguish = function() rec("extinguish") end,
  join_party = function(leader, role, goal, ore) rec("join_party", leader, role, goal, ore) end,
  eat_food = function(pref) rec("eat_food", pref) end
}

log = function() end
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
  if checkArgs then
    checkArgs(found.args)
  end
end

local function dispatch(choice, args)
  _TEST_CLEAR()
  assert(type(on_agent_action) == "function", "on_agent_action must be defined by policy.lua")
  on_agent_action("turn-test", choice, args or {})
end

-- Verify all 10 core mob/survival/base/party actions dispatch cleanly through policy.lua.

dispatch("defend", {})
assertLastCall("defend")

dispatch("salvage_drops", {})
assertLastCall("salvage_drops")

dispatch("recover_death", {})
assertLastCall("recover_death")

dispatch("base_upkeep", {})
assertLastCall("base_upkeep")

dispatch("light_base", { count = 16 })
assertLastCall("light_base", function(a) assert(a[1] == 16, "light_base radius expected 16") end)

dispatch("sleep_bed", {})
assertLastCall("sleep_bed")

dispatch("build_building", { building = "large_house" })
assertLastCall("build", function(a) assert(a[1] == "large_house", "expected large_house build") end)

dispatch("build_building", { building = "perimeter_wall" })
assertLastCall("build", function(a) assert(a[1] == "perimeter_wall", "expected perimeter_wall build") end)

dispatch("join_party", { name = "vanguard", destination = "escort" })
assertLastCall("join_party", function(a)
  assert(a[1] == "Monofuel", "expected leader Monofuel, got " .. tostring(a[1]))
  assert(a[2] == "vanguard", "expected role vanguard, got " .. tostring(a[2]))
  assert(a[3] == "escort", "expected goal escort, got " .. tostring(a[3]))
end)

dispatch("eat_food", { name = "golden_apple" })
assertLastCall("eat_food", function(a) assert(a[1] == "golden_apple", "expected golden_apple") end)

-- Both an equipped miner and a stranded walker must use the open exit.
players = {}
me.y = 32
memory.set("idle", {enabled=true, home={x=0,y=71,z=10}})
query = {survival=function() end, eatFood=function() end}
bot.mine_resource = function() error("unexpected mining") end
bot.escape_pit = function() error("unexpected pit excavation") end
blocks.world_solid = function(x,y,z) return x == -1 and y == 32 and z == 0 end
me.x, me.y, me.z, me.inWater = 56.3, 62.2, -6.9, true
blocks.world_name = function(x,y,z)
  if x == 55 and y == 62 and (z == -7 or z == -6) then return "ice" end
  if y == 64 and z == -7 then return "cobblestone" end
  return "air"
end
tick = tick + 120
update()
assertLastCall("goto_pos", function(a) assert(a[1] == 55.5 and a[2] == 63 and a[3] == -5.5) end)
me.x, me.y, me.z, me.inWater = 0, 32, 0, false
blocks.world_name = function() return "air" end
-- Attempt 0 with visible open step uses goto_pos fast-path and never triggers mine_resource/escape_pit.
for i=1,2 do
  _TEST_CLEAR()
  memory.set("stranding", nil)
  tick = tick + 120
  me.inPit = i == 2
  bot.count = function(name) return i ~= 2 and name == "iron_pickaxe" and 1 or 0 end
  update()
  assertLastCall("goto_pos", function(a) assert(a[1] == -0.5 and a[2] == 33) end)
  on_task_done("tkGoto", false, "blocked")
end
-- Once stranding records a failure, repeated update() escalates to surveyed escape_underground instead of looping goto_pos 7x.
_TEST_CLEAR()
tick = tick + 120
update()
assertLastCall("escape_underground")
memory.set("stranding", nil)
memory.set("basePlan", {mineSteps={{4,36,0},{3,35,0},{2,34,0},{1,33,0},{0,32,0}}})
blocks.world_name = function() return nil end
tick = tick + 120
update()
assertLastCall("goto_pos", function(a) assert(a[1] == 4.5 and a[2] == 36) end)
-- The last landing can be just five blocks below the street but still underground.
on_task_done("tkGoto", true, "")
me.y = 66
_TEST_CLEAR()
on_task_done("tkGoto", true, "")
assertLastCall("goto_pos", function(a) assert(a[2] == 71 and a[5] == true) end)
me.y = 32
memory.set("stranding", nil)
memory.set("basePlan", nil)
me.nearStructure = false
me.inPit = true
blocks.name = function(x,y,z) return y == 2 and "air" or "dirt" end
tick = tick + 120
update()
assertLastCall("escape_underground")
memory.set("stranding", nil)
memory.set("idle", {enabled=true})
local rescued = false
bot.escape_pit = function() rescued = true end
tick = tick + 120
update()
assert(not rescued)
memory.set("idle", {enabled=true,home={x=90,y=71,z=0}})
tick = tick + 120
update()
assert(not rescued)
me.y, me.onGround, me.inPit = 33.2, false, false
on_task_done("tkGoto", false, "blocked")
me.y, me.onGround, me.inPit = 32, true, true
tick = tick + 120
update()
assert(rescued)

-- #129, #130, #131, #133, #134: Full real stranding replay for BOTH Snowhaven & Softmax!
do
  memory.set("stranding", nil)
  memory.set("assistance_alert", nil)
  players = {}
  me.inPit = false
  me.inWater = false
  me.inLava = false
  me.nonOverworld = false
  me.onGround = true
  me.nearStructure = false
  blocks.world_solid = function() return false end
  blocks.world_name = function(x,y,z) return y <= -9 and "deepslate" or "air" end
  bot.count = function(name)
    if name == "cobbled_deepslate" then return 201 end
    if name == "iron_pickaxe" then return 4 end
    if name == "torch" then return 60 end
    if name == "bread" then return 8 end
    return 0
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
    -- Strictly validate conversation_api.nim string->string offered-action schema!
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
  tick = 50 -- simulated restart
  _TEST_CLEAR()
  update()
  on_query(3, { canSleepNow = true, isSleeping = false, health = 20, food = 20 })
  assert(#_TEST_RECORDED == 0 and alertSays == 1, "#133 halted bot must stop futile loops and never spam alert")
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
  pilotGoal = nil
end
"""

proc main() =
  ## Run the policy against a recording bot and fail on unexpected actions.
  var L = newstate()
  doAssert L != nil
  defer: L.close()
  L.openlibs()

  let harnessErr = L.load(HarnessLua, "harness")
  doAssert harnessErr == "", "harness failed: " & harnessErr
  let policyPath = currentSourcePath().parentDir().parentDir() / "lua" / "policy.lua"
  let policySrc = readFile(policyPath)
  let policyErr = L.load(policySrc & """

bot.queued = function() return {} end
itemId = function() return nil end
local playerTurns = pending
pending = {}
local oldPlayers = players
local oldCount = bot.count
bot.count = function(id) return ({["*_log"]=16, ["*_planks"]=48})[id] or 0 end
local logs, planks = totalLogsAndPlanks({spruce_log=294, oak_planks=302})
assert(logs == 310 and planks == 350)
bot.count = oldCount
idleLastStock = {oak_planks=73}
assert(dispatchIdleChoice("craft_item", {name="planks", count=16}) == false)
assert(getIdleCfg().lastFailure:find("sufficient (73)", 1, true))
memory.set("idle", nil)
memory.set("passion_project", {kind="watchtower", stage="build"})
on_task_done("tkBuild", true, "Built 42 blocks of watchtower")
on_task_done("tkBuildRoad", true, "Built a 9x9 farm with 1 tile")
assert(not (memory.get("base_milestones") or {}).watchtower)
assert(not (memory.get("base_milestones") or {}).farm_9x9)
on_task_done("tkBuild", true, "Finished building the large_house at 1, 64, -2 facing west (80 blocks placed).")
assert(memory.get("passion_project").stage == "build")
on_task_done("tkBuild", true, "Finished building the watchtower at 27, 68, -22 facing south (80 blocks placed).")
local project = memory.get("passion_project")
assert(project.stage == "plaque" and project.x == 27 and project.z == -22)
memory.set("base_milestones", nil)
memory.set("passion_project", nil)
memory.set("built_landmarks", {{name="Private workshop", kind="crafting_building"}})
local calls = 0
pilotGoal = function(key, goal, context, offered, actor)
  calls = calls + 1
  assert(actor == "" and offered.breed_animals)
  assert(context:find("Players nearby: " .. tostring(#players > 0), 1, true))
  assert(not context:find("Private workshop", 1, true))
  if calls == 2 then
    assert(context:find("start_project failed", 1, true))
    assert(context:find("light_base changed nothing", 1, true))
    assert(not offered.harvest_trees)
  end
  return true
end
idleLastHumanChatTick = tick - 1300
startIdleDecision({})
assert(calls == 1 and idleDecisionKey)
pending = playerTurns
agentPending = function() return true end
on_goal(idleDecisionKey, "breed_animals", {})
assert(#_TEST_RECORDED == 0)
agentPending = function() return false end
assert(freeForIdle())
players = {}
idleTaskActive, idleCurrentChoice = true, "start_project"
on_task_done("tkBuild", false, "no clear site")
idleTaskActive, idleCurrentChoice = true, "light_base"
on_task_done("tkLightBase", false, "No dark tiles")
tick = tick + 401
startIdleDecision({spruce_log=294,oak_planks=302})
assert(calls == 2 and idleDecisionKey)
on_goal(idleDecisionKey, "base_upkeep", {})
assert(_TEST_RECORDED[#_TEST_RECORDED].fn == "base_upkeep")
_TEST_CLEAR()
memory.set("idle", nil)
idleTaskActive, idleCurrentChoice, players, pilotGoal = false, nil, oldPlayers, nil
memory.set("built_landmarks", {{kind="stone_storage_hall"}})
for _, choice in ipairs({"build_building","craft_item"}) do
  idleLastStock = {cobblestone=96,oak_log=12}
  idleDecisionKey = "agent:idle:test"
  on_goal(idleDecisionKey, choice, {name="enchanting_building"})
  local job = _TEST_RECORDED[#_TEST_RECORDED]
  assert(job.fn == "build" and job.args[1] == "watchtower")
  idleLastStock, idleTaskActive, idleCurrentChoice = {}, false, nil
  memory.set("idle", nil)
  _TEST_CLEAR()
end
for _, kind in ipairs({"pasture","large_house"}) do
  assert(not idleBuildReady(kind,96,12,0) and idleBuildReady(kind,96,12,16))
end
memory.set("built_landmarks", {{kind="pyramid"},{kind="monument"},{kind="hanging_garden"},{kind="watchtower"},{kind="fishing_pier"}})
assert(nextLandmark() == nil)
memory.set("built_landmarks", nil)
-- Stock-gated #128 landmarks skip copper-requiring monument/pyramid when copper_block == 0.
assert(not idleLandmarkReady("monument", {cobblestone=200, oak_planks=64, copper_block=0}))
assert(nextLandmark({cobblestone=200, oak_planks=64, copper_block=0}) == "hanging_garden")
assert(nextLandmark({cobblestone=200, oak_planks=64, copper_block=10}) == "pyramid")
-- Dropped idle stock/station queries expire after 200 ticks instead of deadlocking #128.
do
  local oldQuery = query
  local stockCalls = 0
  query = {
    survival = function() return 1 end,
    craftIngredients = function() stockCalls = stockCalls + 1; return 9000 + stockCalls end
  }
  memory.set("idle", {enabled=true, quietDelayTicks=10})
  idleDecisionKey, idleStockQueryId, idleTableQuery = nil, nil, nil
  idleLastActivityTick = tick - 20
  idleLastHumanChatTick = tick - 1300
  players = {}
  update()
  assert(stockCalls == 1 and idleStockQueryId == 9001)
  tick = tick + 205
  update()
  assert(stockCalls == 2 and idleStockQueryId == 9002)
  idleTableQuery = {id=9999, args={}, sentTick=tick - 205}
  idleStockQueryId = nil
  idleLastActivityTick = tick
  update()
  assert(idleTableQuery == nil)
  idleStockQueryId, idleTableQuery = nil, nil
  query = oldQuery
  players = oldPlayers
end
-- #128: hoarding caps, raw_copper visibility, player-present initiative, preemption+resumption,
-- project completion -> next project, and unavailable-model timeout fallback.
do
  local oldPilot = pilotGoal
  local seenContext = ""
  pilotGoal = function(key, goal, context, offered, actor)
    seenContext = context
    return true
  end
  memory.set("idle", {enabled=true, quietDelayTicks=10, project="Goal: stock torches"})
  idleLastHumanChatTick = tick - 1300
  idleDecisionSentTick = tick - 500
  players = {{name="Monofuel", x=2, y=64, z=2}}
  pending = {}
  -- Player nearby still permits idle initiative when no chat turn is pending.
  startIdleDecision({raw_copper=342, copper_block=0, raw_gold=12, cobblestone=200, stone=140, stone_bricks=136, torch=72})
  assert(seenContext:find("Players nearby: true", 1, true))
  assert(seenContext:find("raw_copper=342", 1, true))
  assert(seenContext:find("copper_blocks=0", 1, true))
  assert(seenContext:find("raw_gold=12", 1, true))
  assert(seenContext:find("monument(needs 10 copper_block", 1, true))
  -- Hoarding caps reject redundant torch/stone_bricks/stone and surface setback for revision.
  assert(dispatchIdleChoice("craft_item", {name="torch", count=8}) == false)
  assert(getIdleCfg().lastFailure:find("Torch stock is sufficient", 1, true))
  assert(dispatchIdleChoice("craft_item", {name="stone_bricks", count=8}) == false)
  assert(getIdleCfg().lastFailure:find("Stone brick stock is sufficient", 1, true))
  assert(dispatchIdleChoice("smelt_item", {name="stone", count=8}) == false)
  assert(getIdleCfg().lastFailure:find("Stone stock is sufficient", 1, true))
  -- Human chat command ("stop") preempts idle and saves interruptedProject for resumption.
  local oldOwn = ownership
  ownership = { authority = function() return "full" end }
  idleTaskActive = true
  on_chat("p1", "Monofuel", "stop", "chat-stop-1", "", "")
  ownership = oldOwn
  assert(not idleTaskActive and getIdleCfg().interruptedProject == "Goal: stock torches")
  -- Permitted resumption surfaces interruptedProject in context.
  idleLastHumanChatTick = tick - 1300
  idleDecisionSentTick = tick - 500
  idleDecisionKey = nil
  startIdleDecision({raw_copper=342, copper_block=0})
  assert(seenContext:find("Interrupted project to resume", 1, true))
  -- Negative checks: unrelated task, wrong target, door-only light_base, harvest/withdraw-only bread,
  -- and custom goal with unrelated fishing MUST ALL leave goalVerified == false!
  assert(not goalMatchesVerifiedOutcome("goal:light_routes", "Goal: keep night routes lit", "tkLightBase", "light_base", true, false, "Verified 0/0 torch placements and 1/1 door closures."))
  assert(goalMatchesVerifiedOutcome("goal:light_routes", "Goal: keep night routes lit", "tkLightBase", "light_base", true, false, "Verified 2/2 torch placements and 0/0 door closures."))
  assert(not goalMatchesVerifiedOutcome("goal:shared_bread", "Goal: stock shared bread from wheat", "tkTendCrops", "tend_crops", true, false, "Harvested 6 and replanted 6."))
  assert(not goalMatchesVerifiedOutcome("goal:shared_bread", "Goal: stock shared bread from wheat", "tkBaseUpkeep", "base_upkeep", true, false, "Base upkeep done: withdrew bread for kit."))
  assert(not goalMatchesVerifiedOutcome("goal:copper_blocks", "Goal: craft copper_block reserve", "tkCraft", "craft_item", true, false, "Crafted 8 torch and kept it."))
  assert(goalMatchesVerifiedOutcome("goal:copper_blocks", "Goal: craft copper_block reserve", "tkCraft", "craft_item", true, false, "Crafted 2 copper_block and kept it."))
  assert(not goalMatchesVerifiedOutcome("goal:organize dock lanterns", "Goal: organize dock lanterns", "tkFish", "go_fishing", true, false, "Caught 2 cod."))
  assert(normalizeGoalIdentity("Goal: build:copper_beacon - raise a copper pillar at the monument plaza") == "build:copper_beacon")
  -- Shared bread verification requires actual chest readback increase in startIdleDecision.
  local cb = getIdleCfg()
  cb.goalId = "goal:shared_bread"
  cb.goalStartSharedBread = 24
  cb.goalVerified = false
  saveIdleCfg(cb)
  idleDecisionSentTick = tick - 500
  idleDecisionKey = nil
  startIdleDecision({bread = 24, wheat = 18})
  assert(getIdleCfg().goalVerified == false)
  idleDecisionSentTick = tick - 500
  idleDecisionKey = nil
  startIdleDecision({bread = 27, wheat = 9})
  assert(getIdleCfg().goalVerified == true)
  -- Reset for negative reroll-after-craft check.
  local cr = getIdleCfg()
  cr.goalId = nil; cr.goalStartSharedBread = nil; cr.goalVerified = false; cr.goalOutcome = nil
  saveIdleCfg(cr)
  -- Negative check: crafting torches for a lighting-routes goal and then rerolling args.project
  -- MUST NOT record the unlit lighting goal in completedProjects!
  local c = getIdleCfg()
  c.project = "Goal: keep night routes lit with torches"
  c.goalId = normalizeGoalIdentity(c.project)
  c.projectAction = "craft_item"
  c.goalVerified = false
  saveIdleCfg(c)
  idleTaskActive, idleCurrentChoice = true, "craft_item"
  on_task_done("tkCraft", true, "Crafted 8 torch and kept it.")
  assert(getIdleCfg().goalVerified == false)
  local oldSmelt = bot.smelt
  local smeltCalls = 0
  bot.smelt = function(item, count) smeltCalls = smeltCalls + 1; _TEST_RECORDED[#_TEST_RECORDED+1] = {fn="smelt", args={item, count}} end
  on_goal(idleDecisionKey, "smelt_item", {name="copper_ingot", count=16, project="Goal: build monument (have 17 ingot, need 90)"})
  local afterPivot = getIdleCfg()
  assert(smeltCalls == 1 and afterPivot.interruptedProject == nil)
  assert(afterPivot.completedProjects == nil or #afterPivot.completedProjects == 0)
  assert(afterPivot.goalId == "build:monument" and afterPivot.goalVerified == false)
  -- Rewording progress on the same goal preserves goalId + goalSteps without falsely completing it.
  idleTaskActive, idleCurrentChoice = true, "smelt_item"
  on_task_done("tkSmelt", true, "Loaded 16 raw_copper + 2 coal into the furnace at -30, 65, -347")
  assert(getIdleCfg().goalVerified == false and #getIdleCfg().goalSteps == 1)
  idleDecisionKey = "agent:idle:reword"
  on_goal(idleDecisionKey, "smelt_item", {name="copper_ingot", count=16, project="Goal: build monument (have 47 ingot, need 90)"})
  local afterReword = getIdleCfg()
  assert(afterReword.goalId == "build:monument" and #afterReword.goalSteps == 1 and afterReword.goalVerified == false)
  assert(afterReword.completedProjects == nil or #afterReword.completedProjects == 0)
  -- Actual verified build completion sets goalVerified=true and records completedProjects on next project transition.
  local cBuild = getIdleCfg()
  cBuild.projectAction = "start_project"
  saveIdleCfg(cBuild)
  idleTaskActive, idleCurrentChoice = true, "start_project"
  on_task_done("tkBuild", true, "Finished building the monument at 10, 64, 10 facing north (104 blocks placed).")
  assert(getIdleCfg().goalVerified == true)
  idleDecisionKey = "agent:idle:nextproj"
  on_goal(idleDecisionKey, "smelt_item", {name="gold_ingot", count=8, project="Goal: smelt raw_gold into gold_block reserve"})
  bot.smelt = oldSmelt
  local afterDone = getIdleCfg()
  assert(type(afterDone.completedProjects) == "table" and #afterDone.completedProjects == 1)
  assert(afterDone.completedProjects[1]:find("build:monument:", 1, true))
  assert(afterDone.goalId == "goal:gold_blocks" and afterDone.goalVerified == false)
  -- Unavailable model (timeout >= 600 ticks) falls back cleanly without stalling.
  idleTaskActive = false
  idleDecisionKey = "agent:idle:stalled"
  idleDecisionSentTick = tick - 605
  local oldQ, oldTend, oldLook = query, bot.tend_crops, lookAt
  local fallbackRan = false
  memory.set("base_milestones", { farm_9x9 = true })
  bot.tend_crops = function() fallbackRan = true end
  lookAt = function() end
  query = { survival = function() return 1 end, craftIngredients = function() return 9999 end }
  update()
  assert(idleDecisionKey == nil and fallbackRan)
  memory.set("base_milestones", nil)
  bot.tend_crops = oldTend
  lookAt = oldLook
  query = oldQ
  pilotGoal = oldPilot
  players = oldPlayers
  memory.set("idle", nil)
  _TEST_CLEAR()
end
memory.set("idle", {home={x=-30,y=64,z=-340}})
idleTaskActive, idleCurrentChoice = true, "advance_project"
on_task_done("tkBuild", false, "I couldn't find a flat, clear spot nearby for the monument around -30,64,-340 without hitting trees.")
assert(memory.get("rejected_sites").monument["-30,64,-340"])
assert((getIdleCfg().failedUntil.advance_project or 0) <= tick + 200)
idleSite("monument",true)
assert(_TEST_RECORDED[#_TEST_RECORDED].args[2] == -14)
idleSite("pasture",true)
assert(_TEST_RECORDED[#_TEST_RECORDED].args[2] == -30)
local innerRej = memory.get("rejected_sites") or {}
innerRej.large_house = {
  ["-30,64,-340"]="no safe footprint", ["-14,64,-340"]="no safe footprint",
  ["-30,64,-356"]="no safe footprint", ["-14,64,-356"]="no safe footprint",
  ["-46,64,-340"]="no safe footprint", ["-30,64,-324"]="no safe footprint"
}
memory.set("rejected_sites", innerRej)
assert(idleSite("large_house", true))
assert(_TEST_RECORDED[#_TEST_RECORDED].args[2] == -46 and _TEST_RECORDED[#_TEST_RECORDED].args[4] == -356)
-- Unreachable build site caches anchor in rejected_sites with short retry cooldown.
idleTaskActive, idleCurrentChoice = true, "build_building"
on_task_done("tkBuild", false, "Unfinished large_house at -8,71,-35. Couldn't reach build site for large_house around -46,64,-356.")
assert(memory.get("rejected_sites").large_house["-46,64,-356"] == "unreachable")
assert((getIdleCfg().failedUntil.build_building or 0) <= tick + 200)
-- Rejected bread craft persists failure feedback and cools craft_item down instead of looping silently.
local oldItemId = itemId
itemId = function(name) return name == "bread" and 297 or nil end
local breadCfg = getIdleCfg()
breadCfg.failedUntil.base_upkeep = tick + 600
saveIdleCfg(breadCfg)
assert(dispatchIdleChoice("craft_item", {name="bread", count=8}) == false)
assert((getIdleCfg().failedUntil.craft_item or 0) > tick)
assert((getIdleCfg().lastFailure or ""):find("Upkeep handles baking", 1, true) ~= nil)
itemId = oldItemId
-- Already-built pasture is excluded from Unbuilt structures ready & build_building offers.
do
  local oldPilot = pilotGoal
  local seenCtx, seenOff = "", nil
  pilotGoal = function(key, goal, ctx, off, actor)
    seenCtx, seenOff = ctx, off
    return true
  end
  memory.set("base_milestones", {pasture=true})
  memory.set("idle", {enabled=true, quietDelayTicks=10})
  idleLastHumanChatTick = tick - 1300
  idleDecisionSentTick = tick - 500
  players = {}
  startIdleDecision({oak_log=24, oak_planks=20, cobblestone=120, stone=140, coal=60})
  assert(not seenCtx:find("Unbuilt structures ready: .*pasture"))
  assert(seenOff and not seenOff.smelt_item)
  assert(seenOff and seenOff.build_building and not seenOff.build_building:find("pasture", 1, true))
  -- Bare 'planks' resolves to dominant log species when plank stock < 64.
  local oldId2, oldCraft, craftedItem = itemId, bot.craft, nil
  itemId = function(name) return name == "oak_planks" and 5 or nil end
  bot.craft = function(it) craftedItem = it end
  idleLastStock = {oak_log=12, oak_planks=8}
  assert(dispatchIdleChoice("craft_item", {name="planks", count=16}) ~= false)
  assert(craftedItem == "oak_planks")
  itemId, bot.craft = oldId2, oldCraft
  -- findUnfinishedBuild picks nearest site, ignores identity/name mismatch on cooldown, and rejects near-home unreachable after 2 failures.
  local oldUB = bot.unfinished_builds
  local oldMeX, oldMeY, oldMeZ, oldMeName = me.x, me.y, me.z, me.name
  me.x, me.y, me.z, me.name = 0, 71, 10, "Racha"
  memory.set("rejected_sites", nil)
  memory.set("idle", {enabled=true, home={x=0, y=71, z=10}})
  bot.unfinished_builds = function()
    return {
      {site="Monofarer/large_house/-8,71,-35", kind="large_house", x=-8, y=71, z=-35},
      {site="Monofarer/pasture/-28,71,45", kind="pasture", x=-28, y=71, z=45},
      {site="Monofarer/large_house/2,70,40", kind="large_house", x=2, y=70, z=40}
    }
  end
  local pick1 = findUnfinishedBuild(nil, getIdleCfg(), tick)
  assert(pick1 and pick1.x == 2 and pick1.z == 40)
  idleTaskActive, idleCurrentChoice = true, "build_building"
  on_task_done("tkBuild", false, "Unfinished large_house at -8,71,-35. Unable to walk the entrance route. Dead end.")
  assert(not (memory.get("rejected_sites") or {}).large_house)
  idleTaskActive, idleCurrentChoice = true, "build_building"
  on_task_done("tkBuild", false, "Unfinished large_house at -8,71,-35. Unable to walk the entrance route. Dead end.")
  assert((memory.get("rejected_sites") or {}).large_house["-8,71,-35"] == "unreachable")
  bot.unfinished_builds = oldUB
  me.x, me.y, me.z, me.name = oldMeX, oldMeY, oldMeZ, oldMeName
  -- Far-from-home dusk returns toward home first instead of calling sleep_bed 56 blocks from beds,
  -- and far-from-home 'couldn't find a bed' does not lock out sleep for 12000 ticks.
  local oldGoto = bot.goto_pos
  local sleepGoto = nil
  bot.goto_pos = function(x, y, z) sleepGoto = {x, y, z} end
  me.x, me.y, me.z = 1, 71, 43
  memory.set("idle", {enabled=true, home={x=0, y=71, z=10}})
  tick = 2000
  sleepRetryTick = 0
  idleTaskActive = false
  on_task_done("tkSleep", false, "I couldn't find a bed nearby.")
  assert(sleepRetryTick < tick + 1000)
  me.x, me.y, me.z = 2, 71, 10
  on_task_done("tkSleep", false, "I couldn't find a bed nearby.")
  assert(sleepRetryTick >= tick + 10000)
  bot.goto_pos = oldGoto
  me.x, me.y, me.z = oldMeX, oldMeY, oldMeZ
  pilotGoal = oldPilot
  players = oldPlayers
  memory.set("base_milestones", nil)
  memory.set("rejected_sites", nil)
end
do
  -- #62 crouch action, #74 worn armor/offhand, #78 base_milestones + home, #80 surface status even in water.
  local capturedHint = ""
  local oldAgentTurn = agentTurn
  agentTurn = function(agentKey, intentKey, hint, actions)
    capturedHint = tostring(hint or "")
    return true
  end
  memory.set("idle", { enabled = true, home = { x = 0, y = 71, z = 10 } })
  memory.set("base_milestones", { farm_9x9 = true, stone_storage_hall = true, large_house = true })
  on_query(999, {
    health = 20, food = 20,
    equipment = {
      head = { item = "minecraft:iron_helmet" },
      chest = { item = "minecraft:iron_chestplate" },
      legs = { item = "minecraft:iron_leggings" },
      feet = { item = "minecraft:iron_boots" },
      offhand = { item = "minecraft:shield" }
    }
  })
  local oldY, oldWater = me.y, me.inWater
  me.y, me.inWater = 71, true
  on_chat(7, "Monofuel", "How is the farm and your armor?", "turn-chat-1", "Monofuel", "Monofuel")
  assert(capturedHint:find("head=iron_helmet", 1, true), "#74 missing helmet: " .. capturedHint)
  assert(capturedHint:find("offhand=shield", 1, true), "#74 missing offhand: " .. capturedHint)
  assert(capturedHint:find("9x9 irrigated crop farm", 1, true), "#78 missing farm milestone: " .. capturedHint)
  assert(capturedHint:find("stone_storage_hall", 1, true), "#78 missing storage hall: " .. capturedHint)
  assert(capturedHint:find("Base home: (0, 71, 10)", 1, true), "#78 missing home coords: " .. capturedHint)
  assert(capturedHint:find("ABOVE GROUND on the surface", 1, true), "#80 missing surface note while inWater: " .. capturedHint)
  -- #103: Static tutorial rules moved out of per-turn Companion context into cached conversation.md.
  assert(not capturedHint:find("Early-game survival basics", 1, true), "#103 static tutorial wall leaked into per-turn hint: " .. capturedHint)
  assert(#capturedHint < 900, "#103 per-turn hint should stay compact, got len=" .. tostring(#capturedHint))
  me.y, me.inWater = 20, false
  on_chat(7, "Monofuel", "Where are you?", "turn-chat-2", "Monofuel", "Monofuel")
  assert(capturedHint:find("UNDERGROUND / IN A CAVE", 1, true), "#80 missing underground note: " .. capturedHint)
  -- #92: Live BaseAudit defects surface in on_chat & idle context, unconditionally lock out autonomous builds
  -- (even when repair is on cooldown or missing supplies), resist partial/unrelated clean scans, block fallback
  -- builds, preserve human orders, and cleanly resume building once authoritative verification passes.
  on_task_done("tkTidyBase", false, "1-block crawl mob breach at 14,70,-14; masonry hole at -1,66,22")
  local bd = memory.get("base_defects")
  assert(type(bd) == "table" and bd.count == 2, "#92 expected 2 recorded base_defects")
  on_chat(7, "Monofuel", "How is the base?", "turn-chat-3", "Monofuel", "Monofuel")
  assert(capturedHint:find("Active base defects (2):", 1, true), "#92 missing defect telemetry in on_chat: " .. capturedHint)
  local sawDefectInIdle, sawBuildLocked, sawCooldownLocked = false, false, false
  local oldPilot2 = pilotGoal
  local oldCount2 = bot.count
  local oldOnG = me.onGround
  local oldMX, oldMY, oldMZ = me.x, me.y, me.z
  local oldTidy = bot.tidy_base
  local tidyCalls = {}
  bot.tidy_base = function(r, mode) tidyCalls[#tidyCalls + 1] = { r = r, mode = mode } end
  me.x, me.y, me.z, me.onGround = 0, 71, 10, true
  memory.set("passion_project", { name = "Beacon", kind = "monument", stage = "build" })
  bot.count = function(id) return (id == "dirt" and 16) or (id == "cobblestone" and 200) or (id == "*_log" and 64) or (id == "*_planks" and 64) or 0 end
  pilotGoal = function(key, goal, context, offered, actor)
    sawDefectInIdle = context:find("Active base defects (2):", 1, true) ~= nil
    sawBuildLocked = (offered.tidy_base ~= nil) and (offered.build_building == nil)
      and (offered.start_project == nil) and (offered.advance_project == nil)
    return true
  end
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  assert(sawDefectInIdle, "#92 missing defect telemetry in idle context")
  assert(sawBuildLocked, "#92 build_building/start_project/advance_project must be locked out while defects > 0")

  -- #92 Gap 1: Cooldown / unavailable repair (no dirt, no torches, tidy_base & light_base on cooldown)
  -- MUST STILL lock out autonomous build_building, start_project, and advance_project!
  tick = tick + 500
  local icfg = memory.get("idle")
  icfg.failedUntil = { tidy_base = tick + 2000, light_base = tick + 2000 }
  memory.set("idle", icfg)
  bot.count = function(id) return (id == "cobblestone" and 200) or (id == "*_log" and 64) or (id == "*_planks" and 64) or 0 end
  pilotGoal = function(key, goal, context, offered, actor)
    sawCooldownLocked = (offered.tidy_base == nil) and (offered.light_base == nil)
      and (offered.build_building == nil) and (offered.start_project == nil) and (offered.advance_project == nil)
    return true
  end
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  assert(sawCooldownLocked, "#92 new builds/projects must stay locked out even when tidy_base & light_base are on cooldown/unavailable")

  -- #92 Fallback dispatch (useLlm=false): when repair is on cooldown/unavailable, fallback NEVER dispatches
  -- build_building / start_project / advance_project!
  _TEST_CLEAR()
  tidyCalls = {}
  icfg.useLlm = false
  memory.set("idle", icfg)
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  for _, e in ipairs(_TEST_RECORDED) do
    assert(e.fn ~= "build" and e.fn ~= "build_near",
      "#92 fallback must not dispatch new builds during cooldown lockout, got " .. tostring(e.fn))
  end

  -- #92/#94 Fallback dispatch when repair IS ready: seals 1-block crawl breach via place_block first,
  -- then after repair completes re-audits via tidy_base(breach)!
  _TEST_CLEAR()
  tidyCalls = {}
  icfg.failedUntil = {}
  icfg.lastRun = {}
  memory.set("idle", icfg)
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  local sawRepairPlace = false
  for _, e in ipairs(_TEST_RECORDED) do
    if e.fn == "place_block" and e.args[1] == 14 and e.args[2] == 70 and e.args[3] == -14 then
      sawRepairPlace = true
    end
  end
  assert(sawRepairPlace, "#94 fallback should seal 1-block crawl breach via place_block first")
  on_task_done("tkPlace", true, "Placed cobblestone at 14,70,-14.")

  -- #92 on_goal guard: LLM hallucinating build_building while defects active must be rejected and fall back safely!
  _TEST_CLEAR()
  tidyCalls = {}
  icfg.useLlm = true
  icfg.lastRun = {}
  memory.set("idle", icfg)
  idleDecisionKey = "agent:idle:test92"
  on_goal("agent:idle:test92", "build_building", { building = "watchtower" })
  for _, e in ipairs(_TEST_RECORDED) do
    assert(e.fn ~= "build" and e.fn ~= "build_near",
      "#92 on_goal must not start build_building while base_defects remain active")
  end
  assert(#tidyCalls >= 1 and tidyCalls[#tidyCalls].mode == "breach",
    "#92 on_goal fallback should re-audit via tidy_base(breach) after crawl breach repair")

  -- #64 Ordinary player remodel_building action dispatches bot.remodel_building (never build_building)!
  _TEST_CLEAR()
  on_agent_action("turn-test", "remodel_building", { x = -11, y = 71, z = 37 })
  local sawRemodel = false
  for _, e in ipairs(_TEST_RECORDED) do
    if e.fn == "remodel_building" and e.args[1] == -11 and e.args[2] == 71 and e.args[3] == 37 then
      sawRemodel = true
    end
    assert(e.fn ~= "build", "#64 remodel_building must never call build_building")
  end
  assert(sawRemodel, "#64 remodel_building player request must call bot.remodel_building")
  humanRequestedTask = false
  actionInFlight = false

  -- #92 Gap 2: Partial "No shallow", surface bank fills, yard pit clean, and unrelated narrow "audit" scan
  -- MUST NEVER clear an unresolved mob breach!
  on_task_done("tkTidyBase", true, "No shallow pits found.")
  assert((memory.get("base_defects") or {}).count == 2, "#92 partial 'No shallow' must NOT clear unresolved defects")
  on_task_done("tkTidyBase", true, "No enclosed pits identified in the surveyed yard.")
  assert((memory.get("base_defects") or {}).count == 2, "#92 yard pit clean scan must NOT clear unresolved breach/masonry")
  on_task_done("tkTidyBase", true, "Verified 0 bank fills within reach. 0 pending.")
  assert((memory.get("base_defects") or {}).count == 2, "#92 surface bank fill must NOT clear unresolved breach/masonry")
  on_task_done("tkTidyBase", true, "No isolated masonry, unsupported portal bars or track faults found in this survey.")
  assert((memory.get("base_defects") or {}).count == 1, "#92 narrow masonry audit clears masonry only, leaving unresolved breach active")

  -- #92 Human orders MUST remain completely unblocked even while autonomous builds are locked out!
  _TEST_CLEAR()
  on_agent_action("turn-test", "build_building", { building = "large_house" })
  local sawHumanBuild = false
  for _, e in ipairs(_TEST_RECORDED) do
    if e.fn == "build" and e.args[1] == "large_house" then sawHumanBuild = true end
  end
  assert(sawHumanBuild, "#92 human build order must bypass autonomous lockout")
  humanRequestedTask = false
  actionInFlight = false

  -- #92 Valid repair resumption: authoritative clean breach audit clears breach and unlocks autonomous building!
  on_task_done("tkTidyBase", true, "No mob breaches, building enclosure leaks, isolated masonry, unsupported portal bars or track faults found in this breach audit.")
  assert((memory.get("base_defects") or {}).count == 0, "#92 authoritative clean breach audit must reset base_defects count to 0")
  tick = tick + 500
  local sawResumed = false
  memory.set("passion_project", nil)
  memory.set("base_milestones", {})
  pilotGoal = function(key, goal, context, offered, actor)
    sawResumed = (offered.build_building ~= nil)
    return true
  end
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  assert(sawResumed, "#92 build_building must resume cleanly once base_defects are genuinely resolved")

  -- #92 Yard + dark cavity defects require matching light_base + full yard verification before clearing!
  on_task_done("tkTidyBase", false, "Verified 1 fills. 2 pending, 1 dark and 1 open or protected depressions deferred.")
  local bdYard = memory.get("base_defects")
  assert(type(bdYard) == "table" and bdYard.count == 2, "#92 yard+dark failure should record both yard and lighting defects")
  on_task_done("tkLightBase", true, "Verified 1/1 torch placements.")
  assert((memory.get("base_defects") or {}).count == 1, "#92 light_base clears lighting only while yard remains unresolved")
  on_task_done("tkTidyBase", true, "No shallow pits found.")
  assert((memory.get("base_defects") or {}).count == 1, "#92 partial 'No shallow' must NOT clear unresolved yard defect")
  on_task_done("tkTidyBase", true, "Verified 2 fill blocks. 0 planned blocks remain.")
  assert((memory.get("base_defects") or {}).count == 0, "#92 full yard verification with 0 remaining clears yard defect")

  bot.tidy_base = oldTidy
  pilotGoal, bot.count, me.onGround = oldPilot2, oldCount2, oldOnG
  me.x, me.y, me.z = oldMX, oldMY, oldMZ
  me.y, me.inWater = oldY, oldWater
  agentTurn = oldAgentTurn
  -- #71: Backend errors in on_agent_reply must surface explicit player-facing feedback instead of failing silently.
  local spokenErr = ""
  local oldSay = say
  say = function(msg) spokenErr = tostring(msg or "") end
  on_agent_reply("agent:err-test", { error = "HTTP 502 Bad Gateway" })
  assert(spokenErr:find("backend hit an error", 1, true), "#71 replyObj.error must speak explicit error feedback")
  say = oldSay
  memory.set("base_milestones", nil)
  memory.set("base_defects", nil)
  _TEST_CLEAR()
  on_agent_action("turn-test", "crouch", { count = 4 })
  local sawCrouch = false
  for _, e in ipairs(_TEST_RECORDED) do
    if e.fn == "crouch" and e.args[1] == 80 then sawCrouch = true end
  end
  assert(sawCrouch, "#62 crouch must call bot.crouch(80)")
  -- Regression: custom one-shot ascii:* entries must never be auto-resumed as default "house".
  local oldUB2 = bot.unfinished_builds
  bot.unfinished_builds = function()
    return {{ site = "Wayfarer/ascii:hull_east_n/12,70,30", kind = "ascii:hull_east_n", x = 12, y = 70, z = 30 }}
  end
  assert(findUnfinishedBuild(nil, {}, 100) == nil, "ascii:* entries must be skipped by autonomous unfinished resume")
  bot.unfinished_builds = oldUB2
end
memory.set("idle",nil)
_TEST_CLEAR()
pending = playerTurns
""", "policy.lua")
  doAssert policyErr == "", "policy.lua load failed: " & policyErr
  let convPrompt = readFile(currentSourcePath().parentDir().parentDir() / "prompts" / "conversation.md")
  doAssert "Never claim you crouched" in convPrompt
  doAssert "Early-game survival basics:" in convPrompt
  doAssert "lookup_minecraft_fact" in convPrompt
  doAssert "Never use `build_building`" in convPrompt
  let verifyErr = L.load(VerifyLua, "verify")
  doAssert verifyErr == "", "policy dispatch verify failed: " & verifyErr


main()
