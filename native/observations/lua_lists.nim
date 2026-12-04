## Decode lists saved by the existing Lua memory bridge.

import jsony

type
  LuaList*[T] = distinct seq[T]

proc parseHook*[T](input: string, offset: var int, value: var LuaList[T]) =
  ## Lua saves empty tables as objects, so only arrays contribute list entries.
  input.eatSpace(offset)
  var entries: seq[T]
  if offset < input.len and input[offset] == '{':
    input.skipValue(offset)
  else:
    input.parseHook(offset, entries)
  value = LuaList[T](entries)
