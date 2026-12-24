## Inventory and terrain regression for a supported entrance below an exact-stock blueprint.

import
  std/[sequtils, strformat, strutils, tables],
  bot/[build_preflight, build_supplies, door_landings, types]

const origin: BlockPos = (0, 70, 0)
const top: BlockPos = (1, 70, -1)

proc entryTask(): BotTask =
  ## Give the ordinary preflight a north doorway and an exact floor bill.
  BotTask(kind: tkBuild, buildPhase: bsSurveySite, origin: origin, woodPrefix: "oak",
    buildingKind: "custom", blueprint: Blueprint(width: 3, depth: 3, height: 4, cells: @[
      BlueprintCell(dx: 1, item: "oak_planks"),
      BlueprintCell(dx: 1, dy: 1, item: "oak_door", facing: "north")
    ]))

proc region(blocks: Table[BlockPos, string]): string =
  ## Encode the sparse terrain in the host region format.
  var rows: seq[string]
  for p, blockName in blocks: rows.add &"{p.x},{p.y},{p.z},{blockName}"
  rows.join(";")

let exactPack = ActorView(inventory: @[InvItem(item: "oak_planks", count: 1),
  InvItem(item: "oak_door", count: 1)])
var floor = { (1, 69, 0): "dirt" }.toTable
for x in 0..2:
  for z in -3.. -1:
    floor[(x,69,z)] = "grass_block"

block withdrawBeforeAnyPlacements:
  var
    task = entryTask()
    ground = floor
    loaded = exactPack
    shelf = ChestInfo(pos: (2, 70, 3))
  shelf.items["cobblestone"] = 1
  task.buildAdditive = true
  task.chests.add shelf
  ground[(1, 70, -1)] = "grass"
  ground[(1, 71, -1)] = "spruce_leaves"
  task.prepareBuildSite(exactPack, "region", ground.region)
  doAssert task.buildPhase == bsCheckChests and task.landingSupply == ("cobblestone", 1)
  doAssert task.placedCount == 0 and task.blueprint.cells.len == 2
  task.planSupplies(exactPack)
  doAssert task.buildPhase == bsWalkChest and task.withdrawQueue == @[(shelf.pos, "cobblestone", 1)]
  loaded.inventory.add InvItem(item: "cobblestone", count: 1)
  task.prepareBuildSite(loaded, "region", ground.region)
  doAssert not task.finished and task.buildPhase == bsClearWalk
  doAssert top in task.clearCells and (1, 71, -1) in task.clearCells
  doAssert task.blueprint.cells.len == 3 and task.blueprint.cells[0].item == "cobblestone"

block gatherForLandingAfterBlueprintSupply:
  var task = entryTask()
  task.buildTriedWood = true
  task.prepareBuildSite(exactPack, "region", floor.region)
  doAssert task.buildPhase == bsCheckChests and task.landingSupply == ("oak_planks", 1)
  task.planSupplies(exactPack)
  doAssert task.buildPhase == bsGatherWood and task.species == "oak_log"

block supportedApronAndPreservedApproaches:
  let task = entryTask()
  var ground = floor
  ground.del((1,69,-1))
  ground[(1,68,-1)] = "dirt"
  ground.del((0,69,-2))
  ground[(0,67,-2)] = "stone"
  ground[(2,69,-1)] = "dirt_path"
  ground[(2,70,-1)] = "rail"
  ground[(0,69,-1)] = "stone_slab"
  ground[(2,70,-3)] = "stone_brick_stairs"
  let apron = task.planDoorLanding(ground)
  doAssert apron.issue == "" and apron.columns.len == 9
  doAssert apron.fill == @[(1,69,-1), top, (0,68,-2), (0,69,-2)]
  for p in apron.fill: ground[p] = "cobblestone"
  doAssert landingIssue(apron.columns, ground) == ""
  ground.del((0,67,-2))
  doAssert "Unsupported" in landingIssue(apron.columns, ground)
  ground.del((0,69,-2))
  doAssert "Missing" in landingIssue(apron.columns, ground)
  ground.del((0,68,-2))
  doAssert "No solid support" in task.planDoorLanding(ground).issue

block connectorDoesNotCoverPlayerPath:
  var reserved = entryTask()
  reserved.roadConnector = @[top, (1, 70, -2)]
  var loaded = exactPack
  loaded.inventory.add InvItem(item: "cobblestone", count: 2)
  var ground = floor
  ground[(1, 69, -2)] = "dirt_path"
  reserved.prepareBuildSite(loaded, "region", ground.region)
  doAssert reserved.blueprint.cells.countIt(it.dz == -1 and it.dy == 0) == 1
  doAssert reserved.blueprint.cells.countIt(it.dz == -2) == 0

block exteriorLandingAcceptsNetherTerrain:
  var terrain = floor
  for blockName in terrain.mvalues: blockName = "netherrack"
  let landing = entryTask().planDoorLanding(terrain)
  doAssert landing.issue == "" and landing.columns.len == 9 and landing.fill == @[top]

block buildBatchSizesForNewCraftables:
  doAssert buildBatchSize("iron_nugget") == 9
  doAssert buildBatchSize("glass_pane") == 16
  doAssert buildBatchSize("cobblestone_wall") == 6
  doAssert buildBatchSize("oak_trapdoor") == 2
  doAssert buildBatchSize("polished_deepslate") == 4
  doAssert buildBatchSize("deepslate_bricks") == 4

