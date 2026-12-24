## Exercise expansion decisions against the split field and labeled double chests.

import
  std/[json, options, strformat, strutils, tables],
  bot/[crafting, forestry, livestock, party, smelting, types, storage_sites, upkeep]

let
  view = ActorView(x: 0.5,y: 64,z: 0.5)
  p: BlockPos = (0,65,0)

doAssert classifyItemCategory("cobblestone_slab") == "Ore & Stone"
doAssert classifyItemCategory("spruce_stairs") == "Wood"

block unknownStock:
  # A single unmarked stack beside a remote job is not a request to use it.
  let
    stock = """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"items":{"dirt":21}}]}"""
    nearby = """{"ok":true,"chests":[{"x":1,"y":64,"z":0,"labels":[]}]}"""
  doAssert parseJson(sharedIngredients(stock,nearby,"",view))["chests"].len == 0
  doAssert parseJson(sharedIngredients(stock,nearby,"",view,some((1,64,0))))["chests"].len == 1
  doAssert parseJson(sharedIngredients(stock,nearby,"",view,some((2,64,0))))["chests"].len == 0

block splitRows:
  let rows = @[ChestInfo(pos:(0,65,0),labels: @["Wood"]),
    ChestInfo(pos:(1,65,0),labels: @["Ores & Metals"]),
    ChestInfo(pos:(2,65,0),labels: @["Stone & Building"])]
  doAssert outputChest(rows,"cobblestone_slab",view) == some((2,65,0))
  doAssert outputChest(rows,"iron_ingot",view) == some((1,65,0))
  doAssert outputChest(rows,"wheat",view).isNone
  let ranked = @[ChestInfo(pos:(0,64,0),labels: @["Ore & Stone"]),
                 ChestInfo(pos:(64,64,0),labels: @["Stone & Building"])]
  doAssert outputChest(ranked,"cobblestone",view) == some((64,64,0))

block openedReserve:
  var full = ChestInfo(slots:54,occupied:54,labels: @["Stone & Building"])
  full.items["cobblestone"] = 640
  var reserve = ChestInfo(slots:27,occupied:1,labels: @["Ore & Stone"])
  doAssert not @[full,reserve].needsExpansion(full)
  reserve.labels = @["Wood"]
  doAssert @[full,reserve].needsExpansion(full)
  reserve.labels = @["Ore & Stone"]
  reserve.slots = 0
  doAssert @[full,reserve].needsExpansion(full)

block partialStacks:
  var pair = ChestInfo(slots:54,occupied:54)
  pair.space["cobbled_deepslate"] = 18
  doAssert pair.transferSpace("cobbled_deepslate") == 18
  pair.recordDeposit("cobbled_deepslate",18)
  doAssert pair.transferSpace("cobbled_deepslate") == 0
  doAssert pair.transferSpace("cobblestone_slab") == 0

block overlooked:
  var task: BotTask
  task.startBaseUpkeep(view)
  task.handleUpkeepReply(view,"craftIngredients","""{"ok":true,"chests":[{"x":1,"y":65,"z":0,"items":{"stone":1200}}]}""")
  task.handleUpkeepReply(view,"chestDestinations","""{"ok":true,"chests":[{"x":0,"y":65,"z":0,"labels":["Dropoff"]},{"x":1,"y":65,"z":0,"labels":[]},{"x":33,"y":65,"z":0,"labels":[]}]}""")
  doAssert task.chests.len == 2 and task.chests[1].labels == @["Dropoff"]
  doAssert task.upkeepPhase == ukReadLabels
  task.handleUpkeepReply(view,"inspect","""{"ok":true,"containerSlots":27,"block":"chest","items":[{"item":"stone"}]}""")
  task.handleUpkeepReply(view,"inspect","""{"ok":true,"containerSlots":27,"block":"chest","items":[]}""")
  doAssert task.chests[0].labels.len == 0 and task.upkeepPhase == ukStorageRoom
  task.candidateIdx = 0
  doAssert task.inheritPeerLabel("""{"ok":true,"containerSlots":54,"block":"chest","items":[],"chestPeer":{"x":0,"y":65,"z":0}}""")
  doAssert task.chests[0].labels == @["Dropoff"]
  doAssert not task.mergeStorage(view,"")

proc room(): Table[BlockPos,string] =
  ## Construct a lit and roofed storage room with a clear street entrance.
  var b: Table[BlockPos,string]
  b[(0,64,0)] = "oak_planks"
  b[(0,64,1)] = "oak_planks"
  b[(0,65,-1)] = "oak_planks"
  b[(0,66,-1)] = "oak_planks"
  doAssert not b.safeSite(p)
  for x in -2..2:
    for z in -1..3:
      b[(x,64,z)] = "oak_planks"
      b[(x,68,z)] = "oak_planks"
      if abs(x) == 2 or z in [-1,3]:
        for y in 65..67: b[(x,y,z)] = "oak_planks"
  b[(0,65,3)] = "oak_door"
  b[(0,66,3)] = "oak_door"
  b[(0,64,4)] = "dirt_path"
  b[(1,67,1)] = "wall_torch"
  result = b

