import
  std/[options, tables],
  game_actions, pilot_goal, structure_skills,
  pilot_goal/runtime

let offered = {"craft_items": "original items", "build_structure": "original dimensions",
  "mine_ore": "original mine and destination"}.toOrderedTable
let table = validateAction("""{"action":"craft_items","items":[{"item":"minecraft:crafting_table","count":1}],"name":" Drop Off "}""", offered, 8)
doAssert table.choice == "craft_items"
doAssert table.arguments.items == @[RequestedItem(item: "crafting_table", count: 1)]
doAssert table.arguments.name == "Drop Off"
let mine = validateAction("""{"action":"mine_ore","name":"East Mine","destination":" Blue Crate ",
  "items":[{"item":"raw_iron","count":1}]}""", offered, 8)
doAssert mine.arguments.name == "East Mine" and mine.arguments.destination == some("Blue Crate")
let pyramid = validateAction("""{"action":"build_structure","items":[{"item":"cobblestone","count":1}],"structure":{"shape":"pyramid","width":5,"height":3,"depth":5}}""", offered, 8)
doAssert pyramid.arguments.structure.get() == StructureSpec(shape: "pyramid", width: 5, height: 3, depth: 5)
let cells = structureCells(pyramid.arguments.structure.get())
doAssert cells.len == 35 and cells[0] == (0, 0, 0) and cells[25] == (1, 1, 1) and cells[^1] == (2, 2, 2)
let registry = {"oak_log": 1'i32, "crafting_table": 2'i32, "diamond": 3'i32, "diamond_ore": 4'i32,
  "cobblestone": 5'i32}.toTable()
let mixed = pilotGoalPlan("gather_and_craft", [
  RequestedItem(item: "oak_logs", count: 4), RequestedItem(item: "crafting_table", count: 1),
  RequestedItem(item: "oak_log", count: 2)], false, false, none(StructureSpec), registry)
doAssert mixed.blocked == "" and mixed.steps.len == 2
doAssert mixed.steps[0].item == "oak_log" and mixed.steps[0].count == 6
doAssert mixed.steps[1].item == "crafting_table" and mixed.steps[1].count == 1
let mined = pilotGoalPlan("mine_resource", [RequestedItem(item: "diamonds", count: 8)],
  false, false, none(StructureSpec), registry)
doAssert mined.blocked == "" and mined.steps[0].count == 8 and mined.steps[0].extractOnly == some(true)
doAssert extractionIssue("diamond_ore") != "" and extractionIssue("diamond") == ""
let build = pilotGoalPlan(pyramid.choice, pyramid.arguments.items, false, true, pyramid.arguments.structure, registry)
doAssert build.structure == pyramid.arguments.structure and build.material == some("cobblestone")
let invalid = pilotGoalPlan("gather_wood", [RequestedItem(item: "crafting_table", count: 1)],
  false, false, none(StructureSpec), registry)
doAssert invalid.blocked != "" and invalid.steps.len == 0
let paused = pilotControlDecision("pause", "", PilotControlState(exists: true, phase: "working"))
doAssert paused.active == some(false) and paused.cancelTask and paused.previous == "working"
let pending = pilotControlDecision("resume", "", PilotControlState(exists: true, pending: true, phase: "paused"))
doAssert pending.phase == "planning" and not pending.submit
let retained = pilotControlDecision("resume", "", PilotControlState(exists: true,
  planned: true, phase: "paused", previous: "blocked", retainsCut: true))
doAssert retained.phase == "working" and not retained.restartDiscovery and not retained.submit
let firstOutput = pilotOutputProgress(PilotStepReceipt(requested: 4), 13)
doAssert firstOutput.target == 17 and firstOutput.needsBaseline
let interrupted = pilotOutputProgress(PilotStepReceipt(requested: 4, target: some(17), treeStarted: true), 17)
doAssert interrupted.target == 17 and not interrupted.needsBaseline and interrupted.needsWork
let unmined = pilotOutputProgress(PilotStepReceipt(requested: 4, target: some(17), extracting: true, harvested: 3), 17)
doAssert unmined.needsWork
let requestedMineral = PilotStepReceipt(requested: 4, target: some(17), extracting: true, harvested: 3)
let confirmed = PilotStepReceipt(requested: 4, target: some(17), extracting: true, harvested: 4)
doAssert pilotAcquisition("diamond", requestedMineral, 17).source == extractMineral
doAssert pilotAcquisition("diamond", confirmed, 17).source == carriedStock
doAssert pilotAcquisition("logs", PilotStepReceipt(requested: 4), 0).source == discoverTree
doAssert pilotAcquisition("spruce_log", PilotStepReceipt(requested: 4), 3).progress.target == 7
let cooking = PilotStepReceipt(requested: 7, target: some(7), furnacePending: true)
doAssert pilotAcquisition("iron_ingot", cooking, 7).source == smeltMetal
doAssert pilotAcquisition("dirt", PilotStepReceipt(requested: 3, target: some(3)), 2).source == digDirt
doAssert pilotAcquisition("crafting_table", PilotStepReceipt(requested: 1), 0).source == craftRecipe
for bad in [
    """{"action":"use_command"}""",
    """{"action":"craft_items","name":null}""",
    """{"action":"craft_items","destination":"Blue Crate"}""",
    """{"action":"mine_ore","destination":null}""",
    """{"action":"mine_ore","destination":"Blue\nCrate"}""",
    """{"action":"craft_items","items":null}""",
    """{"action":"craft_items","prefix":"replacement"}""",
    """{"action":"craft_items","items":[{"item":"chest","count":0}]}""",
    """{"action":"craft_items","items":[{"item":"chest","count":1.5}]}""",
    """{"action":"craft_items","items":[{"item":"chest","count":65}]}""",
    """{"action":"build_structure","structure":{"shape":"pyramid","width":0,"height":3,"depth":5}}"""]:
  try:
    discard validateAction(bad, offered, 8)
    doAssert false, "invalid game action was accepted: " & bad
  except CatchableError:
    discard
