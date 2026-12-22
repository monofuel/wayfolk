## A split bed with a blocked edge must not move, absorb stray wheat or unload cargo.
import
  std/[json, options, strformat, strutils, tables],
  bot/[farm_bounds, farm_terrace, farming, roads, task_resume, types]

var
  rows = newJArray()
  site: seq[string]
  t: BotTask
  input: ActorInput
  q: Option[BotQueryReq]
  view = ActorView(inventory: @[InvItem(item:"wheat",count:43)])

for (x,z) in FarmRim:
  site.add &"{x},64,{z},torch"
for x in -4..4:
  for z in -4..4:
    if x == 0 and z == 0: continue
    let y = if z < -2: 64 else: 63
    rows.add %*{"x":x,"y":y,"z":z}
    site.add &"{x},{y},{z},farmland"
    site.add &"{x},{y+1},{z},wheat"
site.add "5,64,1,wheat"
site.add "-4,65,4,chest"
startFarming(t,view,silent=true)
for i in 0..5:
  var page = newJArray()
  for j in 0..15: page.add rows[(16*i+j) mod rows.len]
  t.handleFarmReply(view,"findBlocks",$(%*{"rows":page,"truncated":true}))
  if i == 0: doAssert "after" in t.bedQuery.payload
doAssert t.farmPhase == fmRim
t.handleFarmReply(view,"region",site.join(";"))
doAssert t.farmBed.get() == (0,64,0)
t.stepFarming(view,input,q)
doAssert t.candidates.len == 80 and (5,64,1) notin t.candidates
doAssert (4,65,-4) in t.candidates
t.farmPhase = fmPlanDeposit
t.cropShelves = @[ChestInfo(pos:(0,64,0),labels: @["Food & Crops"],slots:27,occupied:27),
  ChestInfo(pos:(1,64,0),labels: @["Dropoff"],slots:27),
  ChestInfo(pos:(2,64,0),labels: @["Food & Crops"],slots:27)]
view.inventory[0].count = 45
view = ActorView(x:1.5,y:64,z:0.5,onGround:true,inventory:view.inventory)
q = none(BotQueryReq)
t.stepFarming(view,input,q)
doAssert t.targetChest == some((2,64,0)) and t.farmPhase == fmWalkChestOut
t.stepFarming(view,input,q)
t.stepFarming(view,input,q)
doAssert parseJson(q.get().payload)["count"].getInt() == 2
t.handleFarmReply(view,"interact","""{"ok":true,"moved":0}""")
doAssert t.farmPhase == fmPlanDeposit and (2,64,0) in t.skippedTrees

startBuildFarm(t,view,14,64,0,preferExisting=true)
t.handleRoadReply(view,"findBlocks",$(%*{"rows":rows}))
t.handleRoadReply(view,"region",site.join(";"))
doAssert t.roadCenter == (0,64,0) and t.roadPhase == rdFarmSurvey
startBuildFarm(t,view,14,64,0,preferExisting=true)
t.handleRoadReply(view,"findBlocks","""{"rows":[{"x":9,"y":63,"z":0}]}""")
doAssert t.finished and not t.ok
startBuildFarm(t,view,0,64,0)
for i in 0..3:
  t.handleRoadReply(view,"region",site.join(";"))
doAssert t.roadCenter == (0,64,0)

startFarming(t,view)
t.handleFarmReply(view,"findBlocks","""{"rows":[{"x":9,"y":63,"z":0}]}""")
doAssert t.farmPhase == fmScan and t.farmBed.isNone
t.handleFarmReply(view,"findBlocks","""{"rows":[{"x":9,"y":64,"z":0}]}""")
doAssert t.candidates == @[(9,64,0)]
startFarming(t,view,silent=true)
t.handleFarmReply(view,"findBlocks","""{"rows":[{"x":9,"y":63,"z":0}]}""")
q = none(BotQueryReq)
t.stepFarming(view,input,q)
doAssert t.finished and not t.ok and q.isNone
startFarming(t,view)
t.handleFarmReply(view,"findBlocks","")
doAssert t.finished and not t.ok

