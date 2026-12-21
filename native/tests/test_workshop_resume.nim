## Exercise the ordinary building action and restart with a partially placed shell.
import
  std/[json, options, os, strformat, strutils, tables, tempfiles],
  bot/[build_checks, builder, restoration, runner]

proc restart(task: BotTask, view: ActorView, dir: string): BotTask =
  ## Reopen the job database as the host does, without reusing task memory.
  saveActiveTask("Builder", $task.kind, $task.serializeTask())
  closeJobStore()
  openJobStore(dir)
  doAssert result.resumeTask(view, parseJson(loadActiveTask("Builder")))
  doAssert result.buildPhase == bsVerifyBuild and result.clearCells.len == 0
  doAssert result.origin == task.origin and result.replyRecipient == task.replyRecipient
  doAssert result.restoring == task.restoring and result.woodPrefix == task.woodPrefix
  doAssert result.buildFacing == task.buildFacing
  doAssert result.buildLanding == task.buildLanding

proc main() =
  ## Check partial new construction and an occupied, rotated pier conversion.
  let dir = createTempDir("wayfolk_workshop_", "")
  defer:
    closeJobStore()
    removeDir(dir)
  openJobStore(dir)
  var
    t: BotTask
    view = ActorView(name: "Builder")
  for item in ["spruce_log", "spruce_planks", "spruce_fence", "spruce_door",
      "furnace", "chest", "crafting_table", "torch", "cobblestone"]:
    view.inventory.add InvItem(item: item, count: 64)
  view.inventory.add InvItem(item: "spruce_planks", count: 64)
  doAssert t.dispatchActionJson(view,
    """{"action":"build_crafting","x":4,"y":4,"z":4}""", "Visitor").ok
  t.handleBuildReply(view,"craftIngredients","""{"ok":true,"chests":[]}""")
  var site: seq[string]
  for x in 2..10:
    for z in 1..10: site.add &"{x},3,{z},stone"
  doAssert t.buildPhase == bsSurveySite, $t.buildPhase
  t.handleBuildReply(view,"region",site.join(";"))
  doAssert t.buildPhase == bsPlaceWalk
  doAssert t.buildLanding.len == 9
  let design = t.blueprint.cells
  doAssert design.len > 80
  var
    placed: seq[string]
    input: ActorInput
    query: Option[BotQueryReq]
  for i,cell in design:
    let p = &"{cell.dx+4},{cell.dy+4},{cell.dz+4},{cell.item}"
    view.x = float(cell.dx+6)
    view.y = float(cell.dy+4)
    view.z = float(cell.dz+4)
    t.stepBuild(view,input,query,initTable[string,int32]())
    t.stepBuild(view,input,query,initTable[string,int32]())
    doAssert query.isSome and query.get().kind == "interact"
    let req = parseJson(query.get().payload)
    doAssert req["action"].getStr == "placeBlock" and req["item"].getStr == cell.item
    placed.add p
    if i == 21: break
    t.handleBuildReply(view, "interact", $(%*{"ok": true, "block": cell.item}))
    query = none(BotQueryReq)
  # Last placement landed before the interruption but its reply was lost.
  doAssert t.placedCount == 21 and t.buildPhase == bsPlaceBlock
  view.inventory.add InvItem(item: "birch_log",count: 200)
  var resumed = restart(t,view,dir)
  doAssert resumed.buildPlan == design
  resumed.reviewReply(view,placed.join(";"))
  doAssert resumed.buildPhase == bsPlaceWalk and not resumed.finished
  doAssert resumed.blueprint.cells.len == design.len-22
  var again = restart(resumed,view,dir)
  doAssert again.buildPlan == design
  again.reviewReply(view,placed.join(";") & ";6,5,4,chest")
  doAssert again.finished and not again.ok and again.clearCells.len == 0
  clearActiveTask("Builder")
  var retry: BotTask
  doAssert retry.dispatchActionJson(view,
    """{"action":"build_crafting","x":4,"y":4,"z":4}""", "Visitor").ok
  doAssert retry.buildPhase == bsVerifyBuild and retry.buildPlan == design
  doAssert retry.clearCells.len == 0
  var pier: BotTask
  doAssert pier.restoreBuilding(view,(-44,63,-335),"pier_workshop","oak","cobblestone","Visitor",2)
  var recovered = restart(pier,view,dir)
  doAssert recovered.buildPlan == pier.buildPlan and recovered.blueprint.width == 7
  doAssert recovered.buildTiles == pier.buildTiles
  for tile in pier.buildTiles: recovered.reviewReply(view,"")
  doAssert recovered.finished and not recovered.ok

when isMainModule: main()