block bed:
  var b = room()
  doAssert b.safeSite(p)
  doAssert not b.safeSite(p, @[ChestInfo(pos:(5,65,2))])
  for hole in [(1,68,2),(2,65,1),(0,68,0),(1,67,1)]:
    let name = b[hole]
    b.del(hole)
    doAssert not b.safeSite(p)
    b[hole] = name
  b[(0,65,2)] = "chest"
  doAssert not b.safeSite(p)
  b.del((0,65,2))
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
  # A shared double cannot merge a third half. Missing peer data must still stop placement.
  let pair = @[ChestInfo(pos:(1,65,0),peer:some((1,65,1)),slots:54)]
  b[(0,65,-1)] = "cobblestone"
  b[(0,66,-1)] = "cobblestone"
  doAssert not b.safeSite(p,pair)
  b[(1,65,1)] = "chest"
  doAssert b.safeSite(p,pair)
  b[(0,63,-2)] = "dirt_path"
  doAssert b.safeSite(p,pair) # Lower street beyond the backing wall.
  b[(0,63,2)] = "dirt_path"
  doAssert not b.safeSite(p,pair)
  b.del((0,63,2))
  b.del((0,63,-2))
  doAssert not b.safeSite(p,@[ChestInfo(pos:(1,65,0))])
  doAssert BotTask().storageSite(p,"error: unloaded").isNone

