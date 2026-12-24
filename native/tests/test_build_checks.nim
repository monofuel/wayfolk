## Verify repair scope, exact threshold traversal and failed postconditions.
import
  std/[json, options, strformat, strutils, tables],
  bot/[blueprints, build_checks, build_preflight, build_site, build_supplies, builder, nav, restoration, types]

block remodelFittingsRequireCraftReceipt:
  let view = ActorView(inventory: @[InvItem(item: "oak_planks", count: 26),
    InvItem(item: "stick", count: 3)])
  var task = BotTask(kind: tkBuild, buildingKind: "remodel", buildPhase: bsCraftMissing,
    deadlineTick: 100, craftQueue: @[("oak_fence", 1)])
  var input: ActorInput
  var query: Option[BotQueryReq]
  stepBuild(task, view, input, query, initTable[string, int32]())
  doAssert not input.craft and query.get().kind == "craft"
  doAssert parseJson(query.get().payload) == %*{"recipe": "minecraft:crafting_table",
    "output": "minecraft:crafting_table", "use": {"minecraft:oak_planks": 4}}
  handleBuildReply(task, view, "craft", """{"ok":false,"error":"no inventory space for the crafted items"}""")
  doAssert task.finished and not task.ok and task.placedCount == 0
  doAssert "no inventory space" in task.message

  task.finished = false
  task.tablePos = some((0, 0, 0))
  query = none(BotQueryReq)
  stepBuild(task, view, input, query, initTable[string, int32]())
  doAssert not input.craft and query.get().kind == "craft"
  doAssert parseJson(query.get().payload) == %*{"recipe": "minecraft:oak_fence",
    "output": "minecraft:oak_fence", "use": {"minecraft:oak_planks": 4, "minecraft:stick": 2}}
  doAssert task.craftQueue == @[("oak_fence", 1)]
  handleBuildReply(task, view, "craft", """{"ok":true,"item":"minecraft:oak_fence","crafted":3}""")
  doAssert task.craftQueue.len == 0

block remodelSuppliesSkipPreservedDoor:
  var task = BotTask(kind: tkBuild, buildingKind: "remodel", woodPrefix: "oak", restoring: true,
    blueprint: Blueprint(cells: @[BlueprintCell(item: "oak_door"), BlueprintCell(dx: 1, item: "oak_fence")]))
  task.siteBlocks[(0, 0, 0)] = "oak_door"
  task.planSupplies(ActorView(inventory: @[InvItem(item: "oak_planks", count: 26),
    InvItem(item: "stick", count: 3)]))
  doAssert task.craftQueue == @[("oak_fence", 1)]

block pierShore:
  var bank: Table[BlockPos,string]
  for z in 5..6:
    for x in -3..3: bank[(x,70,z)] = "grass_block"
  doAssert not bank.fishingShore((-3,71,7),0)
  for z in 5..6:
    for x in 2..3: bank[(x,70,z)] = "water"
  doAssert bank.fishingShore((-3,71,7),0)
  bank[(1,71,5)] = "spruce_fence"
  doAssert not bank.fishingShore((-3,71,7),0)

proc start(): BotTask =
  ## Plan a minimal doorway with one missing roof block and a step in a second chunk.
  result = BotTask(kind: tkBuild, buildingKind:"entrance",deadlineTick:100)
  result.blueprint.cells = @[
    BlueprintCell(dx:1,dy:1,dz:0,item:"oak_door",facing:"south"),
    BlueprintCell(dx:1,dy:3,dz:0,item:"oak_planks"),
    BlueprintCell(dx:1,dy:0,dz: -1,item:"cobblestone")]
  result.beginReview()

const
  Door = "1,1,0,oak_door;1,2,0,oak_door"
  Wall = Door & ";1,3,0,oak_planks"
  Step = "1,0,-1,cobblestone"
  State = """{"ok":true,"block":"oak_door","facing":"south","open":false}"""

var
  view = ActorView(onGround:true,x:1.5,y:1,z: -0.5,inventory: @[InvItem(item:"oak_planks",count:3)])
  input: ActorInput
  q: Option[BotQueryReq]

proc survey(t: var BotTask, wall, step: string, lower = "", endTile = "") =
  ## The landing straddles the X, Y and Z survey boundaries.
  for tile in t.buildTiles:
    if t.finished: break
    t.reviewReply(view, if tile == (0,0,0): wall elif tile == (0,0,-16): step
      elif tile == (0,-16,-16): lower elif tile == (-16,-16,-16): "-1,-1,-1,torch" elif tile == (-16,0,-16): endTile else: "")

block landing:
  for edge in ["grass", "air", "cobblestone_slab"]:
    var t = start()
    t.survey(Wall,Step & ";0,0,-1," & edge & ";2,0,-1,cobblestone_slab;3,0,-1,oak_planks",
      if edge == "grass": "" else: "0,-1,-1,grass_block")
    doAssert t.finished and "Exposed landing edge" in t.message
    doAssert (if edge == "grass": "0,0,-1" else: "-1,0,-1") in t.message

block retry:
  var t = start()
  for i in 1..2:
    t.survey(Door,Step)
    doAssert t.buildPhase == bsPlaceWalk and t.blueprint.cells.len == 1
    doAssert t.buildPlan.len == 3
    t.placeIdx = 1
    t.stepBuild(view,input,q,initTable[string,int32]())
    doAssert t.buildPhase == bsVerifyBuild
  t.survey(Wall,"")
  doAssert t.finished and not t.ok and "cobblestone" in t.message

block timeout:
  var t = start()
  t.placedCount = 90
  t.deadlineTick = 0
  t.stepBuild(view,input,q,initTable[string,int32]())
  doAssert t.finished and not t.ok

block bad:
  for reply in ["error: missing chunk","1,1,0,oak_door","1,1,0,chest",Door & ";1,3,0,stone"]:
    var t = start()
    t.survey(reply,Step)
    doAssert t.finished and not t.ok

proc outside(): BotTask =
  ## Start the actual walk from an observed complete shell.
  result = start()
  result.survey(Wall,Step & ";0,0,-1,cobblestone_slab;2,0,-1,cobblestone_slab;3,0,-1,oak_planks",endTile = "-1,0,-1,oak_planks")
  result.stepEntry(view,input,q)
  doAssert result.buildPhase == bsOpenEntry
  doAssert "openDoor" in result.entryQuery().payload
  result.entryReply("""{"ok":true}""")
  doAssert result.entryLeg == 1

block nearby:
  for y in [1.0,2.0]:
    var t = outside()
    t.crossedEntry = y != 1.0
    t.stepEntry(ActorView(onGround:true,x:1.5,y:y,z:1.5),input,q)
    doAssert t.finished and not t.ok

