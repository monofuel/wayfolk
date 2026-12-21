## Exercise final farm inspection independently of unreliable action counts.
import
  std/[json,options,strformat,strutils],
  bot/[roads,types],
  policy/[actors,mine_memory]

var samples: seq[string]
for x in -4..4:
  for z in -4..4:
    samples.add &"{x},62,{z},dirt"
    if x == 0 and z == 0: samples.add "0,63,0,water"
    else:
      samples.add &"{x},63,{z},farmland"
      samples.add &"{x},64,{z},wheat"

let complete = samples.join(";")
# Softmax has a lit passage under three adjacent crops. Keep the roof and headroom.
let passage = complete.replace(";1,62,0,dirt",";1,62,0,vine").replace(
  ";2,62,0,dirt",";2,62,0,vine;2,61,0,vine;2,60,0,torch").replace(";3,62,0,dirt",";3,62,0,vine")
for region in [complete,passage,passage.replace(";2,60,0,torch",";2,60,0,air"),
    passage.replace(";1,62,1,dirt",";1,62,1,air"),"","error: chunk unavailable",complete.replace("0,63,0,water","0,63,0,dirt"),
    complete.replace("4,64,4,wheat","4,64,4,chest"),
    complete.replace("2,63,2,farmland","2,63,2,dirt"),
    complete.replace("2,62,2,dirt","2,62,2,air")]:
  var t = BotTask(kind:tkBuildRoad,roadIsFarm:true,roadCenter:(0,64,0),
    roadPhase:rdReviewFarm,roadPlaced:80,deadlineTick:100)
  t.handleRoadReply(ActorView(),"region",region)
  doAssert t.finished and t.ok == (region in [complete, passage])
  if t.ok: doAssert t.farmBed == some((0,64,0))
  else: doAssert "9x9 farm" notin t.message and t.farmBed.isNone

var
  task = BotTask(kind:tkBuildRoad,roadIsFarm:true,roadPlaced:1)
  input: ActorInput
  query: Option[BotQueryReq]
task.stepRoadOrFarm(ActorView(),input,query)
doAssert task.finished and not task.ok

# Verified 9x9 farm bed center persists in basePlan independently of watchedWheat (cleared when players join).
var f = Folk(name: "Monofarer", memory: newJObject())
doAssert f.observedFarmBed().isNone
f.saveFarmBed((-20, 64, -335))
doAssert f.memoryDirty
doAssert f.observedFarmBed() == some((-20, 64, -335))
f.memoryDirty = false
f.saveFarmBed((-20, 64, -335))
doAssert not f.memoryDirty
