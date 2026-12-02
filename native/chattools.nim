import
  std/[json, monotimes, os],
  boundedjson

type
  ToolRequest* = object
    id*, generation*: int
    folk*, name*, arguments*: string
    deadline*: int64
    recipient*: string
  ToolResult = object
    id, generation: int
    text: string

const
  MaxToolWaitMs* = 10_000
  MaxToolResultBytes* = 32_768

var
  requests: Channel[ToolRequest]
  results: Channel[ToolResult]
  opened: bool
  sequence: int

proc definitions*(): JsonNode =
  ## Describe focused read tools without attaching world state to the prompt.
  result = %*[
    {"type":"function","name":"inspect_storage","description":"Read observed quantities and completeness across remembered shared chests. For a named item or group, returns counts without unrelated container details. Set include_containers true when the question asks where items are, chest labels or capacity; an empty item also includes those details. This does not inspect growing crops.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{
        "item":{"type":"string","description":"Minecraft registry item ID such as wheat or sugar_cane; empty string lists all items. When the player names a general group such as seeds or logs, pass that word unchanged instead of choosing one member: the result lists every matching observed item separately, never zero."},
        "include_containers":{"type":"boolean","description":"True for locations, labels, chest capacity or other container details. Omit or set false for item quantities alone."}},"required":["item"]}},
    {"type":"function","name":"inspect_farm","description":"Observe planted wheat and mature crops, plus sugar-cane roots and harvestable upper blocks in the remembered patch. Growing crops are separate from stored items.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{},"required":[]}},
    {"type":"function","name":"inspect_self","description":"Read your current task, mode, position, carried inventory and queued human requests.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{},"required":[]}},
    {"type":"function","name":"inspect_villagers","description":"Read visible loaded villagers within 24 blocks, their positions, professions and busy state. This limited observation neither opens trading nor generates offers. Unknown offers and unobserved villagers are not zero stock or proof of world absence.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{},"required":[]}},
    {"type":"function","name":"inspect_settlement","description":"Look up remembered buildings with their shell material, entrances, road progress, labeled shared storage locations, human-requested buildings (requested material and status; unfinished ones are not built) and chests placed for human requests. A record missing from these lists is unknown, not proof it does not exist.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{},"required":[]}},
    {"type":"function","name":"lookup_recipe","description":"Read fixed recipes from this game's active recipe manager. Ingredient counts are spent per ONE crafting operation; output_count is the quantity received from that operation. Information only; does not check supplies or grant skills. Special/dynamic recipes may be absent.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{"item":{"type":"string","description":"Exact vanilla Minecraft output item ID, such as iron_pickaxe or iron_ingot."},"include_layout":{"type":"boolean","description":"True for how-to crafting instructions, placement, recipe shape or rows. False for ingredient-only counts or output quantities."}},"required":["item","include_layout"]}},
    {"type":"function","name":"lookup_minecraft_fact","description":"Read sourced Minecraft Java 1.20.1 notes, including Nether portal frame construction/lighting, ore heights and polar bears, for general game knowledge and assembling structures; structures are not inventory recipe outputs. Without a sourced note, answer general game knowledge directly from what you know.",
      "parameters":{"type":"object","additionalProperties":false,"properties":{"query":{"type":"string"}},"required":["query"]}}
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

proc respond*(request: ToolRequest, value: JsonNode) =
  ## Return a bounded observation without retaining game or Lua handles.
  if not opened: return
  let text= $value
  results.send(ToolResult(id:request.id,generation:request.generation,
    text:if text.len<=MaxToolResultBytes:text else: $(%*{"ok":false,"error":"observation exceeds result size limit"})))

proc observe*(folk, name, arguments: string, generation: int, exchangeDeadline: int64 = 0, recipient = ""): JsonNode =
  ## Wait off the game thread for a read tool, with a fixed deadline.
  ## `include_containers` selects the model's storage view; the game's complete
  ## observation and developer inspection format are unchanged.
  if arguments.len>4096: return %*{"ok":false,"error":"tool arguments exceed size limit"}
  var queryArguments=arguments
  var quantitiesOnly=false
  if name=="inspect_storage":
    let input=parseBoundedJson(arguments,4096,8,128)
    if input.kind==JObject:
      let details=input{"include_containers"}
      if details!=nil and details.kind!=JBool:
        return %*{"ok":false,"complete":false,"error":"include_containers must be a boolean"}
      quantitiesOnly=input{"item"}.getStr.len>0 and not details.getBool
      if details!=nil: input.delete("include_containers")
      queryArguments= $input
  inc sequence
  let deadline=getMonoTime().ticks+MaxToolWaitMs.int64*1_000_000
  let request=ToolRequest(id:sequence,folk:folk,name:name,arguments:queryArguments,generation:generation,recipient:recipient,
    deadline:if exchangeDeadline>0:min(deadline,exchangeDeadline) else:deadline)
  requests.send(request)
  while getMonoTime().ticks<request.deadline:
    let item=results.tryRecv()
    if item.dataAvailable and item.msg.id==request.id and item.msg.generation==generation:
      result=parseBoundedJson(item.msg.text,MaxToolResultBytes,16,4096)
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