block crossed:
  var t = outside()
  for z in [0.5,1.5,0.5,-0.5]:
    t.stepEntry(ActorView(onGround:true,x:1.5,y:1,z:z),input,q)
  doAssert not t.finished and t.buildPhase == bsCloseEntry
  t.entryReply("""{"ok":true}""")
  var badDoor = t
  badDoor.entryReply(State.replace("false","true"))
  doAssert badDoor.finished and not badDoor.ok
  t.entryReply(State)
  t.entryReply(State)
  doAssert t.buildPhase == bsReadLight
  var dark = t
  dark.entryReply("1,1,1,0")
  doAssert dark.finished and not dark.ok
  var street = t
  street.buildHome = some((0,1,-6))
  street.entryReply("1,1,1,9")
  doAssert not street.finished and street.entryQuery.kind == "path"
  street.entryReply("""{"ok":true,"reached":true,"source":"Minecraft PathFinder/WalkNodeEvaluator"}""")
  doAssert street.finished and not street.ok
  var missing = t
  missing.entryReply("1,1,1,9")
  doAssert missing.finished and not missing.ok
  t.buildHome = some((1,1,-3))
  t.entryReply("1,1,1,9")
  let paved = """{"ok":true,"reached":true,"source":"Minecraft street","nodes":[
    {"x":1.5,"y":1,"z":-2.5},{"x":1.5,"y":1,"z":-1.5,"surface":"dirt_path"},
    {"x":1.5,"y":0.5,"z":-0.5,"surface":"cobblestone_slab"}]}"""
  var gap = t
  gap.entryReply(paved.replace("dirt_path","grass_block"))
  doAssert gap.finished and not gap.ok and "1,0,-2" in gap.message
  t.entryReply(paved)
  doAssert t.finished and t.ok

block coveredRamp:
  # Softmax guardhouse: intact piers and a walkable ramp still leave a floor gap.
  for broken in 0..2:
    var t = BotTask(kind:tkBuild,restoring:true,buildingKind:"tower",origin:(4,8,4))
    t.blueprint = Blueprint(width:5,height:6,depth:5)
    for z in 4..6:
      t.blueprint.cells.add BlueprintCell(dz:z-4,item:"cobblestone")
    t.blueprint.cells.add BlueprintCell(dz:1,dy:1,item:"cobblestone")
    var cells = @["4,9,5,cobblestone","4,8,4,cobblestone","4,8,6,cobblestone",
      "3,6,5,grass_block","4,5,5,dirt","5,4,5,dirt"]
    for z in [4,6]:
      for y in 5..7: cells.add "4," & $y & "," & $z & ",stone"
    if broken == 1: cells.add "3,8,5,cobblestone"
    if broken == 2: discard cells.pop()
    t.beginReview()
    t.reviewReply(view,cells.join(";"))
    doAssert t.finished and not t.ok and "Floor gap" in t.message

block shallowCrossing:
  var t = outside()
  t.crossedEntry = true
  var move: ActorInput
  t.stepEntry(ActorView(onGround:true,x:1.5,y:0.5,z:1.22),move,q)
  doAssert t.entryLeg == 1 and not move.jump and not t.finished

block storageWindows:
  # The six original slits must be checked even when all chests are present.
  let supplies = ActorView(inventory: @[InvItem(item: "oak_fence", count: 6)])
  for facing in 0..3:
    var hall: BotTask
    doAssert hall.restoreBuilding(supplies, (0,0,0), "stone_storage_hall",
      "oak", "cobblestone", "", facing)
    var
      rows: seq[string]
      windows: seq[BlockPos]
      chests = 0
    for c in hall.buildPlan:
      if c.item == "oak_fence":
        windows.add (c.dx,c.dy,c.dz)
        continue
      if c.item == "chest": inc chests
      rows.add $c.dx & "," & $c.dy & "," & $c.dz & "," & c.item
      if c.item == "oak_door": rows.add $c.dx & ",2," & $c.dz & ",oak_door"
    doAssert chests == 12 and windows.len == 6
    if facing == 0:
      for p in [(0,2,3),(0,2,5),(8,2,3),(8,2,5),(3,2,8),(5,2,8)]: doAssert p in windows
    for tile in hall.buildTiles:
      hall.reviewReply(supplies, if tile == (0,0,0): rows.join(";") else: "")
    doAssert hall.buildPhase == bsPlaceWalk and hall.blueprint.cells.len == 6
    for cell in hall.blueprint.cells: doAssert cell.item == "oak_fence"

block occupiedPier:
  let supplies = ActorView(inventory: @[
    InvItem(item: "oak_fence", count: 14), InvItem(item: "oak_planks", count: 4),
    InvItem(item: "oak_door", count: 1), InvItem(item: "torch", count: 2)])
  for missing in ["", "furnace", "floor", "blocked_lid", "occupied", "partial"]:
    var t: BotTask
    doAssert t.restoreBuilding(supplies, (2,2,2), "pier_workshop", "oak", "cobblestone", "", 2)
    var rows: seq[string]
    for x in 2..8:
      for z in 2..8:
        if missing == "floor" and x == 5 and z == 8: continue
        rows.add $x & ",2," & $z & ",oak_planks"
    for c in t.buildPlan:
      let pos = $(c.dx+2) & "," & $(c.dy+2) & "," & $(c.dz+2) & ","
      if c.item == missing or c.item in ["torch","oak_door"]: continue
      if c.dy == 2 and c.item == "oak_fence" and missing != "partial": continue
      if c.dz == 6 and c.item == "oak_planks" and c.dy < 3: continue
      rows.add pos & c.item
    if missing == "blocked_lid": rows.add "3,4,5,stone"
    if missing == "occupied": rows.add "5,3,8,barrel"
    for tile in t.buildTiles:
      t.reviewReply(supplies, if tile == (0,0,0): rows.join(";") else: "")
    if missing in ["", "partial"]:
      doAssert t.buildPhase == bsPlaceWalk
      doAssert t.blueprint.cells.len == (if missing == "partial": 7 else: 21)
      for c in t.blueprint.cells:
        doAssert c.item in ["oak_door", "oak_fence", "oak_planks", "torch"]
    else:
      doAssert t.finished and not t.ok

block deckSection:
  var t: BotTask
  doAssert t.restoreBuilding(view, (-44,63,-335), "pier_workshop", "oak", "cobblestone", "", 2)
  doAssert (-48,48,-336) in t.buildTiles and (-48,64,-336) in t.buildTiles

block failedLowerCourse:
  var t = start()
  t.buildPhase = bsPlaceBlock
  t.placeRetries = 2
  t.handleBuildReply(view,"interact","""{"ok":false}""")
  doAssert t.buildPhase == bsVerifyBuild and t.placeIdx == 0
  t.survey(Door,"")
  doAssert t.finished and not t.ok and "cobblestone" in t.message

