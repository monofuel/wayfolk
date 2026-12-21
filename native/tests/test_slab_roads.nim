## Verify supported slab replacement and the full three-lane transition check.

import
  std/[strutils, tables],
  bot/[road_geometry, slab_roads, types]

const
  Start: BlockPos = (0,64,0)
  Finish: BlockPos = (10,64,0)
  Shoulder: BlockPos = (4,64,-1)
  Slab = "stone_brick_slab"

var task: BotTask
task.startBuildRoad(ActorView(y:64),Start.x,Start.z,Finish.x,Finish.z)

block onlyAConfirmedSupportedGapCanBeRepaired:
  var terrain = {(3,65,-1): Slab, (5,65,-1): Slab, Shoulder: "stone"}.toTable
  doAssert task.slabGap(terrain, Shoulder) == Slab
  for blockName in ["rail", "oak_sign", "spruce_slab", "cobblestone_stairs", "water"]:
    terrain[(4,65,-1)] = blockName
    doAssert task.slabGap(terrain, Shoulder) == ""
  terrain.del((4,65,-1))
  terrain.del(Shoulder)
  doAssert task.slabGap(terrain, Shoulder) == ""

block inspectTheOuterLaneRatherThanTrustTheWalkDownTheMiddle:
  var terrain: Table[BlockPos,string]
  for x in 3..5:
    for z in -1..1:
      terrain[(x,64,z)] = Slab
  terrain.del((4,64,-1))
  terrain[(4,65,-1)] = Slab
  var heights: Table[BlockPos,float]
  let first = checkSlabRoad(terrain,(4,64,0),Start,Finish,heights)
  doAssert first.issue == "" and (4,65,-1) in first.inspect
  doAssert (3,64,-1) in first.inspect and (4,64,0) in first.inspect
  for pos in first.inspect: heights[pos] = 0.5
  doAssert checkSlabRoad(terrain,(4,64,0),Start,Finish,heights).issue == ""
  heights[(4,65,-1)] = 1.0
  doAssert "Broken slab-road transition" in checkSlabRoad(terrain,(4,64,0),Start,Finish,heights).issue

block auditTheCornerOutsideBothCenterLines:
  let bend: BlockPos = (5,64,0)
  var terrain: Table[BlockPos,string]
  for x in 4..6:
    for z in -1..1:
      terrain[(x,64,z)] = Slab
  terrain.del((6,64,-1))
  doAssert "Missing slab-road corner tile" in
    checkSlabRoad(terrain,bend,Start,(5,64,5),default(Table[BlockPos,float])).issue
