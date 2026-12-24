## Unit + Lua policy tests for #128 scenic discovery journal, build recap, and VR co-op tour.

import
  std/[json, options, os, strutils, tables],
  ../bot/types,
  ../lua53,
  ../observations/[discoveries, settlement_brief],
  ./lua_test_helper

block discoveryDetectionAndDedup:
  let home = some((0, 64, 0))
  var journal = newJArray()

  # 1. Scenic waterfront: water + sandy shore in local 9x5x9 view.
  let waterfront = detectScenicDiscovery((30, 64, -20), false, false, home, none(tuple[x, z: int]),
    journal, 1000, proc(pos: BlockPos): string =
      if pos.y == 63 and pos.x <= 29: "water"
      elif pos.y == 63 and pos.x >= 30: "sand"
      else: "air")
  doAssert waterfront.isSome
  doAssert waterfront.get(){"kind"}.getStr == "waterfront"
  doAssert waterfront.get(){"label"}.getStr == "scenic waterfront"
  doAssert appendDiscovery(journal, waterfront.get())

  # Duplicate waterfront 6 blocks away must be deduplicated.
  let nearDup = detectScenicDiscovery((34, 64, -18), false, false, home, none(tuple[x, z: int]),
    journal, 1200, proc(pos: BlockPos): string =
      if pos.y == 63 and pos.x <= 33: "water"
      elif pos.y == 63: "sand"
      else: "air")
  doAssert nearDup.isNone

  # 2. Highland overlook: elevated >= 8 blocks above home with open sky.
  let overlook = detectScenicDiscovery((60, 76, 15), false, false, home, none(tuple[x, z: int]),
    journal, 1400, proc(pos: BlockPos): string =
      if pos.y == 75: "grass_block" else: "air")
  doAssert overlook.isSome
  doAssert overlook.get(){"kind"}.getStr == "overlook"
  doAssert appendDiscovery(journal, overlook.get())

  # 3. Natural cave opening: stone overhang with air underneath.
  let cave = detectScenicDiscovery((-40, 60, 40), false, false, home, none(tuple[x, z: int]),
    journal, 1600, proc(pos: BlockPos): string =
      if pos.y == 62 or pos.y == 59: "stone"
      elif pos.x == -44: "coal_ore"
      else: "air")
  doAssert cave.isSome
  doAssert cave.get(){"kind"}.getStr == "cave_mouth"
  doAssert appendDiscovery(journal, cave.get())

  # 4. Woodland grove: natural logs + leaves + grassy floor.
  let grove = detectScenicDiscovery((-30, 65, -45), false, false, home, none(tuple[x, z: int]),
    journal, 1800, proc(pos: BlockPos): string =
      if pos.y == 64: "grass_block"
      elif pos.y in 65..66 and pos.x in -31 .. -30 and pos.z in -46 .. -45: "oak_log"
      elif pos.y == 67 and pos.x in -32 .. -29 and pos.z in -47 .. -44: "oak_leaves"
      else: "air")
  doAssert grove.isSome
  doAssert grove.get(){"kind"}.getStr == "grove"
  doAssert appendDiscovery(journal, grove.get())

  # 5. Non-Overworld must never log Overworld scenic discoveries.
  let netherSkip = detectScenicDiscovery((100, 80, 100), true, false, home, none(tuple[x, z: int]),
    journal, 2000, proc(pos: BlockPos): string = "grass_block")
  doAssert netherSkip.isNone

  # 6. Bounded FIFO journal cap (MaxDiscoveries = 12).
  for i in 0 ..< 15:
    discard appendDiscovery(journal, %*{
      "kind": "grove", "label": "woodland grove",
      "x": 200 + i * 30, "y": 64, "z": 200, "summary": "trees", "at": 3000 + i
    })
  doAssert journal.len == MaxDiscoveries

block privacyAndTourStopPlanning:
  # Privacy: raw player-authored landmark `name` must never leak into chat/idle recaps or tour stops.
  let landmarks = %*[
    {"name": "Secret Player Stash", "kind": "ascii:lakeside_gazebo", "x": 28, "y": 64, "z": -16},
    {"name": "Private Note", "kind": "watchtower", "x": -12, "y": 68, "z": 18, "blurb": "Lookout tower."}
  ]
  let discoveries = %*[
    {"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22,
      "summary": "open water shoreline great for a dock, bridge, or fishing spot"},
    {"kind": "overlook", "label": "highland overlook", "x": 62, "y": 78, "z": 10,
      "summary": "elevated vista overlooking the surrounding terrain"}
  ]

  let chatRecap = formatJournalRecap(landmarks, discoveries, forIdle = false)
  doAssert "lakeside gazebo at (28,64,-16)" in chatRecap
  doAssert "scenic waterfront at (32,63,-22)" in chatRecap
  doAssert "highland overlook at (62,78,10)" in chatRecap
  doAssert "Secret Player Stash" notin chatRecap
  doAssert "Private Note" notin chatRecap

  let idleRecap = formatJournalRecap(landmarks, discoveries, forIdle = true)
  doAssert "ascii:lakeside_gazebo@(28,64,-16)" in idleRecap
  doAssert "scenic waterfront@(32,63,-22)" in idleRecap
  doAssert "Secret Player Stash" notin idleRecap

  # Targeted query "river" resolves to scenic waterfront stop first.
  let riverTour = planTourStops(landmarks, discoveries, "river", 0.0, 64.0, 0.0)
  doAssert riverTour.len == 1
  doAssert riverTour[0]{"kind"}.getStr == "waterfront"
  doAssert riverTour[0]{"isDiscovery"}.getBool == true

  # Targeted query "gazebo" resolves to lakeside gazebo without leaking raw player label.
  let gazeboTour = planTourStops(landmarks, discoveries, "gazebo", 0.0, 64.0, 0.0)
  doAssert gazeboTour.len == 1
  doAssert gazeboTour[0]{"name"}.getStr == "lakeside gazebo"
  doAssert "Secret Player Stash" notin $gazeboTour

  # General tour orders nearest-first from bot position (0,64,0) -> watchtower (-12,18) is nearest.
  let generalTour = planTourStops(landmarks, discoveries, "", 0.0, 64.0, 0.0)
  doAssert generalTour.len == 4
  doAssert generalTour[0]{"kind"}.getStr == "watchtower"

block originalBuildLandmarkRecording:
  var built = newJArray()
  let shrine = makeBuiltLandmark("ascii:copper_well_shrine", 10, 64, 20, 34, 5000)
  doAssert shrine != nil
  doAssert shrine{"name"}.getStr == "copper well shrine"
  doAssert shrine{"kind"}.getStr == "ascii:copper_well_shrine"
  doAssert shrine{"blocksPlaced"}.getInt == 34
  doAssert "34-block copper well shrine" in shrine{"blurb"}.getStr
  doAssert upsertBuiltLandmark(built, shrine)
  doAssert built.len == 1

  # Updating the same build or an overlapping ascii:* build within 3 blocks replaces instead of duplicating.
  let updatedShrine = makeBuiltLandmark("ascii:copper_well_shrine", 11, 64, 20, 42, 5200)
  doAssert upsertBuiltLandmark(built, updatedShrine)
  doAssert built.len == 1 and built[0]{"blocksPlaced"}.getInt == 42

  # Chat recap highlights block count for VR players; idle recap stays compact for Qwen4.
  let chat = formatJournalRecap(built, newJArray(), forIdle = false)
  doAssert "copper well shrine (42 blocks) at (11,64,20)" in chat
  let idle = formatJournalRecap(built, newJArray(), forIdle = true)
  doAssert "ascii:copper_well_shrine@(11,64,20)" in idle
  doAssert "42 blocks" notin idle

  # Tour stop uses safe generated blurb with block count and never leaks untrusted raw text on ascii:* entries.
  built[0]["name"] = %"Private Secret Label"
  built[0]["blurb"] = %"Private Secret Blurb"
  let tour = planTourStops(built, newJArray(), "shrine", 0.0, 64.0, 0.0)
  doAssert tour.len == 1
  doAssert "42-block copper well shrine" in tour[0]{"blurb"}.getStr
  doAssert "Private Secret" notin $tour