block inaccessible:
  var task: BotTask
  task.startBaseUpkeep(view, expand = true)
  task.handleUpkeepReply(view,"craftIngredients","""{"ok":true,"chests":[{"x":1,"y":65,"z":2,"items":{"stone":1200}}]}""")
  task.handleUpkeepReply(view,"chestDestinations","""{"ok":true,"chests":[{"x":0,"y":65,"z":0,"labels":[]},{"x":1,"y":65,"z":2,"labels":["Ore & Stone"]},{"x":-1,"y":65,"z":2,"labels":["Dropoff"]}]}""")
  var full = %*{"ok":true,"containerSlots":27,"block":"chest","items":[]}
  for i in 0..<24: full["items"].add %*{"item":"stone","slot":i,"count":50,"maxCount":64}
  task.handleUpkeepReply(view,"inspect",$full)
  task.handleUpkeepReply(view,"inspect","""{"ok":true,"block":"chest"}""")
  task.handleUpkeepReply(view,"inspect","""{"ok":true,"containerSlots":27,"block":"chest","items":[]}""")
  doAssert task.chests.len == 2 and task.chests[0].items["stone"] == 1200
  var
    b = room()
    rows: seq[string]
  b[(1,65,2)] = "chest"
  b[(-1,65,2)] = "chest"
  b[(3,65,2)] = "chest"
  b[(-1,65,0)] = "chest"
  doAssert not b.safeSite((1,65,0)) # Cannot stand to read either orientation.
  b.del((-1,65,0))
  b[(-1,65,1)] = "chest"
  task.chests.add ChestInfo(pos:(3,65,2),labels: @["Wood"])
  task.chests.add ChestInfo(pos:(4,65,2),labels: @["Misc"],slots:27,occupied:8)
  task.chests.add ChestInfo(pos:(-1,65,1))
  for k,name in b: rows.add &"{k.x},{k.y},{k.z},{name}"
  task.handleUpkeepReply(view,"region",rows.join(";"))
  doAssert task.upkeepPhase == ukScanOpenDoors and task.chests.len == 2
  doAssert task.chests[0].pos == (1,65,2) and task.chests[1].pos == (-1,65,2)

  var sorting = task
  sorting.chests[1].items["snowball"] = 62
  sorting.handleUpkeepReply(view,"findDarkSpots","{}")
  sorting.handleUpkeepReply(view,"survival","{}")
  doAssert sorting.upkeepPhase == ukWalkDropoff and sorting.upkeepSortDest == some((4,65,2))
  doAssert sorting.upkeepSortCount == 62 and sorting.chests.len == 2

  var routine: BotTask
  routine.startBaseUpkeep(view)
  routine.chests = task.chests
  doAssert routine.expansionSource.isNone
  var worker = ActorView(x: 0.5,y: 65,z: 0.5, inventory: @[InvItem(item: "chest",count: 1)])
  task.handleUpkeepReply(worker,"findDarkSpots","{}")
  task.handleUpkeepReply(worker,"survival","{}")
  doAssert task.upkeepPhase == ukScanExpand
  var crowded = task
  crowded.handleUpkeepReply(worker,"region","error: unavailable")
  doAssert crowded.expansionSource.isNone
  doAssert findSortDestination(crowded.chests,(-1,65,2),"stone",crowded.skippedTrees) == some((1,65,2))
  var unsignedBay = task
  unsignedBay.handleUpkeepReply(worker,"region",rows.join(";"))
  doAssert unsignedBay.upkeepPhase != ukWalkExpand
  worker.inventory.add InvItem(item: "oak_sign", count: 1)
  task.handleUpkeepReply(worker,"region",rows.join(";"))
  doAssert task.upkeepPhase == ukWalkExpand and b.safeSite(task.targetPos)
  doAssert task.targetPos == (1,65,0) and task.labelFacing == "west"
  worker.x = -0.5
  var
    input: ActorInput
    query: Option[BotQueryReq]
  task.stepUpkeep(worker,input,query,initTable[string,int32]())
  doAssert query.get.kind == "region"
  task.handleUpkeepReply(worker,"region",rows.join(";"))
  task.stepUpkeep(worker,input,query,initTable[string,int32]())
  doAssert query.get.kind == "interact" and "placeBlock" in query.get.payload
  doAssert parseJson(query.get.payload)["facing"].getStr() == "west"

  # A closer Wood chest outside the hall must not receive logs or carried stock.
  var
    tree: BotTask
    carrier = ActorView(onGround:true,x:3.5,y:65,z:2.5, inventory: @[InvItem(item:"oak_log",count:4)])
    transfer: Option[BotQueryReq]
  tree.startForestry(carrier,2,"oak","","")
  carrier.inventory[0].count += 2
  tree.forestPhase = fsFindChest
  let labels = """{"ok":true,"chests":[{"x":3,"y":65,"z":2,"labels":["Wood"]},{"x":1,"y":65,"z":2,"labels":["Wood"]},{"x":-1,"y":65,"z":2,"labels":["Dropoff"]}]}"""
  # The same check must apply to supplies before a road or craft starts.
  let stock = """{"ok":true,"chests":[{"x":3,"y":65,"z":2,"items":{"oak_log":19}},{"x":1,"y":65,"z":2,"items":{"oak_log":2}},{"x":-1,"y":65,"z":2,"items":{"oak_log":30}}]}"""
  let sources = parseJson(sharedIngredients(stock,labels,rows.join(";"),carrier))["chests"]
  doAssert sources.len == 1 and sources[0]["x"].getInt == 1
  var marked = supplyRows(labels,rows.join(";"),carrier)
  let peerStock = """{"ok":true,"chests":[{"x":1,"y":65,"z":1,"items":{"coal":112}},{"x":2,"y":65,"z":2,"items":{"coal":17}}]}"""
  doAssert parseJson(ingredientsFor(peerStock,marked))["chests"].len == 0
  doAssert marked[0].supplyPeer("""{"ok":true,"block":"chest","containerSlots":54,"items":[{"custom":false}],"chestPeer":{"x":1,"y":65,"z":1}}""")
  let fuel = parseJson(ingredientsFor(peerStock,marked))["chests"]
  doAssert fuel.len == 1 and fuel[0]["items"]["coal"].getInt == 112
  doAssert parseJson(sharedIngredients(stock,labels,"",carrier))["chests"].len == 0
  # Only new output goes to the indoor category, even with a nearer source.
  var craft = BotTask(kind:tkCraft, craftPhase:cfFindChestOut,
    targetItem:"oak_sign", targetCount:2, craftStartCount:4, deadlineTick:500)
  craft.handleCraftReply(carrier,"chestDestinations",labels)
  craft.handleCraftReply(carrier,"region",rows.join(";"))
  doAssert craft.targetChest == some((1,65,2))
  var maker = ActorView(onGround:true,x:0.5,y:65,z:2.5, inventory: @[InvItem(item:"oak_sign",count:7)])
  craft.stepCrafting(maker,input,transfer,initTable[string,int32]())
  doAssert craft.craftPhase == cfDepositOut
  craft.stepCrafting(maker,input,transfer,initTable[string,int32]())
  doAssert parseJson(transfer.get.payload)["count"].getInt == 2
  transfer = none(BotQueryReq)
  # The distant scout must walk back, then survey again without relaxing range.
  let wood = @[ChestInfo(pos:(1,65,2), labels: @["Wood"])]
  carrier.x = 65.5
  doAssert outputChest(wood,"oak_log",carrier) == some((1,65,2))
  carrier.x = 74
  doAssert outputChest(wood,"oak_log",carrier).isNone
  tree.stepForestry(carrier,input,transfer)
  doAssert tree.forestPhase == fsWalkChest and tree.targetChest.isNone and transfer.isNone
  var blocked = tree
  blocked.nav.failed = true
  blocked.stepForestry(carrier,input,transfer)
  doAssert blocked.finished and blocked.message.contains("carrying") and blocked.targetChest.isNone
  carrier.x = 3.5
  transfer = none(BotQueryReq)
  tree.stepForestry(carrier,input,transfer)
  tree.stepForestry(carrier,input,transfer)
  doAssert transfer.get.kind == "chestDestinations"
  transfer = none(BotQueryReq)
  tree.handleForestryReply(carrier,"chestDestinations",labels)
  tree.handleForestryReply(carrier,"region",rows.join(";"))
  doAssert tree.targetChest == some((1,65,2))
  tree.stepForestry(carrier,input,transfer)
  doAssert tree.forestPhase == fsWalkChest and tree.nav.targetX == 0.5
  carrier.x = 0.5
  tree.stepForestry(carrier,input,transfer)
  doAssert tree.forestPhase == fsDeposit
  tree.stepForestry(carrier,input,transfer)
  doAssert parseJson(transfer.get.payload)["count"].getInt == 2

