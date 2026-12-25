## Unit tests for #215-#219: night walk guard bounds, support backoffs, idle fallback gates, and torch/place hints.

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
    assert(msgA:find("stay within X=-45..-15, Z=-355..-325", 1, true),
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

    -- (g) #217: storage_full backoff gates the stockpile_resources fallback even with mineSign set.
    bot = { count = function() return 0 end }
    memory.set("basePlan", { mineSign = true })
    local function idleDeps(storageFull)
      return {
        getIdleCfg = function() return { home = { x = 0, y = 64, z = 0 }, failedUntil = { storage_full = storageFull }, lastRun = {} } end,
        getWornEquipment = function() return {} end,
        idleBuildReady = function() return false end,
        idleBuilt = function() return true end,
        nearbyThreat = function() return false end,
        nextLandmark = function() return nil end,
        getWorldDifficulty = function() return "normal" end
      }
    end
    local nameG = _WF.goalVerify.pickFallbackIdle({}, idleDeps(tick + 1200))
    assert(nameG ~= "stockpile_resources",
      "storage_full backoff must gate stockpile_resources even with mineSign: " .. tostring(nameG))
    local nameH = _WF.goalVerify.pickFallbackIdle({}, idleDeps(0))
    assert(nameH == "stockpile_resources",
      "control: without storage_full backoff the stockpile fallback must still be chosen: " .. tostring(nameH))

    -- (h) #217: protected-block break refusal backs off break_block via dispatchIdleDesignOrFree.
    local cfgB2 = { home = { x = 0, y = 64, z = 0 }, failedUntil = {}, lastRun = {} }
    local blocksB2 = { world_name = function() return "wall_torch" end, world_solid = function() return true end }
    local botB2 = { mine_block = function() return false, "protected" end }
    local okB2, resB2 = _WF.goalVerify.dispatchIdleDesignOrFree("break_block",
      { x = 1, y = 64, z = 1 }, cfgB2, { x = 0, y = 64, z = 0, nearStructure = false },
      blocksB2, botB2, 1000, function() end, function() end)
    assert(okB2 == true and resB2 == false, "protected break must return true, false")
    assert(cfgB2.failedUntil.break_block >= 1400,
      "protected break must back off break_block by at least 400 ticks: " .. tostring(cfgB2.failedUntil.break_block))

    -- (i) #217: no-support blocked sites are refused with "recently failed placement" and tagged in hints.
    local cfgI = { blockedBuildSites = {
      ["5,64,5"] = { x = 5, y = 64, z = 5, untilTick = tick + 4800, reason = "no valid support face" },
      ["7,64,7"] = { x = 7, y = 64, z = 7, untilTick = tick + 4800, reason = "block was not placed" },
      ["9,64,9"] = { x = 9, y = 64, z = 9, untilTick = tick + 4800, reason = "unreachable" } } }
    local msgI = _WF.goalVerify.blockedUnreachableTarget(cfgI, 5, 64, 5, tick)
    assert(msgI ~= nil and msgI:find("recently failed placement", 1, true),
      "no-support site must be refused with recently failed placement: " .. tostring(msgI))
    local msgJ = _WF.goalVerify.blockedUnreachableTarget(cfgI, 7, 64, 7, tick)
    assert(msgJ ~= nil and msgJ:find("recently failed placement", 1, true),
      "block-was-not-placed site must be refused with recently failed placement: " .. tostring(msgJ))
    local msgK = _WF.goalVerify.blockedUnreachableTarget(cfgI, 9, 64, 9, tick)
    assert(msgK ~= nil and msgK:find("was recently unreachable", 1, true),
      "unreachable site must keep the existing refusal: " .. tostring(msgK))
    local hintI = _WF.goalVerify.blockedBuildSitesHint(cfgI)
    assert(hintI:find("— no valid support", 1, true),
      "hint must tag no-support sites with '— no valid support': " .. tostring(hintI))

    -- (j) #218: top-layer midair lantern gets the concrete 2-cell hanging fix hint.
    local _, errJ = _WF.goalVerify.normalizeBuildDesign(
      { palette = { C = "cobblestone", L = "lantern" }, layers = { "CCC", "...", ".L." } }, nil, nil, nil, nil)
    assert(errJ ~= nil and errJ:find("top layer — no ceiling above", 1, true),
      "top-layer lantern must say top layer: " .. tostring(errJ))
    assert(errJ:find("hang the lantern beneath it at layer 2 row 1 col 2", 1, true),
      "top-layer lantern must give the 2-cell hanging fix: " .. tostring(errJ))
    assert(not errJ:find("layer 4", 1, true),
      "top-layer hint must never mention a nonexistent layer 4: " .. tostring(errJ))

    -- (k) #219: torch top-support rejects non-supporting blocks; occupied-light hint; blank-sign message.
    local function mkBlocks(specials)
      return { world_name = function(x, y, z)
        local key = x .. "," .. y .. "," .. z
        if specials[key] then return specials[key] end
        return "air"
      end }
    end
    local botK = { count = function() return 16 end }
    for _, b in ipairs({ "oak_leaves", "dirt_path", "farmland", "short_grass", "ice", "oak_fence_gate" }) do
      local bl = mkBlocks({ ["0,63,0"] = b })
      local okK, errK = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "torch", 0, 64, 0, bl, botK, {})
      assert(not okK, "torch over " .. b .. " must be rejected: " .. tostring(errK))
    end
    for _, b in ipairs({ "grass_block", "oak_fence", "packed_ice" }) do
      local bl = mkBlocks({ ["0,63,0"] = b })
      local okK = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "torch", 0, 64, 0, bl, botK, {})
      assert(okK, "torch over " .. b .. " must be allowed")
    end
    local blLight = mkBlocks({ ["0,64,0"] = "torch" })
    local okL, errL = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "torch", 0, 64, 0, blLight, botK, {})
    assert(not okL and errL:find("a light is already there", 1, true),
      "torch on torch must say a light is already there: " .. tostring(errL))
    assert(not errL:find("above it is air", 1, true),
      "torch-on-torch hint must omit above-it-is-air: " .. tostring(errL))
    local blRed = mkBlocks({ ["0,64,0"] = "redstone_torch", ["1,64,0"] = "air", ["0,65,0"] = "air" })
    local okR, errR = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "cobblestone", 0, 64, 0, blRed, botK, {})
    assert(not okR and errR:find("Open adjacent cell:", 1, true),
      "cobblestone on redstone_torch must suggest an open adjacent cell: " .. tostring(errR))
    assert(not errR:find("above it is air", 1, true),
      "redstone_torch occupied hint must omit above-it-is-air: " .. tostring(errR))
    local blPlanks = mkBlocks({ ["0,64,0"] = "oak_planks", ["0,65,0"] = "stone",
      ["1,64,0"] = "stone", ["-1,64,0"] = "stone", ["0,64,1"] = "stone", ["0,64,-1"] = "stone",
      ["0,66,0"] = "air" })
    local okP, errP = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "cobblestone", 0, 64, 0, blPlanks, botK, {})
    assert(not okP and errP:find("Open adjacent cell: (0,66,0)", 1, true),
      "solid-surrounded occupied cell must fall back to two-up: " .. tostring(errP))
    local okS, errS = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "oak_sign", 0, 64, 0, nil, nil, nil)
    assert(not okS and errS:find("place_sign with name=", 1, true),
      "blank sign must point to place_sign with name=: " .. tostring(errS))

    do
    -- (l) #220: double-axis sign flip, place_sign ground support, headroom backoff, midair Y-anchor.
    local _, errL1 = _WF.goalVerify.planWalkHop(-31, 65, -361, 27, 64, 355, 64, 16, nil)
    assert(errL1:find("Did you mean (-27,64,-355)?", 1, true),
      "Softmax seq 27603 must flip both axes: " .. tostring(errL1))
    local _, errL2 = _WF.goalVerify.planWalkHop(-31, 65, -361, -20, 64, 355, 64, 16, nil)
    assert(errL2:find("Did you mean (-20,64,-355)?", 1, true),
      "positive control must flip only Z: " .. tostring(errL2))
    local _, errL3 = _WF.goalVerify.planWalkHop(-10, 64, 0, 10, 90, 0, 64, 16, nil)
    assert(not errL3:find("Did you mean", 1, true),
      "Y-only out-of-range target must not falsely flip X: " .. tostring(errL3))

    local botSign = { place_sign = function() return true end }
    local signArgs = { x = 0, y = 64, z = 0, name = "Harbor Pier" }
    local okW, errW = _WF.goalVerify.validateIdlePlaceSign(0, 64, 0, signArgs,
      mkBlocks({ ["0,63,0"] = "wall_torch" }), botSign)
    assert(not okW and errW:find("over wall_torch", 1, true),
      "sign over wall_torch must be rejected: " .. tostring(errW))
    local okG, errG = _WF.goalVerify.validateIdlePlaceSign(0, 64, 0, signArgs,
      mkBlocks({ ["0,61,0"] = "stone" }), botSign)
    assert(not okG and errG:find("try (0,62,0)", 1, true),
      "sign over air with ground at (0,61,0) must hint try (0,62,0): " .. tostring(errG))
    local okA, errA = _WF.goalVerify.validateIdlePlaceSign(0, 64, 0, signArgs, mkBlocks({}), botSign)
    assert(not okA and errA:find("near Y=64", 1, true),
      "sign over all air must anchor to bot Y: " .. tostring(errA))
    local okOk = _WF.goalVerify.validateIdlePlaceSign(0, 64, 0, signArgs,
      mkBlocks({ ["0,63,0"] = "grass_block" }), botSign)
    assert(okOk, "sign over grass_block must be allowed")

    local cfgL = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
    local okR = _WF.goalVerify.recordUnreachablePlaceFailure(cfgL, "tkPlaceSign",
      "Couldn't place sign at (-33,67,-336)—no clear open spot with overhead headroom nearby", 1000, nil)
    assert(okR == true, "headroom sign failure must be handled")
    local siteL = cfgL.blockedBuildSites["-33,67,-336"]
    assert(siteL and siteL.reason == "no clear ground for sign",
      "failure must record -33,67,-336 as no clear ground for sign")
    assert(cfgL.failedUntil.place_sign >= 1400,
      "failure must back off place_sign by at least 400 ticks")
    local msgL = _WF.goalVerify.blockedUnreachableTarget(cfgL, -33, 67, -336, tick)
    assert(msgL ~= nil and msgL:find("recently failed placement", 1, true),
      "headroom site must be refused: " .. tostring(msgL))

    local okM, errM = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "cobblestone", 0, 72, 0, mkBlocks({}), botK, {})
    assert(not okM and errM:find("You are at (0,64,0)", 1, true) and errM:find("near Y=64", 1, true),
      "midair place must anchor to bot Y: " .. tostring(errM))
    end

    do
    -- (m) #221: unreachable tkBuild origins tag as unreachable; sign supply shortage backs off place_sign.
    local cfgM = { blockedBuildSites = {
      ["2,70,8"] = { x = 2, y = 70, z = 8, untilTick = tick + 4800,
        reason = "Couldn't reach build site for ascii:copper_shrine around 2,70,8" } } }
    local hintM = _WF.goalVerify.blockedBuildSitesHint(cfgM)
    assert(hintM:find("— unreachable", 1, true),
      "unreachable build origin must tag — unreachable: " .. tostring(hintM))
    local msgM = _WF.goalVerify.blockedUnreachableTarget(cfgM, 2, 70, 8, tick)
    assert(msgM ~= nil and msgM:find("was recently unreachable", 1, true),
      "unreachable build origin must be refused: " .. tostring(msgM))

    local cfgN = { home = { x = 0, y = 64, z = 0 }, failedUntil = {} }
    local okN = _WF.goalVerify.recordUnreachablePlaceFailure(cfgN, "tkPlaceSign",
      "Couldn't craft a plaque sign—not enough planks or logs nearby.", 1000, nil)
    assert(okN == true, "sign supply shortage must be handled")
    assert(cfgN.failedUntil.place_sign >= 1600,
      "sign supply shortage must back off place_sign by at least 600 ticks")
    assert(next(cfgN.blockedBuildSites or {}) == nil,
      "sign supply shortage must not block a build site")

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = true
    idleCurrentChoice = "stockpile_resources"
    local tickBeforeM = tick
    on_task_done("tkMineResource", false, "Check base chests for torches or craft torches before mining.")
    assert((getIdleCfg().failedUntil.stockpile_resources or 0) >= tickBeforeM + 600,
      "torch-less mining refusal must back off stockpile_resources")
    end

    do
    -- (n) #222: rail/path clearance and existing-block tags; dry walk back and ingot craft backoffs.
    local cfgN = { blockedBuildSites = {
      ["-5,71,1"] = { x = -5, y = 71, z = 1, untilTick = tick + 4800, reason = "Keep rail clear at -5,71,1." },
      ["-30,64,-340"] = { x = -30, y = 64, z = -340, untilTick = tick + 4800,
        reason = "Existing cobblestone at -30,64,-340 blocks the design." } } }
    local hintN = _WF.goalVerify.blockedBuildSitesHint(cfgN)
    assert(hintN:find("— rail/path clearance", 1, true),
      "rail clearance site must tag — rail/path clearance: " .. tostring(hintN))
    assert(hintN:find("— existing block in footprint", 1, true),
      "existing-block site must tag — existing block in footprint: " .. tostring(hintN))

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = true
    idleCurrentChoice = "stockpile_resources"
    local tickBeforeN = tick
    on_task_done("tkMineResource", false, "No surveyed dry walk back to the base. No new shaft was dug.")
    assert((getIdleCfg().failedUntil.stockpile_resources or 0) >= tickBeforeN + 1200,
      "dry walk back failure must back off stockpile_resources by 1200 ticks")

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = true
    idleCurrentChoice = "craft_item"
    on_task_done("tkCraft", false, "Missing materials to craft copper_block: 63 copper_ingot.")
    local cfgCraft = getIdleCfg()
    assert((cfgCraft.failedUntil.craft_item or 0) >= tick + 400,
      "missing-materials craft failure must back off craft_item by 400 ticks")
    assert(cfgCraft.lastWork:find("Missing materials to craft copper_block", 1, true)
      and cfgCraft.lastWork:find("Use smelt_item", 1, true),
      "ingot craft failure must keep the prefix and hint smelt_item: " .. tostring(cfgCraft.lastWork))
    end

    do
    -- (o) #223: nearby dry foot cell hint; multiple unsupported lights in one rejection.
    local blBlocked = mkBlocks({ ["0,70,0"] = "dirt", ["0,71,0"] = "cobblestone", ["0,72,0"] = "cobblestone",
      ["1,70,0"] = "grass_block", ["1,71,0"] = "air", ["1,72,0"] = "air" })
    local okO1, errO1 = _WF.goalVerify.planWalkHop(0, 64, 0, 0, 71, 0, 64, 16, blBlocked)
    assert(not okO1 and errO1:find("Open dry foot cell nearby: (1,71,0).", 1, true),
      "blocked foot cell must suggest a nearby dry foot cell: " .. tostring(errO1))
    local blLift = mkBlocks({ ["0,70,0"] = "dirt", ["0,71,0"] = "cobblestone", ["0,72,0"] = "air" })
    local okO2, errO2 = _WF.goalVerify.planWalkHop(0, 64, 0, 0, 71, 0, 64, 16, blLift)
    assert(not okO2 and errO2:find("Try (0,72,0) above cobblestone.", 1, true),
      "positive control must keep the above-hint: " .. tostring(errO2))

    local _, errO3 = _WF.goalVerify.normalizeBuildDesign(
      { palette = { C = "cobblestone", L = "lantern" }, layers = { "CCC/CCC", ".../...", ".L./L.." } }, nil, nil, nil, nil)
    assert(errO3 ~= nil and errO3:find("top layer — no ceiling above", 1, true),
      "top-layer lantern must say top layer: " .. tostring(errO3))
    assert(errO3:find("Also unsupported in this blueprint: lantern at layer 3 row 2 col 1.", 1, true),
      "second top-layer lantern must be listed: " .. tostring(errO3))
    end

    do
    -- (p) #224: smelt failure with no raw copper must back off smelt_item and keep the message.
    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = true
    idleCurrentChoice = "smelt_item"
    on_task_done("tkSmelt", false, "No raw_copper carried or in nearby chests to smelt copper_ingot.")
    local cfgSmelt = getIdleCfg()
    assert((cfgSmelt.failedUntil.smelt_item or 0) >= tick + 600,
      "no-copper smelt failure must back off smelt_item by 600 ticks")
    assert(cfgSmelt.lastWork:find("No raw_copper carried or in nearby chests", 1, true),
      "no-copper smelt failure must preserve the message: " .. tostring(cfgSmelt.lastWork))
    end

    do
    -- (q) #225: dry replaceable cells suggest as open adjacent; wall_torch below gets supported-cell hint.
    local function mkQ(specials)
      return { world_name = function(x, y, z)
        local key = x .. "," .. y .. "," .. z
        if specials[key] then return specials[key] end
        return "air"
      end }
    end
    local botQ = { place_sign = function() return true end }
    local blRail = mkQ({ ["0,71,0"] = "rail", ["0,71,1"] = "short_grass", ["0,70,1"] = "grass_block" })
    local okQ1, errQ1 = _WF.goalVerify.validateIdlePlaceSign(0, 71, 0,
      { x = 0, y = 71, z = 0, name = "Rail Stop" }, blRail, botQ)
    assert(not okQ1 and errQ1:find("Open adjacent cell: (0,71,1).", 1, true),
      "rail-occupied sign must suggest dry ground-supported cell: " .. tostring(errQ1))
    assert(not errQ1:find("(0,72,0)", 1, true),
      "air over rail must not be suggested: " .. tostring(errQ1))

    local blTorch = mkQ({ ["0,63,0"] = "wall_torch", ["1,63,0"] = "grass_block" })
    local okQ2, errQ2 = _WF.goalVerify.validateIdlePlaceSign(0, 64, 0,
      { x = 0, y = 64, z = 0, name = "Wall Sign" }, blTorch, botQ)
    assert(not okQ2 and errQ2:find("Open supported cell nearby: (1,64,0).", 1, true),
      "wall_torch below must suggest supported nearby cell: " .. tostring(errQ2))

    local blCobble = mkQ({ ["0,64,0"] = "cobblestone", ["0,65,0"] = "stone", ["1,64,0"] = "short_grass" })
    local botKQ = { count = function() return 16 end }
    local okQ3, errQ3 = _WF.goalVerify.validateFreePlaceBlock(0, 64, 0, "cobblestone", 0, 64, 0, blCobble, botKQ, {})
    assert(not okQ3 and errQ3:find("Open adjacent cell: (1,64,0).", 1, true),
      "occupied place must suggest dry replaceable neighbor: " .. tostring(errQ3))
    end

    do
    -- (r) #226: out-of-reach place/sign rejections name the exact allowed origin box.
    local okR1, errR1 = _WF.goalVerify.validateFreePlaceBlock(-15, 69, -5, "cobblestone", -24, 70, -30, nil, nil, nil)
    assert(not okR1 and errR1:find("Allowed X=-39..9, Y=59..79, Z=-29..19, or walk_to closer first.", 1, true),
      "far place must name the allowed box: " .. tostring(errR1))
    local okR2, errR2 = _WF.goalVerify.validateFreePlaceBlock(-15, 69, -30, "cobblestone", -15, 69, 30, nil, nil, nil)
    assert(not okR2 and errR2:find("Did you mean (-15,69,-30)?", 1, true)
      and not errR2:find("Allowed X=", 1, true),
      "sign flip must keep the Did-you-mean hint without a box: " .. tostring(errR2))
    local okR3, errR3 = _WF.goalVerify.validateIdlePlaceSign(-15, 69, -5,
      { x = -15, y = 69, z = -25, name = "Trail" }, nil, { place_sign = function() return true end })
    assert(not okR3 and errR3:find("Allowed X=-31..1, Z=-21..11, or walk_to closer first.", 1, true),
      "far idle sign must name the 16-block box: " .. tostring(errR3))
    end

    do
    -- (s) #227: fluid palette symbols are rejected before layer/lantern checks.
    local okS1, errS1 = _WF.goalVerify.normalizeBuildDesign(
      { palette = { W = "water", L = "lantern" }, layers = { "W", "L" } }, nil, nil, nil, nil)
    assert(not okS1 and errS1:find("fluids cannot be placed in build_design", 1, true),
      "water palette must be rejected as fluid: " .. tostring(errS1))
    assert(not errS1:find("no ceiling above", 1, true),
      "fluid rejection must precede lantern midair check: " .. tostring(errS1))
    local okS2, errS2 = _WF.goalVerify.normalizeBuildDesign(
      { palette = { B = "minecraft:water_bucket", C = "cobblestone" }, layers = { "BC" } }, nil, nil, nil, nil)
    assert(not okS2 and errS2:find("palette symbol 'B' uses 'water_bucket'", 1, true),
      "water_bucket palette must name symbol B: " .. tostring(errS2))
    assert(errS2:find("fluids cannot be placed", 1, true),
      "water_bucket rejection must keep fluid prefix: " .. tostring(errS2))
    end

    do
    -- (t) #228: nearby unreachable blocked sites reject adjacent build_design spots; distant ones pass.
    local cfgT = { home = { x = 0, y = 64, z = 0 }, failedUntil = {}, lastRun = {},
      blockedBuildSites = {
        ["-10,71,-8"] = { x = -10, y = 71, z = -8, reason = "unreachable", untilTick = 5000 } } }
    local builtT = 0
    local botT = { build_ascii = function() builtT = builtT + 1; return true, "" end }
    local designT = { palette = { C = "cobblestone" }, layers = { "CCC", "CCC" } }
    local okT1, resT1 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
      { name = "hut", design = designT, x = -11, y = 71, z = -8 },
      cfgT, { x = -11, y = 71, z = -8 }, nil, botT, 1000, function() end, function() end)
    assert(okT1 == true and resT1 == false, "adjacent unreachable site must reject the build")
    assert(builtT == 0, "rejected build must not call build_ascii")
    assert(cfgT.lastFailure:find("blocked/occupied", 1, true),
      "rejection must name the blocked site: " .. tostring(cfgT.lastFailure))
    local okT2, resT2 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
      { name = "hut", design = designT, x = -14, y = 71, z = -8 },
      cfgT, { x = -14, y = 71, z = -8 }, nil, botT, 1000, function() end, function() end)
    assert(okT2 == true and resT2 == true, "distant spot must be allowed: " .. tostring(cfgT.lastFailure))
    assert(builtT == 1, "allowed build must call build_ascii once")
    end

    do
    -- (u) #229: night walk guard ceils distance and hints an inscribed safe square.
    local msgU = _WF.goalVerify.nightWalkGuard(-30, -340, -31, 64, -362,
      { home = { x = -30, y = 64, z = -340 } }, 1000, true)
    assert(msgU ~= nil, "target 22.02 blocks from home must be refused at night")
    assert(msgU:find("is 23 blocks away", 1, true),
      "rejected target must ceil to 23 blocks away: " .. tostring(msgU))
    assert(msgU:find("stay within X=-45..-15, Z=-355..-325", 1, true),
      "guard must hint the inscribed safe square: " .. tostring(msgU))
    local cornerU1 = _WF.goalVerify.nightWalkGuard(-30, -340, -45, 64, -355,
      { home = { x = -30, y = 64, z = -340 } }, 1000, true)
    assert(cornerU1 == nil, "corner (-45,-355) inside the inscribed box must be allowed")
    local cornerU2 = _WF.goalVerify.nightWalkGuard(-30, -340, -15, 64, -325,
      { home = { x = -30, y = 64, z = -340 } }, 1000, true)
    assert(cornerU2 == nil, "corner (-15,-325) inside the inscribed box must be allowed")
    end

    do
    -- (v) #230: stepped-up dry foot hint; well-basin fluid hint; dusk sign refusal.
    local blTerrace = mkBlocks({ ["0,70,0"] = "dirt", ["0,71,0"] = "cobblestone", ["0,72,0"] = "cobblestone",
      ["1,70,0"] = "lava", ["1,71,0"] = "grass_block", ["1,72,0"] = "air", ["1,73,0"] = "air",
      ["-1,71,0"] = "cobblestone", ["0,71,1"] = "cobblestone", ["0,71,-1"] = "cobblestone",
      ["0,73,0"] = "cobblestone" })
    local okV1, errV1 = _WF.goalVerify.planWalkHop(0, 64, 0, 0, 71, 0, 64, 16, blTerrace)
    assert(not okV1 and errV1:find("Open dry foot cell nearby: (1,72,0).", 1, true),
      "terrace-adjacent blocked target must hint the stepped-up dry foot cell: " .. tostring(errV1))

    local okV2, errV2 = _WF.goalVerify.normalizeBuildDesign(
      { palette = { W = "water" }, layers = { "W" } }, nil, nil, nil, nil)
    assert(not okV2 and errV2:find("leave a well/fountain basin open with '.'", 1, true),
      "fluid palette must hint leaving a well/fountain basin open: " .. tostring(errV2))

    local okV3 = _WF.goalVerify.canOfferPlaceSign({
      botApi = { place_sign = function() return true end },
      isNight = true, safeAtLitBase = false, planks = 8, logs = 0, inventory = {}, stock = {} })
    assert(okV3 == false, "dusk/night sign offer must be refused away from the lit base even with planks")
    end

    do
    -- (w) #231: grass foliage is not solid ground; nearby unreachable sites refuse adjacent targets.
    local blGrass = mkBlocks({ ["-2,65,-296"] = "grass", ["-2,64,-296"] = "grass_block" })
    local botW = { count = function() return 16 end }
    local okW1, errW1 = _WF.goalVerify.validateFreePlaceBlock(-2, 66, -296, "cobblestone", -2, 67, -296, blGrass, botW, {})
    assert(not okW1 and errW1:find("Solid ground below is grass_block at (-2,64,-296); try (-2,65,-296).", 1, true),
      "floating above grass must skip foliage and hint the solid ground below: " .. tostring(errW1))

    local cfgW = { blockedBuildSites = {
      ["1,73,-293"] = { x = 1, y = 73, z = -293, reason = "unreachable", untilTick = 5000 } } }
    local msgW1 = _WF.goalVerify.blockedUnreachableTarget(cfgW, 3, 74, -291, tick)
    assert(msgW1 ~= nil and msgW1:find("right next to recently unreachable (1,73,-293)", 1, true),
      "adjacent unreachable site must refuse the nearby target: " .. tostring(msgW1))
    local msgW2 = _WF.goalVerify.blockedUnreachableTarget(cfgW, 6, 74, -291, tick)
    assert(msgW2 == nil, "site 5 blocks away must not refuse: " .. tostring(msgW2))
    local cfgW2 = { blockedBuildSites = {
      ["5,64,5"] = { x = 5, y = 64, z = 5, reason = "no valid support face", untilTick = 5000 } } }
    local msgW3 = _WF.goalVerify.blockedUnreachableTarget(cfgW2, 6, 64, 5, tick)
    assert(msgW3 == nil, "exact placement failures must not spread to neighboring cells: " .. tostring(msgW3))

    local invW = {}
    for i = 1, 30 do invW[i] = { item = "cobblestone", count = 1 } end
    local hintW = _WF.goalVerify.storageOverflowHint({ failedUntil = { storage_full = tick + 1200 } }, tick, invW)
    assert(hintW ~= nil and hintW:find("build_design a small storage annex", 1, true),
      "storage hint must recommend a build_design storage annex: " .. tostring(hintW))
    assert(not hintW:find("craft_item(name='chest')", 1, true),
      "storage hint must not recommend rejected chest crafting: " .. tostring(hintW))
    end

    do
    -- (x) #232: grass is not solid support; wall hits hint stepped-up cells; background upkeep persists backoff.
    local botX = { count = function() return 16 end }
    local blGrassX = mkBlocks({ ["-2,65,-296"] = "grass", ["-2,64,-296"] = "grass_block" })
    local okX1, errX1 = _WF.goalVerify.validateFreePlaceBlock(-2, 66, -296, "cobblestone", -2, 66, -296, blGrassX, botX, {})
    assert(not okX1 and errX1:find("floats in mid-air", 1, true)
      and errX1:find("Solid ground below is grass_block at (-2,64,-296); try (-2,65,-296).", 1, true),
      "grass below must not count as support and must hint the solid ground: " .. tostring(errX1))

    local blWallX = mkBlocks({ ["-4,71,8"] = "spruce_planks",
      ["-3,71,8"] = "spruce_planks", ["-5,71,8"] = "spruce_planks",
      ["-4,71,9"] = "spruce_planks", ["-4,71,7"] = "spruce_planks",
      ["-4,72,8"] = "spruce_planks", ["-4,73,8"] = "spruce_planks",
      ["-3,72,8"] = "spruce_planks", ["-5,72,8"] = "spruce_planks",
      ["-4,72,9"] = "spruce_planks", ["-4,72,7"] = "air" })
    local okX2, errX2 = _WF.goalVerify.validateFreePlaceBlock(-4, 71, 8, "cobblestone", -4, 71, 8, blWallX, botX, {})
    assert(not okX2 and errX2:find("Open adjacent cell: (-4,72,7).", 1, true),
      "solid wall hit must hint the stepped-up open cell: " .. tostring(errX2))

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = false
    on_task_done("tkBaseUpkeep", true, "Shared storage is full with no open indoor bay — build more storage or clear chest space.")
    local cfgX = getIdleCfg()
    assert((cfgX.failedUntil.storage_full or 0) > tick and (cfgX.failedUntil.base_upkeep or 0) > tick,
      "background tkBaseUpkeep storage-full completion must persist storage backoffs")
    assert((cfgX.failedUntil.storage_full or 0) >= tick + 12000,
      "storage_full backoff must be at least 12000 ticks: " .. tostring(cfgX.failedUntil.storage_full))
    assert((cfgX.failedUntil.base_upkeep or 0) >= tick + 6000,
      "base_upkeep backoff must be at least 6000 ticks: " .. tostring(cfgX.failedUntil.base_upkeep))
    end

    do
    -- (y) #233: catalog descriptions carry the upfront build/craft/sign rules.
    local descA = _WF.catalog.ACTIONS.build_design
    local descI = _WF.catalog.IDLE_ACTIONS.build_design
    for _, d in ipairs({ descA, descI }) do
      assert(d:find("no water/lava/buckets", 1, true), "build_design must warn against fluids: " .. tostring(d))
      assert(d:find(">=4 layers", 1, true), "build_design must state the roofed layer minimum: " .. tostring(d))
      assert(d:find("never float them on the top layer", 1, true), "build_design must forbid top-layer lights: " .. tostring(d))
    end
    local craftY = _WF.catalog.IDLE_ACTIONS.craft_item
    assert(craftY:find("Never craft chests/barrels directly", 1, true),
      "idle craft_item must forbid direct chest/barrel crafting: " .. tostring(craftY))
    local signY = _WF.catalog.IDLE_ACTIONS.place_sign
    assert(signY:find("Must rest on solid ground", 1, true),
      "idle place_sign must require solid ground: " .. tostring(signY))
    end

    do
    -- (z) #234: tidy_base failure clauses for dark covered floors and unsafe door landings
    -- must record yard/lighting defects so preferredDefectTidyMode switches to "yard".
    memory.set("base_defects", nil)
    idleTaskActive = true
    idleCurrentChoice = "tidy_base"
    on_task_done("tkTidyBase", false,
      "12 dark covered floor cells below grade near 4,67,10; unsafe door landing (2 missing fill blocks) at 15,72,21")
    local stZ = _WF.goalVerify.getBaseDefectsState()
    assert(stZ.byKind.yard ~= nil, "unsafe door landing clause must record a yard defect")
    assert(stZ.byKind.lighting ~= nil, "dark covered floor clause must record a lighting defect")
    assert(_WF.goalVerify.preferredDefectTidyMode(stZ.byKind) == "yard",
      "yard defect must switch the preferred tidy mode to yard")
    end

    do
    -- (aa) #235: dark covered floor lighting defects prefer yard mode so cavity lights still run,
    -- while dark building interior falls through to breach (handled by light_base).
    local modeAA = _WF.goalVerify.preferredDefectTidyMode({
      lighting = { count = 1, summary = "12 dark covered floor cells below grade near 4,67,10" },
      enclosure = { count = 1, summary = "building enclosure leak" } })
    assert(modeAA == "yard", "dark covered floor lighting must prefer yard mode: " .. tostring(modeAA))
    local modeAB = _WF.goalVerify.preferredDefectTidyMode({
      lighting = { count = 1, summary = "dark building interior" },
      enclosure = { count = 1, summary = "building enclosure leak" } })
    assert(modeAB == "breach", "dark building interior must fall through to breach: " .. tostring(modeAB))
    end

    do
    -- (ab) #236: road/path/slab/rail clearance blocks reject a 1-block nudge and fall back
    -- to automatic plot selection on repeat, while a 2+ block shift is not blocked.
    local cfgAB = { home = { x = 0, y = 64, z = 0 }, failedUntil = {}, lastRun = {},
      blockedBuildSites = {
        ["-3,71,-4"] = { x = -3, y = 71, z = -4,
          reason = "Keep spruce_slab clear at 3,70,-2.", untilTick = 5000 } } }
    local builtAB = 0
    local botAB = { build_ascii = function() builtAB = builtAB + 1; return true, "" end }
    local designAB = { palette = { C = "cobblestone" }, layers = { "CCC", "CCC" } }
    local okAB1, resAB1 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
      { name = "hut", design = designAB, x = -3, y = 71, z = -3 },
      cfgAB, { x = -3, y = 71, z = -3 }, nil, botAB, 1000, function() end, function() end)
    assert(okAB1 == true and resAB1 == false, "1-block nudge onto a clearance block must be rejected")
    assert(builtAB == 0, "rejected nudge must not call build_ascii")
    assert(cfgAB.lastFailure:find("blocked/occupied", 1, true),
      "rejection must name the blocked site: " .. tostring(cfgAB.lastFailure))
    local okAB2, resAB2 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
      { name = "hut", design = designAB, x = -3, y = 71, z = -3 },
      cfgAB, { x = -3, y = 71, z = -3 }, nil, botAB, 1000, function() end, function() end)
    assert(okAB2 == true and resAB2 == true,
      "repeat nudge must fall back to automatic plot selection: " .. tostring(cfgAB.lastFailure))
    assert(builtAB == 1, "fallback build must call build_ascii once")
    local okAB3, resAB3 = _WF.goalVerify.dispatchIdleDesignOrFree("build_design",
      { name = "hut", design = designAB, x = -5, y = 71, z = -4 },
      cfgAB, { x = -5, y = 71, z = -4 }, nil, botAB, 1000, function() end, function() end)
    assert(okAB3 == true and resAB3 == true,
      "2+ block shift must not be treated as blocked: " .. tostring(cfgAB.lastFailure))
    assert(builtAB == 2, "shifted build must call build_ascii")
    end

    do
    -- (ac) #238: surface tkLightBase preserves below-grade cavity lighting defects but clears
    -- surface ones; tkMineResource "No safe storage space" backs off stockpile + storage in
    -- both the idle and background completion paths.
    memory.set("base_defects", nil)
    idleTaskActive = true
    idleCurrentChoice = "tidy_base"
    on_task_done("tkTidyBase", false, "12 dark covered floor cells below grade near 4,67,10")
    assert((_WF.goalVerify.getBaseDefectsState().byKind.lighting or {}).summary ~= nil,
      "dark covered floor clause must record a lighting defect")
    on_task_done("tkLightBase", true, "No dark tiles or unattended doors found within 14 blocks.")
    local lightAC = (_WF.goalVerify.getBaseDefectsState().byKind.lighting or {})
    assert(lightAC.summary and lightAC.summary:find("dark covered floor", 1, true),
      "surface tkLightBase must preserve below-grade dark covered floor lighting: " .. tostring(lightAC.summary))

    memory.set("base_defects", nil)
    idleTaskActive = true
    idleCurrentChoice = "tidy_base"
    on_task_done("tkTidyBase", false, "dark building interior near 4,67,10")
    assert((_WF.goalVerify.getBaseDefectsState().byKind.lighting or {}).summary ~= nil,
      "dark building interior clause must record a lighting defect")
    on_task_done("tkLightBase", true, "No dark tiles or unattended doors found within 14 blocks.")
    assert(_WF.goalVerify.getBaseDefectsState().byKind.lighting == nil,
      "surface tkLightBase must clear surface dark building interior lighting")

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = true
    idleCurrentChoice = "stockpile_resources"
    local tickBeforeAC = tick
    on_task_done("tkMineResource", false, "No safe storage space for a mining load of raw_iron.")
    local cfgAC = getIdleCfg()
    assert((cfgAC.failedUntil.stockpile_resources or 0) >= tickBeforeAC + 6000,
      "idle storage-full mining failure must back off stockpile_resources by 6000 ticks")
    assert((cfgAC.failedUntil.storage_full or 0) >= tickBeforeAC + 12000,
      "idle storage-full mining failure must back off storage_full by 12000 ticks")

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = false
    on_task_done("tkMineResource", false, "No safe storage space for a mining load of raw_iron.")
    local cfgAC2 = getIdleCfg()
    assert((cfgAC2.failedUntil.stockpile_resources or 0) >= tick + 6000,
      "background storage-full mining failure must back off stockpile_resources by 6000 ticks")
    assert((cfgAC2.failedUntil.storage_full or 0) >= tick + 12000,
      "background storage-full mining failure must back off storage_full by 12000 ticks")
    end

    do
    -- (ad) #239: torch hang hint only for full solid blocks above (never slabs/stairs/fences/glass);
    -- unsupported free-place lights suggest a nearby dry open cell that already supports a light.
    local _, errSlabAD = _WF.goalVerify.normalizeBuildDesign(
      { palette = { T = "torch", S = "spruce_slab" }, layers = { "...", ".T.", ".S." } }, nil, nil, nil, nil)
    assert(errSlabAD ~= nil and not errSlabAD:find("Or use lantern to hang", 1, true),
      "torch under spruce_slab must not get a lantern hang hint: " .. tostring(errSlabAD))
    assert(errSlabAD:find("replace it with '.'", 1, true),
      "slab torch rejection must keep the replace hint: " .. tostring(errSlabAD))
    local _, errPlanksAD = _WF.goalVerify.normalizeBuildDesign(
      { palette = { T = "torch", P = "spruce_planks" }, layers = { "...", ".T.", ".P." } }, nil, nil, nil, nil)
    assert(errPlanksAD ~= nil and errPlanksAD:find("Or use lantern to hang", 1, true),
      "torch under spruce_planks must get a lantern hang hint: " .. tostring(errPlanksAD))
    assert(errPlanksAD:find("replace it with '.'", 1, true),
      "planks torch rejection must keep the replace hint: " .. tostring(errPlanksAD))

    local function mkAD(specials)
      return { world_name = function(x, y, z)
        local key = x .. "," .. y .. "," .. z
        if specials[key] then return specials[key] end
        return "air"
      end }
    end
    local botAD = { count = function() return 16 end }
    local blAD = mkAD({ ["-15,71,6"] = "spruce_sign", ["-14,71,6"] = "cobblestone" })
    local okAD, errAD = _WF.goalVerify.validateFreePlaceBlock(-15, 72, 6, "lantern", -15, 72, 6, blAD, botAD, {})
    assert(not okAD and errAD:find("Open supported cell nearby: (-14,72,6).", 1, true),
      "unsupported lantern must suggest the supported nearby cell: " .. tostring(errAD))
    end

    do
    -- (ae) #241: a zero-fill yard survey clears the yard defect and backs off tidy_base for an
    -- hour, while a survey still reporting pending fills keeps recording the yard defect.
    memory.set("base_defects", nil)
    on_task_done("tkTidyBase", false, "unsafe door landing (2 missing fill blocks) at 15,72,21")
    assert((_WF.goalVerify.getBaseDefectsState().byKind.yard or {}).summary ~= nil,
      "unsafe door landing clause must record a yard defect")
    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    on_task_done("tkTidyBase", false, "Verified 0 fills. 0 pending, 0 dark and 2 open or protected depressions deferred.")
    assert(_WF.goalVerify.getBaseDefectsState().byKind.yard == nil,
      "zero-fill survey must clear the yard defect")
    assert((getIdleCfg().failedUntil.tidy_base or 0) >= tick + 3600,
      "zero-fill survey must back off tidy_base by 3600 ticks")
    on_task_done("tkTidyBase", false, "Verified 0 fills. 2 pending, 0 dark and 1 open or protected depressions deferred.")
    assert(_WF.goalVerify.getBaseDefectsState().byKind.yard ~= nil,
      "pending-fill survey must keep recording the yard defect")
    end

    do
    -- (af) #242: dusk/storm safety never blind-aborts water escapes or underway returns,
    -- and tkMineResource failure backoffs are unified across idle and background paths.
    -- Reset policy.lua's LOCAL idle state first (locals are not globals!).
    on_task_done("tkGoto", true, "")
    memory.set("idle", { enabled = true, home = { x = 10, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    local gotoAF = 0
    bot = {
      task = function() return { active = true, kind = "tkGoto", status = "moving" } end,
      jobs = function() return {} end,
      queued = function() return {} end,
      goto_pos = function() gotoAF = gotoAF + 1; return true end,
      cancel_all = function() end,
      count = function() return 0 end
    }
    -- In-water swim: never blind-aborted while local idleCurrentChoice is genuinely nil.
    me.inWater = true
    gotoAF = 0
    on_query("q_water", { timeOfDay = 11800, isThundering = false })
    assert(gotoAF == 0, "in-water escape must not be aborted by dusk safety")

    -- Dusk survival still aborts an abortable field task far from home.
    me.inWater = false
    bot.task = function() return { active = true, kind = "tkHarvestTrees", status = "working" } end
    gotoAF = 0
    on_query("q_dusk", { timeOfDay = 11800, isThundering = false })
    assert(gotoAF == 1, "dusk survival must still abort tkHarvestTrees far from home")

    -- Underway return: the active local "return_home" choice blocks re-abort.
    bot.task = function() return { active = true, kind = "tkGoto", status = "moving" } end
    gotoAF = 0
    on_query("q_underway", { timeOfDay = 11800, isThundering = false })
    assert(gotoAF == 0, "underway return_home must not be re-aborted")

    -- Direct guard checks on the exported shouldReturnBeforeDusk.
    local vrAF = _WF.vrSocial.init({ nearbyThreat = function() return false end })
    local homeAF = { x = 10, y = 64, z = -340 }
    for _, choice in ipairs({ "return_home", "return_up", "shore" }) do
      assert(vrAF.shouldReturnBeforeDusk(11800, homeAF, "tkGoto", true, false, choice) == false,
        "underway " .. choice .. " return must not be re-aborted")
    end
    assert(vrAF.shouldReturnBeforeDusk(11800, homeAF, "tkGoto", true, false, "walk_to") == true,
      "dry walk_to far from home must still abort at dusk")
    me.inWater = true
    assert(vrAF.shouldReturnBeforeDusk(11800, homeAF, "tkGoto", true, false, "walk_to") == false,
      "in-water walk_to must not be aborted")
    me.inWater = false

    -- Background/post-reload tkMineResource failures share the unified backoffs.
    on_task_done("tkGoto", true, "")
    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    on_task_done("tkMineResource", false, "The signed mine entrance is unreachable.")
    local cfgAF = getIdleCfg()
    assert(cfgAF.lastWork == nil, "unreachable-entrance failure must hit the background branch, not the idle branch")
    assert((cfgAF.failedUntil.stockpile_resources or 0) >= tick + 1200,
      "background unreachable-entrance failure must back off stockpile_resources by 1200 ticks")
    assert((cfgAF.failedUntil.storage_full or 0) == 0,
      "unreachable-entrance failure must not set storage_full")

    memory.set("idle", { enabled = true, home = { x = -30, y = 64, z = -340 }, lastRun = {}, failedUntil = {} })
    on_task_done("tkMineResource", false, "No safe storage space for a mining load of raw_iron.")
    local cfgAF2 = getIdleCfg()
    assert(cfgAF2.lastWork == nil, "storage-full failure must hit the background branch, not the idle branch")
    assert((cfgAF2.failedUntil.stockpile_resources or 0) >= tick + 6000,
      "background storage-full mining failure must back off stockpile_resources by 6000 ticks")
    assert((cfgAF2.failedUntil.storage_full or 0) >= tick + 12000,
      "background storage-full mining failure must back off storage_full by 12000 ticks")
    end

    do
    -- (ag) #245: pre-dusk/storm fallback prefers rest over expeditions, and sign
    -- hints scan dy in {-1,0,1} so signs over oak_sign at Y-1 get a usable cell.
    memory.set("basePlan", { mineSign = true })
    bot = { count = function() return 0 end }
    me.canSleepNow = false
    local function agDeps(dusk)
      return {
        getIdleCfg = function() return { home = { x = 0, y = 64, z = 0 },
          failedUntil = {}, lastRun = { base_upkeep = tick } } end,
        getWornEquipment = function() return {} end,
        idleBuildReady = function() return false end,
        idleBuilt = function() return true end,
        nearbyThreat = function() return false end,
        nextLandmark = function() return nil end,
        getWorldDifficulty = function() return "normal" end,
        isDuskOrStorm = dusk
      }
    end
    local restName = _WF.goalVerify.pickFallbackIdle({}, agDeps(function() return true end))
    assert(restName == "rest",
      "pre-dusk/storm fallback must prefer rest over expeditions: " .. tostring(restName))
    local dayName = _WF.goalVerify.pickFallbackIdle({}, agDeps(function() return false end))
    assert(dayName == "stockpile_resources",
      "control: daytime fallback must still choose stockpile_resources: " .. tostring(dayName))

    local signBlocks = mkBlocks({ ["-28,65,-338"] = "oak_sign", ["-27,64,-338"] = "grass_block" })
    local botAg = { place_sign = function() return true end }
    local okAbove, errAbove = _WF.goalVerify.validateIdlePlaceSign(-28, 66, -338,
      { x = -28, y = 66, z = -338, name = "Waypoint" }, signBlocks, botAg)
    assert(not okAbove and errAbove:find("over oak_sign", 1, true),
      "sign over oak_sign must be rejected: " .. tostring(errAbove))
    assert(errAbove:find("Open supported cell nearby: (-27,65,-338).", 1, true),
      "sign over oak_sign must hint the supported cell one row down: " .. tostring(errAbove))
    local okOnSign, errOnSign = _WF.goalVerify.validateIdlePlaceSign(-28, 65, -338,
      { x = -28, y = 65, z = -338, name = "Waypoint" }, signBlocks, botAg)
    assert(not okOnSign, "targeting an existing sign must be rejected: " .. tostring(errOnSign))
    assert(errOnSign:find("Open supported cell nearby: (-27,65,-338).", 1, true),
      "existing-sign rejection must hint the supported cell: " .. tostring(errOnSign))
    end

    do
    -- (ah) #246: prune stale pre-restart lockouts and self-heal stuck_escape_until in the watchdog.
    memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    memory.set("stuck_escape_until", tick + 788380)
    memory.set("pit_escape_pause_until", tick + 50000)
    local p1 = _WF.goalVerify.prunePreRestartLockouts(getIdleCfg(), tick, memory, saveIdleCfg)
    assert(p1 >= 2, "prune must clear both stale memory lockouts: " .. tostring(p1))
    assert(memory.get("stuck_escape_until") == nil, "stale stuck_escape_until must be pruned")
    assert(memory.get("pit_escape_pause_until") == nil, "stale pit_escape_pause_until must be pruned")
    memory.set("stuck_escape_until", tick + 300)
    _WF.goalVerify.prunePreRestartLockouts(getIdleCfg(), tick, memory, saveIdleCfg)
    assert(memory.get("stuck_escape_until") == tick + 300,
      "near-future stuck_escape_until must be left intact")

    -- Stuck-watchdog self-heal: a stale pre-restart lockout must not block escape_underground.
    memory.set("stuck_escape_until", tick + 788380)
    me.x, me.y, me.z = 110, 70, 0
    me.nearStructure = false
    me.inWater = false
    me.nonOverworld = false
    local escAH = 0
    bot = {
      task = function() return { active = false, kind = "tkNone" } end,
      jobs = function() return {} end,
      queued = function() return {} end,
      goto_pos = function() end,
      escape_underground = function() escAH = escAH + 1 end,
      count = function() return 0 end
    }
    local deadEnd = "I hit a dead end trying to get over there."
    on_query("q_ah1", { timeOfDay = 11800, isThundering = false })
    for i = 1, 5 do on_task_done("tkGoto", false, deadEnd) end
    assert(escAH == 1, "watchdog must run escape_underground once after clearing the stale lockout: " .. tostring(escAH))
    assert(memory.get("stuck_escape_until") == tick + 600,
      "watchdog must set a fresh short escape lockout: " .. tostring(memory.get("stuck_escape_until")))
    end

    do
    -- (ai) #248: below-grade "dark covered floor" lighting defects must not trigger surface
    -- light_base fallback; an empty surface light_base sweep backs off for an hour; torch
    -- support hints scan distance-2 cells over wide dirt_path roads.
    memory.set("base_defects", { byKind = { lighting = { count = 12, summary = "12 dark covered floor cells below grade near 4,67,10" } }, updatedAt = tick })
    bot = { count = function(n) return n == "torch" and 4 or 0 end }
    local depsAI = {
      getIdleCfg = function() return { home = { x = 0, y = 64, z = 0 }, failedUntil = {}, lastRun = { base_upkeep = tick } } end,
      getWornEquipment = function() return {} end,
      idleBuildReady = function() return false end,
      idleBuilt = function() return true end,
      nearbyThreat = function() return false end,
      nextLandmark = function() return nil end,
      getWorldDifficulty = function() return "normal" end,
      isDuskOrStorm = function() return false end
    }
    local nameAI = _WF.goalVerify.pickFallbackIdle({}, depsAI)
    assert(nameAI ~= "light_base",
      "below-grade dark covered floor must not trigger surface light_base: " .. tostring(nameAI))
    memory.set("base_defects", { byKind = { lighting = { count = 12, summary = "dark courtyard tiles near base" } }, updatedAt = tick })
    local nameAICtrl = _WF.goalVerify.pickFallbackIdle({}, depsAI)
    assert(nameAICtrl == "light_base",
      "control: surface lighting defect must still trigger light_base: " .. tostring(nameAICtrl))

    memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    memory.set("base_intrusion_pending", true)
    me.nonOverworld = false
    bot = { task = function() return { active = false, kind = "tkNone" } end,
      jobs = function() return {} end, queued = function() return {} end,
      goto_pos = function() end,
      light_base = function() end, count = function() return 4 end }
    on_query("q_ai", { timeOfDay = 4000 })
    on_task_done("tkLightBase", true, "No dark tiles or unattended doors found within 14 blocks.")
    local cfgAI = getIdleCfg()
    assert((cfgAI.failedUntil.light_base or 0) >= tick + 3600,
      "empty surface light_base sweep must back off light_base by 3600 ticks: " .. tostring(cfgAI.failedUntil.light_base))

    local blAI = mkBlocks({ ["-40,63,-327"] = "dirt_path", ["-39,63,-327"] = "dirt_path",
      ["-41,63,-327"] = "dirt_path", ["-40,63,-326"] = "dirt_path", ["-40,63,-328"] = "dirt_path",
      ["-40,63,-325"] = "grass_block" })
    local okAI, errAI = _WF.goalVerify.validateFreePlaceBlock(-40, 64, -327, "torch", -40, 64, -327,
      blAI, { count = function(n) return n == "torch" and 4 or 0 end }, {})
    assert(not okAI, "torch over dirt_path road must be rejected")
    assert(errAI:find("Open supported cell nearby: (-40,64,-325).", 1, true),
      "torch hint must suggest the grass-backed cell two blocks away: " .. tostring(errAI))
    end

    do
    -- (aj) #249: unreachable Unfinished build origins must be rejected at the build
    -- site, not the bot's standing position; wide spruce_slab sign support hints scan
    -- distance-2/3 cardinal cells.
    memory.set("idle", { enabled = true, home = { x = 0, y = 71, z = 10 }, lastRun = {}, failedUntil = {} })
    memory.set("rejected_sites", {})
    memory.set("base_intrusion_pending", true)
    me.nonOverworld = false
    bot = { task = function() return { active = false, kind = "tkNone" } end,
      jobs = function() return {} end, queued = function() return {} end,
      goto_pos = function() end,
      light_base = function() end, count = function() return 0 end }
    on_query("q_aj", { timeOfDay = 4000 })
    on_task_done("tkBuild", false, "Unfinished ascii:arched_footbridge at -40,72,-10. Couldn't reach build site for ascii:arched_footbridge around -33,70,5.")
    local rejAJ = memory.get("rejected_sites")["ascii:arched_footbridge"] or {}
    assert(rejAJ["-40,72,-10"] == "unreachable",
      "unreachable build origin must be rejected at the site: " .. tostring(rejAJ["-40,72,-10"]))
    assert(rejAJ["-33,70,5"] == "unreachable", "anchor must remain rejected for idleSite rotation: " .. tostring(rejAJ["-33,70,5"]))
    assert(type((getIdleCfg().blockedBuildSites or {})["-40,72,-10"]) == "table",
      "blocked build site must be recorded for the unreachable origin")

    local blAJ = mkBlocks({ ["1,70,10"] = "spruce_slab", ["2,70,10"] = "spruce_slab",
      ["0,70,10"] = "spruce_slab", ["1,70,11"] = "spruce_slab", ["1,70,9"] = "spruce_slab",
      ["3,70,10"] = "grass_block" })
    local okAJ, errAJ = _WF.goalVerify.validateIdlePlaceSign(1, 71, 10,
      { x = 1, y = 71, z = 10, name = "Courtyard" }, blAJ, { place_sign = function() return true end })
    assert(not okAJ, "sign over wide spruce_slab must be rejected")
    assert(errAJ:find("Open supported cell nearby: (3,71,10).", 1, true),
      "sign hint must suggest the grass-backed cell three blocks away: " .. tostring(errAJ))
    end

    do
    -- (ak) #250: protected-block rejections suggest a nearby supported cell.
    local blAK = mkBlocks({ ["4,71,-12"] = "spruce_sign", ["5,70,-12"] = "grass_block" })
    local okAK1, errAK1 = _WF.goalVerify.validateFreePlaceBlock(4, 71, -12, "torch", 4, 71, -12,
      blAK, { count = function() return 4 end }, {})
    assert(not okAK1, "torch over protected spruce_sign must be rejected")
    assert(errAK1:find("Open supported cell nearby: (5,71,-12).", 1, true),
      "protected-block hint must suggest the grass-backed cell: " .. tostring(errAK1))

    local blAK2 = mkBlocks({ ["-30,65,-344"] = "white_bed", ["-29,64,-344"] = "oak_planks" })
    local okAK2, errAK2 = _WF.goalVerify.validateFreePlaceBlock(-30, 65, -344, "cobblestone", -30, 65, -344,
      blAK2, { count = function() return 8 end }, {})
    assert(not okAK2, "cobblestone over protected white_bed must be rejected")
    assert(errAK2:find("Open supported cell nearby: (-29,65,-344).", 1, true),
      "protected-block hint must suggest the plank-backed cell: " .. tostring(errAK2))
    end

    do
    -- (al) #252: side-wall floating lanterns hint a torch swap; markdown-fenced JSON parses.
    local dAL1, errAL1 = _WF.goalVerify.normalizeBuildDesign(
      { palette = { p = "spruce_planks", l = "lantern" }, layers = { "pp", "p.", "pl" } })
    assert(dAL1 == nil, "side-wall lantern must be rejected")
    assert(errAL1:find("Lanterns cannot attach to side walls — use torch next to spruce_planks instead.", 1, true),
      "side-wall hint must name the wall block: " .. tostring(errAL1))

    local dAL2, errAL2 = _WF.goalVerify.normalizeBuildDesign(
      { palette = { p = "spruce_planks", l = "lantern" }, layers = { "pp", "..", ".l" } })
    assert(dAL2 == nil, "floating lantern with no side wall must still be rejected")
    assert(not errAL2:find("side walls", 1, true),
      "no side-wall hint when no wall neighbor exists: " .. tostring(errAL2))

    local dAL3 = _WF.goalVerify.normalizeBuildDesign("```json\n{\"palette\":{\"p\":\"oak_planks\"},\"layers\":[\"p\"]}\n```")
    assert(type(dAL3) == "table" and dAL3.palette.p == "oak_planks" and dAL3.layers[1] == "p",
      "markdown-fenced JSON design must parse")
    end
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua goal verify test failed: " & checkErr

echo "PASS goal_verify (#215-#219 night walk bounds, support backoffs, idle fallback gates, torch/place hints)"