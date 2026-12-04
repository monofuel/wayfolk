import
  std/[options, tables],
  game_actions, structure_skills

let offered = {"craft_items": "original items", "build_structure": "original dimensions"}.toOrderedTable
let table = validateAction("""{"action":"craft_items","items":[{"item":"minecraft:crafting_table","count":1}],"name":" Drop Off "}""", offered, 8)
doAssert table.choice == "craft_items"
doAssert table.arguments.items == @[RequestedItem(item: "crafting_table", count: 1)]
doAssert table.arguments.name == "Drop Off"
let pyramid = validateAction("""{"action":"build_structure","items":[{"item":"cobblestone","count":1}],"structure":{"shape":"pyramid","width":5,"height":3,"depth":5}}""", offered, 8)
doAssert pyramid.arguments.structure.get() == StructureSpec(shape: "pyramid", width: 5, height: 3, depth: 5)
let cells = structureCells(pyramid.arguments.structure.get())
doAssert cells.len == 35 and cells[0] == (0, 0, 0) and cells[25] == (1, 1, 1) and cells[^1] == (2, 2, 2)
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
