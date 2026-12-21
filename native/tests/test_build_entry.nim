## Inventory and terrain regression for a supported entrance below an exact-stock blueprint.

import
  std/[sequtils, strformat, strutils, tables],
  bot/[build_entry, build_preflight, build_supplies, types]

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
let floor = { (1, 69, 0): "dirt", (1, 69, -1): "grass_block" }.toTable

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

block rampAndPreservedApproaches:
  let task = entryTask()
  var ground = { (1, 68, -1): "dirt", (1, 68, -2): "dirt" }.toTable
  doAssert task.entranceLanding(ground) == @[(1, 69, -1), (1, 69, -2), top]
  for name in ["dirt_path", "rail", "oak_slab", "stone_brick_wall", "chest", "water"]:
    ground[(1, 69, -1)] = name
    doAssert task.entranceLanding(ground).len == 0
    ground.del((1, 69, -1))
  for name in ["rail", "stone_slab", "oak_planks", "chest"]:
    ground[top] = name
    doAssert task.entranceLanding(ground).len == 0
  var reserved = entryTask()
  reserved.roadConnector = @[top, (1, 70, -2)]
  var loaded = exactPack
  loaded.inventory.add InvItem(item: "cobblestone", count: 2)
  ground = floor
  ground[(1, 69, -2)] = "dirt_path"
  reserved.prepareBuildSite(loaded, "region", ground.region)
  doAssert reserved.blueprint.cells.countIt(it.dz == -1 and it.dy == 0) == 1
  doAssert reserved.blueprint.cells.countIt(it.dz == -2) == 0
