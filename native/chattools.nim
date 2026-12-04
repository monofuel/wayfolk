import
  std/[json, monotimes, os],
  jsony,
  minecraftfacts, modelwire

type
  ToolRequest* = object
    id*, generation*: int
    folk*, name*, arguments*: string
    deadline*: int64
    recipient*: string
    turnKey*: string
  ToolResult = object
    id, generation: int
    text: string

const
  MaxToolWaitMs* = 10_000
  MaxToolResultBytes* = 32_768
  ChestReadTool* = "inspect_chests"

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
      [("item", RawJson("""{"type":"string","description":"The requested Minecraft item ID or the group pickaxes or seeds."}"""))],
      ["item"]),
    functionTool("inspect_farm",
      "Observe planted wheat and mature crops, and sugar-cane roots and harvestable upper blocks in the remembered patch. Growing crops are separate from stored items.",
      [], []),
    functionTool("inspect_self",
      "Read your current task, mode, position, carried inventory and queued player requests. Distinguish active work, paused work, requests in the queue, pending interpretations and completed work. Your position is the bot's position.",
      [], []),
    functionTool("inspect_villagers",
      "Read nearby loaded villagers, their positions, professions and busy state. This observation does not open trading or generate offers.",
      [], []),
    functionTool("inspect_settlement",
      "Read known buildings and their materials, entrances, road progress, storage labels and player-requested buildings. Registered labels describe organization. Distinguish requested materials and unfinished work from actual buildings.",
      [], []),
    functionTool("lookup_recipe",
      "Answer a question about how an item is crafted or what ingredients it needs. Use the active recipe manager's layout and report the observed shape. Ingredient and output counts refer to one craft. A requested crafting action handles its own recipe and materials.",
      [("item", RawJson("""{"type":"string","description":"Exact Minecraft output item ID."}""")),
       ("include_layout", RawJson("""{"type":"boolean","description":"True for how to craft, including the arrangement and empty cells. False for ingredient or output counts alone."}"""))],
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

proc respond*(request: ToolRequest, text: string) =
  ## Deliver a serialized observation within the existing result size bound.
  if not opened: return
  results.send(ToolResult(id:request.id,generation:request.generation,
    text:if text.len<=MaxToolResultBytes:text else: $(%*{"ok":false,"error":"observation exceeds result size limit"})))

proc respond*(request: ToolRequest, value: JsonNode) =
  ## Deliver the value supplied by a dynamic tool.
  respond(request, $value)

proc observe*(folk, name, arguments: string, generation: int, exchangeDeadline: int64 = 0,
    recipient = "", turnKey = ""): JsonNode =
  ## Wait off the game thread for a tool receipt, with a fixed deadline.
  ## `include_containers` selects the model's storage view; the game's complete
  ## observation and developer inspection format are unchanged.
  if arguments.len>4096: return %*{"ok":false,"error":"tool arguments exceed size limit"}
  var queryArguments=arguments
  var quantitiesOnly=false
  if name in ["inspect_storage", ChestReadTool]:
    let input=fromJson(arguments, JsonNode)
    if input.kind==JObject:
      let details=input{"include_containers"}
      if details!=nil and details.kind!=JBool:
        return %*{"ok":false,"complete":false,"error":"include_containers must be a boolean"}
      quantitiesOnly=input{"item"}.getStr.len>0 and not details.getBool
      if details!=nil: input.delete("include_containers")
      queryArguments= $input
  inc sequence
  let deadline=getMonoTime().ticks+MaxToolWaitMs.int64*1_000_000
  let request=ToolRequest(id:sequence,folk:folk,name:name,arguments:queryArguments,generation:generation,recipient:recipient,turnKey:turnKey,
    deadline:if exchangeDeadline>0:min(deadline,exchangeDeadline) else:deadline)
  requests.send(request)
  while getMonoTime().ticks<request.deadline:
    let item=results.tryRecv()
    if item.dataAvailable and item.msg.id==request.id and item.msg.generation==generation:
      result=fromJson(item.msg.text, JsonNode)
      if quantitiesOnly and result.kind==JObject:
        var limits=newJObject()
        let containers=result{"containers"}
        if not containers.isNil and containers.kind==JArray:
          for container in containers:
            let observed=container{"observed"}
            if not observed.isNil and observed.kind==JBool and not observed.getBool:
              let reason=container{"reason"}.getStr("the game did not return this container's contents")
              limits[reason]= %(limits{reason}.getInt+1)
        if limits.len>0: result["observation_limits"]=limits
        # The complete developer observation stays unchanged on the game side.
        # A quantity answer does not need container roles, labels or geometry.
        for field in ["containers","unobserved_by_storage_category","storage_category_note"]:
          if result.hasKey(field): result.delete(field)
      return
    sleep(2)
  %*{"ok":false,"error":"the game did not return an observation in time","complete":false}