block exactPlacementAndResumedFooting:
  let support = BlueprintCell(dx: 1, dy: -1, item: "dirt")
  doAssert support.matchesBuildCell("grass_block")
  doAssert BlueprintCell(item: "dirt").matchesBuildCell("grass_block") # Phase 10: grass matches dirt at any depth
  doAssert BlueprintCell(item: "torch").matchesBuildCell("wall_torch")
  doAssert not BlueprintCell(item: "cobblestone").matchesBuildCell("air")
  let scaffolds = BotTask(origin: (1, 2, 3), buildPlan: @[BlueprintCell(dx: 1, dy: 1, dz: 2, item: "torch")])
  doAssert not scaffolds.availableScaffoldCell((2, 3, 5))
  doAssert scaffolds.availableScaffoldCell((3, 3, 5))
  var build = BotTask(kind: tkBuild, buildPhase: bsPlaceBlock,
    blueprint: Blueprint(cells: @[BlueprintCell(item: "cobblestone")]))
  build.handleBuildReply(view, "interact", """{"ok":true,"block":"air"}""")
  doAssert build.placeIdx == 0 and build.placeRetries == 1
  build.buildPhase = bsPlaceBlock
  build.handleBuildReply(ActorView(nonOverworld: true), "interact", """{"ok":true,"block":"cobblestone"}""")
  doAssert build.placeIdx == 1

block resumedAdditiveSupplies:
  let origin: BlockPos = (-35, 64, -354)
  let missing = BlueprintCell(item: "cobblestone")
  let support = BlueprintCell(dy: -1, item: "dirt")
  let landing = BlueprintCell(dx: 1, dz: 2, item: "oak_planks")
  let actor = ActorView(inventory: @[InvItem(item: "cobblestone", count: 1)])
  let snapshot = "-35,63,-354,grass_block;-34,64,-352,oak_planks"
  let resumed = BotTask(kind: tkBuild, buildPhase: bsSurveySite, buildAdditive: true,
    origin: origin, buildPlan: @[support, landing, missing],
    blueprint: Blueprint(width: 1, height: 1, depth: 3, cells: @[missing]))
  var ready = resumed
  ready.handleBuildReply(actor, "region", snapshot)
  doAssert not ready.finished and ready.buildPhase == bsPlaceWalk
  doAssert ready.blueprint.cells == @[missing]
  var obstructed = resumed
  obstructed.handleBuildReply(actor, "region", snapshot & ";-35,64,-354,chest")
  doAssert obstructed.finished and "Existing chest at -35,64,-354" in obstructed.message
  doAssert "requests cobblestone" in obstructed.message and "use '.' over existing blocks" in obstructed.message

block authoredFooting:
  let actor = ActorView(inventory: @[InvItem(item: "cobblestone", count: 4)])
  let plan = BotTask(kind: tkBuild, buildingKind: "ascii:lookout",
    buildPhase: bsSurveySite, buildAdditive: true, origin: (-35, 64, -354),
    blueprint: Blueprint(width: 1, height: 1, depth: 1,
      cells: @[BlueprintCell(item: "cobblestone")]))
  for (below, lower, accepted) in [("grass_block", "stone", true),
      ("air", "stone", true), ("air", "air", false), ("water", "stone", false)]:
    var t = plan
    t.handleBuildReply(actor, "region", &"-35,63,-354,{below};-35,62,-354,{lower}")
    if accepted:
      doAssert not t.finished and t.buildPhase == bsPlaceWalk
    else:
      doAssert t.finished and "Need dry, solid footing" in t.message

block anchoredWaterBridgeSpansCleanly:
  # #203: a 5x1 footbridge over water is allowed when two dry bank columns anchor
  # the span; the deck places bank-outward and no underwater foundations are queued.
  let actor = ActorView(inventory: @[InvItem(item: "oak_planks", count: 8)])
  let plan = BotTask(kind: tkBuild, buildingKind: "ascii:arched_footbridge",
    buildPhase: bsSurveySite, buildAdditive: true, origin: (0, 64, 0),
    blueprint: Blueprint(width: 5, height: 3, depth: 1, cells: @[
      BlueprintCell(dx: 0, item: "oak_planks"), BlueprintCell(dx: 1, item: "oak_planks"),
      BlueprintCell(dx: 2, item: "oak_planks"), BlueprintCell(dx: 3, item: "oak_planks"),
      BlueprintCell(dx: 4, item: "oak_planks"),
      BlueprintCell(dx: 1, dy: 1, item: "oak_planks"),
      BlueprintCell(dx: 1, dy: 2, item: "oak_planks")]))
  var t = plan
  t.handleBuildReply(actor, "region",
    "0,63,0,water;1,63,0,water;2,63,0,water;3,63,0,grass_block;4,63,0,grass_block")
  doAssert not t.finished, t.message
  doAssert t.buildPhase == bsPlaceWalk
  var deckDx: seq[int] = @[]
  var lastLayer = -1
  for cell in t.blueprint.cells:
    doAssert cell.dy >= 0, "no underwater foundations expected: dy=" & $cell.dy
    doAssert cell.dy >= lastLayer,
      "arch layers must order dy=0 before dy=1 before dy=2, got dy=" & $cell.dy
    lastLayer = cell.dy
    if cell.dy == 0: deckDx.add cell.dx
  doAssert deckDx.len == 5, "all deck cells must remain: " & $deckDx
  doAssert deckDx[0] in {3, 4} and deckDx[1] in {3, 4} and deckDx[0] != deckDx[1],
    "bank abutments must place first: " & $deckDx
  doAssert deckDx[2] == 2 and deckDx[3] == 1 and deckDx[4] == 0,
    "deck must cantilever outward: " & $deckDx
  # The same span over lava at dx=1 must still be rejected outright.
  var lavaTask = plan
  lavaTask.handleBuildReply(actor, "region",
    "0,63,0,water;1,63,0,lava;2,63,0,water;3,63,0,grass_block;4,63,0,grass_block")
  doAssert lavaTask.finished and "Need dry, solid footing" in lavaTask.message

block outdoorFixtureApproach:
  let cells = @[BlueprintCell(item: "cobblestone"), BlueprintCell(dy: 1, item: "oak_fence"),
    BlueprintCell(dy: 2, item: "torch")]
  let actor = ActorView(onGround: true, x: 3.5, y: 64, z: 1.5,
    inventory: @[InvItem(item: "cobblestone", count: 3), InvItem(item: "oak_fence", count: 1),
      InvItem(item: "torch", count: 1)])
  var t = BotTask(kind: tkBuild, buildingKind: "ascii:lamp_post",
    buildPhase: bsSurveySite, buildAdditive: true, origin: (1, 64, 1),
    blueprint: Blueprint(width: 1, height: 3, depth: 1, cells: cells))
  t.handleBuildReply(actor, "region", "1,63,1,grass_block;1,63,0,grass_block")
  doAssert not t.finished and t.blueprint.cells == cells
  t.beginReview()
  for tile in t.buildTiles:
    t.reviewReply(actor, if tile == (0,64,0):
      "1,64,1,cobblestone;1,65,1,oak_fence;1,66,1,torch;1,64,0,oak_planks" else: "")
  doAssert not t.finished and t.nav.targetX == 1.5 and t.nav.targetZ == 1.5
  t.stepEntry(actor, input, q)
  doAssert t.finished and t.ok, t.message

