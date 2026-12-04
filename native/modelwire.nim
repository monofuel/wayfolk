## Typed model messages and function declarations shared by the chat worker and tools.

import
  std/[json, options, tables],
  jsony, openai_leap/common,
  wire_fields

type
  ConversationItem* = ResponseInput

  ToolExchangeMessages* = object
    entries*: seq[ConversationItem]

  ArgumentSchema* = ref object
    `type`*: string
    description*: Option[string]
    `enum`*: Option[seq[string]]
    maximum*, minimum*, maxLength*, maxItems*: Option[int]
    additionalProperties*: Option[bool]
    properties*: Option[OrderedTable[string, ArgumentSchema]]
    required*: Option[seq[string]]
    items*: ArgumentSchema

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

proc dumpHook*(text: var string, schema: ArgumentSchema) {.gcsafe.} =
  ## Include only JSON Schema keywords belonging to the declared argument.
  if schema == nil: text.add "null"
  else: text.dumpPresent(schema[])

proc stringArgument*(description: string): ArgumentSchema =
  ## Describe a text argument as offered to the provider.
  ArgumentSchema(`type`: "string", description: some(description))

proc integerArgument*(minimum, maximum: int): ArgumentSchema =
  ## Advertise the same inclusive numeric bounds checked by the tool.
  ArgumentSchema(`type`: "integer", minimum: some(minimum), maximum: some(maximum))

proc objectArgument*(properties: openArray[(string, ArgumentSchema)],
    required: openArray[string]): ArgumentSchema =
  ## Describe an exact object with named fields and no additional keys.
  ArgumentSchema(`type`: "object", properties: some(properties.toOrderedTable),
    required: some(@required), additionalProperties: some(false))

proc functionTool*(name, description: string,
    properties: openArray[(string, ArgumentSchema)], required: openArray[string]): FunctionTool =
  ## Declare a closed set of arguments, with JSON Schema at the provider boundary.
  let schema = objectArgument(properties, required)
  FunctionTool(`type`: "function", name: name, description: some(description),
    parameters: some(fromJson(toJson(schema), JsonNode)))
