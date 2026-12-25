## Exercise darkness, supplies, placement failures and measured recovery on the mining entry path.

import
  std/[json, options, strutils, tables],
  bot/[mine_light, mine_routes, mine_shaft, mining, types, underground_escape],
  policy/[actors, mine_memory]

let
  ids = {"torch":1'i32, "stick":2'i32, "spruce_planks":3'i32}.toTable()
  view = ActorView(tick: 1, x: 2.5, y: 8, z: 1.5, onGround: true,
    inventory: @[InvItem(item: "torch", count: 6)])

proc sample(task: var BotTask, actor: ActorView): string =
  ## Return the next actual request, asserting no concurrent excavation.
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepMiningResource(actor, input, query, ids)
  doAssert not input.mine
  if query.isSome: result = query.get().kind

for phase in [mnShaftCheck, mnShaftDig, mnBranchScan, mnReturnSurface, mnMine]:
  for ascending in [false, true]:
    var task = BotTask(kind: tkMineResource, minePhase: phase, deadlineTick: 100,
      mineWaypoints: @[(3,9,1)], mineAscending: ascending)
    doAssert task.sample(view) == "survival"
    task.handleMineReply(view, "survival", """{"blockLight":2,"light":15}""")
    doAssert task.sample(view) == "region"
    var badFloor = task
    badFloor.handleMineReply(view, "region", "2,7,1,water")
    doAssert badFloor.minePhase == mnReturnSurface and badFloor.mineLight.phase == mlRetreat
    task.handleMineReply(view, "region", "2,7,1,stone")
    doAssert task.sample(view) == "interact"
    var refusal = task
    refusal.handleMineReply(view, "interact", """{"ok":false}""")
    doAssert refusal.mineLight.phase == mlRetreat
    task.handleMineReply(view, "interact", """{"ok":true}""")
    doAssert task.sample(view) == "survival"
    var
      dark = task
      invalid = task
      later = view
    invalid.handleMineReply(view, "survival", "{}")
    doAssert invalid.mineLight.phase == mlRetreat
    for offset in 1..<LightPropagationTicks:
      later.tick = view.tick + offset
      dark.handleMineReply(later, "survival", """{"blockLight":0}""")
      doAssert dark.mineLight.phase == mlConfirm
      doAssert dark.sample(later) == "survival"
    task = dark
    inc later.tick
    dark.handleMineReply(later, "survival", """{"blockLight":0}""")
    doAssert dark.mineLight.phase == mlRetreat
    task.handleMineReply(later, "survival", """{"blockLight":14}""")
    doAssert task.minePhase == phase and task.mineLight.phase == mlReady
    var moved = view
    moved.x += 1
    doAssert task.sample(moved) == "survival"

block supplies:
  var
    actor = view
    task = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, deadlineTick: 100)
  actor.inventory = @[]
  doAssert task.sample(actor) == "survival"
  task.handleMineReply(actor, "survival", """{"blockLight":0}""")
  var exhausted = task
  discard exhausted.sample(actor)
  doAssert exhausted.finished and not exhausted.ok
  actor.inventory = @[InvItem(item:"coal", count:1), InvItem(item:"spruce_log", count:1)]
  for item in ["spruce_planks","stick","torch"]:
    var
      input = neutralInput(0,0)
      query: Option[BotQueryReq]
    task.stepMiningResource(actor, input, query, ids)
    doAssert input.craft and input.craftItem == ids[item] and query.isNone
    actor.inventory.add InvItem(item:item, count:4)
  doAssert task.sample(actor) == "region"

block exposedVein:
  # Directly visible cave ore bypasses staircase discovery entirely.
  var task = BotTask(kind: tkMineResource, minePhase: mnWalk, mineUnderground: true, deadlineTick: 100)
  doAssert task.sample(view) == "survival"
  task.handleMineReply(view, "survival", """{"blockLight":0}""")
  doAssert task.sample(view) == "region"

block commonFloors:
  for floor in ["coal_ore","iron_ore","sandstone","calcite","gravel","oak_planks","blackstone","polished_deepslate"]:
    doAssert torchSites((2,8,1),"2,7,1," & floor)[0] == (2,8,1)
  doAssert torchSites((2,8,1),"2,8,1,stone_stairs;3,7,1,gravel").contains((3,8,1))