block authoredTorchMustHaveSupport:
  let light = BlueprintCell(dx: 2, dy: 1, dz: 2, item: "torch")
  let post = BlueprintCell(dx: 2, dz: 2, item: "amethyst_block")
  let site = "3,64,-341,grass_block"
  let actor = ActorView(inventory: @[InvItem(item: "amethyst_block", count: 1),
    InvItem(item: "torch", count: 1)])
  let plan = BotTask(kind: tkBuild, buildingKind: "ascii:crystal_herb_garden",
    buildPhase: bsSurveySite, buildAdditive: true, origin: (1, 65, -343),
    blueprint: Blueprint(width: 5, height: 4, depth: 5, cells: @[light]))
  var floating = plan
  floating.handleBuildReply(actor, "region", site)
  doAssert floating.finished and "Torch at 3,66,-341 needs a block" in floating.message
  var grounded = plan
  grounded.blueprint.cells.add post
  grounded.handleBuildReply(actor, "region", site)
  doAssert not grounded.finished and grounded.buildPhase == bsPlaceWalk

block authoredOpeningNextToPortal:
  let design = parseAsciiBlueprint("snow_shelter", {'C': "cobblestone", 'S': "spruce_planks"}.toTable,
    @["CCC\nCCC\nCCC", "C.S\nC..\nC.C", "C.S\nC..\nC.C", "SSS\nSSS\nSSS"])
  doAssert design.ok
  var t = BotTask(kind: tkBuild, buildingKind: design.bp.name,
    buildPhase: bsCheckSiteReach, buildAdditive: true, deadlineTick: 100,
    origin: (-15, 71, 25), blueprint: design.bp)
  let site = "-14,70,23,cobblestone;-14,71,23,cobblestone;-14,73,23,obsidian;" &
    "-14,71,24,cobblestone;-14,70,28,grass_block;-14,70,29,grass_block"
  let actor = ActorView(x: -13.5, y: 71, z: 29.5, onGround: true)
  t.handleBuildReply(actor, "region", site)
  doAssert not t.finished and t.buildFacing == 2
  t.stepBuild(actor, input, q, initTable[string, int32]())
  doAssert q.isSome and q.get().kind == "path"
  let route = parseJson(q.get().payload)
  doAssert route["z"].getFloat == 29.5
  t.buildFacing = 0 # Interrupted builds can have the old blocked approach saved.
  t.beginReview()
  var finishedCells = site
  for cell in design.bp.cells:
    finishedCells.add &";{cell.dx-15},{cell.dy+71},{cell.dz+25},{cell.item}"
  for tile in t.buildTiles:
    t.reviewReply(actor, if tile == (-16,64,16): finishedCells else: "")
  doAssert not t.finished and t.buildFacing == 2 and t.nav.targetZ == 29.5
  t.stepEntry(actor, input, q)
  doAssert t.finished and t.ok, t.message

block alternateAuthoredEntrance:
  let design = parseAsciiBlueprint("workshop", {'C': "cobblestone"}.toTable,
    @["CCC\nCCC\nCCC", "C.C\nC.C\nC.C", "C.C\nC.C\nC.C", "CCC\nCCC\nCCC"])
  doAssert design.ok
  var t = BotTask(kind: tkBuild, buildingKind: design.bp.name, buildAdditive: true,
    origin: (-15,71,25), blueprint: design.bp)
  for z in [23,24,28,29]: t.siteBlocks[(-14,70,z)] = "grass_block"
  doAssert t.tryOpenApproach() and t.nav.targetZ == 23.5
  doAssert t.tryOpenApproach() and t.nav.targetZ == 29.5
  doAssert not t.tryOpenApproach()

block portalExit:
  var frame: seq[string]
  let portal = netherPortalBlueprint()
  for c in portal.cells:
    frame.add [$c.dx,$c.dy,$c.dz,c.item].join(",")
  for lit in [0,5,6]:
    var task: BotTask
    doAssert task.restoreBuilding(ActorView(), (0,0,0), portal.name, "spruce", "cobblestone", "", 0)
    var rows = frame
    for i in 0..<lit: rows.add [$(1+i div 3),$(2+i mod 3),"1","nether_portal"].join(",")
    for tile in task.buildTiles:
      task.reviewReply(ActorView(),if tile == (0,0,0): rows.join(";") else: "")
    if lit == 6: doAssert task.buildPhase == bsExitBuilding and not task.finished
    else: doAssert task.finished and not task.ok and "Portal inactive" in task.message

block wallOverStream:
  var
    t: BotTask
    actor = ActorView(inventory: @[InvItem(item:"cobblestone",count:100),
      InvItem(item:"stone_bricks",count:80), InvItem(item:"oak_door",count:1),
      InvItem(item:"torch",count:8)])
    rows: seq[string]
  for x in 0..8:
    for z in 0..2:
      let depth = if x == 4: 4 elif x == 1 and z == 2: 2 else: 1
      for y in [-depth,-depth-1]:
        rows.add [$x,$y,$z,"stone"].join(",")
  rows.add "4,-3,1,water"
  rows.add "1,-1,2,torch"
  t.startBuild(actor,"perimeter_wall",some(0),some(0),some(0),"")
  let before = materialCounts(t.blueprint)["cobblestone"]
  t.stepBuild(actor,input,q,initTable[string,int32]())
  doAssert q.get().kind == "region" and ",-11," in q.get().payload
  t.handleBuildReply(actor,"region",rows.join(";"))
  t.handleBuildReply(actor,"craftIngredients","""{"ok":true,"chests":[]}""")
  doAssert materialCounts(t.blueprint)["cobblestone"] == before + 10
  doAssert t.blueprint.cells[0].dy == -3 and t.buildPhase == bsSurveySite
  t.handleBuildReply(actor,"region",rows.join(";") & ";4,-1,1,ladder")
  doAssert t.finished and not t.ok and "ladder" in t.message

block lakeBelowSurvey:
  var t: BotTask
  let actor = ActorView(y:71)
  t.startBuild(actor,"large_house",none(int),none(int),none(int),"")
  for x in [-1,1]:
    for z in [-1,1]:
      t.handleBuildReply(actor,"region",[$x,"70",$z,"stone"].join(","))
  doAssert t.finished and not t.ok and "flat, clear spot" in t.message

