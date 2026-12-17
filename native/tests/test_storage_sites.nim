## Exercise expansion decisions against the split field and labeled double chests.

import
  std/[tables, options],
  bot/[types, storage_sites, upkeep]

let
  view = ActorView(x: 0.5,y: 64,z: 0.5)
  p: BlockPos = (0,65,0)

block overlooked:
  var task: BotTask
  task.startBaseUpkeep(view)
  task.handleUpkeepReply(view,"craftIngredients","""{"ok":true,"chests":[{"x":1,"y":65,"z":0,"items":{"stone":1200}}]}""")
  task.handleUpkeepReply(view,"chestDestinations","""{"ok":true,"chests":[{"x":0,"y":65,"z":0,"labels":["Dropoff"]},{"x":1,"y":65,"z":0,"labels":[]},{"x":33,"y":65,"z":0,"labels":[]}]}""")
  doAssert task.chests.len == 2 and task.chests[1].labels == @["Dropoff"]
  doAssert task.upkeepPhase == ukReadLabels
  task.handleUpkeepReply(view,"inspect","""{"ok":true,"containerSlots":27}""")
  doAssert task.chests[0].labels.len == 0 and task.upkeepPhase == ukScanOpenDoors
  task.candidateIdx = 0
  doAssert task.inheritPeerLabel("""{"ok":true,"containerSlots":54,"chestPeer":{"x":0,"y":65,"z":0}}""")
  doAssert task.chests[0].labels == @["Dropoff"]
  doAssert not task.mergeStorage(view,"")

block bed:
  var b: Table[BlockPos,string]
  b[(0,64,0)] = "oak_planks"
  b[(0,64,1)] = "oak_planks"
  b[(0,65,-1)] = "oak_planks"
  b[(0,66,-1)] = "oak_planks"
  doAssert b.safeSite(p)
  for name in ["wheat","torch","grass_block","farmland","dirt_path","oak_stairs","rail"]:
    b[(0,64,0)] = name
    doAssert not b.safeSite(p)
  b[(0,64,0)] = "oak_planks"
  for name in ["wheat","farmland","water","oak_door","dirt_path","powered_rail"]:
    b[(2,63,1)] = name
    doAssert not b.safeSite(p)
  b.del((2,63,1))
  b[(1,65,0)] = "chest"
  doAssert not b.safeSite(p)
  doAssert BotTask().storageSite(p,"error: unloaded").isNone