block activeDigNotWipedAt20Ticks:
  # An already verified-lit cell (mlReady) must not abort an active mnShaftDig swing at tick 20
  # (which wipes miningProgress on 23-tick iron_ore/deepslate and 188-tick obsidian), while still
  # re-checking once mining completes (mining == 0) or immediately upon stepping to a new cell (#118).
  var
    task = BotTask(kind: tkMineResource, minePhase: mnShaftDig, deadlineTick: 500,
      mineLight: MineLight(pos: some((2, 8, 1)), phase: mlReady, checked: 10))
    inp = neutralInput(0, 0)
    q: Option[BotQueryReq]
  var digging = view
  digging.tick = 32
  digging.mining = 0.8'f32
  doAssert not task.needsLight(digging, inp, q, ids) and q.isNone
  digging.mining = 0.0'f32
  doAssert task.needsLight(digging, inp, q, ids) and q.isSome and q.get().kind == "survival"
  # Moving to a new cell always measures immediately even if mining > 0.
  task.mineLight = MineLight(pos: some((2, 8, 1)), phase: mlReady, checked: 32)
  digging.x = 3.5
  digging.mining = 0.5'f32
  q = none(BotQueryReq)
  doAssert task.needsLight(digging, inp, q, ids) and q.isSome and q.get().kind == "survival"
  doAssert torchSites((2,8,1),"2,7,1,cobblestone_stairs;1,8,1,stone").contains((2,8,1))
  for count in 1..3:
    var actor = view
    actor.inventory = @[InvItem(item:"torch",count:count), InvItem(item:"coal",count:3), InvItem(item:"stick",count:4)]
    var task = BotTask(kind:tkMineResource,minePhase:mnShaftCheck,deadlineTick:100)
    doAssert task.sample(actor) == "survival"
    task.handleMineReply(actor, "survival", """{"blockLight":0}""")
    doAssert task.sample(actor) == "region"
    task.handleMineReply(actor, "region", "2,7,1,stone_stairs;3,7,1,gravel")
    doAssert task.sample(actor) == "interact"
    task.handleMineReply(actor, "interact", """{"ok":false}""")
    doAssert task.sample(actor) == "interact"
    doAssert task.mineLight.targets[0] == (3,8,1)

block staircaseSkips180ReverseAndSetsFlatLanding:
  # #101: a staircase turn must never reverse 180 degrees back into the flight we just cut.
  var task = BotTask(kind: tkMineResource, mineDirX: 1, mineDirZ: 0,
    mineLastDirX: 1, mineLastDirZ: 0)
  task.rotateMineDirSafely(true, true)
  doAssert (task.mineDirX, task.mineDirZ) == (0, 1) and task.mineTurns == 1
  doAssert task.mineBypassSteps >= 2, "a descending turn needs a flat landing before resuming"
  task.rotateMineDirSafely(true, true)
  doAssert (task.mineDirX, task.mineDirZ) == (0, -1) and task.mineTurns == 3,
    "the second turn must skip the 180-degree reversal into (-1, 0)"
  task.rotateMineDirSafely(true, true)
  doAssert task.mineTurns >= 4

block staircaseForwardSupportBlockRotatesInsteadOfCut:
  # #101: a forward clearance cell that is a saved stair support block must rotate away, never be cut.
  var task = BotTask(kind: tkMineResource, minePhase: mnShaftCheck,
    mineDirX: 1, mineDirZ: 0, mineLastDirX: 1, mineLastDirZ: 0,
    mineTargetY: 30, mineWaypoints: @[(1, 40, 0)])
  let at = ActorView(x: 0.5, y: 40.0, z: 0.5, onGround: true, health: 20)
  task.planMineShaft(at, "1,38,0,stone;1,39,0,stone;1,40,0,stone;1,41,0,stone;1,42,0,stone")
  doAssert task.clearCells.len == 0, "the stair support block must never enter clearCells"
  doAssert (task.mineDirX, task.mineDirZ) == (0, 1), "the miner must rotate away from the support"
  doAssert task.mineBypassSteps >= 2