block cliffPickup:
  # Softmax (-30,64,-357) has a seven-block cut directly east of the stump.
  var
    actor = ActorView(x:0.5,y:64,z:0.5,onGround:true,cliffDirMask:64,
      drops: @[DropInfo(item:"oak_sapling",x:1.5,y:64,z:0.5)])
    tree: BotTask
    input: ActorInput
    query: Option[BotQueryReq]
  tree.startForestry(actor,1,"oak","","")
  tree.forestPhase = fsPickup
  tree.stepForestry(actor,input,query)
  doAssert input.forward == 0 and not input.jump

block replantReserve:
  var
    actor = ActorView(inventory: @[InvItem(item:"spruce_log", count:15)])
    room = ChestInfo(pos:p, labels: @["Wood"], aisle:some((1,65,0)),
      items: {"spruce_sapling": 2}.toTable)
    input: ActorInput
    query: Option[BotQueryReq]
  for slot in 1..33:
    actor.inventory.add InvItem(slot:slot,item:"stone_pickaxe",count:1)
  for supply in [2,1]:
    room.items["spruce_sapling"] = supply
    var task = BotTask(upkeepPhase:ukRefreshStock, deadlineTick:500, chests: @[room])
    task.stepUpkeep(actor,input,query,initTable[string,int32]())
    doAssert task.withdrawQueue.len == supply-1
    if supply == 2:
      doAssert task.withdrawQueue[0] == (p,"spruce_sapling",1)
      doAssert task.status == "fetching spruce_sapling for replanting"

block grassOnTemporaryStep:
  # Snowhaven (-18,71,-34). Only the placed step may be removed.
  var
    actor = ActorView(x:0.5,y:72,z:0.5,onGround:true,hasLook:true,
      look:(0,71,1),lookBlock:"grass_block")
    tree = BotTask(forestPhase:fsDescend,treeSteps:1,treeStand:(0,71,0),
      treeStepItem:"dirt",deadlineTick:4800)
    input: ActorInput
    query: Option[BotQueryReq]
  tree.stepForestry(actor,input,query)
  doAssert not input.mine
  actor.look = tree.treeStand
  tree.stepForestry(actor,input,query)
  doAssert input.mine

block localTimber:
  # A furnace/build subtask has no scout origin. Never walk to (0,0,-56).
  var tree = BotTask(subHarvest:true,forestPhase:fsScan)
  tree.handleForestryReply(ActorView(x: -21,y:64,z: -326),"findBlocks","""{"rows":[]}""")
  doAssert tree.finished and not tree.ok and tree.forestScoutIdx == 0

block floodedStump:
  var
    tree: BotTask
    controls: ActorInput
    scan: Option[BotQueryReq]
  tree.startForestry(view,4,"oak","","")
  tree.handleForestryReply(view,"findBlocks","""{"rows":[{"x":-73,"y":62,"z":-343}]}""")
  tree.handleForestryReply(view,"region",
    "-73,61,-343,dirt;-73,62,-343,oak_log;-73,63,-343,oak_leaves;-72,62,-343,water")
  tree.stepForestry(view,controls,scan)
  doAssert scan.get.kind == "findBlocks"
  doAssert parseJson(scan.get.payload)["after"].getStr == "-73,62,-343"

block aisleLanding:
  let tools: BlockPos = (-16,67,-348)
  var
    task = BotTask(chests: @[ChestInfo(pos: tools, aisle: some((-16,67,-349)))])
    actor = ActorView(x: -15.75,y:67.7966,z: -348.598,vy: -0.08)
    input: ActorInput
    request: Option[BotQueryReq]
  doAssert not task.stepToChest(tools,actor,input,request) and not task.nav.failed
  actor.onGround = true
  actor.y = 67
  doAssert task.stepToChest(tools,actor,input,request)
  actor.y = 66
  doAssert not task.stepToChest(tools,actor,input,request) and not task.nav.failed
  doAssert request.get().kind == "path"
  doAssert parseJson(request.get().payload)["targetY"].getFloat() == 67.0

