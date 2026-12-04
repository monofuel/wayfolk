import
  std/[options, tables],
  game_actions, pilot_goal, structure_skills

let offered = {"craft_items": "original items", "build_structure": "original dimensions"}.toOrderedTable
let table = validateAction("""{"action":"craft_items","items":[{"item":"minecraft:crafting_table","count":1}],"name":" Drop Off "}""", offered, 8)
doAssert table.choice == "craft_items"
doAssert table.arguments.items == @[RequestedItem(item: "crafting_table", count: 1)]
doAssert table.arguments.name == "Drop Off"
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
for bad in [
    """{"action":"use_command"}""",
    """{"action":"craft_items","name":null}""",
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