block allAirQuadrantSurvey:
  # An all-air tile over a valley/lake must not abort bsPickSite as a missing survey,
  # while an unloaded chunk error must still stop honestly.
  var t: BotTask
  let actor = ActorView(y:71)
  t.startBuild(actor,"pasture",none(int),none(int),none(int),"")
  t.handleBuildReply(actor,"region","-1,70,-1,stone")
  t.handleBuildReply(actor,"region","1,70,-1,stone")
  t.handleBuildReply(actor,"region","-1,70,1,stone")
  t.handleBuildReply(actor,"region","")
  doAssert t.finished and not t.ok and "flat, clear spot" in t.message
  var errTask: BotTask
  errTask.startBuild(actor,"pasture",none(int),none(int),none(int),"")
  errTask.handleBuildReply(actor,"region","error: chunk unavailable")
  doAssert errTask.finished and not errTask.ok and "Missing footprint survey" in errTask.message

block snowLayerRetriesRepair:
  # Replaceable snow/grass on a foundation or floor cell must schedule a repair pass
  # instead of aborting the entire build with "found snow. Left it intact."
  var t = BotTask(kind: tkBuild, buildingKind: "large_house", origin: (0, 71, 0),
    buildPlan: @[BlueprintCell(dx: 0, dy: -1, dz: 0, item: "cobblestone")],
    blueprint: Blueprint(width: 1, height: 1, depth: 1,
      cells: @[BlueprintCell(dx: 0, dy: -1, dz: 0, item: "cobblestone")]))
  let carrier = ActorView(inventory: @[InvItem(item: "cobblestone", count: 8)])
  t.beginReview()
  t.reviewReply(carrier, "0,70,0,snow")
  doAssert not t.finished and t.buildPhase == bsPlaceWalk and t.blueprint.cells.len == 1
  # A solid unexpected block must still stop honestly and leave it intact.
  var solidTask = BotTask(kind: tkBuild, buildingKind: "large_house", origin: (0, 71, 0),
    buildPlan: @[BlueprintCell(dx: 0, dy: -1, dz: 0, item: "cobblestone")],
    blueprint: Blueprint(width: 1, height: 1, depth: 1,
      cells: @[BlueprintCell(dx: 0, dy: -1, dz: 0, item: "cobblestone")]))
  solidTask.beginReview()
  solidTask.reviewReply(carrier, "0,70,0,stone_bricks")
  doAssert solidTask.finished and not solidTask.ok and "Left it intact" in solidTask.message

block siteReachabilityRejectsUnreachable:
  # Failing to reach an anchor across a wall/lake must abort before bsPickSite.
  let actor = ActorView(x: 0.5, y: 71.0, z: 10.5, tick: 10)
  var approachTask: BotTask
  approachTask.startBuildNear(actor, "large_house", 0, 71, -22, "")
  doAssert approachTask.buildPhase == bsApproachAnchor
  approachTask.nav.failed = true
  approachTask.stepBuild(actor, input, q, initTable[string, int32]())
  doAssert approachTask.finished and not approachTask.ok
  doAssert "Couldn't reach build site for large_house around 0,71,-22" in approachTask.message

  # Unreachable candidate footprint must abort at bsCheckSiteReach before pulling supplies.
  var reachTask: BotTask
  reachTask.startBuildNear(actor, "large_house", 0, 71, -22, "")
  reachTask.buildPhase = bsCheckSiteReach
  reachTask.origin = (-8, 71, -35)
  reachTask.stepBuild(actor, input, q, initTable[string, int32]())
  doAssert q.isSome and q.get().kind == "path"
  reachTask.handleBuildReply(actor, "path", """{"ok":true,"reached":false,"error":"blocked"}""")
  doAssert reachTask.finished and not reachTask.ok
  doAssert "around 0,71,-22" in reachTask.message

  # Reachable candidate footprint proceeds cleanly to bsCheckChests.
  var okReachTask: BotTask
  okReachTask.startBuildNear(actor, "large_house", 0, 71, 42, "")
  okReachTask.buildPhase = bsCheckSiteReach
  okReachTask.origin = (-4, 71, 38)
  okReachTask.handleBuildReply(actor, "path", """{"ok":true,"reached":true,"nodes":[]}""")
  doAssert not okReachTask.finished and okReachTask.buildPhase == bsCheckChests

block pastureFoundationPerimeterAndChestPull:
  # Pasture only needs dy=-1 foundations under its perimeter fence (not interior natural grass),
  # and bsSurveySite must pull missing dirt/cobblestone filler from scanned shared chests.
  let actor = ActorView(tick: 100, inventory: @[
    InvItem(item: "spruce_fence", count: 32),
    InvItem(item: "spruce_fence_gate", count: 1),
    InvItem(item: "torch", count: 4),
    InvItem(item: "dirt", count: 4)
  ])
  var t = BotTask(
    kind: tkBuild, buildingKind: "pasture", origin: (0, 71, 0), woodPrefix: "spruce",
    blueprint: pastureBlueprint("spruce"), buildPhase: bsSurveySite,
    chests: @[ChestInfo(pos: (10, 71, 10), items: {"dirt": 64}.toTable)]
  )
  # Sloped site: half of the 9x9 pasture has ground at Y=70, half at Y=69 (snow at Y=70).
  var rows: seq[string]
  for dx in 0..8:
    for dz in 0..4:
      rows.add &"{dx},70,{dz},grass_block"
    for dz in 5..8:
      rows.add &"{dx},70,{dz},snow"
  t.handleBuildReply(actor, "region", rows.join(";"))
  # Perimeter on dz in 5..8 has 15 cells (not 36 interior+edge cells); bot carries 4, so withdraws 11 dirt.
  doAssert not t.finished and t.buildPhase == bsWalkChest
  doAssert t.withdrawQueue.len == 1 and t.withdrawQueue[0].item == "dirt" and t.withdrawQueue[0].count == 11

block stockedBlueprintThenHarvest:
  let builder = ActorView(x:0.5, y:71, z:0.5,
    inventory: @[InvItem(item:"spruce_log",count:4)])
  let name = "ascii:torch_nook"
  var build = BotTask(kind:tkBuild, buildingKind:name, buildPhase:bsCheckChests,
                      woodPrefix:"spruce", blueprint:Blueprint(name:name))
  for x in 0..6: build.blueprint.cells.add BlueprintCell(dx:x,item:"oak_log")
  let stock = """{"ok":true,"chests":[{"x":2,"y":71,"z":0,"items":{"oak_log":3}}]}"""
  build.handleBuildReply(builder, "craftIngredients", stock)
  doAssert build.buildPhase == bsWalkChest and build.withdrawQueue[0].count == 3
  build.buildPhase = bsWithdraw
  build.handleBuildReply(builder, "interact", """{"ok":false,"moved":0}""")
  doAssert build.buildPhase == bsCheckChests
  build.handleBuildReply(builder, "craftIngredients", stock)
  doAssert build.buildPhase == bsGatherWood and build.species == "oak_log" and build.logsWanted == 7

