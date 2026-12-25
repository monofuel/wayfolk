## Unit checks for core A* navigation, survival blueprints, and unified bot action dispatch.

import
  std/[json, math, options, tables],
  navigation,
  bot/[blueprints, mining, nav, runner, types]

block routePlanning:
  var terrain = Terrain(low: (-2, 62, -2), high: (6, 67, 4))
  for x in -2..6:
    for z in -2..4:
      terrain.blocks[(x, 63, z)] = "stone"
  # Place a 2-high wall blocking the straight line at x=2, z=-1..1.
  for z in -1..1:
    terrain.blocks[(2, 64, z)] = "cobblestone"
    terrain.blocks[(2, 65, z)] = "cobblestone"
  let route = planRoute(terrain, (0, 64, 0), 4.5, 0.5, 0.5, 0)
  doAssert route.steps.len > 0, "expected a detour route around the wall"
  for step in route.steps:
    doAssert not (step.cell.x == 2 and step.cell.z in -1..1), "route passed through wall"

block buildingBlueprints:
  for kind in ["house", "crafting_building", "storage_building"]:
    let bp = resolveBlueprint(kind, "spruce")
    doAssert bp.cells.len > 30, "blueprint too small: " & kind
    let mats = materialCounts(bp)
    doAssert mats.getOrDefault("spruce_planks") > 0, "blueprint did not adapt wood species"
  doAssert materialCounts(resolveBlueprint("house")).getOrDefault("oak_door") == 1
  doAssert materialCounts(resolveBlueprint("crafting_building")).getOrDefault("crafting_table") == 1
  doAssert materialCounts(resolveBlueprint("storage_building")).getOrDefault("chest") >= 4

