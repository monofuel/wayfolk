## Exercise interrupted crop work and the small emergency bread batch.

import
  std/options,
  bot/[farm_bounds, farming, provisions, task_resume, types]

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
