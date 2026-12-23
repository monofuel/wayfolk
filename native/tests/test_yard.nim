## A broad two-layer pit has no solid cardinal neighbors at its center.

import
  std/[options, strutils, tables],
  bot/[cavity_light, roads, types, yard, yard_gates, yard_obstructions]

block rotatedGateLane:
  let p = (4,71,4)
  var layout = {
    p: "spruce_fence_gate", (4,70,4): "dirt_path",
    (4,71,3): "spruce_fence_gate", (4,71,5): "spruce_fence_gate",
    (3,70,4): "grass_block"
  }.toTable
  doAssert layout.gateLane(p) == ("west",(3,71,4))
  layout[(5,70,4)] = "grass_block"
  layout[(5,71,4)] = "torch"
  doAssert layout.gateLane(p, some((6,71,4))) == ("west",(5,71,4))
  layout[(3,71,4)] = "spruce_fence"
  layout[(5,71,4)] = "spruce_fence"
  doAssert layout.gateLane(p).facing == ""

block stepClearAfterGatePickup:
  let view = ActorView(x: 3.71,y:71,z:4.57,onGround:true,
    inventory: @[InvItem(item:"spruce_fence_gate",count:1)])
  var task = BotTask(roadPhase:rdGatePickup,targetPos:(4,71,4),roadStart:(3,71,4),
    targetItem:"spruce_fence_gate")
  var input: ActorInput
  var req: Option[BotQueryReq]
  task.stepGateAudit(view,input,req)
  doAssert task.nav.targetX == 3.25 and input.forward > 0 and task.roadPhase == rdGatePickup
  task.nav.stuckTicks = 6
  task.nav.lastX = view.x
  task.nav.lastZ = view.z
  task.stepGateAudit(view,input,req)
  doAssert task.nav.stuckTicks == 7

block closeOpenGateDuringPatrol:
  let gate = (-29,72,29)
  var task = BotTask(roadPhase:rdGateNeighbors,targetPos:gate)
  var actor = ActorView(x: -29.5,y:72,z:29.5,onGround:true)
  let endLeaf = "-29,72,29,spruce_fence_gate;-29,71,29,grass_block;" &
    "-29,72,28,cobbled_deepslate;-29,72,30,spruce_fence_gate;-30,71,29,grass_block"
  let open = """{"ok":true,"block":"spruce_fence_gate","facing":"east","open":true,"powered":false}"""
  let closed = """{"ok":true,"block":"spruce_fence_gate","facing":"east","open":false}"""
  task.gateReply(actor,"region",endLeaf)
  doAssert task.roadPhase == rdGateRead
  task.gateReply(actor,"inspect",open)
  doAssert task.roadPhase == rdGateApproach and task.mineFace == ""
  task.roadPhase = rdGateConfirm
  task.gateReply(actor,"inspect",open)
  var input: ActorInput
  var req: Option[BotQueryReq]
  actor.hasLook = true
  actor.look = (-29,72,30)
  actor.lookBlock = "spruce_fence_gate"
  task.stepGateAudit(actor,input,req)
  doAssert req.isNone and task.roadPhase == rdGateClose
  actor.look = gate
  task.stepGateAudit(actor,input,req)
  doAssert req.get.kind == "interact" and "\"open\":false" in req.get.payload
  task.gateReply(actor,"interact",closed)
  doAssert task.roadPhase == rdGateClosedRead and not task.finished
  task.gateReply(actor,"inspect",closed)
  doAssert task.finished and task.ok and task.tidyFilled == 1

