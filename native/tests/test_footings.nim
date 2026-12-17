## Simulate a cut beneath an existing wall and counterexamples from both bases.

import
  std/tables,
  bot/[footings, types, yard]

proc cut(): BotTask =
  ## Build a lit notch with intact masonry above and a bank on only one side.
  result = BotTask(kind: tkTidyBase,tidyCenter: (-18,65,-343),tidyRadius: 6)
  for x in -19.. -17:
    for y in 66..67: result.tidyBlocks[(x,y,-345)] = "cobblestone"
    for y in 59..61: result.tidyBlocks[(x,y,-345)] = "dirt"
    for y in 62..65:
      result.tidyBlocks[(x,y,-346)] = "dirt"
      result.tidyLight[(x,y,-345)] = 10
      if x != -18: result.tidyBlocks[(x,y,-345)] = "dirt"

block support:
  var t = cut()
  t.planFootings()
  doAssert t.roadCells == @[(-18,62,-345),(-18,63,-345),(-18,64,-345),(-18,65,-345)]
  doAssert t.siteBlocks[t.roadCells[^1]] == "cobblestone"
  doAssert t.siteBlocks[t.roadCells[0]] == "dirt"

block preserve:
  for n in 0..6:
    var t = cut()
    case n
    of 0: t.tidyMines.add (-21,59,-346)
    of 1: t.tidyBlocks.del((-18,61,-345))
    of 2: t.tidyBlocks.del((-18,63,-346))
    of 3: t.tidyLight.del((-18,62,-345))
    of 4: t.tidyBlocks[(-18,62,-345)] = "torch"
    of 5: t.tidyBlocks[(-18,63,-344)] = "rail"
    else: t.tidyLight[(-18,62,-345)] = 0
    t.planFootings()
    doAssert t.roadCells.len == 0
  let v = ActorView(players: @[PlayerInfo(x: -17.5,y: 67,z: -344.5)])
  doAssert v.workOccupied((-18,63,-345))

block floatingCap:
  var t = cut()
  t.tidyBlocks[(-18,64,-345)] = "grass_block"
  t.planFootings()
  doAssert t.roadCells == @[(-18,62,-345),(-18,63,-345),(-18,65,-345)]

block missingLowerPlacement:
  let p: BlockPos = (-18,65,-345)
  doAssert not p.supportedFill("-18,64,-345,grass_block;-18,62,-345,dirt",3)
  doAssert p.supportedFill("-18,64,-345,grass_block;-18,63,-345,dirt;-18,62,-345,dirt",3)

block signedWalkway:
  for name in ["oak_wall_sign","oak_sign","oak_door","oak_fence_gate","dirt_path",
      "spruce_slab","oak_planks","chest"]:
    var t = cut()
    t.tidyBlocks[(-17,63,-345)] = name
    t.planFootings()
    doAssert t.roadCells.len == 0

block unsignedWalkway:
  for surface in ["stone","grass_block","cobblestone","stone_bricks"]:
    var t = cut()
    for x in -19.. -17:
      t.tidyBlocks[(x,63,-345)] = surface
      t.tidyBlocks[(x,62,-345)] = "dirt"
      for y in 64..65: t.tidyBlocks.del((x,y,-345))
    t.planFootings()
    doAssert t.roadCells.len == 0

block deepslate:
  var t = cut()
  for x in -19.. -17:
    for y in 66..67: t.tidyBlocks[(x,y,-345)] = "cobbled_deepslate"
  t.planFootings()
  doAssert t.roadCells.len == 4
  doAssert t.siteBlocks[(-18,65,-345)] == "cobbled_deepslate"
