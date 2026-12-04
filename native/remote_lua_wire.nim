## Transfer the remote job's known records between its two Lua states.

import
  std/options,
  lua53, lua_values, remote_wire

proc pushRemoteValue*(L: PState, value: auto) =
  ## Preserve typed fields and arrays without an intermediate JSON tree.
  when value is string or value is enum:
    L.pushstring($value)
  elif value is bool:
    L.pushbool(value)
  elif value is SomeInteger:
    L.pushinteger(value.int64)
  elif value is SomeFloat:
    L.pushnumber(value.float64)
  elif value is seq:
    L.createtable(value.len.cint, 0)
    for index, entry in value:
      L.pushRemoteValue(entry)
      L.seti(-2, index + 1)
  elif value is object:
    L.createtable(0, 0)
    for key, field in value.fieldPairs:
      when field is Option:
        if field.isSome:
          L.pushRemoteValue(field.get())
          L.setfield(-2, key.cstring)
      else:
        L.pushRemoteValue(field)
        L.setfield(-2, key.cstring)

proc remoteListSize*(L: PState, index: cint, limit: int): int =
  ## Verify a dense, bounded sequence before reading any of its records.
  let index = L.absIndex(index)
  let top = L.gettop()
  defer: L.settop(top)
  if L.kind(index) != TTABLE: raise newException(ValueError, "expected a remote receipt list")
  L.pushnil()
  var last = 0
  while L.next(index) != 0:
    if L.kind(-2) != TNUMBER: raise newException(ValueError, "invalid remote receipt list key")
    let key = L.toInt(-2).int
    if key notin 1..limit: raise newException(ValueError, "invalid remote receipt list size")
    inc result
    last = max(last, key)
    L.pop()
  if last != result: raise newException(ValueError, "remote receipt list contains holes")

proc readRemoteValue(L: PState, index: cint, value: var auto) =
  ## Decode only declared fields. Absent optional data stays absent across replay.
  let index = L.absIndex(index)
  let top = L.gettop()
  defer: L.settop(top)
  let kind = L.kind(index)
  when value is Option:
    if kind <= TNIL: return
    var field: typeof(value.get())
    L.readRemoteValue(index, field)
    value = some(field)
  elif value is string:
    if kind != TSTRING: raise newException(ValueError, "expected remote receipt text")
    value = L.toString(index)
  elif value is bool:
    if kind != TBOOLEAN: raise newException(ValueError, "expected a remote receipt flag")
    value = L.toBool(index)
  elif value is SomeInteger:
    if kind != TNUMBER: raise newException(ValueError, "expected a remote receipt integer")
    value = typeof(value)(L.toInt(index))
  elif value is SomeFloat:
    if kind != TNUMBER: raise newException(ValueError, "expected a remote receipt number")
    value = typeof(value)(L.toNumber(index))
  elif value is seq:
    for key in 1..L.remoteListSize(index, 4096):
      discard L.geti(index, key)
      var entry: typeof(value[0])
      L.readRemoteValue(-1, entry)
      value.add entry
      L.pop()
  elif value is object:
    if kind != TTABLE: raise newException(ValueError, "expected a remote receipt record")
    for key, field in value.fieldPairs:
      if L.getfield(index, key.cstring) > TNIL: L.readRemoteValue(-1, field)
      L.pop()

proc readRemoteResult*(L: PState, index: cint): RemoteResult =
  ## Read a recorded gameplay result for the controller's next script round.
  L.readRemoteValue(index, result)

proc readHostReply*(L: PState, index: cint): RemoteHostReply =
  ## Read the fixed host callback result, preserving an empty results array.
  L.readRemoteValue(index, result)
  result.version = 1
