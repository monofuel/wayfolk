## Exercise interrupted crop work and the small emergency bread batch.

import
  std/[options, strutils, tables],
  bot/[farm_bounds, farming, provisions, safety, task_resume, types],
  observations/chat_location

let
  crop: BlockPos = (-28, 70, -25)
  lower = ActorView(x: -27.5, y: 68, z: -24.5, onGround: true, tick: 10,
    inventory: @[InvItem(item: "wheat_seeds", count: 1)])
  beside = ActorView(x: -26.5, y: 70, z: -24.5, onGround: true, tick: 11,
    inventory: lower.inventory)
var
  task = BotTask(kind: tkTendCrops, farmBed: some((-30, 70, -22)),
    farmCropPos: some(crop), farmPhase: fmReplant, farmSeedItem: "wheat_seeds", deadlineTick: 100)
  input: ActorInput
  query: Option[BotQueryReq]

task.stepFarming(lower, input, query)
doAssert task.farmPhase == fmWalkReplant and query.isNone
task.nav.failed = true
task.nav.repathRetries = 5
task.prepareResumedTask(80)
doAssert not task.nav.failed and task.nav.repathRetries == 0
doAssert task.nav.arrivalY == 1.25 and task.nav.allowSurveyedDrop
doAssert not lower.canReachPlantingCell(crop)
task.stepFarming(lower, input, query)
doAssert task.farmPhase == fmWalkReplant
query = none(BotQueryReq)
task.stepFarming(beside, input, query)
doAssert task.farmPhase == fmReplant and query.isNone
task.stepFarming(beside, input, query)
doAssert query.get().kind == "interact"

for wheat in [2, 3, 6, 12, 15]:
  var pantry = BotTask(kind: tkBaseUpkeep)
  let owner = ActorView(inventory: @[InvItem(item: "wheat", count: wheat)])
  doAssert pantry.stockBread(owner) == (wheat >= 3)
  if wheat >= 3:
    let len = min(2, wheat div 3)
    doAssert pantry.craftQueue == @[("bread", len)] and pantry.breadBefore == len
    doAssert pantry.upkeepPhase == ukFindTable

var prepared = BotTask(kind: tkBaseUpkeep)
doAssert not prepared.stockBread(ActorView(inventory:
  @[InvItem(item: "wheat", count: 12), InvItem(item: "cooked_beef", count: 3)]))

block replenishSharedBread:
  let
    shelf: BlockPos = (-39, 64, -332)
    baker = ActorView(inventory: @[InvItem(item: "bread", count: 8)])
    crops = ChestInfo(pos: shelf, labels: @["Food & Crops"], slots: 54,
      occupied: 2, items: {"wheat": 24, "bread": 9}.toTable)
  var pantry = BotTask(kind: tkBaseUpkeep, cropShelves: @[crops])
  doAssert pantry.stockBread(baker)
  doAssert pantry.withdrawQueue == @[(shelf, "wheat", 12)]
  doAssert pantry.craftQueue == @[("bread", 4)]

  pantry = BotTask(kind: tkBaseUpkeep, cropShelves: @[crops])
  pantry.cropShelves[0].items["bread"] = SharedBreadTarget - 1
  doAssert pantry.stockBread(baker)
  doAssert pantry.withdrawQueue == @[(shelf, "wheat", 3)]
  doAssert pantry.craftQueue == @[("bread", 1)]

  pantry = BotTask(kind: tkBaseUpkeep, cropShelves: @[crops])
  pantry.cropShelves[0].items["bread"] = SharedBreadTarget
  doAssert not pantry.stockBread(baker)
  doAssert pantry.withdrawQueue.len == 0 and pantry.craftQueue.len == 0

block fullPackCarriedWheatBreadCompression:
  # Ticket #156: a >=30-slot pack carrying >=64 wheat with no labeled shelf room
  # must still bake from carried wheat into existing bread stacks instead of giving up.
  var inv: seq[InvItem] = @[]
  for _ in 0 ..< 6: inv.add InvItem(item: "wheat", count: 64)
  inv.add InvItem(item: "wheat", count: 37)            # 421 carried wheat total
  inv.add InvItem(item: "bread", count: 8)             # 56 free bread room in this stack
  while inv.len < 36: inv.add InvItem(item: "wheat_seeds", count: 64)
  doAssert inv.len == 36
  let packer = ActorView(inventory: inv)
  doAssert packer.hasSafetyFood()                       # bread keeps emergency=false
  var pantry = BotTask(kind: tkBaseUpkeep)               # no cropShelves -> shelf.isNone
  doAssert pantry.stockBread(packer)
  doAssert pantry.craftQueue == @[("bread", 56)]         # min(56 room, min(64, (421-12) div 3))
  doAssert pantry.withdrawQueue.len == 0                # baked purely from carried wheat
  doAssert pantry.upkeepPhase == ukFindTable
  doAssert pantry.breadBefore == 8 + 56

  # Non-full pack keeps the old behavior: no shelf room and not >=30 slots -> give up.
  var smallInv: seq[InvItem] = @[]
  for _ in 0 ..< 4: smallInv.add InvItem(item: "wheat", count: 64)   # 256 wheat
  smallInv.add InvItem(item: "bread", count: 8)
  doAssert smallInv.len == 5
  var smallPantry = BotTask(kind: tkBaseUpkeep)
  doAssert not smallPantry.stockBread(ActorView(inventory: smallInv))

block locationOnMovingBetweenLevels:
  let legacy = "ABOVE GROUND on the surface (NOT in a cave—ignore any older cave messages)"
  let lowOutside = "Physical status: UNDERGROUND / IN A CAVE (Y=63, below the surface—NOT on the surface at base). Task: walking."
  let corrected = terrainChatHint(legacy, 67.0, some(71.0), "dirt")
  doAssert "BELOW NATURAL GROUND under dirt" in corrected and "ABOVE GROUND" notin corrected
  doAssert "At Y=71.0 with air" in terrainChatHint(legacy, 71.0, some(71.0), "air")
  doAssert "with spruce_planks" in terrainChatHint(legacy, 67.0, some(71.0), "spruce_planks")
  let correctedLow = terrainChatHint(lowOutside, 63.0, some(71.0), "air")
  doAssert "At Y=63.0 with air" in correctedLow and "Task: walking" in correctedLow
  doAssert "UNDERGROUND / IN A CAVE" notin correctedLow
  doAssert "BELOW NATURAL GROUND" in terrainChatHint(legacy, -56.0, none(float), "deepslate")
