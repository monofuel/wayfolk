## Unit tests for #136 stacked Y-level ASCII 3D block-cube observation,
## region omitted-air decoding, bounds/perception validation, and chat build_design.

import
  std/[json, options, os, sequtils, strutils, tables],
  chattools, game_actions, lua53, observations,
  bot/[forestry, types],
  observations/[arguments, block_map, outcomes, settlement_brief],
  ./lua_test_helper

block botInAirAndPreservedBlock:
  # When standing in air, @ marks the bot and legend includes "@ bot in air".
  let args = BlockMapArguments(x: some(10), y: some(64), z: some(20), radius: some(1), vertical: some(1))
  let scan = renderBlockMap(args, (10, 64, 20), 77, proc(pos: BlockPos): string =
    if pos.y == 63: "stone"
    elif pos == (11, 64, 21): "lava"
    elif pos.y in 64..65 and (pos.x == 9 or pos.z == 19 or (pos.z == 21 and pos.x <= 10)): "stone"
    else: "air")
  doAssert scan.ok and scan.bot == (10, 64, 20)
  doAssert "X=9..11 right (+east), Z=19..21 down (+south), Y=63..65" in scan.map
  doAssert "Bot=(10,64,20) in air" in scan.map
  doAssert "@ bot in air" in scan.map
  doAssert "Y=64\nAAA\nA@.\nAAB\n" in scan.map, scan.map
  # East opening (11, 64, 20) is safe; SE (11, 64, 21) is lava so NOT a walk target!
  doAssert (11, 64, 20) in scan.walk_targets
  doAssert (11, 64, 21) notin scan.walk_targets

  # When standing in a non-air block (e.g. water or snow), preserve that block's symbol.
  let wet = renderBlockMap(BlockMapArguments(radius: some(1), vertical: some(1)), (-5, 70, -5), 88,
    proc(pos: BlockPos): string =
      if pos == (-5, 70, -5): "snow"
      elif pos.y == 69: "dirt"
      else: "air")
  doAssert "Bot=(-5,70,-5) in snow" in wet.map
  doAssert "@ bot in air" notin wet.map
  doAssert "Y=70\n...\n.A.\n..." in wet.map
  doAssert "A snow, B dirt" in wet.map

block surveyedBuildingPlots:
  let args = BlockMapArguments(radius: some(5), vertical: some(3))
  let bot: BlockPos = (-33, 64, -347)
  let obstruction: BlockPos = (-35, 65, -348)
  let scan = renderBlockMap(args, bot, 80, proc(pos: BlockPos): string =
    if pos == obstruction: "stone_bricks"
    elif pos.y < 63: "dirt"
    elif pos.y == 63: (if pos.x == -36: "water" else: "grass_block")
    elif pos.x == -30: ""
    else: "air")
  doAssert scan.clear_plots.len > 0
  for plot in scan.clear_plots:
    doAssert plot.origin.y == 64 and plot.layers == 4
    let boxX = plot.origin.x..<plot.origin.x + plot.side
    let boxZ = plot.origin.z..<plot.origin.z + plot.side
    doAssert -36 notin boxX and -30 notin boxX
    doAssert obstruction.x notin boxX or obstruction.z notin boxZ

block inclusiveBoundsAndLimits:
  # Inclusive bounds work with reversed endpoints and negative coordinates.
  let rev = BlockMapArguments(
    x1: some(-10), y1: some(66), z1: some(-2),
    x2: some(-14), y2: some(62), z2: some(-6)
  )
  let bot: BlockPos = (-12, 64, -4)
  let b = resolveBlockMapBounds(rev, bot)
  doAssert b.xMin == -14 and b.xMax == -10
  doAssert b.yMin == 62 and b.yMax == 66
  doAssert b.zMin == -6 and b.zMax == -2
  doAssert b.fitsLocalSnapshot(bot)

  # Wider 11x7x11 cube exceeds local 9x5x9 snapshot so it routes to Queries.region.
  let wide = BlockMapArguments(radius: some(5), vertical: some(3))
  let wb = resolveBlockMapBounds(wide, bot)
  doAssert not wb.fitsLocalSnapshot(bot)

  # Oversized / mixed / partial / out-of-perception / unknown args must raise cleanly (no silent cropping!).
  template expectFail(label: string, body: untyped) =
    var failed = false
    try:
      body
    except ValueError:
      failed = true
    doAssert failed, "expected failure for " & label

  expectFail("mixing center and bounds"):
    discard resolveBlockMapBounds(BlockMapArguments(x: some(0), x1: some(-1), y1: some(64), z1: some(-1),
      x2: some(1), y2: some(65), z2: some(1)), (0, 64, 0))
  expectFail("partial inclusive bounds"):
    discard resolveBlockMapBounds(BlockMapArguments(x1: some(-1), y1: some(64), z1: some(-1),
      x2: some(1), y2: some(65)), (0, 64, 0))
  expectFail("radius > MaxMapRadius"):
    discard resolveBlockMapBounds(BlockMapArguments(radius: some(8)), (0, 64, 0))
  expectFail("vertical > MaxMapVertical"):
    discard resolveBlockMapBounds(BlockMapArguments(vertical: some(6)), (0, 64, 0))
  expectFail("volume > MaxCubeVolume (15x11x15 = 2475)"):
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-7), y1: some(60), z1: some(-7),
      x2: some(7), y2: some(70), z2: some(7)), (0, 65, 0))
  expectFail("beyond horizontal perception (25 blocks away)"):
    discard resolveBlockMapBounds(BlockMapArguments(x: some(25), y: some(64), z: some(0),
      radius: some(1), vertical: some(1)), (0, 64, 0))
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-34), y1: some(62), z1: some(348),
      x2: some(-22), y2: some(66), z2: some(-336)), (-32, 64, -343))
    doAssert false, "mixed Z signs must fail without cropping"
  except ValueError as error:
    doAssert "Bot=(-32,64,-343)" in error.msg and "Z=-367..-319" in error.msg
    doAssert "\"radius\":5" in error.msg and "1,600 cells" in error.msg
  let reliable = resolveBlockMapBounds(BlockMapArguments(radius: some(7), vertical: some(3)), bot)
  doAssert reliable.xMax - reliable.xMin == 14 and reliable.yMax - reliable.yMin == 6
  expectFail("beyond vertical perception (17 blocks away)"):
    discard resolveBlockMapBounds(BlockMapArguments(x: some(0), y: some(82), z: some(0),
      radius: some(1), vertical: some(1)), (0, 64, 0))
  expectFail("unknown argument rejected via renameHook"):
    discard readCall(BlockMapTool, """{"bogus": 3}""")

block signFlipHintOnPerceptionRejection:
  # #184: an opposite-sign Z range from the bot's Z gets an explicit +/- steering hint.
  let bot: BlockPos = (-26, 66, -358)
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-30), y1: some(64), z1: some(357),
      x2: some(-22), y2: some(68), z2: some(367)), bot)
    doAssert false, "opposite-sign Z range must be rejected"
  except ValueError as error:
    doAssert "extends past perception range" in error.msg, error.msg
    doAssert "check +/- sign on X/Z" in error.msg, error.msg
    doAssert "(try X=" in error.msg and "Z=-367..-357" in error.msg, error.msg
  # An ordinary same-sign out-of-range box keeps the plain rejection without the hint.
  try:
    discard resolveBlockMapBounds(BlockMapArguments(
      x1: some(-30), y1: some(64), z1: some(-390),
      x2: some(-22), y2: some(68), z2: some(-380)), bot)
    doAssert false, "out-of-range box must be rejected"
  except ValueError as error:
    doAssert "extends past perception range" in error.msg, error.msg
    doAssert "check +/- sign on X/Z" notin error.msg, error.msg

