## Jsony helper for existing protocols where absent fields must stay absent.

import
  std/options,
  jsony

proc dumpPresent*(text: var string, fields: auto, nullable: openArray[string] = []) =
  ## Omit absent protocol fields unless their contract uses explicit null.
  mixin dumpHook
  var comma = false
  text.add '{'
  template field(key, value: untyped) =
    if comma: text.add ','
    comma = true
    text.dumpHook(key)
    text.add ':'
    text.dumpHook(value)
  for key, value in fields.fieldPairs:
    when value is Option:
      if value.isSome: field(key, value.get())
      elif key in nullable: field(key, value)
    elif value is ref:
      if value != nil: field(key, value)
      elif key in nullable: field(key, value)
    else:
      field(key, value)
  text.add '}'