block snowhavenHillsidePocketEscape:
  # Live Snowhaven regression (#150): a bot trapped in a 2-block-deep dirt/grass
  # hillside pocket inside the outer yard must break out by digging soft earth
  # (no pickaxe required) instead of being refused by the blanket inYard guard.
  var blocks: Table[BlockPos, string]
  for x in -44 .. -34:
    for z in 7 .. 17:
      for y in 68 .. 76:
        blocks[(x, y, z)] = "dirt"
  # Carve the 2-block-deep pocket the bot is trapped in at (-39, 72, 12).
  for y in 72 .. 73:
    for dx in -1 .. 1:
      for dz in -1 .. 1:
        blocks[(-39 + dx, y, 12 + dz)] = "air"
  # Cap the pocket with grass_block at y=74 (soft earth, diggable without a pick).
  for dx in -2 .. 2:
    for dz in -2 .. 2:
      blocks[(-39 + dx, 74, 12 + dz)] = "grass_block"
  let plan = planUndergroundEscape(
    blocks, (-39, 72, 12), @[], some((0, 71, 10)),
    some(BaseHull(minX: -42, minZ: -42, maxX: 30, maxZ: 65)),
    none(BlockPos), hasPick = false, scaffoldCount = 16)
  doAssert plan.found, "hillside dirt pocket must escape: " & plan.reason
  doAssert plan.targetPos.y >= 75, "escape must reach y>=75, got " & $plan.targetPos

block yardStructureAdjacentEarthNotDug:
  # Building safety inside inYard: a blocking dirt/grass cell adjacent to a player
  # structure (oak_planks) must never be cleared even when it blocks the escape (#150).
  var blocks: Table[BlockPos, string]
  for x in -44 .. -34:
    for z in 7 .. 17:
      for y in 68 .. 76:
        blocks[(x, y, z)] = "dirt"
  for y in 72 .. 73:
    for dx in -1 .. 1:
      for dz in -1 .. 1:
        blocks[(-39 + dx, y, 12 + dz)] = "air"
  for dx in -2 .. 2:
    for dz in -2 .. 2:
      blocks[(-39 + dx, 74, 12 + dz)] = "grass_block"
  # A player structure right next to the cap cell above the bot's column.
  blocks[(-38, 74, 12)] = "oak_planks"
  let plan = planUndergroundEscape(
    blocks, (-39, 72, 12), @[], some((0, 71, 10)),
    some(BaseHull(minX: -42, minZ: -42, maxX: 30, maxZ: 65)),
    none(BlockPos), hasPick = false, scaffoldCount = 16)
  doAssert plan.found, "pocket must still escape via a structure-free column: " & plan.reason
  for st in plan.steps:
    for cb in st.clearBlocks:
      doAssert cb != (-39, 74, 12),
        "structure-adjacent earth must never be dug: " & $cb

block snowhavenOverheadMineSignConeEscape:
  # Live Snowhaven regression (#150): insideRamp uses unsigned abs(p.y - sign.y),
  # which previously protected natural grass_block at y=74 above mineSign (-38,69,10).
  var blocks: Table[BlockPos, string]
  for x in -43 .. -33:
    for z in 6 .. 16:
      for y in 68 .. 73:
        blocks[(x, y, z)] = "dirt"
      blocks[(x, 74, z)] = "grass_block"
      blocks[(x, 75, z)] = "snow"
      for y in 76 .. 79:
        blocks[(x, y, z)] = "air"
  # Open pocket cell at (-38,73,11) standing on grass_block at y=72, sky open at y=74..79.
  blocks[(-38, 72, 11)] = "grass_block"
  blocks[(-38, 73, 11)] = "snow"
  blocks[(-38, 74, 11)] = "air"
  blocks[(-38, 75, 11)] = "air"
  let plan = planUndergroundEscape(
    blocks, (-38, 73, 11), @[(-39, 71, 12), (-39, 70, 13)],
    some((0, 71, 10)), some(BaseHull(minX: -42, minZ: -42, maxX: 30, maxZ: 65)),
    some((-38, 69, 10)), hasPick = true, scaffoldCount = 16)
  doAssert plan.found, "pocket above mineSign must escape: " & plan.reason
  doAssert plan.targetPos.y >= 75, "escape must reach surface y>=75, got " & $plan.targetPos
  for st in plan.steps:
    for cb in st.clearBlocks:
      doAssert cb.y > 71, "must never dig at or below mineSign.y+2: " & $cb