block idleBuildCoordinates:
  var offered: OrderedTable[string, string]
  offered["build_design"] = "Build an authored design"
  offered["tidy_base"] = "Tidy"
  let wire = """{"action":"build_design","name":"roofed_rest","x":-34,"y":64,"z":-343,"design":{"palette":[{"symbol":"C","item":"cobblestone"}],"layers":[["CCC"]]}}"""
  let action = validateAction(wire, offered, 0, idle = true)
  doAssert action.arguments.x == some(-34) and action.arguments.y == some(64) and action.arguments.z == some(-343)
  try:
    discard validateAction(wire.replace("\"y\":64,", ""), offered, 0, idle = true); doAssert false, "incomplete idle build_design coordinates must fail"
  except ValueError: discard
  let tidy = validateAction("""{"action":"tidy_base","x":1,"y":70,"z":2}""", offered, 0, idle = true)
  doAssert tidy.choice == "tidy_base" and tidy.arguments.x.isNone and tidy.arguments.y.isNone and tidy.arguments.z.isNone

block regionObservationOmittedAirAndUnloaded:
  # End-to-end wide cube through beginObservation -> oqRegion -> recordAnswer -> completeObservation.
  let call = readCall(BlockMapTool, """{"x1":-2,"y1":63,"z1":-2,"x2":8,"y2":67,"z2":8}""")
  let req = ToolRequest(id: 1, generation: 1, folk: "Wayfarer", read: call)
  let snap = ActorSnapshot(position: some(ActorPosition(x: some(3.5), y: some(64.0), z: some(3.5))))
  let obs = beginObservation(req, newJObject(), snap, 100)
  doAssert obs.queries.len == 1 and obs.queryKind(0) == "region"
  doAssert obs.queries[0].kind == oqRegion
  doAssert obs.queries[0].region.x1 == -2 and obs.queries[0].region.x2 == 8
  doAssert obs.queries[0].region.y1 == 63 and obs.queries[0].region.y2 == 67

  # Queries.region omits air; only non-air blocks appear in the wire string.
  var wire = ""
  for x in -2..8:
    for z in -2..8:
      if wire.len > 0: wire.add ';'
      wire.add $x & ",63," & $z & ",stone"
  wire.add ";4,64,3,oak_stairs;5,65,3,oak_stairs;5,64,5,lava;3,67,3,oak_planks"
  obs.recordAnswer(0, wire)
  let outcome = obs.completeObservation(101)
  doAssert outcome.kind == readBlockMap and outcome.blocks.ok
  doAssert "X=-2..8 right (+east), Z=-2..8 down (+south), Y=63..67" in outcome.blocks.map
  doAssert "Bot=(3,64,3) in air" in outcome.blocks.map
  doAssert "oak_stairs" in outcome.blocks.map
  doAssert "oak_planks" in outcome.blocks.map
  doAssert "lava" in outcome.blocks.map
  doAssert "@ bot in air" in outcome.blocks.map
  # Walk target reaches up to 5 blocks east/north/west/south inside the 11x5x11 cube, avoiding lava at (5,64,5).
  doAssert outcome.blocks.walk_targets.len >= 4
  doAssert (5, 64, 5) notin outcome.blocks.walk_targets

  # Unloaded chunks and malformed region wire entries must fail explicitly without fabricating air!
  let unloadedObs = beginObservation(req, newJObject(), snap, 102)
  unloadedObs.recordAnswer(0, "error: chunk unavailable")
  let unloadedOutcome = unloadedObs.completeObservation(103)
  doAssert unloadedOutcome.kind == readFailure

  let malformedLen = parseRegionBlocks("0,64,0,stone;1,64,2")
  doAssert not malformedLen.ok and "malformed" in malformedLen.error
  let malformedCoord = parseRegionBlocks("bad,64,0,stone")
  doAssert not malformedCoord.ok and "malformed" in malformedCoord.error
  let emptyName = parseRegionBlocks("0,64,0,")
  doAssert not emptyName.ok and "malformed" in emptyName.error
  let trailingSemi = parseRegionBlocks("0,64,0,stone;")
  doAssert trailingSemi.ok and trailingSemi.blocks.len == 1

block companionToolsAndChatBuildDesign:
  # inspect_block_map must be offered in companion chat definitions().
  let defs = chattools.definitions()
  doAssert defs.anyIt(it.name == BlockMapTool), "inspect_block_map must be in companion chat tools"

  # build_design must validate cleanly in companion chat (idle = false) up to 8 layers x 11x11!
  let offered = {"build_design": "design and build an original survival structure"}.toOrderedTable
  let tower = validateAction("""{
    "action": "build_design",
    "name": "lantern_tower",
    "design": {
      "palette": [
        {"symbol": "S", "item": "stone_bricks"},
        {"symbol": "P", "item": "spruce_planks"},
        {"symbol": "T", "item": "torch"}
      ],
      "layers": [
        ["SSS","SSS","SSS"],
        ["S.S","...","S.S"],
        ["S.S","...","S.S"],
        ["PPP","PPP","PPP"],
        ["P.P","...","P.P"],
        ["P.P","...","P.P"],
        ["SSS","STS","SSS"],
        ["...",".T.","..."]
      ]
    }
  }""", offered, 8, idle = false)
  doAssert tower.choice == "build_design" and tower.arguments.name == "lantern_tower"
  doAssert tower.arguments.design.isSome and tower.arguments.design.get().layers.len == 8

