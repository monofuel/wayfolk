## Unit tests for #255: blueprint light hinting and night home leash on build_design.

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
  queued = function() return {} end,
  goto_pos = function() return true end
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

block blueprintLightHintsAndNightHomeLeash:
  var L = newstate()
  doAssert L != nil
  L.openlibs()
  defer: L.close()

  let harnessErr = L.load(HarnessLua, "harness")
  doAssert harnessErr == "", "harness load failed: " & harnessErr

  let luaDir = currentSourcePath().parentDir().parentDir() / "lua"
  let checks = """
    -- (a) Midair lantern on layer 3 next to spruce_fence post on layer 2 hints nearby supported cell.
    local _, errA = _WF.goalVerify.normalizeBuildDesign(
      { palette = { P = "spruce_fence", L = "lantern" }, layers = { "PPP", "P..", ".L." } }, nil, nil, nil, nil)
    assert(errA ~= nil and errA:find("Supported cell on layer 3 nearby: row 1 col 1 (above spruce_fence).", 1, true),
      "midair lantern must hint nearby supported cell: " .. tostring(errA))
    assert(errA:find("midair", 1, true), "must preserve midair wording: " .. tostring(errA))

    -- (b) Stacked lantern over lantern hints cannot stack.
    local _, errB = _WF.goalVerify.normalizeBuildDesign(
      { palette = { P = "oak_planks", L = "lantern" }, layers = { "P", "L", "L" } }, nil, nil, nil, nil)
    assert(errB ~= nil and errB:find("Cannot stack lights on top of lantern.", 1, true),
      "stacked lantern must hint cannot stack: " .. tostring(errB))

    -- (c) Midair torch on layer 3 over air next to empty cell above oak_planks post hints nearby supported cell.
    local _, errC = _WF.goalVerify.normalizeBuildDesign(
      { palette = { P = "oak_planks", T = "torch" }, layers = { "PPP", "P..", ".T." } }, nil, nil, nil, nil)
    assert(errC ~= nil and errC:find("Supported cell on layer 3 nearby:", 1, true),
      "midair torch must hint nearby supported cell: " .. tostring(errC))
    assert(errC:find("above oak_planks", 1, true),
      "midair torch hint must mention above oak_planks: " .. tostring(errC))

    -- (d) Night home leash: explicit build_design at (0,71,-20) is 30 blocks from home (0,71,10).
    me.canSleepNow = true
    me.nonOverworld = false
    me.x, me.y, me.z = 0, 71, -20
    local cfgD = { home = { x = 0, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
    local botApiD = { build_ascii = function() error("build_ascii should not be called") end }
    local okD, reasonD = _WF.goalVerify.dispatchIdleDesignOrFree(
      "build_design",
      { name = "test", design = { palette = { P = "oak_planks" }, layers = { "P" } }, x = 0, y = 71, z = -20 },
      cfgD, me, nil, botApiD, 1000, function() end, function() end)
    assert(okD and reasonD == false, "night leash must reject")
    assert(cfgD.lastFailure ~= nil and cfgD.lastFailure:find("Wait for dawn before building farther than 22 blocks from home (0,71,10)", 1, true),
      "night leash must give dawn message: " .. tostring(cfgD.lastFailure))
    assert(cfgD.lastFailure:find("stay within X=-15..15, Z=-5..25 or rest", 1, true),
      "night leash must give bounds: " .. tostring(cfgD.lastFailure))

    -- (e) Night home leash: auto-plot build_design while me is at (0,71,-20) is 30 blocks from home.
    me.canSleepNow = true
    me.nonOverworld = false
    me.x, me.y, me.z = 0, 71, -20
    local cfgE = { home = { x = 0, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
    local botApiE = { build_ascii = function() error("build_ascii should not be called") end }
    local okE, reasonE = _WF.goalVerify.dispatchIdleDesignOrFree(
      "build_design",
      { name = "test", design = { palette = { P = "oak_planks" }, layers = { "P" } } },
      cfgE, me, nil, botApiE, 1000, function() end, function() end)
    assert(okE and reasonE == false, "night leash must reject auto-plot")
    assert(cfgE.lastFailure ~= nil and cfgE.lastFailure:find("Wait for dawn before building farther than 22 blocks from home (0,71,10)", 1, true),
      "night leash must give dawn message for auto-plot: " .. tostring(cfgE.lastFailure))

    -- (f) Daytime at (0,71,-20) DOES call build_ascii and succeeds.
    me.canSleepNow = false
    me.nonOverworld = false
    me.x, me.y, me.z = 0, 71, -20
    local cfgF = { home = { x = 0, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
    local calledF = false
    local botApiF = { build_ascii = function() calledF = true; return true, "" end }
    local okF, reasonF = _WF.goalVerify.dispatchIdleDesignOrFree(
      "build_design",
      { name = "test", design = { palette = { P = "oak_planks" }, layers = { "P" } }, x = 0, y = 71, z = -20 },
      cfgF, me, nil, botApiF, 1000, function() end, function() end)
    assert(calledF, "daytime must call build_ascii")
    assert(okF and reasonF == true, "daytime build must succeed: " .. tostring(reasonF))
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua goal verify hints test failed: " & checkErr

echo "PASS goal_verify_hints (#255 blueprint light hints and night home leash)"