block escapeExecutorMinesGrassBlock:
  # Live Snowhaven regression (#150): ueClearMine must use isEscapeDiggable (not isNaturalMineRock)
  # so looking directly at a queued grass_block sets input.mine = true instead of timing out as occluded.
  let es = EscapeState(phase: ueClearMine, clearQueue: @[(-37, 74, 11)], steps: @[EscapeStep(pos: (-37, 74, 11))])
  var task = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000, escapeState: es)
  let view = ActorView(tick: 10, x: -37.5, y: 73.0, z: 11.5, onGround: true,
    hasLook: true, look: (-37, 74, 11), lookBlock: "grass_block")
  var input: ActorInput
  var outQuery: Option[BotQueryReq]
  task.stepUndergroundEscape(view, input, outQuery)
  doAssert input.mine and not task.finished,
    "ueClearMine must hold input.mine on queued grass_block"

block guardExcavationAllowsEscapeGrassAndBlocksStructures:
  # Live Snowhaven regression (#150): guardExcavation must let tkUndergroundEscape
  # mine soft earth through canEscapeDigBlock, while still blocking structure-adjacent digs.
  var tidy: Table[BlockPos, string]
  var folk = Folk(name: "Wayfarer",
    memory: %*{"basePlan": {"hull": [-42, -42, 30, 65]}},
    task: BotTask(kind: tkUndergroundEscape, mineHome: some((0, 71, 10)),
      mineSign: some((-38, 69, 10)), tidyBlocks: tidy),
    action: Action(mine: true, yaw: -88.0, pitch: 5.0),
    lastView: ActorView(hasLook: true, look: (-37, 74, 11), lookBlock: "grass_block",
      yaw: -88.0, pitch: 5.0))
  folk.guardExcavation()
  doAssert folk.action.mine, "escape must keep mining queued grass_block"

  folk.lastView.lookBlock = "oak_planks"
  folk.action.mine = true
  folk.guardExcavation()
  doAssert not folk.action.mine, "non-diggable structure block must stop the swing"

  folk.task.tidyBlocks[(-36, 74, 11)] = "oak_planks"
  folk.lastView.lookBlock = "grass_block"
  folk.action.mine = true
  folk.guardExcavation()
  doAssert not folk.action.mine, "structure-adjacent earth must never be dug"

block elevatedPerchDescendsInsteadOfPillaring:
  var blocks: Table[BlockPos, string]
  for i in 0..6:
    blocks[(-23, 90 - i, -10 - i)] = "cobblestone"
  let scanTask = BotTask(kind: tkUndergroundEscape, tidyCenter: (-23, 91, -10),
    tidyRadius: EscapeRadius, mineHome: some((0, 71, 10)))
  let q = scanTask.escapeScanQuery()
  doAssert ",79," in q.payload and ",94," in q.payload, "must scan downward: " & q.payload
  let plan = planUndergroundEscape(blocks, (-23, 91, -10), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = true, scaffoldCount = 64)
  doAssert plan.found and plan.targetPos.y == 85, "must descend to y=85: " & plan.reason
  for st in plan.steps:
    doAssert st.placeBlocks.len == 0 and st.pos.y <= 91
  var stepTask = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (-23, 91, -10), tidyRadius: EscapeRadius, mineHome: some((0, 71, 10)),
    tidyBlocks: blocks, escapeState: EscapeState(phase: ueWalkStep,
      standPos: (-23, 86, -15), steps: @[EscapeStep(pos: (-23, 85, -16))], stepIdx: 0))
  var inp: ActorInput
  var outQ: Option[BotQueryReq]
  stepTask.stepUndergroundEscape(ActorView(tick: 10, x: -22.5, y: 85.0, z: -15.5, onGround: true), inp, outQ)
  doAssert not stepTask.finished and stepTask.escapeState.phase == ueSurvey and stepTask.escapeState.surveys == 1

