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

block portalCorner:
  for scenario in 0..7:
    var t = BotTask(kind: tkTidyBase, tidyCenter: (-15,72,22), tidyRadius: 5)
    for x in -17.. -14:
      for y in 73..75:
        t.tidyBlocks[(x,y,23)] = if x in [-17,-14]: "obsidian" else: "nether_portal"
      if x < -14:
        t.tidyBlocks[(x,72,23)] = if x == -17: "cobblestone" else: "obsidian"
        for z in 22..24: t.tidyBlocks[(x,71,z)] = "cobblestone"
    for z in 22..24:
      let bottom = 67+z-22
      for y in bottom-2..bottom: t.tidyBlocks[(-14,y,z)] = "stone"
      for y in bottom+1..72: t.tidyLight[(-14,y,z)] = 10
    for y in 68..70: t.tidyBlocks[(-14,y,21)] = "dirt"
    t.tidyBlocks[(-14,70,25)] = "grass_block"
    case scenario
    of 1: t.tidyBlocks.del((-16,74,23))
    of 2: t.tidyBlocks[(-14,71,22)] = "chest"
    of 3: t.tidyMines.add (-12,69,23)
    of 4: t.tidyBlocks.del((-14,68,21))
    of 5: t.tidyBlocks[(-14,68,22)] = "ladder"
    of 6: t.tidyLight[(-14,68,22)] = 0
    of 7: t.tidyBlocks.del((-14,66,23))
    else: discard
    t.planFootings()
    if scenario == 0:
      doAssert t.roadCells.len == 10
      doAssert t.roadCells[0] == (-14,68,22)
      doAssert t.roadCells[^1] == (-14,72,23)
    else: doAssert t.roadCells.len == 0

block wallGap:
  for doorway in [false,true]:
    var t = BotTask(kind:tkTidyBase,tidyCenter:(-24,71,-6),tidyRadius:4)
    for z in -7.. -5:
      for y in 71..73:
        if z != -6 or y == 73 or (y == 72 and not doorway):
          t.tidyBlocks[(-25,y,z)] = "cobbled_deepslate"
    for x in -26.. -24:
      for y in 68..70: t.tidyBlocks[(x,y,-6)] = "dirt"
    t.tidyLight[(-25,71,-6)] = 8
    t.planFootings()
    if doorway: doAssert t.roadCells.len == 0
    else: doAssert t.siteBlocks[(-25,71,-6)] == "cobbled_deepslate"

block singlePocketAndGradeToe:
  for lintel in ["stone_brick_slab", ""]:
    var t = BotTask(kind: tkTidyBase, tidyCenter: (9, 69, 29), tidyRadius: 5)
    for x in 6..12:
      for y in 65..67:
        t.tidyBlocks[(x,y,29)] = "stone"
      if x != 9: t.tidyBlocks[(x,68,29)] = "stone_bricks"
    if lintel != "": t.tidyBlocks[(9,69,29)] = lintel
    t.tidyLight[(9,68,29)] = 0
    t.planFootings()
    doAssert t.roadCells == @[(9,68,29)]
    doAssert t.siteBlocks[(9,68,29)] == "stone_bricks"

block singleUnderWallPocket:
  for upperCourse in [true, false]:
    var t = cut()
    for y in 62..64: t.tidyBlocks[(-18,y,-345)] = "stone"
    # A narrow exposed pocket can be approached from either side, with masonry above
    # and solid terrain throughout the footprint below.
    t.tidyBlocks.del((-18,65,-346))
    t.tidyLight[(-18,65,-345)] = 0
    if not upperCourse:
      for x in -19.. -17: t.tidyBlocks.del((x,67,-345))
    t.planFootings()
    doAssert t.roadCells == @[(-18,65,-345)]
