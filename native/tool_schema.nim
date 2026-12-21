## Typed declarations shared by the model and developer tool adapters.

import
  std/[options, tables],
  jsony, wire_fields

type
  ArgumentSchema* = ref object
    `type`*: string
    description*: Option[string]
    `enum`*: Option[seq[string]]
    maximum*, minimum*, maxLength*, maxItems*: Option[int]
    additionalProperties*: Option[bool]
    properties*: Option[OrderedTable[string, ArgumentSchema]]
    required*: Option[seq[string]]
    items*: ArgumentSchema

proc dumpHook*(text: var string, schema: ArgumentSchema) {.gcsafe.} =
  ## Include only JSON Schema keywords belonging to the declared argument.
  if schema == nil: text.add "null"
  else: text.dumpPresent(schema[])

proc stringArgument*(description: string): ArgumentSchema =
  ## Describe a text argument as offered to the provider.
  ArgumentSchema(`type`: "string", description: some(description))

proc integerArgument*(minimum, maximum: int, description = ""): ArgumentSchema =
  ## Advertise the same inclusive numeric bounds checked by the tool.
  ArgumentSchema(`type`: "integer", minimum: some(minimum), maximum: some(maximum),
    description: if description == "": none(string) else: some(description))

proc objectArgument*(properties: openArray[(string, ArgumentSchema)],
    required: openArray[string]): ArgumentSchema =
  ## Describe an exact object with named fields and no additional keys.
  ArgumentSchema(`type`: "object", properties: some(properties.toOrderedTable),
    required: some(@required), additionalProperties: some(false))

