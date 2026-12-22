## Regression cases from the two persistent bases.

import
  std/[json, options, strformat, strutils, tables],
  bot/[mine_cargo, mine_routes, mining, nav, task_resume, types, underground_escape],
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

block returnToSettlementDeparture:
  let memory = %*{"idle": {"home": {"x": 0,"y": 71,"z": 10}},
    "basePlan": {"mineSign": [-38,69,10], "farmBed": [-30,70,-22]}}
  let farm = ActorView(x: -31.5, y: 69.9375, z: -22.5, onGround: true)
  let folk = Folk(memory: memory, lastView: farm,
    task: BotTask(kind: tkMineResource, mineUnderground: true, mineDropItem: "cobbled_deepslate"))
  folk.loadMinePlan()
  doAssert folk.task.mineHome == some((0,71,10))
  doAssert folk.task.mineReturnAnchor == some((-32,69,-23))
  doAssert folk.task.protectedDig((0,70,10), "stone")
  folk.task.mineWaypoints = @[(-35,69,11), (-36,68,11)]
  folk.task.transitionToSurfaceReturn(farm)
  doAssert folk.task.mineWaypoints == @[(-32,69,-23), (-35,69,11), (-36,68,11)]
  folk.task.mineWaypoints.setLen(1)
  folk.task.nextReturnStep()
  var controls: ActorInput
  var req: Option[BotQueryReq]
  folk.task.walkBack(ActorView(x: -34.5, y: 69, z: 11.5, onGround: true), controls, req)
  doAssert req.isSome and controls.forward == 0 and parseJson(req.get().payload)["z"].getFloat() == -22.5
  folk.task.walkBack(farm, controls, req)
  doAssert folk.task.mineWaypoints.len == 0
  folk.task.mineWaypoints = @[(-32,69,-23)]
  folk.task.nextReturnStep()
  folk.task.mineShaftRetries = 6
  folk.task.nav.failed = true
  folk.task.walkBack(ActorView(x: -35.5, y: 69, z: 11.5, onGround: true), controls, req)
  doAssert not folk.task.finished and folk.task.mineReturnAnchor.isNone and folk.task.mineShaftRetries == 0
  doAssert folk.task.mineWaypoints == @[(0,71,10)]
  let belowFarm = Folk(memory: memory, lastView: ActorView(x: -31.5, y: 60, z: -22.5, onGround: true),
    task: BotTask(kind: tkMineResource, mineUnderground: true))
  belowFarm.loadMinePlan()
  doAssert belowFarm.task.mineReturnAnchor.isNone

block signedReturnNeedsActualTread:
  let tread: BlockPos = (-114,-2,11)
  var task = BotTask(kind: tkMineResource, minePhase: mnReturnSurface,
    mineSign: some((-38,69,10)), mineWaypoints: @[(-35,69,11), tread])
  task.nextReturnStep()
  var controls: ActorInput
  var req: Option[BotQueryReq]
  let nearbyLip = ActorView(x: -113.69, y: -1.0, z: 11.64, onGround: true)
  task.walkBack(nearbyLip, controls, req)
  doAssert not task.finished and task.mineWaypoints.len == 2
  let landing = ActorView(x: -113.52, y: -2.0, z: 11.52, onGround: true)
  task.walkBack(landing, controls, req)
  doAssert task.mineWaypoints == @[(-35,69,11)]

block signedReturnAcceptsHigherBaseFooting:
  let anchor: BlockPos = (-32,68,4)
  var task = BotTask(kind: tkMineResource, minePhase: mnReturnSurface, mineSign: some((-38,69,10)),
    mineHome: some((0,71,10)), mineReturnAnchor: some(anchor), mineWaypoints: @[anchor])
  task.nextReturnStep()
  var controls: ActorInput
  var req: Option[BotQueryReq]
  let lowerLane = ActorView(x: -31.57, y: 66, z: 3.18, onGround: true)
  task.walkBack(lowerLane, controls, req)
  doAssert not task.finished and task.mineWaypoints == @[anchor]
  task.nav = initNav(-28.5,72.0,27.5,4.0)
  let returned = ActorView(x: -31.57, y: 70, z: 3.18, onGround: true)
  task.walkBack(returned, controls, req)
  doAssert task.mineWaypoints.len == 0 and task.mineShaftRetries == 0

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

block chestCoalSticksFuelTorchCraft:
  # #118: with no carried torches and no chest torches, pull coal + sticks so
  # the torch batch still triggers before descending underground.
  var actor = ActorView(x: 0.5, y: 71, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "stone_pickaxe", count: 1)])
  var task = BotTask(kind: tkMineResource, minePhase: mnCheckChests,
    mineUnderground: true, mineMinTier: 0, mineDropItem: "cobblestone",
    targetCount: 1, deadlineTick: 100)
  task.handleMineReply(actor, "craftIngredients",
    """{"ok":true,"chests":[{"x":1,"y":71,"z":0,"items":{"coal":3,"stick":5}}]}""")
  var hasCoal = false
  var hasStick = false
  for w in task.withdrawQueue:
    if w.item == "coal": hasCoal = true
    if w.item == "stick": hasStick = true
  doAssert hasCoal and hasStick
  doAssert task.craftQueue.len == 1 and task.craftQueue[0].item == "torch"

block undergroundEmergencyLogsPull16:
  # #149: underground departure pulls up to 16 emergency logs from chests.
  var actor = ActorView(x: 0.5, y: 71, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "stone_pickaxe", count: 1)])
  var task = BotTask(kind: tkMineResource, minePhase: mnCheckChests,
    mineUnderground: true, mineMinTier: 0, mineDropItem: "cobblestone",
    targetCount: 1, deadlineTick: 100)
  task.handleMineReply(actor, "craftIngredients",
    """{"ok":true,"chests":[{"x":1,"y":71,"z":0,"items":{"oak_log":20}}]}""")
  var logTotal = 0
  for w in task.withdrawQueue:
    if w.item.endsWith("_log"): logTotal += w.count
  doAssert logTotal == 16, "underground run should pull 16 logs, got " & $logTotal
  # A partial carry still tops up to 16 total.
  var carrier = ActorView(x: 0.5, y: 71, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "oak_log", count: 4)])
  var topped = BotTask(kind: tkMineResource, minePhase: mnCheckChests,
    mineUnderground: true, mineMinTier: 0, mineDropItem: "cobblestone",
    targetCount: 1, deadlineTick: 100)
  topped.handleMineReply(carrier, "craftIngredients",
    """{"ok":true,"chests":[{"x":1,"y":71,"z":0,"items":{"oak_log":20}}]}""")
  var extra = 0
  for w in topped.withdrawQueue:
    if w.item.endsWith("_log"): extra += w.count
  doAssert extra == 12, "carrying 4 logs should pull 12 more, got " & $extra

block signedSoftmaxMarker:
  # The current entrance marker is farther down than the legacy wall sign above this tread.
  let at = ActorView(x: -21.5, y: 58, z: -325.5, onGround: true, health: 20)
  let fromPos: BlockPos = (-22,58,-326)
  let nextPos: BlockPos = (-21,57,-326)
  let face = "-22,57,-326,stone;-21,56,-326,stone;-21,55,-326,stone;"
  let marker = "-21,59,-326,oak_wall_sign"
  var task = BotTask(kind:tkMineResource,minePhase:mnShaftCheck,mineHome:some((-30,64,-340)),
    mineSign:some((-19,56,-327)),mineDirX:1,mineTargetY:52,mineDropItem:"cobblestone",
    mineWaypoints: @[(-23,59,-326),fromPos])
  task.handleMineReply(at,"region",face & marker)
  doAssert task.minePhase == mnShaftStep and task.mineNextPos == nextPos
  doAssert task.clearCells.len == 0 and task.protectedDig((-21,59,-326),"oak_wall_sign")
  doAssert verifyReturnStepWalkable(parseRegionMap(face & marker),nextPos,fromPos).ok
  doAssert not verifyReturnStepWalkable(parseRegionMap(face & "-21,59,-326,cobblestone"),nextPos,fromPos).ok
  doAssert resolveMineTarget("cobblestone").blocks == @["stone"]
  doAssert resolveMineTarget("cobbled_deepslate").dropItem == "cobbled_deepslate"

