## Typed model messages and function declarations shared by the chat worker and tools.

import
  std/tables,
  jsony

type
  MessageText* = object
    `type`*, text*: string

  ConversationItem* = object
    `type`*, role*, name*, call_id*, arguments*, output*: string
    content*: seq[MessageText]

  ToolParameters* = object
    `type`*: string
    additionalProperties*: bool
    properties*: OrderedTable[string, RawJson]
    required*: seq[string]

  FunctionTool* = object
    `type`*, name*, description*: string
    parameters*: ToolParameters

  ModelReasoning* = object
    effort*: string

  ChatRequest* = object
    model*: string
    max_output_tokens*: int
    stream*: bool
    temperature*: float
    tools*: seq[FunctionTool]
    tool_choice*: string
    input*: seq[ConversationItem]

  HistoricalResult* = object
    historical*: bool
    result*: RawJson

  TextMessage = object
    `type`, role: string
    content: seq[MessageText]

  FunctionCall = object
    `type`, name, call_id, arguments: string

  FunctionOutput = object
    `type`, call_id, output: string

proc message*(role, text: string): ConversationItem =
  ## Construct a Responses message with the content type for its role.
  let kind = if role == "assistant": "output_text" else: "input_text"
  ConversationItem(`type`: "message", role: role, content: @[MessageText(`type`: kind, text: text)])

proc dumpHook*(text: var string, item: ConversationItem) =
  ## Emit only the fields supported by each Responses item kind.
  case item.`type`
  of "message":
    text.dumpHook(TextMessage(`type`: item.`type`, role: item.role, content: item.content))
  of "function_call":
    text.dumpHook(FunctionCall(`type`: item.`type`, name: item.name, call_id: item.call_id,
      arguments: item.arguments))
  of "function_call_output":
    text.dumpHook(FunctionOutput(`type`: item.`type`, call_id: item.call_id, output: item.output))
  else:
    raise newException(ValueError, "unsupported conversation item type")

proc functionTool*(name, description: string,
    properties: openArray[(string, RawJson)], required: openArray[string]): FunctionTool =
  ## Declare a closed set of arguments, with JSON Schema at the provider boundary.
  FunctionTool(`type`: "function", name: name, description: description,
    parameters: ToolParameters(`type`: "object", properties: properties.toOrderedTable,
      required: @required))

proc encode*(request: ChatRequest, reasoning: string): string =
  ## Preserve the optional reasoning field without sending provider-specific nulls.
  result = toJson(request)
  if reasoning != "":
    result.setLen(result.len - 1)
    result.add ",\"reasoning\":"
    result.add toJson(ModelReasoning(effort: reasoning))
    result.add '}'