block unifiedActionDispatch:
  var task: BotTask
  let view = ActorView(tick: 10, name: "Wayfarer", x: 0.5, y: 64.0, z: 0.5)
  let r1 = dispatchActionJson(task, view, """{"action":"harvest_trees","count":12}""")
  doAssert r1.ok and task.kind == tkHarvestTrees and task.logsWanted == 12
  let r2 = dispatchActionJson(task, view, """{"action":"build","building":"storage_building"}""")
  doAssert r2.ok and task.kind == tkBuild and task.buildingKind == "storage_building"
  let r3 = dispatchActionJson(task, view, """{"action":"stop"}""")
  doAssert r3.ok and task.kind == tkNone

  # Verify Eye-of-Ender two-ray Stronghold triangulation math.
  let tri = triangulateRays(0.0, 0.0, 1.0, 1.0, 0.0, 200.0, 1.0, -1.0)
  doAssert tri.isSome
  doAssert abs(tri.get().x - 100.0) < 0.01 and abs(tri.get().z - 100.0) < 0.01
  # Parallel rays must return none.
  doAssert triangulateRays(0.0, 0.0, 1.0, 0.0, 0.0, 50.0, 1.0, 0.0).isNone
  # Cliff-direction mask check (bit 6 = +X direction).
  var cliffView = ActorView(cliffDirMask: 1'u8 shl 6)
  doAssert isCliffDirection(cliffView, 1.0, 0.0)
  doAssert not isCliffDirection(cliffView, -1.0, 0.0)

  # Walking down a 1-block-per-step staircase (no sheer cliff mask) must NOT hold sneak and freeze at the top.
  var stairNav = initNav(4.5, 58.0, 0.5, 1.0)
  stairNav.waypoints = @[PathPoint(x: 3.5, y: 60.0, z: 0.5)]
  let stairView = ActorView(tick: 10, x: 0.5, y: 64.0, z: 0.5, onGround: true, cliffDirMask: 0'u8)
  var stairIn = neutralInput(0, 0)
  var stairQ: Option[BotQueryReq]
  discard stepNav(stairView, stairNav, stairIn, stairQ)
  doAssert not stairIn.sneak and stairIn.forward > 0.5'f32, "stair descent must not edge-clamp sneak"

  # At Softmax X=-14.70 the old tread still supports the trailing edge.
  for tread in [false,true]:
    var
      descent = initNav(-13.5,50,-324.5,0.35)
      move = neutralInput(0,0)
    let edge = ActorView(tick: 10, x: -14.70, y: 52, z: -324.5, onGround: true,
      cliffDirMask: 1'u8 shl 6, overTread: tread)
    discard stepNav(edge,descent,move,stairQ)
    doAssert move.sneak != tread
    if tread: doAssert move.forward > 0 and not move.sprint

  # #146: a sheer >3-block drop (cliff mask set) must crouch-walk: sneak on, sprint off,
  # while a safe level step (no mask) keeps sneak off.
  block ledgeGuardCrouchWalksBigDrop:
    var
      bigDropNav = initNav(4.5, 64.0, 0.5, 1.0)
      bigDropIn = neutralInput(0, 0)
      bigDropQ: Option[BotQueryReq]
    bigDropNav.waypoints = @[PathPoint(x: 3.5, y: 64.0, z: 0.5)]
    let bigDropView = ActorView(tick: 10, x: 0.5, y: 64.0, z: 0.5, onGround: true,
      cliffDirMask: 1'u8 shl 6, overTread: true)
    discard stepNav(bigDropView, bigDropNav, bigDropIn, bigDropQ)
    doAssert bigDropIn.sneak and not bigDropIn.sprint, ">3-block drop must crouch-walk (sneak on, sprint off)"

  # A high farm destination still needs the intermediate two-block drop into the dry lane.
  for (complete,water) in [(false,false),(true,true),(true,false)]:
    var lowerLane = initNav(-27.5,70,-24.5,2.5)
    lowerLane.allowSurveyedDrop = true
    lowerLane.applyPathReply($(%*{"ok":true,"reached":complete,
      "nodes":[{"x": -15.5,"y":63,"z":3.5,"water":water}]}),10)
    let lower = ActorView(tick:10,x: -14.5,y:65,z:4.5,onGround:true,cliffDirMask:255)
    var move = neutralInput(0,0)
    stairQ = none(BotQueryReq)
    discard stepNav(lower,lowerLane,move,stairQ)
    doAssert move.sneak == (not complete or water)

  # Swimming sideways back-and-forth below a sheer cliff target must NOT loop forever even when
  # lateral drift > 0.8 blocks resets stuckTicks.
  var cliffWaterNav = initNav(29.5, 67.0, -8.5, 1.0)
  for t in 1..180:
    let wobbleX = 29.0 + (if (t div 20) mod 2 == 0: 0.0 else: 1.5)
    let wView = ActorView(tick: t.int64, x: wobbleX, y: 62.5, z: -12.2, inWater: true, blocked: true)
    var wIn = neutralInput(0, 0)
    var wQ: Option[BotQueryReq]
    discard stepNav(wView, cliffWaterNav, wIn, wQ)
    if cliffWaterNav.failed: break
  doAssert cliffWaterNav.failed, "water-cliff oscillation must fail cleanly via noProgressTicks"

block miningPickaxeAndAscent:
  # 1. Partial-stick pickaxe crafting: wanting 5 stone pickaxes with 5 sticks + 149 cobble
  #    must craft 2 stone pickaxes instead of aborting all-or-nothing.
  let invView = ActorView(
    tick: 101, x: 0.5, y: 64.0, z: 0.5,
    inventory: @[
      InvItem(item: "cobblestone", count: 149),
      InvItem(item: "stick", count: 5),
    ]
  )
  var ironTask: BotTask
  startMiningResource(ironTask, invView, "iron", 8, "")
  handleMineReply(ironTask, invView, "craftIngredients", """{"ok":true,"chests":[]}""")
  doAssert not ironTask.finished, "partial sticks must not abort iron mining: " & ironTask.message
  var craftedStonePicks = 0
  for step in ironTask.craftQueue:
    if step.item == "stone_pickaxe": craftedStonePicks += step.count
  doAssert craftedStonePicks == 2, "expected 2 stone pickaxes queued from 5 sticks, got " & $craftedStonePicks

  # An unmarked pit cannot authorize excavation. A saved return remains usable bare-handed.
  let deepView = ActorView(tick: 201, x: -33.3, y: 52.0, z: -349.3, onGround: true)
  var ascTask: BotTask
  startMiningResource(ascTask, deepView, "surface", 1, "")
  var ascIn = neutralInput(0, 0)
  var ascQ: Option[BotQueryReq]
  var emptyItems = initTable[string, int32]()
  stepMiningResource(ascTask, deepView, ascIn, ascQ, emptyItems)
  doAssert ascTask.finished and not ascTask.ok and not ascIn.mine and ascQ.isNone
  startMiningResource(ascTask, deepView, "surface", 1, "")
  ascTask.mineRoute = @[(-36,54,-350),(-35,53,-350),(-34,52,-350)]
  stepMiningResource(ascTask, deepView, ascIn, ascQ, emptyItems)
  doAssert not ascTask.finished and ascTask.minePhase == mnReturnSurface and not ascIn.mine

block shortHallLanding:
  # Softmax opens the far face from Z -352.5125. Arrival at -353.1394
  # still straddles the block, while -353.37 clears the leaf.
  var
    actor = ActorView(x: -18.5, y: 67, z: -352.5125, yaw: 180, tick: 170384,
      blocked: true, hasLook: true, look: (-19,68,-353), lookBlock: "oak_door")
    walk = initNav(-18.5,67,-353.5,0.45)
    action: ActorInput
    request: Option[BotQueryReq]
  doAssert not actor.stepNav(walk,action,request)
  doAssert action.use and walk.openedDoors.len == 1
  actor.blocked = false
  actor.hasLook = false
  actor.z = -353.1394
  inc actor.tick
  action = ActorInput()
  doAssert not actor.stepNav(walk,action,request)
  doAssert action.forward > 0 and not action.use
  actor.z = -353.37
  inc actor.tick
  action = ActorInput()
  for occupied in [true,false]:
    var guarded = walk
    if occupied: actor.players = @[PlayerInfo(x: -18.5,y: 67,z: -352.5)]
    else:
      actor.players.setLen(0)
      actor.nearPressurePlates = @[(-19,67,-354)]
    discard actor.stepNav(guarded,action,request)
    doAssert not action.use and (guarded.openedDoors.len == 0 or not guarded.openedDoors[0].closing)
  actor.nearPressurePlates.setLen(0)
  actor.vz = -0.10
  request = none(BotQueryReq)
  doAssert not actor.stepNav(walk,action,request)
  doAssert request.isNone and not action.use and action.forward == 0
  actor.vz = 0
  inc actor.tick
  doAssert not actor.stepNav(walk,action,request) and walk.openedDoors[0].closing
  doAssert not action.use and request.get.kind == "navClose"
  walk.acceptDoorReply("navClose", """{"ok":true}""")
  inc actor.tick
  doAssert not actor.stepNav(walk,action,request)
  doAssert request.get.kind == "navRead"
  for bad in ["", "{}", """{"ok":true,"block":"oak_door","open":true}"""]:
    var failed = walk
    failed.acceptDoorReply("navRead", bad)
    doAssert failed.failed
  walk.acceptDoorReply("navRead", """{"ok":true,"block":"oak_door","open":false}""")
  doAssert not walk.failed and walk.openedDoors.len == 0
  doAssert actor.stepNav(walk,action,request)

block snowhavenFurnaceExit:
  var
    actor = ActorView(x: 6.3, y: 72, z: -6.3, blocked: true, onGround: true,
      nearWoodDoor: some((7,72,-6)))
    walk = initNav(-11.5,71,3.5,0.45)
    action: ActorInput
    request: Option[BotQueryReq]
  doAssert not actor.stepNav(walk,action,request)
  doAssert action.forward > 0 and not action.jump and action.yaw < 0

block turnAlongLanding:
  # A short walk parallel to the just-closed door must not open it again.
  var
    actor = ActorView(x:1.63,y:71,z:10.5,yaw:90,blocked:true,tick:16,
      hasLook:true,look:(0,72,10),lookBlock:"spruce_door",nearWoodDoor:some((0,71,10)))
    walk = initNav(1.5,71,8.5,0.4)
    action: ActorInput
    request: Option[BotQueryReq]
  discard actor.stepNav(walk,action,request)
  doAssert not action.use and walk.openedDoors.len == 0

block stopBeforeLeaf:
  # A step up to the enchanting landing is not a request to open the room.
  var
    actor = ActorView(x: -2.5,y:70.5,z:44.5,tick:16,onGround:true,blocked:true,
      hasLook:true,look:(-3,72,46),lookBlock:"spruce_door",nearWoodDoor:some((-3,71,46)))
    walk = initNav(-2.5,71,45.5,0.35)
    action: ActorInput
    request: Option[BotQueryReq]
  discard actor.stepNav(walk,action,request)
  doAssert not action.use and walk.openedDoors.len == 0 and action.forward > 0

block turningLadder:
  # Snowhaven, two rungs short and resting on a change of wall.
  var
    actor = ActorView(x: -16.318,y:68,z:47.49,onGround:true,ladderBelow:true)
    task = BotTask(kind:tkGoto,deadlineTick:100,nav:initNav(-16.5,66,47.5,0.35))
    action: ActorInput
    request: Option[BotQueryReq]
  task.stepGoto(actor,action,request)
  doAssert not task.finished and action.forward > 0 and not action.jump and not action.mine

  # Softmax east shaft. Rising three blocks without moving sideways is progress.
  task.nav = initNav(-9.5,66,-354.5,0.35)
  for y in 58..64:
    actor = ActorView(x: -9.5,y:y.float,z: -353.5,onLadder:true)
    action = ActorInput()
    task.stepGoto(actor,action,request)
    doAssert not task.finished and action.jump and action.strafe == 0 and not action.mine
  actor.y = 65.59
  action = ActorInput()
  task.stepGoto(actor,action,request)
  doAssert action.forward > 0 and action.jump and not task.finished

block ladderHatch:
  var
    actor = ActorView(x:4.5,y:71.1875,z:13.5,onGround:true,ladderBelow:true,
      hasLook:true,look:(4,71,13),pitch:90,lookBlock:"spruce_trapdoor")
    task = BotTask(kind:tkGoto,deadlineTick:100,nav:initNav(4.5,67,13.5,0.35))
    action: ActorInput
    request: Option[BotQueryReq]
  task.stepGoto(actor,action,request)
  doAssert action.use and not action.mine and task.nav.openedDoors.len == 1
  task.nav = initNav(4.5,71,14.5,0.35)
  action = ActorInput()
  task.stepGoto(actor,action,request)
  doAssert not action.use

  # Softmax hall: crossing Y65 in the air or standing atop the upright
  # hatch at Y66 cannot satisfy the exact Y65 walk.
  for height in [65.01, 66.0, 65.1875]:
    actor = ActorView(x: -21.5,y:height,z: -353.5,onGround:height != 65.01,
      ladderBelow:height < 66)
    task = BotTask(kind:tkGoto,deadlineTick:100,nav:initNav(-21.5,65,-353.5,0.35))
    action = ActorInput()
    task.stepGoto(actor,action,request)
    doAssert task.finished and task.ok == (height == 65.1875) and not action.mine

block downStep:
  # Softmax north bank. The center arrives before the actor drops to the tread.
  var
    actor = ActorView(x: -26.5, y:65, z: -361.8, vz:0.2, onGround:true)
    task = BotTask(kind:tkGoto,deadlineTick:100,nav:initNav(-26.5,64,-361.5,0.35))
    action: ActorInput
    request: Option[BotQueryReq]
  task.stepGoto(actor,action,request)
  doAssert not task.finished
  actor.y = 64
  actor.z = -361.5
  task.stepGoto(actor,action,request)
  doAssert task.finished and task.ok

block navEscapeClosedFencePen:
  # When stuck inside a closed fenced pen (even with a partial path stopping at the fence),
  # stepNav scans for a nearby fence gate, walks to it, opens it, steps through, and tracks closure.
  var
    actor = ActorView(x: -20.5, y: 71.0, z: 46.5, tick: 100, onGround: true, blocked: true)
    walk = initNav(0.5, 71.0, 10.5, 1.5)
    action: ActorInput
    request: Option[BotQueryReq]
  walk.lastX = actor.x
  walk.lastZ = actor.z
  walk.stuckTicks = 16
  walk.waypoints = @[PathPoint(x: -20.5, y: 71.0, z: 46.0)]
  doAssert not actor.stepNav(walk, action, request)
  doAssert request.isSome and request.get.kind == "navGateScan"
  walk.acceptDoorReply("navGateScan", "-24,71,45,spruce_fence_gate;-23,71,45,spruce_fence")
  doAssert walk.escapeGate == some((-24, 71, 45))
  # Once within reach and looking at the gate, open it, queue through-step waypoints, and track closure.
  actor.x = -23.5
  actor.z = 46.4
  actor.hasLook = true
  actor.look = (-24, 71, 45)
  actor.lookBlock = "spruce_fence_gate"
  request = none(BotQueryReq)
  action = ActorInput()
  doAssert not actor.stepNav(walk, action, request)
  doAssert action.use and walk.escapeGate.isNone and walk.openedDoors.len == 1
  doAssert walk.openedDoors[0].gateBlock == "spruce_fence_gate"
  doAssert walk.waypoints.len == 2 and walk.waypoints[1].z < 45.0
  actor.z = 44.25
  actor.blocked = false
  actor.look = (-23,71,45)
  request.reset()
  action = ActorInput()
  doAssert not actor.stepNav(walk, action, request)
  let centerPitch = action.pitch
  doAssert request.isNone and not action.use
  for i in 0..2:
    inc actor.tick
    doAssert not actor.stepNav(walk, action, request)
  doAssert request.isNone and action.pitch != centerPitch
  actor.look = (-24,71,45)
  doAssert not actor.stepNav(walk, action, request)
  doAssert request.get.kind == "navClose" and not parseJson(request.get.payload){"open"}.getBool(true)
  walk.acceptDoorReply("navClose", """{"ok":true}""")
  request.reset()
  doAssert not actor.stepNav(walk, action, request) and request.get.kind == "navRead"
  walk.acceptDoorReply("navRead", """{"ok":true,"block":"spruce_fence_gate","open":false}""")
  doAssert walk.openedDoors.len == 0 and not walk.failed
  # Never trigger navGateScan while waiting on an iron door passage/redstone trigger.
  var
    ironActor = ActorView(x: 10.5, y: 71.0, z: 5.5, tick: 200, onGround: true, blocked: true,
      nearIronPassage: some((11, 71, 5)))
    ironWalk = initNav(13.5, 71.0, 5.5, 1.0)
  ironWalk.lastX = ironActor.x
  ironWalk.lastZ = ironActor.z
  ironWalk.stuckTicks = 16
  request = none(BotQueryReq)
  action = ActorInput()
  discard ironActor.stepNav(ironWalk, action, request)
  doAssert request.isNone or request.get.kind != "navGateScan"

block surfaceWalkRejectsCaveDrop:
  var task: BotTask
  let view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  for goalY in [71.0, -999.0]:
    task.startGoto(view, 8.5, goalY, 0.5)
    task.nav.applyPathReply("""{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":68,"z":0.5},{"x":8.5,"y":71,"z":0.5}]}""",20)
    doAssert not task.nav.completePath and task.nav.waypoints.len == 1
    var
      input = neutralInput(0,0)
      query: Option[BotQueryReq]
    task.stepGoto(view,input,query)
    doAssert input.forward == 0 and input.strafe == 0 and input.sneak and not input.jump
  task.nav.applyPathReply("""{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":70,"z":0.5},{"x":2.5,"y":69,"z":0.5},{"x":3.5,"y":68,"z":0.5}]}""",20)
  doAssert task.nav.completePath and task.nav.waypoints.len == 4

block budgetsRecoveryBlocksBeforeSignedDescent:
  let view = ActorView(x: 1.5, y: 71, z: 1.5,
    inventory: @[InvItem(item:"iron_pickaxe",count:1), InvItem(item:"dirt",count:1),
      InvItem(item:"torch",count:64)])
  var task: BotTask
  task.startMiningResource(view,"cobbled_deepslate",1)
  task.handleMineReply(view,"craftIngredients",
    """{"ok":true,"chests":[{"x":2,"y":71,"z":2,"items":{"dirt":2}},{"x":3,"y":71,"z":2,"items":{"cobblestone":20}}]}""")
  doAssert task.minePhase == mnWalkChest
  doAssert task.withdrawQueue == @[((2,71,2),"dirt",2),((3,71,2),"cobblestone",1)]

block verifiedStepCrossesCoarseCliffMask:
  # #183: a complete A* path with 1-block steps must not freeze on a coarse
  # 8-way cliff mask octant, but near-lava still guards the drop.
  var task: BotTask
  var view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, -999.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":70,"z":0.5},{"x":2.5,"y":69,"z":0.5},{"x":8.5,"y":69,"z":0.5}]}""",20)
  doAssert task.nav.completePath and task.nav.waypoints.len == 4
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert input.forward > 0 and not task.nav.failed
  view.nearLava = true
  input = neutralInput(0,0)
  task.stepGoto(view,input,query)
  doAssert input.forward == 0 and input.sneak

block anyyPartialPathCrossesCliffMaskButStopsNearLava:
  # #187: an anyY overland partial path (reached:false) with safe 1-block
  # descending steps must cross a coarse cliff mask, yet still stop near lava.
  var task: BotTask
  var view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, -999.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":70,"z":0.5},{"x":2.5,"y":69,"z":0.5},{"x":8.5,"y":69,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 4
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert input.forward > 0 and not task.nav.failed
  view.nearLava = true
  input = neutralInput(0,0)
  task.stepGoto(view,input,query)
  doAssert input.forward == 0 and input.sneak

block anyyPartialPathStopsWhenWaypointsEndAtDrop:
  # #187: once an anyY partial path's waypoints run out at a drop, the guarded
  # cliff check still stops the bot at the ledge instead of walking off.
  var task: BotTask
  let view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, -999.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":67,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 1
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert input.forward == 0 and input.sneak

block explicitYPartialPathCrossesCliffMaskButStopsNearLava:
  # #189: an explicit-Y walk_to partial path (reached:false) with safe 1-block
  # steps must cross a coarse cliff mask, yet still stop near lava or below route.
  var task: BotTask
  var view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, 71.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":71,"z":0.5},{"x":2.5,"y":71,"z":0.5},{"x":8.5,"y":71,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 4
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert input.forward > 0 and not task.nav.failed
  view.nearLava = true
  input = neutralInput(0,0)
  task.stepGoto(view,input,query)
  doAssert input.forward == 0 and input.sneak

block explicitYPartialPathStopsWhenWaypointsEndAtDrop:
  # #189: once an explicit-Y partial path's waypoints run out at a drop, the
  # guarded cliff check still stops the bot at the ledge instead of walking off.
  var task: BotTask
  let view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, 71.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":67,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 1
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert input.forward == 0 and input.sneak

block explicitYTerraceDipWithinFourBlocksStaysComplete:
  # #207: a gentle 1-block-per-step surface dip down to 68 stays complete,
  # while a descent below 71 - 4 is still truncated at the route floor.
  var task: BotTask
  let view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, 71.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":70,"z":0.5},{"x":2.5,"y":69,"z":0.5},{"x":3.5,"y":68,"z":0.5},{"x":4.5,"y":69,"z":0.5},{"x":5.5,"y":70,"z":0.5},{"x":6.5,"y":71,"z":0.5}]}""",20)
  doAssert task.nav.completePath and task.nav.waypoints.len == 7
  task.startGoto(view, 8.5, 71.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":true,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":70,"z":0.5},{"x":2.5,"y":69,"z":0.5},{"x":3.5,"y":68,"z":0.5},{"x":4.5,"y":67,"z":0.5},{"x":5.5,"y":66,"z":0.5}]}""",20)
  doAssert not task.nav.completePath

block truncatedExplicitYWalkProbesLateralDetour:
  # #183: an explicit-Y guarded walk truncated at a drop probes a lateral
  # detour instead of re-requesting the same straight-line path.
  var task: BotTask
  let view = ActorView(tick: 100, x: -16.5, y: 66.0, z: -324.5, onGround: true)
  task.startGoto(view, -30.5, 64.0, -340.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":-16.5,"y":66,"z":-324.5},{"x":-15.5,"y":63,"z":-324.5},{"x":-14.5,"y":63,"z":-324.5}]}""",100)
  doAssert not task.nav.completePath
  task.nav.stuckTicks = 16
  task.nav.waitingPath = false
  # Throttle the periodic gate scan so the lateral detour branch is reached,
  # matching the in-game window between gate scans.
  task.nav.gateScanTick = view.tick
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert query.isSome and query.get().kind == "path"
  let req = parseJson(query.get().payload)
  let rx = req{"x"}.getFloat()
  let rz = req{"z"}.getFloat()
  # Direct line toward (-30.5,-340.5) at 4 blocks; the detour must be laterally offset.
  let dHoriz = hypot(-30.5 - view.x, -340.5 - view.z)
  let dirX = (-30.5 - view.x) / max(dHoriz, 1.0)
  let dirZ = (-340.5 - view.z) / max(dHoriz, 1.0)
  let directX = view.x + dirX * 4.0
  let directZ = view.z + dirZ * 4.0
  doAssert hypot(rx - directX, rz - directZ) > 2.0