block airborneAisleRetryBound:
  # #209: standing off-ground at the aisle must not livelock; bound retries and fail nav.
  let tools: BlockPos = (-16,67,-348)
  var
    task = BotTask(chests: @[ChestInfo(pos: tools, aisle: some((-16,67,-349)))])
    actor = ActorView(x: -15.5, y: 67.1, z: -348.5, onGround: false)
    input: ActorInput
    request: Option[BotQueryReq]
  for tick in 1..59:
    doAssert not task.stepToChest(tools, actor, input, request)
    doAssert not task.nav.failed
  doAssert task.nav.stuckTicks == 59
  doAssert not task.stepToChest(tools, actor, input, request)
  doAssert task.nav.failed

block upkeepTimeoutNamesStatus:
  # #209: the upkeep timeout message names the phase it was stuck in.
  var task = BotTask(status: "walking to the storage hall", deadlineTick: 10)
  let worker = ActorView(x: 0.5, y: 65, z: 0.5, tick: 20)
  var
    input: ActorInput
    query: Option[BotQueryReq]
  task.stepUpkeep(worker, input, query, initTable[string,int32]())
  doAssert task.finished and not task.ok
  doAssert "(during: walking to the storage hall)" in task.message

block blockedTrunk:
  let
    actor = ActorView(x: -45.5, y: 68, z: -274.5, onGround: true)
    root: BlockPos = (-46,66,-271)
    other: BlockPos = (-40,66,-271)
  var
    tree: BotTask
    controls: ActorInput
    request: Option[BotQueryReq]
  tree.startForestry(actor,6,"oak","","")
  tree.forestPhase = fsInspectTrunk
  tree.candidates = @[root, (-46,67,-271), other]
  tree.handleForestryReply(actor,"region",
    "-46,65,-271,dirt;-46,66,-271,oak_log;-46,67,-271,oak_log;-45,67,-271,oak_leaves")
  doAssert tree.forestPhase == fsWalk
  var hanging = actor
  hanging.onGround = false
  hanging.onVine = true
  hanging.blocked = true
  var climb = tree
  for tick in 1..12:
    controls = ActorInput()
    climb.stepForestry(hanging,controls,request)
  doAssert not controls.jump and controls.forward == 0 and controls.strafe == 0
  hanging.onGround = true
  hanging.y = 66
  climb.stepForestry(hanging,controls,request)
  doAssert controls.forward > 0 and not controls.mine
  for failed in [true,false]:
    var walk = tree
    walk.nav.failed = failed
    for tick in 1..125:
      if walk.forestPhase != fsWalk: break
      walk.stepForestry(actor,controls,request)
      doAssert not controls.mine
    walk.stepForestry(actor,controls,request)
    doAssert walk.candidates[walk.candidateIdx] == other

block missedStump:
  let root: BlockPos = (21,66,-307)
  var
    tree = BotTask(forestPhase: fsChop, treeStand: root, stumpPos: some(root),
      trunkCells: @[root, (21,67,-307)], deadlineTick: 1000, chopTicks: 6)
    controls: ActorInput
    request: Option[BotQueryReq]
  tree.stepForestry(ActorView(x:20.5,y:66,z: -306.5),controls,request)
  doAssert tree.forestPhase == fsCheckStump and not controls.mine
  var clear = tree
  var partial = tree
  const site = "21,65,-307,dirt;21,67,-307,oak_log"
  tree.handleForestryReply(view,"region",site & ";21,66,-307,oak_log")
  doAssert tree.forestPhase == fsScan and tree.skippedTrees == tree.trunkCells
  partial.handleForestryReply(view,"region","21,65,-307,dirt;21,66,-307,oak_log")
  doAssert partial.finished and not partial.ok
  clear.handleForestryReply(view,"region",site)
  doAssert clear.forestPhase == fsChop and clear.trunkIdx == 1

block upperSurveyEdge:
  var
    actor = ActorView(x: -58.5,y:78,z:17.5,onGround:true,inventory: @[InvItem(item:"dirt",count:16)])
    tree: BotTask
    controls: ActorInput
    request: Option[BotQueryReq]
    rows = "-59,77,17,dirt;-58,85,17,spruce_leaves"
  for y in 78..87: rows.add &";-59,{y},17,spruce_log"
  tree.startForestry(actor,1,"spruce","","")
  tree.handleForestryReply(actor,"findBlocks","""{"rows":[{"x":-59,"y":78,"z":17}]}""")
  tree.stepForestry(actor,controls,request)
  doAssert request.get.payload == "-65,72,11,-53,87,23"
  tree.handleForestryReply(actor,"region",rows)
  doAssert tree.forestPhase == fsScan
  tree.startForestry(actor,1,"spruce","","")
  tree.stepForestry(actor,controls,request)
  doAssert request.get.payload == "-59,84,17,-59,87,17"
  tree.handleForestryReply(actor,"region","-59,87,17,spruce_log")
  tree.stepForestry(actor,controls,request)
  doAssert request.get.payload == "-65,77,11,-53,92,23"
  tree.handleForestryReply(actor,"region","-59,77,17,dirt;-59,87,17,spruce_log;-59,88,17,spruce_leaves")
  doAssert tree.forestPhase == fsWalk and tree.treeStand == (-59,78,17)