block hatchAboveBlindShaft:
  var t = BotTask(tidyCenter:(0,71,0),tidyRadius:6)
  for x in -1..1:
    for z in -1..1:
      for y in 64..73:
        t.tidyLight[(x,y,z)] = 12
      for y in 65..69:
        t.tidyBlocks[(x,y,z)] = "stone"
  t.tidyBlocks[(0,70,0)] = "spruce_trapdoor"
  for y in 67..69: t.tidyBlocks[(0,y,0)] = "ladder"
  let p = (0,70,0)
  doAssert t.blindHatch(p).fill == @[(0,67,0),(0,68,0),(0,69,0)]
  t.tidyBlocks.del((0,66,1))
  t.tidyBlocks[(0,66,1)] = "wall_torch"
  doAssert t.blindHatch(p).fill.len == 0
  t.tidyBlocks[(0,66,1)] = "stone"
  t.tidyMines = @[(1,70,0)]
  doAssert t.blindHatch(p).fill.len == 0

block torchInClosedCourt:
  var t = BotTask(tidyCenter:(0,71,0),tidyRadius:6)
  for x in -2..2:
    for z in -2..2:
      for y in 67..72: t.tidyLight[(x,y,z)] = 12
      for y in 67..70:
        if x != 0 or z != 0 or y < 69: t.tidyBlocks[(x,y,z)] = "stone"
  let torch = (0,69,0)
  t.tidyBlocks[torch] = "wall_torch"
  let repair = t.closedCourt(torch,70)
  doAssert repair.remove == @[torch] and repair.fill.len == 2 and repair.stand.isSome
  t.tidyBlocks[(0,73,0)] = "stone"
  doAssert t.closedCourt(torch,70).fill.len == 0
  t.tidyBlocks.del((0,73,0))
  t.tidyBlocks.del((1,69,0))
  doAssert t.closedCourt(torch,70).fill.len == 0

proc basin(): BotTask =
  ## Build a surveyed yard with a 5 by 3 depression and an intact rim.
  result = BotTask(kind: tkTidyBase, tidyCenter: (0,71,0), tidyRadius: 5)
  for x in -5..5:
    for z in -5..5:
      result.tidyBlocks[(x,68,z)] = "stone"
      if abs(x) > 2 or abs(z) > 1:
        result.tidyBlocks[(x,69,z)] = "dirt"
        result.tidyBlocks[(x,70,z)] = "grass_block"

block surfaceBank:
  var task = basin()
  task.buildingKind = "surface"
  for x in -2..2:
    for z in -1..1:
      task.tidyBlocks[(x,67,z)] = "stone"
      task.tidyBlocks[(x,66,z)] = "stone"
      if x < 1 or z != 0:
        task.tidyBlocks[(x,69,z)] = "dirt"
        task.tidyBlocks[(x,70,z)] = "grass_block"
  task.tidyBlocks.del((2,67,0))
  task.planTidyHoles()
  doAssert task.roadCells == @[(1,69,0),(1,70,0)]
  task.tidyCenter.x = -3
  task.tidyRadius = 7
  task.planTidyHoles()
  doAssert task.roadCells == @[(1,69,0),(1,70,0)]
  doAssert task.surfaceBanks == @[(0,71,0),(0,71,0)]
  task.tidyMines.add (2,70,0)
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

block layers:
  var task = basin()
  task.planTidyHoles()
  doAssert task.roadCells.len == 30
  for i, cell in task.roadCells:
    doAssert cell.y == (if i < 15: 69 else: 70)
  doAssert supportedFill((0,70,0), "0,69,0,dirt")
  doAssert not supportedFill((0,70,0), "")
  doAssert not supportedFill((0,70,0), "0,69,0,dirt;0,70,0,chest")
  doAssert not supportedFill((0,70,0), "error: chunk unavailable")

block sideTunnel:
  var task = basin()
  task.tidyBlocks.del((3,69,0))
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

block deepShaft:
  var task = basin()
  task.tidyBlocks.del((0,68,0))
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

for marker in ["oak_wall_sign", "stone_stairs", "ladder", "water", "farmland", "wheat", "nether_portal"]:
  var task = basin()
  task.tidyBlocks[(0,70,0)] = marker
  task.planTidyHoles()
  doAssert task.roadCells.len == 0

block lowerWorld:
  let view = ActorView(y: -58, tick: 1)
  var
    task: BotTask
    input: ActorInput
    query: Option[BotQueryReq]
  task.startTidyBase(view, 6)
  task.stepRoadOrFarm(view, input, query)
  doAssert query.get().payload.split(',')[1] == "-64"

