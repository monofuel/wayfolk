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

block preferredMarker:
  var task = BotTask(kind:tkMineResource, minePhase:mnReadMineSign,
    candidates: @[(-21,59,-326),(-19,56,-327)], mineSign:some((-21,59,-326)))
  task.readMineSign("""{"front":["Mine"]}""")
  doAssert task.minePhase == mnReadMineSign
  task.readMineSign("""{"back":[" Mine ","","ENTRANCE"]}""")
  doAssert task.mineSign == some((-19,56,-327)) and task.minePhase == mnWalkShaft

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

block outerTower:
  let folk = Folk(memory: %*{"idle":{"home":{"x": -30,"y":64,"z": -340}}})
  folk.includeDoors(%*[{"x":43,"y":65,"z": -346}])
  folk.includeDoors(%*[{"x": -19,"y":67,"z": -353}])
  folk.task = BotTask(kind: tkMineResource)
  folk.loadMinePlan()
  doAssert folk.task.protectedDig((43,62,-348),"stone")
  doAssert not folk.task.protectedDig((43,10,-348),"stone")
  folk.task.kind = tkEscapePit
  folk.action.mine = true
  folk.lastView = ActorView(hasLook:true,look:(43,60,-346),lookBlock:"dirt")
  folk.guardExcavation()
  doAssert not folk.action.mine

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

block unsignedYard:
  var task = BotTask(kind: tkMineResource, mineHome: some((0,71,10)))
  doAssert not task.reusableEntrance((7,72,10))
  doAssert task.reusableEntrance((70,72,10))
  task.mineSign = some((10,71,10))
  doAssert task.reusableEntrance((7,72,10))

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

block returnWithoutHome:
  var
    task: BotTask
    controls: ActorInput
    req: Option[BotQueryReq]
  task.startMiningResource(view,"surface",1)
  task.mineSign = some((5,73,0))
  task.stepMiningResource(view,controls,req,initTable[string,int32]())
  doAssert task.minePhase == mnReturnSurface and not controls.mine
  task.startMiningResource(view,"surface",1)
  task.stepMiningResource(view,controls,req,initTable[string,int32]())
  doAssert task.finished and not controls.mine

block wetRoof:
  let folk = Folk(task: BotTask(kind: tkMineResource,minePhase: mnShaftDig),
    lastView: ActorView(headInWater: true,hasLook: true,look: (0,32,0),lookBlock: "stone"))
  for i in 0..3:
    folk.action.mine = true
    if i > 0: folk.task.mineHome = some((0,71,0))
    if i == 2: folk.action.pitch = -90
    if i == 3: folk.lastView.lookBlock = "cobbled_deepslate"
    folk.guardExcavation()
    doAssert folk.action.mine == (i == 1)
  for roof in ["water","cobblestone"]:
    var t = BotTask(kind: tkMineResource,minePhase: mnShaftCheck,
      mineHome: some((0,71,0)),mineWaypoints: @[(0,71,0)],mineDirX: 1)
    let swimmer = ActorView(x: 0.5,y: 60,z: 0.5,headInWater: true,inWater: true)
    t.handleMineReply(swimmer,"region","0,62,0," & roof & ";0,63,0,air")
    doAssert t.clearCells.len == 0
    if roof == "water": doAssert t.minePhase == mnShaftStep and t.mineNextPos.y > 60

block signedLanding:
  var task = BotTask(kind: tkMineResource, minePhase: mnShaftStep,
    mineSign: some((-21,59,-326)), mineWaypoints: @[(-23,59,-326)])
  let lip = ActorView(y: 59, onGround: true)
  doAssert not task.onLanding(lip,58)
  doAssert not task.onLanding(ActorView(y: 58.53584),58)
  doAssert task.minePhase == mnShaftStep and task.onLanding(ActorView(y: 58,onGround: true),58)
  for i in 1..12: doAssert not task.onLanding(lip,58)
  doAssert task.minePhase == mnReturnSurface

block markedHeadroom:
  for name in ["oak_wall_sign","oak_planks"]:
    var task = BotTask(kind: tkMineResource,minePhase: mnShaftCheck,mineDirX: 1,
      mineHome: some((-30,64,-340)),mineSign: some((-21,59,-326)),mineTargetY: 48,
      mineWaypoints: @[(-23,59,-326),(-22,58,-326)])
    let step = ActorView(x: -21.5,y: 58,z: -325.5,onGround: true)
    task.handleMineReply(step,"region","-21,55,-326,stone;-21,56,-326,stone;-21,59,-326," & name)
    doAssert task.clearCells.len == 0
    if name == "oak_wall_sign":
      doAssert task.minePhase == mnShaftStep and task.mineNextPos == (-21,57,-326)
    else:
      doAssert task.minePhase == mnReturnSurface and task.nav.radius < 1
      doAssert task.mineWaypoints[0] == task.mineHome.get()

block packedTools:
  var actor = view
  for slot in 0..26:
    actor.inventory.add InvItem(slot: slot, item: "dirt", count: 64)
  actor.inventory.add InvItem(slot: 27, item: "diamond_pickaxe", count: 1)
  for ore in ["iron", "diamond"]:
    var task: BotTask
    task.startMiningResource(actor,ore,8)
    task.handleMineReply(actor,"craftIngredients",
      """{"ok":true,"chests":[{"x":0,"y":71,"z":1,"items":{"iron_pickaxe":3,"stone_pickaxe":5}}]}""")
    doAssert not task.finished and task.withdrawQueue.len == 0