block elevatedLedgeSafeTwoBlockDrop:
  var blocks: Table[BlockPos, string]
  blocks[(0, 81, 0)] = "cobblestone"
  blocks[(1, 79, 0)] = "cobblestone"
  let plan = planUndergroundEscape(blocks, (0, 82, 0), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = false, scaffoldCount = 16)
  doAssert plan.found and plan.targetPos == (1, 80, 0) and plan.steps.len == 1
  doAssert plan.steps[0].placeBlocks.len == 0 and plan.steps[0].clearBlocks.len == 0
  var dropTask = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (0, 82, 0), mineHome: some((0, 71, 10)), tidyBlocks: blocks,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (0, 82, 0),
      steps: @[EscapeStep(pos: (1, 80, 0))], stepIdx: 0))
  var inp: ActorInput
  var outQ: Option[BotQueryReq]
  dropTask.stepUndergroundEscape(ActorView(tick: 10, x: 0.5, y: 82.0, z: 0.5, onGround: true), inp, outQ)
  doAssert not dropTask.finished and inp.forward > 0 and not inp.sneak

block elevatedSheerPillarNeverSkyPillars:
  var blocks: Table[BlockPos, string]
  blocks[(0, 90, 0)] = "cobblestone"
  let plan = planUndergroundEscape(blocks, (0, 91, 0), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = false, scaffoldCount = 64)
  doAssert not plan.found, "sheer elevated pillar must never sky-pillar upward"

block softmaxOneByOnePitJumpPillar:
  # Live Softmax replay (#200): a 1x1x2 pit at (-29,63,-360) with 2-block walls on all
  # four sides must escape by jump-pilling one cobblestone straight up onto the y=65 rim.
  var blocks: Table[BlockPos, string]
  blocks[(-29, 62, -360)] = "grass_block"
  blocks[(-30, 63, -360)] = "dirt"
  blocks[(-30, 64, -360)] = "cobblestone"
  blocks[(-30, 65, -360)] = "cobblestone"
  blocks[(-29, 63, -361)] = "dirt"
  blocks[(-29, 64, -361)] = "cobblestone"
  blocks[(-29, 63, -359)] = "dirt"
  blocks[(-29, 64, -359)] = "grass_block"
  blocks[(-30, 64, -359)] = "cobblestone"
  blocks[(-28, 64, -359)] = "cobblestone"
  blocks[(-28, 63, -360)] = "torch"
  blocks[(-28, 64, -360)] = "cobblestone"
  let plan = planUndergroundEscape(blocks, (-29, 63, -360), @[], some((-30, 64, -340)),
    some(BaseHull(minX: -72, minZ: -378, maxX: 53, maxZ: -301)),
    none(BlockPos), hasPick = false, scaffoldCount = 59)
  doAssert plan.found and plan.targetPos.y == 65 and plan.steps.len == 2,
    "pit must jump-pillar onto the y=65 rim: " & plan.reason
  doAssert plan.steps[0].pos == (-29, 64, -360) and plan.steps[0].placeBlocks == @[(-29, 63, -360)],
    "first step must place cobblestone under the bot"
  doAssert plan.steps[1].placeBlocks.len == 0 and plan.steps[1].clearBlocks.len == 0,
    "second step must walk free onto the rim"

block jumpPillarExecutorJumpsThenPlacesAirborne:
  # The uePlaceWalk executor must jump in place while grounded, then emit the
  # placeBlock interact once airborne above the target cell.
  var task = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (-29, 63, -360),
    tidyBlocks: {(-29, 62, -360): "grass_block"}.toTable(),
    escapeState: EscapeState(phase: uePlaceWalk, standPos: (-29, 63, -360),
      placeQueue: @[(-29, 63, -360)],
      steps: @[EscapeStep(pos: (-29, 64, -360), placeBlocks: @[(-29, 63, -360)])],
      stepIdx: 0))
  var inp: ActorInput
  var outQ: Option[BotQueryReq]
  task.stepUndergroundEscape(ActorView(tick: 10, x: -28.5, y: 63.0, z: -359.5, onGround: true,
    inventory: @[InvItem(item: "cobblestone", count: 16, slot: 0)]), inp, outQ)
  doAssert outQ.isNone and inp.jump and task.escapeState.phase == uePlaceWalk,
    "grounded jump-pillar must jump in place without querying"
  var inp2: ActorInput
  var outQ2: Option[BotQueryReq]
  task.stepUndergroundEscape(ActorView(tick: 11, x: -28.5, y: 64.15, z: -359.5, onGround: false,
    inventory: @[InvItem(item: "cobblestone", count: 16, slot: 0)]), inp2, outQ2)
  doAssert outQ2.isSome and outQ2.get().kind == "interact",
    "airborne jump-pillar must place the block"
  doAssert "\"x\":-29" in outQ2.get().payload and "\"y\":63" in outQ2.get().payload,
    "placement must target the cell under the bot: " & outQ2.get().payload
  doAssert task.escapeState.phase == uePlaceStep