block fullQuarryPack:
  var actor = view
  for slot in 0..35:
    let item = if slot == 0: "diamond_pickaxe" elif slot in 1..5: "wheat_seeds" else: "iron_ingot"
    actor.inventory.add InvItem(slot:slot,item:item,count:(if item == "wheat_seeds": 64 else: 1))
  var task: BotTask
  task.startMiningResource(actor,"cobblestone",32)
  doAssert actor.mineRoom("cobblestone").capacity == 0
  doAssert task.prepareMineCargo(actor) and task.minePhase == mnFindCargoRoom
  doAssert task.mineCargo.slot == 1 and task.mineCargo.item == "wheat_seeds"
  # Transfer from the aisle uses the exact occupied plain stack, then rechecks the real pack.
  task.targetChest = some((1,71,1))
  task.minePhase = mnStowCargo
  var input = neutralInput(0,0)
  var query: Option[BotQueryReq]
  task.stepMineCargo(actor,input,query)
  let request = parseJson(query.get().payload)
  doAssert request["direction"].getStr() == "deposit" and request["fromSlot"].getInt() == 1
  doAssert request["requirePlain"].getBool()
  let full = actor
  for i in countdown(4,1): actor.inventory.delete(i)
  task.handleMineReply(actor,"interact","""{"ok":true,"moved":64}""")
  doAssert task.minePhase == mnCheckChests and actor.mineRoom("cobblestone").free == 4
  task.minePhase = mnShaftCheck
  task.mineWaypoints = @[(0,71,0),(1,70,0)]
  doAssert task.prepareMineCargo(full) and task.minePhase == mnReturnSurface
  actor = full
  for slot in 1..5: actor.inventory[slot] = InvItem(slot: slot, item: "shears", count: 1)
  task.startMiningResource(actor,"cobblestone",32)
  doAssert task.prepareMineCargo(actor) and task.mineCargo.item == "shears"

block signedFlatElbow:
  let at = ActorView(x: 12.5, y: 24, z: -325.5, onGround: true, health: 20)
  var task = BotTask(kind:tkMineResource,minePhase:mnShaftCheck,mineHome:some((-30,64,-340)),
    mineSign:some((-19,56,-327)),mineDirX:1,mineTargetY:23,mineDropItem:"cobblestone",
    mineWaypoints: @[(11,25,-326),(12,24,-326)])
  let terrain = "13,22,-326,stone;13,23,-326,stone;13,24,-326,stone;" &
                "12,23,-325,stone;12,22,-325,stone"
  task.handleMineReply(at,"region",terrain)
  doAssert task.minePhase == mnShaftStep and task.mineNextPos == (12,24,-325)
  doAssert task.clearCells.len == 0 and task.mineRampEndPos.isNone

block groundedBeforeCentering:
  let tread: BlockPos = (12,24,-326)
  let landed = ActorView(tick: 10, x: 12.08, y: 24, z: -325.5, onGround: true, health: 20)
  var task = BotTask(kind:tkMineResource,minePhase:mnShaftStep,mineDropItem:"cobblestone",targetCount:16,
    mineSign:some((-19,56,-327)),mineNextPos:tread,mineTargetY:52,deadlineTick:100,
    mineLight:MineLight(pos:some(tread),phase:mlReady,checked:10))
  task.nav = initNav(12.5,24,-325.5)
  task.nav.radius = 0.18
  var input = neutralInput(0,0)
  var q: Option[BotQueryReq]
  task.stepMiningResource(landed,input,q,initTable[string,int32]())
  doAssert task.minePhase == mnShaftCheck and task.mineWaypoints == @[tread]
  doAssert not input.jump
  let airborne = ActorView(x: 12.42, y: 24.12, z: -325.5)
  task.minePhase = mnShaftStep
  for i in 1..13: doAssert not task.onLanding(airborne,24)
  doAssert task.minePhase == mnShaftStep and not airborne.onSignedTread(tread)

block floodedSoftmaxLane:
  let dry = ActorView(x: 1.5, y: 51, z: -324.5, onGround: true)
  let flood = ActorView(x: 2.5, y: 49, z: -324.5, inWater: true, headInWater: true)
  var task = BotTask(kind:tkMineResource,minePhase:mnShaftStep,mineHome:some((-30,64,-340)),
    mineSign:some((-19,56,-327)),mineDropItem:"cobblestone",mineWaypoints: @[(-20,56,-326),(1,51,-325)])
  doAssert not task.retreatFloodedFlight(dry)
  doAssert task.retreatFloodedFlight(flood)
  doAssert task.minePhase == mnReturnSurface and task.mineWaypoints[^1] == (1,51,-325)
  doAssert task.nav.targetX == 1.5 and task.nav.targetY == 51 and task.clearCells.len == 0

block signedRampContinuation:
  # Softmax ramp (-28,63,-325)..(-13,48,-325) hits solid natural andesite at (-12,47,-325) below base depth (#118).
  var task = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 1, mineDirZ: 0,
    mineHome: some((-30, 64, -340)), mineSign: some((-21, 59, -326)), mineTargetY: 16,
    mineWaypoints: @[(-28, 63, -325), (-20, 55, -325), (-14, 49, -325), (-13, 48, -325)])
  let bottom = ActorView(x: -12.5, y: 48.0, z: -324.5, health: 20.0, onGround: true)
  var cells: seq[string]
  for x in -14.. -11:
    for y in 45..52:
      for z in -326.. -324:
        if x == -13 and y in 47..48 and z == -324:
          # Real Softmax cobblestone retaining wall right beside the bottom step (-13,48,-325).
          cells.add &"{x},{y},{z},cobblestone"
        elif x == -12 and y in 47..50 and z == -325:
          cells.add &"{x},{y},{z},andesite"
        elif y <= 46:
          cells.add &"{x},{y},{z},stone"
  task.handleMineReply(bottom, "region", cells.join(";"))
  doAssert task.mineRampEndPos == some((-13, 48, -325)), "expected signed ramp continuation at natural rock"
  doAssert task.minePhase == mnShaftDig and task.clearCells.len > 0
  # Retaining wall cobblestone and player ramp steps stay 100% locked forever!
  doAssert (-13, 47, -324) notin task.clearCells and (-13, 48, -324) notin task.clearCells
  # Finishing mnShaftDig on a signed-mine continuation must set nav.radius <= 0.20 to clear the 0.30 trailing lip.
  task.deadlineTick = 100
  task.mineLight = MineLight(pos: some((-13, 48, -325)), phase: mlReady, checked: 0)
  task.clearIdx = task.clearCells.len
  var digInput = neutralInput(0, 0)
  var digQuery: Option[BotQueryReq]
  task.stepMiningResource(bottom, digInput, digQuery, initTable[string, int32]())
  doAssert task.minePhase == mnShaftStep and task.nav.radius <= 0.20
  # Entire player-built ramp at/behind (-13,48,-325) stays locked forever!
  doAssert task.protectedDig((-13, 48, -325), "stone")
  doAssert task.protectedDig((-13, 47, -325), "stone")
  doAssert task.protectedDig((-20, 55, -325), "stone")
  # Natural rock strictly ahead of (-13,48,-325) is allowed.
  doAssert not task.protectedDig((-12, 47, -325), "andesite")

