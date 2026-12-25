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

    -- (g) break_block on air clarifies nothing-to-break without a protected cooldown; oak_planks still protected.
    do
      me.x, me.y, me.z = 0, 64, 0
      local botApiG = { mine_block = function() return true, "" end }
      local cfgG = { failedUntil = {}, blockedBuildSites = {} }
      local blocksAir = { world_name = function() return "air" end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "break_block", { x = 0, y = 64, z = 0 }, cfgG, me, blocksAir, botApiG, 1000, function() end, function() end)
      assert(cfgG.lastFailure ~= nil and cfgG.lastFailure:find("already air — nothing to break", 1, true),
        "air break must clarify nothing to break: " .. tostring(cfgG.lastFailure))
      assert(not cfgG.lastFailure:find("protected block", 1, true),
        "air break must not mention protected block: " .. tostring(cfgG.lastFailure))
      assert(cfgG.failedUntil.break_block == nil, "air break must not set cooldown")
      local cfgG2 = { failedUntil = {}, blockedBuildSites = {} }
      local blocksPlanks = { world_name = function() return "oak_planks" end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "break_block", { x = 0, y = 64, z = 0 }, cfgG2, me, blocksPlanks, botApiG, 1000, function() end, function() end)
      assert(cfgG2.lastFailure ~= nil and cfgG2.lastFailure:find("cannot break protected block oak_planks", 1, true),
        "planks break must say protected: " .. tostring(cfgG2.lastFailure))
      assert(cfgG2.failedUntil.break_block ~= nil and cfgG2.failedUntil.break_block >= 1400,
        "planks break must set 400-tick cooldown")
    end

    -- (h) Explicit place_block at an unreachable recorded site rejects as unreachable, not occupied-cache hint.
    do
      me.x, me.y, me.z = -25, 74, -12
      local cfgH = { failedUntil = {}, blockedBuildSites = {
        ["-25,74,-12"] = { x = -25, y = 74, z = -12, untilTick = 1600, reason = "unreachable" } } }
      local blocksH = { world_name = function(x, y, z)
        if x == -25 and y == 74 and z == -12 then return "torch" end
        return nil
      end }
      local botApiH = { place_block = function() return true, "" end, count = function() return 1 end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "torch", x = -25, y = 74, z = -12 }, cfgH, me, blocksH, botApiH, 1000, function() end, function() end)
      assert(cfgH.lastFailure ~= nil and cfgH.lastFailure:find("was recently unreachable", 1, true),
        "unreachable site must say recently unreachable: " .. tostring(cfgH.lastFailure))
      assert(not cfgH.lastFailure:find("Open adjacent cell", 1, true),
        "unreachable site must not hint adjacent cell: " .. tostring(cfgH.lastFailure))
    end

    -- (i) Occupied cached cell hints an open supported nearby cell when reachable.
    do
      me.x, me.y, me.z = 8, 76, 17
      local cfgI = { failedUntil = {}, blockedBuildSites = {}, occupiedPlaceCells = {
        ["8,76,17"] = { block = "torch", untilTick = 7000 } } }
      local blocksI = { world_name = function(x, y, z)
        if x == 9 and y == 76 and z == 17 then return "air" end
        if x == 9 and y == 75 and z == 17 then return "stone" end
        return nil
      end }
      local botApiI = { place_block = function() return true, "" end, count = function() return 1 end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "oak_planks", x = 8, y = 76, z = 17 }, cfgI, me, blocksI, botApiI, 1000, function() end, function() end)
      assert(cfgI.lastFailure ~= nil and cfgI.lastFailure:find("was already occupied/placed as torch", 1, true),
        "occupied cache must reject as occupied: " .. tostring(cfgI.lastFailure))
      assert(cfgI.lastFailure:find("Open supported cell nearby: (9,76,17).", 1, true),
        "occupied cache must hint open supported cell: " .. tostring(cfgI.lastFailure))
    end

    -- (j) Re-pickup detection: dropping the same item again within 600 ticks while still carrying it is rejected.
    do
      me.x, me.y, me.z = 0, 64, 0
      local dropsJ = {}
      local botApiJ = {
        drop_item = function(item, qty) dropsJ[#dropsJ + 1] = { item = item, qty = qty } end,
        count = function() return 64 end
      }
      local cfgJ = { failedUntil = {}, blockedBuildSites = {} }
      local okJ, reasonJ = _WF.goalVerify.dispatchIdleDesignOrFree(
        "drop_item", { name = "wheat_seeds", count = 64 }, cfgJ, me, nil, botApiJ, 1000, function() end, function() end)
      assert(okJ and reasonJ == true, "first drop must succeed: " .. tostring(reasonJ))
      assert(#dropsJ == 1, "first drop must drop once")
      local okJ2, reasonJ2 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "drop_item", { name = "wheat_seeds", count = 64 }, cfgJ, me, nil, botApiJ, 1100, function() end, function() end)
      assert(okJ2 and reasonJ2 == false, "re-pickup drop must reject")
      assert(#dropsJ == 1, "rejected drop must not drop again")
      assert(cfgJ.lastFailure ~= nil and cfgJ.lastFailure:find("was picked right back up (still carrying 64)", 1, true),
        "re-pickup must say picked right back up: " .. tostring(cfgJ.lastFailure))
      assert(cfgJ.failedUntil.drop_item ~= nil and cfgJ.failedUntil.drop_item >= 2300,
        "re-pickup must set drop cooldown: " .. tostring(cfgJ.failedUntil.drop_item))
    end

    -- (k) Three distinct drops within 600 ticks trigger the streak cooldown on the third.
    do
      me.x, me.y, me.z = 0, 64, 0
      local dropsK = {}
      local botApiK = {
        drop_item = function(item, qty) dropsK[#dropsK + 1] = item end,
        count = function() return 64 end
      }
      local cfgK = { failedUntil = {}, blockedBuildSites = {} }
      local okK1 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "drop_item", { name = "wheat_seeds", count = 1 }, cfgK, me, nil, botApiK, 2000, function() end, function() end)
      assert(okK1 == true, "first streak drop must succeed")
      assert(cfgK.failedUntil.drop_item == nil, "first drop must not set cooldown")
      local okK2 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "drop_item", { name = "rotten_flesh", count = 1 }, cfgK, me, nil, botApiK, 2050, function() end, function() end)
      assert(okK2 == true, "second streak drop must succeed")
      assert(cfgK.failedUntil.drop_item == nil, "second drop must not set cooldown")
      local okK3, reasonK3 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "drop_item", { name = "sugar_cane", count = 1 }, cfgK, me, nil, botApiK, 2100, function() end, function() end)
      assert(okK3 == true and reasonK3 == true, "third streak drop must still succeed: " .. tostring(reasonK3))
      assert(#dropsK == 3, "all three drops must drop")
      assert(cfgK.failedUntil.drop_item ~= nil and cfgK.failedUntil.drop_item >= 3300,
        "third streak drop must set cooldown: " .. tostring(cfgK.failedUntil.drop_item))
    end
    -- (l) #263: multi-light blueprints report up to 8 extra unsupported lights with per-light nearby hints.
    do
      local _, errL = _WF.goalVerify.normalizeBuildDesign({
        palette = { P = "spruce_planks", F = "spruce_fence", L = "lantern", T = "torch" },
        layers = {
          "PPPPPPP/PPPPPPP/PPPPPPP",
          "F.....F/F.....F/F.....F",
          ".L...L./.L...L./.T...T."
        }
      }, nil, nil, nil, nil)
      assert(errL ~= nil, "multi-light midair blueprint must reject")
      assert(errL:find("Supported cell on layer 3 nearby: row 1 col 1 (above spruce_fence).", 1, true),
        "first light must keep full nearby hint: " .. tostring(errL))
      assert(errL:find("lantern at layer 3 row 1 col 6 (try row 1 col 7)", 1, true),
        "2nd light must include nearby hint: " .. tostring(errL))
      assert(errL:find("lantern at layer 3 row 2 col 2 (try row 2 col 1)", 1, true),
        "3rd light must include nearby hint: " .. tostring(errL))
      assert(errL:find("torch at layer 3 row 3 col 6 (try row 3 col 7)", 1, true),
        "6th light must not be truncated at 4 extras and must include nearby hint: " .. tostring(errL))

      local _, errPlain = _WF.goalVerify.normalizeBuildDesign({
        palette = { P = "spruce_planks", L = "lantern" },
        layers = { "PPP/PPP", ".../...", ".L./L.." }
      }, nil, nil, nil, nil)
      assert(errPlain ~= nil and errPlain:find("Also unsupported in this blueprint: lantern at layer 3 row 2 col 1.", 1, true),
        "extra light with no nearby support must keep plain formatting: " .. tostring(errPlain))
    end
    -- (m) #264: solid place_block hints must skip the bot's own feet/head cells.
    do
      me.x, me.y, me.z = -2.7, 68.0, -10.4
      local blocksM = { world_name = function(x, y, z)
        if x == -3 and y == 68 and z == -10 then return "cobblestone" end
        if x == -3 and y == 69 and z == -10 then return "cobblestone" end
        if x == -2 and y == 68 and z == -10 then return "cobblestone" end
        if x == -4 and y == 68 and z == -10 then return "cobblestone" end
        if x == -3 and y == 68 and z == -9 then return "cobblestone" end
        if x == -3 and y == 68 and z == -11 then return "air" end
        if x == -3 and y == 69 and z == -11 then return "air" end
        if x == -3 and y == 70 and z == -10 then return "air" end
        if x == -3 and y == 67 and z == -11 then return "cobblestone" end
        return nil
      end }
      local botApiM = { place_block = function() return true, "" end, count = function() return 1 end }
      local cfgM = { failedUntil = {}, blockedBuildSites = {} }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "spruce_planks", x = -3, y = 68, z = -10 },
        cfgM, me, blocksM, botApiM, 1000, function() end, function() end)
      assert(cfgM.lastFailure ~= nil and cfgM.lastFailure:find("Open adjacent cell: (-3,70,-10).", 1, true),
        "solid hint must skip bot feet and suggest another open cell: " .. tostring(cfgM.lastFailure))
      assert(not cfgM.lastFailure:find("(-3,68,-11)", 1, true),
        "solid hint must never suggest the bot's own feet: " .. tostring(cfgM.lastFailure))

      local cfgT = { failedUntil = {}, blockedBuildSites = {} }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "torch", x = -3, y = 68, z = -10 },
        cfgT, me, blocksM, botApiM, 1000, function() end, function() end)
      assert(cfgT.lastFailure ~= nil and cfgT.lastFailure:find("Open supported cell nearby: (-3,68,-11).", 1, true),
        "torch hint may still point at the feet cell: " .. tostring(cfgT.lastFailure))
    end
    -- (n) #265: craftStockCapMsg caps surplus stick and preserves planks/torch/stone_bricks caps.
    do
      local function mkBot(counts)
        return { count = function(name) return counts[name] or 0 end }
      end
      local stickMsg = _WF.goalVerify.craftStockCapMsg("stick", mkBot({ stick = 40 }), {}, 0)
      assert(stickMsg ~= nil and stickMsg:find("Stick stock is sufficient (40)", 1, true),
        "stick >= 32 must be capped: " .. tostring(stickMsg))
      assert(stickMsg:find("Smelt charcoal or mine coal for torches", 1, true),
        "stick cap must hint charcoal/coal: " .. tostring(stickMsg))
      local stickOk = _WF.goalVerify.craftStockCapMsg("stick", mkBot({ stick = 31 }), {}, 0)
      assert(stickOk == nil, "stick < 32 must not be capped: " .. tostring(stickOk))
      local torchMsg = _WF.goalVerify.craftStockCapMsg("torch", mkBot({ torch = 70 }), {}, 0)
      assert(torchMsg ~= nil and torchMsg:find("Torch stock is sufficient (70)", 1, true),
        "torch >= 64 must be capped: " .. tostring(torchMsg))
      local brickMsg = _WF.goalVerify.craftStockCapMsg("stone_bricks", mkBot({ stone_bricks = 130 }), {}, 0)
      assert(brickMsg ~= nil and brickMsg:find("Stone brick stock is sufficient (130)", 1, true),
        "stone_bricks >= 128 must be capped: " .. tostring(brickMsg))
      local plankMsg = _WF.goalVerify.craftStockCapMsg("planks", mkBot({}), {}, 64)
      assert(plankMsg ~= nil and plankMsg:find("Plank stock is sufficient (64)", 1, true),
        "planks >= 64 must be capped: " .. tostring(plankMsg))
      local plankLow = _WF.goalVerify.craftStockCapMsg("planks", mkBot({}), {}, 63)
      assert(plankLow == nil, "planks < 64 must not be capped: " .. tostring(plankLow))
    end

    -- (o) #268: unreachable place_block/place_sign retries back off 400 ticks, and over-air sign hints skip unreachable ground.
    do
      me.x, me.y, me.z = -32, 64, -338
      local cfgO = {
        failedUntil = {},
        blockedBuildSites = {
          ["-38,64,-338"] = { x = -38, y = 64, z = -338, untilTick = 2000, reason = "unreachable" }
        }
      }
      local blocksO = { world_name = function(x, y, z)
        if y == 63 and (x == -38 or x == -37 or x == -36 or x == -35) and z == -338 then return "grass_block" end
        return "air"
      end }
      local botO = {
        place_block = function() return true, "" end,
        place_sign = function() return true, "" end,
        count = function() return 4 end
      }
      local okAir = _WF.goalVerify.dispatchIdlePlaceSign(
        me, { x = -38, y = 65, z = -338, name = "Trailhead" }, blocksO, botO, cfgO, 1000, function() end, function() end)
      assert(okAir == false, "over-air sign must be rejected")
      assert(not tostring(cfgO.lastFailure):find("try (-38,64,-338)", 1, true),
        "must not hint unreachable ground: " .. tostring(cfgO.lastFailure))
      assert(tostring(cfgO.lastFailure):find("Open supported cell nearby: (-35,64,-338).", 1, true),
        "must fall back to reachable cell outside blocked neighborhood: " .. tostring(cfgO.lastFailure))

      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "torch", x = -37, y = 64, z = -338 }, cfgO, me, blocksO, botO, 1000, function() end, function() end)
      assert((cfgO.failedUntil.place_block or 0) >= 1400,
        "unreachable place_block must back off 400 ticks: " .. tostring(cfgO.failedUntil.place_block))

      local okSign = _WF.goalVerify.dispatchIdlePlaceSign(
        me, { x = -37, y = 64, z = -338, name = "Trailhead" }, blocksO, botO, cfgO, 1000, function() end, function() end)
      assert(okSign == false, "adjacent unreachable place_sign must be rejected")
      assert((cfgO.failedUntil.place_sign or 0) >= 1400,
        "unreachable place_sign must back off 400 ticks: " .. tostring(cfgO.failedUntil.place_sign))
    end

    -- (p) #269: recordBlockedBuildSite keeps full collision reasons with clear origin shifts,
    -- and normalizeBuildDesign warns when a lantern hangs under another lantern.
    do
      local cfgP = { failedUntil = {}, blockedBuildSites = {} }
      local longReason = "build_design at (-38,64,-338) collides with a completed build; (clear origin shifts: try (-35,64,-338) or (-41,64,-338))"
      _WF.goalVerify.recordBlockedBuildSite(cfgP, -38, 64, -338, longReason, false, nil)
      local entryP = cfgP.blockedBuildSites["-38,64,-338"]
      assert(entryP ~= nil and entryP.reason == longReason,
        "reason must survive intact past 100 chars: " .. tostring(entryP and entryP.reason))
      assert(entryP.reason:find("(clear origin shifts:", 1, true),
        "clear origin shift hint must survive: " .. tostring(entryP.reason))

      local _, errP = _WF.goalVerify.normalizeBuildDesign(
        { palette = { L = "lantern" }, layers = { "...", ".L.", ".L." } }, nil, nil, nil, nil)
      assert(errP ~= nil and errP:find("Cannot hang a lantern from another lantern.", 1, true),
        "lantern under lantern must warn about hanging from another lantern: " .. tostring(errP))
    end

    -- (q) #270: out-of-range place_block hints carry a concrete clamped walk_to waypoint,
    -- and mid-air place_block with no ground below suggests a nearby supported cell.
    do
      local cfgQ = { failedUntil = {}, blockedBuildSites = {} }
      local meQ = { x = -12, y = 71, z = 11 }
      local botQ = { place_block = function() return true, "" end, count = function() return 4 end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "cobblestone", x = -37, y = 72, z = -3 },
        cfgQ, meQ, nil, botQ, 1000, function() end, function() end)
      assert(tostring(cfgQ.lastFailure):find("Walk closer first: walk_to (-37,72,-3).", 1, true),
        "out-of-range place_block must give clamped walk_to: " .. tostring(cfgQ.lastFailure))

      local cfgQ2 = { failedUntil = {}, blockedBuildSites = {} }
      local meQ2 = { x = 0, y = 64, z = 0 }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "cobblestone", x = 100, y = 90, z = -100 },
        cfgQ2, meQ2, nil, botQ, 1000, function() end, function() end)
      assert(tostring(cfgQ2.lastFailure):find("Walk closer first: walk_to (48,76,-48).", 1, true),
        "far out-of-range place_block must clamp walk_to: " .. tostring(cfgQ2.lastFailure))

      local cfgQ3 = { failedUntil = {}, blockedBuildSites = {} }
      local meQ3 = { x = 20, y = 64, z = 0 }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "cobblestone", x = -30, y = 64, z = 0 },
        cfgQ3, meQ3, nil, botQ, 1000, function() end, function() end)
      assert(not tostring(cfgQ3.lastFailure):find("Walk closer first", 1, true),
        "sign-flipped place_block must not hint walk_to: " .. tostring(cfgQ3.lastFailure))
      assert(tostring(cfgQ3.lastFailure):find("Check +/- sign on X/Z", 1, true),
        "sign-flipped place_block must hint sign flip: " .. tostring(cfgQ3.lastFailure))

      local cfgQ4 = { failedUntil = {}, blockedBuildSites = {} }
      local meQ4 = { x = 0, y = 64, z = 0 }
      local blocksQ = { world_name = function(x, y, z)
        if x == 1 and y == 69 and z == 0 then return "grass_block" end
        return "air"
      end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "cobblestone", x = 0, y = 70, z = 0 },
        cfgQ4, meQ4, blocksQ, botQ, 1000, function() end, function() end)
      assert(tostring(cfgQ4.lastFailure):find("Open supported cell nearby:", 1, true),
        "mid-air place_block must suggest nearby supported cell: " .. tostring(cfgQ4.lastFailure))
    end

    -- (r) #271: repeated occupied place_block cells back off and hint walking closer out of sight.
    do
      me.x, me.y, me.z = -20, 75, -8
      local blocksR = { world_name = function() return nil end }
      local botApiR = { place_block = function() error("place_block should not be called") end, count = function() return 4 end }
      local cfgR = { failedUntil = {}, blockedBuildSites = {}, occupiedPlaceCells = {
        ["-20,75,-8"] = { block = "spruce_log", untilTick = 7000 } } }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "spruce_log", x = -20, y = 75, z = -8 },
        cfgR, me, blocksR, botApiR, 1000, function() end, function() end)
      assert(cfgR.lastFailure ~= nil and cfgR.lastFailure:find("Walk closer to survey open cells nearby before placing.", 1, true),
        "first occupied hit must hint walking closer: " .. tostring(cfgR.lastFailure))
      assert(cfgR.failedUntil.place_block == nil,
        "first occupied hit must not back off yet: " .. tostring(cfgR.failedUntil.place_block))

      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "spruce_log", x = -20, y = 75, z = -8 },
        cfgR, me, blocksR, botApiR, 1000, function() end, function() end)
      assert((cfgR.failedUntil.place_block or 0) >= 1400,
        "second occupied hit must back off 400 ticks: " .. tostring(cfgR.failedUntil.place_block))

      local blocksR2 = { world_name = function(x, y, z)
        if x == -20 and y == 75 and z == -8 then return "spruce_door" end
        return "air"
      end }
      local cfgR2 = { failedUntil = {}, blockedBuildSites = {} }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "spruce_planks", x = -20, y = 75, z = -8 },
        cfgR2, me, blocksR2, botApiR, 1000, function() end, function() end)
      assert(cfgR2.failedUntil.place_block == nil,
        "first observed occupied hit must not back off yet: " .. tostring(cfgR2.failedUntil.place_block))
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "spruce_planks", x = -20, y = 75, z = -8 },
        cfgR2, me, blocksR2, botApiR, 1000, function() end, function() end)
      assert((cfgR2.failedUntil.place_block or 0) >= 1400,
        "repeated observed occupied cell must back off 400 ticks: " .. tostring(cfgR2.failedUntil.place_block))
    end

    -- (s) #274: night leash sign-flip hints and walk-home backoff.
    do
      local cfgS = { home = { x = -30, y = 64, z = -340 }, failedUntil = {} }
      -- Sign-flipped walk_to: target Z is mirrored, should hint sign flip.
      local hintS1 = _WF.goalVerify.nightWalkGuard(-30, -340, -25, 72, 308, cfgS, 1000, true)
      assert(hintS1 ~= nil and hintS1:find("Check +/- sign", 1, true),
        "sign-flipped walk_to must hint sign flip: " .. tostring(hintS1))

      -- Normal walk_to within range: should not hint sign flip.
      local hintS2 = _WF.goalVerify.nightWalkGuard(-30, -340, -25, 72, -335, cfgS, 1000, true)
      assert(hintS2 == nil or not hintS2:find("Check +/- sign", 1, true),
        "normal walk_to must not hint sign flip: " .. tostring(hintS2))

      -- Auto-plot night build_design far from home: should hint walk-home and set backoff.
      local meS = { x = -30, y = 64, z = -300, canSleepNow = true, nonOverworld = false }
      local cfgS2 = { home = { x = -30, y = 64, z = -340 }, failedUntil = {}, blockedBuildSites = {} }
      local botApiS = { build_ascii = function() error("build_ascii should not be called") end }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design",
        { name = "bench", design = { palette = { P = "oak_planks" }, layers = { "P" } } },
        cfgS2, meS, nil, botApiS, 1000, function() end, function() end)
      assert(cfgS2.lastFailure ~= nil and cfgS2.lastFailure:find("Walk home first: walk_to", 1, true),
        "auto-plot night build_design must hint walk-home: " .. tostring(cfgS2.lastFailure))
      assert((cfgS2.failedUntil.build_design or 0) >= 1400,
        "auto-plot night build_design must back off 400 ticks: " .. tostring(cfgS2.failedUntil.build_design))

      -- Explicit sign-flipped night build_design: should hint sign flip.
      local cfgS3 = { home = { x = -30, y = 64, z = -340 }, failedUntil = {}, blockedBuildSites = {} }
      local meS2 = { x = -30, y = 64, z = -300, canSleepNow = true, nonOverworld = false }
      _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design",
        { name = "bench", design = { palette = { P = "oak_planks" }, layers = { "P" } }, x = -25, y = 72, z = 308 },
        cfgS3, meS2, nil, botApiS, 1000, function() end, function() end)
      assert(cfgS3.lastFailure ~= nil and cfgS3.lastFailure:find("Check +/- sign", 1, true),
        "explicit sign-flipped night build_design must hint sign flip: " .. tostring(cfgS3.lastFailure))
    end

    -- (t) #276: repeated build_design validation rejections back off after 3, and recordBlockedBuildSite keeps 340-char reasons.
    do
      me.canSleepNow = false
      me.nonOverworld = false
      me.x, me.y, me.z = 0, 71, -20
      local cfgT = { home = { x = 0, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
      local botApiT = { build_ascii = function() return true, "" end }
      local badDesign = { palette = { P = "oak_planks", T = "torch" }, layers = { "PPP", "P..", ".T." } }
      -- 1st and 2nd invalid designs must NOT back off build_design.
      local okT1 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "test", design = badDesign }, cfgT, me, nil, botApiT, 1000, function() end, function() end)
      assert(okT1 == true, "first invalid design must still dispatch")
      assert(cfgT.failedUntil.build_design == nil,
        "first invalid design must not back off: " .. tostring(cfgT.failedUntil.build_design))
      local okT2 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "test", design = badDesign }, cfgT, me, nil, botApiT, 1100, function() end, function() end)
      assert(okT2 == true, "second invalid design must still dispatch")
      assert(cfgT.failedUntil.build_design == nil,
        "second invalid design must not back off: " .. tostring(cfgT.failedUntil.build_design))
      -- 3rd within 600 ticks sets failedUntil.build_design >= tickNow + 400 and appends the non-build hint.
      local okT3 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "test", design = badDesign }, cfgT, me, nil, botApiT, 1200, function() end, function() end)
      assert(okT3 == true, "third invalid design must still dispatch")
      assert((cfgT.failedUntil.build_design or 0) >= 1600,
        "third invalid design must back off 400 ticks: " .. tostring(cfgT.failedUntil.build_design))
      assert(cfgT.lastFailure ~= nil and cfgT.lastFailure:find("Repeated blueprint validation errors", 1, true),
        "third invalid design must append non-build hint: " .. tostring(cfgT.lastFailure))
      assert(cfgT.lastFailure:find("take a non-build step", 1, true),
        "hint must name non-build steps: " .. tostring(cfgT.lastFailure))
      assert(cfgT.designRejectStreak == 0, "streak must reset after backoff: " .. tostring(cfgT.designRejectStreak))
      -- A valid design resets the streak.
      local okT4 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "test", design = { palette = { P = "oak_planks" }, layers = { "P" } }, x = 0, y = 71, z = -20 },
        cfgT, me, nil, botApiT, 1300, function() end, function() end)
      assert(okT4 == true, "valid design must succeed: " .. tostring(okT4))
      assert(cfgT.designRejectStreak == 0, "valid design must reset streak: " .. tostring(cfgT.designRejectStreak))
      -- recordBlockedBuildSite preserves a 300-char reason with clear origin shifts.
      local cfgT5 = { failedUntil = {}, blockedBuildSites = {} }
      local longReasonT = string.rep("x", 260) .. " (clear origin shifts: X<=-60 or X>=-44, Z<=-11 or Z>=-3)."
      assert(#longReasonT >= 300 and #longReasonT <= 340,
        "fixture reason must be 300-340 chars: " .. #longReasonT)
      _WF.goalVerify.recordBlockedBuildSite(cfgT5, -50, 64, -20, longReasonT, false, nil)
      local entryT = cfgT5.blockedBuildSites["-50,64,-20"]
      assert(entryT ~= nil, "blocked site must be recorded")
      assert(entryT.reason == longReasonT,
        "300-char reason must survive intact: len=" .. tostring(#entryT.reason))
      assert(entryT.reason:find("(clear origin shifts:", 1, true),
        "clear origin shift hint must survive: " .. tostring(entryT.reason))
    end

    -- (u) #278: lantern/torch support tightening and dusk build_design leash.
    do
      -- Lanterns must be rejected under non-hanging ceiling blocks.
      local badCeilings = { "oak_leaves", "chest", "wheat", "glass" }
      for _, ceil in ipairs(badCeilings) do
        local _, errU = _WF.goalVerify.normalizeBuildDesign(
          { palette = { L = "lantern", C = ceil }, layers = { "...", ".L.", ".C." } }, nil, nil, nil, nil)
        assert(errU ~= nil, "lantern under " .. ceil .. " must be rejected")
      end
      -- Torches must be rejected on top of glass variants.
      local badTorchBases = { "glass", "white_stained_glass" }
      for _, base in ipairs(badTorchBases) do
        local _, errU2 = _WF.goalVerify.normalizeBuildDesign(
          { palette = { T = "torch", B = base }, layers = { "B", "T" } }, nil, nil, nil, nil)
        assert(errU2 ~= nil, "torch on " .. base .. " must be rejected")
      end
      -- Lanterns still allowed under chain/oak_fence/oak_planks ceilings.
      local goodCeilings = { "chain", "oak_fence", "oak_planks" }
      for _, ceil in ipairs(goodCeilings) do
        local _, errU3 = _WF.goalVerify.normalizeBuildDesign(
          { palette = { L = "lantern", C = ceil }, layers = { "...", ".L.", ".C." } }, nil, nil, nil, nil)
        assert(errU3 == nil, "lantern under " .. ceil .. " must be allowed: " .. tostring(errU3))
      end
      -- Dusk build_design far from home is rejected via the duskOrStorm leash.
      me.canSleepNow = false
      me.nonOverworld = false
      me.isThundering = false
      me.x, me.y, me.z = 0, 71, -20
      local cfgU = { home = { x = 0, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
      local botApiU = { build_ascii = function() error("build_ascii should not be called") end }
      local okU, reasonU = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design",
        { name = "test", design = { palette = { P = "oak_planks" }, layers = { "P" } }, x = 0, y = 71, z = -20 },
        cfgU, me, nil, botApiU, 1000, function() end, function() end, true)
      assert(okU and reasonU == false, "dusk build_design must reject")
      assert(cfgU.lastFailure ~= nil and cfgU.lastFailure:find("Wait for dawn before building farther than 22 blocks from home (0,71,10)", 1, true),
        "dusk leash must give dawn message: " .. tostring(cfgU.lastFailure))
    end

    -- (v) #280: a near-origin bot (|mz| < 20) must not get a false-positive sign-flip hint.
    do
      local okV, reasonV = _WF.goalVerify.validateFreePlaceBlock(
        -20, 74, 16, "cobblestone", 5, 63, -34, nil, nil, nil)
      assert(okV == false, "near-origin distant target must be rejected")
      local msgV = tostring(reasonV)
      assert(msgV:find("Walk closer first", 1, true),
        "near-origin false positive must hint walk closer: " .. msgV)
      assert(not msgV:find("Did you mean", 1, true),
        "near-origin false positive must not hint sign flip: " .. msgV)
    end

    -- (w) #282: the carried-item count check must run BEFORE the reach check, so a bot
    -- that is not carrying the item gets "not carrying" instead of a distance/sign-flip hint.
    do
      -- count == 0: sign-flipped/out-of-range coords must reject with "not carrying" immediately.
      local botZero = { count = function() return 0 end }
      local okW1, reasonW1 = _WF.goalVerify.validateFreePlaceBlock(
        -29, 66, -335, "cobbled_deepslate", -29, 64, 332, nil, botZero, nil)
      assert(okW1 == false, "place_block with count 0 must be rejected")
      local msgW1 = tostring(reasonW1)
      assert(msgW1:find("not carrying cobbled_deepslate", 1, true),
        "count 0 must reject with not carrying: " .. msgW1)
      assert(not msgW1:find("Did you mean", 1, true),
        "count 0 must not reach the sign-flip hint: " .. msgW1)
      assert(not msgW1:find("too far", 1, true),
        "count 0 must not reach the reach hint: " .. msgW1)

      -- count == nil: must reject cleanly (no Lua error from nil <= 0).
      local botNil = { count = function() return nil end }
      local okW2, reasonW2 = _WF.goalVerify.validateFreePlaceBlock(
        -29, 66, -335, "cobbled_deepslate", -29, 64, 332, nil, botNil, nil)
      assert(okW2 == false, "place_block with count nil must be rejected")
      assert(tostring(reasonW2):find("not carrying", 1, true),
        "count nil must reject with not carrying: " .. tostring(reasonW2))

      -- count == 4: inventory check passes, so the reach/sign-flip hint still applies.
      local botFour = { count = function() return 4 end }
      local okW3, reasonW3 = _WF.goalVerify.validateFreePlaceBlock(
        -29, 66, -335, "cobbled_deepslate", -29, 64, 332, nil, botFour, nil)
      assert(okW3 == false, "distant target with count 4 must be rejected")
      assert(tostring(reasonW3):find("Did you mean (-29,64,-332)?", 1, true),
        "count 4 must still get the sign-flip hint: " .. tostring(reasonW3))

      -- use_held: count == 0 must reject with "not carrying bone_meal" immediately.
      local okW4, reasonW4 = _WF.goalVerify.validateFreeUseHeld(
        -29, 66, -335, "bone_meal", -29, 64, 332, nil, botZero)
      assert(okW4 == false, "use_held with count 0 must be rejected")
      local msgW4 = tostring(reasonW4)
      assert(msgW4:find("not carrying bone_meal", 1, true),
        "use_held count 0 must reject with not carrying: " .. msgW4)
      assert(not msgW4:find("too far", 1, true),
        "use_held count 0 must not reach the reach hint: " .. msgW4)

      -- use_held: count == 2 passes the inventory check, so "too far"/sign-flip still applies.
      local botTwo = { count = function() return 2 end }
      local okW5, reasonW5 = _WF.goalVerify.validateFreeUseHeld(
        -29, 66, -335, "bone_meal", -29, 64, 332, nil, botTwo)
      assert(okW5 == false, "distant target with count 2 must be rejected")
      local msgW5 = tostring(reasonW5)
      assert(msgW5:find("too far", 1, true) or msgW5:find("Did you mean", 1, true),
        "use_held count 2 must still get the reach/sign-flip hint: " .. msgW5)
    end

    -- (x) #283: at dusk/night, out-of-leash Walk-closer hints in place_sign/place_block
    -- are replaced by the dawn guard, and the real cfg.nightWalkFails is not mutated.
    do
      local meN = { x = 0, y = 68, z = -15 }
      local blocksN = { world_name = function() return "air" end }
      local botN = {
        place_sign = function() return true, "" end,
        place_block = function() return true, "" end,
        count = function() return 4 end
      }
      local function newCfgN()
        return { home = { x = 0, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
      end

      -- Dusk/night place_sign: dawn guard replaces Walk closer first; no nightWalkFails bump.
      local cfgX1 = newCfgN()
      local okX1 = _WF.goalVerify.dispatchIdlePlaceSign(
        meN, { x = 5, y = 63, z = -34, name = "Trailhead" }, blocksN, botN, cfgX1, 1000,
        function() end, function() end, true)
      assert(okX1 == false, "night place_sign far target must be rejected")
      local msgX1 = tostring(cfgX1.lastFailure)
      assert(msgX1:find("Wait for dawn", 1, true),
        "night place_sign must give the dawn guard: " .. msgX1)
      assert(not msgX1:find("Walk closer first", 1, true),
        "night place_sign must drop the Walk closer hint: " .. msgX1)
      assert((cfgX1.nightWalkFails or 0) == 0,
        "night place_sign must not bump cfg.nightWalkFails: " .. tostring(cfgX1.nightWalkFails))

      -- Actual full night (canSleepNow) with duskOrStorm=false must still fire the dawn guard.
      meN.canSleepNow = true
      meN.nonOverworld = false
      local cfgXN = newCfgN()
      local okXN = _WF.goalVerify.dispatchIdlePlaceSign(
        meN, { x = 5, y = 63, z = -34, name = "Trailhead" }, blocksN, botN, cfgXN, 1000,
        function() end, function() end, false)
      assert(okXN == false, "full-night place_sign far target must be rejected")
      local msgXN = tostring(cfgXN.lastFailure)
      assert(msgXN:find("Wait for dawn", 1, true),
        "full-night place_sign must give the dawn guard: " .. msgXN)
      assert(not msgXN:find("Walk closer first", 1, true),
        "full-night place_sign must drop the Walk closer hint: " .. msgXN)
      meN.canSleepNow = false

      -- Dusk/night place_block: dawn guard replaces Walk closer first; no nightWalkFails bump.
      local cfgX2 = newCfgN()
      local _, okX2 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "place_block", { name = "torch", x = 5, y = 63, z = -40 }, cfgX2, meN, blocksN, botN,
        1000, function() end, function() end, true)
      assert(okX2 == false, "night place_block far target must be rejected")
      local msgX2 = tostring(cfgX2.lastFailure)
      assert(msgX2:find("Wait for dawn", 1, true),
        "night place_block must give the dawn guard: " .. msgX2)
      assert(not msgX2:find("Walk closer first", 1, true),
        "night place_block must drop the Walk closer hint: " .. msgX2)
      assert((cfgX2.nightWalkFails or 0) == 0,
        "night place_block must not bump cfg.nightWalkFails: " .. tostring(cfgX2.nightWalkFails))

      -- Daytime place_sign: keeps the Walk closer first hint, no dawn guard.
      local cfgX3 = newCfgN()
      local okX3 = _WF.goalVerify.dispatchIdlePlaceSign(
        meN, { x = 5, y = 63, z = -34, name = "Trailhead" }, blocksN, botN, cfgX3, 1000,
        function() end, function() end, false)
      assert(okX3 == false, "daytime place_sign far target must be rejected")
      local msgX3 = tostring(cfgX3.lastFailure)
      assert(msgX3:find("Walk closer first", 1, true),
        "daytime place_sign must keep the Walk closer hint: " .. msgX3)
      assert(not msgX3:find("Wait for dawn", 1, true),
        "daytime place_sign must not add the dawn guard: " .. msgX3)
    end

    -- (y) #284: canOfferPlaceSign requires 6 plank-equivalents (planks + logs*4 >= 6),
    -- and recordUnreachablePlaceFailure backs off place_sign on all sign-craft failures.
    do
      local botApiY = { place_sign = function() return true, "" end }

      -- 2 planks alone: 2 < 6 -> false (old code offered with >= 2).
      assert(_WF.goalVerify.canOfferPlaceSign({ botApi = botApiY, planks = 2 }) == false,
        "2 planks must not offer place_sign")
      -- 1 log alone: 4 < 6 -> false.
      assert(_WF.goalVerify.canOfferPlaceSign({ botApi = botApiY, logs = 1 }) == false,
        "1 log must not offer place_sign")
      -- 6 planks: 6 >= 6 -> true.
      assert(_WF.goalVerify.canOfferPlaceSign({ botApi = botApiY, planks = 6 }) == true,
        "6 planks must offer place_sign")
      -- 2 logs: 8 >= 6 -> true.
      assert(_WF.goalVerify.canOfferPlaceSign({ botApi = botApiY, logs = 2 }) == true,
        "2 logs must offer place_sign")
      -- carried oak_sign with no planks/logs -> true via inventory scan.
      assert(_WF.goalVerify.canOfferPlaceSign({
        botApi = botApiY, inventory = { { item = "oak_sign", count = 1 } } }) == true,
        "carried oak_sign must offer place_sign")

      -- recordUnreachablePlaceFailure: bare craft failure backs off place_sign 600 ticks.
      local cfgY1 = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
      local okY1 = _WF.goalVerify.recordUnreachablePlaceFailure(cfgY1, "tkPlaceSign",
        "Couldn't craft a plaque sign.", 1000, nil)
      assert(okY1 == true, "bare plaque-sign craft failure must be handled")
      assert((cfgY1.failedUntil.place_sign or 0) >= 1600,
        "craft failure must back off place_sign by 600 ticks")

      -- recordUnreachablePlaceFailure: unreachable crafting table backs off place_sign 600 ticks.
      local cfgY2 = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
      local okY2 = _WF.goalVerify.recordUnreachablePlaceFailure(cfgY2, "tkPlaceSign",
        "Couldn't reach crafting table to craft a plaque sign.", 1000, nil)
      assert(okY2 == true, "unreachable crafting table must be handled")
      assert((cfgY2.failedUntil.place_sign or 0) >= 1600,
        "unreachable crafting table must back off place_sign by 600 ticks")
    end

    -- (z) #286: repeated explicit out-of-leash night build_design rejections back off
    -- build_design on the 2nd; a sign-flip rejection does not bump the fail counter.
    do
      local botApiZ = { build_ascii = function() return true, "" end }
      local designZ = { palette = { C = "cobblestone" }, layers = { "CCC", "CCC" } }
      local function newCfgZ()
        return { home = { x = 100, y = 71, z = 10 }, failedUntil = {}, blockedBuildSites = {} }
      end
      local meZ = { x = 100, y = 71, z = 10, canSleepNow = true }

      -- First explicit out-of-leash night build: dawn guard, no immediate backoff.
      local cfgZ1 = newCfgZ()
      local okZ1, resZ1 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
        { name = "hut", design = designZ, x = 30, y = 63, z = 40 },
        cfgZ1, meZ, nil, botApiZ, 1000, function() end, function() end)
      assert(okZ1 == true and resZ1 == false, "first night build must be rejected")
      assert(tostring(cfgZ1.lastFailure):find("Wait for dawn", 1, true),
        "first night build must give the dawn guard: " .. tostring(cfgZ1.lastFailure))
      assert((cfgZ1.failedUntil.build_design or 0) == 0,
        "first night build must not back off build_design immediately")

      -- Second explicit out-of-leash night build within 2400 ticks backs off build_design.
      local okZ2, resZ2 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
        { name = "hut", design = designZ, x = 30, y = 63, z = 40 },
        cfgZ1, meZ, nil, botApiZ, 1500, function() end, function() end)
      assert(okZ2 == true and resZ2 == false, "second night build must be rejected")
      assert((cfgZ1.failedUntil.build_design or 0) >= 2100,
        "second night build must back off build_design by 600 ticks: "
          .. tostring(cfgZ1.failedUntil.build_design))

      -- Sign-flip explicit night build does NOT bump nightBuildFails or lock out build_design.
      local cfgZ3 = newCfgZ()
      local okZ3, resZ3 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
        { name = "hut", design = designZ, x = -100, y = 63, z = 40 },
        cfgZ3, meZ, nil, botApiZ, 1000, function() end, function() end)
      assert(okZ3 == true and resZ3 == false, "sign-flip night build must be rejected")
      assert((cfgZ3.nightBuildFails or 0) == 0,
        "sign-flip night build must not bump nightBuildFails: " .. tostring(cfgZ3.nightBuildFails))
      assert((cfgZ3.failedUntil.build_design or 0) == 0,
        "sign-flip night build must not lock out build_design")
    end

    -- (aa) #290: buildIdleStockAndCompleted surfaces shared/carried stick stock
    -- so the LLM can see sticks in base chests instead of re-crafting them.
    do
      local function stickStockSummary(stickCount, carried)
        local botApiAA = { count = function(pattern)
          if pattern == "stick" then return carried end
          return 0
        end }
        local countsAA = { logs = 0, planks = 0, cobble = 0, stoneBricks = 0, iron = 0,
          coal = 0, torches = 0, bread = 0, rawIron = 0, copper = 0, rawCopper = 0,
          copperBlocks = 0, diamond = 0, obsidian = 0, gold = 0, rawGold = 0,
          redstone = 0, string = 0, fish = 0 }
        local parts = _WF.goalVerify.buildIdleStockAndCompleted({ stick = stickCount },
          botApiAA, {}, { completedProjects = {} }, countsAA, "no",
          function() return true end)
        return table.concat(parts, ", ")
      end
      local s1 = stickStockSummary(292, 0)
      assert(s1:find("sticks=292(hand=0)", 1, true),
        "292 shared sticks must surface in stock summary: " .. s1)
      local s2 = stickStockSummary(8, 4)
      assert(s2:find("sticks=12(hand=4)", 1, true),
        "8 shared + 4 carried sticks must total 12: " .. s2)
    end

    -- (ab) #292: repeated far place_sign and design-supply cooldown retries back off
    -- place_sign / build_design, and night walk hint strips ", or walk_to closer first.".
    do
      local meAB = { x = -24, y = 72, z = 13, canSleepNow = true, nonOverworld = false }
      local blocksAB = { world_name = function() return "air" end }
      local botAB = {
        count = function() return 0 end,
        place_sign = function() return true end,
        build_ascii = function() return true end
      }
      local cfgAB = { home = { x = 0, y = 71, z = 10 }, failedUntil = {} }
      local ok1 = _WF.goalVerify.dispatchIdlePlaceSign(
        meAB, { x = -52, y = 75, z = -15, name = "Harbor|Pier" }, blocksAB, botAB, cfgAB, 1000,
        function() end, function() end, true)
      assert(ok1 == false, "1st far place_sign must be rejected")
      assert(tostring(cfgAB.lastFailure):find("Wait for dawn", 1, true),
        "night far place_sign must show Wait for dawn: " .. tostring(cfgAB.lastFailure))
      assert(not tostring(cfgAB.lastFailure):find("or walk_to closer first", 1, true),
        "night far place_sign must strip 'or walk_to closer first': " .. tostring(cfgAB.lastFailure))
      assert((cfgAB.failedUntil.place_sign or 0) == 0,
        "1st far place_sign must not back off place_sign yet")
      local ok2 = _WF.goalVerify.dispatchIdlePlaceSign(
        meAB, { x = -52, y = 75, z = -15, name = "Harbor|Pier" }, blocksAB, botAB, cfgAB, 1100,
        function() end, function() end, true)
      assert(ok2 == false, "2nd far place_sign must be rejected")
      assert((cfgAB.failedUntil.place_sign or 0) == 1700,
        "2nd far place_sign must back off place_sign by 600 ticks, got: " .. tostring(cfgAB.failedUntil.place_sign))

      local cfgSup = {
        home = { x = 0, y = 71, z = 10 },
        failedUntil = { ["design:stone_brick_pyramid_lookout"] = 3000 },
        blockedBuildSites = {}
      }
      local validDesign = {
        palette = { C = "cobblestone" },
        layers = { { "C" } }
      }
      local h1, r1 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "stone_brick_pyramid_lookout", design = validDesign },
        cfgSup, meAB, blocksAB, botAB, 2000, function() end, function() end, false)
      assert(h1 == true and r1 == false, "1st supply-cooldown hit must reject")
      assert((cfgSup.failedUntil.build_design or 0) == 0,
        "1st supply-cooldown hit must not back off build_design yet")
      local h2, r2 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "stone_brick_pyramid_lookout", design = validDesign },
        cfgSup, meAB, blocksAB, botAB, 2100, function() end, function() end, false)
      assert(h2 == true and r2 == false, "2nd supply-cooldown hit must reject")
      assert((cfgSup.failedUntil.build_design or 0) == 2500,
        "2nd supply-cooldown hit must back off build_design by 400 ticks, got: " .. tostring(cfgSup.failedUntil.build_design))
      assert(tostring(cfgSup.lastFailure):find("Switching off build_design briefly", 1, true),
        "2nd supply-cooldown hit must advise switching off build_design: " .. tostring(cfgSup.lastFailure))
    end

    -- (ac) #293: 1-block nudges near a "blocks the design" / completed-build blocked site
    -- are caught on 1st hit and fall back to automatic plot selection on 2nd hit.
    do
      local meAC = { x = -24, y = 74, z = 6 }
      local blocksAC = { world_name = function() return "air" end }
      local callsAC = {}
      local botAC = {
        build_ascii = function(name, pal, layers, a4)
          callsAC[#callsAC + 1] = { name = name, x = (type(a4) == "number") and a4 or nil }
          return true, ""
        end
      }
      local cfgAC = {
        failedUntil = {},
        blockedBuildSites = {
          ["-25,74,6"] = {
            x = -25, y = 74, z = 6, untilTick = 5000,
            reason = "Existing torch at -25,74,6 blocks the design."
          }
        }
      }
      local designAC = { palette = { C = "cobblestone" }, layers = { { "C" } } }
      -- 1st 1-block nudge (-26,74,5): rejected and increments rejectCount to 1.
      local h1, s1 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "pyramid_lookout", x = -26, y = 74, z = 5, design = designAC },
        cfgAC, meAC, blocksAC, botAC, 1000, function() end, function() end, false)
      assert(h1 == true and s1 == false, "1st 1-block nudge over blocked site must reject")
      assert(#callsAC == 0, "1st nudge must not start build_ascii")
      -- 2nd 1-block nudge (-26,74,5): falls back to automatic plot selection (x == nil).
      local h2, s2 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "pyramid_lookout", x = -26, y = 74, z = 5, design = designAC },
        cfgAC, meAC, blocksAC, botAC, 1100, function() end, function() end, false)
      assert(h2 == true and s2 == true, "2nd 1-block nudge must fall back to auto plot selection")
      assert(#callsAC == 1 and callsAC[1].x == nil,
        "fallback must call build_ascii without explicit x/y/z")
      -- A 2-block shift (-27,74,6) is outside cheb<=1 and allowed directly.
      local h3, s3 = _WF.goalVerify.dispatchIdleDesignOrFree(
        "build_design", { name = "pyramid_lookout", x = -27, y = 74, z = 6, design = designAC },
        cfgAC, meAC, blocksAC, botAC, 1200, function() end, function() end, false)
      assert(h3 == true and s3 == true and #callsAC == 2 and callsAC[2].x == -27,
        "2-block shift must be allowed directly")
    end

    -- (ad) #294: repeated placeholder place_sign and ascii no-flat-spot build_design
    -- retries back off; non-ascii buildings never trigger the no-flat-spot backoff.
    do
      -- Placeholder place_sign: 2nd rejection within the window backs off place_sign.
      local meAD = { x = 0, y = 71, z = 0 }
      local blocksAD = { world_name = function() return nil end }
      local botAD = { place_sign = function() return true end }
      local cfgAD = { failedUntil = {} }
      local ok1 = _WF.goalVerify.dispatchIdlePlaceSign(
        meAD, { x = 2, y = 71, z = 0, name = "spruce_sign" }, blocksAD, botAD, cfgAD, 1000,
        function() end, function() end, false)
      assert(ok1 == false, "1st placeholder place_sign must be rejected")
      assert((cfgAD.failedUntil.place_sign or 0) == 0,
        "1st placeholder place_sign must not back off yet")
      local ok2 = _WF.goalVerify.dispatchIdlePlaceSign(
        meAD, { x = 2, y = 71, z = 0, name = "spruce_sign" }, blocksAD, botAD, cfgAD, 1100,
        function() end, function() end, false)
      assert(ok2 == false, "2nd placeholder place_sign must be rejected")
      assert((cfgAD.failedUntil.place_sign or 0) == 1700,
        "2nd placeholder place_sign must back off place_sign by 600 ticks, got: "
          .. tostring(cfgAD.failedUntil.place_sign))

      -- ascii no-flat-spot build_design: 2nd failure within the window backs off build_design.
      local cfgNF = { failedUntil = {} }
      local savedNF = 0
      local saveNF = function() savedNF = savedNF + 1 end
      _WF.goalVerify.recordNoFlatSpotFailure(cfgNF, "ascii:stone_courtyard_well", 1000, saveNF)
      assert((cfgNF.failedUntil.build_design or 0) == 0,
        "1st no-flat-spot failure must not back off build_design yet")
      _WF.goalVerify.recordNoFlatSpotFailure(cfgNF, "ascii:stone_courtyard_well", 1100, saveNF)
      assert((cfgNF.failedUntil.build_design or 0) == 1700,
        "2nd no-flat-spot failure must back off build_design by 600 ticks, got: "
          .. tostring(cfgNF.failedUntil.build_design))
      assert(savedNF == 2, "both 1st and 2nd no-flat-spot failures must persist idle cfg")

      -- Non-ascii buildings never trigger the no-flat-spot backoff.
      local cfgPlain = { failedUntil = {} }
      for t = 1000, 1200, 100 do
        _WF.goalVerify.recordNoFlatSpotFailure(cfgPlain, "stone_courtyard_well", t, nil)
      end
      assert((cfgPlain.failedUntil.build_design or 0) == 0,
        "non-ascii buildings must never back off build_design")
      assert(cfgPlain.noFlatSpotFails == nil,
        "non-ascii buildings must not track noFlatSpotFails")
    end

    -- (ae) #295: occupied redstone_torch must not suggest an unsupported adjacent cell,
    -- and 3 blueprint validation errors spaced 900t apart back off build_design.
    do
      local cellsAE = {
        ["-4,71,3"] = "redstone_torch",
        ["-4,72,3"] = "air",
        ["-3,70,3"] = "air",
        ["-3,69,3"] = "stone"
      }
      local function worldNameAE(x, y, z)
        return cellsAE[string.format("%d,%d,%d", x, y, z)]
      end
      local blocksAE = { world_name = worldNameAE }
      local botAE = { place_sign = function() return true end }
      local cfgAE = { failedUntil = {} }
      local okA, msgA = _WF.goalVerify.validateIdlePlaceSign(
        -4, 71, 4, { x = -4, y = 71, z = 3, name = "Harbor|Pier" },
        blocksAE, botAE, cfgAE, 1000)
      assert(okA == false, "occupied redstone_torch target must be rejected")
      assert(not tostring(msgA):find("(-4,72,3)", 1, true),
        "must not suggest unsupported (-4,72,3) over redstone_torch: " .. tostring(msgA))
      assert(tostring(msgA):find("Open supported cell nearby: (-3,70,3)", 1, true),
        "must suggest a nearby supported cell: " .. tostring(msgA))

      local cfgStreak = { failedUntil = {} }
      local botStreak = { build_ascii = function() return true end }
      local meStreak = { x = 0, y = 71, z = 0 }
      local blocksStreak = { world_name = function() return "air" end }
      local badDesign = {}
      for i, t in ipairs({ 1000, 1900, 2800 }) do
        local h, r = _WF.goalVerify.dispatchIdleDesignOrFree(
          "build_design", { name = "test_well", design = badDesign },
          cfgStreak, meStreak, blocksStreak, botStreak, t,
          function() end, function() end, false)
        assert(h == true and r == false, "blueprint validation error " .. i .. " must reject")
      end
      assert((cfgStreak.failedUntil.build_design or 0) == 3200,
        "3 errors spaced 900t apart must back off build_design by 400t, got: "
          .. tostring(cfgStreak.failedUntil.build_design))
    end
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua goal verify hints test failed: " & checkErr

echo "PASS goal_verify_hints (#255 blueprint light hints and night home leash)"