block litBasin:
  var task = basin()
  task.tidyBlocks.del((0,68,0))
  task.tidyBlocks[(0,67,0)] = "stone"
  for x in -2..2:
    for z in -1..1:
      for y in 68..70: task.tidyLight[(x,y,z)] = 8
  var dim = task
  dim.tidyLight[(0,68,0)] = 7
  dim.planTidyHoles()
  doAssert dim.roadCells.len == 0 and dim.tidyDark == 1
  var marked = task
  marked.tidyMines = @[(0,65,1)]
  marked.planTidyHoles()
  doAssert marked.roadCells.len == 0
  task.planTidyHoles()
  doAssert task.roadCells.len == 31 and task.roadCells[0] == (0,68,0)

block lightScan:
  var task = basin()
  task.tidyTileIdx = 4
  doAssert task.yardScan().kind == "blockLightRegion"
  doAssert not task.acceptYardScan("region","0,68,0,stone")
  doAssert not task.acceptYardScan("blockLightRegion","0,68,0,16")
  doAssert not task.acceptYardScan("blockLightRegion","")
  doAssert not task.acceptYardScan("blockLightRegion","0,68,0,8")
  doAssert task.tidyTileIdx == 4 and task.tidyLight.len == 0
  var rows: seq[string]
  for x in -5..0:
    for z in -5..0:
      for y in 59..74: rows.add $x & "," & $y & "," & $z & ",8"
  doAssert not task.acceptYardScan("blockLightRegion",rows.join(";") & ";" & rows[0])
  doAssert task.acceptYardScan("blockLightRegion",rows.join(";"))
  doAssert task.tidyLight[(0,68,0)] == 8
  var air = basin()
  doAssert air.acceptYardScan("region","")

block cavern:
  var task = BotTask(tidyCenter: (0,71,0), tidyRadius: 8)
  for x in 0..6:
    let y = max(68, 70-x)
    task.tidyBlocks[(x,y,0)] = "stone"
    if x >= 3:
      task.tidyBlocks[(x,71,0)] = "stone"
      task.tidyLight[(x,69,0)] = if x == 5: 0 else: 7
  var inaccessible = task
  inaccessible.tidyBlocks.del((2,68,0))
  inaccessible.planCavityLights()
  doAssert inaccessible.lightSpots.len == 0
  var lit = task
  for x in 3..6: lit.tidyLight[(x,69,0)] = 8
  lit.planCavityLights()
  doAssert lit.lightSpots.len == 0
  task.planCavityLights()
  doAssert task.lightSpots == @[(5,69,0)]
  let actor = ActorView(x: 5.5, y: 69, z: 0.5, inventory: @[InvItem(item: "torch", count: 2)])
  doAssert task.nextCavity(actor)
  task.roadPhase = rdCavityCheck
  var blocked = task
  blocked.cavityReply(actor,"5,68,0,stone;5,69,0,chest")
  doAssert blocked.roadPhase == rdCavityReturn and blocked.lightPlaced == 0
  task.cavityReply(actor,"5,68,0,stone")
  doAssert task.roadPhase == rdCavityPlace
  task.cavityReply(actor,"""{"ok":true}""")
  doAssert task.roadPhase == rdCavityVerify and task.lightPlaced == 0
  var stillDark = task
  stillDark.cavityReply(actor,"5,69,0,7")
  doAssert stillDark.lightPlaced == 0
  task.cavityReply(actor,"5,69,0,14")
  doAssert task.roadPhase == rdCavityReturn and task.lightPlaced == 1
  var input: ActorInput
  var request: Option[BotQueryReq]
  for p in [(4,69,0),(3,69,0),(2,69,0),(1,70,0),(0,71,0)]:
    let feet = ActorView(x: p[0].float+0.5, y: p[1].float, z: p[2].float+0.5, onGround: true)
    task.stepCavity(feet,input,request)
  doAssert task.finished and "Returned to the surveyed landing" in task.message