block sharedBread:
  # Softmax carried 84 while the only Food pair was full and held no bread.
  var
    actor = ActorView(inventory: @[InvItem(item:"bread", count:84)])
    main = ChestInfo(pos:p, labels: @["Food & Crops"], aisle:some((1,65,0)),
      slots:54,occupied:54,items: {"wheat":960}.toTable)
    spare = ChestInfo(pos:(2,65,0), labels: @["Food & Crops"], aisle:some((1,65,0)), slots:27)
    input: ActorInput
    query: Option[BotQueryReq]
  proc plan(): BotTask =
    result = BotTask(upkeepPhase:ukRefreshStock, deadlineTick:500, chests: @[main,spare])
    result.stepUpkeep(actor,input,query,initTable[string,int32]())
  let stash = plan()
  doAssert stash.upkeepSortDest == some(spare.pos) and stash.upkeepSortCount == 64
  actor.inventory[0].count = 8
  let bake = plan()
  doAssert bake.craftQueue == @[("bread",16)] and bake.withdrawQueue == @[(p,"wheat",48)]
  var partial = bake
  partial.upkeepPhase = ukWithdrawSign
  partial.handleUpkeepReply(actor,"interact","""{"ok":true,"moved":3}""")
  doAssert partial.craftQueue.len == 0 and partial.upkeepPhase == ukRefreshStock
  spare.items["bread"] = 16
  doAssert plan().craftQueue == @[("bread",16)]
  spare.items["bread"] = 64
  doAssert plan().craftQueue.len == 0
  spare.items["bread"] = 0
  main.items["wheat"] = 14
  doAssert plan().craftQueue.len == 0
  # Never queue bread baking when remaining wheat cannot actually cover the batch.
  var short = ChestInfo(pos:(3,65,0), labels: @["Food & Crops"], aisle:some((1,65,0)), slots:27)
  var noWheat = BotTask(upkeepPhase:ukRefreshStock, deadlineTick:500, chests: @[short])
  var hungry = actor
  hungry.inventory = @[InvItem(item:"bread", count:8, slot:0), InvItem(item:"wheat", count:14, slot:1)]
  noWheat.stepUpkeep(hungry, input, query, initTable[string,int32]())
  doAssert noWheat.craftQueue.len == 0
  # Full 36/36 inventory declutters wood salvage (trapdoors/ladders) before attempting to withdraw wheat for bread.
  doAssert classifyItemCategory("spruce_trapdoor") == "Wood"
  doAssert classifyItemCategory("iron_trapdoor") == "Ore & Stone"
  var woodBox = ChestInfo(pos:(4,65,0), labels: @["Wood"], aisle:some((1,65,0)), slots:54)
  var foodBox = ChestInfo(pos:(5,65,0), labels: @["Food & Crops"], aisle:some((1,65,0)),
    slots:54, items: {"wheat": 17, "bread": 16}.toTable)
  var fullActor = ActorView(inventory: @[
    InvItem(slot:0, item:"bread", count:8),
    InvItem(slot:1, item:"spruce_trapdoor", count:10),
    InvItem(slot:2, item:"ladder", count:22),
  ])
  for s in 3..35:
    fullActor.inventory.add InvItem(slot:s, item:"chain", count:1)
  var declutter = BotTask(upkeepPhase:ukRefreshStock, deadlineTick:500, chests: @[woodBox, foodBox])
  declutter.stepUpkeep(fullActor, input, query, initTable[string,int32]())
  doAssert declutter.upkeepPhase == ukWalkSortChest and declutter.upkeepSortDest == some(woodBox.pos)
  doAssert declutter.upkeepSortItem in ["spruce_trapdoor", "ladder"]
  # If all 36 slots remain occupied by unstashable items and no wheat is carried, skip futile withdraw.
  fullActor.inventory[1] = InvItem(slot:1, item:"chain", count:1)
  fullActor.inventory[2] = InvItem(slot:2, item:"chain", count:1)
  var blockedFull = BotTask(upkeepPhase:ukRefreshStock, deadlineTick:500, chests: @[woodBox, foodBox])
  blockedFull.stepUpkeep(fullActor, input, query, initTable[string,int32]())
  doAssert blockedFull.withdrawQueue.len == 0 and blockedFull.craftQueue.len == 0

