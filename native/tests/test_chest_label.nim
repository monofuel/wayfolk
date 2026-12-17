## Verify that upkeep writes only to the newly mounted, aisle-facing wall sign.
import
  std/[options, tables],
  bot/[types, upkeep]

const
  Chest = """{"ok":true,"block":"chest","facing":"east","containerSlots":54}"""
  Air = """{"ok":true,"block":"air"}"""
  Blank = """{"ok":true,"block":"oak_wall_sign","facing":"east","front":["","","",""]}"""
  Label = """{"ok":true,"block":"oak_wall_sign","facing":"east","front":["Stone","","",""]}"""

var
  task: BotTask
  view = ActorView(x: 2.5, y: 67, z: 0.5, onGround: true, selectedSlot: 0,
    inventory: @[InvItem(slot: 0, item: "oak_sign", count: 1)])
  input: ActorInput
  query: Option[BotQueryReq]

proc advance() =
  ## Advance the real upkeep step with an empty recipe table.
  input = neutralInput(0, 0)
  query = none(BotQueryReq)
  task.stepUpkeep(view, input, query, initTable[string, int32]())

doAssert task.startChestLabel(view, (0,67,0), "Stone", "")
advance()
doAssert query.get.kind == "inspect"
task.handleUpkeepReply(view, "inspect", Chest)
doAssert task.targetPos == (1,67,0)
var occupied = task
occupied.handleUpkeepReply(view, "inspect", Label)
doAssert occupied.finished and not occupied.ok
task.handleUpkeepReply(view, "inspect", Air)
advance()
doAssert task.upkeepPhase == ukPlaceSign
view.hasLook = true
view.lookBlock = "chest"
view.look = (0,67,0)
view.lookFace = 1
advance()
advance()
doAssert not input.use
view.lookFace = 5
advance()
doAssert input.sneak and input.use
var wrong = task
wrong.handleUpkeepReply(view, "inspect", """{"ok":true,"block":"oak_sign"}""")
doAssert wrong.finished and not wrong.ok
task.handleUpkeepReply(view, "inspect", Blank)
doAssert task.upkeepPhase == ukWriteSign
task.handleUpkeepReply(view, "interact", """{"ok":true}""")
doAssert not task.finished
var missing = task
missing.handleUpkeepReply(view, "inspect", Blank)
doAssert missing.finished and not missing.ok
task.handleUpkeepReply(view, "inspect", Label)
doAssert task.finished and task.ok
