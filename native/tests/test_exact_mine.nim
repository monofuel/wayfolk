## Exercise observed removal, missed thin targets and occupied container protection.
import
  std/options,
  bot/[exact_mine, nav, safety, types]

const Sign = """{"ok":true,"block":"oak_wall_sign","facing":"north"}"""
var
  task = BotTask(kind: tkMine, targetPos: (0, 0, 0))
  view = ActorView(x: 0.5, z: -1.5, hasLook: true, look: (0, 0, -1), lookBlock: "torch")
  input: ActorInput
  query: Option[BotQueryReq]
task.acceptTarget(Sign)
doAssert not task.finished
for tick in 1..13:
  task.alignTarget(view, input, query)
  doAssert not input.mine
doAssert query.get.kind == "inspect"
task.acceptTarget(Sign)
doAssert task.finished and not task.ok
for reply in ["", "{}", """{"ok":true,"block":"chest"}""",
    """{"ok":true,"block":"chest","containerSlots":54,"items":[{"slot":53}]}"""]:
  var blocked = BotTask(kind: tkMine)
  blocked.acceptTarget(reply)
  doAssert blocked.finished and not blocked.ok
var empty = BotTask(kind: tkMine)
empty.acceptTarget("""{"ok":true,"block":"chest","containerSlots":54,"items":[]}""")
doAssert not empty.finished
task = BotTask(kind: tkMine)
task.acceptTarget(Sign)
view.look = task.targetPos
view.lookBlock = "oak_wall_sign"
view.pitch = input.pitch
view.yaw = input.yaw
query = none(BotQueryReq)
task.alignTarget(view, input, query)
doAssert input.mine and query.isNone
view.hasLook = false
input = ActorInput()
task.alignTarget(view, input, query)
doAssert not input.mine and query.get.kind == "inspect"
var missed = task
missed.acceptTarget(Sign)
doAssert not missed.ok
task.acceptTarget("""{"ok":true,"block":"air"}""")
doAssert not task.finished and task.mineCollecting
var expired = task
view.tick = expired.deadlineTick
expired.collectTarget(view, input, query)
doAssert expired.finished and not expired.ok
view.tick = 10
view.inventory = @[InvItem(item: "oak_sign", count: 1)]
task.collectTarget(view, input, query)
doAssert task.ok and task.finished
var packed = BotTask(kind: tkMine)
view.inventory.setLen(0)
for i in 0..<36:
  view.inventory.add InvItem(item: "stone", count: 64, slot: i)
packed.acceptTarget(Sign, view)
doAssert packed.finished and not packed.ok
var recovery = BotTask(kind: tkMine, mineCollecting: true, minePickup: "chest",
  mineCarried: 10, deadlineTick: 110)
view.inventory = @[InvItem(item: "chest", count: 10)]
view.drops = @[DropInfo(item: "chest", count: 1, x: 0.28, z: 0.875)]
recovery.collectTarget(view, input, query)
doAssert not recovery.finished and not input.mine
doAssert recovery.nav.targetX == 0.5 and recovery.nav.targetZ == 0.5
view.inventory[0].count = 11
recovery.collectTarget(view, input, query)
doAssert recovery.finished and recovery.ok

block mountedLight:
  let p: BlockPos = (-44,65,-330)
  var
    repair = BotTask(kind: tkMine, targetPos: p)
    actor = ActorView(x: -41.504, y: 64, z: -331.458, hasLook: true,
      look: (-44,65,-329), lookBlock: "oak_log")
    aim, expected: ActorInput
    q: Option[BotQueryReq]
  repair.acceptTarget("""{"ok":true,"block":"wall_torch","facing":"north"}""", actor)
  doAssert repair.minePickup == "torch"
  repair.alignTarget(actor, aim, q)
  doAssert not aim.mine
  actor.aimAt(-43.5,65.5,-329.18,expected)
  doAssert abs(aim.yaw-expected.yaw) < 0.01
  actor.yaw = aim.yaw
  actor.pitch = aim.pitch
  actor.look = p
  actor.lookBlock = "wall_torch"
  repair.alignTarget(actor, aim, q)
  doAssert aim.mine
  repair.acceptTarget("""{"ok":true,"block":"air"}""", actor)
  doAssert repair.mineCollecting and not repair.finished

