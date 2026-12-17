## Exercise darkness, supplies, placement failures and measured recovery on the mining entry path.

import
  std/[options, tables],
  bot/[mine_light, mining, types]

let
  ids = {"torch":1'i32, "stick":2'i32, "spruce_planks":3'i32}.toTable()
  view = ActorView(tick: 1, x: 2.5, y: 8, z: 1.5, onGround: true,
    inventory: @[InvItem(item: "torch", count: 6)])

proc sample(task: var BotTask, actor: ActorView): string =
  ## Return the next actual request, asserting no concurrent excavation.
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepMiningResource(actor, input, query, ids)
  doAssert not input.mine
  if query.isSome: result = query.get().kind

for phase in [mnShaftCheck, mnShaftDig, mnBranchScan, mnReturnSurface, mnMine]:
  for ascending in [false, true]:
    var task = BotTask(kind: tkMineResource, minePhase: phase, deadlineTick: 100,
      mineWaypoints: @[(3,9,1)], mineAscending: ascending)
    doAssert task.sample(view) == "survival"
    task.handleMineReply(view, "survival", """{"blockLight":2,"light":15}""")
    doAssert task.sample(view) == "region"
    var badFloor = task
    badFloor.handleMineReply(view, "region", "2,7,1,water")
    doAssert badFloor.minePhase == mnReturnSurface and badFloor.mineLight.phase == mlRetreat
    task.handleMineReply(view, "region", "2,7,1,stone")
    doAssert task.sample(view) == "interact"
    var refusal = task
    refusal.handleMineReply(view, "interact", """{"ok":false}""")
    doAssert refusal.mineLight.phase == mlRetreat
    task.handleMineReply(view, "interact", """{"ok":true}""")
    doAssert task.sample(view) == "survival"
    var
      dark = task
      invalid = task
      later = view
    invalid.handleMineReply(view, "survival", "{}")
    doAssert invalid.mineLight.phase == mlRetreat
    for offset in 1..<LightPropagationTicks:
      later.tick = view.tick + offset
      dark.handleMineReply(later, "survival", """{"blockLight":0}""")
      doAssert dark.mineLight.phase == mlConfirm
      doAssert dark.sample(later) == "survival"
    task = dark
    inc later.tick
    dark.handleMineReply(later, "survival", """{"blockLight":0}""")
    doAssert dark.mineLight.phase == mlRetreat
    task.handleMineReply(later, "survival", """{"blockLight":14}""")
    doAssert task.minePhase == phase and task.mineLight.phase == mlReady
    var moved = view
    moved.x += 1
    doAssert task.sample(moved) == "survival"

block supplies:
  var
    actor = view
    task = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, deadlineTick: 100)
  actor.inventory = @[]
  doAssert task.sample(actor) == "survival"
  task.handleMineReply(actor, "survival", """{"blockLight":0}""")
  var exhausted = task
  discard exhausted.sample(actor)
  doAssert exhausted.finished and not exhausted.ok
  actor.inventory = @[InvItem(item:"coal", count:1), InvItem(item:"spruce_log", count:1)]
  for item in ["spruce_planks","stick","torch"]:
    var
      input = neutralInput(0,0)
      query: Option[BotQueryReq]
    task.stepMiningResource(actor, input, query, ids)
    doAssert input.craft and input.craftItem == ids[item] and query.isNone
    actor.inventory.add InvItem(item:item, count:4)
  doAssert task.sample(actor) == "region"

block exposedVein:
  # Directly visible cave ore bypasses staircase discovery entirely.
  var task = BotTask(kind: tkMineResource, minePhase: mnWalk, mineUnderground: true, deadlineTick: 100)
  doAssert task.sample(view) == "survival"
  task.handleMineReply(view, "survival", """{"blockLight":0}""")
  doAssert task.sample(view) == "region"

block commonFloors:
  for floor in ["coal_ore","iron_ore","sandstone","calcite","gravel","oak_planks","blackstone","polished_deepslate"]:
    doAssert torchSites((2,8,1),"2,7,1," & floor)[0] == (2,8,1)
  doAssert torchSites((2,8,1),"2,8,1,stone_stairs;3,7,1,gravel").contains((3,8,1))
  doAssert torchSites((2,8,1),"2,7,1,cobblestone_stairs;1,8,1,stone").contains((2,8,1))
  for count in 1..3:
    var actor = view
    actor.inventory = @[InvItem(item:"torch",count:count), InvItem(item:"coal",count:3), InvItem(item:"stick",count:4)]
    var task = BotTask(kind:tkMineResource,minePhase:mnShaftCheck,deadlineTick:100)
    doAssert task.sample(actor) == "survival"
    task.handleMineReply(actor, "survival", """{"blockLight":0}""")
    doAssert task.sample(actor) == "region"
    task.handleMineReply(actor, "region", "2,7,1,stone_stairs;3,7,1,gravel")
    doAssert task.sample(actor) == "interact"
    task.handleMineReply(actor, "interact", """{"ok":false}""")
    doAssert task.sample(actor) == "interact"
    doAssert task.mineLight.targets[0] == (3,8,1)