block flatOpenGroundNeverNeedlePillars:
  # A lone 1x1 floor cell must never terminate on a jump-pillar needle with no higher rim.
  var blocks: Table[BlockPos, string]
  blocks[(0, 62, 0)] = "grass_block"
  let plan = planUndergroundEscape(blocks, (0, 63, 0), @[], some((0, 64, 0)),
    none(BaseHull), none(BlockPos), hasPick = false, scaffoldCount = 64)
  doAssert not plan.found, "flat open ground must never needle-pillar upward"

block slabPocketEscapePlansOverConstructedRim:
  # Snowhaven 1x1 spruce_slab pocket at (-19,70,-1) with a constructed rim at Y=71.
  var blocks: Table[BlockPos, string]
  blocks[(-19, 70, -1)] = "spruce_slab"
  blocks[(-19, 71, -2)] = "polished_andesite"
  blocks[(-19, 71, 0)] = "polished_andesite"
  blocks[(-20, 71, -1)] = "oxidized_copper"
  blocks[(-18, 71, -1)] = "polished_granite"
  for y in 71 .. 75:
    blocks[(-19, y, -1)] = "air"
  for y in 72 .. 75:
    blocks[(-19, y, -2)] = "air"
    blocks[(-19, y, 0)] = "air"
    blocks[(-20, y, -1)] = "air"
    blocks[(-18, y, -1)] = "air"
  let plan = planUndergroundEscape(blocks, (-19, 70, -1), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = true, scaffoldCount = 42, slabCount = 16)
  doAssert plan.found and plan.steps.len == 2, "slab pocket must escape over rim: " & plan.reason
  doAssert plan.steps[0].pos == (-19, 72, -1) and plan.steps[0].placeBlocks == @[(-19, 71, -1)]
  doAssert plan.steps[1].pos.y == 72 and plan.steps[1].placeBlocks.len == 0 and
    plan.steps[1].clearBlocks.len == 0
  let noSlab = planUndergroundEscape(blocks, (-19, 70, -1), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = true, scaffoldCount = 42, slabCount = 0)
  doAssert not noSlab.found, "without slabs the pocket must not plan an escape"

block slabPocketExecutorJumpsPlacesAndSettles:
  # The uePlaceWalk executor must jump in place while grounded, then emit the
  # placeBlock interact once airborne above the target cell.
  var task = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (-19, 70, -1),
    tidyBlocks: {(-19, 70, -1): "spruce_slab", (-19, 71, 0): "polished_andesite"}.toTable(),
    escapeState: EscapeState(phase: uePlaceWalk, standPos: (-19, 70, -1),
      placeQueue: @[(-19, 71, -1)],
      steps: @[EscapeStep(pos: (-19, 72, -1), placeBlocks: @[(-19, 71, -1)]),
               EscapeStep(pos: (-19, 72, 0))],
      stepIdx: 0))
  let inv = @[InvItem(item: "spruce_slab", count: 16, slot: 0),
              InvItem(item: "cobblestone", count: 26, slot: 1)]
  var inp: ActorInput
  var outQ: Option[BotQueryReq]
  task.stepUndergroundEscape(ActorView(tick: 10, x: -18.5, y: 70.50, z: -0.5, onGround: true,
    inventory: inv), inp, outQ)
  doAssert outQ.isNone and inp.jump, "grounded jump-pillar must jump in place without querying"
  var inp2: ActorInput
  var outQ2: Option[BotQueryReq]
  task.stepUndergroundEscape(ActorView(tick: 11, x: -18.5, y: 71.65, z: -0.5, onGround: false,
    inventory: inv), inp2, outQ2)
  doAssert outQ2.isSome and "\"item\":\"spruce_slab\"" in outQ2.get().payload and
    "\"y\":71" in outQ2.get().payload, "placement must target the slab cell: " & outQ2.get().payload
  doAssert task.escapeState.phase == uePlaceStep
  task.handleUndergroundEscapeReply(ActorView(tick: 12, x: -18.5, y: 71.65, z: -0.5,
    onGround: false, inventory: inv), "interact", "{\"ok\":true}")
  doAssert task.tidyBlocks[(-19, 71, -1)] == "spruce_slab"
  doAssert task.escapeState.phase == ueWalkStep
  var inp3: ActorInput
  var outQ3: Option[BotQueryReq]
  task.stepUndergroundEscape(ActorView(tick: 13, x: -18.5, y: 71.50, z: -0.5, onGround: true,
    inventory: inv), inp3, outQ3)
  doAssert task.escapeState.stepIdx == 1, "settled on slab must advance to rim step"