block farBuildHopReturn:
  # After bsGatherWood leaves the bot >32 blocks away from the build site, bsPlaceWalk must
  # schedule a bounded 26-block intermediate hop instead of failing A* on a 100-block jump.
  var t = BotTask(
    kind: tkBuild, buildingKind: "pasture", origin: (-28, 71, 45), deadlineTick: 5000,
    blueprint: pastureBlueprint("spruce"), buildPhase: bsPlaceWalk
  )
  let farActor = ActorView(x: -120.5, y: 71.0, z: 45.5, tick: 100,
    inventory: @[InvItem(item: "spruce_fence", count: 32), InvItem(item: "spruce_fence_gate", count: 1)])
  t.stepBuild(farActor, input, q, initTable[string, int32]())
  doAssert not t.finished and t.buildPhase == bsPlaceWalk
  doAssert dist2(farActor.x, farActor.z, t.nav.targetX, t.nav.targetZ) <= 27.0
  doAssert t.nav.targetX > farActor.x + 20.0

block pastureFenceGateVerification:
  # Pasture verification must treat *_fence_gate as the entry point, use setGate open/close,
  # skip lintel inspection, and finish cleanly after light verification without needing a paved street.
  var t = BotTask(
    kind: tkBuild, buildingKind: "pasture", origin: (-28, 71, 45), buildFacing: 0,
    woodPrefix: "spruce", deadlineTick: 5000, blueprint: pastureBlueprint("spruce"),
    buildHome: some((0, 71, 10))
  )
  # Standing inside the pasture footprint when placing the fence gate must trigger mustStepOut instead of placing.
  t.buildPhase = bsPlaceWalk
  for idx, c in t.blueprint.cells:
    if c.item == "spruce_fence_gate":
      t.placeIdx = idx
      break
  let insideActor = ActorView(x: -24.5, y: 71.0, z: 46.5, tick: 100,
    inventory: @[InvItem(item: "spruce_fence", count: 32), InvItem(item: "spruce_fence_gate", count: 1)])
  q = none(BotQueryReq)
  t.stepBuild(insideActor, input, q, initTable[string, int32]())
  doAssert t.buildPhase == bsPlaceWalk
  # Verify beginReview picks up spruce_fence_gate as entryDoor and uses setGate.
  t.beginReview()
  doAssert t.entryDoor.item == "spruce_fence_gate"
  t.buildPhase = bsOpenEntry
  let openReq = t.entryQuery()
  doAssert openReq.kind == "interact" and "\"setGate\"" in openReq.payload and "\"open\":true" in openReq.payload
  t.entryReply("""{"ok":true}""")
  doAssert t.buildPhase == bsExitBuilding and t.entryLeg == 1
  t.buildPhase = bsCloseEntry
  let closeReq = t.entryQuery()
  doAssert closeReq.kind == "interact" and "\"setGate\"" in closeReq.payload and "\"open\":false" in closeReq.payload
  t.entryReply("""{"ok":true}""")
  doAssert t.buildPhase == bsReadEntry
  t.entryReply("""{"ok":true,"block":"spruce_fence_gate","open":false,"facing":"north"}""")
  doAssert t.buildPhase == bsReadLight
  t.entryReply("-24,71,46,8")
  doAssert t.finished and t.ok

block furnaceMandatoryAndResumeSupplies:
  # 1. A large_house requiring a furnace must NOT start placing blocks when neither a furnace nor
  #    8 spare cobblestone are available (prevents 76-block abandoned shells missing a furnace).
  var noFurnace = BotTask(
    kind: tkBuild, buildingKind: "large_house", origin: (2, 70, 40), woodPrefix: "spruce",
    blueprint: resolveBlueprint("large_house", "spruce"), buildPhase: bsCheckChests
  )
  noFurnace.handleBuildReply(
    ActorView(x: 0, y: 71, z: 10, inventory: @[InvItem(item: "spruce_planks", count: 256)]),
    "craftIngredients", """{"ok":true,"chests":[]}"""
  )
  doAssert noFurnace.finished and not noFurnace.ok and "furnace" in noFurnace.message

  # 2. Chests within 96 blocks of build origin or home stay visible even when actor returns from a forest >64 blocks away.
  var forestReturn = BotTask(
    kind: tkBuild, buildingKind: "large_house", origin: (2, 70, 40), buildHome: some((0, 71, 10)),
    woodPrefix: "spruce", blueprint: resolveBlueprint("large_house", "spruce"), buildPhase: bsCheckChests
  )
  forestReturn.handleBuildReply(
    ActorView(x: -62, y: 71, z: 68, inventory: @[
      InvItem(item: "spruce_planks", count: 256), InvItem(item: "spruce_log", count: 24),
      InvItem(item: "torch", count: 8)
    ]),
    "craftIngredients", """{"ok":true,"chests":[{"x":-11,"y":71,"z":5,"items":{"cobblestone":64}}]}"""
  )
  doAssert not forestReturn.finished and forestReturn.withdrawQueue.len > 0
  doAssert forestReturn.withdrawQueue[0].item == "cobblestone" and forestReturn.withdrawQueue[0].count >= 8

  # 3. Resuming an unfinished partial shell with empty inventory transitions to bsCheckChests for ONLY missing cells.
  var res = BotTask(
    kind: tkBuild, buildingKind: "large_house", origin: (2, 70, 40), woodPrefix: "spruce",
    blueprint: resolveBlueprint("large_house", "spruce"), needsResumeSupplies: true
  )
  res.beginReview()
  # Simulate floor + 1st wall placed, furnace & upper cells missing.
  var rows: seq[string]
  for cell in res.buildPlan:
    if cell.dy == 0:
      let p: BlockPos = (res.origin.x + cell.dx, res.origin.y + cell.dy, res.origin.z + cell.dz)
      rows.add &"{p.x},{p.y},{p.z},{cell.item}"
  while res.buildPhase == bsVerifyBuild and not res.finished:
    let tile = res.buildTiles[res.siteTileIdx]
    var tileRows: seq[string]
    for r in rows:
      let ps = r.split(',')
      let x = parseInt(ps[0]); let y = parseInt(ps[1]); let z = parseInt(ps[2])
      if x in tile.x..tile.x+15 and y in tile.y..tile.y+15 and z in tile.z..tile.z+15:
        tileRows.add r
    res.reviewReply(ActorView(tick: 200), tileRows.join(";"))
  doAssert not res.finished and not res.needsResumeSupplies and res.buildPhase == bsCheckChests
  doAssert res.blueprint.cells.len > 0 and res.blueprint.cells.len < res.buildPlan.len