block structuredBranchPattern:
  var task = BotTask(kind: tkMineResource, mineDirX: 1, mineDirZ: 0, mineTargetY: 16)
  # Initialize main gallery spine at (0, 16, 0).
  doAssert not task.structuredBranchStep((0, 16, 0))
  # Steps 1, 2 stay on main spine (+X).
  doAssert not task.structuredBranchStep((1, 16, 0))
  doAssert not task.structuredBranchStep((2, 16, 0))
  # Step 3 opens first perpendicular side branch (+Z).
  doAssert task.structuredBranchStep((3, 16, 0))
  doAssert (task.mineDirX, task.mineDirZ) == (0, 1)
  # Walk 6 blocks into side branch, then reverse cleanly back to spine.
  for s in 1..5:
    doAssert not task.structuredBranchStep((3, 16, s))
  doAssert task.structuredBranchStep((3, 16, 6))
  doAssert (task.mineDirX, task.mineDirZ) == (0, -1)
  for s in countdown(5, 1):
    doAssert not task.structuredBranchStep((3, 16, s))
  doAssert task.structuredBranchStep((3, 16, 0))
  doAssert (task.mineDirX, task.mineDirZ) == (1, 0)
  # Next branch at X=6 alternates to opposite side (-Z).
  doAssert task.structuredBranchStep((6, 16, 0))
  doAssert (task.mineDirX, task.mineDirZ) == (0, -1)

block walkBackNarrowRetryAndDepth:
  # Narrow-radius return stairs must retry transient nav stalls (up to 3x) instead of 1-strike aborting (#118).
  var task = BotTask(kind: tkMineResource, minePhase: mnReturnSurface,
    mineSign: some((-21, 59, -326)), mineWaypoints: @[(-28, 63, -325), (-15, 51, -325), (-14, 50, -325)])
  task.nav = initNav(-13.5, 50.0, -324.5, 0.4)
  task.nav.failed = true
  let climber = ActorView(x: -14.5, y: 50.0, z: -324.5, health: 20.0, onGround: true)
  var inp = neutralInput(0, 0)
  var req: Option[BotQueryReq]
  task.walkBack(climber, inp, req)
  doAssert not task.finished and task.chopTicks == 1 and task.mineWaypoints.len == 3
  task.nav.failed = true
  task.walkBack(climber, inp, req)
  doAssert not task.finished and task.chopTicks == 2 and task.mineWaypoints.len == 3
  task.nav.failed = true
  task.walkBack(climber, inp, req)
  doAssert task.finished and not task.ok and "return stairs are obstructed" in task.message
  # Grounded depth telemetry records the deepest onGround=true position.
  task.recordMineDepth(ActorView(x: -8.5, y: 45.0, z: -324.5, onGround: false))
  doAssert not task.mineDeepestGrounded
  task.recordMineDepth(ActorView(x: -8.5, y: 45.0, z: -324.5, onGround: true))
  doAssert task.mineDeepestGrounded and task.mineDeepestPos == (-9, 45, -325)
  doAssert "deepest=-9,45,-325 onGround=true" in task.depthSummary(ActorView(x: -27.5, y: 64.0, z: -324.5, onGround: true))
  # Deep spiral crossing 24 blocks beneath an upper ramp step must be allowed while step.y-2 stays locked.
  var deep = BotTask(kind: tkMineResource, mineWaypoints: @[(-20, 55, -325)])
  doAssert deep.protectedTravel((-20, 53, -325))
  doAssert not deep.protectedTravel((-20, 31, -325))
  # At mineTargetY (e.g. coal Y=48), mnShaftCheck must query down to by-4 (so ny-2=45 is visible),
  # and an already-open descending step ahead (or around a 90-degree spiral corner) must be walked down.
  var coalOpen = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 1, mineDirZ: 0,
    mineHome: some((-30, 64, -340)), mineSign: some((-21, 59, -326)), mineTargetY: 48, targetCount: 4, deadlineTick: 9999,
    mineLight: MineLight(pos: some((-12, 48, -325)), phase: mlReady, checked: 0),
    mineWaypoints: @[(-14, 50, -325), (-13, 49, -325), (-12, 48, -325)])
  let at48 = ActorView(x: -11.5, y: 48.0, z: -324.5, health: 20.0, onGround: true,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1, slot: 0)])
  var inp2: ActorInput
  var q2: Option[BotQueryReq]
  coalOpen.stepMiningResource(at48, inp2, q2, initTable[string, int32]())
  doAssert q2.isSome and q2.get().kind == "region" and ",44," in q2.get().payload,
    "mnShaftCheck must include ny-2=45..44 when checking open descending steps at mineTargetY"
  coalOpen.handleMineReply(at48, "region",
    "-11,44,-325,stone;-11,45,-325,stone;-11,46,-325,stone;-11,47,-325,air;-11,48,-325,air;-11,49,-325,air")
  doAssert coalOpen.minePhase == mnShaftStep and coalOpen.mineNextPos == (-11, 47, -325)
  # 90-degree spiral corner at Y=45: stone wall ahead (-8,45,-325), open descending step south (-9,44,-324).
  var spiral = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 1, mineDirZ: 0,
    mineHome: some((-30, 64, -340)), mineSign: some((-21, 59, -326)), mineTargetY: 48,
    mineWaypoints: @[(-12, 48, -325), (-11, 47, -325), (-10, 46, -325), (-9, 45, -325)])
  let at45 = ActorView(x: -8.5, y: 45.0, z: -324.5, health: 20.0, onGround: true)
  spiral.handleMineReply(at45, "region",
    "-8,45,-325,stone;-9,41,-324,stone;-9,42,-324,stone;-9,43,-324,stone;-9,44,-324,air;-9,45,-324,air;-9,46,-324,air")
  doAssert spiral.minePhase == mnShaftStep and spiral.mineDirX == 0 and spiral.mineDirZ == 1 and
    spiral.mineNextPos == (-9, 44, -324)
  # Ore vein flood-fill must NEVER excavate below the next step's floor (ny-1) and trap the miner in a pit (#118).
  var veinPit = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 1, mineDirZ: 0,
    mineHome: some((-30, 64, -340)), mineSign: some((-21, 59, -326)), mineRampEndPos: some((-13, 49, -325)),
    mineTargetY: 38, targetCount: 4, mineBlocks: @["coal_ore"], mineDropItem: "coal",
    mineWaypoints: @[(-11, 39, -315)])
  let at39 = ActorView(x: -10.5, y: 39.0, z: -314.5, health: 20.0, onGround: true)
  veinPit.handleMineReply(at39, "region",
    "-10,36,-315,stone;-10,37,-315,coal_ore;-10,38,-315,coal_ore;-10,39,-315,coal_ore;-10,40,-315,stone;-9,37,-315,coal_ore;-9,38,-315,coal_ore")
  doAssert veinPit.minePhase == mnShaftDig and (-10, 38, -315) in veinPit.clearCells
  for c in veinPit.clearCells:
    doAssert c.y >= 38, "vein flood-fill must never dig below next-step floor ny=38: " & $c