block seaLevelBobbingWaterEscapeSwimsToShore:
  # Live Snowhaven #259: a bot treading water at (33,63,1) bobs to y=63 with air
  # directly above y=62 water; the planner must accept those bobbing surface nodes.
  var blocks: Table[BlockPos, string]
  for x in 31..34:
    blocks[(x, 62, 1)] = "water"
  for x in 29..34:
    for y in 63..66:
      blocks[(x, y, 1)] = "air"
  blocks[(30, 62, 1)] = "grass_block"
  blocks[(29, 63, 1)] = "grass_block"
  blocks[(29, 62, 1)] = "dirt"
  blocks[(34, 62, 1)] = "lava"
  let plan = planUndergroundEscape(blocks, (33, 63, 1), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = false, scaffoldCount = 0)
  doAssert plan.found, "sea-level bobbing water must still plan an escape: " & plan.reason
  doAssert plan.steps[^1].pos.x <= 30 and plan.steps[^1].pos.y >= 63,
    "final step must land on the dry shore: " & $plan.steps[^1].pos
  for st in plan.steps:
    doAssert st.pos.x != 34, "escape must never enter the lava pool at x=34"
  # The executor must swim through a y=63 air-above-water step without rejecting it.
  var task = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (33, 63, 1), mineHome: some((0, 71, 10)), tidyBlocks: blocks,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (33, 63, 1),
      steps: @[EscapeStep(pos: (32, 63, 1)), EscapeStep(pos: (31, 63, 1))], stepIdx: 0))
  var inp: ActorInput
  var outQ: Option[BotQueryReq]
  task.stepUndergroundEscape(ActorView(tick: 10, x: 32.5, y: 62.7, z: 1.5,
    inWater: true, onGround: false), inp, outQ)
  doAssert task.escapeState.stepIdx == 1,
    "swimming view must advance through the bobbing water-surface step"