let basin = "0,62,0,dirt;1,63,0,dirt;-1,63,0,dirt;0,63,1,dirt;0,63,-1,dirt"
t.roadCenter = (0,64,0)
doAssert t.basinPhase(basin) == rdPourWater
doAssert t.basinPhase(basin & ";0,63,0,cobblestone;0,64,0,grass_block") == rdReviewFarm
doAssert t.basinPhase(basin.replace("0,62,0,dirt","0,62,0,air")) == rdReviewFarm
doAssert t.basinPhase(basin & ";0,63,0,dirt") == rdCutBasin
for pos in [(0,62,0),(1,63,0),(0,63,0)]:
  t = BotTask(kind:tkBuildRoad,roadIsFarm:true,roadPhase:rdCutBasin,roadCenter:(0,64,0),
    targetPos:(0,63,0),deadlineTick:100)
  input = ActorInput()
  var actor = ActorView(x:3.5,y:64.0,z:0.5,hasLook:true,look:pos,lookBlock:"dirt")
  t.stepRoadOrFarm(actor,input,q)
  doAssert not input.mine
  doAssert input.pitch > 27 and input.pitch < 30
  actor.yaw = input.yaw
  actor.pitch = input.pitch
  t.stepRoadOrFarm(actor,input,q)
  doAssert input.mine == (pos == (0,63,0))

let pond = basin.replace("0,62,0,dirt","0,62,0,water")
doAssert t.basinPhase(pond) == rdReviewFarm
doAssert t.basinPhase(pond & ";0,61,0,dirt") == rdPourWater
doAssert t.basinPhase(pond & ";0,61,0,water") == rdReviewFarm

let gap = basin.replace("0,62,0,dirt","0,61,0,dirt")
doAssert t.basinPhase(gap) == rdReviewFarm
doAssert t.basinPhase(gap, true) == rdBedSupport
doAssert t.basinPhase(gap & ";0,63,0,grass_block", true) == rdCutBasin
doAssert t.basinPhase(gap.replace("0,61,0,dirt","0,60,0,dirt"), true) == rdReviewFarm

# A path to the dropped wheat must survive the asynchronous reply. Ignore
# unrelated produce under the actor and a distant stack of the same item.
t = BotTask(kind:tkTendCrops, farmPhase:fmPickup, farmCropPos:some((3,64,0)),
  farmSeedItem:"wheat_seeds", targetItem:"wheat", deadlineTick:100)
view = ActorView(x:0.5,y:64.0,z:0.5,drops: @[
  DropInfo(item:"potato",x:0.5,y:64,z:0.5),
  DropInfo(item:"wheat",x:0.6,y:64,z:0.5),
  DropInfo(item:"wheat",x:3.125,y:63.9375,z:0.6)])
q = none(BotQueryReq)
t.stepFarming(view,input,q)
doAssert q.get().kind == "path" and t.nav.targetX == 3.5
t.nav.waitingPath = false
t.nav.waypoints = @[PathPoint(x:1.5,y:64,z:0.5)]
t.nav.repathAt = 40
q = none(BotQueryReq)
t.stepFarming(view,input,q)
doAssert q.isNone and input.forward > 0
view.drops.setLen(2)
t.stepFarming(view,input,q)
t.stepFarming(view,input,q)
doAssert t.farmPhase == fmReplant

for phase in [fmPickup, fmReplant]:
  t = BotTask(kind:tkTendCrops, farmPhase:phase, farmCropPos:some((3,64,0)),
    farmSeedItem:"wheat_seeds", targetItem:"wheat", farmHarvested:1, deadlineTick:100)
  t.prepareResumedTask(85)
  doAssert t.farmPhase == fmWalkReplant and t.nav.targetX == 3.5
  var displaced = ActorView(x:16.5,y:64,z:0.5, inventory: @[InvItem(item:"wheat_seeds",count:1)])
  q = none(BotQueryReq)
  t.stepFarming(displaced,input,q)
  doAssert q.get().kind == "path"
  displaced.x = 2.0
  q = none(BotQueryReq)
  t.stepFarming(displaced,input,q)
  doAssert t.farmPhase == fmReplant
  t.stepFarming(displaced,input,q)
  doAssert parseJson(q.get().payload)["x"].getInt == 3