block depositReportingAndMultiHopApproach:
  # Reproduces Softmax mineDone624: deposit moves 5 coal while reply-tick snapshot still shows carried=14 (start=9).
  # Must finish immediately with exact chest destination and NEVER falsely claim "holding it for you".
  var dep = BotTask(kind: tkMineResource, minePhase: mnDepositOut, mineDropItem: "coal",
    mineStartCount: 9, mineGained: 5, targetChest: some((-22, 67, -348)),
    mineDeepestPos: (-11, 38, -312), mineDeepestGrounded: true)
  let staleAfter = ActorView(x: -20.5, y: 67.0, z: -347.5, health: 20.0, onGround: true,
    inventory: @[InvItem(item: "coal", count: 14, slot: 0)])
  dep.handleMineReply(staleAfter, "interact", """{"ok":true,"moved":5}""")
  doAssert dep.finished and dep.ok and dep.mineDeposited == 5
  doAssert "stored 5 in chest (-22,67,-348)" in dep.message and "holding" notin dep.message,
    "unexpected deposit report: " & dep.message
  let
    full: BlockPos = (-22, 67, -350)
    alternate: BlockPos = (-22, 67, -349)
    load = ActorView(x: -20.5, y: 67, z: -349.5, onGround: true,
      inventory: @[InvItem(item: "cobblestone", count: 24, slot: 0)])
  var overflow = BotTask(kind: tkMineResource, minePhase: mnDepositOut,
    mineDropItem: "cobblestone", mineStartCount: 10, mineGained: 14, targetChest: some(full),
    chests: @[ChestInfo(pos: full, labels: @["Stone & Building"]),
      ChestInfo(pos: alternate, labels: @["Stone & Soil"]),
      ChestInfo(pos: (-20, 67, -349), labels: @["Wood"])])
  overflow.handleMineReply(load, "interact", """{"ok":true,"moved":0}""")
  doAssert overflow.minePhase == mnWalkChestOut and overflow.targetChest == some(alternate)
  doAssert not overflow.finished and overflow.mineDeposited == 0
  overflow.minePhase = mnDepositOut
  overflow.handleMineReply(load, "interact", """{"ok":true,"moved":14}""")
  doAssert overflow.finished and overflow.mineDeposited == 14 and overflow.mineDepositChest == some(alternate)
  doAssert "holding" notin overflow.message
  # Fallback with zero carried gain and zero deposit must NEVER claim "holding".
  var noGain = BotTask(kind: tkMineResource, minePhase: mnFindChestOut, mineDropItem: "coal",
    mineStartCount: 9, mineGained: 5)
  let nineCoal = ActorView(x: -20.5, y: 67.0, z: -347.5, health: 20.0, onGround: true,
    inventory: @[InvItem(item: "coal", count: 9, slot: 0)])
  noGain.handleMineReply(nineCoal, "craftIngredients", """{"ok":true,"chests":[]}""")
  doAssert noGain.finished and not noGain.ok and "holding" notin noGain.message

  # Snowhaven's signed mine is a direct path probe from base. A partial ravine
  # route (or even a complete route through the lower lane) cannot move the miner.
  var farMine = BotTask(kind: tkMineResource, minePhase: mnWalkShaft, mineSign: some((-38, 69, 10)),
    nav: initNav(-37.5, 69.0, 10.5, 2.5))
  let inBase = ActorView(x: -3.0, y: 66.0, z: 6.0, health: 20.0, onGround: true)
  var hopIn: ActorInput
  var hopQ: Option[BotQueryReq]
  farMine.walkToShaft(inBase, hopIn, hopQ)
  doAssert hopQ.isSome and hopIn.forward == 0 and not farMine.finished
  doAssert (farMine.nav.targetX, farMine.nav.targetY, farMine.nav.targetZ) == (-37.5, 69.0, 10.5)
  farMine.nav.applyPathReply(
    """{"ok":true,"reached":false,"nodes":[{"x":-3,"y":66,"z":6},{"x":-4.5,"y":65,"z":6.5}]}""", 10)
  hopQ.reset()
  farMine.walkToShaft(inBase, hopIn, hopQ)
  doAssert hopIn.forward == 0 and farMine.mineShaftRetries == 0
  farMine.nav.applyPathReply(
    """{"ok":true,"reached":true,"nodes":[{"x":-3,"y":66,"z":6},{"x":-38.5,"y":47,"z":13.5}]}""", 11)
  farMine.walkToShaft(inBase, hopIn, hopQ)
  doAssert hopIn.forward == 0 and not farMine.finished and farMine.mineShaftRetries == 1 and not farMine.nav.failed
  farMine.nav.applyPathReply(
    """{"ok":true,"reached":true,"nodes":[{"x":-3,"y":66,"z":6},{"x":-3.5,"y":62,"z":4.5}]}""", 12)
  farMine.walkToShaft(inBase, hopIn, hopQ)
  doAssert hopIn.forward == 0 and farMine.mineShaftRetries == 2
  farMine.nav.applyPathReply(
    """{"ok":true,"reached":true,"nodes":[{"x":-3,"y":66,"z":6},{"x":-3.5,"y":64,"z":7.5},{"x":-3.5,"y":62,"z":8.5},{"x":-3.5,"y":64,"z":9.5}]}""", 13)
  farMine.walkToShaft(inBase, hopIn, hopQ)
  doAssert hopIn.forward > 0

  var distantMine = BotTask(kind: tkMineResource, minePhase: mnWalkShaft, mineSign: some((-38, 69, 10)),
    nav: initNav(-37.5, 69.0, 10.5, 2.5))
  let farFromMine = ActorView(x: 14.5, y: 71.0, z: 6.5, health: 20.0, onGround: true)
  hopQ.reset()
  distantMine.walkToShaft(farFromMine, hopIn, hopQ)
  doAssert hopQ.isSome and hopIn.forward == 0
  doAssert dist2(farFromMine.x, farFromMine.z, distantMine.nav.targetX, distantMine.nav.targetZ) <= 32.01

  # The Softmax sign hangs below the upper lane. Survey the intact flight from
  # nearby ground before targeting the sign's own inaccessible elevation.
  var softEntry = BotTask(kind: tkMineResource, minePhase: mnWalkShaft, mineSign: some((-19, 56, -327)),
    mineHome: some((-30, 64, -340)), nav: initNav(-18.5, 56.0, -326.5, 2.5), deadlineTick: 9999)
  let upperLane = ActorView(x: -18.5, y: 67.0, z: -335.5, health: 20.0, onGround: true)
  let eastYard = ActorView(x: -16.5, y: 67.0, z: -346.5, health: 20.0, onGround: true)
  hopQ.reset()
  hopIn = ActorInput()
  softEntry.walkToShaft(eastYard, hopIn, hopQ)
  doAssert softEntry.minePhase == mnWalkShaft and hopQ.isSome and hopIn.forward == 0
  softEntry.nav = initNav(-18.5, 56.0, -326.5, 2.5)
  hopQ.reset()
  softEntry.walkToShaft(upperLane, hopIn, hopQ)
  doAssert softEntry.minePhase == mnPickShaft and hopQ.isNone and hopIn.forward == 0
  softEntry.stepMiningResource(upperLane, hopIn, hopQ, initTable[string, int32]())
  doAssert hopQ.isSome and hopQ.get().payload == "-26,46,-334,-12,61,-320"
  let unreachable: BlockPos = (-21,59,-326)
  softEntry.minePhase = mnWalkShaft
  softEntry.mineWaypoints = @[unreachable]
  softEntry.nav = initNav(-20.5,59,-325.5,0.4)
  softEntry.nav.failed = true
  hopQ.reset()
  softEntry.walkToShaft(upperLane, hopIn, hopQ)
  doAssert softEntry.minePhase == mnWalkShaft and softEntry.mineWaypoints == @[unreachable]
  doAssert softEntry.mineShaftRetries == 1
  softEntry.nav.failed = true
  softEntry.walkToShaft(upperLane, hopIn, hopQ)
  doAssert softEntry.minePhase == mnPickShaft and softEntry.mineWaypoints.len == 0
  doAssert softEntry.skippedTrees == @[unreachable] and softEntry.mineShaftRetries == 2

  # Snowhaven signed mine (-38,69,10) under hilltop: arriving at Y=72 above the sign must still find
  # the descending -X staircase along Z=11 (floor Y=68..65) by centering mnPickShaft on the sign (#118).
  var hillPick = BotTask(kind: tkMineResource, minePhase: mnPickShaft, mineSign: some((-38, 69, 10)),
    mineHome: some((-3, 71, 6)), targetCount: 4, deadlineTick: 9999)
  let onHill = ActorView(x: -36.5, y: 72.0, z: 10.5, health: 20.0, onGround: true)
  var pickQ: Option[BotQueryReq]
  hillPick.stepMiningResource(onHill, hopIn, pickQ, initTable[string, int32]())
  doAssert pickQ.isSome and "-45,59,3,-31,74,17" == pickQ.get().payload
  var stairCells: seq[string]
  for s in 0..3:
    let sx = -35 - s
    let sy = 68 - s
    stairCells.add &"{sx},{sy},11,stone"
    stairCells.add &"{sx},{sy - 1},11,stone"
  hillPick.handleMineReply(onHill, "region", stairCells.join(";"))
  doAssert not hillPick.finished and hillPick.minePhase == mnWalkShaft and
    hillPick.mineDirX == -1 and hillPick.mineDirZ == 0 and hillPick.mineWaypoints == @[(-35, 69, 11)]
  # Finishing an intermediate hop toward mineWaypoints[0] must set tight radius (<= 0.35) so the bot steps
  # onto the actual stair tread instead of stopping 1.2 blocks short on the upper grass rim (#118).
  hillPick.nav = initNav(-31.0, -999.0, 11.5, 4.0)
  hillPick.walkToShaft(ActorView(x: -31.5, y: 71.0, z: 11.5, health: 20.0, onGround: true), hopIn, pickQ)
  doAssert not hillPick.finished and hillPick.minePhase == mnWalkShaft and hillPick.nav.radius <= 0.35 and
    abs(hillPick.nav.targetX - (-34.5)) < 0.01 and abs(hillPick.nav.targetY - 69.0) < 0.01

  # Snowhaven signed mine tread (-44,59,11) is solid andesite bridging a natural cave pocket (-44,58,11=air):
  # walking over rigid rock treads without lava/water below is safe, while dirt over air still rejects (#118).
  var rockBridge = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 48, targetCount: 4,
    mineWaypoints: @[(-42, 62, 11), (-43, 61, 11)])
  let at61 = ActorView(x: -42.5, y: 61.0, z: 11.5, health: 20.0, onGround: true)
  rockBridge.handleMineReply(at61, "region", "-44,58,11,air;-44,59,11,andesite;-44,60,11,air;-44,61,11,air;-44,62,11,air")
  doAssert rockBridge.minePhase == mnShaftStep and rockBridge.mineNextPos == (-44, 60, 11)
  var dirtBridge = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 48, targetCount: 4,
    mineWaypoints: @[(-42, 62, 11), (-43, 61, 11)])
  dirtBridge.handleMineReply(at61, "region", "-44,58,11,air;-44,59,11,dirt;-44,60,11,air;-44,61,11,air;-44,62,11,air")
  doAssert dirtBridge.minePhase == mnReturnSurface and "Unsupported marked stair" in dirtBridge.status

  # Snowhaven signed mine gravel treads (-66..-68,37..35,11) supported by gravel/stone must walk cleanly
  # below mineTargetY, while floating gravel over air must still reject (#118).
  var gravelStep = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 48, targetCount: 4,
    mineWaypoints: @[(-64, 40, 11), (-65, 39, 11)])
  let at39 = ActorView(x: -64.5, y: 39.0, z: 11.5, health: 20.0, onGround: true)
  gravelStep.handleMineReply(at39, "region", "-66,36,11,gravel;-66,37,11,gravel;-66,38,11,air;-66,39,11,air;-66,40,11,air")
  doAssert gravelStep.minePhase == mnShaftStep and gravelStep.mineNextPos == (-66, 38, 11)
  var floatingGravel = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 30, targetCount: 4,
    mineWaypoints: @[(-64, 40, 11), (-65, 39, 11)])
  floatingGravel.handleMineReply(at39, "region", "-66,36,11,air;-66,37,11,gravel;-66,38,11,air;-66,39,11,air;-66,40,11,air")
  doAssert floatingGravel.minePhase == mnReturnSurface and "Unsupported marked stair" in floatingGravel.status

  # Open flat landing inside a signed mine (-74,30,11 -> -75,30,11) walks without digging; hitting natural
  # rock at the bottom (-88,19,11 -> -89,19,11) locks mineRampEndPos so ramp stays protected while mining ahead.
  var flatLanding = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 48, targetCount: 4,
    mineWaypoints: @[(-72, 32, 11), (-73, 31, 11), (-74, 30, 11)])
  let at30 = ActorView(x: -73.5, y: 30.0, z: 11.5, health: 20.0, onGround: true)
  flatLanding.handleMineReply(at30, "region", "-75,28,11,dirt;-75,29,11,dirt;-75,30,11,air;-75,31,11,air;-75,32,11,air")
  doAssert flatLanding.minePhase == mnShaftStep and flatLanding.mineNextPos == (-75, 30, 11) and flatLanding.mineRampEndPos.isNone

  var bottomWall = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 48, targetCount: 4,
    mineBlocks: @["coal_ore"], mineDropItem: "coal",
    mineWaypoints: @[(-86, 19, 11), (-87, 19, 11), (-88, 19, 11)])
  let at19 = ActorView(x: -87.5, y: 19.0, z: 11.5, health: 20.0, onGround: true)
  bottomWall.handleMineReply(at19, "region",
    "-89,18,11,stone;-89,19,11,stone;-89,20,11,stone;-89,21,11,stone;-88,18,11,stone")
  doAssert bottomWall.mineRampEndPos == some((-88, 19, 11)) and bottomWall.minePhase == mnShaftDig and
    bottomWall.protectedDig((-88, 19, 11), "stone") and not bottomWall.protectedDig((-89, 19, 11), "stone")

  # Walking down a signed staircase below mineTargetY must NEVER let structuredBranchStep turn
  # mineDir sideways/180 degrees inside the marked flight; and returning along a flat horizontal
  # side-branch (mineBranchReturning=true) must not falsely trip the staircase reversal guard (#118).
  var markedNoBranch = BotTask(kind: tkMineResource, minePhase: mnShaftStep, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: 48, targetCount: 4,
    mineNextPos: (-86, 18, 11), nav: initNav(-85.5, 18.0, 11.5, 0.4), deadlineTick: 9999,
    mineWaypoints: @[(-84, 20, 11), (-85, 19, 11)])
  var bIn: ActorInput
  var bQ: Option[BotQueryReq]
  markedNoBranch.stepMiningResource(ActorView(x: -85.5, y: 18.0, z: 11.5, health: 20.0, onGround: true),
    bIn, bQ, initTable[string, int32]())
  doAssert markedNoBranch.mineDirX == -1 and markedNoBranch.mineDirZ == 0 and markedNoBranch.mineBranchOrigin.isNone
  var branchReturn = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 0, mineDirZ: -1,
    mineLastDirX: 0, mineLastDirZ: 1, mineBranchReturning: true, mineTargetY: 16,
    mineWaypoints: @[(-90, 16, 11), (-90, 16, 17)])
  branchReturn.handleMineReply(ActorView(x: -89.5, y: 16.0, z: 17.5, health: 20.0, onGround: true),
    "region", "-90,15,16,stone;-90,16,16,air;-90,17,16,air")
  doAssert branchReturn.minePhase == mnShaftStep and branchReturn.mineNextPos == (-90, 16, 16)

  # Unoccluded ceiling ore directly above our current cell (bx,by+2,bz) must be seeded into clearCells (#118).
  var overheadOre = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 0, mineDirZ: 1,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineRampEndPos: some((-106, -2, 11)),
    mineRampDir: (-1, 0), mineTargetY: 16, targetCount: 4,
    mineBlocks: @["iron_ore", "deepslate_iron_ore"], mineDropItem: "raw_iron",
    mineWaypoints: @[(-105, -2, 35), (-105, -2, 36)])
  let underIron = ActorView(x: -104.5, y: -2.0, z: 36.5, health: 20.0, onGround: true,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1, slot: 0)])
  overheadOre.handleMineReply(underIron, "region",
    "-105,-3,37,granite;-105,-2,37,granite;-105,-1,37,granite;-105,0,36,iron_ore;-105,1,36,iron_ore")
  doAssert overheadOre.minePhase == mnShaftDig and (-105, 0, 36) in overheadOre.clearCells and
    (-105, 1, 36) in overheadOre.clearCells

  # mnBranchScan must ignore ore behind mineRampEndPos (e.g. (-98,1,3) east of Snowhaven (-106,-2,11)),
  # and turning toward the protected ramp past mineRampEndPos must steer forward into fresh rock instead
  # of aborting to surface (#118).
  var scanGuard = BotTask(kind: tkMineResource, minePhase: mnBranchScan, mineDirX: 0, mineDirZ: -1,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)),
    mineRampEndPos: some((-106, -2, 11)), mineRampDir: (-1, 0),
    mineTargetY: 16, mineBlocks: @["iron_ore"], mineDropItem: "raw_iron")
  let atDeep = ActorView(x: -106.5, y: -2.0, z: 10.5, health: 20.0, onGround: true)
  scanGuard.handleMineReply(atDeep, "findBlocks",
    """{"rows":[{"x":-98,"y":1,"z":3},{"x":-112,"y":-1,"z":10}]}""")
  doAssert scanGuard.targetPos == (-112, -1, 10)
  var turnAway = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: 1, mineDirZ: 0,
    mineLastDirX: 0, mineLastDirZ: -1, mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)),
    mineRampEndPos: some((-106, -2, 11)), mineRampDir: (-1, 0), mineTargetY: 16,
    mineWaypoints: @[(-106, -2, 11), (-107, -2, 11), (-107, -2, 10)])
  turnAway.handleMineReply(atDeep, "region",
    "-106,-3,10,deepslate;-106,-2,10,deepslate;-106,-1,10,deepslate")
  doAssert turnAway.minePhase == mnShaftCheck and turnAway.mineDirX == -1 and turnAway.mineDirZ == 0 and
    turnAway.clearCells.len == 0

  # Surface return after leaving the marked flight uses a verified direct path
  # and tries lateral gate approaches if the first route descends into the ravine.
  var retHome = BotTask(kind: tkMineResource, minePhase: mnReturnSurface,
    mineHome: some((0, 71, 10)), mineSign: some((-38, 69, 10)),
    mineWaypoints: @[(0, 71, 10)], nav: initNav(0.5, 71.0, 10.5, 2.5))
  let atExit = ActorView(x: -31.0, y: 72.0, z: 3.0, health: 20.0, onGround: true)
  var retIn: ActorInput
  var retQ: Option[BotQueryReq]
  retHome.walkBack(atExit, retIn, retQ)
  doAssert not retHome.finished and retQ.isSome and retIn.forward == 0
  doAssert (retHome.nav.targetX, retHome.nav.targetY, retHome.nav.targetZ) == (0.5, 71.0, 10.5)
  retHome.nav.applyPathReply(
    """{"ok":true,"reached":true,"nodes":[{"x":-30.5,"y":72,"z":3.5},{"x":-25.5,"y":42,"z":24.5}]}""", 11)
  retQ.reset()
  retHome.walkBack(atExit, retIn, retQ)
  doAssert not retHome.finished and retHome.mineShaftRetries == 1 and not retHome.nav.failed and retIn.forward == 0
  retHome.nav.applyPathReply(
    """{"ok":true,"reached":true,"nodes":[{"x":-30.5,"y":72,"z":3.5},{"x":-31,"y":72,"z":5.5}]}""", 12)
  retHome.walkBack(atExit, retIn, retQ)
  doAssert retIn.forward > 0

  # Interrupt the recorded return, then resume from the real pending waypoint instead of (0,0,0).
  retHome.mineWaypoints.add (-33, 67, 11)
  retHome.mineGained = 10
  retHome.waitingQueryId = 123
  retHome.prepareResumedTask(60)
  doAssert retHome.waitingQueryId == 0 and retHome.mineGained == 10
  doAssert (retHome.nav.targetX, retHome.nav.targetY, retHome.nav.targetZ) == (-32.5, 67.0, 11.5)

