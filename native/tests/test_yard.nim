## A broad two-layer pit has no solid cardinal neighbors at its center.

import
  std/[options, strutils, tables],
  bot/[roads, types, yard]

proc basin(): BotTask =
  ## Build a surveyed yard with a 5 by 3 depression and an intact rim.
  result = BotTask(kind: tkTidyBase, tidyCenter: (0,71,0), tidyRadius: 5)
  for x in -5..5:
    for z in -5..5:
      result.tidyBlocks[(x,68,z)] = "stone"
      if abs(x) > 2 or abs(z) > 1:
        result.tidyBlocks[(x,69,z)] = "dirt"
        result.tidyBlocks[(x,70,z)] = "grass_block"

block layers:
  var task = basin()
  task.planTidyHoles()
  doAssert task.roadCells.len == 30
  for i, cell in task.roadCells:
    doAssert cell.y == (if i < 15: 69 else: 70)
  doAssert supportedFill((0,70,0), "0,69,0,dirt")
  doAssert not supportedFill((0,70,0), "")
  doAssert not supportedFill((0,70,0), "0,69,0,dirt;0,70,0,chest")
  doAssert not supportedFill((0,70,0), "error: chunk unavailable")

block sideTunnel:
  var task = basin()
  task.tidyBlocks.del((3,69,0))
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

block deepShaft:
  var task = basin()
  task.tidyBlocks.del((0,68,0))
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

for marker in ["oak_wall_sign", "stone_stairs", "ladder", "water", "farmland", "wheat", "nether_portal"]:
  var task = basin()
  task.tidyBlocks[(0,70,0)] = marker
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

block lowerWorld:
  let view = ActorView(y: -58, tick: 1)
  var
    task: BotTask
    input: ActorInput
    query: Option[BotQueryReq]
  task.startTidyBase(view, 6)
  task.stepRoadOrFarm(view, input, query)
  doAssert query.get().payload.split(',')[1] == "-64"

block litBasin:
  var task = basin()
  task.tidyBlocks.del((0,68,0))
  task.tidyBlocks[(0,67,0)] = "stone"
  for x in -2..2:
    for z in -1..1:
      for y in 68..70: task.tidyLight[(x,y,z)] = 8
  var dim = task
  dim.tidyLight[(0,68,0)] = 7
  dim.planTidyHoles()
  doAssert dim.roadCells.len == 0 and dim.tidyDark == 1
  var marked = task
  marked.tidyBlocks[(0,65,1)] = "oak_wall_sign"
  marked.planTidyHoles()
  doAssert marked.roadCells.len == 0 and marked.tidyUnresolved == 1
  task.planTidyHoles()
  doAssert task.roadCells.len == 31 and task.roadCells[0] == (0,68,0)

block lightScan:
  var task = basin()
  task.tidyTileIdx = 4
  doAssert task.yardScan().kind == "blockLightRegion"
  doAssert not task.acceptYardScan("region","0,68,0,stone")
  doAssert not task.acceptYardScan("blockLightRegion","0,68,0,16")
  doAssert task.acceptYardScan("blockLightRegion","0,68,0,8")
  doAssert task.tidyLight[(0,68,0)] == 8