block breedingStock:
  var care: BotTask
  care.startLivestockCare(view)
  doAssert care.livestockPhase == lvScan
  let pair = """{"ok":true,"animals":[{"id":1,"type":"cow"},{"id":2,"type":"cow"}]}"""
  care.handleLivestockReply(view,"livestock",pair)
  doAssert care.livestockPhase == lvCheckChests
  care.handleLivestockReply(view,"craftIngredients","""{"ok":true,"chests":[{"items":{"wheat":17}}]}""")
  doAssert care.withdrawQueue == @[((0,0,0),"wheat",2)]
  care.livestockPhase = lvWithdraw
  care.handleLivestockReply(view,"interact","""{"ok":false}""")
  care.handleLivestockReply(view,"livestock",pair)
  doAssert care.withdrawQueue.len == 0 and care.livestockPhase != lvCheckChests

block furnaceDeliveryFallback:
  # Full/partial first stone chest must fall through to another verified matching chest
  # without losing or double-withdrawing collected furnace output.
  let
    cFull: BlockPos = (-22, 67, -349)
    cNext: BlockPos = (-21, 67, -346)
    carrier = ActorView(x: -20.5, y: 67, z: -348.5, onGround: true,
      inventory: @[InvItem(slot: 0, item: "stone", count: 8)])
  var
    t = BotTask(kind: tkCollectFurnace, smeltPhase: smDepositOut, targetItem: "stone",
      smeltBatch: 8, smeltDeposited: 0, smeltJobDone: true, targetChest: some(cFull),
      chests: @[
        ChestInfo(pos: cFull, labels: @["Stone & Soil"], aisle: some((-21, 67, -349))),
        ChestInfo(pos: cNext, labels: @["Ore & Stone"], aisle: some((-21, 67, -347)))
      ])
  # Case 1: first chest completely full (moved=0) -> tries second verified matching chest.
  t.handleSmeltReply(carrier, "interact", """{"ok":true,"moved":0}""")
  doAssert not t.finished and t.smeltPhase == smWalkChestOut and t.targetChest == some(cNext)
  doAssert t.smeltBatch == 8 and t.smeltDeposited == 0
  # Case 2: second chest accepts full remaining batch -> ok=true, honest stored message.
  t.smeltPhase = smDepositOut
  t.handleSmeltReply(carrier, "interact", """{"ok":true,"moved":8}""")
  doAssert t.finished and t.ok and t.smeltDeposited == 8 and t.smeltBatch == 0
  doAssert "Picked up and stored 8 stone" in t.message
  # Case 3: partial transfer across two chests (3 then 5) succeeds cleanly.
  var tPartial = BotTask(kind: tkCollectFurnace, smeltPhase: smDepositOut, targetItem: "stone",
    smeltBatch: 8, smeltDeposited: 0, smeltJobDone: true, targetChest: some(cFull),
    chests: @[
      ChestInfo(pos: cFull, labels: @["Stone & Soil"], aisle: some((-21, 67, -349))),
      ChestInfo(pos: cNext, labels: @["Ore & Stone"], aisle: some((-21, 67, -347)))
    ])
  tPartial.handleSmeltReply(carrier, "interact", """{"ok":true,"moved":3}""")
  doAssert not tPartial.finished and tPartial.smeltBatch == 5 and tPartial.smeltDeposited == 3
  doAssert tPartial.targetChest == some(cNext)
  tPartial.smeltPhase = smDepositOut
  tPartial.handleSmeltReply(carrier, "interact", """{"ok":true,"moved":2}""")
  # Last chest only accepted 2 of remaining 5 -> honest partial/undelivered custody report.
  doAssert tPartial.finished and not tPartial.ok and tPartial.smeltDeposited == 5 and tPartial.smeltBatch == 3
  doAssert "Picked up 8 stone" in tPartial.message and "stored 5" in tPartial.message and "carrying 3" in tPartial.message

block furnaceDeliveryGetsItsOwnTravelTime:
  var
    carrier = ActorView(tick: 790, inventory: @[InvItem(item: "stone", count: 4, slot: 0)])
    task = BotTask(kind: tkCollectFurnace, smeltPhase: smCollect, targetItem: "stone",
      smeltLoaded: 4, deadlineTick: 800)
    input: ActorInput
    request: Option[BotQueryReq]
  task.handleSmeltReply(carrier, "interact", """{"ok":true,"moved":4}""")
  doAssert task.smeltPhase == smFindChestOut and task.deadlineTick > 800
  carrier.tick = 800
  task.stepSmelting(carrier, input, request)
  doAssert not task.finished and request.get().kind == "chestDestinations"
  carrier.tick = task.deadlineTick
  task.stepSmelting(carrier, input, request)
  doAssert task.finished and not task.ok and "carrying 4" in task.message

