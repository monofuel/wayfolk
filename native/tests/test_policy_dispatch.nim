## Verify survival and player actions dispatch through the Lua policy.

import
  std/[os, strutils],
  ../lua53,
  ./lua_test_helper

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
"""

proc main() =
  ## Run the policy against a recording bot and fail on unexpected actions.
  var L = newstate()
  doAssert L != nil
  defer: L.close()
  L.openlibs()

  let harnessErr = L.load(HarnessLua, "harness")
  doAssert harnessErr == "", "harness failed: " & harnessErr
  let luaDir = currentSourcePath().parentDir().parentDir() / "lua"
  let policyErr = L.loadPolicyBundle(luaDir, """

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
    assert(offered.harvest_trees ~= nil and context:find("logs=294", 1, true))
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
  assert(job == nil, "A rejected choice must leave the next decision to the model")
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
  -- #103/#142 Prompt diet: static rules live in cached IdleSystemPrompt and stock/completed fields are deduplicated.
  assert(not seenContext:find("Included in totals", 1, true), "logs/planks must not be repeated in dynamic tail")
  assert(not seenContext:find("Upkeep stocks bread", 1, true), "static bread rule belongs in cached system prefix")
  assert(not seenContext:find("Raw copper smelts", 1, true), "static smelting rule belongs in cached system prefix")
  assert(not seenContext:find("smelt raw_copper->", 1, true), "copper smelting tutorial must not repeat per landmark")
  assert(not seenContext:find("Completed projects:", 1, true), "completed projects must be deduplicated with milestones")
  assert(seenContext:find("bread=", 1, true) and seenContext:find("shared=", 1, true) and seenContext:find("hand=", 1, true),
    "deduplicated stock must retain shared vs on-hand distinction")
  assert(#seenContext < 1400, "deduplicated dynamic idle snapshot should stay compact, got " .. tostring(#seenContext))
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
  -- Nearby threats defer work; a distant zombie permits fallback crop work.
  idleTaskActive = false
  idleDecisionKey = "agent:idle:stalled"
  idleDecisionSentTick = tick - 605
  local oldQ, oldTend, oldLook = query, bot.tend_crops, lookAt
  local fallbackRan = false
  memory.set("base_milestones", { farm_9x9 = true })
  bot.tend_crops = function() fallbackRan = true end
  lookAt = function() end
  query = { survival = function() return 1 end, craftIngredients = function() return 9999 end }
  me.threatPresent, me.threatDist = true, 8
  assert(not freeForIdle())
  me.threatDist = 17.5
  update()
  me.threatPresent, me.threatDist = false, nil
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
idleTaskActive, idleCurrentChoice = true, "build_design"
on_task_done("tkBuild", false, "Unfinished ascii:workshop at -32,64,-353. Unable to walk the entrance route.")
assert(getIdleCfg().failedUntil["resume:ascii:workshop/-32,64,-353"] > tick)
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
  -- Live defects stay visible to the model, while independent construction remains available.
  -- Unrelated clean scans cannot clear defects, and deterministic fallback still prioritizes repairs.
  on_task_done("tkTidyBase", false, "1-block crawl mob breach at 14,70,-14; masonry hole at -1,66,22")
  local bd = memory.get("base_defects")
  assert(type(bd) == "table" and bd.count == 2, "#92 expected 2 recorded base_defects")
  on_chat(7, "Monofuel", "How is the base?", "turn-chat-3", "Monofuel", "Monofuel")
  assert(capturedHint:find("Active base defects (2):", 1, true), "#92 missing defect telemetry in on_chat: " .. capturedHint)
  local sawDefectInIdle, sawBuildOffered, sawBuildDuringCooldown = false, false, false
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
    sawBuildOffered = (offered.tidy_base ~= nil) and (offered.build_building ~= nil) and (offered.advance_project ~= nil)
    return true
  end
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  assert(sawDefectInIdle, "#92 missing defect telemetry in idle context")
  assert(sawBuildOffered, "Offer repair and independent construction when both are feasible")

  -- A repair on cooldown does not block unrelated work.
  tick = tick + 500
  local icfg = memory.get("idle")
  icfg.failedUntil = { tidy_base = tick + 2000, light_base = tick + 2000 }
  memory.set("idle", icfg)
  bot.count = function(id) return (id == "cobblestone" and 200) or (id == "*_log" and 64) or (id == "*_planks" and 64) or 0 end
  pilotGoal = function(key, goal, context, offered, actor)
    sawBuildDuringCooldown = (offered.tidy_base == nil) and (offered.light_base == nil)
      and (offered.build_building ~= nil) and (offered.advance_project ~= nil)
    return true
  end
  startIdleDecision({ cobblestone = 200, spruce_log = 64, spruce_planks = 64 })
  assert(sawBuildDuringCooldown, "Unrelated builds stay available while repairs are on cooldown")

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

  -- An unoffered building should not cause an unrelated fallback action.
  idleBuildings = {}
  _TEST_CLEAR()
  tidyCalls = {}
  icfg.useLlm = true
  icfg.lastRun = {}
  memory.set("idle", icfg)
  idleDecisionKey = "agent:idle:test92"
  on_goal("agent:idle:test92", "build_building", { building = "watchtower" })
  for _, e in ipairs(_TEST_RECORDED) do
    assert(e.fn ~= "build" and e.fn ~= "build_near",
      "An unoffered building must not start")
  end
  assert(#tidyCalls == 0)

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

  -- Thin Reflex Lua (#128): non-emergency needsFill (dirt<4) and optional gear upgrade MUST pass through to LLM as hints
  -- instead of hijacking into base_upkeep; only true inventory overflow (>=34) auto-stashes!
  do
    local oldPilot2, oldUpkeep, oldInv = pilotGoal, bot.base_upkeep, inventory
    local pilotCalls, upkeepCalls, lastHintCtx, lastOffered = 0, 0, "", nil
    pilotGoal = function(key, goal, ctx, off)
      pilotCalls = pilotCalls + 1; lastHintCtx = ctx; lastOffered = off; return true
    end
    bot.base_upkeep = function() upkeepCalls = upkeepCalls + 1; return true end
    memory.set("basePlan", {})
    memory.set("base_milestones", {})
    memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 64, z = 0 } })
    me.x, me.y, me.z = 0, 64, 0
    inventory = { { item = "oak_planks", count = 32 } }
    idleDecisionKey = nil
    idleDecisionSentTick = tick - 500
    idleLastHumanChatTick = tick - 1300
    startIdleDecision({ dirt = 64, diamond = 8, oak_log = 48, oak_planks = 96, cobblestone = 64 })
    assert(pilotCalls == 1 and upkeepCalls == 0, "needsFill and gear upgrade must NOT hijack LLM into base_upkeep")
    assert(lastHintCtx:find("low dirt on hand", 1, true) and lastHintCtx:find("gear upgrade available", 1, true),
      "hints must surface low dirt and gear upgrade to LLM: " .. tostring(lastHintCtx))
    assert(lastOffered and lastOffered.harvest_trees ~= nil, "relaxed Lua gate must still offer harvest_trees to LLM")
    assert(lastOffered and lastOffered.tend_crops == nil, "missing farmBed must skip tend_crops cleanly")
    -- Missing farmBed background tkTendCrops sets persistent backoff + honest lastFailure (no tick+1 loop).
    idleTaskActive = false
    on_task_done("tkTendCrops", true, "No marked crop bed found. Left scattered plants alone.")
    local cFarm = getIdleCfg()
    assert((cFarm.failedUntil.tend_crops or 0) >= tick + 2400, "missing crop bed must back off tend_crops")
    assert((cFarm.lastFailure or ""):find("build_farm", 1, true), "missing crop bed must surface build_farm hint")
    -- Persistent LLM selfPlan survives across turns and updates cleanly when the model authors a new plan.
    on_goal(idleDecisionKey, "breed_animals", { project = "Scout north ridge then build lantern lookout" })
    local cPlan = getIdleCfg()
    assert(cPlan.selfPlan == "Scout north ridge then build lantern lookout", "selfPlan must persist from LLM project note")
    assert(cPlan.activeIntent ~= nil and cPlan.activeIntent ~= "", "activeIntent must persist")
    idleTaskActive = false; idleDecisionKey = nil; idleDecisionSentTick = tick - 500
    startIdleDecision({ oak_planks = 32, cobblestone = 32 })
    assert(lastHintCtx:find("Self-plan: Scout north ridge then build lantern lookout", 1, true),
      "dynamic idle prompt must surface persistent Self-plan")
    -- True inventory overflow (>=34 slots) still triggers reflex anti-overflow base_upkeep!
    inventory = {}
    for i = 1, 34 do inventory[i] = { item = "cobblestone", count = 64 } end
    idleTaskActive = false; idleDecisionKey = nil; idleDecisionSentTick = tick - 500
    startIdleDecision({ cobblestone = 64 })
    assert(upkeepCalls == 1, "inventory overflow (>=34 slots) must still auto-stash via base_upkeep")
    pilotGoal, bot.base_upkeep, inventory = oldPilot2, oldUpkeep, oldInv
  end
