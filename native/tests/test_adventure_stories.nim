## Unit + Lua policy tests for #128 autonomous adventure stories, anti-duplicate creative variety,
## and daytime exploration pre-dusk return safety.

import
  std/[json, os, strutils, tables],
  ../lua53,
  ../observations/[adventure_stories, discoveries, settlement_brief],
  ./lua_test_helper

block adventureStoryCreationAndDedup:
  var stories = newJArray()

  # 1. Valid daytime adventure completions create clean, privacy-safe journal entries.
  let boat = makeAdventureStory("tkSailBoat", "Sailed across open water to (80, 62, -20).", 80, 62, -20, 1000)
  doAssert boat != nil and boat{"kind"}.getStr == "story:boat_voyage"
  doAssert upsertAdventureStory(stories, boat)
  doAssert stories.len == 1

  let trade = makeAdventureStory("tkTradeVillager", "Completed 2 villager trades for emeralds.", 24, 64, -12, 1200)
  doAssert trade != nil and trade{"kind"}.getStr == "story:villager_trade"
  doAssert upsertAdventureStory(stories, trade)

  let fish = makeAdventureStory("tkFishing", "Caught 3 salmon and stored them in chest.", 12, 63, 18, 1400)
  doAssert fish != nil and fish{"kind"}.getStr == "story:fishing_nook"
  doAssert upsertAdventureStory(stories, fish)

  let breed = makeAdventureStory("tkTendLivestock", "Fed 2 cows in pasture.", -10, 64, 15, 1600)
  doAssert breed != nil and breed{"kind"}.getStr == "story:livestock_care"
  doAssert upsertAdventureStory(stories, breed)

  let trek = makeAdventureStory("tkGoto", "Arrived at (45, 68, -30).", 45, 68, -30, 1800)
  doAssert trek != nil and trek{"kind"}.getStr == "story:scenic_trek"
  doAssert upsertAdventureStory(stories, trek)
  doAssert stories.len == 5

  # 2. Routine no-ops / failures / empty or whitespace messages must NEVER clutter the adventure journal.
  doAssert isNoopAdventureMessage("")
  doAssert isNoopAdventureMessage("   \t\n ")
  doAssert makeAdventureStory("tkSailBoat", "", 10, 64, 10, 2000) == nil
  doAssert makeAdventureStory("tkFishing", "   ", 10, 64, 10, 2000) == nil
  doAssert makeAdventureStory("tkTendLivestock", "Checked pasture, none needed breeding.", 0, 64, 0, 2000) == nil
  doAssert makeAdventureStory("tkFishing", "No fish caught before timeout.", 0, 64, 0, 2000) == nil
  doAssert makeAdventureStory("tkTradeVillager", "No villager found nearby.", 0, 64, 0, 2000) == nil
  doAssert makeAdventureStory("tkBuild", "Finished building.", 0, 64, 0, 2000) == nil

  # 3. Same-kind repeat within StoryDedupDist=24.0 OR within StoryDedupTicks=4800 must deduplicate (no spam).
  doAssert MaxAdventureStories == 8 and StoryDedupDist == 24.0 and StoryDedupTicks == 4800'i64
  let dupAtDist = makeAdventureStory("tkSailBoat", "Sailed right at 24-block boundary.", 104, 62, -20, 9000)
  doAssert upsertAdventureStory(stories, dupAtDist) # same area after >= 4800 ticks refreshes in place without growing
  doAssert stories.len == 5 and stories[0]{"x"}.getInt == 104
  let dupWithinTicks = makeAdventureStory("tkSailBoat", "Sailed far at 4799 ticks.", 300, 62, 300, 9000 + StoryDedupTicks - 1)
  doAssert not upsertAdventureStory(stories, dupWithinTicks)
  doAssert stories.len == 5

  # 4. Far away (>= 25 blocks) after >= StoryDedupTicks appends; total stays capped at MaxAdventureStories=8.
  let freshBoat = makeAdventureStory("tkSailBoat", "New voyage far east.", 220, 62, 180, 9000 + StoryDedupTicks)
  doAssert upsertAdventureStory(stories, freshBoat)
  doAssert stories.len == 6 and stories[^1]{"x"}.getInt == 220

  let capKinds = ["tkGoto", "tkFishing", "tkTradeVillager", "tkTendLivestock", "tkGoto", "tkSailBoat"]
  for i, k in capKinds:
    let farEntry = makeAdventureStory(k, "Milestone adventure #" & $(i + 1), 100 + (i + 1) * 60, 72, -100 - (i + 1) * 60, 20000 + int64(i + 1) * StoryDedupTicks)
    doAssert upsertAdventureStory(stories, farEntry)
  doAssert stories.len == MaxAdventureStories, "stories must cap cleanly at MaxAdventureStories=8"

  # 5. Journal recap, shared rundown, and VR welcome weave builds + adventures + scenic discoveries!
  let built = %*[makeBuiltLandmark("ascii:copper_well_shrine", 10, 64, 20, 34, 5000)]
  let disc = %*[{"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22,
    "summary": "open water shoreline"}]
  let recap = formatJournalRecap(built, disc, forIdle = false, stories = stories)
  doAssert "copper well shrine" in recap and "scenic waterfront" in recap
  doAssert "Recent adventures you enjoyed:" in recap and "boat voyage" in recap

  let rundown = formatSharedWorldRundown(built, disc, stories)
  doAssert "copper well shrine" in rundown and "Recent adventures you enjoyed:" in rundown

  let welcome = formatWelcomeCatchup("Monofuel", built, disc, stories)
  doAssert "Welcome back, Monofuel!" in welcome
  doAssert "34-block copper well shrine" in welcome
  doAssert "scenic waterfront" in welcome

  # 6. Natural storytelling catch-up & "somewhere cool" tour targeting!
  let catchup = formatAdventureCatchup(built, disc, stories)
  doAssert "34-block copper well shrine" in catchup and "scenic waterfront" in catchup, catchup
  doAssert "{" notin catchup and "story:" notin catchup, "catchup must be natural prose, never raw JSON/keys"
  let emptyCatchup = formatAdventureCatchup(newJArray(), newJArray(), newJArray())
  doAssert "keeping base tidy" in emptyCatchup

  let bookmark = makePlayerBookmark("cozy cliff camp", 40, 74, -18, 8000)
  let coolDisc = %*[disc[0], bookmark]
  let coolStops = planTourStops(built, coolDisc, "somewhere_cool", 0, 64, 0)
  doAssert coolStops.len == 2 and coolStops[0]{"kind"}.getStr == "waterfront"
  doAssert coolStops[1]{"kind"}.getStr.startsWith("bookmark:")
  let buildOnlyCool = planTourStops(built, newJArray(), "somewhere_cool", 0, 64, 0)
  doAssert buildOnlyCool.len == 1 and buildOnlyCool[0]{"kind"}.getStr == "ascii:copper_well_shrine"
  doAssert planTourStops(newJArray(), newJArray(), "somewhere_cool", 0, 64, 0).len == 0