block planSuppliesCraftsLanternFromIronAndCoal:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "lantern")]
  let view = ActorView(inventory: @[InvItem(item: "iron_ingot", count: 1), InvItem(item: "coal", count: 1)])
  task.planSupplies(view)
  doAssert task.craftQueue.len >= 2
  var hasNugget, hasTorch, hasLantern = false
  for step in task.craftQueue:
    if step.item == "iron_nugget": hasNugget = true
    if step.item == "torch": hasTorch = true
    if step.item == "lantern": hasLantern = true
  doAssert hasNugget and hasTorch and hasLantern

block planSuppliesCraftsChainFromIron:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "chain")]
  let view = ActorView(inventory: @[InvItem(item: "iron_ingot", count: 2)])
  task.planSupplies(view)
  var hasNugget, hasChain = false
  for step in task.craftQueue:
    if step.item == "iron_nugget": hasNugget = true
    if step.item == "chain": hasChain = true
  doAssert hasNugget and hasChain

block planSuppliesCraftsDeepslateBricksFromCobbledDeepslate:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "deepslate_bricks")]
  let view = ActorView(inventory: @[InvItem(item: "cobbled_deepslate", count: 8)])
  task.planSupplies(view)
  var hasPolished, hasBricks = false
  for step in task.craftQueue:
    if step.item == "polished_deepslate": hasPolished = true
    if step.item == "deepslate_bricks": hasBricks = true
  doAssert hasPolished and hasBricks

block planSuppliesCraftsCobblestoneWall:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "cobblestone_wall")]
  let view = ActorView(inventory: @[InvItem(item: "cobblestone", count: 6)])
  task.planSupplies(view)
  var hasWall = false
  for step in task.craftQueue:
    if step.item == "cobblestone_wall": hasWall = true
  doAssert hasWall

block planSuppliesCraftsOakTrapdoorFromPlanks:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "oak_trapdoor")]
  let view = ActorView(inventory: @[InvItem(item: "oak_planks", count: 6)])
  task.planSupplies(view)
  var hasTrapdoor = false
  for step in task.craftQueue:
    if step.item == "oak_trapdoor": hasTrapdoor = true
  doAssert hasTrapdoor

block planSuppliesCraftsHayBlockFromWheat:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "hay_block"), BlueprintCell(dx: 1, item: "hay_block")]
  let view = ActorView(inventory: @[InvItem(item: "wheat", count: 18)])
  task.planSupplies(view)
  var hayCount = 0
  for step in task.craftQueue:
    if step.item == "hay_block": hayCount += step.count
  doAssert hayCount == 2

block planSuppliesCraftsBarrelFromSlabsAndPlanks:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "barrel")]
  task.planSupplies(ActorView())
  var hasSlab, hasBarrel, hasPlanks = false
  for step in task.craftQueue:
    if step.item == "oak_slab": hasSlab = true
    if step.item == "barrel": hasBarrel = true
    if step.item == "oak_planks": hasPlanks = true
  doAssert hasSlab and hasBarrel and hasPlanks,
    "barrel must plan slabs, barrel and planks: " & $task.craftQueue

block planSuppliesCraftsCampfireFromCoalLogsAndSticks:
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "campfire")]
  let view = ActorView(inventory: @[InvItem(item: "coal", count: 1)])
  task.planSupplies(view)
  var hasCampfire, hasStick = false
  for step in task.craftQueue:
    if step.item == "campfire": hasCampfire = true
    if step.item == "stick": hasStick = true
  doAssert hasCampfire and hasStick,
    "campfire must plan crafting with sticks: " & $task.craftQueue
  doAssert task.logsWanted >= 3, "campfire must reserve 3 logs, got: " & $task.logsWanted

block campfireBurnsAnyChestLogInsteadOfGatheringSpeciesWood:
  # #201: a stone+campfire custom build spends chest spruce_log for the campfire
  # instead of falling into bsGatherWood hunting for oak_log.
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "campfire")]
  var shelf = ChestInfo(pos: (2, 70, 3))
  shelf.items["spruce_log"] = 5
  task.chests.add shelf
  let view = ActorView(inventory: @[InvItem(item: "coal", count: 1)])
  task.planSupplies(view)
  doAssert task.buildPhase == bsWalkChest,
    "campfire must fetch chest logs, not gather: " & $task.buildPhase
  var hasSpruce, hasCampfire = false
  for w in task.withdrawQueue:
    if w.item == "spruce_log": hasSpruce = true
  for step in task.craftQueue:
    if step.item == "campfire": hasCampfire = true
  doAssert hasSpruce and hasCampfire,
    "campfire must withdraw spruce_log and craft: " & $task.withdrawQueue

block campfireGatherWoodAcceptsAnyTreeSpecies:
  # #201: with zero logs anywhere, a stone+campfire build gathers any species.
  var task = entryTask()
  task.blueprint.cells = @[BlueprintCell(dx: 0, item: "campfire")]
  let view = ActorView(inventory: @[InvItem(item: "coal", count: 1)])
  task.planSupplies(view)
  doAssert task.buildPhase == bsGatherWood
  doAssert task.species == "",
    "stone+campfire build must harvest any tree species, got: " & task.species