block undergroundEscapeAndReturnSafety:
  # 1. Exact Snowhaven chasm replay (#131, #134): Wayfarer at (-159,-8,13), solid deepslate floor Y=-9
  #    at X=-161..-156, Z=10..15 (with air void at X=-162,Y=-9), overhead mineSteps tunnel (-161..-157,-3,11).
  var shBlocks: Table[BlockPos, string]
  for x in -165.. -153:
    for y in -10..4:
      for z in 7..17:
        shBlocks[(x, y, z)] = "deepslate"
  # Open natural cave chasm Y=-8..-4 around (-161..-158, Z=12..14) plus deep void under X=-162 (omitted air matches Java Queries.region).
  for x in -162.. -158:
    for y in -8.. -4:
      for z in 12..14:
        shBlocks.del((x, y, z))
  for y in -11.. -9:
    shBlocks.del((-162, y, 12))
    shBlocks.del((-162, y, 13))
  # Overhead signed mine tunnel at Z=11, Y=-3..-2 with solid Y=-4 floor.
  for x in -163.. -156:
    shBlocks[(x, -4, 11)] = "deepslate"
    shBlocks.del((x, -3, 11))
    shBlocks.del((x, -2, 11))
  # Open headroom connecting chasm top (-160,-4,12) into mine tunnel (-160,-3,11).
  shBlocks.del((-160, -3, 12))
  shBlocks.del((-160, -2, 12))
  let shRoute = @[(-38, 69, 10), (-157, -3, 11), (-158, -3, 11), (-159, -3, 11), (-160, -3, 11), (-161, -3, 11)]
  # Add the real Snowhaven lava waterfall on the west side (-166,-8,13..14) — planner must route away from lava!
  shBlocks[(-166, -8, 13)] = "lava"
  shBlocks[(-166, -8, 14)] = "lava"
  shBlocks[(-166, -7, 14)] = "lava"
  let shPlan = planUndergroundEscape(
    shBlocks, (-159, -8, 13), shRoute, some((-3, 71, 6)), none(BaseHull),
    some((-38, 69, 10)), hasPick = true, scaffoldCount = 201
  )
  doAssert shPlan.found and shPlan.joinedRoute and shPlan.targetPos.y == -3,
    "Snowhaven chasm must find solid-supported staircase up to overhead mineSteps: " & shPlan.reason
  var shPlaced = 0
  for st in shPlan.steps:
    doAssert st.pos.x >= -162, "must route away from west lava waterfall at X=-166: " & $st.pos
    for p in st.placeBlocks:
      inc shPlaced
      doAssert p.x != -162, "must never scaffold over air void at X=-162: " & $p
      doAssert p.z != 11, "must never overwrite protected mineSteps column Z=11: " & $p
  doAssert shPlaced >= 4, "Snowhaven chasm escape requires solid-supported scaffold stairs"
  # Verify ueWalkStep steps directly onto a verified solid stair even when distant cavern view.nearLava == true!
  var lavaStepTask = BotTask(
    kind: tkUndergroundEscape,
    deadlineTick: 500,
    tidyCenter: (-163, -8, 14),
    tidyBlocks: {(-164, -8, 14): "cobbled_deepslate"}.toTable,
    escapeState: EscapeState(phase: ueWalkStep, standPos: (-163,-8,14),
      steps: @[EscapeStep(pos: (-164, -7, 14))], stepIdx: 0)
  )
  var lavaView = ActorView(tick: 20, x: -162.5, y: -8.0, z: 14.5, onGround: true,
    nearLava: true, lavaRepelX: 1.0, carryingValuableGear: true)
  var lavaIn = neutralInput(0, 0)
  var lavaQ: Option[BotQueryReq]
  lavaStepTask.stepUndergroundEscape(lavaView, lavaIn, lavaQ)
  doAssert not lavaStepTask.finished and lavaIn.forward == 0 and lavaIn.jump
  lavaView.y = -6.83
  lavaView.onGround = false
  lavaIn = neutralInput(0, 0)
  lavaStepTask.stepUndergroundEscape(lavaView, lavaIn, lavaQ)
  doAssert not lavaStepTask.finished and lavaIn.forward > 0.5 and not lavaIn.jump
  # Verify uePlaceWalk detects player AABB shoulder overlap across block seam (-162.093 placing -162,-8,14)
  # and steps clear instead of firing a rejected placeBlock inside its own hitbox (#131).
  doAssert aabbOverlapsBlock(-162.093, -8.0, 14.659, (-162, -8, 14))
  doAssert not aabbOverlapsBlock(-162.5, -8.0, 14.5, (-162, -8, 14))
  var seamTask = BotTask(
    kind: tkUndergroundEscape,
    deadlineTick: 500,
    tidyCenter: (-163, -8, 14),
    tidyBlocks: {(-163, -9, 14): "deepslate", (-162, -9, 14): "deepslate"}.toTable,
    escapeState: EscapeState(phase: uePlaceWalk, standPos: (-163, -8, 14), placeQueue: @[(-162, -8, 14)])
  )
  let seamView = ActorView(tick: 20, x: -162.093, y: -8.0, z: 14.659, onGround: true,
    nearLava: true, lavaRepelX: 1.0, inventory: @[InvItem(item: "cobbled_deepslate", count: 64, slot: 0)])
  var seamIn = neutralInput(0, 0)
  var seamQ: Option[BotQueryReq]
  seamTask.stepUndergroundEscape(seamView, seamIn, seamQ)
  doAssert seamQ.isNone and seamTask.escapeState.phase == uePlaceWalk and seamIn.forward > 0.5,
    "uePlaceWalk must step clear of AABB seam overlap before issuing placeBlock"

  # 2. Exact Softmax staircase replay (#131, #134): Monofarer at (-18,1,-327), intact 6-step lit staircase
  #    along X=-18 up to mineSteps (-18,6,-321) (d^2=61 >= 36, previously skipped to mineSign at Y=56).
  var smBlocks: Table[BlockPos, string]
  for x in -22.. -14:
    for y in -1..12:
      for z in -330.. -318:
        smBlocks[(x, y, z)] = "stone"
  let smStairs: seq[BlockPos] = @[
    (-18, 1, -327), (-18, 2, -326), (-18, 3, -325),
    (-18, 4, -324), (-18, 5, -323), (-18, 6, -322), (-18, 6, -321)
  ]
  for sp in smStairs:
    smBlocks[(sp.x, sp.y - 1, sp.z)] = "stone"
    smBlocks[sp] = "air"
    smBlocks[(sp.x, sp.y + 1, sp.z)] = "air"
    smBlocks[(sp.x, sp.y + 2, sp.z)] = "air"
  smBlocks[(-18, 2, -326)] = "torch"
  let smRoute = @[(-19, 56, -327), (-18, 7, -320), (-18, 6, -321)]
  let smPlan = planUndergroundEscape(
    smBlocks, (-18, 1, -327), smRoute, some((-30, 64, -340)), none(BaseHull),
    some((-19, 56, -327)), hasPick = true, scaffoldCount = 64
  )
  doAssert smPlan.found and smPlan.joinedRoute and smPlan.targetPos == (-18, 6, -321),
    "Softmax staircase must rejoin mineSteps (-18,6,-321): " & smPlan.reason
  for st in smPlan.steps:
    doAssert st.placeBlocks.len == 0 and st.clearBlocks.len == 0,
      "Softmax intact staircase must require zero digging and zero block placement"

  # 3. Controlled natural-rock cutout allowed underground, while player planks and lava-adjacent rock are refused (#131).
  var digBlocks: Table[BlockPos, string]
  for x in 95..105:
    for y in 18..26:
      for z in 95..105:
        digBlocks[(x, y, z)] = "stone"
  for p in [(100, 20, 100), (100, 21, 100), (100, 22, 100),
            (102, 22, 100), (102, 23, 100), (101, 23, 100)]:
    digBlocks.del(p)
  # Route step (102,22,100) is open air, separated by 1 step of natural rock at (101,21,100)..(101,22,100).
  let rockPlan = planUndergroundEscape(
    digBlocks, (100, 20, 100), @[(102, 22, 100)], some((0, 71, 0)), none(BaseHull),
    none(BlockPos), hasPick = true, scaffoldCount = 16
  )
  doAssert rockPlan.found and rockPlan.joinedRoute and rockPlan.targetPos == (102, 22, 100) and
    rockPlan.steps[0].clearBlocks.len > 0
  # Replace blocking rock with player-placed oak_planks -> MUST NEVER clear (101,21,100)!
  var playerBlocks = digBlocks
  playerBlocks[(101, 21, 100)] = "oak_planks"
  let refusePlayer = planUndergroundEscape(
    playerBlocks, (100, 20, 100), @[(102, 22, 100)], some((0, 71, 0)), none(BaseHull),
    none(BlockPos), hasPick = true, scaffoldCount = 16, radius = 3
  )
  for st in refusePlayer.steps:
    doAssert (101, 21, 100) notin st.clearBlocks
  # Lava adjacent to blocking rock -> MUST NEVER clear (101,21,100)!
  var lavaBlocks = digBlocks
  lavaBlocks[(101, 21, 101)] = "lava"
  let refuseLava = planUndergroundEscape(
    lavaBlocks, (100, 20, 100), @[(102, 22, 100)], some((0, 71, 0)), none(BaseHull),
    none(BlockPos), hasPick = true, scaffoldCount = 16, radius = 3
  )
  for st in refuseLava.steps:
    doAssert (101, 21, 100) notin st.clearBlocks

  # 4. #132 Pre-descent supply verification & mid-mining return-route / displacement safety checks.
  let noPickView = ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "cobblestone", count: 32, slot: 0), InvItem(item: "torch", count: 8, slot: 1)])
  let noTorchView = ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1, slot: 0), InvItem(item: "cobblestone", count: 16, slot: 1)])
  let noScaffView = ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true,
    inventory: @[InvItem(item: "iron_pickaxe", count: 1, slot: 0), InvItem(item: "torch", count: 8, slot: 1)])
  let readyView = ActorView(x: 0.5, y: 64.0, z: 0.5, onGround: true,
    inventory: @[
      InvItem(item: "iron_pickaxe", count: 1, slot: 0),
      InvItem(item: "torch", count: 8, slot: 1),
      InvItem(item: "cobblestone", count: 16, slot: 2)
    ])
  doAssert not checkMiningReturnSupplies(noPickView, 1, true).ok
  let torchFail = checkMiningReturnSupplies(noTorchView, 1, true)
  doAssert not torchFail.ok and torchFail.reason.contains("Check base chests for torches")
  let scaffFail = checkMiningReturnSupplies(noScaffView, 1, true)
  doAssert not scaffFail.ok and scaffFail.reason.contains("recovery blocks")
  doAssert checkMiningReturnSupplies(readyView, 1, true).ok
  doAssert checkMiningReturnSupplies(noScaffView, 1, false).ok # shallow mining does not require deep scaffold reserve

  # 5. Live Snowhaven Dec-21 regression: NEVER plan a scaffold block onto a torch cell (placeBlock fails on torches!).
  var torchBlocks: Table[BlockPos, string]
  for x in -127 .. -120:
    for z in -13 .. -9:
      torchBlocks[(x, -3, z)] = "deepslate"
      for y in -2 .. 1:
        torchBlocks[(x, y, z)] = "air"
  torchBlocks[(-123, -2, -11)] = "torch"
  torchBlocks[(-122, -2, -11)] = "deepslate"
  torchBlocks[(-122, -1, -11)] = "air"
  torchBlocks[(-122, 0, -11)] = "air"
  let torchPlan = planUndergroundEscape(
    torchBlocks, (-124, -2, -11), @[(-122, -1, -11)], some((0, 71, 10)), none(BaseHull),
    none(BlockPos), hasPick = true, scaffoldCount = 16
  )
  doAssert torchPlan.found, "Should route around floor torch to climb onto (-122,-1,-11)"
  for st in torchPlan.steps:
    doAssert (-123, -2, -11) notin st.placeBlocks, "Must never attempt scaffold placement onto a torch"

  # 6. Live Snowhaven Dec-21 regression: on dy=+1 rock climbs, overhead ceiling (p.x,p.y+2,p.z)
  #    MUST be cleared BEFORE target upper headroom (n.x,n.y+1,n.z) so the ceiling never occludes the raycast!
  var ceilBlocks: Table[BlockPos, string]
  for x in -126 .. -122:
    for y in -1 .. 4:
      for z in -12 .. -7:
        ceilBlocks[(x, y, z)] = "deepslate"
  for p in [(-124, 0, -10), (-124, 1, -10), (-124, 2, -8), (-124, 3, -8)]:
    ceilBlocks[p] = "air"
  let ceilPlan = planUndergroundEscape(
    ceilBlocks, (-124, 0, -10), @[(-124, 2, -8)], some((0, 71, 10)), none(BaseHull),
    none(BlockPos), hasPick = true, scaffoldCount = 16
  )
  doAssert ceilPlan.found and ceilPlan.steps.len >= 1
  let firstClears = ceilPlan.steps[0].clearBlocks
  doAssert (-124, 2, -10) in firstClears and (-124, 2, -9) in firstClears
  doAssert firstClears.find((-124, 2, -10)) < firstClears.find((-124, 2, -9)),
    "Overhead ceiling must be cleared before upper target headroom"

  var walkCheck: Table[BlockPos, string]
  walkCheck[(10, 19, 10)] = "stone"
  walkCheck[(10, 20, 10)] = "air"
  walkCheck[(10, 21, 10)] = "air"
  walkCheck[(9, 21, 10)] = "air"
  doAssert verifyReturnStepWalkable(walkCheck, (9, 19, 10), (10, 20, 10)).ok
  doAssert not verifyReturnStepWalkable(walkCheck, (9, 14, 10), (10, 20, 10)).ok # displaced 6 blocks below!
  walkCheck[(10, 19, 10)] = "air"
  doAssert not verifyReturnStepWalkable(walkCheck, (9, 19, 10), (10, 20, 10)).ok
  walkCheck[(10, 19, 10)] = "stone"
  walkCheck[(10, 21, 10)] = "cobblestone"
  doAssert not verifyReturnStepWalkable(walkCheck, (9, 19, 10), (10, 20, 10)).ok
  walkCheck[(10, 21, 10)] = "lava"
  doAssert not verifyReturnStepWalkable(walkCheck, (9, 19, 10), (10, 20, 10)).ok

  # Mid-mining displacement (e.g. tkExtinguish dropping bot 5 blocks below last mineWaypoints) aborts to return!
  var displaced = BotTask(kind: tkMineResource, minePhase: mnShaftCheck, mineDirX: -1, mineDirZ: 0,
    mineHome: some((-3, 71, 6)), mineSign: some((-38, 69, 10)), mineTargetY: -10,
    mineWaypoints: @[(-159, -3, 11), (-160, -3, 11)])
  let droppedView = ActorView(x: -159.3, y: -8.0, z: 12.6, onGround: true)
  displaced.handleMineReply(droppedView, "region", "-160,-9,12,deepslate")
  doAssert displaced.minePhase == mnReturnSurface, "mid-mining displacement must abort mining and retreat"