block antiDuplicateCreativeVariety:
  var stock = {
    "oak_planks": 48, "stone_bricks": 64, "copper_block": 12,
    "glass": 16, "lantern": 8
  }.toTable
  let disc = %*[
    {"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22},
    {"kind": "overlook", "label": "highland overlook", "x": 62, "y": 78, "z": 10}
  ]

  # Fresh settlement gets waterfront + overlook + shrine variety.
  let firstIdeas = formatCreativeInspiration(stock, disc, newJArray())
  doAssert "timber pier/dock" in firstIdeas, firstIdeas
  doAssert "lookout balcony/battlement" in firstIdeas, firstIdeas

  # Once pier, lookout, shrine, and observatory exist, bot must pitch DIFFERENT complementary themes!
  let existing = %*[
    {"kind": "ascii:timber_pier", "name": "timber pier"},
    {"kind": "ascii:highland_lookout_balcony", "name": "highland lookout balcony"},
    {"kind": "ascii:copper_well_shrine", "name": "copper well shrine"},
    {"kind": "ascii:starlight_observatory", "name": "starlight observatory"},
    {"kind": "ascii:arched_footbridge", "name": "arched footbridge"}
  ]
  let nextIdeas = formatCreativeInspiration(stock, disc, existing)
  doAssert "timber pier/dock" notin nextIdeas, nextIdeas
  doAssert "lookout balcony" notin nextIdeas, nextIdeas
  doAssert "copper-trimmed shrine" notin nextIdeas, nextIdeas
  doAssert "glass observatory" notin nextIdeas, nextIdeas
  doAssert "arched footbridge" notin nextIdeas, nextIdeas
  doAssert "campfire lounge with plaque" in nextIdeas, nextIdeas
  doAssert "covered market stall" in nextIdeas, nextIdeas
  doAssert "cozy library nook" in nextIdeas, nextIdeas

  let pitch = formatCreativePitch(@[], stock, existing, disc)
  doAssert "covered market stall" in pitch and "campfire lounge" in pitch, pitch

block luaAdventureLoggingAndPreDuskSafety:
  let luaDir = currentSourcePath().parentDir().parentDir() / "lua"
  let L = newstate()
  doAssert L != nil
  L.openlibs()
  defer: L.close()

  let harness = """
    local _mem = {}
    memory = {
      get = function(k) return _mem[k] end,
      set = function(k, v) _mem[k] = v end
    }
    tick = 1000
    me = {
      name = "Wayfarer", displayName = "Wayfarer",
      x = 0, y = 64, z = 0, health = 20, onGround = true,
      canSleepNow = false, nonOverworld = false, nearStructure = false,
      threatPresent = false, threatDist = 99, hasNearWater = true
    }
    players = {}
    inventory = {}
    drops = {}
    _log = {}
    _said = {}
    _gotopos = {}
    _sleepCalls = 0
    _adventures = {}
    _discoveries = 0
    _lastOffered = nil
    _curTask = { active = false, kind = "tkNone", status = "idle" }
    log = function(m) _log[#_log + 1] = tostring(m) end
    say = function(m) _said[#_said + 1] = tostring(m) end
    reply = function(_, msg) _said[#_said + 1] = tostring(msg) end
    lookAt = function() end
    move = function() end
    jump = function() end
    query = { survival = function() end, eatFood = function() end, craftIngredients = function() return 1 end }
    blocks = { name = function() return "air" end, world_solid = function() return false end, world_name = function(x, y, z)
      if math.abs(x) > 10 or math.abs(z) > 10 then return nil end
      return y <= 63 and "grass_block" or "air"
    end }
    ownership = { allowed = function() return true end, is_owner = function() return true end, authority = function() return "owner" end, change = function() return true, "" end }
    recallMemories = function() return {} end
    agentPending = function() return false end
    agentTurn = function(_, _, _, offered) _lastOffered = offered; return true end
    pilotGoal = function(_, _, _, offered) _lastOffered = offered; return true end
    settlementBrief = function() return "Build palette ready: oak_planks=48." end
    recordDiscovery = function()
      _discoveries = _discoveries + 1
      return nil
    end
    morningCheckin = function(who)
      return "Good morning, " .. tostring(who) .. "! Slept through the night—With what we've got in stock, we could build a campfire lounge with plaque — pick one and I'll get started!"
    end
    adventureCatchup = function()
      return "I recently finished a 34-block copper well shrine; I took a boat voyage across the water, and spotted scenic waterfront nearby. Say 'show me somewhere cool' or 'tour' anytime!"
    end
    _tourQueries = {}
    planTourStops = function(q)
      _tourQueries[#_tourQueries + 1] = tostring(q or "")
      if q == "somewhere_cool" then
        return { { name = "scenic waterfront", kind = "waterfront", x = 32, y = 63, z = -22, blurb = "Found this scenic waterfront!" } }
      end
      return {}
    end
    _recordedLandmarks = {}
    recordBuiltLandmark = function(kind, x, y, z, placed)
      _recordedLandmarks[#_recordedLandmarks + 1] = { kind = kind, x = x, y = y, z = z, placed = placed }
    end
    recordAdventure = function(kind, msg)
      local row = { kind = "story:" .. kind, label = kind, x = math.floor(me.x), y = math.floor(me.y), z = math.floor(me.z) }
      _adventures[#_adventures + 1] = row
      return row
    end
    bot = {
      task = function() return _curTask end,
      count = function() return 0 end,
      stop = function() _curTask = { active = false, kind = "tkNone" } end,
      goto_pos = function(x, y, z, r)
        _gotopos[#_gotopos + 1] = { x = x, y = y, z = z, r = r }
        _curTask = { active = true, kind = "tkGoto" }
      end,
      sail_boat = function() return true end,
      trade_villager = function() return true end,
      go_fishing = function() return true end,
      breed_animals = function() return true end,
      build_ascii = function() return true, "" end,
      sleep_bed = function() _sleepCalls = _sleepCalls + 1; return true end,
      near_structure = function() return false end,
      jobs = function() return {} end,
      queued = function() return {} end
    }
  """
  doAssert L.load(harness, "harness") == ""

  let checks = """
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative", home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    memory.set("village", { x = 20, z = -10 })

    -- 1. Successful daytime boat, trade, fishing, livestock, and far explore completions record adventure stories!
    me.x, me.y, me.z = 30, 64, 0
    tick = 1500
    on_task_done("tkSailBoat", true, "Sailed across open water.")
    on_task_done("tkTradeVillager", true, "Traded wheat for 2 emeralds.")
    on_task_done("tkFishing", true, "Caught 2 cod.")
    on_task_done("tkTendLivestock", true, "Bred 2 cows.")
    on_task_done("tkGoto", true, "Arrived at scenic hill.")
    assert(#_adventures == 5, "all 5 daytime adventure skill completions must record stories, got " .. tostring(#_adventures))

    -- Failed task or active threat must NOT record adventure stories.
    local preFail = #_adventures
    on_task_done("tkSailBoat", false, "Could not find water.")
    me.threatPresent, me.threatDist = true, 6.0
    on_task_done("tkFishing", true, "Caught 1 cod.")
    me.threatPresent, me.threatDist = false, 99.0
    assert(#_adventures == preFail, "failed or threat-active tasks must never log adventure stories")

    -- 2. Pre-dusk AND thunderstorm safety: late afternoon (tod=11600) OR midday thunderstorm while 40 blocks from home proactively heads home!
    me.x, me.y, me.z = 40, 64, 0
    _curTask = { active = false, kind = "tkNone" }
    local preHomeWalk = #_gotopos
    tick = 2000
    on_query("survival", { difficulty = "easy", timeOfDay = 11600, dayCount = 1, canSleepNow = false, isSleeping = false })
    assert(#_gotopos == preHomeWalk + 1 and _gotopos[#_gotopos].x < 25,
      "late afternoon far from base must proactively hop back toward home before dusk")

    me.x, me.y, me.z = 40, 64, 0
    _curTask = { active = false, kind = "tkNone" }
    local preStormWalk = #_gotopos
    tick = 2400
    on_query("survival", { difficulty = "easy", timeOfDay = 4000, dayCount = 1, isThundering = true, canSleepNow = true, isSleeping = false })
    assert(#_gotopos == preStormWalk + 1 and _gotopos[#_gotopos].x < 25,
      "midday thunderstorm far from base must proactively head home safely")

    -- Daytime (tod=4000) offers sail_boat and trade_villager cleanly; late afternoon (tod=11600) holds them!
    me.x, me.y, me.z = 0, 64, 0
    _curTask = { active = false, kind = "tkNone" }
    idleDecisionKey = nil
    tick = 5000
    on_query("survival", { difficulty = "easy", timeOfDay = 4000, dayCount = 1, canSleepNow = false, isSleeping = false })
    startIdleDecision({ oak_planks = 12, emerald = 4 })
    assert(_lastOffered and _lastOffered.sail_boat ~= nil and _lastOffered.trade_villager ~= nil,
      "midday safe base must offer sail_boat and trade_villager")

    idleDecisionKey = nil
    _lastOffered = nil
    tick = 5500
    on_query("survival", { difficulty = "easy", timeOfDay = 11600, dayCount = 1, canSleepNow = false, isSleeping = false })
    startIdleDecision({ oak_planks = 12, emerald = 4 })
    assert(_lastOffered and _lastOffered.sail_boat == nil and _lastOffered.trade_villager == nil,
      "late afternoon must hold new sail_boat/trade_villager excursions so bot returns home safely before dusk")

    -- 3. VR night/sleep phrases: gentle daytime explanation, threat guard, and smooth dusk/night sleep dispatch!
    players = { { id = 1, name = "Monofuel", x = 3, y = 64, z = 2 } }
    me.x, me.y, me.z = 0, 64, 0
    me.nonOverworld, me.threatPresent, me.threatDist = false, false, 99.0
    me.canSleepNow = false
    local preSleepSaid = #_said
    on_chat(1, "Monofuel", "Let's sleep!", "k-slp1", "", "00000000-0000-0000-0000-000000000001")
    assert(_sleepCalls == 0 and #_said == preSleepSaid + 1 and _said[#_said]:find("still daytime", 1, true),
      "daytime sleep phrase must explain gently without calling sleep_bed")

    -- Dusk/night with nearby threat warns instead of blindly sleeping.
    me.canSleepNow = true
    me.threatPresent, me.threatDist = true, 6.0
    on_chat(1, "Monofuel", "time for bed", "k-slp2", "", "00000000-0000-0000-0000-000000000001")
    assert(_sleepCalls == 0 and _said[#_said]:find("mob close by", 1, true),
      "sleep phrase under active threat must warn player first")

    -- Safe dusk/night dispatches bot.sleep_bed() cleanly for "goodnight" / "let's rest for the night".
    me.threatPresent, me.threatDist = false, 99.0
    on_chat(1, "Monofuel", "Goodnight!", "k-slp3", "", "00000000-0000-0000-0000-000000000001")
    assert(_sleepCalls == 1 and _said[#_said]:find("Goodnight!", 1, true),
      "safe night phrase must dispatch bot.sleep_bed()")

    -- 4. Bounded dawn/morning co-op check-in: fires ONCE after sleeping through the night with a human online,
    --    respects daytime respawn-check filter, avoids double-speaking humanRequestedTask, and enforces 12000-tick cooldown!
    tick = 6000
    on_task_done("tkSleep", true, "Set my respawn point at the bed (it's daytime, so I'll wait until dusk to sleep).")
    assert(not _said[#_said]:find("Good morning", 1, true), "daytime respawn set must NOT trigger morning check-in")

    local preMornSaid = #_said
    tick = 6100
    on_task_done("tkSleep", true, "Slept through the night—it's morning now.")
    assert(#_said == preMornSaid + 1 and _said[#_said]:find("Good morning, Monofuel!", 1, true)
      and _said[#_said]:find("campfire lounge", 1, true),
      "sleeping through night with player online must speak morning co-op check-in with fresh idea (no double-speak)")

    -- Cooldown suppresses duplicate morning check-in within 12000 ticks.
    tick = 8000
    on_task_done("tkSleep", true, "Slept through the night—it's morning now.")
    assert(#_said == preMornSaid + 1, "morning check-in must respect 12000-tick daily cooldown")

    -- Next day (>= 12000 ticks later) checks in cleanly again when safe!
    tick = 20000
    on_task_done("tkSleep", true, "Slept through the night—it's morning now.")
    assert(#_said == preMornSaid + 2, "morning check-in must fire cleanly on the next morning")

    -- 5. vr_social guards: splitSignLines handles leading/trailing pipes without shifting lines,
    --    and tourSpeak safely falls back to "Wayfolk" when me.displayName and me.name are nil.
    local linesLead = _WF.vrSocial.splitSignLines("|Copper Shrine|Day 4")
    assert(linesLead[1] == "Copper Shrine" and linesLead[2] == "Day 4" and linesLead[3] == "",
      "leading pipe must not shift sign text down to line 2")
    local linesBlank = _WF.vrSocial.splitSignLines("Copper Shrine||Day 4|")
    assert(linesBlank[1] == "Copper Shrine" and linesBlank[2] == "" and linesBlank[3] == "Day 4",
      "middle blank sign line must be preserved")
    local linesEmpty = _WF.vrSocial.splitSignLines("|||")
    assert(linesEmpty[1] == "" and linesEmpty[4] == "", "pipe-only sign text must stay empty")

    local savedName, savedDisplay = me.name, me.displayName
    me.name, me.displayName = nil, nil
    local preTourSaid = #_said
    on_chat(1, "Monofuel", "give me a tour", "k-tour-nil", "", "00000000-0000-0000-0000-000000000001")
    me.name, me.displayName = savedName, savedDisplay
    assert(#_said == preTourSaid + 1, "tourSpeak with nil displayName/name must fall back cleanly without error")

    -- 6. VR storytelling & scenic spot tour quick commands: "any adventures?", "what have you been up to?", "show me somewhere cool".
    local preAdvSaid = #_said
    on_chat(1, "Monofuel", "Any adventures?", "k-adv1", "", "00000000-0000-0000-0000-000000000001")
    assert(#_said == preAdvSaid + 1 and _said[#_said]:find("copper well shrine", 1, true),
      "any adventures? must speak natural storytelling catchup")
    on_chat(1, "Monofuel", "What have you been up to?", "k-adv2", "", "00000000-0000-0000-0000-000000000001")
    assert(#_said == preAdvSaid + 2 and _said[#_said]:find("boat voyage", 1, true),
      "what have you been up to? must weave adventures and builds naturally")

    local preCoolQ = #_tourQueries
    on_chat(1, "Monofuel", "Show me somewhere cool!", "k-cool1", "", "00000000-0000-0000-0000-000000000001")
    assert(#_tourQueries == preCoolQ + 1 and _tourQueries[#_tourQueries] == "somewhere_cool"
      and _said[#_said]:find("scenic waterfront", 1, true),
      "show me somewhere cool must guide the player to the standout scenic discovery")

    -- 7. recordBuiltLandmark fallback preserves true build origin even when bot walks away before completion,
    --    and design material-shortage cooldown uses bounded 1200/160-tick ergonomics with actionable lastFailure hint!
    tick = 22000
    me.x, me.y, me.z = 16, 66, -22
    local startedDesign = dispatchIdleChoice("build_design", {
      name = "lantern_arch", x = 18, y = 66, z = -24,
      design = { palette = { P = "oak_planks" }, layers = { { "PPP" } } }
    })
    assert(startedDesign ~= false and idleTaskActive == true and idleCurrentChoice == "build_design",
      "build_design must start cleanly")
    me.x, me.y, me.z = 52, 64, 41 -- bot walked far away before completion callback!
    local preRecLm = #_recordedLandmarks
    on_task_done("tkBuild", true, "Completed building the ascii:lantern_arch (22 blocks placed)")
    assert(#_recordedLandmarks == preRecLm + 1, "completed build_design must record landmark")
    local recLm = _recordedLandmarks[#_recordedLandmarks]
    assert(recLm.x == 18 and recLm.y == 66 and recLm.z == -24 and recLm.placed == 22,
      string.format("landmark must preserve true build origin (18,66,-24), got (%s,%s,%s)",
        tostring(recLm.x), tostring(recLm.y), tostring(recLm.z)))

    -- Material-shortage failure sets bounded 1200-tick per-design cooldown + 160-tick build_design breath
    -- and gives an actionable smaller-design / alternate-stock hint when retried during cooldown.
    tick = 23000
    idleTaskActive = true
    idleCurrentChoice = "build_design"
    on_task_done("tkBuild", false, "I need 20 copper_block to build a ascii:copper_dome (carrying 2).")
    local cfgAfterShort = memory.get("idle")
    assert(cfgAfterShort.failedUntil["design:copper_dome"] == 23000 + 1200,
      "per-design shortage cooldown must be bounded to 1200 ticks, got " .. tostring(cfgAfterShort.failedUntil["design:copper_dome"]))
    assert(cfgAfterShort.failedUntil.build_design == 23000 + 160,
      "shortage build_design retry breath must be 160 ticks, got " .. tostring(cfgAfterShort.failedUntil.build_design))
    tick = 23200
    local blockedRetry = dispatchIdleChoice("build_design", {
      name = "copper_dome", x = 10, y = 64, z = 10,
      design = { palette = { C = "copper_block" }, layers = { { "CCC" } } }
    })
    assert(blockedRetry == false, "design on shortage cooldown must reject retry")
    local cfgRetry = memory.get("idle")
    assert(type(cfgRetry.lastFailure) == "string" and cfgRetry.lastFailure:find("smaller", 1, true),
      "design cooldown rejection must set actionable lastFailure hint: " .. tostring(cfgRetry.lastFailure))

    -- 8. Phase 2 free daytime exploration walk_to: up to 64 blocks steps safely in <=24-block hops,
    --    while >64 blocks or nighttime >24 blocks rejects cleanly with honest lastFailure!
    tick = 24000
    me.x, me.y, me.z = 0, 64, 0
    me.nonOverworld, me.canSleepNow, me.threatPresent, me.threatDist, me.health = false, false, false, 99.0, 20
    local preHopCount = #_gotopos
    local okFarWalk = dispatchIdleChoice("walk_to", { x = 50, y = 64, z = 0 })
    assert(okFarWalk ~= false and #_gotopos == preHopCount + 1, "50-block safe daytime walk_to must step cleanly")
    local hop = _gotopos[#_gotopos]
    assert(hop.x > 20 and hop.x <= 25 and hop.y == -999,
      string.format("distant walk_to must step in <=24-block surface hop, got (%.1f,%.1f,%.1f)", hop.x, hop.y, hop.z))

    local okTooFar = dispatchIdleChoice("walk_to", { x = 80, y = 64, z = 0 })
    assert(okTooFar == false, ">64-block walk_to must reject cleanly")
    assert((memory.get("idle").lastFailure or ""):find("64 blocks", 1, true), "too-far failure must cite 64-block limit")

    me.canSleepNow = true
    local okNightFar = dispatchIdleChoice("walk_to", { x = 40, y = 64, z = 0 })
    assert(okNightFar == false, "nighttime walk_to >24 blocks must still enforce tight 24-block leash")
    me.canSleepNow = false
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua adventure/pre-dusk test failed: " & checkErr

block decorativePaletteLowStockAndDesignTwists:
  # Expanded VR decorative palette must surface visually rich accents.
  for item in ["red_banner", "moss_carpet", "flower_pot", "powered_rail", "glow_item_frame",
      "campfire", "poppy", "red_tulip", "painting", "oak_hanging_sign", "lantern", "chain",
      "bell", "vine", "flowering_azalea", "moss_block"]:
    doAssert isArchitecturalBlock(item), "expected decorative block in palette: " & item
  doAssert not isArchitecturalBlock("rotten_flesh")

  # Low structural stock (< 8 wood+stone+copper) must suggest charming small decorative builds instead of empty string!
  let lowStock = {"lantern": 2, "flower_pot": 3, "red_banner": 1, "campfire": 1}.toTable
  let lowIdeas = formatCreativeInspiration(lowStock, newJArray(), newJArray())
  doAssert "cozy campfire nook" in lowIdeas, lowIdeas
  doAssert "lantern path accent" in lowIdeas, lowIdeas
  doAssert "flower-pot garden border" in lowIdeas, lowIdeas
  doAssert "Design twist:" in lowIdeas, lowIdeas

  let lowPitch = formatCreativePitch(@[], lowStock, newJArray(), newJArray())
  doAssert "cozy campfire nook" in lowPitch and "Design twist:" notin lowPitch, lowPitch

  # Design twist rotates across consecutive builds so silhouettes stay fresh.
  let twist0 = pickDesignTwist(newJArray(), newJArray())
  let twist1 = pickDesignTwist(%*[{"kind": "ascii:one"}], newJArray())
  let twist2 = pickDesignTwist(%*[{"kind": "ascii:one"}, {"kind": "ascii:two"}], newJArray())
  doAssert twist0 != twist1 and twist1 != twist2

  # Phase 2 surveyed clear-plot coordinates: returns up to 3 non-overlapping flat dry plots (allowing thin snow)
  # while skipping water/buildings, and surfaces them directly inside formatSettlementBrief.
  let plots = findLocalClearPlots((10, 71, -20), proc(p: tuple[x, y, z: int]): string =
    if p.y == 70:
      if p.x == 10 and p.z == -20: return "water" # pond in center blocks overlapping plots
      return "grass_block"
    elif p.y == 71:
      if (p.x + p.z) mod 2 == 0: return "snow"
      return "air"
    "air", maxPlots = 3)
  doAssert plots.len >= 2 and plots.len <= 3, "expected 2-3 clear non-overlapping plots, got " & $plots.len
  for pl in plots:
    doAssert pl.y == 71 and pl.side in [3, 5]
    # Center water at (10,70,-20) must never lie inside any returned plot.
    doAssert not (10 >= pl.x and 10 < pl.x + pl.side and -20 >= pl.z and -20 < pl.z + pl.side)
  let briefWithPlots = formatSettlementBrief(@[], lowStock, newJArray(), newJArray(), plots)
  doAssert "Surveyed clear build_design plots nearby (use x,y,z directly):" in briefWithPlots, briefWithPlots

block morningCheckinFormatting:
  let mPitch = formatMorningCheckin("Monofuel", "With what we've got in stock, we could build a covered market stall!", newJArray())
  doAssert "Good morning, Monofuel!" in mPitch and "covered market stall" in mPitch
  let mStory = formatMorningCheckin("Monofuel", "", %*[{"kind": "story:boat_voyage", "label": "boat voyage"}])
  doAssert "Good morning, Monofuel!" in mStory and "boat voyage" in mStory
  let mPlain = formatMorningCheckin("", "", newJArray())
  doAssert "Good morning, friend!" in mPlain

echo "PASS adventure_stories (#128 autonomous adventure stories, anti-duplicate build variety, pre-dusk return safety, VR night/morning co-op)"
