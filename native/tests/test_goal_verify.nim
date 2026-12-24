## Unit tests for #215: night walk guard safe home bounds and no-support tkPlace backoff.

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
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua goal verify test failed: " & checkErr

echo "PASS goal_verify (#215 night walk bounds, no-support tkPlace backoff, lantern hints)"