for blockName in ["air","carrots","wheat"]:
  t = BotTask(kind:tkTendCrops, farmPhase:fmReplant, farmCropPos:some((0,64,0)),
    farmSeedItem:"wheat_seeds", farmHarvested:1, deadlineTick:100)
  t.handleFarmReply(view,"interact","""{"ok":true}""")
  doAssert t.farmReplanted == 0 and t.farmPhase == fmCheckCrop
  t.stepFarming(view,input,q)
  doAssert q.get().kind == "inspect"
  t.handleFarmReply(view,"inspect",$(%*{"ok":true,"block":blockName,"age":0,"maxAge":7}))
  if blockName == "wheat": doAssert t.farmReplanted == 1
  else: doAssert t.finished and not t.ok and t.farmReplanted == 0

let farmer = ActorView(inventory: @[InvItem(item:"stone_hoe",count:1),
  InvItem(item:"wheat_seeds",count:80)])
startBuildFarm(t,farmer,0,64,0)
for i in 0..3: t.handleRoadReply(farmer,"region",site.join(";") & ";0,63,0,water")
doAssert t.roadPhase == rdWalkCell and t.withdrawQueue.len == 0

block separateWaterApproaches:
  let dry = ActorView(x:0.5, y:64, z:0.5, inventory: @[InvItem(item:"bucket",count:1)])
  t = BotTask(kind:tkBuildRoad, roadIsFarm:true, roadPhase:rdFindWater)
  t.handleRoadReply(dry, "findBlocks", """{"rows":[{"x":2,"y":63,"z":0},{"x":3,"y":63,"z":0},{"x":-6,"y":62,"z":3}]}""")
  doAssert t.roadPhase == rdWalkWater and t.farmWaterSource == (2,63,0)
  t.roadPhase = rdScoopWater
  t.handleRoadReply(dry, "useWaterBucket", """{"ok":false,"error":"no water source at target"}""")
  doAssert t.roadPhase == rdWalkWater and t.farmWaterSource == (-6,62,3)
  t.roadPhase = rdScoopWater
  t.handleRoadReply(dry, "useWaterBucket", """{"ok":false}""")
  doAssert t.finished and not t.ok and not t.farmWaterPlaced

let raised = "1,62,0,dirt;1,63,0,dirt;1,64,0,farmland;1,65,0,wheat"
for col in [raised,raised.replace("1,62,0,dirt","1,62,0,air"),
    raised.replace("1,63,0,dirt","1,63,0,air"),raised.replace("wheat","chest")]:
  t = BotTask(kind:tkBuildRoad,roadIsFarm:true,roadCenter:(0,64,0),roadPhase:rdInspectCol,
    roadCells: @[(1,64,0)],farmWaterPlaced:true,farmBed:some((0,64,0)),deadlineTick:100)
  t.handleRoadReply(farmer,"region",col)
  if col == raised:
    doAssert t.roadPhase == rdHarvestTerrace
    t.stepRoadOrFarm(farmer,input,q)
    doAssert parseJson(q.get().payload)["y"].getInt() == 65
    t.handleRoadReply(farmer,"interact","""{"ok":false}""")
    doAssert t.roadPhase == rdReviewFarm
  else: doAssert t.roadPhase == rdReviewFarm

t = BotTask(kind:tkBuildRoad,roadIsFarm:true,roadPhase:rdShaveDirt,targetPos:(0,64,0),deadlineTick:100)
input = ActorInput()
t.stepRoadOrFarm(ActorView(players: @[PlayerInfo(x:0.5,y:65,z:0.5)]),input,q)
doAssert not input.mine and t.finished and not t.ok

# The previous approach to (-17,64,-334) stopped behind the crop in front.
var approach = ActorView(x: -16.59, y: 63.9375, z: -335.53, onGround: true,
  hasLook: true, look: (-17,64,-335), lookBlock: "wheat")
t = BotTask(kind: tkBuildRoad, roadIsFarm: true, farmWaterPlaced: true,
  roadCenter: (-20,64,-335), farmBed: some((-20,64,-335)), roadPhase: rdShaveDirt,
  targetPos: (-17,64,-334), roadCells: @[(-17,64,-334)], deadlineTick: 100, chopTicks: 4)