block ladderFoot:
  # East of the enchanting room the first covered step is below a higher roof.
  var t = BotTask(tidyCenter:(4,67,48),tidyRadius:4)
  for y in 67..69: t.tidyBlocks[(4,y,48)] = "ladder"
  t.tidyBlocks[(4,66,48)] = "grass_block"
  t.tidyBlocks[(3,65,48)] = "diorite"
  t.tidyBlocks[(3,64,49)] = "diorite"
  t.tidyLight[(3,65,49)] = 5
  t.tidyBlocks[(3,68,49)] = "stone"
  t.planCavityLights()
  doAssert t.lightSpots == @[(3,65,49)]
  doAssert t.roadCells == @[(3,66,48),(3,65,49)]

block coveredFloorAroundCorner:
  var t = BotTask(tidyCenter:(0,60,0),tidyRadius:6)
  let turn: seq[BlockPos] = @[(1,60,0),(1,60,-1),(1,60,-2),(2,60,-2),(3,60,-2)]
  let start: BlockPos = (0,60,0)
  for p in @[start] & turn:
    t.tidyBlocks[(p.x,59,p.z)] = "stone"
    t.tidyBlocks[(p.x,62,p.z)] = "stone"
  t.tidyLight[turn[^1]] = 0
  t.planCavityLights()
  doAssert t.lightSpots == @[turn[^1]]
  doAssert t.roadCells == turn
  let actor = ActorView(x: 0.5, y: 60, z: 0.5, inventory: @[InvItem(item: "torch", count: 2)])
  doAssert t.nextCavity(actor) and t.nav.targetX == 1.5 and t.nav.targetZ == 0.5

for lid in ["spruce_trapdoor", "iron_trapdoor", "stone"]:
  var t = BotTask(tidyCenter:(4,67,13),tidyRadius:4,buildingKind:"ascent",goalY:71)
  t.tidyBlocks[(4,66,13)] = "stone"
  for y in 67..70: t.tidyBlocks[(4,y,13)] = "ladder"
  t.tidyBlocks[(4,71,13)] = lid
  t.tidyBlocks[(4,70,14)] = "grass_block"
  t.planCavityLights()
  if lid == "spruce_trapdoor": doAssert t.roadCells == @[(4,71,14)]
  else: doAssert t.roadCells.len == 0

block frozenShore:
  var t = BotTask(tidyCenter:(52,63,2),tidyRadius:6,buildingKind:"ascent",goalY:66)
  for p in [(52,62,2),(51,62,2),(51,62,1)]: t.tidyBlocks[p] = "ice"
  t.tidyBlocks[(51,63,0)] = "cobblestone"
  t.tidyBlocks[(50,63,0)] = "cobblestone"
  t.tidyBlocks[(49,64,0)] = "packed_ice"
  t.tidyBlocks[(48,65,0)] = "packed_ice"
  t.planCavityLights()
  doAssert t.roadCells[^1] == (48,66,0)
  t.tidyBlocks[(51,62,1)] = "water"
  t.planCavityLights()
  doAssert t.roadCells.len == 0

block chasm:
  var t = BotTask(tidyCenter:(-29,57,-357),tidyRadius:12,buildingKind:"ascent",goalY:64)
  t.tidyBlocks[(-29,57,-357)] = "vine"
  for y in 58..63: t.tidyBlocks[(-29,y,-357)] = "ladder"
  t.tidyBlocks[(-29,64,-357)] = "oak_trapdoor"
  t.tidyBlocks[(-28,63,-357)] = "dirt"
  t.planCavityLights()
  doAssert t.roadCells == @[(-28,64,-357)]