block settlementBriefAndCreativeAgency:
  # Verify architectural palette ranks real buildable blocks and ignores non-building items.
  let carried = @[
    InvItem(item: "oak_stairs", count: 16, slot: 0),
    InvItem(item: "rotten_flesh", count: 64, slot: 1),
    InvItem(item: "torch", count: 32, slot: 2)
  ]
  let stock = {
    "stone_bricks": 140,
    "spruce_planks": 96,
    "copper_block": 18,
    "glass": 24,
    "wheat_seeds": 200,
    "oak_stairs": 8
  }.toTable
  let landmarks = %*[
    {"kind": "watchtower", "x": 12, "y": 71, "z": -6},
    {"kind": "ascii:river_gazebo", "x": -18, "y": 64, "z": 22}
  ]
  let discoveries = %*[
    {"kind": "waterfront", "label": "scenic waterfront", "x": 32, "y": 63, "z": -22},
    {"kind": "overlook", "label": "highland overlook", "x": 62, "y": 78, "z": 10}
  ]
  let brief = formatSettlementBrief(carried, stock, landmarks, discoveries)
  doAssert "stone_bricks=140" in brief and "spruce_planks=96" in brief
  doAssert "oak_stairs=24" in brief and "glass=24" in brief and "copper_block=18" in brief
  doAssert "rotten_flesh" notin brief and "wheat_seeds" notin brief
  doAssert "watchtower@(12,71,-6)" in brief and "ascii:river_gazebo@(-18,64,22)" in brief
  doAssert "Fresh ideas for open plots:" in brief
  doAssert "timber pier/dock" in brief and "lookout balcony/battlement" in brief and "copper-trimmed shrine" in brief
  # Once a dock/pier already exists, inspiration pivots to fresh ideas and stays compact for Qwen4.
  let withDock = %*[
    {"kind": "ascii:timber_dock", "x": 30, "y": 63, "z": -20},
    {"kind": "ascii:copper_shrine", "x": 10, "y": 64, "z": 20}
  ]
  let ideas = formatCreativeInspiration(stock, discoveries, withDock)
  doAssert ideas.len > 0 and ideas.len < 160
  doAssert "timber pier/dock" notin ideas and "copper-trimmed shrine" notin ideas
  doAssert "arched footbridge" in ideas and "lookout balcony/battlement" in ideas

  # Verify policy.lua daytime idle agency:
  # 1) Exploring 18 blocks from home with dirt & zero defects is NOT yanked back by yard_walk.
  # 2) Daytime idle offers build_design + walk_to WITHOUT offering rest.
  # 3) Wider walk_to (15 blocks away, outside local 9x5x9 grid) dispatches bot.goto_pos.
  # 4) Completed build_design verifies the goal and records a landmark.
  let L = newstate()
  doAssert L != nil
  defer: L.close()
  L.openlibs()
  let luaDir = currentSourcePath().parentDir().parentDir() / "lua"
  let harness = """
    local store = {}
    memory = {
      get = function(k) return store[k] end,
      set = function(k, v) store[k] = v end
    }
    tick = 5000
    me = {
      name = "Wayfarer", displayName = "Wayfarer",
      x = 18.5, y = 71.0, z = 0.5, onGround = true, inWater = false,
      canSleepNow = false, nonOverworld = false, threatPresent = false,
      inLava = false, headInWater = false, hasShieldOffhand = true
    }
    players = {}
    inventory = {}
    blocks = {
      world_name = function(x, y, z) return nil end
    }
    _captured = { gotoCalls = {}, buildAsciiCalls = {}, offered = nil, context = nil }
    bot = {
      task = function() return { active = false, kind = "tkNone", status = "idle" } end,
      queued = function() return {} end,
      count = function(item)
        if item == "dirt" then return 16
        elseif item == "cobblestone" then return 64
        elseif item == "torch" then return 16
        elseif item == "diamond_pickaxe" then return 1
        elseif item == "diamond_sword" then return 1
        else return 0 end
      end,
      goto_pos = function(x, y, z, r) _captured.gotoCalls[#_captured.gotoCalls+1] = {x=x,y=y,z=z,r=r} end,
      build_ascii = function(name, pal, layers, a, b, c, d)
        _captured.buildAsciiCalls[#_captured.buildAsciiCalls+1] = {name=name, a=a, b=b, c=c, d=d}
        return true, ""
      end,
      stop = function() end
    }
    query = { survival = function() end, craftIngredients = function() end }
    say = function() end
    log = function() end
    agentPending = function() return false end
    settlementBrief = function() return "Build palette ready: stone_bricks=140, oak_stairs=24." end
    pilotGoal = function(key, goal, ctx, offered)
      _captured.offered = offered
      _captured.context = ctx
      return true
    end
  """
  let harnessErr = L.load(harness, "harness")
  doAssert harnessErr == "", "harness load failed: " & harnessErr
  let checks = """
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative",
      home = { x = 0, y = 71, z = 0 }, lastRun = {}, failedUntil = {}, history = {} })
    memory.set("base_defects", { count = 0, byKind = {}, summary = "" })
    startIdleDecision({ cobblestone = 200, stone_bricks = 140, spruce_planks = 96, torch = 32 })
    assert(#_captured.gotoCalls == 0, "defect-free exploration 18 blocks from home must NOT be yanked back by yard_walk")
    assert(_captured.offered ~= nil, "pilotGoal should have been called during daytime exploration")
    assert(_captured.offered.build_design ~= nil, "build_design must be offered within 64 blocks of home")
    assert(_captured.offered.walk_to ~= nil, "walk_to must be offered for exploration")
    assert(_captured.offered.rest == nil, "rest must NOT be offered during safe daytime when creative/exploration skills exist")
    assert(_captured.context:find("Build palette ready: stone_bricks=140", 1, true), "settlementBrief must appear in idle context")

    -- Wider walk_to (15 blocks away, outside local 9x5x9 snapshot) must dispatch bot.goto_pos!
    on_goal(idleDecisionKey, "walk_to", { x = 33, y = 71, z = 0 })
    assert(#_captured.gotoCalls == 1 and _captured.gotoCalls[1].x == 33.5, "wider walk_to must dispatch bot.goto_pos")

    -- Explicit-coord build_design in companion chat must pass additive=true as 7th arg!
    on_agent_action("turn-1", "build_design", {
      name = "river_arch", x = 22, y = 71, z = 4,
      design = { palette = { S = "stone_bricks" }, layers = { "SSS" } }
    })
    assert(#_captured.buildAsciiCalls == 1 and _captured.buildAsciiCalls[1].d == true,
      "chat build_design with coords must pass additive=true to preserve existing structures")

    -- Completed idle build_design must verify goal and save landmark!
    idleTaskActive = true
    idleCurrentChoice = "build_design"
    local cfg = memory.get("idle")
    cfg.goalId = "goal:river_arch"
    cfg.projectAction = "build_design"
    cfg.goalVerified = false
    memory.set("idle", cfg)
    on_task_done("tkBuild", true, "Finished building the ascii:river_arch at 22, 71, 4.")
    assert(memory.get("idle").goalVerified == true, "completed build_design must mark goalVerified=true")
    local lms = memory.get("built_landmarks") or {}
    assert(#lms >= 1 and lms[#lms].kind == "ascii:river_arch", "completed build_design must be saved to built_landmarks")

    -- Audit #1 & #2: Easy-mode night at safe lit base + mood='chill' still offers build_design/advance_project (holds wild harvest_trees).
    tick = tick + 600
    worldDifficulty = "easy"
    me.canSleepNow = true
    me.threatPresent = false
    memory.set("passion_project", { kind = "watchtower", name = "Northgate Watchtower", stage = "build" })
    local nightCfg = memory.get("idle")
    nightCfg.mood = "chill"
    nightCfg.lastRun = {}
    nightCfg.failedUntil = {}
    memory.set("idle", nightCfg)
    _captured.offered = nil
    startIdleDecision({ cobblestone = 200, stone_bricks = 140, spruce_planks = 96, torch = 32 })
    assert(_captured.offered ~= nil and _captured.offered.build_design ~= nil,
      "Easy-mode night at safe lit base with mood='chill' must still offer build_design")
    assert(_captured.offered.advance_project ~= nil, "mood='chill' must still offer advance_project")
    assert(_captured.offered.harvest_trees == nil, "nighttime outdoor harvest_trees must remain held")
    assert(_captured.offered.rest == nil, "safe lit base at night with productive skills should not offer rest")

    -- Audit #3: Empty/unexecutable model choice uses bounded quick retry backoff for any quietDelayTicks value.
    on_goal(idleDecisionKey, "", {})
    assert(idleLastActivityTick <= tick - 250, "empty model choice must use bounded quick retry instead of full quiet delay")
    dispatchIdleChoice("rest", {})
    assert(idleLastActivityTick <= tick - 250, "rest choice must use bounded quick retry instead of full quiet delay")
    local shortCfg = memory.get("idle")
    shortCfg.quietDelayTicks = 60
    memory.set("idle", shortCfg)
    dispatchIdleChoice("rest", {})
    assert(idleLastActivityTick == tick, "small quietDelayTicks (<100) must wait full quietDelayTicks without spamming")
    shortCfg.quietDelayTicks = 400
    memory.set("idle", shortCfg)

    -- Fun fallback prefers exploration (walk_to) over repetitive base_upkeep when base is defect-free in daytime.
    me.canSleepNow = false
    me.threatPresent = false
    me.x, me.y, me.z = 0, 71, 0
    memory.set("passion_project", nil)
    memory.set("base_milestones", { stone_storage_hall = true, watchtower = true })
    blocks.world_name = function(x, y, z)
      if y == 70 then return "grass_block" end
      return "air"
    end
    local fbChoice, fbArgs = pickFallbackIdle({ cobblestone = 40, oak_logs = 40, oak_planks = 80 })
    assert(fbChoice == "walk_to" and fbArgs and fbArgs.x ~= nil,
      "defect-free daytime fallback should prefer scenic walk_to over base_upkeep, got: " .. tostring(fbChoice))

    -- Blocked build-site cooldown: rejecting one design at (-29,64,-338) blocks OTHER design names at the same
    -- occupied coordinates and surfaces the blocked site in idle context so the model picks a fresh clear plot!
    idleTaskActive = true
    idleCurrentChoice = "build_design"
    on_task_done("tkBuild", false, "I couldn't find a flat, clear spot nearby for the ascii:workshop_annex around -29,64,-338 without hitting buildings.")
    local okRepeat = dispatchIdleChoice("build_design", {
      name = "kiln_shed", x = -29, y = 64, z = -338,
      design = { palette = { S = "cobblestone" }, layers = { "SSS" } }
    })
    assert(okRepeat == false, "different design at recently blocked site (-29,64,-338) must be rejected during cooldown")
    _captured.context = ""
    idleDecisionKey = nil
    tick = tick + 500
    startIdleDecision({ cobblestone = 200, spruce_planks = 64, torch = 16 })
    assert(_captured.context:find("(-29,64,-338)", 1, true), "idle context must warn model to avoid blocked site (-29,64,-338)")
    -- Fresh clear coordinates still dispatch normally!
    local okFresh = dispatchIdleChoice("build_design", {
      name = "kiln_shed", x = -12, y = 64, z = -320,
      design = { palette = { S = "cobblestone" }, layers = { "SSS" } }
    })
    assert(okFresh ~= false, "fresh clear coordinates must still be accepted")

    -- #186: repeated build_design at a blocked site must fall back to automatic plot selection.
    -- Re-record the blocked site so this scenario starts from a fresh rejectCount (the
    -- okRepeat dispatch above already consumed one rejection of this entry).
    on_task_done("tkBuild", false, "I couldn't find a flat, clear spot nearby for the ascii:kiln_shed around -29,64,-338 without hitting buildings.")
    local blockedSite186 = { name = "kiln_shed", x = -29, y = 64, z = -338,
      design = { palette = { S = "cobblestone" }, layers = { "SSS" } } }
    _captured.buildAsciiCalls = {}
    idleTaskActive = true
    idleCurrentChoice = "build_design"
    assert(dispatchIdleChoice("build_design", blockedSite186) == false,
      "first hit at blocked site (-29,64,-338) must be rejected")
    local entry186 = memory.get("idle").blockedBuildSites["-29,64,-338"]
    assert(entry186 and entry186.rejectCount == 1,
      "first hit must increment rejectCount to 1, got: " .. tostring(entry186 and entry186.rejectCount))
    assert(#_captured.buildAsciiCalls == 0, "first hit must not call build_ascii")
    assert(dispatchIdleChoice("build_design", blockedSite186) ~= false,
      "second hit must fall back to automatic plot selection instead of rejecting")
    assert(#_captured.buildAsciiCalls == 1, "fallback must call build_ascii exactly once")
    local call186 = _captured.buildAsciiCalls[1]
    assert(call186.a == true and call186.b == nil and call186.c == nil,
      "fallback must omit explicit x/y/z, got a=" .. tostring(call186.a) .. " b=" .. tostring(call186.b))

    -- #202: build_road offers need a CARRIED shovel when inventory is known.
    local roadBot = { build_road = function() end }
    assert(_WF.goalVerify.canOfferBuildRoad({ botApi = roadBot, cobbleTotal = 64,
      inventory = { { item = "cobblestone", count = 64 } }, stock = { cobblestone = 64 } }) == false,
      "cobble without a shovel/slab must not offer build_road")
    assert(_WF.goalVerify.canOfferBuildRoad({ botApi = roadBot, cobbleTotal = 64,
      inventory = { { item = "iron_shovel", count = 1 } } }) == true,
      "an iron shovel in inventory must allow build_road")
    assert(_WF.goalVerify.canOfferBuildRoad({ botApi = roadBot, cobbleTotal = 64,
      inventory = {}, stock = { stone_shovel = 1 } }) == false,
      "a chest-only shovel must not offer build_road (#202)")
    assert(_WF.goalVerify.canOfferBuildRoad({ botApi = roadBot, cobbleTotal = 64,
      inventory = { { item = "cobblestone_slab", count = 8 } } }) == false,
      "cobblestone slabs without a carried shovel must not offer build_road (#202)")
    assert(_WF.goalVerify.canOfferBuildRoad({ botApi = roadBot, cobbleTotal = 64 }) == true,
      "omitting inventory must stay backwards compatible")

    -- Softmax repeatedly shifted the same dock across water beside the workshop.
    idleTaskActive = true
    idleCurrentChoice = "build_design"
    on_task_done("tkBuild", false,
      "Unfinished ascii:waterfront_dock at -40,62,-348. Existing water at -40,62,-348 blocks the design.")
    local dock = { name = "waterfront_dock", x = -40, y = 63, z = -346,
      design = { palette = { O = "oak_planks" }, layers = { "OOO" } } }
    assert(dispatchIdleChoice("build_design", dock) == false,
      "a water rejection must survive an adjacent Y and two-block shore shift")
    assert(memory.get("idle").lastFailure:find("Existing water", 1, true),
      "the developer-facing preflight reason must reach the next decision")
    dock.x = -34
    assert(dispatchIdleChoice("build_design", dock) ~= false, "the same design may move to a fresh plot")

    -- A two-block climb can straddle the five-layer local snapshot.
    me.x, me.y, me.z = -37, 62, -343
    blocks.world_name = function(x, y, z)
      if y == 63 then return "grass_block" end
      if y == 64 then return "air" end
      return nil
    end
    local hops = #_captured.gotoCalls
    assert(dispatchIdleChoice("walk_to", { x = -37, y = 64, z = -344 }) ~= false
      and #_captured.gotoCalls == hops + 1, "an unobserved head cell must be checked by navigation")
    blocks.world_name = function(x, y, z)
      if y == 63 then return "water" end
      return "air"
    end
    assert(dispatchIdleChoice("walk_to", { x = -37, y = 64, z = -344 }) == false
      and #_captured.gotoCalls == hops + 1, "a known submerged landing remains rejected")
    assert(memory.get("idle").lastFailure:find("floor=water", 1, true),
      "an invalid walk should include the observed obstacle in retry context")
    me.x, me.y, me.z = 0, 71, 0

    -- Audit #4: No 24,000-tick blanket lockouts on crop bed or mine route setbacks.
    idleTaskActive = true
    idleCurrentChoice = "tend_crops"
    on_task_done("tkTendCrops", false, "No marked crop bed found.")
    assert((memory.get("idle").failedUntil.tend_crops or 0) <= tick + 2400, "tend_crops backoff must stay bounded (<=2400)")
    idleTaskActive = true
    idleCurrentChoice = "stockpile_resources"
    on_task_done("tkMineResource", false, "End of open marked stairs reached.")
    assert((memory.get("idle").failedUntil.stockpile_resources or 0) <= tick + 3600, "stockpile_resources backoff must stay bounded (<=3600)")

    -- #174: distant unreachable builds must stop auto-resume; blocked-site ceiling aligns at 28800 ticks.
    assert(_WF.goalVerify.isSiteBlockReason("Unfinished ascii:dusk_rest_stop at 4,65,-370. Unable to walk the entrance route. I hit a dead end trying to get over there."),
      "entrance-route dead-end message must count as a site block reason")
    assert(_WF.goalVerify.isSiteBlockReason("Unfinished ascii:dusk_rest_stop at 4,65,-370. No verified street from home to 6,66,-368."),
      "no-verified-street message must count as a site block reason")
    local origUB = bot.unfinished_builds
    bot.unfinished_builds = function() return {{ kind = "ascii:dusk_rest_stop", x = 4, y = 65, z = -370, additive = true }} end
    local bcfg = { blockedBuildSites = { ["4,65,-370"] = { untilTick = 25000 } } }
    assert(_WF.goalVerify.findUnfinishedBuild(nil, bcfg, 1000) == nil,
      "a 24000-tick blockedBuildSites entry must suppress the unfinished build")
    bcfg.blockedBuildSites["4,65,-370"] = { untilTick = 1000 }
    local resumed = _WF.goalVerify.findUnfinishedBuild(nil, bcfg, 1000)
    assert(resumed ~= nil and resumed.kind == "ascii:dusk_rest_stop", "an expired blockedBuildSites entry must unblock the build")
    bot.unfinished_builds = origUB

    -- Two surface entrance-route failures near home mark the site unreachable; underground failures must not.
    local icfg = memory.get("idle")
    icfg.home = { x = -30, y = 64, z = -340 }
    memory.set("idle", icfg)
    me.x, me.y, me.z = -10, 65, -360
    local deadEnd = "Unfinished ascii:dusk_rest_stop at 4,65,-370. Unable to walk the entrance route. I hit a dead end trying to get over there."
    idleTaskActive = true
    on_task_done("tkBuild", false, deadEnd)
    idleTaskActive = true
    on_task_done("tkBuild", false, deadEnd)
    local rej = memory.get("rejected_sites") or {}
    assert((rej["ascii:dusk_rest_stop"] or {})["4,65,-370"] == "unreachable",
      "two surface entrance-route failures must reject the distant site as unreachable")
    me.y = 40
    local deepMsg = "Unfinished ascii:dusk_rest_stop at 5,65,-370. Unable to walk the entrance route. I hit a dead end trying to get over there."
    idleTaskActive = true
    on_task_done("tkBuild", false, deepMsg)
    idleTaskActive = true
    on_task_done("tkBuild", false, deepMsg)
    assert(((memory.get("rejected_sites") or {})["ascii:dusk_rest_stop"] or {})["5,65,-370"] == nil,
      "underground entrance-route failures must not reject the site")

    -- #176: dusk/night holds must not auto-resume distant unfinished builds or street spurs.
    local origUB176 = bot.unfinished_builds
    bot.unfinished_builds = function()
      return {{ kind = "ascii:dusk_hold_probe", x = 7, y = 65, z = -372, additive = true }}
    end
    local hcfg = { home = { x = -30, y = 64, z = -340 }, failedUntil = {} }
    me.x, me.y, me.z = -10, 65, -360
    assert(_WF.goalVerify.findUnfinishedBuild(nil, hcfg, 1000, true) == nil,
      "distant me + holdDistant must suppress the unfinished build")
    me.x, me.y, me.z = -30, 64, -340
    assert(_WF.goalVerify.findUnfinishedBuild(nil, hcfg, 1000, true) == nil,
      "distant build + holdDistant must be skipped even when standing at home")
    local resumed176 = _WF.goalVerify.findUnfinishedBuild(nil, hcfg, 1000, false)
    assert(resumed176 ~= nil and resumed176.kind == "ascii:dusk_hold_probe",
      "without holdDistant the distant build must still resume")
    -- A nearby unfinished build within 22 blocks of home must still be returned under holdDistant.
    bot.unfinished_builds = function()
      return {{ kind = "ascii:nearby_hold_probe", x = -24, y = 64, z = -340, additive = true }}
    end
    me.x, me.y, me.z = -30, 64, -340
    local nearby176 = _WF.goalVerify.findUnfinishedBuild(nil, hcfg, 1000, true)
    assert(nearby176 ~= nil and nearby176.kind == "ascii:nearby_hold_probe",
      "nearby build within 22 blocks must still resume under holdDistant")
    bot.unfinished_builds = origUB176

    -- policy.lua: a dusk hold defers a distant pendingRoad spur without consuming it.
    _captured.roadCalls = {}
    bot.build_road = function(x1, z1, x2, z2)
      _captured.roadCalls[#_captured.roadCalls+1] = { x1 = x1, z1 = z1, x2 = x2, z2 = z2 }
    end
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative",
      home = { x = -30, y = 64, z = -340 },
      pendingRoad = { x = 7, y = 65, z = -372, site = "ascii:dusk_hold_probe" },
      lastRun = {}, failedUntil = {}, history = {} })
    me.x, me.y, me.z = -10, 65, -360
    me.canSleepNow = true
    worldDifficulty = "normal"
    startIdleDecision({ cobblestone = 200, spruce_planks = 64, torch = 16 })
    assert(#_captured.roadCalls == 0, "dusk hold must not dispatch build_road for a distant spur")
    assert(memory.get("idle").pendingRoad ~= nil, "deferred pendingRoad must survive the dusk hold")
    me.canSleepNow = false

    -- #181: stockpile_resources wood/logs hold harvest_trees at dusk/night and record a dawn-hold lastFailure.
    memory.set("basePlan", { mineSign = { x = 0, y = 64, z = 0 } })
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative",
      home = { x = 0, y = 71, z = 0 }, lastRun = {}, failedUntil = {}, history = {} })
    me.canSleepNow = true
    me.nonOverworld = false
    worldDifficulty = "normal"
    dispatchIdleChoice("stockpile_resources", { name = "wood" })
    assert(memory.get("idle").lastFailure ==
      "Wait for dawn before chopping outdoor trees; choose an indoor craft, smelt, upkeep, or underground mining (iron/coal/cobblestone/diamond) task.",
      "dusk wood stockpile must record a dawn-hold lastFailure, got: " .. tostring(memory.get("idle").lastFailure))
    me.canSleepNow = false

    -- #181: floating-torch build_design rejection names the 1-based (row, col) cell.
    local torchErr = select(2, _WF.goalVerify.normalizeBuildDesign(
      { palette = { S = "cobblestone", T = "torch" }, layers = { "...", ".T." } }))
    assert(torchErr ~= nil, "floating torch design must be rejected")
    assert(torchErr:find("(row 1, col 2)", 1, true), "rejection must name row/col: " .. tostring(torchErr))
    assert(torchErr:find("no adjacent solid wall", 1, true), "rejection must keep the wall hint")
    assert(torchErr:find("puts torch on layer 2 over air", 1, true), "rejection must keep the puts/layer/over prefix")

    -- #184: place_block rejects blank sign items and steers to place_sign.
    local okSign184, errSign184 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "spruce_sign", 0, 65, 0, nil, nil, nil)
    assert(not okSign184, "spruce_sign place_block must be rejected")
    assert(errSign184:find("blank uneditable sign", 1, true),
      "sign rejection must explain the blank sign: " .. tostring(errSign184))
    assert(errSign184:find("use place_sign", 1, true),
      "sign rejection must steer to place_sign: " .. tostring(errSign184))
    local okHang184, errHang184 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "oak_hanging_sign", 0, 65, 0, nil, nil, nil)
    assert(not okHang184 and errHang184:find("blank uneditable sign", 1, true),
      "hanging sign place_block must be rejected: " .. tostring(errHang184))

    -- #184: a protected sign cell keeps the classic prefix and adds a sign-specific steer.
    local blocksSign184 = { world_name = function() return "spruce_wall_sign" end }
    local okPS184, errPS184 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "cobblestone", 0, 65, 0, blocksSign184, nil, nil)
    assert(not okPS184, "protected sign cell must reject place_block")
    assert(errPS184:find("rejected: cannot replace protected block spruce_wall_sign at (0,65,0).", 1, true),
      "protected rejection must keep the classic prefix: " .. tostring(errPS184))
    assert(errPS184:find("A sign already exists there", 1, true),
      "protected sign rejection must steer away: " .. tostring(errPS184))

    -- #184: a protected non-sign cell gets the open-air-cell hint instead.
    local blocksChest184 = { world_name = function() return "chest" end }
    local okPC184, errPC184 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "cobblestone", 0, 65, 0, blocksChest184, nil, nil)
    assert(not okPC184, "protected chest cell must reject place_block")
    assert(errPC184:find("Pick a different open air cell", 1, true),
      "protected chest rejection must steer to an open cell: " .. tostring(errPC184))

    -- #184: idle place_sign steers past protected sign and chest cells the same way.
    local fakeBotSign184 = { place_sign = function() end }
    local okIS184, errIS184 = _WF.goalVerify.validateIdlePlaceSign(
      0.5, 64.0, 0.5, { x = 0, y = 65, z = 0 }, blocksSign184, fakeBotSign184)
    assert(not okIS184 and errIS184:find("A sign already exists there", 1, true),
      "idle place_sign must steer past protected signs: " .. tostring(errIS184))
    local okIC184, errIC184 = _WF.goalVerify.validateIdlePlaceSign(
      0.5, 64.0, 0.5, { x = 0, y = 65, z = 0 }, blocksChest184, fakeBotSign184)
    assert(not okIC184 and errIC184:find("Pick a different open air cell", 1, true),
      "idle place_sign must steer past protected chests: " .. tostring(errIC184))

    do
    -- #190: midair place_block rejection includes solid ground hint when ground is below.
    local blocksGround190 = { world_name = function(x, y, z)
      if y == 64 then return "grass_block" end
      if y >= 65 and y <= 69 then return "air" end
      return "air"
    end }
    local okMid190, errMid190 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 68.0, 0.5, "cobblestone", 0, 68, 0, blocksGround190, nil, nil)
    assert(not okMid190, "midair target must be rejected")
    assert(errMid190:find("Solid ground below is grass_block at (0,64,0); try (0,65,0).", 1, true),
      "midair rejection must include ground hint: " .. tostring(errMid190))
    end

    do
    -- #190: floating torch under a ceiling block includes lantern hang hint.
    local torchCeilErr = select(2, _WF.goalVerify.normalizeBuildDesign(
      { palette = { T = "torch", S = "cobblestone" },
        layers = { "...", ".T.", ".S." } }, nil, nil, nil, nil))
    assert(torchCeilErr ~= nil, "floating torch under ceiling must be rejected")
    assert(torchCeilErr:find("puts torch on layer 2 over air", 1, true),
      "torch rejection must name the layer: " .. tostring(torchCeilErr))
    assert(torchCeilErr:find("no adjacent solid wall", 1, true),
      "torch rejection must mention wall support: " .. tostring(torchCeilErr))
    assert(torchCeilErr:find("use lantern to hang", 1, true),
      "torch rejection under ceiling must hint lantern: " .. tostring(torchCeilErr))
    end

    do
    -- #190: start_project with already-built landmark falls back to nextLandmark.
    memory.set("base_milestones", { watchtower = true })
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative",
      home = { x = 0, y = 71, z = 0 }, lastRun = {}, failedUntil = {}, history = {} })
    me.x, me.y, me.z = 0, 71, 0
    me.canSleepNow = false
    worldDifficulty = "normal"
    local stock190 = { cobblestone = 200, oak_planks = 128, spruce_planks = 64, torch = 16 }
    idleLastStock = stock190
    memory.set("passion_project", nil)
    local origBuildNear = bot.build_near
    bot.build_near = function() end
    local okProj190 = dispatchIdleChoice("start_project", { name = "watchtower" })
    bot.build_near = origBuildNear
    local proj190 = memory.get("passion_project")
    assert(okProj190 ~= false, "start_project with built landmark must fall back, not fail")
    assert(proj190 ~= nil and proj190.kind ~= "watchtower",
      "start_project must fall back to unbuilt landmark, got: " .. tostring(proj190 and proj190.kind))
    memory.set("base_milestones", nil)
    memory.set("passion_project", nil)
    end

    do
    -- #191: unchanged read-only breach audit cools down 5 min (6000 ticks), not 60s.
    memory.set("base_defects", { count = 1, byKind = { enclosure = { count = 1, repaired = false, summary = "enclosure breach" } }, summary = "enclosure breach" })
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative",
      home = { x = 0, y = 71, z = 0 }, lastRun = { tidy_base = tick - 500 },
      failedUntil = {}, history = {} })
    me.x, me.y, me.z = 0, 71, 0
    me.onGround = true
    me.canSleepNow = false
    worldDifficulty = "normal"
    local fbUnrepaired = pickFallbackIdle({ cobblestone = 200, spruce_planks = 64, torch = 16 })
    assert(fbUnrepaired ~= "tidy_base",
      "unrepaired breach must not return tidy_base within 6000-tick cooldown, got: " .. tostring(fbUnrepaired))
    end

    do
    -- #191: post-repair re-audit fires immediately (40 ticks).
    memory.set("base_defects", { count = 1, byKind = { enclosure = { count = 1, repaired = true, summary = "enclosure breach" } }, summary = "enclosure breach" })
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative",
      home = { x = 0, y = 71, z = 0 }, lastRun = { tidy_base = tick - 50 },
      failedUntil = {}, history = {} })
    local fbRepaired = pickFallbackIdle({ cobblestone = 200, spruce_planks = 64, torch = 16 })
    assert(fbRepaired == "tidy_base",
      "post-repair re-audit must return tidy_base immediately, got: " .. tostring(fbRepaired))
    memory.set("base_defects", nil)
    end

    do
    -- #192: torch over an oak_slab with air sides is rejected (slab is not top support).
    local blocksSlab192 = { world_name = function(x, y, z)
      if y == 63 then return "oak_slab" end
      return "air"
    end }
    local okSlab192, errSlab192 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "torch", 0, 64, 0, blocksSlab192, nil, nil)
    assert(not okSlab192, "torch over oak_slab with air sides must be rejected")
    assert(errSlab192:find("below is oak_slab", 1, true),
      "slab rejection must name the block: " .. tostring(errSlab192))
    assert(errSlab192:find("no adjacent solid wall", 1, true),
      "slab rejection must mention wall support: " .. tostring(errSlab192))
    end

    do
    -- #192: torch under a ceiling with air below and air sides is rejected.
    local blocksCeil192 = { world_name = function(x, y, z)
      if y == 65 then return "stone_bricks" end
      return "air"
    end }
    local okCeil192, errCeil192 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "torch", 0, 64, 0, blocksCeil192, nil, nil)
    assert(not okCeil192, "torch under ceiling with air below must be rejected")
    assert(errCeil192:find("below is air", 1, true),
      "ceiling rejection must name air below: " .. tostring(errCeil192))
    assert(errCeil192:find("no adjacent solid wall", 1, true),
      "ceiling rejection must mention wall support: " .. tostring(errCeil192))
    end

    do
    -- #192: torch over cobblestone with air sides is accepted.
    local blocksCobble192 = { world_name = function(x, y, z)
      if y == 63 then return "cobblestone" end
      return "air"
    end }
    local okCobble192 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "torch", 0, 64, 0, blocksCobble192, nil, nil)
    assert(okCobble192 == true, "torch over cobblestone must be accepted")
    end

    do
    -- #192: torch over air with a stone_bricks horizontal side is accepted.
    local blocksSide192 = { world_name = function(x, y, z)
      if x == -1 then return "stone_bricks" end
      return "air"
    end }
    local okSide192 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "torch", 0, 64, 0, blocksSide192, nil, nil)
    assert(okSide192 == true, "torch against a stone_bricks wall must be accepted")
    end

    do
    -- #194: midair lantern is rejected; hanging lantern under a ceiling is accepted.
    local midLanternErr = select(2, _WF.goalVerify.normalizeBuildDesign(
      { palette = { L = "lantern" }, layers = { "...", ".L.", "..." } }, nil, nil, nil, nil))
    assert(midLanternErr ~= nil, "midair lantern must be rejected")
    assert(midLanternErr:find("in midair", 1, true),
      "midair lantern rejection must say midair: " .. tostring(midLanternErr))
    local hangLantern = _WF.goalVerify.normalizeBuildDesign(
      { palette = { L = "lantern", S = "cobblestone" }, layers = { "...", ".L.", ".S." } },
      nil, nil, nil, nil)
    assert(hangLantern ~= nil, "hanging lantern under a ceiling must be accepted")
    end

    do
    -- #197: midair lantern rejection names below/above layer contents and exact support cells.
    local err197 = select(2, _WF.goalVerify.normalizeBuildDesign(
      { palette = { L = "lantern" },
        layers = { ".../...", ".../.L.", ".../..." } }, nil, nil, nil, nil))
    assert(err197 ~= nil, "midair lantern must be rejected")
    assert(err197:find("layer 1=air, layer 3=air", 1, true),
      "rejection must name below/above layer contents: " .. tostring(err197))
    assert(err197:find("at layer 1 row 2 col 2", 1, true),
      "rejection must give the below support cell: " .. tostring(err197))
    assert(err197:find("at layer 3 row 2 col 2", 1, true),
      "rejection must give the above support cell: " .. tostring(err197))
    end

    do
    -- #194: side-wall-only lantern is rejected; hanging and floor lanterns are accepted.
    local blocksWall194 = { world_name = function(x, y, z)
      if x == -1 then return "stone_bricks" end
      return "air"
    end }
    local okWall194, errWall194 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "lantern", 0, 64, 0, blocksWall194, nil, nil)
    assert(not okWall194, "side-wall-only lantern must be rejected")
    assert(errWall194:find("neither below", 1, true),
      "lantern rejection must mention below/above: " .. tostring(errWall194))
    local blocksCeil194 = { world_name = function(x, y, z)
      if y == 65 then return "stone_bricks" end
      return "air"
    end }
    local okCeil194 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "lantern", 0, 64, 0, blocksCeil194, nil, nil)
    assert(okCeil194 == true, "hanging lantern under a ceiling must be accepted")
    local blocksFloor194 = { world_name = function(x, y, z)
      if y == 63 then return "cobblestone" end
      return "air"
    end }
    local okFloor194 = _WF.goalVerify.validateFreePlaceBlock(
      0.5, 64.0, 0.5, "lantern", 0, 64, 0, blocksFloor194, nil, nil)
    assert(okFloor194 == true, "floor lantern must be accepted")
    end

    do
    -- #195: storageOverflowHint stays nil until storage_full backoff is active and the pack is full.
    assert(_WF.goalVerify.storageOverflowHint({ failedUntil = {} }, 100, {}) == nil,
      "hint must be nil when storage_full backoff is inactive")
    local inv195 = {}
    for i = 1, 30 do inv195[i] = { item = "cobblestone", count = 1 } end
    inv195[1] = { item = "paper", count = 324 }
    inv195[2] = { item = "bread", count = 248 }
    inv195[3] = { item = "iron_sword", count = 1 }
    local hint195 = _WF.goalVerify.storageOverflowHint(
      { failedUntil = { storage_full = 200 } }, 100, inv195)
    assert(hint195 ~= nil, "hint must fire while storage_full backoff is active")
    assert(hint195:find("shared storage is full (30 slots carried", 1, true),
      "hint must name the carried slot count: " .. tostring(hint195))
    assert(hint195:find("paper x324, bread x248", 1, true),
      "hint must rank top surplus items: " .. tostring(hint195))
    assert(hint195:find("build_design a small storage annex", 1, true) and not hint195:find("craft_item(name='chest')", 1, true),
      "hint must give expansion advice: " .. tostring(hint195))
    assert(not hint195:find("iron_sword", 1, true),
      "hint must skip tools/weapons: " .. tostring(hint195))
    end

    do
    -- #195: an occupied place_sign target suggests the first open adjacent cell.
    local blocksSign195 = { world_name = function(x, y, z)
      if x == 0 and y == 65 and z == 0 then return "stone" end
      if y == 66 then return "air" end
      return "stone"
    end }
    local okSign195, errSign195 = _WF.goalVerify.validateIdlePlaceSign(
      0.5, 64.0, 0.5, { x = 0, y = 65, z = 0, name = "Hi" },
      blocksSign195, { place_sign = function() end })
    assert(not okSign195, "occupied sign target must be rejected")
    assert(errSign195:find("Open adjacent cell: (0,66,0)", 1, true),
      "rejection must suggest the open neighbor above: " .. tostring(errSign195))
    end

    do
    -- #196: a repeatedly blocked site (rejectCount 1 -> 2) extends the block to at least tick+9600.
    tick = 1000
    local cfg196 = { failedUntil = {}, blockedBuildSites = {
      ["-29,64,-338"] = { x = -29, y = 64, z = -338, rejectCount = 1, untilTick = 5000, reason = "occupied" } } }
    local bot196 = { build_ascii = function() return true, "" end }
    local handled196, started196 = _WF.goalVerify.dispatchIdleDesignOrFree(
      "build_design", { name = "kiln_shed", x = -29, y = 64, z = -338,
        design = { palette = { S = "cobblestone" }, layers = { "SSS" } } },
      cfg196, { x = 0, y = 64, z = 0 }, nil, bot196, 1000, function() end, function() end)
    local entry196 = cfg196.blockedBuildSites["-29,64,-338"]
    assert(entry196 and entry196.rejectCount == 2,
      "second hit must increment rejectCount to 2, got: " .. tostring(entry196 and entry196.rejectCount))
    assert(entry196.untilTick >= 1000 + 9600,
      "repeated blocked site must extend untilTick to at least tick+9600: " .. tostring(entry196.untilTick))
    end

    do
    -- #202/#204: night walk_to guard refuses far targets and backs off after two failures within 2400 ticks.
    local cfg202 = { home = { x = 0, y = 64, z = 0 } }
    local err1 = _WF.goalVerify.nightWalkGuard(0, 0, 30, 64, 0, cfg202, 1000, true)
    assert(err1 ~= nil and err1:find("Wait for dawn", 1, true),
      "first outward night walk must be refused: " .. tostring(err1))
    assert(not cfg202.failedUntil or not cfg202.failedUntil.walk_to,
      "first failure must not set failedUntil.walk_to")
    local err2 = _WF.goalVerify.nightWalkGuard(0, 0, 30, 64, 0, cfg202, 1850, true)
    assert(err2 ~= nil, "second outward night walk must be refused")
    assert(cfg202.failedUntil and cfg202.failedUntil.walk_to >= 1850 + 1200,
      "second failure within an 850-tick gap must back off walk_to")
    assert(_WF.goalVerify.nightWalkGuard(0, 0, 5, 64, 0, cfg202, 1900, true) == nil,
      "inward walk toward home must be allowed")
    end

    do
    -- #204: canOfferStockpile gates stockpile_resources on real shortages.
    assert(_WF.goalVerify.canOfferStockpile({ hasMineSign = true, iron = 40, diamonds = 30, coal = 30,
      cobble = 80, logs = 30, planks = 60, holdWood = false, woodOnCooldown = true }) == false,
      "full stockpiles with wood on cooldown must not offer stockpile_resources")
    assert(_WF.goalVerify.canOfferStockpile({ hasMineSign = true, iron = 40, diamonds = 30, coal = 30,
      cobble = 40, logs = 30, planks = 60 }) == true, "cobble below 64 must keep stockpile_resources offered")
    end

    do
    -- #204: wood stockpile during harvest_trees cooldown records a no-trees lastFailure.
    memory.set("basePlan", { mineSign = { x = 0, y = 64, z = 0 } })
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative", home = { x = 0, y = 71, z = 0 },
      lastRun = {}, failedUntil = { harvest_trees = 999999 }, history = {} })
    me.canSleepNow = false
    worldDifficulty = "normal"
    dispatchIdleChoice("stockpile_resources", { name = "wood" })
    local lf204 = memory.get("idle").lastFailure or ""
    assert(lf204:find("No reachable natural trees", 1, true), "no-trees lastFailure expected: " .. lf204)
    end

    do
    -- #204: stone stockpile aliases to cobblestone mining.
    memory.set("idle", { enabled = true, useLlm = true, mood = "creative", home = { x = 0, y = 71, z = 0 },
      lastRun = {}, failedUntil = {}, history = {} })
    local origMine204, stoneCalls204 = bot.mine_resource, {}
    bot.mine_resource = function(res, count, ...) stoneCalls204[#stoneCalls204+1] = { res = res, count = count } end
    dispatchIdleChoice("stockpile_resources", { name = "stone" })
    bot.mine_resource = origMine204
    assert(#stoneCalls204 == 1 and stoneCalls204[1].res == "cobblestone",
      "stone stockpile must mine cobblestone, got " .. #stoneCalls204 .. " calls")
    end

    do
    -- #202: a sign-flipped Z target gets an explicit "Did you mean" suggestion.
    local ok202, msg202 = _WF.goalVerify.planWalkHop(-29, 65, -345, -15, 65, 330, 16, 4, nil)
    assert(not ok202, "far sign-flipped target must be rejected")
    assert(msg202:find("Did you mean (-15,65,-330)?", 1, true),
      "hint must suggest the sign-corrected target: " .. tostring(msg202))
    end
  """
  let checkErr = L.loadPolicyBundle(luaDir, checks)
  doAssert checkErr == "", "creative agency Lua check failed: " & checkErr