for mask in [255'u8, 0'u8]:
  approach.cliffDirMask = mask
  input = ActorInput()
  t.stepRoadOrFarm(approach, input, q)
  doAssert not input.mine and not input.jump and (input.forward > 0) == (mask == 0)
approach.look = t.targetPos
approach.yaw = input.yaw
approach.pitch = input.pitch
for name in ["chest", "grass_block"]:
  approach.lookBlock = name
  input = ActorInput()
  t.stepRoadOrFarm(approach, input, q)
  doAssert input.mine == (name == "grass_block")
approach.hasLook = false
input = ActorInput()
t.stepRoadOrFarm(approach, input, q)
doAssert t.roadPhase == rdInspectCol and not input.mine
t.handleRoadReply(approach, "region",
  "-17,62,-334,dirt;-17,63,-334,dirt;-17,64,-334,grass_block")
doAssert t.roadPhase == rdReviewFarm and not t.ok

# A normal tending pass used to replant every harvested terrace at the old height.
block lowered:
  var hand = ActorView(x: 0.5, y: 64, z: -2.5, inventory: @[
    InvItem(item: "stone_hoe", count: 1), InvItem(item: "wheat_seeds", count: 2)])
  let
    irrigated = site.join(";") & ";0,63,0,water;1,63,-3,dirt;1,62,-3,stone"
    stubble = irrigated.replace(";1,65,-3,wheat;", ";")
    cleared = stubble.replace(";1,64,-3,farmland;", ";")
  for sample in [stubble.replace("1,62,-3,stone","1,62,-3,air"),
      stubble.replace("0,63,0,water","0,63,0,dirt"), irrigated,
      stubble.replace("1,63,-3,dirt","1,63,-3,chest"), "", stubble]:
    t = BotTask(kind: tkTendCrops, farmPhase: fmRim, roadCenter: (0,64,0),
      targetItem: "wheat", farmSeedItem: "wheat_seeds", pickupTicks: 4,
      farmCropPos: some((1,65,-3)), deadlineTick: 100)
    t.handleFarmReply(hand,"region",irrigated)
    t.farmPhase = fmPickup
    t.stepFarming(hand,input,q)
    doAssert t.farmPhase == fmSurveyLevel
    t.handleFarmReply(hand,"region",sample)
    if sample != stubble:
      doAssert t.farmPhase == fmReplant
      continue
    doAssert t.farmPhase == fmLowerLevel and t.targetPos == (1,64,-3)
    hand.hasLook = true
    hand.look = t.targetPos
    hand.lookBlock = "farmland"
    input = ActorInput()
    t.stepFarming(hand,input,q)
    hand.yaw = input.yaw
    hand.pitch = input.pitch
    t.stepFarming(hand,input,q)
    doAssert input.mine
    hand.hasLook = false
    input = ActorInput()
    t.stepFarming(hand,input,q)
    doAssert not input.mine and t.farmPhase == fmCheckLevel
    t.handleFarmReply(hand,"region",cleared)
    doAssert t.farmPhase == fmTillLevel and t.farmCropPos.get() == (1,64,-3)
    t.stepFarming(hand,input,q)
    doAssert parseJson(q.get().payload)["y"].getInt == 63
    t.handleFarmReply(hand,"interact","""{"ok":true,"block":"farmland"}""")
    t.stepFarming(hand,input,q)
    doAssert parseJson(q.get().payload)["y"].getInt == 64
    t.handleFarmReply(hand,"interact","""{"ok":true}""")
    t.handleFarmReply(hand,"inspect","""{"ok":true,"block":"wheat","age":0,"maxAge":7}""")
    doAssert t.farmReplanted == 1