block waterEscapeResurveyAndSameYShoreJump:
  var wBlocks: Table[BlockPos, string]
  wBlocks[(30, 62, -6)] = "water"
  wBlocks[(30, 63, -6)] = "air"
  var task1 = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (31, 62, -6), mineHome: some((0, 71, 10)), tidyBlocks: wBlocks,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (31, 62, -6),
      steps: @[EscapeStep(pos: (30, 62, -6))], stepIdx: 0, landingTicks: 119))
  var inp: ActorInput
  var outQ: Option[BotQueryReq]
  task1.stepUndergroundEscape(ActorView(tick: 10, x: 31.5, y: 61.7, z: -5.5,
    inWater: true, onGround: false), inp, outQ)
  doAssert not task1.finished and task1.escapeState.phase == ueSurvey and
    task1.escapeState.surveys == 1 and (30, 62, -6) in task1.escapeState.failedLandings,
    "water-step timeout must resurvey around failed water cell"

  var taskLava = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (31, 62, -6), mineHome: some((0, 71, 10)), tidyBlocks: wBlocks,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (31, 62, -6),
      steps: @[EscapeStep(pos: (30, 62, -6))], stepIdx: 0, landingTicks: 119))
  taskLava.stepUndergroundEscape(ActorView(tick: 10, x: 31.5, y: 61.7, z: -5.5,
    inWater: true, inLava: true, onGround: false), inp, outQ)
  doAssert taskLava.finished and not taskLava.ok, "inLava must still refuse resurvey"

  var taskCap = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (31, 62, -6), mineHome: some((0, 71, 10)), tidyBlocks: wBlocks,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (31, 62, -6),
      steps: @[EscapeStep(pos: (30, 62, -6))], stepIdx: 0, landingTicks: 119, surveys: 4))
  taskCap.stepUndergroundEscape(ActorView(tick: 10, x: 31.5, y: 61.7, z: -5.5,
    inWater: true, onGround: false), inp, outQ)
  doAssert taskCap.finished and not taskCap.ok, "survey cap >= 4 must still abort"

  var sBlocks: Table[BlockPos, string]
  sBlocks[(30, 62, 1)] = "grass_block"
  sBlocks[(30, 63, 1)] = "air"
  sBlocks[(30, 64, 1)] = "air"
  var taskShore = BotTask(kind: tkUndergroundEscape, deadlineTick: 1000,
    tidyCenter: (31, 63, 1), mineHome: some((0, 71, 10)), tidyBlocks: sBlocks,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (31, 63, 1),
      steps: @[EscapeStep(pos: (30, 63, 1))], stepIdx: 0))
  var sInp: ActorInput
  taskShore.stepUndergroundEscape(ActorView(tick: 10, x: 31.4, y: 62.65, z: 1.5,
    inWater: true, onGround: false), sInp, outQ)
  doAssert sInp.jump and sInp.forward > 0.5'f32 and not taskShore.finished,
    "exiting bobbing water onto same-Y dry shore must jump and push forward"

  taskShore.escapeState.landingTicks = 119
  taskShore.stepUndergroundEscape(ActorView(tick: 120, x: 31.4, y: 62.65, z: 1.5,
    inWater: true, onGround: false), sInp, outQ)
  doAssert not taskShore.finished and taskShore.escapeState.phase == ueSurvey and
    taskShore.escapeState.surveys == 1 and (30, 63, 1) in taskShore.escapeState.failedLandings,
    "obstructed water-to-shore exit must time out at 120 ticks and resurvey"

block waterEscapePrefersSwimmingToOpenShoreOverMining:
  var blocks: Table[BlockPos, string]
  for x in 24..29:
    blocks[(x, 62, 0)] = "water"
  blocks[(24, 62, 1)] = "water"
  for x in 22..30:
    for z in 0..1:
      for y in 63..72:
        blocks[(x, y, z)] = "air"
  blocks[(30, 62, 0)] = "stone"
  blocks[(30, 63, 0)] = "stone"
  blocks[(30, 64, 0)] = "stone"
  blocks[(23, 62, 1)] = "grass_block"
  blocks[(22, 62, 1)] = "dirt"
  blocks[(22, 63, 1)] = "grass_block"
  let plan = planUndergroundEscape(blocks, (29, 63, 0), @[], some((0, 64, 10)),
    none(BaseHull), none(BlockPos), hasPick = true, scaffoldCount = 16)
  doAssert plan.found, "open shore escape must be found: " & plan.reason
  for st in plan.steps:
    doAssert st.clearBlocks.len == 0 and st.placeBlocks.len == 0,
      "must swim to open shore instead of mining/scaffolding from water: " & $st
  doAssert plan.steps[^1].pos == (22, 64, 1),
    "must land on the open west shore: " & $plan.steps[^1].pos

  var walled: Table[BlockPos, string]
  walled[(29, 62, 0)] = "water"
  for y in 63..72:
    walled[(29, y, 0)] = "air"
    walled[(30, y, 0)] = "air"
  walled[(30, 62, 0)] = "stone"
  walled[(30, 63, 0)] = "stone"
  walled[(30, 64, 0)] = "stone"
  for y in 62..66:
    walled[(28, y, 0)] = "bedrock"
    walled[(29, y, -1)] = "bedrock"
    walled[(29, y, 1)] = "bedrock"
  let fallback = planUndergroundEscape(walled, (29, 63, 0), @[], some((0, 71, 10)),
    none(BaseHull), none(BlockPos), hasPick = true, scaffoldCount = 0)
  doAssert fallback.found, "walled flooded pit must still fall back to mining out: " & fallback.reason