block passableWalkTargetsAndFloors:
  # A snowy/torch/fern/rail foot column emits walk_targets at Y=64 (feet level), never Y=65.
  for foot in ["snow", "torch", "fern", "rail"]:
    let scan = renderBlockMap(BlockMapArguments(radius: some(1), vertical: some(1)), (0, 64, 0), 90,
      proc(pos: BlockPos): string =
        if pos.y == 63: "stone"
        elif pos.y == 64: foot
        else: "air")
    doAssert (0, 64, -1) in scan.walk_targets, "expected a Y=64 walk target with " & foot & " feet"
    doAssert (1, 64, 0) in scan.walk_targets, "expected an east Y=64 walk target with " & foot & " feet"
    for t in scan.walk_targets:
      doAssert t.y == 64, "walk target with " & foot & " feet must be at Y=64, got Y=" & $t.y
  # Fence/wall/snow/fern are never walkable floors; solid ground still is.
  doAssert not isWalkableFloor("oak_fence")
  doAssert not isWalkableFloor("cobblestone_wall")
  doAssert not isWalkableFloor("snow")
  doAssert not isWalkableFloor("fern")
  doAssert isWalkableFloor("stone")
  doAssert isWalkableFloor("grass_block")
  # Passable feet blocks are recognized.
  doAssert isWalkPassable("snow") and isWalkPassable("wall_torch")
  doAssert isWalkPassable("fern") and isWalkPassable("rail")
  doAssert not isWalkPassable("stone") and not isWalkPassable("cobblestone")