# A bed crossing between watches lost the north row. A bare neighbor was never planted.
block crossed:
  let damaged = site.join(";").replace(";1,63,1,farmland;1,64,1,wheat;", ";1,63,1,grass_block;") &
    ";0,63,0,water;1,62,1,dirt"
  for known in [false,true]:
    t = BotTask(kind:tkTendCrops,roadCenter:(0,64,0),farmChecking:true)
    t.surveyRim(damaged)
    if known: t.priorWheat = @[(1,64,1)]
    t.farmPhase = fmAudit
    t.handleFarmReply(farmer,"region",damaged)
    if known: doAssert t.farmPhase == fmReturnCell and t.farmCropPos.get == (1,64,1)
    else: doAssert t.finished and t.ok

  # A single missing plant survives a reload even without prior crop memory.
  let bare = damaged.replace("1,63,1,grass_block","1,63,1,farmland")
  let nearby = ActorView(x:1.5,y:64,z:2.5,inventory: @[InvItem(item:"wheat_seeds",count:1)])
  for (known, enclosed) in [(false,false),(true,false),(false,true)]:
    let field = if enclosed: bare else: bare.replace(";1,64,2,wheat", "")
    t = BotTask(kind:tkTendCrops,roadCenter:(0,64,0),farmChecking:true)
    t.surveyRim(field)
    if known: t.priorWheat = @[(1,64,1)]
    t.farmPhase = fmAudit
    t.handleFarmReply(nearby,"region",field)
    if known or enclosed: doAssert t.farmPhase == fmReplant and t.farmCropPos.get == (1,64,1)
    else: doAssert t.finished and t.ok

block wornSoilOnEstablishedBed:
  let gaps = [(-4,-3),(-4,0),(1,-2),(3,-1)]
  var rows: seq[string]
  for (x,z) in FarmRim: rows.add &"{x},70,{z},torch"
  for x in -4..4:
    for z in -4..4:
      if x == 0 and z == 0:
        rows.add "0,69,0,water"
      elif (x,z) in gaps:
        rows.add &"{x},69,{z},grass_block"
      else:
        rows.add &"{x},69,{z},farmland"
        rows.add &"{x},70,{z},wheat"
      rows.add &"{x},68,{z},dirt"
  let plot = rows.join(";")
  let equipped = ActorView(x: -3.5,y:70,z: -0.5,
    inventory: @[InvItem(item:"stone_hoe",count:1),InvItem(item:"wheat_seeds",count:8)])
  t = BotTask(kind:tkTendCrops,roadCenter:(0,70,0),farmChecking:true)
  t.surveyRim(plot)
  for (x,z) in gaps: doAssert t.farmSurveyBlocks.wornWheatSoil((0,70,0),(x,70,z))
  doAssert not t.farmSurveyBlocks.wornWheatSoil((0,70,0),(0,70,0))
  t.farmPhase = fmAudit
  t.handleFarmReply(equipped,"region",plot)
  doAssert t.farmPhase in {fmTillLevel,fmReturnCell}
  let p = t.farmCropPos.get()
  doAssert (p.x,p.z) in gaps
  t.farmPhase = fmTillLevel
  t.handleFarmReply(equipped,"interact","""{"ok":false,"block":"grass_block"}""")
  doAssert t.finished and not t.ok