block staleZeroBlockPlanCleared:
  # Untouched natural ground with 0 matched blocks and 0 placed blocks flags buildVerifyPasses < 0
  # so builder.nim clears any stale 0-block UnfinishedBuild entry (e.g. Snowhaven chicken_coop/-19,70,42).
  var stale = BotTask(
    kind: tkBuild, buildingKind: "chicken_coop", origin: (-19, 70, 42), woodPrefix: "spruce",
    blueprint: resolveBlueprint("chicken_coop", "spruce")
  )
  stale.beginReview()
  while stale.buildPhase == bsVerifyBuild and not stale.finished:
    let tile = stale.buildTiles[stale.siteTileIdx]
    var tileRows: seq[string]
    if -19 in tile.x..tile.x+15 and 70 in tile.y..tile.y+15 and 42 in tile.z..tile.z+15:
      tileRows.add "-19,70,42,dirt"
    stale.reviewReply(ActorView(tick: 210), tileRows.join(";"))
  doAssert stale.finished and not stale.ok and stale.buildVerifyPasses < 0

block fortressWallInteriorEntry:
  # South-facing fortress_wall (-28,70,54) has outward overhang at Z=56 and interior apron at Z=54.
  # Settlement street verification (bsStreet) and gate crossing legs must start/end on the interior side (-1).
  var wall = BotTask(
    kind: tkBuild, buildingKind: "fortress_wall", origin: (-28, 70, 54), buildFacing: 2,
    woodPrefix: "spruce", buildHome: some((-10, 71, 36)),
    blueprint: rotateBlueprint(fortressWallBlueprint("spruce"), 2),
    entryDoor: BlueprintCell(dx: 4, dy: 1, dz: 1, item: "spruce_door", facing: "south"),
    buildPhase: bsStreet
  )
  doAssert wall.approachSide() == -1
  let req = wall.entryQuery()
  doAssert req.kind == "path"
  let doc = parseJson(req.payload)
  doAssert abs(doc["x"].getFloat() - (-23.5)) < 0.01 and doc["targetY"].getInt() == 71 and
    abs(doc["z"].getFloat() - 54.5) < 0.01
  # Regular house still uses exterior side (+1).
  var house = BotTask(kind: tkBuild, buildingKind: "house")
  doAssert house.approachSide() == 1
  # Outer perimeter fortress_wall (>56 Manhattan blocks from home, past Queries.java's 64-step cap)
  # completes cleanly after passing door, lintel, and light checks, while inner fortress_wall still runs bsStreet.
  var outerWall = BotTask(
    kind: tkBuild, buildingKind: "fortress_wall", origin: (-28, 70, 54), buildFacing: 2,
    buildHome: some((0, 71, 10)),
    blueprint: rotateBlueprint(fortressWallBlueprint("spruce"), 2),
    entryDoor: BlueprintCell(dx: 4, dy: 1, dz: 1, item: "spruce_door", facing: "south"),
    buildPhase: bsReadLight
  )
  outerWall.entryReply("-24,71,54,10")
  doAssert outerWall.finished and outerWall.ok
  var innerWall = BotTask(
    kind: tkBuild, buildingKind: "fortress_wall", origin: (-10, 70, 20), buildFacing: 2,
    buildHome: some((0, 71, 10)),
    blueprint: rotateBlueprint(fortressWallBlueprint("spruce"), 2),
    entryDoor: BlueprintCell(dx: 4, dy: 1, dz: 1, item: "spruce_door", facing: "south"),
    buildPhase: bsReadLight
  )
  innerWall.entryReply("-6,71,20,10")
  doAssert not innerWall.finished and innerWall.buildPhase == bsStreet

block deepslateWallAdaptation:
  # When shared chests hold abundant cobbled_deepslate but lack cobblestone/stone_bricks,
  # fortress_wall adapts cleanly to cobbled_deepslate and queues withdrawals without aborting (#113).
  var wall = BotTask(
    kind: tkBuild, buildingKind: "fortress_wall", origin: (-31, 72, 46), buildFacing: 3,
    woodPrefix: "spruce", blueprint: rotateBlueprint(fortressWallBlueprint("spruce"), 3),
    chests: @[ChestInfo(pos: (-13, 71, 5), items: {"cobbled_deepslate": 256, "spruce_door": 1, "torch": 8}.toTable)]
  )
  let actor = ActorView(inventory: @[InvItem(item: "cobblestone", count: 28, slot: 0)])
  var site: Table[BlockPos, string]
  for x in -31.. -29:
    for z in 46..54:
      site[(x, 71, z)] = "grass_block"
      site[(x, 70, z)] = "dirt"
  wall.siteBlocks = site
  wall.planSupplies(actor)
  doAssert not wall.finished
  let mat = materialCounts(wall.blueprint)
  doAssert mat.getOrDefault("cobblestone") == 0 and mat.getOrDefault("stone_bricks") == 0 and
    mat.getOrDefault("cobbled_deepslate") >= 60
  doAssert wall.withdrawQueue.len > 0
  # Verify bsSurveySite footing comparison accepts adapted cobbled_deepslate footers cleanly (#113).
  wall.buildPhase = bsSurveySite
  var siteRows: seq[string]
  for x in -31.. -29:
    for z in 46..54:
      let d = if z >= 52: 2 else: 1
      siteRows.add &"{x},{72 - d},{z},grass_block"
      siteRows.add &"{x},{71 - d},{z},dirt"
  wall.blueprint = rotateBlueprint(fortressWallBlueprint("spruce"), 3)
  wall.siteBlocks.clear()
  for x in -31.. -29:
    for z in 46..54:
      let d = if z >= 52: 2 else: 1
      wall.siteBlocks[(x, 72 - d, z)] = "grass_block"
      wall.siteBlocks[(x, 71 - d, z)] = "dirt"
  wall.chests = @[ChestInfo(pos: (-13, 71, 5), items: {"cobbled_deepslate": 256, "spruce_door": 1, "torch": 8}.toTable)]
  wall.planSupplies(actor)
  wall.buildPhase = bsSurveySite
  let carried = ActorView(inventory: @[
    InvItem(item: "cobbled_deepslate", count: 128, slot: 0),
    InvItem(item: "spruce_door", count: 1, slot: 1),
    InvItem(item: "torch", count: 8, slot: 2)])
  wall.handleBuildReply(carried, "region", siteRows.join(";"))
  doAssert not wall.finished and wall.buildPhase in {bsCheckSiteReach, bsPlaceWalk},
    "phase=" & $wall.buildPhase & " msg=" & wall.message