block forestryScoutFollowsSurfaceY:
  # #179: a 56-block scout must aim at surface-following Y (-999.0), not the
  # forest origin's locked Y, or hilly terrain sends the scout underground.
  var tree = BotTask(forestPhase: fsScan, forestOrigin: (0, 71, 0))
  tree.handleForestryReply(ActorView(x: 0.5, y: 71.0, z: 0.5), "findBlocks", """{"rows":[]}""")
  doAssert tree.nav.targetY == -999.0, "scout nav must use surface-following Y, got " & $tree.nav.targetY
  doAssert tree.forestPhase == fsScout and tree.forestScoutIdx == 1
  # First scout offset is (0, -56): X/Z still come from origin + offset.
  doAssert tree.nav.targetX == 0.5 and tree.nav.targetZ == -55.5

block forestryExhaustedScoutsNamesOriginAndHint:
  # #179: after four failed scouts the failure message names the searched origin
  # and hints at open woods or saplings instead of a bare "nearby".
  var tree = BotTask(forestPhase: fsScan, forestOrigin: (-21, 64, -326), forestScoutIdx: 4)
  tree.handleForestryReply(ActorView(x: -21.5, y: 64.0, z: -326.5), "findBlocks", """{"rows":[]}""")
  doAssert tree.finished and not tree.ok
  doAssert "(-21, 64, -326)" in tree.message, tree.message
  doAssert "open woods" in tree.message and "saplings" in tree.message, tree.message

echo "PASS block_map (#136 stacked Y-level ASCII cube, region omitted-air, bounds, chat build_design, #128 agency)"