block grassAboveLitFarmPassage:
  let
    center: BlockPos = (-30,70,-22)
    gap: BlockPos = (-34,70,-23)
    withSeeds = ActorView(x: -33.5,y:70,z: -23.5,
      inventory: @[InvItem(item:"wheat_seeds",count:1)])
  var withHoe = withSeeds
  withHoe.inventory.add InvItem(item:"stone_hoe",count:1)
  var surveyed: seq[string]
  for dx in -4..4:
    for dz in -4..4:
      let (x,z) = (center.x+dx,center.z+dz)
      if dx == 0 and dz == 0: surveyed.add &"{x},69,{z},water"
      elif (x,70,z) == gap: surveyed.add &"{x},69,{z},grass_block"
      else:
        surveyed.add &"{x},69,{z},farmland"
        surveyed.add &"{x},70,{z},wheat"
      if x != gap.x or abs(z-gap.z) > 1: surveyed.add &"{x},68,{z},dirt"
  for z in gap.z-1..gap.z+1: surveyed.add &"{gap.x-1},68,{z},dirt"
  let
    shallow = surveyed.join(";")
    complete = shallow & &";{gap.x},66,{gap.z},torch"
  for actor in [withSeeds,withHoe]:
    startFarming(t,actor,bed=some(center))
    t.surveyRim(complete)
    doAssert t.farmBed == some(center)
    t.farmPhase = fmAudit
    t.farmChecking = true
    doAssert t.terraceQuery().payload.split(',')[1] == "66"
    doAssert not t.farmSurveyBlocks.wornWheatSoil(center,(gap.x-1,gap.y,gap.z))
    t.handleFarmReply(actor,"region",shallow)
    doAssert t.farmCropPos.isNone
    t.finished = false
    t.handleFarmReply(actor,"region",complete)
    doAssert t.farmPhase == fmTillLevel and t.farmCropPos == some(gap)
    q = none(BotQueryReq)
    t.stepFarming(actor,input,q)
    if actor.findCarriedHoe() < 0:
      # #118: a missing hoe now starts a fetch/craft quest instead of failing.
      doAssert q.get().kind == "craftIngredients" and t.farmPhase == fmCheckHoe
      doAssert t.farmTriedHoe and not t.finished
      continue
    doAssert parseJson(q.get.payload) == %*{"action":"till","x":gap.x,"y":69,"z":gap.z}
    t.handleFarmReply(actor,"interact","""{"ok":true,"block":"farmland"}""")
    t.stepFarming(actor,input,q)
    doAssert parseJson(q.get.payload) == %*{"action":"placeBlock","x":gap.x,"y":70,"z":gap.z,"item":"wheat_seeds"}
    t.handleFarmReply(actor,"interact","""{"ok":true}""")
    t.handleFarmReply(actor,"inspect","""{"ok":true,"block":"wheat","age":0,"maxAge":7}""")
    doAssert t.farmRestored == 1 and t.farmPhase == fmAudit

block irrigatedBedAutoRecognition:
  # An existing irrigated base farm bed (center water + >=20 farmland) is recognized even if rim torches
  # were knocked off, while a small scattered player garden (<=8 farmland) is still left alone.
  var irrigated = initTable[BlockPos, string]()
  irrigated[(0, 69, 0)] = "water"
  for dx in -2 .. 2:
    for dz in -2 .. 2:
      if dx != 0 or dz != 0:
        irrigated[(dx, 69, dz)] = "farmland"
  doAssert irrigated.markedPlot((0, 70, 0)) == some((0, 70, 0))
  var smallGarden = initTable[BlockPos, string]()
  smallGarden[(0, 69, 0)] = "water"
  for dx in -1 .. 1:
    for dz in -1 .. 1:
      if dx != 0 or dz != 0:
        smallGarden[(dx, 69, dz)] = "farmland"
  doAssert smallGarden.markedPlot((0, 70, 0)).isNone

block replantFailureSetsOkFalseAndSkipsFailedCell:
  # Phase 4 Snowhaven fix: unreplantable cells set ok=false + record in skippedTrees,
  # early-exit cleanly when out of seeds, and skip blocked cells to replant valid missing cells.
  var baseRows: seq[string]
  for (x, z) in FarmRim: baseRows.add &"{x},70,{z},torch"
  for x in -4 .. 4:
    for z in -4 .. 4:
      if x == 0 and z == 0:
        baseRows.add "0,69,0,water"
      else:
        baseRows.add &"{x},69,{z},farmland"
        baseRows.add &"{x},70,{z},wheat"
      baseRows.add &"{x},68,{z},dirt"
  let initialField = baseRows.join(";")
  let missingOneField = initialField.replace(";-4,70,-3,wheat", "")
  let blockedOnlyField = initialField.replace(";-3,70,-3,wheat", ";-3,70,-3,cobblestone")
  let mixedField = missingOneField.replace(";-3,70,-3,wheat", ";-3,70,-3,cobblestone")

  # 1. Out of seeds -> finishes cleanly with ok=false and early-exits.
  var outOfSeeds = BotTask(kind: tkTendCrops, roadCenter: (0, 70, 0), farmChecking: true)
  outOfSeeds.surveyRim(initialField)
  outOfSeeds.farmPhase = fmAudit
  outOfSeeds.handleFarmReply(ActorView(x: -3.5, y: 70, z: -2.5), "region", missingOneField)
  doAssert outOfSeeds.finished and not outOfSeeds.ok and "Out of wheat_seeds" in outOfSeeds.message, outOfSeeds.message
  doAssert (-4, 70, -3) in outOfSeeds.skippedTrees

  # 2. Only blocked cell missing -> finishes with ok=false and records cell in skippedTrees.
  var blockedOnly = BotTask(kind: tkTendCrops, roadCenter: (0, 70, 0), farmChecking: true)
  blockedOnly.surveyRim(initialField)
  blockedOnly.farmPhase = fmAudit
  let withSeeds = ActorView(x: -3.5, y: 70, z: -2.5, inventory: @[InvItem(item: "wheat_seeds", count: 4)])
  blockedOnly.handleFarmReply(withSeeds, "region", blockedOnlyField)
  doAssert blockedOnly.finished and not blockedOnly.ok and "Could not safely replant" in blockedOnly.message, blockedOnly.message
  doAssert (-3, 70, -3) in blockedOnly.skippedTrees

  # 3. Blocked cell + valid missing cell -> skips blocked cell and replants valid cell!
  var mixed = BotTask(kind: tkTendCrops, roadCenter: (0, 70, 0), farmChecking: true)
  mixed.surveyRim(initialField)
  mixed.farmPhase = fmAudit
  mixed.handleFarmReply(withSeeds, "region", mixedField)
  doAssert not mixed.finished and mixed.farmCropPos == some((-4, 70, -3)), mixed.message

