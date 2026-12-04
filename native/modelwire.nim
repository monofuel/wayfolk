## Typed model messages and function declarations shared by the chat worker and tools.

import
  std/[json, options, tables],
  jsony, openai_leap/common

type
  ConversationItem* = ResponseInput

  ToolExchangeMessages* = object
    entries*: seq[ConversationItem]

  ToolParameters* = object
    `type`*: string
    additionalProperties*: bool
    properties*: OrderedTable[string, RawJson]
    required*: seq[string]

  FunctionTool* = ResponseTool

  ModelReasoning* = object
    effort*: string

  HistoricalResult* = object
    historical*: bool
    result*: RawJson

proc dumpHook*(text: var string, messages: ToolExchangeMessages) =
  ## Emit the JSON-string field read by earlier chat and policy checkpoints.
  text.dumpHook(toJson(messages.entries))

proc parseHook*(text: string, offset: var int, messages: var ToolExchangeMessages) =
  ## Decode a previously serialized tool exchange or absent reply evidence.
  var encoded: string
  parseHook(text, offset, encoded)
  messages.entries = if encoded == "": @[] else: fromJson(encoded, seq[ConversationItem])

proc message*(role, text: string): ConversationItem =
  ## Construct a Responses message with the content type for its role.
  let kind = if role == "assistant": "output_text" else: "input_text"
  ConversationItem(`type`: "message", role: some(role),
    content: some(@[ResponseInputContent(`type`: kind, text: some(text))]))

proc functionTool*(name, description: string,
    properties: openArray[(string, RawJson)], required: openArray[string]): FunctionTool =
  ## Declare a closed set of arguments, with JSON Schema at the provider boundary.
  let schema = ToolParameters(`type`: "object", properties: properties.toOrderedTable, required: @required)
  FunctionTool(`type`: "function", name: name, description: some(description),
    parameters: some(fromJson(toJson(schema), JsonNode)))