block mineSkipsOreDirectlyUnderFeet:
  # #146: an ore block directly below the bot's feet must be skipped (never dig straight down).
  var task = BotTask(kind: tkMineResource, minePhase: mnInspect,
    mineDropItem: "iron_ore", candidates: @[(-20, 63, -30)], candidateIdx: 0)
  # floor(-19.5)=-20, floor(-29.5)=-30, so the block under the feet is (-20, 63, -30).
  let feetView = ActorView(tick: 10, x: -19.5, y: 64.0, z: -29.5, onGround: true)
  task.handleMineReply(feetView, "region", "-20,63,-30,iron_ore;-20,64,-30,air")
  doAssert (-20, 63, -30) in task.skippedTrees, "ore directly under feet must be skipped (never dig straight down)"

block mineRejectsLavaAdjacentOre:
  # #146: an ore block with lava adjacent must be rejected (deep lava check), not mined into.
  var task = BotTask(kind: tkMineResource, minePhase: mnInspect,
    mineDropItem: "iron_ore", candidates: @[(-20, 63, -30)], candidateIdx: 0)
  let deepView = ActorView(tick: 10, x: -20.5, y: 65.0, z: -30.5, onGround: true)
  task.handleMineReply(deepView, "region", "-20,63,-30,iron_ore;-20,64,-30,air;-20,62,-30,lava")
  doAssert (-20, 63, -30) in task.skippedTrees, "ore adjacent to lava must be rejected"

block mineSkipsOreDirectlyOverhead:
  # #146: an ore block directly above the bot's head (bx, by+2, bz) must be skipped,
  # so gravel/sand/lava never drops straight onto the bot from a straight-up dig.
  var task = BotTask(kind: tkMineResource, minePhase: mnInspect,
    mineDropItem: "iron_ore", candidates: @[(-20, 66, -30)], candidateIdx: 0)
  # floor(-19.5)=-20, floor(-29.5)=-30, floor(64)=64 -> head column block at y=66 is overHead.
  let headView = ActorView(tick: 10, x: -19.5, y: 64.0, z: -29.5, onGround: true)
  task.handleMineReply(headView, "region", "-20,66,-30,iron_ore;-20,65,-30,air")
  doAssert (-20, 66, -30) in task.skippedTrees, "ore directly overhead must be skipped (never dig straight up)"