block autonomousHoeRestockFromChest:
  # #118: a missing hoe triggers a chest fetch instead of failing replanting.
  var
    task = BotTask(kind: tkTendCrops, farmPhase: fmTillLevel,
      farmCropPos: some((0, 64, 0)), deadlineTick: 100)
    view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
    input: ActorInput
    q: Option[BotQueryReq]
  task.stepFarming(view, input, q)
  doAssert q.get().kind == "craftIngredients" and task.farmPhase == fmCheckHoe
  doAssert task.farmTriedHoe
  task.handleFarmReply(view, "craftIngredients",
    """{"ok":true,"chests":[{"x":2,"y":64,"z":0,"items":{"iron_hoe":1}}]}""")
  doAssert task.farmPhase == fmWalkHoeChest and task.withdrawQueue.len == 1
  doAssert task.withdrawQueue[0].item == "iron_hoe"
  task.farmPhase = fmTakeHoe
  q = none(BotQueryReq)
  task.stepFarming(view, input, q)
  doAssert q.get().kind == "interact"
  task.handleFarmReply(view, "interact", """{"ok":true}""")
  doAssert task.farmPhase == fmTillLevel and task.withdrawQueue.len == 0

block autonomousHoeCraftedFromChestIngredients:
  # #118: with cobblestone + sticks in a chest but no hoe, craft a stone_hoe.
  var
    task = BotTask(kind: tkTendCrops, farmPhase: fmTillLevel,
      farmCropPos: some((0, 64, 0)), deadlineTick: 100)
    view = ActorView(x: 0.5, y: 64, z: 0.5, onGround: true)
    input: ActorInput
    q: Option[BotQueryReq]
  task.stepFarming(view, input, q)
  doAssert q.get().kind == "craftIngredients" and task.farmPhase == fmCheckHoe
  task.handleFarmReply(view, "craftIngredients",
    """{"ok":true,"chests":[{"x":2,"y":64,"z":0,"items":{"cobblestone":4,"stick":4}}]}""")
  doAssert task.farmPhase == fmFindHoeTable
  doAssert task.craftQueue.len == 1 and task.craftQueue[0].item == "stone_hoe"
  task.handleFarmReply(view, "findBlocks", """{"rows":[{"x":1,"y":64,"z":0}]}""")
  doAssert task.farmPhase == fmWalkHoeTable and task.tablePos == some((1, 64, 0))
  task.farmPhase = fmCraftHoe
  q = none(BotQueryReq)
  task.stepFarming(view, input, q)
  doAssert q.get().kind == "craft"
  task.handleFarmReply(view, "craft", """{"ok":true,"crafted":1}""")
  doAssert task.farmPhase == fmTillLevel and task.craftQueue.len == 0
