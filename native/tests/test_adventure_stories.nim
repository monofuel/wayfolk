## Unit + Lua policy tests for #128 autonomous adventure stories, anti-duplicate creative variety,
## and daytime exploration pre-dusk return safety.

import
  std/[json, options, os, strutils, tables],
  ../[game_actions, lua53],
  ../bot/[nav, placement, runner, types],
  ../observations/[adventure_stories, block_map, discoveries, settlement_brief],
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
    _cancels = 0
    _sleepCalls = 0
    _recoverDeaths = 0
    _baseUpkeeps = 0
    _adventures = {}
    _discoveries = 0
    _placedBlocks = {}
    _minedBlocks = {}
    _droppedItems = {}
    _usedItems = {}
    _asciiCalls = {}
    _carried = { lantern = 4, oak_planks = 12, bone_meal = 3 }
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
      count = function(item) return _carried[item] or 0 end,
      stop = function() _curTask = { active = false, kind = "tkNone" } end,
      cancel_all = function() _cancels = _cancels + 1; _curTask = { active = false, kind = "tkNone" } end,
      goto_pos = function(x, y, z, r)
        _gotopos[#_gotopos + 1] = { x = x, y = y, z = z, r = r }
        _curTask = { active = true, kind = "tkGoto" }
      end,
      place_block = function(x, y, z, item)
        _placedBlocks[#_placedBlocks + 1] = { x = x, y = y, z = z, item = item }
        _curTask = { active = true, kind = "tkPlace" }
        return true
      end,
      mine_block = function(x, y, z, protect)
        _minedBlocks[#_minedBlocks + 1] = { x = x, y = y, z = z, protect = protect }
        _curTask = { active = true, kind = "tkMine" }
        return true
      end,
      drop_item = function(item, count)
        _droppedItems[#_droppedItems + 1] = { item = item, count = count }
        _curTask = { active = true, kind = "tkDropItem" }
        return true
      end,
      use_item_at = function(x, y, z, item, safeFree)
        _usedItems[#_usedItems + 1] = { x = x, y = y, z = z, item = item, safeFree = safeFree }
        _curTask = { active = true, kind = "tkUseHeld" }
        return true
      end,
      sail_boat = function() return true end,
      trade_villager = function() return true end,
      go_fishing = function() return true end,
      breed_animals = function() return true end,
      build_ascii = function(name, pal, layers, x, y, z, add)
        _asciiCalls[#_asciiCalls + 1] = { name = name, pal = pal, layers = layers, x = x, y = y, z = z, add = add }
        return true, ""
      end,
      sleep_bed = function() _sleepCalls = _sleepCalls + 1; return true end,
      recover_death = function() _recoverDeaths = _recoverDeaths + 1; _curTask = { active = true, kind = "tkDeathRecovery" } end,
      base_upkeep = function() _baseUpkeeps = _baseUpkeeps + 1; _curTask = { active = true, kind = "tkBaseUpkeep" } end,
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
    startIdleDecision({ oak_planks = 12, emerald = 4, oak_boat = 1 })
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
    me.x, me.y, me.z, me.canSleepNow = 16, 66, -22, false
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
    on_query("survival", { difficulty = "easy", timeOfDay = 6000, dayCount = 1, canSleepNow = false, isSleeping = false })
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

    -- 9. Phase 3 stringified JSON args.design executes cleanly; malformed/missing build_design
    --    surfaces an explicit actionable rejected: diagnostic instead of opaque silent drop.
    tick = 25000
    me.x, me.y, me.z = 0, 64, 0
    local preAscii = #_asciiCalls
    local okStrDesign = dispatchIdleChoice("build_design", {
      name = "snow_lantern_post",
      x = 4, y = 64, z = 4,
      design = '{"palette":{"L":"minecraft:lantern","F":"spruce_fence"},"layers":[["F"],["F"],["L"]]}'
    })
    assert(okStrDesign ~= false and #_asciiCalls == preAscii + 1,
      "stringified JSON build_design must normalize and dispatch cleanly")
    assert(_asciiCalls[#_asciiCalls].pal["L"] == "lantern" and _asciiCalls[#_asciiCalls].layers[3] == "L",
      "normalized stringified design must strip minecraft: prefix and flatten layers")

    local preLogCount = #_log
    idleDecisionKey = "agent:idle:bad_design"
    _curTask = { active = false, kind = "tkNone" }
    on_goal("agent:idle:bad_design", "build_design", { name = "broken_shed", design = "{not-json" }, "")
    local badFail = memory.get("idle").lastFailure or ""
    assert(badFail:find("rejected:", 1, true) and badFail:find("design JSON", 1, true),
      "invalid build_design must record actionable rejected: hint, got: " .. tostring(badFail))
    local sawRejectLog = false
    for i = preLogCount + 1, #_log do
      if _log[i]:find("model schema/arg rejected", 1, true) then sawRejectLog = true end
    end
    assert(sawRejectLog, "on_goal must log explicit rejection instead of opaque no executable model choice")

    -- 10. Phase 3 free-form place_block: places carried decorative block on clear supported cell,
    --     refuses protected blocks (chest/sign/bed/portal/crafting_table), uncarried items, and floating air!
    local prePlace = #_placedBlocks
    local okPlace = dispatchIdleChoice("place_block", { name = "minecraft:lantern", x = 2, y = 64, z = 2 })
    assert(okPlace ~= false and #_placedBlocks == prePlace + 1 and _placedBlocks[#_placedBlocks].item == "lantern",
      "carried lantern on supported clear cell must dispatch bot.place_block")

    local origWorldName = blocks.world_name
    blocks.world_name = function(x, y, z)
      if x == 3 and y == 64 and z == 2 then return "chest" end
      if x == 4 and y == 64 and z == 2 then return "oak_sign" end
      if x == 5 and y == 64 and z == 2 then return "crafting_table" end
      if x == 6 and y == 68 and z == 2 then return "air" end
      if x == 6 and y >= 67 and y <= 69 and z >= 1 and z <= 3 then return "air" end
      if x >= 5 and x <= 7 and y == 68 and z == 2 then return "air" end
      return y <= 63 and "grass_block" or "air"
    end
    assert(dispatchIdleChoice("place_block", { name = "lantern", x = 3, y = 64, z = 2 }) == false,
      "place_block must refuse replacing a chest")
    assert((memory.get("idle").lastFailure or ""):find("protected block chest", 1, true))
    assert(dispatchIdleChoice("place_block", { name = "lantern", x = 4, y = 64, z = 2 }) == false,
      "place_block must refuse replacing a sign")
    assert(dispatchIdleChoice("place_block", { name = "lantern", x = 5, y = 64, z = 2 }) == false,
      "place_block must refuse replacing a crafting_table")
    assert(dispatchIdleChoice("place_block", { name = "flower_pot", x = 2, y = 64, z = 2 }) == false,
      "place_block must refuse uncarried item cleanly")
    assert((memory.get("idle").lastFailure or ""):find("not carrying flower_pot", 1, true))
    assert(dispatchIdleChoice("place_block", { name = "lantern", x = 6, y = 68, z = 2 }) == false,
      "place_block must refuse mid-air floating cell with no adjacent support")
    assert(#_placedBlocks == prePlace + 1, "rejected place_block calls must never call bot.place_block")
    blocks.world_name = origWorldName

    -- startIdleDecision offers place_block, break_block, and drop_item when eligible.
    inventory = { { slot = 0, item = "lantern", count = 4 } }
    _curTask = { active = false, kind = "tkNone" }
    idleTaskActive = false
    idleDecisionKey = nil
    tick = 26000
    startIdleDecision({ oak_planks = 24 })
    assert(_lastOffered ~= nil and _lastOffered.place_block ~= nil
      and _lastOffered.break_block ~= nil and _lastOffered.drop_item ~= nil,
      "startIdleDecision must offer place_block, break_block, and drop_item when eligible")

    -- 11. Phase 4 safe free-form break_block, drop_item, and replant failure backoff!
    local origW2 = blocks.world_name
    blocks.world_name = function(x, y, z)
      if x == 2 and y == 64 and z == 2 then return "stone" end
      if x == 3 and y == 64 and z == 2 then return "chest" end
      if x == 4 and y == 64 and z == 2 then return "nether_portal" end
      if x == 5 and y == 64 and z == 2 then return "red_bed" end
      if x == 6 and y == 64 and z == 2 then return "cobblestone_wall" end
      if x == 7 and y == 64 and z == 2 then return "oak_leaves" end
      if x == 8 and y == 64 and z == 2 then return "cobblestone" end
      return y <= 63 and "grass_block" or "air"
    end
    local preMine = #_minedBlocks
    assert(dispatchIdleChoice("break_block", { x = 2, y = 64, z = 2 }) ~= false
      and #_minedBlocks == preMine + 1 and _minedBlocks[#_minedBlocks].protect == true,
      "break_block must allow normal stone with protectStructures=true")
    assert(dispatchIdleChoice("break_block", { x = 7, y = 64, z = 2 }) ~= false
      and #_minedBlocks == preMine + 2, "break_block must allow oak_leaves")
    assert(dispatchIdleChoice("break_block", { x = 3, y = 64, z = 2 }) == false, "must refuse chest")
    assert(dispatchIdleChoice("break_block", { x = 4, y = 64, z = 2 }) == false, "must refuse nether_portal")
    assert(dispatchIdleChoice("break_block", { x = 5, y = 64, z = 2 }) == false, "must refuse red_bed")
    assert(dispatchIdleChoice("break_block", { x = 6, y = 64, z = 2 }) == false, "must refuse cobblestone_wall")
    me.nearStructure = true
    assert(dispatchIdleChoice("break_block", { x = 8, y = 64, z = 2 }) == false, "must refuse cobblestone near structure")
    me.nearStructure = false
    assert(#_minedBlocks == preMine + 2, "refused break_block calls must never dispatch mine_block")
    blocks.world_name = origW2

    local preDrop = #_droppedItems
    assert(dispatchIdleChoice("drop_item", { name = "minecraft:LANTERN", count = 0 }) ~= false
      and #_droppedItems == preDrop + 1 and _droppedItems[#_droppedItems].item == "lantern"
      and _droppedItems[#_droppedItems].count == 1,
      "drop_item must normalize minecraft: prefix and clamp count=0 to 1")
    assert(dispatchIdleChoice("drop_item", { name = "diamond", count = 1 }) == false,
      "drop_item must reject uncarried items")

    tick = 27000
    on_task_done("tkTendCrops", false, "Crop missing at (-34, 70, -23). Could not safely replant.")
    assert((memory.get("idle").failedUntil.tend_crops or 0) == 27000 + 1200,
      "replant failure must set bounded 1200-tick tend_crops backoff")

    -- 12. Phase 5 fast post-task turnaround: 80 ticks on normal clean completion, 40 ticks with selfPlan,
    --     while failures and recent human chat (<1200 ticks) preserve full wait!
    local cfgTurn = memory.get("idle")
    cfgTurn.quietDelayTicks = 1200
    cfgTurn.selfPlan = nil
    memory.set("idle", cfgTurn)
    idleLastHumanChatTick = -9999
    me.x, me.y, me.z = 0, 64, 0
    me.health, me.threatPresent, me.threatDist = 20, false, 99.0
    tick = 28000
    idleTaskActive = true
    idleCurrentChoice = "place_block"
    on_task_done("tkPlace", true, "Placed lantern at 2, 64, 2.")
    local qd = getIdleCfg().quietDelayTicks
    assert(idleLastActivityTick == 28000 - (qd - 80),
      "clean completion without selfPlan must shorten wait to 80 ticks, got remaining=" .. tostring(qd - (28000 - idleLastActivityTick)))

    cfgTurn = memory.get("idle")
    cfgTurn.selfPlan = "Build a cozy lantern garden beside the path."
    memory.set("idle", cfgTurn)
    tick = 28500
    idleTaskActive = true
    idleCurrentChoice = "place_block"
    on_task_done("tkPlace", true, "Placed lantern at 3, 64, 2.")
    assert(idleLastActivityTick == 28500 - (qd - 40),
      "clean completion with active selfPlan must shorten wait to 40 ticks, got remaining=" .. tostring(qd - (28500 - idleLastActivityTick)))

    tick = 29000
    idleTaskActive = true
    idleCurrentChoice = "place_block"
    on_task_done("tkPlace", false, "Could not place lantern.")
    assert(idleLastActivityTick == 29000,
      "failed task must preserve normal wait without fast turnaround")

    idleLastHumanChatTick = 29200
    tick = 29500
    idleTaskActive = true
    idleCurrentChoice = "place_block"
    on_task_done("tkPlace", true, "Placed lantern at 4, 64, 2.")
    assert(idleLastActivityTick == 29500,
      "recent human chat (<1200 ticks) must preserve full human-chat courtesy delay")
    idleLastHumanChatTick = -9999

    -- 13. Phase 5 safe use_held / right-click world interaction: allows bone_meal & safe blocks (bell/lever/door),
    --     strictly refuses flint_and_steel, lava_bucket, fire_charge, tnt, water_bucket, and non-interactive chests!
    local origW3 = blocks.world_name
    blocks.world_name = function(x, y, z)
      if x == 2 and y == 64 and z == 2 then return "bell" end
      if x == 3 and y == 64 and z == 2 then return "lever" end
      if x == 4 and y == 64 and z == 2 then return "chest" end
      if x == 5 and y == 64 and z == 2 then return "grass_block" end
      return y <= 63 and "grass_block" or "air"
    end
    local preUse = #_usedItems
    assert(dispatchIdleChoice("use_held", { name = "minecraft:bone_meal", x = 5, y = 64, z = 2 }) ~= false
      and #_usedItems == preUse + 1 and _usedItems[#_usedItems].item == "bone_meal" and _usedItems[#_usedItems].safeFree == true,
      "use_held must allow carried bone_meal")
    assert(dispatchIdleChoice("use_held", { x = 2, y = 64, z = 2 }) ~= false
      and #_usedItems == preUse + 2 and _usedItems[#_usedItems].item == "hand",
      "use_held bare-hand must allow ringing a bell")
    assert(dispatchIdleChoice("use_held", { name = "hand", x = 3, y = 64, z = 2 }) ~= false
      and #_usedItems == preUse + 3, "use_held bare-hand must allow toggling a lever")
    for _, badItem in ipairs({ "flint_and_steel", "lava_bucket", "fire_charge", "tnt", "water_bucket" }) do
      assert(dispatchIdleChoice("use_held", { name = badItem, x = 2, y = 64, z = 2 }) == false,
        "use_held must refuse hazardous item " .. badItem)
    end
    assert(dispatchIdleChoice("use_held", { name = "hand", x = 4, y = 64, z = 2 }) == false,
      "use_held bare-hand must refuse non-interactive chest")
    assert(#_usedItems == preUse + 3, "refused use_held calls must never dispatch bot.use_item_at")
    blocks.world_name = origW3
    -- 13. Phase 8: 2nd consecutive build_design rejection backs off 200 ticks, and daytime home leash is 96 blocks.
    do
      local cReset = memory.get("idle") or {}
      cReset.rejectAction, cReset.rejectStreak = nil, 0
      cReset.failedUntil = {}
      cReset.home = { x = 0, y = 64, z = 0 }
      memory.set("idle", cReset)
      _curTask = { active = false, kind = "tkNone" }
      idleDecisionKey = "agent:idle:p8a"
      on_goal("agent:idle:p8a", "build_design", { name = "bad1", design = "{bad" }, "")
      local c1 = memory.get("idle")
      assert(c1.rejectStreak == 1 and (c1.failedUntil.build_design or 0) < tick + 200,
        "1st rejection keeps immediate retry open")
      idleDecisionKey = "agent:idle:p8b"
      on_goal("agent:idle:p8b", "build_design", { name = "bad2", design = "{bad" }, "")
      local c2 = memory.get("idle")
      assert(c2.rejectStreak == 2 and (c2.failedUntil.build_design or 0) >= tick + 200,
        "2nd consecutive rejection sets 200-tick cooldown")
      local oldGoto, gotos = bot.goto_pos, 0
      bot.goto_pos = function() gotos = gotos + 1 end
      me.x, me.y, me.z, me.canSleepNow, me.health, me.inWater, me.nonOverworld = 45, 64, 0, false, 20, false, false
      idleTaskActive, idleCurrentChoice = true, "tend_crops"
      on_task_done("tkTendCrops", true, "Harvested")
      assert(gotos == 0, "daytime 45-block drift must not trigger return_home")
      me.y = 50
      idleTaskActive, idleCurrentChoice = true, "tend_crops"
      on_task_done("tkTendCrops", true, "Harvested")
      assert(gotos == 1, "belowBase must still trigger return_home")
      gotos = 0
      me.x, me.y, me.z = 100, 64, 0
      idleTaskActive, idleCurrentChoice = true, "tend_crops"
      on_task_done("tkTendCrops", true, "Harvested")
      assert(gotos == 1, "daytime >96-block drift triggers return_home")
      gotos = 0
      me.x, me.y, me.z, me.canSleepNow = 60, 64, 0, true
      idleTaskActive, idleCurrentChoice = true, "tend_crops"
      on_task_done("tkTendCrops", true, "Harvested")
      assert(gotos == 1, "night >48-block drift triggers return_home")
      bot.goto_pos = oldGoto
    end

    -- 14. Phase 9: use_held namespace guard, nil-count safety, and plaque VR landmarks.
    do
      local inv = { { item = "minecraft:bone_meal", count = 5 } }
      assert(_WF.goalVerify.canOfferUseHeld(inv, false), "canOfferUseHeld must accept namespaced bone_meal")
      local nilCountBot = { count = function() return nil end }
      local okNil, errNil = _WF.goalVerify.validateFreeUseHeld(0, 64, 0, "bone_meal", 1, 64, 0, blocks, nilCountBot)
      assert(not okNil and type(errNil) == "string" and errNil:find("rejected", 1, true),
        "validateFreeUseHeld must reject cleanly when bot.count returns nil")
      memory.set("built_landmarks", {})
      me.x, me.y, me.z = 10, 64, 20
      idleCurrentChoice = "place_sign"
      on_task_done("tkPlaceSign", true, "Placed sign at entrance")
      local landmarks = memory.get("built_landmarks")
      assert(type(landmarks) == "table" and #landmarks >= 1, "tkPlaceSign must save a VR landmark")
      assert(landmarks[1].kind == "plaque", "landmark must be kind=plaque")
    end

    -- 15. #148 hard sunset abort: active open-surface field tasks abort at dusk and hop toward home,
    -- while combat/fire/sleep tasks and deep underground (y<56) chores keep running.
    do
      on_chat(1, "Monofuel", "stop tour", "k-stop-tour", "", "00000000-0000-0000-0000-000000000001")
      me.x, me.y, me.z = 40, 64, 0
      memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, failedUntil = {} })
      local preAbortWalk, preAbortCancel = #_gotopos, _cancels
      _curTask = { active = true, kind = "tkHarvestTrees" }
      idleCurrentChoice = nil
      tick = 3000
      on_query("survival", { difficulty = "easy", timeOfDay = 11800, dayCount = 1, canSleepNow = false, isSleeping = false })
      assert(#_gotopos == preAbortWalk + 1 and _gotopos[#_gotopos].x < 25 and _cancels == preAbortCancel + 1,
        "active tkHarvestTrees at dusk >24 blocks from home must hard-abort, cancel and hop toward home")
      assert(_log[#_log]:find("aborting tkHarvestTrees", 1, true),
        "dusk abort must log the aborted task kind")

      -- The return_home guard must not restart our own return walk on the next tick.
      local preRepeatWalk = #_gotopos
      on_query("survival", { difficulty = "easy", timeOfDay = 11800, dayCount = 1, canSleepNow = false, isSleeping = false })
      assert(#_gotopos == preRepeatWalk, "an in-flight return_home walk must not be restarted every tick")

      _curTask = { active = true, kind = "tkBuild" }
      idleCurrentChoice = nil
      local preBuildWalk = #_gotopos
      tick = 3100
      on_query("survival", { difficulty = "easy", timeOfDay = 11800, dayCount = 1, canSleepNow = false, isSleeping = false })
      assert(#_gotopos == preBuildWalk + 1, "active tkBuild at dusk must also hard-abort toward home")

      -- Non-abortable safety tasks keep running at dusk.
      for _, kind in ipairs({ "tkCombat", "tkExtinguish", "tkSleep" }) do
        _curTask = { active = true, kind = kind }
        idleCurrentChoice = nil
        local preKeepWalk = #_gotopos
        tick = 3200
        on_query("survival", { difficulty = "easy", timeOfDay = 11800, dayCount = 1, canSleepNow = false, isSleeping = false })
        assert(#_gotopos == preKeepWalk, kind .. " must never be hard-aborted at dusk")
      end

      -- Deep underground (y < 56) field tasks are never dusk-aborted.
      me.y = 40
      _curTask = { active = true, kind = "tkHarvestTrees" }
      idleCurrentChoice = nil
      local preDeepWalk = #_gotopos
      tick = 3300
      on_query("survival", { difficulty = "easy", timeOfDay = 11800, dayCount = 1, canSleepNow = false, isSleeping = false })
      assert(#_gotopos == preDeepWalk, "underground y<56 field tasks must not be dusk-aborted")
      me.y = 64
    end

    -- 16. #149 non-suicide death-recovery gate: first death corpse-runs, a second
    -- distinct death within 16 blocks writes off, same-tick polls never double-count,
    -- and a naked bot at base with stocked gear runs base_upkeep before recover_death.
    do
      memory.set("death_history", nil); memory.set("death_written_off_tick", nil)
      memory.set("death_regeared_tick", nil)
      inventory = {}; wornEquipment = {}
      me.nearStructure = false; me.threatPresent, me.threatDist = false, 99
      _curTask = { active = false, kind = "tkNone" }
      idleTaskActive = false; idleCurrentChoice = nil; idleDecisionKey = nil
      tick = 4000
      startIdleDecision({})
      local preRec = _recoverDeaths
      on_query("survival", { lastDeath = { x = 0, y = 64, z = 0, tick = 100 } })
      assert(_recoverDeaths == preRec + 1, "first death must call bot.recover_death()")
      _curTask = { active = false, kind = "tkNone" }; idleTaskActive = false
      local preRec2, preLog = _recoverDeaths, #_log
      tick = 4100
      on_query("survival", { lastDeath = { x = 5, y = 64, z = 0, tick = 200 } })
      assert(_recoverDeaths == preRec2, "repeated nearby death must write off, not recover_death")
      local sawWriteOff = false
      for i = preLog + 1, #_log do
        if _log[i]:find("writing off repeated death site", 1, true) then sawWriteOff = true end
      end
      assert(sawWriteOff, "write-off must log the repeated death site")
      local preHist = #(memory.get("death_history") or {})
      _curTask = { active = false, kind = "tkNone" }; idleTaskActive = false
      tick = 4200
      on_query("survival", { lastDeath = { x = 5, y = 64, z = 0, tick = 200 } })
      assert(#(memory.get("death_history") or {}) == preHist, "same-tick poll must not double-count")
      memory.set("death_history", nil); memory.set("death_regeared_tick", nil)
      me.nearStructure = true; inventory = {}; wornEquipment = {}
      _curTask = { active = false, kind = "tkNone" }
      idleTaskActive = false; idleCurrentChoice = nil; idleDecisionKey = nil
      startIdleDecision({ iron_sword = 1 })
      local preUp, preRec3 = _baseUpkeeps, _recoverDeaths
      tick = 4300
      on_query("survival", { lastDeath = { x = 0, y = 64, z = 0, tick = 300 } })
      assert(_baseUpkeeps == preUp + 1, "naked bot at base must call base_upkeep for spare gear")
      assert(_recoverDeaths == preRec3 and idleTaskActive == true,
        "re-gear must not corpse-run in the same tick and must stay idle-active")
    end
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
  # Softmax 9x5/7x7 over-pick fix: the brief must bind design footprints to offered plot dimensions.
  let p0 = plots[0]
  doAssert "(" & $p0.x & "," & $p0.y & "," & $p0.z & ")[" & $p0.side & "x" & $p0.side & "]" in briefWithPlots, briefWithPlots
  doAssert "Fit each build_design footprint within the offered plot's WxD size" in briefWithPlots, briefWithPlots
  doAssert "walk_to a larger clearing first" in briefWithPlots, briefWithPlots

block phase3SnowClearPlotsAndPlacementValidation:
  # Snowhaven thin snow layers (`snow`, `snow_layer`), `short_grass`, and `snow_block` ground
  # must still yield valid clear plots in BOTH block_map.renderBlockMap AND settlement_brief.findLocalClearPlots!
  let snowyBlockAt = proc(p: BlockPos): string =
    if p.y == 70:
      return (if p.x < 0: "snow_block" else: "grass_block")
    elif p.y == 71:
      let m = (p.x + p.z) and 3
      if m == 0: return "snow_layer"
      elif m == 1: return "snow"
      elif m == 2: return "short_grass"
      else: return "poppy"
    "air"
  let rendered = renderBlockMap(
    BlockMapArguments(x: some(0), y: some(71), z: some(0), radius: some(4), vertical: some(3)),
    (0, 71, 0), 100, snowyBlockAt)
  doAssert rendered.ok and rendered.clear_plots.len > 0,
    "renderBlockMap clear_plots must allow thin snow_layer/snow/short_grass over grass_block & snow_block"
  doAssert rendered.clear_plots[0].origin.y == 71

  let localSnowPlots = findLocalClearPlots((0, 71, 0), snowyBlockAt, maxPlots = 3)
  doAssert localSnowPlots.len > 0 and localSnowPlots[0].y == 71,
    "findLocalClearPlots must allow thin snow_layer and short_grass"

  # Phase 10: minecart rails must never appear inside a clear build plot (#135 friction).
  let railBlockAt = proc(p: BlockPos): string =
    if p.y == 70: return "grass_block"
    elif p.y == 71 and p.x == 1 and p.z == 0: return "rail"
    elif p.y == 71: return "air"
    "air"
  let railPlots = findLocalClearPlots((0, 71, 0), railBlockAt, maxPlots = 3)
  for pl in railPlots:
    doAssert not (1 >= pl.x and 1 < pl.x + pl.side and 0 >= pl.z and 0 < pl.z + pl.side),
      "findLocalClearPlots must reject plots containing rails"

  # validateIdleAction parses stringified JSON `design` (object palette + minecraft: prefix + slash layers)
  # and validates free-form `place_block` safely.
  let offered = {"build_design": "Build original", "place_block": "Place one block"}.toOrderedTable
  let strDesign = validateIdleAction("build_design",
    """{"name":"snow_shrine","x":4,"y":71,"z":-6,"design":"{\"palette\":{\"S\":\"minecraft:stone_bricks\",\"L\":\"lantern\"},\"layers\":[\"SSS/S.S/SSS\",\"L.L/.../L.L\"]}"}""",
    offered, 0)
  doAssert strDesign.choice == "build_design" and strDesign.arguments.design.isSome
  doAssert strDesign.arguments.design.get().layers == @["SSS/S.S/SSS", "L.L/.../L.L"]

  let placeAct = validateIdleAction("game_action",
    """{"action":"place_block","name":"minecraft:lantern","x":4,"y":71,"z":-6}""", offered, 0)
  doAssert placeAct.choice == "place_block" and placeAct.arguments.name == "lantern"
  try:
    discard validateIdleAction("game_action",
      """{"action":"place_block","name":"tnt","x":4,"y":71,"z":-6}""", offered, 0)
    doAssert false, "place_block must reject forbidden item tnt"
  except ValueError: discard

  # Nim stepPlacement refuses replacing protected blocks (chest/barrel/sign/bed/portal/crafting_table).
  for prot in ["chest", "barrel", "oak_sign", "red_bed", "nether_portal", "crafting_table", "obsidian"]:
    doAssert isProtectedPlacementTarget(prot), "must protect " & prot
  doAssert not isProtectedPlacementTarget("air") and not isProtectedPlacementTarget("snow_layer")
  var pTask = BotTask(kind: tkPlace, targetPos: (2, 71, 2), targetItem: "lantern", deadlineTick: 400,
    nav: initNav(2.5, 71.5, 2.5, 3.2))
  let pView = ActorView(x: 1.5, y: 71.0, z: 1.5, onGround: true, hasLook: true, look: (2, 71, 2), lookBlock: "chest")
  var pIn = neutralInput(0, 0)
  var pQ: Option[BotQueryReq]
  pTask.stepPlacement(pView, pIn, pQ)
  doAssert pTask.finished and not pTask.ok and "protected block chest" in pTask.message and pQ.isNone

block phase4BreakGuardDropAndGameActionsNormalization:
  # Protected break targets: storage, portals, beds, doors, walls, masonry, crops are refused; stone/leaves allowed.
  for prot in ["chest", "barrel", "oak_sign", "red_bed", "nether_portal", "obsidian",
      "crafting_table", "oak_door", "cobblestone_wall", "stone_bricks", "farmland", "bedrock"]:
    doAssert isProtectedBreakTarget(prot), "break guard must protect " & prot
  for okBlk in ["stone", "dirt", "gravel", "oak_leaves", "snow_layer", "cobweb"]:
    doAssert not isProtectedBreakTarget(okBlk), "break guard should allow " & okBlk

  # Nim tkMine with mineProtectedOnly=true refuses inspected protected blocks before swinging tool.
  var mTask = BotTask(kind: tkMine, targetPos: (2, 71, 2), targetItem: "chest",
    mineProtectedOnly: true, deadlineTick: 400, nav: initNav(2.5, 71.5, 2.5, 3.2))
  let mView = ActorView(x: 1.5, y: 71.0, z: 1.5, onGround: true, hasLook: true, look: (2, 71, 2), lookBlock: "chest")
  var mIn = neutralInput(0, 0)
  var mQ: Option[BotQueryReq]
  stepTask(mTask, mView, mIn, mQ, initTable[string, int32]())
  doAssert mTask.finished and not mTask.ok and "protected block chest" in mTask.message and not mIn.mine

  # game_actions.nim: strip name before 64-char cap, clamp count=0 -> 1, normalize minecraft:/uppercase, validate break_block & drop_item.
  let offered = {
    "break_block": "Break block",
    "drop_item": "Drop item",
    "craft_item": "Craft item"
  }.toOrderedTable
  let padded64 = "   " & "a".repeat(64) & "   "
  let dropNorm = validateAction($(%*{"action": "drop_item", "name": "  minecraft:OAK_PLANKS  ", "count": 0}), offered, 4, idle = true)
  doAssert dropNorm.choice == "drop_item" and dropNorm.arguments.name == "oak_planks" and dropNorm.arguments.count.get() == 1
  let craftPadded = validateAction($(%*{"action": "craft_item", "name": padded64, "items": [{"item": "minecraft:TORCH", "count": 0}]}), offered, 4, idle = false)
  doAssert craftPadded.arguments.name.len == 64 and craftPadded.arguments.items[0].item == "torch" and craftPadded.arguments.items[0].count == 1
  let brk = validateIdleAction("game_action", """{"action":"break_block","x":3,"y":71,"z":-4}""", offered, 0)
  doAssert brk.choice == "break_block" and brk.arguments.x.get() == 3 and brk.arguments.y.get() == 71 and brk.arguments.z.get() == -4
  try:
    discard validateIdleAction("game_action", """{"action":"break_block","x":3,"z":-4}""", offered, 0)
    doAssert false, "break_block must require all three coordinates"
  except ValueError: discard

block phase5SafeUseHeldAndHazardousRefusal:
  for haz in ["flint_and_steel", "lava_bucket", "fire_charge", "tnt", "water_bucket", "end_crystal"]:
    doAssert isHazardousUseItem(haz), "must mark hazardous: " & haz
  doAssert not isHazardousUseItem("bone_meal") and not isHazardousUseItem("hand")
  for safeBlk in ["bell", "lever", "note_block", "oak_door", "spruce_fence_gate", "oak_trapdoor", "stone_button", "campfire"]:
    doAssert isSafeInteractBlock(safeBlk), "must allow safe interact: " & safeBlk
  doAssert not isSafeInteractBlock("chest") and not isSafeInteractBlock("tnt")

  let offered = {"use_held": "Interact with block"}.toOrderedTable
  let bm = validateIdleAction("game_action", """{"action":"use_held","name":"minecraft:bone_meal","x":2,"y":64,"z":3}""", offered, 0)
  doAssert bm.choice == "use_held" and bm.arguments.name == "bone_meal"
  let bare = validateIdleAction("game_action", """{"action":"use_held","x":2,"y":64,"z":3}""", offered, 0)
  doAssert bare.choice == "use_held" and bare.arguments.name == "hand"
  for haz in ["flint_and_steel", "lava_bucket", "fire_charge", "tnt"]:
    try:
      discard validateIdleAction("game_action", "{\"action\":\"use_held\",\"name\":\"" & haz & "\",\"x\":2,\"y\":64,\"z\":3}", offered, 0)
      doAssert false, "use_held must reject hazardous item " & haz
    except ValueError: discard

  # Nim tkUseHeld bare-hand interacts cleanly with a bell and refuses a chest.
  var bellTask = BotTask(kind: tkUseHeld, targetPos: (2, 64, 2), targetItem: "hand",
    deadlineTick: 400, nav: initNav(2.5, 64.5, 2.5, 3.2))
  let bellView = ActorView(x: 1.5, y: 64.0, z: 1.5, onGround: true, hasLook: true, look: (2, 64, 2), lookBlock: "bell")
  var uIn = neutralInput(0, 0)
  var uQ: Option[BotQueryReq]
  for _ in 1 .. 3: stepTask(bellTask, bellView, uIn, uQ, initTable[string, int32]())
  doAssert not bellTask.finished and not uIn.use
  stepTask(bellTask, bellView, uIn, uQ, initTable[string, int32]())
  doAssert uIn.use and not bellTask.finished
  uIn = neutralInput(0, 0)
  for _ in 1 .. 2: stepTask(bellTask, bellView, uIn, uQ, initTable[string, int32]())
  doAssert bellTask.finished and bellTask.ok and "bell" in bellTask.message

  var chestTask = BotTask(kind: tkUseHeld, targetPos: (2, 64, 2), targetItem: "hand",
    deadlineTick: 400, nav: initNav(2.5, 64.5, 2.5, 3.2))
  let chestView = ActorView(x: 1.5, y: 64.0, z: 1.5, onGround: true, hasLook: true, look: (2, 64, 2), lookBlock: "chest")
  for _ in 1 .. 4:
    uIn = neutralInput(0, 0)
    stepTask(chestTask, chestView, uIn, uQ, initTable[string, int32]())
  doAssert chestTask.finished and not chestTask.ok and not uIn.use

block morningCheckinFormatting:
  let mPitch = formatMorningCheckin("Monofuel", "With what we've got in stock, we could build a covered market stall!", newJArray())
  doAssert "Good morning, Monofuel!" in mPitch and "covered market stall" in mPitch
  let mStory = formatMorningCheckin("Monofuel", "", %*[{"kind": "story:boat_voyage", "label": "boat voyage"}])
  doAssert "Good morning, Monofuel!" in mStory and "boat voyage" in mStory
  let mPlain = formatMorningCheckin("", "", newJArray())
  doAssert "Good morning, friend!" in mPlain

echo "PASS adventure_stories (#128 autonomous adventure stories, anti-duplicate build variety, pre-dusk return safety, VR night/morning co-op)"
