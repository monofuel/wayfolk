## Exercise the same actor input and block readback used for a stepped slab transition.
import
  std/[json, options, strutils],
  bot/[roads, slab_join, types]

const
  Bottom = """{"ok":true,"block":"spruce_slab","slabType":"bottom","waterlogged":false}"""
  Both = Bottom.replace("bottom", "double")

var
  task = BotTask(kind: tkPlace, targetItem: "spruce_slab", joinSlab: true)
  view = ActorView(x: 2.5, y: 0.5, z: 0.5, onGround: true, hasLook: true,
    lookBlock: "spruce_slab", inventory: @[InvItem(item: "spruce_slab", count: 5)])
  input = neutralInput(0, 0)
  query: Option[BotQueryReq]

for bad in ["", "{}", Bottom.replace("bottom", "top"), Bottom.replace("false", "true"),
    Bottom.replace("spruce", "oak")]:
  var blocked = task
  blocked.acceptSlab(view, bad)
  doAssert blocked.finished and not blocked.ok
task.acceptSlab(view, Bottom)
task.stepJoin(view, input, query)
doAssert not input.use
view.yaw = input.yaw
view.pitch = input.pitch
view.lookFace = 1
task.stepJoin(view, input, query)
doAssert input.use
input = neutralInput(view.yaw, view.pitch)
task.stepJoin(view, input, query)
doAssert not input.use and query.get.kind == "inspect"
var failed = task
failed.acceptSlab(view, Both)
doAssert failed.finished and not failed.ok
dec view.inventory[0].count
task.acceptSlab(view, Both)
doAssert task.ok and task.finished

block bareStoneRoadUsesCobblestoneSlab:
  var
    rt = BotTask(kind: tkBuildRoad, roadPhase: rdInspectCol, roadStart: (-2, 70, 44),
      roadCenter: (1, 70, 43), roadCells: @[(0, 70, 43)], deadlineTick: 1000)
    rv = ActorView(x: -0.5, y: 70.0, z: 43.5, onGround: true,
      inventory: @[InvItem(item: "cobblestone_slab", count: 6)])
    rin = neutralInput(0, 0)
    rq: Option[BotQueryReq]
  handleRoadReply(rt, rv, "region", "0,69,43,stone;0,68,43,stone")
  doAssert rt.roadPhase == rdPlaceCobble and rt.targetPos == (0, 70, 43) and rt.targetItem == "cobblestone_slab"
  stepRoadOrFarm(rt, rv, rin, rq)
  doAssert rq.isSome and parseJson(rq.get.payload)["item"].getStr == "cobblestone_slab"
