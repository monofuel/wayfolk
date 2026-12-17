## Regression cases from the two persistent bases.

import
  std/[json, options, tables],
  bot/[mine_routes, mining, types],
  policy/[actors, mine_memory]

let view = ActorView(tick: 10, x: 0.5, y: 71, z: 0.5, onGround: true)

block pagination:
  var
    task = BotTask(kind: tkMineResource, minePhase: mnFindMineSign)
    page = %*{"rows": [], "complete": true, "truncated": true}
  for x in 1..16:
    page["rows"].add %*{"x": x, "y": 71, "z": 0}
  task.handleMineReply(view, "findBlocks", $page)
  doAssert task.minePhase == mnFindMineSign
  doAssert parseJson(task.signPattern())["after"].getStr() == "16,71,0"
  task.handleMineReply(view, "findBlocks", """{"rows":[{"x":17,"y":59,"z":0},{"x":1,"y":71,"z":0}],"truncated":true}""")
  doAssert task.minePhase == mnReadMineSign and task.candidates.len == 17
  for i in 1..16:
    task.handleMineReply(view, "inspect", """{"front":["Minecart Inside"]}""")
    doAssert task.minePhase == mnReadMineSign
  task.handleMineReply(view, "inspect", """{"back":["Mine"]}""")
  doAssert task.mineSign.get() == (17, 59, 0) and task.minePhase == mnWalkShaft

block persistence:
  let folk = Folk(memory: %*{"idle":{"home":{"x":0,"y":71,"z":10}}})
  folk.task = BotTask(kind: tkMineResource, mineSign: some((17, 59, 0)),
    mineWaypoints: @[(18, 59, 0), (19, 58, 0)])
  folk.saveMinePlan()
  folk.task = BotTask(kind: tkMineResource)
  folk.loadMinePlan()
  doAssert folk.task.mineSign.get() == (17, 59, 0)
  doAssert folk.task.protectedDig((19, 56, 0), "stone")
  doAssert folk.task.protectedDig((-3, 69, 45), "dirt")
  doAssert not folk.task.protectedDig((20, 25, 3), "stone")

block changedHit:
  for material in ["cobblestone", "cobbled_deepslate", "nether_portal", "stone_bricks", "spruce_slab"]:
    var
      actor = view
      task = BotTask(kind: tkMineResource, minePhase: mnMine, targetPos: (1,71,0), deadlineTick: 100)
      input = neutralInput(0, 0)
      query: Option[BotQueryReq]
    actor.hasLook = true
    actor.look = task.targetPos
    actor.lookBlock = material
    task.stepMiningResource(actor, input, query, initTable[string, int32]())
    doAssert not input.mine

block reversal:
  var task = BotTask(kind: tkMineResource, minePhase: mnShaftCheck,
    mineWaypoints: @[(0,71,0)], mineLastDirX: 1, mineDirX: -1, mineTargetY: 16)
  task.handleMineReply(view, "region", "-1,69,0,stone")
  doAssert task.minePhase == mnReturnSurface and task.clearCells.len == 0

block signedGrade:
  var task = BotTask(kind: tkMineResource, mineSign: some((-21,59,-326)))
  for x in -28.. -13:
    for z in -326.. -324:
      let y = 35-x
      doAssert not task.bridgeAllowed((x,y+1,z))
      doAssert task.protectedDig((x,y,z),"stone")
  task.mineWaypoints = @[(-13,49,-325),(-12,48,-325)]
  doAssert not task.bridgeAllowed((-12,49,-325))
  doAssert task.bridgeAllowed((-11,46,-320))
  doAssert not task.protectedDig((-11,47,-320),"stone")
  task.mineSign = none(BlockPos)
  doAssert not task.protectedDig((-11,47,-325),"stone")