block marker:
  var task = basin()
  task.tidyTileIdx = 8
  task.roadPhase = rdYardSigns
  task.minePhase = mnFindMineSign
  doAssert not task.yardReady("findBlocks", """{"rows":[{"x":2,"y":67,"z":3},{"x":-3,"y":71,"z":-2}],"complete":true}""")
  doAssert not task.yardReady("inspect", """{"ok":true,"front":[""],"back":["Mine"]}""")
  doAssert task.yardReady("inspect", """{"ok":true,"front":["Minecart Inside"]}""")
  doAssert task.mineAccess(-2,-1)
  doAssert not task.mineAccess(-3,-1)
  task.tidyBlocks.del((-3,70,-1))
  task.tidyBlocks[(-3,71,-2)] = "oak_wall_sign"
  task.planTidyHoles()
  doAssert task.roadCells == @[(-3,70,-1)]

block beyondMarker:
  var task = BotTask(tidyCenter: (-26,64,-326), tidyMines: @[(-21,59,-326)])
  for x in -26.. -22: task.tidyBlocks[(x,35-x,-325)] = "stone"
  doAssert task.mineAccess(-27,-325)
  doAssert not task.mineAccess(-27,-321)

block portalRemnant:
  var task: BotTask
  for x in 4..9:
    for y in 70..77:
      for z in 7..9: task.tidyLight[(x,y,z)] = 12
  for x in 6..7: task.tidyBlocks[(x,72,8)] = "obsidian"
  task.tidyBlocks[(5,76,8)] = "cobblestone"
  task.tidyBlocks[(5,77,8)] = "snow"
  task.auditRemnants()
  doAssert "partial portal" in task.message and "floating cobblestone" in task.message
  task.tidyBlocks[(5,75,8)] = "obsidian"
  for x in 6..7: task.tidyBlocks[(x,73,8)] = "nether_portal"
  task.auditRemnants()
  doAssert "partial portal" notin task.message and "floating cobblestone" notin task.message

block stationCorner:
  var t = BotTask(kind:tkTidyBase,buildingKind:"rails",tidyCenter:(-5,71,12),tidyRadius:6)
  t.tidyBlocks[(-5,71,13)] = "powered_rail"
  t.tidyBlocks[(-5,70,13)] = "grass_block"
  t.tidyBlocks[(-5,71,12)] = "rail"
  t.tidyBlocks[(-4,71,13)] = "rail"
  for y in 70..72: t.tidyLight[(-5,y,13)] = 12
  var junction = t
  junction.tidyBlocks[(-6,71,13)] = "rail"
  junction.auditRemnants()
  doAssert junction.railCells.len == 0
  t.tidyTileIdx = 7
  var light: seq[string]
  for x in -4..1:
    for y in 63..78:
      for z in 13..18: light.add [$x,$y,$z,"12"].join(",")
  doAssert t.acceptYardScan("blockLightRegion",light.join(";"))
  doAssert t.kind == tkLayRails and t.targetPos == (-5,71,13)

block exactStub:
  var t = BotTask(kind:tkTidyBase,buildingKind:"reclaim",tidyCenter:(-1,70,21),tidyRadius:6)
  for x in -2..0:
    for y in 69..71:
      for z in 20..23: t.tidyLight[(x,y,z)] = 11
  for z in 21..22: t.tidyBlocks[(-1,70,z)] = "rail"
  t.placedRails[(-1,70,21)] = "rail"
  var unknown = t
  unknown.auditRemnants()
  doAssert unknown.finished and not unknown.ok and unknown.railCells.len == 0
  t.placedRails[(-1,70,22)] = "rail"
  t.auditRemnants()
  doAssert t.kind == tkLayRails and t.railCells.len == 2

block torchRim:
  var task = basin()
  for x in -3..3:
    for z in -2..2:
      if abs(x) == 3 or abs(z) == 2:
        task.tidyBlocks[(x,71,z)] = "torch"
  task.planTidyHoles()
  doAssert task.roadCells.len == 30

