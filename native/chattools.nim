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
  ## Describe the bundled reference without exposing any game-thread reads.
  lookupTool()

proc definitions*(): seq[FunctionTool] =
  ## Describe the tools available to server companions.
  @[
    functionTool(ChestReadTool,
      "Answer a question about how much is stored or what types are available. Count the requested item directly in every loaded chest inventory. Report the observed counts, including the breakdown for pickaxes or seeds. If naming the source, say the chests. Shared, private, registered and tracked are not categories of this count. Use a fresh result for stock follow-ups.",
      [("item", stringArgument("The requested Minecraft item ID or the group pickaxes or seeds."))],
      ["item"]),
    functionTool("inspect_farm",
      "Observe planted wheat and mature crops, and sugar-cane roots and harvestable upper blocks in the remembered patch. Growing crops are separate from stored items.",
      [], []),
    functionTool("inspect_self",
      "Read your current task, mode, position, carried inventory and queued player requests. Distinguish active work, paused work, requests in the queue, pending interpretations and completed work. Your position is the bot's position.",
      [], []),
    functionTool("inspect_villagers",
      "Look for visible villagers and wandering traders without starting a trade.",
      [("scope", stringArgument("Use nearby for the immediate surroundings. Use visible (default) to look farther from your current position.")),
       ("include_details", ArgumentSchema(`type`: "boolean", description: some(
         "True when the player needs exact positions, distances or entity details. Omit for ordinary sightings.")))], []),
    functionTool("inspect_livestock",
      "Look for visible cows, sheep and chickens from where you are.",
      [("scope", stringArgument("Use nearby for the immediate surroundings. Use visible (default) to look farther from your current position.")),
       ("include_details", ArgumentSchema(`type`: "boolean", description: some(
         "True when the player needs exact positions, distances or entity details. Omit for ordinary sightings.")))], []),
    functionTool("inspect_settlement",
      "Read known buildings and their materials, entrances, road progress, storage labels and player-requested buildings. Labels describe organization. Distinguish requested materials and unfinished work from actual buildings.",
      [], []),
    functionTool("lookup_recipe",
      "Answer a question about how an item is crafted or what ingredients it needs. Use the active recipe manager's layout and report the observed shape. Ingredient and output counts refer to one craft. A requested crafting action handles its own recipe and materials.",
      [("item", stringArgument("Exact Minecraft output item ID.")),
       ("include_layout", ArgumentSchema(`type`: "boolean", description: some(
         "True for how to craft, including the arrangement and empty cells. False for ingredient or output counts alone.")))],
      ["item", "include_layout"]),
    referenceDefinition()
  ]

proc start*() =
  ## Open the worker-to-game observation mailbox.
  if opened: return
  requests.open()
  results.open()
  sequence=0
  opened=true

proc shutdown*() =
  ## Dispose mailboxes only after the chat worker has stopped.
  if not opened: return
  while requests.tryRecv().dataAvailable: discard
  while results.tryRecv().dataAvailable: discard
  requests.close()
  results.close()
  requests=default(Channel[ToolRequest])
  results=default(Channel[ToolResult])
  opened=false

proc poll*(): seq[ToolRequest] =
  ## Drain bounded requests on the game thread.
  if not opened: return
  for _ in 0..<4:
    let item=requests.tryRecv()
    if not item.dataAvailable: break
    result.add item.msg

proc respond*(request: ToolRequest, observation: ReadOutcome) =
  ## Deliver the game observation without serializing it through the worker mailbox.
  if not opened: return
  results.send(ToolResult(id: request.id, generation: request.generation, observation: some(observation)))

proc respond*(request: ToolRequest, action: ActionReceipt) =
  ## Return an action receipt across the worker mailbox as a typed value.
  if not opened: return
  results.send(ToolResult(id: request.id, generation: request.generation, action: some(action)))

proc waitForTool(request: sink ToolRequest, exchangeDeadline: int64): ToolResult =
  ## Wait off the game thread for the original request within its fixed deadline.
  inc sequence
  request.id = sequence
  let deadline=getMonoTime().ticks+MaxToolWaitMs.int64*1_000_000
  request.deadline = if exchangeDeadline>0:min(deadline,exchangeDeadline) else:deadline
  requests.send(request)
  while getMonoTime().ticks<request.deadline:
    let item=results.tryRecv()
    if item.dataAvailable and item.msg.id==request.id and item.msg.generation==request.generation:
      return item.msg
    sleep(2)

proc observe*(folk, name, arguments: string, generation: int, exchangeDeadline: int64 = 0,
    recipient = ""): ReadOutcome =
  ## Read the typed observation supplied by the original world tool.
  if arguments.len > 4096: return failedRead("tool arguments exceed size limit", none(bool))
  var read: ReadCall
  try: read = readCall(name, arguments)
  except ValueError as error: return failedRead(error.msg)
  let receipt = waitForTool(ToolRequest(folk: folk, read: read,
    generation: generation, recipient: recipient), exchangeDeadline)
  receipt.observation.get(failedRead("the game did not return an observation in time"))

proc observationWire*(observation: var ReadOutcome): string =
  ## Serialize for the model and retain the established bound on the outgoing result.
  result = toJson(observation)
  if result.len > MaxToolResultBytes:
    observation = failedRead("observation exceeds result size limit", none(bool))
    result = toJson(observation)

proc perform*(folk: string, action: GameAction, generation: int,
    recipient, turnKey: string): ActionReceipt =
  ## Run the already validated action for the original pending conversation.
  if toJson(action).len > 4096:
    return ActionReceipt(error: some("tool arguments exceed size limit"))
  let receipt = waitForTool(ToolRequest(folk: folk, action: some(action),
    generation: generation, recipient: recipient, turnKey: turnKey), 0)
  if receipt.action.isNone:
    return ActionReceipt(error: some("the game did not return an observation in time"), complete: some(false))
  result = receipt.action.get()
  if toJson(result).len > MaxToolResultBytes:
    result = ActionReceipt(error: some("observation exceeds result size limit"))
