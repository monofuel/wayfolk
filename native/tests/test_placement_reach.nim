## The actor stalled above a covered void despite the walker considering it reached.
import
  std/[options, strutils, tables],
  bot/[nav, placement, runner, types]

var
  task = BotTask(kind:tkPlace,targetPos:(-24,62,-332),targetItem:"dirt",deadlineTick:400,
    nav:initNav(-23.5,62.5,-331.5,3.2))
  view = ActorView(x: -22.985558, y:65, z: -334.017154, onGround:true)
  input = neutralInput(0,0)
  q: Option[BotQueryReq]
task.stepPlacement(view,input,q)
doAssert task.nav.radius < 1.3 and not task.finished
doAssert (q.isSome and q.get().kind == "path") or input.forward > 0
q = none(BotQueryReq)
view.x = -24.5
view.z = -331.5
view.y = 66
var tooHigh = task
tooHigh.stepPlacement(view,input,q)
doAssert tooHigh.finished and not tooHigh.ok and q.isNone
view.y = 64
task.stepPlacement(view,input,q)
doAssert q.get().kind == "interact" and "dirt" in q.get().payload
for (item, facing) in [("chest","west"), ("oak_door","east")]:
  task.targetItem = item
  q = none(BotQueryReq)
  task.stepPlacement(view,input,q)
  doAssert facing in q.get().payload
view.tick = 401
q = none(BotQueryReq)
task.stepPlacement(view,input,q)
doAssert task.finished and not task.ok and q.isNone

block unreachableLedge:
  let ledge = ActorView(x: -20.3, y: 58, z: -337.7, tick: 5, onGround: true)
  let target: BlockPos = (-19,56,-343)
  for kind in [tkPlace,tkMine]:
    var action: BotTask
    if kind == tkPlace: startPlaceBlock(action,ledge,target,"torch")
    else: startMineBlock(action,ledge,target,protectStructures=true)
    # Navigation may move sideways on the same ledge without gaining distance.
    action.nav.bestDist = 4.0
    action.nav.noProgressTicks = 99
    q = none(BotQueryReq)
    input = neutralInput(0,0)
    action.stepTask(ledge,input,q,initTable[string,int32]())
    doAssert action.finished and not action.ok and not input.mine
    doAssert "Cannot reach" in action.message and "Move closer" in action.message

    action.finished = false
    action.nav.noProgressTicks = 0
    action.nav.failed = true
    action.nav.failReason = "I hit a dead end trying to get over there."
    q = none(BotQueryReq)
    action.stepTask(ledge,input,q,initTable[string,int32]())
    doAssert action.finished and "dead end" in action.message and q.isNone

block placementErrorSurfacing:
  var t = BotTask(kind: tkPlace, targetPos: (-30, 64, -348), targetItem: "torch")
  handlePlacementReply(t, ActorView(), "interact", """{"ok":false,"error":"unsupported placement"}""")
  doAssert t.finished and not t.ok
  doAssert t.message == "Could not place torch at -30, 64, -348: unsupported placement."
  var clean = BotTask(kind: tkPlace, targetPos: (-30, 64, -348), targetItem: "torch")
  handlePlacementReply(clean, ActorView(), "interact", """{"ok":false}""")
  doAssert clean.finished and not clean.ok
  doAssert clean.message == "Could not place torch at -30, 64, -348."

block stepAsideWhenInsideSolidTarget:
  # #206: standing inside a solid placement target steps aside instead of placing into the bot.
  let target: BlockPos = (0, 64, 0)
  let view = ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true)
  var input = neutralInput(0, 0)
  var q = none(BotQueryReq)
  var inside = BotTask(kind: tkPlace, targetPos: target, targetItem: "spruce_planks", deadlineTick: 400)
  inside.stepPlacement(view, input, q)
  doAssert input.forward > 0 and q.isNone and not inside.finished
  doAssert inside.placeRetries == 1
  var exhausted = BotTask(kind: tkPlace, targetPos: target, targetItem: "spruce_planks",
    deadlineTick: 400, placeRetries: 25)
  q = none(BotQueryReq)
  exhausted.stepPlacement(view, input, q)
  doAssert exhausted.finished and not exhausted.ok
  doAssert "standing inside the target block" in exhausted.message
  var torch = BotTask(kind: tkPlace, targetPos: target, targetItem: "torch", deadlineTick: 400)
  q = none(BotQueryReq)
  torch.stepPlacement(view, input, q)
  doAssert q.isSome and q.get().kind == "interact" and not torch.finished

block stepAsidePrefersSafeDirAndAvoidsWallsAndCliffs:
  # #251: off-center inside a solid target steers toward a safeDirMask-open cardinal,
  # never into a walled or cliff direction.
  let target: BlockPos = (0, 64, 0)
  let view = ActorView(x: 0.3, y: 64.0, z: 0.5, onGround: true, safeDirMask: 1'u8 shl 6)
  var input = neutralInput(0, 0)
  var q = none(BotQueryReq)
  var t = BotTask(kind: tkPlace, targetPos: target, targetItem: "spruce_planks", deadlineTick: 400)
  t.stepPlacement(view, input, q)
  doAssert not t.finished and input.forward > 0
  doAssert abs(input.yaw - (-90.0'f32)) < 1.0'f32
  let cliffView = ActorView(x: 0.3, y: 64.0, z: 0.5, onGround: true,
    cliffDirMask: 0xFF'u8, safeDirMask: 0'u8)
  var t2 = BotTask(kind: tkPlace, targetPos: target, targetItem: "spruce_planks", deadlineTick: 400)
  q = none(BotQueryReq)
  input = neutralInput(0, 0)
  t2.stepPlacement(cliffView, input, q)
  doAssert t2.finished and not t2.ok and "standing inside the target block" in t2.message