block watersideRemnants:
  var task: BotTask
  for x in 17..22:
    for y in 68..73:
      for z in 12..17: task.tidyLight[(x,y,z)] = 12
  for (x,y,z) in [(19,71,15),(20,71,14),(21,71,15)]:
    task.tidyBlocks[(x,y,z)] = "cobblestone"
    task.tidyBlocks[(x,y-1,z)] = "cobblestone"
  task.tidyBlocks[(18,71,14)] = "cobblestone"
  task.tidyBlocks[(18,71,13)] = "grass_block"
  task.auditRemnants()
  doAssert "masonry hole at 20,71,15" in task.message
  doAssert "overhanging cobblestone at 18,71,14" in task.message
  task.tidyBlocks[(20,70,15)] = "cobblestone"
  task.tidyBlocks[(20,71,15)] = "cobblestone"
  task.tidyBlocks.del((18,71,14))
  task.auditRemnants()
  doAssert task.ok

block wallAdjacentPitSoftmax125:
  ## Reproduces Softmax (-17, 62, -344) including standing on dirt_path (c.y == y == 64)
  ## and storage hall cobblestone wall resting on dirt footing at Y=64.
  var task = BotTask(kind: tkTidyBase, buildingKind: "surface", tidyCenter: (-17, 64, -343), tidyRadius: 4)
  for x in -20.. -14:
    for z in -347.. -340:
      for y in 60..61: task.tidyBlocks[(x, y, z)] = "dirt"
      task.tidyBlocks[(x, 62, z)] = "grass_block"
      if z == -345:
        for y in 63..64: task.tidyBlocks[(x, y, z)] = "dirt"
        for y in 65..66: task.tidyBlocks[(x, y, z)] = "cobblestone"
      elif z == -343:
        task.tidyBlocks[(x, 63, z)] = "dirt"
        task.tidyBlocks[(x, 64, z)] = "dirt_path"
      elif z == -344 and x <= -18:
        task.tidyBlocks[(x, 63, z)] = "dirt"
        task.tidyBlocks[(x, 64, z)] = "grass_block"
      elif z == -344 and x >= -16:
        task.tidyBlocks[(x, 63, z)] = "grass_block"
      elif z >= -342:
        task.tidyBlocks[(x, 63, z)] = "dirt"
        task.tidyBlocks[(x, 64, z)] = "grass_block"
  task.planTidyHoles()
  doAssert task.roadCells == @[(-17, 63, -344), (-17, 64, -344)]
  doAssert task.surfaceBanks.len == 2 and task.surfaceBanks[0] == (-17, 65, -343)

block doorLandingHolePlannedAndAudited:
  var task = BotTask(kind: tkTidyBase, buildingKind: "audit", tidyCenter: (0, 71, 0), tidyRadius: 4)
  for x in -4..4:
    for z in -4..4:
      for y in 68..72:
        task.tidyLight[(x, y, z)] = 12
      task.tidyBlocks[(x, 68, z)] = "stone"
      task.tidyBlocks[(x, 69, z)] = "dirt"
      task.tidyBlocks[(x, 70, z)] = "grass_block"
  task.tidyBlocks[(0, 71, 0)] = "oak_door"
  task.tidyBlocks[(0, 72, 0)] = "oak_door"
  task.tidyBlocks.del((0, 70, 1))
  task.tidyBlocks.del((0, 69, 1))
  doAssert task.findDoorLandingHoles() == @[(0, 69, 1), (0, 70, 1)]
  var plan = task
  plan.buildingKind = ""
  plan.planTidyHoles()
  doAssert plan.roadCells == @[(0, 69, 1), (0, 70, 1)]
  task.auditRemnants()
  doAssert not task.ok and "unsafe door landing" in task.message

block doorLandingRespectsMineAccessAndWater:
  var task = BotTask(kind: tkTidyBase, tidyCenter: (0, 71, 0), tidyRadius: 4)
  for x in -4..4:
    for z in -4..4:
      task.tidyBlocks[(x, 68, z)] = "stone"
      task.tidyBlocks[(x, 69, z)] = "dirt"
      task.tidyBlocks[(x, 70, z)] = "grass_block"
  task.tidyBlocks[(0, 71, 0)] = "spruce_fence_gate"
  task.tidyMines = @[(0, 71, 2)]
  task.tidyBlocks.del((0, 70, 1))
  task.tidyBlocks[(0, 70, -1)] = "water"
  task.tidyBlocks.del((1, 70, -1))
  task.tidyBlocks[(1, 69, -1)] = "water"
  doAssert task.findDoorLandingHoles().len == 0