block vrWelcomeCatchupAndSightseeing:
  # Empty journal stays silent instead of generic filler.
  doAssert formatWelcomeCatchup("Monofuel", newJArray(), newJArray()) == ""

  let built = %*[
    {"name": "Secret Player Box", "kind": "ascii:copper_well_shrine", "x": 10, "y": 64, "z": 20, "blocksPlaced": 34}
  ]
  let disc = %*[
    {"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22,
      "summary": "open water shoreline great for a dock, bridge, or fishing spot"}
  ]
  let welcomeBoth = formatWelcomeCatchup("Monofuel", built, disc)
  doAssert "Welcome back, Monofuel!" in welcomeBoth
  doAssert "34-block copper well shrine" in welcomeBoth
  doAssert "scenic waterfront" in welcomeBoth
  doAssert "give me a tour" in welcomeBoth
  doAssert "Secret Player Box" notin welcomeBoth

  let welcomeDiscOnly = formatWelcomeCatchup("Monofuel", newJArray(), disc)
  doAssert "scenic waterfront" in welcomeDiscOnly and "Welcome back, Monofuel!" in welcomeDiscOnly

  # Nim evaluateVrWelcome enforces empty-world/absence detection, combat guard, and 6000-tick reconnect cooldown.
  var wState = newJObject()
  let monofuel = @[PlayerInfo(id: 1, name: "Monofuel", x: 4.0, y: 64.0, z: 4.0)]
  # Initially empty world sets sawEmpty=true without dirtying disk.
  let r0 = evaluateVrWelcome(0.0, 0.0, @[], true, 1000, wState, built, disc)
  doAssert r0.greeting == "" and not r0.persistDirty
  # Player joins during combat (safeToGreet=false) -> must NOT interrupt combat!
  let rCombat = evaluateVrWelcome(0.0, 0.0, monofuel, false, 1010, wState, built, disc)
  doAssert rCombat.greeting == ""
  # Player leaves and returns later (>=600 ticks) when safe -> greets ONCE!
  discard evaluateVrWelcome(0.0, 0.0, @[], true, 1100, wState, built, disc)
  let rWelcome = evaluateVrWelcome(0.0, 0.0, monofuel, true, 1800, wState, built, disc)
  doAssert "Welcome back, Monofuel!" in rWelcome.greeting and rWelcome.persistDirty
  # Reconnect inside 6000-tick cooldown must NOT spam greeting!
  discard evaluateVrWelcome(0.0, 0.0, @[], true, 2000, wState, built, disc)
  let rCooldown = evaluateVrWelcome(0.0, 0.0, monofuel, true, 3000, wState, built, disc)
  doAssert rCooldown.greeting == ""
  # Reconnect after >=6000 ticks + >=600 ticks away greets again cleanly!
  discard evaluateVrWelcome(0.0, 0.0, @[], true, 7500, wState, built, disc)
  let rAgain = evaluateVrWelcome(0.0, 0.0, monofuel, true, 8200, wState, built, disc)
  doAssert "Welcome back, Monofuel!" in rAgain.greeting

  # Nearby sightseeing surfaces proud privacy-safe commentary and respects seenKeys dedup.
  let nearShrine = findNearbySightseeing(14.0, 64.0, 22.0, built, disc, newJObject(), 12.0)
  doAssert nearShrine.isSome
  doAssert nearShrine.get(){"name"}.getStr == "copper well shrine"
  doAssert "34-block copper well shrine" in nearShrine.get(){"commentary"}.getStr
  doAssert "Secret Player Box" notin $nearShrine.get()
  var seen = %*{nearShrine.get(){"key"}.getStr: true}
  doAssert findNearbySightseeing(14.0, 64.0, 22.0, built, disc, seen, 12.0).isNone
  let nearWater = findNearbySightseeing(30.0, 64.0, -20.0, built, disc, seen, 12.0)
  doAssert nearWater.isSome and nearWater.get(){"isDiscovery"}.getBool
  doAssert "scenic waterfront" in nearWater.get(){"commentary"}.getStr

block playerBookmarkNewestShowcaseAndCreativePitch:
  # 1. Shared player landmark bookmarking: sanitizes label, deduplicates nearby bookmarks, surfaces in recaps/tours/sightseeing.
  var disc = %*[
    {"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22,
      "summary": "open water shoreline great for a dock, bridge, or fishing spot"}
  ]
  let bm = makePlayerBookmark("Sunset!! Fishing-Dock #1", 40, 65, -18, 5000)
  doAssert bm{"kind"}.getStr == "bookmark:sunset_fishing_dock_1"
  doAssert bm{"label"}.getStr == "sunset fishing dock 1"
  doAssert bm{"playerBookmark"}.getBool
  doAssert upsertPlayerBookmark(disc, bm)
  doAssert disc.len == 2

  # Updating within 8 blocks replaces in place rather than duplicating; blank label defaults to saved_spot.
  let bmUpdate = makePlayerBookmark("", 42, 65, -17, 5100)
  doAssert bmUpdate{"kind"}.getStr == "bookmark:saved_spot"
  doAssert upsertPlayerBookmark(disc, bmUpdate)
  doAssert disc.len == 2 and disc[1]{"kind"}.getStr == "bookmark:saved_spot"

  # Re-mark with named spot to test recap, tour search, and sightseeing commentary.
  let bmNamed = makePlayerBookmark("cozy overlook camp", 42, 65, -17, 5200)
  doAssert upsertPlayerBookmark(disc, bmNamed)
  let recap = formatJournalRecap(newJArray(), disc, forIdle = false)
  doAssert "cozy overlook camp at (42,65,-17)" in recap
  let bmTour = planTourStops(newJArray(), disc, "bookmark", 0.0, 64.0, 0.0)
  doAssert bmTour.len == 1 and bmTour[0]{"kind"}.getStr == "bookmark:cozy_overlook_camp"
  doAssert "you asked me to remember" in bmTour[0]{"blurb"}.getStr
  let bmSight = findNearbySightseeing(41.0, 65.0, -16.0, newJArray(), disc, newJObject(), 10.0)
  doAssert bmSight.isSome and "you asked me to remember" in bmSight.get(){"commentary"}.getStr

  # 2. Direct newest-build showcase selects ONLY the newest original ascii:* build!
  let built = %*[
    makeBuiltLandmark("watchtower", -12, 68, 18, 80, 1000),
    makeBuiltLandmark("ascii:copper_well_shrine", 10, 64, 20, 34, 2000),
    makeBuiltLandmark("ascii:starlight_pavilion", -16, 65, 28, 65, 3000)
  ]
  let newestOnly = planTourStops(built, disc, "newest", 0.0, 64.0, 0.0)
  doAssert newestOnly.len == 1
  doAssert newestOnly[0]{"kind"}.getStr == "ascii:starlight_pavilion"
  doAssert "65-block starlight pavilion" in newestOnly[0]{"blurb"}.getStr

  # 3. Instant creative pitch references nearby discoveries and stock-matched ideas.
  var stock = {"oak_planks": 48, "stone_bricks": 64, "copper_block": 12, "torch": 16}.toTable
  let pitch = formatCreativePitch(@[], stock, built, disc)
  doAssert "timber pier/dock" in pitch, pitch
  doAssert "cozy overlook camp" in pitch or "scenic waterfront" in pitch, pitch
  let sparsePitch = formatCreativePitch(@[], initTable[string, int](), newJArray(), disc)
  doAssert "planks and stone" in sparsePitch and "cozy overlook camp" in sparsePitch, sparsePitch