end
  -- Phase 6 (#128): free idle ticks go straight to the LLM stock query; no pre-LLM
  -- tend_crops/tidy_base hijacks, and completed background harvests stamp the cooldown.
  do
    local oldQ, oldTend, oldTidy, oldPending, oldLook = query, bot.tend_crops, bot.tidy_base, pending, lookAt
    local craftCalls, tendCalls, tidyCalls = 0, 0, 0
    lookAt = function() end
    query = { survival = function() return 1 end, craftIngredients = function() craftCalls = craftCalls + 1; return 9999 end }
    bot.tend_crops = function() tendCalls = tendCalls + 1 end
    bot.tidy_base = function() tidyCalls = tidyCalls + 1 end
    pending = {}
    memory.set("basePlan", { farmBed = { x = 0, y = 70, z = 0 } })
    memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 64, z = 0 } })
    me.x, me.y, me.z = 0, 64, 0
    idleTaskActive, idleCurrentChoice = false, nil
    idleDecisionKey, idleDecisionSentTick = nil, nil
    idleStockQueryId, idleStockQueryTick = nil, nil
    idleTableQuery = nil
    idleLastHumanChatTick = tick - 5000
    idleLastActivityTick = tick - 5000
    update() -- seed botSpawnTick on first pass
    tick = tick + 6000
    idleStockQueryId, idleStockQueryTick = nil, nil
    idleLastActivityTick = tick - 5000
    idleLastHumanChatTick = tick - 5000
    _TEST_CLEAR()
    update()
    assert(craftCalls >= 1, "free idle tick must reach the LLM via query.craftIngredients")
    assert(tendCalls == 0 and tidyCalls == 0, "idle must not hijack into tend_crops or tidy_base")
    -- Completed background tkTendCrops stamps the tend_crops cooldown cleanly.
    idleTaskActive = false
    on_task_done("tkTendCrops", true, "Tended the crops.")
    assert(getIdleCfg().lastRun.tend_crops == tick, "background harvest must stamp lastRun.tend_crops")
    query, bot.tend_crops, bot.tidy_base, pending, lookAt = oldQ, oldTend, oldTidy, oldPending, oldLook
    memory.set("basePlan", nil)
    memory.set("idle", nil)
  end
  -- Phase 7 (#128): place_sign/build_road are offered with proper stock, dispatched cleanly,
  -- and smelt_item is offered for decorative/food materials (sand, clay, raw meat).
  do
    local oldPilot, oldSign, oldRoad, oldWorldName, oldSleep = pilotGoal, bot.place_sign, bot.build_road, blocks.world_name, me.canSleepNow
    local signCalls, roadCalls, lastOffered = {}, {}, nil
    -- Return true so startIdleDecision records the offer and skips pickFallbackIdle dispatch.
    pilotGoal = function(key, goal, ctx, offered, actor) lastOffered = offered; return true end
    bot.place_sign = function(x, y, z, l1, l2, l3, l4) signCalls[#signCalls+1] = {x=x,y=y,z=z,l1=l1,l2=l2,l3=l3,l4=l4} end
    bot.build_road = function(x1, z1, x2, z2) roadCalls[#roadCalls+1] = {x1=x1,z1=z1,x2=x2,z2=z2} end
    me.x, me.y, me.z = 0, 64, 0
    me.canSleepNow = false
    memory.set("idle", { enabled = true, quietDelayTicks = 10, home = { x = 0, y = 64, z = 0 } })
    idleTaskActive, idleCurrentChoice = false, nil
    idleDecisionKey, idleDecisionSentTick = nil, tick - 5000
    idleStockQueryId, idleStockQueryTick = nil, nil
    idleTableQuery = nil
    idleLastHumanChatTick = tick - 5000
    idleLastActivityTick = tick - 5000

    -- Offers: wood stock -> place_sign; cobble stock in daytime -> build_road; sand -> smelt_item.
    -- #202: build_road needs a CARRIED shovel, so carry one alongside the stock.
    inventory = { { item = "stone_shovel", count = 1 } }
    startIdleDecision({ oak_planks = 10, cobblestone = 20, coal = 60, stone = 140, sand = 8, stone_shovel = 1 })
    assert(lastOffered and lastOffered.place_sign ~= nil, "place_sign must be offered with wood stock")
    assert(lastOffered and lastOffered.build_road ~= nil, "build_road must be offered in daytime with cobble stock")
    assert(lastOffered and lastOffered.smelt_item ~= nil, "smelt_item must be offered with sand stock")

    -- Reset call counters: startIdleDecision above may have dispatched a fallback choice.
    signCalls, roadCalls = {}, {}

    -- place_sign dispatches sanitized plaque lines.
    _TEST_CLEAR()
    dispatchIdleChoice("place_sign", { name = "Home|Wayfarer", x = 2, y = 64, z = 0 })
    assert(#signCalls == 1 and signCalls[1].l1 == "Home" and signCalls[1].l2 == "Wayfarer",
      "place_sign must dispatch sanitized plaque lines")

    -- Protected blocks and far targets are rejected with clear feedback.
    blocks.world_name = function() return "chest" end
    assert(dispatchIdleChoice("place_sign", { name = "Home", x = 2, y = 64, z = 0 }) == false
      and (getIdleCfg().lastFailure or ""):find("rejected:", 1, true), "protected block must reject place_sign")
    blocks.world_name = oldWorldName
    assert(dispatchIdleChoice("place_sign", { name = "Home", x = 20, y = 64, z = 0 }) == false
      and (getIdleCfg().lastFailure or ""):find("rejected:", 1, true), "far target must reject place_sign")

    -- build_road dispatches clamped coordinates and rejects short roads.
    _TEST_CLEAR()
    dispatchIdleChoice("build_road", { x = 20, z = 0 })
    assert(#roadCalls == 1 and roadCalls[1].x1 == 0 and roadCalls[1].z1 == 0
      and roadCalls[1].x2 == 20 and roadCalls[1].z2 == 0, "build_road must dispatch destination coords")
    dispatchIdleChoice("build_road", { x = 50, z = 0 })
    assert(#roadCalls == 2 and roadCalls[2].x2 == 32, "build_road must clamp to 32 blocks")
    assert(dispatchIdleChoice("build_road", { x = 2, z = 0 }) == false
      and (getIdleCfg().lastFailure or ""):find("rejected:", 1, true), "short road must reject")

    -- build_road is hidden at night.
    me.canSleepNow = true
    idleDecisionSentTick = tick - 5000
    startIdleDecision({ oak_planks = 10, cobblestone = 20 })
    assert(lastOffered == nil or lastOffered.build_road == nil, "build_road must be hidden at night")
    me.canSleepNow = oldSleep

    -- smelt_item is offered for raw food when ores are absent.
    idleDecisionSentTick = tick - 5000
    startIdleDecision({ beef = 4, coal = 60, stone = 140 })
    assert(lastOffered and lastOffered.smelt_item ~= nil, "smelt_item must be offered with raw food stock")

    pilotGoal, bot.place_sign, bot.build_road, blocks.world_name = oldPilot, oldSign, oldRoad, oldWorldName
    memory.set("idle", nil)
  end
memory.set("idle",nil)
_TEST_CLEAR()
pending = playerTurns
""")
  doAssert policyErr == "", "policy bundle load failed: " & policyErr
  let convPrompt = readFile(currentSourcePath().parentDir().parentDir() / "prompts" / "conversation.md")
  doAssert "Never claim you crouched" in convPrompt
  doAssert "Early-game survival basics:" in convPrompt
  doAssert "lookup_minecraft_fact" in convPrompt
  doAssert "Never use `build_building`" in convPrompt
  let verifyErr = L.load(VerifyLua, "verify")
  doAssert verifyErr == "", "policy dispatch verify failed: " & verifyErr


main()
