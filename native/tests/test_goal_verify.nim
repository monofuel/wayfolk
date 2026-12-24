## Unit tests for #215/#216: night walk guard bounds, server-refused place/mine backoffs, and smelt hints.

import
  std/os,
  ../lua53,
  ./lua_test_helper

const HarnessLua = """
local memStore = {}
memory = {
  get = function(k) return memStore[k] end,
  set = function(k, v) memStore[k] = v end
}
tick = 1000
me = { name = "Wayfarer", x = -30, y = 64, z = -340, health = 20, onGround = true }
players = {}
inventory = {}
drops = {}
blocks = { name = function() return "air" end, world_solid = function() return false end }
bot = {
  task = function() return { active = false, kind = "tkNone", status = "idle" } end,
  jobs = function() return {} end,
  queued = function() return {} end
}
log = function() end
say = function() end
reply = function() end
ownership = {
  allowed = function() return true end,
  is_owner = function() return true end,
  authority = function() return "owner" end,
  change = function() return true, "" end
}
"""

block goalVerifyNightWalkBoundsAndSupportBackoff:
  var L = newstate()
  doAssert L != nil
  L.openlibs()
  defer: L.close()

  let harnessErr = L.load(HarnessLua, "harness")
  doAssert harnessErr == "", "harness load failed: " & harnessErr

  let luaDir = currentSourcePath().parentDir().parentDir() / "lua"
  let checks = """
    -- (a) Night walk guard keeps the dawn prefix and adds target distance + safe home bounds.
    local cfgA = { home = { x = -30, y = 64, z = -340 } }
    local msgA = _WF.goalVerify.nightWalkGuard(-30, -340, -30, 64, -310, cfgA, 1000, true)
    assert(msgA ~= nil, "night target 30 blocks from home must be refused at night")
    assert(msgA:find("Wait for dawn before walking farther than 22 blocks from home (-30,64,-340)", 1, true),
      "guard must keep the exact dawn prefix: " .. tostring(msgA))
    assert(msgA:find("is 30 blocks away", 1, true), "guard must state target distance: " .. tostring(msgA))
    assert(msgA:find("stay within X=-52..-8, Z=-362..-318", 1, true),
      "guard must give concrete safe home bounds: " .. tostring(msgA))

    -- (b) no-valid-support-face tkPlace failure records the blocked site and backs off place_block.
    local cfgB = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
    local okB = _WF.goalVerify.recordUnreachablePlaceFailure(cfgB, "tkPlace",
      "Could not place spruce_fence at -13, 72, 6: no valid support face to place spruce_fence at BlockPos{x=-13, y=72, z=6}.",
      1000, nil)
    assert(okB == true, "no-support tkPlace failure must be handled")
    local siteB = cfgB.blockedBuildSites["-13,72,6"]
    assert(siteB and siteB.reason == "no valid support face",
      "failure must record -13,72,6 as no valid support face")
    assert(cfgB.failedUntil.place_block >= 1000 + 400,
      "failure must back off place_block by at least 400 ticks")

    -- (c) build_design catalog descriptions remind about lantern support.
    assert(_WF.catalog.ACTIONS.build_design:find("lantern", 1, true),
      "chat build_design description must mention lantern support")
    assert(_WF.catalog.IDLE_ACTIONS.build_design:find("lantern", 1, true),
      "idle build_design description must mention lantern support")

    -- (d) #216: server-refused "block was not placed" tkPlace failure records site + backs off.
    local cfgD = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
    local okD = _WF.goalVerify.recordUnreachablePlaceFailure(cfgD, "tkPlace",
      "Could not place lantern at -5, 72, 4: block was not placed at BlockPos{x=-5, y=72, z=4}.",
      1000, nil)
    assert(okD == true, "block-was-not-placed tkPlace failure must be handled")
    local siteD = cfgD.blockedBuildSites["-5,72,4"]
    assert(siteD and siteD.reason == "block was not placed",
      "failure must record -5,72,4 as block was not placed")
    assert(cfgD.failedUntil.place_block >= 1400,
      "failure must back off place_block by at least 400 ticks")

    -- (e) #216: protected-block tkMine refusal backs off break_block.
    local cfgE = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
    local okE = _WF.goalVerify.recordUnreachablePlaceFailure(cfgE, "tkMine",
      "Refused to break protected block stone_bricks at -4, 71, -4.", 1000, nil)
    assert(okE == true, "protected tkMine refusal must be handled")
    assert(cfgE.failedUntil.break_block >= 1600,
      "protected tkMine refusal must back off break_block by at least 600 ticks")

    -- (f) #216: smelt rejection hints the prerequisite step for crafted blocks.
    local botF = { count = function() return 0 end }
    local cfgF = { failedUntil = {}, lastRun = {} }
    local okF = _WF.goalVerify.dispatchIdleSmelt({ name = "stone_bricks" },
      cfgF, botF, 1000, {}, function() end, function() end)
    assert(okF == false, "stone_bricks must be rejected as unsmeltable")
    assert(cfgF.lastFailure:find("has no furnace recipe", 1, true)
      and cfgF.lastFailure:find("smelt stone first", 1, true),
      "stone_bricks rejection must hint smelt stone first: " .. tostring(cfgF.lastFailure))
    local cfgG = { failedUntil = {}, lastRun = {} }
    local okG = _WF.goalVerify.dispatchIdleSmelt({ name = "copper_block" },
      cfgG, botF, 1000, {}, function() end, function() end)
    assert(okG == false, "copper_block must be rejected as unsmeltable")
    assert(cfgG.lastFailure:find("smelt the ingot first", 1, true),
      "copper_block rejection must hint smelt the ingot first: " .. tostring(cfgG.lastFailure))
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua goal verify test failed: " & checkErr

echo "PASS goal_verify (#215/#216 night walk bounds, refused place/mine backoffs, smelt hints)"