block copperBlockCraftWithdraw:
  # Crafting copper_block must withdraw 9 copper_ingot per block from shared chests,
  # chunking withdrawals > 64 so FolkPlayer.transfer's 1..64 limit never rejects large crafts.
  var
    actor = ActorView(x: 0.5, y: 65, z: 0.5, onGround: true)
    craft: BotTask
  craft.startCrafting(actor, "copper_block", 10)
  craft.handleCraftReply(actor, "craftIngredients",
    """{"ok":true,"chests":[{"x":1,"y":65,"z":0,"items":{"copper_ingot":96}}]}""")
  craft.handleCraftReply(actor, "findBlocks", """{"rows":[{"x":2,"y":65,"z":0}]}""")
  doAssert not craft.finished and craft.craftPhase == cfWalkChest
  doAssert craft.withdrawQueue == @[((1, 65, 0), "copper_ingot", 64), ((1, 65, 0), "copper_ingot", 26)]

block partyCompanionsFormation:
  # Multi-bot party escort sees fellow same-party Wayfolk bots via view.companions even with 0 human players,
  # while unrelated bystander players and non-party bots never perturb escort formation rank.
  let
    leader = PlayerInfo(id: 10, name: "EscortLeader", x: 3.5, y: 64.0, z: 7.5)
    alphaInfo = PlayerInfo(id: 11, name: "VanguardAlpha", x: 4.5, y: 64.0, z: 6.5, inSameParty: true)
    betaInfo = PlayerInfo(id: 12, name: "BuddyBeta", x: 4.5, y: 64.0, z: 8.5, inSameParty: true)
    bystanderBot = PlayerInfo(id: 13, name: "MinerBot", x: 4.0, y: 64.0, z: 5.0, inSameParty: false)
    bystanderHuman = PlayerInfo(id: 14, name: "Visitor", x: 4.0, y: 64.0, z: 4.0, inSameParty: false)
    alphaView = ActorView(entityId: 11, name: "VanguardAlpha", x: 4.5, y: 64.0, z: 6.5,
      players: @[bystanderHuman],
      companions: @[leader, betaInfo, bystanderBot])
    betaView = ActorView(entityId: 12, name: "BuddyBeta", x: 4.5, y: 64.0, z: 8.5,
      players: @[bystanderHuman],
      companions: @[leader, alphaInfo, bystanderBot])
    soloView = ActorView(entityId: 11, name: "VanguardAlpha", x: 4.5, y: 64.0, z: 6.5,
      players: @[bystanderHuman],
      companions: @[leader, bystanderBot])
  doAssert findLeader(alphaView, "EscortLeader").isSome
  doAssert findLeader(betaView, "EscortLeader").isSome
  let rA = partyCompanionRank(alphaView, "EscortLeader", leader.x, leader.z)
  let rB = partyCompanionRank(betaView, "EscortLeader", leader.x, leader.z)
  let rSolo = partyCompanionRank(soloView, "EscortLeader", leader.x, leader.z)
  doAssert rA.count == 2 and rB.count == 2 and rA.rank == 0 and rB.rank == 1
  doAssert rSolo.count == 1 and rSolo.rank == 0

block declutterMineralAndPlants:
  doAssert classifyItemCategory("copper_block") == "Ore & Stone"
  doAssert classifyItemCategory("powered_rail") == "Ore & Stone"
  doAssert classifyItemCategory("moss_carpet") == "Food & Crops"
  doAssert storageMatch("Ores & Metals", "copper_block") == 2
  doAssert storageClutter("furnace") and storageClutter("chest") and storageClutter("big_dripleaf")
  let
    oreChest = ChestInfo(pos: (-13, 71, 8), labels: @["Ore & Stone"], slots: 54, occupied: 23)
    woodChest = ChestInfo(pos: (-11, 71, 9), labels: @["Wood"], slots: 54, occupied: 13)
    foodChest = ChestInfo(pos: (-7, 71, 4), labels: @["Food & Crops"], slots: 54, occupied: 13)
    chests = @[oreChest, woodChest, foodChest]
  doAssert findSortDestination(chests, (0, 0, 0), "copper_block") == some((-13, 71, 8))
  doAssert findSortDestination(chests, (-11, 71, 9), "iron_door") == some((-13, 71, 8))
  doAssert storageMatch("Wood", "iron_door") == 0
  doAssert storageMatch("Ores & Metals", "iron_door") == 2
  doAssert findSortDestination(chests, (0, 0, 0), "rail") == some((-13, 71, 8))
  doAssert findSortDestination(chests, (0, 0, 0), "chest") == some((-11, 71, 9))
  doAssert findSortDestination(chests, (0, 0, 0), "moss_carpet") == some((-7, 71, 4))

block declutterPaperAndMushrooms:
  # #172: carried paper and mushrooms are surplus clutter base_upkeep should stash.
  doAssert storageClutter("paper")
  doAssert storageClutter("brown_mushroom")
  doAssert storageClutter("red_mushroom")
  doAssert storageClutter("rotten_flesh")
  doAssert not storageClutter("bread")
  doAssert not storageClutter("stick")