block groundTorchClearOnResumeAndAim:
  # Resuming a wall build over a standing ground torch at dy <= 0 clears it via bsClearWalk/bsClearMine
  # aiming at y + 0.25 instead of aborting with "found torch. Left it intact."
  var t = BotTask(kind: tkBuild, buildingKind: "fortress_wall", origin: (-31, 72, 46),
    deadlineTick: 5000,
    buildPlan: @[BlueprintCell(dx: 0, dy: -1, dz: 6, item: "cobbled_deepslate")],
    blueprint: Blueprint(width: 3, height: 5, depth: 9,
      cells: @[BlueprintCell(dx: 0, dy: -1, dz: 6, item: "cobbled_deepslate")]))
  let carrier = ActorView(x: -29.5, y: 72.0, z: 52.5,
    inventory: @[InvItem(item: "cobbled_deepslate", count: 8)])
  t.beginReview()
  t.reviewReply(carrier, "-31,71,52,torch")
  doAssert not t.finished and t.buildPhase == bsClearWalk and t.clearCells == @[(-31, 71, 52)]
  # In bsClearMine, standing torch in siteBlocks must aim at y + 0.25 right away.
  t.buildPhase = bsClearMine
  var aim, expected: ActorInput
  var q: Option[BotQueryReq]
  t.stepBuild(carrier, aim, q, initTable[string, int32]())
  carrier.aimAt(-30.5, 71.25, 52.5, expected)
  doAssert abs(aim.pitch - expected.pitch) < 0.01 and abs(aim.yaw - expected.yaw) < 0.01
  # Once ray lands on the queued ground torch (c.y <= origin.y), bsClearMine must mine it, not abort as Protected.
  var hitting = carrier
  hitting.hasLook = true
  hitting.look = (-31, 71, 52)
  hitting.lookBlock = "torch"
  aim = ActorInput()
  t.stepBuild(hitting, aim, q, initTable[string, int32]())
  doAssert not t.finished and aim.mine, "msg=" & t.message

block additiveBuildAllowsReplaceableFoliage:
  # Hanging vines and glow_lichen are vanilla replaceable blocks (canBeReplaced),
  # so an additive ASCII build must place through them instead of aborting (#157).
  let origin: BlockPos = (-6, 65, -328)
  let cell = BlueprintCell(item: "cobblestone")
  for hanging in ["vine", "glow_lichen"]:
    var t = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
      blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[cell]))
    var existing = initTable[BlockPos, string]()
    existing[origin] = hanging
    t.planClearance(existing, @[cell])
    doAssert not t.finished, &"{hanging} should be replaceable in an additive build"
  var solid = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[cell]))
  var blocks = initTable[BlockPos, string]()
  blocks[origin] = "oak_planks"
  solid.planClearance(blocks, @[cell])
  doAssert solid.finished and not solid.ok and "Existing oak_planks" in solid.message

block groundOriginHintInAdditiveClearance:
  # #204: an additive build whose dy=0 cell hits ground terrain hints to build on top;
  # non-ground blocks and dy>=1 cells keep the plain clearance message.
  let origin: BlockPos = (5, 63, -34)
  let cell = BlueprintCell(item: "cobblestone")
  var t = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[cell]))
  var gravel = initTable[BlockPos, string]()
  gravel[origin] = "gravel"
  t.planClearance(gravel, @[cell])
  doAssert t.finished and not t.ok and "try y=64 to build on top of terrain" in t.message,
    "msg=" & t.message
  var planks = initTable[BlockPos, string]()
  planks[origin] = "oak_planks"
  var t2 = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[cell]))
  t2.planClearance(planks, @[cell])
  doAssert "inside the ground" notin t2.message, "msg=" & t2.message
  var t3 = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    blueprint: Blueprint(width: 1, height: 1, depth: 1,
      cells: @[BlueprintCell(dx: 0, dy: 1, dz: 0, item: "cobblestone")]))
  var above = initTable[BlockPos, string]()
  above[(5, 64, -34)] = "gravel"
  t3.planClearance(above, t3.blueprint.cells)
  doAssert "inside the ground" notin t3.message, "msg=" & t3.message

block floatingLanternStopsBuild:
  # #194: a dy>=1 lantern with air above and below and no supporting plan cell must
  # clear the stale unfinished_build row (buildVerifyPasses = -1) and stop cleanly.
  var t = BotTask(kind: tkBuild, buildingKind: "ascii:lamp", origin: (0, 64, 0),
    blueprint: Blueprint(width: 1, height: 2, depth: 1,
      cells: @[BlueprintCell(dx: 0, dy: 1, dz: 0, item: "lantern")]))
  t.beginReview()
  t.reviewReply(ActorView(tick: 10), "0,65,0,air")
  doAssert t.finished and not t.ok
  doAssert t.buildVerifyPasses == -1
  doAssert "Cannot place floating lantern at 0,65,0" in t.message

block additiveBuildReusesMatchingFloorCells:
  # #197: an additive design whose dy=0 cells already match existing blocks keeps them
  # in buildPlan (placement skips them) while the blueprint carries only the new cells.
  const origin: BlockPos = (0, 64, 0)
  let survey = "0,64,0,cobblestone;0,63,0,stone"
  let view = ActorView(inventory: @[InvItem(item: "oak_fence", count: 1)])
  var task = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    buildingKind: "custom",
    blueprint: Blueprint(width: 1, height: 2, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 0, dz: 0, item: "cobblestone"),
      BlueprintCell(dx: 0, dy: 1, dz: 0, item: "oak_fence")]))
  task.prepareBuildSite(view, "region", survey)
  doAssert not task.finished, task.message
  doAssert task.buildPlan.len == 2
  doAssert task.blueprint.cells.len == 1
  doAssert task.blueprint.cells[0].item == "oak_fence" and task.blueprint.cells[0].dy == 1
  # A dy=0 mismatch against a solid existing block still aborts the build.
  var mismatch = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    buildingKind: "custom",
    blueprint: Blueprint(width: 1, height: 2, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 0, dz: 0, item: "oak_planks"),
      BlueprintCell(dx: 0, dy: 1, dz: 0, item: "oak_fence")]))
  mismatch.prepareBuildSite(view, "region", survey)
  doAssert mismatch.finished and not mismatch.ok and "Existing cobblestone" in mismatch.message
  # An all-matching single-cell design has nothing left to place.
  var allMatch = BotTask(kind: tkBuild, buildAdditive: true, origin: origin,
    buildingKind: "custom",
    blueprint: Blueprint(width: 1, height: 1, depth: 1, cells: @[
      BlueprintCell(dx: 0, dy: 0, dz: 0, item: "cobblestone")]))
  allMatch.prepareBuildSite(view, "region", survey)
  doAssert allMatch.finished and not allMatch.ok and
    "already matches existing blocks" in allMatch.message