block wallDoorAdjacentSwissCheesePit:
  var task = BotTask(kind: tkTidyBase, tidyCenter: (0, 71, 0), tidyRadius: 4)
  for x in -4..4:
    for z in -4..4:
      for y in 68..72:
        task.tidyLight[(x, y, z)] = 12
      task.tidyBlocks[(x, 69, z)] = "stone"
      task.tidyBlocks[(x, 70, z)] = "grass_block"
  task.tidyBlocks[(0, 70, -1)] = "stone_bricks"
  task.tidyBlocks[(0, 71, -1)] = "spruce_door"
  task.tidyBlocks[(0, 72, -1)] = "spruce_door"
  task.tidyBlocks[(2, 70, -1)] = "bricks"
  task.tidyBlocks.del((0, 70, 0))
  task.tidyBlocks.del((2, 70, 0))
  task.planTidyHoles()
  doAssert task.roadCells == @[(0, 70, 0), (2, 70, 0)]

block wideMultiBlockQuarryTrenchAuditedAndPlanned:
  ## #87: wide 3x2 quarry trench >=2 blocks below local median grade is flagged by breach audit and planned bottom-up.
  var task = BotTask(kind: tkTidyBase, buildingKind: "breach", tidyCenter: (0, 71, 0), tidyRadius: 6)
  for x in -6..6:
    for z in -6..6:
      for y in 67..72:
        task.tidyLight[(x, y, z)] = 12
      task.tidyBlocks[(x, 67, z)] = "stone"
      task.tidyBlocks[(x, 68, z)] = "stone"
      task.tidyBlocks[(x, 69, z)] = "dirt"
      task.tidyBlocks[(x, 70, z)] = "grass_block"
  for x in -1..1:
    for z in 0..1:
      task.tidyBlocks.del((x, 70, z))
      task.tidyBlocks.del((x, 69, z))
  let wide = task.findWideYardDepressions(70)
  doAssert wide.pits == 1 and wide.cols == 6, "expected 1 wide pit with 6 cols, got " & $wide
  var plan = task
  plan.buildingKind = ""
  plan.planTidyHoles()
  doAssert plan.roadCells.len == 12 and plan.roadCells[0].y == 69 and plan.roadCells[^1].y == 70
  task.auditRemnants()
  doAssert not task.ok and "1 deep yard pit(s) at " in task.message
  # Signed mine entrance exempts the depression.
  var mined = BotTask(kind: tkTidyBase, tidyCenter: (0, 71, 0), tidyRadius: 6, tidyBlocks: task.tidyBlocks, tidyMines: @[(0, 71, 2)])
  doAssert mined.findWideYardDepressions(70).pits == 0

block wideQuarryWaterExempt:
  ## #87: natural water-filled 2x2 pond >=2 below grade must not be flagged or backfilled.
  var task = BotTask(kind: tkTidyBase, tidyCenter: (0, 71, 0), tidyRadius: 5)
  for x in -5..5:
    for z in -5..5:
      for y in 67..72:
        task.tidyLight[(x, y, z)] = 12
      task.tidyBlocks[(x, 67, z)] = "stone"
      task.tidyBlocks[(x, 68, z)] = "stone"
      task.tidyBlocks[(x, 69, z)] = "dirt"
      task.tidyBlocks[(x, 70, z)] = "grass_block"
  for x in 0..1:
    for z in 0..1:
      task.tidyBlocks.del((x, 70, z))
      task.tidyBlocks.del((x, 69, z))
      task.tidyBlocks[(x, 68, z)] = "water"
  doAssert task.findWideYardDepressions(70).pits == 0
  task.planTidyHoles()
  doAssert task.roadCells.len == 0
