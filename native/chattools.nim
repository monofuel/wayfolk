## Read-only world tools and worker-to-game tool mailbox for LLM conversations.

import
  std/[monotimes, options, os],
  jsony,
  game_actions, minecraftfacts, modelwire,
  observations/[arguments, outcomes]

export arguments

type
  ToolRequest* = object
    id*, generation*: int
    folk*: string
    read*: ReadCall
    deadline*: int64
    recipient*: string
    turnKey*: string
    action*: Option[GameAction]

  ToolResult = object
    id, generation: int
    observation: Option[ReadOutcome]
    action: Option[ActionReceipt]

const
  MaxToolWaitMs* = 10_000
  MaxToolResultBytes* = 32_768

var
  requests: Channel[ToolRequest]
  results: Channel[ToolResult]
  opened: bool
  sequence: int

proc referenceDefinition*(): FunctionTool =
  ## Expose bundled Minecraft 1.20.1 reference lookup.
  lookupTool()

proc blockMapDefinition*(): FunctionTool =
  ## Offer a Dwarf Fortress-style stacked Y-level ASCII block cube within perception limits (#136).
  functionTool(BlockMapTool,
    "Inspect a 3D cube of blocks as aligned stacked ASCII maps, one grid per Y level (top-down), with explicit bounds, orientation, bot position, walk_targets, and compact legend. Pass optional center (x,y,z defaulting to bot feet) with radius (0-7) and vertical (0-5), OR inclusive bounds (x1,y1,z1,x2,y2,z2) up to 15x11x15 (max 1600 cells) within 24 blocks horizontally / 16 vertically. Uses loaded chunks only (no forced chunk loads); ? marks unknown cells, . marks air, @ marks bot in air while preserving non-air blocks at bot position.",
    [("x", integerArgument(-30_000_000, 30_000_000)),
     ("y", integerArgument(-64, 319)),
     ("z", integerArgument(-30_000_000, 30_000_000)),
     ("radius", integerArgument(0, MaxMapRadius)),
     ("vertical", integerArgument(0, MaxMapVertical)),
     ("x1", integerArgument(-30_000_000, 30_000_000)),
     ("y1", integerArgument(-64, 319)),
     ("z1", integerArgument(-30_000_000, 30_000_000)),
     ("x2", integerArgument(-30_000_000, 30_000_000)),
     ("y2", integerArgument(-64, 319)),
     ("z2", integerArgument(-30_000_000, 30_000_000))], [])

proc definitions*(): seq[FunctionTool] =
  ## Describe the clean read-only tools available to companions.
  @[
    functionTool(ChestReadTool,
      "Count an item across all ordinary loaded Minecraft chests (no registration or permissions needed). Pass empty string for all items, a category (logs, planks, wood, fuel, pickaxes, axes, shovels, swords, seeds), or an item ID like wheat, cobblestone, stick, or coal.",
      [("item", stringArgument("Minecraft item ID, category (logs, planks, wood, fuel, pickaxes, seeds), or empty string for everything."))],
      ["item"]),
    functionTool("inspect_self",
      "Read your current position, carried inventory, and active task or mode.",
      [], []),
    functionTool("inspect_farm",
      "Check current mature and growing crops on the surveyed 9x9 farm. Use for farm status before answering, without starting work.",
      [], []),
    functionTool("inspect_livestock",
      "Look for visible cows, sheep, and chickens nearby.",
      [("scope", stringArgument("nearby or visible (default).")),
       ("include_details", ArgumentSchema(`type`: "boolean", description: some(
         "True for exact coordinates and distances.")))], []),
    functionTool("lookup_recipe",
      "Look up how an item is crafted in Minecraft 1.20.1 from the active recipe manager.",
      [("item", stringArgument("Exact Minecraft output item ID.")),
       ("include_layout", ArgumentSchema(`type`: "boolean", description: some(
         "True for crafting grid arrangement, false for ingredient counts only.")))],
      ["item", "include_layout"]),
    blockMapDefinition(),
    referenceDefinition()
  ]

proc start*() =
  ## Open the worker-to-game observation mailbox.
  if opened: return
  requests.open()
  results.open()
  sequence = 0
  opened = true

proc shutdown*() =
  ## Dispose mailboxes after the chat worker has stopped.
  if not opened: return
  while requests.tryRecv().dataAvailable: discard
  while results.tryRecv().dataAvailable: discard
  requests.close()
  results.close()
  requests = default(Channel[ToolRequest])
  results = default(Channel[ToolResult])
  opened = false

proc poll*(): seq[ToolRequest] =
  ## Drain bounded tool requests on the game thread.
  if not opened: return
  for _ in 0 ..< 4:
    let item = requests.tryRecv()
    if not item.dataAvailable: break
    result.add item.msg

proc respond*(request: ToolRequest, observation: ReadOutcome) =
  ## Deliver a typed observation outcome back to the worker thread.
  if not opened: return
  results.send(ToolResult(id: request.id, generation: request.generation, observation: some(observation)))

proc respond*(request: ToolRequest, action: ActionReceipt) =
  ## Deliver an action receipt back to the worker thread.
  if not opened: return
  results.send(ToolResult(id: request.id, generation: request.generation, action: some(action)))

proc waitForTool(request: sink ToolRequest, exchangeDeadline: int64): ToolResult =
  ## Wait off the game thread for the matching response within its deadline.
  inc sequence
  request.id = sequence
  let deadline = getMonoTime().ticks + MaxToolWaitMs.int64 * 1_000_000
  request.deadline = if exchangeDeadline > 0: min(deadline, exchangeDeadline) else: deadline
  requests.send(request)
  while getMonoTime().ticks < request.deadline:
    let item = results.tryRecv()
    if item.dataAvailable and item.msg.id == request.id and item.msg.generation == request.generation:
      return item.msg
    sleep(2)

proc observe*(folk, name, arguments: string, generation: int, exchangeDeadline: int64 = 0,
    recipient = ""): ReadOutcome =
  ## Request a typed world read from the game thread.
  if arguments.len > 4096: return failedRead("tool arguments exceed size limit", none(bool))
  var read: ReadCall
  try: read = readCall(name, arguments)
  except ValueError as error: return failedRead(error.msg)
  let receipt = waitForTool(ToolRequest(folk: folk, read: read,
    generation: generation, recipient: recipient), exchangeDeadline)
  receipt.observation.get(failedRead("the game did not return an observation in time"))

proc observationWire*(observation: var ReadOutcome): string =
  ## Serialize an observation with its existing result size bound.
  result = toJson(observation)
  if result.len > MaxToolResultBytes:
    observation = failedRead("observation exceeds result size limit", none(bool))
    result = toJson(observation)

proc perform*(folk: string, action: GameAction, generation: int,
    recipient, turnKey: string): ActionReceipt =
  ## Execute a validated game action on the game thread and return its receipt.
  if toJson(action).len > 4096:
    return ActionReceipt(error: some("tool arguments exceed size limit"))
  let receipt = waitForTool(ToolRequest(folk: folk, action: some(action),
    generation: generation, recipient: recipient, turnKey: turnKey), 0)
  if receipt.action.isNone:
    return ActionReceipt(error: some("the game did not respond in time"), complete: some(false))
  result = receipt.action.get()
  if toJson(result).len > MaxToolResultBytes:
    result = ActionReceipt(error: some("action result exceeds size limit"))
