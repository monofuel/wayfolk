## The actor stalled above a covered void despite the walker considering it reached.
import
  std/[options, strutils],
  bot/[nav, placement, types]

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