block hangingVine:
  var
    trim = BotTask(targetPos:(34,65,-343), targetItem:"vine", chopTicks:3)
    observer = ActorView(x:34.39, y:63.9375, z: -341.5)
    aim: ActorInput
    check: Option[BotQueryReq]
  trim.alignTarget(observer, aim, check)
  observer.yaw = aim.yaw
  observer.pitch = aim.pitch
  observer.hasLook = true
  observer.look = trim.targetPos
  observer.lookBlock = "vine"
  for swing in 1..8:
    aim = ActorInput()
    trim.alignTarget(observer, aim, check)
    doAssert aim.mine and check.isNone
  observer.lookBlock = "spruce_planks"
  aim = ActorInput()
  trim.alignTarget(observer, aim, check)
  doAssert not aim.mine and check.get.kind == "inspect"

block well:
  # A missed ray must settle on the original wall, never chase a jump or the next column.
  var
    v = ActorView(x: 0.5, y: -58, z: 0.5, inPit: true, onGround: true, pitEscapeDz: -1)
    t: BotTask
    a: ActorInput
  t.startEscapePit(v)
  t.stepEscapePit(v, a)
  doAssert not a.jump and not a.mine
  v.hasLook = true
  v.look = (0,-57,-1)
  v.lookBlock = "dirt"
  t.stepEscapePit(v, a)
  doAssert a.mine
  v.inPit = false
  v.z = -0.5
  v.y = -57
  v.look = (0,-56,-2)
  a = ActorInput()
  t.stepEscapePit(v, a)
  doAssert not t.finished and not a.mine and a.jump
  v.tick = t.deadlineTick
  t.stepEscapePit(v, a)
  doAssert t.finished and not t.ok

block closedTrapdoor:
  # Closed floor trapdoors occupy the bottom 3/16 of the cell; aim must hit low and hold across swings.
  let p: BlockPos = (-12, 71, 23)
  var
    t = BotTask(kind: tkMine, targetPos: p)
    v = ActorView(x: -12.5, y: 71.0, z: 24.5)
    aim, lowAim: ActorInput
    q: Option[BotQueryReq]
  t.acceptTarget("""{"ok":true,"block":"spruce_trapdoor","facing":"north"}""", v)
  doAssert not t.finished and t.targetItem == "spruce_trapdoor"
  t.alignTarget(v, aim, q)
  v.aimAt(-11.5, 71.09, 23.5, lowAim)
  doAssert abs(aim.pitch - lowAim.pitch) < 0.01 and abs(aim.yaw - lowAim.yaw) < 0.01
  doAssert not aim.mine
  v.yaw = aim.yaw
  v.pitch = aim.pitch
  v.hasLook = true
  v.look = p
  v.lookBlock = "spruce_trapdoor"
  for swing in 1..6:
    aim = ActorInput()
    t.alignTarget(v, aim, q)
    doAssert aim.mine and q.isNone
  v.lookBlock = "ladder"
  aim = ActorInput()
  t.alignTarget(v, aim, q)
  doAssert not aim.mine and q.get.kind == "inspect"

block standingTorchAim:
  # Standing ground torch hitbox is 0.0..0.625 tall; exact_mine must aim at y + 0.25.
  let p: BlockPos = (-31, 71, 52)
  var
    t = BotTask(kind: tkMine, targetPos: p)
    v = ActorView(x: -29.5, y: 72.0, z: 52.5)
    aim, expected: ActorInput
    q: Option[BotQueryReq]
  t.acceptTarget("""{"ok":true,"block":"torch"}""", v)
  doAssert not t.finished and t.targetItem == "torch"
  t.alignTarget(v, aim, q)
  v.aimAt(-30.5, 71.25, 52.5, expected)
  doAssert abs(aim.pitch - expected.pitch) < 0.01 and abs(aim.yaw - expected.yaw) < 0.01