block truncatedGuardedWalkFlipsLateralDetourSide:
  # #191: a truncated guarded walk flips its lateral detour side between
  # stuckTicks = 16 and stuckTicks = 36 before MaxStuckTicks = 60 aborts.
  var task: BotTask
  let view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl 6)
  task.startGoto(view, 8.5, -999.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":67,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 1
  task.nav.stuckTicks = 16
  task.nav.waitingPath = false
  task.nav.gateScanTick = view.tick
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert query.isSome and query.get().kind == "path"
  let req16 = parseJson(query.get().payload)
  let rx16 = req16{"x"}.getFloat()
  let rz16 = req16{"z"}.getFloat()
  let dHoriz = hypot(8.5 - view.x, 0.5 - view.z)
  let dirX = (8.5 - view.x) / max(dHoriz, 1.0)
  let dirZ = (0.5 - view.z) / max(dHoriz, 1.0)
  let directX = view.x + dirX * 4.0
  let directZ = view.z + dirZ * 4.0
  let lateral16 = (rx16 - directX) * (-dirZ) + (rz16 - directZ) * dirX

  task.nav.stuckTicks = 36
  task.nav.waitingPath = false
  task.nav.gateScanTick = view.tick + 1
  input = neutralInput(0,0)
  query = none(BotQueryReq)
  task.stepGoto(view,input,query)
  doAssert query.isSome and query.get().kind == "path"
  let req36 = parseJson(query.get().payload)
  let rx36 = req36{"x"}.getFloat()
  let rz36 = req36{"z"}.getFloat()
  let lateral36 = (rx36 - directX) * (-dirZ) + (rz36 - directZ) * dirX

  doAssert lateral16 * lateral36 < 0.0,
    "lateral detour side must flip between stuckTicks 16 and 36, got " &
    $lateral16 & " and " & $lateral36

block truncatedGuardedWalkProbesSafeLedgeBackoff:
  # #254: at stuckTicks >= 45, a truncated guarded walk probes a safe-direction
  # ledge backoff instead of repeatedly freezing and aborting.
  var task: BotTask
  let view = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl nearestCompassIdx(1.0, 0.0),
    safeDirMask: 1'u8 shl nearestCompassIdx(-1.0, 0.0))
  
  # (a) anyY guarded walk: requests a path away from the cliff
  task.startGoto(view, 8.5, -999.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":67,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 1
  task.nav.stuckTicks = 46
  task.nav.waitingPath = false
  task.nav.gateScanTick = view.tick
  var
    input = neutralInput(0,0)
    query: Option[BotQueryReq]
  task.stepGoto(view,input,query)
  doAssert query.isSome and query.get().kind == "path"
  let reqA = parseJson(query.get().payload)
  let rx = reqA{"x"}.getFloat()
  let targetY = reqA{"targetY"}.getFloat()
  doAssert rx < view.x - 4.0, "anyY ledge backoff should request x < view.x - 4.0, got " & $rx
  doAssert targetY == view.y, "anyY ledge backoff should keep targetY == view.y, got " & $targetY
  
  # (b) explicit-Y guarded walk: requests a path away from the cliff in -Z direction
  task = BotTask()
  let viewB = ActorView(tick: 20, x: 0.5, y: 71, z: 0.5, onGround: true,
    cliffDirMask: 1'u8 shl nearestCompassIdx(1.0, 0.0),
    safeDirMask: 1'u8 shl nearestCompassIdx(0.0, -1.0))
  task.startGoto(viewB, 8.5, 71.0, 0.5)
  task.nav.applyPathReply("""{"ok":true,"reached":false,"nodes":[{"x":0.5,"y":71,"z":0.5},{"x":1.5,"y":67,"z":0.5}]}""",20)
  doAssert not task.nav.completePath and task.nav.waypoints.len == 1
  task.nav.stuckTicks = 46
  task.nav.waitingPath = false
  task.nav.gateScanTick = viewB.tick + 1
  input = neutralInput(0,0)
  query = none(BotQueryReq)
  task.stepGoto(viewB,input,query)
  doAssert query.isSome and query.get().kind == "path"
  let reqB = parseJson(query.get().payload)
  let rz = reqB{"z"}.getFloat()
  let targetYB = reqB{"targetY"}.getFloat()
  doAssert rz < viewB.z - 4.0, "explicit-Y ledge backoff should request z < view.z - 4.0, got " & $rz
  doAssert targetYB == viewB.y, "explicit-Y ledge backoff should keep targetY == view.y, got " & $targetYB
  
  # (c) pickLedgeBackoffDir fallback when all directions are cliffs
  let allCliffs = ActorView(cliffDirMask: 0xFF'u8)
  let (bx, bz) = pickLedgeBackoffDir(allCliffs, 1.0, 0.0)
  doAssert bx == -1.0 and bz == 0.0, "fallback should return (-1.0, 0.0), got (" & $bx & ", " & $bz & ")"