block luaPolicyTourPacingCombatAndNoHomeYank:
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
      canSleepNow = false, nonOverworld = false,
      threatPresent = false, threatDist = 99
    }
    players = { { id = 1, name = "Monofuel", x = 2, y = 64, z = 2 } }
    inventory = {}
    drops = {}
    _log = {}
    _said = {}
    _gotopos = {}
    _defendCount = 0
    _breedCount = 0
    _sleepCount = 0
    _stopCount = 0
    _agentHint = ""
    _curTask = { active = false, kind = "tkNone", status = "idle" }
    log = function(m) _log[#_log + 1] = tostring(m) end
    say = function(m) _said[#_said + 1] = tostring(m) end
    reply = function(_, msg) _said[#_said + 1] = tostring(msg) end
    lookAt = function() end
    move = function() end
    jump = function() end
    query = { survival = function() end, eatFood = function() end, craftIngredients = function() return 1 end }
    blocks = {
      name = function() return "air" end,
      world_solid = function() return false end,
      world_name = function() return "grass_block" end,
      map = function() return "Y=64\n.@.\n" end
    }
    ownership = {
      allowed = function() return true end,
      is_owner = function() return true end,
      authority = function() return "owner" end,
      change = function() return true, "" end
    }
    recallMemories = function() return {} end
    agentPending = function() return false end
    agentTurn = function(_, _, hint)
      _agentHint = hint
      return true
    end
    pilotGoal = function() return true end
    settlementBrief = function() return "Build palette ready: spruce_planks=64." end
    journalRecap = function()
      return "Recent builds you completed (can show via give_tour): lakeside gazebo at (28,64,-16). Scenic discoveries you found exploring (can show via give_tour): scenic waterfront at (32,63,-22) (open water shoreline)."
    end
    planTourStops = function(q)
      if q == "newest" then
        return {
          { name = "starlight pavilion", kind = "ascii:starlight_pavilion", x = -16, y = 65, z = 28,
            blurb = "I designed and built this 65-block starlight pavilion in survival!", isDiscovery = false }
        }
      end
      if q == "river" then
        return { { name = "scenic waterfront", kind = "waterfront", x = 32, y = 63, z = -22, blurb = "Found this scenic waterfront!", isDiscovery = true } }
      end
      return {
        { name = "lakeside gazebo", kind = "ascii:lakeside_gazebo", x = 28, y = 64, z = -16, blurb = "Here's the lakeside gazebo!", isDiscovery = false },
        { name = "scenic waterfront", kind = "waterfront", x = 32, y = 63, z = -22, blurb = "Found this scenic waterfront!", isDiscovery = true }
      }
    end
    _builtRecorded = {}
    recordBuiltLandmark = function(kind, x, y, z, placed)
      local entry = { name = kind, kind = kind, x = x, y = y, z = z, blocksPlaced = placed or 0 }
      _builtRecorded[#_builtRecorded + 1] = entry
      local list = memory.get("built_landmarks") or {}
      list[#list + 1] = entry
      memory.set("built_landmarks", list)
      return entry
    end
    _discRecorded = 0
    _welcomeEnabled = false
    _welcomeGreeted = false
    pollVrWelcome = function(safe)
      if _welcomeEnabled and safe and not _welcomeGreeted then
        _welcomeGreeted = true
        return "Welcome back, Monofuel! While you were away I designed and built a 34-block copper well shrine — say 'give me a tour' if you want to see it!"
      end
      return ""
    end
    nearbySightseeing = function(seen, radius)
      local key = "ascii:copper_well_shrine@10,64,20"
      if type(seen) == "table" and seen[key] then return nil end
      if math.abs((me.x or 0) - 10) <= (radius or 12) and math.abs((me.z or 0) - 20) <= (radius or 12) then
        return {
          key = key, name = "copper well shrine", kind = "ascii:copper_well_shrine",
          x = 10, y = 64, z = 20, isDiscovery = false,
          commentary = "We're right by the 34-block copper well shrine I designed and built in survival!"
        }
      end
      return nil
    end
    _partyCalls = {}
    _mockDiscovery = nil
    recordDiscovery = function()
      _discRecorded = _discRecorded + 1
      if _mockDiscovery ~= nil then
        local d = _mockDiscovery
        _mockDiscovery = nil
        return d
      end
      return { kind = "waterfront", label = "scenic waterfront", x = 32, y = 63, z = -22 }
    end
    _bookmarks = {}
    bookmarkSpot = function(lbl, x, y, z)
      local clean = (lbl ~= "" and lbl) or "saved spot"
      local row = { kind = "bookmark:" .. clean:gsub("%s+", "_"), label = clean, x = x, y = y, z = z }
      _bookmarks[#_bookmarks + 1] = row
      return row
    end
    creativePitch = function(stock)
      return "With what we've got in stock near our scenic waterfront, we could build a timber pier/dock, copper-trimmed shrine — pick one and I'll get started!"
    end
    sharedWorldRecap = function()
      return "Original builds we've put up: starlight pavilion (65 blocks) at (-16,65,28), copper well shrine (34 blocks) at (10,64,20). Our bookmarked favorite spots: sunset cove at (14,66,-9). Say 'give me a tour' whenever you want to visit them!"
    end
    _coopBriefCalls = {}
    coopBuildBrief = function(theme, ax, ay, az, stock)
      _coopBriefCalls[#_coopBriefCalls + 1] = { theme = theme, x = ax, y = ay, z = az }
      return string.format("Co-op creative build request (%q) near (%d,%d,%d): Nearby clear plot ready at (%d,%d,%d) (5x5 flat ground). Build palette ready: spruce_planks=64.",
        theme, ax, ay, az, ax, ay, az)
    end
    bot = {
      task = function() return _curTask end,
      count = function() return 0 end,
      stop = function() _stopCount = _stopCount + 1; _curTask = { active = false, kind = "tkNone" } end,
      goto_pos = function(x, y, z, r)
        _gotopos[#_gotopos + 1] = { x = x, y = y, z = z, r = r }
        _curTask = { active = true, kind = "tkGoto" }
      end,
      defend = function()
        _defendCount = _defendCount + 1
        _curTask = { active = true, kind = "tkCombat" }
      end,
      sleep_bed = function() _sleepCount = _sleepCount + 1 end,
      breed_animals = function() _breedCount = _breedCount + 1 end,
      join_party = function(leader, role, goal, ore)
        _partyCalls[#_partyCalls + 1] = { leader = leader, role = role, goal = goal, ore = ore }
        return true
      end,
      build_ascii = function() return true end,
      near_structure = function() return false end,
      jobs = function() return {} end,
      queued = function() return {} end
    }
  """
  let harnessErr = L.load(harness, "harness")
  doAssert harnessErr == "", "harness load failed: " & harnessErr

  let checks = """
    -- 1. Companion chat context surfaces recent builds and scenic discoveries for "what have you been up to?".
    memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    on_chat(1, "Monofuel", "what have you been up to?", "k1", "", "00000000-0000-0000-0000-000000000001")
    assert(_agentHint:find("lakeside gazebo at (28,64,-16)", 1, true), "chat hint must surface recent builds")
    assert(_agentHint:find("scenic waterfront at (32,63,-22)", 1, true), "chat hint must surface scenic discoveries")

    -- 2. Guided tour starts on targeted stop, paces when guest falls >16 blocks behind,
    --    defends against reachable zombies without dropping tour, and resists night home-leash yanking!
    local okStart = creative.start_tour("Monofuel", "", "river")
    assert(okStart == true, "start_tour should start cleanly")
    tick = 1005
    update()
    assert(#_gotopos == 1 and _gotopos[1].x == 32 and _gotopos[1].z == -22, "tour must walk to targeted discovery")

    -- Guest lags 20 blocks behind mid-walk: bot must pause and pace instead of sprinting away.
    me.x, me.z = 16, -12
    players[1].x, players[1].z = 0, 0
    tick = 1020
    update()
    assert(_stopCount >= 1, "tour must pause when VR guest lags >16 blocks behind")

    -- Dusk/night survival query while tour is active >20 blocks from home must NOT yank bot home or force sleep!
    me.x, me.z = 26, -18
    _curTask = { active = false, kind = "tkNone" }
    local preGotoCount = #_gotopos
    on_query(99, { difficulty = "easy", canSleepNow = true, isSleeping = false, food = 20, health = 20 })
    assert(_sleepCount == 0, "tour must not be interrupted by auto-sleep")
    assert(#_gotopos == preGotoCount, "tour must not be yanked home by night return_home")

    -- Reachable zombie appears during tour: bot defends ONCE cleanly (no per-tick defend spam!), then resumes walk after combat.
    me.threatPresent = true
    me.threatDist = 6.0
    players[1].x, players[1].z = 22, -16
    tick = 1060
    update()
    assert(_defendCount == 1, "tour must trigger bot.defend() against reachable zombies")
    -- Even if tkCombat ends/resets immediately while threat stays nearby, cooldown prevents 20 Hz defend spam!
    _curTask = { active = false, kind = "tkNone" }
    for dt = 1, 5 do
      tick = 1060 + dt
      update()
    end
    assert(_defendCount == 1, "tour must NOT tick-spam bot.defend() during cooldown, got: " .. tostring(_defendCount))
    -- Combat ends cleanly -> next tick resumes walking to the tour stop!
    me.threatPresent = false
    me.threatDist = 99
    _curTask = { active = false, kind = "tkNone" }
    tick = 1080
    update()
    assert(#_gotopos > preGotoCount and _gotopos[#_gotopos].x == 32, "tour must resume stop after zombie combat")

    -- Bounded pace_guest: if online guest stays >18 blocks away, bot walks back once after 200 ticks and wraps up cleanly after 900 ticks (no infinite stall!).
    me.x, me.z = 16, -12
    players[1].x, players[1].z = -10, 10
    local preStops = _stopCount
    tick = 1100
    update()
    assert(_stopCount > preStops, "tour must pause into pace_guest when guest is >16 blocks away")
    local preWalkBack = #_gotopos
    tick = 1310
    update()
    assert(#_gotopos == preWalkBack + 1 and _gotopos[#_gotopos].x == -10, "pace_guest should gently walk back toward lagging guest after 200 ticks")
    _curTask = { active = false, kind = "tkNone" }
    tick = 2050
    update()
    assert(_said[#_said]:find("pausing the tour here", 1, true), "pace_guest must gracefully wrap up after 900 ticks instead of stalling forever: " .. tostring(_said[#_said]))

    -- 3. Completing tkGoto during combat threat or return_home retreat must NOT call recordDiscovery; safe exploration tkGoto does.
    me.threatPresent = true
    me.threatDist = 7.0
    on_task_done("tkGoto", true, "Retreated.")
    assert(_discRecorded == 0, "recordDiscovery must not run while a hostile threat is present")
    me.threatPresent = false
    me.threatDist = 99
    idleCurrentChoice = "return_home"
    on_task_done("tkGoto", true, "Returned home.")
    assert(_discRecorded == 0, "recordDiscovery must not run on return_home retreats")
    idleCurrentChoice = "walk_to"
    on_task_done("tkGoto", true, "Arrived.")
    assert(_discRecorded == 1, "completed exploration tkGoto must call recordDiscovery")
    me.x, me.y, me.z = 5, 64, 5
    idleTaskActive = true
    idleCurrentChoice = "build_design"
    on_task_done("tkBuild", true, "Finished building the ascii:river_bridge at 30, 64, -20 facing east (18 blocks placed).")
    local lms = memory.get("built_landmarks") or {}
    assert(#_builtRecorded == 1 and _builtRecorded[1].kind == "ascii:river_bridge"
      and _builtRecorded[1].x == 30 and _builtRecorded[1].z == -20 and _builtRecorded[1].blocksPlaced == 18,
      "completed build_design must record exact origin and block count via recordBuiltLandmark without overwriting with bot pos")
    assert(#lms >= 1 and lms[#lms].kind == "ascii:river_bridge" and lms[#lms].x == 30 and lms[#lms].z == -20,
      "completed ascii:* build must persist exact origin in built_landmarks")

    -- 4. Distinct on_goal diagnostics separate GPU queue timeouts from model schema/arg rejections.
    idleDecisionKey = "agent:idle:diag1"
    local timeoutLogAt = #_log + 1
    on_goal("agent:idle:diag1", "", nil, "timeout: model inactivity timeout after 75 seconds")
    assert(_log[timeoutLogAt]:find("idle: model timeout (", 1, true), "timeout must log distinct model timeout prefix")
    assert(_breedCount == 1, "timeout should start an eligible ordinary task while the model recovers")
    idleDecisionKey = "agent:idle:diag2"
    on_goal("agent:idle:diag2", "", nil, "rejected: unknown ASCII symbol 'A' at layer 1")
    assert(_log[#_log]:find("idle: model schema/arg rejected (", 1, true), "schema/arg rejection must log distinct rejected prefix: " .. tostring(_log[#_log]))

    -- 5. tkUndergroundEscape identical-position backoff prevents 5-second retry spam, hands off to #130 recovery,
    --    and resets immediately once the bot moves to a new position!
    players = {}
    _escapeCalls = 0
    _pilotCalls = 0
    bot.escape_underground = function() _escapeCalls = _escapeCalls + 1 end
    pilotGoal = function(key) _pilotCalls = _pilotCalls + 1; return true end
    me.x, me.y, me.z = -10, 50, 10
    me.inPit = true
    memory.set("stranding", nil)
    tick = 3000
    update()
    assert(_escapeCalls == 1, "first surveyed escape attempt should run immediately")
    on_task_done("tkUndergroundEscape", false, "No safe escape path inside surveyed terrain (protected/hazard/blocked)")
    -- 110 ticks (~5.5s) later at same spot: MUST back off instead of hammering every 5s!
    tick = 3110
    update()
    assert(_escapeCalls == 1, "tkUndergroundEscape must back off past 100 ticks after no-path failure at same spot")
    -- Once backoff (200 ticks) elapses, second attempt runs; failing it escalates to #130 LLM recovery!
    tick = 3210
    update()
    assert(_escapeCalls == 2, "second surveyed escape attempt should run after 200-tick backoff")
    on_task_done("tkUndergroundEscape", false, "No safe escape path inside surveyed terrain (protected/hazard/blocked)")
    tick = 3620
    update()
    assert(_escapeCalls == 2 and _pilotCalls >= 1, "after 2 failed escape attempts, must hand off to #130 LLM recovery instead of repeating tkUndergroundEscape")
    -- Moving >=2 blocks horizontally resets backoff immediately so escape can run promptly from a new spot.
    memory.set("stranding", nil)
    me.x = -6
    tick = 3730
    update()
    assert(_escapeCalls == 3, "moving to a new position must reset escape backoff immediately")

    -- 6. sail_boat & trade_villager idle offering preconditions, night gating, and bounded dispatch!
    local _sailCalls, _tradeCalls = {}, {}
    bot.sail_boat = function(x, z) _sailCalls[#_sailCalls + 1] = { x = x, z = z } end
    bot.trade_villager = function(item, count) _tradeCalls[#_tradeCalls + 1] = { item = item, count = count } end
    local _lastOffered = nil
    pilotGoal = function(_, _, _, offered) _lastOffered = offered; return true end
    me.x, me.y, me.z, me.health, me.onGround = 0, 64, 0, 20, true
    me.inPit, me.canSleepNow, me.nonOverworld, me.threatPresent = false, false, false, false
    me.hasNearWater = false
    memory.set("village", nil)
    memory.set("world_discoveries", nil)
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative", home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    tick = 4500
    idleDecisionKey = nil
    startIdleDecision({ oak_planks = 12, emerald = 4 })
    assert(_lastOffered and _lastOffered.sail_boat == nil and _lastOffered.trade_villager == nil,
      "sail_boat and trade_villager must NOT be offered without nearby water or nearby village")

    -- Enable nearby waterfront + nearby village + daytime safe health -> BOTH must be offered!
    me.hasNearWater = true
    memory.set("village", { x = 24, z = -12 })
    tick = 5000
    idleDecisionKey = nil
    startIdleDecision({ oak_planks = 12, emerald = 4, oak_boat = 1 })
    assert(_lastOffered and _lastOffered.sail_boat ~= nil, "sail_boat must be offered in safe daytime with water + a boat")
    assert(_lastOffered and _lastOffered.trade_villager ~= nil, "trade_villager must be offered in safe daytime near village with emeralds")

    -- Nighttime Easy mode must hold BOTH sail_boat and trade_villager even at safe lit base!
    worldDifficulty = "easy"
    me.canSleepNow = true
    tick = 5500
    idleDecisionKey = nil
    startIdleDecision({ oak_planks = 12, emerald = 4 })
    assert(_lastOffered and _lastOffered.sail_boat == nil and _lastOffered.trade_villager == nil,
      "sail_boat and trade_villager must be held at night on Easy mode")

    -- Dispatch clamps over-distant sail_boat coords within 48 blocks and bounds trade_villager count to 1..4.
    me.canSleepNow = false
    dispatchIdleChoice("sail_boat", { x = 500, z = 0 })
    assert(#_sailCalls == 1 and _sailCalls[1].x <= 48.1, "idle sail_boat must clamp distance to <=48 blocks")
    dispatchIdleChoice("trade_villager", { name = "torch", count = 9 })
    assert(#_tradeCalls == 1 and _tradeCalls[1].item == "torch" and _tradeCalls[1].count == 4,
      "idle trade_villager must dispatch cleanly with bounded count")

    -- 7. Proactive VR welcome catch-up Lua glue: respects combat guard and speaks returned greeting!
    _welcomeEnabled = true
    memory.set("village", nil)
    memory.set("idle", { enabled = false, home = { x = 0, y = 64, z = 0 } })
    me.x, me.y, me.z, me.health = 0, 64, 0, 20
    _curTask = { active = false, kind = "tkNone" }
    local preWelcomeCount = #_said
    -- Active threat -> safeGreet=false -> must NOT interrupt combat!
    me.threatPresent, me.threatDist = true, 6.0
    tick = 6020
    update()
    assert(#_said == preWelcomeCount, "welcome catch-up must NOT interrupt active threat/combat")
    -- Threat clears -> safeGreet=true -> speaks greeting once!
    me.threatPresent, me.threatDist = false, 99
    tick = 6800
    update()
    assert(#_said == preWelcomeCount + 1 and _said[#_said]:find("Welcome back, Monofuel!", 1, true),
      "safe tick must speak welcome catch-up returned by pollVrWelcome")
    tick = 7000
    update()
    assert(#_said == preWelcomeCount + 1, "subsequent ticks must not repeat greeting")

    -- 8. Landmark-aware sightseeing commentary during co-op tkParty walk: speaks ONCE when passing build, never spams!
    _curTask = { active = true, kind = "tkParty", status = "in Monofuel's party (buddy/explore)" }
    me.x, me.y, me.z = 12, 64, 21
    local preSightCount = #_said
    tick = 8200
    update()
    assert(#_said == preSightCount + 1 and _said[#_said]:find("34-block copper well shrine", 1, true),
      "co-op walk near recorded build must surface proud sightseeing commentary")
    tick = 8500
    update()
    assert(#_said == preSightCount + 1, "already-commented landmark must NOT repeat during same co-op walk")

    -- 9. VR quick commands: player spot bookmarking (player-anchored when nearby), direct newest-build showcase, and instant creative pitch!
    _curTask = { active = false, kind = "tkNone" }
    me.x, me.y, me.z = 0, 64, 0
    players = { { id = 1, name = "Monofuel", x = 14, y = 66, z = -9 } }
    local preBmSaid = #_said
    on_chat(1, "Monofuel", "Remember this spot as Sunset Cove!", "k-bm1", "", "00000000-0000-0000-0000-000000000001")
    assert(#_bookmarks == 1 and _bookmarks[1].label == "sunset cove" and _bookmarks[1].x == 14 and _bookmarks[1].y == 66 and _bookmarks[1].z == -9,
      "nearby player bookmark must anchor on player coordinates and preserve sanitized label")
    assert(#_said == preBmSaid + 1 and _said[#_said]:find("sunset cove", 1, true),
      "bookmark command must acknowledge saved spot immediately without waiting on LLM")

    -- Direct newest-build showcase launches paced tour straight to newest ascii:* build!
    local preGotoNewest = #_gotopos
    on_chat(1, "Monofuel", "show me your newest build", "k-new1", "", "00000000-0000-0000-0000-000000000001")
    tick = 8600
    update()
    assert(#_gotopos == preGotoNewest + 1 and _gotopos[#_gotopos].x == -16 and _gotopos[#_gotopos].z == 28,
      "show me your newest build must start tour straight to newest ascii:* build")
    creative.stop_tour(true)

    -- Instant creative pitch replies without stalling on LLM!
    local prePitchSaid = #_said
    on_chat(1, "Monofuel", "what should we build next?", "k-pitch1", "", "00000000-0000-0000-0000-000000000001")
    assert(#_said == prePitchSaid + 1 and _said[#_said]:find("timber pier/dock", 1, true),
      "what should we build next must speak instant stock/terrain-aware creative pitch")

    -- 10. VR co-op exploration outings: natural phrases ("let's go explore", "let's scout around", "let's find a cave/village/ocean")
    --     join party in explore mode with scoutTarget, log new scenic discoveries during safe tkParty walks, and stay quiet during combat!
    local preParty = #_partyCalls
    on_chat(1, "Monofuel", "Let's go explore!", "k-exp1", "", "00000000-0000-0000-0000-000000000001")
    assert(#_partyCalls == preParty + 1 and _partyCalls[#_partyCalls].goal == "explore",
      "let's go explore must join party in explore mode")
    local pMem = memory.get("party")
    assert(type(pMem) == "table" and pMem.scoutTarget == "", "general explore outing leaves scoutTarget empty")

    on_chat(1, "Monofuel", "Let's scout around!", "k-exp2", "", "00000000-0000-0000-0000-000000000001")
    assert(#_partyCalls == preParty + 2 and _partyCalls[#_partyCalls].goal == "explore",
      "let's scout around must join party in explore mode")

    on_chat(1, "Monofuel", "Let's find a cave!", "k-exp3", "", "00000000-0000-0000-0000-000000000001")
    pMem = memory.get("party")
    assert(type(pMem) == "table" and pMem.goal == "explore" and pMem.scoutTarget == "cave",
      "let's find a cave must persist scoutTarget='cave'")

    on_chat(1, "Monofuel", "Let's find a village!", "k-exp4", "", "00000000-0000-0000-0000-000000000001")
    pMem = memory.get("party")
    assert(type(pMem) == "table" and pMem.scoutTarget == "village",
      "let's find a village must persist scoutTarget='village'")

    on_chat(1, "Monofuel", "Let's find an ocean!", "k-exp5", "", "00000000-0000-0000-0000-000000000001")
    pMem = memory.get("party")
    assert(type(pMem) == "table" and pMem.scoutTarget == "ocean",
      "let's find an ocean must persist scoutTarget='ocean'")

    -- Combat guard: while a threat is present, co-op tkParty must NOT call recordDiscovery or shout!
    _curTask = { active = true, kind = "tkParty", status = "in Monofuel's party (scout/explore)" }
    _mockDiscovery = { kind = "waterfront", label = "open sea", x = 120, y = 63, z = -80, summary = "wide open water" }
    me.threatPresent, me.threatDist = true, 6.0
    local preDiscSaid = #_said
    tick = 9000
    update()
    assert(#_said == preDiscSaid and _mockDiscovery ~= nil,
      "active combat threat must suppress co-op discovery logging and callouts")

    -- Safe tick during co-op outing logs the matching ocean discovery, celebrates, and clears scoutTarget!
    me.threatPresent, me.threatDist = false, 99.0
    tick = 9100
    update()
    assert(_mockDiscovery == nil, "safe co-op tick must invoke recordDiscovery")
    assert(#_said == preDiscSaid + 1 and _said[#_said]:find("Found it!", 1, true) and _said[#_said]:find("open sea", 1, true),
      "matching scout target discovery must celebrate and announce coords")
    pMem = memory.get("party")
    assert(type(pMem) == "table" and pMem.scoutTarget == "",
      "matching discovery must clear scoutTarget after celebrating")

    -- Subsequent general discovery logs and calls out with summary after throttle window.
    _mockDiscovery = { kind = "grove", label = "woodland grove", x = 160, y = 66, z = -90, summary = "shaded forest clearing" }
    tick = 9300
    update()
    assert(#_said == preDiscSaid + 2 and _said[#_said]:find("Cool find!", 1, true) and _said[#_said]:find("woodland grove", 1, true),
      "non-targeted scenic discovery during co-op outing must log and call out cleanly")

    -- 11. Shared world recap ("what have we built?", "list our landmarks", "our favorite spots") replies instantly!
    _curTask = { active = false, kind = "tkNone" }
    local preRecapSaid = #_said
    for _, q in ipairs({ "What have we built?", "list our landmarks", "our favorite spots" }) do
      on_chat(1, "Monofuel", q, "k-recap-" .. q, "", "00000000-0000-0000-0000-000000000001")
    end
    assert(#_said == preRecapSaid + 3, "shared world recap queries must reply immediately without waiting on LLM")
    assert(_said[#_said]:find("starlight pavilion", 1, true) and _said[#_said]:find("sunset cove", 1, true),
      "shared world recap must include both original ascii builds and bookmarked favorite spots")

    -- 12. Co-op creative build themes enrich LLM chat hint with clear plot + palette + theme near player,
    --     while standard remodel / repair / blueprint requests stay completely untouched!
    me.x, me.y, me.z = 0, 64, 0
    players = { { id = 1, name = "Monofuel", x = 12, y = 65, z = -6 } }
    _coopBriefCalls = {}
    for _, req in ipairs({ "Let's build a lookout tower", "build something cool here", "let's make a cozy gazebo" }) do
      _agentHint = ""
      on_chat(1, "Monofuel", req, "k-cb-" .. req, "", "00000000-0000-0000-0000-000000000001")
      assert(_agentHint:find("Co-op creative build request", 1, true)
        and _agentHint:find("Nearby clear plot ready at (12,65,-6)", 1, true)
        and _agentHint:find("Build palette ready: spruce_planks=64", 1, true),
        "creative theme request must enrich agentTurn hint near player: " .. req)
    end
    assert(#_coopBriefCalls == 3
      and _coopBriefCalls[1].theme == "lookout tower"
      and _coopBriefCalls[2].theme == "something cool"
      and _coopBriefCalls[3].theme == "cozy gazebo",
      "extracted creative themes must strip filler and location words cleanly")

    -- Standard remodel / repair / fixed-blueprint requests MUST NOT trigger coopBuildBrief!
    local beforeStd = #_coopBriefCalls
    for _, stdReq in ipairs({ "remodel my house with a balcony", "repair the south wall", "build a house", "build a storage hall" }) do
      _agentHint = ""
      on_chat(1, "Monofuel", stdReq, "k-std-" .. stdReq, "", "00000000-0000-0000-0000-000000000001")
      assert(not _agentHint:find("Co-op creative build request", 1, true),
        "standard request must NOT be intercepted or relabeled as creative build: " .. stdReq)
    end
    assert(#_coopBriefCalls == beforeStd, "standard remodel/repair/blueprint commands must leave coopBuildBrief untouched")

    do
    -- #205: pruneIdleMemory drops expired backoffs and caps oversized aux counters.
    local cfg205 = { failedUntil = { ["resume:a"] = 900, ["resume:b"] = 1100, walk_to = "x" },
      unreachableCounts = {} }
    for i = 1, 30 do cfg205.unreachableCounts["site" .. i] = i end
    _WF.goalVerify.pruneIdleMemory(cfg205, 1000)
    assert(cfg205.failedUntil["resume:a"] == nil, "expired backoff must be dropped")
    assert(cfg205.failedUntil["resume:b"] == 1100, "active backoff must survive")
    assert(cfg205.failedUntil.walk_to == nil, "non-number backoff must be dropped")
    local n205 = 0
    for _ in pairs(cfg205.unreachableCounts) do n205 = n205 + 1 end
    assert(n205 == 24, "aux counter table must cap at 24 keys, got " .. n205)
    end

    do
    -- #205: findUnfinishedBuild prunes orphan ascii rejects, keeps active and builtin ones.
    memory.set("rejected_sites", {
      ["ascii:shed"] = { ["10,64,10"] = true, ["20,64,20"] = true },
      monument = { ["5,64,5"] = true } })
    bot.unfinished_builds = function()
      return { { kind = "ascii:shed", x = 10, y = 64, z = 10, additive = true } }
    end
    _WF.goalVerify.findUnfinishedBuild(nil, { home = { x = 0, y = 64, z = 0 } }, 1000, false)
    local rej205 = memory.get("rejected_sites")
    assert(rej205["ascii:shed"]["20,64,20"] == nil, "orphan ascii reject must be pruned")
    assert(rej205["ascii:shed"]["10,64,10"] == true, "active ascii reject must be kept")
    assert(rej205.monument ~= nil, "builtin monument rejects must survive")
    bot.unfinished_builds = nil
    end

    do
    -- #206: place_sign hints sign-flipped Z targets and rejects placeholder plaque text.
    local signBot206 = { place_sign = function() end }
    local okFlip, msgFlip = _WF.goalVerify.validateIdlePlaceSign(-30, 64, -340,
      { x = -37, y = 64, z = 334, name = "Harbor Pier" }, nil, signBot206)
    assert(not okFlip and msgFlip:find("Did you mean (-37,64,-334)?", 1, true),
      "sign-flipped Z must suggest the corrected target: " .. tostring(msgFlip))
    local okHand, msgHand = _WF.goalVerify.validateIdlePlaceSign(-30, 64, -340,
      { x = -30, y = 64, z = -340, name = "hand" }, nil, signBot206)
    assert(not okHand and msgHand:find("placeholder", 1, true),
      "hand must be rejected as placeholder: " .. tostring(msgHand))
    local okSign, msgSign = _WF.goalVerify.validateIdlePlaceSign(-30, 64, -340,
      { x = -30, y = 64, z = -340, name = "oak_sign" }, nil, signBot206)
    assert(not okSign and msgSign:find("placeholder", 1, true),
      "oak_sign must be rejected as placeholder: " .. tostring(msgSign))
    local okReal = _WF.goalVerify.validateIdlePlaceSign(-30, 64, -340,
      { x = -30, y = 64, z = -340, name = "Harbor Pier|Est. Day 5" }, nil, signBot206)
    assert(okReal, "real plaque lines must be accepted")
    end

    do
    -- #207: full storage suppresses stockpile offers; smelt offers need fuel.
    assert(_WF.goalVerify.canOfferStockpile({ hasMineSign = true, iron = 0, storageFull = true }) == false,
      "full storage must suppress stockpile offers")
    assert(_WF.goalVerify.canOfferSmelt({ rawIron = 8, coal = 0, logs = 0, planks = 0 }) == false,
      "smelt without fuel must not be offered")
    assert(_WF.goalVerify.canOfferSmelt({ rawIron = 8, coal = 4, logs = 0, planks = 0 }) == true,
      "smelt with fuel and ore must be offered")
    local okWalk207, msgWalk207 = _WF.goalVerify.planWalkHop(1, 72, 10, -4, 63, -16, 24, 10, nil)
    assert(not okWalk207 and not (msgWalk207:find("Did you mean", 1, true)),
      "near-miss walk target must not suggest a sign flip: " .. tostring(msgWalk207))
    end

    do
    -- #208: overflow auto-stash respects storage_full; top-layer lantern hint avoids layer N+1.
    local inv208 = {}
    for i = 1, 35 do inv208[i] = {} end
    assert(_WF.goalVerify.shouldAutoStashOverflow({ failedUntil = { storage_full = 2000 }, lastRun = {} }, 1000, inv208) == false,
      "active storage_full backoff must suppress overflow auto-stash")
    assert(_WF.goalVerify.shouldAutoStashOverflow({ failedUntil = {}, lastRun = {} }, 1000, inv208) == true,
      "ready upkeep with no storage_full must allow overflow auto-stash")
    local lanternErr208 = select(2, _WF.goalVerify.normalizeBuildDesign(
      { palette = { C = "cobblestone", L = "lantern" }, layers = { "CCC", "...", ".L." } }, nil, nil, nil, nil))
    assert(lanternErr208 ~= nil and lanternErr208:find("top layer", 1, true),
      "top-layer midair lantern must say top layer: " .. tostring(lanternErr208))
    assert(not lanternErr208:find("layer 4", 1, true),
      "top-layer hint must never mention a nonexistent layer 4: " .. tostring(lanternErr208))
    end

    do
    -- #210: raw smelting inputs normalize to furnace outputs; unsmeltable items back off; holdWood hints mining.
    assert(_WF.goalVerify.normalizeSmeltItem("raw_copper") == "copper_ingot", "raw_copper must map to copper_ingot")
    assert(_WF.goalVerify.normalizeSmeltItem("raw_iron") == "iron_ingot", "raw_iron must map to iron_ingot")
    assert(_WF.goalVerify.normalizeSmeltItem("minecraft:raw_gold") == "gold_ingot", "namespaced raw_gold must map to gold_ingot")
    assert(_WF.goalVerify.normalizeSmeltItem("sand") == "glass", "sand must map to glass")
    assert(_WF.goalVerify.normalizeSmeltItem("cobblestone") == "stone", "cobblestone must map to stone")
    assert(_WF.goalVerify.normalizeSmeltItem("oak_log") == "charcoal", "oak_log must map to charcoal")
    assert(_WF.goalVerify.normalizeSmeltItem("beef") == "cooked_beef", "beef must map to cooked_beef")

    local _smeltCalls210 = {}
    local bot210 = {
      count = function() return 0 end,
      smelt = function(item, count) _smeltCalls210[#_smeltCalls210 + 1] = { item = item, count = count } end
    }
    local cfgSmelt210 = { failedUntil = {}, lastRun = {} }
    assert(_WF.goalVerify.dispatchIdleSmelt({ name = "raw_copper", count = 8 },
      cfgSmelt210, bot210, 5000, {}, function() end, function() end) == true,
      "dispatchIdleSmelt must accept raw_copper")
    assert(#_smeltCalls210 == 1 and _smeltCalls210[1].item == "copper_ingot" and _smeltCalls210[1].count == 8,
      "dispatchIdleSmelt must smelt normalized copper_ingot x8")

    local cfgTorch210 = { failedUntil = {}, lastRun = {} }
    assert(_WF.goalVerify.dispatchIdleSmelt({ name = "torch", count = 4 },
      cfgTorch210, bot210, 5000, {}, function() end, function() end) == false,
      "torch must be rejected as unsmeltable")
    assert(cfgTorch210.failedUntil.smelt_item == 5000 + 1200,
      "rejected smelt must set a 1200-tick backoff")
    assert(tostring(cfgTorch210.lastFailure):find("has no furnace recipe", 1, true),
      "rejection must mention the missing furnace recipe: " .. tostring(cfgTorch210.lastFailure))

    local cfgWood210 = { failedUntil = {}, lastRun = {} }
    assert(_WF.goalVerify.dispatchIdleStockpile({ name = "wood" }, cfgWood210,
      bot210, 5000, {}, true, function() end, function() end) == false,
      "holdWood wood request must be refused")
    assert(tostring(cfgWood210.lastFailure):find("underground mining", 1, true),
      "holdWood refusal must point at underground mining: " .. tostring(cfgWood210.lastFailure))
    end

    do
    -- #210: a failed tkMineResource with an unreachable signed entrance backs off stockpile_resources.
    memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    idleTaskActive = true
    idleCurrentChoice = "stockpile_resources"
    local tickBefore210 = tick
    on_task_done("tkMineResource", false, "The signed mine entrance is unreachable.")
    assert((getIdleCfg().failedUntil.stockpile_resources or 0) >= tickBefore210 + 1200,
      "unreachable mine entrance must set a stockpile_resources backoff")
    end

    do
    -- #211: unreachable place_block/place_sign failures record blocked sites, back off, and are refused on retry.
    memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    idleTaskActive, idleCurrentChoice = true, "place_block"
    on_task_done("tkPlace", false, "Cannot reach (x: -4, y: 63, z: -16) from here. Move closer by a safe route or choose a reachable block.")
    local siteA = getIdleCfg().blockedBuildSites["-4,63,-16"]
    assert(siteA and siteA.reason == "unreachable", "tkPlace unreachable must record -4,63,-16 as unreachable")
    assert(getIdleCfg().failedUntil.place_block >= tick + 600, "tkPlace unreachable must back off place_block")
    idleTaskActive, idleCurrentChoice = true, "place_sign"
    on_task_done("tkPlaceSign", false, "Couldn't reach (-4, 63, -16) to place sign.")
    local siteB = getIdleCfg().blockedBuildSites["-4,63,-16"]
    assert(siteB and siteB.reason == "unreachable", "tkPlaceSign unreachable must record -4,63,-16 as unreachable")
    assert(getIdleCfg().failedUntil.place_sign >= tick + 600, "tkPlaceSign unreachable must back off place_sign")
    local msgC = _WF.goalVerify.blockedUnreachableTarget(getIdleCfg(), -4, 63, -16, tick)
    assert(msgC and msgC:find("recently unreachable", 1, true), "blockedUnreachableTarget must flag the recent unreachable site")
    local signCalls = 0
    me.x, me.y, me.z = -4, 64, -16
    local okSignC = _WF.goalVerify.dispatchIdlePlaceSign(me, { x = -4, y = 63, z = -16, name = "Harbor Pier" },
      blocks, { place_sign = function() signCalls = signCalls + 1 end }, getIdleCfg(), tick, saveIdleCfg, log)
    assert(okSignC == false and signCalls == 0, "place_sign must refuse a recently unreachable target without placing")
    memory.set("idle", { enabled = true, home = { x = 0, y = 64, z = 0 }, lastRun = {}, failedUntil = {} })
    idleTaskActive, idleCurrentChoice = true, "build_design"
    on_task_done("tkBuild", false, "Unfinished ascii:spruce_lookout_deck at -17,71,-38. Couldn't reach build site for ascii:spruce_lookout_deck around -3,68,-11.")
    assert(getIdleCfg().failedUntil.build_design >= tick + 1200, "unreachable build site must widen build_design backoff to 1200")
    end
    do
    -- #212: completed-build footprint collisions record blocked sites, tag hints, and emit clamped midpoint hops.
    assert(_WF.goalVerify.isSiteBlockReason("That footprint is too close to a completed build. Requested X -4..2, Z -16..-12 collides with a completed build at X -1..3, Z -19..-17.") == true,
      "completed-build collision message must be a site block reason")
    local cfg212 = { blockedBuildSites = {
      ["1,64,1"] = { x = 1, y = 64, z = 1, untilTick = tick + 4800, reason = "unreachable" },
      ["2,64,2"] = { x = 2, y = 64, z = 2, untilTick = tick + 4800, reason = "collides with a completed build" }
    } }
    local hint212 = _WF.goalVerify.blockedBuildSitesHint(cfg212)
    assert(hint212:find("— unreachable", 1, true), "hint must tag unreachable sites: " .. hint212)
    assert(hint212:find("— collides with completed build", 1, true), "hint must tag completed-build collisions: " .. hint212)
    local ok212, msg212 = _WF.goalVerify.planWalkHop(35, 63, -343, -30, 64, -340, 64, 16, nil)
    assert(ok212 == false and msg212:find("Try an intermediate waypoint around (-21,64,-340).", 1, true),
      "far walk target must suggest a clamped midpoint: " .. tostring(msg212))
    assert(not msg212:find("Did you mean", 1, true), "midpoint hint must not include sign-flip suggestion")
    local okFlip212, msgFlip212 = _WF.goalVerify.planWalkHop(-29, 65, -345, -15, 65, 330, 16, 4, nil)
    assert(okFlip212 == false and msgFlip212:find("Did you mean (-15,65,-330)?", 1, true),
      "sign-flipped target must keep sign hint: " .. tostring(msgFlip212))
    assert(not msgFlip212:find("intermediate waypoint", 1, true), "sign-flipped target must not add midpoint hint")
    end
    do
    -- #213: repeated occupied place_sign cells record the cell and back off; {0,2,0} opens an above-above cell.
    local occBlocks = { world_name = function() return "stone" end }
    local cfg213 = { failedUntil = {}, occupiedPlaceCells = {} }
    local botApi213 = { place_sign = function() end }
    local noSave = function() end
    me.x, me.y, me.z = -4, 65, -16
    _WF.goalVerify.dispatchIdlePlaceSign(me, { x = -4, y = 65, z = -16, name = "Test" }, occBlocks, botApi213, cfg213, tick, noSave, log)
    assert(cfg213.occupiedPlaceCells["-4,65,-16"], "first occupied call must record the cell")
    _WF.goalVerify.dispatchIdlePlaceSign(me, { x = -4, y = 65, z = -16, name = "Test" }, occBlocks, botApi213, cfg213, tick, noSave, log)
    assert(cfg213.failedUntil.place_sign >= tick + 400, "second occupied call must back off place_sign")
    local occBlocks2 = { world_name = function(x, y, z) if y == 67 then return "air" end return "stone" end }
    local okAbove, msgAbove = _WF.goalVerify.validateIdlePlaceSign(-4, 65, -16, { x = -4, y = 65, z = -16, name = "Test" }, occBlocks2, botApi213)
    assert(okAbove == false and msgAbove:find("Open adjacent cell: (-4,67,-16)", 1, true), "two-up neighbor must open: " .. tostring(msgAbove))
    end
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "Lua discovery/tour test failed: " & checkErr

block sharedWorldRundownAndCoopBuildBrief:
  # Privacy-safe shared world rundown highlights original ascii:* builds + player bookmarks + scenic spots.
  doAssert "remember this spot" in formatSharedWorldRundown(newJArray(), newJArray())
  let built = %*[
    {"name": "Secret Player Box", "kind": "ascii:copper_well_shrine", "x": 10, "y": 64, "z": 20, "blocksPlaced": 34},
    {"name": "Private Tower", "kind": "watchtower", "x": -12, "y": 68, "z": 18, "blocksPlaced": 80}
  ]
  let disc = %*[
    {"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22},
    makePlayerBookmark("Sunset Cove", 14, 66, -9, 5500)
  ]
  let rundown = formatSharedWorldRundown(built, disc)
  doAssert "copper well shrine (34 blocks) at (10,64,20)" in rundown, rundown
  doAssert "sunset cove at (14,66,-9)" in rundown, rundown
  doAssert "scenic waterfront at (32,63,-22)" in rundown, rundown
  doAssert "Secret Player Box" notin rundown and "Private Tower" notin rundown

  # Local clear-plot finder detects flat dry 5x5 plot and skips water-logged areas.
  let flatPlot = findLocalClearPlot((12, 65, -6), proc(pos: BlockPos): string =
    if pos.y == 64: "grass_block" else: "air")
  doAssert flatPlot.isSome and flatPlot.get().side == 5 and flatPlot.get().y == 65
  let wetPlot = findLocalClearPlot((12, 65, -6), proc(pos: BlockPos): string =
    if pos.y == 64: "water" else: "air")
  doAssert wetPlot.isNone

  var stock = {"spruce_planks": 48, "lantern": 6}.toTable
  let briefWithPlot = formatCoopCreativeBuildBrief("cozy gazebo!", (12, 65, -6), @[], stock, built, disc, flatPlot)
  doAssert "\"cozy gazebo\"" in briefWithPlot and "5x5 flat ground" in briefWithPlot and "spruce_planks=48" in briefWithPlot
  let briefNoPlot = formatCoopCreativeBuildBrief("lookout tower", (12, 65, -6), @[], stock, built, disc, wetPlot)
  doAssert "inspect_block_map" in briefNoPlot and "\"lookout tower\"" in briefNoPlot

block coopScoutGoalMatchingAndOpenSea:
  # Open sea detection (>= 18 water blocks) works even without >= 6 shore blocks in 9x5x9 box.
  var journal = newJArray()
  let sea = detectScenicDiscovery((120, 64, -80), false, false, some((0, 64, 0)), none(tuple[x, z: int]),
    journal, 4000, proc(pos: BlockPos): string =
      if pos.y == 63 and pos.x >= 118: "water" else: "air")
  doAssert sea.isSome and sea.get(){"kind"}.getStr == "waterfront"
  doAssert sea.get(){"label"}.getStr == "open sea"
  doAssert discoveryMatchesScoutGoal("waterfront", "ocean")
  doAssert discoveryMatchesScoutGoal("cave_mouth", "cave")
  doAssert discoveryMatchesScoutGoal("village", "village")
  doAssert discoveryMatchesScoutGoal("overlook", "mountain")
  doAssert discoveryMatchesScoutGoal("grove", "forest")
  doAssert not discoveryMatchesScoutGoal("grove", "cave")
  let hit = formatCoopDiscoveryCallout(sea.get(), "ocean")
  doAssert "Found it!" in hit and "open sea" in hit and "(120, 64, -80)" in hit
  let general = formatCoopDiscoveryCallout(sea.get(), "")
  doAssert "Cool find!" in general and "open sea" in general

echo "PASS discoveries (#128 scenic journal, privacy, tour pacing, zombie defense, co-op scouting, no home-leash yank)"
